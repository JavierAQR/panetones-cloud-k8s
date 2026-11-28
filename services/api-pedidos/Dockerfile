FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /srv
# Dependencias antes que el código: si solo cambia el código se reutiliza esta capa.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app ./app
# UID numérico: Kubernetes lo necesita para validar runAsNonRoot.
USER 10001
EXPOSE 8000
# Forma exec: uvicorn es PID 1, recibe SIGTERM y cierra limpio.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
