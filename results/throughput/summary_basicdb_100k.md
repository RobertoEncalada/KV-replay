# Comparación de throughput con BasicDB

Prueba con la misma traza de 100000 operaciones, un hilo, `ascache=false` y `BasicDB`.

Cuando YCSB reporta throughput como `0.0`, el valor se calcula manualmente con `operaciones / tiempo de ejecución`.

| Versión | Runs | Throughput promedio ops/sec | Desv. est. | Mín | Máx | READ | UPDATE | INSERT |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| KV-replay original | 5 | 32097.83 | 16572.25 | 23228.80 | 61614.29 | 79915 | 15095 | 4990 |
| Port YCSB 0.18.0 | 5 | 28405.07 | 5521.87 | 24342.75 | 38066.24 | 79915 | 15095 | 4990 |

## Interpretación

Ratio port/original: `0.885`.
Diferencia porcentual del port frente al original: `-11.50%`.

El throughput del port es comparable al original bajo esta prueba controlada. No es necesario que sea idéntico, pero no se observa una degradación fuerte.

## Archivos procesados

- Original: 5 archivos.
- Port: 5 archivos.