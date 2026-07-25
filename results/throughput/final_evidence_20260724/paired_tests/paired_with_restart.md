# Prueba pareada de ReplayWorkload con Valkey

Configuración:

- Pares completos: 10.
- 1 000 000 de operaciones por corrida.
- Un hilo.
- Valkey vacío antes de cada corrida.
- El contenedor Valkey fue reiniciado antes de cada corrida medida.
- Orden contrabalanceado entre original y port.

## Resultados por par

| Par | Original | Port | Port/original | Diferencia | Orden |
|---:|---:|---:|---:|---:|---|
| 1 | 2873.62 | 2942.35 | 1.024 | +2.39% | original → ported |
| 2 | 2857.08 | 2865.30 | 1.003 | +0.29% | ported → original |
| 3 | 2906.75 | 2884.30 | 0.992 | -0.77% | ported → original |
| 4 | 2696.13 | 2821.85 | 1.047 | +4.66% | original → ported |
| 5 | 2900.36 | 2910.06 | 1.003 | +0.33% | original → ported |
| 6 | 2882.92 | 2892.79 | 1.003 | +0.34% | ported → original |
| 7 | 2869.25 | 2880.82 | 1.004 | +0.40% | ported → original |
| 8 | 2903.31 | 2863.00 | 0.986 | -1.39% | original → ported |
| 9 | 2718.18 | 2877.57 | 1.059 | +5.86% | original → ported |
| 10 | 2620.77 | 2707.99 | 1.033 | +3.33% | ported → original |

## Resumen

- Promedio original: `2822.84 ops/s`.
- Promedio port: `2864.60 ops/s`.
- Ratio de promedios: `1.015`.
- Diferencia pareada promedio: `+1.55%`.
- Mediana de diferencias: `+0.37%`.
- IC bootstrap del 95%: `[+0.19%, +3.03%]`.
- Valor p exacto por permutación pareada: `0.0859`.

## Estabilidad

- CV original: `3.68%`.
- CV port: `2.21%`.
- Diferencia promedio cuando original fue primero: `+2.37%`.
- Diferencia promedio cuando port fue primero: `+0.72%`.

## Equivalencia funcional

- Todas las corridas tienen 1 000 000 de operaciones: `sí`.
- Misma distribución por par: `sí`.
- Mismos estados funcionales por par: `sí`.

- Distribución observada: INSERT=49915, READ=800417, UPDATE=149668.
- Estados observados: INSERT:OK=49915, READ:ERROR=414812, READ:OK=385605, UPDATE:OK=149668.

## Conclusión

La nueva prueba no aporta evidencia estadística suficiente para afirmar una diferencia de throughput.

Esta conclusión corresponde exclusivamente a la configuración evaluada: ReplayWorkload, Valkey, un hilo y la traza utilizada.
