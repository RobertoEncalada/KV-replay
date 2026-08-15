#!/usr/bin/env bash

set -u
set -o pipefail

REPO="/c/dev/KV-replay"
JAVA_HOME="${JAVA_HOME:-/c/Program Files/Eclipse Adoptium/jdk-17.0.19.10-hotspot}"

ARCHIVE="$REPO/redis/target/ycsb-redis-binding-0.18.0-SNAPSHOT.tar.gz"
DIST_NAME="ycsb-redis-binding-0.18.0-SNAPSHOT"

WORKLOAD="C:/dev/KV-replay/workloads/backend_delay/workload_backend_delay_open"

if [[ ! -f "$ARCHIVE" ]]; then
  echo "ERROR: distribution archive not found"
  exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

tar -xzf "$ARCHIVE" -C "$TMP_ROOT"

DIST="$TMP_ROOT/$DIST_NAME"
CP=""

for entry in \
  "$DIST/redis-binding/conf" \
  "$DIST/conf" \
  "$DIST"/lib/*.jar
do
  [[ -e "$entry" ]] || continue

  win="$(cygpath -w "$entry")"

  if [[ -z "$CP" ]]; then
    CP="$win"
  else
    CP="$CP;$win"
  fi
done

run_ycsb() {
  local min_delay="$1"
  local max_delay="$2"
  local log="$3"

  "$JAVA_HOME/bin/java.exe" \
    -cp "$CP" \
    site.ycsb.Client \
    -db site.ycsb.db.RedisClient \
    -P "$WORKLOAD" \
    -threads 1 \
    -p backenddelayminms="$min_delay" \
    -p backenddelaymaxms="$max_delay" \
    -p redis.host=127.0.0.1 \
    -p redis.port=6379 \
    -t \
    >"$log" 2>&1
}

metric() {
  local log="$1"
  local group="$2"
  local name="$3"

  awk -F', ' \
    -v group="[$group]" \
    -v name="$name" \
    '$1 == group && $2 == name {print $3}' \
    "$log" | tail -n1
}

validate_cache() {
  local dbsize
  local zcard

  dbsize="$(
    docker exec kvstore-bench valkey-cli DBSIZE |
      tr -d '\r'
  )"

  zcard="$(
    docker exec kvstore-bench valkey-cli ZCARD _indices |
      tr -d '\r'
  )"

  [[ "$dbsize" -eq 6 && "$zcard" -eq 5 ]]
}

failures=0

echo "========================================"
echo "OPEN-LOOP BACKEND DELAY VALIDATION"
echo "========================================"


# --------------------------------------------------------
# 1. Baseline: delay disabled
# --------------------------------------------------------
docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

baseline_log="$(mktemp)"
run_ycsb 0 0 "$baseline_log"

baseline_runtime="$(metric "$baseline_log" OVERALL 'RunTime(ms)')"
baseline_backend_ops="$(metric "$baseline_log" BACKEND_DELAY Operations)"
baseline_insert_ok="$(metric "$baseline_log" INSERT 'Return=OK')"
baseline_read_failed="$(metric "$baseline_log" READ-FAILED Operations)"

baseline_valid=1

[[ "$baseline_read_failed" == "5" ]] || baseline_valid=0
[[ "$baseline_insert_ok" == "5" ]] || baseline_valid=0
[[ -z "$baseline_backend_ops" ]] || baseline_valid=0
validate_cache || baseline_valid=0

echo
echo "baseline_0ms"
echo "runtime_ms=$baseline_runtime"
echo "read_misses=$baseline_read_failed"
echo "insert_success=$baseline_insert_ok"
echo "backend_delay_operations=${baseline_backend_ops:-0}"
echo "valid=$baseline_valid"

if [[ "$baseline_valid" -ne 1 ]]; then
  failures=$((failures + 1))
fi


# --------------------------------------------------------
# 2. Fixed delay: 200 ms
# --------------------------------------------------------
docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

fixed_log="$(mktemp)"
run_ycsb 200 200 "$fixed_log"

fixed_runtime="$(metric "$fixed_log" OVERALL 'RunTime(ms)')"
fixed_ops="$(metric "$fixed_log" BACKEND_DELAY Operations)"
fixed_avg="$(metric "$fixed_log" BACKEND_DELAY 'AverageLatency(us)')"
fixed_insert_ok="$(metric "$fixed_log" INSERT 'Return=OK')"

fixed_delta=$((fixed_runtime - baseline_runtime))

fixed_avg_valid="$(
  awk -v x="$fixed_avg" '
    BEGIN {
      print (x >= 199000 && x <= 201000) ? 1 : 0
    }
  '
)"

fixed_valid=1

[[ "$fixed_ops" == "5" ]] || fixed_valid=0
[[ "$fixed_insert_ok" == "5" ]] || fixed_valid=0
[[ "$fixed_avg_valid" == "1" ]] || fixed_valid=0
validate_cache || fixed_valid=0

# Five blocking sleeps would add roughly 1000 ms.
# A generous threshold separates that serialized behavior
# from the intended overlapping open-loop backend waits.
if (( fixed_delta >= 700 )); then
  fixed_valid=0
fi

echo
echo "fixed_200ms"
echo "runtime_ms=$fixed_runtime"
echo "runtime_delta_ms=$fixed_delta"
echo "serialized_delay_ms=1000"
echo "backend_delay_operations=$fixed_ops"
echo "backend_delay_average_us=$fixed_avg"
echo "nonblocking=$([[ "$fixed_delta" -lt 700 ]] && echo 1 || echo 0)"
echo "valid=$fixed_valid"

if [[ "$fixed_valid" -ne 1 ]]; then
  failures=$((failures + 1))
fi


# --------------------------------------------------------
# 3. Random delay: 100-300 ms
# --------------------------------------------------------
docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

random_log="$(mktemp)"
run_ycsb 100 300 "$random_log"

random_runtime="$(metric "$random_log" OVERALL 'RunTime(ms)')"
random_ops="$(metric "$random_log" BACKEND_DELAY Operations)"
random_avg="$(metric "$random_log" BACKEND_DELAY 'AverageLatency(us)')"
random_min="$(metric "$random_log" BACKEND_DELAY 'MinLatency(us)')"
random_max="$(metric "$random_log" BACKEND_DELAY 'MaxLatency(us)')"
random_insert_ok="$(metric "$random_log" INSERT 'Return=OK')"

random_avg_valid="$(
  awk -v x="$random_avg" '
    BEGIN {
      print (x >= 100000 && x <= 300000) ? 1 : 0
    }
  '
)"

# Small tolerance for histogram bucket boundaries.
random_min_valid="$(
  awk -v x="$random_min" '
    BEGIN {
      print (x >= 99000 && x <= 301000) ? 1 : 0
    }
  '
)"

random_max_valid="$(
  awk -v x="$random_max" '
    BEGIN {
      print (x >= 99000 && x <= 301000) ? 1 : 0
    }
  '
)"

random_valid=1

[[ "$random_ops" == "5" ]] || random_valid=0
[[ "$random_insert_ok" == "5" ]] || random_valid=0
[[ "$random_avg_valid" == "1" ]] || random_valid=0
[[ "$random_min_valid" == "1" ]] || random_valid=0
[[ "$random_max_valid" == "1" ]] || random_valid=0
validate_cache || random_valid=0

echo
echo "random_100_300ms"
echo "runtime_ms=$random_runtime"
echo "backend_delay_operations=$random_ops"
echo "backend_delay_average_us=$random_avg"
echo "backend_delay_min_us=$random_min"
echo "backend_delay_max_us=$random_max"
echo "valid=$random_valid"

if [[ "$random_valid" -ne 1 ]]; then
  failures=$((failures + 1))
fi


# --------------------------------------------------------
# 4. Invalid negative delay
# --------------------------------------------------------
negative_log="$(mktemp)"
run_ycsb -1 100 "$negative_log"

negative_valid=0

if grep -q \
  'Backend delay must be greater than or equal to 0' \
  "$negative_log"; then
  negative_valid=1
fi

echo
echo "negative_delay"
echo "expected=configuration rejected"
echo "valid=$negative_valid"

if [[ "$negative_valid" -ne 1 ]]; then
  failures=$((failures + 1))
fi


# --------------------------------------------------------
# 5. Invalid min > max
# --------------------------------------------------------
range_log="$(mktemp)"
run_ycsb 300 100 "$range_log"

range_valid=0

if grep -q \
  'backenddelayminms must be <= backenddelaymaxms' \
  "$range_log"; then
  range_valid=1
fi

echo
echo "min_greater_than_max"
echo "expected=configuration rejected"
echo "valid=$range_valid"

if [[ "$range_valid" -ne 1 ]]; then
  failures=$((failures + 1))
fi


rm -f \
  "$baseline_log" \
  "$fixed_log" \
  "$random_log" \
  "$negative_log" \
  "$range_log"

echo
echo "========================================"

if [[ "$failures" -eq 0 ]]; then
  echo "VALIDATION: PASS"
  echo "5/5 cases valid"
else
  echo "VALIDATION: FAIL"
  echo "failures=$failures"
fi

echo "========================================"

exit "$failures"
