#!/usr/bin/env bash

set -euo pipefail

ROOT="/c/dev/KV-replay"
DIST_ROOT="/c/dev/KV-replay-dist"

WORKLOAD_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/workload_scaling_1000"
TRACE_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/trace_1000_insert_10ms.dat"

YCSB_SCRIPT="$(
  find "$DIST_ROOT" \
    -type f \
    -path '*/bin/ycsb' \
    | head -n 1
)"

if [[ -z "$YCSB_SCRIPT" ]]; then
  echo "ERROR: no se encontró bin/ycsb en $DIST_ROOT"
  exit 1
fi

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="$ROOT/results/port_open_loop/scaling_1000_$TIMESTAMP"

mkdir -p "$RESULT_DIR"

echo "Result directory: $RESULT_DIR"
echo "YCSB script: $YCSB_SCRIPT"

# Iniciar Valkey y esperar hasta que esté disponible.
docker start kvstore-bench >/dev/null 2>&1 || true

VALKEY_READY=0

for attempt in $(seq 1 30); do
  if docker exec kvstore-bench \
      valkey-cli PING 2>/dev/null |
      grep -q "PONG"; then
    VALKEY_READY=1
    break
  fi

  sleep 0.5
done

if [[ "$VALKEY_READY" -ne 1 ]]; then
  echo "ERROR: Valkey no respondió PONG."
  exit 1
fi

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"factor,run_exit_status,external_elapsed_ms,ycsb_runtime_ms,throughput,insert_operations,insert_ok,insert_failed,dbsize,indices_size,rejected_delta,technical_errors" \
> "$SUMMARY"

for factor in 2.0 1.0 0.5; do
  safe_factor="${factor/./_}"

  LOG="$RESULT_DIR/factor_${safe_factor}.txt"
  STATUS_FILE="$RESULT_DIR/factor_${safe_factor}_status.txt"

  echo
  echo "========================================"
  echo "Running temporal scaling factor $factor"
  echo "========================================"

  docker exec kvstore-bench \
    valkey-cli FLUSHALL >/dev/null

  before_dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
    tr -d '\r'
  )"

  before_rejected="$(
    docker exec kvstore-bench valkey-cli INFO stats |
    tr -d '\r' |
    awk -F: '/^rejected_connections:/ {print $2}'
  )"

  start_ms="$(date +%s%3N)"

  set +e

  python "$YCSB_SCRIPT" run redis \
    -P "$WORKLOAD_WIN" \
    -threads 1 \
    -p tracefile="$TRACE_WIN" \
    -p temporalscaling="$factor" \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -s \
    2>&1 |
  tee "$LOG"

  run_status="${PIPESTATUS[0]}"

  set -e

  end_ms="$(date +%s%3N)"
  external_elapsed_ms="$((end_ms - start_ms))"

  after_dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
    tr -d '\r'
  )"

  indices_size="$(
    docker exec kvstore-bench \
      valkey-cli ZCARD _indices 2>/dev/null |
    tr -d '\r'
  )"

  after_rejected="$(
    docker exec kvstore-bench valkey-cli INFO stats |
    tr -d '\r' |
    awk -F: '/^rejected_connections:/ {print $2}'
  )"

  rejected_delta="$((after_rejected - before_rejected))"

  ycsb_runtime="$(
    awk -F', ' \
      '$1 == "[OVERALL]" &&
       $2 == "RunTime(ms)" {
         value = $3
       }
       END {
         print value
       }' \
      "$LOG"
  )"

  throughput="$(
    awk -F', ' \
      '$1 == "[OVERALL]" &&
       $2 == "Throughput(ops/sec)" {
         value = $3
       }
       END {
         print value
       }' \
      "$LOG"
  )"

  insert_operations="$(
    awk -F', ' \
      '$1 == "[INSERT]" &&
       $2 == "Operations" {
         value = $3
       }
       END {
         print value + 0
       }' \
      "$LOG"
  )"

  insert_ok="$(
    awk -F', ' \
      '$1 == "[INSERT]" &&
       $2 == "Return=OK" {
         value = $3
       }
       END {
         print value + 0
       }' \
      "$LOG"
  )"

  insert_failed="$(
    awk -F', ' \
      '$1 == "[INSERT]" &&
       $2 ~ /^Return=/ &&
       $2 != "Return=OK" {
         total += $3
       }
       END {
         print total + 0
       }' \
      "$LOG"
  )"

  technical_errors="$(
    grep -Eic \
      'Exception|Connection refused|JedisConnectionException' \
      "$LOG" || true
  )"

  {
    echo "factor=$factor"
    echo "before_dbsize=$before_dbsize"
    echo "run_exit_status=$run_status"
    echo "external_elapsed_ms=$external_elapsed_ms"
    echo "ycsb_runtime_ms=$ycsb_runtime"
    echo "throughput=$throughput"
    echo "insert_operations=$insert_operations"
    echo "insert_ok=$insert_ok"
    echo "insert_failed=$insert_failed"
    echo "after_dbsize=$after_dbsize"
    echo "indices_size=$indices_size"
    echo "rejected_delta=$rejected_delta"
    echo "technical_errors=$technical_errors"
  } | tee "$STATUS_FILE"

  echo \
"$factor,$run_status,$external_elapsed_ms,$ycsb_runtime,$throughput,$insert_operations,$insert_ok,$insert_failed,$after_dbsize,$indices_size,$rejected_delta,$technical_errors" \
  >> "$SUMMARY"
done

echo
echo "========================================"
echo "Scaling test completed"
echo "RESULT_DIR=$RESULT_DIR"
echo "========================================"

column -s, -t "$SUMMARY" 2>/dev/null || cat "$SUMMARY"
