'use strict';
/**
 * v3.57.8 offline sync (src/idempotency.js): a write the app replays from its offline queue with an Idempotency-Key
 * runs once; a repeat gets the stored answer (Idempotent-Replayed: true); a key used for another change is refused;
 * requests without the header are unchanged; expired rows are swept.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');

let t;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const key = (n) => `offline-test-key-${n}-${Date.now().toString(36)}`;

test('a replayed write runs once and answers the same', async () => {
  const r = await t.register('Offline Rider', 'offline.rider1@coroute.test');
  const k = key(1);
  const a = await t.api('POST', '/convoys', { name: 'Queued ride' }, r.token, { 'Idempotency-Key': k });
  assert.equal(a.status, 201, JSON.stringify(a.json));
  const b = await t.api('POST', '/convoys', { name: 'Queued ride' }, r.token, { 'Idempotency-Key': k });
  assert.equal(b.status, 201);
  assert.equal(b.json.groupId, a.json.groupId, 'the same ride, not a second one');
  assert.equal(b.headers.get ? b.headers.get('idempotent-replayed') : b.headers['idempotent-replayed'], 'true');
  // Another change with the same key is refused.
  const c = await t.api('PATCH', '/me', { name: 'Other Name' }, r.token, { 'Idempotency-Key': k });
  assert.equal(c.status, 422);
  assert.equal(c.json.code, 'IDEMPOTENCY_KEY_REUSED');
  await t.api('POST', `/convoys/${a.json.groupId}/status`, { status: 'ENDED' }, r.token);
});

test('keys are per rider; bad keys refused; no header = unchanged; refusals are replayed too', async () => {
  const a = await t.register('Offline Two', 'offline.rider2@coroute.test');
  const b = await t.register('Offline Three', 'offline.rider3@coroute.test');
  const k = key(2);
  const x = await t.api('PATCH', '/me', { name: 'Offline Two A' }, a.token, { 'Idempotency-Key': k });
  assert.equal(x.status, 200, JSON.stringify(x.json));
  const y = await t.api('PATCH', '/me', { name: 'Offline Three B' }, b.token, { 'Idempotency-Key': k });
  assert.equal(y.status, 200, 'the same key from another rider is a different change');
  // A replay answer never carries personal fields (they are encrypted at rest in users; no plain copy is kept).
  const again = await t.api('PATCH', '/me', { name: 'Offline Two A' }, a.token, { 'Idempotency-Key': k });
  assert.equal(again.status, 200);
  assert.equal(again.json.email, undefined, 'e-mail stripped from the stored answer');
  const rows = await t.soda.query('idempotency_keys', {}, { limit: 50 });
  assert.ok(!JSON.stringify(rows.map((r) => r.value)).includes('offline.rider2@coroute.test'), 'no e-mail stored');
  const bad = await t.api('PATCH', '/me', { name: 'x y' }, a.token, { 'Idempotency-Key': 'short' });
  assert.equal(bad.status, 422);
  assert.equal(bad.json.code, 'BAD_IDEMPOTENCY_KEY');
  const plain1 = await t.api('POST', '/convoys', { name: 'Plain' }, a.token);
  assert.equal(plain1.status, 201);
  await t.api('POST', `/convoys/${plain1.json.groupId}/status`, { status: 'ENDED' }, a.token);
  // A 4xx answer is stored too: the replay gets the same refusal, it does not run again.
  const k2 = key(3);
  const r1 = await t.api('POST', '/trips/TRP-ZZZZZZZZ/rsvp', { rsvp: 'going' }, a.token, { 'Idempotency-Key': k2 });
  assert.equal(r1.status, 404);
  const r2 = await t.api('POST', '/trips/TRP-ZZZZZZZZ/rsvp', { rsvp: 'going' }, a.token, { 'Idempotency-Key': k2 });
  assert.equal(r2.status, 404);
  assert.equal(r2.headers.get ? r2.headers.get('idempotent-replayed') : r2.headers['idempotent-replayed'], 'true');
  // No token: the route's own auth answers.
  const anon = await t.api('PATCH', '/me', { name: 'Nobody' }, null, { 'Idempotency-Key': key(4) });
  assert.equal(anon.status, 401);
});

test('sweep removes expired rows', async () => {
  const { idempotency, COLLECTION, TTL_MS } = require('../src/idempotency');
  const soda = t.gw.soda;
  let now = Date.now();
  const mw = idempotency({ soda, clock: () => now });
  await soda.ensureCollection(COLLECTION);
  await soda.insert(COLLECTION, { hash: 'old-row-hash-for-test', method: 'POST', path: '/api/x', status: 200, body: {}, at: now - TTL_MS - 1000 });
  now += 1;
  const n = await mw.sweep(now);
  assert.ok(n >= 1, `removed ${n}`);
  assert.equal(await soda.findOne(COLLECTION, { hash: 'old-row-hash-for-test' }), null);
});
