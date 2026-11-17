'use strict';
/**
 * v3.63 in-app update control: the admin sets the minimum build (must update) and the latest build (asked to update)
 * with an optional message, stored in the database and served by GET /api/meta. Never below MIN_APP_BUILD of the VM.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'upd.admin@coroute.test';
process.env.MIN_APP_BUILD = '60';
process.env.LATEST_APP_BUILD = '10019';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const au = require('../src/app_update');

let env;
before(async () => { env = await boot(); });
after(async () => { await env.gw.shutdown(); });

test('pure: VM values when nothing is saved; the VM minimum is a floor; latest never below minimum', () => {
  const d = au.clean(null);
  assert.equal(d.minBuild, 60); assert.equal(d.latestBuild, 10019); assert.equal(d.saved, false);
  assert.equal(au.clean({ minBuild: 10, latestBuild: 20 }).minBuild, 60, 'floor');
  assert.equal(au.clean({ minBuild: 10040, latestBuild: 10030 }).latestBuild, 10040);
  assert.equal(au.clean({ minBuild: 100, latestBuild: 200, message: 'x'.repeat(500) }).message.length, 200);
});

test('meta follows the admin rule; master admin only; validated; audited', async () => {
  const { api } = env;
  const m0 = (await api('GET', '/meta')).json;
  assert.equal(m0.minBuild, 60); assert.equal(m0.latestBuild, 10019); assert.equal(m0.updateMessage, '');

  const rider = await env.register('Upd Rider', 'upd.rider@coroute.test');
  assert.equal((await api('GET', '/admin/app-update', null, rider.token)).status, 403);
  assert.equal((await api('PUT', '/admin/app-update', { minBuild: 10035, latestBuild: 10036 }, rider.token)).status, 403);

  const admin = await env.register('Upd Admin', 'upd.admin@coroute.test');
  const A = admin.token;
  const g = await api('GET', '/admin/app-update', null, A);
  assert.equal(g.status, 200, JSON.stringify(g.json));
  assert.equal(g.json.saved, false); assert.equal(g.json.vmFloor, 60);

  assert.equal((await api('PUT', '/admin/app-update', { minBuild: 'abc', latestBuild: 1 }, A)).status, 400);
  assert.equal((await api('PUT', '/admin/app-update', { minBuild: 59, latestBuild: 10035 }, A)).json.code, 'BELOW_FLOOR');
  assert.equal((await api('PUT', '/admin/app-update', { minBuild: 100, latestBuild: 200, message: 5 }, A)).status, 400);

  const put = await api('PUT', '/admin/app-update', { minBuild: 10035, latestBuild: 10030, message: '  Safety fix: please update.  ' }, A);
  assert.equal(put.status, 200, JSON.stringify(put.json));
  assert.equal(put.json.minBuild, 10035); assert.equal(put.json.latestBuild, 10035, 'latest raised to minimum');
  assert.equal(put.json.message, 'Safety fix: please update.');
  const m1 = (await api('GET', '/meta')).json;
  assert.equal(m1.minBuild, 10035); assert.equal(m1.latestBuild, 10035); assert.equal(m1.updateMessage, 'Safety fix: please update.');

  // Another node (fresh cache) reads the saved rule from the database.
  const p = au.forRepo(env.gw.repo); p._reset();
  assert.equal((await p.get()).minBuild, 10035);

  const audit = await api('GET', '/admin/audit', null, A);
  if (audit.status === 200 && Array.isArray(audit.json.entries)) {
    assert.ok(audit.json.entries.some((e) => e.action === 'app.update.rule'), 'audited');
  }
  // Back to a gentle rule.
  await api('PUT', '/admin/app-update', { minBuild: 60, latestBuild: 10035, message: '' }, A);
  const m2 = (await api('GET', '/meta')).json;
  assert.equal(m2.minBuild, 60); assert.equal(m2.latestBuild, 10035);
});
