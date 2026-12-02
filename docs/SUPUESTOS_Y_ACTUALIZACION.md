# Supuestos a pedir al Integrante 2 y qué hacer al recibirlos

## 1. Qué pedir (copiar y enviar)

| # | Dato | Valor provisional actual | Dónde se usa |
|---|---|---|---|
| 1 | Pedidos por hora en operación normal | 50 | Sección 3 y 5 (comparación con la prueba de estrés) |
| 2 | Pedidos por hora en pico de campaña | 1 500 (0.42/s) | Dimensionamiento del HPA (sección 3) |
| 3 | Duración de la campaña / picos (horas del día) | ~2 meses | Contexto de elasticidad |
| 4 | Disponibilidad objetivo (SLA) | 99.9 % | Sección 6 |
| 5 | RTO (tiempo máximo de recuperación) | sin cifra | Sección 6 (comparar con 6.64 s y 3.18 s) |
| 6 | RPO (pérdida máxima de datos) | sin cifra | Sección 6 y 8 (Redis graba cada 1 s) |
| 7 | Componentes de la arquitectura propuesta (BD, caché, cola, CDN, regiones) | Redis + 3 servicios | Diagrama y sección 7 |
| 8 | Presupuesto / tamaño de nodos si lo definen | 1 nodo de 4 CPU | Máximo de réplicas |

Pedir también: si la demanda oficial ya viene en usuarios concurrentes (convertir a pedidos/s = usuarios ÷ ~1.1 s por vuelta).

## 2. Qué hacer al recibirlos

1. **Calcular la demanda de CPU:** réplicas ≈ pedidos/s × 53 m ÷ 120 m (120 m = 60 % de 200 m), redondeado hacia arriba, mínimo 2, máximo 8.
   Ejemplo con 1 500 pedidos/h: 0.42 × 53 = 22 m → 2 réplicas (el HPA no escala).
2. **Si el pico oficial es mucho mayor** (p. ej. > 5 pedidos/s): subir `maxReplicas` en `k8s/hpa-api-pedidos.yaml` si el nodo lo permite,
   y `kubectl apply -f k8s/hpa-api-pedidos.yaml`.
3. **Ajustar la carga de k6** (`-e VUS=...`) para que la prueba represente el pico oficial o lo supere, y repetir con `registrar-hpa.ps1` + k6.
4. **Revisar el umbral de la alerta de CPU** (70 %) en `monitoring/alert-rules.yaml` solo si cambió el objetivo del HPA.
5. **Editar `docs/texto-informe.md`:** reemplazar cada **[ACTUALIZAR]** (secciones 3, 5, 6 y 8) con los números oficiales y comparar
   RTO/RPO/disponibilidad con lo medido. No escribir "cumple 99.9 %": la disponibilidad no se midió.
6. **Regenerar el Word:** `python3 scripts/generar_informe_docx.py` (o pedirle a Claude Code que lo haga) y borrar el recuadro de "Estado del borrador".
7. Actualizar `CLAUDE.md` y `docs/resumen-para-companeros.md` con los mismos valores.

## 3. ¿Hay que rehacer capturas?

| Captura | ¿Rehacer? |
|---|---|
| 01 pods, 01b monitoring, 02a/2/02b tienda, 05a reglas, 07 targets, 06/06b falla de Pod | **No** (no dependen de la demanda) |
| 03 HPA, 04 Grafana, 05 alerta Firing/Alertmanager | **Solo si** cambian `minReplicas/maxReplicas/umbral` o `VUS` de la prueba. Rehacerlas el mismo día (el historial de Grafana/Prometheus no persiste). |
| Texto del informe | **Sí**, editar las partes **[ACTUALIZAR]** |

Si el supuesto oficial solo cambia el pico y el HPA sigue en 2–8 con 60 %, basta con cambiar el texto: la prueba de estrés ya supera cualquier pico razonable.

## 4. Captura pendiente: portada de la tienda

Sí conviene incluirla (hoy solo hay pedido y rastreo). Abrir `http://localhost/` (con `minikube tunnel` activo), capturar toda la página
y guardarla como `evidencias/02a-tienda-portada.jpg`. Luego ejecutar `python3 scripts/generar_informe_docx.py`: el marcador amarillo [PENDIENTE] desaparece y la figura se inserta sola.
