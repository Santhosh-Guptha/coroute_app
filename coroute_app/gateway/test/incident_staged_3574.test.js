'use strict';
/**
 * v3.57.4 possible incident, staged and corroborated (src/timeline.js _maybeOpenIncident, src/config.js incidentAskS ...):
 * a phone that still reports -> the rider is asked first (INCIDENT_CHECK); the lead only after 90 s without an answer;
 * a phone that went silent after the hard stop -> the lead at once when others report from near there, after 10 min on a
 * stretch where nobody reports (dead zone). Defaults are used (no env overrides); time is simulated.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');

const T0 = Date.now();
mock.timers.enable({ apis: ['Date'], now: T0 });
const { boot } = require('./_helpers');

let t;
let clock = T0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); mock.timers.reset(); });

const latAt = (km) => 17 + km / 111.195;
const at = (ms) => { clock = ms; mock.timers.setTime(ms); };
const later = (ms) => at(clock + ms);

async function ride(tag) {
  const users = [];
  for (const n of ['Lead', 'Asha', 'Bala', 'Chitra']) users.push(await t.register(`${n} ${tag}`, `${n.toLowerCase()}.${tag}@coroute.test`));
  const [lead, A, B, C] = users;
  const c = (await t.api('POST', '/convoys', { name: `Staged ${tag}`, start: { lat: latAt(0), lng: 78.4, name: 'Start' }, destination: 'End', destLat: latAt(300), destLng: 78.4 }, lead.token)).json;
  for (const u of [A, B, C]) assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, u.token)).status, 200);
  const room = await t.gw.convoys.getRoom(c.groupId);
  const fix = async (u, km, kmh, extra = {}) => {
    t.gw.convoys.patchRider(room, u.user.userId, { lat: latAt(km), lng: 78.4, speedKmh: kmh, ...extra }, { emit: false });
    await t.gw.timeline.idle();
  };
  const tick = async () => { await t.gw.timeline.tick(); await t.gw.timeline.idle(); };
  const open = async (type, uid) => (await t.gw.repo.listOpenEvents(c.groupId)).filter((e) => e.type === type && (!uid || e.userId === uid));
  const events = async (type, uid) => (await t.gw.repo.listEvents(c.groupId)).filter((e) => e.type === type && (!uid || e.userId === uid));
  /** The others ride on at 50 km/h, [gapKm] ahead of km, reporting now. */
  const others = async (km) => { await fix(lead, km + 2, 50); await fix(B, km + 1.5, 50); await fix(C, km + 1, 50); };
  return { c, room, lead, A, B, C, fix, tick, open, events, others };
}

test('phone still reporting: the rider is asked first; I\'m OK closes it and the lead never hears', async () => {
  const r = await ride('ask');
  at(T0 + 60000);
  await r.others(10);
  await r.fix(r.A, 10, 60);
  later(5000);
  await r.fix(r.A, 10.05, 0);
  for (let i = 0; i < 12; i++) { later(10000); await r.others(10 + i); await r.fix(r.A, 10.05, 0); }
  later(6000); await r.fix(r.A, 10.05, 0); // 126 s after the stop
  const [ask] = await r.open('INCIDENT_CHECK', r.A.user.userId);
  assert.ok(ask, 'the rider is asked');
  assert.deepEqual(ask.data.notify, [], 'nobody else is told at this stage');
  assert.equal((await r.events('POSSIBLE_INCIDENT')).length, 0);
  const out = await t.gw.timeline.checkIn(r.c.groupId, { userId: r.A.user.userId, name: 'Asha' }, { result: 'OK' });
  await t.gw.timeline.idle();
  assert.ok(out.closed >= 1);
  later(200000); await r.fix(r.A, 10.05, 0); await r.tick();
  assert.equal((await r.events('POSSIBLE_INCIDENT')).length, 0, 'answered: the lead is never paged for this stop');
});

test('phone still reporting, no answer for 90 s: possible incident for the lead (reason HARD_STOP, asked)', async () => {
  const r = await ride('noanswer');
  at(T0 + 3600000);
  await r.others(40);
  await r.fix(r.A, 40, 70);
  later(4000);
  await r.fix(r.A, 40.04, 0);
  for (let i = 0; i < 13; i++) { later(10000); await r.others(41 + i); await r.fix(r.A, 40.04, 0); }
  assert.equal((await r.open('INCIDENT_CHECK', r.A.user.userId)).length, 1);
  for (let i = 0; i < 8; i++) { later(10000); await r.others(55 + i); await r.fix(r.A, 40.04, 0); }
  assert.equal((await r.open('INCIDENT_CHECK')).length, 0, 'the question is closed');
  const [check] = await r.events('INCIDENT_CHECK', r.A.user.userId);
  assert.equal(check.data.result, 'NO_ANSWER');
  const [inc] = await r.open('POSSIBLE_INCIDENT', r.A.user.userId);
  assert.ok(inc);
  assert.equal(inc.data.reason, 'HARD_STOP');
  assert.equal(inc.data.asked, true);
  assert.ok(inc.data.notify.includes(r.lead.user.userId));
});

test('asked, then the rider walks off with the phone: the question goes away, nobody is paged', async () => {
  const r = await ride('walk');
  at(T0 + 2 * 3600000);
  await r.others(80);
  await r.fix(r.A, 80, 60);
  later(5000);
  await r.fix(r.A, 80.05, 0);
  for (let i = 0; i < 13; i++) { later(10000); await r.others(81 + i); await r.fix(r.A, 80.05, 0); }
  assert.equal((await r.open('INCIDENT_CHECK')).length, 1);
  later(10000); await r.fix(r.A, 80.11, 4); // 60 m away, walking
  assert.equal((await r.open('INCIDENT_CHECK')).length, 0);
  for (let i = 0; i < 12; i++) { later(10000); await r.fix(r.A, 80.11, 0); }
  await r.tick();
  assert.equal((await r.events('POSSIBLE_INCIDENT')).length, 0);
});

test('phone silent after the hard stop, others report from near there: the lead is told at once, honestly', async () => {
  const r = await ride('silent');
  at(T0 + 3 * 3600000);
  await r.others(120);
  await r.fix(r.A, 120, 80);
  later(4000);
  await r.fix(r.A, 120.05, 3); // last update ever
  later(60000); await r.others(120.5); await r.tick();
  assert.equal((await r.events('POSSIBLE_INCIDENT')).length, 0, 'not before the still time');
  later(62000); await r.others(121); await r.tick();
  const [inc] = await r.open('POSSIBLE_INCIDENT', r.A.user.userId);
  assert.ok(inc, 'opened without an ask stage: nobody can answer on a dead phone');
  assert.equal(inc.data.reason, 'SILENT_AFTER_STOP');
  assert.equal(inc.data.deadZone, undefined);
  assert.ok(inc.data.silentS >= 120);
  assert.equal((await r.events('INCIDENT_CHECK')).length, 0);
});

test('phone silent and nobody reports from near there (dead zone): waits 10 min, then says so', async () => {
  const r = await ride('deadzone');
  at(T0 + 4 * 3600000);
  await r.others(160);
  await r.fix(r.A, 160, 80);
  later(4000);
  await r.fix(r.A, 160.05, 3);
  for (let i = 1; i <= 9; i++) { later(60000); await r.others(160 + i * 20); await r.tick(); } // the others are 20+ km on
  assert.equal((await r.events('POSSIBLE_INCIDENT')).length, 0, '9 min: probably just no coverage');
  later(65000); await r.others(400); await r.tick();
  const [inc] = await r.open('POSSIBLE_INCIDENT', r.A.user.userId);
  assert.ok(inc, 'a crash inside a dead zone still reaches the lead');
  assert.equal(inc.data.reason, 'SILENT_AFTER_STOP');
  assert.equal(inc.data.deadZone, true);
});

test('never while the ride is paused', async () => {
  const r = await ride('paused');
  at(T0 + 5 * 3600000);
  await r.others(200);
  await r.fix(r.A, 200, 60);
  later(4000);
  await r.fix(r.A, 200.04, 0);
  assert.equal((await t.api('POST', `/convoys/${r.c.groupId}/status`, { status: 'PAUSED' }, r.lead.token)).status, 200);
  for (let i = 0; i < 30; i++) { later(10000); await r.fix(r.A, 200.04, 0); }
  await r.tick();
  assert.equal((await r.events('INCIDENT_CHECK')).length + (await r.events('POSSIBLE_INCIDENT')).length, 0);
});
