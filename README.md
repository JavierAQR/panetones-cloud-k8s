# Panetones Cloud

Prototipo del proyecto final de Servicios Cloud (UTP): tienda de panetones con delivery en campaña navideña.

**Estado: Fase 1.** Los 3 servicios funcionan en contenedores con Docker. Kubernetes, HPA, monitoreo y
prueba de carga llegan en las fases siguientes (por eso `k8s/`, `monitoring/`, `loadtest/` y `docs/` están vacías).

## Servicios

| Servicio | Puerto local | Endpoints |
|---|---|---|
| `tienda-web` | 8000 | `GET /`, `POST /comprar`, `GET /rastrear?id=`, `GET /health`, `GET /metrics` |
| `api-pedidos` | 8001 | `POST /pedidos`, `GET /pedidos/{id}`, `GET /health`, `GET /metrics` |
| `seguimiento-delivery` | 8002 | `GET /seguimiento/{id}`, `GET /health`, `GET /metrics` |

| Variable | Servicio | Por defecto | Para qué |
|---|---|---|---|
| `CPU_WORK_MS` | api-pedidos | 50 | CPU (ms) que consume cada pedido, de 0 a 10000 |
| `SEGUNDOS_POR_ESTADO` | seguimiento-delivery | 30 | Duración de cada estado simulado |
| `API_PEDIDOS_URL` | tienda-web | `http://api-pedidos:8000` | Dirección de la API |
| `SEGUIMIENTO_URL` | tienda-web | `http://seguimiento-delivery:8000` | Dirección del seguimiento |
| `TIMEOUT_SEGUNDOS` | tienda-web | 5 | Espera máxima a otro servicio |

## Ejecutar (PowerShell, con Docker Desktop iniciado)

Requisito: Docker Desktop. No hace falta instalar Python. Ejecutar desde la raíz del repositorio.

```powershell
# 1. Construir
docker build -t panetones/api-pedidos:0.1.0 services/api-pedidos
docker build -t panetones/seguimiento-delivery:0.1.0 services/seguimiento-delivery
docker build -t panetones/tienda-web:0.1.0 services/tienda-web

# 2. Levantar
docker network create panetones-net
docker run -d --name api-pedidos --network panetones-net -p 127.0.0.1:8001:8000 -e CPU_WORK_MS=50 panetones/api-pedidos:0.1.0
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
docker rm -f tienda-web api-pedidos seguimiento-delivery
docker network rm panetones-net
```

## Limitaciones

- Los pedidos se guardan en memoria: se pierden al reiniciar `api-pedidos` y no se comparten entre réplicas.
- El seguimiento es simulado: acepta cualquier ID con formato válido, sin comprobar que el pedido exista.
- Los precios están en `api-pedidos` (los que se cobran) y copiados en `tienda-web` (los que se muestran).
- Las dependencias directas tienen versión fija; las transitivas y la imagen base no.
