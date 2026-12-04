import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { captureBorrowerScreens } from './be08-chrome.mjs';

export async function verifyPayments({
  call, post, operator, activePath, account, quote, offer, amount, consentFrom,
  foreignToken, useToken, currentToken, freshLogin,
}) {
  const payments = activePath + '/payments';
  const servicing = '/api/borrower/loans/servicing';
  const notices = '/api/borrower/notifications';
  const deletion = '/api/borrower/account/deletion-requests';
  const start = (installmentNumber, scenario, status = 200, key = randomUUID()) =>
    post(payments, status, { installmentNumber, scenario }, key);
  const submitDeletion = (status, key = randomUUID()) => post(deletion, status, { confirmation: 'DELETE' }, key);
  const put = (path, status) => call(path, status, { method: 'PUT' });
  const resolve = (payment, outcome) => operator('resolve', account.id, payment.id, outcome);
  const newSubmission = async () => {
    const quoted = await post(offer + '/quotes', 200, { amountPaise: amount, months: 6 }, randomUUID());
    const path = '/api/borrower/loans/quotes/' + quoted.id;
    const docs = await post(path + '/documents', 200);
    return (status) => post(path + '/applications', status, consentFrom(docs), randomUUID());
  };
  const verifyBalance = async (paidCount) => {
    const loan = await call(activePath, 200);
    const overview = await call(servicing, 200);
    const remaining = quote.schedule.slice(paidCount);
    assert.deepEqual(loan.schedule.map(row => row.paid), quote.schedule.map(row => row.number <= paidCount));
    assert.equal(loan.remainingRepaymentPaise, remaining.reduce((sum, row) => sum + row.amountPaise, 0));
    assert.equal(loan.outstandingPrincipalPaise, remaining.reduce((sum, row) => sum + row.principalPaise, 0));
    assert.equal(overview.outstandingPrincipalPaise, loan.outstandingPrincipalPaise);
    assert.equal(loan.closed, remaining.length === 0);
    return overview;
  };

  await post(deletion, 400, { confirmation: 'delete' }, randomUUID());
  await submitDeletion(409);
  await start(2, 'succeeded', 409);
  await post(payments, 400, { installmentNumber: 1, scenario: 'succeeded', amountPaise: 1 }, randomUUID());
  const key = randomUUID();
  const failed = await start(1, 'failed', 200, key);
  assert.equal(failed.status, 'failed');
  assert.deepEqual(await start(1, 'failed', 200, key), failed);
  await start(1, 'succeeded', 409, key);
  await verifyBalance(0);
  if (process.argv.includes('--chrome')) {
    await captureBorrowerScreens('http://127.0.0.1:7369', currentToken());
  }

  const pending = await start(1, 'pending');
  assert.equal(pending.status, 'pending');
  await start(1, 'succeeded', 409);
  await freshLogin();
  assert.equal((await call(activePath, 200)).pendingPaymentId, pending.id);
  const ownerToken = currentToken();
  const entries = await call(notices, 200);
  assert.ok(entries.some(entry => entry.kind === 'eligibility_ready'));
  const entry = entries.find(item => item.kind === 'payment_pending');
  assert.equal(entry.readAt ?? null, null);
  useToken(foreignToken);
  assert.deepEqual(await call(notices, 200), []);
  await put(notices + '/' + entry.id + '/read', 404);
  await call(payments + '/' + pending.id, 404);
  await start(1, 'succeeded', 404);
  useToken(ownerToken);
  const read = await put(notices + '/' + entry.id + '/read', 200);
  assert.deepEqual(await put(notices + '/' + entry.id + '/read', 200), read);
  const saved = (await call(notices, 200)).find(item => item.id === entry.id);
  assert.equal(saved.readAt, read.readAt);

  await resolve(pending, 'failed');
  await resolve(pending, 'failed');
  await assert.rejects(resolve(pending, 'succeeded'), /cannot be resolved/);
  assert.equal((await call(payments + '/' + pending.id, 200)).status, 'failed');
  await verifyBalance(0);
  const recover = await start(1, 'pending');
  await Promise.all([resolve(recover, 'succeeded'), resolve(recover, 'succeeded')]);
  assert.equal((await call(payments + '/' + recover.id, 200)).status, 'succeeded');
  await verifyBalance(1);

  const competing = await Promise.all([start(2, 'succeeded', [200, 409]), start(2, 'succeeded', [200, 409])]);
  assert.equal(competing.filter(result => result?.status === 'succeeded').length, 1);
  await verifyBalance(2);
  for (const row of quote.schedule.slice(2, -1)) await start(row.number, 'succeeded');
  await verifyBalance(quote.schedule.length - 1);

  const submit = await newSubmission();
  const last = quote.schedule.at(-1);
  const finalKey = randomUUID();
  const [final, next] = await Promise.all([start(last.number, 'succeeded', 200, finalKey), submit([200, 409])]);
  assert.equal(final.closedLoan, true);
  for (const field of ['amountPaise', 'principalPaise', 'interestPaise']) assert.equal(final[field], last[field]);
  assert.deepEqual(await start(last.number, 'succeeded', 200, finalKey), final);
  if (next.reference) await operator('cancel', account.id, next.reference, 'operator_cancelled');
  const overview = await verifyBalance(quote.schedule.length);
  assert.equal(overview.hasExposure, false);
  assert.equal(overview.reservedPaise, 0);
  assert.ok(overview.history.some(activity => activity.status === 'closed'));

  const submitRacing = await newSubmission();
  const requestKey = randomUUID();
  const [request, application] = await Promise.all([submitDeletion([200, 409], requestKey), submitRacing([200, 409])]);
  assert.notEqual(Boolean(request.id), Boolean(application.reference));
  if (application.reference) {
    await submitDeletion(409);
    await operator('cancel', account.id, application.reference, 'operator_cancelled');
  }
  const open = request.id ? request : await submitDeletion(200, requestKey);
  assert.equal((await submitDeletion(200, requestKey)).id, open.id);
  await (await newSubmission())(409);
  useToken(foreignToken);
  await put(deletion + '/' + open.id + '/cancel', 404);
  useToken(ownerToken);
  await freshLogin();
  assert.equal((await call(deletion, 200))[0].id, open.id);
  const canceled = await put(deletion + '/' + open.id + '/cancel', 200);
  assert.ok(canceled.cancelledAt);
  assert.deepEqual(await put(deletion + '/' + open.id + '/cancel', 200), canceled);
  assert.deepEqual(await call(deletion, 200), []);
  const afterCancellation = await (await newSubmission())(200);
  await operator('cancel', account.id, afterCancellation.reference, 'operator_cancelled');
  assert.equal((await call(notices, 200)).filter(item => item.kind === 'loan_closed').length, 1);
}
