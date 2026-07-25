# Conclusión final

Se comparó KV-replay original con su port a YCSB 0.18.0 mediante
pruebas pareadas con 125, 160 y 200 hilos.

Cada nivel incluyó 10 pares, para un total de 60 corridas. Valkey fue
reiniciado antes de cada medición y todas las corridas válidas
procesaron exactamente 1000000 operaciones sin errores técnicos.

Resultados:

- 125 hilos: port +0.08%, p=0.8438.
- 160 hilos: port -0.14%, p=0.6914.
- 200 hilos: port +0.22%, p=0.2637.

Todos los intervalos de confianza incluyeron el 0%. La diferencia
absoluta máxima fue 0.22% y la variabilidad fue baja.

No se encontró evidencia estadística ni práctica de una degradación
de rendimiento causada por el port.

El máximo estable observado fue de aproximadamente 68873 ops/s con
200 hilos. La ejecución original con 250 hilos fue inválida debido
a fallos de conexión, por lo que se considera que el límite práctico
del entorno se encuentra entre 200 y 250 hilos.
