#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-ported}"
RUNS="${2:-5}"
BACKEND="${3:-basicdb}"
WARMUP_RUNS="${4:-1}"

WORKLOADS=("workloada" "workloadb" "workloadc")

if [ "$MODE" = "original" ]; then
  MAIN_CLASS="com.yahoo.ycsb.Client"
  WORKLOAD_DIR="experiments/core_throughput/workloads/original"
  CHECKSTYLE_ARGS=()
elif [ "$MODE" = "ported" ]; then
  MAIN_CLASS="site.ycsb.Client"
  WORKLOAD_DIR="experiments/core_throughput/workloads/ported"
  CHECKSTYLE_ARGS=(-Dcheckstyle.skip=true)
else
  echo "Modo inválido. Usa: original o ported"
  exit 1
fi

case "$BACKEND" in
  basicdb)
    MODULE="core"

    if [ "$MODE" = "original" ]; then
      DB_CLASS="com.yahoo.ycsb.BasicDB"
    else
      DB_CLASS="site.ycsb.BasicDB"
    fi

    RESULT_DIR="results/core_throughput/${MODE}"
    EXTRA_ARGS="-p basicdb.verbose=false"
    ;;

  redis|valkey)
    MODULE="redis"

    if [ "$MODE" = "original" ]; then
      DB_CLASS="com.yahoo.ycsb.db.RedisClient"
    else
      DB_CLASS="site.ycsb.db.RedisClient"
    fi

    RESULT_DIR="results/core_throughput/${BACKEND}_${MODE}"
    EXTRA_ARGS="-p redis.host=127.0.0.1 -p redis.port=6379"
    ;;

  *)
    echo "Backend inválido. Usa: basicdb, redis o valkey"
    exit 1
    ;;
esac

mkdir -p "$RESULT_DIR"

echo "=============================================="
echo "Modo:       $MODE"
echo "Backend:    $BACKEND"
echo "Runs:       $RUNS"
echo "Warm-ups:   $WARMUP_RUNS"
echo "Resultados: $RESULT_DIR"
echo "=============================================="

echo "Compilando módulos requeridos..."

mvn -pl "$MODULE" -am compile \
  -DskipTests \
  "${CHECKSTYLE_ARGS[@]}"

# Redis/Valkey necesita una fase de carga antes de ejecutar transacciones.
if [ "$BACKEND" != "basicdb" ]; then
  echo "=============================================="
  echo "Cargando 1 000 000 de registros..."
  echo "=============================================="

  mvn -pl "$MODULE" exec:java \
    "${CHECKSTYLE_ARGS[@]}" \
    -Dexec.mainClass="$MAIN_CLASS" \
    -Dexec.args="-load -db $DB_CLASS \
    -P $WORKLOAD_DIR/workloada \
    -threads 1 \
    $EXTRA_ARGS \
    -s" \
    2>&1 | tee "$RESULT_DIR/load.txt"
fi

for workload in "${WORKLOADS[@]}"; do

  for warmup in $(seq 1 "$WARMUP_RUNS"); do
    echo "Warm-up ${warmup}/${WARMUP_RUNS}: ${MODE} ${BACKEND} ${workload}"

    mvn -pl "$MODULE" exec:java \
      "${CHECKSTYLE_ARGS[@]}" \
      -Dexec.mainClass="$MAIN_CLASS" \
      -Dexec.args="-t -db $DB_CLASS \
      -P $WORKLOAD_DIR/$workload \
      -threads 1 \
      $EXTRA_ARGS" \
      >/dev/null 2>&1
  done

  for run in $(seq 1 "$RUNS"); do
    echo "=============================================="
    echo "Modo:     $MODE"
    echo "Backend:  $BACKEND"
    echo "Workload: $workload"
    echo "Run:      ${run}/${RUNS}"
    echo "=============================================="

    mvn -pl "$MODULE" exec:java \
      "${CHECKSTYLE_ARGS[@]}" \
      -Dexec.mainClass="$MAIN_CLASS" \
      -Dexec.args="-t -db $DB_CLASS \
      -P $WORKLOAD_DIR/$workload \
      -threads 1 \
      $EXTRA_ARGS" \
      2>&1 | tee "$RESULT_DIR/${workload}_run_${run}.txt"
  done
done
