'use strict';
// v3.57.3 server reliability (field report 2026-11-21: ORDS 429 storms during a 5-rider ride, Caddy "no upstreams",
// repeated pushes, pushes after the ride ended and after sign-out).
process.env.NODE_ENV = 'test';
const { test } = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const { SodaClient } = require('../src/oracle/soda');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { PushService } = require('../src/push');
const { Repo } = require('../src/oracle/repo');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const res = (status, body = { items: [] }, headers = {}) => ({
  ok: status >= 200 && status < 300, status,
  headers: { get: (k) => headers[String(k).toLowerCase()] ?? null },
  text: async () => JSON.stringify(body),
});
const client = (fetchImpl, extra = {}) => new SodaClient({ baseUrl: 'https://adb.example/x', user: 'u', password: 'p', fetchImpl, sleep: () => Promise.resolve(), ...extra });

// ------------------------------------------------------------------ SodaClient
test('429 is retried for every method (insert too), honouring Retry-After; the budget is cut; counted by collection', async () => {
  const waits = [];
  let n = 0;
  const f = async (url, init) => {
    n++;
    if (n <= 2) return res(429, { title: 'Too Many Requests' }, { 'retry-after': '1' });
    return init.method === 'POST' && !/action=/.test(url) ? res(201, { items: [{ id: 'K1' }] }) : res(200);
  };
  const soda = client(f, { maxInFlight: 8, sleep: (ms) => { waits.push(ms); return Promise.resolve(); } });
  const key = await soda.insert('alerts', { a: 1 });
  assert.equal(key, 'K1');
  assert.equal(n, 3);
  assert.deepEqual(waits, [1000, 1000], 'Retry-After seconds honoured');
  assert.equal(soda.stats.rateLimited, 2);
  assert.equal(soda.budgetStatus().rate429ByCollection.alerts, 2);
  assert.ok(soda.limit < 8, 'adaptive budget cut after 429');
});

test('429 retries end (rateFailed) and the per-minute summary is one log line', async () => {
  const lines = [];
  const soda = client(async () => res(429), { rateRetries: 2, logger: { warn: (l) => lines.push(l) } });
  await assert.rejects(soda.query('convoys', { a: 1 }), (e) => e.status === 429);
  assert.equal(soda.stats.rateFailed, 1);
  soda._summary();
  assert.equal(lines.length, 1);
  assert.match(lines[0], /rate limit \(429\) in the last minute: 3 \(convoys=3\)/);
  clearTimeout(soda._summaryTimer);
});

test('5xx on an insert is NOT retried (ambiguous write), on a read it is', async () => {
  let n = 0;
  const soda = client(async () => { n++; return res(503); });
  await assert.rejects(soda.insert('trips', { a: 1 }), (e) => e.status === 503);
  assert.equal(n, 1);
  n = 0;
  await assert.rejects(soda.query('trips', { a: 2 }), (e) => e.status === 503);
  assert.equal(n, 3);
});

test('identical reads in flight share one call; each caller gets its own copy', async () => {
  let calls = 0;
  const soda = client(async () => { calls++; await sleep(20); return res(200, { items: [{ id: 'k', value: { x: 1 } }] }); });
  const all = await Promise.all(Array.from({ length: 5 }, () => soda.query('convoys', { groupId: 'G' })));
  assert.equal(calls, 1);
  assert.equal(soda.stats.sharedReads, 4);
  all[0][0].value.x = 99;
  assert.equal(all[1][0].value.x, 1, 'copies, not one shared object');
});

test('lanes: safety bypasses, background uses at most half the budget, high is served before normal', async () => {
  const state = { active: 0, bg: 0, maxBg: 0, order: [] };
  const f = async (url) => {
    const coll = url.split('/x/')[1].split('?')[0];
    state.active++; if (coll === 'trip_events') { state.bg++; state.maxBg = Math.max(state.maxBg, state.bg); }
    state.order.push(coll);
    await sleep(15);
    state.active--; if (coll === 'trip_events') state.bg--;
    return res(200);
  };
  const soda = client(f, { maxInFlight: 4 });
  const jobs = [];
  for (let i = 0; i < 6; i++) jobs.push(soda.query('trip_events', { i }));
  for (let i = 0; i < 3; i++) jobs.push(soda.query('chats', { i }));
  jobs.push(soda.query('auth_sessions', { i: 1 }));
  await sleep(2);
  const t0 = Date.now();
  await soda.query('alerts', { sos: 1 });
  assert.ok(Date.now() - t0 < 40, 'safety collection never waits');
  await Promise.all(jobs);
  assert.ok(state.maxBg <= 2, `background in flight ${state.maxBg} <= half of 4`);
  const firstWave = state.order.slice(0, 5);
  assert.ok(state.order.indexOf('auth_sessions') < state.order.lastIndexOf('chats'), 'high lane ahead of normal waiters');
  assert.ok(firstWave.includes('chats'), 'normal calls are not starved by background');
});

// ------------------------------------------------------------------ timeline write coalescing
test('repo.upsertEvent: versions of one event are serialised and coalesced; updates are one replace', async () => {
  const soda = new MemorySoda();
  const counts = { findOne: 0, replace: 0, insert: 0 };
  for (const m of Object.keys(counts)) { const o = soda[m].bind(soda); soda[m] = async (...a) => { counts[m]++; await sleep(5); return o(...a); }; }
  const repo = new Repo(soda);
  const ev = (v) => ({ eventId: 'EV1', groupId: 'G', type: 'STOPPED', v });
  const ps = [repo.upsertEvent(ev(1)), repo.upsertEvent(ev(2)), repo.upsertEvent(ev(3)), repo.upsertEvent(ev(4))];
  await Promise.all(ps);
  const rows = await soda.query('trip_events', { eventId: 'EV1' });
  assert.equal(rows.length, 1);
  assert.equal(rows[0].value.v, 4, 'latest version stored');
  const writes = counts.replace + counts.insert;
  assert.ok(writes <= 2, `4 versions written in ${writes} writes`);
  counts.findOne = 0;
  await repo.upsertEvent(ev(5));
  assert.equal(counts.findOne, 0, 'known key: a plain replace, no find');
});

// ------------------------------------------------------------------ push
function pushOn(soda, sent) {
  const p = new PushService({ soda, logger: { info() {}, warn() {} }, transport: async (m) => { sent.push(m); return { status: 200, body: '{}' }; } });
  return p;
}

test('push: the same eventId from two nodes reaches a rider once (database claim)', async () => {
  const soda = new MemorySoda();
  const sent = [];
  const a = pushOn(soda, sent); const b = pushOn(soda, sent);
  await a.registerToken('usr_a', { token: 'tok_' + 'a'.repeat(40) });
  const opts = { type: 'RIDE_REGROUP', title: 'Regroup', body: 'x', data: { eventId: 'RG:G1:1' } };
  const r1 = await a.notifyUsers(['usr_a'], opts);
  const r2 = await b.notifyUsers(['usr_a'], opts);
  assert.equal(r1.sent, 1);
  assert.equal(r2.sent, 0);
  assert.equal(r2.duplicate, 1);
  assert.equal(sent.length, 1);
});

test('push: ride-scoped kinds stop after the ride ended; SOS (urgent) still goes', async () => {
  const soda = new MemorySoda();
  const sent = [];
  const p = pushOn(soda, sent);
  p.rideEndedOf = async (gid) => gid === 'G_END';
  await p.registerToken('usr_b', { token: 'tok_' + 'b'.repeat(40) });
  const r = await p.notifyUsers(['usr_b'], { type: 'RIDE_ROUTE_CHANGED', title: 't', body: 'b', data: { groupId: 'G_END' } });
  assert.equal(r.sent, 0);
  const r2 = await p.notifyUsers(['usr_b'], { type: 'GROUP_SOS', title: 't', body: 'b', urgent: true, data: { groupId: 'G_END', eventId: 'SOS:A1:R' } });
  assert.equal(r2.sent, 1);
});

test('push: no signed-in session -> no push and the tokens are dropped', async () => {
  const soda = new MemorySoda();
  const sent = [];
  const p = pushOn(soda, sent);
  p.sessionActiveOf = async () => false;
  await p.registerToken('usr_c', { token: 'tok_' + 'c'.repeat(40) });
  const r = await p.notifyUsers(['usr_c'], { type: 'FRIEND_REQUEST', title: 't', body: 'b' });
  assert.equal(r.sent, 0);
  await sleep(10);
  assert.equal((await p.tokensOf('usr_c')).length, 0);
});

test('push: forgetSessions drops the revoked session\'s tokens; older tokens only when no session is left', async () => {
  const soda = new MemorySoda();
  const p = pushOn(soda, []);
  await p.registerToken('usr_d', { token: 'tok_' + 'd'.repeat(40), sessionId: 'S1' });
  await p.registerToken('usr_d', { token: 'tok_' + 'e'.repeat(40), sessionId: 'S2' });
  await p.registerToken('usr_d', { token: 'tok_' + 'f'.repeat(40) }); // pre-3.57.3, no session id
  assert.equal(await p.forgetSessions('usr_d', ['S1'], { hasLiveSession: async () => true }), 1);
  assert.equal((await p.tokensOf('usr_d')).length, 2);
  assert.equal(await p.forgetSessions('usr_d', ['S2'], { hasLiveSession: async () => false }), 2);
  assert.equal((await p.tokensOf('usr_d')).length, 0);
});

test('sign-out through the API removes that phone\'s push token (no pushes after logout)', async () => {
  const { boot } = require('./_helpers');
  const t = await boot();
  try {
    const u = await t.register('Logout Rider', 'logout.rider3573@coroute.test');
    const tok = 'tok_' + 'g'.repeat(40);
    const reg = await t.api('POST', '/me/push-tokens', { token: tok, platform: 'android', appVersion: '3.57.3' }, u.token);
    assert.equal(reg.status, 200, JSON.stringify(reg.json));
    const push = t.gw.app.locals.push;
    assert.equal((await push.tokensOf(u.user.userId)).length, 1);
    const out = await t.api('POST', '/auth/logout', {}, u.token);
    assert.ok(out.status < 300, JSON.stringify(out.json));
    await sleep(50);
    assert.equal((await push.tokensOf(u.user.userId)).length, 0);
  } finally { await t.gw.shutdown(); }
});

// ------------------------------------------------------------------ ride lock backoff + Caddy health
test('ride lock: a failed mark is retried after ~20 s, not on the next position', async () => {
  const { RideLock } = require('../src/ride_lock');
  let t = 1_000_000;
  let reads = 0;
  const sessions = { get: async () => { reads++; throw Object.assign(new Error('SODA -> 429'), { status: 429 }); } };
  const rl = new RideLock({ repo: { soda: new MemorySoda() }, sessions, clock: () => t, logger: { warn() {}, info() {} } });
  await rl.noteRide('S1', 'usr_x', 'G1');
  t += 1000; await rl.noteRide('S1', 'usr_x', 'G1');
  t += 1000; await rl.noteRide('S1', 'usr_x', 'G1');
  assert.equal(reads, 1, 'no storm of retries');
  t += 21000; await rl.noteRide('S1', 'usr_x', 'G1');
  assert.equal(reads, 2);
});

test('Caddy (vm1): the upstream health check uses /api/health/live with a 5 s timeout', () => {
  const cf = fs.readFileSync(path.join(__dirname, '..', 'deploy', 'caddy', 'Caddyfile.vm1'), 'utf8');
  assert.match(cf, /health_uri \/api\/health\/live/);
  assert.match(cf, /health_timeout 5s/);
  assert.doesNotMatch(cf, /health_uri \/api\/health\s*\n/);
});
