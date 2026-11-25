'use strict';
/**
 * v3.57.4 ride survivability (docs/safety_audit_survivability_v3574.md):
 *  - a BYE is withdrawn when positions keep arriving (the screen closed, the ride kept running): a later real loss
 *    of signal is NO_SIGNAL (escalates), not APP_CLOSED (never escalates);
 *  - owner cover: the Trip owner silent for OWNER_AWAY_MIN while another rider is online -> that rider looks after
 *    the ride; the owner gets it back when heard again; the absent owner cannot be removed;
 *  - a stale ride with an open emergency is not auto-ended (the SOS stays open and visible).
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

async function ride(extra = 1) {
  n++;
  const host = await t.register(`Surv Host ${n}`, `surv.host${n}@coroute.test`);
  const c = (await t.api('POST', '/convoys', { name: `Surv ${n}` }, host.token)).json;
  const riders = [];
  for (let i = 0; i < extra; i++) {
    const r = await t.register(`Surv Rider ${n}${i}`, `surv.r${n}.${i}@coroute.test`);
    assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, r.token)).status, 200);
    riders.push(r);
  }
  await t.api('POST', `/convoys/${c.groupId}/status`, { status: 'STARTED' }, host.token);
  const room = await t.gw.convoys.getRoom(c.groupId);
  return { host, riders, gid: c.groupId, room };
}

test('a BYE is withdrawn when positions keep arriving: the later close is NO_SIGNAL, not APP_CLOSED', async () => {
  const r = await ride(1);
  const wl = await t.joinRoom(r.host.token, r.gid);
  const wr = await t.joinRoom(r.riders[0].token, r.gid);
  await wl.next((m) => m.type === 'PRESENCE' && m.userId === r.riders[0].user.userId);
  wr.sendJson({ type: 'BYE', reason: 'APP_CLOSED' });
  await sleep(30);
  // The server-side socket: age the BYE past the 5 s window, then a position arrives.
  const sock = [...t.gw.hub.wss.clients].find((c) => c.user && c.user.userId === r.riders[0].user.userId && c.byeReason);
  assert.ok(sock, 'BYE recorded');
  sock.byeAt = Date.now() - 6000;
  wr.sendJson({ type: 'TELEMETRY', lat: 17.31, lng: 78.41, speedKmh: 42 });
  await sleep(40);
  assert.equal(sock.byeReason, null, 'BYE withdrawn by the later position');
  wr.close();
  const p = await wl.next((m) => m.type === 'PRESENCE' && m.userId === r.riders[0].user.userId && m.presence !== 'ONLINE');
  assert.equal(p.presence, 'NO_SIGNAL');
  wl.close();
});

test('a position right after the BYE (already on its way) does not undo it', async () => {
  const r = await ride(1);
  const wl = await t.joinRoom(r.host.token, r.gid);
  const wr = await t.joinRoom(r.riders[0].token, r.gid);
  await wl.next((m) => m.type === 'PRESENCE' && m.userId === r.riders[0].user.userId);
  wr.sendJson({ type: 'BYE', reason: 'APP_CLOSED' });
  wr.sendJson({ type: 'TELEMETRY', lat: 17.31, lng: 78.41, speedKmh: 42 });
  await sleep(40);
  wr.close();
  const p = await wl.next((m) => m.type === 'PRESENCE' && m.userId === r.riders[0].user.userId && m.presence !== 'ONLINE');
  assert.equal(p.presence, 'APP_CLOSED');
  wl.close();
});

test('owner cover: owner silent 15 min -> an online rider looks after the ride; handed back when the owner returns', async () => {
  const r = await ride(2);
  const [a, b] = r.riders;
  const meta = r.room.meta;
  const ownerId = r.host.user.userId;
  // Everyone has a position; then the owner goes silent for 16 minutes.
  t.gw.convoys.patchRider(r.room, ownerId, { lat: 17.3, lng: 78.4, speedKmh: 40 }, { emit: false });
  t.gw.convoys.patchRider(r.room, a.user.userId, { lat: 17.3, lng: 78.4, speedKmh: 40 }, { emit: false });
  r.room.riders.get(ownerId).lastSeenEpochMs = Date.now() - 16 * 60000;
  r.room.ownerWatchAt = 0;
  const wb = await t.joinRoom(b.token, r.gid);
  t.gw.convoys.patchRider(r.room, a.user.userId, { lat: 17.31, lng: 78.41, speedKmh: 40 }, { emit: false });
  const ev = await wb.next((m) => m.type === 'TRIP_OWNER_CHANGED');
  assert.equal(ev.reason, 'OWNER_UNREACHABLE');
  assert.equal(ev.previousOwnerUserId, ownerId);
  assert.equal(meta.ownerAwayUserId, ownerId);
  const cover = meta.tripOwnerUserId;
  assert.notEqual(cover, ownerId);
  const coverTok = cover === a.user.userId ? a.token : b.token;
  // The cover can pause and resume; the absent owner cannot be removed.
  assert.equal((await t.api('POST', `/convoys/${r.gid}/status`, { status: 'PAUSED' }, coverTok)).status, 200);
  assert.equal((await t.api('POST', `/convoys/${r.gid}/status`, { status: 'STARTED' }, coverTok)).status, 200);
  const rm = await t.gw.convoys.removeRider(r.gid, { userId: cover, role: 'RIDER' }, ownerId).catch((e) => e);
  assert.equal(rm.reason, 'CANNOT_REMOVE_OWNER');
  // The owner's phone is heard again: the ride goes back.
  t.gw.convoys.patchRider(r.room, ownerId, { lat: 17.32, lng: 78.42, speedKmh: 30 }, { emit: false });
  const back = await wb.next((m) => m.type === 'TRIP_OWNER_CHANGED' && m.reason === 'OWNER_BACK');
  assert.equal(back.tripOwnerUserId, ownerId);
  assert.equal(meta.tripOwnerUserId, ownerId);
  assert.equal(meta.ownerAwayUserId, '');
  wb.close();
});

test('owner cover: nothing changes when nobody else is online (whole group in a dead zone) or the ride is not live', async () => {
  const r = await ride(1);
  const ownerId = r.host.user.userId;
  const a = r.riders[0];
  t.gw.convoys.patchRider(r.room, ownerId, { lat: 17.3, lng: 78.4 }, { emit: false });
  r.room.riders.get(ownerId).lastSeenEpochMs = Date.now() - 30 * 60000;
  r.room.riders.get(a.user.userId).lastSeenEpochMs = Date.now() - 30 * 60000;
  r.room.ownerWatchAt = 0;
  assert.equal(await t.gw.convoys._coverForOwner(r.room, ownerId, Date.now()), null);
  assert.equal(r.room.meta.tripOwnerUserId, ownerId);
  // An owner seen 5 minutes ago is not "away".
  r.room.riders.get(ownerId).lastSeenEpochMs = Date.now() - 5 * 60000;
  r.room.ownerWatchAt = 0;
  t.gw.convoys.patchRider(r.room, a.user.userId, { lat: 17.31, lng: 78.41 }, { emit: false });
  await sleep(30);
  assert.equal(r.room.meta.tripOwnerUserId, ownerId);
  assert.ok(!r.room.meta.ownerAwayUserId);
});

test('a stale ride with an open SOS is not auto-ended; without one it is', async () => {
  const withSos = await ride(1);
  const sos = await t.api('POST', `/convoys/${withSos.gid}/sos`, { clientId: `surv-sos-${n}`, lat: 17.4, lng: 78.4 }, withSos.riders[0].token);
  assert.equal(sos.status, 201);
  const plain = await ride(1);
  await t.gw.convoys.flushAll();
  for (const gid of [withSos.gid, plain.gid]) {
    const doc = await t.gw.soda.findOne('convoys', { groupId: gid });
    await t.gw.soda.replace('convoys', doc.key, { ...doc.value, updatedAt: Date.now() - 48 * 3600000 });
  }
  await t.gw.convoys.autoEndStaleConvoys(Date.now() - 36 * 3600000);
  assert.equal((await t.gw.convoys.getRoom(withSos.gid)).meta.tripStatus, 'STARTED', 'kept: an emergency is still open');
  const alert = await t.gw.soda.findOne('alerts', { groupId: withSos.gid, alertId: sos.json.alertId });
  assert.equal(alert.value.resolved, false, 'the SOS stays open');
  assert.equal((await t.gw.convoys.getRoom(plain.gid)).meta.tripStatus, 'ENDED');
});
