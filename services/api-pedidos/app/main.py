"""api-pedidos: recibe pedidos y calcula el total, con un costo de CPU configurable."""
import asyncio
import os
import secrets
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from typing import Annotated

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel, Field, StringConstraints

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
MAX_PEDIDOS = 10_000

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


# Almacenamiento en memoria, aislado en dos funciones para poder cambiarlo por Redis.
_pedidos: OrderedDict[str, dict] = OrderedDict()


def guardar_pedido(pedido: dict) -> None:
    _pedidos[pedido["id"]] = pedido
    if len(_pedidos) > MAX_PEDIDOS:
        _pedidos.popitem(last=False)


def buscar_pedido(pedido_id: str) -> dict | None:
    return _pedidos.get(pedido_id)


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
    guardar_pedido(pedido)
    return pedido


@app.get("/pedidos/{pedido_id}")
async def obtener_pedido(pedido_id: str):
    pedido = buscar_pedido(pedido_id)
    if pedido is None:
        raise HTTPException(404, "Pedido no encontrado")
    return pedido
