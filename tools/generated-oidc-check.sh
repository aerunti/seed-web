#!/usr/bin/env bash
# Generated-starter OIDC end-to-end check:
# new-project.sh -> PostgreSQL -> local OIDC fixture -> generated auth-server
# wrapper behind the generated deploy/proxy/nginx.conf config.
#
# Verifies linked-account SSO (start 302 -> provider authorize 302 -> callback
# through generated nginx 303 with Secure session cookie -> signed-in home 200),
# state replay refusal (400), and unlinked-identity denial (403, no session).
#
# Usage: bash tools/generated-oidc-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEED_LANG="${SEED_LANG:-$WS/seed-lang}"
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
export SEED_LANG SEED_ROOT="${SEED_ROOT:-$SEED_LANG}"
PG="seedweb-genoidc-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
NGINX_NAME="seedweb-genoidc-nginx"
FIXTURE_PORT=18470
APP_PORT=18420
PROXY_PORT=8443
WORK="$(mktemp -d /tmp/opencode/seedweb-genoidc.XXXXXX)"
PROJECT="$WORK/project"
RESULT_FILE="$HERE/build/generated-oidc-latest.txt"
FIXTURE_PID=""
APP_PID=""
PASSWORD="gen-oidc-pass"
mkdir -p "$HERE/build"

cleanup() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  if [ -n "$FIXTURE_PID" ]; then
    kill "$FIXTURE_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" "$NGINX_NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "generated-oidc: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

header_location() {
  awk 'BEGIN { IGNORECASE=1 }
       /^location:/ { sub(/^[^:]*: */, ""); sub(/\r$/, ""); print; exit }' "$1"
}

pcurl() { # curl args with localhost forced to IPv4 loopback
  curl -sk --resolve "localhost:$PROXY_PORT:127.0.0.1" --max-time 15 "$@"
}

wait_http() { # url expected-count
  local url="$1" limit="$2" i
  for i in $(seq 1 "$limit"); do
    curl -s -o /dev/null --max-time 2 "$url" && return 0
    sleep 0.25
  done
  return 1
}

echo "generated-oidc: starting fixture and PostgreSQL"
port_free 5432
port_free "$FIXTURE_PORT"
port_free "$PROXY_PORT"
port_free "$APP_PORT"
python3 "$HERE/tools/oidc_fixture.py" "$WORK/fixture" "$FIXTURE_PORT" \
  "web-app" "sub-linked" > "$WORK/fixture.log" 2>&1 &
FIXTURE_PID=$!
READY=0
for i in $(seq 1 60); do
  if [ -f "$WORK/fixture/ca.pem" ] &&
     curl -sk --resolve "localhost:$FIXTURE_PORT:127.0.0.1" -o /dev/null \
       --max-time 1 \
       "https://localhost:$FIXTURE_PORT/.well-known/openid-configuration"; then
    READY=1
    break
  fi
  sleep 0.25
done
[ "$READY" = "1" ] || {
  cat "$WORK/fixture.log" >&2 || true
  fail "OIDC fixture did not become ready"
}
podman rm -f "$PG" "$NGINX_NAME" >/dev/null 2>&1 || true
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

echo "generated-oidc: generating clean project"
bash "$HERE/tools/new-project.sh" "$PROJECT" gen_oidc \
  > "$WORK/new-project.log" 2>&1 ||
  { tail -20 "$WORK/new-project.log" >&2; fail "new-project.sh failed"; }
[ -x "$PROJECT/tools/auth-server.sh" ] ||
  fail "generated tools/auth-server.sh missing"
[ -x "$PROJECT/build/gen_oidc" ] || fail "generated binary missing"
[ -f "$PROJECT/deploy/proxy/nginx.conf" ] ||
  fail "generated deploy/proxy/nginx.conf missing"

python3 - "$PROJECT" "$APP_PORT" "$PROXY_PORT" <<'PY'
import os, sys
project, app_port, proxy_port = sys.argv[1:4]
env_path = os.path.join(project, "config", "identity.env")
text = open(env_path).read()
def line_replace(text, key, value):
    lines = []
    found = False
    for line in text.splitlines():
        if line.startswith(key + "="):
            lines.append(key + "=" + value)
            found = True
        else:
            lines.append(line)
    if not found:
        lines.append(key + "=" + value)
    return "\n".join(lines) + "\n"
text = line_replace(text, "HTTP_PORT", app_port)
text = line_replace(text, "PG_DATABASE", "seed")
text = line_replace(text, "PG_USER", "seed")
text = line_replace(text, "COOKIE_SECURE", "true")
text = line_replace(text, "TRUSTED_PROXIES", "127.0.0.1")
text = line_replace(text, "TRUSTED_PROXY_IPV4", "")
text = line_replace(text, "OIDC_CONFIG_FILE", "config/oidc.env")
open(env_path, "w").write(text)
oidc_path = os.path.join(project, "config", "oidc.env")
open(oidc_path, "w").write(
    "metadata_url=https://localhost:%d/.well-known/openid-configuration\n"
    "issuer=https://localhost:%d\n"
    "identity_mode=issuer_subject\n"
    "client_id=web-app\n"
    "client_secret=web-secret\n"
    "redirect_uri=https://localhost:%d/auth/oidc/callback\n"
    "scopes=openid profile email\n" % (
        int(os.environ.get("FIXTURE_PORT", "18470")),
        int(os.environ.get("FIXTURE_PORT", "18470")), int(proxy_port)))
PY
grep -q "^HTTP_PORT=$APP_PORT$" "$PROJECT/config/identity.env" &&
  grep -q "^TRUSTED_PROXIES=127.0.0.1$" "$PROJECT/config/identity.env" &&
  grep -q "^OIDC_CONFIG_FILE=config/oidc.env$" "$PROJECT/config/identity.env" ||
  fail "generated identity.env override failed"

export PGPASSFILE="$WORK/pgpass"
echo "generated-oidc: migrating, bootstrapping, linking identity"
"$PROJECT/tools/migrate.sh" > "$WORK/migrate.log" 2>&1 ||
  { tail -15 "$WORK/migrate.log" >&2; fail "generated migrate failed"; }
printf '%s' "$PASSWORD" | "$PROJECT/tools/auth-bootstrap.sh" \
  admin@example.test Admin > "$WORK/bootstrap.log" 2>&1 ||
  { tail -15 "$WORK/bootstrap.log" >&2; fail "generated bootstrap failed"; }
"$PROJECT/tools/auth-link-identity.sh" admin@example.test issuer_subject \
  "https://localhost:$FIXTURE_PORT" "sub-linked" > "$WORK/link.log" 2>&1 ||
  { tail -15 "$WORK/link.log" >&2; fail "generated identity link failed"; }

echo "generated-oidc: starting generated auth-server wrapper and proxy"
SSL_CERT_FILE="$WORK/fixture/ca.pem" PGPASSFILE="$WORK/pgpass" \
  "$PROJECT/tools/auth-server.sh" > "$WORK/server.log" 2>&1 &
APP_PID=$!
if ! wait_http "http://127.0.0.1:$APP_PORT/health/live" 80; then
  tail -20 "$WORK/server.log" >&2 || true
  fail "generated auth server did not become live"
fi
mkdir -p "$WORK/tls"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$WORK/tls/key.pem" -out "$WORK/tls/cert.pem" -days 2 \
  -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
sed "s#127.0.0.1:8081#127.0.0.1:$APP_PORT#g" \
  "$PROJECT/deploy/proxy/nginx.conf" > "$WORK/nginx.conf"
podman run -d --name "$NGINX_NAME" --network host \
  -v "$WORK/nginx.conf:/etc/nginx/nginx.conf:ro" \
  -v "$WORK/tls:/etc/seedweb/tls:ro" docker.io/library/nginx:alpine \
  >/dev/null || fail "generated nginx config container failed to start"
READY=0
for i in $(seq 1 60); do
  if [ "$(pcurl -o /dev/null -w '%{http_code}' \
      "https://localhost:$PROXY_PORT/health/live" 2>/dev/null)" = "200" ]; then
    READY=1
    break
  fi
  sleep 0.25
done
[ "$READY" = "1" ] || {
  podman logs "$NGINX_NAME" 2>/dev/null | tail -15 >&2 || true
  tail -15 "$WORK/server.log" >&2 || true
  fail "generated proxy config did not serve"
}
JAR="$WORK/jar.txt"

echo "generated-oidc: linked account SSO through generated proxy"
code=$(pcurl -D "$WORK/start.hdr" -o /dev/null -w '%{http_code}' \
  "https://localhost:$PROXY_PORT/auth/oidc/start")
[ "$code" = "302" ] || fail "linked OIDC start returned $code"
location=$(header_location "$WORK/start.hdr")
case "$location" in
  "https://localhost:$FIXTURE_PORT/authorize?"*) ;;
  *) fail "linked OIDC start location unexpected: $location" ;;
esac
code=$(curl -sk --resolve "localhost:$FIXTURE_PORT:127.0.0.1" --max-time 10 \
  -D "$WORK/authorize.hdr" -o /dev/null -w '%{http_code}' "$location")
[ "$code" = "302" ] || fail "fixture authorize returned $code"
callback=$(header_location "$WORK/authorize.hdr")
case "$callback" in
  "https://localhost:$PROXY_PORT/auth/oidc/callback?"*) ;;
  *) fail "fixture callback location unexpected: $callback" ;;
esac
code=$(pcurl -c "$JAR" -b "$JAR" -D "$WORK/callback.hdr" -o /dev/null \
  -w '%{http_code}' "$callback")
[ "$code" = "303" ] || fail "linked OIDC callback returned $code"
grep -i '^set-cookie:' "$WORK/callback.hdr" |
  grep -qi 'seedweb_session=.*secure' ||
  fail "linked OIDC callback did not set Secure session cookie"
code=$(pcurl -b "$JAR" -o "$WORK/home.html" -w '%{http_code}' \
  "https://localhost:$PROXY_PORT/")
[ "$code" = "200" ] || fail "linked signed-in home returned $code"
grep -q 'Sair' "$WORK/home.html" || fail "linked session did not reach home"
replay=$(pcurl -o /dev/null -w '%{http_code}' "$callback")
[ "$replay" = "400" ] || fail "replayed state returned $replay (expected 400)"

echo "generated-oidc: unlinked identity denial"
curl -sk --resolve "localhost:$FIXTURE_PORT:127.0.0.1" --max-time 10 \
  -o "$WORK/control.json" -w '%{http_code}' \
  "https://localhost:$FIXTURE_PORT/control/subject?subject=sub-unlinked" |
  grep -q '^200$' || fail "fixture subject switch failed"
code=$(pcurl -D "$WORK/u-start.hdr" -o /dev/null -w '%{http_code}' \
  "https://localhost:$PROXY_PORT/auth/oidc/start")
[ "$code" = "302" ] || fail "unlinked OIDC start returned $code"
location=$(header_location "$WORK/u-start.hdr")
code=$(curl -sk --resolve "localhost:$FIXTURE_PORT:127.0.0.1" --max-time 10 \
  -D "$WORK/u-authorize.hdr" -o /dev/null -w '%{http_code}' "$location")
[ "$code" = "302" ] || fail "unlinked fixture authorize returned $code"
u_callback=$(header_location "$WORK/u-authorize.hdr")
code=$(pcurl -D "$WORK/u-callback.hdr" -o "$WORK/u-callback.body" \
  -w '%{http_code}' "$u_callback")
[ "$code" = "403" ] || fail "unlinked callback returned $code (expected 403)"
grep -q "not linked" "$WORK/u-callback.body" ||
  fail "unlinked callback denial body missing"
if grep -qi '^set-cookie:.*seedweb_session=' "$WORK/u-callback.hdr"; then
  fail "unlinked callback issued a session cookie"
fi
code=$(pcurl -o "$WORK/u-home.html" -w '%{http_code}' \
  "https://localhost:$PROXY_PORT/")
[ "$code" = "200" ] || fail "guest home after unlinked denial returned $code"
grep -q 'Entrar' "$WORK/u-home.html" ||
  fail "unlinked denial altered guest home"

{
  echo "generated-oidc $(date -Is)"
  echo "generator=new-project.sh gen_oidc proxy=generated-nginx"
  echo "linked=start:302 authorize:302 callback:303 home:200 secure_cookie=yes"
  echo "replay=$replay"
  echo "unlinked_callback=403 denied_body=yes session_cookie=no guest_home=200"
  echo "result=ok"
} | tee "$RESULT_FILE"
echo "generated-oidc: ok (recorded in $RESULT_FILE)"
