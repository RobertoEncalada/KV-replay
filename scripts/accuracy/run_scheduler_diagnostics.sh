#!/usr/bin/env bash

set -u
set -o pipefail

ROOT="/c/dev/KV-replay"

DIST="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT"
YCSB="$DIST/bin/ycsb"

WORKLOAD="C:/dev/KV-replay/workloads/open_loop_scaling/workload_scaling_1000"
TRACE="C:/dev/KV-replay/workloads/open_loop_scaling/trace_1000_insert_10ms.dat"

JAVA_HOME="/c/Program Files/Eclipse Adoptium/jdk-17.0.19.10-hotspot"

export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

REPETITIONS="${REPETITIONS:-5}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
RESULT_DIR="$ROOT/results/timing_accuracy/scheduler_diag_$TIMESTAMP"

mkdir -p "$RESULT_DIR"

SUMMARY="$RESULT_DIR/summary.csv"

echo \
"rep,events,deadline_mean_ms,deadline_mae_ms,deadline_median_error_ms,run_mean_ms,run_mae_ms,run_median_error_ms,run_p90_error_ms,lateness_mean_ms,lateness_median_ms,lateness_p90_ms,lateness_p95_ms,lateness_max_ms,monitor_mean_ms,monitor_mae_ms,monitor_median_error_ms,monitor_p90_error_ms,downstream_mean_abs_delta_ms,downstream_median_abs_delta_ms,downstream_p90_abs_delta_ms" \
> "$SUMMARY"

analyze_run() {

    local rep="$1"
    local sched="$2"
    local monitor="$3"

    python - "$rep" "$sched" "$monitor" <<'PY'
import csv
import re
import statistics
import sys
from decimal import Decimal

rep = int(sys.argv[1])
scheduler_file = sys.argv[2]
monitor_file = sys.argv[3]

internal = {}

with open(scheduler_file, newline="", encoding="utf-8") as f:
    for row in csv.DictReader(f):

        m = re.search(r"(scale-key-\d+)", row["key"])

        if not m:
            continue

        internal[m.group(1)] = {
            "deadline": int(row["deadline_ns"]),
            "run": int(row["run_start_ns"]),
        }

pattern = re.compile(
    r'^([0-9]+\.[0-9]+).*"HMSET"\s+"[^"]*(scale-key-\d+)"'
)

monitor = {}

with open(monitor_file, encoding="utf-8", errors="replace") as f:
    for line in f:

        m = pattern.search(line)

        if m:
            # Decimal avoids cancellation caused by converting a large
            # epoch timestamp directly to float milliseconds.
            monitor[m.group(2)] = Decimal(m.group(1)) * Decimal(1000)

keys = sorted(
    internal,
    key=lambda k: int(k.split("-")[-1])
)

if len(keys) != 1000:
    raise SystemExit(
        f"ERROR rep {rep}: scheduler events={len(keys)}, expected=1000"
    )

if len(monitor) != 1000:
    raise SystemExit(
        f"ERROR rep {rep}: monitor events={len(monitor)}, expected=1000"
    )

missing = [k for k in keys if k not in monitor]

if missing:
    raise SystemExit(
        f"ERROR rep {rep}: missing monitor keys={missing[:10]}"
    )

def percentile(values, p):
    ordered = sorted(values)
    return ordered[round((len(ordered) - 1) * p / 100)]

deadline_ia = [
    (
        internal[keys[i]]["deadline"]
        - internal[keys[i-1]]["deadline"]
    ) / 1_000_000.0
    for i in range(1, len(keys))
]

run_ia = [
    (
        internal[keys[i]]["run"]
        - internal[keys[i-1]]["run"]
    ) / 1_000_000.0
    for i in range(1, len(keys))
]

monitor_ia = [
    float(
        monitor[keys[i]]
        - monitor[keys[i-1]]
    )
    for i in range(1, len(keys))
]

deadline_error = [
    abs(x - 10.0)
    for x in deadline_ia
]

run_error = [
    abs(x - 10.0)
    for x in run_ia
]

monitor_error = [
    abs(x - 10.0)
    for x in monitor_ia
]

lateness = [
    (
        internal[k]["run"]
        - internal[k]["deadline"]
    ) / 1_000_000.0
    for k in keys
]

downstream_delta = [
    abs(monitor_ia[i] - run_ia[i])
    for i in range(len(run_ia))
]

values = [
    rep,
    len(keys),

    statistics.mean(deadline_ia),
    statistics.mean(deadline_error),
    statistics.median(deadline_error),

    statistics.mean(run_ia),
    statistics.mean(run_error),
    statistics.median(run_error),
    percentile(run_error, 90),

    statistics.mean(lateness),
    statistics.median(lateness),
    percentile(lateness, 90),
    percentile(lateness, 95),
    max(lateness),

    statistics.mean(monitor_ia),
    statistics.mean(monitor_error),
    statistics.median(monitor_error),
    percentile(monitor_error, 90),

    statistics.mean(downstream_delta),
    statistics.median(downstream_delta),
    percentile(downstream_delta, 90),
]

print(",".join(str(x) for x in values))
PY
}

echo "========================================"
echo "SCHEDULER DIAGNOSTIC"
echo "Repetitions: $REPETITIONS"
echo "Result dir: $RESULT_DIR"
echo "========================================"

if [[ ! -f "$YCSB" ]]; then
    echo "ERROR: YCSB distribution not found:"
    echo "$YCSB"
    exit 1
fi

docker restart kvstore-bench >/dev/null

sleep 2

until docker exec kvstore-bench valkey-cli PING 2>/dev/null | grep -q PONG
do
    sleep 0.5
done

for rep in $(seq 1 "$REPETITIONS")
do

    echo
    echo "========================================"
    echo "REPETITION $rep / $REPETITIONS"
    echo "========================================"

    PREFIX="$RESULT_DIR/rep_$rep"

    SCHEDULER_FILE="${PREFIX}_scheduler.csv"
    MONITOR_FILE="${PREFIX}_monitor.txt"
    YCSB_FILE="${PREFIX}_ycsb.txt"

    docker exec kvstore-bench valkey-cli FLUSHALL >/dev/null

    export KVREPLAY_SCHEDULER_TIMING_FILE="$SCHEDULER_FILE"

    # Convert the Git Bash path to Windows format for Java.
    export KVREPLAY_SCHEDULER_TIMING_FILE="$(
        cygpath -w "$KVREPLAY_SCHEDULER_TIMING_FILE"
    )"

    docker exec kvstore-bench \
        sh -c 'exec timeout 15 valkey-cli MONITOR' \
        > "$MONITOR_FILE" 2>&1 &

    MONITOR_PID=$!

    sleep 1

    python "$YCSB" run redis \
        -P "$WORKLOAD" \
        -threads 1 \
        -p tracefile="$TRACE" \
        -p temporalscaling=1.0 \
        -p redis.host=127.0.0.1 \
        -p redis.port=6379 \
        -s \
        > "$YCSB_FILE" 2>&1

    RUN_STATUS=$?

    wait "$MONITOR_PID" 2>/dev/null || true

    unset KVREPLAY_SCHEDULER_TIMING_FILE

    if [[ "$RUN_STATUS" -ne 0 ]]; then
        echo "ERROR: YCSB failed in repetition $rep"
        cat "$YCSB_FILE"
        exit 1
    fi

    if [[ ! -f "$SCHEDULER_FILE" ]]; then
        echo "ERROR: scheduler CSV was not created in repetition $rep"
        exit 1
    fi

    SCHED_LINES=$(wc -l < "$SCHEDULER_FILE")
    HMSET_COUNT=$(grep -c '"HMSET"' "$MONITOR_FILE")

    INSERT_COUNT=$(
        grep '\[INSERT\], Operations' "$YCSB_FILE" \
        | tail -1 \
        | awk -F', ' '{print $3}'
    )

    echo "scheduler lines = $SCHED_LINES"
    echo "HMSET           = $HMSET_COUNT"
    echo "INSERT ops      = $INSERT_COUNT"

    if [[ "$SCHED_LINES" -ne 1001 ]]; then
        echo "ERROR: expected 1001 scheduler CSV lines"
        exit 1
    fi

    if [[ "$HMSET_COUNT" -ne 1000 ]]; then
        echo "ERROR: expected 1000 HMSET operations"
        exit 1
    fi

    if [[ "$INSERT_COUNT" != "1000" ]]; then
        echo "ERROR: expected 1000 INSERT operations"
        exit 1
    fi

    ROW=$(analyze_run \
        "$rep" \
        "$SCHEDULER_FILE" \
        "$MONITOR_FILE"
    )

    if [[ "$?" -ne 0 ]]; then
        echo "ERROR: diagnostic analysis failed in repetition $rep"
        exit 1
    fi

    echo "$ROW" >> "$SUMMARY"

    echo
    echo "YCSB:"
    grep -E \
        '\[OVERALL\]|\[INSERT\].*(Operations|Return=)' \
        "$YCSB_FILE"

    echo
    echo "Diagnostic row:"
    echo "$ROW"

done

echo
echo "========================================"
echo "ALL RUNS COMPLETED"
echo "========================================"

echo "RESULT_DIR=$RESULT_DIR"

echo
echo "===== PER-RUN SUMMARY ====="
column -s, -t "$SUMMARY" 2>/dev/null || cat "$SUMMARY"

echo
echo "===== AGGREGATE ====="

python - "$SUMMARY" <<'PY'
import csv
import statistics
import sys

path = sys.argv[1]

with open(path, newline="", encoding="utf-8") as f:
    rows = list(csv.DictReader(f))

metrics = [
    ("deadline_mae_ms", "Deadline MAE"),
    ("run_mae_ms", "Run MAE"),
    ("run_median_error_ms", "Run median error"),
    ("lateness_mean_ms", "Scheduler lateness mean"),
    ("lateness_median_ms", "Scheduler lateness median"),
    ("lateness_p90_ms", "Scheduler lateness P90"),
    ("monitor_mae_ms", "MONITOR MAE"),
    ("downstream_mean_abs_delta_ms", "Run -> server mean delta"),
    ("downstream_median_abs_delta_ms", "Run -> server median delta"),
]

print(f"Runs: {len(rows)}")
print()

for key, label in metrics:

    values = [
        float(row[key])
        for row in rows
    ]

    mean = statistics.mean(values)

    sd = (
        statistics.stdev(values)
        if len(values) > 1
        else 0.0
    )

    print(
        f"{label:30s} "
        f"mean={mean:8.4f} ms  "
        f"sd={sd:8.4f}"
    )

print()
print("Individual deadline/run/monitor MAE:")

for row in rows:
    print(
        f"rep {row['rep']}: "
        f"deadline={float(row['deadline_mae_ms']):.4f} ms  "
        f"run={float(row['run_mae_ms']):.4f} ms  "
        f"monitor={float(row['monitor_mae_ms']):.4f} ms"
    )
PY
