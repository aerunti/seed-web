#!/usr/bin/env bash
# Framework load harness for SeedWeb (Phase 0 of the gap plan).
#
# Starts the reference auth server against a disposable Podman PostgreSQL
# container, drives concurrent keep-alive load with the Seed load client
# (tools/load_client.sd), and records p50/p95/p99 latency, RSS and the error
# rate. It also exercises slow clients, excess concurrency, and graceful
# SIGTERM shutdown with an in-flight request.
#
# Gates (exit 1 on violation):
#   p95 <= 50 ms, peak RSS <= 512 MiB, bad+err <= 1% of requests
#
# Usage: bash tools/load-test.sh [clients] [requests-per-client]
set -uo pipefail

CLIENTS="${1:-8}"
REQUESTS="${2:-400}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$HERE/../.." && pwd)"
SEEDC="${SEEDC:-$WS/seed-lang/.build/seedc}"
export SEED_ROOT="${SEED_ROOT:-$WS/seed-lang}"
PG="seedweb-load-pg"
PORT="${SEEDWEB_LOAD_PORT:-18200}"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
WORK="$(mktemp -d /tmp/opencode/seedweb-load.XXXXXX)"
SERVER_PID=""
RESULT_FILE="$HERE/build/load-latest.txt"
mkdir -p "$HERE/build"

cleanup() {
  [ -n "$SERVER_PID" ] && kill -9 "$SERVER_PID" 2>/dev/null
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "load-test: FAIL - $*" >&2; exit 1; }

port_free() {
  ss -ltn 2>/dev/null | grep -q ":$1 " &&
    fail "loopback port $1 is in use; stop the owning service first"
  return 0
}

wait_pg() {
  local i
  for i in $(seq 1 90); do
    podman exec "$PG" psql -U seed -d seed -tAc "select 1" >/dev/null 2>&1 &&
      return 0
    sleep 1
  done
  fail "PostgreSQL container did not become ready"
}

wait_http() { # url seconds
  local url="$1" limit="$2" i
  for i in $(seq 1 "$limit"); do
    curl -s -o /dev/null --max-time 2 "$url" && return 0
    sleep 0.5
  done
  return 1
}

rss_mib() { # pid
  awk '/VmRSS/{printf "%d", $2/1024}' "/proc/$1/status" 2>/dev/null || echo 0
}

peak_rss_mib() { # pid
  awk '/VmHWM/{printf "%d", $2/1024}' "/proc/$1/status" 2>/dev/null || echo 0
}

echo "load-test: starting PostgreSQL container"
port_free 5432
podman rm -f "$PG" >/dev/null 2>&1
podman run -d --name "$PG" -e POSTGRES_USER=seed \
  -e POSTGRES_PASSWORD=seed -e POSTGRES_DB=seed \
  -p 127.0.0.1:5432:5432 "$PG_IMAGE" >/dev/null || fail "podman run failed"
wait_pg

echo "load-test: building auth server and load client"
"$SEEDC" "$HERE/examples/auth_server/main.sd" "$WORK/auth_server" \
  >/dev/null 2>&1 || fail "auth server build failed"
chmod +x "$WORK/auth_server"
"$SEEDC" "$HERE/tools/load_client.sd" "$WORK/load_client" \
  >/dev/null 2>&1 || fail "load client build failed"
chmod +x "$WORK/load_client"

port_free "$PORT"
CONNINFO="host=127.0.0.1 port=5432 dbname=seed user=seed password=seed sslmode=disable connect_timeout=3"
echo "load-test: starting SeedWeb auth server on 127.0.0.1:$PORT"
"$WORK/auth_server" "$PORT" "$CONNINFO" false "" "" \
  16384 65536 5000 30000 >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
wait_http "http://127.0.0.1:$PORT/health/live" 40 ||
  { cat "$WORK/server.log" >&2; fail "server did not become live"; }
wait_http "http://127.0.0.1:$PORT/health/ready" 20 ||
  fail "server did not become database-ready"

# Warm-up, then concurrent keep-alive load: half login page, half DB-backed
# readiness. Each client process records its own histogram file.
curl -s -o /dev/null "http://127.0.0.1:$PORT/login"
curl -s -o /dev/null "http://127.0.0.1:$PORT/health/ready"
RSS_BEFORE=$(rss_mib "$SERVER_PID")
echo "load-test: driving $CLIENTS clients x $REQUESTS requests"
i=1
CLIENT_PIDS=""
while [ "$i" -le "$CLIENTS" ]; do
  path=/login
  if [ $((i % 2)) -eq 0 ]; then path=/health/ready; fi
  timeout 180 "$WORK/load_client" "$PORT" "$path" "$REQUESTS" \
    "$WORK/h$i.txt" >"$WORK/c$i.log" 2>&1 &
  CLIENT_PIDS="$CLIENT_PIDS $!"
  i=$((i + 1))
done
CLIENT_FAIL=0
for pid in $CLIENT_PIDS; do
  wait "$pid" || CLIENT_FAIL=1
done
[ "$CLIENT_FAIL" -eq 0 ] ||
  fail "a load client failed or timed out (see $WORK/c*.log)"
RSS_AFTER=$(rss_mib "$SERVER_PID")
kill -0 "$SERVER_PID" 2>/dev/null || { cat "$WORK/server.log" >&2; fail "server died under load"; }

cat "$WORK"/h*.txt > "$WORK/all.txt" 2>/dev/null ||
  fail "load client produced no histogram"
SUMMARY=$(awk '
  /^ok / { ok += $2 }
  /^bad / { bad += $2 }
  /^err / { err += $2 }
  /^b / { bucket[$2] += $3; total += $3 }
  END {
    if (total == 0) { print "NO_SAMPLES"; exit 1 }
    cum = 0
    for (i = 0; i <= 1000; i++) {
      if (bucket[i] > 0) {
        cum += bucket[i]
        if (p50 == 0 && cum >= 0.50 * total) p50 = i
        if (p95 == 0 && cum >= 0.95 * total) p95 = i
        if (p99 == 0 && cum >= 0.99 * total) p99 = i
      }
    }
    printf "samples=%d ok=%d bad=%d err=%d p50=%dms p95=%dms p99=%dms", total, ok, bad, err, p50, p95, p99
  }' "$WORK/all.txt") || fail "no latency samples recorded"
echo "load-test: $SUMMARY"

P95=$(printf '%s' "$SUMMARY" | sed -n 's/.*p95=\([0-9]*\)ms.*/\1/p')
SAMPLES=$(printf '%s' "$SUMMARY" | sed -n 's/.*samples=\([0-9]*\).*/\1/p')
BADERR=$(printf '%s' "$SUMMARY" | sed -n 's/.*bad=\([0-9]*\) err=\([0-9]*\).*/\1 \2/p' |
  awk '{print $1 + $2}')
PEAK=$(peak_rss_mib "$SERVER_PID")
[ "$P95" -le 50 ] || fail "p95 ${P95}ms exceeds 50ms"
[ "$PEAK" -le 512 ] || fail "peak RSS ${PEAK}MiB exceeds 512MiB"
awk -v bad="$BADERR" -v n="$SAMPLES" 'BEGIN { exit !(bad <= n / 100) }' ||
  fail "error rate ${BADERR}/${SAMPLES} exceeds 1%"

# Throughput cross-check on the same server (wrk reports p99 as well).
if command -v wrk >/dev/null 2>&1; then
  echo "load-test: wrk cross-check (10 s)"
  wrk -t2 -c20 -d10s "http://127.0.0.1:$PORT/login" 2>/dev/null |
    grep -E "Requests/sec|Latency|Non-2xx|Socket errors" | sed 's/^/  /'
fi

# Slow client: a half-sent request must not block a fast one.
exec 3<>/dev/tcp/127.0.0.1/"$PORT"
printf 'GET /login HTTP/1.1\r\nHost: 127.0.0.1\r\n' >&3
sleep 1
FAST=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 10 \
  "http://127.0.0.1:$PORT/health/live")
exec 3>&-
exec 3<&-
echo "load-test: fast request during a slow client: $FAST"
[ "${FAST%% *}" = "200" ] || fail "fast request failed during a slow client"

# Excess concurrency: more held connections than workers (8). The fast
# request may queue behind them but must still succeed once a slot frees.
echo "load-test: holding 8 slow connections (worker pool size) for 3 s"
fds=""
for n in $(seq 1 8); do
  fd=$((20 + n))
  eval "exec $fd<>/dev/tcp/127.0.0.1/$PORT"
  printf 'GET /login HTTP/1.1\r\nHost: 127.0.0.1\r\n' >&"$fd"
  fds="$fds $fd"
done
sleep 1
FAST=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 20 \
  "http://127.0.0.1:$PORT/health/live")
for fd in $fds; do eval "exec $fd>&-"; eval "exec $fd<&-"; done
echo "load-test: fast request with excess concurrency: $FAST"
[ "${FAST%% *}" = "200" ] || fail "fast request failed under excess concurrency"
kill -0 "$SERVER_PID" 2>/dev/null || fail "server died under excess concurrency"

# Graceful shutdown: hold one in-flight request, SIGTERM the server, finish
# the request, and require its response plus a clean exit.
echo "load-test: graceful shutdown with an in-flight request"
exec 4<>/dev/tcp/127.0.0.1/"$PORT"
printf 'GET /login HTTP/1.1\r\nHost: 127.0.0.1\r\n' >&4
sleep 0.5
kill -TERM "$SERVER_PID"
sleep 0.5
printf '\r\n' >&4
timeout 15 cat <&4 > "$WORK/inflight.response" 2>/dev/null
exec 4>&-
exec 4<&-
INFLIGHT=$(head -1 "$WORK/inflight.response" 2>/dev/null)
echo "load-test: in-flight response after SIGTERM: ${INFLIGHT:-<none>}"
case "$INFLIGHT" in
  "HTTP/1.1 200"*) ;;
  *) fail "in-flight request did not get a 200 response during shutdown" ;;
esac
for i in $(seq 1 40); do
  kill -0 "$SERVER_PID" 2>/dev/null || break
  sleep 0.25
done
if kill -0 "$SERVER_PID" 2>/dev/null; then
  fail "server did not exit after SIGTERM"
fi
wait "$SERVER_PID" 2>/dev/null
SERVER_EXIT=$?
SERVER_PID=""
grep -q "stopped cleanly" "$WORK/server.log" ||
  { tail -5 "$WORK/server.log" >  { cat "$WORK/server.log" >&2; fail "server did not report a clean stop"; }2; fail "server did not report a clean stop"; }
[ "$SERVER_EXIT" -eq 0 ] ||
  fail "server exited with $SERVER_EXIT after SIGTERM"
curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$PORT/health/live" &&
  fail "server still accepts connections after shutdown"

{
  echo "load-test $(date -Is)"
  echo "clients=$CLIENTS requests_per_client=$REQUESTS"
  echo "$SUMMARY"
  echo "rss_before=${RSS_BEFORE}MiB rss_after=${RSS_AFTER}MiB peak_rss=${PEAK}MiB"
  echo "slow_client_fast_request=${FAST%% *}"
  echo "graceful_shutdown=ok"
} | tee "$RESULT_FILE"
echo "load-test: ok (recorded in $RESULT_FILE)"
