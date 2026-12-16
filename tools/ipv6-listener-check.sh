#!/usr/bin/env bash
# Direct IPv6 listener check: optional HTTP_LISTEN_IPV6 modes. `true` binds
# only IPv6 loopback (accepts direct IPv6 clients and matches a canonical IPv6
# TRUSTED_PROXIES entry); `dual` binds both 127.0.0.1 and ::1 in one process
# and serves signed-in requests on each.
#
# Usage: bash tools/ipv6-listener-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-ipv6-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
APP_PORT="${SEEDWEB_IPV6_PORT:-18296}"
WORK="$(mktemp -d /tmp/opencode/seedweb-ipv6.XXXXXX)"
RESULT_FILE="$HERE/build/ipv6-listener-latest.txt"
APP_PID=""
PASSWORD="ipv6-pass"
mkdir -p "$HERE/build"

cleanup() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "ipv6-listener: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

v6_curl() { # path [curl args...]
  local path="$1"; shift
  curl --noproxy '*' -g -6 -s --max-time 10 "$@" "http://[::1]:$APP_PORT$path"
}

echo "ipv6-listener: starting disposable PostgreSQL"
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

echo "ipv6-listener: building auth server and bootstrap"
"$SEEDC" "$HERE/examples/auth_server/main.sd" "$WORK/auth_server" \
  >/dev/null 2>&1 || fail "auth server build failed"
chmod +x "$WORK/auth_server"
"$SEEDC" "$HERE/examples/auth_server/bootstrap.sd" "$WORK/bootstrap" \
  >/dev/null 2>&1 || fail "bootstrap build failed"
chmod +x "$WORK/bootstrap"

echo "ipv6-listener: invalid flag must be refused"
if "$WORK/auth_server" 18297 "$CONNINFO" false "" "" \
    16384 65536 5000 30000 maybe > "$WORK/invalid.log" 2>&1; then
  fail "invalid HTTP_LISTEN_IPV6 flag accepted"
fi
grep -q "HTTP_LISTEN_IPV6 must be false, true, or dual" "$WORK/invalid.log" ||
  { cat "$WORK/invalid.log" >&2; fail "invalid flag refusal message missing"; }

echo "ipv6-listener: starting server with IPv6 listener and trusted peer ::1"
"$WORK/auth_server" "$APP_PORT" "$CONNINFO" false "::1" "" \
  16384 65536 5000 30000 true > "$WORK/server.log" 2>&1 &
APP_PID=$!
READY=0
for i in $(seq 1 60); do
  if v6_curl /health/live -o /dev/null -w '%{http_code}' | grep -q '^200$'; then
    READY=1
    break
  fi
  sleep 0.25
done
if [ "$READY" != "1" ]; then
  tail -10 "$WORK/server.log" >&2 || true
  fail "auth server did not serve on ::1"
fi
printf '%s' "$PASSWORD" | "$WORK/bootstrap" "$CONNINFO" \
  admin@example.test Admin >/dev/null 2>&1 ||
  { tail -10 "$WORK/server.log" >&2; fail "bootstrap failed"; }

# The direct peer is ::1 (trusted proxy IPv6). Without XFF, login must be
# rejected by the trusted-proxy client-key rule (503); with a forwarded client
# it succeeds, proving ::1 matched TRUSTED_PROXIES.
JAR="$WORK/jar.txt"
v6_curl /login -c "$JAR" -o "$WORK/login.html" >/dev/null ||
  fail "IPv6 GET /login failed"
CSRF=$(sed -n "s/.*name=csrf value='\\([^']*\\)'.*/\\1/p" "$WORK/login.html" | head -1)
[ -n "$CSRF" ] || fail "IPv6 login page has no CSRF token"
NO_XFF_CODE=$(v6_curl /login -b "$JAR" -c "$JAR" -o /dev/null \
  -w '%{http_code}' -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrf=$CSRF" \
  --data-urlencode "email=admin@example.test" \
  --data-urlencode "password=$PASSWORD")
[ "$NO_XFF_CODE" = "503" ] ||
  fail "trusted IPv6 peer without XFF returned $NO_XFF_CODE (expected 503)"
# Fresh CSRF cookie/body for the successful attempt.
v6_curl /login -c "$JAR" -o "$WORK/login2.html" >/dev/null ||
  fail "IPv6 GET /login (second) failed"
CSRF=$(sed -n "s/.*name=csrf value='\\([^']*\\)'.*/\\1/p" "$WORK/login2.html" | head -1)
LOGIN_CODE=$(v6_curl /login -b "$JAR" -c "$JAR" -o /dev/null \
  -w '%{http_code}' -X POST -H 'X-Forwarded-For: 203.0.113.9' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrf=$CSRF" \
  --data-urlencode "email=admin@example.test" \
  --data-urlencode "password=$PASSWORD")
[ "$LOGIN_CODE" = "303" ] ||
  fail "trusted IPv6 peer with forwarded client returned $LOGIN_CODE"
HOME_CODE=$(v6_curl / -b "$JAR" -o "$WORK/home.html" -w '%{http_code}')
[ "$HOME_CODE" = "200" ] || fail "signed-in IPv6 home returned $HOME_CODE"
grep -q 'Sair' "$WORK/home.html" || fail "IPv6 session did not sign in"
# IPv4 loopback must not be bound in IPv6-only mode.
V4_CODE=$(curl --noproxy '*' -s --max-time 3 -o /dev/null -w '%{http_code}' \
  "http://127.0.0.1:$APP_PORT/health/live" || true)
[ "$V4_CODE" = "000" ] || fail "IPv4 listener unexpectedly active in IPv6 mode ($V4_CODE)"
LISTEN_ADDR=$(ss -ltn 2>/dev/null | awk -v p=":$APP_PORT" '$4 ~ p {print $4}' | head -1)
printf '%s\n' "$LISTEN_ADDR" | grep -q '^\[::1\]' ||
  fail "server did not bind IPv6 loopback ($LISTEN_ADDR)"
echo "ipv6-listener: bound=$LISTEN_ADDR peer=::1 login=303 home=200 ipv4=closed"

echo "ipv6-listener: restarting in dual-stack mode (IPv4 + IPv6 loopback)"
kill -9 "$APP_PID" 2>/dev/null || true
wait "$APP_PID" 2>/dev/null || true
APP_PID=""
for i in $(seq 1 40); do
  ss -ltn 2>/dev/null | grep -q ":$APP_PORT " || break
  sleep 0.1
done
"$WORK/auth_server" "$APP_PORT" "$CONNINFO" false "127.0.0.1,::1" "" \
  16384 65536 5000 30000 dual > "$WORK/server-dual.log" 2>&1 &
APP_PID=$!
DUAL_READY=0
for i in $(seq 1 60); do
  V4_LIVE=$(curl --noproxy '*' -s --max-time 2 -o /dev/null \
    -w '%{http_code}' "http://127.0.0.1:$APP_PORT/health/live" || true)
  V6_LIVE=$(v6_curl /health/live -o /dev/null -w '%{http_code}' 2>/dev/null || true)
  if [ "$V4_LIVE" = "200" ] && [ "$V6_LIVE" = "200" ]; then
    DUAL_READY=1
    break
  fi
  sleep 0.25
done
if [ "$DUAL_READY" != "1" ]; then
  tail -10 "$WORK/server-dual.log" >&2 || true
  fail "dual-stack server did not serve on both loopbacks"
fi
DUAL_ADDRS=$(ss -ltn 2>/dev/null | awk -v p=":$APP_PORT" '$4 ~ p {print $4}' | sort | paste -sd, -)
printf '%s\n' "$DUAL_ADDRS" | grep -q "127.0.0.1:$APP_PORT" ||
  fail "dual mode did not bind IPv4 loopback ($DUAL_ADDRS)"
printf '%s\n' "$DUAL_ADDRS" | grep -q "\[::1\]:$APP_PORT" ||
  fail "dual mode did not bind IPv6 loopback ($DUAL_ADDRS)"

# IPv6 login through the dual listener.
V6JAR="$WORK/dual-v6-jar.txt"
v6_curl /login -c "$V6JAR" -o "$WORK/dual-v6-login.html" >/dev/null ||
  fail "dual IPv6 GET /login failed"
V6CSRF=$(sed -n "s/.*name=csrf value='\([^']*\)'.*/\1/p" "$WORK/dual-v6-login.html" | head -1)
[ -n "$V6CSRF" ] || fail "dual IPv6 login page has no CSRF token"
V6_LOGIN=$(v6_curl /login -b "$V6JAR" -c "$V6JAR" -o /dev/null \
  -w '%{http_code}' -X POST -H 'X-Forwarded-For: 203.0.113.11' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrf=$V6CSRF" \
  --data-urlencode "email=admin@example.test" \
  --data-urlencode "password=$PASSWORD")
[ "$V6_LOGIN" = "303" ] || fail "dual IPv6 login returned $V6_LOGIN"
V6_HOME=$(v6_curl / -b "$V6JAR" -o "$WORK/dual-v6-home.html" -w '%{http_code}')
[ "$V6_HOME" = "200" ] || fail "dual IPv6 home returned $V6_HOME"
grep -q 'Sair' "$WORK/dual-v6-home.html" || fail "dual IPv6 home not signed in"

# IPv4 login through the dual listener.
V4JAR="$WORK/dual-v4-jar.txt"
curl --noproxy '*' -s --max-time 10 -c "$V4JAR" \
  -o "$WORK/dual-v4-login.html" "http://127.0.0.1:$APP_PORT/login" ||
  fail "dual IPv4 GET /login failed"
V4CSRF=$(sed -n "s/.*name=csrf value='\([^']*\)'.*/\1/p" "$WORK/dual-v4-login.html" | head -1)
[ -n "$V4CSRF" ] || fail "dual IPv4 login page has no CSRF token"
V4_LOGIN=$(curl --noproxy '*' -s --max-time 10 -b "$V4JAR" -c "$V4JAR" \
  -o /dev/null -w '%{http_code}' -X POST \
  -H 'X-Forwarded-For: 203.0.113.12' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrf=$V4CSRF" \
  --data-urlencode "email=admin@example.test" \
  --data-urlencode "password=$PASSWORD" "http://127.0.0.1:$APP_PORT/login")
[ "$V4_LOGIN" = "303" ] || fail "dual IPv4 login returned $V4_LOGIN"
V4_HOME=$(curl --noproxy '*' -s --max-time 10 -b "$V4JAR" \
  -o "$WORK/dual-v4-home.html" -w '%{http_code}' \
  "http://127.0.0.1:$APP_PORT/")
[ "$V4_HOME" = "200" ] || fail "dual IPv4 home returned $V4_HOME"
grep -q 'Sair' "$WORK/dual-v4-home.html" || fail "dual IPv4 home not signed in"
echo "ipv6-listener: dual $DUAL_ADDRS ipv4=303/200 ipv6=303/200"

{
  echo "ipv6-listener $(date -Is)"
  echo "listen_addr=$LISTEN_ADDR"
  echo "trusted_proxy_peer=::1"
  echo "no_xff_login_code=$NO_XFF_CODE"
  echo "forwarded_login_code=$LOGIN_CODE home_code=$HOME_CODE"
  echo "ipv4_loopback_code=$V4_CODE"
  echo "dual_listen_addrs=$DUAL_ADDRS"
  echo "dual_ipv4_login=$V4_LOGIN dual_ipv4_home=$V4_HOME"
  echo "dual_ipv6_login=$V6_LOGIN dual_ipv6_home=$V6_HOME"
} | tee "$RESULT_FILE"
echo "ipv6-listener: ok (recorded in $RESULT_FILE)"
