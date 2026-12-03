'use strict';
/**
 * Phase 1 Talk, build 2: Three-way voice gateway tests (`docs/NEXT_AGENT_PROMPT_three_way_voice.md`).
 * - Admin switches (`threeWayVoice`, `directVoice`, `voiceDataMeter`) exist and default OFF.
 * - With `threeWayVoice` OFF: `talkId` and `skipUsers` are ignored (exact legacy behavior).
 * - With `threeWayVoice` ON:
 *   * `talkId` passes through START, FRAME (PCM & compact Opus) and END unchanged.
 *   * Receiver-side duplicate for same `(from, talkId)` is never relayed twice by the server.
 *   * Split delivery (`skipUsers`) skips close-link riders cleanly while relaying to remote riders.
 *   * `applyRemote` peer handback deduplicates duplicate `talkId` across nodes too.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'voice3w.admin@coroute.test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { CATALOG } = require('../src/feature_flags');
const { encodeVoice, decodeVoice, VOICE_START, VOICE_FRAME, VOICE_END } = require('../src/voice_relay');

let env;
let adminToken;
before(async () => {
  env = await boot();
  const admin = await env.register('Voice3W Admin', 'voice3w.admin@coroute.test');
  adminToken = admin.token;
});
after(async () => {
  await env.gw.shutdown();
});

async function setFlags(patch) {
  for (const [id, enabled] of Object.entries(patch)) {
    const r = await env.api('PUT', `/admin/features/${id}`, { enabled, reason: 'three_way_voice_test' }, adminToken);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  }
}

let seq = 0;
async function setupGroup(count = 3) {
  seq++;
  const users = [];
  for (let i = 0; i < count; i++) {
    users.push(await env.register(`R3W_${seq}_${i}`, `r3w_${seq}_${i}@coroute.test`));
  }
  const c = (await env.api('POST', '/convoys', { name: `ThreeWay ${seq}` }, users[0].token)).json;
  for (const u of users.slice(1)) {
    assert.equal((await env.api('POST', '/convoys/join', { code: c.joinCode }, u.token)).status, 200);
  }
  return { users, groupId: c.groupId };
}

test('three-way voice admin switches default ON in catalog (still switchable)', () => {
  for (const id of ['threeWayVoice', 'directVoice', 'voiceDataMeter']) {
    const entry = CATALOG.find((e) => e.id === id);
    assert.ok(entry, `Missing flag ${id}`);
    // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
    assert.equal(entry.defaultOn, true, `${id} must default ON`);
    assert.equal(entry.locked, false, `${id} must stay switchable`);
    assert.equal(env.gw.featureFlags.isOn(id), true, `${id} runtime must start ON`);
  }
});

test('threeWayVoice OFF ignores talkId and skipUsers (exact legacy behavior)', async () => {
  await setFlags({ threeWayVoice: false, directVoice: false, voiceDataMeter: false });
  const { users, groupId } = await setupGroup(2);
  const [a, b] = await Promise.all(users.map((u) => env.joinRoom(u.token, groupId)));
  a.sendJson({ type: 'VOICE_CAPS', codecs: ['opus1', 'pcm16'] });
  b.sendJson({ type: 'VOICE_CAPS', codecs: ['opus1', 'pcm16'] });
  await Promise.all([a, b].map((w) => w.next((m) => m.type === 'VOICE_CODEC')));

  a.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'opus1', talkId: 'tv_legacy_01', skipUsers: [users[1].user.userId] }));
  const st = decodeVoice((await b.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(st.header.talkId, undefined, 'talkId suppressed when threeWayVoice is OFF');

  a.send(encodeVoice(VOICE_FRAME, { seq: 0, talkId: 'tv_legacy_01' }, Buffer.from([0, 2, 1, 2])));
  const fr = decodeVoice((await b.next((m) => m.binary && m.binary[0] === VOICE_FRAME)).binary);
  assert.equal(fr.header.talkId, undefined);
  assert.deepEqual(Object.keys(fr.header).sort(), ['codec', 'from', 'seq', 'streamId']);

  a.send(encodeVoice(VOICE_END, { talkId: 'tv_legacy_01' }));
  await b.next((m) => m.binary && m.binary[0] === VOICE_END);
  a.close();
  b.close();
});

test('threeWayVoice ON preserves talkId, deduplicates ONLY active parallel sockets, allows sequential END/drop restart, and honors split skipUsers', async () => {
  await setFlags({ threeWayVoice: true, directVoice: true, voiceDataMeter: true });
  const { users, groupId } = await setupGroup(3);
  const [a, b, c] = await Promise.all(users.map((u) => env.joinRoom(u.token, groupId)));
  const aSecond = await env.joinRoom(users[0].token, groupId);
  for (const w of [a, b, c]) w.sendJson({ type: 'VOICE_CAPS', codecs: ['opus1', 'pcm16'] });
  await Promise.all([a, b, c].map((w) => w.next((m) => m.type === 'VOICE_CODEC')));

  // Split: b got direct close audio, c must get gateway audio with identical talkId.
  const talkId = 'tv_split_101';
  a.send(encodeVoice(VOICE_START, {
    sampleRate: 16000,
    codec: 'opus1',
    talkId,
    skipUsers: [users[1].user.userId],
  }));
  const stC = decodeVoice((await c.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(stC.header.talkId, talkId);

  // While `a` is STILL ACTIVE with `talkId`, a concurrent second socket (`aSecond`) or peer `applyRemote` must be deduped.
  const duringLiveStarts = c.inbox.filter((m) => m.binary && m.binary[0] === VOICE_START).length;
  aSecond.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'opus1', talkId }));
  const dedupedMsg = await aSecond.next((m) => m.type === 'VOICE_DEDUPED');
  assert.equal(dedupedMsg.talkId, talkId);
  env.gw.hub.applyRemoteVoice(groupId, VOICE_START, {
    streamId: 'remote_dup_active',
    from: users[0].user.userId,
    fromName: users[0].user.name,
    to: null,
    channel: 'ALL',
    codec: 'pcm16',
    sampleRate: 16000,
    talkId,
  }, null);
  await sleep(50);
  assert.equal(
    c.inbox.filter((m) => m.binary && m.binary[0] === VOICE_START).length,
    duringLiveStarts,
    'active parallel socket / remote duplicate is suppressed while live',
  );

  const opusPayload = Buffer.from([0, 3, 7, 8, 9]);
  a.send(encodeVoice(VOICE_FRAME, { seq: 1, talkId }, opusPayload));
  const frC = decodeVoice((await c.next((m) => m.binary && m.binary[0] === VOICE_FRAME)).binary);
  assert.equal(frC.header.talkId, talkId);
  assert.deepEqual([...frC.payload], [...opusPayload]);

  a.send(encodeVoice(VOICE_END, { talkId }));
  const endC = decodeVoice((await c.next((m) => m.binary && m.binary[0] === VOICE_END)).binary);
  assert.equal(endC.header.talkId, talkId);

  await sleep(60);
  assert.equal(b.inbox.filter((m) => m.binary).length, 0, 'b in skipUsers receives zero duplicate gateway frames');

  // F1: sequential START with the SAME talkId AFTER END/drop (weak-signal clip burst or /voice -> /ws restart) MUST relay!
  aSecond.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'opus1', talkId }));
  const restartedStart = decodeVoice((await c.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(restartedStart.header.talkId, talkId);
  aSecond.send(encodeVoice(VOICE_END, { talkId }));
  await c.next((m) => m.binary && m.binary[0] === VOICE_END);

  // Sequentially after END, applyRemoteVoice with a fresh remote streamId for the same talkId also relays.
  env.gw.hub.applyRemoteVoice(groupId, VOICE_START, {
    streamId: 'remote_seq_2',
    from: users[0].user.userId,
    fromName: users[0].user.name,
    to: null,
    channel: 'ALL',
    codec: 'pcm16',
    sampleRate: 16000,
    talkId,
  }, null);
  const remoteRestarted = decodeVoice((await c.next((m) => m.binary && m.binary[0] === VOICE_START)).binary);
  assert.equal(remoteRestarted.header.talkId, talkId);
  assert.equal(remoteRestarted.header.streamId, 'remote_seq_2');

  a.close();
  aSecond.close();
  b.close();
  c.close();
  await setFlags({ threeWayVoice: false, directVoice: false, voiceDataMeter: false });
});
