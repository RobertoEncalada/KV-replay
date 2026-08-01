#!/usr/bin/env bash

set -euo pipefail

PORT_ROOT="/c/dev/KV-replay"
ORIGINAL_ROOT="/c/dev/KV-replay-original"

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"
ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

JAVA_HOME="/c/Program Files/Eclipse Adoptium/jdk-17.0.19.10-hotspot"
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

TRACE_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/trace_1000_insert_10ms.dat"

PORT_WORKLOAD_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/workload_scaling_1000"

ORIGINAL_WORKLOAD_WIN="C:/dev/KV-replay-original/workloads/open_loop_scaling/workload_scaling_1000_original"

FACTORS=(2.0 1.0 0.5)
REPETITIONS=10

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="$PORT_ROOT/results/port_open_loop/paired_pollfix_port_$TIMESTAMP"

mkdir -p "$RESULT_DIR"

build_classpath() {
  local dist="$1"
  local cp=""
  local entry
  local win_entry

  for entry in \
    "$dist/redis-binding/conf" \
    "$dist/conf" \
    "$dist"/lib/*.jar
  do
    [[ -e "$entry" ]] || continue

    win_entry="$(cygpath -w "$entry")"

    if [[ -z "$cp" ]]; then
      cp="$win_entry"
    else
      cp="$cp;$win_entry"
    fi
  done

  printf '%s' "$cp"
}

PORT_CP="$(build_classpath "$PORT_DIST")"
ORIGINAL_CP="$(build_classpath "$ORIGINAL_DIST")"

if [[ -z "$PORT_CP" || -z "$ORIGINAL_CP" ]]; then
  echo "ERROR: no se pudo construir uno de los classpaths."
  exit 1
fi

docker start kvstore-bench >/dev/null 2>&1 || true

VALKEY_READY=0

for attempt in $(seq 1 30); do
  if docker exec kvstore-bench valkey-cli PING 2>/dev/null |
      grep -q PONG; then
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
"version,factor,repetition,order,run_exit_status,external_elapsed_ms,ycsb_runtime_ms,throughput,insert_operations,insert_success,insert_failed,average_latency_us,p95_latency_us,p99_latency_us,dbsize,indices_size,rejected_delta,technical_errors,valid" \
> "$SUMMARY"

run_benchmark() {
  local version="$1"
  local factor="$2"
  local repetition="$3"
  local order="$4"

  local safe_factor="${factor/./_}"
  local log="$RESULT_DIR/${version}_factor_${safe_factor}_rep_${repetition}.txt"
  local status_file="$RESULT_DIR/${version}_factor_${safe_factor}_rep_${repetition}_status.txt"

  local before_rejected
  local after_rejected
  local rejected_delta
  local start_ms
  local end_ms
  local external_elapsed_ms
  local run_status

  local ycsb_runtime
  local throughput
  local insert_operations
  local insert_success
  local insert_failed
  local average_latency
  local p95_latency
  local p99_latency
  local dbsize
  local indices_size
  local technical_errors
  local valid

  echo
  echo "--------------------------------------------------"
  echo "Version: $version"
  echo "Factor: $factor"
  echo "Repetition: $repetition"
  echo "Order: $order"
  echo "--------------------------------------------------"

  docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

  dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
    tr -d '\r'
  )"

  if [[ "$dbsize" != "0" ]]; then
    echo "ERROR: FLUSHALL no dejó la base vacía."
    exit 1
  fi

  before_rejected="$(
    docker exec kvstore-bench valkey-cli INFO stats |
    tr -d '\r' |
    awk -F: '/^rejected_connections:/ {print $2}'
  )"

  start_ms="$(date +%s%3N)"

  set +e

  if [[ "$version" == "original_pollfix" ]]; then
    "$JAVA_HOME/bin/java.exe" \
      -cp "$ORIGINAL_CP" \
      com.yahoo.ycsb.ClientMulti \
      -db com.yahoo.ycsb.db.RedisClient \
      -P "$ORIGINAL_WORKLOAD_WIN" \
      -threads 1 \
      -p tracefile="$TRACE_WIN" \
      -p temporalscaling="$factor" \
      -p redis.host=127.0.0.1 \
      -p redis.port=6379 \
      -t \
      >"$log" 2>&1

    run_status=$?
  else
    "$JAVA_HOME/bin/java.exe" \
      -cp "$PORT_CP" \
      site.ycsb.Client \
      -db site.ycsb.db.RedisClient \
      -P "$PORT_WORKLOAD_WIN" \
      -threads 1 \
      -p tracefile="$TRACE_WIN" \
      -p temporalscaling="$factor" \
      -p redis.host=127.0.0.1 \
      -p redis.port=6379 \
      -t \
      >"$log" 2>&1

    run_status=$?
  fi

  set -e

  end_ms="$(date +%s%3N)"
  external_elapsed_ms="$((end_ms - start_ms))"

  dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
    tr -d '\r'
  )"

  indices_size="$(
    docker exec kvstore-bench valkey-cli ZCARD _indices 2>/dev/null |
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
      "$log"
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
      "$log"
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
      "$log"
  )"

  if [[ "$version" == "original_pollfix" ]]; then
    insert_success="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "Return=0" {
           value = $3
         }
         END {
           print value + 0
         }' \
        "$log"
    )"

    p95_latency="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "95thPercentileLatency(ms)" {
           value = $3 * 1000
         }
         END {
           print value + 0
         }' \
        "$log"
    )"

    p99_latency="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "99thPercentileLatency(ms)" {
           value = $3 * 1000
         }
         END {
           print value + 0
         }' \
        "$log"
    )"
  else
    insert_success="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "Return=OK" {
           value = $3
         }
         END {
           print value + 0
         }' \
        "$log"
    )"

    p95_latency="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "95thPercentileLatency(us)" {
           value = $3
         }
         END {
           print value + 0
         }' \
        "$log"
    )"

    p99_latency="$(
      awk -F', ' \
        '$1 == "[INSERT]" &&
         $2 == "99thPercentileLatency(us)" {
           value = $3
         }
         END {
           print value + 0
         }' \
        "$log"
    )"
  fi

  insert_failed="$((insert_operations - insert_success))"

  average_latency="$(
    awk -F', ' \
      '$1 == "[INSERT]" &&
       $2 == "AverageLatency(us)" {
         value = $3
       }
       END {
         print value + 0
       }' \
      "$log"
  )"

  technical_errors="$(
    grep -Ec \
      'Exception|Connection refused|JedisConnectionException|^\[ERROR\]|ERROR:' \
      "$log" || true
  )"

  valid=1

  [[ "$run_status" -eq 0 ]] || valid=0
  [[ "$insert_operations" -eq 1000 ]] || valid=0
  [[ "$insert_success" -eq 1000 ]] || valid=0
  [[ "$insert_failed" -eq 0 ]] || valid=0
  [[ "$dbsize" -eq 1001 ]] || valid=0
  [[ "$indices_size" -eq 1000 ]] || valid=0
  [[ "$rejected_delta" -eq 0 ]] || valid=0
  [[ "$technical_errors" -eq 0 ]] || valid=0
  [[ -n "$ycsb_runtime" ]] || valid=0
  [[ -n "$throughput" ]] || valid=0

  {
    echo "version=$version"
    echo "factor=$factor"
    echo "repetition=$repetition"
    echo "order=$order"
    echo "run_exit_status=$run_status"
    echo "external_elapsed_ms=$external_elapsed_ms"
    echo "ycsb_runtime_ms=$ycsb_runtime"
    echo "throughput=$throughput"
    echo "insert_operations=$insert_operations"
    echo "insert_success=$insert_success"
    echo "insert_failed=$insert_failed"
    echo "average_latency_us=$average_latency"
    echo "p95_latency_us=$p95_latency"
    echo "p99_latency_us=$p99_latency"
    echo "dbsize=$dbsize"
    echo "indices_size=$indices_size"
    echo "rejected_delta=$rejected_delta"
    echo "technical_errors=$technical_errors"
    echo "valid=$valid"
  } | tee "$status_file"

  echo \
"$version,$factor,$repetition,$order,$run_status,$external_elapsed_ms,$ycsb_runtime,$throughput,$insert_operations,$insert_success,$insert_failed,$average_latency,$p95_latency,$p99_latency,$dbsize,$indices_size,$rejected_delta,$technical_errors,$valid" \
  >> "$SUMMARY"
}

for factor in "${FACTORS[@]}"; do
  for repetition in $(seq 1 "$REPETITIONS"); do
    if (( repetition % 2 == 1 )); then
      run_benchmark original_pollfix "$factor" "$repetition" 1
      run_benchmark port "$factor" "$repetition" 2
    else
      run_benchmark port "$factor" "$repetition" 1
      run_benchmark original_pollfix "$factor" "$repetition" 2
    fi
  done
done

echo
echo "=================================================="
echo "Paired comparison completed"
echo "RESULT_DIR=$RESULT_DIR"
echo "=================================================="

column -s, -t "$SUMMARY" 2>/dev/null || cat "$SUMMARY"
