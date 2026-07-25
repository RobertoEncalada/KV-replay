# Comparación de throughput con BasicDB

Prueba con la misma traza de 1000000 operaciones, un hilo, una corrida de calentamiento, `ascache=false` y `BasicDB`.

El throughput de ambas versiones se calcula con el mismo criterio: `operaciones ejecutadas / tiempo de ejecución`. De esta manera, la comparación no depende de diferencias en la forma en que cada versión de YCSB reporta esta métrica.

| Versión | Runs | Throughput promedio | Mediana | Desv. est. | CV | Mín | Máx | Runtime promedio |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| KV-replay original | 5 | 3725726.08 ops/sec | 3759398.50 | 112529.72 | 3.02% | 3584229.39 | 3875968.99 | 268.60 ms |
| Port YCSB 0.18.0 | 5 | 3242847.21 ops/sec | 3257328.99 | 34984.06 | 1.08% | 3184713.38 | 3267973.86 | 308.40 ms |

## Operaciones procesadas

- KV-replay original: READ=800417, UPDATE=149668, INSERT=49915.
- Port YCSB 0.18.0: READ=800417, UPDATE=149668, INSERT=49915.
- Mismo total de operaciones: `sí`.
- Misma distribución de operaciones: `sí`.

## Interpretación

Ratio port/original: `0.870`.
Diferencia porcentual del port frente al original: `-12.96%`.

El port conserva exactamente la misma carga funcional, pero presenta una reducción moderada de throughput frente al KV-replay original. Esta diferencia no puede atribuirse automáticamente a YCSB 0.18, porque los workloads estándar mostraron un rendimiento superior en la versión nueva. Por eso, la reducción puede estar relacionada con el port de ReplayWorkload y debe validarse usando Valkey.

## Estabilidad de las corridas

- Coeficiente de variación del original: `3.02%`.
- Coeficiente de variación del port: `1.08%`.

Las corridas presentan baja variabilidad. Por tanto, la diferencia observada difícilmente se explica únicamente por ruido de ejecución.

## Archivos procesados

- Original: 5 archivos encontrados.
- Port: 5 archivos encontrados.
- Corridas inválidas del original: 0.
- Corridas inválidas del port: 0.
