#!/usr/bin/env bash
# Multi-database integration harness for SeedWeb (Phase 0 of the gap plan).
#
# Runs the seed-libs driver suites against disposable rootless Podman
# containers (PostgreSQL, MySQL/MariaDB) and a local SQLite database.
# The driver tests silently skip their live sections when no server answers
# on the standard loopback port, so this harness gates on real readiness
# (pg_isready / mysqladmin ping) before running them: a green run here means
# the live path actually executed.
#
# Usage: bash tools/db-integration.sh [sqlite|postgres|mysql|all]
set -euo pipefail

ONLY="${1:-all}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG_CONTAINER="${SEEDWEB_TEST_PG_CONTAINER:-seedweb-test-pg}"
MY_CONTAINER="${SEEDWEB_TEST_MYSQL_CONTAINER:-seedweb-test-mysql}"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
MY_IMAGE="${SEEDWEB_TEST_MYSQL_IMAGE:-docker.io/library/mysql:8.0}"
HERE_TOOLS="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d /tmp/opencode/seedweb-dbtest.XXXXXX)"
OIDC_WORK="$(mktemp -d /tmp/opencode/seedweb-oidc.XXXXXX)"
OIDC_BIN="$WORK/oidc-e2e"
OIDC_FIXTURE_PID=""

cleanup() {
  if [ -n "$OIDC_FIXTURE_PID" ]; then
    kill "$OIDC_FIXTURE_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG_CONTAINER" "$MY_CONTAINER" >/dev/null 2>&1 || true
  rm -rf "$WORK" "$OIDC_WORK"
}
trap cleanup EXIT

build_run() { # name source
  local name="$1" src="$2"
  echo "== $name: building $src"
  "$SEEDC" "$src" "$WORK/$name" >/dev/null
  chmod +x "$WORK/$name"
  echo "== $name: running"
  timeout 180 "$WORK/$name"
  echo "== $name: ok"
}

port_free() { # port
  ! ss -ltn 2>/dev/null | grep -q ":$1 " || {
    echo "error: loopback port $1 is already in use; the driver suites" >&2
    echo "       connect to 127.0.0.1:$1, so stop the owning service first." >&2
    return 1
  }
}

wait_pg() {
  for _ in $(seq 1 90); do
    if podman exec "$PG_CONTAINER" psql -U seed -d seed -tAc "select 1" \
        >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "error: PostgreSQL container did not become ready" >&2
  podman logs "$PG_CONTAINER" 2>/dev/null | tail -20 >&2 || true
  return 1
}

wait_mysql() {
  for _ in $(seq 1 120); do
    if podman exec "$MY_CONTAINER" mysqladmin ping -h127.0.0.1 -useed -pseed \
        >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "error: MySQL container did not become ready" >&2
  podman logs "$MY_CONTAINER" 2>/dev/null | tail -20 >&2 || true
  return 1
}

run_oidc_e2e() {
  echo "== oidc e2e: running"
  SSL_CERT_FILE="$OIDC_WORK/fixture/ca.pem" timeout 180 "$OIDC_BIN" \
    "https://localhost:18470" "web-app" "web-secret"
  echo "== oidc e2e: ok"
}

run_sqlite() {
  build_run sqlite "$WS/seed-libs/sqlite/tests/sqlite_test.sd"
  build_run persist "$WS/seed-libs/persist/tests/persist_test.sd"
  build_run web_auth_persist "$WS/seed-libs/web_auth/tests/web_auth_persist_test.sd"
  build_run web_modules_persist "$WS/seed-libs/web_framework/tests/web_modules_persist_test.sd"
  run_oidc_e2e
}

run_postgres() {
  port_free 5432
  podman rm -f "$PG_CONTAINER" >/dev/null 2>&1 || true
  podman run -d --name "$PG_CONTAINER" \
    -e POSTGRES_USER=seed -e POSTGRES_PASSWORD=seed -e POSTGRES_DB=seed \
    -p 127.0.0.1:5432:5432 "$PG_IMAGE" >/dev/null
  wait_pg
  build_run postgres "$WS/seed-libs/postgres/tests/postgres_test.sd"
  build_run persist "$WS/seed-libs/persist/tests/persist_test.sd"
  build_run web_auth_persist "$WS/seed-libs/web_auth/tests/web_auth_persist_test.sd"
  build_run web_modules_persist "$WS/seed-libs/web_framework/tests/web_modules_persist_test.sd"
  run_oidc_e2e
  podman rm -f "$PG_CONTAINER" >/dev/null 2>&1 || true
}

run_mysql() {
  port_free 3306
  podman rm -f "$MY_CONTAINER" >/dev/null 2>&1 || true
  podman run -d --name "$MY_CONTAINER" \
    -e MYSQL_ROOT_PASSWORD=rootseed -e MYSQL_DATABASE=seed \
    -e MYSQL_USER=seed -e MYSQL_PASSWORD=seed \
    -p 127.0.0.1:3306:3306 "$MY_IMAGE" >/dev/null
  wait_mysql
  build_run mysql "$WS/seed-libs/mysql/tests/mysql_test.sd"
  build_run persist "$WS/seed-libs/persist/tests/persist_test.sd"
  build_run web_auth_persist "$WS/seed-libs/web_auth/tests/web_auth_persist_test.sd"
  build_run web_modules_persist "$WS/seed-libs/web_framework/tests/web_modules_persist_test.sd"
  run_oidc_e2e
  podman rm -f "$MY_CONTAINER" >/dev/null 2>&1 || true
}

if ss -ltn 2>/dev/null | grep -q ":18470 "; then
  echo "db-integration: port 18470 is in use by the OIDC fixture" >&2
  exit 1
fi
echo "db-integration: starting local OIDC fixture on 18470"
python3 "$HERE_TOOLS/oidc_fixture.py" "$OIDC_WORK/fixture" 18470 \
  > "$OIDC_WORK/fixture.log" 2>&1 &
OIDC_FIXTURE_PID=$!
OIDC_READY=0
for _ in $(seq 1 60); do
  if [ -f "$OIDC_WORK/fixture/ca.pem" ] &&
     curl -sk -o /dev/null --max-time 1 \
       "https://127.0.0.1:18470/.well-known/openid-configuration"; then
    OIDC_READY=1
    break
  fi
  sleep 0.25
done
if [ "$OIDC_READY" != 1 ]; then
  cat "$OIDC_WORK/fixture.log" >&2 || true
  echo "db-integration: OIDC fixture did not become ready" >&2
  exit 1
fi
echo "db-integration: building OIDC end-to-end test"
"$SEEDC" "$WS/seed-libs/web_auth_oidc/tests/oidc_persist_e2e_test.sd" \
  "$OIDC_BIN" >/dev/null 2>&1 ||
  { echo "db-integration: OIDC e2e test build failed" >&2; exit 1; }
chmod +x "$OIDC_BIN"

case "$ONLY" in
  sqlite) run_sqlite ;;
  postgres) run_postgres ;;
  mysql) run_mysql ;;
  all) run_sqlite; run_postgres; run_mysql ;;
  *) echo "usage: $0 [sqlite|postgres|mysql|all]" >&2; exit 2 ;;
esac
echo "db-integration: ok ($ONLY)"
