'use strict';
/**
 * v3.62 operatorsV2 (owner decisions 6 Dec 2026): business types, verification before public, trips with recurring
 * departures (60 days), money / contact / link filters, staff roles (max 10) and the lead rule, crew clash check,
 * seat requests with the overbooking guard (concurrent confirms), early join (48 h, 60 %), waitlist hold, moves,
 * weather cancel (seat held 24 h + one-tap move), exact meet point only once IN, reports pause public trips, the live
 * ops board without speed, SOS ops alert to the lead / backup / ops (additive), SOS emergency view for the lead and
 * backup only during an open SOS (audited), hand-over, staff removal guard, feedback (kudos + tags), page facts
 * without SOS counts, Events adapter, switch off.
 */
process.env.NODE_ENV = 'test';
process.env.PAYMENTS_ENABLED = 'true';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'v2admin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const OP = require('../src/operators');
const OT = require('../src/operator_trips');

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
  admin = await t.register('Ops V2 Admin', 'v2admin@coroute.test');
  t.gw.hub.push = { notifyUsers: async (ids, opts) => { pushes.push({ ids, opts }); return { sent: ids.length }; }, onSocketEvent: async () => null };
});
after(async () => { await t.gw.shutdown(); });

async function rider(name, level = 0) {
  seq++;
  const r = await t.api('POST', '/auth/register', {
    name, email: `v2op${seq}_${Date.now()}@coroute.test`, password: 'Password#123',
    phone: `+9196${String(10000000 + seq).slice(-8)}`, vehicleType: 'Motorcycle', vehicleNo: `KA05OV${String(1000 + seq).slice(-4)}`,
    emergencyContact: '+919000000077', emergencyContactName: 'Home Contact',
  }, null, { 'X-Forwarded-For': `203.0.116.${seq % 250}` });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  everyone.set(r.json.user.userId, r.json);
  if (level) {
    await t.soda.ensureCollection('road_cred_riders');
    await t.soda.insert('road_cred_riders', { userId: r.json.user.userId, counters: { km: 6000 }, levelHigh: level, badges: {}, pins: [], updatedAt: 0 });
  }
  return r.json;
}
const APP = { type: 'TOUR_OPERATOR', name: 'Ridgeway Moto Trails', city: 'Hyderabad', email: 'hello@ridgeway.example', phone: '+91 98480 55555', website: 'ridgeway.example', expectedRiders: 80, description: 'Small-group motorcycle tours from Hyderabad: heritage loops and ghats.' };
const auditOf = async (action) => (await t.api('GET', `/admin/audit?action=${action}&limit=200`, null, admin.token)).json.entries;
const dateIn = (days) => new Date(Date.now() + days * DAY + 330 * 60000).toISOString().slice(0, 10);
async function befriend(x, y) {
  const F = require('../src/friends');
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
const setRide = async (rideId, patch) => {
  const row = await t.soda.findOne(OP.C.rides, { rideId });
  await t.soda.replace(OP.C.rides, row.key, { ...row.value, ...patch });
};

let owner; let lead; let backup; let mech; let manager; let opId; let tripId; let dep1; let dep2; let dep3;
const riders = [];
const everyone = new Map();
/** A rider with a confirmed seat on `rideId`. */
const inOf = async (rideId) => {
  const q = (await OT.requestsOfRide(t.soda, rideId)).find((x) => x.status === 'IN');
  return q ? everyone.get(q.userId) : null;
};

const TRIP = {
  title: 'Hampi heritage loop', summary: 'Three days to Hampi and back with regroups.', days: 3, startArea: 'Hyderabad', destinationName: 'Hampi',
  distanceKm: 820, meetArea: 'Gachibowli area', meetPoint: 'Fuel station gate, Gachibowli', meetTime: '05:30', briefingTime: '05:45',
  itinerary: [{ title: 'Day 1', items: [{ time: '05:30', text: 'Meet and briefing' }, { time: '14:00', text: 'Reach Hampi' }] }],
  arranged: ['Trip lead, backup lead and sweeper', '2 nights stay, twin sharing'], notArranged: ['Fuel for your bike', 'Lunch'],
  arrangedKinds: ['stay'], roadCosts: [{ kind: 'fuel', label: 'Fuel for your bike', amount: 2100 }, { kind: 'food', label: 'Lunch, 3 days', amount: 600 }],
  conditions: { minLevel: 2, minCc: 350, gear: true, papers: true, operatorBikes: true }, faq: [{ q: 'Can I bring a pillion?', a: 'Yes when pillion seats are on.' }],
  safety: { regroups: [{ name: 'Kurnool', km: 215 }], weatherNote: 'If heavy rain is forecast we decide by Thursday 8 pm.' },
  supportVan: { on: true, carriesBags: true, note: 'One soft bag per rider.' }, staffKit: ['First aid kit', 'Tools', 'Spares'],
  pillionSeats: 1, seats: 4,
};

test('apply: business types only with operatorsV2; approve; not verified = no public trips', async () => {
  owner = await rider('Nisha Owner', 4);
  const club = await t.api('POST', '/operators/apply', { ...APP, type: 'RIDING_CLUB' }, owner.token);
  assert.equal(club.status, 422);
  assert.ok(club.json.fields.type);
  const types = await t.api('GET', '/operators/application', null, owner.token);
  assert.deepEqual(Object.keys(types.json.types).sort(), ['RENTAL_FLEET', 'RIDING_SCHOOL', 'TOUR_OPERATOR']);
  assert.equal(types.json.types.RENTAL_FLEET, 'Rental tours');
  const ok = await t.api('POST', '/operators/apply', APP, owner.token);
  assert.equal(ok.status, 201, JSON.stringify(ok.json));
  opId = ok.json.application.operatorId;
  const appr = await t.api('POST', `/admin/operators/${opId}/approve`, {
    limits: { maxMembers: 100, maxConcurrentRides: 3, maxRidesPerMonth: 40, maxRidersPerRide: 20, coOrganisers: 2 },
    features: { multiGroupDashboard: true, rosterEmergency: true, attendance: true, rideCalendar: true, broadcast: true, exportReports: true },
  }, admin.token);
  assert.equal(appr.status, 200, JSON.stringify(appr.json));
});

test('trips: money, contacts and links refused; amounts never on arranged items; road costs only for non-arranged kinds', async () => {
  const cases = [
    [{ arranged: ['Stay, 2,500 per rider'] }, 'arranged'],
    [{ summary: 'Pay the advance by UPI to confirm' }, 'summary'],
    [{ summary: 'Call 98480 12345 for details' }, 'summary'],
    [{ summary: 'Details on www.ridgeway.example' }, 'summary'],
    [{ roadCosts: [{ kind: 'stay', label: 'Stay', amount: 1500 }] }, 'roadCosts'],
  ];
  for (const [patch, field] of cases) {
    const r = await t.api('POST', `/operator/${opId}/trips`, { ...TRIP, ...patch }, owner.token);
    assert.equal(r.status, 422, JSON.stringify(patch));
    assert.ok(r.json.fields[field], `${field}: ${JSON.stringify(r.json)}`);
  }
  const ok = await t.api('POST', `/operator/${opId}/trips`, { ...TRIP, recurrence: { weekday: new Date(Date.now() + 3 * DAY + 330 * 60000).getUTCDay(), from: dateIn(0), until: dateIn(120), skip: [] } }, owner.token);
  assert.equal(ok.status, 201, JSON.stringify(ok.json));
  tripId = ok.json.trip.tripId;
  assert.equal(ok.json.trip.status, 'DRAFT');
  // Weekly departures materialised only up to 60 days ahead.
  const deps = ok.json.trip.departures;
  assert.ok(deps.length >= 8 && deps.length <= 9, `departures ${deps.length}`);
  assert.ok(deps.every((d) => d.startsAt <= Date.now() + 61 * DAY));
  assert.equal(ok.json.trip.arrangementsLine, OT.ARRANGEMENTS_LINE);
  // A single date past 60 days is refused.
  const far = await t.api('POST', `/operator/${opId}/trips/${tripId}/departures`, { date: dateIn(75) }, owner.token);
  assert.equal(far.json.code, 'TOO_FAR_AHEAD');
  [dep1, dep2, dep3] = deps.map((d) => d.rideId);
});

test('publish: verification required first; then public and listed with the neutral line only', async () => {
  const no = await t.api('POST', `/operator/${opId}/trips/${tripId}/publish`, {}, owner.token);
  assert.equal(no.status, 409);
  assert.equal(no.json.code, 'NOT_VERIFIED');
  const someone = await rider('Ravi Curious');
  assert.equal((await t.api('GET', `/operator-trips/${tripId}`, null, someone.token)).status, 404);
  assert.equal((await t.api('POST', `/admin/operators/${opId}/verify`, {}, owner.token)).status, 403);
  assert.equal((await t.api('POST', `/admin/operators/${opId}/verify`, {}, admin.token)).json.verified, true);
  const pub = await t.api('POST', `/operator/${opId}/trips/${tripId}/publish`, {}, owner.token);
  assert.equal(pub.status, 200, JSON.stringify(pub.json));
  const view = await t.api('GET', `/operator-trips/${tripId}`, null, someone.token);
  assert.equal(view.status, 200, JSON.stringify(view.json));
  assert.equal(view.json.arrangementsLine, 'The operator will share any trip arrangements with you directly.');
  assert.equal(view.json.me.meetPoint, null, 'no exact meet point before a seat');
  assert.ok(!JSON.stringify(view.json).includes('Fuel station gate'), 'exact point never in the public view');
  assert.deepEqual(view.json.trip.roadCosts.map((x) => x.kind), ['fuel', 'food']);
  const raw = JSON.stringify(view.json).toLowerCase();
  for (const w of [/price/, /fees?/, /payment/, /₹/, /inr/, /book now/]) assert.ok(!w.test(raw), String(w));
  const events = await t.api('GET', '/operator-trips', null, someone.token);
  assert.equal(events.json.tab, 'Operator trips');
  assert.ok(events.json.trips.some((c) => c.tripId === tripId && c.kind === 'operator_trip' && c.operator.verified));
  // Agent C's shared Events list (GET /api/events): the operator source gives an EventCard the app opens as operatorTrip.
  const shared = await t.api('GET', '/events?source=operator', null, someone.token);
  assert.equal(shared.status, 200, JSON.stringify(shared.json));
  {
    const card = shared.json.events.find((c) => c.open && c.open.tripId === tripId);
    assert.ok(card, JSON.stringify(shared.json).slice(0, 400));
    assert.equal(card.source, 'operator');
    assert.equal(card.open.type, 'operatorTrip');
    assert.equal(card.meetArea, 'Gachibowli area');
    assert.ok(!JSON.stringify(card).includes('Fuel station gate'));
  }
  // Agent B's planner: the operator trip's itinerary is ('operator', operatorId, tripId); public trips are viewable.
  assert.deepEqual(view.json.trip.planner, { kind: 'operator', ownerId: opId, rideId: tripId });
  const plan = await t.api('GET', `/planner/operator/${opId}/${tripId}`, null, someone.token);
  assert.equal(plan.status, 200, JSON.stringify(plan.json));
  const hostPlan = await t.api('GET', `/planner/operator/${opId}/${tripId}`, null, owner.token);
  assert.equal(hostPlan.status, 200, JSON.stringify(hostPlan.json));
  assert.ok(JSON.stringify(hostPlan.json).includes('"host"'), JSON.stringify(hostPlan.json).slice(0, 300));
});

test('staff: roles, max 10 seats, lead rule (Road captain+), owner lowers it for day rides only, clash check', async () => {
  lead = await rider('Arjun Kumar', 4);
  backup = await rider('Imran Hussain', 4);
  mech = await rider('Joseph Mathew');
  manager = await rider('Vikram Prasad', 2);
  const low = await rider('Rahul Low', 2);
  for (const [u, role] of [[lead, 'TRIP_LEAD'], [backup, 'TRIP_LEAD'], [mech, 'MECHANIC'], [manager, 'MANAGER'], [low, 'TRIP_LEAD']]) {
    const r = await t.api('POST', `/operator/${opId}/staff`, { username: u.user.username, role }, owner.token);
    assert.equal(r.status, 201, JSON.stringify(r.json));
  }
  assert.equal((await t.api('POST', `/operator/${opId}/staff`, { username: riders.length ? riders[0].user.username : owner.user.username, role: 'TRIP_LEAD' }, manager.token)).json.code, 'ROLE_NOT_ALLOWED');
  // Fill to 10 seats (owner + 5 + 4) then the 11th is refused.
  for (let i = 0; i < 4; i++) { const u = await rider(`Seat Filler ${i}`); assert.equal((await t.api('POST', `/operator/${opId}/staff`, { username: u.user.username, role: 'SUPPORT' }, owner.token)).status, 201); }
  const extra = await rider('Too Many');
  assert.equal((await t.api('POST', `/operator/${opId}/staff`, { username: extra.user.username, role: 'SUPPORT' }, owner.token)).json.code, 'STAFF_LIMIT');
  // Manager opens the legacy console like a co-organiser; a trip lead does not.
  assert.equal((await t.api('GET', `/operator/${opId}`, null, manager.token)).status, 200);
  assert.equal((await t.api('GET', `/operator/${opId}`, null, lead.token)).status, 404);
  const mode = await t.api('GET', '/operator/me/mode', null, lead.token);
  assert.equal(mode.json.operators[0].role, 'TRIP_LEAD');
  // Lead rule.
  const lowLead = await t.api('PUT', `/operator/${opId}/departures/${dep1}/crew`, { leadUserId: low.user.userId }, owner.token);
  assert.equal(lowLead.json.code, 'LEAD_LEVEL');
  await t.api('PUT', `/operator/${opId}/settings`, { dayRideLeadLevel: 2 }, owner.token);
  assert.equal((await t.api('PUT', `/operator/${opId}/departures/${dep1}/crew`, { leadUserId: low.user.userId }, owner.token)).json.code, 'LEAD_LEVEL', 'still a 3-day trip');
  const mechLead = await t.api('PUT', `/operator/${opId}/departures/${dep1}/crew`, { leadUserId: mech.user.userId }, owner.token);
  assert.equal(mechLead.json.code, 'ROLE_NOT_ALLOWED');
  const ok = await t.api('PUT', `/operator/${opId}/departures/${dep1}/crew`, { leadUserId: lead.user.userId, backupUserId: backup.user.userId, sweeperUserId: mech.user.userId, mechanicUserId: mech.user.userId }, owner.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.ok((await auditOf('operator.crew_assign')).length >= 1);
  // Clash: dep1 and a one-off departure 1 day later overlap for a 3-day trip.
  const extraDep = await t.api('POST', `/operator/${opId}/trips/${tripId}/departures`, { date: OT.istDate((await OP.getRide(t.soda, dep1)).startsAt + DAY) }, owner.token);
  assert.equal(extraDep.status, 201, JSON.stringify(extraDep.json));
  const clash = await t.api('PUT', `/operator/${opId}/departures/${extraDep.json.rideId}/crew`, { leadUserId: lead.user.userId }, owner.token);
  assert.equal(clash.json.code, 'CREW_CLASH');
  assert.equal(clash.json.clashes[0].rideId, dep1);
  await t.api('POST', `/operator/${opId}/departures/${extraDep.json.rideId}/cancel`, { reason: 'other' }, owner.token);
  await t.api('PUT', `/operator/${opId}/departures/${dep2}/crew`, { leadUserId: backup.user.userId, backupUserId: lead.user.userId }, owner.token);
});

test('requests: tick checks, pillion only with pillion seats, exact meet point once IN, overbooking guard under concurrent confirms', async () => {
  for (let i = 0; i < 6; i++) riders.push(await rider(`Seat Rider ${i}`, 3));
  const base = `/operator-trips/${tripId}/departures/${dep1}`;
  assert.equal((await t.api('POST', `${base}/ask`, { bike: 'own' }, riders[0].token)).json.code, 'GEAR_TICK');
  const ask0 = await t.api('POST', `${base}/ask`, { bike: 'own', gear: true, papers: true, note: 'First time to Hampi.' }, riders[0].token);
  assert.equal(ask0.status, 201, JSON.stringify(ask0.json));
  assert.equal((await t.api('POST', `${base}/ask`, { gear: true, papers: true, note: 'I will pay the advance' }, riders[1].token)).json.code, 'TEXT_REFUSED');
  // Pillion (1 pillion seat on this departure): needs 2 seats. Only a friend, who says yes before staff confirm.
  await befriend(riders[1], riders[5]);
  const askP = await t.api('POST', `${base}/ask`, { bike: 'operator', gear: true, papers: true, pillionUsername: riders[5].user.username }, riders[1].token);
  assert.equal(askP.status, 201, JSON.stringify(askP.json));
  for (const i of [2, 3, 4]) assert.equal((await t.api('POST', `${base}/ask`, { gear: true, papers: true }, riders[i].token)).status, 201);
  assert.ok(pushes.some((p) => p.opts.type === 'OPERATOR_SEAT_REQUEST' && p.ids.includes(owner.user.userId)));
  const reqs = await t.api('GET', `/operator/${opId}/requests?rideId=${dep1}`, null, manager.token);
  const row = reqs.json.departures[0];
  assert.equal(row.seats, 3);
  assert.equal(row.asking.length, 5);
  const raw = JSON.stringify(reqs.json);
  assert.ok(!/\+91|@coroute|emergencyContact|bloodGroup/.test(raw), 'no contacts for staff');
  assert.equal(row.asking.find((x) => x.userId === riders[1].user.userId).pillion, null, 'no pillion name before their yes');
  assert.equal(row.asking.find((x) => x.userId === riders[1].user.userId).pillionPending, true);
  assert.equal((await t.api('POST', `/operator-trips/${tripId}/departures/${dep1}/pillion`, { yes: true }, riders[5].token)).json.answer, 'YES');
  const row2 = (await t.api('GET', `/operator/${opId}/requests?rideId=${dep1}`, null, manager.token)).json.departures[0];
  assert.equal(row2.asking.find((x) => x.userId === riders[1].user.userId).pillion, 'Seat');
  // A trip lead without the owner's permission cannot confirm.
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep1}/requests/${riders[0].user.userId}/confirm`, {}, lead.token)).json.code, 'ROLE_NOT_ALLOWED');
  // 5 confirms at once on 3 seats: never past the seats.
  const results = await Promise.all([0, 1, 2, 3, 4].map((i) => t.api('POST', `/operator/${opId}/departures/${dep1}/requests/${riders[i].user.userId}/confirm`, {}, i % 2 ? manager.token : owner.token)));
  const okCount = results.filter((x) => x.status === 200).length;
  const seats = await OT.seatsOf(t.soda, dep1);
  assert.ok(seats.taken <= 3, `taken ${seats.taken}`);
  assert.ok(okCount >= 1 && okCount <= 3);
  assert.ok(results.filter((x) => x.status !== 200).every((x) => x.json.code === 'DEPARTURE_FULL' || x.json.code === 'BUSY'), JSON.stringify(results.map((x) => x.json)));
  const inRider = riders.find((u, i) => results[i].status === 200);
  const mine = await t.api('GET', `/operator-trips/${tripId}?dep=${dep1}`, null, inRider.token);
  assert.equal(mine.json.me.status, 'IN');
  assert.equal(mine.json.me.meetPoint, 'Fuel station gate, Gachibowli');
  assert.ok(pushes.some((p) => p.opts.type === 'OPERATOR_SEAT_DECIDED' && p.ids.includes(inRider.user.userId)));
  // Seat-lower guard.
  const lower = await t.api('PATCH', `/operator/${opId}/departures/${dep1}`, { maxRiders: 2 }, owner.token);
  assert.equal(lower.json.code, seats.taken > 1 ? 'SEATS_BELOW_TAKEN' : lower.json.code);
});

test('waitlist: full departure, leave frees a seat held 2 h for the first waiting, take it', async () => {
  const base = `/operator-trips/${tripId}/departures/${dep1}`;
  // Fill the remaining seats.
  for (const u of riders.slice(0, 5)) {
    const q = await OT.requestOf(t.soda, dep1, u.user.userId);
    if (q.status === 'ASKED') await t.api('POST', `/operator/${opId}/departures/${dep1}/requests/${u.user.userId}/confirm`, {}, owner.token);
  }
  const w = await rider('Wait Rider', 3);
  const wl = await t.api('POST', `${base}/waitlist`, {}, w.token);
  assert.equal(wl.json.status, 'WAITLIST');
  const inside = [];
  for (const u of riders.slice(0, 5)) if ((await OT.requestOf(t.soda, dep1, u.user.userId)).status === 'IN') inside.push(u);
  const lv = await t.api('POST', `${base}/leave`, {}, inside[0].token);
  assert.equal(lv.json.status, 'LEFT');
  const held = await OT.requestOf(t.soda, dep1, w.user.userId);
  // The leaver freed 1 or 2 seats; the waiting rider needs 1.
  assert.equal(held.status, 'HOLD');
  assert.ok(held.holdUntil > Date.now() + 110 * 60000);
  assert.ok(pushes.some((p) => p.opts.type === 'OPERATOR_SEAT_OFFERED' && p.ids.includes(w.user.userId)));
  assert.equal((await t.api('POST', `${base}/take`, {}, w.token)).json.status, 'IN');
});

test('early join: followers and past riders 48 h before opening, capped at 60 % of seats', async () => {
  const d = await OP.getRide(t.soda, dep2);
  await setRide(dep2, { opensAt: Date.now() + DAY });
  const stranger = await rider('Early Stranger', 3);
  const fol = await rider('Early Follower', 3);
  const base = `/operator-trips/${tripId}/departures/${dep2}`;
  assert.equal((await t.api('POST', `${base}/ask`, { gear: true, papers: true }, stranger.token)).json.code, 'NOT_OPEN');
  assert.equal((await t.api('POST', `/operator-pages/${opId}/follow`, {}, fol.token)).json.following, true);
  const a = await t.api('POST', `${base}/ask`, { gear: true, papers: true }, fol.token);
  assert.equal(a.status, 201, JSON.stringify(a.json));
  assert.equal(a.json.early, true);
  // 3 seats -> early cap floor(1.8) = 1.
  const fol2 = await rider('Early Follower Two', 3);
  await t.api('POST', `/operator-pages/${opId}/follow`, {}, fol2.token);
  await t.api('POST', `${base}/ask`, { gear: true, papers: true }, fol2.token);
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep2}/requests/${fol.user.userId}/confirm`, {}, owner.token)).status, 200);
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep2}/requests/${fol2.user.userId}/confirm`, {}, owner.token)).json.code, 'EARLY_CAP');
  await setRide(dep2, { opensAt: d.opensAt });
});

test('early join notice: OPERATOR_EARLY_JOIN once per departure to followers (not staff, not riders who asked), within the daily cap', async () => {
  const FS = require('../src/feed_store');
  const d = await OP.getRide(t.soda, dep3);
  const fol = await rider('Notice Follower', 3);
  const capped = await rider('Capped Follower', 3);
  for (const x of [fol, capped]) await t.api('POST', `/operator-pages/${opId}/follow`, {}, x.token);
  // A past rider (IN on an earlier departure of this operator, synthetic row) is told too, without following.
  const past = await rider('Notice Past Rider', 3);
  await OT.ensureStore(t.soda);
  await t.soda.insert(OT.C.requests, { reqKey: `or_pastdep|${past.user.userId}`, rideId: 'or_pastdep', operatorId: opId, userId: past.user.userId, status: 'IN', startsAt: Date.now() - 10 * DAY });
  await t.api('POST', `/operator-pages/${opId}/follow`, {}, owner.token);
  for (let i = 0; i < 3; i++) await FS.countNotice(t.soda, capped.user.userId, `op:${opId}`, Date.now());
  const tick = t.gw.convoys.operatorTrips.earlyJoinTick;
  // Window not open yet (opens in 3 days): nothing.
  await setRide(dep3, { opensAt: Date.now() + 3 * DAY, earlyNoticeAt: 0 });
  pushes.length = 0;
  assert.equal((await tick()).told, 0);
  await setRide(dep3, { opensAt: Date.now() + DAY });
  const out = await tick();
  const sent = pushes.filter((p) => p.opts.type === 'OPERATOR_EARLY_JOIN');
  assert.equal(sent.length, 1, JSON.stringify(out));
  assert.ok(sent[0].ids.includes(fol.user.userId));
  assert.ok(sent[0].ids.includes(past.user.userId), 'past riders are told');
  assert.ok(!sent[0].ids.includes(capped.user.userId), 'daily cap respected');
  assert.ok(!sent[0].ids.includes(owner.user.userId), 'staff are not told');
  assert.deepEqual(Object.keys(sent[0].opts.data).sort(), ['operatorId', 'rideId', 'tripId']);
  assert.ok(!/Gachibowli/.test(JSON.stringify(sent[0].opts)), 'never the meet point');
  pushes.length = 0;
  assert.equal((await tick()).told, 0, 'once per departure');
  assert.equal(pushes.filter((p) => p.opts.type === 'OPERATOR_EARLY_JOIN').length, 0);
  await setRide(dep3, { opensAt: d.opensAt });
});

test('moves: rider asks, seat kept until staff confirm; the freed seat goes to the first rider waiting', async () => {
  const mover = riders.find(() => true);
  let inR = null;
  for (const u of riders) if ((await OT.requestOf(t.soda, dep1, u.user.userId) || {}).status === 'IN') { inR = u; break; }
  assert.ok(inR || mover);
  const base = `/operator-trips/${tripId}/departures/${dep1}`;
  const ask = await t.api('POST', `${base}/move`, { toRideId: dep3 }, inR.token);
  assert.equal(ask.status, 200, JSON.stringify(ask.json));
  assert.equal((await OT.requestOf(t.soda, dep1, inR.user.userId)).status, 'IN');
  const ok = await t.api('POST', `/operator/${opId}/departures/${dep1}/moves/${inR.user.userId}/confirm`, {}, owner.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.equal((await OT.requestOf(t.soda, dep1, inR.user.userId)).status, 'MOVED');
  assert.equal((await OT.requestOf(t.soda, dep3, inR.user.userId)).status, 'IN');
});

test('weather cancel: everyone told, confirmed riders get a seat held 24 h on the next date, one-tap move', async () => {
  const inside = [];
  for (const u of riders) if ((await OT.requestOf(t.soda, dep3, u.user.userId) || {}).status === 'IN') inside.push(u);
  const extra = await rider('Weather Rider', 3);
  await setRide(dep3, { opensAt: Date.now() - DAY });
  await t.api('POST', `/operator-trips/${tripId}/departures/${dep3}/ask`, { gear: true, papers: true }, extra.token);
  await t.api('POST', `/operator/${opId}/departures/${dep3}/requests/${extra.user.userId}/confirm`, {}, owner.token);
  pushes.length = 0;
  const c = await t.api('POST', `/operator/${opId}/departures/${dep3}/cancel`, { reason: 'weather', note: 'Heavy rain warning on the Kurnool stretch.' }, manager.token);
  assert.equal(c.status, 200, JSON.stringify(c.json));
  assert.ok(c.json.held >= 1);
  assert.ok(pushes.some((p) => p.opts.type === 'OPERATOR_TRIP_CANCELLED' && p.ids.includes(extra.user.userId)));
  const view = await t.api('GET', `/operator-trips/${tripId}?dep=${dep3}`, null, extra.token);
  assert.equal(view.json.me.status, 'CANCELLED');
  assert.ok(view.json.me.weatherMoveUntil > Date.now() + 23 * 3600000);
  const deps = (await OT.departuresOf(t.soda, tripId)).filter((d) => d.status === 'SCHEDULED' && d.startsAt > (Date.now()));
  const heldOn = [];
  for (const d of deps) { const q = await OT.requestOf(t.soda, d.rideId, extra.user.userId); if (q && q.status === 'HOLD') heldOn.push(q); }
  assert.equal(heldOn.length, 1);
  assert.equal(heldOn[0].holdReason, 'WEATHER');
  // One tap onto a different date with room: straight IN, the auto-held seat goes back.
  const other = deps.find((d) => d.rideId !== heldOn[0].rideId && d.rideId !== dep1 && d.rideId !== dep2);
  const mv = await t.api('POST', `/operator-trips/${tripId}/departures/${dep3}/move-now`, { toRideId: other.rideId }, extra.token);
  assert.equal(mv.status, 200, JSON.stringify(mv.json));
  assert.equal((await OT.requestOf(t.soda, other.rideId, extra.user.userId)).status, 'IN');
  assert.equal((await OT.requestOf(t.soda, heldOn[0].rideId, extra.user.userId)).status, 'LEFT');
  assert.equal((await t.api('POST', `/operator-trips/${tripId}/departures/${dep3}/move-now`, { toRideId: other.rideId }, extra.token)).json.code, 'NO_WEATHER_MOVE');
});

let gid;
test('live: lead starts; ops board has no speed; SOS tells lead, backup and ops in addition; SOS view for lead/backup only while open (audited)', async () => {
  const st = await t.api('POST', `/operator/${opId}/departures/${dep1}/start`, {}, lead.token);
  assert.equal(st.status, 200, JSON.stringify(st.json));
  gid = st.json.groupId;
  const room = t.gw.convoys.rooms.get(gid);
  assert.equal((await t.api('POST', '/convoys/join', { code: room.meta.joinCode }, backup.token)).status, 200);
  const inR = await inOf(dep1);
  const j = await t.api('POST', '/convoys/join', { code: room.meta.joinCode }, inR.token);
  assert.equal(j.status, 200, JSON.stringify(j.json));
  t.gw.convoys.patchRider(room, inR.user.userId, { lat: 17.4, lng: 78.4, speedKmh: 77 });
  const ops = await t.api('GET', `/operator/${opId}/ops`, null, owner.token);
  assert.equal(ops.status, 200, JSON.stringify(ops.json));
  const rawOps = JSON.stringify(ops.json);
  assert.ok(!/speed|kmh/i.test(rawOps) && !rawOps.includes(':77'), rawOps);
  // The legacy live view drops speed too.
  assert.ok(!/speedKmh/.test(JSON.stringify((await t.api('GET', `/operator/${opId}/live`, null, owner.token)).json)));
  pushes.length = 0;
  const out = await t.gw.convoys.raiseSos(gid, { userId: inR.user.userId, name: inR.user.name }, { lat: 17.41, lng: 78.41, alertType: 'SOS', clientId: 'v2-sos-1' });
  const alertId = out.alert.alertId;
  await new Promise((r) => setTimeout(r, 80));
  const opsPush = pushes.find((p) => p.opts.type === 'OPERATOR_OPS_ALERT');
  assert.ok(opsPush, JSON.stringify(pushes.map((p) => p.opts.type)));
  for (const u of [lead, backup, owner, manager]) assert.ok(opsPush.ids.includes(u.user.userId));
  assert.ok(!opsPush.ids.includes(inR.user.userId));
  // Emergency view: lead and backup yes, mechanic no.
  const v = await t.api('GET', `/operator/${opId}/departures/${dep1}/sos/${alertId}`, null, backup.token);
  assert.equal(v.status, 200, JSON.stringify(v.json));
  assert.equal(v.json.emergencyContact.phone, '+919000000077');
  assert.equal((await t.api('GET', `/operator/${opId}/departures/${dep1}/sos/${alertId}`, null, mech.token)).json.code, 'ROLE_NOT_ALLOWED');
  const au = (await auditOf('operator.sos_contacts_viewed')).find((x) => x.details.alertId === alertId);
  assert.ok(au && au.byUserId === backup.user.userId && au.details.via === 'trip_lead');
  await t.gw.convoys.resolveSos(gid, { userId: inR.user.userId, name: inR.user.name }, alertId, 'RESOLVED');
  assert.equal((await t.api('GET', `/operator/${opId}/departures/${dep1}/sos/${alertId}`, null, lead.token)).json.code, 'NO_ACTIVE_SOS');
});

test('trip lead: roster with Medical ID count only, check-in, briefing, staff kit, hand-over, removal guard, report', async () => {
  const ros = await t.api('GET', `/operator/${opId}/departures/${dep1}/roster`, null, lead.token);
  assert.equal(ros.status, 200, JSON.stringify(ros.json));
  assert.ok(ros.json.medical.of >= 1);
  assert.ok(!/\+91|bloodGroup|allergies/.test(JSON.stringify(ros.json)));
  const someone = ros.json.riders.find((x) => !x.staff);
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep1}/checkin`, { userId: someone.userId, status: 'here' }, lead.token)).json.status, 'here');
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep1}/briefing`, { done: true }, lead.token)).json.briefingDone, true);
  assert.equal((await t.api('POST', `/operator/${opId}/departures/${dep1}/kit`, { id: '0', done: true }, mech.token)).json.done, 1);
  // Riders never see the staff kit.
  const riderView = JSON.stringify((await t.api('GET', `/operator-trips/${tripId}?dep=${dep1}`, null, someone.userId ? riders[0].token : riders[0].token)).json);
  assert.ok(!riderView.includes('Spares'));
  // Removal guard: the live lead is never pulled out.
  const rm = await t.api('DELETE', `/operator/${opId}/staff/${lead.user.username}`, {}, owner.token);
  assert.equal(rm.status, 409);
  assert.equal(rm.json.code, 'LEADING_LIVE');
  // Hand-over to the backup lead in the ride.
  const ho = await t.api('POST', `/operator/${opId}/departures/${dep1}/handover`, { reason: 'unwell' }, lead.token);
  assert.equal(ho.status, 200, JSON.stringify(ho.json));
  const room = t.gw.convoys.rooms.get(gid);
  assert.equal(room.riders.get(backup.user.userId).role, 'LEAD');
  assert.ok(pushes.some((p) => p.opts.type === 'OPERATOR_LEAD_HANDOVER'));
  // Now the old lead can be removed; future departures they crewed lose them.
  const rm2 = await t.api('DELETE', `/operator/${opId}/staff/${lead.user.username}`, {}, owner.token);
  assert.equal(rm2.status, 200, JSON.stringify(rm2.json));
  assert.equal((await t.api('GET', `/operator/${opId}/lead`, null, lead.token)).status, 404);
  const rep = await t.api('POST', `/operator/${opId}/departures/${dep1}/report`, { notes: 'Kurnool breakfast stop was slow; call ahead next time.', send: true }, backup.token);
  assert.equal(rep.json.sent, true);
});

test('after the trip: feedback with kudos + fixed tags (max 3 kudos a day); page facts never show SOS counts', async () => {
  await t.api('POST', `/operator/${opId}/rides/${dep1}/end`, {}, owner.token);
  const inR = await inOf(dep1);
  const fb = await t.api('POST', `/operator-trips/${tripId}/departures/${dep1}/feedback`, { kudos: true, tags: ['clear_briefings', 'not_a_tag'], note: 'The support van saved my weekend.' }, inR.token);
  assert.equal(fb.status, 201, JSON.stringify(fb.json));
  assert.deepEqual(fb.json.tags, ['clear_briefings']);
  const outsider = await rider('Never Rode');
  assert.equal((await t.api('POST', `/operator-trips/${tripId}/departures/${dep1}/feedback`, { kudos: true }, outsider.token)).json.code, 'NOT_A_RIDER');
  const page = await t.api('GET', `/operator-pages/${opId}`, null, outsider.token);
  assert.equal(page.status, 200, JSON.stringify(page.json));
  assert.equal(page.json.facts.tripsRun, 1);
  assert.equal(page.json.facts.kudos, 1);
  assert.equal(page.json.facts.tags[0].label, 'Clear briefings');
  const raw = JSON.stringify(page.json);
  assert.ok(!/"sos|incident(s)?":/i.test(raw), 'no SOS / incident counts');
  assert.ok(!raw.includes('The support van saved'), 'private note stays private');
  assert.ok(!raw.includes('hello@ridgeway'), 'business contact private');
});

test('reports: three open reports pause public trips (live never paused); admin review lifts the pause', async () => {
  const reasons = ['FAKE', 'POSING', 'MONEY'];
  for (let i = 0; i < 3; i++) {
    const u = await rider(`Reporter ${i}`);
    const r = await t.api('POST', `/operator-pages/${opId}/report`, { reason: reasons[i], note: 'Looks wrong' }, u.token);
    assert.equal(r.status, 201, JSON.stringify(r.json));
  }
  assert.equal((await t.api('POST', `/operator-pages/${opId}/report`, { reason: 'NOPE' }, owner.token)).json.code, 'BAD_REASON');
  const someone = await rider('Paused Viewer');
  assert.ok(!(await t.api('GET', '/operator-trips', null, someone.token)).json.trips.some((c) => c.tripId === tripId));
  const rep = await t.api('GET', `/admin/operators/${opId}/reports`, null, admin.token);
  assert.equal(rep.json.paused, true);
  assert.equal(rep.json.reports.length, 3);
  const res = await t.api('POST', `/admin/operators/${opId}/reports/resolve`, {}, admin.token);
  assert.equal(res.json.paused, false);
  assert.ok((await t.api('GET', '/operator-trips', null, someone.token)).json.trips.some((c) => c.tripId === tripId));
});

test('dashboard: today, upcoming, needs attention (no lead); switch off answers FEATURE_OFF', async () => {
  assert.equal((await t.api('POST', `/operator/${opId}/trips/${tripId}/departures`, { date: dateIn(6) }, owner.token)).status, 201);
  const dash = await t.api('GET', `/operator/${opId}/dashboard`, null, owner.token);
  assert.equal(dash.status, 200, JSON.stringify(dash.json));
  assert.ok(dash.json.upcoming.length >= 1);
  assert.ok(dash.json.attention.some((x) => x.kind === 'NO_LEAD'));
  const off = await t.api('PUT', '/admin/features/operatorsV2', { enabled: false, reason: 'test' }, admin.token);
  assert.equal(off.status, 200);
  assert.equal((await t.api('GET', `/operator/${opId}/dashboard`, null, owner.token)).json.code, 'FEATURE_OFF');
  assert.equal((await t.api('GET', '/operator-trips', null, owner.token)).json.code, 'FEATURE_OFF');
  // The 3.56 console keeps working.
  assert.equal((await t.api('GET', `/operator/${opId}`, null, owner.token)).status, 200);
  await t.api('PUT', '/admin/features/operatorsV2', { enabled: true, reason: 'test' }, admin.token);
});

test('pure: recurrence dates skip dates and stop at until; window and early cap', () => {
  const rec = { weekday: 5, from: '2026-12-01', until: '2026-12-31', skip: ['2026-12-18'] };
  const d = OT.recurrenceDates(rec, Date.parse('2026-12-01T00:00:00Z'), Date.parse('2027-02-01T00:00:00Z'));
  assert.deepEqual(d, ['2026-12-04', '2026-12-11', '2026-12-25']);
  const dep = { status: 'SCHEDULED', startsAt: 10 * DAY, opensAt: 5 * DAY, earlyJoin: true, maxRiders: 17 };
  assert.equal(OT.windowOf(dep, 4 * DAY, { early: true }), 'EARLY');
  assert.equal(OT.windowOf(dep, 4 * DAY, { early: false }), 'NOT_OPEN');
  assert.equal(OT.windowOf(dep, 6 * DAY), 'OPEN');
  assert.equal(OT.earlyCap(dep), 9);
  assert.equal(OT.windowOf({ ...dep, earlyJoin: false }, 4 * DAY, { early: true }), 'NOT_OPEN');
});
