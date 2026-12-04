'use strict';
/**
 * v3.62 QA follow-up:
 *  - trip records the app syncs (GET /trips, ?summary=1, /trips/:id, /trips/:id/report) carry `seats` and `group`,
 *    so a group ride that only one rider joined no longer reads "solo"; older records are filled at read time from
 *    the convoy meta (never written back); POST /trips keeps the phone's seats.
 *  - earned Epic / Legendary patches carry their real line (`detail`, and `hint`); locked ones keep only the teaser.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { tripSeatsOf, tripWire, tripsNeedingMeta, buildTripReport } = require('../src/report');
const { tripRecord } = require('../src/validate');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

test('tripSeatsOf: stored capacity only, solo only for one seat with payments on', () => {
  assert.deepEqual(tripSeatsOf({ capacity: 4 }, 1, { paymentsEnabled: true }), { seats: 4, group: true });
  assert.deepEqual(tripSeatsOf({ capacity: 1 }, 1, { paymentsEnabled: true }), { seats: 1, group: false });
  // Payments off: every ride is a group ride (ConvoysService.isSoloRide).
  assert.deepEqual(tripSeatsOf({ capacity: 1 }, 1, { paymentsEnabled: false }), { seats: 1, group: true });
  // A ride from before capacities were stored: no seats (never the server ceiling), a group ride.
  assert.deepEqual(tripSeatsOf({}, 1, { paymentsEnabled: true }), { seats: 0, group: true });
  // Two riders always make a group ride.
  assert.deepEqual(tripSeatsOf({ capacity: 1 }, 2, { paymentsEnabled: true }), { seats: 1, group: true });
  // No meta at all: only the rider count can tell.
  assert.deepEqual(tripSeatsOf(null, 1), { seats: 0, group: false });
  assert.deepEqual(tripSeatsOf(null, 3), { seats: 0, group: true });
});

test('tripWire: keeps stored values, fills from meta, additive only', () => {
  const solo = tripWire({ tripId: 'T1', riderCount: 1 });
  assert.equal(solo.group, false);
  assert.equal(solo.seats, undefined);
  const stored = tripWire({ tripId: 'T2', riderCount: 1, seats: 6, group: true }, { capacity: 1 }, { paymentsEnabled: true });
  assert.equal(stored.seats, 6, 'stored seats win over the meta');
  assert.equal(stored.group, true);
  const filled = tripWire({ tripId: 'T3', groupId: 'GRP-X', riderCount: 1, tripName: 'Old ride' }, { capacity: 5 }, { paymentsEnabled: true });
  assert.equal(filled.seats, 5);
  assert.equal(filled.group, true);
  assert.equal(filled.tripName, 'Old ride');
  const soloRoom = tripWire({ tripId: 'T4', groupId: 'GRP-Y', riderCount: 1 }, { capacity: 1 }, { paymentsEnabled: true });
  assert.equal(soloRoom.group, false);
  assert.deepEqual(tripsNeedingMeta([
    { groupId: 'GRP-A' }, { groupId: 'GRP-A' }, { groupId: 'GRP-B', seats: 3, group: true }, { tripId: 'no-group' }, null,
  ]), ['GRP-A']);
});

test('buildTripReport: each trip document carries the seats and the group flag', () => {
  const meta = { groupId: 'GRP-SEATS1', name: 'Solo host, group room', capacity: 4, members: { u1: { userId: 'u1', name: 'A' } }, createdAtEpochMs: 1, endedAtEpochMs: 2 };
  const { perMember } = buildTripReport({ meta, tracksByUser: new Map(), events: [] });
  assert.equal(perMember[0].tripDoc.seats, 4);
  assert.equal(perMember[0].tripDoc.group, true);
  assert.equal(perMember[0].tripDoc.riderCount, 1);
});

test('tripRecord keeps seats (clamped) and the group flag', () => {
  const r = tripRecord({ tripId: 'TRIP-SEATS-1', seats: 4.7, group: true });
  assert.equal(r.seats, 4);
  assert.equal(r.group, true);
  assert.equal(tripRecord({ tripId: 'TRIP-SEATS-2', seats: 99999 }).seats, 1000);
  const none = tripRecord({ tripId: 'TRIP-SEATS-3', seats: 'x', group: 'yes' });
  assert.equal(none.seats, undefined);
  assert.equal(none.group, undefined);
});

test('GET /trips: seats and group on every record, old server records filled from the convoy meta', async () => {
  const a = await t.register('Seats Owner', `seats_${Date.now()}@coroute.test`);
  const uid = a.user.userId;
  // The phone's own record with seats (kept by POST /trips).
  assert.equal((await t.api('POST', '/trips', { tripId: 'TRIP-SEATS-PHONE', tripName: 'Phone', riderCount: 1, seats: 6, endTimeEpochMs: 3 }, a.token)).status, 201);
  // An older server-built record of a group room with one rider: no seats, no group flag.
  const gid = `GRP-SEATS${Date.now()}`;
  await t.gw.repo.saveConvoyMeta({ groupId: gid, name: 'Old group ride', capacity: 5, members: { [uid]: { userId: uid, name: 'Seats Owner' } } });
  await t.gw.repo.saveTrip({ tripId: `TRIP-${gid}-${uid}`, source: 'server', groupId: gid, userId: uid, tripName: 'Old group ride', riderCount: 1, endTimeEpochMs: 2, breadcrumbTrail: [] });
  // A record whose ride room is gone: no seats, the rider count decides.
  await t.gw.repo.saveTrip({ tripId: 'TRIP-SEATS-GONE', source: 'server', groupId: 'GRP-GONE', userId: uid, tripName: 'Gone', riderCount: 1, endTimeEpochMs: 1, breadcrumbTrail: [] });

  for (const q of ['?summary=1', '']) {
    const list = await t.api('GET', `/trips${q}`, null, a.token);
    assert.equal(list.status, 200);
    const by = Object.fromEntries(list.json.trips.map((x) => [x.tripId, x]));
    assert.equal(by['TRIP-SEATS-PHONE'].seats, 6);
    assert.equal(by['TRIP-SEATS-PHONE'].group, true);
    assert.equal(by[`TRIP-${gid}-${uid}`].seats, 5);
    assert.equal(by[`TRIP-${gid}-${uid}`].group, true);
    assert.equal(by['TRIP-SEATS-GONE'].seats, undefined);
    assert.equal(by['TRIP-SEATS-GONE'].group, false);
  }
  const one = await t.api('GET', `/trips/TRIP-${gid}-${uid}`, null, a.token);
  assert.equal(one.json.trip.seats, 5);
  assert.equal(one.json.trip.group, true);
  // Read only: the stored record is not changed.
  assert.equal((await t.gw.repo.getTrip(`TRIP-${gid}-${uid}`)).seats, undefined);
  const rep = await t.api('GET', '/trips/TRIP-SEATS-PHONE/report', null, a.token);
  assert.equal(rep.status, 200);
  assert.equal(rep.json.trip.seats, 6);
});

test('patches: earned Epic / Legendary send the real line; locked ones keep only the teaser', async () => {
  const locked = RC.badgeList({ km: 100 }, {}, []);
  for (const x of locked.filter((y) => ['epic', 'legendary'].includes(y.tier))) {
    assert.equal(x.name, undefined, x.id);
    assert.equal(x.detail, undefined, `${x.id}: no detail while locked`);
    assert.match(x.hint, /^Something waits/, x.id);
  }
  const earned = RC.badgeList({ km: 5000 }, { km5000: { earnedAt: 1 } }, []).find((x) => x.id === 'km5000');
  assert.equal(earned.detail, 'Rode past 5,000 km');
  assert.equal(earned.hint, 'Rode past 5,000 km', 'older apps read hint');
  for (const x of RC.BADGES.filter((y) => ['epic', 'legendary'].includes(y.tier))) {
    assert.ok(x.detail && !/^Something waits/.test(x.detail), x.id);
  }
  // Common / rare: the hint is already the real line, unchanged once earned.
  const common = RC.badgeList({ longestRideKm: 120 }, { km100_ride: { earnedAt: 1 } }, []).find((x) => x.id === 'km100_ride');
  assert.equal(common.hint, 'One ride of 100 km, start to finish');
  assert.equal(common.detail, common.hint);

  // The reveal route answers with the real line too.
  await t.gw.featureFlags.set('roadCred', true, { reason: 'test' });
  const a = await t.register('Patch Detail', `patchdetail_${Date.now()}@coroute.test`);
  const rc = t.gw.convoys.roadCred;
  await rc.riderDoc(a.user.userId);
  await rc._mutate(a.user.userId, (d) => { d.badges = { ...(d.badges || {}), founder: { earnedAt: Date.now(), revealSeen: false } }; return d; });
  const rev = await t.api('POST', '/me/road-cred/reveal/founder', {}, a.token);
  assert.equal(rev.status, 200, JSON.stringify(rev.json));
  assert.equal(rev.json.badge.detail, 'Started a club');
  assert.equal(rev.json.badge.hint, 'Started a club');
  const me = await t.api('GET', '/me/road-cred', null, a.token);
  const f = me.json.badges.find((x) => x.id === 'founder');
  assert.equal(f.detail, 'Started a club');
  assert.equal(me.json.badges.find((x) => x.id === 'long_hauler').detail, undefined);
});
