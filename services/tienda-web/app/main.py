"""tienda-web: catálogo, formulario de pedido y rastreo. Llama a los otros servicios desde el servidor."""
import os
import time
from contextlib import asynccontextmanager
from pathlib import Path
from urllib.parse import quote

import httpx
from fastapi import FastAPI, Form, Request, Response
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

API_PEDIDOS_URL = os.getenv("API_PEDIDOS_URL", "http://api-pedidos:8000")
SEGUIMIENTO_URL = os.getenv("SEGUIMIENTO_URL", "http://seguimiento-delivery:8000")
TIMEOUT = float(os.getenv("TIMEOUT_SEGUNDOS", "5"))

# Copia para mostrar: el total lo calcula siempre api-pedidos.
CATALOGO = [
    {"id": "clasico", "nombre": "Panetón clásico", "detalle": "Frutas confitadas y pasas", "precio": "24.90"},
    {"id": "chocolate", "nombre": "Panetón de chocolate", "detalle": "Con chispas de cacao", "precio": "29.90"},
    {"id": "integral", "nombre": "Panetón integral", "detalle": "Harina integral y frutos secos", "precio": "27.50"},
    {"id": "premium", "nombre": "Panetón premium", "detalle": "Edición navideña en lata", "precio": "45.00"},
]
NOMBRES = {p["id"]: p["nombre"] for p in CATALOGO}
PASOS = [("RECIBIDO", "Recibido"), ("EN_PREPARACION", "En preparación"), ("EN_REPARTO", "En reparto"), ("ENTREGADO", "Entregado")]


@asynccontextmanager
async def ciclo_de_vida(app: FastAPI):
    async with httpx.AsyncClient(timeout=TIMEOUT) as cliente:
        app.state.http = cliente
        yield


app = FastAPI(title="tienda-web", lifespan=ciclo_de_vida)
app.mount("/static", StaticFiles(directory=Path(__file__).parent / "static"), name="static")
plantillas = Jinja2Templates(directory=Path(__file__).parent / "templates")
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


def pagina(request: Request, nombre: str, status: int = 200, **datos):
    return plantillas.TemplateResponse(request, nombre, datos, status_code=status)


def error(request: Request, status: int, mensaje: str):
    return pagina(request, "error.html", status, mensaje=mensaje)


@app.get("/")
async def inicio(request: Request, producto: str = ""):
    # "Pedir" en el catálogo recarga con el panetón ya elegido (sin JavaScript).
    return pagina(request, "index.html", catalogo=CATALOGO, elegido=producto)


@app.post("/comprar")
async def comprar(
    request: Request,
    cliente: str = Form(""),
    direccion: str = Form(""),
    producto_id: str = Form(""),
    cantidad: str = Form(""),
):
    # La validación real vive en api-pedidos; aquí solo se traduce su respuesta.
    cuerpo = {
        "cliente": cliente,
        "direccion": direccion,
        "items": [{"producto_id": producto_id, "cantidad": cantidad}],
    }
    try:
        r = await app.state.http.post(f"{API_PEDIDOS_URL}/pedidos", json=cuerpo)
        if r.status_code == 422:
            return error(request, 422, "Revisa los datos del pedido: hay campos vacíos o no válidos.")
        r.raise_for_status()
        pedido = r.json()
    except httpx.HTTPError:
        return error(request, 503, "No pudimos registrar tu pedido. Inténtalo en unos segundos.")
    return pagina(request, "pedido.html", 201, pedido=pedido, nombres=NOMBRES)


@app.get("/rastrear")
async def rastrear(request: Request, id: str = ""):
    try:
        # quote + quitar puntos: el ID lo escribe el usuario y no debe poder
        # cambiar la ruta interna (httpx normaliza "..").
        codigo = quote(id.strip(" ."), safe="")
        r = await app.state.http.get(f"{SEGUIMIENTO_URL}/seguimiento/{codigo}")
        if r.status_code == 404:
            return error(request, 404, "No encontramos un pedido con ese código.")
        r.raise_for_status()
        datos = r.json()
    except httpx.HTTPError:
        return error(request, 503, "El seguimiento no está disponible. Inténtalo en unos segundos.")
    return pagina(request, "seguimiento.html", datos=datos, pasos=PASOS)
