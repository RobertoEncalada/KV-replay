#!/usr/bin/env bash

set -u
set -o pipefail

ROOT="/c/dev/KV-replay"

TRACE="$ROOT/workloads/open_loop_scaling/trace_1000_insert_10ms.dat"

TRACE_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/trace_1000_insert_10ms.dat"

PORT_WORKLOAD_WIN="C:/dev/KV-replay/workloads/open_loop_scaling/workload_scaling_1000"

ORIGINAL_WORKLOAD_WIN="C:/dev/KV-replay-original/workloads/open_loop_scaling/workload_scaling_1000_original"

PORT_SCRIPT="/c/dev/KV-replay-dist/ycsb-redis-binding-0.18.0-SNAPSHOT/bin/ycsb"

ORIGINAL_DIST="/c/dev/KV-replay-original-pollfix-dist/ycsb-redis-binding-0.3.0-SNAPSHOT"

JAVA_HOME="/c/Program Files/Eclipse Adoptium/jdk-17.0.19.10-hotspot"

export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

REPETITIONS="${REPETITIONS:-30}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

RESULT_DIR="$ROOT/results/timing_accuracy/formal_30_$TIMESTAMP"

mkdir -p "$RESULT_DIR"


ORIGINAL_CP=$(
    for entry in \
        "$ORIGINAL_DIST/redis-binding/conf" \
        "$ORIGINAL_DIST/conf" \
        "$ORIGINAL_DIST"/lib/*.jar
    do
        [[ -e "$entry" ]] && cygpath -w "$entry"
    done | paste -sd';' -
)


SUMMARY="$RESULT_DIR/summary.csv"


run_one() {

    local version="$1"
    local repetition="$2"

    local prefix="${version}_rep_${repetition}"

    local monitor="$RESULT_DIR/${prefix}_monitor.txt"
    local ycsb="$RESULT_DIR/${prefix}_ycsb.txt"
    local analysis="$RESULT_DIR/${prefix}_analysis.csv"


    echo
    echo "========================================"
    echo "$version - repetition $repetition"
    echo "========================================"


    docker exec kvstore-bench \
        valkey-cli FLUSHALL >/dev/null


    docker exec kvstore-bench \
        sh -c 'exec timeout 15 valkey-cli MONITOR' \
        > "$monitor" 2>&1 &

    local monitor_pid=$!


    sleep 1


    if [[ "$version" == "port" ]]; then

        python "$PORT_SCRIPT" run redis \
            -P "$PORT_WORKLOAD_WIN" \
            -threads 1 \
            -p tracefile="$TRACE_WIN" \
            -p temporalscaling=1.0 \
            -p redis.host=127.0.0.1 \
            -p redis.port=6379 \
            -s \
            > "$ycsb" 2>&1

    else

        "$JAVA_HOME/bin/java.exe" \
            -cp "$ORIGINAL_CP" \
            com.yahoo.ycsb.ClientMulti \
            -db com.yahoo.ycsb.db.RedisClient \
            -P "$ORIGINAL_WORKLOAD_WIN" \
            -threads 1 \
            -p tracefile="$TRACE_WIN" \
            -p temporalscaling=1.0 \
            -p redis.host=127.0.0.1 \
            -p redis.port=6379 \
            -t \
            > "$ycsb" 2>&1

    fi


    local status=$?


    sleep 1

    wait "$monitor_pid" 2>/dev/null || true


    if [[ "$status" -ne 0 ]]; then
        echo "ERROR: $version rep $repetition status=$status"
        return 1
    fi


    python "$ROOT/scripts/accuracy/analyze_timing_accuracy.py" \
        --trace "$TRACE" \
        --monitor "$monitor" \
        --ycsb "$ycsb" \
        --version "$version" \
        --repetition "$repetition" \
        > "$analysis"

    local analysis_status=$?


    if [[ "$analysis_status" -ne 0 ]]; then
        echo "ERROR: análisis inválido en $version rep $repetition"
        return 1
    fi


    if [[ ! -f "$SUMMARY" ]]; then
        cat "$analysis" > "$SUMMARY"
    else
        tail -n 1 "$analysis" >> "$SUMMARY"
    fi


    echo "HMSET=$(grep -c '"HMSET"' "$monitor")"

    grep -E \
        '\[OVERALL\]|\[INSERT\].*(Operations|Return=)' \
        "$ycsb"

    echo "Analysis:"
    tail -n 1 "$analysis"
}


echo "========================================"
echo "FORMAL TIMING ACCURACY EXPERIMENT"
echo "Paired repetitions: $REPETITIONS"
echo "Total executions: $((REPETITIONS * 2))"
echo "========================================"


docker start kvstore-bench >/dev/null 2>&1 || true


until docker exec kvstore-bench \
    valkey-cli PING 2>/dev/null | grep -q PONG
do
    sleep 0.5
done


for repetition in $(seq 1 "$REPETITIONS")
do

    # Balanced execution order:
    #
    # odd:  original -> port
    # even: port -> original

    if (( repetition % 2 == 1 )); then

        run_one original "$repetition" || exit 1
        run_one port "$repetition" || exit 1

    else

        run_one port "$repetition" || exit 1
        run_one original "$repetition" || exit 1

    fi

done


echo
echo "========================================"
echo "EXPERIMENT COMPLETED"
echo "========================================"

echo "RESULT_DIR=$RESULT_DIR"

echo
echo "Raw summary:"
cat "$SUMMARY"

echo
echo

python "$ROOT/scripts/accuracy/summarize_timing_accuracy.py" \
    "$SUMMARY" \
    | tee "$RESULT_DIR/statistical_summary.txt"

echo
echo "Statistical summary saved to:"
echo "$RESULT_DIR/statistical_summary.txt"
