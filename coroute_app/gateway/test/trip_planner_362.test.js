'use strict';
/**
 * v3.62 end-to-end trip planner (src/itinerary.js pure rules, src/trip_planner.js storage + owners,
 * src/trip_planner_routes.js, trip_plans.js "each ride day is its own live ride"; docs/trip_plans_api_v364.md).
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const U = require('../src/usernames');
const IT = require('../src/itinerary');
const { CATALOGUE } = require('../src/push_catalogue');
const { CATALOG } = require('../src/feature_flags');
const TEMPLATES = require('../src/trip_templates.json');

const NEW = { 'X-CoRoute-Build': '10037' };
const HOUR = 3600000;
const DAY = 24 * HOUR;
const BASE = Date.UTC(2026, 10, 19, 6, 0); // Thu 19 Nov 2026 11:30 IST
let t; let n = 0; let pushes = []; const clock = { t: BASE };

beforeEach(() => { clock.t = BASE; pushes = []; });
before(async () => {
  t = await boot();
  const capture = { notifyUsers: async (ids, msg) => { pushes.push({ ids, msg }); return { sent: ids.length }; } };
  t.gw.convoys.tripPlans.pushOf = () => capture;
  t.gw.convoys.tripPlans.clock = () => clock.t;
  t.gw.convoys.tripPlanner.pushOf = () => capture;
  for (const f of ['crews', 'communityRides', 'clubRidesV2', 'tripPlanner']) await t.gw.featureFlags.set(f, true, { reason: 'test' });
  const cr = t.gw.convoys.clubRides;
  cr.factsOf = async () => ({ level: 2, km: 5000, rides: 20, badges: {}, bikeType: '', bikeCc: 0 });
  cr.clubLevelOf = async () => 1;
});
after(async () => { await t.gw.shutdown(); });

const reg = async (tag) => {
  n++;
  const r = await t.register(`${tag} Rider${n}`, `planner${n}.${tag.toLowerCase()}@coroute.test`);
  const u = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: u.username };
};
const api = (m, p, body, who) => t.api(m, p, body, who.token, NEW);
const sent = (type) => pushes.filter((p) => p.msg.type === type);
const P1 = { lat: 17.0, lng: 81.78 }, P2 = { lat: 17.3, lng: 81.9 }, STAY = { lat: 18.33, lng: 82.87 }, P3 = { lat: 18.0, lng: 82.5 };

function days(startDate) {
  return {
    startDate,
    days: [
      {
        kind: 'RIDE', title: 'Rajahmundry to Araku', start: { name: 'Rajahmundry stay', point: P1, at: '06:00' },
        stops: [
          { id: 'fuel1', kind: 'FUEL', name: 'Fuel at Gokavaram', point: P2, at: '07:00', km: 45, waitMin: 10 },
          { id: 'food1', kind: 'FOOD', name: 'Breakfast, Rampachodavaram', at: '08:15', km: 80, waitMin: 40, note: 'Veg and non-veg' },
          { id: 'view1', kind: 'SIGHT', name: 'Maredumilli viewpoint', point: P3, at: '10:00', km: 120 },
          { id: 'reg1', kind: 'REGROUP', name: 'Regroup at the ghat foot', point: P3, at: '11:15', km: 150 },
          { id: 'stay1', kind: 'STAY', name: 'Stay: Araku town', point: STAY, at: '15:30', km: 220 },
        ],
        stay: { area: 'Araku town', name: 'Haritha Valley Resort', point: STAY, checkIn: '16:00', note: 'Parking inside the gate', costEstimate: 1400 },
        planB: { decideBy: '20:00', note: 'Via Paderu, no ghat after 4 pm', stops: [{ id: 'pb1', kind: 'FOOD', name: 'Breakfast, Jaddangi', at: '08:45', km: 95 }] },
      },
      { kind: 'REST', title: 'Rest day at Araku', stops: [], stay: { area: 'Araku town' } },
      { kind: 'RIDE', title: 'Araku to Vizag', start: { name: 'Araku town', point: STAY, at: '07:00' }, stops: [{ id: 'f3', kind: 'FUEL', name: 'Fuel', point: P3, at: '08:00', km: 30 }] },
    ],
  };
}

// ------------------------------------------------------------------ pure
test('pure: limits, Plan B keeps regroups, redaction, diff, readiness, rider days, day route, local time', () => {
  const it = IT.cleanItinerary(days('2026-11-22'));
  assert.equal(it.days.length, 3);
  assert.deepEqual(it.days.map((d) => d.n), [1, 2, 3]);
  assert.ok(it.days[0].planB.stops.some((s) => s.kind === 'REGROUP'), 'Plan B never drops a regroup');
  assert.equal(it.days[1].planB, null, 'no Plan B on a rest day');
  assert.throws(() => IT.cleanItinerary({ days: Array.from({ length: 15 }, () => ({ kind: 'REST' })) }), (e) => e.reason === 'TOO_MANY_DAYS');
  assert.throws(() => IT.cleanItinerary({ days: [{ stops: Array.from({ length: 13 }, (_, i) => ({ name: `S${i}` })) }] }), (e) => e.reason === 'TOO_MANY_STOPS');
  for (const bad of ['Pay the host 500 advance', 'call 98765 43210', 'www.example.com']) {
    assert.throws(() => IT.cleanItinerary({ days: [{ stops: [{ name: bad }] }] }), (e) => e.status === 422, bad);
  }
  // Carry list: 40 items, categories.
  const carry = IT.cleanCarry(Array.from({ length: 40 }, (_, i) => ({ text: `Item ${i}`, category: i % 2 ? 'gear' : 'nope', required: i < 3 })));
  assert.equal(carry.length, 40);
  assert.equal(carry[0].category, 'other');
  assert.throws(() => IT.cleanCarry(Array.from({ length: 41 }, (_, i) => ({ text: `Item ${i}` }))));
  const r = IT.readiness(carry.slice(0, 5), { [carry[0].id]: true, [carry[4].id]: true });
  assert.deepEqual([r.requiredDone, r.requiredTotal, r.suggestedDone, r.suggestedTotal], [1, 3, 1, 2]);
  // Privacy: exact stay only for riders who are in.
  const out = IT.redact(it, false);
  assert.equal(JSON.stringify(out).includes('Haritha'), false);
  assert.equal(JSON.stringify(out).includes(String(STAY.lat)), false, 'no exact stay point');
  assert.equal(out.days[0].stay.area, 'Araku town');
  assert.equal(out.days[0].stay.exactHidden, true);
  assert.ok(JSON.stringify(IT.redact(it, true)).includes('Haritha'));
  // Diff: removed, moved time, day added, stay changed.
  const next = JSON.parse(JSON.stringify(it));
  next.days[0].stops = next.days[0].stops.filter((s) => s.id !== 'view1');
  next.days[0].stops.find((s) => s.id === 'food1').at = '08:45';
  next.days[2].stay = { area: 'Guntur area', name: '', checkIn: '', note: '', costEstimate: 0 };
  next.days.push(IT.cleanDay({ kind: 'RIDE', title: 'Optional loop' }, 4));
  const kinds = IT.diffItinerary(it, next).map((c) => c.kind);
  for (const k of ['stop_removed', 'time_changed', 'stay_changed', 'day_added']) assert.ok(kinds.includes(k), k);
  const food = IT.diffItinerary(it, next).find((c) => c.kind === 'time_changed');
  assert.deepEqual([food.from, food.to], ['8:15 am', '8:45 am']);
  // Rider days.
  assert.equal(IT.cleanRiderDays({ fromDay: 1, toDay: 3 }, it), null, 'all days = whole trip');
  assert.deepEqual(IT.cleanRiderDays({ fromDay: 1, toDay: 2, joinStopId: 'fuel1' }, it), { fromDay: 1, toDay: 2, joinStopId: 'fuel1', leaveStopId: 'end' });
  assert.throws(() => IT.cleanRiderDays({ fromDay: 3, toDay: 1 }, it));
  assert.throws(() => IT.cleanRiderDays({ fromDay: 1, toDay: 1, joinStopId: 'f3' }, it), (e) => e.reason === 'BAD_STOP');
  assert.deepEqual(IT.ridersPerDay(it, [{ days: null }, { days: { fromDay: 2, toDay: 3 } }]), [1, 2, 2]);
  // Day route: stay is the destination, stops in order, no stay stop in the middle.
  const route = IT.dayRoute(it, 1);
  assert.deepEqual([route.destination.lat, route.stops.length, route.start.name], [STAY.lat, 3, 'Rajahmundry stay']);
  assert.equal(IT.nextRideDay(it, 1), 3, 'the rest day is skipped');
  // IST: 6:00 on 22 Nov 2026 = 00:30 UTC.
  assert.equal(IT.localMs('2026-11-22', 0, '06:00', 'Asia/Kolkata'), Date.UTC(2026, 10, 22, 0, 30));
  assert.equal(IT.dateIn(Date.UTC(2026, 10, 21, 20, 0), 'Asia/Kolkata'), '2026-11-22');
});

test('catalogue, switch and templates: push types listed, switch on by default, every template carry id exists', () => {
  for (const ty of ['TRIP_PLAN_CHANGED', 'TRIP_PLAN_B']) assert.ok(CATALOGUE[ty], ty);
  const f = CATALOG.find((x) => x.id === 'tripPlanner');
  assert.ok(f && f.defaultOn === true && !f.locked);
  const ids = Object.keys(TEMPLATES.carry);
  for (const tp of TEMPLATES.templates) {
    for (const c of tp.carry) assert.ok(ids.includes(c), `${tp.id}: ${c}`);
    assert.ok(tp.days.length >= 1 && tp.days.length <= IT.LIMITS.DAYS_MAX);
    assert.ok(tp.carry.length <= IT.LIMITS.CARRY_MAX);
  }
  assert.deepEqual(TEMPLATES.templates.map((x) => x.id), ['blank', 'weekend_ghat', 'long_weekend', 'himalayan_week']);
});

// ------------------------------------------------------------------ personal trip: plan, publish, notices, days
test('trip owner: host plans and publishes; riders see the plan without the exact stay until going; change notice; carry ticks mirror', async () => {
  const h = await reg('Host'); const a = await reg('Going'); const m = await reg('Maybe'); const x = await reg('Stranger');
  const p = (await api('POST', '/convoys', { name: 'Araku long weekend', startMode: 'later', scheduledAt: clock.t + 3 * DAY, start: { ...P1, name: 'Rajahmundry' }, destination: { ...STAY, name: 'Araku' } }, h)).json;
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going', code: p.joinCode }, a);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'maybe', code: p.joinCode }, m);
  const B = `/planner/trip/${p.tripId}/${p.tripId}`;
  assert.equal((await api('GET', B, null, x)).status, 404, 'strangers see nothing');
  const tm = await api('GET', '/trip-templates', null, h);
  assert.equal(tm.status, 200);
  assert.equal(tm.json.templates.length, 4);

  const startDate = IT.dateIn(clock.t + 3 * DAY, 'Asia/Kolkata');
  const carry = [{ id: 'helmet', text: 'Full-face helmet (ISI)', category: 'gear', required: true }, { id: 'licence', text: 'Licence', category: 'docs', required: true }, { id: 'knees', text: 'Knee guards', category: 'gear' }];
  const save = await api('PUT', B, { itinerary: days(startDate), carry, luggage: { saddleL: 20, tankL: 10, backpack: 'small', note: 'About 15 kg in all' }, someDays: true }, h);
  assert.equal(save.status, 200, JSON.stringify(save.json));
  assert.equal(save.json.planner.me.canEdit, true);
  assert.equal(save.json.planner.draftChanged, true);
  assert.equal((await api('PUT', B, { carry }, a)).status, 403, 'riders never edit');
  // Before publish riders see no days.
  assert.equal((await api('GET', B, null, a)).json.planner.itinerary, null);
  const pub = await api('POST', `${B}/publish`, {}, h);
  assert.equal(pub.status, 200, JSON.stringify(pub.json));
  assert.equal(pub.json.told, 0, 'the first publish is silent');
  // The trip's time follows Day 1's start (06:00 local).
  const trip = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  assert.equal(trip.scheduledAt, IT.localMs(startDate, 0, '06:00', 'Asia/Kolkata'));
  assert.deepEqual([trip.days.count, trip.days.nextDay, trip.days.rideDays], [3, 1, 2]);
  assert.equal(trip.checklist.length, 3, 'carry list mirrored into the trip checklist');
  assert.equal(trip.checklist[0].category, 'gear');

  const ga = (await api('GET', B, null, a)).json.planner;
  assert.equal(ga.me.role, 'rider');
  assert.ok(JSON.stringify(ga.itinerary).includes('Haritha'), 'going rider sees the exact stay');
  assert.equal(ga.riders, undefined, 'riders never see other riders\' readiness');
  const gm = (await api('GET', B, null, m)).json.planner;
  assert.equal(gm.me.role, 'interested');
  assert.equal(JSON.stringify(gm).includes('Haritha'), false, 'maybe rider sees the area only');
  assert.equal(gm.luggage.saddleL, 20, 'luggage shown before joining');

  // Ticks: stored and mirrored to the trip member (reminders name the open required items).
  const ck = await api('PUT', `${B}/checks`, { checks: { helmet: true, nope: true } }, a);
  assert.deepEqual(ck.json.myChecks, { helmet: true });
  assert.deepEqual(ck.json.ready.requiredOpen, ['Licence']);
  const member = await t.gw.convoys.tripPlans.member(p.tripId, a.userId);
  assert.deepEqual(member.checks, { helmet: true });
  const hv = (await api('GET', B, null, h)).json.planner;
  const ra = hv.riders.find((r) => r.userId === a.userId);
  assert.deepEqual([ra.ready.requiredDone, ra.ready.requiredTotal], [1, 2]);
  assert.equal(JSON.stringify(hv.riders).includes('licenceNo'), false);
  // Nudge (30 min gap).
  assert.equal((await api('POST', `${B}/nudge`, { userId: a.userId }, h)).json.sent, true);
  assert.equal((await api('POST', `${B}/nudge`, { userId: a.userId }, h)).status, 429);

  // Edit after publish: one notice to going + maybe riders with the changes.
  const it2 = days(startDate);
  it2.days[0].stops = it2.days[0].stops.filter((s) => s.id !== 'view1');
  it2.days[0].stops.find((s) => s.id === 'food1').at = '08:45';
  await api('PUT', B, { itinerary: it2 }, h);
  const pend = (await api('GET', B, null, h)).json.planner.pendingChanges.map((c) => c.kind);
  assert.deepEqual(pend.sort(), ['stop_removed', 'time_changed']);
  pushes = [];
  const pub2 = await api('POST', `${B}/publish`, { note: 'Viewpoint road is dug up; we eat a bit later instead.' }, h);
  assert.equal(pub2.json.told, 2);
  const notice = sent('TRIP_PLAN_CHANGED');
  assert.equal(notice.length, 1);
  assert.deepEqual(notice[0].ids.sort(), [a.userId, m.userId].sort());
  assert.equal(notice[0].msg.data.tripId, p.tripId);
  assert.equal(notice[0].msg.data.ownerKind, 'trip');
  assert.equal(JSON.stringify(notice[0].msg).includes('Haritha'), false, 'no exact stay in a push');
  const seen = (await api('GET', B, null, a)).json.planner;
  assert.equal(seen.changes.length, 2);
  assert.ok(seen.rev > seen.me.seenRev);
  assert.equal((await api('POST', `${B}/seen`, { rev: seen.publishedRev }, a)).json.seenRev, seen.publishedRev);

  // Plan B: host switches, the day's riders are told; riders cannot switch.
  assert.equal((await api('POST', `${B}/planb`, { day: 1, on: true }, a)).status, 403);
  pushes = [];
  const pb = await api('POST', `${B}/planb`, { day: 1, on: true }, h);
  assert.equal(pb.status, 200, JSON.stringify(pb.json));
  assert.equal(pb.json.planner.itinerary.days[0].planB.on, true);
  assert.deepEqual(sent('TRIP_PLAN_B')[0].ids, [a.userId]);
  assert.equal((await api('POST', `${B}/planb`, { day: 2, on: true }, h)).json.code, 'NO_PLAN_B');
  await api('POST', `${B}/planb`, { day: 1, on: false }, h);

  // Duplicate into a new trip: days and carry copied, no riders, no dates.
  const p2 = (await api('POST', '/convoys', { name: 'Araku again', startMode: 'later', scheduledAt: clock.t + 20 * DAY, start: { ...P1, name: 'Rajahmundry' }, destination: { ...STAY, name: 'Araku' } }, h)).json;
  const mine = (await api('GET', '/planner/mine', null, h)).json.trips;
  assert.ok(mine.some((d) => d.rideId === p.tripId && d.days === 3));
  const dup = await api('POST', `/planner/trip/${p2.tripId}/${p2.tripId}/duplicate`, { fromKind: 'trip', fromOwnerId: p.tripId, fromRideId: p.tripId }, h);
  assert.equal(dup.status, 200, JSON.stringify(dup.json));
  assert.equal(dup.json.planner.itinerary.days.length, 3);
  assert.equal(dup.json.planner.itinerary.startDate, '');
  assert.equal(dup.json.planner.carry.length, 3);
  assert.equal(dup.json.planner.itinerary.days[0].planB.on, false);
  assert.equal((await api('POST', `/planner/trip/${p2.tripId}/${p2.tripId}/duplicate`, { fromKind: 'trip', fromOwnerId: p.tripId, fromRideId: p.tripId }, a)).status, 404);
});

test('each ride day is its own live ride: Day 1 ends -> trip open for Day 3 (rest day skipped); partial riders hear only their days', async () => {
  const h = await reg('DayHost'); const a = await reg('AllDays'); const s = await reg('SomeDays');
  const p = (await api('POST', '/convoys', { name: 'Three day run', startMode: 'later', scheduledAt: clock.t + 3 * DAY, start: { ...P1, name: 'Rajahmundry' }, destination: { ...STAY, name: 'Araku' } }, h)).json;
  for (const r of [a, s]) await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going', code: p.joinCode }, r);
  const B = `/planner/trip/${p.tripId}/${p.tripId}`;
  const startDate = IT.dateIn(clock.t + 3 * DAY, 'Asia/Kolkata');
  await api('PUT', B, { itinerary: days(startDate), someDays: false }, h);
  await api('POST', `${B}/publish`, {}, h);
  // Join for some days is a host switch, off by default here.
  assert.equal((await api('PUT', `${B}/days`, { fromDay: 3, toDay: 3 }, s)).json.code, 'SOME_DAYS_OFF');
  await api('PUT', B, { someDays: true }, h);
  const sd = await api('PUT', `${B}/days`, { fromDay: 3, toDay: 3 }, s);
  assert.deepEqual([sd.status, sd.json.label], [200, 'Day 3']);
  const hv = (await api('GET', B, null, h)).json.planner;
  assert.deepEqual(hv.perDay, [2, 2, 3], 'the host and the all-days rider every day, the Day 3 rider on Day 3');
  assert.equal(hv.riders.find((r) => r.userId === s.userId).daysLabel, 'Day 3');

  // Start a rest day: refused. Start Day 1.
  assert.equal((await api('POST', `/trips/${p.tripId}/start`, { day: 2 }, h)).json.code, 'BAD_DAY');
  pushes = [];
  const st = await api('POST', `/trips/${p.tripId}/start`, {}, h);
  assert.equal(st.status, 200, JSON.stringify(st.json));
  assert.match(st.json.convoy.name || st.json.trip.name, /Day 1|Three day run/);
  const started = sent('TRIP_STARTED');
  assert.equal(started.length, 1);
  assert.deepEqual(started[0].ids, [a.userId], 'the Day 3 rider is not called for Day 1');
  const live = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  assert.equal(live.status, 'LIVE');
  assert.equal(live.days.currentDay, 1);

  // Day 1's ride ends: the trip waits for Day 3 at its start time.
  const groupId = st.json.convoy.groupId;
  const end = await t.api('POST', `/convoys/${groupId}/status`, { status: 'ENDED' }, h.token);
  assert.equal(end.status, 200, JSON.stringify(end.json));
  const back = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  assert.equal(back.status, 'PLANNED', 'the trip is still open after Day 1');
  assert.deepEqual([back.days.nextDay, back.days.ran], [3, [1]]);
  assert.equal(back.scheduledAt, IT.localMs(startDate, 2, '07:00', 'Asia/Kolkata'));
  assert.equal((await api('POST', `/trips/${p.tripId}/start`, { day: 1 }, h)).json.code, 'DAY_DONE');
  pushes = [];
  const st3 = await api('POST', `/trips/${p.tripId}/start`, {}, h);
  assert.equal(st3.status, 200, JSON.stringify(st3.json));
  assert.deepEqual(sent('TRIP_STARTED').flatMap((x) => x.ids).sort(), [a.userId, s.userId].sort());
  await t.api('POST', `/convoys/${st3.json.convoy.groupId}/status`, { status: 'ENDED' }, h.token);
  const done = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  assert.equal(done.status, 'ENDED', 'the last day ends the trip');
});

test('a ride day not started moves the trip on; switch off = one live ride as before', async () => {
  const h = await reg('LateHost');
  const p = (await api('POST', '/convoys', { name: 'Skip day', startMode: 'later', scheduledAt: clock.t + 2 * DAY, start: { ...P1, name: 'Rajahmundry' }, destination: { ...STAY, name: 'Araku' } }, h)).json;
  const B = `/planner/trip/${p.tripId}/${p.tripId}`;
  const startDate = IT.dateIn(clock.t + 2 * DAY, 'Asia/Kolkata');
  await api('PUT', B, { itinerary: days(startDate) }, h);
  await api('POST', `${B}/publish`, {}, h);
  clock.t = IT.localMs(startDate, 0, '06:00', 'Asia/Kolkata') + 24 * HOUR + 30 * 60000;
  await t.gw.convoys.tripPlans.tick();
  const tr = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  assert.deepEqual([tr.status, tr.days.nextDay], ['PLANNED', 3]);
  // Switch off: planner routes 404, Start ignores the days.
  await t.gw.featureFlags.set('tripPlanner', false, { reason: 'test' });
  try {
    assert.equal((await api('GET', B, null, h)).json.code, 'FEATURE_OFF');
    const tr2 = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
    assert.equal(tr2.days, undefined);
  } finally { await t.gw.featureFlags.set('tripPlanner', true, { reason: 'test' }); }
});

// ------------------------------------------------------------------ club ride owner
test('club owner: club managers plan, riders let in see the exact stay, askers are interested, members preview', async () => {
  const host = await reg('ClubHost'); const mate = await reg('ClubMate'); const asker = await reg('ClubAsker'); const x = await reg('ClubStranger');
  const crew = (await t.api('POST', '/crews', { name: `Ghat Road Gang ${n}`, description: 'Weekend rides' }, host.token)).json.crew;
  for (const who of [mate, asker]) {
    await t.api('POST', `/communities/${crew.crewId}/join`, null, who.token);
    await t.api('POST', `/crews/${crew.crewId}/requests/${who.username}/approve`, null, host.token);
  }
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, {
    title: 'Araku Valley long weekend', meetName: 'Rajahmundry', destName: 'Araku', startAt: Date.now() + 5 * DAY, rideKind: 'long', audience: 'members',
    seats: 4, approval: 'ask', waitlist: true, meetPoint: { ...P1, name: 'Rajahmundry stay' }, conditions: { allowAskAnyway: true },
  }, host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const rideId = mk.json.ride.rideId;
  const R = `/crews/${crew.crewId}/rides/${rideId}`;
  await t.api('POST', `${R}/ask`, { ticks: {} }, mate.token);
  await t.api('POST', `${R}/decide`, { userId: mate.userId, approve: true }, host.token);
  await t.api('POST', `${R}/ask`, { ticks: {} }, asker.token);

  const B = `/planner/club/${crew.crewId}/${rideId}`;
  assert.equal((await api('GET', B, null, x)).status, 404);
  const startDate = IT.dateIn(Date.now() + 5 * DAY, 'Asia/Kolkata');
  const sv = await api('PUT', B, { itinerary: days(startDate), carry: [{ text: 'Licence', category: 'docs', required: true }] }, host);
  assert.equal(sv.status, 200, JSON.stringify(sv.json));
  await api('POST', `${B}/publish`, {}, host);
  const mv = (await api('GET', B, null, mate)).json.planner;
  assert.equal(mv.me.role, 'rider');
  assert.ok(JSON.stringify(mv.itinerary).includes('Haritha'));
  const av = (await api('GET', B, null, asker)).json.planner;
  assert.equal(av.me.role, 'interested');
  assert.equal(JSON.stringify(av).includes('Haritha'), false);
  const hv = (await api('GET', B, null, host)).json.planner;
  assert.deepEqual(hv.riders.map((r) => r.name), [hv.riders[0].name]);
  assert.equal(hv.counts.interested, 1);
  // Change notice reaches the rider let in and the asker, with the crew id for the club page.
  const it2 = days(startDate);
  it2.days.pop();
  await api('PUT', B, { itinerary: it2 }, host);
  pushes = [];
  const pub = await api('POST', `${B}/publish`, {}, host);
  assert.equal(pub.json.told, 2);
  const nt = sent('TRIP_PLAN_CHANGED')[0];
  assert.deepEqual(nt.ids.sort(), [mate.userId, asker.userId].sort());
  assert.equal(nt.msg.data.crewId, crew.crewId);
  assert.equal(nt.msg.data.rideId, rideId);
  // Unknown owner kind: 404.
  assert.equal((await api('GET', `/planner/nope/${crew.crewId}/${rideId}`, null, host)).status, 404);
});
