#!/usr/bin/env bash

set -Eeuo pipefail

PAIRS="${1:-10}"
THREADS="${THREADS:-1}"

BASE="/c/dev/KV-replay"
RUNNER="$BASE/scripts/throughput/run_basicdb_throughput.sh"

VALKEY_CONTAINER="${VALKEY_CONTAINER:-kvstore-bench}"
PAUSE_SECONDS="${PAUSE_SECONDS:-5}"
RESTART_SETTLE_SECONDS="${RESTART_SETTLE_SECONDS:-5}"
EXPERIMENT_TAG="${EXPERIMENT_TAG:-$(date +%Y%m%d_%H%M%S)}"

ROOT="$BASE/results/throughput/replay_valkey_1m_paired_restart_${EXPERIMENT_TAG}"

if ! [[ "$PAIRS" =~ ^[0-9]+$ ]] || (( PAIRS < 1 )); then
  echo "[ERROR] PAIRS debe ser un entero mayor o igual que 1."
  exit 1
fi

if [[ ! -x "$RUNNER" ]]; then
  echo "[ERROR] El runner no existe o no es ejecutable:"
  echo "        $RUNNER"
  exit 1
fi

if ! grep -q 'OUTPUT_DIR_OVERRIDE' "$RUNNER"; then
  echo "[ERROR] El runner no soporta OUTPUT_DIR_OVERRIDE."
  exit 1
fi

if ! docker inspect "$VALKEY_CONTAINER" >/dev/null 2>&1; then
  echo "[ERROR] No existe el contenedor $VALKEY_CONTAINER."
  exit 1
fi

mkdir -p \
  "$ROOT/original" \
  "$ROOT/ported" \
  "$ROOT/temporary" \
  "$ROOT/metadata"

RUNS_CSV="$ROOT/metadata/runs.csv"
ORDER_CSV="$ROOT/metadata/order.csv"
RESTARTS_CSV="$ROOT/metadata/restarts.csv"

echo \
  "pair,position,version,start_iso,end_iso,throughput,total_operations,log" \
  > "$RUNS_CSV"

echo \
  "pair,first,second" \
  > "$ORDER_CSV"

echo \
  "pair,position,version,restart_started_at,dbsize_before_run" \
  > "$RESTARTS_CSV"

cat > "$ROOT/metadata/experiment_protocol.txt" <<META
Experiment: ReplayWorkload paired benchmark with Valkey restart
Pairs: $PAIRS
Operations per run: 1000000
Threads: $THREADS
Valkey container: $VALKEY_CONTAINER
Valkey restart before every measured run: yes
Valkey FLUSHALL after restart: yes
DBSIZE verified as zero before every run: yes
Stabilization after restart: $RESTART_SETTLE_SECONDS seconds
Pause between versions: $PAUSE_SECONDS seconds
Per-version YCSB warm-up: no
Order: counterbalanced
META

echo "$ROOT" \
  > "$BASE/results/throughput/latest_paired_valkey_restart_path.txt"

restart_valkey() {
  local pair="$1"
  local position="$2"
  local version="$3"

  local ready=0
  local attempt
  local dbsize
  local started_at

  echo "[VALKEY] Reiniciando contenedor..."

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
    echo "[ERROR] Valkey no quedó vacío después del reinicio."
    echo "        DBSIZE=$dbsize"
    exit 1
  fi

  started_at="$(
    docker inspect \
      -f '{{.State.StartedAt}}' \
      "$VALKEY_CONTAINER"
  )"

  echo \
    "$pair,$position,$version,$started_at,$dbsize" \
    >> "$RESTARTS_CSV"

  echo "[VALKEY] PONG recibido."
  echo "[VALKEY] DBSIZE=$dbsize."
  echo "[VALKEY] Esperando $RESTART_SETTLE_SECONDS segundos."

  sleep "$RESTART_SETTLE_SECONDS"
}

run_one() {
  local version="$1"
  local pair="$2"
  local position="$3"

  local pair_label
  local temporary_dir
  local destination
  local start_iso
  local end_iso
  local throughput
  local total_operations

  pair_label="$(printf '%02d' "$pair")"

  temporary_dir="$ROOT/temporary/${version}_pair_${pair_label}_position_${position}"
  destination="$ROOT/$version/run_${pair_label}.txt"

  rm -rf "$temporary_dir"
  mkdir -p "$temporary_dir"

  echo
  echo "------------------------------------------------------------"
  echo "Par:      $pair/$PAIRS"
  echo "Posición: $position"
  echo "Versión:  $version"
  echo "------------------------------------------------------------"

  restart_valkey "$pair" "$position" "$version"

  start_iso="$(date -Iseconds)"

  echo "[RUN] Inicio: $start_iso"

  OUTPUT_DIR_OVERRIDE="$temporary_dir" \
    bash "$RUNNER" "$version" 1 valkey 0

  if [[ ! -f "$temporary_dir/run_1.txt" ]]; then
    echo "[ERROR] No se generó run_1.txt."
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
    echo "[ERROR] No se encontró el throughput en:"
    echo "        $destination"
    exit 1
  fi

  if [[ "$total_operations" != "1000000" ]]; then
    echo "[ERROR] Total de operaciones inválido."
    echo "        Archivo: $destination"
    echo "        Total:   $total_operations"
    exit 1
  fi

  end_iso="$(date -Iseconds)"

  echo \
    "$pair,$position,$version,$start_iso,$end_iso,$throughput,$total_operations,$destination" \
    >> "$RUNS_CSV"

  echo "[RUN] Final:      $end_iso"
  echo "[RUN] Throughput: $throughput ops/sec"
}

for ((pair = 1; pair <= PAIRS; pair++)); do
  case $(((pair - 1) % 4)) in
    0|3)
      first="original"
      second="ported"
      ;;
    1|2)
      first="ported"
      second="original"
      ;;
  esac

  echo "$pair,$first,$second" >> "$ORDER_CSV"

  echo
  echo "============================================================"
  echo "PAR $pair/$PAIRS"
  echo "Orden: $first -> $second"
  echo "============================================================"

  run_one "$first" "$pair" 1

  sleep "$PAUSE_SECONDS"

  run_one "$second" "$pair" 2

  if (( pair < PAIRS )); then
    sleep "$PAUSE_SECONDS"
  fi
done

rmdir "$ROOT/temporary" 2>/dev/null || true

echo
echo "============================================================"
echo "PRUEBA CON REINICIO DE VALKEY FINALIZADA"
echo "Pares:      $PAIRS"
echo "Resultados: $ROOT"
echo "============================================================"
