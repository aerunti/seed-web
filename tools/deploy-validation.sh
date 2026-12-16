#!/usr/bin/env bash
# End-to-end validation of the generated SeedWeb deployment path (Phase 0).
#
# Creates a fresh project with tools/new-project.sh, then exercises the
# generated scripts against a disposable Podman PostgreSQL container:
#   tools/build.sh, tools/migrate.sh, tools/auth-bootstrap.sh,
#   tools/auth-server.sh, /health/live, /health/ready, /login,
#   backup (pg_dump) + restore into a recovery database,
#   graceful SIGTERM shutdown, and restarting the generated server against
#   the restored database.
#
# Usage: bash tools/deploy-validation.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEED_LANG="${SEED_LANG:-$WS/seed-lang}"
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
export SEED_LANG SEED_ROOT="${SEED_ROOT:-$SEED_LANG}"
PG="seedweb-deploy-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
WORK="$(mktemp -d /tmp/opencode/seedweb-deploy.XXXXXX)"
PROJECT="$WORK/project"
SERVICE_HOME="$WORK/service-home"
RESULT_FILE="$HERE/build/deploy-validation-latest.txt"
APP_PID=""
BOOTSTRAP_PASSWORD="deploy-validation-pass"
mkdir -p "$HERE/build"

cleanup() {
  if [ -n "$APP_PID" ]; then
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  if [ -f "$WORK/server.pid" ]; then
    kill -9 "$(cat "$WORK/server.pid" 2>/dev/null)" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "deploy-validation: FAIL - $*" >&2; exit 1; }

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

start_app() { # label port logfile
  local label="$1" port="$2" log="$3"
  local attempt i
  # The generated listener has no SO_REUSEADDR; a recent validation run can
  # leave the configured port in TIME_WAIT for up to a minute. Retry the bind.
  for attempt in $(seq 1 75); do
    "$PROJECT/tools/auth-server.sh" > "$log" 2>&1 &
    APP_PID=$!
    echo "$APP_PID" > "$WORK/server.pid"
    sleep 0.4
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      wait "$APP_PID" 2>/dev/null || true
      APP_PID=""
      rm -f "$WORK/server.pid"
      sleep 1
      continue
    fi
    local live=0
    for i in $(seq 1 20); do
      if curl -s -o /dev/null --max-time 2 \
          "http://127.0.0.1:$port/health/live"; then
        live=1
        break
      fi
      sleep 0.25
    done
    if [ "$live" = "1" ]; then
      return 0
    fi
    kill -9 "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
    rm -f "$WORK/server.pid"
    sleep 0.5
  done
  tail -15 "$log" >&2 || true
  fail "$label auth server did not become live"
}

stop_app() { # label logfile
  local label="$1" log="$2" i
  kill -TERM "$APP_PID"
  for i in $(seq 1 80); do
    kill -0 "$APP_PID" 2>/dev/null || break
    sleep 0.25
  done
  if kill -0 "$APP_PID" 2>/dev/null; then
    fail "$label auth server did not stop after SIGTERM"
  fi
  wait "$APP_PID" 2>/dev/null
  local code=$?
  APP_PID=""
  rm -f "$WORK/server.pid"
  [ "$code" -eq 0 ] || fail "$label auth server exited with $code after SIGTERM"
  grep -q "stopped cleanly" "$log" ||
    { tail -10 "$log" >&2; fail "$label auth server did not report a clean stop"; }
}

echo "deploy-validation: starting disposable PostgreSQL"
port_free 5432
port_free 8081
port_free 8082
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

echo "deploy-validation: generating clean project"
bash "$HERE/tools/new-project.sh" "$PROJECT" deploy_demo \
  > "$WORK/new-project.log" 2>&1 ||
  { tail -20 "$WORK/new-project.log" >&2; fail "new-project.sh failed"; }
[ -x "$PROJECT/tools/build.sh" ] || fail "generated tools/build.sh missing"
[ -f "$PROJECT/deploy/proxy/usher.conf" ] ||
  fail "generated proxy configs missing"

echo "deploy-validation: running tools/build.sh"
SEED_LANG="$SEED_LANG" bash "$PROJECT/tools/build.sh" \
  > "$WORK/build.log" 2>&1 ||
  { tail -20 "$WORK/build.log" >&2; fail "generated tools/build.sh failed"; }
for bin in build/deploy_demo build/auth-bootstrap build/auth-link-identity build/route-params; do
  [ -x "$PROJECT/$bin" ] || fail "build did not produce executable $bin"
done

# Use the disposable PostgreSQL seed role/database and a service-account
# .pgpass; libpq reads it through PGPASSFILE/HOME.
mkdir -p "$SERVICE_HOME"
chmod 700 "$SERVICE_HOME"
printf '127.0.0.1:5432:seed:seed:seed\n127.0.0.1:5432:seed_recovery:seed:seed\n' \
  > "$SERVICE_HOME/.pgpass"
chmod 600 "$SERVICE_HOME/.pgpass"
python3 - "$PROJECT/config/identity.env" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
text = text.replace("PG_DATABASE=seedweb", "PG_DATABASE=seed")
text = text.replace("PG_USER=seedweb_app", "PG_USER=seed")
open(path, "w").write(text)
PY
grep -q '^PG_DATABASE=seed$' "$PROJECT/config/identity.env" &&
  grep -q '^PG_USER=seed$' "$PROJECT/config/identity.env" ||
  fail "identity.env override failed"
# libpq reads .pgpass through PGPASSFILE. Do not change HOME: rootless Podman
# resolves container storage relative to HOME and podman exec would lose the
# disposable container started above.
export PGPASSFILE="$SERVICE_HOME/.pgpass"

echo "deploy-validation: running tools/migrate.sh"
"$PROJECT/tools/migrate.sh" > "$WORK/migrate.log" 2>&1 ||
  { tail -20 "$WORK/migrate.log" >&2; fail "generated tools/migrate.sh failed"; }
grep -q "SeedWeb migrations applied" "$WORK/migrate.log" ||
  { tail -5 "$WORK/migrate.log" >&2; fail "migrate.sh did not apply schemas"; }
TABLES=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select count(*) from information_schema.tables where table_schema='public'")
[ "${TABLES:-0}" -ge 3 ] || fail "migrations did not create expected tables ($TABLES)"

echo "deploy-validation: running tools/auth-bootstrap.sh"
printf '%s' "$BOOTSTRAP_PASSWORD" | \
  "$PROJECT/tools/auth-bootstrap.sh" admin@example.test Admin \
  > "$WORK/bootstrap.log" 2>&1 ||
  { tail -20 "$WORK/bootstrap.log" >&2; fail "generated auth-bootstrap.sh failed"; }
grep -q "created account admin@example.test" "$WORK/bootstrap.log" ||
  { tail -5 "$WORK/bootstrap.log" >&2; fail "bootstrap account not reported"; }
BOOTSTRAP_EMAIL=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select email from seedweb_users where email = 'admin@example.test'")
[ "$BOOTSTRAP_EMAIL" = "admin@example.test" ] ||
  fail "bootstrap user missing from PostgreSQL ($BOOTSTRAP_EMAIL)"

echo "deploy-validation: starting tools/auth-server.sh"
start_app primary 8081 "$WORK/server-primary.log"
LIVE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8081/health/live")
READY=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8081/health/ready")
LOGIN=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8081/login")
[ "$LIVE" = "200" ] || fail "primary /health/live returned $LIVE"
[ "$READY" = "200" ] || fail "primary /health/ready returned $READY"
[ "$LOGIN" = "200" ] || fail "primary /login returned $LOGIN"
echo "deploy-validation: primary live=$LIVE ready=$READY login=$LOGIN"

echo "deploy-validation: backup and restore drill"
podman exec "$PG" pg_dump -U seed -d seed -Fc -f /tmp/deploy-validation.dump ||
  fail "pg_dump failed"
podman exec "$PG" psql -U seed -d postgres -q -c \
  "create database seed_recovery" || fail "could not create recovery database"
podman exec "$PG" pg_restore -U seed -d seed_recovery --no-owner \
  /tmp/deploy-validation.dump || fail "pg_restore failed"
ORIG_USERS=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select count(*) from seedweb_users")
REC_USERS=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
  "select count(*) from seedweb_users")
ORIG_LEDGER=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select count(*) from seed_migrations")
REC_LEDGER=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
  "select count(*) from seed_migrations")
REC_EMAIL=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
  "select email from seedweb_users where email = 'admin@example.test'")
[ "$ORIG_USERS" = "$REC_USERS" ] && [ "$ORIG_USERS" -ge 1 ] ||
  fail "restored user count mismatch ($ORIG_USERS vs $REC_USERS)"
[ "$ORIG_LEDGER" = "$REC_LEDGER" ] && [ "$ORIG_LEDGER" -ge 1 ] ||
  fail "restored migration ledger mismatch ($ORIG_LEDGER vs $REC_LEDGER)"
[ "$REC_EMAIL" = "admin@example.test" ] ||
  fail "restored account email mismatch ($REC_EMAIL)"

echo "deploy-validation: graceful SIGTERM shutdown"
stop_app primary "$WORK/server-primary.log"

# Point the generated server at the restored database on a fresh port and
# prove it serves readiness and the login route from the restored copy.
python3 - "$PROJECT/config/identity.env" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
text = text.replace("PG_DATABASE=seed", "PG_DATABASE=seed_recovery")
text = text.replace("HTTP_PORT=8081", "HTTP_PORT=8082")
open(path, "w").write(text)
PY
grep -q '^PG_DATABASE=seed_recovery$' "$PROJECT/config/identity.env" ||
  fail "recovery identity.env override failed"

echo "deploy-validation: starting server against restored database"
start_app recovery 8082 "$WORK/server-recovery.log"
REC_LIVE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8082/health/live")
REC_READY=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8082/health/ready")
REC_LOGIN=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:8082/login")
[ "$REC_LIVE" = "200" ] || fail "recovery /health/live returned $REC_LIVE"
[ "$REC_READY" = "200" ] || fail "recovery /health/ready returned $REC_READY"
[ "$REC_LOGIN" = "200" ] || fail "recovery /login returned $REC_LOGIN"
echo "deploy-validation: recovery live=$REC_LIVE ready=$REC_READY login=$REC_LOGIN"
stop_app recovery "$WORK/server-recovery.log"

{
  echo "deploy-validation $(date -Is)"
  echo "generator=new-project.sh deploy_demo"
  echo "build=tools/build.sh ok"
  echo "migrate=tools/migrate.sh tables=$TABLES"
  echo "bootstrap=tools/auth-bootstrap.sh email=$BOOTSTRAP_EMAIL"
  echo "primary=live:$LIVE ready:$READY login:$LOGIN shutdown:clean"
  echo "backup=pg_dump pg_restore users=$REC_USERS ledger=$REC_LEDGER email=$REC_EMAIL"
  echo "recovery=live:$REC_LIVE ready:$REC_READY login:$REC_LOGIN shutdown:clean"
} | tee "$RESULT_FILE"
echo "deploy-validation: ok (recorded in $RESULT_FILE)"
