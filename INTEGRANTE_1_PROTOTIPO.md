# INTEGRANTE 1 — Prototipo funcional (Kubernetes + HPA + Monitoreo + Falla)

> Este archivo está pensado para dárselo a Claude Code (o a tu modelo) como contexto inicial.
> Proyecto final del curso **Servicios Cloud (UTP)**. Entrega en semana 17, sustentación en semana 18.

---

## 1. Contexto del proyecto

**Título:** Diseño de una solución cloud resiliente para la gestión de información empresarial: comparación entre un centro de datos propio y una arquitectura en la nube, con prototipo funcional.

**Escenario del equipo:** Empresa de panetones con distribución a delivery en campaña navideña.

**Equipo (3 integrantes):**
- Integrante 1 (tú): prototipo funcional (Req. 6) — **este archivo**.
- Integrante 2: análisis del caso, arquitectura en la nube, tolerancia a fallas (Req. 1, 2, 3).
- Integrante 3: centro de datos físico, comparación física vs. nube, PPT e informe final (Req. 4, 5).

**Tu parte vale 3 puntos de 20 en la rúbrica** ("Cumple los requisitos mínimos y demuestra escalado y recuperación") y además aporta evidencia a "Tolerancia a fallas, escalabilidad y monitoreo" (3 pts, compartido) y a la sustentación (3 pts, individual).

---

## 2. Requisito oficial del prototipo (textual de la consigna)

> Mínimo **tres servicios en contenedores** desplegados en **Kubernetes** (local o en una cuenta de nube de capa gratuita), con acceso mediante **Service o Ingress**, **escalado automático (HPA)**, **monitoreo con panel de métricas y alertas**, y una **demostración de recuperación ante falla** (por ejemplo, eliminar un Pod o un nodo y evidenciar el restablecimiento).

### Entregables tuyos
1. **Repositorio** con: manifiestos de despliegue, instrucciones de ejecución (README), y capturas o registros de las pruebas de carga y de falla.
2. **Texto para el informe** (1 a 2 páginas) sobre escalado y monitoreo del prototipo, para que el Integrante 3 lo integre.
3. **Diagrama de despliegue** del prototipo (para el Integrante 2, sección de tolerancia a fallas).
4. **Demo en vivo** preparada para la sustentación (la sustentación dura 15 min + 5 de preguntas y participan los tres).

---

## 3. Qué debe demostrar el prototipo (criterios de aceptación)

| # | Criterio | Cómo se evidencia |
|---|---|---|
| 1 | Al menos 3 servicios en contenedores corriendo en Kubernetes | `kubectl get pods,svc` con captura |
| 2 | Acceso mediante Service o Ingress | Abrir la tienda por el Ingress en el navegador |
| 3 | HPA funcionando | Prueba de carga y `kubectl get hpa -w` mostrando aumento de réplicas, y luego descenso |
| 4 | Panel de métricas | Dashboard de Grafana con CPU, memoria, número de réplicas y tiempo de respuesta |
| 5 | Alertas | Al menos 1 alerta (ej. CPU > 70% sostenida o Pods caídos) que se dispare durante la prueba |
| 6 | Recuperación ante falla | `kubectl delete pod` de una réplica, evidenciar que Kubernetes la recrea y el servicio sigue respondiendo |
| 7 | Reproducible | README con pasos desde cero que funcionen en otra máquina |

---

## 4. Servicios a construir (simples a propósito)

El valor está en la infraestructura, no en la lógica de negocio. Cada servicio solo necesita unos pocos endpoints.

| Servicio | Función | Endpoints mínimos | Escala con HPA |
|---|---|---|---|
| `tienda-web` | Catálogo de panetones y formulario de pedido (frontend sencillo) | `GET /`, `GET /health` | Opcional |
| `api-pedidos` | Recibe y procesa pedidos, calcula total | `POST /pedidos`, `GET /pedidos/{id}`, `GET /health`, `GET /metrics` | **Sí (principal)** |
| `seguimiento-delivery` | Estado del delivery de un pedido (simulado) | `GET /seguimiento/{id}`, `GET /health`, `GET /metrics` | Opcional |
| `redis` (opcional) | Caché / sesiones | — | No |
| `postgres` (opcional) | Persistencia de pedidos (con volumen persistente) | — | No (no se duplica) |

**Decisión por defecto (puedes cambiarla):** servicios en **Python + FastAPI**, imágenes ligeras, clúster local con **minikube** (addons `ingress` y `metrics-server`). Alternativa: Node.js + Express y kind.

**Importante para que el HPA funcione:** el endpoint de `api-pedidos` que se use en la prueba de carga debe consumir algo de CPU (por ejemplo un cálculo simulado de total/validaciones con un bucle controlado), de lo contrario la CPU nunca sube y el HPA no escala.

---

## 5. Estructura sugerida del repositorio

```
panetones-cloud/
├── README.md                  # instrucciones de ejecución paso a paso
├── services/
│   ├── tienda-web/            # Dockerfile + código
│   ├── api-pedidos/           # Dockerfile + código
│   └── seguimiento-delivery/  # Dockerfile + código
├── k8s/
│   ├── 00-namespace.yaml
│   ├── tienda-web.yaml        # Deployment + Service
│   ├── api-pedidos.yaml       # Deployment + Service (con requests/limits)
│   ├── seguimiento.yaml       # Deployment + Service
│   ├── ingress.yaml
│   ├── hpa-api-pedidos.yaml
│   ├── (postgres.yaml, redis.yaml)  # opcionales
├── monitoring/
│   ├── values-kube-prometheus.yaml
│   ├── alert-rules.yaml       # PrometheusRule
│   └── grafana-dashboard.json
├── loadtest/
│   └── k6-pedidos.js          # prueba de carga
├── docs/
│   └── diagrama-despliegue.png
└── evidencias/
    ├── 01-pods-servicios.png
    ├── 02-ingress.png
    ├── 03-hpa-escalando.png
    ├── 04-grafana.png
    ├── 05-alerta.png
    └── 06-falla-pod-recuperacion.png
```

---

## 6. Plan de trabajo (orden recomendado)

### Fase A — Ahora mismo (no depende de nadie)
1. Instalar: Docker, `kubectl`, `minikube` (o `kind`), `helm`, `k6` (o `hey`).
2. Crear el repositorio y la estructura de carpetas.
3. Construir los 3 servicios con sus `Dockerfile` y probarlos localmente con `docker run`.
4. Iniciar minikube: `minikube start --cpus=4 --memory=6144` y habilitar addons `ingress` y `metrics-server`.
5. Escribir y aplicar manifiestos (namespace, Deployments, Services, Ingress). **Definir `resources.requests` y `limits` de CPU/RAM en todos los Deployments** (sin `requests` de CPU el HPA no funciona).
6. Verificar acceso por Ingress.
7. Instalar Prometheus + Grafana con Helm (`kube-prometheus-stack`) en un namespace `monitoring`.
8. Primera prueba de falla manual: borrar un Pod y confirmar recreación.

### Fase B — Cuando llegue la info del Integrante 2 (supuestos)
9. Ajustar HPA: `minReplicas`, `maxReplicas`, umbral de CPU según el pico de pedidos/hora definido.
10. Ajustar la intensidad de la prueba de carga k6 (usuarios virtuales y duración) según esos números.
11. Crear alertas definitivas alineadas con el objetivo de disponibilidad (y RTO/RPO) que defina el Integrante 2.

### Fase C — Pruebas y evidencias
12. Ejecutar la prueba de carga y capturar: HPA escalando, Grafana, alerta disparada.
13. Ejecutar la prueba de falla (borrar Pod y, si se puede, un nodo con `minikube node` o `kind` multinodo) y capturar la recuperación y el tiempo que tardó.
14. Guardar todo en `/evidencias` y registrar los tiempos medidos (ej.: "el Pod fue recreado en 8 s").

### Fase D — Documentación y entrega
15. Completar README (requisitos, cómo levantar, cómo correr pruebas, cómo limpiar).
16. Redactar el texto para el informe (ver sección 8).
17. Exportar diagrama de despliegue.
18. Ensayar la demo.

---

## 7. Detalles técnicos clave (para no atascarse)

- **HPA** (`autoscaling/v2`): métrica de CPU, ejemplo de partida: `minReplicas: 2`, `maxReplicas: 8`, `averageUtilization: 60` a `70`. Recordar que el porcentaje se calcula sobre `resources.requests.cpu`.
- **Probes:** definir `readinessProbe` y `livenessProbe` sobre `/health` en todos los servicios; esto refuerza la historia de resiliencia.
- **Ingress:** en minikube se usa `minikube tunnel` o `minikube ip` + entrada en `/etc/hosts`. Documentarlo en el README.
- **Prueba de carga:** k6 con rampa creciente (por ejemplo 0 a N usuarios virtuales en 2 minutos, mantener 3 min, bajar). Dirigirla a `POST /pedidos`.
- **Métricas de aplicación (opcional pero suma):** exponer `/metrics` con `prometheus_client` (Python) y crear un `ServiceMonitor`, para mostrar tiempo de respuesta y solicitudes por segundo en Grafana.
- **Alertas sugeridas (PrometheusRule):**
  - CPU del Deployment `api-pedidos` > 70% por 1 a 2 minutos.
  - Pods `api-pedidos` disponibles < mínimo esperado.
  - Reinicios de contenedor frecuentes.
- **Base de datos:** si se incluye PostgreSQL, usar `PersistentVolumeClaim` (conecta con el concepto de disco efímero vs. persistente visto en clase) y **no** escalarla con HPA.
- **Tiempo de demo:** la demo debe caber en pocos minutos. Preparar comandos en un script (`demo.sh`) y un panel de Grafana ya abierto.

---

## 8. Texto que debes entregar al Integrante 3 (para el informe)

Una a dos páginas que cubran:
1. Descripción del prototipo (servicios, qué hace cada uno, tecnología).
2. Cómo se accede (Service/Ingress).
3. Política de escalado: métrica, umbral, mínimo/máximo de réplicas y por qué (usar los supuestos del Integrante 2).
4. Monitoreo: qué métricas se observan y qué alertas existen.
5. Resultados de la prueba de carga (réplicas antes/después, tiempos de respuesta).
6. Resultados de la prueba de falla (qué se eliminó, cuánto tardó la recuperación).
7. Limitaciones (es un prototipo local, no producción).

Conectar con lo visto en clase: orquestación de contenedores (semana 5 y 9), monitoreo (semana 10), escalabilidad horizontal y elasticidad (semana 11), balanceo de carga (semana 12).

---

## 9. Dependencias con los otros integrantes

| Necesitas | De quién | Para | Mientras tanto |
|---|---|---|---|
| Pedidos/hora promedio y pico, disponibilidad objetivo, RTO/RPO | Integrante 2 | Ajustar HPA, carga y alertas | Usar valores provisionales (sección 10) |
| Lista de componentes de la arquitectura en la nube | Integrante 2 | Que el prototipo refleje la misma arquitectura | Avanzar con los 3 servicios base |

| Entregas | A quién | Cuándo |
|---|---|---|
| Diagrama de despliegue + resultados de pruebas de falla | Integrante 2 | Martes 1 de diciembre |
| Capturas, texto de escalado/monitoreo y link al repo | Integrante 3 | Martes 1 de diciembre |

---

## 10. Supuestos PROVISIONALES (reemplazar cuando el Integrante 2 envíe los oficiales)

- Día normal: 50 pedidos/hora. Pico de campaña navideña: 1,500 pedidos/hora (30 veces el promedio).
- Disponibilidad objetivo: 99.9%.
- Usar estos valores solo para empezar. **No los pongas en el informe como definitivos.**

---

## 11. Prompt inicial sugerido para Claude Code

Copia esto en Claude Code, dentro de una carpeta vacía:

```
Estoy desarrollando el prototipo de un proyecto final universitario de Servicios Cloud.
Lee el archivo INTEGRANTE_1_PROTOTIPO.md de esta carpeta y úsalo como especificación.

Quiero que:
1. Crees la estructura del repositorio (sección 5).
2. Implementes los 3 servicios en Python + FastAPI con Dockerfile, endpoints /health y /metrics,
   y un endpoint de pedidos que consuma algo de CPU para poder probar el HPA.
3. Escribas los manifiestos de Kubernetes (Deployments con requests/limits y probes, Services, Ingress, HPA).
4. Prepares la configuración de kube-prometheus-stack, una PrometheusRule con alertas y un dashboard de Grafana.
5. Crees el script de k6 para la prueba de carga y un demo.sh con los comandos de la demostración.
6. Escribas un README con instrucciones paso a paso para minikube.

Trabaja por fases, empezando por la Fase A. Después de cada fase dime cómo verificar que funciona.
Usa los supuestos provisionales de la sección 10 hasta que yo te dé los oficiales.
```

---

## 12. Checklist final

- [ ] 3 servicios corriendo en Kubernetes
- [ ] Acceso por Ingress
- [ ] HPA escalando bajo carga y bajando después
- [ ] Panel de Grafana con métricas
- [ ] Alerta disparada durante la prueba
- [ ] Recuperación ante falla evidenciada
- [ ] Evidencias en `/evidencias`
- [ ] README reproducible
- [ ] Texto para el informe entregado al Integrante 3
- [ ] Diagrama de despliegue entregado al Integrante 2
- [ ] Entiendo y puedo explicar TODO el proyecto (también las partes de los otros dos), porque la sustentación tiene ajuste individual de hasta 3 puntos
- [ ] Llevo mi DNI físico el día de la sustentación
