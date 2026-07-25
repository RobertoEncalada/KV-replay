#!/usr/bin/env bash

set -Eeuo pipefail

VERSION="${1:-}"
RUNS="${2:-5}"
BACKEND="${3:-basicdb}"
WARMUPS="${4:-1}"

THREADS="${THREADS:-1}"
VALKEY_CONTAINER="${VALKEY_CONTAINER:-kvstore-bench}"
REDIS_HOST="${REDIS_HOST:-127.0.0.1}"
REDIS_PORT="${REDIS_PORT:-6379}"
OUTPUT_DIR_OVERRIDE="${OUTPUT_DIR_OVERRIDE:-}"

PORT_REPO="/c/dev/KV-replay"
ORIGINAL_REPO="/c/dev/KV-replay-original"

usage() {
  echo "Uso:"
  echo "  $0 <original|ported> [runs] [basicdb|valkey] [warmups]"
}

if [[ "$VERSION" != "original" && "$VERSION" != "ported" ]]; then
  usage
  exit 1
fi

if ! [[ "$RUNS" =~ ^[0-9]+$ ]] || (( RUNS < 1 )); then
  echo "[ERROR] runs debe ser mayor o igual que 1."
  exit 1
fi

if ! [[ "$WARMUPS" =~ ^[0-9]+$ ]]; then
  echo "[ERROR] warmups debe ser mayor o igual que 0."
  exit 1
fi

if ! [[ "$THREADS" =~ ^[0-9]+$ ]] || (( THREADS < 1 )); then
  echo "[ERROR] THREADS debe ser mayor o igual que 1."
  exit 1
fi

case "$VERSION" in
  original)
    REPO="$ORIGINAL_REPO"
    MAIN_CLASS="com.yahoo.ycsb.Client"
    WORKLOAD_CLASS="com.yahoo.ycsb.workloads.ReplayWorkload"
    BASICDB_CLASS="com.yahoo.ycsb.BasicDB"
    REDIS_CLASS="com.yahoo.ycsb.db.RedisClient"
    MAVEN_EXTRA=()
    ;;

  ported)
    REPO="$PORT_REPO"
    MAIN_CLASS="site.ycsb.Client"
    WORKLOAD_CLASS="site.ycsb.workloads.ReplayWorkload"
    BASICDB_CLASS="site.ycsb.BasicDB"
    REDIS_CLASS="site.ycsb.db.RedisClient"
    MAVEN_EXTRA=(-Dcheckstyle.skip=true)
    ;;
esac

WORKLOAD_DIR="$REPO/experiments/throughput"

WORKLOAD_FILE="$(
  grep -RIl \
    "^workload=${WORKLOAD_CLASS}" \
    "$WORKLOAD_DIR" 2>/dev/null \
  | while IFS= read -r candidate; do
      if grep -q '^operationcount=1000000' "$candidate"; then
        echo "$candidate"
        break
      fi
    done
)"

if [[ -z "$WORKLOAD_FILE" ]]; then
  echo "[ERROR] No se encontró el workload de ReplayWorkload con 1M."
  exit 1
fi

WORKLOAD_REL="${WORKLOAD_FILE#"$REPO/"}"

OPERATION_COUNT="$(
  awk -F= '
    $1 == "operationcount" {
      gsub(/[[:space:]\r]/, "", $2)
      print $2
      exit
    }
  ' "$WORKLOAD_FILE"
)"

TRACE_PROPERTY="$(
  awk -F= '
    $1 == "tracefile" {
      sub(/^[^=]*=/, "")
      gsub(/\r/, "")
      print
      exit
    }
  ' "$WORKLOAD_FILE"
)"

if [[ "$TRACE_PROPERTY" = /* ]]; then
  TRACE_FILE="$TRACE_PROPERTY"
else
  TRACE_FILE="$REPO/$TRACE_PROPERTY"
fi

if [[ ! -f "$TRACE_FILE" ]]; then
  echo "[ERROR] No existe la traza: $TRACE_FILE"
  exit 1
fi

TRACE_LINES="$(awk 'END {print NR}' "$TRACE_FILE")"

if [[ "$TRACE_LINES" != "$OPERATION_COUNT" ]]; then
  echo "[ERROR] operationcount y la traza no coinciden."
  echo "Traza:          $TRACE_LINES"
  echo "operationcount: $OPERATION_COUNT"
  exit 1
fi

reset_backend() {
  :
}

append_backend_metadata() {
  :
}

case "$BACKEND" in
  basicdb)
    MODULE="core"
    DB_CLASS="$BASICDB_CLASS"
    DB_PARAMETERS="-p basicdb.verbose=false"
    OUTPUT_DIR="$PORT_REPO/results/throughput/replay_basicdb_1m_$VERSION"
    ;;

  valkey)
    MODULE="redis"
    DB_CLASS="$REDIS_CLASS"
    DB_PARAMETERS="-p redis.host=$REDIS_HOST -p redis.port=$REDIS_PORT"
    OUTPUT_DIR="$PORT_REPO/results/throughput/replay_valkey_1m_$VERSION"

    if ! docker exec "$VALKEY_CONTAINER" valkey-cli PING \
      | tr -d '\r' \
      | grep -qx "PONG"; then
      echo "[ERROR] Valkey no responde."
      exit 1
    fi

    reset_backend() {
      docker exec "$VALKEY_CONTAINER" \
        valkey-cli FLUSHALL >/dev/null

      local dbsize

      dbsize="$(
        docker exec "$VALKEY_CONTAINER" \
          valkey-cli DBSIZE | tr -d '\r'
      )"

      if [[ "$dbsize" != "0" ]]; then
        echo "[ERROR] Valkey no quedó vacío: DBSIZE=$dbsize"
        exit 1
      fi
    }

    append_backend_metadata() {
      local log_file="$1"
      local dbsize
      local used_memory
      local indexed_keys
      local user_keys

      dbsize="$(
        docker exec "$VALKEY_CONTAINER" \
          valkey-cli DBSIZE | tr -d '\r'
      )"

      used_memory="$(
        docker exec "$VALKEY_CONTAINER" \
          valkey-cli INFO memory \
        | tr -d '\r' \
        | awk -F: '$1 == "used_memory" {print $2; exit}'
      )"

      indexed_keys="$(
        docker exec "$VALKEY_CONTAINER" \
          valkey-cli ZCARD _indices | tr -d '\r'
      )"

      user_keys="$(
        docker exec "$VALKEY_CONTAINER" sh -c \
          'valkey-cli --scan --pattern "user*" | wc -l' \
        | tr -d '[:space:]\r'
      )"

      {
        echo "[VALKEY], DBSize, $dbsize"
        echo "[VALKEY], UserKeys, $user_keys"
        echo "[VALKEY], IndexedKeys, $indexed_keys"
        echo "[VALKEY], UsedMemory(bytes), $used_memory"
      } >> "$log_file"
    }
    ;;

  *)
    usage
    exit 1
    ;;
esac

if [[ -n "$OUTPUT_DIR_OVERRIDE" ]]; then
  OUTPUT_DIR="$OUTPUT_DIR_OVERRIDE"
fi

mkdir -p "$OUTPUT_DIR"
rm -f "$OUTPUT_DIR"/run_*.txt

run_ycsb() {
  local log_file="$1"
  local exec_arguments
  local process_exit_code=0

  exec_arguments="-t \
-db $DB_CLASS \
-P $WORKLOAD_REL \
-threads $THREADS \
$DB_PARAMETERS"

  (
    cd "$REPO"

    mvn -pl "$MODULE" exec:java \
      "${MAVEN_EXTRA[@]}" \
      -Dexec.classpathScope=compile \
      -Dexec.mainClass="$MAIN_CLASS" \
      -Dexec.args="$exec_arguments"
  ) > "$log_file" 2>&1 || process_exit_code=$?

  echo "[HARNESS], ProcessExitCode, $process_exit_code" \
    >> "$log_file"

  return 0
}

validate_log() {
  local log_file="$1"
  local total_operations=0
  local runtime_ms
  local calculated_throughput
  local operation
  local operation_count
  local logical_lines=()

  if grep -Eq \
    'BUILD FAILURE|ClassNotFoundException|Connection refused|JedisConnectionException|Could not get a resource from the pool|NoClassDefFoundError' \
    "$log_file"; then

    echo "[ERROR] Se detectó un fallo técnico en: $log_file"

    grep -nE \
      'BUILD FAILURE|ClassNotFoundException|Connection refused|JedisConnectionException|Could not get a resource from the pool|NoClassDefFoundError' \
      "$log_file" || true

    return 1
  fi

  for operation in \
    READ \
    UPDATE \
    INSERT \
    SCAN \
    READ-MODIFY-WRITE \
    DELETE
  do
    operation_count="$(
      awk \
        -F',[[:space:]]*' \
        -v operation="$operation" '
          $1 == "[" operation "]" &&
          $2 ~ /^Return=/ {
            return_count += $3
            has_return = 1
          }

          $1 == "[" operation "]" &&
          $2 == "Operations" {
            operation_count += $3
          }

          $1 == "[" operation "-FAILED]" &&
          $2 == "Operations" {
            failed_count += $3
          }

          END {
            if (has_return) {
              printf "%.0f", return_count + 0
            } else {
              printf "%.0f",
                operation_count + failed_count + 0
            }
          }
        ' "$log_file"
    )"

    if [[ "$operation_count" =~ ^[0-9]+$ ]] &&
       (( operation_count > 0 )); then

      total_operations=$((total_operations + operation_count))

      logical_lines+=(
        "[HARNESS], ${operation}Operations, $operation_count"
      )
    fi
  done

  if [[ "$total_operations" != "$OPERATION_COUNT" ]]; then
    echo "[ERROR] Operaciones incompletas en: $log_file"
    echo "        Esperadas:  $OPERATION_COUNT"
    echo "        Encontradas: $total_operations"

    grep -E \
      '^\[(READ|READ-FAILED|UPDATE|UPDATE-FAILED|INSERT|INSERT-FAILED|SCAN|SCAN-FAILED|READ-MODIFY-WRITE|READ-MODIFY-WRITE-FAILED|DELETE|DELETE-FAILED)\], (Operations|Return=)' \
      "$log_file" || true

    return 1
  fi

  runtime_ms="$(
    awk -F',[[:space:]]*' '
      $1 == "[OVERALL]" &&
      $2 == "RunTime(ms)" {
        print $3
        exit
      }
    ' "$log_file"
  )"

  if [[ -z "$runtime_ms" ]]; then
    echo "[ERROR] No se encontró RunTime(ms) en: $log_file"
    return 1
  fi

  calculated_throughput="$(
    awk \
      -v operations="$total_operations" \
      -v runtime_ms="$runtime_ms" '
        BEGIN {
          if (runtime_ms <= 0) {
            print 0
          } else {
            printf "%.2f",
              operations / (runtime_ms / 1000.0)
          }
        }
      '
  )"

  {
    echo "[HARNESS], TotalOperations, $total_operations"
    echo "[HARNESS], CalculatedThroughput(ops/sec), $calculated_throughput"

    printf '%s\n' "${logical_lines[@]}"
  } >> "$log_file"

  echo "$calculated_throughput"
}

echo "============================================================"
echo "Benchmark ReplayWorkload"
echo "============================================================"
echo "Versión:          $VERSION"
echo "Backend:          $BACKEND"
echo "Repositorio:      $REPO"
echo "Binding:          $DB_CLASS"
echo "Workload:         $WORKLOAD_REL"
echo "Traza:            $TRACE_PROPERTY"
echo "Operaciones:      $OPERATION_COUNT"
echo "Hilos:            $THREADS"
echo "Warm-ups:         $WARMUPS"
echo "Corridas medidas: $RUNS"
echo "Resultados:       $OUTPUT_DIR"
echo "============================================================"

TEMP_LOG=""

cleanup() {
  if [[ -n "$TEMP_LOG" && -f "$TEMP_LOG" ]]; then
    rm -f "$TEMP_LOG"
  fi
}

trap cleanup EXIT

for ((warmup = 1; warmup <= WARMUPS; warmup++)); do
  echo
  echo "[WARM-UP $warmup/$WARMUPS] Limpiando backend..."

  reset_backend

  TEMP_LOG="$(mktemp)"

  echo "[WARM-UP $warmup/$WARMUPS] Ejecutando..."
  run_ycsb "$TEMP_LOG"

  validate_log "$TEMP_LOG" >/dev/null

  rm -f "$TEMP_LOG"
  TEMP_LOG=""

  echo "[WARM-UP $warmup/$WARMUPS] Correcto."
done

for ((run = 1; run <= RUNS; run++)); do
  echo
  echo "[RUN $run/$RUNS] Limpiando backend..."

  reset_backend

  LOG_FILE="$OUTPUT_DIR/run_${run}.txt"

  echo "[RUN $run/$RUNS] Ejecutando..."
  run_ycsb "$LOG_FILE"

  THROUGHPUT="$(validate_log "$LOG_FILE")"

  append_backend_metadata "$LOG_FILE"

  echo "[RUN $run/$RUNS] Throughput: $THROUGHPUT ops/sec"
done

echo
echo "============================================================"
echo "Benchmark finalizado."
echo "Resultados: $OUTPUT_DIR"
echo "============================================================"
