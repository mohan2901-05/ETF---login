import assert from 'node:assert/strict';
import { createHash, randomInt, randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';

const be06 = process.argv.includes('--be06');
const web = be06 ? 'http://127.0.0.1:7367' : 'http://127.0.0.1:7365';
const api = be06 ? 'http://127.0.0.1:8087' : 'http://127.0.0.1:8085';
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
  const type = response.headers.get('content-type');
  if (type === 'application/pdf') {
    assert.match(response.headers.get('cache-control') ?? '', /no-store/);
    return Buffer.from(await response.arrayBuffer());
  }
  return type?.includes('json') ? response.json() : undefined;
}

for (const base of [api, web]) {
  assert.equal((await call('/api/health', 200, { base })).mode, 'local-synthetic');
}
await call('/', 200);
await call('/main.dart.js', 200);
await call('/api/borrower/profile', 401);

const auth = '/api/auth/password';
const post = (path, status, body, key) => call(path, status, { method: 'POST', body, key });
function fixtureAccount() {
  return { mobileNumber: `9000051${String(randomInt(1000)).padStart(3, '0')}`, password: `Qa!9-${randomUUID()}` };
}
function assertApr(quote, percent, proceedsDate) {
  const day = 86_400_000;
  const valueAt = rate => quote.schedule.reduce((sum, payment) =>
    sum + payment.amountPaise / (1 + rate / 100) ** ((Date.parse(payment.dueDate) - Date.parse(proceedsDate)) / day / 365), 0);
  assert.ok(valueAt(percent - 0.005) >= quote.netProceedsPaise);
  assert.ok(valueAt(percent + 0.005) <= quote.netProceedsPaise);
}
async function signIn({ mobileNumber, password }) {
  const login = await post(`${auth}/login/start`, 200, { mobileNumber, password });
  ({ accessToken } = await post(`${auth}/login/verify`, 200, {
    mobileNumber, challengeId: login.challengeId, otp: '123456',
  }));
}
async function register(account) {
  const { mobileNumber, password } = account;
  const registration = await post(`${auth}/registration/start`, 200, { mobileNumber });
  const { grantToken } = await post(`${auth}/registration/verify`, 200, {
    mobileNumber, challengeId: registration.challengeId, otp: '123456',
  });
  await post(`${auth}/registration/complete`, 204, { grantToken, password });
  await signIn(account);
}
const owner = fixtureAccount();
await register(owner);
assert.ok(accessToken);
await call('/api/auth/me', 200);

const profile = '/api/borrower/profile';
const eligibility = '/api/borrower/eligibility/assessments';
await call(profile, 404);
await post(profile, 201, {
  fullName: 'QA Acceptance Borrower', dateOfBirth: '1990-02-13', employment: 'SALARIED',
  monthlyIncome: be06 ? '60000' : '42000', externalEmi: '1000', pan: 'ZZZZZ0000Z', panConsent: true,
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
const amount = be06 ? 5_000_000 : 1_000_000;
const proceedsDate = new Intl.DateTimeFormat('sv-SE', {
  timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit',
}).format(new Date());
const quote = await post(`${offer}/quotes`, 200, { amountPaise: amount, months: 6 }, randomUUID());
const quotePath = `/api/borrower/loans/quotes/${quote.id}`;
const docsPath = `${quotePath}/documents`;
const submitPath = `${quotePath}/applications`;
let manifest;
function consentFrom({ version, kfsSha256, agreementSha256 }) {
  return { accepted: true, version, kfsSha256, agreementSha256 };
}
if (be06) {
  manifest = await post(docsPath, 200);
  assertApr(quote, manifest.aprPercent, proceedsDate);
  assert.equal(manifest.verificationComplete, false);
  await post(submitPath, 422, consentFrom(manifest), randomUUID());
}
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
assert.equal(directQuote.principalPaise, amount);
assert.equal(directQuote.months, 6);
assert.equal(directQuote.totalRepaymentPaise, be06 ? 5_600_000 : 1_120_000);
if (be06) {
  const verified = await post(docsPath, 200);
  assert.equal(verified.verificationComplete, true);
  assert.equal(verified.kfsSha256, manifest.kfsSha256);
  for (const kind of ['kfs', 'agreement']) {
    const pdf = await call(`${docsPath}/${kind}`, 200);
    assert.equal(pdf.subarray(0, 5).toString(), '%PDF-');
    assert.equal(createHash('sha256').update(pdf).digest('hex'), verified[`${kind}Sha256`]);
  }
  const consent = consentFrom(verified);
  await post(submitPath, 409, { ...consent, kfsSha256: '0'.repeat(64) }, randomUUID());
  const key = randomUUID();
  const [first, second] = await Promise.all([post(submitPath, 200, consent, key), post(submitPath, 200, consent, key)]);
  assert.deepEqual(first, second);
  assert.equal(first.status, 'submitted');
  await post(submitPath, 409, consent, randomUUID());
  const path = `/api/borrower/loans/applications/${first.reference}`;
  const ownerToken = accessToken;
  accessToken = undefined;
  await call(`${docsPath}/kfs`, 401);
  await register(fixtureAccount());
  await call(`${docsPath}/kfs`, 404);
  await call(path, 404);
  await post(submitPath, 404, consent, key);
  accessToken = ownerToken;
  await call('/api/auth/logout', 200, { method: 'POST' });
  accessToken = undefined;
  await signIn(owner);
  assert.deepEqual(await call(path, 200), first);
  assert.deepEqual(await call('/api/borrower/loans/applications/latest', 200), first);
  if (process.env.BE06_OWNER_JAVA && process.env.BE06_OWNER_CLASSPATH) {
    const expiry = await post(`${offer}/quotes`, 200, { amountPaise: amount, months: 6 }, `qa06-expiry-${randomUUID()}`);
    const expiryPath = `/api/borrower/loans/quotes/${expiry.id}`;
    const expiryDocs = await post(`${expiryPath}/documents`, 200);
    execFileSync(process.env.BE06_OWNER_JAVA, ['-cp', process.env.BE06_OWNER_CLASSPATH,
      'tools/ProvisionBe06.java', 'expire-fixture', expiry.id], { stdio: 'inherit', timeout: 15000 });
    await call(expiryPath, 410);
    await post(`${expiryPath}/applications`, 410, consentFrom(expiryDocs), randomUUID());
  }
  const stale = await post(`${offer}/quotes`, 200, { amountPaise: amount, months: 6 }, randomUUID());
  const stalePath = `/api/borrower/loans/quotes/${stale.id}`;
  const staleDocs = await post(`${stalePath}/documents`, 200);
  if (process.argv.includes('--wait-expiry')) {
    await delay(Math.max(0, Date.parse(stale.expiresAt) - Date.now()) + 1500);
    await post(`${stalePath}/applications`, 410, consentFrom(staleDocs), randomUUID());
  }
  await call(profile, 200, {
    method: 'PATCH', body: { employment: 'SALARIED', monthlyIncome: '61000', externalEmi: '1000' },
  });
  await post(`${stalePath}/applications`, 410, consentFrom(staleDocs), randomUUID());
  assert.deepEqual(await post(submitPath, 200, consent, key), first);
  await call(`${docsPath}/kfs`, 200);
}
await call('/api/auth/logout', 200, { method: 'POST' });
console.log(`${checks} HTTP checks passed for ${be06 ? 'BE-06 submission' : 'QA-05A verification'}.`);
