'use strict';
// v3.64 web admin "Place reviews to check": ?flagged=1 lists reviews held by the word check AND reviews riders
// reported; publish / hide are admin-only and audited as MODERATION with the review id only (never the text).
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'mod.admin364@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { boot } = require('./_helpers');

let t; let admin; let rider;
const now = Date.now();
const mk = (i, o) => t.gw.repo.savePlaceReview({ reviewId: 'pr_' + String(i).repeat(24), placeId: 'cell_mod_' + i, status: 'PUBLISHED',
  userId: 'u_mod_' + i, userName: 'Mod Rider ' + i, createdAt: now - i * 1000, updatedAt: now, chips: [], reports: 0, reportKeys: [], rating: 3, text: 'Sample text ' + i, ...o });

before(async () => {
  t = await boot();
  admin = await t.register('Mod Admin', 'mod.admin364@coroute.test');
  const u = await t.gw.repo.findUserByEmail('mod.admin364@coroute.test');
  await t.gw.repo.updateUser(u.key, { mfaOptOut: true });
  const login = await t.api('POST', '/auth/login', { identifier: 'mod.admin364@coroute.test', password: 'Password#123', client: 'admin' }, null, { 'X-CoRoute-Client': 'admin' });
  admin = login.json.token ? login.json : admin;
  rider = await t.register('Mod Rider', 'mod.rider364@coroute.test');
  await mk(1, { flagged: true });
  await mk(2, { reports: 2, reportKeys: ['a', 'b'] });
  await mk(3, {});
});
after(async () => { if (t) await t.gw.shutdown(); });

test('flagged=1 lists word-check and reported reviews, not clean ones; riders get 403', async () => {
  const r = await t.api('GET', '/admin/place-reviews?flagged=1', null, admin.token, { 'X-CoRoute-Client': 'admin' });
  assert.strictEqual(r.status, 200, JSON.stringify(r.json));
  const ids = r.json.reviews.map((x) => x.reviewId).sort();
  assert.deepStrictEqual(ids, ['pr_' + '1'.repeat(24), 'pr_' + '2'.repeat(24)]);
  const reported = r.json.reviews.find((x) => x.reports === 2);
  assert.ok(reported);
  assert.ok(!('email' in reported) && !('phone' in reported), 'no contact details');
  assert.strictEqual((await t.api('GET', '/admin/place-reviews?flagged=1', null, rider.token)).status, 403);
  assert.strictEqual((await t.api('PUT', '/admin/place-reviews/pr_' + '1'.repeat(24), { action: 'hide' }, rider.token)).status, 403);
});

test('hide and publish are audited as MODERATION with the review id only', async () => {
  const id = 'pr_' + '2'.repeat(24);
  const seen = [];
  const orig = t.gw.audit.add.bind(t.gw.audit);
  t.gw.audit.add = (row) => { seen.push(row); return orig(row); };
  assert.strictEqual((await t.api('PUT', `/admin/place-reviews/${id}`, { action: 'hide' }, admin.token, { 'X-CoRoute-Client': 'admin' })).status, 200);
  assert.strictEqual((await t.api('PUT', `/admin/place-reviews/${id}`, { action: 'publish' }, admin.token, { 'X-CoRoute-Client': 'admin' })).status, 200);
  t.gw.audit.add = orig;
  const mod = seen.filter((x) => x.kind === 'MODERATION' && x.subjectId === id);
  assert.deepStrictEqual(mod.map((x) => x.detail).sort(), ['PLACE_REVIEW_HIDE', 'PLACE_REVIEW_PUBLISH']);
  assert.ok(!JSON.stringify(mod).includes('Sample text'), 'never the text');
  const again = await t.api('GET', '/admin/place-reviews?flagged=1', null, admin.token, { 'X-CoRoute-Client': 'admin' });
  assert.ok(!again.json.reviews.some((x) => x.reviewId === id), 'publish clears reports');
});
