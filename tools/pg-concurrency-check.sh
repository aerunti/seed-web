#!/usr/bin/env bash
# Concurrent PostgreSQL check: account status changes vs session creation.
#
# Starts a disposable Podman PostgreSQL container, then runs two independent
# Seed processes against the same account: one flips deactivate/reactivate,
# the other creates sessions. Transactional row locking in web_auth_persist
# must serialize them so that after a final deactivation zero active sessions
# remain and every create attempt was either issued while active or refused
# with "session user is missing or inactive" (no unexpected error).
#
# Usage: bash tools/pg-concurrency-check.sh [iterations]  (default 300)
set -uo pipefail

ITER="${1:-300}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-concurrency-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
WORK="$(mktemp -d /tmp/opencode/seedweb-concurrency.XXXXXX)"
RESULT_FILE="$HERE/build/pg-concurrency-latest.txt"
mkdir -p "$HERE/build"

cleanup() {
  command -v podman >/dev/null 2>&1 || return 0
  podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "pg-concurrency: FAIL - $*" >&2; exit 1; }

if ss -ltn 2>/dev/null | grep -q ":5432 "; then
  fail "loopback port 5432 is in use; stop the owning service first"
fi
if ! [[ "$ITER" =~ ^[0-9]+$ ]] || [ "$ITER" -lt 10 ] || [ "$ITER" -gt 5000 ]; then
  fail "iterations must be 10..5000"
fi

echo "pg-concurrency: starting PostgreSQL container"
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

echo "pg-concurrency: building worker"
"$SEEDC" "$WS/seed-libs/web_auth/tests/web_auth_persist_concurrency_test.sd" \
  "$WORK/worker" >/dev/null 2>&1 || fail "worker build failed"
chmod +x "$WORK/worker"

"$WORK/worker" setup > "$WORK/setup.log" 2>&1 ||
  { cat "$WORK/setup.log" >&2; fail "setup failed"; }
grep -q "setup ok" "$WORK/setup.log" || fail "setup did not report ok"

echo "pg-concurrency: running $ITER toggles and $ITER session attempts concurrently"
"$WORK/worker" toggle "$ITER" > "$WORK/toggle.log" 2>&1 &
TP=$!
"$WORK/worker" create "$ITER" > "$WORK/create.log" 2>&1 &
CP=$!
T_RC=0; C_RC=0
wait "$TP" || T_RC=$?
wait "$CP" || C_RC=$?
cat "$WORK/toggle.log" "$WORK/create.log"
[ "$T_RC" -eq 0 ] || fail "toggle worker failed (exit $T_RC)"
[ "$C_RC" -eq 0 ] || fail "create worker failed (exit $C_RC)"
grep -q "toggled=$ITER" "$WORK/toggle.log" ||
  fail "toggle worker did not complete all iterations"

CREATED=$(sed -n 's/.*created=\([0-9]*\).*/\1/p' "$WORK/create.log" | head -1)
DENIED=$(sed -n 's/.*denied=\([0-9]*\).*/\1/p' "$WORK/create.log" | head -1)
[ -n "$CREATED" ] && [ -n "$DENIED" ] || fail "missing create counts"
[ $((CREATED + DENIED)) -eq "$ITER" ] ||
  fail "create attempts mismatch ($CREATED + $DENIED != $ITER)"
[ "$CREATED" -gt 0 ] || fail "no session was ever created during the race"
[ "$DENIED" -gt 0 ] || fail "no session creation observed an inactive account"

"$WORK/worker" finalize > "$WORK/finalize.log" 2>&1 ||
  { cat "$WORK/finalize.log" >&2; fail "finalize failed"; }
cat "$WORK/finalize.log"
grep -q "active_sessions=0" "$WORK/finalize.log" ||
  fail "final deactivation left active sessions"
TOTAL=$(sed -n 's/.*total_sessions=\([0-9]*\).*/\1/p' "$WORK/finalize.log" | head -1)
[ "$TOTAL" = "$CREATED" ] ||
  fail "session accounting mismatch (created=$CREATED total=$TOTAL)"

{
  echo "pg-concurrency $(date -Is)"
  echo "iterations=$ITER"
  echo "created=$CREATED denied=$DENIED"
  echo "active_sessions_after_deactivate=0"
  echo "total_sessions=$TOTAL"
  echo "unexpected_errors=0"
  echo "result=ok"
} | tee "$RESULT_FILE"
echo "pg-concurrency: ok"
