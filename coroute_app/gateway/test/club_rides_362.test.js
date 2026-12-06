'use strict';
/**
 * v3.62 club-hosted rides (src/club_rides.js, src/club_ride_routes.js): pure rules, the ride page privacy (meet point),
 * audiences (members / members + friends / public), ask / approve / waitlist / seat hold, conditions from verified
 * riding, the money-ask text filter, public-ride gating + first-ride review, reports, Explore, linked trip plans,
 * cancel with notice, pushes in the catalogue and the clubRidesV2 switch.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'clubrideadmin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const RR = require('../src/club_rides');
const TG = require('../src/text_guard');
const { CATALOGUE } = require('../src/push_catalogue');
const { CATALOG } = require('../src/feature_flags');
const { boot } = require('./_helpers');

const DAY = 86400000;
let t; let admin; let seq = 0;
const facts = new Map();
const blankFacts = { level: 1, km: 0, rides: 0, badges: {}, bikeType: '', bikeCc: 0 };

before(async () => {
  t = await boot();
  admin = await t.register('Club Ride Admin', 'clubrideadmin@coroute.test');
  for (const f of ['crews', 'communityRides', 'clubRidesV2', 'friends']) await t.gw.featureFlags.set(f, true, { reason: 'test' });
  const cr = t.gw.convoys.clubRides;
  cr.factsOf = async (uid) => ({ ...blankFacts, ...(facts.get(uid) || {}) });
  cr.clubLevelOf = async () => 1;
});
after(async () => { await t.gw.shutdown(); });

async function rider(name) { seq++; return t.register(name, `clubride${seq}_${Date.now()}@coroute.test`); }
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
async function club(owner, name, extra = {}) {
  const res = await t.api('POST', '/crews', { name, description: 'Weekend rides', ...extra }, owner.token);
  assert.equal(res.status, 201, JSON.stringify(res.json));
  return res.json.crew;
}
async function join(crew, owner, who) {
  await t.api('POST', `/communities/${crew.crewId}/join`, null, who.token);
  await t.api('POST', `/crews/${crew.crewId}/requests/${who.user.username}/approve`, null, owner.token);
}
const MEET = { lat: 17.44, lng: 78.35, name: 'DLF gate 2 parking' };
function body(extra = {}) {
  return {
    title: 'Srisailam weekend', meetName: 'Gachibowli area', destName: 'Srisailam', startAt: Date.now() + 3 * DAY,
    rideKind: 'long', audience: 'members_friends', seats: 3, approval: 'ask', waitlist: true, meetPoint: MEET,
    budget: [{ kind: 'fuel', amount: 1300, note: 'Fill up the night before' }, { kind: 'stay', amount: 1100 }, { kind: 'food', amount: 450 }],
    conditions: { minKm: 1000, gearTick: true, allowAskAnyway: true }, pace: 'steady', about: 'Two days on the ghats. Regroup every 60 to 80 km, meet 5:30.',
    included: ['Lead and Sweeper'], notIncluded: ['Fuel'], dayPlan: [{ day: 'Sat 13 Dec', items: [{ time: '5:30', what: 'Meet' }] }],
    safety: { regroups: [{ name: 'Mannanur checkpost', km: 140 }] }, weatherNote: 'If heavy rain is forecast I decide by Friday 8 pm.',
    faq: [{ q: 'Can I bring a pillion?', a: 'Yes, tell the host.' }],
    ...extra,
  };
}

// ------------------------------------------------------------------ pure rules
test('text filter: money asks, UPI ids, phone numbers and links are refused; estimates and times pass', () => {
  for (const bad of ['Send advance to confirm', 'Deposit 500 first', 'kiran@okaxis', 'GPay me the share', 'Pay the host before Friday', 'call 98765 43210', 'see www.example.com', 'booking amount due']) {
    assert.throws(() => RR.rideText(bad, 300, 'About'), (e) => e.code === 'CLUB_RIDE_TEXT' || e.code === 'TEXT_NOT_ALLOWED', bad);
  }
  for (const ok of ['Fuel about 1,300 per rider', 'Meet 5:30, roll out 6:00', 'Regroup every 60 to 80 km', 'Forest entry at the gate', 'Shared rooms booked by the club']) {
    assert.equal(RR.rideText(ok, 300, 'About'), ok);
  }
  assert.equal(TG.hasMoneyAsk('Leave the stay at 7'), false);
});

test('conditions: verified rows, bike, ticks; speed / score / SOS / medical can never be conditions', () => {
  assert.throws(() => RR.validateConditions({ maxSpeed: 80 }), (e) => e.code === 'FORBIDDEN_CONDITION');
  assert.throws(() => RR.validateConditions({ riderScore: 70 }), (e) => e.code === 'FORBIDDEN_CONDITION');
  assert.throws(() => RR.validateConditions({ noSosHistory: true }), (e) => e.code === 'FORBIDDEN_CONDITION');
  assert.throws(() => RR.validateConditions({ bikeTypes: ['tourer'] }), (e) => e.code === 'BAD_CONDITION', 'only garage bike type ids');
  const c = RR.validateConditions({ minLevel: 2, minKm: 1000, minRides: 5, bikeTypes: ['adventure'], minCc: 200, gearTick: true, papersTick: true });
  const meets = RR.checkConditions(c, { level: 3, km: 1500, rides: 9, badges: {}, bikeType: 'adventure', bikeCc: 411 }, { gear: true, papers: true });
  assert.equal(meets.met, true);
  const short = RR.checkConditions(c, { level: 3, km: 640, rides: 9, badges: {}, bikeType: 'adventure', bikeCc: 411 }, { gear: true });
  assert.deepEqual([short.verifiedOk, short.ticksOk, short.missing], [false, false, ['minKm']]);
  const unknown = RR.checkConditions(c, null, {});
  assert.equal(unknown.verifiedOk, false, 'no facts: fail closed');
  assert.equal(RR.budgetTotal([{ amount: 1300 }, { amount: 1100 }, { amount: 450 }]), 2850);
});

test('ask outcome: auto joins at once, ask waits, full goes to the waitlist, asking anyway needs the host', () => {
  const ok = { verifiedOk: true, ticksOk: true };
  const miss = { verifiedOk: false, ticksOk: true };
  const club = { seats: 2, taken: 0, approval: 'auto', waitlist: true, conditions: { allowAskAnyway: true } };
  assert.equal(RR.askOutcome({ club, check: ok }).status, 'IN');
  assert.equal(RR.askOutcome({ club: { ...club, approval: 'ask' }, check: ok }).status, 'ASKED');
  assert.equal(RR.askOutcome({ club, check: miss }).error, 'CONDITIONS_NOT_MET');
  assert.equal(RR.askOutcome({ club, check: miss, askAnyway: true }).status, 'ASKED', 'auto never lets a missing condition straight in');
  assert.equal(RR.askOutcome({ club: { ...club, conditions: { allowAskAnyway: false } }, check: miss, askAnyway: true }).error, 'CONDITIONS_NOT_MET');
  assert.equal(RR.askOutcome({ club: { ...club, taken: 2 }, check: ok }).status, 'WAITLIST');
  assert.equal(RR.askOutcome({ club: { ...club, taken: 2, waitlist: false }, check: ok }).error, 'RIDE_FULL');
  assert.equal(RR.askOutcome({ club, check: { verifiedOk: true, ticksOk: false } }).error, 'TICKS_NEEDED');
});

test('push types and the switch are in the catalogues', () => {
  for (const type of ['CLUB_RIDE_REQUEST', 'CLUB_RIDE_DECIDED', 'CLUB_RIDE_WAITLIST_SEAT', 'CLUB_RIDE_CHANGED', 'CLUB_RIDE_CANCELLED', 'CLUB_RIDE_MESSAGE']) {
    assert.ok(CATALOGUE[type], type);
    assert.equal(CATALOGUE[type].cat, 'community');
  }
  const f = CATALOG.find((x) => x.id === 'clubRidesV2');
  assert.ok(f && f.defaultOn === true && !f.locked, 'clubRidesV2 on by default (owner, 5 Dec 2026)');
});

// ------------------------------------------------------------------ HTTP
test('ride page: friends of members see it, strangers do not; the exact meet point only after the host lets you in; linked trip plan', async () => {
  const host = await rider('Arjun Kumar');
  const mate = await rider('Meena Rao');
  const friend = await rider('Sai Teja');
  const stranger = await rider('Some One');
  const crew = await club(host, 'Deccan Riders', { visibility: 'public' });
  await join(crew, host, mate);
  await befriend(mate, friend);
  facts.set(friend.user.userId, { level: 2, km: 2140, rides: 12 });

  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, body(), host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const rideId = mk.json.ride.rideId;
  assert.equal(mk.json.ride.clubRide, true);
  assert.equal(mk.json.ride.budgetTotal, 2850);
  assert.equal(JSON.stringify(mk.json).includes('DLF gate'), false, 'list item never carries the meet point');

  const P = `/crews/${crew.crewId}/rides/${rideId}`;
  const fv = await t.api('GET', P, null, friend.token);
  assert.equal(fv.status, 200, JSON.stringify(fv.json));
  assert.equal(fv.json.ride.meetPoint, null);
  assert.equal(fv.json.ride.meetPointHidden, true);
  assert.equal(fv.json.ride.meetArea, 'Gachibowli area');
  assert.equal(fv.json.ride.me.state, 'open');
  assert.equal(JSON.stringify(fv.json).includes('DLF gate'), false);
  assert.equal((await t.api('GET', P, null, stranger.token)).status, 404, 'members + friends: a stranger never sees it');
  // A non-member of the club does not see the ride in the list either (members_friends: friends see it).
  const sl = await t.api('GET', `/crews/${crew.crewId}/rides`, null, stranger.token);
  assert.equal((sl.json.rides || []).some((x) => x.rideId === rideId), false);

  // Gear tick is required.
  assert.equal((await t.api('POST', `${P}/ask`, { ticks: {} }, friend.token)).json.code, 'TICKS_NEEDED');
  const ask = await t.api('POST', `${P}/ask`, { ticks: { gear: true }, note: 'First time to Srisailam.' }, friend.token);
  assert.deepEqual([ask.status, ask.json.status], [201, 'ASKED']);
  assert.ok(t.gw.convoys.clubRides.sent.some((p) => p.type === 'CLUB_RIDE_REQUEST' && p.userIds.includes(host.user.userId)));

  const inbox = await t.api('GET', `${P}/requests`, null, host.token);
  assert.equal(inbox.status, 200);
  assert.equal(inbox.json.asking.length, 1);
  const req = inbox.json.asking[0];
  assert.equal(req.name, 'Sai');
  assert.equal(req.km, 2140);
  assert.deepEqual(req.tag, { kind: 'friend_of', name: 'Meena' });
  for (const k of ['email', 'phone', 'emergencyContact', 'bloodGroup', 'medicalNotes']) assert.equal(JSON.stringify(inbox.json).includes(`"${k}"`), false, k);
  assert.equal((await t.api('GET', `${P}/requests`, null, friend.token)).status, 404, 'riders never read the inbox');

  const ok = await t.api('POST', `${P}/decide`, { userId: friend.user.userId, approve: true }, host.token);
  assert.deepEqual([ok.status, ok.json.status], [200, 'IN']);
  const after1 = await t.api('GET', P, null, friend.token);
  assert.deepEqual(after1.json.ride.meetPoint, MEET, 'the exact point after approval');
  assert.equal(after1.json.ride.me.state, 'in');
  assert.equal(after1.json.ride.taken, 1);
  assert.match(after1.json.ride.me.tripId || '', /^TRP-/, 'linked trip plan made inside the 60-day window');
  const tp = t.gw.convoys.tripPlans;
  const plan = await tp.plan(after1.json.ride.me.tripId);
  assert.deepEqual(plan.clubRide, { crewId: crew.crewId, rideId });
  assert.equal((await tp.member(plan.tripId, friend.user.userId)).rsvp, 'going');
  // Nobody joins the linked plan by code.
  await assert.rejects(tp.rsvp(plan.tripId, stranger.user, { rsvp: 'going', code: plan.joinCode }), (e) => e.reason === 'TRIP_NOT_FOUND');
  await assert.rejects(tp.previewByCode(plan.joinCode, stranger.user.userId), (e) => e.reason === 'TRIP_NOT_FOUND');

  // Host edits the start time: riders in hear it, the plan follows.
  const newAt = Date.now() + 4 * DAY;
  const ed = await t.api('PATCH', P, { startAt: newAt }, host.token);
  assert.equal(ed.status, 200, JSON.stringify(ed.json));
  assert.ok(t.gw.convoys.clubRides.sent.some((p) => p.type === 'CLUB_RIDE_CHANGED' && p.userIds.includes(friend.user.userId)));
  assert.equal((await tp.plan(plan.tripId)).scheduledAt, Math.round(newAt));

  // Cancel with a notice: riders hear it, the plan is cancelled.
  const cx = await t.api('POST', `${P}/cancel`, { reason: 'weather', note: 'Heavy rain warning on the ghat.' }, host.token);
  assert.equal(cx.status, 200, JSON.stringify(cx.json));
  assert.ok(t.gw.convoys.clubRides.sent.some((p) => p.type === 'CLUB_RIDE_CANCELLED' && p.userIds.includes(friend.user.userId)));
  assert.equal((await tp.plan(plan.tripId)).status, 'CANCELLED');
  const cv = await t.api('GET', P, null, friend.token);
  assert.equal(cv.json.ride.me.state, 'cancelled');
  assert.equal(cv.json.ride.cancel.note, 'Heavy rain warning on the ghat.');
});

test('conditions from verified riding: not met is refused unless asking anyway; auto approval; full goes to the waitlist; a freed seat is held 2 h', async () => {
  const host = await rider('Ravi Host');
  const a = await rider('Anil Rider');
  const b = await rider('Bala Rider');
  const c = await rider('Chitra Rider');
  const crew = await club(host, 'Night Owls', { visibility: 'public' });
  for (const x of [a, b, c]) await join(crew, host, x);
  facts.set(a.user.userId, { km: 1500 }); facts.set(b.user.userId, { km: 1200 }); facts.set(c.user.userId, { km: 640 });
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, body({ audience: 'members', seats: 1, approval: 'auto', conditions: { minKm: 1000, allowAskAnyway: true } }), host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const P = `/crews/${crew.crewId}/rides/${mk.json.ride.rideId}`;

  const cv = await t.api('GET', P, null, c.token);
  assert.equal(cv.json.ride.me.state, 'not_met');
  assert.equal(cv.json.ride.check.rows[0].have, 640);
  assert.equal((await t.api('POST', `${P}/ask`, {}, c.token)).json.code, 'CONDITIONS_NOT_MET');

  assert.equal((await t.api('POST', `${P}/ask`, {}, a.token)).json.status, 'IN', 'auto: the seat at once');
  assert.equal((await t.api('POST', `${P}/ask`, {}, b.token)).json.status, 'WAITLIST', 'full: waitlist');
  assert.equal((await t.api('POST', `${P}/ask`, { askAnyway: true }, c.token)).json.status, 'WAITLIST', 'asked anyway, full: waits for the host');
  const bv = await t.api('GET', P, null, b.token);
  assert.equal(bv.json.ride.me.waitPos, 1);

  // A leaves: B (first waiting, meets the conditions) gets the seat held; C (asked anyway) never jumps the queue.
  assert.equal((await t.api('POST', `${P}/leave`, null, a.token)).json.status, 'LEFT');
  const held = await t.api('GET', P, null, b.token);
  assert.equal(held.json.ride.me.state, 'hold');
  assert.ok(t.gw.convoys.clubRides.sent.some((p) => p.type === 'CLUB_RIDE_WAITLIST_SEAT' && p.userIds.includes(b.user.userId)));
  // The hold runs out: the job frees the seat (C asked anyway, so the host decides; nobody else is offered it).
  const s = await RR.signupOf(t.soda, mk.json.ride.rideId, b.user.userId);
  await RR.saveSignup(t.soda, s, { ...s, holdUntil: Date.now() - 1000 });
  const tick = await t.gw.convoys.clubRides.tick();
  assert.equal(tick.holds, 1);
  assert.equal((await t.api('GET', P, null, b.token)).json.ride.me.status, 'LEFT');
  assert.equal((await t.api('GET', P, null, host.token)).json.ride.taken, 0);
  // The host promotes C from the waitlist.
  const pr = await t.api('POST', `${P}/waitlist/promote`, { userId: c.user.userId }, host.token);
  assert.equal(pr.json.status, 'IN');
  assert.equal((await t.api('POST', `${P}/waitlist/promote`, { userId: b.user.userId }, host.token)).status, 404);
  // Roles and roster removal.
  assert.equal((await t.api('POST', `${P}/roster/role`, { userId: c.user.userId, role: 'SWEEPER' }, host.token)).json.safety.sweeperId, c.user.userId);
  assert.equal((await t.api('POST', `${P}/roster/role`, { userId: b.user.userId, role: 'LEAD' }, host.token)).status, 409);
  const msg = await t.api('POST', `${P}/message`, { text: 'Fuel up the night before.', to: 'in' }, host.token);
  assert.equal(msg.json.sentTo, 1);
  assert.equal((await t.api('POST', `${P}/message`, { text: 'Send advance to me', to: 'in' }, host.token)).json.reason, 'MONEY');
  assert.equal((await t.api('POST', `${P}/roster/remove`, { userId: c.user.userId }, host.token)).json.status, 'REMOVED');
  assert.equal((await t.api('POST', `${P}/ask`, {}, c.token)).json.code, 'NOT_THIS_TIME');
});

test('public rides: level 2+ clubs only; the first waits for a human check; Explore shows area and counts only; reports hide', async () => {
  const host = await rider('Kiran Host');
  const viewer = await rider('Vijay Viewer');
  const crew = await club(host, 'Bengaluru Bulls', { visibility: 'public' });
  const cr = t.gw.convoys.clubRides;
  const pub = body({ audience: 'public', conditions: {} });
  const no = await t.api('POST', `/crews/${crew.crewId}/rides`, pub, host.token);
  assert.deepEqual([no.status, no.json.code], [403, 'PUBLIC_NOT_ALLOWED']);

  cr.clubLevelOf = async () => 2;
  try {
    const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, pub, host.token);
    assert.equal(mk.status, 201, JSON.stringify(mk.json));
    assert.equal(mk.json.ride.review, 'PENDING', 'host sees "Checking your first public ride"');
    const rideId = mk.json.ride.rideId;
    const P = `/crews/${crew.crewId}/rides/${rideId}`;
    assert.equal((await t.api('GET', P, null, viewer.token)).status, 404, 'not public until checked');
    const near = `/explore/club-rides?lat=17.45&lng=78.36`;
    assert.equal((await t.api('GET', near, null, viewer.token)).json.rides.some((x) => x.rideId === rideId), false);

    const q = await t.api('GET', '/admin/club-rides/review', null, admin.token);
    assert.equal(q.status, 200, JSON.stringify(q.json));
    assert.ok(q.json.rides.some((x) => x.rideId === rideId && x.state === 'PENDING'));
    assert.equal((await t.api('GET', '/admin/club-rides/review', null, viewer.token)).status, 403);
    assert.equal((await t.api('POST', `/admin/club-rides/${rideId}/review`, { approve: true }, admin.token)).json.state, 'APPROVED');

    const ex = await t.api('GET', near, null, viewer.token);
    const item = ex.json.rides.find((x) => x.rideId === rideId);
    assert.ok(item, JSON.stringify(ex.json));
    assert.equal(item.meetArea, 'Gachibowli area');
    assert.equal(item.budgetTotal, 2850);
    assert.ok(item.aboutKm >= 5);
    assert.equal(JSON.stringify(ex.json).includes('DLF gate'), false, 'never the exact point');
    assert.equal(JSON.stringify(ex.json).includes(host.user.userId), false, 'no rider ids');
    assert.equal((await t.api('GET', P, null, viewer.token)).status, 200);

    // The next public ride of this club is listed at once (OK) after the text filter.
    const mk2 = await t.api('POST', `/crews/${crew.crewId}/rides`, { ...pub, title: 'Nandi sunrise' }, host.token);
    assert.equal(mk2.json.ride.review, 'OK');
    const money = await t.api('POST', `/crews/${crew.crewId}/rides`, { ...pub, title: 'Coorg loop', about: 'Deposit 500 to book your seat' }, host.token);
    assert.deepEqual([money.status, money.json.reason, money.json.field], [400, 'MONEY', 'about']);

    // Three reports hide a listed ride until an admin looks again.
    for (let i = 0; i < 3; i++) {
      const rep = await rider(`Reporter ${i}`);
      assert.equal((await t.api('POST', `${P}/report`, { reason: 'SPAM' }, rep.token)).status, 201);
    }
    assert.equal((await t.api('GET', near, null, viewer.token)).json.rides.some((x) => x.rideId === rideId), false, 'hidden after 3 reports');
    assert.ok((await t.api('GET', '/admin/club-rides/review', null, admin.token)).json.rides.some((x) => x.rideId === rideId && x.state === 'HIDDEN' && x.reports.length === 3));
  } finally { cr.clubLevelOf = async () => 1; }
});

test('switch off: the club ride routes answer 404 and new fields are ignored (v3.60 rides as before)', async () => {
  const host = await rider('Off Host');
  const crew = await club(host, 'Switch Riders', { visibility: 'public' });
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, body({ audience: 'members' }), host.token);
  const P = `/crews/${crew.crewId}/rides/${mk.json.ride.rideId}`;
  await t.gw.featureFlags.set('clubRidesV2', false, { reason: 'test' });
  try {
    assert.equal((await t.api('GET', P, null, host.token)).status, 404);
    assert.equal((await t.api('GET', '/explore/club-rides', null, host.token)).status, 404);
    const old = await t.api('POST', `/crews/${crew.crewId}/rides`, body({ title: 'Plain ride' }), host.token);
    assert.equal(old.status, 201);
    assert.equal(old.json.ride.clubRide, undefined);
  } finally { await t.gw.featureFlags.set('clubRidesV2', true, { reason: 'test' }); }
});

// v3.62: leaving the linked trip plan (TRP-) frees the club ride seat and moves the waitlist by the club ride rules
// (Leave, or "can't go" on the plan); a rider who left never says going on the plan again without a seat.
test('linked trip plan: leaving it (leave or can\'t go) frees the club seat and the next rider waiting gets it held', async () => {
  const host = await rider('Plan Host');
  const a = await rider('Plan Anil');
  const b = await rider('Plan Bala');
  const c = await rider('Plan Chitra');
  const crew = await club(host, 'Plan Seat Riders', { visibility: 'public' });
  for (const x of [a, b, c]) await join(crew, host, x);
  for (const x of [a, b, c]) facts.set(x.user.userId, { km: 1500 });
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, body({ audience: 'members', seats: 1, approval: 'auto', conditions: { minKm: 1000, allowAskAnyway: true } }), host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const rideId = mk.json.ride.rideId;
  const P = `/crews/${crew.crewId}/rides/${rideId}`;
  const tp = t.gw.convoys.tripPlans;

  assert.equal((await t.api('POST', `${P}/ask`, {}, a.token)).json.status, 'IN');
  assert.equal((await t.api('POST', `${P}/ask`, {}, b.token)).json.status, 'WAITLIST');
  assert.equal((await t.api('POST', `${P}/ask`, {}, c.token)).json.status, 'WAITLIST');
  const tripId = (await t.api('GET', P, null, a.token)).json.ride.me.tripId;
  assert.match(tripId || '', /^TRP-/, 'linked plan made');
  assert.equal((await tp.member(tripId, a.user.userId)).rsvp, 'going');
  // The host cannot invite riders into a linked plan (seats are given on the club ride page).
  assert.equal((await t.api('POST', `/trips/${tripId}/invite`, { usernames: [c.user.username || 'x'] }, host.token)).json.code, 'CLUB_RIDE_PLAN');

  // 1. A leaves the plan: the club seat frees, B (first waiting) gets it held for 2 hours, the host hears it.
  const sentBefore = t.gw.convoys.clubRides.sent.length;
  const lv = await t.api('POST', `/trips/${tripId}/leave`, null, a.token);
  assert.equal(lv.status, 200, JSON.stringify(lv.json));
  assert.equal((await RR.signupOf(t.soda, rideId, a.user.userId)).status, 'LEFT');
  assert.equal((await tp.member(tripId, a.user.userId)).rsvp, 'declined');
  assert.equal((await t.api('GET', P, null, b.token)).json.ride.me.state, 'hold');
  assert.equal((await t.api('GET', P, null, host.token)).json.ride.taken, 1, 'the held seat counts');
  const sent = t.gw.convoys.clubRides.sent.slice(sentBefore);
  assert.ok(sent.some((p) => p.type === 'CLUB_RIDE_WAITLIST_SEAT' && p.userIds.includes(b.user.userId)));
  assert.ok(sent.some((p) => p.type === 'CLUB_RIDE_REQUEST' && p.userIds.includes(host.user.userId)));
  // A never rides on the plan without a seat (going or maybe), and the club ride stays LEFT.
  for (const rsvp of ['going', 'maybe']) {
    const back = await t.api('POST', `/trips/${tripId}/rsvp`, { rsvp }, a.token);
    assert.deepEqual([back.status, back.json.code], [409, 'CLUB_RIDE_SEAT'], rsvp);
  }
  assert.equal((await tp.member(tripId, a.user.userId)).rsvp, 'declined');

  // 2. B takes the seat (back on the plan), then answers "can't go" on the plan: the seat frees again for C.
  assert.equal((await t.api('POST', `${P}/take`, null, b.token)).json.status, 'IN');
  assert.equal((await tp.member(tripId, b.user.userId)).rsvp, 'going');
  const no = await t.api('POST', `/trips/${tripId}/rsvp`, { rsvp: 'declined' }, b.token);
  assert.equal(no.status, 200, JSON.stringify(no.json));
  assert.equal((await RR.signupOf(t.soda, rideId, b.user.userId)).status, 'LEFT');
  assert.equal((await t.api('GET', P, null, c.token)).json.ride.me.state, 'hold');
  assert.equal((await t.api('GET', P, null, host.token)).json.ride.taken, 1);

  // 3. The host leaving the plan never touches the club seats (no sign-up; handover rules of the plan apply).
  assert.equal((await t.api('POST', `/trips/${tripId}/leave`, null, host.token)).json.code, 'HOST_MUST_HANDOVER');
  assert.equal((await t.api('GET', P, null, host.token)).json.ride.taken, 1);
});

test('admin review queue rows carry the audience (web admin "Club rides to check")', async () => {
  const cr = t.gw.convoys.clubRides;
  cr.clubLevelOf = async () => 2;
  try {
    const host = await rider('Queue Host');
    const crew = await club(host, 'Queue Check Riders', { visibility: 'public' });
    const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, body({ audience: 'public', title: 'Queue ride' }), host.token);
    assert.equal(mk.status, 201, JSON.stringify(mk.json));
    const q = await t.api('GET', '/admin/club-rides/review', null, admin.token);
    const row = q.json.rides.find((x) => x.rideId === mk.json.ride.rideId);
    assert.ok(row, 'the first public ride waits');
    assert.deepEqual([row.clubName, row.title, row.audience, row.state], ['Queue Check Riders', 'Queue ride', 'public', 'PENDING']);
    assert.equal(row.meetArea, 'Gachibowli area');
    // Reject with a reason: not listed, the note is kept.
    const rj = await t.api('POST', `/admin/club-rides/${row.rideId}/review`, { approve: false, note: 'Links in the about text' }, admin.token);
    assert.equal(rj.json.state, 'REJECTED');
    assert.equal((await RR.freshRide(t.soda, row.rideId)).review.note, 'Links in the about text');
  } finally { cr.clubLevelOf = async () => 1; }
});

test('web admin page: "Club rides to check" is served and shows no personal data', async () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const html = await (await fetch(`${t.origin}/admin`)).text();
  const m = html.match(/\/admin\/club_rides\.js\?v=[0-9a-f]{10}/);
  assert.ok(m, 'script listed with its hash');
  assert.equal((await fetch(t.origin + m[0])).status, 200);
  const src = fs.readFileSync(path.join(__dirname, '..', 'public', 'admin', 'club_rides.js'), 'utf8');
  assert.match(src, /\/admin\/club-rides\/review/);
  assert.match(src, /CR\.sections\.clubrides\s*=/);
  // Only club name, ride title, area, date and visibility are drawn: no texts, reports, host or rider fields.
  for (const bad of ['.texts', '.reports', 'hostId', 'userId', 'email', 'phone', 'innerHTML']) assert.equal(src.includes(bad), false, bad);
  assert.match(html, /href="#\/clubrides" data-section="clubrides"/, 'menu entry');
});
