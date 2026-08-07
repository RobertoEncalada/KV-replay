#!/usr/bin/env bash

set -Eeuo pipefail

BASE="/c/dev/KV-replay"
CONTAINER="kvstore-bench"
TAG="$(date +%Y%m%d_%H%M%S)"

ROOT="$BASE/results/throughput/diagnostic_host_connections/host_connections_${TAG}"
PS_SCRIPT="$BASE/scripts/throughput/test_host_connections.ps1"
PS_SCRIPT_WINDOWS="$(cygpath -w "$PS_SCRIPT")"

mkdir -p "$ROOT"

echo "$ROOT" \
  > "$BASE/results/throughput/latest_host_connection_diagnostic.txt"

reset_valkey() {
  docker restart "$CONTAINER" >/dev/null

  for attempt in $(seq 1 60); do
    if docker exec "$CONTAINER" \
      valkey-cli PING 2>/dev/null \
      | tr -d '\r' \
      | grep -qx PONG
    then
      break
    fi

    sleep 1
  done

  docker exec "$CONTAINER" \
    valkey-cli FLUSHALL >/dev/null

  sleep 5
}

snapshot_valkey() {
  local destination="$1"

  {
    echo "=== CLIENTS ==="

    docker exec "$CONTAINER" \
      valkey-cli INFO clients \
      | tr -d '\r' \
      | grep -E \
        '^(connected_clients|maxclients|blocked_clients):'

    echo
    echo "=== STATS ==="

    docker exec "$CONTAINER" \
      valkey-cli INFO stats \
      | tr -d '\r' \
      | grep -E \
        '^(total_connections_received|rejected_connections|instantaneous_ops_per_sec):'
  } > "$destination"
}

run_case() {
  local label="$1"
  local count="$2"
  local batch="$3"
  local delay="$4"

  local case_root="$ROOT/$label"
  local case_windows

  mkdir -p "$case_root"

  case_windows="$(cygpath -w "$case_root")"

  echo
  echo "============================================================"
  echo "$label"
  echo "Conexiones: $count"
  echo "Lote:       $batch"
  echo "Espera:     $delay ms"
  echo "============================================================"

  reset_valkey
  snapshot_valkey "$case_root/valkey_before.txt"

  MSYS_NO_PATHCONV=1 \
  powershell.exe \
    -NoProfile \
    -ExecutionPolicy Bypass \
    -File "$PS_SCRIPT_WINDOWS" \
    -Count "$count" \
    -BatchSize "$batch" \
    -DelayMs "$delay" \
    -HoldSeconds 15 \
    -OutputDirectory "$case_windows" \
    > "$case_root/console.txt" \
    2>&1 &

  local test_pid=$!

  sleep 5

  snapshot_valkey "$case_root/valkey_during.txt"

  wait "$test_pid"

  snapshot_valkey "$case_root/valkey_after.txt"

  cat "$case_root/console.txt"
  cat "$case_root/summary.txt"

  echo
  echo "Valkey durante la prueba:"

  cat "$case_root/valkey_during.txt"

  echo
  echo "Cooldown de 60 segundos..."
  sleep 60
}

run_case burst_200 200 200 0
run_case burst_250 250 250 0
run_case staggered_250 250 25 250

{
  echo "# Diagnóstico de conexiones desde Windows"
  echo

  for summary in "$ROOT"/*/summary.txt
  do
    echo "============================================================"
    echo "$(basename "$(dirname "$summary")")"
    cat "$summary"
    echo

    echo "Valkey durante la prueba:"
    cat "$(dirname "$summary")/valkey_during.txt"
    echo
  done
} > "$ROOT/final_summary.txt"

echo
echo "Resultados:"
echo "$ROOT"
echo
cat "$ROOT/final_summary.txt"
