#!/usr/bin/env bash
# HTTP hardening check: configurable header/body/read/write limits, slow-client
# timeout enforcement, and large streamed response (>1 MiB) through the
# framework chunked API and authenticated /demandas/export route.
#
# Starts the reference auth server with non-default limits against disposable
# Podman PostgreSQL:
#   header limit 4096 B, body limit 2048 B, read timeout 600 ms,
#   write timeout 5000 ms.
#
# Usage: bash tools/http-hardening-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-hardening-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
APP_PORT="${SEEDWEB_HARDENING_PORT:-18287}"
WORK="$(mktemp -d /tmp/opencode/seedweb-hardening.XXXXXX)"
RESULT_FILE="$HERE/build/http-hardening-latest.txt"
APP_PID=""
PASSWORD="hardening-pass"
mkdir -p "$HERE/build"

cleanup() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1 || true
  if [ "${SEEDWEB_KEEP_WORK:-0}" = "1" ]; then
    echo "http-hardening: kept workdir $WORK" >&2
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

fail() { echo "http-hardening: FAIL - $*" >&2; exit 1; }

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

start_app() { # logfile
  local log="$1" attempt i
  for attempt in $(seq 1 75); do
    "$WORK/auth_server" "$APP_PORT" "$CONNINFO" false "" "" \
      4096 2048 600 5000 > "$log" 2>&1 &
    APP_PID=$!
    sleep 0.4
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      wait "$APP_PID" 2>/dev/null || true
      APP_PID=""
      sleep 1
      continue
    fi
    if wait_http "http://127.0.0.1:$APP_PORT/health/live" 1; then
      return 0
    fi
    kill -9 "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
    sleep 0.5
  done
  tail -10 "$log" >&2 || true
  fail "auth server did not start"
}

echo "http-hardening: starting disposable PostgreSQL"
port_free 5432
port_free "$APP_PORT"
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

echo "http-hardening: building auth server and bootstrap"
"$SEEDC" "$HERE/examples/auth_server/main.sd" "$WORK/auth_server" \
  >/dev/null 2>&1 || fail "auth server build failed"
chmod +x "$WORK/auth_server"
"$SEEDC" "$HERE/examples/auth_server/bootstrap.sd" "$WORK/bootstrap" \
  >/dev/null 2>&1 || fail "bootstrap build failed"
chmod +x "$WORK/bootstrap"

echo "http-hardening: invalid configured limits must be refused"
if "$WORK/auth_server" 18288 "$CONNINFO" false "" "" \
    70000 65536 5000 30000 > "$WORK/invalid-limits.log" 2>&1; then
  fail "invalid max header limit was accepted"
fi
grep -q "HTTP limits exceed supported ranges" "$WORK/invalid-limits.log" ||
  { cat "$WORK/invalid-limits.log" >&2; fail "invalid limit refusal message missing"; }

echo "http-hardening: starting auth server with custom limits"
start_app "$WORK/server.log"
printf '%s' "$PASSWORD" | "$WORK/bootstrap" "$CONNINFO" \
  admin@example.test Admin >/dev/null 2>&1 ||
  { tail -10 "$WORK/server.log" >&2; fail "bootstrap failed"; }

# Seed >1.5 MiB of demand data for the streamed CSV export.
podman exec "$PG" psql -U seed -d seed -q -c \
  "INSERT INTO seedweb_demands (title, description, created_by, created_at) SELECT 'row-' || g, repeat('x', 5000), (SELECT id FROM seedweb_users WHERE email='admin@example.test' ORDER BY id LIMIT 1), 1000 + g FROM generate_series(1, 300) g;" ||
  fail "seeding demands failed"

echo "http-hardening: oversized header against 4096-byte limit"
HEADER_CODE=$(curl -s --max-time 10 -o /dev/null -w '%{http_code}' \
  -H "X-Oversized: $(printf 'a%.0s' $(seq 1 5000))" \
  "http://127.0.0.1:$APP_PORT/health/live")
case "$HEADER_CODE" in
  400|413|431|000) ;;
  *) fail "oversized header returned $HEADER_CODE (expected rejection)" ;;
esac
echo "http-hardening: oversized header rejected ($HEADER_CODE)"

echo "http-hardening: oversized body against 2048-byte limit"
BIG_BODY="$WORK/big.body"
head -c 4096 /dev/zero | tr '\0' 'a' > "$BIG_BODY"
BODY_CODE=$(curl -s --max-time 10 -o /dev/null -w '%{http_code}' \
  -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary @"$BIG_BODY" "http://127.0.0.1:$APP_PORT/login")
case "$BODY_CODE" in
  400|413|000) ;;
  *) fail "oversized body returned $BODY_CODE (expected rejection)" ;;
esac
echo "http-hardening: oversized body rejected ($BODY_CODE)"

echo "http-hardening: slow client must hit the 600 ms read timeout"
TIMEOUT_MS=$(python3 - "$APP_PORT" <<'PY'
import socket, sys, time
port = int(sys.argv[1])
s = socket.create_connection(("127.0.0.1", port), timeout=5)
s.sendall(b"GET /health/live HTTP/1.1\r\nHost: localhost\r\n")
started = time.monotonic()
s.settimeout(4)
data = b""
try:
    while True:
        chunk = s.recv(4096)
        if not chunk:
            break
        data += chunk
        if b"\r\n\r\n" in data:
            break
except (socket.timeout, TimeoutError):
    print("timeout")
    sys.exit(1)
finally:
    elapsed = int((time.monotonic() - started) * 1000)
    s.close()
print(elapsed)
PY
) || fail "slow client was not timed out within 4 s"
[ "$TIMEOUT_MS" -ge 200 ] && [ "$TIMEOUT_MS" -le 3500 ] ||
  fail "slow client timeout elapsed ${TIMEOUT_MS}ms outside expected range"
echo "http-hardening: slow client closed after ${TIMEOUT_MS}ms"

code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
  "http://127.0.0.1:$APP_PORT/health/live")
[ "$code" = "200" ] || fail "server unhealthy after timeout ($code)"

echo "http-hardening: login and authenticated streamed export"
JAR="$WORK/jar.txt"
curl -s --max-time 10 -c "$JAR" -o "$WORK/login.html" \
  "http://127.0.0.1:$APP_PORT/login" ||
  fail "GET /login failed"
CSRF=$(sed -n "s/.*name=csrf value='\\([^']*\\)'.*/\\1/p" "$WORK/login.html" | head -1)
[ -n "$CSRF" ] || fail "login page has no CSRF token"
LOGIN_CODE=$(curl -s --max-time 10 -b "$JAR" -c "$JAR" -o /dev/null \
  -w '%{http_code}' -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrf=$CSRF" \
  --data-urlencode "email=admin@example.test" \
  --data-urlencode "password=$PASSWORD" \
  "http://127.0.0.1:$APP_PORT/login")
[ "$LOGIN_CODE" = "303" ] || fail "login returned $LOGIN_CODE"
STREAM_CODE=$(curl -s --max-time 20 -b "$JAR" -D "$WORK/export.headers" \
  -o "$WORK/export.csv" -w '%{http_code}' \
  "http://127.0.0.1:$APP_PORT/demandas/export")
[ "$STREAM_CODE" = "200" ] || fail "export returned $STREAM_CODE"
grep -qi '^transfer-encoding: chunked' "$WORK/export.headers" ||
  fail "export response is not chunked"
if grep -qi '^content-length:' "$WORK/export.headers"; then
  fail "chunked export unexpectedly sent Content-Length"
fi
EXPORT_BYTES=$(wc -c < "$WORK/export.csv")
[ "$EXPORT_BYTES" -gt 1048576 ] ||
  fail "streamed export is not larger than 1 MiB ($EXPORT_BYTES bytes)"
EXPORT_LINES=$(wc -l < "$WORK/export.csv")
[ "$EXPORT_LINES" -ge 301 ] ||
  fail "streamed export row count too small ($EXPORT_LINES lines)"
head -1 "$WORK/export.csv" | grep -q '^id,title,description$' ||
  fail "streamed export header mismatch"
curl -s -o /dev/null --max-time 5 "http://127.0.0.1:$APP_PORT/health/live" ||
  fail "server unhealthy after streaming"
echo "http-hardening: streamed export bytes=$EXPORT_BYTES lines=$EXPORT_LINES chunked=yes"

{
  echo "http-hardening $(date -Is)"
  echo "limit_invalid=rejected"
  echo "oversized_header_code=$HEADER_CODE"
  echo "oversized_body_code=$BODY_CODE"
  echo "request_timeout_ms=600 elapsed_ms=$TIMEOUT_MS"
  echo "stream_status=200 transfer_encoding=chunked content_length=absent"
  echo "stream_bytes=$EXPORT_BYTES stream_lines=$EXPORT_LINES"
  echo "live_after=200"
} | tee "$RESULT_FILE"
echo "http-hardening: ok (recorded in $RESULT_FILE)"
