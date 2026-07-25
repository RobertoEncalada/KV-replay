# Prueba pareada de ReplayWorkload con Valkey

Configuración:

- Pares completos: 10.
- 1 000 000 de operaciones por corrida.
- Un hilo.
- Valkey vacío antes de cada corrida.
- Orden contrabalanceado entre original y port.

## Resultados por par

| Par | Original | Port | Port/original | Diferencia | Orden |
|---:|---:|---:|---:|---:|---|
| 1 | 1904.23 | 1839.05 | 0.966 | -3.42% | original → ported |
| 2 | 2339.92 | 1761.79 | 0.753 | -24.71% | ported → original |
| 3 | 2317.52 | 2003.12 | 0.864 | -13.57% | ported → original |
| 4 | 3099.76 | 3070.27 | 0.990 | -0.95% | original → ported |
| 5 | 3043.17 | 3099.88 | 1.019 | +1.86% | original → ported |
| 6 | 3034.94 | 3068.45 | 1.011 | +1.10% | ported → original |
| 7 | 2930.28 | 2900.00 | 0.990 | -1.03% | ported → original |
| 8 | 2320.15 | 2970.05 | 1.280 | +28.01% | original → ported |
| 9 | 2931.79 | 3077.93 | 1.050 | +4.98% | original → ported |
| 10 | 3102.77 | 3099.77 | 0.999 | -0.10% | ported → original |

## Resumen

- Promedio original: `2702.45 ops/s`.
- Promedio port: `2689.03 ops/s`.
- Ratio de promedios: `0.995`.
- Diferencia pareada promedio: `-0.78%`.
- Mediana de diferencias: `-0.52%`.
- IC bootstrap del 95%: `[-8.47%, +7.21%]`.
- Valor p exacto por permutación pareada: `0.8809`.

## Estabilidad

- CV original: `16.14%`.
- CV port: `21.31%`.
- Diferencia promedio cuando original fue primero: `+6.10%`.
- Diferencia promedio cuando port fue primero: `-7.66%`.

## Equivalencia funcional

- Todas las corridas tienen 1 000 000 de operaciones: `sí`.
- Misma distribución por par: `sí`.
- Mismos estados funcionales por par: `sí`.

- Distribución observada: INSERT=49915, READ=800417, UPDATE=149668.
- Estados observados: INSERT:OK=49915, READ:ERROR=414812, READ:OK=385605, UPDATE:OK=149668.

## Conclusión

La nueva prueba no aporta evidencia estadística suficiente para afirmar una diferencia de throughput.

Esta conclusión corresponde exclusivamente a la configuración evaluada: ReplayWorkload, Valkey, un hilo y la traza utilizada.
