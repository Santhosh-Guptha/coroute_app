'use strict';
// v3.64 hardening: an admin token without a session id (signed outside the sign-in flow, or pre-3.57) can't be revoked one
// by one and skipped 2-step, so admin tools refuse it. Normal admin sign-in (with a session) keeps working; riders unaffected.
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'sess.admin364@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { boot } = require('./_helpers');
const { signToken } = require('../src/auth');

let t; let admin;
before(async () => {
  t = await boot();
  admin = await t.register('Sess Admin', 'sess.admin364@coroute.test');
});
after(async () => { if (t) await t.gw.shutdown(); });

test('sid-less admin token is refused on admin routes; it still works for rider routes', async () => {
  const user = await t.gw.repo.findUserById(admin.user.userId);
  assert.strictEqual(user.role, 'MASTER_ADMIN');
  const bare = signToken(user); // no sid
  const r = await t.api('GET', '/admin/intel/overview', null, bare);
  assert.strictEqual(r.status, 401, JSON.stringify(r.json));
  assert.strictEqual(r.json.code, 'SESSION_REQUIRED');
  const me = await t.api('GET', '/me', null, bare);
  assert.strictEqual(me.status, 200);
});

test('admin with a real session is not refused for missing session', async () => {
  const r = await t.api('GET', '/admin/intel/overview', null, admin.token);
  assert.notStrictEqual(r.json.code, 'SESSION_REQUIRED', JSON.stringify(r.json));
});
