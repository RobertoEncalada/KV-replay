#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-ported}"
RUNS="${2:-5}"

mkdir -p "results/throughput/${MODE}"

if [ "$MODE" = "original" ]; then
  MAIN_CLASS="com.yahoo.ycsb.Client"
  DB_CLASS="com.yahoo.ycsb.BasicDB"
  WORKLOAD="experiments/throughput/workloads/workload-original-throughput-basicdb"
elif [ "$MODE" = "ported" ]; then
  MAIN_CLASS="site.ycsb.Client"
  DB_CLASS="site.ycsb.BasicDB"
  WORKLOAD="experiments/throughput/workloads/workload-ported-throughput-basicdb"
else
  echo "Modo inválido. Usa: original o ported"
  exit 1
fi

for i in $(seq 1 "$RUNS"); do
  echo "=============================================="
  echo "Ejecutando ${MODE} run ${i}/${RUNS}"
  echo "=============================================="

  mvn -pl core exec:java \
    -Dcheckstyle.skip=true \
    -Dexec.mainClass="${MAIN_CLASS}" \
    -Dexec.args="-t -db ${DB_CLASS} -P ${WORKLOAD} -threads 1 -s" \
    2>&1 | tee "results/throughput/${MODE}/basicdb_100k_run_${i}.txt"
done
