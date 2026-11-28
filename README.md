# Panetones Cloud

Prototipo del proyecto final de Servicios Cloud (UTP): tienda de panetones con delivery en campaña navideña, desplegada en
Kubernetes con escalado automático, monitoreo, alertas y pruebas de falla.

| Carpeta | Contenido |
|---|---|
| `services/` | Código y Dockerfile de los 3 servicios (Python + FastAPI) |
| `k8s/` | Namespace, Deployments, Services, Ingress, HPA, Redis y su PVC |
| `monitoring/` | Valores de kube-prometheus-stack, ServiceMonitors, alertas y dashboard |
| `loadtest/` | Prueba de carga con k6 |
| `scripts/` | Registrador del HPA, prueba de falla y preparación de capturas |
| `docs/` | Diagrama, texto del informe y resumen para el equipo |
| `evidencias/` | Resultados y capturas (no borrar ni sobrescribir) |
| `demo.ps1` | Demostración completa de unos 8 minutos |

![Diagrama de despliegue](docs/diagrama-despliegue.png)

| Servicio | Endpoints | Réplicas |
|---|---|---|
| `tienda-web` | `GET /`, `POST /comprar`, `GET /rastrear?id=`, `/health`, `/metrics` | 1 |
| `api-pedidos` | `POST /pedidos`, `GET /pedidos/{id}`, `/health`, `/metrics` | 2 a 8 (HPA) |
| `seguimiento-delivery` | `GET /seguimiento/{id}`, `/health`, `/metrics` | 1 |
| `redis` | Almacén de pedidos (solo interno) | 1 |

El Ingress no publica `/health` ni `/metrics`. Variables: `CPU_WORK_MS` (50; CPU por pedido), `REDIS_URL`,
`SEGUNDOS_POR_ESTADO` (30), `API_PEDIDOS_URL`, `SEGUIMIENTO_URL` y `TIMEOUT_SEGUNDOS` (5).

## 1. Requisitos (Windows, PowerShell 5.1)

Docker Desktop con al menos 6 GB de memoria, y unos 4 GB libres en Windows antes de empezar.

```powershell
winget install Docker.DockerDesktop
winget install Kubernetes.minikube
winget install Kubernetes.kubectl
winget install Helm.Helm
winget install GrafanaLabs.k6
```

Probado con Docker 29.6, minikube 1.39, Kubernetes 1.37, Helm 4.3 y k6 2.4. Los comandos se ejecutan desde la raíz del repositorio.

## 2. Instalación desde cero

```powershell
# 1. Clúster (si no entra, bajar --memory)
minikube start --driver=docker --cpus=4 --memory=6144
minikube addons enable ingress
minikube addons enable metrics-server

# 2. Imágenes
docker build -t panetones/api-pedidos:0.2.1 services/api-pedidos
docker build -t panetones/seguimiento-delivery:0.1.1 services/seguimiento-delivery
docker build -t panetones/tienda-web:0.1.1 services/tienda-web
minikube image load panetones/api-pedidos:0.2.1
minikube image load panetones/seguimiento-delivery:0.1.1
minikube image load panetones/tienda-web:0.1.1

# 3. Aplicación (el namespace va primero por orden alfabético: 00-)
kubectl wait --namespace ingress-nginx --for=condition=ready pod --selector=app.kubernetes.io/component=controller --timeout=300s
kubectl apply -f k8s/
kubectl wait --namespace panetones --for=condition=available deployment --all --timeout=180s

# 4. Monitoreo (chart con versión fija; primero el chart, que crea los CRD)
helm upgrade --install kps kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts --version 94.2.0 -n monitoring --create-namespace -f monitoring/values-kube-prometheus.yaml --wait --timeout 12m
kubectl apply -k monitoring/

# 5. Comprobar
kubectl get pods,svc,ingress,hpa,pvc -n panetones
kubectl get pods -n monitoring
```

Durante el primer minuto el HPA puede mostrar `<unknown>`. Si continúa: `kubectl top pods -n panetones` y
`kubectl describe hpa api-pedidos -n panetones`.

## 3. Abrir la tienda, Grafana, Prometheus y Alertmanager

Cada comando va en **su propia ventana** de PowerShell, que debe quedar abierta:

| Qué | Comando | Dirección |
|---|---|---|
| Tienda | `minikube tunnel` | <http://localhost> |
| Grafana | `kubectl port-forward -n monitoring svc/kps-grafana 3001:80` | <http://localhost:3001/d/panetones> |
| Prometheus | `kubectl port-forward -n monitoring svc/kps-prometheus 9090:9090` | <http://localhost:9090/alerts> |
| Alertmanager | `kubectl port-forward -n monitoring svc/kps-alertmanager 9093:9093` | <http://localhost:9093> |

- Con el driver `docker` en Windows, la IP de `minikube ip` no es accesible desde el navegador: por eso hace falta el túnel.
- Si el puerto 80 está ocupado: `kubectl port-forward -n ingress-nginx service/ingress-nginx-controller 8080:80` y abrir
  <http://localhost:8080> (los scripts asumen el puerto 80).
- Grafana usa el 3001 para no chocar con otro Grafana en el 3000.

**Contraseña de Grafana:** usuario `admin`. El chart genera una contraseña aleatoria en cada instalación y la guarda en un Secret;
no está en el repositorio. Para verla:

```powershell
$b64 = kubectl get secret -n monitoring kps-grafana -o jsonpath='{.data.admin-password}'
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
```

No compartirla en capturas ni en el informe.

## 4. Repetir las pruebas

Comprobar primero que todo está vivo. También ofrece borrar los pedidos de prueba, y solo con confirmación:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\preparar-capturas.ps1
```

`-SoloVerificar` no borra nada. Si se añade un script de prueba nuevo, registrar su cliente y dirección en `scripts/limpiar_pedidos.py`.

### Carga y escalado (k6)

El HPA mantiene de 2 a 8 réplicas de `api-pedidos` con objetivo de 60% de CPU sobre `requests.cpu` (200m), es decir 120m de media
por Pod. En dos ventanas, primero el registrador:

```powershell
# Ventana 1: no sobrescribe; si el archivo ya existe, se detiene
powershell -ExecutionPolicy Bypass -File scripts\registrar-hpa.ps1 -Salida evidencias\hpa-timeline-nueva.csv
```

```powershell
# Ventana 2, unos 20 s después. cmd /c evita que PowerShell 5.1 altere la codificación.
# Cuidado: sobrescribe el .txt indicado.
cmd /c "k6 run --quiet --no-color -e VUS=12 loadtest\k6-pedidos.js > evidencias\k6-resultado-nuevo.txt 2>&1"
```

Rampa de 1 min, meseta de 4 min y bajada de 1 min. Umbrales: p95 < 500 ms y errores < 1%. El HPA tarda unos 2 min en subir y
unos 5 a 6 min en bajar. El número de réplicas varía entre ejecuciones.

### Falla y recuperación

```powershell
powershell -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo api
powershell -ExecutionPolicy Bypass -File scripts\demo-falla.ps1 -Objetivo redis
```

- `-Objetivo api` borra un Pod de `api-pedidos` con tráfico continuo; `-Objetivo redis`, el de Redis.
- `-Objetivo alerta` mantiene 1 réplica hasta que se dispara `ApiPedidosPocasReplicas` (unas 50 eliminaciones; un Pod queda
  protegido). Requiere los `port-forward` de 9090 y 9093.
- `-Repeticiones N` repite y espera a que se estabilice. `-EnVivo` no espera a que el HPA vuelva al mínimo (lo usa `demo.ps1`).
- Guarda log, resumen y tráfico en `evidencias/` con fecha en el nombre. Nunca sobrescribe.

### Alertas

`ApiPedidosCpuAlta` (CPU > 70% del request), `ApiPedidosPocasReplicas` (menos de 2 disponibles) y `PanetonesReiniciosFrecuentes`
(más de 2 reinicios en 10 min). Se definen en `monitoring/alert-rules.yaml`. Tras editar eso o el dashboard, aplicar con
`kubectl apply -k monitoring/`.

### Demostración completa

```powershell
powershell -ExecutionPolicy Bypass -File demo.ps1
```

Indica en pantalla qué es `[MANUAL]`, `[AUTO]` o `[CAPTURA]`. Guarda sus salidas en `demo-salidas/`, que git ignora.

## 5. Solo con Docker (sin Kubernetes)

```powershell
docker network create panetones-net
docker run -d --name redis --network panetones-net redis:8.2.11-alpine
docker run -d --name api-pedidos --network panetones-net -p 127.0.0.1:8001:8000 -e CPU_WORK_MS=50 panetones/api-pedidos:0.2.1
docker run -d --name seguimiento-delivery --network panetones-net -p 127.0.0.1:8002:8000 panetones/seguimiento-delivery:0.1.1
docker run -d --name tienda-web --network panetones-net -p 127.0.0.1:8000:8000 panetones/tienda-web:0.1.1
Start-Sleep 5
8000, 8001, 8002 | ForEach-Object { Invoke-RestMethod "http://localhost:$_/health" } | Format-List
$cuerpo = '{"cliente":"Ana","direccion":"Av. Lima 1","items":[{"producto_id":"clasico","cantidad":2}]}'
$pedido = Invoke-RestMethod http://localhost:8001/pedidos -Method Post -ContentType 'application/json' -Body $cuerpo
$pedido | Format-List   # total esperado: 57.80
```

```powershell
docker rm -f tienda-web api-pedidos seguimiento-delivery redis
docker network rm panetones-net
```

## 6. Limpiar

Cerrar antes (`Ctrl+C`) las ventanas del túnel y los `port-forward`.

```powershell
minikube stop      # apaga; conserva el clúster y el volumen de Redis
minikube delete    # elimina el clúster, los pedidos y el historial de métricas (no se puede deshacer)
```

`minikube delete` no borra las imágenes de Docker ni la carpeta `evidencias/`. Para quitar solo el monitoreo:
`helm uninstall kps -n monitoring`.

## 7. Versiones de imagen y problema del 502 (detectado y corregido)

| Pruebas en `evidencias/` | api-pedidos | tienda-web y seguimiento |
|---|---|---|
| Carga oficial, `-2` y `-vus12`; fallas `falla-api-*` (serie de 5), `falla-redis-*` y `falla-alerta-b-*`; `keepalive-antes.csv` | 0.2.0 | 0.1.0 |
| `k6-resultado-vus12-keepalive75.txt`, `hpa-timeline-vus12-keepalive75.csv`, `alerta-cpu-vus12-keepalive75.csv`, `falla-api-keepalive75-*`, `keepalive-timeout-75.txt` | **0.2.1** | **0.1.1** |

En un ensayo de la demo apareció un 502 aislado. **Causa probable, no demostrada:** Uvicorn cerraba las conexiones inactivas a los
5 s y el Ingress las conserva 60 s, así que podía reutilizar una recién cerrada. Se intentó reproducir con
`scripts/probar_keepalive.py` y no se logró (`keepalive-antes.csv`: 2 400 respuestas, ninguna 502).

**Corrección:** `--timeout-keep-alive 75` en los 3 Dockerfile, mayor que los 60 s del Ingress. Después no hubo ningún 502, pero el
fallo era tan poco frecuente que una sola ejecución no prueba que el cambio sea la causa.

## 8. Limitaciones

- **Un solo nodo:** todo corre en una máquina; si cae, cae todo. La falla de un nodo **no se probó**: un segundo nodo no cabía en la RAM del equipo.
- **Redis** tiene una sola réplica: mientras su Pod se recrea, los pedidos responden 503. Graba cada segundo, así que una caída
  brusca puede perder el último segundo. Los pedidos caducan a las 24 h. No tiene contraseña (solo es accesible en el clúster).
- **Falla ordenada:** `kubectl delete pod` avisa al Pod y respeta el `preStop`; no equivale a un corte brusco.
- **Cifras:** pocas repeticiones, y k6 en el mismo equipo que el clúster. Los supuestos de demanda son provisionales.
- **Reloj de la VM:** en el equipo de pruebas, el reloj interno de Docker iba un 10% más lento que el de Windows
  (`evidencias/reloj-vm.txt`). k6 y los scripts miden con Windows. El p95 de Grafana y las esperas internas usan el de la VM.
- **Seguimiento simulado:** acepta cualquier ID con formato válido, sin comprobar que el pedido exista.
- **Precios** en `api-pedidos` (los que se cobran) y copiados en `tienda-web` (los que se muestran).
- **Monitoreo:** el historial se pierde si se recrea el Pod de Prometheus, y Alertmanager no envía avisos: se ven en su web.
- **Versiones:** las dependencias directas, Redis y el chart tienen versión fija; las transitivas y la imagen base de Python, no.
