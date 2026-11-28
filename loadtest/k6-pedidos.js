// Prueba de carga de POST /pedidos por el Ingress (requiere `minikube tunnel` abierto).
//   k6 run loadtest/k6-pedidos.js
//   k6 run -e VUS=6 -e URL=http://localhost:8080 loadtest/k6-pedidos.js
import http from 'k6/http';
import { check, sleep } from 'k6';

const VUS = Number(__ENV.VUS || 10);
const URL = __ENV.URL || 'http://localhost';
const SUBIDA = __ENV.SUBIDA || '1m';
const MESETA = __ENV.MESETA || '4m';
const BAJADA = __ENV.BAJADA || '1m';

const PRODUCTOS = ['clasico', 'chocolate', 'integral', 'premium'];

export const options = {
  scenarios: {
    pedidos: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: SUBIDA, target: VUS },
        { duration: MESETA, target: VUS },
        { duration: BAJADA, target: 0 },
      ],
      gracefulRampDown: '10s',
    },
  },
  thresholds: {
    http_req_duration: ['p(95)<500'],
    http_req_failed: ['rate<0.01'],
    checks: ['rate>0.99'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  console.log(`INICIO ${new Date().toISOString()} VUS=${VUS} URL=${URL}`);
}

export default function () {
  const cuerpo = JSON.stringify({
    cliente: 'Prueba k6',
    direccion: 'Carga',
    items: [{ producto_id: PRODUCTOS[__ITER % PRODUCTOS.length], cantidad: 1 + (__ITER % 3) }],
  });
  const r = http.post(`${URL}/pedidos`, cuerpo, { headers: { 'Content-Type': 'application/json' } });
  check(r, {
    'status 201': (x) => x.status === 201,
    'devuelve id': (x) => x.status === 201 && String(x.json('id')).startsWith('PAN-'),
  });
  // Pausa fija: cada usuario virtual hace ~1 pedido/s y la carga es predecible
  // (sin pausa, N usuarios enviarían tantos pedidos como permita el equipo).
  sleep(1);
}

export function teardown() {
  console.log(`FIN ${new Date().toISOString()}`);
}
