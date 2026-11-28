"""api-pedidos: recibe pedidos y calcula el total, con un costo de CPU configurable."""
import asyncio
import json
import os
import secrets
import socket
import time
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from typing import Annotated

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel, Field, StringConstraints
from redis.asyncio import Redis
from redis.asyncio.retry import Retry
from redis.backoff import NoBackoff
from redis.exceptions import RedisError

CPU_WORK_MS = int(os.getenv("CPU_WORK_MS", "50"))
if not 0 <= CPU_WORK_MS <= 10_000:
    raise ValueError("CPU_WORK_MS debe estar entre 0 y 10000")

# tienda-web muestra una copia de estos precios; el que se cobra es siempre este.
PRECIOS = {
    "clasico": Decimal("24.90"),
    "chocolate": Decimal("29.90"),
    "integral": Decimal("27.50"),
    "premium": Decimal("45.00"),
}
ENVIO = Decimal("8.00")
REDIS_URL = os.getenv("REDIS_URL", "redis://redis:6379/0")
TTL_PEDIDO = 24 * 3600  # los pedidos caducan: la prueba de carga no llena Redis
INSTANCIA = socket.gethostname()  # en Kubernetes es el nombre del Pod

app = FastAPI(title="api-pedidos")
PETICIONES = Counter("http_requests_total", "Peticiones HTTP", ["method", "route", "status"])
DURACION = Histogram("http_request_duration_seconds", "Duración HTTP", ["method", "route"])


@app.middleware("http")
async def medir(request: Request, call_next):
    inicio = time.perf_counter()
    status = 500
    try:
        respuesta = await call_next(request)
        status = respuesta.status_code
        respuesta.headers["X-Instancia"] = INSTANCIA  # qué réplica respondió
        return respuesta
    finally:
        # Plantilla de la ruta y no la URL real: evita una serie por cada pedido.
        ruta = getattr(request.scope.get("route"), "path", "sin_ruta")
        PETICIONES.labels(request.method, ruta, str(status)).inc()
        DURACION.labels(request.method, ruta).observe(time.perf_counter() - inicio)


@app.get("/health")
async def health():
    return {"status": "ok", "servicio": app.title}


@app.get("/metrics")
async def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


Texto = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]


class Item(BaseModel):
    producto_id: str
    cantidad: int = Field(ge=1, le=100)


class PedidoNuevo(BaseModel):
    cliente: Texto
    direccion: Texto
    items: list[Item] = Field(min_length=1, max_length=20)


# Los pedidos viven en Redis, fuera del Pod: cualquier réplica puede leerlos.
# Tiempos cortos y un solo reintento: si Redis cae se responde 503 pronto.
# /health no consulta Redis: reiniciar la API no arreglaría una caída de Redis.
_redis = Redis.from_url(
    REDIS_URL,
    decode_responses=True,
    socket_connect_timeout=1,
    socket_timeout=1,
    retry=Retry(NoBackoff(), 1),
)


async def guardar_pedido(pedido: dict) -> None:
    await _redis.set(f"pedido:{pedido['id']}", json.dumps(pedido), ex=TTL_PEDIDO)


async def buscar_pedido(pedido_id: str) -> dict | None:
    datos = await _redis.get(f"pedido:{pedido_id}")
    return json.loads(datos) if datos else None


@app.exception_handler(RedisError)
async def redis_caido(request: Request, exc: RedisError):
    return JSONResponse({"detail": "Almacén de pedidos no disponible"}, status_code=503)


# Un solo hilo de cálculo: no bloquea el event loop (/health sigue respondiendo)
# y, por el GIL, más hilos no darían más rendimiento.
_calculo = ThreadPoolExecutor(max_workers=1)


def calcular(items: list[Item]) -> tuple[Decimal, float]:
    inicio = time.thread_time()
    subtotal = sum((PRECIOS[i.producto_id] * i.cantidad for i in items), Decimal(0))
    # thread_time mide CPU usada, no reloj: el costo por pedido es el mismo
    # aunque Kubernetes limite la CPU del Pod.
    x = 1
    while (time.thread_time() - inicio) * 1000 < CPU_WORK_MS:
        for _ in range(200):
            x = (x * 1103515245 + 12345) % 2147483648
    return subtotal, (time.thread_time() - inicio) * 1000


@app.post("/pedidos", status_code=201)
async def crear_pedido(datos: PedidoNuevo):
    for item in datos.items:
        if item.producto_id not in PRECIOS:
            raise HTTPException(422, f"Producto inexistente: {item.producto_id}")
    subtotal, cpu_ms = await asyncio.get_running_loop().run_in_executor(
        _calculo, calcular, datos.items
    )
    ahora = int(time.time())
    pedido = {
        # La fecha va dentro del ID: seguimiento-delivery calcula el estado sin base de datos.
        "id": f"PAN-{ahora:08x}-{secrets.token_hex(4)}",
        "creado": ahora,
        **datos.model_dump(),
        "subtotal": f"{subtotal:.2f}",
        "envio": f"{ENVIO:.2f}",
        "total": f"{subtotal + ENVIO:.2f}",
        "cpu_ms": round(cpu_ms, 1),
    }
    await guardar_pedido(pedido)
    return pedido


@app.get("/pedidos/{pedido_id}")
async def obtener_pedido(pedido_id: str):
    pedido = await buscar_pedido(pedido_id)
    if pedido is None:
        raise HTTPException(404, "Pedido no encontrado")
    return pedido
