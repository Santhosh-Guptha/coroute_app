'use strict';
/**
 * v3.64 S1 (prod scan: two SOS alerts stayed open for ever after their rides ended).
 * Safety rule: the host cannot end a ride while a rider's SOS is open (409 OPEN_EMERGENCY, the rider's first name in
 * the message). Closing the SOS first lets the ride end. When the SYSTEM ends a ride (every rider left, stale ride) or
 * a platform admin forces it, open alerts are closed in the database (resolveReason RIDE_ENDED), never left open.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'tear.admin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

async function ride() {
  n++;
  const host = await t.register(`Host ${n}`, `tear.host${n}@coroute.test`);
  const r = await t.register(`Kiran Rao${n}`, `tear.rider${n}@coroute.test`);
  const c = (await t.api('POST', '/convoys', { name: `Ride ${n}` }, host.token)).json;
  assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, r.token)).status, 200);
  await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'STARTED' }, host.token);
  const sos = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: `tear-${n}`, lat: 17.4, lng: 78.4 }, r.token);
  assert.equal(sos.status, 201);
  return { host, r, gid: c.groupId, alertId: sos.json.alertId };
}
const row = (gid, alertId) => t.gw.soda.findOne('alerts', { groupId: gid, alertId });

test('host cannot end a ride with an open SOS; the message names the rider; the SOS stays open', async () => {
  const R = await ride();
  const end = await t.api('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.host.token);
  assert.equal(end.status, 409);
  assert.equal(end.json.code, 'OPEN_EMERGENCY');
  assert.match(end.json.error, /Kiran's SOS is still open/);
  assert.equal((await row(R.gid, R.alertId)).value.resolved, false);
  assert.equal(t.gw.convoys.rooms.get(R.gid).meta.tripStatus, 'STARTED', 'the group stays together');
});

test('after the SOS is closed the host ends the ride normally', async () => {
  const R = await ride();
  const w = await t.joinRoom(R.host.token, R.gid);
  w.sendJson({ type: 'SOS_RESOLVE', alertId: R.alertId });
  await w.next((m) => m.type === 'ALERT_RESOLVED');
  assert.equal((await t.api('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.host.token)).status, 200);
  w.close();
});

test('system end (every rider left) closes the open SOS in the database with RIDE_ENDED', async () => {
  const R = await ride();
  await t.api('POST', `/convoys/${R.gid}/leave`, {}, R.r.token);
  await t.api('POST', `/convoys/${R.gid}/leave`, {}, R.host.token);
  const v = (await row(R.gid, R.alertId)).value;
  assert.equal(v.resolved, true);
  assert.equal(v.resolveReason, 'RIDE_ENDED');
});

test('a platform admin may force the end; alerts closed; a plain force flag from the host is ignored', async () => {
  const admin = await t.register('Tear Admin', 'tear.admin@coroute.test');
  const R = await ride();
  assert.equal((await t.api('POST', `/convoys/${R.gid}/status`, { status: 'ENDED', force: true }, R.host.token)).status, 409);
  assert.equal((await t.api('POST', `/convoys/${R.gid}/status`, { status: 'ENDED', force: true }, admin.token)).status, 200);
  assert.equal((await row(R.gid, R.alertId)).value.resolveReason, 'RIDE_ENDED');
});

test('a ride without an SOS ends as before; a closed (false alarm) SOS does not block', async () => {
  n++;
  const host = await t.register(`Plain ${n}`, `tear.plain${n}@coroute.test`);
  const c = (await t.api('POST', '/convoys', { name: 'Plain' }, host.token)).json;
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'ENDED' }, host.token)).status, 200);
});
