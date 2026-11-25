'use strict';
/**
 * v3.64 field fix (5-rider ride 2026-11-21): no "rider stopped" alerts when everyone stopped together; pause / resume
 * quiet the stop-type alerts; riders who rode on while the group stopped get GROUP_STOPPED (not "separated").
 * Time is simulated (Date is mocked); telemetry through ConvoyManager.patchRider.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');

const T0 = Date.now();
mock.timers.enable({ apis: ['Date'], now: T0 });
const { boot } = require('./_helpers');
const { GroupStopRule, RideAlertGate, RESUME_GRACE_MS } = require('../src/group_stop');

let t;
let clock = T0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); mock.timers.reset(); });

const latAt = (km) => 17 + km / 111.195;
const at = (ms) => { clock = ms; mock.timers.setTime(ms); };
const later = (ms) => at(clock + ms);

test('pure rule: 4 of 5 parked within 300 m for 60 s = group stopped; far moving rider listed; quiet while paused and in the grace', () => {
  const rule = new GroupStopRule();
  const now = 1_000_000;
  const riders = (t0, eKm = 5) => [
    { userId: 'a', lat: latAt(10), lng: 78.4, speedKmh: 0, lastSeenEpochMs: t0 },
    { userId: 'b', lat: latAt(10.05), lng: 78.4, speedKmh: 2, lastSeenEpochMs: t0 },
    { userId: 'c', lat: latAt(10.1), lng: 78.4, speedKmh: 0, lastSeenEpochMs: t0 },
    { userId: 'd', lat: latAt(10), lng: 78.401, speedKmh: 1, lastSeenEpochMs: t0 - 300000 }, // quiet, parked with them
    { userId: 'e', lat: latAt(10 + eKm), lng: 78.4, speedKmh: 45, lastSeenEpochMs: t0 },
  ];
  assert.equal(rule.update(riders(now), now).stopped, false, 'not before the hold time');
  assert.equal(rule.update(riders(now + 61000), now + 61000).stopped, true);
  assert.deepEqual([...rule.members].sort(), ['a', 'b', 'c', 'd']);
  assert.deepEqual(rule.farMoving, ['e']);
  assert.equal(rule.isMember('e'), false);
  // Two riders leave: still stopped (50 % keep share) ...
  const two = riders(now + 70000).map((r) => (r.userId === 'a' || r.userId === 'b' ? { ...r, lat: latAt(12), speedKmh: 40 } : r));
  assert.equal(rule.update(two, now + 70000).stopped, true);
  // ... everybody rides on for 20 s: the group stop ends.
  const gone = riders(now + 80000).map((r) => ({ ...r, lat: latAt(14), speedKmh: 40, lastSeenEpochMs: now + 80000 }));
  rule.update(gone, now + 80000);
  assert.equal(rule.update(gone, now + 101000).stopped, false);

  const gate = new RideAlertGate();
  gate.observe('STARTED', [], now);
  assert.equal(gate.quietAbout('x', now), false);
  gate.observe('PAUSED', [], now + 1000);
  assert.equal(gate.quietAbout('x', now + 1000), true);
  gate.observe('STARTED', [], now + 2000);
  assert.equal(gate.quietAbout('x', now + 2000 + RESUME_GRACE_MS - 1), true, 'grace after resume');
  assert.equal(gate.quietAbout('x', now + 2000 + RESUME_GRACE_MS + 1), false);
});

async function ride(tag) {
  const names = ['Lead', 'Asha', 'Bala', 'Chitra', 'Esha'];
  const users = [];
  for (const n of names) users.push(await t.register(`${n} ${tag}`, `${n.toLowerCase()}.${tag}@coroute.test`));
  const [lead, ...others] = users;
  const c = (await t.api('POST', '/convoys', {
    name: `Group stop ${tag}`, start: { lat: latAt(0), lng: 78.4, name: 'Start' }, destination: 'End', destLat: latAt(100), destLng: 78.4,
  }, lead.token)).json;
  for (const u of others) assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, u.token)).status, 200);
  const room = await t.gw.convoys.getRoom(c.groupId);
  const fix = async (u, km, kmh) => {
    t.gw.convoys.patchRider(room, u.user.userId, { lat: latAt(km), lng: 78.4, speedKmh: kmh }, { emit: false });
    await t.gw.timeline.idle();
  };
  const events = async (type, uid) => (await t.gw.repo.listEvents(c.groupId)).filter((e) => e.type === type && (!uid || e.userId === uid));
  const open = async (type, uid) => (await t.gw.repo.listOpenEvents(c.groupId)).filter((e) => e.type === type && (!uid || e.userId === uid));
  return { c, room, lead, A: others[0], B: others[1], C: others[2], E: others[3], fix, events, open };
}

test('everyone stopped together: STOPPED kept for the report but marked groupStop; Esha who rode on gets GROUP_STOPPED, her separation says groupStopped', async () => {
  const r = await ride('gs');
  at(T0 + 3600000);
  const parked = [r.lead, r.A, r.B, r.C];
  for (let i = 0; i <= 12; i++) {
    for (const [k, u] of parked.entries()) await r.fix(u, 10 + k * 0.03, 0);
    await r.fix(r.E, 10 + 2 + i * 0.3, 45);
    later(20000);
  }
  const stopped = await r.events('STOPPED');
  assert.ok(stopped.length >= 3, `stops recorded (${stopped.length})`);
  assert.ok(stopped.every((e) => e.data.groupStop === true), 'every stop is marked as a group stop');
  for (const u of parked) assert.equal((await r.open('SEPARATED', u.user.userId)).length, 0, 'no separation for riders with the group');
  const gsEv = await r.events('GROUP_STOPPED');
  assert.equal(gsEv.length, 1, 'once per episode');
  assert.deepEqual(gsEv[0].data.notify, [r.E.user.userId]);
  const [sep] = await r.open('SEPARATED', r.E.user.userId);
  assert.ok(sep, 'the rider who rode on is separated');
  assert.equal(sep.data.groupStopped, true);
});

test('pause closes separations and marks open stops; nothing opens while paused or in the 3 min after Resume; then the normal rules apply', async () => {
  const r = await ride('pr');
  at(T0 + 2 * 3600000);
  // Spread out while riding: Esha 5 km ahead -> separated.
  for (let i = 0; i < 5; i++) {
    for (const [k, u] of [r.lead, r.A, r.B, r.C].entries()) await r.fix(u, 1 + i * 0.4 + k * 0.05, 40);
    await r.fix(r.E, 6 + i * 0.4, 40);
    later(20000);
  }
  assert.equal((await r.open('SEPARATED', r.E.user.userId)).length, 1);
  assert.equal((await t.api('POST', `/convoys/${r.c.groupId}/status`, { status: 'PAUSED' }, r.lead.token)).status, 200);
  await t.gw.timeline.idle();
  assert.equal((await r.open('SEPARATED')).length, 0, 'pause closes separations');
  const [closed] = await r.events('SEPARATED', r.E.user.userId);
  assert.equal(closed.data.result, 'PAUSED');
  // Paused: everyone parks for 4 min, Esha still far: nothing opens.
  for (let i = 0; i < 12; i++) {
    for (const [k, u] of [r.lead, r.A, r.B, r.C].entries()) await r.fix(u, 3 + k * 0.05, 0);
    await r.fix(r.E, 8, 0);
    later(20000);
  }
  assert.equal((await r.open('SEPARATED')).length, 0);
  assert.equal((await r.open('STOPPED')).length, 0);
  assert.equal((await t.api('POST', `/convoys/${r.c.groupId}/status`, { status: 'STARTED' }, r.lead.token)).status, 200);
  await t.gw.timeline.idle();
  // Grace: the group rides, Esha stays parked 5 km away: nothing for 3 min ...
  for (let i = 0; i < 8; i++) {
    for (const [k, u] of [r.lead, r.A, r.B, r.C].entries()) await r.fix(u, 3 + i * 0.1 + k * 0.05, 30);
    await r.fix(r.E, 8, 0);
    later(20000);
  }
  assert.equal((await r.open('SEPARATED', r.E.user.userId)).length, 0, 'still in the grace');
  // ... after it, the normal rules apply to the rider still away.
  for (let i = 0; i < 6; i++) {
    for (const [k, u] of [r.lead, r.A, r.B, r.C].entries()) await r.fix(u, 4 + i * 0.1 + k * 0.05, 30);
    await r.fix(r.E, 9, 0);
    later(20000);
  }
  assert.equal((await r.open('SEPARATED', r.E.user.userId)).length, 1, 'separated after the grace');
});

test('the group SOS push carries a stable eventId per alert (cross-node de-dup)', () => {
  const src = require('fs').readFileSync(require('path').join(__dirname, '..', 'src', 'convoys.js'), 'utf8');
  assert.match(src, /eventId: `SOS:\$\{a\.alertId\}:\$\{raised \? 'R' : 'C'\}`/);
});
