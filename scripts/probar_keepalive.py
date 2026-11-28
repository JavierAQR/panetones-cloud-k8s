# Intenta reproducir el 502 por reutilizacion de conexiones inactivas (requiere `minikube tunnel`).
#   python scripts/probar_keepalive.py evidencias/keepalive-NOMBRE.csv [rondas]
# Rafagas simultaneas separadas por unos 5 s, el timeout por defecto de Uvicorn. Los POST van
# vacios: la API responde 422, no crea pedidos y no gasta CPU simulada. No sobrescribe el archivo.
import collections
import http.client
import os
import sys
import threading
import time
from datetime import datetime, timedelta, timezone

salida = sys.argv[1]
rondas = int(sys.argv[2]) if len(sys.argv) > 2 else 40
HILOS = 60
LIMA = timezone(timedelta(hours=-5))
if os.path.exists(salida):
    sys.exit(f"Ya existe {salida}")
total = collections.Counter()
candado = threading.Lock()


def rafaga(cuenta):
    barrera = threading.Barrier(HILOS)

    def uno():
        try:
            c = http.client.HTTPConnection("127.0.0.1", 80, timeout=15)
            c.connect()
            barrera.wait(20)
            c.request("POST", "/pedidos", b"{}", {"Content-Type": "application/json"})
            st = c.getresponse().status
            c.close()
        except Exception as e:
            st = type(e).__name__
        with candado:
            cuenta[st] += 1

    hs = [threading.Thread(target=uno) for _ in range(HILOS)]
    [h.start() for h in hs]
    [h.join() for h in hs]


with open(salida, "w", encoding="utf-8", newline="\n") as f:
    f.write("hora_lima,ronda,pausa_s,codigo_http,cantidad\n")
    for n in range(rondas):
        pausa = 4.95 + 0.1 * n / max(1, rondas - 1)  # recorre 4.95 a 5.05 s
        cuenta = collections.Counter()
        rafaga(cuenta)
        total += cuenta
        hora = datetime.now(LIMA).isoformat(timespec="milliseconds")
        for st, c in cuenta.items():
            f.write(f"{hora},{n},{pausa:.3f},{st},{c}\n")
        f.flush()
        time.sleep(pausa)
print("total", dict(total))
