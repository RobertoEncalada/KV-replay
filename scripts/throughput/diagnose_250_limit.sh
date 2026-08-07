#!/usr/bin/env bash

set -u

BASE="/c/dev/KV-replay"
RUNNER="$BASE/scripts/throughput/run_basicdb_throughput.sh"
CONTAINER="${VALKEY_CONTAINER:-kvstore-bench}"
THREAD_COUNT=250
COOLDOWN_SECONDS="${COOLDOWN_SECONDS:-90}"
TAG="$(date +%Y%m%d_%H%M%S)"

ROOT="$BASE/results/throughput/diagnostic_250_${TAG}"

mkdir -p \
  "$ROOT/environment" \
  "$ROOT/direct_valkey_tests"

echo "$ROOT" \
  > "$BASE/results/throughput/latest_diagnostic_250_path.txt"

snapshot_host() {
  local destination="$1"

  {
    echo "Timestamp: $(date -Iseconds)"
    echo

    echo "=== Dynamic TCP port range ==="
    MSYS_NO_PATHCONV=1 \
      cmd.exe /c "netsh int ipv4 show dynamicport tcp" \
      2>&1 \
      | tr -d '\r' \
      || true

    echo
    echo "=== Connections involving port 6379 ==="

    MSYS_NO_PATHCONV=1 \
      cmd.exe /c "netstat -ano" \
      2>&1 \
      | tr -d '\r' \
      | grep ':6379' \
      || true

    echo
    echo "=== TCP states involving port 6379 ==="

    MSYS_NO_PATHCONV=1 \
      cmd.exe /c "netstat -ano" \
      2>&1 \
      | tr -d '\r' \
      | grep ':6379' \
      | awk '
          NF >= 4 {
            state[$4]++
          }
          END {
            for (item in state) {
              print item, state[item]
            }
          }
        ' \
      | sort \
      || true

  } > "$destination"
}

snapshot_valkey() {
  local destination="$1"

  {
    echo "Timestamp: $(date -Iseconds)"
    echo

    echo "=== Container state ==="
    docker inspect \
      -f 'Status={{.State.Status}} RestartCount={{.RestartCount}} OOMKilled={{.State.OOMKilled}} StartedAt={{.State.StartedAt}}' \
      "$CONTAINER" \
      2>&1 \
      || true

    echo
    echo "=== PING ==="
    docker exec "$CONTAINER" \
      valkey-cli PING \
      2>&1 \
      || true

    echo
    echo "=== INFO clients ==="
    docker exec "$CONTAINER" \
      valkey-cli INFO clients \
      2>&1 \
      | tr -d '\r' \
      | grep -E \
        '^(connected_clients|cluster_connections|maxclients|blocked_clients|client_recent_max_input_buffer|client_recent_max_output_buffer):' \
      || true

    echo
    echo "=== INFO stats ==="
    docker exec "$CONTAINER" \
      valkey-cli INFO stats \
      2>&1 \
      | tr -d '\r' \
      | grep -E \
        '^(total_connections_received|total_commands_processed|instantaneous_ops_per_sec|rejected_connections|evicted_keys|keyspace_hits|keyspace_misses):' \
      || true

    echo
    echo "=== CONFIG maxclients ==="
    docker exec "$CONTAINER" \
      valkey-cli CONFIG GET maxclients \
      2>&1 \
      || true

    echo
    echo "=== CONFIG tcp-backlog ==="
    docker exec "$CONTAINER" \
      valkey-cli CONFIG GET tcp-backlog \
      2>&1 \
      || true

  } > "$destination"
}

reset_valkey() {
  local ready=0

  docker restart "$CONTAINER" >/dev/null

  for attempt in $(seq 1 60); do
    if docker exec "$CONTAINER" \
      valkey-cli PING 2>/dev/null \
      | tr -d '\r' \
      | grep -qx 'PONG'
    then
      ready=1
      break
    fi

    sleep 1
  done

  if [[ "$ready" != "1" ]]; then
    echo "[ERROR] Valkey no respondió después del reinicio."
    return 1
  fi

  docker exec "$CONTAINER" \
    valkey-cli FLUSHALL >/dev/null

  local dbsize

  dbsize="$(
    docker exec "$CONTAINER" \
      valkey-cli DBSIZE \
      | tr -d '\r'
  )"

  if [[ "$dbsize" != "0" ]]; then
    echo "[ERROR] DBSIZE después de FLUSHALL: $dbsize"
    return 1
  fi

  sleep 10
}

parse_case() {
  local version="$1"
  local backend="$2"
  local case_root="$3"
  local process_status="$4"

  local log="$case_root/runner_output/run_1.txt"
  local summary="$case_root/summary.txt"

  local native_total=0
  local harness_total=""
  local throughput=""
  local runtime=""
  local technical_errors=0

  if [[ -f "$log" ]]; then
    native_total="$(
      awk -F',[[:space:]]*' '
        $2 == "Operations" &&
        $1 ~ /^\[(READ|READ-FAILED|UPDATE|UPDATE-FAILED|INSERT|INSERT-FAILED|DELETE|DELETE-FAILED|SCAN|SCAN-FAILED)\]$/ {
          total += $3
        }

        END {
          print total + 0
        }
      ' "$log"
    )"

    harness_total="$(
      awk -F',[[:space:]]*' '
        $1 == "[HARNESS]" &&
        $2 == "TotalOperations" {
          print $3
          exit
        }
      ' "$log"
    )"

    throughput="$(
      awk -F',[[:space:]]*' '
        $1 == "[HARNESS]" &&
        $2 == "CalculatedThroughput(ops/sec)" {
          print $3
          exit
        }
      ' "$log"
    )"

    runtime="$(
      awk -F',[[:space:]]*' '
        $1 == "[OVERALL]" &&
        $2 == "RunTime(ms)" {
          print $3
          exit
        }
      ' "$log"
    )"
  fi

  technical_errors="$(
    {
      [[ -f "$log" ]] && cat "$log"
      [[ -f "$case_root/console.txt" ]] && cat "$case_root/console.txt"
    } |
      grep -Eic \
        'JedisConnectionException|Connection refused|No buffer space available|maximum connections reached|OutOfMemoryError|unable to create native thread|BUILD FAILURE|ClassNotFoundException|NoClassDefFoundError' \
      || true
  )"

  {
    echo "case=$(basename "$case_root")"
    echo "version=$version"
    echo "backend=$backend"
    echo "threads=$THREAD_COUNT"
    echo "process_status=$process_status"
    echo "native_total_operations=$native_total"
    echo "harness_total_operations=${harness_total:-missing}"
    echo "throughput_ops_sec=${throughput:-missing}"
    echo "runtime_ms=${runtime:-missing}"
    echo "technical_error_matches=$technical_errors"
    echo
    echo "Operation counters:"

    if [[ -f "$log" ]]; then
      grep -E \
        '^\[(READ|READ-FAILED|UPDATE|UPDATE-FAILED|INSERT|INSERT-FAILED|DELETE|DELETE-FAILED|SCAN|SCAN-FAILED)\], (Operations|Return=)' \
        "$log" \
        || true
    else
      echo "run_1.txt missing"
    fi

  } > "$summary"
}

run_case() {
  local version="$1"
  local backend="$2"
  local label="$3"

  local case_root="$ROOT/$label"
  local runner_output="$case_root/runner_output"
  local process_status

  rm -rf "$case_root"

  mkdir -p \
    "$runner_output" \
    "$case_root/environment"

  echo
  echo "============================================================"
  echo "CASO: $label"
  echo "Versión: $version"
  echo "Backend: $backend"
  echo "Hilos:   $THREAD_COUNT"
  echo "============================================================"

  if [[ "$backend" == "valkey" ]]; then
    reset_valkey || return 1
  fi

  snapshot_host \
    "$case_root/environment/host_before.txt"

  if [[ "$backend" == "valkey" ]]; then
    snapshot_valkey \
      "$case_root/environment/valkey_before.txt"
  fi

  THREADS="$THREAD_COUNT" \
  OUTPUT_DIR_OVERRIDE="$runner_output" \
    bash "$RUNNER" \
      "$version" \
      1 \
      "$backend" \
      0 \
      > "$case_root/console.txt" \
      2>&1

  process_status=$?

  snapshot_host \
    "$case_root/environment/host_after.txt"

  if [[ "$backend" == "valkey" ]]; then
    snapshot_valkey \
      "$case_root/environment/valkey_after.txt"

    docker logs \
      --tail 200 \
      "$CONTAINER" \
      > "$case_root/environment/valkey_container_logs.txt" \
      2>&1 \
      || true
  fi

  parse_case \
    "$version" \
    "$backend" \
    "$case_root" \
    "$process_status"

  cat "$case_root/summary.txt"

  return 0
}

run_direct_valkey_test() {
  local mode="$1"
  local destination="$ROOT/direct_valkey_tests/$mode"

  mkdir -p "$destination"

  echo
  echo "============================================================"
  echo "DIRECT VALKEY TEST: $mode"
  echo "============================================================"

  reset_valkey || return 1

  snapshot_valkey \
    "$destination/valkey_before.txt"

  snapshot_host \
    "$destination/host_before.txt"

  if [[ "$mode" == "inside_container" ]]; then
    docker exec "$CONTAINER" \
      valkey-benchmark \
      -h 127.0.0.1 \
      -p 6379 \
      -c 250 \
      -n 200000 \
      -t get,set \
      -q \
      > "$destination/benchmark.txt" \
      2>&1

    echo "$?" \
      > "$destination/exit_status.txt"
  else
    docker run \
      --rm \
      valkey/valkey:8.0.1-alpine \
      valkey-benchmark \
      -h host.docker.internal \
      -p 6379 \
      -c 250 \
      -n 200000 \
      -t get,set \
      -q \
      > "$destination/benchmark.txt" \
      2>&1

    echo "$?" \
      > "$destination/exit_status.txt"
  fi

  snapshot_host \
    "$destination/host_after.txt"

  snapshot_valkey \
    "$destination/valkey_after.txt"

  cat "$destination/benchmark.txt"
}

echo "============================================================"
echo "DIAGNÓSTICO DEL LÍMITE DE 250 HILOS"
echo "============================================================"
echo "Resultados: $ROOT"
echo

snapshot_host \
  "$ROOT/environment/host_initial.txt"

snapshot_valkey \
  "$ROOT/environment/valkey_initial.txt"

echo
echo "Esperando 120 segundos para reducir conexiones TIME_WAIT..."
sleep 120

# Prueba sin red: separa problemas de hilos/KV-replay de problemas TCP.
run_case original basicdb basicdb_original_250
run_case ported basicdb basicdb_ported_250

# Primera ronda contra Valkey.
run_case original valkey round1_original_valkey_250

echo
echo "Cooldown de $COOLDOWN_SECONDS segundos..."
sleep "$COOLDOWN_SECONDS"

run_case ported valkey round1_ported_valkey_250

echo
echo "Cooldown de $COOLDOWN_SECONDS segundos..."
sleep "$COOLDOWN_SECONDS"

# Segunda ronda con orden invertido.
run_case ported valkey round2_ported_valkey_250

echo
echo "Cooldown de $COOLDOWN_SECONDS segundos..."
sleep "$COOLDOWN_SECONDS"

run_case original valkey round2_original_valkey_250

echo
echo "Cooldown de $COOLDOWN_SECONDS segundos..."
sleep "$COOLDOWN_SECONDS"

# Prueba Valkey sin KV-replay/Jedis.
run_direct_valkey_test inside_container

echo
echo "Cooldown de $COOLDOWN_SECONDS segundos..."
sleep "$COOLDOWN_SECONDS"

run_direct_valkey_test through_docker_host

{
  echo "# Resumen del diagnóstico de 250 hilos"
  echo

  for summary in "$ROOT"/*/summary.txt; do
    [[ -f "$summary" ]] || continue

    echo "============================================================"
    cat "$summary"
    echo
  done

  echo "============================================================"
  echo "DIRECT VALKEY: inside_container"
  cat "$ROOT/direct_valkey_tests/inside_container/benchmark.txt" \
    2>/dev/null \
    || true

  echo
  echo "============================================================"
  echo "DIRECT VALKEY: through_docker_host"
  cat "$ROOT/direct_valkey_tests/through_docker_host/benchmark.txt" \
    2>/dev/null \
    || true

} > "$ROOT/diagnostic_summary.txt"

echo
echo "============================================================"
echo "DIAGNÓSTICO FINALIZADO"
echo "============================================================"
echo "Resultados:"
echo "$ROOT"
echo
echo "Resumen:"
echo "$ROOT/diagnostic_summary.txt"
