'use strict';
// v3.64 daily issue collection: batched push log (no raw ids/PII) and the ride_end diagnostic log reason.
process.env.NODE_ENV = 'test';
const { test } = require('node:test');
const assert = require('node:assert');
const zlib = require('zlib');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { PushLog, userKeyOf, COLLECTION } = require('../src/push_log');
const { PushService } = require('../src/push');
const { DiagLogs } = require('../src/diag_logs');

const TOKEN = 'f'.repeat(40) + ':APA91b' + 'x'.repeat(100);

test('push log: rows are buffered and written in ONE batch; no raw userId, token, title or body', async () => {
  const soda = new MemorySoda();
  let inserts = 0;
  const realMany = soda.insertMany.bind(soda);
  soda.insertMany = async (c, docs) => { if (c === COLLECTION) inserts++; return realMany(c, docs); };
  const log = new PushLog({ soda, flushMs: 0, env: { BLIND_INDEX_KEY: 'k1' } });
  for (let i = 0; i < 25; i++) log.record('usr_kiran_1234', { type: 'TRIP_STARTED', category: 'rides', data: { eventId: `ev${i}`, groupId: 'GRP-ABC', phone: '+919876543210' }, result: 'sent', tokens: 1 });
  assert.strictEqual((await soda.query(COLLECTION, {}, { limit: 100 })).length, 0, 'nothing written before the flush');
  await log.flush();
  const rows = (await soda.query(COLLECTION, {}, { limit: 100 })).map((r) => r.value);
  assert.strictEqual(rows.length, 25);
  assert.strictEqual(inserts, 1, 'one insertMany for the whole batch');
  const text = JSON.stringify(rows);
  assert.ok(!text.includes('usr_kiran_1234') && !text.includes('9876543210') && !text.includes('kiran'), 'no raw id / phone');
  assert.strictEqual(rows[0].userKey, userKeyOf('usr_kiran_1234', { BLIND_INDEX_KEY: 'k1' }));
  assert.strictEqual(rows[0].groupId, 'GRP-ABC');
  assert.ok(rows[0].expiresAt > rows[0].at);
});

test('push log: a failed flush retries once then drops; logging never throws', async () => {
  const soda = new MemorySoda();
  let fail = 2;
  const realMany = soda.insertMany.bind(soda);
  soda.insertMany = async (c, docs) => { if (c === COLLECTION && fail-- > 0) throw new Error('SODA 429'); return realMany(c, docs); };
  const log = new PushLog({ soda, flushMs: 0, logger: { warn() {} } });
  log.record('u1', { type: 'X', result: 'sent' });
  await log.flush(); // fails, kept for one retry
  await log.flush(); // fails again: dropped
  await log.flush();
  assert.strictEqual(log.stats.dropped, 1);
  assert.strictEqual((await soda.query(COLLECTION, {}, { limit: 10 })).length, 0);
  log.record('u1', { type: 'X', result: 'not-a-result' }); // ignored
  assert.doesNotThrow(() => log.record(null, null));
});

test('push service: every decision is logged (sent, dedup, no token, token removed)', async () => {
  const soda = new MemorySoda();
  const push = new PushService({ soda, transport: async () => ({ status: 200 }), logger: { info() {}, warn() {} } });
  push.pushLog = new PushLog({ soda, flushMs: 0, sessionActiveOf: async () => true });
  await push.registerToken('usr_a', { token: TOKEN, platform: 'android' });
  await push.notifyUsers(['usr_a', 'usr_b'], { type: 'TRIP_STARTED', title: 'T', body: 'B', data: { eventId: 'e1', groupId: 'GRP-1' } });
  await push.notifyUsers(['usr_a'], { type: 'TRIP_STARTED', title: 'T', body: 'B', data: { eventId: 'e1' } }); // duplicate
  await push.unregisterToken('usr_a', TOKEN);
  await new Promise((r) => setImmediate(r));
  await push.pushLog.flush();
  const rows = (await soda.query(COLLECTION, {}, { limit: 100 })).map((r) => r.value);
  const res = rows.map((r) => r.result).sort();
  assert.deepStrictEqual(res, ['dedup_skipped', 'no_token', 'sent', 'token_removed']);
  const sent = rows.find((r) => r.result === 'sent');
  assert.strictEqual(sent.type, 'TRIP_STARTED');
  assert.strictEqual(sent.eventId, 'e1');
  assert.strictEqual(sent.sessionActive, true);
  assert.ok(!JSON.stringify(rows).includes(TOKEN.slice(0, 30)));
});

test('push log purge removes expired rows only', async () => {
  const soda = new MemorySoda();
  let now = 1_000_000;
  const log = new PushLog({ soda, flushMs: 0, clock: () => now });
  log.record('u', { type: 'X', result: 'sent' });
  await log.flush();
  now += 15 * 86400000;
  log.record('u', { type: 'Y', result: 'sent' });
  await log.flush();
  assert.strictEqual(await log.purge(), 1);
  assert.strictEqual((await soda.query(COLLECTION, {}, { limit: 10 })).length, 1);
});

function gz(lines) { return zlib.gzipSync(Buffer.from(lines.map((l) => JSON.stringify(l)).join('\n'))); }

test('diag logs: ride_end needs rideId, is one per ride (idempotent), and does not use the manual daily allowance', async () => {
  const soda = new MemorySoda();
  const d = new DiagLogs({ repo: { soda }, logger: { info() {}, warn() {} } });
  const user = { userId: 'usr_r1', username: 'r1' };
  const body = gz([{ t: Date.now(), l: 'I', c: 'ride', e: 'ride_summary', f: { fixes: 100, speedNull: 3 } }]);
  await assert.rejects(d.upload(user, body, { reason: 'ride_end' }), (e) => e.code === 'BAD_RIDE_ID');
  const a = await d.upload(user, body, { reason: 'ride_end', rideId: 'GRP-AAA' });
  const b = await d.upload(user, body, { reason: 'ride_end', rideId: 'GRP-AAA' });
  assert.strictEqual(b.duplicate, true);
  assert.strictEqual(b.id, a.id);
  // manual uploads still have their own 5 a day
  for (let i = 0; i < 5; i++) await d.upload(user, body, { reason: 'manual' });
  await assert.rejects(d.upload(user, body, { reason: 'manual' }), (e) => e.code === 'RATE_LIMITED');
  // ride_end allowance: 6 a day
  for (let i = 0; i < 5; i++) await d.upload(user, body, { reason: 'ride_end', rideId: `GRP-B${i}` });
  await assert.rejects(d.upload(user, body, { reason: 'ride_end', rideId: 'GRP-C' }), (e) => e.code === 'RATE_LIMITED');
});
