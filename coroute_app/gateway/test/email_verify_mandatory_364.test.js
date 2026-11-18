'use strict';
// v3.64 mandatory e-mail verification for accounts made before verify-first sign-up: 7 days of grace, then
// starting or joining a NEW ride needs a confirmed e-mail. Sign-in, /me, an ongoing ride and SOS are never blocked.
process.env.NODE_ENV = 'test';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { boot } = require('./_helpers');

let t; let rider; let mails = [];
before(async () => {
  t = await boot();
  const orig = t.gw.auth._mail.bind(t.gw.auth);
  t.gw.auth._mail = (id, to, vars) => { mails.push({ id, to, vars }); return orig(id, to, vars); };
  rider = await t.register('Old Rider', 'old.rider364@coroute.test');
  const u = await t.gw.repo.findUserById(rider.user.userId);
  // an account from before verify-first sign-up: no emailVerified field at all
  await t.gw.repo.updateUser(u.key, { emailVerified: undefined, emailVerifyDeadline: 0 });
  t.gw.auth._invalidate(rider.user.userId);
});
after(async () => { if (t) await t.gw.shutdown(); });

test('older unverified account: /me shows a 7-day deadline, rides still allowed', async () => {
  const me = await t.api('GET', '/me', null, rider.token);
  assert.strictEqual(me.status, 200);
  assert.strictEqual(me.json.emailVerify.required, true);
  assert.strictEqual(me.json.emailVerify.blocked, false);
  const days = (me.json.emailVerify.deadline - Date.now()) / 86400000;
  assert.ok(days > 6.9 && days <= 7, String(days));
  const again = await t.api('GET', '/me', null, rider.token);
  assert.strictEqual(again.json.emailVerify.deadline, me.json.emailVerify.deadline, 'deadline stored once');
  const c = await t.api('POST', '/convoys', { name: 'Grace ride' }, rider.token);
  assert.ok(c.status < 300, JSON.stringify(c.json));
  const gid = c.json.groupId || c.json.convoy?.groupId;
  await t.api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, rider.token);
  await t.api('POST', `/convoys/${gid}/leave`, {}, rider.token);
});

test('after the deadline: a NEW ride is refused with EMAIL_VERIFY_REQUIRED, sign-in and /me still work', async () => {
  const u = await t.gw.repo.findUserById(rider.user.userId);
  await t.gw.repo.updateUser(u.key, { emailVerifyDeadline: Date.now() - 1000 });
  t.gw.auth._invalidate(rider.user.userId);
  const c = await t.api('POST', '/convoys', { name: 'Late ride' }, rider.token);
  assert.strictEqual(c.status, 403);
  assert.strictEqual(c.json.code, 'EMAIL_VERIFY_REQUIRED');
  const j = await t.api('POST', '/convoys/join', { code: 'ZZZZZZ' }, rider.token);
  assert.strictEqual(j.json.code, 'EMAIL_VERIFY_REQUIRED');
  const login = await t.api('POST', '/auth/login', { identifier: 'old.rider364@coroute.test', password: 'Password#123' });
  assert.strictEqual(login.status, 200, 'sign-in never blocked');
  const me = await t.api('GET', '/me', null, login.json.token);
  assert.strictEqual(me.status, 200);
  assert.strictEqual(me.json.emailVerify.blocked, true);
});

test('send link -> confirm: verified, no second welcome mail, rides open again', async () => {
  mails = [];
  const s = await t.api('POST', '/me/email/verify-link', {}, rider.token);
  assert.strictEqual(s.status, 200);
  assert.strictEqual(s.json.sent, true);
  const m = mails.find((x) => x.id === 'register_verify');
  assert.ok(m, 'link mailed');
  const token = m.vars.link.split('#verify=')[1];
  mails = [];
  const v = await t.api('POST', '/auth/email/verify', { token });
  assert.strictEqual(v.status, 200, JSON.stringify(v.json));
  assert.ok(!mails.some((x) => /welcome/i.test(x.id)), 'no second welcome e-mail');
  const me = await t.api('GET', '/me', null, rider.token);
  assert.strictEqual(me.json.emailVerify.required, false);
  const c = await t.api('POST', '/convoys', { name: 'Verified ride' }, rider.token);
  assert.ok(c.status < 300, JSON.stringify(c.json));
  const s2 = await t.api('POST', '/me/email/verify-link', {}, rider.token);
  assert.strictEqual(s2.json.alreadyVerified, true);
});

test('pure rules: google, admin, no e-mail and verified accounts are never asked', () => {
  const a = t.gw.auth;
  assert.strictEqual(a.emailVerifyState({ email: 'x@y.z', provider: 'google' }).required, false);
  assert.strictEqual(a.emailVerifyState({ email: 'x@y.z', role: 'MASTER_ADMIN' }).required, false);
  assert.strictEqual(a.emailVerifyState({ phone: '+91' }).required, false);
  assert.strictEqual(a.emailVerifyState({ email: 'x@y.z', emailVerified: true }).required, false);
  assert.strictEqual(a.emailVerifyState({ email: 'x@y.z' }, 10).blocked, false);
  assert.strictEqual(a.emailVerifyState({ email: 'x@y.z', emailVerifyDeadline: 5 }, 10).blocked, true);
});
