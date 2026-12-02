# -*- coding: utf-8 -*-
"""Genera docs/Informe_Integrante1_Prototipo.docx desde docs/texto-informe.md + evidencias/.
Re-ejecutable: python3 scripts/generar_informe_docx.py  (tras editar el .md o añadir capturas)."""
import os, re, io, sys
from docx import Document
from docx.shared import Pt, Cm, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_COLOR_INDEX
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(ROOT, "evidencias"); DOCS = os.path.join(ROOT, "docs")
OUT = os.path.join(DOCS, "Informe_Integrante1_Prototipo.docx")  # Sección 6 lista para pegar
MAXH = 10.5; MAXW = 15.5

FIGS = {
 "1": [("../docs/diagrama-despliegue.png", "Diagrama de despliegue del prototipo en Kubernetes (minikube, un nodo)."),
       ("01-pods-servicios.jpg", "Pods, Services e Ingress del namespace panetones en ejecución."),
       ("01b-pods-monitoring.jpg", "Pods del stack de monitoreo (namespace monitoring).")],
 "2": [("02a-tienda-portada.jpg", "Página de inicio de la tienda, servida a través del Ingress en http://localhost."),
       ("02c-tienda-pedidos.jpg", "Sección de productos y pedidos de la tienda."),
       ("02-tienda-pedido.jpg", "Formulario de pedido: la solicitud pasa por el Ingress hacia api-pedidos."),
       ("02b-tienda-rastreo.jpg", "Rastreo del pedido: consulta al servicio seguimiento-delivery.")],
 "4": [("07-prometheus-targets.jpg", "Targets de Prometheus: los servicios y el stack en estado UP."),
       ("05a-reglas-alerta-reposo.jpg", "Reglas de alerta cargadas, en reposo (sin carga)."),
       ("05-alerta-firing.jpg", "Alerta de CPU alta en api-pedidos en estado Firing durante la prueba de carga."),
       ("05b-alertmanager.jpg", "La misma alerta recibida en Alertmanager.")],
 "5": [("03-hpa-escalando.jpg", "HPA escalando api-pedidos durante la prueba de carga (kubectl get hpa -w)."),
       ("04-grafana-carga.jpg", "Panel de Grafana durante la meseta de la prueba: CPU, réplicas, solicitudes/s, p95 y errores.")],
 "6": [("06-falla-pod-recuperacion.jpg", "Prueba de falla: se borra un Pod de api-pedidos y se mide la recuperación."),
       ("06b-pods-watch-falla.jpg", "Vista de los Pods durante la falla: el reemplazo se crea mientras la otra réplica atiende.")],
}
FIGN = [0]
missing = []

def shade(cell, color):
    tcPr = cell._tc.get_or_add_tcPr(); s = OxmlElement("w:shd")
    s.set(qn("w:val"), "clear"); s.set(qn("w:color"), "auto"); s.set(qn("w:fill"), color); tcPr.append(s)

def add_runs(p, text, size=None, base_bold=False):
    parts = re.split(r"(\*\*.+?\*\*|`.+?`|\*[^*\s][^*]*?\*)", text)
    for part in parts:
        if not part: continue
        bold = base_bold; ital = False; code = False
        if part.startswith("**") and part.endswith("**"): part = part[2:-2]; bold = True
        elif part.startswith("`") and part.endswith("`"): part = part[1:-1]; code = True
        elif part.startswith("*") and part.endswith("*") and len(part) > 2: part = part[1:-1]; ital = True
        # resaltar [ACTUALIZAR]
        for seg in re.split(r"(\[ACTUALIZAR\])", part):
            if not seg: continue
            r = p.add_run(seg); r.bold = bold or seg == "[ACTUALIZAR]"; r.italic = ital
            if code: r.font.name = "Consolas"; r._element.rPr.rFonts.set(qn("w:eastAsia"), "Consolas")
            if size: r.font.size = Pt(size)
            if seg == "[ACTUALIZAR]": r.font.highlight_color = WD_COLOR_INDEX.YELLOW

def add_figure(doc, fname, caption):
    path = os.path.normpath(os.path.join(EV, fname))
    if not os.path.exists(path):
        missing.append(fname)
        p = doc.add_paragraph(); r = p.add_run(f"[PENDIENTE: insertar captura «{os.path.basename(fname)}» — {caption}]")
        r.bold = True; r.font.highlight_color = WD_COLOR_INDEX.YELLOW
        return
    FIGN[0] += 1
    im = Image.open(path); w, h = im.size
    if max(w, h) > 1800: im.thumbnail((1800, 1800))
    buf = io.BytesIO(); im.convert("RGB").save(buf, "JPEG", quality=85) if not path.endswith(".png") else im.save(buf, "PNG")
    buf.seek(0)
    wc = MAXW; hc = wc * h / w
    if hc > MAXH: hc = MAXH; wc = hc * w / h
    p = doc.add_paragraph(); p.alignment = WD_ALIGN_PARAGRAPH.CENTER; p.paragraph_format.keep_with_next = True
    p.paragraph_format.space_before = Pt(6); p.paragraph_format.space_after = Pt(2)
    p.add_run().add_picture(buf, width=Cm(wc))
    c = doc.add_paragraph(); c.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = c.add_run(f"Figura {FIGN[0]}. "); r.bold = True; r.font.size = Pt(9.5)
    r = c.add_run(caption); r.font.size = Pt(9.5); r.italic = True
    c.paragraph_format.space_after = Pt(10)

def add_table(doc, rows):
    hdr = rows[0]; body = rows[1:]
    t = doc.add_table(rows=1, cols=len(hdr)); t.style = "Table Grid"; t.alignment = WD_TABLE_ALIGNMENT.CENTER
    for i, h in enumerate(hdr):
        c = t.rows[0].cells[i]; c.text = ""; add_runs(c.paragraphs[0], h, 9.5, True); shade(c, "D9E2F3")
    for row in body:
        cells = t.add_row().cells
        for i, v in enumerate(row):
            cells[i].text = ""; add_runs(cells[i].paragraphs[0], v, 9.5)
    for r_ in t.rows:
        for c in r_.cells:
            for p in c.paragraphs: p.paragraph_format.space_after = Pt(2)
    doc.add_paragraph().paragraph_format.space_after = Pt(4)

def page_field(par):
    for t, txt in (("begin", None), (None, "PAGE"), ("end", None)):
        r = par.add_run()
        if t: e = OxmlElement("w:fldChar"); e.set(qn("w:fldCharType"), t)
        else: e = OxmlElement("w:instrText"); e.set(qn("xml:space"), "preserve"); e.text = txt
        r._r.append(e)

doc = Document()
sec = doc.sections[0]
sec.page_width, sec.page_height = Cm(21), Cm(29.7)
sec.left_margin = sec.right_margin = Cm(2.5); sec.top_margin = sec.bottom_margin = Cm(2.2)
st = doc.styles["Normal"]; st.font.name = "Calibri"; st.font.size = Pt(11)
st.element.rPr.rFonts.set(qn("w:eastAsia"), "Calibri"); st.paragraph_format.space_after = Pt(6); st.paragraph_format.line_spacing = 1.1
for name, sz in (("Heading 1", 16), ("Heading 2", 13)):
    h = doc.styles[name]; h.font.name = "Calibri"; h.font.size = Pt(sz); h.font.bold = True; h.font.color.rgb = RGBColor(0x1F, 0x38, 0x64)
    h.element.rPr.rFonts.set(qn("w:eastAsia"), "Calibri"); h.element.rPr.rFonts.set(qn("w:ascii"), "Calibri"); h.element.rPr.rFonts.set(qn("w:hAnsi"), "Calibri")
    h.paragraph_format.space_before = Pt(14); h.paragraph_format.space_after = Pt(6); h.paragraph_format.keep_with_next = True
fp = sec.footer.paragraphs[0]; fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
r = fp.add_run("Servicios Cloud – Prototipo funcional (Integrante 1) · Página "); r.font.size = Pt(9); page_field(fp)


MD65 = """
El código, los manifiestos de Kubernetes, el monitoreo, la prueba de carga y los scripts están en un único repositorio. **[ACTUALIZAR]** Enlace del repositorio: pegar aquí la URL (por ejemplo, GitHub) antes de entregar.

| Carpeta | Contenido |
|---|---|
| `services/` | Código y Dockerfile de los tres servicios (Python y FastAPI) |
| `k8s/` | Namespace, Deployments, Services, Ingress, HPA, Redis y su volumen |
| `monitoring/` | Valores de kube-prometheus-stack, ServiceMonitors, alertas y panel de Grafana |
| `loadtest/` | Prueba de carga con k6 |
| `scripts/` | Registrador del HPA, prueba de falla y preparación de capturas |
| `docs/` y `evidencias/` | Diagrama, texto del informe, resultados y capturas |

**Requisitos.** Windows con PowerShell, Docker Desktop (6 GB de memoria como mínimo), minikube, kubectl, Helm y k6 (instalables con winget). Los comandos se ejecutan desde la raíz del repositorio.

**Instalación resumida.**

```
minikube start --driver=docker --cpus=4 --memory=6144
minikube addons enable ingress
minikube addons enable metrics-server
docker build -t panetones/api-pedidos:0.2.1 services/api-pedidos     (y los otros dos servicios)
minikube image load panetones/api-pedidos:0.2.1                      (y los otros dos servicios)
kubectl apply -f k8s/
helm upgrade --install kps kube-prometheus-stack --version 94.2.0 -n monitoring --create-namespace -f monitoring/values-kube-prometheus.yaml
kubectl apply -k monitoring/
```

**Acceso.** La tienda se abre con `minikube tunnel` en `http://localhost`. Grafana, Prometheus y Alertmanager se abren con `kubectl port-forward` (puertos 3001, 9090 y 9093). La contraseña de Grafana la genera el chart y no se incluye en el repositorio.

**Repetir las pruebas.** La carga se ejecuta con `k6 run -e VUS=12 loadtest/k6-pedidos.js` junto con `scripts/registrar-hpa.ps1`; la falla con `scripts/demo-falla.ps1 -Objetivo api` (o `redis`); y la demostración completa de unos 8 minutos con `demo.ps1`. El README del repositorio detalla cada paso, incluida la limpieza con `minikube delete`.
"""

def render(lines):
    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("```"):
            i += 1
            while i < len(lines) and not lines[i].startswith("```"):
                pp = doc.add_paragraph(); pp.paragraph_format.space_after = Pt(0)
                rr = pp.add_run(lines[i]); rr.font.name = "Consolas"; rr.font.size = Pt(8.5)
                i += 1
            i += 1; doc.add_paragraph().paragraph_format.space_after = Pt(2); continue
        if ln.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                cells = [x.strip() for x in lines[i].strip().strip("|").split("|")]
                if not all(re.fullmatch(r"-+", x) for x in cells): rows.append(cells)
                i += 1
            add_table(doc, rows); continue
        if ln.startswith("- "):
            txt = ln[2:]; i += 1
            while i < len(lines) and lines[i].startswith("  ") and lines[i].strip(): txt += " " + lines[i].strip(); i += 1
            add_runs(doc.add_paragraph(style="List Bullet"), txt); continue
        if ln.strip():
            txt = ln.strip(); i += 1
            while i < len(lines) and lines[i].strip() and not lines[i].startswith(("#", "|", "- ", "```")): txt += " " + lines[i].strip(); i += 1
            p = doc.add_paragraph(); p.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY; add_runs(p, txt); continue
        i += 1

# --- Título de sección y estado ---
doc.add_heading("6. Prototipo funcional (Req. 6 · Integrante 1)", level=1)
box = doc.add_table(rows=1, cols=1); box.style = "Table Grid"; c = box.rows[0].cells[0]; shade(c, "FFF2CC"); c.text = ""
add_runs(c.paragraphs[0], "**Estado del borrador (eliminar este recuadro antes de entregar).** Los resultados son mediciones reales del prototipo (carpeta `evidencias/`). Lo marcado con **[ACTUALIZAR]** depende de los supuestos oficiales del Integrante 2 (pedidos por hora normal y pico, disponibilidad objetivo, RTO y RPO). Mientras tanto se usan valores provisionales: 50 pedidos/h normal, 1 500 pedidos/h en pico y 99.9 % de disponibilidad.", 10)
doc.add_paragraph()

text = open(os.path.join(DOCS, "texto-informe.md"), encoding="utf-8").read().split("\n")
secs = {}; cur = None
for ln in text:
    m = re.match(r"## (\d+)\.", ln)
    if m: cur = m.group(1); secs[cur] = []; continue
    if cur: secs[cur].append(ln)

def seccion(num, figs=True):
    render(secs[num])
    if figs:
        for f, cap in FIGS.get(num, []): add_figure(doc, f, cap)

doc.add_heading("6.1 Despliegue en Kubernetes: 3 servicios, Service e Ingress", level=2)
render(secs["1"])
render(secs["2"])
for k in ("1", "2"):
    for f, cap in FIGS.get(k, []): add_figure(doc, f, cap)

doc.add_heading("6.2 Escalado automático (HPA) y prueba de carga", level=2)
render(secs["3"]); render(secs["5"])
for f, cap in FIGS.get("5", []): add_figure(doc, f, cap)

doc.add_heading("6.3 Monitoreo: panel de métricas y alertas", level=2)
seccion("4")

doc.add_heading("6.4 Prueba de falla y recuperación (evidencias)", level=2)
render(secs["6"])
for f, cap in FIGS.get("6", []): add_figure(doc, f, cap)
doc.add_heading("Decisión de diseño: Redis como punto único de falla", level=3)
render(secs["7"])
doc.add_heading("Limitaciones", level=3)
render(secs["8"])

doc.add_heading("6.5 Repositorio e instrucciones de ejecución", level=2)
render(MD65.split("\n"))

doc.save(OUT)
print("OK", OUT, "figuras:", FIGN[0], "pendientes:", missing)
