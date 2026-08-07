#!/usr/bin/env bash
set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

RESULT_DIR="/c/dev/KV-replay/results/real_trace/port_pilot"

PRELOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_preload_port"

REPLAY="C:/dev/KV-replay/workloads/real_trace/workload_youtube_replay_port"

mkdir -p "$RESULT_DIR"

PORT_CP=""

for entry in \
  "$PORT_DIST/redis-binding/conf" \
  "$PORT_DIST/conf" \
  "$PORT_DIST"/lib/*.jar
do
  [[ -e "$entry" ]] || continue

  win="$(cygpath -w "$entry")"

  if [[ -z "$PORT_CP" ]]; then
    PORT_CP="$win"
  else
    PORT_CP="$PORT_CP;$win"
  fi
done

docker start kvstore-bench >/dev/null 2>&1 || true

until docker exec kvstore-bench valkey-cli PING \
  2>/dev/null | grep -q PONG
do
  sleep 0.5
done

echo "================================="
echo "LIMPIANDO VALKEY"
echo "================================="

docker exec kvstore-bench valkey-cli FLUSHALL
docker exec kvstore-bench valkey-cli DBSIZE

echo
echo "================================="
echo "PRELOAD: 752 CLAVES"
echo "================================="

PRELOAD_LOG="$RESULT_DIR/preload.txt"

"$JAVA_HOME/bin/java.exe" \
  -cp "$PORT_CP" \
  site.ycsb.Client \
  -db site.ycsb.db.RedisClient \
  -P "$PRELOAD" \
  -threads 1 \
  -p redis.host=127.0.0.1 \
  -p redis.port=6379 \
  -t \
  >"$PRELOAD_LOG" 2>&1

PRELOAD_STATUS=$?

echo "preload_exit_status=$PRELOAD_STATUS"

grep -E \
'\[OVERALL\].*(RunTime|Throughput)|\[INSERT\].*(Operations|Return=)|Exception|Connection refused|^\[ERROR\]|ERROR:' \
"$PRELOAD_LOG" || true

echo
echo "DBSIZE:"
docker exec kvstore-bench valkey-cli DBSIZE

echo "TYPE _indices:"
docker exec kvstore-bench valkey-cli TYPE _indices

echo "ZCARD _indices:"
docker exec kvstore-bench valkey-cli ZCARD _indices

if [[ "$PRELOAD_STATUS" -ne 0 ]]; then
  echo "ERROR: falló el preload."
  exit 1
fi

echo
echo "================================="
echo "REPLAY REAL - FACTOR 0.01"
echo "================================="

REPLAY_LOG="$RESULT_DIR/replay_factor_0_01.txt"

START_MS=$(date +%s%3N)

"$JAVA_HOME/bin/java.exe" \
  -cp "$PORT_CP" \
  site.ycsb.Client \
  -db site.ycsb.db.RedisClient \
  -P "$REPLAY" \
  -threads 1 \
  -p redis.host=127.0.0.1 \
  -p redis.port=6379 \
  -t \
  >"$REPLAY_LOG" 2>&1

REPLAY_STATUS=$?

END_MS=$(date +%s%3N)
EXTERNAL_MS=$((END_MS - START_MS))

echo "replay_exit_status=$REPLAY_STATUS"
echo "external_elapsed_ms=$EXTERNAL_MS"

grep -E \
'\[OVERALL\].*(RunTime|Throughput)|\[READ\].*(Operations|Return=|AverageLatency|95thPercentile|99thPercentile)|Exception|Connection refused|^\[ERROR\]|ERROR:' \
"$REPLAY_LOG" || true

echo
echo "================================="
echo "ESTADO FINAL DE VALKEY"
echo "================================="

echo "DBSIZE:"
docker exec kvstore-bench valkey-cli DBSIZE

echo "TYPE _indices:"
docker exec kvstore-bench valkey-cli TYPE _indices

echo "ZCARD _indices:"
docker exec kvstore-bench valkey-cli ZCARD _indices
