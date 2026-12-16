#!/usr/bin/env bash
# Local validation of two generated-project workflows:
#   1. Install upgrade: build release 1, create account + demand data, stop,
#      back up, add a forward migration in release 2, run release 2
#      tools/migrate.sh, switch the current symlink, restart and verify the
#      existing session/demand survive and new schema/route work.
#   2. LLM-assisted change workflow: perform a small documented application
#      change (module route + helper + forward migration), review the diff for
#      scope/secrets/binaries, run tools/build.sh, run seed_web_test --check/
#      compile/run, and verify HTTP behavior/authorization.
#
# Usage: bash tools/upgrade-llm-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEED_LANG="${SEED_LANG:-$WS/seed-lang}"
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
export SEED_LANG SEED_ROOT="${SEED_ROOT:-$SEED_LANG}"
export LC_ALL=C
PG="seedweb-upgrade-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
PORT="${SEEDWEB_UPGRADE_PORT:-8081}"
WORK="$(mktemp -d /tmp/opencode/seedweb-upgrade.XXXXXX)"
SERVICE_HOME="$WORK/service-home"
RESULT_FILE="$HERE/build/upgrade-llm-latest.txt"
APP_PID=""
PASSWORD="upgrade-validation-pass"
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

fail() { echo "upgrade-llm: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

wait_http() { # url attempts
  local url="$1" limit="$2" i
  for i in $(seq 1 "$limit"); do
    curl -s -o /dev/null --max-time 2 "$url" && return 0
    sleep 0.25
  done
  return 1
}

start_app() { # logfile
  local log="$1" attempt i live
  for attempt in $(seq 1 75); do
    "$WORK/current/tools/auth-server.sh" > "$log" 2>&1 &
    APP_PID=$!
    sleep 0.4
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      wait "$APP_PID" 2>/dev/null || true
      APP_PID=""
      sleep 1
      continue
    fi
    live=0
    for i in $(seq 1 20); do
      if curl -s -o /dev/null --max-time 2 \
          "http://127.0.0.1:$PORT/health/live"; then
        live=1
        break
      fi
      sleep 0.25
    done
    if [ "$live" = "1" ]; then return 0; fi
    kill -9 "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
    sleep 0.5
  done
  tail -15 "$log" >&2 || true
  fail "auth server did not become live"
}

stop_app() { # logfile
  local log="$1" i
  kill -TERM "$APP_PID" 2>/dev/null || fail "server was not running"
  for i in $(seq 1 80); do
    kill -0 "$APP_PID" 2>/dev/null || break
    sleep 0.25
  done
  if kill -0 "$APP_PID" 2>/dev/null; then
    fail "auth server did not stop after SIGTERM"
  fi
  wait "$APP_PID" 2>/dev/null
  local code=$?
  APP_PID=""
  [ "$code" -eq 0 ] || fail "auth server exited with $code after SIGTERM"
  grep -q "stopped cleanly" "$log" ||
    { tail -10 "$log" >&2; fail "auth server did not report a clean stop"; }
}

pg_scalar() {
  podman exec "$PG" psql -U seed -d seed -tAc "$1" 2>/dev/null | tr -d '[:space:]'
}

login_admin() { # jar
  local jar="$1" code csrf
  code=$(curl -s --max-time 10 -c "$jar" -o "$WORK/login.html" \
    -w '%{http_code}' "http://127.0.0.1:$PORT/login")
  [ "$code" = "200" ] || fail "GET /login returned $code"
  csrf=$(sed -n "s/.*name=csrf value='\([^']*\)'.*/\1/p" \
    "$WORK/login.html" | head -1)
  [ -n "$csrf" ] || fail "login page has no CSRF token"
  code=$(curl -s --max-time 10 -b "$jar" -c "$jar" -o /dev/null \
    -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=$csrf" \
    --data-urlencode "email=admin@example.test" \
    --data-urlencode "password=$PASSWORD" \
    "http://127.0.0.1:$PORT/login")
  [ "$code" = "303" ] || fail "login returned $code"
}

create_demand() { # jar title
  local jar="$1" title="$2" code csrf
  code=$(curl -s --max-time 10 -b "$jar" -o "$WORK/home.html" \
    -w '%{http_code}' "http://127.0.0.1:$PORT/")
  [ "$code" = "200" ] || fail "GET / returned $code"
  csrf=$(sed -n 's/.*name=csrf value=\([^ >]*\).*/\1/p' "$WORK/home.html" | head -1)
  [ -n "$csrf" ] || fail "home page has no CSRF token"
  code=$(curl -s --max-time 10 -b "$jar" -c "$jar" -o /dev/null \
    -w '%{http_code}' -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "csrf=$csrf" \
    --data-urlencode "title=$title" \
    --data-urlencode "description=workflow validation" \
    "http://127.0.0.1:$PORT/demandas")
  [ "$code" = "303" ] || fail "POST /demandas returned $code"
}

echo "upgrade-llm: starting disposable PostgreSQL"
port_free 5432
port_free "$PORT"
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

echo "upgrade-llm: generating release 1"
bash "$HERE/tools/new-project.sh" "$WORK/release-1" upgrade_demo \
  > "$WORK/new-project.log" 2>&1 ||
  { tail -20 "$WORK/new-project.log" >&2; fail "new-project.sh failed"; }
python3 - "$WORK/release-1/config/identity.env" "$PORT" <<'PY'
import sys
path, port = sys.argv[1:3]
text = open(path).read()
text = text.replace("HTTP_PORT=8081", "HTTP_PORT=" + port)
text = text.replace("PG_DATABASE=seedweb", "PG_DATABASE=seed")
text = text.replace("PG_USER=seedweb_app", "PG_USER=seed")
open(path, "w").write(text)
PY
mkdir -p "$SERVICE_HOME" && chmod 700 "$SERVICE_HOME"
printf '127.0.0.1:5432:seed:seed:seed\n' > "$SERVICE_HOME/.pgpass"
chmod 600 "$SERVICE_HOME/.pgpass"
export PGPASSFILE="$SERVICE_HOME/.pgpass"
ln -sfn "$WORK/release-1" "$WORK/current"

echo "upgrade-llm: building, migrating, bootstrapping release 1"
SEED_LANG="$SEED_LANG" bash "$WORK/release-1/tools/build.sh" \
  > "$WORK/build1.log" 2>&1 ||
  { tail -20 "$WORK/build1.log" >&2; fail "release 1 build failed"; }
"$WORK/release-1/tools/migrate.sh" > "$WORK/migrate1.log" 2>&1 ||
  { tail -20 "$WORK/migrate1.log" >&2; fail "release 1 migrate failed"; }
grep -q "SeedWeb migrations applied" "$WORK/migrate1.log" ||
  fail "release 1 migrate did not apply migrations"
printf '%s' "$PASSWORD" | \
  "$WORK/release-1/tools/auth-bootstrap.sh" admin@example.test Admin \
  > "$WORK/bootstrap.log" 2>&1 ||
  { tail -20 "$WORK/bootstrap.log" >&2; fail "release 1 bootstrap failed"; }

echo "upgrade-llm: creating pre-upgrade data on release 1"
start_app "$WORK/server-1.log"
login_admin "$WORK/jar.txt"
create_demand "$WORK/jar.txt" "Demanda pre-upgrade"
curl -s --max-time 10 -b "$WORK/jar.txt" \
  "http://127.0.0.1:$PORT/demandas" > "$WORK/demands1.html" ||
  fail "release 1 GET /demandas failed"
grep -q "Demanda pre-upgrade" "$WORK/demands1.html" ||
  fail "release 1 demand not visible"
stop_app "$WORK/server-1.log"

V1_SHA=$(pg_scalar "select checksum from seed_migrations where module_key='demand' and version=1")
[ "${#V1_SHA}" = "64" ] || fail "release 1 migration checksum missing"
[ "$(pg_scalar 'select count(*) from seedweb_users')" = "1" ] ||
  fail "unexpected pre-upgrade user count"
[ "$(pg_scalar 'select count(*) from seedweb_demands')" = "1" ] ||
  fail "unexpected pre-upgrade demand count"

echo "upgrade-llm: backing up and preparing release 2 candidate"
podman exec "$PG" pg_dump -U seed -d seed -Fc -f /tmp/upgrade-before.dump ||
  fail "pg_dump failed"
BACKUP_BYTES=$(podman exec "$PG" sh -c 'wc -c < /tmp/upgrade-before.dump' |
  tr -d '[:space:]')
[ "${BACKUP_BYTES:-0}" -gt 0 ] || fail "backup is empty"
cp -a "$WORK/release-1" "$WORK/release-2"
rm -rf "$WORK/release-2/build"

echo "upgrade-llm: applying LLM-assisted workflow change to release 2"
[ -f "$WORK/release-2/docs/CODEMAP.md" ] &&
  [ -f "$WORK/release-2/docs/LLM_WORKFLOW.md" ] ||
  fail "workflow docs missing in generated project"
python3 - "$WORK/release-2" <<'PY'
import os
import sys

root = sys.argv[1]
demands_path = os.path.join(root, "src", "modules", "demands.sd")
text = open(demands_path).read()
old = '''     !web_framework_registry_route_add(ref registry, "demand",
      "GET", "/demandas/export", "demands.export", "demand.read") ||
     !web_framework_registry_route_add(ref registry, "demand",
      "POST", "/demandas", "demands.create", "demand.create") {'''
new = '''     !web_framework_registry_route_add(ref registry, "demand",
      "GET", "/demandas/export", "demands.export", "demand.read") ||
     !web_framework_registry_route_add(ref registry, "demand",
      "GET", "/demandas/summary", "demands.summary", "demand.read") ||
     !web_framework_registry_route_add(ref registry, "demand",
      "POST", "/demandas", "demands.create", "demand.create") {'''
assert old in text
text = text.replace(old, new, 1)
old = '''  return web_modules_postgres_libpq_migration_register(ref module_names,
      ref versions, ref migration_keys, ref statement_starts,
      ref statement_counts, ref statements, "demand", 1,
      "demand-initial", sql);
}'''
new = '''  if !web_modules_postgres_libpq_migration_register(ref module_names,
      ref versions, ref migration_keys, ref statement_starts,
      ref statement_counts, ref statements, "demand", 1,
      "demand-initial", sql) {
    return false;
  }
  let priority_sql = List[string]();
  push(ref priority_sql, "ALTER TABLE seedweb_demands ADD COLUMN priority INTEGER NOT NULL DEFAULT 0");
  return web_modules_postgres_libpq_migration_register(ref module_names,
      ref versions, ref migration_keys, ref statement_starts,
      ref statement_counts, ref statements, "demand", 2,
      "demand-priority", priority_sql);
}'''
assert old in text
text = text.replace(old, new, 1)
text += '''
/// Counts demands for the read-only summary route.
pub fn auth_demands_count(conn: int) -> Result[int, string] {
  let params = List[DbValue]();
  let result = pgf_run(conn, "SELECT COUNT(*) FROM seedweb_demands", params);
  if !db_result_ok(ref result) || db_result_row_count(ref result) != 1 {
    return Result.Err("demand count failed");
  }
  return Result.Ok(db_as_int(db_result_value(ref result, 0, 0)));
}
'''
open(demands_path, "w").write(text)

main_path = os.path.join(root, "src", "main.sd")
text = open(main_path).read()
old = '''      } else if handler == "demands" {'''
new = '''      } else if handler == "demands.summary" {
        match auth_demands_count(db) {
          Result.Ok(count) => {
            content_type = "application/json; charset=utf-8";
            body = "{\\"count\\":" + str(count) + "}";
          }
          Result.Err(error) => {
            status = 503; reason = "Service Unavailable";
            body = "{\\"error\\":\\"unavailable\\"}";
          }
        }
      } else if handler == "demands" {'''
assert text.count(old) == 1
text = text.replace(old, new, 1)
open(main_path, "w").write(text)
PY

diff -rq --exclude=build --exclude=config --exclude=.seed \
  "$WORK/release-1" "$WORK/release-2" > "$WORK/diff.list" 2>&1 || true
CHANGED_FILES=$(sed -n "s#Files $WORK/release-1/\\(.*\\) and .* differ#\\1#p" "$WORK/diff.list" | sort | tr '\n' ',' | sed 's/,$//')
[ "$CHANGED_FILES" = "src/main.sd,src/modules/demands.sd" ] ||
  fail "unexpected review diff scope: $CHANGED_FILES"
diff -ru --exclude=build --exclude=config --exclude=.seed \
  "$WORK/release-1" "$WORK/release-2" > "$WORK/diff.txt" 2>&1 || true
if grep -Eq 'BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|password=|client_secret=' \
    "$WORK/diff.txt"; then
  fail "secrets found in reviewed diff"
fi
if grep -q '^Binary files' "$WORK/diff.txt"; then
  fail "binary file found in reviewed diff"
fi

echo "upgrade-llm: compiling and testing release 2 per LLM_WORKFLOW.md"
SEED_LANG="$SEED_LANG" bash "$WORK/release-2/tools/build.sh" \
  > "$WORK/build2.log" 2>&1 ||
  { tail -25 "$WORK/build2.log" >&2; fail "release 2 build failed"; }
(
  cd "$WORK/release-2" &&
  "$SEEDC" --check tests/seed_web_test.sd &&
  "$SEEDC" tests/seed_web_test.sd build/seed-web-test &&
  chmod +x build/seed-web-test &&
  ./build/seed-web-test
) > "$WORK/tests.log" 2>&1 ||
  { tail -25 "$WORK/tests.log" >&2; fail "seed_web_test check/compile/run failed"; }
grep -q "seed-web routing and authorization tests passed" "$WORK/tests.log" ||
  { cat "$WORK/tests.log" >&2; fail "seed_web_test did not report success"; }

echo "upgrade-llm: running release 2 migrate.sh (forward migration)"
"$WORK/release-2/tools/migrate.sh" > "$WORK/migrate2.log" 2>&1 ||
  { tail -20 "$WORK/migrate2.log" >&2; fail "release 2 migrate failed"; }
grep -q "SeedWeb migrations applied" "$WORK/migrate2.log" ||
  { tail -10 "$WORK/migrate2.log" >&2; fail "release 2 migrate did not apply version 2"; }
V1_SHA_AFTER=$(pg_scalar "select checksum from seed_migrations where module_key='demand' and version=1")
V2_KEY=$(pg_scalar "select migration_key from seed_migrations where module_key='demand' and version=2")
V2_LEN=$(pg_scalar "select length(checksum) from seed_migrations where module_key='demand' and version=2")
[ "$V1_SHA_AFTER" = "$V1_SHA" ] || fail "version 1 checksum changed during upgrade"
[ "$V2_KEY" = "demand-priority" ] && [ "$V2_LEN" = "64" ] ||
  fail "version 2 ledger row missing or unchecksummed"
[ "$(pg_scalar "select count(*) from information_schema.columns where table_name='seedweb_demands' and column_name='priority'")" = "1" ] ||
  fail "priority column not added"
[ "$(pg_scalar "select priority from seedweb_demands where title='Demanda pre-upgrade'")" = "0" ] ||
  fail "pre-upgrade demand lost or missing default priority"
[ "$(pg_scalar 'select count(*) from seedweb_users')" = "1" ] &&
  [ "$(pg_scalar 'select count(*) from seedweb_demands')" = "1" ] ||
  fail "data counts changed during upgrade"

echo "upgrade-llm: switching current symlink to release 2 and restarting"
ln -sfn "$WORK/release-2" "$WORK/current"
[ "$(readlink "$WORK/current")" = "$WORK/release-2" ] ||
  fail "current symlink did not switch"
start_app "$WORK/server-2.log"
LIVE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:$PORT/health/live")
READY=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:$PORT/health/ready")
[ "$LIVE" = "200" ] && [ "$READY" = "200" ] ||
  fail "release 2 health live=$LIVE ready=$READY"
# Existing session cookie from release 1 must keep working.
DEMANDS2=$(curl -s -o "$WORK/demands2.html" -w '%{http_code}' --max-time 10 \
  -b "$WORK/jar.txt" "http://127.0.0.1:$PORT/demandas")
[ "$DEMANDS2" = "200" ] || fail "old session failed after upgrade ($DEMANDS2)"
grep -q "Demanda pre-upgrade" "$WORK/demands2.html" ||
  fail "pre-upgrade demand not listed after upgrade"
GUEST_SUMMARY=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
  "http://127.0.0.1:$PORT/demandas/summary")
[ "$GUEST_SUMMARY" = "401" ] || fail "guest summary returned $GUEST_SUMMARY"
SUMMARY1=$(curl -s --max-time 10 -b "$WORK/jar.txt" \
  "http://127.0.0.1:$PORT/demandas/summary")
[ "$SUMMARY1" = '{"count":1}' ] || fail "summary after upgrade: $SUMMARY1"
create_demand "$WORK/jar.txt" "Demanda pos-upgrade"
SUMMARY2=$(curl -s --max-time 10 -b "$WORK/jar.txt" \
  "http://127.0.0.1:$PORT/demandas/summary")
[ "$SUMMARY2" = '{"count":2}' ] || fail "summary after new write: $SUMMARY2"
curl -s --max-time 10 -b "$WORK/jar.txt" \
  "http://127.0.0.1:$PORT/demandas" > "$WORK/demands3.html" ||
  fail "release 2 GET /demandas failed"
grep -q "Demanda pre-upgrade" "$WORK/demands3.html" &&
  grep -q "Demanda pos-upgrade" "$WORK/demands3.html" ||
  fail "new release demand listing incomplete"
stop_app "$WORK/server-2.log"

{
  echo "upgrade-llm $(date -Is)"
  echo "install_upgrade=ok release1_data_users:1_demands:1 release2_forward_migration=demand-priority"
  echo "backup=pg_dump_bytes=$BACKUP_BYTES before_upgrade=1"
  echo "migrate=v1_checksum_preserved=1 v2_checksum_len=$V2_LEN"
  echo "data_preserved=users:1 demands:1 old_session_cookie=200 pre_upgrade_demand_listed=1"
  echo "switch=current_symlink_release2 health=live:$LIVE/ready:$READY"
  echo "new_route=summary_guest:$GUEST_SUMMARY summary_before:$SUMMARY1 summary_after_write:$SUMMARY2"
  echo "shutdown=clean"
  echo "llm_workflow=ok docs=CODEMAP.md+LLM_WORKFLOW.md"
  echo "change_scope=$CHANGED_FILES diff_reviewed=yes secrets=no binaries=no vendored_edits=no"
  echo "build=tools/build.sh_ok tests=seed_web_test_check_compile_run_ok"
  echo "integration=old_route_200 new_route_200 new_write_303 auth_required=401"
  echo "acceptance=human_review_required"
  echo "result=ok"
} | tee "$RESULT_FILE"
echo "upgrade-llm: ok (recorded in $RESULT_FILE)"
