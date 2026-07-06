# Comparación funcional: KV-replay original vs port a YCSB 0.18.0

## Objetivo

Comparar el comportamiento funcional mínimo del `ReplayWorkload` original y del `ReplayWorkload` portado a YCSB 0.18.0 usando el mismo trace sintético.

## Trace usado

Archivo: `experiments/smoke/traces/minitrace.dat`

Operaciones esperadas:

- READ key 1
- READ key 2
- UPDATE key 1
- INSERT key 3
- READ key 3

Total esperado: 5 operaciones.

## Baseline original

Archivo de resultado:

- `results/smoke/original_kvreplay_basic_nocache_smoke_summary.txt`

Resultado funcional esperado:

- READ: 3 operaciones
- UPDATE: 1 operación
- INSERT: 1 operación
- Todas las operaciones terminaron con retorno exitoso (`Return=0` en YCSB antiguo).

## Port a YCSB 0.18.0

Archivo de resultado:

- `results/smoke/ported_kvreplay_basic_nocache_smoke_summary.txt`

Resultado funcional observado:

- READ: 3 operaciones
- UPDATE: 1 operación
- INSERT: 1 operación
- Todas las operaciones terminaron con retorno exitoso (`Return=OK` en YCSB 0.18.0).

## Interpretación

El port reproduce correctamente el comportamiento funcional mínimo del `ReplayWorkload` original para el trace sintético usado. La diferencia `Return=0` vs `Return=OK` corresponde al cambio de API de YCSB: la versión antigua usaba códigos enteros, mientras que YCSB 0.18.0 usa objetos `Status`.

## Limitaciones

Esta comparación no evalúa rendimiento real ni usa Redis como sistema bajo prueba. El backend usado fue `BasicDB`, por lo que la prueba valida únicamente que el workload portado lee el trace y ejecuta la secuencia correcta de operaciones.
