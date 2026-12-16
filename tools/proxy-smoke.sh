#!/usr/bin/env bash
# SeedWeb reverse-proxy smoke test (Phase 3 of the gap plan).
#
# Builds the hello example, serves it on loopback :18181 (fresh instance per
# proxy because the example caps at ten requests), and verifies through
# usher, nginx, Apache httpd, and Caddy that:
#   GET /          -> 200 with the SeedWeb home page
#   GET /demandas  -> 403 for an unauthenticated guest (RBAC intact)
#
# Usage: bash tools/proxy-smoke.sh [usher|nginx|apache|caddy|all]
set -euo pipefail

ONLY="${1:-all}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
USHER="${USHER:-$WS/build23/usher-bench}"
BACKEND_PORT=18181
WORK="$(mktemp -d /tmp/opencode/seedweb-proxy.XXXXXX)"
HELLO_PID=""

nginx_name="seedweb-proxy-nginx"
apache_name="seedweb-proxy-apache"
caddy_name="seedweb-proxy-caddy"

cleanup() {
  [ -n "$HELLO_PID" ] && kill "$HELLO_PID" 2>/dev/null || true
  command -v podman >/dev/null 2>&1 || return 0
  podman rm -f "$nginx_name" "$apache_name" "$caddy_name" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

start_hello() {
  # The example listener has no SO_REUSEADDR; a just-killed instance can
  # leave the backend port in TIME_WAIT for up to a minute. Retry the bind.
  local attempt
  for attempt in $(seq 1 35); do
    "$WORK/hello" "$BACKEND_PORT" >"$WORK/hello.log" 2>&1 &
    HELLO_PID=$!
    sleep 0.4
    if ! kill -0 "$HELLO_PID" 2>/dev/null; then
      wait "$HELLO_PID" 2>/dev/null || true
      HELLO_PID=""
      sleep 2
      continue
    fi
    if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$BACKEND_PORT/"; then
      return 0
    fi
    sleep 0.5
  done
  echo "error: hello example did not start" >&2
  cat "$WORK/hello.log" >&2 || true
  return 1
}

stop_hello() {
  [ -n "$HELLO_PID" ] && kill "$HELLO_PID" 2>/dev/null || true
  wait "$HELLO_PID" 2>/dev/null || true
  HELLO_PID=""
}

check_proxy() { # label base-url
  local label="$1" base="$2" body code
  body=$(curl -sk --max-time 10 "$base/")
  case "$body" in
    *"SeedWeb funcionando"*) ;;
    *) echo "error: $label GET / did not return the home page: $body" >&2; return 1 ;;
  esac
  code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "$base/demandas")
  if [ "$code" != "403" ]; then
    echo "error: $label GET /demandas expected 403, got $code" >&2
    return 1
  fi
  echo "proxy-smoke: $label ok"
}

test_usher() {
  [ -x "$USHER" ] || { echo "error: usher binary missing at $USHER" >&2; return 1; }
  sed -e "s#__CERT__#$WORK/cert.pem#" -e "s#__KEY__#$WORK/key.pem#" \
    "$HERE/proxy/usher.conf" > "$WORK/usher.conf"
  start_hello
  local upid=""
  local ready=0
  local attempt
  for attempt in $(seq 1 35); do
    "$USHER" 19141 "$WORK/usher.conf" "$WORK/snap.txt" "$WORK/ready.txt" \
      >"$WORK/usher.log" 2>&1 &
    upid=$!
    sleep 0.4
    if ! kill -0 "$upid" 2>/dev/null; then
      wait "$upid" 2>/dev/null || true
      upid=""
      sleep 2
      continue
    fi
    if curl -sk -o /dev/null --max-time 2 "https://127.0.0.1:18091/"; then
      ready=1
      break
    fi
    sleep 0.5
  done
  if [ "$ready" != 1 ]; then
    echo "error: usher did not start" >&2; cat "$WORK/usher.log" >&2 || true
    [ -n "$upid" ] && kill "$upid" 2>/dev/null || true; stop_hello; return 1
  fi
  check_proxy usher "https://127.0.0.1:18091"
  local rc=$?
  [ -n "$upid" ] && kill "$upid" 2>/dev/null || true
  stop_hello
  return $rc
}

test_container() { # label name image port-maps... config-mounts...
  local label="$1" name="$2" image="$3"; shift 3
  start_hello
  podman rm -f "$name" >/dev/null 2>&1 || true
  podman run -d --name "$name" "$@" "$image" >/dev/null
  sleep 2
  local rc=0
  case "$label" in
    nginx) check_proxy nginx "https://127.0.0.1:18090" || rc=$? ;;
    apache) check_proxy apache "https://127.0.0.1:18092" || rc=$? ;;
    caddy) check_proxy caddy "https://localhost:18093" || rc=$? ;;
  esac
  if [ "$rc" != 0 ]; then
    echo "error: $label container log:" >&2
    podman logs "$name" 2>/dev/null | tail -20 >&2 || true
  fi
  podman rm -f "$name" >/dev/null 2>&1 || true
  stop_hello
  return $rc
}

echo "proxy-smoke: building hello example"
"$SEEDC" "$HERE/examples/hello/main.sd" "$WORK/hello" >/dev/null
chmod +x "$WORK/hello"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -days 2 \
  -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1

case "$ONLY" in
  usher)
    test_usher ;;
  nginx)
    test_container nginx "$nginx_name" docker.io/library/nginx:alpine \
      --network host \
      -v "$HERE/proxy/nginx.conf:/etc/nginx/nginx.conf:ro" \
      -v "$WORK:/seedweb-proxy:ro" ;;
  apache)
    test_container apache "$apache_name" docker.io/library/httpd:alpine \
      --network host \
      -v "$HERE/proxy/httpd.conf:/usr/local/apache2/conf/httpd.conf:ro" \
      -v "$WORK:/seedweb-proxy:ro" ;;
  caddy)
    test_container caddy "$caddy_name" docker.io/library/caddy:2-alpine \
      --network host \
      -v "$HERE/proxy/Caddyfile:/etc/caddy/Caddyfile:ro" ;;
  all)
    test_usher
    test_container nginx "$nginx_name" docker.io/library/nginx:alpine \
      --network host \
      -v "$HERE/proxy/nginx.conf:/etc/nginx/nginx.conf:ro" \
      -v "$WORK:/seedweb-proxy:ro"
    test_container apache "$apache_name" docker.io/library/httpd:alpine \
      --network host \
      -v "$HERE/proxy/httpd.conf:/usr/local/apache2/conf/httpd.conf:ro" \
      -v "$WORK:/seedweb-proxy:ro"
    test_container caddy "$caddy_name" docker.io/library/caddy:2-alpine \
      --network host \
      -v "$HERE/proxy/Caddyfile:/etc/caddy/Caddyfile:ro" ;;
  *) echo "usage: $0 [usher|nginx|apache|caddy|all]" >&2; exit 2 ;;
esac
echo "proxy-smoke: ok ($ONLY)"
