#!/usr/bin/env bash
# Disposable PostgreSQL migration-ledger verification for both reusable
# PostgreSQL drivers (wire pg_migrations_apply and libpq pgf_migrations_apply):
#   - old ledger without checksum column upgrades in place, preserving legacy
#     rows (empty checksum) and accepting new sequential migrations
#   - modified applied SQL is refused with the checksum mismatch error
#   - a failing migration statement rolls back DDL + ledger row and retry works
#
# Usage: bash tools/pg-migrations-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-migrations-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
WORK="$(mktemp -d /tmp/opencode/seedweb-migrations.XXXXXX)"
RESULT_FILE="$HERE/build/pg-migrations-latest.txt"
mkdir -p "$HERE/build"

cleanup() {
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "pg-migrations: FAIL - $*" >&2; exit 1; }

if ss -ltn 2>/dev/null | grep -q ":5432 "; then
  fail "loopback port 5432 is in use; stop the owning service first"
fi

echo "pg-migrations: starting disposable PostgreSQL"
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

echo "pg-migrations: building live test"
"$SEEDC" "$WS/seed-libs/postgres/tests/migrations_live_test.sd" \
  "$WORK/migrations_live_test" >/dev/null 2>&1 ||
  fail "live migration test build failed"
chmod +x "$WORK/migrations_live_test"

echo "pg-migrations: running legacy ledger, checksum mismatch, and rollback checks"
if ! timeout 180 "$WORK/migrations_live_test" 127.0.0.1 5432 seed seed seed \
    > "$WORK/test.log" 2>&1; then
  cat "$WORK/test.log" >&2
  fail "live migration test failed"
fi
cat "$WORK/test.log"
for needle in \
  "old_ledger_wire=upgraded_checksum_column=1 legacy_row_preserved=1 followup_applied=1" \
  "old_ledger_libpq=upgraded_checksum_column=1 legacy_row_preserved=1 followup_applied=1" \
  "checksum_mismatch=wire_rejected=1 libpq_rejected=1" \
  "migration_rollback=wire_absent=1 libpq_absent=1 ledger_rows=0 retries_applied=2"; do
  grep -qF "$needle" "$WORK/test.log" ||
    fail "missing expected result: $needle"
done

{
  echo "pg-migrations $(date -Is)"
  cat "$WORK/test.log"
  echo "result=ok"
} | tee "$RESULT_FILE"
echo "pg-migrations: ok (recorded in $RESULT_FILE)"
