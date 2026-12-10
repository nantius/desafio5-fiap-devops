// Tráfego sintético contínuo para alimentar SLIs, dashboards e o APM.
// Mesmo script no cluster (Deployment loadgen) e no ambiente local (docker compose).
//
//   RATE      requisições por segundo (padrão 5)
//   DURATION  duração total (padrão 365d = contínuo)
import http from 'k6/http';
import { check } from 'k6';

const NGO = __ENV.NGO_URL || 'http://ngo-service.ngo-service.svc.cluster.local';
const DONATION = __ENV.DONATION_URL || 'http://donation-service.donation-service.svc.cluster.local';
const VOLUNTEER = __ENV.VOLUNTEER_URL || 'http://volunteer-service.volunteer-service.svc.cluster.local';
const JSON_HEADERS = { headers: { 'Content-Type': 'application/json' }, timeout: '5s' };

export const options = {
  scenarios: {
    trafego: {
      executor: 'constant-arrival-rate',
      rate: Number(__ENV.RATE || 5),
      timeUnit: '1s',
      duration: __ENV.DURATION || '365d',
      preAllocatedVUs: 10,
      maxVUs: 50,
    },
  },
  summaryTrendStats: ['avg', 'p(95)', 'p(99)'],
};

const DONORS = ['Ana', 'Bruno', 'Carla', 'Diego', 'Elisa', 'Fábio', 'Gabi', 'Heitor'];
const pick = (list) => list[Math.floor(Math.random() * list.length)];

export default function () {
  const r = Math.random();
  if (r < 0.60) {
    // Caminho crítico: nova doação válida.
    const res = http.post(`${DONATION}/donations`, JSON.stringify({
      ngo_id: 1 + Math.floor(Math.random() * 2),
      amount: Math.round((5 + Math.random() * 495) * 100) / 100,
      donor_name: pick(DONORS),
    }), Object.assign({ tags: { name: 'POST /donations' } }, JSON_HEADERS));
    check(res, { 'doação criada (201)': (x) => x.status === 201 });
  } else if (r < 0.65) {
    // Payload inválido: deve retornar 400 e não consumir error budget.
    const res = http.post(`${DONATION}/donations`, JSON.stringify({ ngo_id: 1, amount: -1, donor_name: 'x' }),
      Object.assign({ tags: { name: 'POST /donations (inválida)' } }, JSON_HEADERS));
    check(res, { 'doação inválida rejeitada (400)': (x) => x.status === 400 });
  } else if (r < 0.80) {
    const res = http.get(`${DONATION}/donations`, { tags: { name: 'GET /donations' }, timeout: '5s' });
    check(res, { 'lista de doações (200)': (x) => x.status === 200 });
  } else if (r < 0.90) {
    const res = http.get(`${NGO}/ngos`, { tags: { name: 'GET /ngos' }, timeout: '5s' });
    check(res, { 'lista de ONGs (200)': (x) => x.status === 200 });
  } else if (r < 0.95) {
    const res = http.post(`${VOLUNTEER}/volunteers`, JSON.stringify({
      name: pick(DONORS), email: `vol-${Date.now()}@exemplo.org`, ngo_id: 1,
    }), Object.assign({ tags: { name: 'POST /volunteers' } }, JSON_HEADERS));
    check(res, { 'voluntário criado (201)': (x) => x.status === 201 });
  } else {
    const res = http.get(`${VOLUNTEER}/volunteers/1`, { tags: { name: 'GET /volunteers/:id' }, timeout: '5s' });
    check(res, { 'voluntários da ONG (200)': (x) => x.status === 200 });
  }
}
