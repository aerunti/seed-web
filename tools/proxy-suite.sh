#!/usr/bin/env bash
# Full reverse-proxy scenario suite for SeedWeb (Phase 3 of the gap plan).
#
# Starts the reference auth server against a disposable Podman PostgreSQL
# container and runs the same scenarios through usher, nginx, Apache httpd,
# and Caddy with the reference configs in proxy/:
#   - health live/ready through the proxy
#   - login/CSRF flow: login page issues a Secure cookie + CSRF token, wrong
#     CSRF is rejected, valid login issues a session and reaches /demandas,
#     logout revokes and clears the session
#   - oversized header and body are rejected (body limit 64 KiB)
#   - reload while an in-flight request has sent partial headers: the request
#     still completes with 200 and the proxy keeps serving after reload
#   - TLS load (proxy_probe.py load) recording p95 latency, error rate, app
#     peak RSS, and proxy memory in build/proxy-matrix-latest.txt
#
# Usage: bash tools/proxy-suite.sh [usher|nginx|apache|caddy|all]
set -uo pipefail

ONLY="${1:-all}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
USHER="${USHER:-$WS/build23/usher-bench}"
APP_PORT=18181
WORK="$(mktemp -d /tmp/opencode/seedweb-suite.XXXXXX)"
PG="seedweb-suite-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
RESULT_FILE="$HERE/build/proxy-matrix-latest.txt"
APP_PID=""
mkdir -p "$HERE/build"

nginx_name="seedweb-suite-nginx"
apache_name="seedweb-suite-apache"
caddy_name="seedweb-suite-caddy"
chain_inner="seedweb-suite-chain-inner"
chain_edge="seedweb-suite-chain-edge"

cleanup() {
  [ -n "$APP_PID" ] && kill -9 "$APP_PID" 2>/dev/null
  for pf in "$WORK/usher.pid" "$WORK/usher6.pid"; do
    if [ -f "$pf" ]; then
      kill -9 "$(cat "$pf")" 2>/dev/null || true
    fi
  done
  command -v podman >/dev/null 2>&1 || return 0
  podman rm -f "$PG" "$nginx_name" "$apache_name" "$caddy_name" \
    "$chain_inner" "$chain_edge" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "proxy-suite: FAIL - $*" >&2; exit 1; }

# Extra curl arguments for IPv4-pinned loopback (Caddy listens on localhost
# and curl would otherwise prefer ::1, which the IPv4 trusted-proxy check
# rejects). Empty for the other proxies.
RESOLVE_ARGS=""
curl() { command curl $RESOLVE_ARGS "$@"; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

wait_http() { # url seconds
  local url="$1" limit="$2" i
  for i in $(seq 1 "$limit"); do
    curl -s -o /dev/null --max-time 2 "$url" && return 0
    sleep 0.25
  done
  return 1
}

wait_proxy() { # label port
  local label="$1" port="$2" i
  for i in $(seq 1 60); do
    if python3 "$HERE/tools/proxy_probe.py" wait "$port" 1 >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

wait_code() { # base expected-codes
  local base="$1" expected="$2" code i
  for i in $(seq 1 40); do
    code=$(curl -sk --max-time 3 -o /dev/null -w '%{http_code}' \
      "$base/health/live")
    case " $expected " in
      *" $code "*) echo "$code"; return 0 ;;
    esac
    sleep 0.25
  done
  echo "$code"
  return 1
}

config_base() { # label
  case "$1" in
    apache) echo "httpd" ;;
    caddy) echo "Caddyfile" ;;
    *) echo "$1" ;;
  esac
}

activate_config() { # label source
  local label="$1" source="$2"
  case "$label" in
    usher) cat "$source" > "$WORK/usher.conf" ;;
    nginx) cat "$source" > "$WORK/nginx.conf" ;;
    apache) cat "$source" > "$WORK/httpd.conf" ;;
    caddy) cat "$source" > "$WORK/Caddyfile" ;;
  esac
}

make_dead_config() { # live dead
  python3 - "$1" "$2" <<'PYCFG'
import sys
text = open(sys.argv[1]).read()
if "18181" not in text:
    raise SystemExit("proxy-suite: live config has no backend port 18181")
open(sys.argv[2], "w").write(text.replace("18181", "18199"))
PYCFG
}

app_peak_rss() {
  awk '/VmHWM/{printf "%d", $2/1024}' "/proc/$APP_PID/status" 2>/dev/null ||
    echo 0
}

proxy_mem() { # label
  local label="$1"
  case "$label" in
    usher)
      local pid
      pid=$(cat "$WORK/usher.pid" 2>/dev/null || echo "")
      if [ -n "$pid" ]; then
        awk '/VmHWM/{printf "%dMiB", $2/1024}' "/proc/$pid/status" 2>/dev/null ||
          echo "unavailable"
      else
        echo "unavailable"
      fi ;;
    nginx) podman stats --no-stream --format '{{.MemUsage}}' "$nginx_name" 2>/dev/null || echo unavailable ;;
    apache) podman stats --no-stream --format '{{.MemUsage}}' "$apache_name" 2>/dev/null || echo unavailable ;;
    caddy) podman stats --no-stream --format '{{.MemUsage}}' "$caddy_name" 2>/dev/null || echo unavailable ;;
  esac
}

csrf_from_login() { # body-file
  sed -n "s/.*name=csrf value='\([^']*\)'.*/\1/p" "$1" | head -1
}

csrf_from_home() { # body-file
  sed -n 's/.*name=csrf value=\([^ >]*\).*/\1/p' "$1" | head -1
}

load_body_limit() { # label base
  local label="$1" base="$2" code
  code=$(curl -sk --max-time 15 -o /dev/null -w '%{http_code}' \
    -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-binary @"$WORK/big.body" "$base/login")
  case "$code" in
    413|400) echo "proxy-suite: $label oversized body rejected ($code)" ;;
    000)
      # usher closes the connection instead of answering an oversized body;
      # require the proxy to stay healthy afterwards so the limit did not
      # take the listener down.
      local live
      live=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "$base/health/live")
      [ "$live" = "200" ] || fail "$label unhealthy after oversized body"
      echo "proxy-suite: $label oversized body rejected (connection closed, 000)" ;;
    *) fail "$label oversized body returned $code (expected 413/400/close)" ;;
  esac
}

login_ipv6() { # label port
  local label="$1" port="$2"
  local jar="$WORK/jar-v6-$label.txt"
  local resolve="localhost:$port:[::1]"
  local code csrf
  code=$(command curl -sk --max-time 10 --resolve "$resolve" -c "$jar" \
    -D "$WORK/$label-v6-login.hdr" -o "$WORK/$label-v6-login.body" \
    -w '%{http_code}' "https://localhost:$port/login")
  [ "$code" = "200" ] || fail "$label IPv6 GET /login returned $code"
  grep -i '^set-cookie:' "$WORK/$label-v6-login.hdr" | grep -qi 'secure' ||
    fail "$label IPv6 login CSRF cookie is not marked Secure"
  csrf=$(csrf_from_login "$WORK/$label-v6-login.body")
  [ -n "$csrf" ] || fail "$label IPv6 login page has no CSRF token"
  code=$(command curl -sk --max-time 10 --resolve "$resolve" -b "$jar" \
    -c "$jar" -o /dev/null -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=$csrf" \
    --data-urlencode "email=admin@example.test" \
    --data-urlencode "password=$SUITE_PASSWORD" \
    "https://localhost:$port/login")
  [ "$code" = "303" ] || fail "$label IPv6 valid login returned $code"
  echo "proxy-suite: $label IPv6 trusted-peer client login ok"
}

scenarios() { # label port base reload_cmd
  local label="$1" port="$2" base="$3" reload_cmd="$4"
  local jar="$WORK/jar-$label.txt"
  local code csrf

  echo "proxy-suite: $label health live/ready"
  code=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "$base/health/live")
  [ "$code" = "200" ] || fail "$label /health/live returned $code"
  code=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "$base/health/ready")
  [ "$code" = "200" ] || fail "$label /health/ready returned $code"

  echo "proxy-suite: $label login/CSRF flow"
  code=$(curl -sk --max-time 10 -c "$jar" -D "$WORK/$label-login.hdr" \
    -o "$WORK/$label-login.body" -w '%{http_code}' "$base/login")
  [ "$code" = "200" ] || fail "$label GET /login returned $code"
  grep -i '^set-cookie:' "$WORK/$label-login.hdr" | grep -qi 'secure' ||
    fail "$label login CSRF cookie is not marked Secure"
  csrf=$(csrf_from_login "$WORK/$label-login.body")
  [ -n "$csrf" ] || fail "$label login page has no CSRF token"
  code=$(curl -sk --max-time 10 -b "$jar" -c "$jar" -o /dev/null \
    -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=wrong-token" \
    --data-urlencode "email=admin@example.test" \
    --data-urlencode "password=$SUITE_PASSWORD" "$base/login")
  [ "$code" = "403" ] || fail "$label wrong CSRF login returned $code"
  code=$(curl -sk --max-time 10 -b "$jar" -c "$jar" \
    -H 'X-Forwarded-Host: evil.example' -H 'X-Forwarded-Proto: http' \
    -D "$WORK/$label-post.hdr" -o /dev/null -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=$csrf" \
    --data-urlencode "email=admin@example.test" \
    --data-urlencode "password=$SUITE_PASSWORD" "$base/login")
  [ "$code" = "303" ] || fail "$label valid login returned $code"
  tr -d '\r' < "$WORK/$label-post.hdr" | grep -qi '^location: /$' ||
    fail "$label login redirect is not the relative / location"
  grep -i '^set-cookie:' "$WORK/$label-post.hdr" | grep -qi 'secure' ||
    fail "$label login session cookie is not marked Secure"
  code=$(curl -sk --max-time 10 -b "$jar" -c "$jar" -o "$WORK/$label-home.body" \
    -w '%{http_code}' "$base/")
  [ "$code" = "200" ] || fail "$label signed-in home returned $code"
  grep -q 'Sair' "$WORK/$label-home.body" ||
    fail "$label signed-in home has no logout form"
  code=$(curl -sk --max-time 10 -b "$jar" -o /dev/null -w '%{http_code}' \
    "$base/demandas")
  [ "$code" = "200" ] || fail "$label signed-in /demandas returned $code"
  csrf=$(csrf_from_home "$WORK/$label-home.body")
  [ -n "$csrf" ] || fail "$label signed-in home has no CSRF token"
  code=$(curl -sk --max-time 10 -b "$jar" -c "$jar" -o "$WORK/$label-out.body" \
    -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=$csrf" "$base/logout")
  [ "$code" = "200" ] || fail "$label logout returned $code"
  grep -q 'Sessao encerrada' "$WORK/$label-out.body" ||
    fail "$label logout page missing confirmation"
  code=$(curl -sk --max-time 10 -b "$jar" -o "$WORK/$label-after.body" \
    -w '%{http_code}' "$base/")
  [ "$code" = "200" ] || fail "$label guest home after logout returned $code"
  grep -q 'Entrar' "$WORK/$label-after.body" ||
    fail "$label logout did not clear the session"

  if [ "$label" != "usher" ]; then
    echo "proxy-suite: $label IPv6 client via trusted proxy"
    login_ipv6 "$label" "$port"
  fi

  echo "proxy-suite: $label limits"
  local header_code
  header_code=$(curl -sk --max-time 15 -o /dev/null -w '%{http_code}' \
    -H "X-Oversized: $(printf 'a%.0s' $(seq 1 20000))" "$base/health/live")
  case "$header_code" in
    400|413|414|431)
      echo "proxy-suite: $label oversized header rejected ($header_code)" ;;
    000)
      local live_after
      live_after=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "$base/health/live")
      [ "$live_after" = "200" ] || fail "$label unhealthy after oversized header"
      echo "proxy-suite: $label oversized header rejected (connection closed, 000)" ;;
    *) fail "$label oversized header returned $header_code (expected 4xx limit status or close)" ;;
  esac
  load_body_limit "$label" "$base"

  echo "proxy-suite: $label reload with in-flight request"
  python3 "$HERE/tools/proxy_probe.py" inflight "$port" "$reload_cmd" ||
    fail "$label reload dropped the in-flight request"
  wait_proxy "$label" "$port" || fail "$label did not serve after reload"

  echo "proxy-suite: $label TLS load"
  local metrics
  metrics=$(python3 "$HERE/tools/proxy_probe.py" load "$port" 400 4) ||
    fail "$label load failed"
  echo "proxy-suite: $label load $metrics"
  local samples ok bad err p95
  samples=$(printf '%s' "$metrics" | sed -n 's/.*samples=\([0-9]*\).*/\1/p')
  bad=$(printf '%s' "$metrics" | sed -n 's/.*bad=\([0-9]*\).*/\1/p')
  err=$(printf '%s' "$metrics" | sed -n 's/.*err=\([0-9]*\).*/\1/p')
  p95=$(printf '%s' "$metrics" | sed -n 's/.*p95=\([0-9]*\)ms.*/\1/p')
  [ "$samples" -gt 0 ] || fail "$label load produced no samples"
  awk -v b="$bad" -v e="$err" -v n="$samples" \
    'BEGIN { exit !((b + e) <= n / 100) }' ||
    fail "$label load error rate exceeded 1%"
  [ "$p95" -le 1000 ] || fail "$label p95 ${p95}ms exceeded 1000ms"
  local mem
  mem=$(proxy_mem "$label")
  echo "proxy=$label $metrics app_peak_rss=$(app_peak_rss)MiB proxy_mem=$mem" |
    tee -a "$RESULT_FILE"

  echo "proxy-suite: $label backend down and recovery"
  local cfgbase
  cfgbase=$(config_base "$label")
  activate_config "$label" "$WORK/$cfgbase.dead.conf"
  sh -c "$reload_cmd" >/dev/null 2>&1 ||
    fail "$label reload to dead backend failed"
  local dead_code
  dead_code=$(wait_code "$base" "502 503 504") ||
    fail "$label backend down returned $dead_code (expected 502/503/504)"
  echo "proxy-suite: $label backend down returned $dead_code"
  activate_config "$label" "$WORK/$cfgbase.live.conf"
  sh -c "$reload_cmd" >/dev/null 2>&1 ||
    fail "$label reload to live backend failed"
  wait_proxy "$label" "$port" ||
    fail "$label did not recover after backend came back"
  echo "proxy-suite: $label backend recovery ok ($dead_code -> 200)"
}

start_usher() {
  [ -x "$USHER" ] || fail "usher binary missing at $USHER"
  local conf="$WORK/usher.conf"
  sed -e "s#__CERT__#$WORK/cert.pem#" -e "s#__KEY__#$WORK/key.pem#" \
    "$HERE/proxy/usher.conf" > "$WORK/usher.live.conf"
  make_dead_config "$WORK/usher.live.conf" "$WORK/usher.dead.conf"
  cp "$WORK/usher.live.conf" "$conf"
  local i
  for i in $(seq 1 30); do
    ss -ltn 2>/dev/null | grep -q ':18091 ' || break
    sleep 1
  done
  local upid=""
  for i in $(seq 1 30); do
    "$USHER" 19141 "$conf" "$WORK/usher.snapshot" "$WORK/usher.ready" \
      >"$WORK/usher.log" 2>&1 &
    upid=$!
    sleep 0.5
    if ! kill -0 "$upid" 2>/dev/null; then
      wait "$upid" 2>/dev/null || true
      upid=""
      sleep 2
      continue
    fi
    echo "$upid" > "$WORK/usher.pid"
    if wait_proxy usher 18091; then
      return 0
    fi
    kill -9 "$upid" 2>/dev/null || true
    upid=""
  done
  tail -10 "$WORK/usher.log" >&2 || true
  fail "usher did not start"
}

start_nginx() {
  cp "$HERE/proxy/nginx.conf" "$WORK/nginx.live.conf"
  make_dead_config "$WORK/nginx.live.conf" "$WORK/nginx.dead.conf"
  cp "$WORK/nginx.live.conf" "$WORK/nginx.conf"
  podman rm -f "$nginx_name" >/dev/null 2>&1 || true
  podman run -d --name "$nginx_name" --network host \
    -v "$WORK/nginx.conf:/etc/nginx/nginx.conf:ro" \
    -v "$WORK:/seedweb-proxy:ro" docker.io/library/nginx:alpine >/dev/null ||
    fail "nginx container failed to start"
  wait_proxy nginx 18090 || {
    podman logs "$nginx_name" 2>/dev/null | tail -15 >&2
    fail "nginx did not serve"
  }
}

start_apache() {
  cp "$HERE/proxy/httpd.conf" "$WORK/httpd.live.conf"
  make_dead_config "$WORK/httpd.live.conf" "$WORK/httpd.dead.conf"
  cp "$WORK/httpd.live.conf" "$WORK/httpd.conf"
  podman rm -f "$apache_name" >/dev/null 2>&1 || true
  podman run -d --name "$apache_name" --network host \
    -v "$WORK/httpd.conf:/usr/local/apache2/conf/httpd.conf:ro" \
    -v "$WORK:/seedweb-proxy:ro" docker.io/library/httpd:alpine >/dev/null ||
    fail "Apache container failed to start"
  wait_proxy apache 18092 || {
    podman logs "$apache_name" 2>/dev/null | tail -15 >&2
    fail "Apache httpd did not serve"
  }
}

start_caddy() {
  cp "$HERE/proxy/Caddyfile" "$WORK/Caddyfile.live.conf"
  make_dead_config "$WORK/Caddyfile.live.conf" "$WORK/Caddyfile.dead.conf"
  cp "$WORK/Caddyfile.live.conf" "$WORK/Caddyfile"
  podman rm -f "$caddy_name" >/dev/null 2>&1 || true
  podman run -d --name "$caddy_name" --network host \
    -v "$WORK/Caddyfile:/etc/caddy/Caddyfile:ro" \
    docker.io/library/caddy:2-alpine >/dev/null ||
    fail "Caddy container failed to start"
  wait_proxy caddy 18093 || {
    podman logs "$caddy_name" 2>/dev/null | tail -15 >&2
    fail "Caddy did not serve"
  }
}

start_usher_ipv6() {
  local conf="$WORK/usher6.conf"
  cat > "$conf" <<USHER6
version 2
max_body 65536
listen_addr ::1
route / 127.0.0.1 18181
listen_tls 18095 $WORK/cert.pem $WORK/key.pem
USHER6
  local i upid=""
  for i in $(seq 1 30); do
    "$USHER" 19142 "$conf" "$WORK/usher6.snapshot" "$WORK/usher6.ready" \
      >"$WORK/usher6.log" 2>&1 &
    upid=$!
    sleep 0.5
    if ! kill -0 "$upid" 2>/dev/null; then
      wait "$upid" 2>/dev/null || true
      upid=""
      sleep 2
      continue
    fi
    echo "$upid" > "$WORK/usher6.pid"
    if command curl -sk --max-time 2 --resolve "localhost:18095:[::1]" \
        -o /dev/null "https://localhost:18095/login"; then
      return 0
    fi
    kill -9 "$upid" 2>/dev/null || true
    upid=""
  done
  tail -10 "$WORK/usher6.log" >&2 || true
  fail "usher IPv6 instance did not start"
}

run_choice() { # usher|nginx|apache|caddy
  case "$1" in
    usher)
      start_usher
      scenarios usher 18091 "https://localhost:18091" \
        "kill -HUP $(cat "$WORK/usher.pid")"
      echo "proxy-suite: usher IPv6 trusted-peer instance"
      start_usher_ipv6
      login_ipv6 usher 18095
      kill -9 "$(cat "$WORK/usher6.pid")" 2>/dev/null || true
      rm -f "$WORK/usher6.pid"
      kill -9 "$(cat "$WORK/usher.pid")" 2>/dev/null || true
      rm -f "$WORK/usher.pid" ;;
    nginx)
      start_nginx
      scenarios nginx 18090 "https://localhost:18090" \
        "podman exec $nginx_name nginx -s reload"
      podman rm -f "$nginx_name" >/dev/null 2>&1 || true ;;
    apache)
      start_apache
      scenarios apache 18092 "https://localhost:18092" \
        "podman exec $apache_name sh -c 'kill -USR1 1'"
      podman rm -f "$apache_name" >/dev/null 2>&1 || true ;;
    caddy)
      RESOLVE_ARGS="--resolve localhost:18093:127.0.0.1"
      start_caddy
      scenarios caddy 18093 "https://localhost:18093" \
        "podman exec $caddy_name caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile --address localhost:2021"
      podman rm -f "$caddy_name" >/dev/null 2>&1 || true
      RESOLVE_ARGS="" ;;
  esac
}

run_chain() {
  echo "proxy-suite: chain edge nginx (TLS, IPv6 client) -> inner nginx -> app"
  cat > "$WORK/chain-inner.conf" <<'CHAIN_INNER'
worker_processes 1;
pid /tmp/seedweb-chain-inner.pid;
events { worker_connections 1024; }
http {
  access_log off;
  error_log /dev/stderr warn;
  server {
    listen 127.0.0.2:18096;
    location / {
      proxy_pass http://127.0.0.1:18181;
      proxy_http_version 1.1;
      proxy_bind 127.0.0.2;
      proxy_set_header Host $host;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
      proxy_set_header X-Forwarded-Host $http_x_forwarded_host;
    }
  }
}
CHAIN_INNER
  cat > "$WORK/chain-edge.conf" <<'CHAIN_EDGE'
worker_processes 1;
pid /tmp/seedweb-chain-edge.pid;
events { worker_connections 1024; }
http {
  access_log off;
  error_log /dev/stderr warn;
  server {
    listen 18097 ssl;
    listen [::]:18097 ssl;
    server_name localhost;
    ssl_certificate /seedweb-proxy/cert.pem;
    ssl_certificate_key /seedweb-proxy/key.pem;
    ssl_protocols TLSv1.3;
    client_max_body_size 64k;
    location / {
      proxy_pass http://127.0.0.2:18096;
      proxy_http_version 1.1;
      proxy_set_header Host $host;
      proxy_set_header X-Forwarded-For $remote_addr;
      proxy_set_header X-Forwarded-Proto $scheme;
    }
  }
}
CHAIN_EDGE
  podman rm -f "$chain_inner" "$chain_edge" >/dev/null 2>&1 || true
  podman run -d --name "$chain_inner" --network host \
    -v "$WORK/chain-inner.conf:/etc/nginx/nginx.conf:ro" \
    docker.io/library/nginx:alpine >/dev/null ||
    fail "chain inner nginx did not start"
  podman run -d --name "$chain_edge" --network host \
    -v "$WORK/chain-edge.conf:/etc/nginx/nginx.conf:ro" \
    -v "$WORK:/seedweb-proxy:ro" docker.io/library/nginx:alpine >/dev/null ||
    fail "chain edge nginx did not start"
  local i ready=0
  for i in $(seq 1 40); do
    if command curl -sk --max-time 2 --resolve "localhost:18097:[::1]" \
        -o /dev/null "https://localhost:18097/health/live"; then
      ready=1
      break
    fi
    sleep 0.25
  done
  [ "$ready" = "1" ] || {
    podman logs "$chain_edge" 2>/dev/null | tail -10 >&2 || true
    fail "chain edge did not serve"
  }
  login_ipv6 chain 18097
  podman rm -f "$chain_inner" "$chain_edge" >/dev/null 2>&1 || true
  echo "proxy-chain=edge->inner client=::1 login=303 ok" | tee -a "$RESULT_FILE"
}

# Prepare workspace: certificates (EC P-256 for usher), oversized body, PG,
# auth server, and a bootstrapped account.
echo "proxy-suite: preparing workspace"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -days 2 \
  -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
head -c 70000 /dev/zero | tr '\0' 'a' > "$WORK/big.body"

echo "proxy-suite: building auth server and bootstrap"
"$SEEDC" "$HERE/examples/auth_server/main.sd" "$WORK/auth_server" \
  >/dev/null 2>&1 || fail "auth server build failed"
chmod +x "$WORK/auth_server"
"$SEEDC" "$HERE/examples/auth_server/bootstrap.sd" "$WORK/bootstrap" \
  >/dev/null 2>&1 || fail "bootstrap build failed"
chmod +x "$WORK/bootstrap"

port_free 5432
port_free "$APP_PORT"
port_free 18090; port_free 18091; port_free 18092; port_free 18093
podman rm -f "$PG" >/dev/null 2>&1 || true
podman run -d --name "$PG" -e POSTGRES_USER=seed \
  -e POSTGRES_PASSWORD=seed -e POSTGRES_DB=seed \
  -p 127.0.0.1:5432:5432 "$PG_IMAGE" >/dev/null ||
  fail "PostgreSQL container failed to start"
for i in $(seq 1 90); do
  podman exec "$PG" psql -U seed -d seed -tAc "select 1" >/dev/null 2>&1 &&
    break
  sleep 1
done
podman exec "$PG" psql -U seed -d seed -tAc "select 1" >/dev/null 2>&1 ||
  fail "PostgreSQL container did not become ready"

printf '127.0.0.1:5432:seed:seed:seed\n' > "$WORK/pgpass"
chmod 600 "$WORK/pgpass"
export PGPASSFILE="$WORK/pgpass"
SUITE_PASSWORD="proxy-suite-pass"
CONNINFO="host=127.0.0.1 port=5432 dbname=seed user=seed sslmode=disable connect_timeout=3"

# The auth server listener has no SO_REUSEADDR; a recent run can leave the
# backend port in TIME_WAIT for up to a minute. Retry the bind until ready.
APP_READY=0
for attempt in $(seq 1 75); do
  "$WORK/auth_server" "$APP_PORT" "$CONNINFO" true "127.0.0.1,127.0.0.2" "" \
    16384 65536 5000 30000 >"$WORK/app.log" 2>&1 &
  APP_PID=$!
  sleep 0.5
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
    sleep 1
    continue
  fi
  if wait_http "http://127.0.0.1:$APP_PORT/health/live" 1; then
    APP_READY=1
    break
  fi
  kill -9 "$APP_PID" 2>/dev/null || true
  APP_PID=""
done
[ "$APP_READY" = "1" ] ||
  { tail -10 "$WORK/app.log" >&2; fail "auth server did not start"; }
printf '%s' "$SUITE_PASSWORD" | "$WORK/bootstrap" "$CONNINFO" \
  admin@example.test Admin >/dev/null 2>&1 || {
    tail -10 "$WORK/app.log" >&2
    fail "bootstrap failed"
  }

{
  echo "proxy-suite $(date -Is)"
  echo "scenarios=health login-csrf ipv6 limits reload-inflight load backend-down proxy-chain"
} > "$RESULT_FILE"

case "$ONLY" in
  usher|nginx|apache|caddy) run_choice "$ONLY" ;;
  all)
    run_choice usher
    run_choice nginx
    run_choice apache
    run_choice caddy ;;
  *) echo "usage: $0 [usher|nginx|apache|caddy|all]" >&2; exit 2 ;;
esac
run_chain
echo "proxy-suite: ok ($ONLY) - recorded in $RESULT_FILE"
