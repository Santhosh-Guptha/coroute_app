'use strict';
/**
 * v3.64 owner: a switch to turn the authenticator (2-step) off and on for an administrator.
 * Off: password + a current code (a stolen password alone cannot do it), audited, e-mailed; the choice sticks (no
 * forced set-up at the next console sign-in, no step-up on admin calls). On again: QR set-up, then required again.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'switch.admin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const totp = require('../src/totp');

const ADM = { 'X-CoRoute-Client': 'admin' };
const EMAIL = 'switch.admin@coroute.test'; const PW = 'Password#123';
let t; let secret;
// The server refuses a code of an already used 30 s step (replay guard). The test forgets the last used step before
// each code, as if 30 s had passed.
async function code() {
  const row = await t.gw.soda.findOne('users', { email: EMAIL });
  if (row) await t.gw.soda.replace('users', row.key, { ...row.value, mfaLastStep: -1 });
  t.gw.auth._invalidate(row.value.userId);
  for (const r of await t.gw.soda.query('mfa_used', {}, { limit: 1000 }).catch(() => [])) await t.gw.soda.remove('mfa_used', r.key);
  return totp.totp(secret);
}

before(async () => {
  t = await boot();
  await t.api('POST', '/auth/register', { name: 'Switch Admin', email: EMAIL, password: PW, phone: '+919876500041', vehicleNo: 'TS09AB0041', emergencyContact: '+919000000003', emergencyContactName: 'Family' });
  const first = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
  assert.equal(first.json.mfa, 'enroll');
  secret = (await t.api('POST', '/auth/mfa/enroll/start', { mfaToken: first.json.mfaToken }, null, ADM)).json.secret;
  const done = await t.api('POST', '/auth/mfa/enroll/confirm', { mfaToken: first.json.mfaToken, code: await code(), client: 'admin' }, null, ADM);
  assert.equal(done.status, 200);
});
after(async () => { await t.gw.shutdown(); });

async function signIn() {
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
  if (!r.json.mfa) return r.json;
  const v = await t.api('POST', '/auth/mfa/verify', { mfaToken: r.json.mfaToken, code: await code(), client: 'admin' }, null, ADM);
  assert.equal(v.status, 200, JSON.stringify(v.json));
  return { ...v.json, askedCode: true };
}

test('turning off needs password AND a current code; wrong code refused; then no 2-step anywhere', async () => {
  const s = await signIn();
  assert.equal(s.askedCode, true);
  const noCode = await t.api('POST', '/me/mfa/disable', { currentPassword: PW }, s.token, ADM);
  assert.equal(noCode.json.code, 'MFA_CODE_REQUIRED');
  const wrong = await t.api('POST', '/me/mfa/disable', { currentPassword: PW, code: '000000' }, s.token, ADM);
  assert.equal(wrong.status, 401);
  const badPw = await t.api('POST', '/me/mfa/disable', { currentPassword: 'nope-nope-1', code: await code() }, s.token, ADM);
  assert.ok(badPw.status >= 400);
  const ok = await t.api('POST', '/me/mfa/disable', { currentPassword: PW, code: await code() }, s.token, ADM);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  const sec = (await t.api('GET', '/me/security', null, s.token, ADM)).json;
  assert.equal(sec.mfaEnabled, false); assert.equal(sec.mfaOptOut, true);
  // Next console sign-in: no code, no forced set-up; admin calls work without a step-up.
  const s2 = await signIn();
  assert.ok(s2.token && !s2.askedCode, 'no 2-step step');
  assert.equal((await t.api('GET', '/admin/users', null, s2.token, ADM)).status, 200);
  await t.gw.audit.flush();
  assert.ok((await t.gw.repo.listAudit({ limit: 200 })).some((r) => r.detail === 'MFA_TURNED_OFF_BY_USER'));
});

test('turning on again: set-up with a QR secret, then 2-step is asked again at sign-in', async () => {
  const s = await signIn();
  const setup = await t.api('POST', '/me/mfa/setup', { currentPassword: PW }, s.token, ADM);
  assert.equal(setup.status, 200, JSON.stringify(setup.json));
  secret = setup.json.secret;
  const conf = await t.api('POST', '/me/mfa/confirm', { code: await code() }, s.token, ADM);
  assert.equal(conf.status, 200, JSON.stringify(conf.json));
  assert.ok(Array.isArray(conf.json.recoveryCodes));
  const s2 = await signIn();
  assert.equal(s2.askedCode, true);
  assert.equal((await t.api('GET', '/me/security', null, s2.token, ADM)).json.mfaOptOut, false);
});
