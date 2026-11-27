import http from 'k6/http';
import { check, sleep } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const BASE = __ENV.VIGIL_BASE_URL || 'http://127.0.0.1:8000';
const EMAIL = __ENV.VIGIL_EMAIL || 'demo@vigilapp.io';
const PASSWORD = __ENV.VIGIL_PASSWORD || 'VigilDemo!2026';

const errors = new Rate('api_errors');
const p95 = new Trend('api_latency_p95', true);

const SMOKE = __ENV.VIGIL_SMOKE === '1';
const STAGES = SMOKE
  ? [
      { duration: '20s', target: Number(__ENV.VIGIL_VUS || 50) },
      { duration: '40s', target: Number(__ENV.VIGIL_VUS || 50) },
      { duration: '10s', target: 0 },
    ]
  : [
      { duration: '2m', target: 50 },
      { duration: '5m', target: 200 },
      { duration: '10m', target: 500 },
      { duration: '2m', target: 0 },
    ];

export const options = {
  scenarios: {
    steady: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: STAGES,
      gracefulRampDown: '30s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    api_errors: ['rate<0.01'],
    http_req_duration: [SMOKE ? 'p(95)<1500' : 'p(95)<500'],
    checks: ['rate>0.99'],
  },
};

export function setup() {
  const res = http.post(`${BASE}/api/auth/login`, JSON.stringify({ email: EMAIL, password: PASSWORD }), {
    headers: { 'Content-Type': 'application/json' },
  });
  if (res.status !== 200) throw new Error(`login failed: ${res.status} ${res.body}`);
  return { token: res.json('token') };
}

export default function (data) {
  const headers = { Authorization: `Bearer ${data.token}` };

  const messages = http.get(`${BASE}/api/messages?limit=50`, { headers });
  p95.add(messages.timings.duration);
  const ok = check(messages, { 'messages 200': (r) => r.status === 200 });
  errors.add(!ok);

  const stats = http.get(`${BASE}/api/dashboard/stats`, { headers });
  errors.add(!check(stats, { 'stats 200': (r) => r.status === 200 }));

  const alerts = http.get(`${BASE}/api/alerts`, { headers });
  errors.add(!check(alerts, { 'alerts 200': (r) => r.status === 200 }));

  if (__ENV.VIGIL_NOSLEEP !== '1') {
    sleep(Math.random() * 2 + 1);
  }
}
