import assert from 'node:assert/strict';
import { randomInt, randomUUID } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';

const web = 'http://127.0.0.1:7365';
const api = 'http://127.0.0.1:8085';
const mobileNumber = `9000051${String(randomInt(1000)).padStart(3, '0')}`;
const password = `Qa!9-${randomUUID()}`;
let accessToken;
let checks = 0;

async function call(path, status, { base = web, method = 'GET', body, key } = {}) {
  const response = await fetch(base + path, {
    method,
    redirect: 'error',
    signal: AbortSignal.timeout(10000),
    headers: {
      ...(accessToken && { Authorization: `Bearer ${accessToken}` }),
      ...(key && { 'Idempotency-Key': key }),
      ...(body && { 'Content-Type': 'application/json' }),
    },
    body: body && JSON.stringify(body),
  });
  assert.ok([status].flat().includes(response.status), `${method} ${path} returned ${response.status}`);
  checks++;
  return response.headers.get('content-type')?.includes('json') ? response.json() : undefined;
}

for (const base of [api, web]) {
  assert.equal((await call('/api/health', 200, { base })).mode, 'local-synthetic');
}
await call('/', 200);
await call('/main.dart.js', 200);
await call('/api/borrower/profile', 401);

const auth = '/api/auth/password';
const post = (path, status, body, key) => call(path, status, { method: 'POST', body, key });
const registration = await post(`${auth}/registration/start`, 200, { mobileNumber });
const { grantToken } = await post(`${auth}/registration/verify`, 200, {
  mobileNumber, challengeId: registration.challengeId, otp: '123456',
});
await post(`${auth}/registration/complete`, 204, { grantToken, password });
const login = await post(`${auth}/login/start`, 200, { mobileNumber, password });
({ accessToken } = await post(`${auth}/login/verify`, 200, {
  mobileNumber, challengeId: login.challengeId, otp: '123456',
}));
assert.ok(accessToken);
await call('/api/auth/me', 200);

const profile = '/api/borrower/profile';
const eligibility = '/api/borrower/eligibility/assessments';
await call(profile, 404);
await post(profile, 201, {
  fullName: 'QA Acceptance Borrower', dateOfBirth: '1990-02-13', employment: 'SALARIED',
  monthlyIncome: '42000', externalEmi: '1000', pan: 'ZZZZZ0000Z', panConsent: true,
});
assert.equal((await call(profile, 200)).fullName, 'QA Acceptance Borrower');
let result = await post(eligibility, [200, 202], { kind: 'initial', consentVersion: 1 }, randomUUID());
for (let i = 0; i < 15 && result.state === 'pending'; i++) {
  await delay(300);
  result = await call(`${eligibility}/${result.id}`, [200, 202]);
}
assert.equal(result.state, 'completed');
const current = await call(`${eligibility}/current`, 200);
assert.equal(current.id, result.id);
const offer = `/api/borrower/loans/offers/${current.offer.applicationReference}`;
const options = await call(`${offer}/options`, 200);
assert.ok(options.options.length > 0);
const quote = await post(`${offer}/quotes`, 200, { amountPaise: 1000000, months: 6 }, randomUUID());
const verification = `${offer}/verification`;
const before = await call(verification, 200);
assert.equal(before.pan.status, 'completed');
assert.equal(before.aadhaar.status, 'pending');
assert.equal((await post(`${verification}/aadhaar/attempts`, 200, { consentVersion: 1 }, randomUUID())).status, 'completed');
assert.equal((await post(`${verification}/bank/attempts`, 200,
  { consentVersion: 1, fixture: 'demo-bank-v1' }, randomUUID())).status, 'completed');
await call(`${verification}/address`, 204, { method: 'PUT', body: {
  street: 'Demo Street', city: 'Pune', state: 'Maharashtra', pin: '411001', housing: 'rented', employer: 'Demo Employer',
} });
const face = await post(`${verification}/face/attempts`, 200, { consentVersion: 1 }, randomUUID());
assert.equal(face.status, 'pending');
assert.equal((await post(`${verification}/face/attempts/${face.id}/complete`, 200)).status, 'completed');
const checklist = await call(verification, 200);
assert.equal(Object.values(checklist).filter(step => step.status === 'completed').length, 5);
assert.equal(checklist.address.evidence, 'self-declared');
assert.equal(checklist.bank.maskedReference, '•••• 0123');

const directQuote = await call(`/api/borrower/loans/quotes/${quote.id}`, 200, { base: api });
assert.equal(directQuote.id, quote.id);
assert.equal(directQuote.principalPaise, 1000000);
assert.equal(directQuote.months, 6);
assert.equal(directQuote.totalRepaymentPaise, 1120000);
await call('/api/auth/logout', 200, { method: 'POST' });
console.log(`${checks} HTTP checks passed for health, assets, registration, dashboard, all checklist statuses and a persisted quotation.`);
