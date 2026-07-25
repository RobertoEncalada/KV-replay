# Barrido de concurrencia de ReplayWorkload con Valkey

Este barrido es exploratorio: existe una sola corrida por versión en cada nivel de concurrencia. No debe usarse todavía para afirmar significancia estadística.

| Hilos | Original | Port | Port/original | Diferencia | Ganancia original | Ganancia port | READ p95 original | READ p95 port | Ops. iguales | Estados iguales |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---:|:---:|
| 64 | 53536.06 | 52342.32 | 0.978 | -2.23% | — | — | 1000.00 µs | 1966.00 µs | sí | no |
| 80 | 57120.01 | 57434.95 | 1.006 | +0.55% | +6.69% | +9.73% | 2000.00 µs | 2295.00 µs | sí | sí |
| 100 | 60474.12 | 59790.73 | 0.989 | -1.13% | +5.87% | +4.10% | 2000.00 µs | 2689.00 µs | sí | no |
| 125 | 63231.11 | 63698.32 | 1.007 | +0.74% | +4.56% | +6.54% | 3000.00 µs | 3103.00 µs | sí | no |
| 160 | 66591.20 | 66974.75 | 1.006 | +0.58% | +5.31% | +5.14% | 3000.00 µs | 3701.00 µs | sí | no |
| 200 | 69372.18 | 69185.00 | 0.997 | -0.27% | +4.18% | +3.30% | 4000.00 µs | 4315.00 µs | sí | no |

## Máximos observados

- Máximo original: `69372.18 ops/s`.
- Máximo port: `69185.00 ops/s`.
- Mejor nivel por promedio combinado: `200 hilos`.
- Promedio combinado en ese nivel: `69278.59 ops/s`.

## Recomendación

El mayor throughput combinado apareció en el límite superior (200 hilos). Debe ampliarse el barrido hasta al menos 400 hilos antes de seleccionar los puntos finales.

Contenido de `recommended_threads.txt`: `EXTEND 400`.

## Equivalencia funcional

- Distribución original en el primer nivel: INSERT=49915, READ=800417, UPDATE=149668.
- Distribución port en el primer nivel: INSERT=49915, READ=800417, UPDATE=149668.

Con varios hilos, el orden de finalización de las operaciones puede variar. Por eso se exige igualdad del total y la distribución de operaciones; cualquier cambio en estados READ debe revisarse antes de interpretar el throughput.
