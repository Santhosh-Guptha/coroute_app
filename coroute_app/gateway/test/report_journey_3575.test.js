'use strict';
// v3.57.5 ride report data for the redesigned journey screens: destination arrival from the recorded track
// (the Srisailam ride showed "0 of 5 reached"), SOS recap with how each alert closed, partly recorded routes.
process.env.NODE_ENV = 'test';
const { test } = require('node:test');
const assert = require('node:assert');
const { buildTripReport, destinationByTrack, sosRecap, partlyRecorded } = require('../src/report');

const DEST = { lat: 16.0728, lng: 78.8687 }; // Srisailam (town area)
const T0 = Date.UTC(2026, 10, 20, 21, 55);
// A straight-ish track from far away to ~900 m from the destination centre (riders parked in town).
function track(endOffsetDeg = 0.008, n = 400, startLat = 17.45) {
  const pts = [];
  for (let i = 0; i < n; i++) {
    const f = i / (n - 1);
    pts.push({ ts: T0 + i * 30000, lat: startLat + (DEST.lat + endOffsetDeg - startLat) * f, lng: 78.38 + (DEST.lng - 78.38) * f, v: 60, acc: 8 });
  }
  return pts;
}

test('destination reached from the track: within the radius, or ended near it; far away is not', () => {
  const near = track(0.008); // ~0.9 km
  const r = destinationByTrack(near, DEST);
  assert.ok(r && r.reached && r.via === 'track');
  const endedNear = track(0.02); // ~2.2 km: never within 1.5 km, but ended within 3 km
  assert.strictEqual(destinationByTrack(endedNear, DEST).via, 'ended_near');
  const far = track(0.2); // ~22 km short
  assert.strictEqual(destinationByTrack(far, DEST), null);
  assert.strictEqual(destinationByTrack(near, { lat: 0, lng: 0 }), null, 'no destination set');
});

test('report: 5 riders who rode to the town count as arrived even with no live DESTINATION_REACHED', () => {
  const members = {};
  const tracksByUser = new Map();
  for (const id of ['a', 'b', 'c', 'd', 'e']) {
    members[id] = { userId: id, name: `Rider ${id}`, joinedAt: T0 };
    tracksByUser.set(id, track(0.006));
  }
  const meta = { groupId: 'GRP-X', name: 'Srisailam', members, destinationLat: DEST.lat, destinationLng: DEST.lng, createdAtEpochMs: T0, endedAtEpochMs: T0 + 400 * 30000 };
  const { report } = buildTripReport({ meta, tracksByUser, events: [] });
  assert.strictEqual(report.version, 2);
  assert.strictEqual(report.group.arrived, 5);
  assert.ok(report.members.every((m) => m.reachedVia === 'track'));
});

test('report: the live arrivals list counts too', () => {
  const meta = { groupId: 'GRP-Y', name: 'x', members: { a: { userId: 'a', name: 'A' } }, destinationArrivals: { a: { arrivedAt: T0 + 5 } }, createdAtEpochMs: T0, endedAtEpochMs: T0 + 1000 };
  const { report } = buildTripReport({ meta, tracksByUser: new Map(), events: [] });
  assert.strictEqual(report.group.arrived, 1);
  assert.strictEqual(report.members[0].reachedVia, 'live');
});

test('SOS recap: first names, outcomes and counts; no positions or medical data', () => {
  const ev = (id, name, data, endedAt = T0 + 60000) => ({ type: 'SOS', userId: id, userName: name, startedAt: T0, endedAt, lat: 16.1, lng: 78.8, data: { alertId: 'x', alertType: 'CRASH', auto: true, ...data } });
  const { list, counts } = sosRecap([
    ev('a', 'Kiran Kumar', { status: 'FALSE_ALARM', resolvedBy: 'a' }),
    ev('b', 'Priya', { status: 'FALSE_ALARM' }),
    ev('c', 'Arjun', { status: 'RESOLVED', resolvedBy: 'd' }),
    ev('d', 'Sneha', { status: 'RESOLVED', resolvedBy: 'SYSTEM' }),
    ev('e', 'Ravi', {}),
    { type: 'SOS', userId: 'f', userName: 'Open One', startedAt: T0, endedAt: null, open: true, data: {} },
  ]);
  assert.deepStrictEqual(counts, { falseAlarm: 2, cancelled: 0, resolved: 1, system: 1, rideEnded: 1, expired: 0, open: 1 });
  assert.strictEqual(list[0].firstName, 'Kiran');
  assert.strictEqual(list[0].kind, 'CRASH');
  const json = JSON.stringify(list);
  assert.ok(!/lat|lng|medical/i.test(json), 'no position or medical fields');
});

test('partly recorded: gap distance or an implausible average flags the rider', () => {
  assert.strictEqual(partlyRecorded({ distanceM: 205000, gapDistanceM: 1000, movingMs: 3.93 * 3600000 }), false);
  assert.strictEqual(partlyRecorded({ distanceM: 180000, gapDistanceM: 0, movingMs: (1 + 52 / 60) * 3600000 }), true, '180 km in 1 h 52 min');
  assert.strictEqual(partlyRecorded({ distanceM: 151000, gapDistanceM: 40000, movingMs: 2.68 * 3600000 }), true, 'big straight-line gap');
});
