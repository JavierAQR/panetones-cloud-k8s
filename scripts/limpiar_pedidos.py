# Lo ejecuta preparar-capturas.ps1 dentro de un Pod de api-pedidos.
#   python limpiar_pedidos.py contar | borrar
# Un pedido es de prueba solo si coinciden cliente Y direccion con los que usan los scripts,
# o si su ID esta en la lista. Todo lo demas se conserva.
import collections
import json
import os
import sys

import redis

DE_PRUEBA = {
    ("Prueba k6", "Carga"),
    ("Prueba", "Carga"),
    ("Prueba", "Fase 3"),
    ("Prueba falla", "Fase 6"),
    ("Prueba demo", "Fase 7"),
}
IDS_DE_PRUEBA = {"PAN-6b0b2bae-c12c6d6c"}  # prueba manual de la Fase 2

r = redis.Redis.from_url(os.environ["REDIS_URL"], decode_responses=True)
claves = list(r.scan_iter("pedido:*", count=1000))
borrar, conservar = [], []
grupos = collections.Counter()
for i in range(0, len(claves), 500):
    lote = claves[i:i + 500]
    for clave, valor in zip(lote, r.mget(lote)):
        if valor is None:  # caduco entre la lectura de claves y la de valores
            continue
        d = json.loads(valor)
        par = (d.get("cliente"), d.get("direccion"))
        if par in DE_PRUEBA or d.get("id") in IDS_DE_PRUEBA:
            borrar.append(clave)
            grupos[par] += 1
        else:
            conservar.append(d.get("id"))

for (cliente, direccion), n in grupos.most_common():
    print(f"  de prueba: {n:6} {cliente} / {direccion}")
for pid in conservar[:20]:
    print(f"  se conserva: {pid}")
if sys.argv[1] == "borrar":
    n = sum(r.delete(*borrar[i:i + 500]) for i in range(0, len(borrar), 500))
    print(f"BORRADOS {n}")
print(f"TOTAL de_prueba={len(borrar)} se_conservan={len(conservar)} en_redis={r.dbsize()}")
