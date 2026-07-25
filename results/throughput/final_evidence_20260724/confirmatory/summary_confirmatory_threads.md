# Prueba confirmatoria por niveles de concurrencia

Cada nivel utiliza corridas pareadas, orden contrabalanceado y reinicio de Valkey antes de cada medición.

| Hilos | Pares | Original | Port | Port/original | Diferencia | Media pareada | Mediana pareada | IC bootstrap 95% | p exacto | CV original | CV port | 1M ops | Errores técnicos |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---:|---:|
| 125 | 10 | 62308.08 | 62355.75 | 1.0008 | +0.08% | +0.07% | -0.12% | [-0.56%, +0.76%] | 0.8438 | 0.84% | 1.74% | sí | 0 |
| 160 | 10 | 66222.02 | 66132.13 | 0.9986 | -0.14% | -0.13% | -0.35% | [-0.68%, +0.49%] | 0.6914 | 1.04% | 1.03% | sí | 0 |
| 200 | 10 | 68797.45 | 68947.83 | 1.0022 | +0.22% | +0.22% | +0.38% | [-0.16%, +0.52%] | 0.2637 | 0.46% | 0.72% | sí | 0 |

## Máximo observado

- Nivel con mayor throughput combinado: `200 hilos`.
- Throughput combinado promedio: `68872.64 ops/s`.

## Criterio de interpretación

- Un valor p mayor o igual que 0.05 no proporciona evidencia estadística suficiente de una diferencia entre las versiones.
- Un intervalo bootstrap que contiene 0% es compatible con ausencia de diferencia sistemática.
- Todas las corridas utilizadas deben registrar exactamente 1000000 operaciones y cero errores técnicos.

Resultados tabulares: `confirmatory_threads_results.csv`.
