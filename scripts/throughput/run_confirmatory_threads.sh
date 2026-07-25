#!/usr/bin/env bash

set -Eeuo pipefail

BASE="/c/dev/KV-replay"

SELECTION_ROOT="${1:-}"
PAIRS="${2:-10}"

PAIRED_RUNNER="$BASE/scripts/throughput/run_paired_valkey_restart_benchmark.sh"
ANALYZER="$BASE/scripts/throughput/analyze_paired_valkey.py"
LATEST_PAIRED="$BASE/results/throughput/latest_paired_valkey_restart_path.txt"

PAUSE_SECONDS="${PAUSE_SECONDS:-5}"
RESTART_SETTLE_SECONDS="${RESTART_SETTLE_SECONDS:-5}"
GROUP_TAG="${CONFIRMATORY_TAG:-$(date +%Y%m%d_%H%M%S)}"

if [[ -z "$SELECTION_ROOT" ]]; then
  echo "[ERROR] Uso:"
  echo "        bash $0 <selection_root> [pares]"
  exit 1
fi

if [[ "$SELECTION_ROOT" != /* ]]; then
  SELECTION_ROOT="$BASE/$SELECTION_ROOT"
fi

THREAD_FILE="$SELECTION_ROOT/recommended_threads.txt"

if [[ ! -f "$THREAD_FILE" ]]; then
  echo "[ERROR] No existe:"
  echo "        $THREAD_FILE"
  exit 1
fi

if ! [[ "$PAIRS" =~ ^[0-9]+$ ]] || (( PAIRS < 1 )); then
  echo "[ERROR] El número de pares debe ser un entero positivo."
  exit 1
fi

if [[ ! -x "$PAIRED_RUNNER" ]]; then
  echo "[ERROR] El runner pareado no existe o no es ejecutable:"
  echo "        $PAIRED_RUNNER"
  exit 1
fi

if [[ ! -f "$ANALYZER" ]]; then
  echo "[ERROR] No existe el analizador:"
  echo "        $ANALYZER"
  exit 1
fi

mapfile -t THREAD_LEVELS < <(
  tr -s '[:space:]' '\n' < "$THREAD_FILE" |
    sed '/^$/d'
)

if (( ${#THREAD_LEVELS[@]} == 0 )); then
  echo "[ERROR] No se encontraron niveles de concurrencia."
  exit 1
fi

for threads in "${THREAD_LEVELS[@]}"; do
  if ! [[ "$threads" =~ ^[0-9]+$ ]] || (( threads < 1 )); then
    echo "[ERROR] Nivel inválido en recommended_threads.txt:"
    echo "        $threads"
    exit 1
  fi

  if (( 1000000 % threads != 0 )); then
    echo "[ERROR] 1000000 no es divisible entre $threads hilos."
    exit 1
  fi
done

GROUP_ROOT="$BASE/results/throughput/replay_valkey_1m_confirmatory_threads_${GROUP_TAG}"

mkdir -p \
  "$GROUP_ROOT/metadata"

EXPERIMENTS_CSV="$GROUP_ROOT/metadata/experiments.csv"

echo \
  "threads,pairs,experiment_root,summary" \
  > "$EXPERIMENTS_CSV"

cat > "$GROUP_ROOT/metadata/protocol.txt" <<META
Experiment: Confirmatory ReplayWorkload concurrency comparison
Selection root: $SELECTION_ROOT
Thread levels: ${THREAD_LEVELS[*]}
Pairs per level: $PAIRS
Operations per run: 1000000
Valkey restart before each run: yes
Valkey FLUSHALL before each run: yes
DBSIZE verified as zero: yes
Order: counterbalanced
Pause between versions: $PAUSE_SECONDS seconds
Restart stabilization: $RESTART_SETTLE_SECONDS seconds
META

echo "$GROUP_ROOT" \
  > "$BASE/results/throughput/latest_thread_confirmatory_group.txt"

echo "============================================================"
echo "PRUEBA CONFIRMATORIA POR NIVELES DE CONCURRENCIA"
echo "============================================================"
echo "Niveles:       ${THREAD_LEVELS[*]}"
echo "Pares/nivel:   $PAIRS"
echo "Grupo:         $GROUP_ROOT"
echo

for threads in "${THREAD_LEVELS[@]}"; do
  experiment_tag="confirm_t${threads}_${GROUP_TAG}"

  echo
  echo "============================================================"
  echo "NIVEL: $threads HILOS"
  echo "============================================================"

  THREADS="$threads" \
  EXPERIMENT_TAG="$experiment_tag" \
  PAUSE_SECONDS="$PAUSE_SECONDS" \
  RESTART_SETTLE_SECONDS="$RESTART_SETTLE_SECONDS" \
    bash "$PAIRED_RUNNER" "$PAIRS"

  if [[ ! -f "$LATEST_PAIRED" ]]; then
    echo "[ERROR] No se generó:"
    echo "        $LATEST_PAIRED"
    exit 1
  fi

  experiment_root="$(cat "$LATEST_PAIRED")"

  if [[ ! -d "$experiment_root" ]]; then
    echo "[ERROR] No existe el experimento generado:"
    echo "        $experiment_root"
    exit 1
  fi

  python "$ANALYZER" "$experiment_root"

  summary="$experiment_root/summary_paired_valkey_1m.md"

  if [[ ! -f "$summary" ]]; then
    echo "[ERROR] El analizador no generó:"
    echo "        $summary"
    exit 1
  fi

  printf '%s,%s,%s,%s\n' \
    "$threads" \
    "$PAIRS" \
    "$experiment_root" \
    "$summary" \
    >> "$EXPERIMENTS_CSV"

  echo
  echo "[OK] Nivel $threads completado."
  echo "     Experimento: $experiment_root"
  echo "     Resumen:     $summary"
done

echo
echo "============================================================"
echo "PRUEBAS CONFIRMATORIAS FINALIZADAS"
echo "============================================================"
echo "Grupo: $GROUP_ROOT"
echo
echo "Experimentos:"
cat "$EXPERIMENTS_CSV"
