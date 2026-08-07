#!/usr/bin/env bash

set -u
set -o pipefail

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"

WORKLOAD="C:/dev/KV-replay/workloads/saturation/workload_saturation_port"

PRELOAD="C:/dev/KV-replay/workloads/real_trace/workload_youtube_preload_port"

FACTORS=(
  "0.002"
  "0.0015"
  "0.001"
  "0.00075"
  "0.0005"
  "0.0004"
  "0.0003"
  "0.0002"
)

declare -A SCHEDULED_MS

SCHEDULED_MS["0.002"]=100887
SCHEDULED_MS["0.0015"]=75927
SCHEDULED_MS["0.001"]=50068
SCHEDULED_MS["0.00075"]=36599
SCHEDULED_MS["0.0005"]=23759
SCHEDULED_MS["0.0004"]=18359
SCHEDULED_MS["0.0003"]=12839
SCHEDULED_MS["0.0002"]=7410


TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="/c/dev/KV-replay/results/saturation/port_sweep_${TIMESTAMP}"

mkdir -p "$RESULT_DIR"

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"factor,scheduled_ms,offered_ops_s,exit_status,external_ms,runtime_ms,achieved_ops_s,schedule_ratio,throughput_ratio,read_operations,read_success,read_failed,average_latency_us,p95_latency_us,p99_latency_us,dbsize_after,indices_after,technical_errors,valid" \
> "$SUMMARY"


build_cp() {

  local cp=""

  for entry in \
    "$PORT_DIST/redis-binding/conf" \
    "$PORT_DIST/conf" \
    "$PORT_DIST"/lib/*.jar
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


PORT_CP="$(build_cp)"


docker start kvstore-bench \
  >/dev/null 2>&1 || true

until docker exec kvstore-bench \
  valkey-cli PING 2>/dev/null |
  grep -q PONG
do
  sleep 0.5
done


for factor in "${FACTORS[@]}"
do

  safe_factor="${factor//./_}"

  log="$RESULT_DIR/factor_${safe_factor}.txt"

  preload_log="$RESULT_DIR/factor_${safe_factor}_preload.txt"

  echo
  echo "============================================"
  echo "Factor: $factor"
  echo "Scheduled: ${SCHEDULED_MS[$factor]} ms"
  echo "============================================"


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
    >"$preload_log" 2>&1


  preload_ops="$(
    awk -F', ' '
      $1=="[INSERT]" &&
      $2=="Operations" {
        print $3
      }
    ' "$preload_log" |
    tail -n1
  )"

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


  if [[ "$preload_ops" -ne 752 ]] ||
     [[ "$preload_ok" -ne 752 ]] ||
     [[ "$db_before" -ne 753 ]] ||
     [[ "$indices_before" -ne 752 ]]
  then

    echo "ERROR: preload inválido"
    exit 1

  fi


  start_ms="$(date +%s%3N)"


  "$JAVA_HOME/bin/java.exe" \
    -cp "$PORT_CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$WORKLOAD" \
    -threads 1 \
    -p temporalscaling="$factor" \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$log" 2>&1

  status=$?


  end_ms="$(date +%s%3N)"

  external_ms=$((end_ms - start_ms))


  runtime="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="RunTime(ms)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"

  throughput="$(
    awk -F', ' '
      $1=="[OVERALL]" &&
      $2=="Throughput(ops/sec)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"

  read_ops="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="Operations" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"

  read_ok="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="Return=OK" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"

  avg="$(
    awk -F', ' '
      $1=="[READ]" &&
      $2=="AverageLatency(us)" {
        print $3
      }
    ' "$log" |
    tail -n1
  )"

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


  runtime="${runtime:-0}"
  throughput="${throughput:-0}"
  read_ops="${read_ops:-0}"
  read_ok="${read_ok:-0}"
  avg="${avg:-0}"
  p95="${p95:-0}"
  p99="${p99:-0}"

  read_failed=$((read_ops - read_ok))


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


  technical_errors="$(
    grep -Ec \
      'Exception|Connection refused|JedisConnectionException|^\[ERROR\]|ERROR:' \
      "$log" || true
  )"


  scheduled="${SCHEDULED_MS[$factor]}"


  offered="$(
    awk -v n=30000 \
        -v ms="$scheduled" \
        'BEGIN {
          printf "%.6f", n/(ms/1000)
        }'
  )"


  schedule_ratio="$(
    awk -v runtime="$runtime" \
        -v scheduled="$scheduled" \
        'BEGIN {
          printf "%.6f", runtime/scheduled
        }'
  )"


  throughput_ratio="$(
    awk -v achieved="$throughput" \
        -v offered="$offered" \
        'BEGIN {
          printf "%.6f", achieved/offered
        }'
  )"


  valid=0

  if [[ "$status" -eq 0 ]] &&
     [[ "$read_ops" -eq 30000 ]] &&
     [[ "$read_ok" -eq 30000 ]] &&
     [[ "$read_failed" -eq 0 ]] &&
     [[ "$db_after" -eq 753 ]] &&
     [[ "$indices_after" -eq 752 ]] &&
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
  echo "p95_latency_us=$p95"
  echo "p99_latency_us=$p99"
  echo "technical_errors=$technical_errors"
  echo "valid=$valid"


  echo \
"$factor,$scheduled,$offered,$status,$external_ms,$runtime,$throughput,$schedule_ratio,$throughput_ratio,$read_ops,$read_ok,$read_failed,$avg,$p95,$p99,$db_after,$indices_after,$technical_errors,$valid" \
  >> "$SUMMARY"

done


echo
echo "============================================"
echo "PORT SATURATION SWEEP COMPLETE"
echo "RESULT_DIR=$RESULT_DIR"
echo "============================================"

column -s, -t "$SUMMARY"
