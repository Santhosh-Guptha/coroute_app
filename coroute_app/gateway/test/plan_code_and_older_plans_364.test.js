'use strict';
/**
 * v3.64 follow-ups: (1) joining with a plan's code before it starts answers 409 PLAN_NOT_STARTED with the plan's
 * tripId (the app opens the invitation directly; the id alone grants nothing). (2) "Older plans": a PLANNING ride
 * room made by build 10036 is left as it is on the server (no conversion); its host can still start or end it
 * through the existing ride routes, and it is still restored by GET /convoys/active (the 10037 app keeps it out of the
 * cockpit and shows it in My trips).
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');

const NEW = { 'X-CoRoute-Build': '10037' };
let t; let n = 0;
before(async () => {
  t = await boot();
  const svc = t.gw.convoys.tripPlans;
  svc.pushOf = () => ({ notifyUsers: async (ids) => ({ sent: ids.length }) });
});
after(async () => { await t.gw.shutdown(); });
const reg = async (tag) => { n++; const r = await t.register(`${tag} Rider${n}`, `older${n}.${tag.toLowerCase()}@coroute.test`); return { ...r, userId: r.user.userId }; };

test('PLAN_NOT_STARTED carries the tripId, and only that (no other plan data)', async () => {
  const h = await reg('Host');
  const p = await t.api('POST', '/convoys', { name: 'Sat ride', startMode: 'later', scheduledAt: Date.now() + 86400000,
    start: { lat: 17.44, lng: 78.35, name: 'A' }, destination: { lat: 17.24, lng: 77.86, name: 'B' } }, h.token, NEW);
  assert.equal(p.status, 201, JSON.stringify(p.json));
  const o = await reg('Other');
  const j = await t.api('POST', '/convoys/join', { code: p.json.joinCode }, o.token, NEW);
  assert.equal(j.status, 409);
  assert.equal(j.json.code, 'PLAN_NOT_STARTED');
  assert.equal(j.json.tripId, p.json.tripId);
  assert.deepEqual(Object.keys(j.json).sort(), ['code', 'error', 'reason', 'tripId']);
  // The id alone does not open the plan for a stranger.
  const d = await t.api('GET', `/trips/${p.json.tripId}`, null, o.token, NEW);
  assert.equal(d.status, 404);
  // A wrong code is still a plain 404 without a tripId.
  const w = await t.api('POST', '/convoys/join', { code: 'ZZZZ9999' }, o.token, NEW);
  assert.equal(w.status, 404);
  assert.equal(w.json.tripId, undefined);
});

test('older plan (10036 PLANNING room): untouched, restored as before, host can start or end it', async () => {
  const h = await reg('OldHost');
  const r = await t.api('POST', '/convoys', { name: 'Old planned', startMode: 'later' }, h.token); // no build header = old app
  assert.equal(r.json.tripStatus, 'PLANNING');
  // A newer app on the same account still gets it from /convoys/active (it decides not to open the cockpit).
  const act = await t.api('GET', '/convoys/active', null, h.token, NEW);
  assert.equal(act.json.convoy && act.json.convoy.tripStatus, 'PLANNING');
  // Start through the existing route.
  const s = await t.api('POST', `/convoys/${r.json.groupId}/status`, { status: 'STARTED' }, h.token, NEW);
  assert.ok(s.status < 300, JSON.stringify(s.json));
  assert.equal(t.gw.convoys.rooms.get(r.json.groupId).meta.tripStatus, 'STARTED');
  const e = await t.api('POST', `/convoys/${r.json.groupId}/status`, { status: 'ENDED' }, h.token, NEW);
  assert.ok(e.status < 300, JSON.stringify(e.json));
});

test('older plan cancelled before start: the host ends it; a rider who joined can leave', async () => {
  const h = await reg('OldHost2');
  const r = await t.api('POST', '/convoys', { name: 'Old planned 2', startMode: 'later' }, h.token);
  const o = await reg('OldRider');
  const j = await t.api('POST', '/convoys/join', { code: r.json.joinCode }, o.token);
  assert.ok([200, 202].includes(j.status), JSON.stringify(j.json));
  if (j.status === 200) {
    const l = await t.api('POST', `/convoys/${r.json.groupId}/leave`, {}, o.token, NEW);
    assert.ok(l.status < 300, JSON.stringify(l.json));
  }
  const e = await t.api('POST', `/convoys/${r.json.groupId}/status`, { status: 'ENDED' }, h.token, NEW);
  assert.ok(e.status < 300, JSON.stringify(e.json));
  assert.equal((await t.api('GET', '/convoys/active', null, h.token, NEW)).json.convoy, null);
});
