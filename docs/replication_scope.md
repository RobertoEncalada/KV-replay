# Alcance mínimo de la réplica experimental

## Objetivo

Portar KV-replay a YCSB 0.18.0 y comprobar que el port conserva
el comportamiento funcional y un rendimiento comparable con la
implementación original.

## Backend

Se utilizará Valkey como reemplazo compatible con Redis.

La persistencia permanecerá desactivada para evaluar el sistema como
almacenamiento en memoria, siguiendo el enfoque experimental del paper
de KV-replay.

## Experimento 1: equivalencia closed-loop

Comparar la versión original y el port usando:

- La misma traza.
- El mismo backend.
- El mismo número de operaciones.
- El mismo número de hilos.
- El mismo sistema operativo y versión de Java.
- Modelo closed-loop.
- Política full speed.

Métricas:

- Operaciones completadas.
- Throughput.
- Latencia promedio.
- Latencia p95.
- Latencia p99.
- Operaciones fallidas.
- Errores técnicos.
- Código de salida.

Los resultados confirmatorios existentes de 125, 160 y 200 hilos se
conservarán porque todas las corridas completaron exactamente 1000000
operaciones sin errores.

Las corridas incompletas con Java 17 sobre Windows y 250 hilos se
descartarán como mediciones de rendimiento.

## Experimento 2: soporte open-loop

Portar ReplayWorkloadScheduled y ReplayWorkloadScheduledMulti a YCSB 0.18.0.

La validación mínima será:

- Traza con timestamps.
- Valkey.
- Una ejecución original.
- Una ejecución del port.
- Todas las operaciones completadas.
- Sin errores técnicos.
- Comparación entre tiempos programados y tiempos alcanzados.

Posteriormente se podrán evaluar varios factores de escalamiento
temporal para estudiar el comportamiento bajo diferentes cargas.

## Criterios de validez

Una corrida solo será válida cuando:

1. Complete el número esperado de operaciones.
2. No presente errores de conexión o inicialización.
3. Termine con código de salida cero.
4. Use el mismo entorno experimental en original y port.
5. Registre las métricas necesarias para comparar ambas versiones.

## Alcance excluido

Por limitaciones de tiempo, no se replicarán todos los backends,
políticas de caché ni experimentos de utilidad del paper original.
La evaluación se concentrará en Valkey, equivalencia funcional,
rendimiento y soporte de trace replay.
