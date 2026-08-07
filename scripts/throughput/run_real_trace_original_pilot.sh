#!/usr/bin/env bash
set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

PRELOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_preload_port"

REPLAY="C:/dev/KV-replay/workloads/real_trace/workload_youtube_replay_original"

RESULT_DIR="/c/dev/KV-replay/results/real_trace/original_pollfix_pilot"

mkdir -p "$RESULT_DIR"

build_cp() {
  local dist="$1"
  local cp=""

  for entry in \
    "$dist/redis-binding/conf" \
    "$dist/conf" \
    "$dist"/lib/*.jar
  do
    [[ -e "$entry" ]] || continue

    win="$(cygpath -w "$entry")"

    if [[ -z "$cp" ]]; then
      cp="$win"
    else
      cp="$cp;$win"
    fi
  done

  printf '%s' "$cp"
}

PORT_CP="$(build_cp "$PORT_DIST")"
ORIGINAL_CP="$(build_cp "$ORIGINAL_DIST")"

docker start kvstore-bench >/dev/null 2>&1 || true

until docker exec kvstore-bench \
  valkey-cli PING 2>/dev/null |
  grep -q PONG
do
  sleep 0.5
done

echo "=== LIMPIEZA ==="

docker exec kvstore-bench valkey-cli FLUSHALL

echo
echo "=== PRELOAD ==="

"$JAVA_HOME/bin/java.exe" \
  -cp "$PORT_CP" \
  site.ycsb.Client \
  -db site.ycsb.db.RedisClient \
  -P "$PRELOAD" \
  -threads 1 \
  -p redis.host=127.0.0.1 \
  -p redis.port=6379 \
  -t \
  >"$RESULT_DIR/preload.txt" 2>&1

grep -E \
'\[INSERT\].*(Operations|Return=)' \
"$RESULT_DIR/preload.txt" || true

echo "DBSIZE=$(docker exec kvstore-bench valkey-cli DBSIZE)"
echo "ZCARD=$(docker exec kvstore-bench valkey-cli ZCARD _indices)"

echo
echo "=== ORIGINAL POLLFIX - FACTOR 0.01 ==="

START_MS=$(date +%s%3N)

"$JAVA_HOME/bin/java.exe" \
  -cp "$ORIGINAL_CP" \
  com.yahoo.ycsb.ClientMulti \
  -db com.yahoo.ycsb.db.RedisClient \
  -P "$REPLAY" \
  -threads 1 \
  -p temporalscaling=0.01 \
  -p redis.host=127.0.0.1 \
  -p redis.port=6379 \
  -t \
  >"$RESULT_DIR/replay_factor_0_01.txt" 2>&1

STATUS=$?

END_MS=$(date +%s%3N)

echo "run_exit_status=$STATUS"
echo "external_elapsed_ms=$((END_MS - START_MS))"

grep -E \
'\[OVERALL\].*(RunTime|Throughput)|\[READ\].*(Operations|Return=|AverageLatency|95thPercentile|99thPercentile)|Exception|Connection refused|ERROR' \
"$RESULT_DIR/replay_factor_0_01.txt" || true

echo
echo "=== ESTADO FINAL ==="

echo "DBSIZE=$(docker exec kvstore-bench valkey-cli DBSIZE)"
echo "ZCARD=$(docker exec kvstore-bench valkey-cli ZCARD _indices)"
