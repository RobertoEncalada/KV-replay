# Comparación de throughput con workloads estándar de YCSB

Objetivo: verificar si la degradación observada en `ReplayWorkload` también aparece con `CoreWorkload` en YCSB 0.18.0.

Configuración: `BasicDB`, 1000000 operaciones, un hilo, 5 corridas por workload.

| Workload | Original ops/sec | Port YCSB 0.18 ops/sec | Ratio port/original | Diferencia | Runs | Operaciones |
|---|---:|---:|---:|---:|---:|---:|
| workloada | 2789440.32 | 3499849.50 | 1.255 | 25.47% | 5 | 1000000 |
| workloadb | 3834657.37 | 4713137.51 | 1.229 | 22.91% | 5 | 1000000 |
| workloadc | 4299499.87 | 5247821.62 | 1.221 | 22.06% | 5 | 1000000 |

## Interpretación

Ratio promedio port/original en workloads estándar: `1.235`.
Diferencia promedio: `23.48%`.

Criterio de lectura:
- Si estos workloads también muestran una caída parecida a la de `ReplayWorkload`, la diferencia probablemente viene del cambio de versión de YCSB.
- Si estos workloads no muestran caída, entonces la degradación observada en `ReplayWorkload` probablemente viene de nuestra implementación del port.
- Si los resultados son mixtos, se necesitan más corridas o pruebas con Redis/Valkey.