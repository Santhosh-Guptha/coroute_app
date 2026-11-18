'use strict';
/**
 * v3.64 sudden logout evidence (prod scan): riders had 3 to 23 live phone sessions made minutes apart and never used
 * again: the phone lost its sign-in, the server never ended anything. Now:
 *  - a new sign-in from the SAME app install closes that install's older sessions (REPLACED, audited with age);
 *  - another phone (other install) is untouched;
 *  - the app reports why it was signed out last time (lastSignOut), audited as codes only.
 */
process.env.NODE_ENV = 'test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { cleanSignOutReport } = require('../src/security_routes');

let t;
const APP = { 'X-CoRoute-Session': '2', 'X-CoRoute-Client': 'app' };
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });
const login = (email, installId, extra = {}) => t.api('POST', '/auth/login', { identifier: email, password: 'Password#123', device: { label: 'Galaxy S24', platform: 'android', installId }, ...extra }, null, APP);
const rows = async (userId) => (await t.gw.soda.query('auth_sessions', { userId }, { limit: 100 })).map((r) => r.value);

test('same install signs in again: the older session is closed as REPLACED and audited', async () => {
  const u = await t.register('Replace Rider', 'replace.rider@coroute.test');
  const a = await login('replace.rider@coroute.test', 'install-aaaaaaaaaaaaaaaa');
  const b = await login('replace.rider@coroute.test', 'install-aaaaaaaaaaaaaaaa');
  assert.equal(a.status, 200); assert.equal(b.status, 200);
  await sleep(100);
  const s = await rows(u.user.userId);
  const sa = s.find((x) => x.sessionId === a.json.sessionId);
  const sb = s.find((x) => x.sessionId === b.json.sessionId);
  assert.equal(sa.revokeReason, 'REPLACED');
  assert.equal(sb.revokedAt, 0);
  await t.gw.audit.flush();
  const audit = await t.gw.repo.listAudit({ limit: 200 });
  assert.ok(audit.some((r) => r.subjectId === u.user.userId && /^SESSION_REPLACED_SAME_PHONE AGE_MIN=\d+/.test(r.detail)), 'audited');
  // The new session works; the replaced one is refused.
  assert.equal((await t.api('GET', '/me', null, b.json.token, APP)).status, 200);
  assert.equal((await t.api('POST', '/auth/refresh', { refreshToken: a.json.refreshToken }, null, APP)).status, 401);
});

test('another phone (other install) keeps its session', async () => {
  const u = await t.register('Two Phones', 'two.phones@coroute.test');
  const a = await login('two.phones@coroute.test', 'install-phone-one-xxxxxx');
  const b = await login('two.phones@coroute.test', 'install-phone-two-xxxxxx');
  await sleep(100);
  const s = await rows(u.user.userId);
  assert.equal(s.find((x) => x.sessionId === a.json.sessionId).revokedAt, 0);
  assert.equal(s.find((x) => x.sessionId === b.json.sessionId).revokedAt, 0);
});

test('the app\'s last sign-out reason is audited at the next sign-in (codes only)', async () => {
  const u = await t.register('Report Rider', 'report.rider@coroute.test');
  const r = await login('report.rider@coroute.test', 'install-report-xxxxxxxx', { lastSignOut: { cause: 'server_ended', code: 'SESSION_INVALID', path: '/me/profile?x=1', at: Date.now() - 5 * 60000, build: 10035, riding: false, email: 'leak@x.y' } });
  assert.equal(r.status, 200);
  await t.gw.audit.flush();
  const audit = await t.gw.repo.listAudit({ limit: 200 });
  const row = audit.find((x) => x.subjectId === u.user.userId && x.detail.startsWith('APP_SIGNOUT'));
  assert.ok(row, 'audited');
  assert.match(row.detail, /CAUSE=SERVER_ENDED CODE=SESSION_INVALID PATH=ME AGO_MIN=5 BUILD=10035/);
  assert.ok(!/LEAK|@/.test(row.detail));
});

test('junk reports are dropped or reduced to codes', () => {
  assert.equal(cleanSignOutReport(null), null);
  assert.equal(cleanSignOutReport('x'), null);
  const c = cleanSignOutReport({ cause: '<script>', code: 'a'.repeat(99), path: '../../etc', at: 'soon', build: 'abc' });
  assert.equal(c.cause, 'SCRIPT');
  assert.equal(c.code.length, 30);
  assert.equal(c.agoMin, -1);
  assert.equal(c.build, 0);
});
