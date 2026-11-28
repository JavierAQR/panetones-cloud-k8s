# Proyecto: Prototipo cloud para empresa de panetones (campaña navideña)

Proyecto final universitario (Servicios Cloud, UTP). Especificación completa en INTEGRANTE_1_PROTOTIPO.md.

## Reglas
- Stack: Python + FastAPI, Docker, Kubernetes en minikube, Prometheus + Grafana (kube-prometheus-stack), k6.
- Servicios simples a propósito: el valor está en la infraestructura, no en la lógica.
- Todos los Deployments con resources.requests/limits, readinessProbe y livenessProbe sobre /health.
- El endpoint POST /pedidos de api-pedidos debe consumir algo de CPU controlada para poder probar el HPA.
- Todo debe ser reproducible desde cero con los pasos del README.
- Namespace de la app: panetones. Namespace de monitoreo: monitoring.
- Supuestos PROVISIONALES: pico 1,500 pedidos/hora, normal 50 pedidos/hora, disponibilidad 99.9%. Se reemplazan cuando el Integrante 2 envíe los oficiales.
- Antes de dar algo por terminado, verifícalo ejecutando los comandos y mostrando la salida.
- Explica brevemente cada decisión técnica, porque debo sustentarla oralmente.
- No borres ni sobrescribas la carpeta /evidencias.