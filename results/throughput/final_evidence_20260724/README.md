# Validación de KV-replay sobre YCSB 0.18.0

El objetivo de estas pruebas fue comprobar que el port de KV-replay
mantenga el comportamiento funcional y el rendimiento de la versión
original.

## Pruebas realizadas

1. Comparación inicial de ReplayWorkload con BasicDB y Valkey.
2. Comparación de los workloads estándar A, B y C.
3. Pruebas no pareadas con varias ejecuciones por versión.
4. Pruebas pareadas con orden contrabalanceado.
5. Pruebas pareadas reiniciando Valkey antes de cada corrida.
6. Barridos exploratorios con cantidades crecientes de hilos.
7. Pruebas confirmatorias con 125, 160 y 200 hilos.

## Resultados principales

En las pruebas monohilo, ambas versiones procesaron la misma
distribución de 1000000 operaciones y produjeron el mismo estado final
en Valkey.

Las primeras pruebas separadas mostraban una diferencia cercana al 13%,
pero esta diferencia desapareció al controlar el orden de ejecución y
reiniciar Valkey antes de cada corrida.

En las pruebas confirmatorias se ejecutaron 10 pares por cada nivel de
concurrencia:

- 125 hilos: port +0.08%.
- 160 hilos: port -0.14%.
- 200 hilos: port +0.22%.

Todos los intervalos de confianza incluyeron 0% y todos los valores p
fueron mayores que 0.05. Las 60 corridas procesaron exactamente
1000000 operaciones y no presentaron errores técnicos.

El mayor throughput estable fue de aproximadamente 68873 ops/s con
200 hilos.

## Casos detectados

Con 128 hilos, la versión original procesó 999936 operaciones porque
descartó el residuo al dividir el trabajo entre los hilos. El port sobre
YCSB 0.18.0 sí procesó el millón completo.

Con 250 hilos, la versión original solo completó 824000 operaciones por
errores de conexión de Jedis y agotamiento de recursos de socket. Por
esta razón, 250 hilos y los niveles superiores no se utilizaron en la
comparación final.

## Conclusión

El port conserva el comportamiento de ReplayWorkload y mantiene un
rendimiento prácticamente equivalente al original en el rango estable
evaluado. También se beneficia de la corrección de YCSB moderno para
distribuir correctamente las operaciones entre los hilos.
