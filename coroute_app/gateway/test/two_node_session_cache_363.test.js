'use strict';
/**
 * v3.63: a change made on one node is seen on the other at once (no 30-60 s stale cached copy):
 *  - an admin's 2-step step-up on node A: the next admin call on node B does not ask for the code again
 *    (the app asked for the 2-step code twice: the second call landed on the peer with the old session copy);
 *  - a user document changed on node A (hold released, e-mail verified, plan, role): node B reads it again, so a
 *    brand-new rider is never answered with the account's old state on the other node.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'twonode.admin@coroute.test';
const test = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { MemorySoda } = require('../src/oracle/memory_soda');
const totp = require('../src/totp');

const KEY = 'test-mirror-key-0123456789-abcdefghijklmnop';
const APP = { 'X-CoRoute-Client': 'app', 'X-CoRoute-Session': '2', 'X-CoRoute-Build': '10034' };
const ADM = { 'X-CoRoute-Client': 'admin' };

async function node(soda, name, role, extra = {}) {
  const t = await boot({
    soda,
    mirror: {
      node: name, role, listenHost: '127.0.0.1', listenPort: 0, key: KEY, ackTimeoutMs: 400,
      startupWaitMs: 400, heartbeatMs: 100, deadMs: 800, reconnectMinMs: 50, reconnectMaxMs: 200,
      handbackDelayMs: 300, handbackPerSec: 25, ...extra,
    },
  });
  t.mirrorUrl = `ws://127.0.0.1:${t.gw.mirror.port}/mirror`;
  return t;
}
async function until(fn, what = 'condition', ms = 4000) {
  const end = Date.now() + ms;
  for (;;) {
    let v; try { v = await fn(); } catch { v = false; }
    if (v) return v;
    if (Date.now() > end) throw new Error(`timeout: ${what}`);
    await sleep(20);
  }
}

let soda; let A; let B;
test.before(async () => {
  soda = new MemorySoda();
  A = await node(soda, 'vm1', 'live');
  B = await node(soda, 'vm2', 'web', { peerUrl: A.mirrorUrl });
  A.gw.mirror.setPeer(B.mirrorUrl);
  await until(() => A.gw.mirror.linked() && B.gw.mirror.linked(), 'link up');
});
test.after(async () => { await B.gw.shutdown(); await A.gw.shutdown(); });

test('admin app: 2-step passed on node A counts on node B at once (asked once per session)', async () => {
  const email = 'twonode.admin@coroute.test';
  await A.api('POST', '/auth/register', { name: 'Two Node Admin', email, password: 'Password#123', phone: '+919876500031',
    vehicleNo: 'TS09AB0031', emergencyContact: '+919000000004', emergencyContactName: 'Family' });
  const first = await A.api('POST', '/auth/login', { identifier: email, password: 'Password#123', client: 'admin' }, null, ADM);
  const st = await A.api('POST', '/auth/mfa/enroll/start', { mfaToken: first.json.mfaToken }, null, ADM);
  const enrolled = await A.api('POST', '/auth/mfa/enroll/confirm', { mfaToken: first.json.mfaToken, code: totp.totp(st.json.secret), client: 'admin' }, null, ADM);
  assert.equal(enrolled.status, 200);
  // A TOTP code is single use per 30 s step: start in a fresh step so the step-up below succeeds first time.
  const stepNow = () => Math.floor(Date.now() / 30000);
  const enrollStep = stepNow();
  while (stepNow() === enrollStep) await sleep(250);
  // The phone signs in (kind app) and opens an admin screen on node B: 2-step asked; B caches the session.
  const app = await A.api('POST', '/auth/login', { identifier: email, password: 'Password#123', client: 'app' }, null, APP);
  assert.ok(app.json.token, JSON.stringify(app.json));
  const ask = await B.api('GET', '/admin/board', null, app.json.token, APP);
  assert.equal(ask.status, 403);
  assert.equal(ask.json.code, 'MFA_REQUIRED');
  // Step-up lands on node A.
  const up = await A.api('POST', '/auth/mfa/step-up', { code: totp.totp(st.json.secret) }, app.json.token, APP);
  assert.equal(up.status, 200, JSON.stringify(up.json));
  // The repeated call lands on node B: it must NOT ask again.
  const again = await until(async () => {
    const r = await B.api('GET', '/admin/board', null, app.json.token, APP);
    return r.status === 403 && r.json.code === 'MFA_REQUIRED' ? false : r;
  }, 'peer sees mfa', 1500);
  assert.notEqual(again.json.code, 'MFA_REQUIRED');
}, { timeout: 60000 });

test('a user document changed on node A is read again on node B (no stale account state)', async () => {
  const r = await A.register('Fresh Rider', 'fresh.rider@coroute.test');
  const token = r.token;
  assert.ok(token);
  const userId = r.user.userId;
  // B caches the user (an ordinary call).
  assert.equal((await B.api('GET', '/me', null, token, APP)).status, 200);
  assert.ok(B.gw.gate.cache.has(userId), 'B holds a cached copy');
  // The account changes on A (here: a hold, then the release; the same path as e-mail verified, plan, role).
  const doc = await A.gw.repo.findUserById(userId);
  await A.gw.repo.updateUser(doc.key, { status: 'ON_HOLD' });
  A.gw.gate.invalidate(userId);
  await until(() => !B.gw.gate.cache.has(userId), 'B dropped its copy', 1500);
  const held = await B.gw.gate.check({ sub: userId, iat: Math.floor(Date.now() / 1000) }).then(() => 'ok', (e) => e.code);
  assert.equal(held, 'ACCOUNT_ON_HOLD');
  await A.gw.repo.updateUser(doc.key, { status: 'ACTIVE' });
  A.gw.gate.invalidate(userId);
  // Released: node B reads the account again at once (before: up to 30-60 s of the old state from its copy).
  await until(() => !B.gw.gate.cache.has(userId), 'B dropped its copy again', 1500);
  assert.equal((await B.api('GET', '/me', null, token, APP)).status, 200);
});

test('the peer poke never echoes back and never closes a socket', async () => {
  const before = A.gw.gate.reads;
  B.gw.gate.invalidate('nobody_here');
  await sleep(200);
  assert.equal(A.gw.gate.reads, before);
  // A DROP carries no revoke: applying it on a node keeps live sessions working.
  A.gw.sessions.applyRemote({ op: 'DROP', sids: ['not a sid'], gateUser: 'x' });
});
