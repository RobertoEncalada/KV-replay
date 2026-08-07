#!/usr/bin/env bash

set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

PRELOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_preload_port"

PORT_WORKLOAD="C:/dev/KV-replay/workloads/saturation/workload_saturation_port"

ORIGINAL_WORKLOAD="C:/dev/KV-replay/workloads/saturation/workload_saturation_original"

FACTORS=(
  "0.00026"
  "0.00024"
  "0.00022"
  "0.00020"
  "0.00018"
)

REPETITIONS=10


declare -A SCHEDULED_MS

SCHEDULED_MS["0.00026"]=10500
SCHEDULED_MS["0.00024"]=9510
SCHEDULED_MS["0.00022"]=8550
SCHEDULED_MS["0.00020"]=7410
SCHEDULED_MS["0.00018"]=6030


TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="/c/dev/KV-replay/results/saturation/paired_saturation_${TIMESTAMP}"

mkdir -p "$RESULT_DIR"

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"version,factor,repetition,order,scheduled_ms,offered_ops_s,run_exit_status,external_elapsed_ms,runtime_ms,achieved_ops_s,schedule_ratio,throughput_ratio,read_operations,read_success,read_failed,average_latency_us,p95_reported,p99_reported,preload_operations,preload_success,dbsize_before,indices_before,dbsize_after,indices_after,rejected_delta,technical_errors,valid" \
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


docker start kvstore-bench \
  >/dev/null 2>&1 || true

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

  local log="$1"

  docker exec kvstore-bench \
    valkey-cli FLUSHALL \
    >/dev/null

  "$JAVA_HOME/bin/java.exe" \
    -cp "$PORT_CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$PRELOAD" \
    -threads 1 \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$log" 2>&1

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
  local preload_log="$RESULT_DIR/${prefix}_preload.txt"

  echo
  echo "================================================"
  echo "Version: $version"
  echo "Factor: $factor"
  echo "Repetition: $repetition"
  echo "Order: $order"
  echo "================================================"


  prepare_database "$preload_log"
  local preload_status=$?


  local preload_ops

  preload_ops="$(
    awk -F', ' '
      $1=="[INSERT]" &&
      $2=="Operations" {
        print $3
      }
    ' "$preload_log" |
    tail -n1
  )"


  local preload_ok

  preload_ok="$(
    awk -F', ' '
      $1=="[INSERT]" &&
      $2=="Return=OK" {
        print $3
      }
    ' "$preload_log" |
    tail -n1
  )"


  preload_ops="${preload_ops:-0}"
  preload_ok="${preload_ok:-0}"


  local db_before
  local indices_before

  db_before="$(
    docker exec kvstore-bench \
      valkey-cli DBSIZE |
    tr -d '\r'
  )"

  indices_before="$(
    docker exec kvstore-bench \
      valkey-cli ZCARD _indices |
    tr -d '\r'
  )"


  if [[ "$preload_status" -ne 0 ]] ||
     [[ "$preload_ops" -ne 752 ]] ||
     [[ "$preload_ok" -ne 752 ]] ||
     [[ "$db_before" -ne 753 ]] ||
     [[ "$indices_before" -ne 752 ]]
  then

    echo "ERROR: preload inválido"
    return 1

  fi


  local rejected_before

  rejected_before="$(get_rejected)"
  rejected_before="${rejected_before:-0}"


  local start_ms
  local end_ms

  start_ms="$(date +%s%3N)"


  if [[ "$version" == "original_pollfix" ]]
  then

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

  fi

  local status=$?

  end_ms="$(date +%s%3N)"

  local external_ms
  external_ms=$((end_ms - start_ms))


  local rejected_after

  rejected_after="$(get_rejected)"
  rejected_after="${rejected_after:-0}"

  local rejected_delta
  rejected_delta=$((rejected_after - rejected_before))


  local runtime

  runtime="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="RunTime(ms)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"


  local throughput

  throughput="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="Throughput(ops/sec)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"


  local read_ops

  read_ops="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="Operations" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"


  local read_ok

  if [[ "$version" == "original_pollfix" ]]
  then

    read_ok="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="Return=0" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

  else

    read_ok="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="Return=OK" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

  fi


  local avg

  avg="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="AverageLatency(us)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"


  local p95
  local p99

  if [[ "$version" == "original_pollfix" ]]
  then

    p95="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="95thPercentileLatency(ms)" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

    p99="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="99thPercentileLatency(ms)" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

  else

    p95="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="95thPercentileLatency(us)" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

    p99="$(
      awk -F', ' '
        $1=="[READ]" &&
        $2=="99thPercentileLatency(us)" {
          print $3
        }
      ' "$log" |
      tail -n1
    )"

  fi


  runtime="${runtime:-0}"
  throughput="${throughput:-0}"
  read_ops="${read_ops:-0}"
  read_ok="${read_ok:-0}"
  avg="${avg:-0}"
  p95="${p95:-0}"
  p99="${p99:-0}"


  local read_failed
  read_failed=$((read_ops - read_ok))


  local db_after
  local indices_after

  db_after="$(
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


  local scheduled
  scheduled="${SCHEDULED_MS[$factor]}"


  local offered

  offered="$(
    awk \
      -v n=30000 \
      -v ms="$scheduled" \
      'BEGIN {
        printf "%.6f",
          n/(ms/1000)
      }'
  )"


  local schedule_ratio

  schedule_ratio="$(
    awk \
      -v runtime="$runtime" \
      -v scheduled="$scheduled" \
      'BEGIN {
        printf "%.6f",
          runtime/scheduled
      }'
  )"


  local throughput_ratio

  throughput_ratio="$(
    awk \
      -v achieved="$throughput" \
      -v offered="$offered" \
      'BEGIN {
        printf "%.6f",
          achieved/offered
      }'
  )"


  local valid=0

  if [[ "$status" -eq 0 ]] &&
     [[ "$read_ops" -eq 30000 ]] &&
     [[ "$read_ok" -eq 30000 ]] &&
     [[ "$read_failed" -eq 0 ]] &&
     [[ "$db_after" -eq 753 ]] &&
     [[ "$indices_after" -eq 752 ]] &&
     [[ "$rejected_delta" -eq 0 ]] &&
     [[ "$technical_errors" -eq 0 ]]
  then
    valid=1
  fi


  echo "exit_status=$status"
  echo "scheduled_ms=$scheduled"
  echo "runtime_ms=$runtime"
  echo "external_ms=$external_ms"
  echo "offered_ops_s=$offered"
  echo "achieved_ops_s=$throughput"
  echo "schedule_ratio=$schedule_ratio"
  echo "throughput_ratio=$throughput_ratio"
  echo "READ=$read_ok/$read_ops"
  echo "average_latency_us=$avg"
  echo "p95_reported=$p95"
  echo "p99_reported=$p99"
  echo "rejected_delta=$rejected_delta"
  echo "technical_errors=$technical_errors"
  echo "valid=$valid"


  echo \
"$version,$factor,$repetition,$order,$scheduled,$offered,$status,$external_ms,$runtime,$throughput,$schedule_ratio,$throughput_ratio,$read_ops,$read_ok,$read_failed,$avg,$p95,$p99,$preload_ops,$preload_ok,$db_before,$indices_before,$db_after,$indices_after,$rejected_delta,$technical_errors,$valid" \
  >> "$SUMMARY"
}


for factor in "${FACTORS[@]}"
do

  for repetition in $(seq 1 "$REPETITIONS")
  do

    if (( repetition % 2 == 1 ))
    then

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
echo "================================================"
echo "PAIRED SATURATION COMPARISON COMPLETE"
echo "RESULT_DIR=$RESULT_DIR"
echo "================================================"

if command -v column >/dev/null 2>&1
then
  column -s, -t "$SUMMARY"
else
  cat "$SUMMARY"
fi
