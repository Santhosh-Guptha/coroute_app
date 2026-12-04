'use strict';
// v3.62 climb on share cards: the server's climb from uploaded GPS heights (elevation.js, a port of the app's
// lib/domain/ride/elevation_gain.dart), the optional `alt` / `altAcc` arrays of a TRACK chunk, and `climbM` in the
// report rows and trip records. The synthetic tracks are built exactly like test/domain/ride/elevation_gain_test.dart
// (same random generator, same seeds) and must give the same numbers.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert/strict');
const { elevationGain } = require('../src/elevation');
const { validateChunk, analyseTrack, encodeChunkBody, mergeChunkPoints, simplifyTrack, TrackStore } = require('../src/tracks');
const { buildTripReport, deviceStats } = require('../src/report');
const { tripRecord } = require('../src/validate');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { Repo } = require('../src/oracle/repo');
const gm = require('../src/geo_math');

/** Park-Miller random numbers, the same sequence as the Dart test. */
function rng(seed) {
  let s = seed;
  const next = () => { s = (s * 16807) % 2147483647; return s / 2147483647; };
  return { next, noise: (a) => (next() * 2 - 1) * a };
}
const T0 = 1764900000000;
const p = (sec, alt, { acc = 8, v = 40 } = {}) => ({ ts: T0 + sec * 1000, lat: 17.4, lng: 78.4, v, acc: 6, alt, altAcc: acc });

function flatTrack() {
  const r = rng(42);
  const out = [];
  for (let i = 0; i < 3600; i++) out.push(p(i, 500 + 1.5 * Math.sin(2 * Math.PI * i / 900) + r.noise(6)));
  return out;
}
function ghatTrack() {
  const r = rng(7);
  const out = [];
  for (let i = 0; i < 3600; i++) {
    const base = i < 600 ? 300 : (i < 3000 ? 300 + 640 * (i - 600) / 2400 : 940);
    let alt = base + r.noise(6);
    if (i === 400 || i === 1200 || i === 2500) alt += 80;
    if (i === 1800 || i === 3300) alt -= 70;
    out.push(p(i, alt));
  }
  return out;
}
function tunnelTrack() {
  const r = rng(99);
  const out = [];
  for (let i = 0; i < 600; i++) out.push(p(i, 500 + r.noise(4)));
  for (let i = 840; i < 1440; i++) out.push(p(i, 560 + r.noise(4)));
  return out;
}
function parkedTrack() {
  const r = rng(5);
  const out = [];
  for (let i = 0; i < 600; i++) out.push(p(i, 620 + r.noise(6)));
  for (let i = 0; i < 144; i++) out.push(p(600 + i * 25, 620 + r.noise(8), { v: 0 }));
  for (let i = 4200; i < 4800; i++) out.push(p(i, 620 + r.noise(6)));
  return out;
}

/** The ghat as a real ride: moving north 40 km/h, heights rounded to whole metres like an upload. */
function ghatRide() {
  const step = 40 / 3.6 / 111195;
  return ghatTrack().map((q, i) => ({ ...q, lat: +(17.0 + i * step).toFixed(5), alt: Math.round(q.alt) }));
}

test('elevationGain: same numbers as the app (elevation_gain_test.dart)', () => {
  assert.equal(elevationGain(flatTrack()).climbM.toFixed(3), '5.061');
  assert.equal(elevationGain(ghatTrack()).climbM.toFixed(3), '637.361');
  assert.equal(elevationGain(tunnelTrack()).climbM.toFixed(3), '60.255');
  assert.equal(elevationGain(parkedTrack()).climbM, 0);
  assert.equal(elevationGain(parkedTrack()).fixes, 1200);
});

test('elevationGain: flat ~0, ghat within 5 %, spikes ignored, tunnel gain counted', () => {
  const flat = elevationGain(flatTrack());
  assert.ok(flat.climbM < 10 && flat.descentM < 10);
  const ghat = elevationGain(ghatTrack());
  assert.ok(Math.abs(ghat.climbM - 640) <= 32, String(ghat.climbM));
  assert.ok(ghat.descentM < 15);
  assert.ok(ghat.maxAltM < 960 && ghat.minAltM > 285);
  assert.ok(Math.abs(elevationGain(tunnelTrack()).climbM - 60) <= 8);
  // A wrong first height re-anchors.
  assert.ok(Math.abs(elevationGain([p(-1, 3000), ...ghatTrack()]).climbM - 640) <= 32);
});

test('elevationGain: no vertical accuracy, poor accuracy, too few or no heights = unknown (null)', () => {
  const ghat = ghatTrack();
  assert.equal(elevationGain(ghat.map((q) => ({ ...q, altAcc: null }))), null);
  assert.equal(elevationGain(ghat.map((q) => ({ ...q, altAcc: 30 }))), null);
  assert.equal(elevationGain(ghat.map(({ alt, altAcc, ...rest }) => rest)), null);
  assert.equal(elevationGain(ghat.slice(0, 9)), null);
  assert.equal(elevationGain([]), null);
  assert.equal(elevationGain(null), null);
});

function chunkOf(points, extra = {}) {
  const startTs = points[0].ts;
  return {
    seq: 1, startTs, enc: gm.encodePolyline(points), t: points.map((q) => q.ts - startTs), v: points.map((q) => q.v), acc: points.map((q) => q.acc),
    ...extra,
  };
}

test('validateChunk: optional alt / altAcc are kept, normalised, and never cost the chunk', () => {
  const pts = ghatRide().slice(0, 5);
  const now = pts[4].ts + 1000;
  const plain = validateChunk(chunkOf(pts), { nowMs: now });
  assert.equal('alt' in plain.raw, false, 'an older app chunk is stored exactly as before');
  assert.equal(plain.points[0].alt, undefined);

  const withAlt = validateChunk(chunkOf(pts, { alt: [300, 301.4, null, 99999, 'x'], altAcc: [8, 0, 5, 5, 5] }), { nowMs: now });
  assert.deepEqual(withAlt.raw.alt, [300, 301, null, null, null]);
  assert.deepEqual(withAlt.raw.altAcc, [8, null, null, null, null]);
  assert.equal(withAlt.points[0].alt, 300);
  assert.equal(withAlt.points[0].altAcc, 8);

  // Malformed height arrays are dropped; the positions are still accepted.
  for (const bad of [{ alt: [1, 2] }, { alt: 'nope' }, { alt: [null, null, null, null, null] }]) {
    const c = validateChunk(chunkOf(pts, bad), { nowMs: now });
    assert.equal(c.points.length, 5);
    assert.equal('alt' in c.raw, false);
  }
  // alt without altAcc: heights kept, accuracy unknown (so not used for climb).
  const noAcc = validateChunk(chunkOf(pts, { alt: [1, 2, 3, 4, 5] }), { nowMs: now });
  assert.deepEqual(noAcc.raw.altAcc, [null, null, null, null, null]);
});

test('heights survive storage, loading and the long-term simplification', async () => {
  const pts = ghatRide();
  const repo = new Repo(new MemorySoda());
  const store = new TrackStore(repo, { flushMs: 0, logger: { info() {}, warn() {}, error() {} } });
  for (let i = 0, seq = 1; i < pts.length; i += 120, seq++) {
    const part = pts.slice(i, i + 120);
    const chunk = validateChunk({ ...chunkOf(part), seq, alt: part.map((q) => q.alt), altAcc: part.map((q) => q.altAcc) }, { nowMs: pts[pts.length - 1].ts + 1000 });
    await store.save('GRP-1', 'u1', chunk);
  }
  await store.flush();
  const loaded = (await store.load('GRP-1')).get('u1');
  assert.equal(loaded.length, pts.length);
  assert.equal(loaded[10].alt, pts[10].alt);
  const a = analyseTrack(loaded);
  assert.ok(Math.abs(a.climbM - 640) <= 32, String(a.climbM));
  assert.ok(a.descentM < 15);

  const chunks = await repo.listTrackChunks('GRP-1');
  const merged = mergeChunkPoints(chunks);
  const body = encodeChunkBody(simplifyTrack(merged, { toleranceM: 5 }));
  assert.ok(Array.isArray(body.alt) && body.alt.length === body.count);
  const back = mergeChunkPoints([body]);
  assert.ok(back.every((q) => typeof q.alt === 'number'));
  // Older chunk bodies (no heights) stay as they were.
  assert.equal('alt' in encodeChunkBody(merged.map(({ alt, altAcc, ...rest }) => rest)), false);
});

test('analyseTrack: a track without heights has climbM null (unknown)', () => {
  const a = analyseTrack(ghatRide().map(({ alt, altAcc, ...rest }) => rest));
  assert.equal(a.climbM, null);
  assert.equal(analyseTrack([]).climbM, null);
});

const meta = (members) => ({ groupId: 'GRP-C1', name: 'Ghat run', members, createdAtEpochMs: T0, endedAtEpochMs: T0 + 3600000 });

test('report: climbM on the row and the trip record from the server track; unknown stays absent', () => {
  const tracksByUser = new Map([['a', ghatRide()], ['b', ghatRide().map(({ alt, altAcc, ...rest }) => rest)]]);
  const { report, perMember } = buildTripReport({
    meta: meta({ a: { userId: 'a', name: 'A', joinedAt: T0 }, b: { userId: 'b', name: 'B', joinedAt: T0 } }), tracksByUser, events: [],
  });
  const a = report.members.find((m) => m.userId === 'a');
  const b = report.members.find((m) => m.userId === 'b');
  assert.ok(Math.abs(a.climbM - 640) <= 32);
  assert.equal('climbM' in b, false);
  const docA = perMember.find((m) => m.userId === 'a').tripDoc;
  const docB = perMember.find((m) => m.userId === 'b').tripDoc;
  assert.equal(docA.climbM, a.climbM);
  assert.equal('climbM' in docB, false);
});

test('report: without a server track the phone\'s climb is used (clientStats, then the device record)', () => {
  const cs = { distanceM: 20000, movingMs: 3000000, points: 3000, firstFixAt: T0, lastFixAt: T0 + 3000000, climbM: 612 };
  assert.equal(deviceStats(cs).climbM, 612);
  assert.equal('climbM' in deviceStats({ ...cs, climbM: undefined }), false);
  const { report, perMember } = buildTripReport({
    meta: meta({ a: { userId: 'a', name: 'A' }, b: { userId: 'b', name: 'B' } }),
    tracksByUser: new Map(), events: [],
    deviceStatsByUser: new Map([['a', cs], ['b', { ...cs, climbM: undefined }]]),
    deviceClimbByUser: new Map([['b', 455]]),
  });
  assert.equal(report.members.find((m) => m.userId === 'a').climbM, 612);
  assert.equal(report.members.find((m) => m.userId === 'b').climbM, 455);
  assert.equal(perMember.find((m) => m.userId === 'a').tripDoc.climbM, 612);
});

test('tripRecord: climbM and clientStats climb are accepted, clamped, and dropped when not a climb', () => {
  const base = { tripId: 'TRIP-C1-a', breadcrumbTrail: [] };
  assert.equal(tripRecord({ ...base, climbM: 640.4 }).climbM, 640);
  assert.equal(tripRecord({ ...base, climbM: 1e9 }).climbM, 20000);
  for (const bad of [0, -5, 'x', null, undefined]) assert.equal('climbM' in tripRecord({ ...base, climbM: bad }), false);
  const rec = tripRecord({ ...base, clientStats: { points: 10, climbM: 640, descentM: 600 } });
  assert.equal(rec.clientStats.climbM, 640);
  assert.equal(rec.clientStats.descentM, 600);
});
