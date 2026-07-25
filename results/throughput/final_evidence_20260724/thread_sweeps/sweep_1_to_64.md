# Barrido de concurrencia de ReplayWorkload con Valkey

Este barrido es exploratorio: existe una sola corrida por versión en cada nivel de concurrencia. No debe usarse todavía para afirmar significancia estadística.

| Hilos | Original | Port | Port/original | Diferencia | Ganancia original | Ganancia port | READ p95 original | READ p95 port | Ops. iguales | Estados iguales |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---:|:---:|
| 1 | 2534.40 | 3010.67 | 1.188 | +18.79% | — | — | 0.00 µs | 336.00 µs | sí | sí |
| 2 | 3870.99 | 4409.72 | 1.139 | +13.92% | +52.74% | +46.47% | 1000.00 µs | 926.00 µs | sí | sí |
| 4 | 6606.59 | 6610.96 | 1.001 | +0.07% | +70.67% | +49.92% | 1000.00 µs | 1845.00 µs | sí | sí |
| 8 | 14173.14 | 12329.24 | 0.870 | -13.01% | +114.53% | +86.50% | 0.00 µs | 1227.00 µs | sí | no |
| 16 | 31815.72 | 28844.21 | 0.907 | -9.34% | +124.48% | +133.95% | 0.00 µs | 707.00 µs | sí | no |
| 32 | 42227.95 | 40544.92 | 0.960 | -3.99% | +32.73% | +40.57% | 1000.00 µs | 1168.00 µs | sí | no |
| 64 | 52554.13 | 52290.32 | 0.995 | -0.50% | +24.45% | +28.97% | 2000.00 µs | 1979.00 µs | sí | no |

## Máximos observados

- Máximo original: `52554.13 ops/s`.
- Máximo port: `52290.32 ops/s`.
- Mejor nivel por promedio combinado: `64 hilos`.
- Promedio combinado en ese nivel: `52422.22 ops/s`.

## Recomendación

El mayor throughput combinado apareció en el límite superior (64 hilos). Debe ampliarse el barrido hasta al menos 128 hilos antes de seleccionar los puntos finales.

Contenido de `recommended_threads.txt`: `EXTEND 128`.

## Equivalencia funcional

- Distribución original en el primer nivel: INSERT=49915, READ=800417, UPDATE=149668.
- Distribución port en el primer nivel: INSERT=49915, READ=800417, UPDATE=149668.

Con varios hilos, el orden de finalización de las operaciones puede variar. Por eso se exige igualdad del total y la distribución de operaciones; cualquier cambio en estados READ debe revisarse antes de interpretar el throughput.
