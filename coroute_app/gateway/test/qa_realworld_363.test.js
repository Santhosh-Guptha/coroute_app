'use strict';
// v3.63 real-world QA sweep (worker C): regression tests for bugs found walking rider journeys end to end.
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDE_JOIN_APPROVAL = 'true';
const { test, after, before } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');

let t;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

test('host leaves a live ride: the ride is handed over, the next rider can let riders in and end it', async () => {
  const h = await t.register('Host Qa', 'qa363-h@coroute.test');
  const a = await t.register('Rider Qa', 'qa363-a@coroute.test');
  const b = await t.register('Rider Qb', 'qa363-b@coroute.test');
  const d = await t.register('Rider Qd', 'qa363-d@coroute.test');
  const c = (await t.api('POST', '/convoys', { name: 'Hand-over ride' }, h.token)).json;
  await t.joinRoom(h.token, c.groupId);
  for (const r of [a, b]) {
    assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, r.token)).status, 202);
    const ok = await t.api('POST', `/convoys/${c.groupId}/join-requests/${r.user.userId}`, { approve: true }, h.token);
    assert.ok(ok.status < 300, `approve ${ok.status}`);
    assert.ok((await t.api('POST', '/convoys/join', { code: c.joinCode }, r.token)).status < 300, 'approved rider joins');
  }
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'STARTED' }, h.token)).status < 300, true);
  const wa = await t.joinRoom(a.token, c.groupId);
  await t.joinRoom(b.token, c.groupId);

  // A pending request is waiting when the host leaves.
  assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, d.token)).status, 202);
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/leave`, {}, h.token)).status < 300);
  const ev = await wa.next((m) => m.type === 'TRIP_OWNER_CHANGED');
  assert.equal(ev.payload ? ev.payload.tripOwnerUserId : ev.tripOwnerUserId, a.user.userId, 'first rider in takes over');

  const snap = (await t.api('GET', `/convoys/${c.groupId}`, null, b.token)).json;
  const meta = snap.convoy || snap;
  assert.equal(meta.tripOwnerUserId, a.user.userId, 'snapshot carries the new owner');

  // The new owner can let the waiting rider in, pause and end the ride; a plain rider still cannot end it.
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/join-requests/${d.user.userId}`, { approve: true }, a.token)).status < 300);
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'ENDED' }, b.token)).status, 403);
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'PAUSED' }, a.token)).status < 300);
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'ENDED' }, a.token)).status < 300);
  await sleep(100);
  assert.equal((await t.api('GET', '/convoys/active', null, b.token)).json?.groupId || null, null);
});

test('host leaves when everyone else already left: the ride ends (no orphan)', async () => {
  const h = await t.register('Host Solo', 'qa363-h2@coroute.test');
  const c = (await t.api('POST', '/convoys', { name: 'Solo-ish ride' }, h.token)).json;
  await t.joinRoom(h.token, c.groupId);
  await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'STARTED' }, h.token);
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/leave`, {}, h.token)).status < 300);
  await sleep(100);
  assert.equal((await t.api('GET', `/convoys/code/${c.joinCode}`, null, h.token)).status, 404);
});

test('stale "Let in" after the ride ended is refused; destination object never shows [object Object]', async () => {
  const h = await t.register('Host Three', 'qa363-h3@coroute.test');
  const d = await t.register('Rider Dee', 'qa363-d3@coroute.test');
  const c = (await t.api('POST', '/convoys', { name: 'Pending ride', destination: { name: 'Goa', lat: 15, lng: 74 } }, h.token)).json;
  assert.equal(c.destinationName, 'Goa');
  await t.joinRoom(h.token, c.groupId);
  await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'STARTED' }, h.token);
  assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, d.token)).status, 202);
  assert.ok((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'ENDED' }, h.token)).status < 300);
  const late = await t.api('POST', `/convoys/${c.groupId}/join-requests/${d.user.userId}`, { approve: true }, h.token);
  assert.equal(late.status, 409);
  assert.equal(late.json.code || late.json.reason, 'RIDE_ENDED');
  // A plain string destination still works.
  const c2 = (await t.api('POST', '/convoys', { name: 'Next ride', destination: 'Lonavala' }, h.token)).json;
  assert.equal(c2.destinationName, 'Lonavala');
});
