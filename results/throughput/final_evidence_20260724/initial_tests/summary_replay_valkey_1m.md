# ReplayWorkload con Valkey

Configuración experimental:

- 1 000 000 de operaciones por corrida.
- Un hilo.
- Una corrida de calentamiento por versión.
- Cinco corridas medidas por versión.
- Estado inicial de Valkey vacío antes de cada ejecución.

| Versión | Runs | Promedio | Mediana | Desv. est. | CV | Mínimo | Máximo | Runtime promedio |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| KV-replay original | 5 | 1952.51 ops/s | 1967.97 | 108.90 | 5.58% | 1822.58 | 2076.73 | 513448.80 ms |
| Port YCSB 0.18.0 | 5 | 1705.33 ops/s | 1720.52 | 165.77 | 9.72% | 1475.64 | 1925.31 | 590940.60 ms |

## Distribución de operaciones

- Original: INSERT=49915, READ=800417, UPDATE=149668
- Port: INSERT=49915, READ=800417, UPDATE=149668
- Consistencia interna del original: `sí`.
- Consistencia interna del port: `sí`.
- Misma distribución entre versiones: `sí`.

## Resultados funcionales normalizados

- Original: INSERT:OK=49915, READ:ERROR=414812, READ:OK=385605, UPDATE:OK=149668
- Port: INSERT:OK=49915, READ:ERROR=414812, READ:OK=385605, UPDATE:OK=149668
- Consistencia interna del original: `sí`.
- Consistencia interna del port: `sí`.
- Mismos resultados entre versiones: `sí`.

## Comparación de rendimiento

- Ratio port/original: `0.873`.
- Diferencia porcentual del port: `-12.66%`.
- Interpretación: El port presenta una reducción moderada de throughput.

## Estabilidad

- CV del original: `5.58%`.
- CV del port: `9.72%`.

## Estado final promedio de Valkey

| Versión | DBSIZE | User keys | Índices | Memoria |
|---|---:|---:|---:|---:|
| Original | 127473.00 | 0.00 | 49915.00 | 49.29 MiB |
| Port | 127473.00 | 0.00 | 49915.00 | 49.29 MiB |

## Conclusión

El port presenta una reducción moderada de throughput.

La equivalencia funcional debe considerarse confirmada únicamente cuando la distribución de operaciones y los resultados normalizados coincidan entre ambas versiones.
