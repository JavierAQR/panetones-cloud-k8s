# Panetones Cloud

Prototipo del proyecto final de Servicios Cloud (UTP): tienda de panetones con delivery en campaña navideña.

**Estado: Fase 4.** Los 3 servicios y Redis corren en Kubernetes (minikube) con acceso por Ingress, HPA en `api-pedidos`
y prueba de carga con k6. El monitoreo llega en la fase siguiente (por eso `monitoring/` y `docs/` están vacías).

## Servicios

| Servicio | Puerto local | Endpoints |
|---|---|---|
| `tienda-web` | 8000 | `GET /`, `POST /comprar`, `GET /rastrear?id=`, `GET /health`, `GET /metrics` |
| `api-pedidos` | 8001 | `POST /pedidos`, `GET /pedidos/{id}`, `GET /health`, `GET /metrics` |
| `seguimiento-delivery` | 8002 | `GET /seguimiento/{id}`, `GET /health`, `GET /metrics` |

| Variable | Servicio | Por defecto | Para qué |
|---|---|---|---|
| `CPU_WORK_MS` | api-pedidos | 50 | CPU (ms) que consume cada pedido, de 0 a 10000 |
| `REDIS_URL` | api-pedidos | `redis://redis:6379/0` | Dónde se guardan los pedidos |
| `SEGUNDOS_POR_ESTADO` | seguimiento-delivery | 30 | Duración de cada estado simulado |
| `API_PEDIDOS_URL` | tienda-web | `http://api-pedidos:8000` | Dirección de la API |
| `SEGUIMIENTO_URL` | tienda-web | `http://seguimiento-delivery:8000` | Dirección del seguimiento |
| `TIMEOUT_SEGUNDOS` | tienda-web | 5 | Espera máxima a otro servicio |

## Ejecutar en Kubernetes (Windows, PowerShell 5.1)

Requisitos: Docker Desktop iniciado, `minikube` y `kubectl`. Ejecutar desde la raíz del repositorio.

```powershell
# 1. Clúster (requiere al menos 6 GB asignados a Docker Desktop; si no entra, bajar --memory)
minikube start --driver=docker --cpus=4 --memory=6144
minikube addons enable ingress
minikube addons enable metrics-server

# 2. Imágenes
docker build -t panetones/api-pedidos:0.2.0 services/api-pedidos
docker build -t panetones/seguimiento-delivery:0.1.0 services/seguimiento-delivery
docker build -t panetones/tienda-web:0.1.0 services/tienda-web
minikube image load panetones/api-pedidos:0.2.0
minikube image load panetones/seguimiento-delivery:0.1.0
minikube image load panetones/tienda-web:0.1.0

# 3. Desplegar (el namespace va primero por el orden alfabético: 00-)
kubectl wait --namespace ingress-nginx --for=condition=ready pod --selector=app.kubernetes.io/component=controller --timeout=300s
kubectl apply -f k8s/
kubectl wait --namespace panetones --for=condition=available deployment --all --timeout=180s
kubectl get pods,svc,ingress,hpa,pvc -n panetones
```

### Abrir la tienda

Con el driver `docker` en Windows, la IP de `minikube ip` no es accesible desde el navegador. Hace falta un túnel:

1. Abrir otra ventana de PowerShell, ejecutar `minikube tunnel` y **dejarla abierta**.
2. Abrir <http://localhost> en el navegador (puerto 80, con `http`).
3. Para terminar: `Ctrl+C` en la ventana del túnel.

Si el puerto 80 está ocupado, usar en su lugar:
`kubectl port-forward -n ingress-nginx service/ingress-nginx-controller 8080:80` y abrir <http://localhost:8080>.

### Escalado automático (HPA)

`api-pedidos` escala de 2 a 8 réplicas con objetivo de 60% de CPU sobre `requests.cpu` (200m), es decir 120m de media por Pod.

```powershell
kubectl get hpa -n panetones -w
```

Durante el primer minuto tras desplegar, `TARGETS` puede mostrar `<unknown>`: metrics-server aún no tiene muestras.
Si continúa: `kubectl top pods -n panetones` y `kubectl describe hpa api-pedidos -n panetones`.
Para bajar réplicas, el HPA espera 5 minutos (valor por defecto) y así evita oscilaciones.

### Prueba de carga (k6)

Requiere `k6` y `minikube tunnel` abierto. En dos ventanas de PowerShell, primero el registrador:

```powershell
# Ventana 1 (no sobrescribe: si el archivo ya existe, se detiene)
powershell -ExecutionPolicy Bypass -File scripts\registrar-hpa.ps1 -Salida evidencias\hpa-timeline-2.csv
```

```powershell
# Ventana 2, unos 20 s después. cmd /c evita que PowerShell 5.1 altere la codificación del archivo.
# Cuidado: sobrescribe el .txt indicado.
cmd /c "k6 run --quiet --no-color loadtest\k6-pedidos.js > evidencias\k6-resultado-2.txt 2>&1"
```

Rampa de 1 min hasta 10 usuarios virtuales, 4 min de meseta y 1 min de bajada (`-e VUS=` cambia N). Umbrales: p95 < 500 ms,
errores < 1%. El registrador termina solo cuando el HPA vuelve al mínimo (unos 6 min después de k6).
Los resultados de la ejecución oficial están en `evidencias/hpa-timeline.csv` y `evidencias/k6-resultado.txt`.

### Apagar

`minikube stop` conserva el clúster y el volumen de Redis; `minikube delete` lo elimina todo, incluidos los pedidos.

## Ejecutar solo con Docker (PowerShell, con Docker Desktop iniciado)

Requisito: Docker Desktop. No hace falta instalar Python. Ejecutar desde la raíz del repositorio.

```powershell
# 1. Construir
docker build -t panetones/api-pedidos:0.2.0 services/api-pedidos
docker build -t panetones/seguimiento-delivery:0.1.0 services/seguimiento-delivery
docker build -t panetones/tienda-web:0.1.0 services/tienda-web

# 2. Levantar
docker network create panetones-net
docker run -d --name redis --network panetones-net redis:8.2.11-alpine
docker run -d --name api-pedidos --network panetones-net -p 127.0.0.1:8001:8000 -e CPU_WORK_MS=50 panetones/api-pedidos:0.2.0
docker run -d --name seguimiento-delivery --network panetones-net -p 127.0.0.1:8002:8000 panetones/seguimiento-delivery:0.1.0
docker run -d --name tienda-web --network panetones-net -p 127.0.0.1:8000:8000 panetones/tienda-web:0.1.0
Start-Sleep 5

# 3. Probar
8000, 8001, 8002 | ForEach-Object { Invoke-RestMethod "http://localhost:$_/health" } | Format-List
$cuerpo = '{"cliente":"Ana","direccion":"Av. Lima 1","items":[{"producto_id":"clasico","cantidad":2}]}'
$pedido = Invoke-RestMethod http://localhost:8001/pedidos -Method Post -ContentType 'application/json' -Body $cuerpo
$pedido | Format-List   # total esperado: 57.80
Invoke-RestMethod "http://localhost:8001/pedidos/$($pedido.id)" | Format-List
Invoke-RestMethod "http://localhost:8002/seguimiento/$($pedido.id)" | Format-List
(Invoke-WebRequest http://localhost:8001/metrics -UseBasicParsing).Content
```

La tienda se abre en <http://localhost:8000>.

## Limpiar

```powershell
docker rm -f tienda-web api-pedidos seguimiento-delivery redis
docker network rm panetones-net
```

## Limitaciones

- Redis tiene una sola réplica: mientras su Pod se recrea, los pedidos responden 503. Los datos están en un PVC, en el disco
  del único nodo, y se graban cada segundo: una caída brusca puede perder el último segundo. Caducan a las 24 h.
- Redis no tiene contraseña (solo es accesible dentro del clúster).
- El seguimiento es simulado: acepta cualquier ID con formato válido, sin comprobar que el pedido exista.
- Los precios están en `api-pedidos` (los que se cobran) y copiados en `tienda-web` (los que se muestran).
- Las dependencias directas tienen versión fija; las transitivas y la imagen base no.
