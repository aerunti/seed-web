#!/usr/bin/env bash
# Concurrent PostgreSQL JWKS refresh-claim check with the rotating-key local
# OIDC fixture.
#
# Verifies on PostgreSQL:
#   - N workers racing on a fresh refresh claim elect exactly one owner,
#   - a wave inside the cooldown wins zero claims,
#   - a wave after the cooldown elects exactly one new owner,
#   - concurrent web_auth_oidc_persist_jwks_cached calls with a token signed by
#     a rotated kid fail closed inside the cooldown and refresh with one claim
#     after the cooldown,
#   - an expired cache with the provider unreachable returns 0 (fail closed).
#
# Usage: bash tools/pg-jwks-concurrency-check.sh [workers]  (default 8)
set -uo pipefail

WORKERS="${1:-8}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-jwks-pg"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
FIXTURE_PORT=18470
WORK="$(mktemp -d /tmp/opencode/seedweb-jwks-concurrency.XXXXXX)"
RESULT_FILE="$HERE/build/jwks-concurrency-latest.txt"
FIXTURE_PID=""
mkdir -p "$HERE/build"

cleanup() {
  if [ -n "$FIXTURE_PID" ]; then
    kill "$FIXTURE_PID" 2>/dev/null || true
  fi
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "jwks-concurrency: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

if ! [[ "$WORKERS" =~ ^[0-9]+$ ]] || [ "$WORKERS" -lt 4 ] || [ "$WORKERS" -gt 64 ]; then
  fail "workers must be 4..64"
fi
port_free 5432
port_free "$FIXTURE_PORT"

echo "jwks-concurrency: starting rotating-key OIDC fixture and PostgreSQL"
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
export SSL_CERT_FILE="$WORK/fixture/ca.pem"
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

echo "jwks-concurrency: building worker"
"$SEEDC" "$WS/seed-libs/web_auth_oidc/tests/oidc_jwks_claim_worker.sd" \
  "$WORK/worker" >/dev/null 2>&1 || fail "worker build failed"
chmod +x "$WORK/worker"
"$WORK/worker" setup > "$WORK/setup.log" 2>&1 ||
  { cat "$WORK/setup.log" >&2; fail "setup failed"; }
grep -q "setup ok" "$WORK/setup.log" || fail "setup did not report ok"

# wave LABEL NOW: run WORKERS claim attempts gated by one barrier file.
# Prints winners count and requires every worker to exit cleanly.
run_claim_wave() {
  local label="$1" now="$2"
  local barrier="$WORK/barrier-$label" i pids=() rc=0
  rm -f "$barrier"
  for i in $(seq 1 "$WORKERS"); do
    "$WORK/worker" claim "$now" 60 "$barrier" \
      > "$WORK/$label-$i.log" 2>&1 &
    pids+=($!)
  done
  sleep 0.5
  touch "$barrier"
  for i in "${!pids[@]}"; do
    if ! wait "${pids[$i]}"; then
      cat "$WORK/$label-$((i + 1)).log" >&2 || true
      rc=1
    fi
  done
  [ "$rc" -eq 0 ] || fail "claim wave $label had a failing worker"
  local winners=0
  for i in $(seq 1 "$WORKERS"); do
    grep -q '^claimed=[01]$' "$WORK/$label-$i.log" ||
      fail "claim wave $label worker $i printed no result"
    if grep -q '^claimed=1$' "$WORK/$label-$i.log"; then
      winners=$((winners + 1))
    fi
  done
  echo "$winners"
}

echo "jwks-concurrency: racing $WORKERS refresh claims (fresh row)"
W1=$(run_claim_wave fresh 2000) || exit 1
[ "$W1" = "1" ] || fail "fresh claim wave winners=$W1 (expected 1)"

echo "jwks-concurrency: racing inside the 60s cooldown"
W2=$(run_claim_wave cooldown 2030) || exit 1
[ "$W2" = "0" ] || fail "cooldown claim wave winners=$W2 (expected 0)"

echo "jwks-concurrency: racing after the cooldown elapsed"
W3=$(run_claim_wave postcooldown 2060) || exit 1
[ "$W3" = "1" ] || fail "post-cooldown claim wave winners=$W3 (expected 1)"

W4=$(run_claim_wave recooldown 2061) || exit 1
[ "$W4" = "0" ] || fail "re-cooldown claim wave winners=$W4 (expected 0)"

echo "jwks-concurrency: minting initial kid1 ID token and seeding cache"
mint_token() { # verifier nonce rotate-flag path
  python3 - "$FIXTURE_PORT" "$1" "$2" "$3" "$4" <<'PY'
import base64
import hashlib
import json
import ssl
import sys
import urllib.parse
import urllib.request

port, verifier, nonce, rotate, path = sys.argv[1:6]
ctx = ssl._create_unverified_context()

def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")

challenge = b64url(hashlib.sha256(verifier.encode()).digest())
code = nonce + "|" + challenge + "|sub-linked"
if rotate == "rotate":
    code = code + "|rotate"
body = urllib.parse.urlencode({
    "grant_type": "authorization_code",
    "code": code,
    "code_verifier": verifier,
    "client_id": "web-app",
    "client_secret": "web-secret",
}).encode()
req = urllib.request.Request(
    "https://localhost:%s/token" % port, data=body,
    headers={"Content-Type": "application/x-www-form-urlencoded"})
with urllib.request.urlopen(req, context=ctx, timeout=10) as resp:
    token = json.load(resp)["id_token"]
open(path, "w").write(token)
PY
}

mint_token "verifier-one-0123456789" "nonce-one" "norotate" "$WORK/token1.txt"
[ -s "$WORK/token1.txt" ] || fail "token1 minting failed"
KID1=$(python3 - "$WORK/token1.txt" <<'PY'
import base64, json, sys
tok = open(sys.argv[1]).read()
head = tok.split(".")[0]
print(json.loads(base64.urlsafe_b64decode(head + "=" * (-len(head) % 4)))["kid"])
PY
)
"$WORK/worker" setup > "$WORK/setup2.log" 2>&1 ||
  { cat "$WORK/setup2.log" >&2; fail "second setup failed"; }
"$WORK/worker" cached 3000 300 60 "$WORK/barrier-seed" "$WORK/token1.txt" \
  > "$WORK/seed.log" 2>&1 &
SEED_PID=$!
sleep 0.3
touch "$WORK/barrier-seed"
wait "$SEED_PID" || { cat "$WORK/seed.log" >&2; fail "seed cached call failed"; }
if ! grep -q "^cached rc=1 has_kid=1$" "$WORK/seed.log"; then
  cat "$WORK/seed.log" >&2
  cat "$WORK/fixture.log" >&2 || true
  fail "initial JWKS cache fetch did not verify kid1"
fi

echo "jwks-concurrency: rotating fixture key and minting kid2 ID token"
mint_token "verifier-two-0123456789" "nonce-two" "rotate" "$WORK/token2.txt"
[ -s "$WORK/token2.txt" ] || fail "token2 minting failed"
KID2=$(python3 - "$WORK/token2.txt" <<'PY'
import base64, json, sys
tok = open(sys.argv[1]).read()
head = tok.split(".")[0]
print(json.loads(base64.urlsafe_b64decode(head + "=" * (-len(head) % 4)))["kid"])
PY
)
[ "$KID1" != "$KID2" ] || fail "fixture rotation did not change kid ($KID1)"

run_cached_wave() {
  local label="$1" now="$2" token="$3"
  local barrier="$WORK/barrier-$label" i pids=() rc=0
  rm -f "$barrier"
  for i in $(seq 1 "$WORKERS"); do
    "$WORK/worker" cached "$now" 300 60 "$barrier" "$token" \
      > "$WORK/$label-$i.log" 2>&1 &
    pids+=($!)
  done
  sleep 0.4
  touch "$barrier"
  for i in "${!pids[@]}"; do
    if ! wait "${pids[$i]}"; then
      cat "$WORK/$label-$((i + 1)).log" >&2 || true
      rc=1
    fi
  done
  [ "$rc" -eq 0 ] || fail "cached wave $label had a failing worker"
}

echo "jwks-concurrency: concurrent rotated-kid calls inside cooldown fail closed"
run_cached_wave rotated-cooldown 3010 "$WORK/token2.txt"
YES=0; NO=0
for i in $(seq 1 "$WORKERS"); do
  line=$(cat "$WORK/rotated-cooldown-$i.log")
  if [ "$line" = "cached rc=1 has_kid=0" ]; then
    NO=$((NO + 1))
  elif [ "$line" = "cached rc=1 has_kid=1" ]; then
    YES=$((YES + 1))
  else
    fail "rotated-cooldown worker $i unexpected: $line"
  fi
done
[ "$YES" = "0" ] && [ "$NO" = "$WORKERS" ] ||
  fail "rotated kid was accepted inside cooldown (yes=$YES no=$NO)"
COOLDOWN_NO=$NO

echo "jwks-concurrency: concurrent rotated-kid calls after cooldown refresh once"
run_cached_wave rotated-refresh 3060 "$WORK/token2.txt"
YES=0; NO=0
for i in $(seq 1 "$WORKERS"); do
  line=$(cat "$WORK/rotated-refresh-$i.log")
  if [ "$line" = "cached rc=1 has_kid=0" ]; then
    NO=$((NO + 1))
  elif [ "$line" = "cached rc=1 has_kid=1" ]; then
    YES=$((YES + 1))
  else
    fail "rotated-refresh worker $i unexpected: $line"
  fi
done
[ "$YES" -ge 1 ] && [ $((YES + NO)) -eq "$WORKERS" ] ||
  fail "rotated refresh did not converge (yes=$YES no=$NO)"
CLAIM_AT=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select refresh_started_at from seedweb_oidc_jwks_cache limit 1" 2>/dev/null | tr -d '[:space:]')
HAS_KEY2=$(podman exec "$PG" psql -U seed -d seed -tAc \
  "select position('\"kid\":\"$KID2\"' in jwks_json) > 0 from seedweb_oidc_jwks_cache limit 1" 2>/dev/null | tr -d '[:space:]')
[ "$CLAIM_AT" = "3060" ] || fail "winner claim timestamp is '$CLAIM_AT' (expected 3060)"
[ "$HAS_KEY2" = "t" ] || fail "cache does not hold rotated kid $KID2"

"$WORK/worker" cached 3061 300 60 "$WORK/barrier-after" "$WORK/token2.txt" \
  > "$WORK/after.log" 2>&1 &
AFTER_PID=$!
sleep 0.2
touch "$WORK/barrier-after"
wait "$AFTER_PID" || { cat "$WORK/after.log" >&2; fail "post-refresh cached call failed"; }
grep -q "^cached rc=1 has_kid=1$" "$WORK/after.log" ||
  { cat "$WORK/after.log" >&2; fail "post-refresh cached call did not verify kid2"; }

echo "jwks-concurrency: expired cache with provider unreachable fails closed"
kill "$FIXTURE_PID" 2>/dev/null || true
wait "$FIXTURE_PID" 2>/dev/null || true
FIXTURE_PID=""
"$WORK/worker" cached 4000 300 60 "$WORK/barrier-expired" "$WORK/token2.txt" \
  > "$WORK/expired.log" 2>&1 &
EXP_PID=$!
sleep 0.2
touch "$WORK/barrier-expired"
wait "$EXP_PID" || { cat "$WORK/expired.log" >&2; fail "expired fail-closed call failed"; }
grep -q "^cached rc=0 has_kid=0$" "$WORK/expired.log" ||
  { cat "$WORK/expired.log" >&2; fail "expired unreachable JWKS did not fail closed"; }

{
  echo "jwks-concurrency $(date -Is)"
  echo "workers=$WORKERS"
  echo "fresh_claim_winners=$W1 cooldown_winners=$W2 postcooldown_winners=$W3 recooldown_winners=$W4"
  echo "keys=kid1:$KID1 kid2:$KID2"
  echo "rotated_cooldown=fail_closed:$COOLDOWN_NO/$WORKERS refresh_claim_at=$CLAIM_AT key2_stored=yes"
  echo "rotated_refresh=concurrent_clean yes=$YES stale=$NO post_refresh_ok=1"
  echo "expired_provider_down=rc0_fail_closed"
  echo "result=ok"
} | tee "$RESULT_FILE"
echo "jwks-concurrency: ok"
