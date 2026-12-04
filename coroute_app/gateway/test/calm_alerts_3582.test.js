'use strict';
/**
 * v3.58.2 Calm Alerts tests: covers every rule 1-10 in docs/NEXT_AGENT_PROMPT_calm_alerts.md,
 * plus the simultaneous HELP vs OK race, restart-during-Checking escalation, old-client compatibility,
 * REST twins, server all-clear SMS, and weekly/daily summary metrics.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'calm.admin@coroute.test';
process.env.SOS_CHECK_EXTRA_S = '1';
process.env.SOS_VETO_S = '1';
process.env.SOS_CHECK_RADIUS_M = '350';
process.env.SOS_CLOSE_PRESENCE_M = '100';
process.env.SOS_LATE_QUEUED_MS = '30000';
process.env.SOS_LATE_MOVED_M = '250';
process.env.PUBLIC_ORIGIN = 'https://coroute.example';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { netBoot, line, E_LAT } = require('./_net_helpers');
const { sleep } = require('./_helpers');
const R = require('../tool/support/daily_report');

let h;
const CALM_ON = { calmAlerts: true, peerCheck: true, lateSosPrompt: true, guardedClose: true, allClearText: true };
let laneNo = 0;
const lane = () => 70 + (laneNo++) * 0.6;

async function calmWs(token, gid, caps = ['net1', 'calm1', 'seen1']) {
  const ws = await h.t.connect(token);
  await ws.next((m) => m.type === 'HELLO');
  ws.sendJson({ type: 'JOIN', groupId: gid, caps });
  await ws.next((m) => m.type === 'SNAPSHOT');
  return ws;
}

function fakeProvider() {
  const p = { calls: [], seq: 0, configured: () => true };
  p.send = async (m) => { p.calls.push(m); return { messageId: `fk_${++p.seq}` }; };
  return p;
}

const smsLive = fakeProvider();
const pushCalls = [];

before(async () => {
  h = await netBoot({ smsProviders: { fake: smsLive } });
  // v3.58.2 review: the Calm Alerts switches ship off; these tests run with all of them on.
  h.t.gw.convoys.featureFlags._apply({ flags: CALM_ON, updatedAt: Date.now() });
  const origPush = h.t.gw.convoys.push;
  h.t.gw.convoys.push = {
    notifyUsers: async (ids, opts) => {
      pushCalls.push({ ids, opts });
      return origPush ? origPush.notifyUsers(ids, opts) : { sent: 0 };
    },
  };
});
after(async () => { await h.t.gw.shutdown(); });

async function setupRide(lng, memberNames = ['Arjun Near', 'Vikram Close', 'Far Pack']) {
  const G = await h.rideOn(line(lng, 17.40, 17.70), { name: 'Calm Ride' });
  G.subject = await h.join(G, 'Ravi Subject');
  G.members = [];
  for (const n of memberNames) G.members.push(await h.join(G, n));
  G.wLead = await calmWs(G.lead.token, G.gid);
  G.wSub = await calmWs(G.subject.token, G.gid);
  G.wMembers = [];
  for (const m of G.members) G.wMembers.push(await calmWs(m.token, G.gid));
  h.place(G.gid, G.lead, 17.40, lng, 0, 0);
  h.place(G.gid, G.subject, E_LAT, lng, 0, 0);
  return G;
}

async function closeRideWs(G) {
  for (const w of [G.wLead, G.wSub, ...(G.wMembers || [])]) { try { w.close(); } catch {} }
  await h.endRide(G).catch(() => {});
}

test('rule 1: MANUAL, NEED_HELP, WEARABLE, MEMBER_REPORT, NEARBY_REPORT, NOTIFICATION never hold (no CHECKING)', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['Arjun Near']);
  // Place peer 80 m from subject with a fresh fix
  h.place(G.gid, G.members[0], E_LAT + 0.0007, lng, 0, 40);

  for (const src of ['MANUAL', 'NEED_HELP', 'WEARABLE', 'NOTIFICATION']) {
    const cid = `r1-${src}-${Date.now()}`;
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: src, clientId: cid });
    const al = await G.wMembers[0].next((m) => m.type === 'ALERT' && m.alert.clientId === cid);
    assert.notEqual(al.alert.status, 'CHECKING', `${src} must not enter CHECKING`);
    assert.equal(al.alert.level, 'EMERGENCY');
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: al.alert.alertId, reason: 'CANCELLED' });
    await G.wMembers[0].next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === al.alert.alertId);
  }

  // MEMBER_REPORT and NEARBY_REPORT via REPORT_DOWN
  h.place(G.gid, G.members[0], E_LAT + 0.0004, lng, 0, 0);
  G.wMembers[0].sendJson({ type: 'REPORT_DOWN', lat: E_LAT, lng, subjectUserId: G.subject.user.userId, clientId: 'rd-m1' });
  const mr = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.source === 'MEMBER_REPORT');
  assert.equal(mr.alert.status, 'ASSISTANCE_REQUESTED');
  G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: mr.alert.alertId, reason: 'RESOLVED' });
  await G.wLead.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === mr.alert.alertId);

  G.wMembers[0].sendJson({ type: 'REPORT_DOWN', lat: E_LAT + 0.001, lng, clientId: 'rd-n1' });
  const nr = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.source === 'NEARBY_REPORT');
  assert.equal(nr.alert.status, 'ASSISTANCE_ARRIVED');
  G.wMembers[0].sendJson({ type: 'SOS_RESOLVE', alertId: nr.alert.alertId, reason: 'RESOLVED' });
  await G.wLead.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === nr.alert.alertId);

  await closeRideWs(G);
});

test('rules 2 & 3: CRASH_AUTO asks nearest 1-2 fresh riders <=350m or BLE, hides coords from pack, escalates after deadline & on restart; no nearby -> immediate red', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['Peer1', 'Peer2', 'Peer3', 'FarPeer']);
  const [p1, p2, p3, far] = G.members;
  const [wp1, wp2, wp3, wfar] = G.wMembers;
  // Place p1 (90m), p2 (200m), p3 (300m), far (900m)
  h.place(G.gid, p1, E_LAT + 0.0008, lng, 0, 40);
  h.place(G.gid, p2, E_LAT + 0.0018, lng, 0, 40);
  h.place(G.gid, p3, E_LAT + 0.0027, lng, 0, 40);
  h.place(G.gid, far, E_LAT + 0.0085, lng, 0, 40);

  const raisedHooks = [];
  const checkHooks = [];
  const onEm = (gid, alert, kind) => {
    if (gid !== G.gid) return;
    if (kind === 'RAISED') raisedHooks.push(alert.alertId);
    if (kind === 'CHECKING') checkHooks.push(alert.alertId);
  };
  h.t.gw.convoys.on('emergency', onEm);

  try {
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, alertType: 'CRASH', clientId: 'c-rule2' });
    const ask1 = await wp1.next((m) => m.type === 'SOS_CHECK_ASK');
    const ask2 = await wp2.next((m) => m.type === 'SOS_CHECK_ASK');
    assert.equal(ask1.alertId, ask2.alertId);
    assert.equal(wp3.inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false, 'only nearest 1-2 asked');
    assert.equal(wfar.inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false);

    // Non-asked pack member gets CHECKING alert with zeroed coordinates (no coords for non-asked)
    const packAl = await wfar.next((m) => m.type === 'ALERT' && m.alert.alertId === ask1.alertId);
    assert.equal(packAl.alert.status, 'CHECKING');
    assert.equal(packAl.alert.level, 'CHECKING');
    assert.deepEqual([packAl.alert.lat, packAl.alert.lng], [0, 0]);
    assert.equal(checkHooks.includes(ask1.alertId), true);
    assert.equal(raisedHooks.includes(ask1.alertId), false, 'RAISED hook must not fire while CHECKING');
    assert.equal(h.net.summaryFor(G.gid, ask1.alertId), null, 'safety network not started while CHECKING');

    // Deadline fires automatically (SOS_CHECK_EXTRA_S=1s) -> red + RAISED hook + pack gets coords
    const upd = await wfar.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === ask1.alertId && m.level === 'EMERGENCY');
    assert.equal(upd.status, 'CONFIRMED_ACCIDENT');
    assert.ok(Math.abs(upd.lat - E_LAT) < 1e-4, 'coordinates revealed on red escalation');
    assert.equal(raisedHooks.includes(ask1.alertId), true);
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: ask1.alertId, reason: 'RESOLVED' });
    await wfar.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === ask1.alertId);

    // Rule 2: Gateway restart during CHECKING -> red immediately on _loadRoom
    const room = h.t.gw.convoys.rooms.get(G.gid);
    h.place(G.gid, p1, E_LAT + 0.0008, lng, 0, 40);
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, alertType: 'CRASH', clientId: 'c-restart' });
    const askR = await wp1.next((m) => m.type === 'SOS_CHECK_ASK');
    h.t.gw.convoys._clearCheckTimers(askR.alertId);
    h.t.gw.convoys.rooms.delete(G.gid); // simulate process restart before DB load
    const reloaded = await h.t.gw.convoys.getRoom(G.gid);
    const alR = reloaded.alerts.get(askR.alertId);
    assert.equal(alR.status, 'CONFIRMED_ACCIDENT');
    assert.equal(alR.check.escalatedReason, 'RESTART');
    await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, askR.alertId, 'RESOLVED');

    // Rule 3: BLE neighbor eligible even without fresh distance fix; no eligible riders -> immediate red
    const bleRoom = h.t.gw.convoys.rooms.get(G.gid);
    bleRoom.riders.get(p1.user.userId).lastSeenEpochMs = 0; // stale GPS for p1
    bleRoom.riders.get(p2.user.userId).lastSeenEpochMs = 0;
    bleRoom.riders.get(p3.user.userId).lastSeenEpochMs = 0;
    bleRoom.riders.get(far.user.userId).lastSeenEpochMs = 0;
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'c-ble', bleNeighborIds: [p3.user.userId] });
    const askBle = await wp3.next((m) => m.type === 'SOS_CHECK_ASK');
    assert.ok(askBle.alertId);
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: askBle.alertId, reason: 'CANCELLED' });
    await wp3.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === askBle.alertId);

    // No fresh nearby & no BLE -> immediate red (no CHECKING)
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'c-none' });
    const immediate = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'c-none');
    assert.equal(immediate.alert.status, 'CONFIRMED_ACCIDENT');
    assert.equal(immediate.alert.level, 'EMERGENCY');
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: immediate.alert.alertId, reason: 'RESOLVED' });
  } finally {
    h.t.gw.convoys.off('emergency', onEm);
    await closeRideWs(G);
  }
});

test('rule 4 & race: HELP -> CONFIRMED_ACCIDENT, NOT_IN_SIGHT -> ASSISTANCE_REQUESTED, later OK ignored, same-ms HELP + OK -> HELP', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['PeerA', 'PeerB']);
  const [pA, pB] = G.members;
  const [wA, wB] = G.wMembers;
  h.place(G.gid, pA, E_LAT + 0.0005, lng, 0, 30);
  h.place(G.gid, pB, E_LAT + 0.0009, lng, 0, 30);

  // HELP at once + later OK ignored
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r4-help' });
  const a1 = await wA.next((m) => m.type === 'SOS_CHECK_ASK');
  wA.sendJson({ type: 'SOS_CHECK_VOTE', alertId: a1.alertId, vote: 'HELP', clientId: 'v-h1' });
  const u1 = await G.wSub.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === a1.alertId && m.status === 'CONFIRMED_ACCIDENT');
  assert.equal(u1.level, 'EMERGENCY');
  const lateOk = await h.t.gw.convoys.checkVote(G.gid, pB.user, a1.alertId, 'OK');
  assert.equal(lateOk.ignored, true, 'later OK vote after HELP must be ignored');
  assert.equal(h.t.gw.convoys.rooms.get(G.gid).alerts.get(a1.alertId).status, 'CONFIRMED_ACCIDENT');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, a1.alertId, 'RESOLVED');

  // NOT_IN_SIGHT -> ASSISTANCE_REQUESTED
  h.place(G.gid, pA, E_LAT + 0.0005, lng, 0, 30);
  h.place(G.gid, pB, E_LAT + 0.0009, lng, 0, 30);
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r4-nis' });
  const a2 = await wA.next((m) => m.type === 'SOS_CHECK_ASK');
  wA.sendJson({ type: 'SOS_CHECK_VOTE', alertId: a2.alertId, vote: 'NOT_IN_SIGHT', clientId: 'v-nis' });
  await G.wSub.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === a2.alertId && m.status === 'ASSISTANCE_REQUESTED');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, a2.alertId, 'RESOLVED');

  // Simultaneous race: OK and HELP fired in the exact same millisecond -> HELP wins
  const room = h.t.gw.convoys.rooms.get(G.gid);
  const subRider = room.riders.get(G.subject.user.userId);
  subRider.speedKmh = 35;
  subRider.fastSince = Date.now() - 5000;
  subRider.lastSeenEpochMs = Date.now();
  h.place(G.gid, pA, E_LAT + 0.0005, lng, 0, 35);
  h.place(G.gid, pB, E_LAT + 0.0009, lng, 0, 35);
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r4-race' });
  const aRace = await wA.next((m) => m.type === 'SOS_CHECK_ASK');
  await Promise.all([
    h.t.gw.convoys.checkVote(G.gid, pA.user, aRace.alertId, 'OK'),
    h.t.gw.convoys.checkVote(G.gid, pB.user, aRace.alertId, 'HELP'),
  ]);
  const storedRace = room.alerts.get(aRace.alertId);
  assert.equal(storedRace.status, 'CONFIRMED_ACCIDENT', 'HELP wins race against OK in same ms');
  assert.equal(storedRace.resolved, false);
  await sleep(1100); // Ensure veto timer does not later close it!
  assert.equal(room.alerts.get(aRace.alertId).resolved, false);
  assert.equal(room.alerts.get(aRace.alertId).status, 'CONFIRMED_ACCIDENT');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, aRace.alertId, 'RESOLVED');

  await closeRideWs(G);
});

test('rules 5 & 6: PEER_VERIFIED_SAFE requires (1 OK + moving >20km/h 3s) or 2 OKs + veto; stopped 1 OK -> rollUpRequired; vetoKeep -> red', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['Peer1', 'Peer2']);
  const [p1, p2] = G.members;
  const [w1, w2] = G.wMembers;
  const room = h.t.gw.convoys.rooms.get(G.gid);

  // Moving >20 km/h steady 3s + 1 peer OK + 10s (1s in test) veto -> PEER_VERIFIED_SAFE
  h.place(G.gid, p1, E_LAT + 0.0006, lng, 0, 35);
  const sub = room.riders.get(G.subject.user.userId);
  sub.speedKmh = 35;
  sub.fastSince = Date.now() - 4000;
  sub.lastSeenEpochMs = Date.now();
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r5-move' });
  const askMove = await w1.next((m) => m.type === 'SOS_CHECK_ASK');
  w1.sendJson({ type: 'SOS_CHECK_VOTE', alertId: askMove.alertId, vote: 'OK', clientId: 'ok-m1' });
  const vetoUpd = await G.wSub.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === askMove.alertId && m.check?.vetoUntil > 0);
  assert.ok(vetoUpd.check.vetoUntil > 0);
  const clearEv = await w1.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === askMove.alertId);
  assert.equal(clearEv.status, 'PEER_VERIFIED_SAFE');

  // Stopped (<5 km/h) + 1 peer OK -> rollUpRequired: true, NOT closed; 2nd peer OK -> veto -> PEER_VERIFIED_SAFE
  h.place(G.gid, p1, E_LAT + 0.0005, lng, 0, 0);
  h.place(G.gid, p2, E_LAT + 0.0008, lng, 0, 0);
  sub.speedKmh = 0; sub.fastSince = 0; sub.lastSeenEpochMs = Date.now();
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 3000, clientId: 'r5-stop' });
  const askStop = await w1.next((m) => m.type === 'SOS_CHECK_ASK');
  const firstVote = await h.t.gw.convoys.checkVote(G.gid, p1.user, askStop.alertId, 'OK');
  assert.equal(firstVote.rollUpRequired, true, '1 OK on stopped rider prompts roll up and does not start veto');
  assert.equal(firstVote.vetoStarted, false);
  const secondVote = await h.t.gw.convoys.checkVote(G.gid, p2.user, askStop.alertId, 'OK');
  assert.equal(secondVote.vetoStarted, true, '2nd distinct peer OK starts veto even while stopped');
  const stopClear = await G.wSub.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === askStop.alertId);
  assert.equal(stopClear.status, 'PEER_VERIFIED_SAFE');

  // Rule 6: owner taps Keep SOS open (SOS_VETO_KEEP) during veto -> red at once
  sub.speedKmh = 40; sub.fastSince = Date.now() - 4000; sub.lastSeenEpochMs = Date.now();
  h.place(G.gid, p1, E_LAT + 0.0005, lng, 0, 40);
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r6-keep' });
  const askKeep = await w1.next((m) => m.type === 'SOS_CHECK_ASK');
  w1.sendJson({ type: 'SOS_CHECK_VOTE', alertId: askKeep.alertId, vote: 'OK', clientId: 'ok-k1' });
  await G.wSub.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === askKeep.alertId && m.check?.vetoUntil > 0);
  G.wSub.sendJson({ type: 'SOS_VETO_KEEP', alertId: askKeep.alertId, clientId: 'vk-1' });
  const redKeep = await w1.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === askKeep.alertId && m.status === 'CONFIRMED_ACCIDENT');
  assert.equal(redKeep.level, 'EMERGENCY');
  assert.equal(room.alerts.get(askKeep.alertId).check.escalatedReason, 'OWNER_VETO_KEEP');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, askKeep.alertId, 'RESOLVED');

  await closeRideWs(G);
});

test('rule 7 & REST twins: guarded close rejects >100m member with 403 CLOSE_NEEDS_PRESENCE, SOS_ASK_OK notifies owner, <100m/Lead close gives veto', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['FarMember', 'NearMember']);
  const [farM, nearM] = G.members;
  const [wFar, wNear] = G.wMembers;
  // FarMember placed 3 km away, not Lead, not WITH_THEM
  h.place(G.gid, farM, E_LAT + 0.03, lng, 0, 40);
  h.place(G.gid, nearM, E_LAT + 0.0004, lng, 0, 0); // ~44 m away

  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', clientId: 'r7-1' });
  const al = await G.wLead.next((m) => m.type === 'ALERT');

  // Far member SOS_RESOLVE refused with 403 CLOSE_NEEDS_PRESENCE
  wFar.sendJson({ type: 'SOS_RESOLVE', alertId: al.alert.alertId, reason: 'RESOLVED' });
  const err = await wFar.next((m) => m.type === 'ERROR');
  assert.equal(err.code, 403);
  assert.equal(err.reason, 'CLOSE_NEEDS_PRESENCE');

  // Far member uses REST twin /ask-ok -> owner gets SOS_ASK_OK
  const askRes = await h.t.api('POST', `/convoys/${G.gid}/sos/${al.alert.alertId}/ask-ok`, {}, farM.token);
  assert.equal(askRes.status, 200);
  const askOwner = await G.wSub.next((m) => m.type === 'SOS_ASK_OK' && m.alertId === al.alert.alertId);
  assert.equal(askOwner.byUserId, farM.user.userId);

  // Near member (< 100 m fresh fix) resolves -> triggers 10s (1s) veto on owner; owner vetoes via REST /veto
  wNear.sendJson({ type: 'SOS_RESOLVE', alertId: al.alert.alertId, reason: 'RESOLVED' });
  const closeAsk = await G.wSub.next((m) => m.type === 'SOS_ASK_OK' && m.closing === true);
  assert.ok(closeAsk.vetoUntil > 0);
  const vetoRes = await h.t.api('POST', `/convoys/${G.gid}/sos/${al.alert.alertId}/veto`, {}, G.subject.token);
  assert.equal(vetoRes.status, 200);
  await sleep(1100);
  assert.equal(h.t.gw.convoys.rooms.get(G.gid).alerts.get(al.alert.alertId).resolved, false, 'owner veto kept alert open');

  // Now allow Lead close veto to expire -> closed
  G.wLead.sendJson({ type: 'SOS_RESOLVE', alertId: al.alert.alertId, reason: 'RESOLVED' });
  await G.wSub.next((m) => m.type === 'SOS_ASK_OK' && m.closing === true);
  const closed = await wFar.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === al.alert.alertId);
  assert.equal(closed.status, 'RESOLVED');

  await closeRideWs(G);
});

test('rule 8: late SOS (queuedForMs > 30000 & movedSinceM > 250) opens as CHECKING unless confirmedLate: true', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['PeerNear']);
  const [pNear] = G.members;
  const [wNear] = G.wMembers;
  h.place(G.gid, pNear, E_LAT + 0.0005, lng, 0, 35);

  // Late MANUAL SOS without confirmedLate -> CHECKING
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', queuedForMs: 45000, movedSinceM: 400, clientId: 'r8-late' });
  const askLate = await wNear.next((m) => m.type === 'SOS_CHECK_ASK');
  assert.equal(askLate.reason, 'LATE_SOS');
  // Vote via REST twin /vote
  const voteRes = await h.t.api('POST', `/convoys/${G.gid}/sos/${askLate.alertId}/vote`, { vote: 'NOT_IN_SIGHT' }, pNear.token);
  assert.equal(voteRes.status, 200);
  assert.equal(voteRes.json.status, 'ASSISTANCE_REQUESTED');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, askLate.alertId, 'RESOLVED');

  // Re-confirmed late SOS (confirmedLate: true) -> straight to red
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', queuedForMs: 45000, movedSinceM: 400, confirmedLate: true, clientId: 'r8-conf' });
  const redLate = await wNear.next((m) => m.type === 'ALERT' && m.alert.clientId === 'r8-conf');
  assert.equal(redLate.alert.status, 'ASSISTANCE_REQUESTED');
  assert.equal(redLate.alert.level, 'EMERGENCY');
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, redLate.alert.alertId, 'RESOLVED');

  await closeRideWs(G);
});

test('rules 9 & 10: all-clear SMS only when first SMS sent (never on CHECKING close); old apps see CHECKING as open alert; summary & report stats', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['OldPeer', 'CalmPeer']);
  const [pOld, pCalm] = G.members;
  const wOld = await calmWs(pOld.token, G.gid, ['net1', 'seen1']); // pre-calm1 app build
  const wCalm = G.wMembers[1];
  h.place(G.gid, pOld, E_LAT + 0.0005, lng, 0, 30);
  h.place(G.gid, pCalm, E_LAT + 0.0007, lng, 0, 30);

  // Configure fake SMS provider
  const admin = await h.rider('CalmSmsAdmin', { email: 'calm.admin@coroute.test' });
  await h.t.api('PUT', '/admin/sms/settings', { provider: 'fake', senderId: 'CORUTE', dltEntityId: '1101234567890123456', dltTemplateIdSos: '1107123456789012345', dltTemplateIdSafe: '1107123456789012346' }, admin.token);

  smsLive.calls.length = 0;
  // 1) CHECKING closes as PEER_VERIFIED_SAFE -> ZERO SOS SMS, ZERO all-clear SMS
  const room = h.t.gw.convoys.rooms.get(G.gid);
  const sub = room.riders.get(G.subject.user.userId);
  sub.speedKmh = 35; sub.fastSince = Date.now() - 4000; sub.lastSeenEpochMs = Date.now();
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'r9-check' });
  const oldAlert = await wOld.next((m) => m.type === 'ALERT' && m.alert.clientId === 'r9-check');
  assert.equal(oldAlert.alert.resolved, false);
  assert.equal(oldAlert.alert.status, 'CONFIRMED_ACCIDENT', 'Rule 10: old build sees open CONFIRMED_ACCIDENT');
  assert.equal(oldAlert.alert.legacyStatus, 'CHECKING');
  assert.equal(oldAlert.alert.level, undefined, 'Rule 10: old build gets no Calm Alerts fields');

  // HTTP old build snapshot gating check
  const oldSnap = await h.t.api('GET', `/convoys/${G.gid}`, null, pOld.token, { 'X-CoRoute-Build': '10048' });
  assert.equal(oldSnap.json.activeAlerts.find((a) => a.clientId === 'r9-check').status, 'CONFIRMED_ACCIDENT');
  assert.equal(oldSnap.json.activeAlerts.find((a) => a.clientId === 'r9-check').level, undefined);

  wCalm.sendJson({ type: 'SOS_CHECK_VOTE', alertId: oldAlert.alert.alertId, vote: 'OK', clientId: 'r9-v1' });
  const oldRes = await wOld.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === oldAlert.alert.alertId);
  assert.equal(oldRes.status, 'FALSE_ALARM', 'old client gets FALSE_ALARM for PEER_VERIFIED_SAFE');
  await sleep(100);
  assert.equal(smsLive.calls.length, 0, 'Rule 9: never send all-clear when no first SOS SMS went out');

  // 2) Real SMS sent -> owner cancels/false alarm -> exact all-clear SMS goes out
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', clientId: 'r9-real' });
  const realAl = await wCalm.next((m) => m.type === 'ALERT' && m.alert.clientId === 'r9-real');
  await sleep(120);
  assert.equal(smsLive.calls.filter((x) => x.kind === 'SOS').length, 1);
  G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: realAl.alert.alertId, reason: 'FALSE_ALARM' });
  await wCalm.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === realAl.alert.alertId);
  await sleep(120);
  const safeCalls = smsLive.calls.filter((x) => x.kind === 'SAFE');
  assert.equal(safeCalls.length, 1);
  assert.match(safeCalls[0].body, /^CoRoute ALL CLEAR: Net is safe\. It was a false alarm, confirmed by Net at \d\d:\d\d IST\. No action needed\. The location link is now off\.$/);

  // Also verify checked-by all-clear phrasing
  smsLive.calls.length = 0;
  await h.t.gw.emergencyGateway.sosSms.dispatchSos({
    sosKey: 'CHK-ALLCLEAR-1', userId: 'u_x', riderName: 'Ravi Kumar', lat: E_LAT, lng,
    token: 'Ab3dEf6hIj9lMn0pQr2tUv', contacts: [{ phone: '+919811122233', name: 'Mom' }],
  });
  await h.t.gw.emergencyGateway.sosSms.dispatchSafe('CHK-ALLCLEAR-1', { reason: 'PEER_VERIFIED_SAFE', checker: 'Arjun Rao' });
  const peerClear = smsLive.calls.filter((x) => x.kind === 'SAFE');
  assert.equal(peerClear.length, 1);
  assert.match(peerClear[0].body, /^CoRoute ALL CLEAR: Ravi is safe\. It was a false alarm, checked by Arjun at \d\d:\d\d IST\. No action needed\. The location link is now off\.$/);

  // Weekly business summary + daily report include calm counts
  const sum = await h.t.gw.business.summary.alerts(Date.now() + 60000);
  assert.ok(sum.calm.checkingTotal >= 1);
  assert.ok(sum.calm.bySource.CRASH_AUTO >= 1);
  const todayIst = new Date(Date.now() + 330 * 60000).toISOString().slice(0, 10);
  const rep = await R.buildReport(h.t.gw.soda, { date: todayIst, tz: 'Asia/Kolkata' });
  assert.ok(rep.calmAlerts && rep.calmAlerts.bySource);
  assert.match(R.toMarkdown(rep), /Calm Alerts \(counts only\)/);

  wOld.close();
  await closeRideWs(G);
});


// ---- v3.58.2 review additions ----

test('review: crash countdown with nobody to ask stays quiet until the countdown ends (never red early); cancel inside = nothing outside', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['FarOnly']);
  h.place(G.gid, G.members[0], E_LAT + 0.0085, lng, 0, 40); // ~950 m: not askable
  const raised = [];
  const onEm = (gid, alert, kind) => { if (gid === G.gid && kind === 'RAISED') raised.push(alert.alertId); };
  h.t.gw.convoys.on('emergency', onEm);
  try {
    const t0 = Date.now();
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: t0 + 1500, clientId: 'rv-hold' });
    const al = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'rv-hold');
    assert.equal(al.alert.status, 'CHECKING', 'no early red while the countdown runs');
    assert.equal(G.wMembers[0].inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false, 'nobody asked');
    assert.equal(raised.includes(al.alert.alertId), false, 'outside help held during the countdown');
    const red = await G.wLead.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === al.alert.alertId && m.level === 'EMERGENCY');
    assert.equal(red.status, 'CONFIRMED_ACCIDENT');
    assert.ok(Date.now() - t0 < 1500 + 900, 'red at the countdown end, no extra wait when nobody was asked');
    assert.equal(raised.includes(al.alert.alertId), true);
    await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, al.alert.alertId, 'RESOLVED');

    // "I'm OK" inside the countdown: closed as CANCELLED, outside help never started
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 5000, clientId: 'rv-cancel' });
    const al2 = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'rv-cancel');
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: al2.alert.alertId, reason: 'CANCELLED' });
    const res = await G.wLead.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === al2.alert.alertId);
    assert.equal(res.status, 'CANCELLED');
    assert.equal(raised.includes(al2.alert.alertId), false);
  } finally {
    h.t.gw.convoys.off('emergency', onEm);
    await closeRideWs(G);
  }
});

test('review: switches off -> no peer asks, countdown still held, confirmed crash red at once; guardedClose off -> old close rules', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['NearPeer', 'FarM']);
  const ff = h.t.gw.convoys.featureFlags;
  // The Calm switches are ON by default (owner, 3 Dec 2026): this review turns every one off explicitly.
  ff._apply({ flags: Object.fromEntries(Object.keys(CALM_ON).map((k) => [k, false])), updatedAt: Date.now() });
  try {
    h.place(G.gid, G.members[0], E_LAT + 0.0005, lng, 0, 30);
    h.place(G.gid, G.members[1], E_LAT + 0.03, lng, 0, 40);
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 1200, clientId: 'rv-off' });
    const al = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'rv-off');
    assert.equal(al.alert.status, 'CHECKING');
    await G.wLead.next((m) => m.type === 'EMERGENCY_UPDATE' && m.alertId === al.alert.alertId && m.level === 'EMERGENCY');
    assert.equal(G.wMembers[0].inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false, 'peerCheck off: nobody asked');
    await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, al.alert.alertId, 'RESOLVED');

    // crash confirmed after the countdown (no countdownEndsAt): red at once, as before Calm Alerts
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, clientId: 'rv-off2' });
    const al2 = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'rv-off2');
    assert.equal(al2.alert.status, 'CONFIRMED_ACCIDENT');

    // guardedClose off: a far member may close as before (old rules)
    const r = await h.t.gw.convoys.resolveSos(G.gid, G.members[1].user, al2.alert.alertId, 'RESOLVED');
    assert.ok(r);
  } finally {
    ff._apply({ flags: CALM_ON, updatedAt: Date.now() });
    await closeRideWs(G);
  }
});

test('review: a far member cannot add an OK vote; a near member\'s "handled" during CHECKING is only an OK vote (stopped rider stays open)', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['AskedPeer', 'FarVoter']);
  const [asked, far] = G.members;
  const room = h.t.gw.convoys.rooms.get(G.gid);
  h.place(G.gid, asked, E_LAT + 0.0005, lng, 0, 0);
  h.place(G.gid, far, E_LAT + 0.03, lng, 0, 40);
  const sub = room.riders.get(G.subject.user.userId);
  sub.speedKmh = 0; sub.fastSince = 0; sub.lastSeenEpochMs = Date.now();
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 4000, clientId: 'rv-vote' });
  const ask = await G.wMembers[0].next((m) => m.type === 'SOS_CHECK_ASK');
  const farVote = await h.t.gw.convoys.checkVote(G.gid, far.user, ask.alertId, 'OK');
  assert.equal(farVote.ignored, true);
  assert.equal(farVote.reason, 'NOT_NEAR');
  const closeTry = await h.t.gw.convoys.resolveSos(G.gid, asked.user, ask.alertId, 'RESOLVED');
  assert.equal(closeTry, true);
  const a = room.alerts.get(ask.alertId);
  assert.equal(a.resolved, false, 'one OK never closes a stopped rider');
  assert.equal(a.status, 'CHECKING');
  assert.equal(a.check.rollUpRequired, true);
  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, ask.alertId, 'CANCELLED');
  await closeRideWs(G);
});

test('round 3: far member on an old pre-calm1 socket also gets 403 CLOSE_NEEDS_PRESENCE when guardedClose is on', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['OldFar']);
  const [oldFar] = G.members;
  const wOldFar = await calmWs(oldFar.token, G.gid, ['net1', 'seen1']); // pre-calm1 caps
  h.place(G.gid, oldFar, E_LAT + 0.03, lng, 0, 40);

  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', clientId: 'r3-old-guard' });
  const al = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'r3-old-guard');

  wOldFar.sendJson({ type: 'SOS_RESOLVE', alertId: al.alert.alertId, reason: 'RESOLVED' });
  const err = await wOldFar.next((m) => m.type === 'ERROR');
  assert.equal(err.code, 403);
  assert.equal(err.reason, 'CLOSE_NEEDS_PRESENCE');
  assert.equal(h.t.gw.convoys.rooms.get(G.gid).alerts.get(al.alert.alertId).resolved, false);

  await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, al.alert.alertId, 'RESOLVED');
  wOldFar.close();
  await closeRideWs(G);
});

test('v3.62 (peerCheck ON by default): a rider on a pre-calm1 app is never asked to check a crash; a calm1 app is', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['OldNear', 'CalmFar']);
  const [pOld, pCalm] = G.members;
  // OldNear rides with an app older than 3.58.2: close its calm socket and rejoin without 'calm1'.
  G.wMembers[0].close();
  await new Promise((r) => setTimeout(r, 100));
  const wOld = await calmWs(pOld.token, G.gid, ['net1', 'seen1']);
  G.wMembers[0] = wOld;
  const wCalm = G.wMembers[1];
  h.place(G.gid, pOld, E_LAT + 0.0005, lng, 0, 30);   // ~55 m: the nearest rider
  h.place(G.gid, pCalm, E_LAT + 0.0020, lng, 0, 30);  // ~220 m
  try {
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, alertType: 'CRASH', clientId: 'c-v362-old' });
    const ask = await wCalm.next((m) => m.type === 'SOS_CHECK_ASK');
    assert.ok(ask.alertId, 'the calm1 rider is asked');
    const al = h.t.gw.convoys.rooms.get(G.gid).alerts.get(ask.alertId);
    assert.deepEqual(al.check.askedIds, [pCalm.user.userId], 'only the calm1 rider is asked');
    assert.equal(wOld.inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false, 'the old app never gets SOS_CHECK_ASK');
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: ask.alertId, reason: 'RESOLVED' });
    await wCalm.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === ask.alertId);

    // Only old apps nearby: nobody to ask, so no extra hold (red at once without a countdown).
    h.place(G.gid, pCalm, E_LAT + 0.0300, lng, 0, 30); // move the calm rider far away
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, alertType: 'CRASH', clientId: 'c-v362-only-old' });
    const red = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'c-v362-only-old');
    assert.equal(red.alert.status, 'CONFIRMED_ACCIDENT');
    assert.equal(wOld.inbox.some((m) => m.type === 'SOS_CHECK_ASK'), false);
    G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: red.alert.alertId, reason: 'RESOLVED' });
  } finally {
    await closeRideWs(G);
  }
});

// v3.62 QA: "Mark as handled" in the incident sheet calls POST /convoys/:gid/sos/:alertId/resolve. The route was
// missing (404), so a helper who said "I'm with them" could not close the SOS and "End ride" stayed blocked.
test('v3.62: REST /resolve keeps the rule-7 guard; a far member "with them" closes after the rider veto', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['FarHelper', 'FarRandom']);
  const [helper, random] = G.members;
  const [wHelper] = G.wMembers;
  // Both 3 km away, neither Lead nor admin.
  h.place(G.gid, helper, E_LAT + 0.03, lng, 0, 40);
  h.place(G.gid, random, E_LAT + 0.03, lng + 0.001, 0, 40);
  try {
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'MANUAL', clientId: 'v362-rest-resolve' });
    const al = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.clientId === 'v362-rest-resolve');
    const id = al.alert.alertId;
    const room = h.t.gw.convoys.rooms.get(G.gid);

    // A far member who never said "with them": 403 CLOSE_NEEDS_PRESENCE, the SOS stays open.
    const refused = await h.t.api('POST', `/convoys/${G.gid}/sos/${id}/resolve`, { reason: 'RESOLVED' }, random.token);
    assert.equal(refused.status, 403);
    assert.equal(refused.json.code, 'CLOSE_NEEDS_PRESENCE');
    assert.equal(room.alerts.get(id).resolved, false);

    // The helper says "I'm with them", then marks it handled: accepted, the rider gets the 10 s (here 1 s) veto.
    wHelper.sendJson({ type: 'SOS_RESPOND', alertId: id, kind: 'WITH_THEM', clientId: 'v362-with' });
    await wHelper.next((m) => m.type === 'ACK' && m.clientId === 'v362-with');
    const first = await h.t.api('POST', `/convoys/${G.gid}/sos/${id}/resolve`, { reason: 'RESOLVED' }, helper.token);
    assert.equal(first.status, 200);
    assert.equal(first.json.closed, false);
    assert.equal(first.json.pendingClose.by, helper.user.userId);
    assert.ok(first.json.pendingClose.vetoUntil > 0);
    await G.wSub.next((m) => m.type === 'SOS_ASK_OK' && m.closing === true && m.alertId === id);

    // The rider keeps it open: still open after the veto window.
    const keep = await h.t.api('POST', `/convoys/${G.gid}/sos/${id}/veto`, {}, G.subject.token);
    assert.equal(keep.status, 200);
    await sleep(1100);
    assert.equal(room.alerts.get(id).resolved, false, 'the rider veto keeps the SOS open');

    // Marked handled again and no veto this time: closed as RESOLVED for everyone.
    const second = await h.t.api('POST', `/convoys/${G.gid}/sos/${id}/resolve`, { reason: 'RESOLVED' }, helper.token);
    assert.equal(second.status, 200);
    assert.ok(second.json.pendingClose);
    const closed = await G.wLead.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === id);
    assert.equal(closed.status, 'RESOLVED');
    assert.equal(room.alerts.get(id).resolved, true);

    // A repeat after the close is harmless.
    const again = await h.t.api('POST', `/convoys/${G.gid}/sos/${id}/resolve`, { reason: 'RESOLVED' }, helper.token);
    assert.equal(again.status, 200);
  } finally {
    await closeRideWs(G);
  }
});

test('v3.62: REST /resolve during CHECKING is only an OK vote and answers closed:false (the phone keeps the alert)', async () => {
  const lng = lane();
  const G = await setupRide(lng, ['AskedPeer']);
  const [asked] = G.members;
  const room = h.t.gw.convoys.rooms.get(G.gid);
  h.place(G.gid, asked, E_LAT + 0.0005, lng, 0, 0);
  const sub = room.riders.get(G.subject.user.userId);
  sub.speedKmh = 0; sub.fastSince = 0; sub.lastSeenEpochMs = Date.now();
  try {
    G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng, source: 'CRASH_AUTO', auto: true, countdownEndsAt: Date.now() + 4000, clientId: 'v362-rest-checking' });
    const ask = await G.wMembers[0].next((m) => m.type === 'SOS_CHECK_ASK');
    const r = await h.t.api('POST', `/convoys/${G.gid}/sos/${ask.alertId}/resolve`, { reason: 'RESOLVED' }, asked.token);
    assert.equal(r.status, 200);
    assert.equal(r.json.closed, false);
    assert.equal(r.json.status, 'CHECKING');
    assert.equal(r.json.pendingClose, undefined);
    assert.equal(room.alerts.get(ask.alertId).resolved, false);
    await h.t.gw.convoys.resolveSos(G.gid, G.subject.user, ask.alertId, 'CANCELLED');
  } finally {
    await closeRideWs(G);
  }
});
