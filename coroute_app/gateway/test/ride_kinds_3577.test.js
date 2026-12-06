'use strict';
/**
 * v3.57.7 ride kinds and the pre-ride checklist (design canvas "CoRoute Ride Types", approved 23 Nov 2026):
 *  - src/ride_kind.js: which group alerts apply per kind; safety events are never muted;
 *  - live rides keep their kind (snapshot rideKind / groupAlerts); the timeline does not open group alerts for a
 *    destination ride or a meet-up still gathering; a meet-up moves to phase 2 when everyone is at the meeting point;
 *    a destination ride ends 15 min after the last arrival (never with an alert open);
 *  - planned trips: kind on create / edit / Start; checklist, rider ticks, readiness, nudge, 1 h reminder.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const RK = require('../src/ride_kind');
const { cleanChecklist, readinessOf } = require('../src/trip_plans');

const NEW = { 'X-CoRoute-Build': '10044' };
const HOUR = 3600000;
const BASE = Date.UTC(2026, 10, 19, 6, 0); // daytime IST: no quiet hours
let t; let n = 0; let pushes = []; const clock = { t: BASE };

beforeEach(() => { clock.t = BASE; pushes = []; });
before(async () => {
  t = await boot();
  const svc = t.gw.convoys.tripPlans;
  svc.pushOf = () => ({ notifyUsers: async (ids, msg) => { pushes.push({ ids, msg }); return { sent: ids.length }; } });
  svc.clock = () => clock.t;
});
after(async () => { await t.gw.shutdown(); });

const reg = async (tag) => {
  n++;
  const r = await t.register(`${tag} Kind${n}`, `kind${n}.${tag.toLowerCase()}@coroute.test`);
  return { ...r, userId: r.user.userId };
};
const api = (m, p, body, who) => t.api(m, p, body, who.token, NEW);
const DEST = { lat: 17.4435, lng: 78.3772, name: 'PVR Inorbit' };
const MEET = { lat: 17.2403, lng: 78.4294, name: 'Shamshabad toll plaza' };

// ------------------------------------------------------------------ pure rules
test('ride_kind: kinds, defaults, group alerts per kind', () => {
  assert.deepEqual(RK.KINDS, ['together', 'meetup', 'destination', 'commute', 'long']);
  assert.equal(RK.cleanKind('Destination'), 'destination');
  assert.equal(RK.cleanKind('movie'), null);
  assert.equal(RK.kindOf({}), 'together');
  assert.equal(RK.kindOf({ gathering: { lat: 1, lng: 1, startedAt: 0 } }), 'meetup', 'older meet-first rides');
  assert.equal(RK.groupAlertsActive({ rideKind: 'together' }), true);
  assert.equal(RK.groupAlertsActive({ rideKind: 'long' }), true);
  assert.equal(RK.groupAlertsActive({ rideKind: 'destination' }), false);
  assert.equal(RK.groupAlertsActive({ rideKind: 'commute' }), false);
  assert.equal(RK.groupAlertsActive({ rideKind: 'meetup', gathering: { startedAt: 0 } }), false, 'phase 1');
  assert.equal(RK.groupAlertsActive({ rideKind: 'meetup', gathering: { startedAt: 5 } }), true, 'phase 2');
});

test('ride_kind: safety events are never muted by any kind', () => {
  for (const k of RK.KINDS) {
    for (const type of RK.ALWAYS_ON) assert.equal(RK.eventAllowed({ rideKind: k, gathering: { startedAt: 0 } }, type), true, `${k} ${type}`);
  }
  for (const type of RK.ALWAYS_ON) assert.ok(!RK.GROUP_EVENT_TYPES.has(type), `${type} is not a group event`);
  assert.equal(RK.eventAllowed({ rideKind: 'destination' }, 'SEPARATED'), false);
  assert.equal(RK.eventAllowed({ rideKind: 'destination' }, 'DESTINATION_REACHED'), true);
  assert.equal(RK.eventAllowed({ rideKind: 'together' }, 'SEPARATED'), true);
});

test('ride_kind: meet-up all here and destination auto end', () => {
  const t0 = 1000000;
  const meta = { rideKind: 'meetup', tripStatus: 'STARTED', gathering: { lat: MEET.lat, lng: MEET.lng, startedAt: 0 } };
  const near = { lat: MEET.lat + 0.0005, lng: MEET.lng, lastSeenEpochMs: t0 };
  const far = { lat: MEET.lat + 0.02, lng: MEET.lng, lastSeenEpochMs: t0 };
  assert.equal(RK.meetupAllHere(meta, [near, near], t0), true);
  assert.equal(RK.meetupAllHere(meta, [near, far], t0), false);
  assert.equal(RK.meetupAllHere(meta, [near], t0), false, 'one rider is not a group');
  assert.equal(RK.meetupAllHere(meta, [near, { ...near, lastSeenEpochMs: t0 - 300000 }], t0), false, 'stale fix');
  const d = { rideKind: 'destination', tripStatus: 'STARTED', destinationAllReachedAt: t0 };
  assert.equal(RK.destinationDone(d, t0 + 14 * 60000), false);
  assert.equal(RK.destinationDone(d, t0 + 15 * 60000), true);
  assert.equal(RK.destinationDone(d, t0 + 60 * 60000, { openAlerts: 1 }), false, 'never with an alert open');
  assert.equal(RK.destinationDone({ ...d, rideKind: 'together' }, t0 + HOUR), false);
});

// ------------------------------------------------------------------ live rides
test('live ride keeps its kind; the timeline opens no group alerts for a destination ride', async () => {
  const h = await reg('Movie');
  const r = await api('POST', '/convoys', { name: 'Movie night', rideKind: 'destination', destination: DEST.name, destLat: DEST.lat, destLng: DEST.lng }, h);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  assert.equal(r.json.rideKind, 'destination');
  assert.equal(r.json.groupAlerts, false);
  assert.equal(r.json.gathering, null, 'a destination ride never gathers');
  const gid = r.json.groupId;
  const tl = t.gw.timeline;
  const st = await tl._state(gid);
  assert.equal(await tl._open(gid, st, `SEPARATED:${h.userId}`, { userId: h.userId, type: 'SEPARATED', startedAt: Date.now() }), null);
  assert.equal(await tl._instant(gid, { type: 'GROUP_STOPPED' }), null);
  assert.ok(await tl._open(gid, st, `OFFLINE:${h.userId}`, { userId: h.userId, type: 'OFFLINE', startedAt: Date.now() }), 'safety events still open');
  await api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, h);

  const g = await reg('Group');
  const r2 = await api('POST', '/convoys', { name: 'Group ride', rideKind: 'together' }, g);
  assert.equal(r2.json.groupAlerts, true);
  const st2 = await tl._state(r2.json.groupId);
  assert.ok(await tl._open(r2.json.groupId, st2, `SEPARATED:${g.userId}`, { userId: g.userId, type: 'SEPARATED', startedAt: Date.now() }));
  await api('POST', `/convoys/${r2.json.groupId}/status`, { status: 'ENDED' }, g);
});

test('meet-up: no group alerts while gathering; phase 2 starts by itself when everyone is at the meeting point', async () => {
  const h = await reg('Meet');
  const o = await reg('MeetRider');
  const r = await api('POST', '/convoys', { name: 'Meet then ride', rideKind: 'meetup', start: MEET }, h);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  assert.equal(r.json.rideKind, 'meetup');
  assert.ok(r.json.gathering && r.json.gathering.startedAt === 0, 'gathering');
  assert.equal(r.json.groupAlerts, false);
  const gid = r.json.groupId;
  const j = await t.api('POST', '/convoys/join', { code: r.json.joinCode }, o.token);
  assert.ok([200, 202].includes(j.status), JSON.stringify(j.json));
  const room = t.gw.convoys.rooms.get(gid);
  // Approve if the ride asked the host first.
  if (j.status === 202) await api('POST', `/convoys/${gid}/join-requests/${o.userId}`, { approve: true }, h);
  if (!room.riders.has(o.userId)) await t.api('POST', '/convoys/join', { code: r.json.joinCode }, o.token);
  const tl = t.gw.timeline;
  const st = await tl._state(gid);
  assert.equal(await tl._open(gid, st, `SEPARATED:${o.userId}`, { userId: o.userId, type: 'SEPARATED', startedAt: Date.now() }), null, 'phase 1');
  const now = Date.now();
  for (const rider of room.riders.values()) Object.assign(rider, { lat: MEET.lat + 0.0003, lng: MEET.lng, lastSeenEpochMs: now });
  assert.ok(room.riders.size >= 2);
  await tl._rideKindTick(gid, room, now);
  assert.ok(room.meta.gathering.startedAt > 0, 'phase 2 started');
  assert.equal(RK.groupAlertsActive(room.meta), true);
  await api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, h);
});

test('destination ride ends 15 min after everyone arrived, not while an alert is open', async () => {
  const h = await reg('DestEnd');
  const r = await api('POST', '/convoys', { name: 'Dinner', rideKind: 'destination', destination: DEST.name, destLat: DEST.lat, destLng: DEST.lng }, h);
  const gid = r.json.groupId;
  const room = t.gw.convoys.rooms.get(gid);
  const tl = t.gw.timeline;
  room.meta.destinationAllReachedAt = Date.now() - 20 * 60000;
  room.alerts.set('A1', { alertId: 'A1', resolved: false });
  await tl._rideKindTick(gid, room, Date.now());
  assert.equal(room.meta.tripStatus, 'STARTED', 'an open alert keeps the ride');
  room.alerts.delete('A1');
  await tl._rideKindTick(gid, room, Date.now());
  const meta = await t.gw.repo.getConvoyMeta(gid);
  assert.equal(meta.tripStatus, 'ENDED');
});

// ------------------------------------------------------------------ planned trips
const plan = async (host, extra = {}) => {
  const r = await api('POST', '/convoys', { name: 'Weekend', startMode: 'later', scheduledAt: clock.t + 3 * 24 * HOUR,
    start: { lat: 17.44, lng: 78.35, name: 'Gachibowli' }, destination: { lat: 17.24, lng: 77.86, name: 'Ananthagiri' }, ...extra }, host);
  return r;
};

test('planned trips keep the kind: destination has no start and needs a destination; meet-up gathers', async () => {
  const h = await reg('PlanKind');
  const bad = await plan(h, { rideKind: 'destination', destination: null, destLat: 0, destLng: 0 });
  assert.equal(bad.status, 422);
  assert.equal(bad.json.code, 'DESTINATION_REQUIRED');
  const d = await plan(h, { rideKind: 'destination', destination: DEST });
  assert.equal(d.status, 201, JSON.stringify(d.json));
  assert.equal(d.json.trip.rideKind, 'destination');
  const det = (await api('GET', `/trips/${d.json.tripId}`, null, h)).json.trip;
  assert.equal(det.start, null, 'no start point');
  assert.equal(det.meetingPoint, null);
  const m = await plan(h, { rideKind: 'meetup', meetingPoint: MEET });
  const md = (await api('GET', `/trips/${m.json.tripId}`, null, h)).json.trip;
  assert.equal(md.rideKind, 'meetup');
  assert.equal(md.meetingPointName, MEET.name);
  // Edit the kind.
  const e = await api('PATCH', `/trips/${m.json.tripId}`, { rideKind: 'long' }, h);
  assert.equal(e.status, 200, JSON.stringify(e.json));
  assert.equal(e.json.trip.rideKind, 'long');
  const badKind = await api('PATCH', `/trips/${m.json.tripId}`, { rideKind: 'movie' }, h);
  assert.equal(badKind.json.code, 'BAD_RIDE_KIND');
  // Start: the live ride is a destination ride.
  const s = await api('POST', `/trips/${d.json.tripId}/start`, {}, h);
  assert.equal(s.status, 200, JSON.stringify(s.json));
  assert.equal(s.json.convoy.rideKind, 'destination');
  assert.equal(s.json.convoy.groupAlerts, false);
  await api('POST', `/convoys/${s.json.convoy.groupId}/status`, { status: 'ENDED' }, h);
});

test('checklist: cleaning, readiness, ticks, host view, nudge and the 1 h reminder', async () => {
  const list = cleanChecklist([{ text: 'Helmet and riding gear', required: true }, { text: 'x' }, { text: 'Call 9876543210' }, { id: 'rain', text: 'Rain jacket' }, { id: 'rain', text: 'Twice' }]);
  assert.equal(list.length, 3);
  assert.equal(new Set(list.map((i) => i.id)).size, 3, 'unique ids');
  assert.deepEqual(readinessOf(list, { rain: true }), { done: 1, total: 3, requiredOpen: ['Helmet and riding gear'] });
  // v3.62 trip planner: up to 40 items (carry list with categories; owner, 6 Dec 2026).
  assert.equal(cleanChecklist(Array.from({ length: 60 }, (_, i) => ({ text: `Item ${i}` }))).length, 40);

  const h = await reg('Check');
  const r = await reg('CheckRider');
  const p = (await plan(h, { checklist: [{ id: 'helmet', text: 'Helmet and riding gear', required: true }, { id: 'tyres', text: 'Tyres checked' }] })).json;
  // The rider joins by code and says going.
  const g = await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going', code: p.joinCode }, r);
  assert.equal(g.status, 200, JSON.stringify(g.json));
  const tick = await api('PUT', `/trips/${p.tripId}/checks`, { checks: { tyres: true, nope: true } }, r);
  assert.equal(tick.status, 200, JSON.stringify(tick.json));
  assert.deepEqual(tick.json.myChecks, { tyres: true });
  assert.deepEqual(tick.json.ready.requiredOpen, ['Helmet and riding gear']);
  // Host sees counts for every rider; the rider sees only their own.
  const hv = (await api('GET', `/trips/${p.tripId}`, null, h)).json.trip;
  const mine = hv.riders.find((x) => x.userId === r.userId);
  assert.deepEqual(mine.ready, { done: 1, total: 2, requiredOpen: ['Helmet and riding gear'] });
  const rv = (await api('GET', `/trips/${p.tripId}`, null, r)).json.trip;
  assert.deepEqual(rv.myChecks, { tyres: true });
  assert.ok(!rv.riders.find((x) => x.userId === h.userId).ready, "a rider does not see the host's ticks");
  // Only managers edit the list.
  assert.equal((await api('PUT', `/trips/${p.tripId}/checklist`, { items: [] }, r)).status, 403);
  const ed = await api('PUT', `/trips/${p.tripId}/checklist`, { items: [...hv.checklist, { text: 'Licence, RC and insurance', required: true }] }, h);
  assert.equal(ed.status, 200, JSON.stringify(ed.json));
  assert.equal(ed.json.trip.checklist.length, 3);
  // Nudge: pushed once, then rate limited.
  const nd = await api('POST', `/trips/${p.tripId}/nudge`, { userId: r.userId }, h);
  assert.equal(nd.json.sent, true);
  const push = pushes.find((x) => x.msg.type === 'TRIP_CHECKLIST');
  assert.ok(push && push.ids.includes(r.userId));
  assert.match(push.msg.body, /Helmet and riding gear/);
  assert.equal((await api('POST', `/trips/${p.tripId}/nudge`, { userId: r.userId }, h)).status, 429);
  // 1 h before: the reminder names the required items still open.
  pushes = [];
  clock.t = p.trip.scheduledAt - 50 * 60000;
  await t.gw.convoys.tripPlans.tick();
  const hour = pushes.filter((x) => x.msg.type === 'TRIP_REMINDER_HOUR' && x.ids.includes(r.userId));
  assert.equal(hour.length, 1);
  assert.match(hour[0].msg.body, /Still to do: Helmet and riding gear/);
});

test('live arrival board nudge and guest_service 404 silence', async () => {
  const h = await reg('NudgeHost');
  const r = await reg('NudgeRider');
  const created = await api('POST', '/convoys', { name: 'Coffee Ride', rideKind: 'destination', destination: DEST.name, destLat: DEST.lat, destLng: DEST.lng }, h);
  assert.equal(created.status, 201);
  const gid = created.json.groupId;
  await api('POST', '/convoys/join', { code: created.json.joinCode }, r);

  const n1 = await api('POST', `/convoys/${gid}/nudge`, { userId: r.userId }, h);
  assert.equal(n1.status, 200);
  assert.equal(n1.json.sent, true);

  const n2 = await api('POST', `/convoys/${gid}/nudge`, { userId: r.userId }, h);
  assert.equal(n2.status, 200);
  assert.equal(n2.json.sent, false);
  assert.equal(n2.json.reason, 'cooldown');

  // Guest service endGroup must swallow 404 when collection does not exist yet.
  const { GuestService } = require('../src/guest_service');
  const gs = new GuestService({
    repo: { soda: { query: async () => { const e = new Error('404'); e.status = 404; throw e; } } },
    log: { warn: () => { throw new Error('must not warn on 404'); } },
  });
  await gs.endGroup(gid);
  await api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, h);
});

test('v3.58 all 5 ride kinds: thresholds, commute auto-end, parking notes, meetup delay, and long halt', async () => {
  // 1. Per-kind spacing & stop thresholds + commute 3 min auto-end rules.
  assert.deepEqual(RK.defaultThresholds('together'), { distanceThresholdMeters: 800, stopThresholdSeconds: 180 });
  assert.deepEqual(RK.defaultThresholds('long'), { distanceThresholdMeters: 2000, stopThresholdSeconds: 300 });
  const commuteMeta = { rideKind: 'commute', tripStatus: 'STARTED', destinationAllReachedAt: BASE - RK.COMMUTE_AUTO_END_MS - 1 };
  assert.equal(RK.commuteDone(commuteMeta, BASE, { openAlerts: 0 }), true);
  assert.equal(RK.commuteDone(commuteMeta, BASE, { openAlerts: 1 }), false, 'open alert blocks commute auto-end');
  assert.equal(RK.shouldAutoEnd(commuteMeta, BASE, { openAlerts: 0 }), true);

  // 2. Destination ride: parking notes + report keeps rideKind.
  const h = await reg('FiveHost');
  const r = await reg('FiveRider');
  const destRes = await api('POST', '/convoys', {
    name: 'PVR Meetup',
    rideKind: 'destination',
    destination: DEST.name,
    destLat: DEST.lat,
    destLng: DEST.lng,
  }, h);
  assert.equal(destRes.status, 201);
  const destId = destRes.json.groupId;
  await api('POST', '/convoys/join', { code: destRes.json.joinCode }, r);
  const park = await api('POST', `/convoys/${destId}/parking`, { note: 'Basement B1' }, h);
  assert.equal(park.status, 200);
  assert.equal(park.json.parkingNotes[h.userId].note, 'Basement B1');
  const snapDest = await api('GET', `/convoys/${destId}`, null, r);
  assert.equal(snapDest.json.parkingNotes[h.userId].note, 'Basement B1');
  await api('POST', `/convoys/${destId}/status`, { status: 'ENDED' }, h);

  // 3. Meet-up ride: host +15m start shift.
  const meetRes = await api('POST', '/convoys', {
    name: 'Morning Meet',
    rideKind: 'meetup',
    start: MEET,
    destination: DEST.name,
    destLat: DEST.lat,
    destLng: DEST.lng,
  }, h);
  assert.equal(meetRes.status, 201);
  const meetId = meetRes.json.groupId;
  await api('POST', '/convoys/join', { code: meetRes.json.joinCode }, r);
  const dly = await api('POST', `/convoys/${meetId}/gathering`, { delayMin: 15 }, h);
  assert.equal(dly.status, 200, JSON.stringify(dly.json));
  assert.equal(dly.json.gatheringDelayMin, 15);
  const snapMeet = await api('GET', `/convoys/${meetId}`, null, r);
  assert.equal(snapMeet.json.gatheringDelayMin, 15);
  await api('POST', `/convoys/${meetId}/status`, { status: 'ENDED' }, h);

  // 4. Long trip: 2km spacing + multi-day overnight halt (day increment on resume & stale exemption).
  const longRes = await api('POST', '/convoys', {
    name: 'Coastal Tour',
    rideKind: 'long',
    startPoint: MEET.name,
    start: MEET,
    destination: DEST.name,
    destLat: DEST.lat,
    destLng: DEST.lng,
  }, h);
  assert.equal(longRes.status, 201);
  assert.equal(longRes.json.distanceThresholdMeters, 2000);
  assert.equal(longRes.json.stopThresholdSeconds, 300);
  const longId = longRes.json.groupId;
  assert.equal((await api('POST', `/convoys/${longId}/halt`, { halt: true }, r)).status, 403);
  const haltOn = await api('POST', `/convoys/${longId}/halt`, { halt: true }, h);
  assert.equal(haltOn.status, 200);
  assert.equal(haltOn.json.overnightHalt, true);
  assert.equal(haltOn.json.tripDay, 1);
  await t.gw.convoys.autoEndStaleConvoys();
  assert.ok(t.gw.convoys.rooms.has(longId), 'overnight halt exempts long tour from stale auto-end');
  const haltOff = await api('POST', `/convoys/${longId}/halt`, { halt: false }, h);
  assert.equal(haltOff.status, 200);
  assert.equal(haltOff.json.overnightHalt, false);
  assert.equal(haltOff.json.tripDay, 2);

  // Device trip upload keeps rideKind & tripDay through tripRecord validation.
  const saveTrip = await api('POST', '/trips', {
    tripId: `TRIP_${longId}_H`,
    groupId: longId,
    tripName: 'Coastal Tour',
    startTimeEpochMs: BASE - 3600000,
    endTimeEpochMs: BASE,
    totalDistanceKm: 120,
    topSpeedKmh: 90,
    avgSpeedKmh: 60,
    rideKind: 'long',
    tripDay: 2,
    breadcrumbTrail: [],
  }, h);
  assert.equal(saveTrip.status, 201);
  const tripsRes = await api('GET', '/trips?summary=1', null, h);
  const uploaded = tripsRes.json.trips.find((x) => x.tripId === `TRIP_${longId}_H`);
  assert.equal(uploaded.rideKind, 'long');
  assert.equal(uploaded.tripDay, 2);

  await api('POST', `/convoys/${longId}/status`, { status: 'ENDED' }, h);
});
