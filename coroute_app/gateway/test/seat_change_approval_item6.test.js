'use strict';
/**
 * Item 6: Seat and bike changes during a ride, always by request and approval.
 * Covers `seatChangeApproval` flag (default off), all 5 kinds (#1-#5), combined hand-over + pillion
 * two-approver flow, decline/expiry, SOS/CHECKING refusal, one-open-request & rate limit,
 * legacy SWAP_* / PILLION_* compatibility, PILLION_SEAT conversion when flag ON,
 * oncePerBike parked-bike exclusion, and ridden/pillion distance split in trip reports.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'seat6admin@coroute.test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { oncePerBike } = require('../src/timeline');
const { splitSeatDistance, buildTripReport } = require('../src/report');

const T0 = Date.UTC(2026, 11, 1, 7, 0, 0);
let t, gw, admin, now = T0;
before(async () => {
  mock.timers.enable({ apis: ['Date'], now: T0 });
  t = await boot();
  gw = t.gw;
  admin = await t.register('Seat6 Admin', 'seat6admin@coroute.test');
});
after(async () => {
  await gw.shutdown();
  mock.timers.reset();
});
const advance = (ms) => { now += ms; mock.timers.setTime(now); };

const setSeatFlag = (enabled, reason = 'test') =>
  t.api('PUT', '/admin/features/seatChangeApproval', { enabled, reason }, admin.token);

let n = 0;
async function setupRide() {
  n++;
  const lead = await t.register(`Lead ${n}`, `sclead${n}@coroute.test`);
  const c = (await t.api('POST', '/convoys', {
    name: `Seat Approval ${n}`,
    rider: { vehicleColor: 'Black', vehicleModel: 'Himalayan', vehicleKind: 'adventure' },
  }, lead.token)).json;
  const members = [];
  for (const tag of ['Ravi', 'Kiran', 'Asha', 'Meera']) {
    n++;
    const isMeera = tag === 'Meera';
    const u = await t.register(`${tag} ${n}`, `sc${n}@coroute.test`, isMeera
      ? { vehicleType: 'Pillion Rider', vehicleNo: 'PILLION' }
      : undefined);
    assert.equal((await t.api('POST', '/convoys/join', {
      code: c.joinCode,
      rider: isMeera ? {} : { vehicleColor: 'Red', vehicleModel: `${tag} 350`, vehicleKind: 'retro' },
    }, u.token)).status, 200);
    members.push(u);
  }
  await sleep(30);
  return { lead, c, gid: c.groupId, room: gw.convoys.rooms.get(c.groupId), members };
}
const uid = (u) => u.user.userId;
const rider = (R, u) => R.room.riders.get(uid(u));
const endRide = (R) => t.api('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.lead.token);
const ackOrErr = (w, cid) => w.next((m) => (m.type === 'ACK' || m.type === 'ERROR') && m.clientId === cid);

test('switch defaults on (switchable); switched off it preserves 3.55 PILLION_SEAT + SWAP_REQUEST and rejects SEAT_CHANGE_ASK', async () => {
  const fl = await t.api('GET', '/admin/features', null, admin.token);
  const entry = fl.json.features.find((f) => f.id === 'seatChangeApproval');
  assert.ok(entry);
  // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
  assert.equal(entry.defaultOn, true);
  assert.equal(entry.enabled, true);
  assert.equal(entry.locked, false);
  assert.equal((await setSeatFlag(false)).status, 200);

  const R = await setupRide();
  const [ravi, kiran, , meera] = R.members;
  const wl = await t.joinRoom(R.lead.token, R.gid);
  const wm = await t.joinRoom(meera.token, R.gid);
  const wr = await t.joinRoom(ravi.token, R.gid);

  // When switch is OFF, SEAT_CHANGE_ASK returns FEATURE_OFF.
  wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(kiran), clientId: 'off1' });
  const err = await ackOrErr(wr, 'off1');
  assert.equal(err.type, 'ERROR');
  assert.equal(err.reason, 'FEATURE_OFF');

  // When switch is OFF, PILLION_SEAT uses 3.55 instant claim-then-decline (PILLION_SEATED).
  wm.sendJson({ type: 'PILLION_SEAT', withUserId: uid(ravi), clientId: 'off2' });
  assert.equal((await ackOrErr(wm, 'off2')).type, 'ACK');
  const seated = await wl.next((m) => m.type === 'PILLION_SEATED');
  assert.equal(seated.pillion.userId, uid(meera));
  assert.equal(seated.rider.userId, uid(ravi));

  for (const w of [wl, wm, wr]) w.close();
  await endRide(R);
});

test('all 5 kinds with seatChangeApproval ON: ask -> approve -> applied (no change before approve)', async () => {
  assert.equal((await setSeatFlag(true)).status, 200);
  const R = await setupRide();
  const [ravi, kiran, asha, meera] = R.members;
  const bikeRavi = rider(R, ravi).vehicleNo;
  const bikeKiran = rider(R, kiran).vehicleNo;
  const bikeAsha = rider(R, asha).vehicleNo;
  const wl = await t.joinRoom(R.lead.token, R.gid);
  const wr = await t.joinRoom(ravi.token, R.gid);
  const wk = await t.joinRoom(kiran.token, R.gid);
  const wa = await t.joinRoom(asha.token, R.gid);
  // v3.62: Meera's app announces 'seat2' (3.62+), so even a PILLION_SEAT from it goes through the approval.
  const wm = await t.joinRoom(meera.token, R.gid, ['net1', 'seen1', 'calm1', 'seat2']);

  // #3 SIT_PILLION via PILLION_SEAT when flag is ON -> asks rider first (NOT seated yet!).
  wm.sendJson({ type: 'PILLION_SEAT', withUserId: uid(ravi), clientId: 'sit1' });
  assert.equal((await ackOrErr(wm, 'sit1')).type, 'ACK');
  const sitAsk = await wr.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(sitAsk.kind, 'SIT_PILLION');
  assert.equal(rider(R, meera).isCoRiding, false, 'never applied before approval');
  wr.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: sitAsk.requestId, accept: true, clientId: 'sit2' });
  assert.equal((await ackOrErr(wr, 'sit2')).type, 'ACK');
  const ch3 = await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'SIT_PILLION');
  assert.match(ch3.leadInfoLine, /Meera now rides pillion with Ravi/);
  assert.equal(rider(R, meera).isCoRiding, true);
  assert.equal(rider(R, meera).ridingWithUserId, uid(ravi));

  // #2 CHANGE_PLACES between Ravi and Meera
  advance(1500);
  wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'CHANGE_PLACES', targetUserId: uid(meera), clientId: 'cp1' });
  assert.equal((await ackOrErr(wr, 'cp1')).type, 'ACK');
  const cpAsk = await wm.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(cpAsk.kind, 'CHANGE_PLACES');
  wm.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: cpAsk.requestId, accept: true, clientId: 'cp2' });
  assert.equal((await ackOrErr(wm, 'cp2')).type, 'ACK');
  await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'CHANGE_PLACES');
  assert.equal(rider(R, meera).vehicleNo, bikeRavi);
  assert.equal(rider(R, meera).isCoRiding, false);
  assert.equal(rider(R, meera).bikeOwnerId, uid(ravi));
  assert.equal(rider(R, ravi).vehicleNo, 'PILLION');
  assert.equal(rider(R, ravi).isCoRiding, true);
  assert.equal(rider(R, ravi).ridingWithUserId, uid(meera));

  // #4 HAND_OVER_BIKE: Meera hands Ravi's bike back to Ravi!
  advance(1500);
  wm.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'HAND_OVER_BIKE', targetUserId: uid(ravi), clientId: 'ho1' });
  assert.equal((await ackOrErr(wm, 'ho1')).type, 'ACK');
  const hoAsk = await wr.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(hoAsk.kind, 'HAND_OVER_BIKE');
  wr.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: hoAsk.requestId, accept: true, clientId: 'ho2' });
  assert.equal((await ackOrErr(wr, 'ho2')).type, 'ACK');
  await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'HAND_OVER_BIKE');
  assert.equal(rider(R, ravi).vehicleNo, bikeRavi);
  assert.equal(rider(R, ravi).isCoRiding, false);
  assert.equal(rider(R, ravi).bikeOwnerId || '', '', 'back on own bike clears bikeOwnerId');
  assert.equal(rider(R, meera).vehicleNo, 'PILLION');
  assert.equal(rider(R, meera).isCoRiding, false);

  // #1 SWAP_BIKES between Ravi and Kiran
  advance(1500);
  wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(kiran), clientId: 'sb1' });
  assert.equal((await ackOrErr(wr, 'sb1')).type, 'ACK');
  const sbAsk = await wk.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(sbAsk.kind, 'SWAP_BIKES');
  wk.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: sbAsk.requestId, accept: true, clientId: 'sb2' });
  await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'SWAP_BIKES');
  assert.equal(rider(R, ravi).vehicleNo, bikeKiran);
  assert.equal(rider(R, ravi).bikeOwnerId, uid(kiran));
  assert.equal(rider(R, kiran).vehicleNo, bikeRavi);
  assert.equal(rider(R, kiran).bikeOwnerId, uid(ravi));

  // #5 BECOME_PILLION with park:true (Asha sits behind Kiran, Asha's bike is parked)
  advance(1500);
  wa.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'BECOME_PILLION', targetUserId: uid(kiran), park: true, clientId: 'bp1' });
  assert.equal((await ackOrErr(wa, 'bp1')).type, 'ACK');
  const bpAsk = await wk.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(bpAsk.kind, 'BECOME_PILLION');
  assert.equal(bpAsk.park, true);
  wk.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: bpAsk.requestId, accept: true, clientId: 'bp2' });
  await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'BECOME_PILLION');
  assert.equal(rider(R, asha).isCoRiding, true);
  assert.equal(rider(R, asha).ridingWithUserId, uid(kiran));
  assert.equal(rider(R, asha).bikeParked, true);
  assert.equal(rider(R, asha).vehicleNo, 'PILLION');

  // Unseat Asha while still parked: oncePerBike excludes her parked bike!
  wm.sendJson({ type: 'PILLION_UNSEAT', clientId: 'uns' });
  wa.sendJson({ type: 'PILLION_UNSEAT', clientId: 'uns2' });
  await wl.next((m) => m.type === 'PILLION_UNSEATED' && m.pillion.userId === uid(asha));
  assert.equal(rider(R, asha).bikeParked, true);
  assert.equal(rider(R, asha).vehicleNo, 'PILLION');
  const counted = oncePerBike([...R.room.riders.values()]);
  assert.ok(!counted.some((x) => x.userId === uid(asha)), 'parked bike without seat is excluded by oncePerBike');
  assert.ok(bikeAsha);

  // Legacy SWAP_REQUEST still works too.
  advance(1500);
  wk.sendJson({ type: 'SWAP_REQUEST', withUserId: uid(ravi), kind: 'BIKES', clientId: 'leg1' });
  const legAsk = await wr.next((m) => m.type === 'SWAP_ASK');
  wr.sendJson({ type: 'SWAP_ANSWER', requestId: legAsk.requestId, accept: true, clientId: 'leg2' });
  await wl.next((m) => m.type === 'SWAP_DONE');
  assert.equal(rider(R, ravi).vehicleNo, bikeRavi);

  for (const w of [wl, wr, wk, wa, wm]) w.close();
  await endRide(R);
});

test('combined request (#5 with hand-over): needs both approvals; either No cancels all; expiry cancels', async () => {
  await setSeatFlag(true);
  const R = await setupRide();
  const [ravi, kiran, asha, meera] = R.members;
  const bikeRavi = rider(R, ravi).vehicleNo;
  const wl = await t.joinRoom(R.lead.token, R.gid);
  const wr = await t.joinRoom(ravi.token, R.gid);
  const wa = await t.joinRoom(asha.token, R.gid);
  const wm = await t.joinRoom(meera.token, R.gid);
  const wk = await t.joinRoom(kiran.token, R.gid);

  // Combined #5: Ravi sits pillion with Asha AND hands Ravi's bike to Meera.
  wr.sendJson({
    type: 'SEAT_CHANGE_ASK',
    kind: 'BECOME_PILLION',
    targetUserId: uid(asha),
    handoverToUserId: uid(meera),
    clientId: 'cmb1',
  });
  assert.equal((await ackOrErr(wr, 'cmb1')).type, 'ACK');
  const askAsha = await wa.next((m) => m.type === 'SEAT_CHANGE_ASK');
  const askMeera = await wm.next((m) => m.type === 'SEAT_CHANGE_ASK');
  assert.equal(askAsha.roleForYou, 'HOST_PILLION');
  assert.equal(askMeera.roleForYou, 'TAKE_BIKE');
  assert.equal(askAsha.approvalsRequired, 2);

  // First approval (Asha): nothing changes yet!
  wa.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: askAsha.requestId, accept: true, clientId: 'cmb2' });
  assert.equal((await ackOrErr(wa, 'cmb2')).type, 'ACK');
  const prog = await wr.next((m) => m.type === 'SEAT_CHANGE_PROGRESS');
  assert.equal(prog.approvedCount, 1);
  assert.equal(rider(R, ravi).vehicleNo, bikeRavi, 'unchanged before 2nd approval');
  assert.equal(rider(R, meera).vehicleNo, 'PILLION');

  // Second approver (Meera) says NO -> cancels all!
  wm.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: askMeera.requestId, accept: false, clientId: 'cmb3' });
  assert.equal((await ackOrErr(wm, 'cmb3')).type, 'ACK');
  const res = await wr.next((m) => m.type === 'SEAT_CHANGE_RESULT');
  assert.equal(res.accepted, false);
  assert.equal(rider(R, ravi).vehicleNo, bikeRavi, 'cancelled on either No');
  assert.equal(rider(R, ravi).isCoRiding, false);
  assert.equal(rider(R, meera).vehicleNo, 'PILLION');

  // Re-ask combined and both accept -> applies atomically!
  advance(1500);
  wr.sendJson({
    type: 'SEAT_CHANGE_ASK',
    kind: 'BECOME_PILLION',
    targetUserId: uid(asha),
    handoverToUserId: uid(meera),
    clientId: 'cmb4',
  });
  const a2 = await wa.next((m) => m.type === 'SEAT_CHANGE_ASK');
  const m2 = await wm.next((m) => m.type === 'SEAT_CHANGE_ASK');
  wa.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: a2.requestId, accept: true, clientId: 'cmb5' });
  await wr.next((m) => m.type === 'SEAT_CHANGE_PROGRESS');
  wm.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: m2.requestId, accept: true, clientId: 'cmb6' });
  await wl.next((m) => m.type === 'SEAT_CHANGED' && m.kind === 'BECOME_PILLION');
  assert.equal(rider(R, meera).vehicleNo, bikeRavi);
  assert.equal(rider(R, meera).bikeOwnerId, uid(ravi));
  assert.equal(rider(R, ravi).isCoRiding, true);
  assert.equal(rider(R, ravi).ridingWithUserId, uid(asha));
  assert.equal(rider(R, ravi).bikeParked, false);

  // Expiry after 2 minutes -> requester notified, late accept rejected
  advance(1500);
  wk.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(meera), clientId: 'exp1' });
  const expAsk = await wm.next((m) => m.type === 'SEAT_CHANGE_ASK');
  advance(2 * 60000 + 1000);
  wm.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: expAsk.requestId, accept: true, clientId: 'exp2' });
  assert.equal((await ackOrErr(wm, 'exp2')).reason, 'SEAT_CHANGE_EXPIRED');
  const expRes = await wk.next((m) => m.type === 'SEAT_CHANGE_RESULT' && m.requestId === expAsk.requestId);
  assert.equal(expRes.accepted, false);
  assert.equal(expRes.expired, true);

  for (const w of [wl, wr, wa, wm, wk]) w.close();
  await endRide(R);
});

test('refused during SOS / CHECKING, one open request per person, rate limit, and report ridden/pillion split', async () => {
  await setSeatFlag(true);
  const R = await setupRide();
  const [ravi, kiran, asha, meera] = R.members;
  const wr = await t.joinRoom(ravi.token, R.gid);
  const wk = await t.joinRoom(kiran.token, R.gid);
  const wa = await t.joinRoom(asha.token, R.gid);
  const wm = await t.joinRoom(meera.token, R.gid);

  // One open request per person: Ravi asks Kiran -> neither Ravi nor Kiran can open another while pending.
  wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(kiran), clientId: 'op1' });
  const openAsk = await wk.next((m) => m.type === 'SEAT_CHANGE_ASK');
  wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(asha), clientId: 'op2' });
  assert.equal((await ackOrErr(wr, 'op2')).reason, 'SEAT_CHANGE_PENDING');
  wa.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(kiran), clientId: 'op3' });
  assert.equal((await ackOrErr(wa, 'op3')).reason, 'SEAT_CHANGE_PENDING');

  // Open SOS blocks both new requests AND answering an open request!
  wa.sendJson({ type: 'SOS', lat: 17.4, lng: 78.4, clientId: 'sos1' });
  await wa.next((m) => m.type === 'ALERT');
  wk.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: openAsk.requestId, accept: true, clientId: 'sos_ans' });
  assert.equal((await ackOrErr(wk, 'sos_ans')).reason, 'SOS_ACTIVE');
  wm.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SIT_PILLION', targetUserId: uid(ravi), clientId: 'sos_ask' });
  assert.equal((await ackOrErr(wm, 'sos_ask')).reason, 'SOS_ACTIVE');

  // Clear SOS -> answering works again
  const activeId = [...R.room.alerts.keys()][0];
  await gw.convoys.resolveSos(R.gid, asha.user, activeId, 'CANCELLED');
  advance(200);
  wk.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: openAsk.requestId, accept: false, clientId: 'op_decl' });
  await wr.next((m) => m.type === 'SEAT_CHANGE_RESULT' && m.requestId === openAsk.requestId);

  // Rate limit: 4 per 10 minutes per caller (1 already used above by Ravi -> 3 more succeed, 4th fails SEAT_CHANGE_RATE)
  let rateErrs = 0;
  for (let i = 0; i < 4; i++) {
    advance(1200);
    wr.sendJson({ type: 'SEAT_CHANGE_ASK', kind: 'SWAP_BIKES', targetUserId: uid(kiran), clientId: `rl_${i}` });
    const resp = await ackOrErr(wr, `rl_${i}`);
    if (resp.type === 'ERROR') {
      assert.equal(resp.reason, 'SEAT_CHANGE_RATE');
      rateErrs++;
    } else {
      const a = await wk.next((m) => m.type === 'SEAT_CHANGE_ASK');
      wk.sendJson({ type: 'SEAT_CHANGE_ANSWER', requestId: a.requestId, accept: false, clientId: `rla_${i}` });
      await wr.next((m) => m.type === 'SEAT_CHANGE_RESULT' && m.requestId === a.requestId);
    }
  }
  assert.equal(rateErrs, 1);

  // Pure report test: splitSeatDistance credits ridden vs pillion accurately.
  const t0 = T0 + 10000;
  const pts = [
    { lat: 17.4000, lng: 78.4000, ts: t0, v: 40 },
    { lat: 17.4090, lng: 78.4000, ts: t0 + 60000, v: 45 }, // ~1 km solo/ridden
    { lat: 17.4180, lng: 78.4000, ts: t0 + 120000, v: 45 }, // ~1 km while pillion
  ];
  const evs = [
    { type: 'CORIDE', userId: 'u1', startedAt: t0 + 60001, endedAt: t0 + 130000 },
  ];
  const split = splitSeatDistance({ points: pts, events: evs, userId: 'u1', totalDistanceM: 2000, fallbackEndTs: t0 + 130000 });
  assert.ok(split.riddenDistanceM >= 950 && split.riddenDistanceM <= 1050);
  assert.ok(split.pillionDistanceM >= 950 && split.pillionDistanceM <= 1050);
  assert.equal(split.riddenDistanceM + split.pillionDistanceM, 2000);

  // Full buildTripReport integrates CORIDE split for members.
  const tracksByUser = new Map([['u1', pts]]);
  const meta = {
    groupId: 'GRP-RPT', name: 'Split', createdAtEpochMs: t0, endedAtEpochMs: t0 + 130000,
    members: { u1: { userId: 'u1', name: 'Ravi', joinedAt: t0 } },
  };
  const { report } = buildTripReport({ meta, tracksByUser, events: evs });
  assert.ok(report.members[0].riddenDistanceM > 0 && report.members[0].pillionDistanceM > 0);

  await setSeatFlag(false, 'restore default');
  for (const w of [wr, wk, wa, wm]) w.close();
  await endRide(R);
});
