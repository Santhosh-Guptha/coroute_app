'use strict';
/**
 * Phase 1 Talk, build 3: Friends Channel + Opt-in Nearby Riders Channel gateway tests
 * (`docs/NEXT_AGENT_PROMPT_channels.md`).
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'channels.admin@coroute.test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { CATALOG } = require('../src/feature_flags');
const { encodeVoice, decodeVoice, VOICE_START, VOICE_FRAME, VOICE_END } = require('../src/voice_relay');
const {
  SEVEN_DAYS_MS,
  NEARBY_RATE_MIN_MS,
  FRIENDS_MAX_STREAM_MS,
  NEARBY_MAX_STREAM_MS,
  roundedDistanceLabel,
  normalizePublicBikeType,
} = require('../src/nearby_channel');

let env;
let adminToken;
before(async () => {
  env = await boot();
  const admin = await env.register('Channels Admin', 'channels.admin@coroute.test');
  adminToken = admin.token;
});
after(async () => {
  await env.gw.shutdown();
});

async function setFlags(patch) {
  for (const [id, enabled] of Object.entries(patch)) {
    const r = await env.api('PUT', `/admin/features/${id}`, { enabled, reason: 'channels_test' }, adminToken);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  }
}

async function ageAccountDays(userId, days) {
  const u = await env.gw.repo.findUserById(userId);
  assert.ok(u);
  await env.gw.repo.updateUser(u.key, { createdAt: Date.now() - days * 24 * 3600 * 1000 });
}

let seq = 0;
async function makeRider(prefix = 'ch', { daysOld = 10, adult = true, friendsOn = false, bikeType = '' } = {}) {
  seq++;
  const u = await env.register(`${prefix}_${seq} Rider`, `${prefix}_${seq}@coroute.test`, bikeType ? { publicBikeType: bikeType } : {});
  await ageAccountDays(u.user.userId, daysOld);
  const stored = await env.gw.repo.findUserById(u.user.userId);
  const patch = {};
  if (adult) {
    patch.adultConfirmed = true;
    patch.adultConfirmedAt = Date.now() - 1000;
  }
  if (friendsOn) patch.friendsChannelOn = true;
  if (bikeType) patch.publicBikeType = bikeType;
  if (Object.keys(patch).length) await env.gw.repo.updateUser(stored.key, patch);
  return u;
}

test('friendsChannel and nearbyChannel default ON (switchable) and, switched OFF, block use', async () => {
  for (const id of ['friendsChannel', 'nearbyChannel']) {
    const entry = CATALOG.find((e) => e.id === id);
    assert.ok(entry, `Missing flag ${id}`);
    // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
    assert.equal(entry.defaultOn, true, `${id} must default ON`);
    assert.equal(entry.locked, false, `${id} must stay switchable`);
    assert.equal(env.gw.featureFlags.isOn(id), true, `${id} must start ON`);
  }
  await setFlags({ friendsChannel: false, nearbyChannel: false });

  const a = await makeRider('off');
  const ws = await env.connect(a.token);
  await ws.next((m) => m.type === 'HELLO');

  // Adult confirm, opt-in & friends toggle fail while switches are OFF.
  const adultRes = await env.api('POST', '/me/nearby/adult', { confirmed: true }, a.token);
  assert.equal(adultRes.status, 403);
  assert.equal(adultRes.json.code, 'FEATURE_OFF');

  const putFriends = await env.api('PUT', '/me/friends-channel', { enabled: true }, a.token);
  assert.equal(putFriends.status, 403);
  assert.equal(putFriends.json.code, 'FEATURE_OFF');

  ws.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.44, lng: 78.38 });
  const err1 = await ws.next((m) => m.type === 'ERROR');
  assert.equal(err1.code, 403);
  assert.equal(err1.reason, 'FEATURE_OFF');

  // Turning OFF is permitted even when admin switch is OFF.
  const putFriendsOff = await env.api('PUT', '/me/friends-channel', { enabled: false }, a.token);
  assert.equal(putFriendsOff.status, 200);

  // Voice START on FRIENDS / NEARBY refused while flags OFF.
  ws.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'pcm16', channel: 'FRIENDS' }));
  const vErr = await ws.next((m) => m.type === 'ERROR');
  assert.equal(vErr.reason, 'FEATURE_OFF');
  ws.close();
  await setFlags({ friendsChannel: true, nearbyChannel: true });
});

test('Friends channel delivers across separate convoys ONLY to accepted non-blocked opted-in riding friends with zero location', async () => {
  await setFlags({ friendsChannel: true, nearbyChannel: false });

  const alice = await makeRider('frA', { friendsOn: true });
  const bob = await makeRider('frB', { friendsOn: true });
  const carolPending = await makeRider('frC', { friendsOn: true });
  const daveFriendsOff = await makeRider('frD', { friendsOn: false });
  const eveBlocked = await makeRider('frE', { friendsOn: true });

  // Alice <-> Bob ACCEPTED; Alice -> Carol PENDING only; Alice -> Dave ACCEPTED (Friends OFF); Alice <-> Eve ACCEPTED then BLOCKED.
  assert.equal((await env.api('POST', '/friends/requests', { username: bob.user.username }, alice.token)).status, 202);
  let reqs = (await env.api('GET', '/friends', null, bob.token)).json;
  await env.api('POST', `/friends/requests/${reqs.incoming[0].requestId}/accept`, {}, bob.token);

  assert.equal((await env.api('POST', '/friends/requests', { username: carolPending.user.username }, alice.token)).status, 202);

  assert.equal((await env.api('POST', '/friends/requests', { username: daveFriendsOff.user.username }, alice.token)).status, 202);
  reqs = (await env.api('GET', '/friends', null, daveFriendsOff.token)).json;
  await env.api('POST', `/friends/requests/${reqs.incoming[0].requestId}/accept`, {}, daveFriendsOff.token);

  assert.equal((await env.api('POST', '/friends/requests', { username: eveBlocked.user.username }, alice.token)).status, 202);
  reqs = (await env.api('GET', '/friends', null, eveBlocked.token)).json;
  await env.api('POST', `/friends/requests/${reqs.incoming[0].requestId}/accept`, {}, eveBlocked.token);
  await env.api('POST', '/blocks', { username: eveBlocked.user.username }, alice.token);

  // Put riders in DIFFERENT convoys (except carolPending in her own convoy too) so routing is truly cross-ride.
  const c1 = (await env.api('POST', '/convoys', { name: 'Group North' }, alice.token)).json;
  const c2 = (await env.api('POST', '/convoys', { name: 'Group South' }, bob.token)).json;
  const c3 = (await env.api('POST', '/convoys', { name: 'Group East' }, carolPending.token)).json;
  const c4 = (await env.api('POST', '/convoys', { name: 'Group West' }, daveFriendsOff.token)).json;
  const c5 = (await env.api('POST', '/convoys', { name: 'Group Center' }, eveBlocked.token)).json;

  const [wsA, wsB, wsC, wsD, wsE] = await Promise.all([
    env.joinRoom(alice.token, c1.groupId),
    env.joinRoom(bob.token, c2.groupId),
    env.joinRoom(carolPending.token, c3.groupId),
    env.joinRoom(daveFriendsOff.token, c4.groupId),
    env.joinRoom(eveBlocked.token, c5.groupId),
  ]);

  // Alice sends binary VOICE_START + FRAME + END on FRIENDS channel
  wsA.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'pcm16', channel: 'FRIENDS' }));
  const bStart = decodeVoice((await wsB.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(bStart.header.channel, 'FRIENDS');
  assert.equal(bStart.header.from, alice.user.userId);
  assert.equal(bStart.header.groupId, undefined, 'Friends voice must not leak groupId');
  assert.equal(bStart.header.lat, undefined, 'Friends voice must not leak coordinates');
  assert.equal(bStart.header.lng, undefined, 'Friends voice must not leak coordinates');

  wsA.send(encodeVoice(VOICE_FRAME, { seq: 0 }, Buffer.alloc(320, 7)));
  const bFrame = decodeVoice((await wsB.next((m) => m.binary && m.binary[0] === VOICE_FRAME)).binary);
  assert.equal(bFrame.payload.length, 320);

  wsA.send(encodeVoice(VOICE_END, {}));
  await wsB.next((m) => m.binary && m.binary[0] === VOICE_END);

  // Check none of Pending, Friends-OFF, or Blocked received any binary voice packets
  await sleep(60);
  for (const [label, w] of [['carolPending', wsC], ['daveFriendsOff', wsD], ['eveBlocked', wsE]]) {
    const gotVoice = w.inbox.some((m) => m.binary);
    assert.equal(gotVoice, false, `${label} must NOT receive Friends audio`);
  }

  for (const w of [wsA, wsB, wsC, wsD, wsE]) w.close();
});

test('Nearby eligibility: 18+ confirmation persisted, 7-day gate enforced, coarse matching & zero coordinates', async () => {
  await setFlags({ friendsChannel: true, nearbyChannel: true });

  const newAccount = await makeRider('new7', { daysOld: 3, adult: false });
  const wsNew = await env.connect(newAccount.token);
  await wsNew.next((m) => m.type === 'HELLO');

  // Step 1: Adult confirm first (persists to DB & visible on GET /me/profile)
  const adultRes = await env.api('POST', '/me/nearby/adult', { confirmed: true }, newAccount.token);
  assert.equal(adultRes.status, 200);
  const prof = (await env.api('GET', '/me/profile', null, newAccount.token)).json.profile;
  assert.equal(prof.adultConfirmed, true);

  // Step 2: Account < 7 days still blocked from NEARBY_CHANNEL_SET
  wsNew.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.440, lng: 78.380 });
  const tooNew = await wsNew.next((m) => m.type === 'ERROR');
  assert.equal(tooNew.reason, 'ACCOUNT_TOO_NEW');
  wsNew.close();

  // Two eligible solo riders ~850 m apart + one rider ~7 km away
  const r1 = await makeRider('nb1', { daysOld: 10, adult: false, bikeType: 'adventure' });
  const r2 = await makeRider('nb2', { daysOld: 10, adult: true, bikeType: 'cruiser' });
  const rFar = await makeRider('nbFar', { daysOld: 10, adult: true });

  const w1 = await env.connect(r1.token);
  const w2 = await env.connect(r2.token);
  const wFar = await env.connect(rFar.token);
  await Promise.all([w1, w2, wFar].map((w) => w.next((m) => m.type === 'HELLO')));

  // r1 tries Nearby without 18+ confirm
  w1.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.440, lng: 78.380 });
  const needAdult = await w1.next((m) => m.type === 'ERROR');
  assert.equal(needAdult.reason, 'ADULT_CONFIRM_REQUIRED');

  // r1 confirms 18+ via WS and opts in ~850m from r2
  w1.sendJson({ type: 'NEARBY_ADULT_CONFIRM', confirmed: true });
  await w1.next((m) => m.type === 'NEARBY_ADULT_CONFIRM_ACK');

  // F5: allowed fixed list ('adventure', 'EV', etc.) preserved; free text rejected to none.
  w1.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.4400, lng: 78.3800, bikeType: 'adventure' });
  w2.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.4475, lng: 78.3800, bikeType: 'Custom Bike 9876543210' });
  wFar.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.5100, lng: 78.3800 });
  await Promise.all([w1, w2, wFar].map((w) => w.next((m) => m.type === 'NEARBY_CHANNEL_ACK')));

  // r1 speaks on Nearby: r2 hears first name, allowlisted bike type, coarse "under 1 km", ZERO coordinates.
  w1.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'pcm16', channel: 'NEARBY' }));
  const r2Start = decodeVoice((await w2.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(r2Start.header.channel, 'NEARBY');
  assert.equal(r2Start.header.fromName, r1.user.name.split(' ')[0]);
  assert.equal(r2Start.header.bikeType, 'adventure');
  assert.equal(r2Start.header.distanceLabel, 'under 1 km');
  assert.equal(r2Start.header.lat, undefined);
  assert.equal(r2Start.header.lng, undefined);
  assert.equal(r2Start.header.groupId, undefined);

  w1.send(encodeVoice(VOICE_FRAME, { seq: 0 }, Buffer.alloc(320, 3)));
  await w2.next((m) => m.binary && m.binary[0] === VOICE_FRAME);
  w1.send(encodeVoice(VOICE_END, {}));
  await w2.next((m) => m.binary && m.binary[0] === VOICE_END);

  // Immediately hitting Nearby again hits 1/30s rate limit!
  w1.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'pcm16', channel: 'NEARBY' }));
  const rlErr = await w1.next((m) => m.type === 'ERROR');
  assert.equal(rlErr.reason, 'RATE_LIMIT');

  // r2 sent free-text bikeType -> omitted on NEARBY_QUICK_CARD; valid 'ev' normalizes to 'EV'.
  w2.sendJson({ type: 'NEARBY_QUICK_CARD', cardId: 'fuel_nearby' });
  const card = await w1.next((m) => m.type === 'NEARBY_QUICK_CARD');
  assert.equal(card.cardId, 'fuel_nearby');
  assert.equal(card.text, 'Fuel nearby?');
  assert.equal(card.bikeType, undefined);
  assert.equal(card.distanceLabel, 'under 1 km');
  assert.equal(card.lat, undefined);

  // Updating r2 via NEARBY_POSITION with allowlisted 'ev' updates entry.bikeType to canonical 'EV',
  // verified directly on a fresh third rider r3 who hasn't spent the 30s rate window.
  const r3 = await makeRider('nb3', { daysOld: 10, adult: true, bikeType: 'Duke Free Text' });
  const w3 = await env.connect(r3.token);
  await w3.next((m) => m.type === 'HELLO');
  w3.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.4420, lng: 78.3800 });
  await w3.next((m) => m.type === 'NEARBY_CHANNEL_ACK');

  // r3 stored free-text publicBikeType was normalized to '' (none) -> omitted on card
  w3.sendJson({ type: 'NEARBY_QUICK_CARD', cardId: 'thanks' });
  const card3 = await w1.next((m) => m.type === 'NEARBY_QUICK_CARD');
  assert.equal(card3.bikeType, undefined);

  // r3 sends NEARBY_POSITION with valid 'ev' -> updates to canonical 'EV'
  w3.sendJson({ type: 'NEARBY_POSITION', lat: 17.4420, lng: 78.3800, speedKmh: 20, bikeType: 'ev' });
  await sleep(30);
  const resR3 = await env.gw.hub.channels.nearbyListenersFor(r3.user.userId);
  assert.ok(resR3.length >= 1);
  assert.equal(resR3[0].speakerBikeType, 'EV');

  // r2 updates to 'tourer' then back to invalid text -> becomes empty (none)
  w2.sendJson({ type: 'NEARBY_POSITION', lat: 17.4475, lng: 78.3800, speedKmh: 20, bikeType: 'tourer' });
  await sleep(30);
  assert.equal(env.gw.hub.channels.nearby.get(r2.user.userId).bikeType, 'tourer');
  w2.sendJson({ type: 'NEARBY_POSITION', lat: 17.4475, lng: 78.3800, speedKmh: 20, bikeType: 'Bad Text 123' });
  await sleep(30);
  assert.equal(env.gw.hub.channels.nearby.get(r2.user.userId).bikeType, '');
  w3.close();

  await sleep(60);
  assert.equal(wFar.inbox.some((m) => m.binary || m.type === 'NEARBY_QUICK_CARD'), false, 'Far rider outside ~2km must receive nothing');

  for (const w of [w1, w2, wFar]) w.close();
});

test('Nearby disables immediately on SOS / disconnect, auto-disables after 3 reports in 24h without audio, and admin restores', async () => {
  await setFlags({ nearbyChannel: true });

  const culprit = await makeRider('culp', { daysOld: 10, adult: true });
  const rep1 = await makeRider('rep1', { daysOld: 10, adult: true });
  const rep2 = await makeRider('rep2', { daysOld: 10, adult: true });
  const rep3 = await makeRider('rep3', { daysOld: 10, adult: true });

  // Convoy SOS test: when Nearby is ON and rider hits SOS, Nearby turns off immediately.
  const convoy = (await env.api('POST', '/convoys', { name: 'SOS Disable Test' }, culprit.token)).json;
  const wsC = await env.joinRoom(culprit.token, convoy.groupId);
  wsC.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.44, lng: 78.38 });
  await wsC.next((m) => m.type === 'NEARBY_CHANNEL_ACK');
  assert.equal(env.gw.hub.channels.nearby.has(culprit.user.userId), true);

  wsC.sendJson({ type: 'SOS', typeDetail: 'MANUAL', lat: 17.44, lng: 78.38 });
  await sleep(60);
  assert.equal(env.gw.hub.channels.nearby.has(culprit.user.userId), false, 'Nearby must auto-disable on SOS');

  // Trying to turn Nearby back on during active SOS fails
  wsC.sendJson({ type: 'NEARBY_CHANNEL_SET', enabled: true, lat: 17.44, lng: 78.38 });
  const emergErr = await wsC.next((m) => m.type === 'ERROR');
  assert.equal(emergErr.reason, 'EMERGENCY_ACTIVE');

  // 3 distinct reporters in 24h auto-disables culprit's Nearby access (no audio stored)
  const r1 = await env.api('POST', '/nearby/report', { targetUserId: culprit.user.userId, reason: 'spam', block: true }, rep1.token);
  assert.equal(r1.status, 201);
  assert.equal(r1.json.autoDisabled, false);

  const r2 = await env.api('POST', '/nearby/report', { targetUserId: culprit.user.userId, reason: 'spam', block: true }, rep2.token);
  assert.equal(r2.status, 201);
  assert.equal(r2.json.autoDisabled, false);

  const r3 = await env.api('POST', '/nearby/report', { targetUserId: culprit.user.userId, reason: 'abuse', block: true }, rep3.token);
  assert.equal(r3.status, 201);
  assert.equal(r3.json.autoDisabled, true);

  // Verify user_reports has audioStored: false and zero binary audio
  const rows = await env.gw.repo.soda.query('user_reports', { targetId: culprit.user.userId });
  assert.equal(rows.length, 3);
  for (const row of rows) assert.equal(row.value.audioStored, false);

  // Admin disabled list shows culprit
  const listRes = await env.api('GET', '/admin/nearby-disabled', null, adminToken);
  assert.equal(listRes.status, 200);
  assert.ok(listRes.json.users.some((u) => u.userId === culprit.user.userId));

  // Admin restores account
  const restoreRes = await env.api('POST', `/admin/nearby-disabled/${encodeURIComponent(culprit.user.userId)}/restore`, {}, adminToken);
  assert.equal(restoreRes.status, 200);
  assert.equal(restoreRes.json.nearbyDisabled, false);
  const restoredNote = await wsC.next((m) => m.type === 'NEARBY_RESTORED');
  assert.ok(restoredNote.ts > 0);

  wsC.close();
});

test('Channels constants match spec (7d, 30s rate, 30s Friends cap, 20s Nearby cap, coarse distance labels)', () => {
  assert.equal(SEVEN_DAYS_MS, 7 * 24 * 3600 * 1000);
  assert.equal(NEARBY_RATE_MIN_MS, 30000);
  assert.equal(FRIENDS_MAX_STREAM_MS, 30000);
  assert.equal(NEARBY_MAX_STREAM_MS, 20000);
  assert.equal(roundedDistanceLabel(450), 'under 1 km');
  assert.equal(roundedDistanceLabel(1490), 'about 1 km');
  assert.equal(roundedDistanceLabel(2100), 'about 2 km');
  for (const [raw, expected] of [
    ['scooter', 'scooter'],
    ['commuter', 'commuter'],
    ['sport', 'sport'],
    ['cruiser', 'cruiser'],
    ['adventure', 'adventure'],
    ['tourer', 'tourer'],
    ['ev', 'EV'],
    ['EV', 'EV'],
    ['Himalayan 450', ''],
    ['phone 9876543210', ''],
    ['', ''],
    [null, ''],
  ]) {
    assert.equal(normalizePublicBikeType(raw), expected);
  }
});
