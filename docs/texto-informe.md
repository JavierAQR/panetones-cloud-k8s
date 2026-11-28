# Prototipo funcional: escalado, monitoreo y recuperación ante fallas

*Texto para integrar en el informe. Los resultados provienen de `/evidencias`. Lo marcado con **[ACTUALIZAR]** depende de los
supuestos oficiales del Integrante 2.*

## 1. Descripción del prototipo

El prototipo representa la plataforma de pedidos de una empresa de panetones con reparto a domicilio en campaña navideña. Consta
de tres servicios en contenedores, desarrollados en Python con FastAPI: `tienda-web` (catálogo y formulario de pedido),
`api-pedidos` (registra pedidos y calcula el total) y `seguimiento-delivery` (estado simulado del reparto). Los pedidos se guardan en
Redis. Todo se despliega en Kubernetes mediante minikube, en un solo nodo con 4 CPU y 6 GB de memoria. Cada pedido consume un
tiempo de CPU configurable (50 ms), que simula el procesamiento real y permite comprobar el escalado. Todos los contenedores
declaran recursos solicitados y límites, y sondas de disponibilidad y de vida.

## 2. Acceso

El único punto de entrada es un Ingress (NGINX), que dirige `/`, `/comprar` y `/rastrear` a la tienda, `/pedidos` a la API y
`/seguimiento` al servicio de reparto. Cada servicio tiene un Service interno que reparte las solicitudes entre sus réplicas. Las rutas
`/health` y `/metrics` no se publican. En el equipo de pruebas, el acceso se realiza con `minikube tunnel` en `http://localhost`.

## 3. Política de escalado

`api-pedidos` escala con un HorizontalPodAutoscaler (`autoscaling/v2`) según el uso de CPU:

| Parámetro | Valor | Motivo |
|---|---|---|
| Métrica | CPU media de los Pods | El costo del servicio es de cómputo |
| Objetivo | 60% de lo solicitado (200m por Pod) | Deja margen mientras arrancan las réplicas nuevas |
| Mínimo | 2 réplicas | El servicio continúa si se pierde un Pod |
| Máximo | 8 réplicas | Acota el consumo en un nodo de 4 CPU |

**[ACTUALIZAR]** Con el pico provisional de 1 500 pedidos/hora (0.42 por segundo), la demanda de cálculo sería de unas 21 milésimas de
CPU (0.42 × 50 ms), muy por debajo del umbral. Con ese supuesto bastan las dos réplicas mínimas, que se mantienen por
disponibilidad. Por ello la prueba de carga es una **prueba de estrés**: verifica el mecanismo de escalado con una demanda muy
superior a la prevista y no pretende reproducir la campaña.

## 4. Monitoreo y alertas

Se utiliza kube-prometheus-stack. Prometheus recoge las métricas de los tres servicios dentro del clúster, junto con las de
contenedores y las del HPA. Un panel de Grafana muestra CPU y memoria por servicio, réplicas deseadas y listas, solicitudes por
segundo, latencia p95 y tasa de errores. Se definieron tres alertas:

- **CPU alta en `api-pedidos`** (más del 70% de lo solicitado; advertencia). En la prueba con 12 usuarios se activó en Prometheus y
  Alertmanager y volvió a su estado normal al terminar la carga.
- **Menos de dos réplicas disponibles** (crítica). Se probó borrando los reemplazos y conservando siempre un Pod activo: se activó
  a los 49.2 s y se resolvió, sin solicitudes fallidas (0 de 1 136).
- **Reinicios frecuentes** (más de dos en 10 minutos; advertencia). No se provocó en el clúster.

## 5. Resultados de la prueba de carga

Prueba oficial con k6: 10 usuarios virtuales sobre `POST /pedidos`, con 1 min de subida, 4 min de meseta y 1 min de bajada.

| Indicador | Resultado |
|---|---|
| Pedidos procesados | 2 716 (7.5 por segundo en promedio) |
| Solicitudes fallidas | 0 (0.00%) |
| Latencia media / p95 / p99 | 106 / 190 / 247 ms |
| Réplicas antes / durante / después | 2 / 4 / 2 |
| Tiempo hasta ordenar el escalado | 121–126 s desde el inicio de la carga |
| Tiempo hasta tener 4 réplicas listas | 126–131 s |
| Tiempo hasta volver a 2 réplicas | 341–346 s desde el fin de la carga |
| CPU media observada por el HPA | máximo 109%; estable en 59–60% con 4 réplicas |

**[ACTUALIZAR]** El promedio de 7.5 pedidos por segundo equivale a unas 18 veces el pico provisional. En una prueba adicional con 12
usuarios (3 241 pedidos, p95 de 202 ms, 0 fallidas) el sistema pasó de 2 a 3, 4 y 5 réplicas. El número de réplicas depende de la
lectura de CPU disponible cuando el HPA decide. La bajada es lenta de forma intencional, para evitar oscilaciones.

## 6. Resultados de las pruebas de falla

| Prueba | Repeticiones | Mínimo | Promedio | Máximo | Solicitudes fallidas |
|---|---|---|---|---|---|
| Pod de `api-pedidos`: réplicas listas de nuevo | 5 | 6.41 s | 6.64 s | 6.94 s | 0 de 937 |
| Pod de Redis: Pod listo de nuevo | 3 | 2.04 s | 2.12 s | 2.16 s | 28 de 297 (503) |
| Pod de Redis: duración del corte | 3 | 3.13 s | 3.18 s | 3.25 s | (las mismas) |

Los pedidos creados antes de cada falla pudieron leerse después, y no se perdió ninguno de los confirmados durante las pruebas. Al
borrar un Pod, el ReplicaSet crea su reemplazo, la sonda de disponibilidad evita que reciba tráfico antes de estar listo y el
Service dirige las solicitudes a la réplica restante. **[ACTUALIZAR]** Comparar estos tiempos con el RTO y el RPO oficiales, y con la
disponibilidad objetivo (provisional: 99.9%).

**Problema detectado y corregido.** En un ensayo posterior apareció un error 502 aislado, sin relación con el Pod borrado. La causa
**probable, no demostrada** (no se logró reproducir), es que el servidor cerraba las conexiones inactivas a los 5 s y el Ingress las
conserva 60 s. Se amplió el límite del servidor a 75 s. Las tablas anteriores corresponden a las imágenes previas (API 0.2.0). Con las
corregidas (API 0.2.1; tienda y seguimiento 0.1.1) se repitió una vez cada prueba: carga con 12 usuarios (3 263 pedidos, 0 fallidos,
p95 de 178 ms, hasta 5 réplicas) y falla de un Pod (6.30 s, 0 de 199 fallidas).

## 7. Decisión de diseño: Redis

Si los pedidos se guardaran en la memoria de cada réplica, una consulta podría llegar a otra que no los tiene, y se perderían al borrar
el Pod. Guardarlos en Redis deja a la API sin estado y permite escalarla. Redis usa un volumen persistente (PVC) y no se escala, pues
dos instancias independientes no compartirían los datos. En consecuencia, es un **punto único de falla**: mientras su Pod se recrea,
los pedidos responden con error 503 y el catálogo sigue disponible. En producción se usaría un servicio administrado con réplica.

## 8. Limitaciones

- **Un solo nodo.** No se probó la caída de un nodo, por falta de memoria en el equipo; si cae, se detiene todo el sistema.
- **Borrado ordenado.** Los Pods se eliminaron con aviso previo; no equivale a un corte brusco de energía o de proceso. Además, el
  Ingress puede reintentar algunas conexiones fallidas.
- **Muestra pequeña** (5 y 3 repeticiones) y generador de carga en el mismo equipo: los tiempos describen este prototipo y no un
  entorno de producción.
- **Supuestos provisionales [ACTUALIZAR]:** demanda, disponibilidad, RTO y RPO.
- **Reloj.** El reloj interno de la máquina virtual de Docker iba un 10% más lento que el de Windows. Los tiempos de este informe se
  midieron con Windows; los del panel (p95) y las esperas internas usan el de la máquina virtual.
- Redis graba cada segundo: una caída brusca podría perder el último segundo de pedidos.

## 9. Relación con el curso

- **Orquestación de contenedores (semanas 5 y 9):** Deployments, ReplicaSets, sondas y volúmenes persistentes.
- **Monitoreo (semana 10):** métricas, panel y alertas con Prometheus, Grafana y Alertmanager.
- **Escalabilidad horizontal y elasticidad (semana 11):** el HPA añade réplicas ante la demanda y las retira al disminuir.
- **Balanceo de carga (semana 12):** el Ingress y los Services reparten las solicitudes entre réplicas disponibles.
