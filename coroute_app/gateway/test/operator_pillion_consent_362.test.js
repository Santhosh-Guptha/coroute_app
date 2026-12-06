'use strict';
/**
 * v3.62 operator trips, pillion consent (privacy fix, 6 Dec 2026): only a friend can be named as the pillion, never
 * across a block; the named friend gets PILLION_ASK and must say yes before staff can confirm; until then they get no
 * trip messages / pushes, are not on the lead's roster, cannot be checked in and see neither the exact meet point
 * nor the pickup spot; an older request with an unconsented pillion is treated as pending; no gives the pillion seat
 * back; the confirmed pair is seated on one bike once both are in the live ride.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'pcadmin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const OP = require('../src/operators');
const OT = require('../src/operator_trips');
const F = require('../src/friends');

let t;
let admin;
const pushes = [];
let seq = 0;
const DAY = 86400000;

before(async () => {
  t = await boot();
  const ips = new Map();
  const call = t.api;
  t.api = (m, p, b, token, hd = {}) => {
    if (!ips.has(token)) ips.set(token, `198.51.${100 + (ips.size >> 8)}.${ips.size % 256}`);
    return call(m, p, b, token, { 'X-Forwarded-For': ips.get(token), ...hd });
  };
  admin = await t.register('Consent Admin', 'pcadmin@coroute.test');
  t.gw.hub.push = { notifyUsers: async (ids, opts) => { pushes.push({ ids, opts }); return { sent: ids.length }; }, onSocketEvent: async () => null };
  await t.gw.featureFlags.set('pillionSeat', true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

async function rider(name, level = 0) {
  seq++;
  const r = await t.api('POST', '/auth/register', {
    name, email: `pcons${seq}_${Date.now()}@coroute.test`, password: 'Password#123',
    phone: `+9197${String(10000000 + seq).slice(-8)}`, vehicleType: 'Motorcycle', vehicleNo: `KA05PC${String(1000 + seq).slice(-4)}`,
    emergencyContact: '+919000000066', emergencyContactName: 'Home Contact',
  }, null, { 'X-Forwarded-For': `203.0.117.${seq % 250}` });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  if (level) {
    await t.soda.ensureCollection('road_cred_riders');
    await t.soda.insert('road_cred_riders', { userId: r.json.user.userId, counters: { km: 6000 }, levelHigh: level, badges: {}, pins: [], updatedAt: 0 });
  }
  return r.json;
}
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
const dateIn = (days) => new Date(Date.now() + days * DAY + 330 * 60000).toISOString().slice(0, 10);

const TRIP = {
  title: 'Nandi hills sunrise', summary: 'A short morning loop with regroups.', days: 1, startArea: 'Bengaluru', destinationName: 'Nandi hills',
  distanceKm: 120, meetArea: 'Hebbal area', meetPoint: 'Hebbal flyover fuel station gate', meetTime: '05:00', briefingTime: '05:15',
  itinerary: [{ title: 'Day 1', items: [{ time: '05:00', text: 'Meet and briefing' }] }],
  arranged: ['Trip lead and sweeper'], notArranged: ['Fuel for your bike'], arrangedKinds: [], roadCosts: [],
  conditions: { gear: true, papers: true }, safety: { regroups: [], weatherNote: '' }, supportVan: { on: false }, staffKit: ['First aid kit'],
  pillionSeats: 3, seats: 8,
};

let owner; let lead; let opId; let tripId; let rideId;
const base = () => `/operator-trips/${tripId}/departures/${rideId}`;
const confirmOf = (u) => t.api('POST', `/operator/${opId}/departures/${rideId}/requests/${u.user.userId}/confirm`, {}, owner.token);
const ask = (u, extra = {}) => t.api('POST', `${base()}/ask`, { bike: 'own', gear: true, papers: true, ...extra }, u.token);

test('setup: verified operator, published trip with pillion seats, a lead', async () => {
  owner = await rider('Kiran Owner', 4);
  const ok = await t.api('POST', '/operators/apply', {
    type: 'TOUR_OPERATOR', name: 'Sunrise Moto Tours', city: 'Bengaluru', email: 'hello@sunrise.example', phone: '+91 98450 55555', website: 'sunrise.example', expectedRiders: 40,
    description: 'Small-group morning rides around Bengaluru with regroups.',
  }, owner.token);
  assert.equal(ok.status, 201, JSON.stringify(ok.json));
  opId = ok.json.application.operatorId;
  assert.equal((await t.api('POST', `/admin/operators/${opId}/approve`, {
    limits: { maxMembers: 100, maxConcurrentRides: 3, maxRidesPerMonth: 40, maxRidersPerRide: 20, coOrganisers: 2 },
    features: { multiGroupDashboard: true, rosterEmergency: true, attendance: true, rideCalendar: true, broadcast: true, exportReports: true },
  }, admin.token)).status, 200);
  assert.equal((await t.api('POST', `/admin/operators/${opId}/verify`, {}, admin.token)).json.verified, true);
  const trip = await t.api('POST', `/operator/${opId}/trips`, TRIP, owner.token);
  assert.equal(trip.status, 201, JSON.stringify(trip.json));
  tripId = trip.json.trip.tripId;
  const dep = await t.api('POST', `/operator/${opId}/trips/${tripId}/departures`, { date: dateIn(4) }, owner.token);
  assert.equal(dep.status, 201, JSON.stringify(dep.json));
  rideId = dep.json.rideId;
  const pub = await t.api('POST', `/operator/${opId}/trips/${tripId}/publish`, {}, owner.token);
  assert.equal(pub.status, 200, JSON.stringify(pub.json));
  lead = await rider('Arun Lead', 4);
  assert.equal((await t.api('POST', `/operator/${opId}/staff`, { username: lead.user.username, role: 'TRIP_LEAD' }, owner.token)).status, 201);
  assert.equal((await t.api('PUT', `/operator/${opId}/departures/${rideId}/crew`, { leadUserId: lead.user.userId }, owner.token)).status, 200);
});

let asha; let bala; let chitra; let dev;
test('only a friend can be named; a block (either way) refuses the same way; the picker lists friends with short names', async () => {
  asha = await rider('Asha Rao');
  bala = await rider('Bala Krishnan');
  chitra = await rider('Chitra Stranger');
  dev = await rider('Dev Blocked');
  await befriend(asha, bala);
  await befriend(asha, dev);
  // The picker: friends only, short names, never usernames.
  const page = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, asha.token);
  assert.equal(page.status, 200, JSON.stringify(page.json));
  assert.deepEqual(page.json.me.pillionFriends.map((x) => x.name).sort(), ['Bala', 'Dev']);
  assert.ok(!JSON.stringify(page.json.me.pillionFriends).includes(bala.user.username));
  // A stranger.
  const s = await ask(asha, { pillionUserId: chitra.user.userId });
  assert.equal(s.status, 403);
  assert.equal(s.json.code, 'PILLION_NOT_FRIEND');
  // A friend who blocked the rider: same answer.
  await F.block(t.soda, dev.user.userId, asha.user.userId);
  const b = await ask(asha, { pillionUserId: dev.user.userId });
  assert.equal(b.status, 403);
  assert.equal(b.json.code, 'PILLION_NOT_FRIEND');
  const page2 = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, asha.token);
  assert.deepEqual(page2.json.me.pillionFriends.map((x) => x.name), ['Bala']);
});

test('the friend is asked first: no access, no exact place and no staff confirm until they say yes', async () => {
  pushes.length = 0;
  const a = await ask(asha, { pillionUserId: bala.user.userId, pillionArea: 'Yelahanka', pillionSpot: 'Yelahanka bus stand gate' });
  assert.equal(a.status, 201, JSON.stringify(a.json));
  const pa = pushes.find((p) => p.opts.type === 'PILLION_ASK');
  assert.ok(pa && pa.ids.includes(bala.user.userId), 'PILLION_ASK to the friend');
  assert.equal(pa.opts.data.tripId, tripId);
  assert.ok(!JSON.stringify(pa.opts).includes('Yelahanka bus stand'), 'never the exact spot in a push');
  assert.match(pa.opts.body, /^Asha asks you to ride pillion/);
  // The friend sees the ask with the rider's short name and the pickup area only.
  const inv = await t.api('GET', `/operator-trips/${tripId}`, null, bala.token);
  assert.equal(inv.status, 200, JSON.stringify(inv.json));
  assert.equal(inv.json.selected, rideId);
  assert.deepEqual({ ...inv.json.me.pillionInvite }, { name: 'Asha', answer: 'ASKED', seat: 'ASKED', area: 'Yelahanka', spot: null });
  assert.equal(inv.json.me.meetPoint, null);
  assert.ok(!JSON.stringify(inv.json).includes('Yelahanka bus stand') && !JSON.stringify(inv.json).includes('Hebbal flyover'));
  // The rider sees "waiting for Bala".
  const mine = await t.api('GET', `/operator-trips/${tripId}`, null, asha.token);
  assert.deepEqual({ name: mine.json.me.pillion.name, answer: mine.json.me.pillion.answer }, { name: 'Bala', answer: 'ASKED' });
  // Staff: no pillion name yet, the confirm waits.
  const reqs = await t.api('GET', `/operator/${opId}/requests?rideId=${rideId}`, null, owner.token);
  const row = reqs.json.departures[0].asking.find((x) => x.userId === asha.user.userId);
  assert.equal(row.pillion, null);
  assert.equal(row.pillionPending, true);
  assert.ok(!JSON.stringify(reqs.json).includes(bala.user.userId));
  const c = await confirmOf(asha);
  assert.equal(c.status, 409);
  assert.equal(c.json.code, 'PILLION_PENDING');
  // Someone not named cannot answer.
  assert.equal((await t.api('POST', `${base()}/pillion`, { yes: true }, chitra.token)).json.code, 'NO_PILLION_ASK');
});

let esha; let farhan;
test('an older request with an unconsented pillion is pending: not on the roster, no messages, no check-in, no meet point', async () => {
  esha = await rider('Esha Old');
  farhan = await rider('Farhan Named');
  assert.equal((await ask(esha)).status, 201);
  // Older data: confirmed before consent existed (no pillionAnswer), seats counted 2 + 1 pillion.
  const q = await OT.requestOf(t.soda, rideId, esha.user.userId);
  const dep = await OP.getRide(t.soda, rideId);
  await OT.moveSeats(t.soda, dep, 2, 1);
  const { key, ...v } = q;
  delete v.pillionAnswer;
  await t.soda.replace(OT.C.requests, key, { ...v, status: 'IN', pillionUserId: farhan.user.userId });
  const ros = await t.api('GET', `/operator/${opId}/departures/${rideId}/roster`, null, lead.token);
  assert.equal(ros.status, 200, JSON.stringify(ros.json));
  const er = ros.json.riders.find((x) => x.userId === esha.user.userId);
  assert.equal(er.pillion, null);
  assert.ok(!JSON.stringify(ros.json).includes(farhan.user.userId));
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${rideId}/checkin`, { userId: farhan.user.userId, status: 'here' }, lead.token)).json.code, 'NOT_ON_TRIP');
  pushes.length = 0;
  const m = await t.api('POST', `/operator/${opId}/departures/${rideId}/message`, { preset: 'regroup' }, owner.token);
  assert.equal(m.status, 201, JSON.stringify(m.json));
  const sent = pushes.filter((p) => p.opts.type === 'OPERATOR_TRIP_CHANGED').flatMap((p) => p.ids);
  assert.ok(sent.includes(esha.user.userId));
  assert.ok(!sent.includes(farhan.user.userId), 'pending pillion gets no trip messages');
  const fv = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, farhan.token);
  assert.equal(fv.json.me.meetPoint, null);
  assert.equal(fv.json.me.pillionInvite.answer, 'ASKED');
  assert.equal(fv.json.me.pillionInvite.spot, null);
  // Not a friend of the rider: the yes is refused, so the older row stays pending.
  assert.equal((await t.api('POST', `${base()}/pillion`, { yes: true }, farhan.token)).json.code, 'NO_PILLION_ASK');
  assert.equal(OT.pillionOf(await OT.requestOf(t.soda, rideId, esha.user.userId)), null);
});

test('yes: the rider is told, staff confirm, the pair (only) sees the exact meet point and pickup spot, messages reach the pillion', async () => {
  pushes.length = 0;
  const y = await t.api('POST', `${base()}/pillion`, { yes: true }, bala.token);
  assert.equal(y.status, 200, JSON.stringify(y.json));
  assert.equal(y.json.answer, 'YES');
  assert.ok(pushes.some((p) => p.opts.type === 'PILLION_ANSWER' && p.ids.includes(asha.user.userId)));
  const c = await confirmOf(asha);
  assert.equal(c.status, 200, JSON.stringify(c.json));
  assert.equal((await OT.seatsOf(t.soda, rideId)).pillionTaken, 2, 'older pillion + this one');
  const bv = await t.api('GET', `/operator-trips/${tripId}`, null, bala.token);
  assert.equal(bv.json.me.meetPoint, 'Hebbal flyover fuel station gate');
  assert.equal(bv.json.me.pillionInvite.spot, 'Yelahanka bus stand gate');
  assert.equal(bv.json.me.pillionInvite.answer, 'YES');
  // Someone else on the trip never sees the pair's pickup spot.
  const ev = JSON.stringify((await t.api('GET', `/operator-trips/${tripId}`, null, esha.token)).json);
  assert.ok(!ev.includes('Yelahanka bus stand'));
  const ros = await t.api('GET', `/operator/${opId}/departures/${rideId}/roster`, null, lead.token);
  assert.equal(ros.json.riders.find((x) => x.userId === asha.user.userId).pillion, 'Bala');
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${rideId}/checkin`, { userId: bala.user.userId, status: 'here' }, lead.token)).json.status, 'here');
  pushes.length = 0;
  await t.api('POST', `/operator/${opId}/departures/${rideId}/message`, { preset: 'stop' }, owner.token);
  assert.ok(pushes.filter((p) => p.opts.type === 'OPERATOR_TRIP_CHANGED').flatMap((p) => p.ids).includes(bala.user.userId));
});

test('no thanks: the pillion comes off and the pillion seat goes back; a later block refuses a yes', async () => {
  const gita = await rider('Gita Rider');
  const hari = await rider('Hari Pillion');
  await befriend(gita, hari);
  assert.equal((await ask(gita, { pillionUserId: hari.user.userId })).status, 201);
  assert.equal((await t.api('POST', `${base()}/pillion`, { yes: true }, hari.token)).json.answer, 'YES');
  assert.equal((await confirmOf(gita)).status, 200);
  const before = await OT.seatsOf(t.soda, rideId);
  pushes.length = 0;
  const no = await t.api('POST', `${base()}/pillion`, { yes: false }, hari.token);
  assert.equal(no.json.answer, 'NO');
  const after = await OT.seatsOf(t.soda, rideId);
  assert.equal(after.pillionTaken, before.pillionTaken - 1);
  assert.equal(after.taken, before.taken - 1);
  assert.ok(pushes.some((p) => p.opts.type === 'PILLION_ANSWER' && p.ids.includes(gita.user.userId)));
  const q = await OT.requestOf(t.soda, rideId, gita.user.userId);
  assert.equal(q.status, 'IN');
  assert.equal(q.pillionUserId, null);
  // Block after the ask: the yes is refused and the invite is hidden.
  const ira = await rider('Ira Rider');
  const jay = await rider('Jay Pillion');
  await befriend(ira, jay);
  assert.equal((await ask(ira, { pillionUserId: jay.user.userId })).status, 201);
  await F.block(t.soda, ira.user.userId, jay.user.userId);
  assert.equal((await t.api('POST', `${base()}/pillion`, { yes: true }, jay.token)).json.code, 'NO_PILLION_ASK');
  const jv = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, jay.token);
  assert.equal(jv.status, 200);
  assert.equal(jv.json.me.pillionInvite, null);
});

test('start: the confirmed pair is seated on one bike once both join; a pending pillion gets no join code', async () => {
  const st = await t.api('POST', `/operator/${opId}/departures/${rideId}/start`, {}, lead.token);
  assert.equal(st.status, 200, JSON.stringify(st.json));
  const gid = st.json.groupId;
  const fv = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, farhan.token);
  assert.equal(fv.json.me.join, null, 'pending pillion: no join code');
  const bv = await t.api('GET', `/operator-trips/${tripId}?dep=${rideId}`, null, bala.token);
  assert.ok(bv.json.me.join && bv.json.me.join.code, 'consented pillion gets the join code');
  const room = t.gw.convoys.rooms.get(gid);
  assert.equal((await t.api('POST', '/convoys/join', { code: room.meta.joinCode }, asha.token)).status, 200);
  assert.equal((await t.api('POST', '/convoys/join', { code: room.meta.joinCode }, bala.token)).status, 200);
  await new Promise((r) => setTimeout(r, 80));
  const b = room.riders.get(bala.user.userId);
  assert.ok(b && b.isCoRiding, 'pillion seated');
  assert.equal(b.ridingWithUserId, asha.user.userId);
});
