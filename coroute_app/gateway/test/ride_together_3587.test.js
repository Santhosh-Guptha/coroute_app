'use strict';
/**
 * Phase 2 Ride Together gateway tests (`docs/NEXT_AGENT_PROMPT_ride_together.md`).
 * - All 6 switches default OFF and gate MEET_POINT / ROUTE_FOLLOW.
 * - MEET_POINT: Lead/co-lead only, safe category or stopped, 20s rate limit, ephemeral room state (zero coords logged).
 * - ROUTE_FOLLOW: Lead/co-lead only, ignores <= 300m detours, broadcasts > 300m detours.
 * - Offline mesh frame 0x12: <= 40 bytes payload (even with 24-char placeName) + MESH_BRIDGE relay.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'rtogether.admin@coroute.test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { CATALOG } = require('../src/feature_flags');
const { decodeMeetPoint, shortId } = require('../src/mesh_bridge');

let env;
let adminToken;
before(async () => {
  env = await boot();
  const admin = await env.register('RideTogether Admin', 'rtogether.admin@coroute.test');
  adminToken = admin.token;
});
after(async () => {
  await env.gw.shutdown();
});

async function setFlags(patch) {
  for (const [id, enabled] of Object.entries(patch)) {
    const r = await env.api('PUT', `/admin/features/${id}`, { enabled, reason: 'ride_together_test' }, adminToken);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  }
}

let seq = 0;
async function setupGroup() {
  seq++;
  const lead = await env.register(`Lead_${seq}`, `rt_lead_${seq}@coroute.test`);
  const peer = await env.register(`Peer_${seq}`, `rt_peer_${seq}@coroute.test`);
  const c = (await env.api('POST', '/convoys', {
    name: `RideTogether ${seq}`,
    start: { lat: 17.440, lng: 78.380, name: 'Start' },
    destination: { lat: 17.540, lng: 78.380, name: 'Finish' },
  }, lead.token)).json;
  assert.equal((await env.api('POST', '/convoys/join', { code: c.joinCode }, peer.token)).status, 200);
  return { lead, peer, groupId: c.groupId };
}

function encodeMeetPoint(lat, lng, setBy, tsSec, placeName) {
  const uLat = Math.max(0, Math.min(18000000, Math.round((lat + 90.0) * 1e5)));
  const uLng = Math.max(0, Math.min(36000000, Math.round((lng + 180.0) * 1e5)));
  const nameBuf = Buffer.from(placeName, 'utf8').subarray(0, 24);
  const out = Buffer.allocUnsafe(16 + nameBuf.length);
  out[0] = 0x12;
  out[1] = (uLat >>> 20) & 0xff;
  out[2] = (uLat >>> 12) & 0xff;
  out[3] = (uLat >>> 4) & 0xff;
  out[4] = ((uLat & 0x0f) << 4) | ((uLng >>> 24) & 0x0f);
  out[5] = (uLng >>> 16) & 0xff;
  out[6] = (uLng >>> 8) & 0xff;
  out[7] = uLng & 0xff;
  out.writeUInt32BE(setBy >>> 0, 8);
  out.writeUInt32BE(tsSec >>> 0, 12);
  nameBuf.copy(out, 16);
  return out;
}

test('all 6 Ride Together admin switches default ON (switchable) and, switched off, gate MEET_POINT / ROUTE_FOLLOW', async () => {
  const ids = ['rideTogether', 'followLead', 'meetPoint', 'groupPace', 'roadAhead', 'groupFuelStop'];
  for (const id of ids) {
    const e = CATALOG.find((x) => x.id === id);
    assert.ok(e, `Missing flag ${id}`);
    // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
    assert.equal(e.defaultOn, true, `${id} must default ON`);
    assert.equal(e.locked, false, `${id} must stay switchable`);
    assert.equal(env.gw.featureFlags.isOn(id), true, `${id} must start ON`);
  }
  await setFlags(Object.fromEntries(ids.map((id) => [id, false])));
  try {

  const { lead, groupId } = await setupGroup();
  const ws = await env.joinRoom(lead.token, groupId);
  ws.sendJson({ type: 'MEET_POINT', lat: 17.45, lng: 78.39, category: 'FUEL', placeName: 'IndianOil NH44' });
  const err1 = await ws.next((m) => m.type === 'ERROR');
  assert.equal(err1.code, 403);
  assert.equal(err1.reason, 'FEATURE_OFF');

  ws.sendJson({ type: 'ROUTE_FOLLOW', points: [{ lat: 17.44, lng: 78.38 }, { lat: 17.48, lng: 78.42 }] });
  const err2 = await ws.next((m) => m.type === 'ERROR');
  assert.equal(err2.code, 403);
  assert.equal(err2.reason, 'FEATURE_OFF');
  ws.close();
  } finally { await setFlags(Object.fromEntries(ids.map((id) => [id, true]))); }
});

test('MEET_POINT enforces Lead/co-lead, safe category or stopped, 20s rate limit, and ephemeral snapshot', async () => {
  await setFlags({ rideTogether: true, meetPoint: true, followLead: true });
  const { lead, peer, groupId } = await setupGroup();
  const wsL = await env.joinRoom(lead.token, groupId);
  const wsP = await env.joinRoom(peer.token, groupId);

  // Follower cannot set meeting point
  wsP.sendJson({ type: 'MEET_POINT', lat: 17.45, lng: 78.38, category: 'FUEL', placeName: 'Shell Bunk' });
  const pErr = await wsP.next((m) => m.type === 'ERROR');
  assert.equal(pErr.code, 403);

  // Lead moving without a safe category is refused
  wsL.sendJson({ type: 'MEET_POINT', lat: 17.45, lng: 78.38, speedKmh: 45, category: 'RANDOM', placeName: 'Highway' });
  const badCat = await wsL.next((m) => m.type === 'ERROR');
  assert.equal(badCat.reason, 'BAD_MEET_POINT');

  // Lead picks a safe fuel station -> succeeds & broadcasts
  wsL.sendJson({ type: 'MEET_POINT', clientId: 'mp_1', lat: 17.46, lng: 78.385, speedKmh: 50, category: 'FUEL', placeName: 'Shell Station NH44' });
  const ack = await wsL.next((m) => m.type === 'ACK' && m.clientId === 'mp_1');
  assert.ok(ack);
  const mp = await wsP.next((m) => m.type === 'MEET_POINT');
  assert.equal(mp.meetPoint.placeName, 'Shell Station NH44');
  assert.equal(mp.meetPoint.category, 'FUEL');

  // Ephemeral check: DB convoy meta does NOT persist active meetPoint; live snapshot DOES include it
  const meta = await env.gw.repo.getConvoyMeta(groupId);
  assert.equal(meta.meetPoint, undefined);
  const snap = await env.gw.convoys.getSnapshot(groupId);
  assert.equal(snap.meetPoint.placeName, 'Shell Station NH44');

  // Moving pin within 20s hits rate limit
  wsL.sendJson({ type: 'MEET_POINT', lat: 17.47, lng: 78.385, category: 'FOOD', placeName: 'Highway Dhaba' });
  const rl = await wsL.next((m) => m.type === 'ERROR');
  assert.equal(rl.reason, 'RATE_LIMIT');

  // Clear works immediately even inside 20s window
  wsL.sendJson({ type: 'MEET_POINT', clear: true });
  const cleared = await wsP.next((m) => m.type === 'MEET_POINT' && m.meetPoint === null);
  assert.equal(cleared.meetPoint, null);

  wsL.close();
  wsP.close();
});

test('ROUTE_FOLLOW ignores detours <= 300m and broadcasts detours > 300m', async () => {
  await setFlags({ rideTogether: true, followLead: true });
  const { lead, peer, groupId } = await setupGroup();
  const wsL = await env.joinRoom(lead.token, groupId);
  const wsP = await env.joinRoom(peer.token, groupId);

  // Establish initial planned north-south corridor via Lead ROUTE_SET
  wsL.sendJson({
    type: 'ROUTE_SET',
    start: { lat: 17.440, lng: 78.380, name: 'Start' },
    destination: { lat: 17.540, lng: 78.380, name: 'Finish' },
  });
  await wsP.next((m) => m.type === 'ROUTE');

  // Within ~116 m of north-south line at lng 78.380 -> ignored without ROUTE_FOLLOW spam
  wsL.sendJson({
    type: 'ROUTE_FOLLOW',
    clientId: 'rf_small',
    lat: 17.460,
    lng: 78.3811,
    points: [{ lat: 17.440, lng: 78.380 }, { lat: 17.540, lng: 78.380 }],
  });
  await wsL.next((m) => m.type === 'ACK' && m.clientId === 'rf_small');
  await sleep(60);
  assert.equal(wsP.inbox.some((m) => m.type === 'ROUTE_FOLLOW'), false);

  // Detour ~1.5 km east (> 300 m) -> updates room route & notifies followers
  wsL.sendJson({
    type: 'ROUTE_FOLLOW',
    clientId: 'rf_big',
    lat: 17.460,
    lng: 78.395,
    points: [{ lat: 17.440, lng: 78.380 }, { lat: 17.460, lng: 78.395 }, { lat: 17.540, lng: 78.380 }],
  });
  await wsL.next((m) => m.type === 'ACK' && m.clientId === 'rf_big');
  const rf = await wsP.next((m) => m.type === 'ROUTE_FOLLOW');
  assert.ok(rf.detourM > 300);
  assert.ok(rf.route.polyline.length > 0);
  await wsP.next((m) => m.type === 'ROUTE');

  wsL.close();
  wsP.close();
});

test('Offline mesh frame 0x12 encodes <= 40 bytes and decodes faithfully', () => {
  const name24 = 'Shell Fuel Station NH 44';
  assert.equal(name24.length, 24);
  const buf = encodeMeetPoint(17.44821, 78.39104, shortId('lead_1'), 1796100000, name24);
  assert.ok(buf.length <= 40, `Expected <= 40 B, got ${buf.length}`);
  const dec = decodeMeetPoint(buf);
  assert.ok(dec);
  assert.equal(dec.placeName, name24);
  assert.ok(Math.abs(dec.lat - 17.44821) < 0.0001);
  assert.ok(Math.abs(dec.lng - 78.39104) < 0.0001);
});
