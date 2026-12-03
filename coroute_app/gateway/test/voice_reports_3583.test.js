'use strict';
/**
 * Phase 1 build 1: Voice commands, spoken road reports, and ephemeral voice notes gateway tests.
 * Covers every server test item in docs/NEXT_AGENT_PROMPT_voice_commands.md section 7.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'voice.admin@coroute.test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const { boot, sleep } = require('./_helpers');
const {
  RoadHazardRegistry,
  SPOKEN_REPORT_TYPES,
  EXPIRY_MS_BY_TYPE,
  shouldPersistPermanent,
} = require('../src/road_hazards');
const { CATALOG, wsFeaturesFor } = require('../src/feature_flags');
const { shortId, groupTag } = require('../src/mesh_bridge');

let t, gw, adminToken;
before(async () => {
  t = await boot();
  gw = t.gw;
  const admin = await t.register('Voice Admin', 'voice.admin@coroute.test');
  adminToken = admin.token;
});
after(async () => {
  await gw.shutdown();
});

async function setFlags(patch) {
  for (const [id, enabled] of Object.entries(patch)) {
    const r = await t.api('PUT', `/admin/features/${id}`, { enabled, reason: 'voice_reports_test' }, adminToken);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  }
}

let seq = 0;
async function createRide() {
  seq++;
  const lead = await t.register(`Lead V${seq}`, `vlead${seq}@coroute.test`);
  const convoy = (await t.api('POST', '/convoys', {
    name: `Voice Ride ${seq}`,
    start: { lat: 17.0, lng: 78.0, name: 'Start' },
    destination: 'End',
    destLat: 17.4,
    destLng: 78.0,
  }, lead.token)).json;
  const riderA = await t.register(`Ravi ${seq}`, `vravi${seq}@coroute.test`);
  const riderB = await t.register(`Kiran ${seq}`, `vkiran${seq}@coroute.test`);
  const riderC = await t.register(`Asha ${seq}`, `vasha${seq}@coroute.test`);
  assert.equal((await t.api('POST', '/convoys/join', { code: convoy.joinCode }, riderA.token)).status, 200);
  assert.equal((await t.api('POST', '/convoys/join', { code: convoy.joinCode }, riderB.token)).status, 200);
  assert.equal((await t.api('POST', '/convoys/join', { code: convoy.joinCode }, riderC.token)).status, 200);
  return { gid: convoy.groupId, lead, riderA, riderB, riderC };
}

function place(gid, user, lat, lng, heading = 0, speedKmh = 60) {
  const room = gw.convoys.rooms.get(gid);
  return gw.convoys.patchRider(room, user.user.userId, { lat, lng, heading, speedKmh });
}

function sealMeshFrame(key, { cls, origin, boot: b = 1, seq: s = 1, tSec = Math.floor(Date.now() / 1000), ttl = 4, payload }) {
  const h = Buffer.alloc(33);
  h[0] = 0xc5;
  h[1] = 0x21;
  h.writeUInt16BE(groupTag(key), 2);
  h[4] = cls & 7;
  h.writeUInt32BE(origin >>> 0, 5);
  h.writeUInt32BE(b >>> 0, 9);
  h.writeUInt32BE(s >>> 0, 13);
  h.writeUInt32BE(tSec >>> 0, 17);
  h[21] = ttl;
  h[22] = ttl;
  h.writeUInt32BE(origin >>> 0, 23);
  h[27] = 0x80;
  h[30] = 0x80;
  const nonce = Buffer.alloc(12);
  nonce.writeUInt32BE(origin >>> 0, 0);
  nonce.writeUInt32BE(b >>> 0, 4);
  nonce.writeUInt32BE(s >>> 0, 8);
  const c = crypto.createCipheriv('aes-256-gcm', key, nonce);
  c.setAAD(h.subarray(0, 22));
  const ct = Buffer.concat([c.update(payload), c.final()]);
  return Buffer.concat([h, ct, c.getAuthTag()]).toString('base64');
}

function encodeRoadReportPayload({ typeIndex, lat, lng, heading = 0, occurredAtMs = Date.now(), clientId, firstName }) {
  const lp = (s) => {
    const b = Buffer.from(s, 'utf8');
    return Buffer.concat([Buffer.from([b.length]), b]);
  };
  const head = Buffer.alloc(16);
  head[0] = 0x11;
  head[1] = typeIndex;
  head.writeInt32BE(Math.round(lat * 1e6), 2);
  head.writeInt32BE(Math.round(lng * 1e6), 6);
  head.writeUInt16BE(((heading % 360) + 360) % 360, 10);
  head.writeUInt32BE(Math.floor(occurredAtMs / 1000), 12);
  return Buffer.concat([head, lp(clientId), lp(firstName)]);
}

test('pure: 5 new voice feature switches default ON (switchable) & map to socket gates', () => {
  const expected = {
    voiceCommands: 'Riding',
    wakePhrase: 'Riding',
    spokenReports: 'Riding',
    personalAssistant: 'Riding',
    voiceNotes: 'Group',
  };
  for (const [id, group] of Object.entries(expected)) {
    const entry = CATALOG.find((f) => f.id === id);
    assert.ok(entry, `missing flag ${id}`);
    // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
    assert.equal(entry.defaultOn, true, `${id} must default ON`);
    assert.equal(entry.locked, false, `${id} must stay switchable`);
    assert.equal(entry.group, group);
  }
  assert.deepEqual(wsFeaturesFor({ type: 'ROAD_HAZARD_GONE' }), ['spokenReports']);
  assert.deepEqual(wsFeaturesFor({ type: 'VOICE_NOTE' }), ['voiceNotes']);
  assert.deepEqual(wsFeaturesFor({ type: 'SOS' }), []);
});

test('pure: RoadHazardRegistry whitelist, expiry per type, 2 gone votes & 50 m jolt permanent rule', () => {
  const reg = new RoadHazardRegistry();
  const baseNow = 10_000_000;

  // Arbitrary free-text rejected
  assert.throws(() => reg.ingestObservation({
    groupId: 'g1',
    userId: 'u1',
    source: 'VOICE',
    lat: 17.2,
    lng: 78.0,
    classification: 'FREE_TEXT_BOMB',
    now: baseNow,
  }), (err) => err.code === 'INVALID_HAZARD_TYPE');

  // Expiry per type: ANIMAL 30m, POLICE 90m, OIL 120m, ACCIDENT 60m, ROAD_CLOSED stays until gone/ride end
  const animal = reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_ani', userId: 'u1', source: 'VOICE',
    lat: 17.10, lng: 78.0, heading: 0, classification: 'ANIMAL', now: baseNow,
  }).pin;
  assert.equal(animal.expiresAt, baseNow + EXPIRY_MS_BY_TYPE.ANIMAL);
  assert.equal(shouldPersistPermanent(animal, { source: 'VOICE' }), false);

  const oil = reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_oil', userId: 'u2', source: 'VOICE',
    lat: 17.15, lng: 78.0, heading: 0, classification: 'OIL', now: baseNow,
  }).pin;
  assert.equal(oil.expiresAt, baseNow + 120 * 60000);

  const closed = reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_cls', userId: 'u3', source: 'VOICE',
    lat: 17.20, lng: 78.0, heading: 0, classification: 'ROAD_CLOSED', now: baseNow,
  }).pin;
  assert.equal(closed.expiresAt, null);

  reg.prune(baseNow + 31 * 60000);
  assert.equal(reg.pins.has('h_ani'), false, 'ANIMAL expires after 30 min');
  assert.equal(reg.pins.has('h_oil'), true, 'OIL still live before 120 min');
  assert.equal(reg.pins.has('h_cls'), true, 'ROAD_CLOSED does not expire on timer');

  // 2 distinct "gone" votes within 150 m remove ROAD_CLOSED
  const farVote = reg.voteGone({ groupId: 'g1', hazardId: 'h_cls', lat: 17.205, lng: 78.0, userId: 'u4', now: baseNow + 31 * 60000 });
  assert.equal(farVote.found, false);
  const v1 = reg.voteGone({ groupId: 'g1', hazardId: 'h_cls', lat: 17.2008, lng: 78.0, userId: 'u4', now: baseNow + 31 * 60000 });
  assert.equal(v1.found, true);
  assert.equal(v1.removed, false);
  const v2Same = reg.voteGone({ groupId: 'g1', hazardId: 'h_cls', lat: 17.2008, lng: 78.0, userId: 'u4', now: baseNow + 31 * 60000 });
  assert.equal(v2Same.removed, false, 'same rider voting twice does not count as 2 votes');
  const v2 = reg.voteGone({ groupId: 'g1', hazardId: 'h_cls', lat: 17.2008, lng: 78.0, userId: 'u5', now: baseNow + 31 * 60000 });
  assert.equal(v2.removed, true);
  assert.equal(reg.pins.has('h_cls'), false);

  // Permanent save rule: POTHOLE saved only on 2 voice riders OR 1 voice + jolt <= 50 m
  const voice1 = reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_ph1', userId: 'u1', source: 'VOICE',
    lat: 17.30, lng: 78.0, heading: 0, classification: 'POTHOLE', now: baseNow,
  }).pin;
  assert.equal(shouldPersistPermanent(voice1, { source: 'VOICE' }), false, 'single voice report never permanently saved');

  // Jolt 75 m away merges live (within 100 m) but NOT within 50 m -> still not permanent
  reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_jfar', userId: 'u1', source: 'SENSOR', isJolt: true, peakVerticalG: 2.2,
    lat: 17.30068, lng: 78.0, heading: 0, classification: 'POTHOLE', now: baseNow + 1000,
  });
  assert.equal(shouldPersistPermanent(voice1, { source: 'SENSOR' }), false, 'jolt > 50 m away must not mark voice+jolt permanent');

  // Jolt within 30 m marks voicePlusJolt true even from same rider
  reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_jnear', userId: 'u1', source: 'SENSOR', isJolt: true, peakVerticalG: 2.5,
    lat: 17.30025, lng: 78.0, heading: 0, classification: 'POTHOLE', now: baseNow + 2000,
  });
  assert.equal(shouldPersistPermanent(voice1, { source: 'SENSOR' }), true, '1 voice + jolt <= 50 m saves permanently');

  // Or 2 distinct riders reporting GRAVEL by voice
  const gr1 = reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_gr1', userId: 'u1', source: 'VOICE',
    lat: 17.35, lng: 78.0, heading: 0, classification: 'GRAVEL', now: baseNow,
  }).pin;
  assert.equal(shouldPersistPermanent(gr1, { source: 'VOICE' }), false);
  reg.ingestObservation({
    groupId: 'g1', hazardId: 'h_gr2', userId: 'u2', source: 'VOICE',
    lat: 17.3502, lng: 78.0, heading: 0, classification: 'GRAVEL', now: baseNow + 5000,
  });
  assert.equal(shouldPersistPermanent(gr1, { source: 'VOICE' }), true);
});

test('socket & REST: spokenReports OFF refuses rider voice report while Lead non-VOICE still works; ON allows all riders', async () => {
  await setFlags({ spokenReports: false, voiceNotes: false });
  const r = await createRide();
  place(r.gid, r.lead, 17.10, 78.0, 0, 60);
  place(r.gid, r.riderA, 17.11, 78.0, 0, 60);
  place(r.gid, r.riderB, 17.105, 78.0, 0, 60); // 550 m behind A (or behind hazard at 17.11)
  place(r.gid, r.riderC, 17.13, 78.0, 0, 60); // 2.2 km ahead of A (already past!)

  const wsLead = await t.joinRoom(r.lead.token, r.gid);
  const wsA = await t.joinRoom(r.riderA.token, r.gid);
  const wsB = await t.joinRoom(r.riderB.token, r.gid);
  const wsC = await t.joinRoom(r.riderC.token, r.gid);

  // Off: follower voice report rejected with 403 FEATURE_OFF
  wsA.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_off1', lat: 17.11, lng: 78.0, heading: 0, classification: 'SPEED_BREAKER' });
  const errOff = await wsA.next((m) => m.type === 'ERROR');
  assert.equal(errOff.code, 403);
  assert.equal(errOff.reason, 'FEATURE_OFF');

  // Off: Lead non-VOICE still works!
  wsLead.sendJson({ type: 'ROAD_HAZARD', hazardId: 'rh_lead_ok', lat: 17.25, lng: 78.0, heading: 0, classification: 'POTHOLE', severity: 'HIGH' });
  const leadAck = await wsLead.next((m) => m.type === 'ROAD_HAZARD_ACK');
  assert.equal(leadAck.hazardId, 'rh_lead_ok');

  // Turn spokenReports ON
  await setFlags({ spokenReports: true });

  // Non-VOICE follower is STILL rejected (Lead-only entitlement preserved for non-VOICE)
  wsA.sendJson({ type: 'ROAD_HAZARD', hazardId: 'vr_nonvoice', lat: 17.11, lng: 78.0, heading: 0, classification: 'POTHOLE' });
  const errEnt = await wsA.next((m) => m.type === 'ERROR');
  assert.equal(errEnt.code, 403);
  assert.equal(errEnt.reason, 'ENTITLEMENT_REQUIRED');

  // VOICE whitelist rejects invalid classification
  wsA.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_badtype', lat: 17.11, lng: 78.0, heading: 0, classification: 'ALIEN_SHIP' });
  const errBadType = await wsA.next((m) => m.type === 'ERROR');
  assert.equal(errBadType.code, 400);
  assert.equal(errBadType.reason, 'INVALID_HAZARD_TYPE');

  // Valid VOICE SPEED_BREAKER from follower A reaches B (behind) with reporterFirstName, never C (ahead)
  const storedBefore = (t.soda.collections.get('road_hazards') || new Map()).size;
  wsA.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_sb_1', lat: 17.11, lng: 78.0, heading: 0, classification: 'SPEED_BREAKER' });
  const ackA = await wsA.next((m) => m.type === 'ROAD_HAZARD_ACK');
  assert.equal(ackA.isNew, true);
  assert.equal(ackA.corroborationCount, 1);

  const bMsg = await wsB.next((m) => m.type === 'ROAD_HAZARD' && m.hazardId === 'vr_sb_1');
  assert.equal(bMsg.classification, 'SPEED_BREAKER');
  assert.equal(bMsg.source, 'VOICE');
  assert.equal(bMsg.reporterFirstName, 'Ravi');
  await sleep(40);
  assert.equal(wsC.inbox.some((m) => m.type === 'ROAD_HAZARD' && m.hazardId === 'vr_sb_1'), false, 'rider ahead hears nothing');

  // Single voice report must NOT be saved in permanent road_hazards yet
  const storedAfter1 = (t.soda.collections.get('road_hazards') || new Map()).size;
  assert.equal(storedAfter1, storedBefore, '1 voice report is not persisted permanently yet');

  // Rate limit: same rider A within 20 s -> 429 RATE_LIMITED
  wsA.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_too_soon', lat: 17.12, lng: 78.0, heading: 0, classification: 'POTHOLE' });
  const errRate = await wsA.next((m) => m.type === 'ERROR');
  assert.equal(errRate.code, 429);
  assert.equal(errRate.reason, 'RATE_LIMITED');

  // Idempotent retry of same hazardId is NOT rate limited
  wsA.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_sb_1', lat: 17.11, lng: 78.0, heading: 0, classification: 'SPEED_BREAKER' });
  const dupAck = await wsA.next((m) => m.type === 'ROAD_HAZARD_ACK');
  assert.equal(dupAck.duplicate, true);

  // 2nd rider B confirms within 100 m -> corroborationCount 2, permanent save triggers cleanly!
  wsB.sendJson({ type: 'ROAD_HAZARD', source: 'VOICE', hazardId: 'vr_sb_2', lat: 17.1102, lng: 78.0, heading: 0, classification: 'SPEED_BREAKER' });
  const ackB = await wsB.next((m) => m.type === 'ROAD_HAZARD_ACK');
  assert.equal(ackB.isNew, false);
  assert.equal(ackB.hazardId, 'vr_sb_1');
  assert.equal(ackB.corroborationCount, 2);
  await sleep(30);
  const storedAfter2 = [...(t.soda.collections.get('road_hazards') || new Map()).values()];
  assert.equal(storedAfter2.length, storedBefore + 1, '2 voice riders save SPEED_BREAKER permanently');
  assert.equal(storedAfter2.some((d) => JSON.stringify(d).includes('Ravi') || JSON.stringify(d).includes(r.riderA.user.userId)), false);

  // Two "gone" votes (1 WS, 1 REST twin) remove the live pin and broadcast ROAD_HAZARD_REMOVED
  wsA.sendJson({ type: 'ROAD_HAZARD_GONE', hazardId: 'vr_sb_1', lat: 17.1105, lng: 78.0 });
  const gone1 = await wsA.next((m) => m.type === 'ROAD_HAZARD_GONE_ACK');
  assert.equal(gone1.ok, true);
  assert.equal(gone1.removed, false);
  assert.equal(gone1.votes, 1);

  const gone2 = await t.api('POST', `/convoys/${r.gid}/road-hazards/gone`, { hazardId: 'vr_sb_1', lat: 17.1106, lng: 78.0 }, r.riderB.token);
  assert.equal(gone2.status, 200);
  assert.equal(gone2.json.removed, true);
  const removedMsg = await wsLead.next((m) => m.type === 'ROAD_HAZARD_REMOVED' && m.hazardId === 'vr_sb_1');
  assert.equal(removedMsg.hazardId, 'vr_sb_1');

  wsLead.close();
  wsA.close();
  wsB.close();
  wsC.close();
});

test('VOICE_NOTE: feature switch, 24 KB limit, 8 s duration limit, 1/30 s & 10/hr limits, room-only relay & no DB persistence', async () => {
  await setFlags({ voiceNotes: false });
  const r1 = await createRide();
  const r2 = await createRide();
  const ws1a = await t.joinRoom(r1.riderA.token, r1.gid);
  const ws1b = await t.joinRoom(r1.riderB.token, r1.gid);
  const ws2a = await t.joinRoom(r2.riderA.token, r2.gid);

  const smallAudio = Buffer.alloc(1200, 7).toString('base64');

  // Switch OFF -> 403 FEATURE_OFF
  ws1a.sendJson({ type: 'VOICE_NOTE', clientId: 'vn_off', codec: 'opus1', audio: smallAudio, durationMs: 2500, transcript: 'Chai stop' });
  const errOff = await ws1a.next((m) => m.type === 'ERROR');
  assert.equal(errOff.code, 403);
  assert.equal(errOff.reason, 'FEATURE_OFF');

  await setFlags({ voiceNotes: true });

  // Oversized audio > 24 KB -> 413 VOICE_NOTE_TOO_LARGE
  const hugeAudio = Buffer.alloc(24 * 1024 + 10, 5).toString('base64');
  ws1a.sendJson({ type: 'VOICE_NOTE', clientId: 'vn_big', codec: 'opus1', audio: hugeAudio, durationMs: 4000, transcript: 'Too large' });
  const errBig = await ws1a.next((m) => m.type === 'ERROR');
  assert.equal(errBig.code, 413);
  assert.equal(errBig.reason, 'VOICE_NOTE_TOO_LARGE');

  // Too long duration > 8 s -> 400 VOICE_NOTE_TOO_LONG
  ws1a.sendJson({ type: 'VOICE_NOTE', clientId: 'vn_long', codec: 'opus1', audio: smallAudio, durationMs: 9500, transcript: 'Too long' });
  const errLong = await ws1a.next((m) => m.type === 'ERROR');
  assert.equal(errLong.code, 400);
  assert.equal(errLong.reason, 'VOICE_NOTE_TOO_LONG');

  // Valid note relayed ONLY to same room r1 (not sender, not room r2)
  ws1a.sendJson({ type: 'VOICE_NOTE', clientId: 'vn_ok1', codec: 'opus1', audio: smallAudio, durationMs: 3200, transcript: 'Chai stop ahead' });
  const vnAck = await ws1a.next((m) => m.type === 'VOICE_NOTE_ACK');
  assert.equal(vnAck.noteId, 'vn_ok1');
  const noteB = await ws1b.next((m) => m.type === 'VOICE_NOTE');
  assert.equal(noteB.fromName, 'Ravi');
  assert.equal(noteB.transcript, 'Chai stop ahead');
  assert.equal(noteB.durationMs, 3200);
  await sleep(40);
  assert.equal(ws2a.inbox.some((m) => m.type === 'VOICE_NOTE'), false, 'room 2 never receives room 1 voice note');
  assert.equal(ws1a.inbox.some((m) => m.type === 'VOICE_NOTE'), false, 'sender does not get echoed own voice note');

  // Rate limit: 1 per 30 s
  ws1a.sendJson({ type: 'VOICE_NOTE', clientId: 'vn_rate1', codec: 'opus1', audio: smallAudio, durationMs: 1500, transcript: 'Second' });
  const err30s = await ws1a.next((m) => m.type === 'ERROR');
  assert.equal(err30s.code, 429);
  assert.equal(err30s.reason, 'RATE_LIMITED');

  // Verify 10/hour limit directly via deterministic clock
  const hub = gw.hub;
  let now = Date.now() + 60_000;
  for (let i = 0; i < 10; i++) {
    now += 35_000; // > 30s between each
    await hub.ingestVoiceNote(r2.gid, r2.riderB.user, {
      clientId: `vn_hr_${i}`, codec: 'opus1', audio: smallAudio, durationMs: 1000, transcript: `Note ${i}`,
    }, { now });
  }
  await assert.rejects(
    () => hub.ingestVoiceNote(r2.gid, r2.riderB.user, {
      clientId: 'vn_hr_11', codec: 'opus1', audio: smallAudio, durationMs: 1000, transcript: 'Eleventh',
    }, { now: now + 35_000 }),
    (err) => err.status === 429 && err.reason === 'RATE_LIMITED',
  );

  // REST twin works for riderB (once per 30s, never stored in road_hazards)
  const restRes = await t.api('POST', `/convoys/${r1.gid}/voice-note`, {
    clientId: 'vn_rest_1', codec: 'opus1', audio: smallAudio, durationMs: 1800, transcript: 'Via REST',
  }, r1.riderB.token);
  assert.equal(restRes.status, 200);
  const noteA = await ws1a.next((m) => m.type === 'VOICE_NOTE' && m.noteId === 'vn_rest_1');
  assert.equal(noteA.transcript, 'Via REST');

  // Verify no VOICE_NOTE written to events or road_hazards DB
  const evts = (await t.gw.repo.listEvents(r1.gid)).filter((e) => e.type === 'VOICE_NOTE');
  assert.equal(evts.length, 0);

  // sentAt clamping ([now - 10 min, now]) and dropping notes older than 10 min
  const t0 = now + 120_000;
  ws1a.inbox.length = 0;
  ws1b.inbox.length = 0;
  const expiredAck = await hub.ingestVoiceNote(r1.gid, r1.riderA.user, {
    clientId: 'vn_expired', codec: 'opus1', audio: smallAudio, durationMs: 1200,
    transcript: 'Too old', sentAt: t0 - (10 * 60_000 + 1),
  }, { now: t0 });
  assert.equal(expiredAck.dropped, true);
  assert.equal(expiredAck.reason, 'EXPIRED');
  await sleep(30);
  assert.equal(ws1b.inbox.some((m) => m.noteId === 'vn_expired'), false, 'notes older than 10 min are dropped');

  const futureAck = await hub.ingestVoiceNote(r1.gid, r1.riderA.user, {
    clientId: 'vn_future', codec: 'opus1', audio: smallAudio, durationMs: 1200,
    transcript: 'Clock skew future', sentAt: t0 + 300_000,
  }, { now: t0 });
  assert.ok(!futureAck.dropped);
  const clampedFuture = await ws1b.next((m) => m.noteId === 'vn_future');
  assert.equal(clampedFuture.sentAt, t0, 'future sentAt is clamped down to server now');

  const recentSentAt = t0 - 120_000;
  await hub.ingestVoiceNote(r1.gid, r1.riderA.user, {
    clientId: 'vn_recent', codec: 'opus1', audio: smallAudio, durationMs: 1200,
    transcript: 'Queued 2m ago', sentAt: recentSentAt,
  }, { now: t0 + 40_000 });
  const preservedRecent = await ws1b.next((m) => m.noteId === 'vn_recent');
  assert.equal(preservedRecent.sentAt, recentSentAt, 'sentAt within [now - 10 min, now] is preserved');

  ws1a.close();
  ws1b.close();
  ws2a.close();
});

test('BLE mesh bridge: offline ROAD_REPORT frame forwards over MESH_BRIDGE into group room', async () => {
  await setFlags({ spokenReports: true, offlineMesh: true });
  const r = await createRide();
  place(r.gid, r.lead, 17.20, 78.20, 0, 50);
  place(r.gid, r.riderB, 17.195, 78.20, 0, 50); // behind hazard
  place(r.gid, r.riderA, 17.20, 78.20, 0, 50);

  const wsLead = await t.joinRoom(r.lead.token, r.gid);
  const wsB = await t.joinRoom(r.riderB.token, r.gid);
  wsLead.sendJson({ type: 'MESH_HELLO', caps: 0x07 });
  const mk = await wsLead.next((m) => m.type === 'MESH_KEY');
  const key = Buffer.from(mk.key, 'base64');

  const payload = encodeRoadReportPayload({
    typeIndex: SPOKEN_REPORT_TYPES.indexOf('OIL'),
    lat: 17.20,
    lng: 78.20,
    heading: 0,
    clientId: 'mesh_rr_oil_1',
    firstName: 'Ravi',
  });
  const frame = sealMeshFrame(key, {
    cls: 1, // CLASS.ALERT
    origin: shortId(r.riderA.user.userId),
    seq: 42,
    payload,
  });

  wsLead.sendJson({ type: 'MESH_BRIDGE', f: [frame] });
  const ack = await wsLead.next((m) => m.type === 'MESH_BRIDGE_ACK');
  assert.equal(ack.n, 1);

  const bridged = await wsB.next((m) => m.type === 'ROAD_HAZARD' && m.hazardId === 'mesh_rr_oil_1');
  assert.equal(bridged.classification, 'OIL');
  assert.equal(bridged.source, 'VOICE');
  assert.equal(bridged.reporterFirstName, 'Ravi');

  wsLead.close();
  wsB.close();
});
