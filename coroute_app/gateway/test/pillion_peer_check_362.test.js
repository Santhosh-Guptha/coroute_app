'use strict';
/**
 * v3.62 pillion seats (NEEDS SAFETY REVIEW): a crash detected on the rider's phone asks the pillion seated on that
 * bike first in the Calm Alerts peer check (switch pillionPeerCheck), and never adds time: a pillion asked only
 * because they are the pillion never brings the 15 s extra wait and never turns an immediate red into CHECKING.
 * The pillion's own SOS is its own alert. Also: convoys.seatApprovedPair (approved pair seated at Start).
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'pillionpeer.admin@coroute.test';
process.env.SOS_CHECK_EXTRA_S = '15';
process.env.SOS_VETO_S = '1';
process.env.SOS_CHECK_RADIUS_M = '350';
process.env.PUBLIC_ORIGIN = 'https://coroute.example';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { netBoot, line, E_LAT } = require('./_net_helpers');
const { sleep } = require('./_helpers');

let h;
const FLAGS = { calmAlerts: true, peerCheck: true, lateSosPrompt: true, guardedClose: true, allClearText: true, pillionPeerCheck: true, pillionSeat: true };
let laneNo = 0;
const lane = () => 72 + (laneNo++) * 0.6;

async function calmWs(token, gid) {
  const ws = await h.t.connect(token);
  await ws.next((m) => m.type === 'HELLO');
  ws.sendJson({ type: 'JOIN', groupId: gid, caps: ['net1', 'calm1', 'seen1', 'seat2'] });
  await ws.next((m) => m.type === 'SNAPSHOT');
  return ws;
}

before(async () => {
  h = await netBoot({});
  h.t.gw.convoys.featureFlags._apply({ flags: FLAGS, updatedAt: Date.now() });
});
after(async () => { await h.t.gw.shutdown(); });

async function setup(lng, others = []) {
  const G = await h.rideOn(line(lng, 17.40, 17.70), { name: 'Pillion Peer Ride' });
  G.rider = await h.join(G, 'Kiran Rider');
  G.pillion = await h.join(G, 'Divya Pillion');
  G.others = [];
  for (const n of others) G.others.push(await h.join(G, n));
  G.wLead = await calmWs(G.lead.token, G.gid);
  G.wRider = await calmWs(G.rider.token, G.gid);
  G.wPillion = await calmWs(G.pillion.token, G.gid);
  G.wOthers = [];
  for (const o of G.others) G.wOthers.push(await calmWs(o.token, G.gid));
  h.place(G.gid, G.lead, 17.40, lng, 0, 0);
  h.place(G.gid, G.rider, E_LAT, lng, 0, 0);
  const seated = await h.t.gw.convoys.seatApprovedPair(G.gid, G.pillion.user.userId, G.rider.user.userId);
  assert.equal(seated, true, 'approved pair seated at Start without the decline window');
  return G;
}
const alertOf = (G, cid) => [...h.t.gw.convoys.rooms.get(G.gid).alerts.values()].find((a) => a.clientId === cid);
async function waitAlert(G, cid) {
  for (let i = 0; i < 100; i++) { const a = alertOf(G, cid); if (a) return a; await sleep(20); }
  throw new Error('no alert');
}
async function close(G) {
  for (const w of [G.wLead, G.wRider, G.wPillion, ...(G.wOthers || [])]) { try { w.close(); } catch { /* closed */ } }
  await h.endRide(G).catch(() => {});
}

test('seatApprovedPair: seated once, records the pair, PILLION_SEATED approved + preRide; second call is a no-op', async () => {
  const G = await setup(lane());
  const room = h.t.gw.convoys.rooms.get(G.gid);
  const p = room.riders.get(G.pillion.user.userId);
  assert.equal(p.isCoRiding, true);
  assert.equal(p.ridingWithUserId, G.rider.user.userId);
  assert.equal(p.vehicleNo, 'PILLION');
  const ev = await G.wLead.next((m) => m.type === 'PILLION_SEATED');
  assert.equal(ev.approved, true);
  assert.equal(ev.preRide, true);
  assert.equal(await h.t.gw.convoys.seatApprovedPair(G.gid, G.pillion.user.userId, G.rider.user.userId), false);
  await close(G);
});

test('pillion near: asked FIRST, ahead of a nearer rider; still at most 2 asked', async () => {
  const lng = lane();
  const G = await setup(lng, ['Near One', 'Near Two']);
  h.place(G.gid, G.others[0], E_LAT + 0.0003, lng, 0, 40);
  h.place(G.gid, G.others[1], E_LAT + 0.0004, lng, 0, 40);
  h.place(G.gid, G.pillion, E_LAT + 0.0009, lng, 0, 40);
  G.wRider.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, alertType: 'CRASH', clientId: 'pp-near' });
  const a = await waitAlert(G, 'pp-near');
  assert.equal(a.status, 'CHECKING');
  assert.equal(a.check.askedIds[0], G.pillion.user.userId);
  assert.equal(a.check.askedIds.length, 2);
  await G.wPillion.next((m) => m.type === 'SOS_CHECK_ASK');
  await h.t.gw.convoys.resolveSos(G.gid, G.rider.user, a.alertId, 'RESOLVED');
  await close(G);
});

test('pillion with no fresh fix during the crash countdown: asked, but the deadline is the countdown end (no added time)', async () => {
  const lng = lane();
  const G = await setup(lng);
  h.t.gw.convoys.rooms.get(G.gid).riders.get(G.pillion.user.userId).lastSeenEpochMs = 0;
  const ends = Date.now() + 4000;
  G.wRider.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: ends, clientId: 'pp-hold' });
  const a = await waitAlert(G, 'pp-hold');
  assert.equal(a.status, 'CHECKING');
  assert.deepEqual(a.check.askedIds, [G.pillion.user.userId]);
  assert.ok(Math.abs(a.check.deadlineAt - a.check.countdownEndsAt) < 5, 'no extra wait because of the pillion');
  await h.t.gw.convoys.resolveSos(G.gid, G.rider.user, a.alertId, 'RESOLVED');
  await close(G);
});

test('pillion with no fresh fix and no countdown (crash confirmed): immediate red, never held for the pillion', async () => {
  const lng = lane();
  const G = await setup(lng);
  h.t.gw.convoys.rooms.get(G.gid).riders.get(G.pillion.user.userId).lastSeenEpochMs = 0;
  G.wRider.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'pp-red' });
  const a = await waitAlert(G, 'pp-red');
  assert.notEqual(a.status, 'CHECKING');
  assert.equal(G.wPillion.inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false);
  await h.t.gw.convoys.resolveSos(G.gid, G.rider.user, a.alertId, 'RESOLVED');
  await close(G);
});

test('switch pillionPeerCheck off: today\'s rule (a stale pillion is not asked)', async () => {
  const lng = lane();
  const G = await setup(lng);
  h.t.gw.convoys.featureFlags._apply({ flags: { ...FLAGS, pillionPeerCheck: false }, updatedAt: Date.now() });
  try {
    h.t.gw.convoys.rooms.get(G.gid).riders.get(G.pillion.user.userId).lastSeenEpochMs = 0;
    G.wRider.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 4000, clientId: 'pp-off' });
    const a = await waitAlert(G, 'pp-off');
    assert.deepEqual(a.check.askedIds, []);
    await h.t.gw.convoys.resolveSos(G.gid, G.rider.user, a.alertId, 'RESOLVED');
  } finally {
    h.t.gw.convoys.featureFlags._apply({ flags: FLAGS, updatedAt: Date.now() });
  }
  await close(G);
});

test("the pillion's own SOS is its own alert (never folded into the bike); no auto seating during an open SOS", async () => {
  const lng = lane();
  const G = await setup(lng);
  h.place(G.gid, G.pillion, E_LAT + 0.0002, lng, 0, 0);
  G.wPillion.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', clientId: 'pp-own' });
  const a = await waitAlert(G, 'pp-own');
  assert.equal(a.userId, G.pillion.user.userId);
  assert.equal(a.level || 'EMERGENCY', 'EMERGENCY');
  const al = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'pp-own');
  assert.equal(al.alert.userId, G.pillion.user.userId);
  // Unseat, then an approved pair is not seated while the SOS is open.
  const room = h.t.gw.convoys.rooms.get(G.gid);
  room.riders.set(G.pillion.user.userId, { ...room.riders.get(G.pillion.user.userId), isCoRiding: false, ridingWithUserId: '' });
  assert.equal(await h.t.gw.convoys.seatApprovedPair(G.gid, G.pillion.user.userId, G.rider.user.userId), false);
  await h.t.gw.convoys.resolveSos(G.gid, G.pillion.user, a.alertId, 'RESOLVED');
  await close(G);
});
