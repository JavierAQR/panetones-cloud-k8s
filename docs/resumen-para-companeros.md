# Resumen del prototipo para los Integrantes 2 y 3

Todas las cifras de resultados salen de `/evidencias`. Texto completo: `docs/texto-informe.md`. Diagrama: `docs/diagrama-despliegue.png`.

## Qué es

Tres servicios (`tienda-web`, `api-pedidos`, `seguimiento-delivery`) y Redis, en Kubernetes local (minikube, **un solo nodo**, 4 CPU y
6 GB). Entrada por Ingress, HPA en `api-pedidos`, y Prometheus, Grafana y Alertmanager para el monitoreo.

## Cifras clave

| Tema | Resultado | Archivo en `evidencias/` |
|---|---|---|
| Carga oficial (10 usuarios) | 2 716 pedidos, **0 fallidos**, p95 **190 ms** | `k6-resultado.txt` |
| Escalado oficial | **2 → 4 → 2** réplicas | `hpa-timeline.csv` |
| Tiempo en escalar | 121–126 s en ordenarlo; 126–131 s con 4 listas | `hpa-timeline.csv` |
| Tiempo en bajar | 341–346 s tras la carga (unos 5 min 45 s) | `hpa-timeline.csv` |
| Carga adicional (12 usuarios) | 3 241 pedidos, 0 fallidos, p95 202 ms, hasta **5** réplicas | `k6-resultado-vus12.txt`, `hpa-timeline-vus12.csv` |
| Falla de un Pod de la API (5 veces) | 6.41 / **6.64** / 6.94 s; **0 de 937** fallidas | `falla-api-resumen.csv`, `falla-api-log.txt` |
| Falla de Redis (3 veces): corte | 3.13 / **3.18** / 3.25 s; **28 de 297** con 503 | `falla-redis-resumen.csv` |
| Pedidos perdidos en las pruebas de falla | **0** | `falla-*-resumen.csv` |
| Alerta de réplicas (< 2) | Activa a los 49.2 s, resuelta después; 0 de 1 136 fallidas | `falla-alerta-b-log.txt` |
| Alerta de CPU (> 70%) | Se activó y se resolvió (12 usuarios) | `alerta-cpu-vus12.csv` |
| Tras corregir el 502 (1 vez) | 12 usuarios: 3 263 pedidos, 0 fallidos, p95 178 ms, **5** réplicas. Falla: 6.30 s, 0 de 199 | `*keepalive75*` |

Barras: mínimo / promedio / máximo. La última fila usa API 0.2.1 y tienda/seguimiento 0.1.1; el resto, API 0.2.0 y los otros 0.1.0.

## Decisiones

- **HPA de 2 a 8 réplicas con objetivo del 60% de CPU:** dos por disponibilidad; ocho para no agotar el nodo.
- **Redis con volumen persistente y una réplica:** la API queda sin estado y puede escalar. A cambio, Redis es un **punto único de falla**.
- **El Ingress no publica `/metrics` ni `/health`:** Prometheus los lee dentro del clúster.

## Qué decir y qué no decir

- **Sí:** "El sistema escaló y se recuperó sin solicitudes fallidas al borrar un Pod de la API".
- **Sí:** "La prueba es de estrés: en promedio, unas 18 veces el pico provisional". **[ACTUALIZAR]**
- **No:** "Siempre escala a 4". Varía: la prueba oficial llegó a 4 y la de 12 usuarios a 5.
- **No:** "Soporta la caída de un nodo", "no tiene puntos únicos de falla" ni "resiste cortes bruscos" (solo borrado ordenado).
- **No:** "Nunca falla una solicitud". Hubo un 502 aislado, **detectado y corregido** (cierre a los 5 s, ampliado a 75 s; causa
  **probable, no demostrada**).
- **No:** "Cumple 99.9%". La disponibilidad no se midió.

## Qué necesito de ustedes

| De quién | Qué | Para qué |
|---|---|---|
| Integrante 2 | Pedidos/hora normal y pico, disponibilidad, RTO y RPO oficiales | Reemplazar lo marcado con **[ACTUALIZAR]** |
| Integrantes 2 y 3 | Revisar el diagrama; ubicar el texto, el diagrama y las capturas en el informe y la PPT | Entrega final |

Supuestos **provisionales**, que no deben figurar como definitivos: 50 pedidos/hora normal, 1 500 en pico, 99.9% de disponibilidad.
