'use strict';
/**
 * v3.57.9 voice node (cluster placement "Intercom"): VOICE_RELAY_MODE=remote. The /voice edge runs as its own process
 * (src/voice_node.js, here a child process standing in for another machine) and links to the live node over an
 * authenticated WebSocket. The same talk flow as the process mode (r8): tickets, /voice, old builds on /ws, the floor
 * with the live node, leaving revokes. Plus: a wrong link secret is refused; when the link drops the voice node says
 * so on /voice/health (Caddy stops sending /voice there) and the live node frees its floors.
 */
process.env.NODE_ENV = 'test';
process.env.VOICE_RELAY_MODE = 'remote';
process.env.VOICE_LINK_PORT = String(31000 + Math.floor(Math.random() * 2000));
process.env.VOICE_LINK_SECRET = 'voice-link-secret-for-tests-0123456789';
const NODE_PORT = 33100 + Math.floor(Math.random() * 2000);
process.env.VOICE_CAPS_GRACE_MS = '100';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const WebSocket = require('ws');
const { boot, sleep } = require('./_helpers');
const { encodeVoice, decodeVoice, VOICE_START, VOICE_FRAME, VOICE_END } = require('../src/voice_relay');

const { spawn } = require('child_process');
const path = require('path');
let env; let relay; let node;
function startNode(secret = process.env.VOICE_LINK_SECRET) {
  return spawn(process.execPath, [path.join(__dirname, '..', 'src', 'voice_node.js')], {
    env: { ...process.env, VOICE_RELAY_MODE: '', VOICE_RELAY_HOST: '127.0.0.1', VOICE_RELAY_PORT: String(NODE_PORT), NODE_NAME: 'vnode',
      VOICE_LINK_URLS: `ws://127.0.0.1:${process.env.VOICE_LINK_PORT}/voice-link`, VOICE_LINK_SECRET: secret },
    stdio: ['ignore', 'ignore', 'inherit'],
  });
}
before(async () => {
  env = await boot();
  relay = env.gw.hub.voiceRelay;
  node = startNode();
  for (let i = 0; i < 200 && !(relay.edge && relay.edge.ready); i++) await sleep(50);
});
after(async () => {
  if (node && node.exitCode === null) {
    const exited = new Promise((r) => node.once('exit', r));
    try { node.kill('SIGKILL'); } catch { /* gone */ }
    await Promise.race([exited, sleep(1500)]);
  }
  try { env?.gw?.server?.closeAllConnections?.(); } catch { /* ignore */ }
  if (env?.gw) await env.gw.shutdown();
});

function voiceSocket(port, ticket) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/voice`, ['coroute.voice.v1', `coroute.voice.t.${ticket}`]);
    ws.inbox = []; ws.waiters = [];
    ws.on('message', (data, isBinary) => {
      const item = isBinary ? decodeVoice(Buffer.from(data)) : JSON.parse(data.toString());
      const w = ws.waiters.findIndex((x) => x.pred(item));
      if (w >= 0) ws.waiters.splice(w, 1)[0].resolve(item); else ws.inbox.push(item);
    });
    ws.next = (pred, timeout = 4000) => new Promise((res, rej) => {
      const i = ws.inbox.findIndex(pred);
      if (i >= 0) return res(ws.inbox.splice(i, 1)[0]);
      const t = setTimeout(() => rej(new Error(`timeout: ${pred}`)), timeout);
      ws.waiters.push({ pred, resolve: (v) => { clearTimeout(t); res(v); } });
    });
    ws.closed = new Promise((res) => ws.on('close', (code) => res(code)));
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

test('remote mode: the voice node links in, /voice/health answers; a wrong secret is refused', async () => {
  assert.equal(relay.mode, 'remote');
  assert.ok(relay.edge && relay.edge.ready, 'voice node linked');
  assert.equal(relay.edge.port, NODE_PORT);
  assert.equal(relay.edge.node, 'vnode');
  const h = await (await fetch(`http://127.0.0.1:${NODE_PORT}/voice/health`)).json();
  assert.equal(h.ok, true);
  const bad = new WebSocket(`ws://127.0.0.1:${process.env.VOICE_LINK_PORT}/voice-link`, { headers: { 'x-voice-link': `${Date.now()}.${'0'.repeat(64)}` } });
  const code = await new Promise((r) => { bad.on('unexpected-response', (req, res) => r(res.statusCode)); bad.on('open', () => r('open')); bad.on('error', () => r('error')); });
  assert.equal(code, 401);
  assert.ok(relay.edge && relay.edge.node === 'vnode', 'the good link is untouched');
});

test('new apps talk on /voice, an old build on /ws hears them and is heard; the floor is shared; leaving revokes', async () => {
  const users = [];
  for (const n of ['PA', 'PB', 'PC']) users.push(await env.register(`Proc ${n}`, `voice-proc-${n.toLowerCase()}@coroute.test`));
  const c = (await env.api('POST', '/convoys', { name: 'Proc ride' }, users[0].token)).json;
  for (const u of users.slice(1)) await env.api('POST', '/convoys/join', { code: c.joinCode }, u.token);
  const [a, b, old] = await Promise.all(users.map((u) => env.joinRoom(u.token, c.groupId)));
  a.sendJson({ type: 'VOICE_CAPS', codecs: ['opus1', 'pcm16'] });
  b.sendJson({ type: 'VOICE_CAPS', codecs: ['opus1', 'pcm16'] });
  const ca = await a.next((m) => m.type === 'VOICE_CODEC');
  const cb = await b.next((m) => m.type === 'VOICE_CODEC');
  assert.equal(ca.voice.path, '/voice');
  assert.ok(ca.voice.ticket && cb.voice.ticket);

  // A forged ticket is refused.
  const bad = await voiceSocket(relay.edge.port, ca.voice.ticket.replace(/.$/, (ch) => (ch === 'A' ? 'B' : 'A')));
  assert.equal(await bad.closed, 4401);

  const va = await voiceSocket(relay.edge.port, ca.voice.ticket);
  const vb = await voiceSocket(relay.edge.port, cb.voice.ticket);
  await va.next((m) => m.type === 'VOICE_READY');
  await vb.next((m) => m.type === 'VOICE_READY');
  await sleep(150); // the old build's caps grace runs out: the group needs PCM

  // A talks on /voice (PCM: an old build listens).
  va.send(encodeVoice(VOICE_START, { sampleRate: 16000, codec: 'pcm16' }));
  va.send(encodeVoice(VOICE_FRAME, { seq: 0 }, Buffer.alloc(1280, 5)));
  const sb = await vb.next((m) => m.kind === VOICE_START);
  assert.equal(sb.header.from, users[0].user.userId);
  const fb = await vb.next((m) => m.kind === VOICE_FRAME);
  assert.equal(fb.payload.length, 1280);
  const fo = decodeVoice((await old.next((m) => m.binary && m.binary[0] === VOICE_FRAME)).binary);
  assert.equal(fo.header.streamId, sb.header.streamId, 'the old build on /ws hears the same stream');
  await a.next((m) => m.type === 'MIC_STATUS' && m.isSpeaking === true);

  // The floor is the gateway's: the old build gets VOICE_BUSY while A talks on /voice.
  old.send(encodeVoice(VOICE_START, { sampleRate: 16000 }));
  const busy = await old.next((m) => m.type === 'VOICE_BUSY');
  assert.equal(busy.speaker, users[0].user.name);
  va.send(encodeVoice(VOICE_END, {}));
  await vb.next((m) => m.kind === VOICE_END);
  await old.next((m) => m.binary && m.binary[0] === VOICE_END);
  await sleep(50);
  assert.equal(a.inbox.filter((m) => m.binary).length, 0, 'never back to the speaker');
  assert.equal(b.inbox.filter((m) => m.binary).length, 0, 'no double audio on the /ws socket of a /voice listener');

  // The old build talks on /ws: A and B hear it on /voice.
  old.send(encodeVoice(VOICE_START, { sampleRate: 8000, codec: 'pcm16' }));
  old.send(encodeVoice(VOICE_FRAME, { seq: 0 }, Buffer.alloc(640, 2)));
  const s2 = await va.next((m) => m.kind === VOICE_START);
  assert.equal(s2.header.sampleRate, 8000);
  await vb.next((m) => m.kind === VOICE_FRAME);
  old.send(encodeVoice(VOICE_END, {}));
  await va.next((m) => m.kind === VOICE_END);

  // Leaving the ride closes the voice socket.
  a.sendJson({ type: 'LEAVE' });
  assert.equal(await va.closed, 4403);
  vb.close(); a.close(); b.close(); old.close();
});

test('link lost: the live node frees the edge, the voice node reports 503 and relinks when the live node is back', async () => {
  const exited = new Promise((r) => node.once('exit', r));
  node.kill('SIGTERM');
  await exited;
  for (let i = 0; i < 60 && relay.edge; i++) await sleep(50);
  assert.equal(relay.edge, null, 'no edge: apps talk over /ws');
  // A fresh voice node links again.
  node = startNode();
  for (let i = 0; i < 200 && !(relay.edge && relay.edge.ready); i++) await sleep(50);
  assert.ok(relay.edge && relay.edge.ready);
  // Live node link closed: the voice node answers 503 (Caddy stops routing /voice to it).
  relay.close();
  let status = 200;
  for (let i = 0; i < 60 && status === 200; i++) { await sleep(50); status = (await fetch(`http://127.0.0.1:${NODE_PORT}/voice/health`)).status; }
  assert.equal(status, 503);
});
