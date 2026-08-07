#!/usr/bin/env bash

set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

PRELOAD_WORKLOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_preload_port"

PORT_WORKLOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_replay_port"

ORIGINAL_WORKLOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_replay_original"

FACTORS=("0.02" "0.01" "0.005")
REPETITIONS=10

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="/c/dev/KV-replay/results/real_trace/paired_real_${TIMESTAMP}"

mkdir -p "$RESULT_DIR"

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"version,factor,repetition,order,run_exit_status,external_elapsed_ms,ycsb_runtime_ms,throughput,read_operations,read_success,read_failed,average_latency_us,p95_latency_us,p99_latency_us,preload_operations,preload_success,dbsize_before,indices_before,dbsize_after,indices_after,rejected_delta,technical_errors,valid" \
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


get_rejected() {
  docker exec kvstore-bench \
    valkey-cli INFO stats 2>/dev/null |
    tr -d '\r' |
    awk -F: '
      $1 == "rejected_connections" {
        print $2
      }
    '
}


prepare_database() {
  local preload_log="$1"

  docker exec kvstore-bench \
    valkey-cli FLUSHALL >/dev/null

  "$JAVA_HOME/bin/java.exe" \
    -cp "$PORT_CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$PRELOAD_WORKLOAD" \
    -threads 1 \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$preload_log" 2>&1

  return $?
}


run_benchmark() {
  local version="$1"
  local factor="$2"
  local repetition="$3"
  local order="$4"

  local safe_factor
  safe_factor="${factor//./_}"

  local prefix
  prefix="${version}_factor_${safe_factor}_rep_${repetition}"

  local log="$RESULT_DIR/${prefix}.txt"
  local status_file="$RESULT_DIR/${prefix}_status.txt"
  local preload_log="$RESULT_DIR/${prefix}_preload.txt"

  echo
  echo "--------------------------------------------------"
  echo "Version: $version"
  echo "Factor: $factor"
  echo "Repetition: $repetition"
  echo "Order: $order"
  echo "--------------------------------------------------"

  prepare_database "$preload_log"
  local preload_exit=$?

  local preload_operations
  preload_operations="$(
    awk -F', ' '
      $1 == "[INSERT]" && $2 == "Operations" {
        print $3
      }
    ' "$preload_log" |
    tail -n 1
  )"

  local preload_success
  preload_success="$(
    awk -F', ' '
      $1 == "[INSERT]" && $2 == "Return=OK" {
        print $3
      }
    ' "$preload_log" |
    tail -n 1
  )"

  preload_operations="${preload_operations:-0}"
  preload_success="${preload_success:-0}"

  local dbsize_before
  local indices_before

  dbsize_before="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
    tr -d '\r'
  )"

  indices_before="$(
    docker exec kvstore-bench \
      valkey-cli ZCARD _indices |
    tr -d '\r'
  )"

  if [[ "$preload_exit" -ne 0 ]] ||
     [[ "$preload_operations" -ne 752 ]] ||
     [[ "$preload_success" -ne 752 ]] ||
     [[ "$dbsize_before" -ne 753 ]] ||
     [[ "$indices_before" -ne 752 ]]
  then
    echo "ERROR: preload inválido."
    return 1
  fi

  local rejected_before
  rejected_before="$(get_rejected)"
  rejected_before="${rejected_before:-0}"

  local start_ms
  local end_ms
  local external_elapsed_ms

  start_ms="$(date +%s%3N)"

  if [[ "$version" == "original_pollfix" ]]; then

    "$JAVA_HOME/bin/java.exe" \
      -cp "$ORIGINAL_CP" \
      com.yahoo.ycsb.ClientMulti \
      -db com.yahoo.ycsb.db.RedisClient \
      -P "$ORIGINAL_WORKLOAD" \
      -threads 1 \
      -p temporalscaling="$factor" \
      -p redis.host=127.0.0.1 \
      -p redis.port=6379 \
      -t \
      >"$log" 2>&1

    run_exit_status=$?

  else

    "$JAVA_HOME/bin/java.exe" \
      -cp "$PORT_CP" \
      site.ycsb.Client \
      -db site.ycsb.db.RedisClient \
      -P "$PORT_WORKLOAD" \
      -threads 1 \
      -p temporalscaling="$factor" \
      -p redis.host=127.0.0.1 \
      -p redis.port=6379 \
      -t \
      >"$log" 2>&1

    run_exit_status=$?

  fi

  end_ms="$(date +%s%3N)"
  external_elapsed_ms=$((end_ms - start_ms))

  local rejected_after
  rejected_after="$(get_rejected)"
  rejected_after="${rejected_after:-0}"

  local rejected_delta
  rejected_delta=$((rejected_after - rejected_before))

  local runtime
  runtime="$(
    awk -F', ' '
      $1 == "[OVERALL]" &&
      $2 == "RunTime(ms)" {
        print $3
      }
    ' "$log" |
    tail -n 1
  )"

  local throughput
  throughput="$(
    awk -F', ' '
      $1 == "[OVERALL]" &&
      $2 == "Throughput(ops/sec)" {
        print $3
      }
    ' "$log" |
    tail -n 1
  )"

  local read_operations
  read_operations="$(
    awk -F', ' '
      $1 == "[READ]" &&
      $2 == "Operations" {
        print $3
      }
    ' "$log" |
    tail -n 1
  )"

  local read_success

  if [[ "$version" == "original_pollfix" ]]; then
    read_success="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "Return=0" {
          print $3
        }
      ' "$log" |
      tail -n 1
    )"
  else
    read_success="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "Return=OK" {
          print $3
        }
      ' "$log" |
      tail -n 1
    )"
  fi

  local avg_latency
  avg_latency="$(
    awk -F', ' '
      $1 == "[READ]" &&
      $2 == "AverageLatency(us)" {
        print $3
      }
    ' "$log" |
    tail -n 1
  )"

  local p95
  local p99

  if [[ "$version" == "original_pollfix" ]]; then

    p95="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "95thPercentileLatency(ms)" {
          print $3 * 1000
        }
      ' "$log" |
      tail -n 1
    )"

    p99="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "99thPercentileLatency(ms)" {
          print $3 * 1000
        }
      ' "$log" |
      tail -n 1
    )"

  else

    p95="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "95thPercentileLatency(us)" {
          print $3
        }
      ' "$log" |
      tail -n 1
    )"

    p99="$(
      awk -F', ' '
        $1 == "[READ]" &&
        $2 == "99thPercentileLatency(us)" {
          print $3
        }
      ' "$log" |
      tail -n 1
    )"

  fi

  runtime="${runtime:-0}"
  throughput="${throughput:-0}"
  read_operations="${read_operations:-0}"
  read_success="${read_success:-0}"
  avg_latency="${avg_latency:-0}"
  p95="${p95:-0}"
  p99="${p99:-0}"

  local read_failed
  read_failed=$((read_operations - read_success))

  local dbsize_after
  local indices_after

  dbsize_after="$(
    docker exec kvstore-bench \
      valkey-cli DBSIZE |
    tr -d '\r'
  )"

  indices_after="$(
    docker exec kvstore-bench \
      valkey-cli ZCARD _indices |
    tr -d '\r'
  )"

  local technical_errors
  technical_errors="$(
    grep -Ec \
      'Exception|Connection refused|JedisConnectionException|^\[ERROR\]|ERROR:' \
      "$log" || true
  )"

  local valid=0

  if [[ "$run_exit_status" -eq 0 ]] &&
     [[ "$read_operations" -eq 1000 ]] &&
     [[ "$read_success" -eq 1000 ]] &&
     [[ "$read_failed" -eq 0 ]] &&
     [[ "$preload_operations" -eq 752 ]] &&
     [[ "$preload_success" -eq 752 ]] &&
     [[ "$dbsize_before" -eq 753 ]] &&
     [[ "$indices_before" -eq 752 ]] &&
     [[ "$dbsize_after" -eq 753 ]] &&
     [[ "$indices_after" -eq 752 ]] &&
     [[ "$rejected_delta" -eq 0 ]] &&
     [[ "$technical_errors" -eq 0 ]]
  then
    valid=1
  fi

  {
    echo "version=$version"
    echo "factor=$factor"
    echo "repetition=$repetition"
    echo "order=$order"
    echo "run_exit_status=$run_exit_status"
    echo "external_elapsed_ms=$external_elapsed_ms"
    echo "ycsb_runtime_ms=$runtime"
    echo "throughput=$throughput"
    echo "read_operations=$read_operations"
    echo "read_success=$read_success"
    echo "read_failed=$read_failed"
    echo "average_latency_us=$avg_latency"
    echo "p95_latency_us=$p95"
    echo "p99_latency_us=$p99"
    echo "preload_operations=$preload_operations"
    echo "preload_success=$preload_success"
    echo "dbsize_before=$dbsize_before"
    echo "indices_before=$indices_before"
    echo "dbsize_after=$dbsize_after"
    echo "indices_after=$indices_after"
    echo "rejected_delta=$rejected_delta"
    echo "technical_errors=$technical_errors"
    echo "valid=$valid"
  } | tee "$status_file"

  echo \
"$version,$factor,$repetition,$order,$run_exit_status,$external_elapsed_ms,$runtime,$throughput,$read_operations,$read_success,$read_failed,$avg_latency,$p95,$p99,$preload_operations,$preload_success,$dbsize_before,$indices_before,$dbsize_after,$indices_after,$rejected_delta,$technical_errors,$valid" \
  >> "$SUMMARY"
}


for factor in "${FACTORS[@]}"
do
  for repetition in $(seq 1 "$REPETITIONS")
  do

    if (( repetition % 2 == 1 )); then

      run_benchmark \
        original_pollfix \
        "$factor" \
        "$repetition" \
        1

      run_benchmark \
        port \
        "$factor" \
        "$repetition" \
        2

    else

      run_benchmark \
        port \
        "$factor" \
        "$repetition" \
        1

      run_benchmark \
        original_pollfix \
        "$factor" \
        "$repetition" \
        2

    fi

  done
done


echo
echo "=================================================="
echo "Real-trace paired comparison completed"
echo "RESULT_DIR=$RESULT_DIR"
echo "=================================================="

if command -v column >/dev/null 2>&1
then
  column -s, -t "$SUMMARY"
else
  cat "$SUMMARY"
fi
