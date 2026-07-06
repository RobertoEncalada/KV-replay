# Estado del port de KV-replay a YCSB 0.18.0

## Avance implementado

Se creó una rama basada en YCSB 0.18.0 y se incorporó `ReplayWorkload` desde el KV-replay original.

El port ya compila en el módulo `core` usando `-Dcheckstyle.skip=true` y ejecuta correctamente un smoke test funcional con `BasicDB`.

## Cambios técnicos realizados

Durante el port se corrigieron incompatibilidades de API:

- El paquete base cambió de `com.yahoo.ycsb` a `site.ycsb`.
- `IntegerGenerator` fue reemplazado por `NumberGenerator`.
- `UniformIntegerGenerator` fue reemplazado por `UniformLongGenerator`.
- Llamadas como `nextInt()` y `lastInt()` fueron adaptadas a `nextValue().intValue()` y `lastValue().intValue()`.
- Comparaciones contra códigos enteros fueron adaptadas al modelo basado en `Status`.

## Evidencia generada

- `results/build/ycsb_target_build.txt`
- `results/build/ported_replayworkload_attempt_01.txt`
- `results/build/ported_replayworkload_attempt_02_compile.txt`
- `results/build/ported_replayworkload_attempt_03_compile.txt`
- `results/build/ported_replayworkload_attempt_04_redis_package.txt`
- `results/smoke/ported_kvreplay_basic_nocache_smoke_run.txt`
- `results/smoke/ported_kvreplay_basic_nocache_smoke_summary.txt`

## Limitaciones actuales

El archivo `ReplayWorkload.java` todavía no cumple Checkstyle. Por ahora se compila usando `-Dcheckstyle.skip=true`.

La validación funcional se hizo con `BasicDB`; todavía falta ejecutar una prueba contra Redis o Valkey para evaluar el comportamiento con una base clave-valor real.

## Siguiente etapa

Ejecutar el workload portado contra Redis/Valkey usando el mismo trace y comparar resultados funcionales y métricas básicas.
