#!/usr/bin/env bash

set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

WORKLOAD="C:/dev/KV-replay/workloads/diagnostic/workload_core_read_sanity"

REPETITIONS=5

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="/c/dev/KV-replay/results/diagnostic/core_jedis_${TIMESTAMP}"

mkdir -p "$RESULT_DIR"

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"repetition,load_exit,run_exit,runtime_ms,throughput_ops_s,read_operations,read_success,average_latency_us,p95_us,p99_us,dbsize,technical_errors,valid" \
> "$SUMMARY"


build_cp() {

  local dist="$1"
  local cp=""

  for entry in \
    "$dist/redis-binding/conf" \
    "$dist/conf" \
    "$dist"/lib/*.jar
  do

    [[ -e "$entry" ]] || continue

    local win
    win="$(cygpath -w "$entry")"

    if [[ -z "$cp" ]]
    then
      cp="$win"
    else
      cp="$cp;$win"
    fi

  done

  printf '%s' "$cp"
}


PORT_CP="$(build_cp "$PORT_DIST")"


docker start kvstore-bench \
  >/dev/null 2>&1 || true

until docker exec kvstore-bench \
  valkey-cli PING 2>/dev/null |
  grep -q PONG
do
  sleep 0.5
done


for repetition in $(seq 1 "$REPETITIONS")
do

  echo
  echo "============================================"
  echo "CoreWorkload repetition: $repetition"
  echo "============================================"

  docker exec kvstore-bench \
    valkey-cli FLUSHALL \
    >/dev/null


  LOAD_LOG="$RESULT_DIR/load_${repetition}.txt"
  RUN_LOG="$RESULT_DIR/run_${repetition}.txt"


  "$JAVA_HOME/bin/java.exe" \
    -cp "$PORT_CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$WORKLOAD" \
    -threads 1 \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -load \
    >"$LOAD_LOG" 2>&1

  load_status=$?


  dbsize="$(
    docker exec kvstore-bench \
      valkey-cli DBSIZE |
    tr -d '\r'
  )"


  "$JAVA_HOME/bin/java.exe" \
    -cp "$PORT_CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$WORKLOAD" \
    -threads 1 \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$RUN_LOG" 2>&1

  run_status=$?


  runtime="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="RunTime(ms)" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  throughput="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="Throughput(ops/sec)" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  read_ops="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="Operations" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  read_ok="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="Return=OK" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  avg="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="AverageLatency(us)" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  p95="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="95thPercentileLatency(us)" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  p99="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="99thPercentileLatency(us)" {
        print $3
      }
    ' "$RUN_LOG" |
    tail -n1
  )"


  technical_errors="$(
    grep -Ec \
      'Exception|Connection refused|JedisConnectionException|^\[ERROR\]|ERROR:' \
      "$RUN_LOG" || true
  )"


  runtime="${runtime:-0}"
  throughput="${throughput:-0}"
  read_ops="${read_ops:-0}"
  read_ok="${read_ok:-0}"
  avg="${avg:-0}"
  p95="${p95:-0}"
  p99="${p99:-0}"


  valid=0

  if [[ "$load_status" -eq 0 ]] &&
     [[ "$run_status" -eq 0 ]] &&
     [[ "$dbsize" -eq 1001 ]] &&
     [[ "$read_ops" -eq 30000 ]] &&
     [[ "$read_ok" -eq 30000 ]] &&
     [[ "$technical_errors" -eq 0 ]]
  then
    valid=1
  fi


  echo "load_exit=$load_status"
  echo "run_exit=$run_status"
  echo "dbsize=$dbsize"
  echo "runtime_ms=$runtime"
  echo "throughput=$throughput"
  echo "READ=$read_ok/$read_ops"
  echo "average_latency_us=$avg"
  echo "p95_us=$p95"
  echo "p99_us=$p99"
  echo "technical_errors=$technical_errors"
  echo "valid=$valid"


  echo \
"$repetition,$load_status,$run_status,$runtime,$throughput,$read_ops,$read_ok,$avg,$p95,$p99,$dbsize,$technical_errors,$valid" \
  >> "$SUMMARY"

done


echo
echo "============================================"
echo "COREWORKLOAD JEDIS SANITY COMPLETE"
echo "RESULT_DIR=$RESULT_DIR"
echo "============================================"

if command -v column >/dev/null 2>&1
then
  column -s, -t "$SUMMARY"
else
  cat "$SUMMARY"
fi
