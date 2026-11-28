"""seguimiento-delivery: estado simulado del reparto, calculado a partir del ID del pedido."""
import os
import re
import time

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

SEGUNDOS_POR_ESTADO = int(os.getenv("SEGUNDOS_POR_ESTADO", "30"))
if SEGUNDOS_POR_ESTADO < 1:
    raise ValueError("SEGUNDOS_POR_ESTADO debe ser mayor o igual a 1")

ESTADOS = ["RECIBIDO", "EN_PREPARACION", "EN_REPARTO", "ENTREGADO"]
FORMATO_ID = re.compile(r"PAN-([0-9a-f]{8})-[0-9a-f]{8}")

app = FastAPI(title="seguimiento-delivery")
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


@app.get("/seguimiento/{pedido_id}")
async def seguimiento(pedido_id: str):
    m = FORMATO_ID.fullmatch(pedido_id)
    if m is None:
        raise HTTPException(404, "ID de pedido con formato inválido")
    # Sin estado propio: cualquier réplica calcula la misma respuesta.
    segundos = max(0, int(time.time()) - int(m.group(1), 16))
    indice = min(segundos // SEGUNDOS_POR_ESTADO, len(ESTADOS) - 1)
    return {
        "id": pedido_id,
        "estado": ESTADOS[indice],
        "segundos_transcurridos": segundos,
        "historial": ESTADOS[: indice + 1],
        "simulado": True,
    }
