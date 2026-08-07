#!/usr/bin/env bash

set -u
set -o pipefail

JAVA_HOME="${JAVA_HOME:-/c/Program Files/Eclipse Adoptium/jdk-17.0.19.10-hotspot}"

PORT_DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"
ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

PORT_WORKLOAD="C:/dev/KV-replay/workloads/multi_instance/workload_multi_port"
ORIGINAL_WORKLOAD="C:/dev/KV-replay/workloads/multi_instance/workload_multi_original"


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

EXPECTED_1="1,3,5,7,9"
EXPECTED_2="2,4,6,8,10"

run_case() {
  local version="$1"
  local instance="$2"

  local cp
  local client
  local db
  local workload

  if [[ "$version" == "port" ]]; then
    cp="$PORT_CP"
    client="site.ycsb.Client"
    db="site.ycsb.db.RedisClient"
    workload="$PORT_WORKLOAD"
  else
    cp="$ORIGINAL_CP"
    client="com.yahoo.ycsb.ClientMulti"
    db="com.yahoo.ycsb.db.RedisClient"
    workload="$ORIGINAL_WORKLOAD"
  fi

  echo
  echo "========================================"
  echo "$version - instance $instance"
  echo "========================================"

  docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

  log="$(mktemp)"

  "$JAVA_HOME/bin/java.exe" \
    -cp "$cp" \
    "$client" \
    -db "$db" \
    -P "$workload" \
    -threads 1 \
    -p operationcount=10 \
    -p instances=2 \
    -p instanceid="$instance" \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$log" 2>&1

  status=$?

  dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
      tr -d '\r'
  )"

  zcard="$(
    docker exec kvstore-bench valkey-cli ZCARD _indices |
      tr -d '\r'
  )"

  keys="$(
    docker exec kvstore-bench \
      valkey-cli --raw ZRANGE _indices 0 -1 |
      tr -d '\r'
  )"

  normalized_keys="$(
    printf '%s\n' "$keys" |
      sed 's/^A*//' |
      sort -n |
      paste -sd, -
  )"

  if [[ "$version" == "port" ]]; then
    operations="$(
      awk -F', ' '
        $1=="[INSERT]" && $2=="Operations" {print $3}
      ' "$log" | tail -n1
    )"

    success="$(
      awk -F', ' '
        $1=="[INSERT]" && $2=="Return=OK" {print $3}
      ' "$log" | tail -n1
    )"
  else
    operations="$(
      awk -F', ' '
        $1=="[INSERT]" && $2=="Operations" {print $3}
      ' "$log" | tail -n1
    )"

    success="$(
      awk -F', ' '
        $1=="[INSERT]" && $2=="Return=0" {print $3}
      ' "$log" | tail -n1
    )"
  fi

  expected="$EXPECTED_1"

  if [[ "$instance" == "2" ]]; then
    expected="$EXPECTED_2"
  fi

  valid=1

  [[ "$status" -eq 0 ]] || valid=0
  [[ "$dbsize" -eq 6 ]] || valid=0
  [[ "$zcard" -eq 5 ]] || valid=0
  [[ "$operations" -eq 5 ]] || valid=0
  [[ "$success" -eq 5 ]] || valid=0
  [[ "$normalized_keys" == "$expected" ]] || valid=0

  echo "exit_status=$status"
  echo "operations=$operations"
  echo "success=$success"
  echo "dbsize=$dbsize"
  echo "zcard=$zcard"
  echo "keys:"
  printf '%s\n' "$keys"
  echo "normalized_keys=$normalized_keys"
  echo "expected_keys=$expected"
  echo "valid=$valid"

  rm -f "$log"

  return $((1-valid))
}

failures=0

for version in original port; do
  for instance in 1 2; do
    if ! run_case "$version" "$instance"; then
      failures=$((failures + 1))
    fi
  done
done

echo
echo "========================================"

if [[ "$failures" -eq 0 ]]; then
  echo "MULTI-INSTANCE VALIDATION: PASS"
  echo "4/4 cases valid"
else
  echo "MULTI-INSTANCE VALIDATION: FAIL"
  echo "failures=$failures"
fi

echo "========================================"

exit "$failures"
