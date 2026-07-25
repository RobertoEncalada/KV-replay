#!/usr/bin/env bash

set -Eeuo pipefail

BASE="/c/dev/KV-replay"
RUNNER="$BASE/scripts/throughput/run_basicdb_throughput.sh"

VALKEY_CONTAINER="${VALKEY_CONTAINER:-kvstore-bench}"
PAUSE_SECONDS="${PAUSE_SECONDS:-5}"
RESTART_SETTLE_SECONDS="${RESTART_SETTLE_SECONDS:-5}"
EXPERIMENT_TAG="${EXPERIMENT_TAG:-$(date +%Y%m%d_%H%M%S)}"

if (( $# == 0 )); then
  THREAD_LEVELS=(1 2 4 8 16 32 64)
else
  THREAD_LEVELS=("$@")
fi

for threads in "${THREAD_LEVELS[@]}"; do
  if ! [[ "$threads" =~ ^[0-9]+$ ]] || (( threads < 1 )); then
    echo "[ERROR] Número de hilos inválido: $threads"
    exit 1
  fi
done

if [[ ! -x "$RUNNER" ]]; then
  echo "[ERROR] No existe o no es ejecutable:"
  echo "        $RUNNER"
  exit 1
fi

if ! grep -q 'OUTPUT_DIR_OVERRIDE' "$RUNNER"; then
  echo "[ERROR] El runner no admite OUTPUT_DIR_OVERRIDE."
  exit 1
fi

if ! docker inspect "$VALKEY_CONTAINER" >/dev/null 2>&1; then
  echo "[ERROR] No existe el contenedor $VALKEY_CONTAINER."
  exit 1
fi

ROOT="$BASE/results/throughput/replay_valkey_1m_thread_sweep_${EXPERIMENT_TAG}"

mkdir -p \
  "$ROOT/metadata" \
  "$ROOT/.temporary"

RUNS_CSV="$ROOT/metadata/runs.csv"
ORDER_CSV="$ROOT/metadata/order.csv"
RESTARTS_CSV="$ROOT/metadata/restarts.csv"

echo \
  "threads,position,version,start_iso,end_iso,throughput,runtime_ms,total_operations,log" \
  > "$RUNS_CSV"

echo \
  "threads,first,second" \
  > "$ORDER_CSV"

echo \
  "threads,position,version,valkey_started_at,dbsize_before_run" \
  > "$RESTARTS_CSV"

cat > "$ROOT/metadata/protocol.txt" <<META
Experiment: ReplayWorkload Valkey thread sweep
Operations per run: 1000000
Thread levels: ${THREAD_LEVELS[*]}
Versions: original and ported
Runs per version and level: 1
Valkey restart before every run: yes
Valkey FLUSHALL before every run: yes
Valkey DBSIZE verified as zero: yes
Restart stabilization: $RESTART_SETTLE_SECONDS seconds
Pause between runs: $PAUSE_SECONDS seconds
Order: alternating by thread level
Initial database state: empty
Persistence: disabled
META

echo "$ROOT" \
  > "$BASE/results/throughput/latest_valkey_thread_sweep_path.txt"

restart_valkey() {
  local threads="$1"
  local position="$2"
  local version="$3"

  local attempt
  local ready=0
  local dbsize
  local started_at

  echo "[VALKEY] Reiniciando el contenedor..."

  docker restart "$VALKEY_CONTAINER" >/dev/null

  for attempt in $(seq 1 60); do
    if docker exec "$VALKEY_CONTAINER" \
      valkey-cli PING 2>/dev/null \
      | tr -d '\r' \
      | grep -qx "PONG"; then

      ready=1
      break
    fi

    sleep 1
  done

  if [[ "$ready" != "1" ]]; then
    echo "[ERROR] Valkey no respondió después del reinicio."
    exit 1
  fi

  docker exec "$VALKEY_CONTAINER" \
    valkey-cli FLUSHALL >/dev/null

  dbsize="$(
    docker exec "$VALKEY_CONTAINER" \
      valkey-cli DBSIZE \
    | tr -d '\r'
  )"

  if [[ "$dbsize" != "0" ]]; then
    echo "[ERROR] Valkey no quedó vacío: DBSIZE=$dbsize"
    exit 1
  fi

  started_at="$(
    docker inspect \
      -f '{{.State.StartedAt}}' \
      "$VALKEY_CONTAINER"
  )"

  echo \
    "$threads,$position,$version,$started_at,$dbsize" \
    >> "$RESTARTS_CSV"

  echo "[VALKEY] PONG recibido."
  echo "[VALKEY] DBSIZE=0."
  echo "[VALKEY] Estabilización: $RESTART_SETTLE_SECONDS segundos."

  sleep "$RESTART_SETTLE_SECONDS"
}

run_one() {
  local version="$1"
  local threads="$2"
  local position="$3"

  local label
  local temporary_dir
  local destination_dir
  local destination
  local start_iso
  local end_iso
  local throughput
  local runtime_ms
  local total_operations

  label="$(printf '%03d' "$threads")"

  temporary_dir="$ROOT/.temporary/threads_${label}_${version}"
  destination_dir="$ROOT/threads_${label}/${version}"
  destination="$destination_dir/run_1.txt"

  rm -rf "$temporary_dir"
  mkdir -p "$temporary_dir" "$destination_dir"

  echo
  echo "------------------------------------------------------------"
  echo "Hilos:    $threads"
  echo "Posición: $position"
  echo "Versión:  $version"
  echo "------------------------------------------------------------"

  restart_valkey "$threads" "$position" "$version"

  start_iso="$(date -Iseconds)"

  echo "[RUN] Inicio: $start_iso"

  THREADS="$threads" \
  OUTPUT_DIR_OVERRIDE="$temporary_dir" \
    bash "$RUNNER" "$version" 1 valkey 0

  if [[ ! -f "$temporary_dir/run_1.txt" ]]; then
    echo "[ERROR] No se generó el log esperado:"
    echo "        $temporary_dir/run_1.txt"
    exit 1
  fi

  mv "$temporary_dir/run_1.txt" "$destination"
  rmdir "$temporary_dir" 2>/dev/null || true

  throughput="$(
    awk -F',[[:space:]]*' '
      $1 == "[HARNESS]" &&
      $2 == "CalculatedThroughput(ops/sec)" {
        print $3
        exit
      }
    ' "$destination"
  )"

  runtime_ms="$(
    awk -F',[[:space:]]*' '
      $1 == "[OVERALL]" &&
      $2 == "RunTime(ms)" {
        print $3
        exit
      }
    ' "$destination"
  )"

  total_operations="$(
    awk -F',[[:space:]]*' '
      $1 == "[HARNESS]" &&
      $2 == "TotalOperations" {
        print $3
        exit
      }
    ' "$destination"
  )"

  if [[ -z "$throughput" ]]; then
    echo "[ERROR] No se encontró throughput en:"
    echo "        $destination"
    exit 1
  fi

  if [[ -z "$runtime_ms" ]]; then
    echo "[ERROR] No se encontró runtime en:"
    echo "        $destination"
    exit 1
  fi

  if [[ "$total_operations" != "1000000" ]]; then
    echo "[ERROR] Total de operaciones inválido."
    echo "        Esperado: 1000000"
    echo "        Obtenido: $total_operations"
    echo "        Archivo:  $destination"
    exit 1
  fi

  end_iso="$(date -Iseconds)"

  echo \
    "$threads,$position,$version,$start_iso,$end_iso,$throughput,$runtime_ms,$total_operations,$destination" \
    >> "$RUNS_CSV"

  echo "[RUN] Final:      $end_iso"
  echo "[RUN] Throughput: $throughput ops/s"
}

for index in "${!THREAD_LEVELS[@]}"; do
  threads="${THREAD_LEVELS[$index]}"

  if (( index % 2 == 0 )); then
    first="original"
    second="ported"
  else
    first="ported"
    second="original"
  fi

  echo "$threads,$first,$second" >> "$ORDER_CSV"

  echo
  echo "============================================================"
  echo "NIVEL DE CONCURRENCIA: $threads HILOS"
  echo "Orden: $first -> $second"
  echo "============================================================"

  run_one "$first" "$threads" 1

  sleep "$PAUSE_SECONDS"

  run_one "$second" "$threads" 2

  if (( index < ${#THREAD_LEVELS[@]} - 1 )); then
    sleep "$PAUSE_SECONDS"
  fi
done

rmdir "$ROOT/.temporary" 2>/dev/null || true

echo
echo "============================================================"
echo "BARRIDO DE HILOS FINALIZADO"
echo "Niveles:    ${THREAD_LEVELS[*]}"
echo "Resultados: $ROOT"
echo "============================================================"
