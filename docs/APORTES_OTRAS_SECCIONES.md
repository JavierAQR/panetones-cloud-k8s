# Aportes del Integrante 1 en las secciones que no son la 6

Textos listos para pegar. Las cifras salen de `evidencias/`. Lo marcado **[ACTUALIZAR]** espera los supuestos del Integrante 2.

## 3.1 Puntos únicos de falla (Req. 3 · Integrantes 2 y 1)

- **Redis (prototipo): punto único de falla.** Hay una sola instancia con volumen persistente. Al borrar su Pod, la API respondió 503 durante
  unos 3.18 s (promedio de 3 pruebas) y no se perdió ningún pedido confirmado. En producción se usaría un servicio administrado con réplica y conmutación automática.
- **Nodo único (prototipo).** Si cae el nodo, se detiene todo. No se probó la caída del nodo. En la arquitectura propuesta se distribuye en al menos dos zonas de disponibilidad.
- **Ingress / punto de entrada.** Con una sola instancia sería otro punto único; en la nube lo cubre un balanceador administrado.
- **No son puntos únicos:** `api-pedidos` (mínimo 2 réplicas, HPA), y los servicios de tienda y seguimiento si se llevan a 2 réplicas en producción.

## 3.2 Estrategia de redundancia, respaldo y recuperación

Reemplazo automático de Pods por el ReplicaSet (6.64 s en promedio para la API, 5 repeticiones, 0 de 937 solicitudes fallidas),
sondas de disponibilidad que evitan enviar tráfico a un Pod no listo, volumen persistente para Redis (graba cada segundo).
**[ACTUALIZAR]** Añadir los respaldos y la réplica entre zonas que defina el Integrante 2.

## 3.3 RTO y RPO (aporte con mediciones)

| Medición del prototipo | Valor |
|---|---|
| Recuperación de un Pod de la API | 6.41 / 6.64 / 6.94 s (mín / prom / máx) |
| Corte por falla de Redis | 3.13 / 3.18 / 3.25 s |
| Pedidos perdidos en las pruebas | 0 |
| Pérdida máxima posible por caída brusca de Redis | último segundo de pedidos |

**[ACTUALIZAR]** Comparar con el RTO y RPO oficiales. Aclarar que el prototipo usó borrado ordenado de Pods, no un corte brusco, y que las muestras son pequeñas.

## 3.4 Escalabilidad y monitoreo: política de escalado y métricas

HPA sobre `api-pedidos`: métrica CPU media, objetivo 60 % de lo solicitado (200 m por Pod), mínimo 2 y máximo 8 réplicas. En la prueba de estrés
subió de 2 a 4 réplicas (121–126 s) y volvió a 2 (unos 5 min 45 s después). Métricas monitoreadas: CPU y memoria por servicio,
réplicas deseadas y listas, solicitudes por segundo, latencia p95 y tasa de errores. Alertas: CPU > 70 %, menos de 2 réplicas y reinicios frecuentes.
Detalle y capturas en 6.2 y 6.3. **[ACTUALIZAR]** Ajustar mínimo, máximo y umbral a la demanda oficial.

## 7. Conclusiones (aporte)

- El prototipo comprobó con mediciones el escalado horizontal (2 a 4 o 5 réplicas), el monitoreo con alertas y la recuperación ante la pérdida de un Pod sin solicitudes fallidas.
- La principal debilidad del prototipo es Redis y el nodo único; la arquitectura en la nube propuesta las resuelve con servicios administrados y varias zonas.
- Los resultados describen un prototipo local, con muestras pequeñas; no demuestran una disponibilidad (por ejemplo 99.9 %) ni resistencia a cortes bruscos.
