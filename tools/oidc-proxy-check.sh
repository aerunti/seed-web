#!/usr/bin/env bash
# End-to-end OIDC/SSO check through the real HTTP auth server behind each
# reference proxy (usher, nginx, Apache httpd, Caddy) with the disposable
# local HTTPS provider fixture.
#
# For each proxy: configure redirect_uri to that proxy's callback, start a
# fresh auth server on a per-proxy port, bootstrap+link an account, then run
# the browser flow: GET /auth/oidc/start (302 to fixture) -> GET /authorize
# (302 to callback) -> GET /auth/oidc/callback through the proxy (303, secure
# session cookie) -> signed-in home (200 with logout form). Replaying the same
# callback state must be refused (400).
#
# Usage: bash tools/oidc-proxy-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
USHER="${USHER:-$WS/build23/usher-bench}"
PG="seedweb-oidc-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
FIXTURE_PORT=18470
WORK="$(mktemp -d /tmp/opencode/seedweb-oidc-proxy.XXXXXX)"
RESULT_FILE="$HERE/build/oidc-proxy-latest.txt"
FIXTURE_PID=""
APP_PID=""
PASSWORD="oidc-sso-pass"
mkdir -p "$HERE/build"

nginx_name="seedweb-oidc-nginx"
apache_name="seedweb-oidc-apache"
caddy_name="seedweb-oidc-caddy"
PROXY_PORTS="18090 18091 18092 18093"

cleanup() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  if [ -f "$WORK/usher.pid" ]; then
    kill -9 "$(cat "$WORK/usher.pid")" 2>/dev/null || true
  fi
  if [ -n "$FIXTURE_PID" ]; then
    kill "$FIXTURE_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" "$nginx_name" "$apache_name" "$caddy_name" \
      >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "oidc-proxy: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

header_location() { # headers-file
  awk 'BEGIN { IGNORECASE=1 }
       /^location:/ { sub(/^[^:]*: */, ""); sub(/\r$/, ""); print; exit }' "$1"
}

pcurl() { # port args...
  local port="$1"; shift
  curl -sk --resolve "localhost:$port:127.0.0.1" --max-time 15 "$@"
}

start_app() { # label port oidc-config logfile
  local label="$1" port="$2" oidc_conf="$3" log="$4" i
  SSL_CERT_FILE="$WORK/fixture/ca.pem" PGPASSFILE="$WORK/pgpass" \
    "$WORK/auth_server" "$port" "$CONNINFO" true "127.0.0.1" \
    "$oidc_conf" 16384 65536 5000 30000 > "$log" 2>&1 &
  APP_PID=$!
  for i in $(seq 1 80); do
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      wait "$APP_PID" 2>/dev/null || true
      APP_PID=""
      tail -15 "$log" >&2 || true
      fail "$label auth server exited during startup"
    fi
    if curl -s -o /dev/null --max-time 2 \
        "http://127.0.0.1:$port/health/live"; then
      return 0
    fi
    sleep 0.25
  done
  tail -15 "$log" >&2 || true
  fail "$label auth server did not become live"
}

stop_app() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
  fi
}

wait_proxy_health() { # port
  local port="$1" i
  for i in $(seq 1 60); do
    if [ "$(pcurl "$port" -o /dev/null -w '%{http_code}' \
        "https://localhost:$port/health/live" 2>/dev/null)" = "200" ]; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

run_sso() { # label port
  local label="$1" port="$2"
  local base="https://localhost:$port"
  local code location callback replay
  code=$(pcurl "$port" -D "$WORK/$label-start.hdr" -o /dev/null \
    -w '%{http_code}' "$base/auth/oidc/start")
  [ "$code" = "302" ] || fail "$label OIDC start returned $code"
  location=$(header_location "$WORK/$label-start.hdr")
  case "$location" in
    "https://localhost:$FIXTURE_PORT/authorize?"*) ;;
    *) fail "$label OIDC start location unexpected: $location" ;;
  esac
  code=$(curl -sk --resolve "localhost:$FIXTURE_PORT:127.0.0.1" --max-time 10 \
    -D "$WORK/$label-authorize.hdr" -o /dev/null -w '%{http_code}' "$location")
  [ "$code" = "302" ] || fail "$label fixture authorize returned $code"
  callback=$(header_location "$WORK/$label-authorize.hdr")
  case "$callback" in
    "$base/auth/oidc/callback?"*) ;;
    *) fail "$label fixture callback location unexpected: $callback" ;;
  esac
  local jar="$WORK/$label-jar.txt"
  code=$(pcurl "$port" -c "$jar" -b "$jar" -D "$WORK/$label-callback.hdr" \
    -o /dev/null -w '%{http_code}' "$callback")
  [ "$code" = "303" ] || fail "$label OIDC callback returned $code"
  grep -i '^set-cookie:' "$WORK/$label-callback.hdr" |
    grep -qi 'seedweb_session=.*secure' ||
    fail "$label OIDC callback did not set a Secure session cookie"
  code=$(pcurl "$port" -b "$jar" -o "$WORK/$label-home.html" \
    -w '%{http_code}' "$base/")
  [ "$code" = "200" ] || fail "$label signed-in home returned $code"
  grep -q 'Sair' "$WORK/$label-home.html" ||
    fail "$label OIDC session did not reach signed-in home"
  replay=$(pcurl "$port" -o /dev/null -w '%{http_code}' "$callback")
  [ "$replay" = "400" ] ||
    fail "$label replayed callback state returned $replay (expected 400)"
  echo "proxy=$label oidc_start=302 authorize=302 callback=303 home=200 replay=$replay" |
    tee -a "$RESULT_FILE"
}

run_proxy_case() { # label index
  local label="$1" index="$2"
  local app_port=$((18300 + index))
  local proxy_port="" oidc_conf="$WORK/oidc-$label.env"
  case "$label" in
    usher) proxy_port=18091 ;;
    nginx) proxy_port=18090 ;;
    apache) proxy_port=18092 ;;
    caddy) proxy_port=18093 ;;
  esac
  cat > "$oidc_conf" <<EOF
metadata_url=https://localhost:$FIXTURE_PORT/.well-known/openid-configuration
issuer=https://localhost:$FIXTURE_PORT
identity_mode=issuer_subject
client_id=web-app
client_secret=web-secret
redirect_uri=https://localhost:$proxy_port/auth/oidc/callback
scopes=openid profile email
EOF
  start_app "$label" "$app_port" "$oidc_conf" "$WORK/app-$label.log"
  case "$label" in
    usher)
      sed -e "s#__CERT__#$WORK/cert.pem#" -e "s#__KEY__#$WORK/key.pem#" \
        -e "s/18181/$app_port/" "$HERE/proxy/usher.conf" > "$WORK/usher.conf"
      "$USHER" 19141 "$WORK/usher.conf" "$WORK/usher.snapshot" \
        "$WORK/usher.ready" > "$WORK/usher.log" 2>&1 &
      echo $! > "$WORK/usher.pid"
      ;;
    nginx)
      sed -e "s/18181/$app_port/" "$HERE/proxy/nginx.conf" > "$WORK/nginx.conf"
      podman rm -f "$nginx_name" >/dev/null 2>&1 || true
      podman run -d --name "$nginx_name" --network host \
        -v "$WORK/nginx.conf:/etc/nginx/nginx.conf:ro" \
        -v "$WORK:/seedweb-proxy:ro" docker.io/library/nginx:alpine >/dev/null ||
        fail "nginx did not start"
      ;;
    apache)
      sed -e "s/18181/$app_port/" "$HERE/proxy/httpd.conf" > "$WORK/httpd.conf"
      podman rm -f "$apache_name" >/dev/null 2>&1 || true
      podman run -d --name "$apache_name" --network host \
        -v "$WORK/httpd.conf:/usr/local/apache2/conf/httpd.conf:ro" \
        -v "$WORK:/seedweb-proxy:ro" docker.io/library/httpd:alpine >/dev/null ||
        fail "apache did not start"
      ;;
    caddy)
      sed -e "s/18181/$app_port/" "$HERE/proxy/Caddyfile" > "$WORK/Caddyfile"
      podman rm -f "$caddy_name" >/dev/null 2>&1 || true
      podman run -d --name "$caddy_name" --network host \
        -v "$WORK/Caddyfile:/etc/caddy/Caddyfile:ro" \
        docker.io/library/caddy:2-alpine >/dev/null ||
        fail "caddy did not start"
      ;;
  esac
  wait_proxy_health "$proxy_port" || {
    case "$label" in
      usher) tail -10 "$WORK/usher.log" >&2 || true ;;
      nginx) podman logs "$nginx_name" 2>/dev/null | tail -10 >&2 || true ;;
      apache) podman logs "$apache_name" 2>/dev/null | tail -10 >&2 || true ;;
      caddy) podman logs "$caddy_name" 2>/dev/null | tail -10 >&2 || true ;;
    esac
    fail "$label did not serve OIDC flow"
  }
  run_sso "$label" "$proxy_port"
  stop_app
  case "$label" in
    usher)
      kill -9 "$(cat "$WORK/usher.pid")" 2>/dev/null || true
      wait "$(cat "$WORK/usher.pid")" 2>/dev/null || true
      rm -f "$WORK/usher.pid" ;;
    nginx) podman rm -f "$nginx_name" >/dev/null 2>&1 || true ;;
    apache) podman rm -f "$apache_name" >/dev/null 2>&1 || true ;;
    caddy) podman rm -f "$caddy_name" >/dev/null 2>&1 || true ;;
  esac
  sleep 0.3
}

port_free 5432
port_free "$FIXTURE_PORT"
for p in $PROXY_PORTS; do port_free "$p"; done
for p in 18300 18301 18302 18303; do port_free "$p"; done

echo "oidc-proxy: starting OIDC fixture and PostgreSQL"
python3 "$HERE/tools/oidc_fixture.py" "$WORK/fixture" "$FIXTURE_PORT" \
  "web-app" "sub-linked" > "$WORK/fixture.log" 2>&1 &
FIXTURE_PID=$!
READY=0
for i in $(seq 1 60); do
  if [ -f "$WORK/fixture/ca.pem" ] &&
     curl -sk -o /dev/null --max-time 1 \
       "https://127.0.0.1:$FIXTURE_PORT/.well-known/openid-configuration"; then
    READY=1
    break
  fi
  sleep 0.25
done
[ "$READY" = "1" ] || {
  cat "$WORK/fixture.log" >&2 || true
  fail "OIDC fixture did not become ready"
}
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
CONNINFO="host=127.0.0.1 port=5432 dbname=seed user=seed sslmode=disable connect_timeout=3"

echo "oidc-proxy: building auth server, bootstrap, identity-link, certificate"
"$SEEDC" "$HERE/examples/auth_server/main.sd" "$WORK/auth_server" \
  >/dev/null 2>&1 || fail "auth server build failed"
"$SEEDC" "$HERE/examples/auth_server/bootstrap.sd" "$WORK/bootstrap" \
  >/dev/null 2>&1 || fail "bootstrap build failed"
"$SEEDC" "$HERE/examples/auth_server/link_identity.sd" "$WORK/link_identity" \
  >/dev/null 2>&1 || fail "identity-link build failed"
chmod +x "$WORK/auth_server" "$WORK/bootstrap" "$WORK/link_identity"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -days 2 \
  -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
printf '%s' "$PASSWORD" | "$WORK/bootstrap" "$CONNINFO" \
  admin@example.test Admin >/dev/null 2>&1 || fail "bootstrap failed"
"$WORK/link_identity" "$CONNINFO" admin@example.test issuer_subject \
  "https://localhost:$FIXTURE_PORT" "sub-linked" >/dev/null 2>&1 ||
  fail "identity link failed"

{
  echo "oidc-proxy $(date -Is)"
  echo "fixture=https://localhost:$FIXTURE_PORT subject=sub-linked"
} > "$RESULT_FILE"

run_proxy_case nginx 0
run_proxy_case usher 1
run_proxy_case apache 2
run_proxy_case caddy 3

echo "oidc-proxy: ok (recorded in $RESULT_FILE)"
