'use strict';
// v3.63: an admin types the password ONCE on the website. /signin hands the 2-step challenge to /admin
// (signin.js + admin.js), which needs: the web login to say the role (so the page knows to hand off), an
// admin-client login that returns an mfaToken, verify -> admin session + __Host-cr_adm cookie, and the
// short web session made by the first login to be revocable (no stray web session for an admin).
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'single.admin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { boot } = require('./_helpers');
const totp = require('../src/totp');

const ADM = { 'X-CoRoute-Client': 'admin' };
const WEB = { 'X-CoRoute-Client': 'web' };
const EMAIL = 'single.admin@coroute.test';
const PW = 'Password#123';
let t;
let secret;

before(async () => {
  t = await boot();
  const reg = await t.api('POST', '/auth/register', { name: 'Single Admin', email: EMAIL, password: PW, phone: '+919876500021',
    vehicleNo: 'TS09AB0021', emergencyContact: '+919000000003', emergencyContactName: 'Family' });
  assert.ok(reg.status === 201 || reg.status === 200, 'register ' + reg.status);
  const first = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
  assert.strictEqual(first.json.mfa, 'enroll');
  const st = await t.api('POST', '/auth/mfa/enroll/start', { mfaToken: first.json.mfaToken }, null, ADM);
  secret = st.json.secret;
  const done = await t.api('POST', '/auth/mfa/enroll/confirm', { mfaToken: first.json.mfaToken, code: totp.totp(secret), client: 'admin' }, null, ADM);
  assert.strictEqual(done.status, 200);
});
after(async () => { if (t) await t.gw.shutdown(); });

test('web login for a master admin says the role, so /signin hands off to /admin', async () => {
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'web' }, null, WEB);
  assert.strictEqual(r.status, 200);
  assert.ok(r.json.mfa === 'verify' || r.json.token, 'either a 2-step challenge or a token');
  assert.strictEqual(r.json.user && r.json.user.role, 'MASTER_ADMIN');
  assert.ok(!('passwordHash' in (r.json.user || {})), 'no secrets in the user block');
});

test('admin-client login gives one mfaToken; verify opens the console with the admin cookie', async () => {
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
  assert.strictEqual(r.json.mfa, 'verify');
  assert.ok(r.json.mfaToken);
  // the enroll step's code is spent; wait for the next 30 s window only if needed
  let code = totp.totp(secret);
  let v = await t.api('POST', '/auth/mfa/verify', { mfaToken: r.json.mfaToken, code, client: 'admin' }, null, ADM);
  if (v.status !== 200) {
    await new Promise((res) => setTimeout(res, 31000));
    const again = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
    code = totp.totp(secret);
    v = await t.api('POST', '/auth/mfa/verify', { mfaToken: again.json.mfaToken, code, client: 'admin' }, null, ADM);
  }
  assert.strictEqual(v.status, 200, JSON.stringify(v.json));
  assert.ok(v.json.token);
  const cookie = v.headers.get('set-cookie') || '';
  assert.match(cookie, /__Host-cr_adm=/);
  assert.match(cookie, /SameSite=Strict/i);
  const me = await t.api('GET', '/me', null, v.json.token, ADM);
  assert.strictEqual(me.status, 200);
}, { timeout: 60000 });

test('an mfaToken cannot be replayed and a wrong code never opens the console', async () => {
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'admin' }, null, ADM);
  const bad = await t.api('POST', '/auth/mfa/verify', { mfaToken: r.json.mfaToken, code: '000000', client: 'admin' }, null, ADM);
  assert.notStrictEqual(bad.status, 200);
  const junk = await t.api('POST', '/auth/mfa/verify', { mfaToken: 'not-a-token', code: totp.totp(secret), client: 'admin' }, null, ADM);
  assert.notStrictEqual(junk.status, 200);
});

test('the hand-off logout revokes a web session made for an admin', async () => {
  // a web-session token for the admin (only possible when the web login returns a token directly)
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'web' }, null, WEB);
  if (!r.json.token) return; // 2-step on web: no web session exists, nothing to revoke
  const out = await t.api('POST', '/auth/logout', { client: 'web' }, r.json.token, { ...WEB, 'X-CoRoute-CSRF': '1' });
  assert.ok(out.status < 300);
  const me = await t.api('GET', '/me', null, r.json.token, WEB);
  assert.strictEqual(me.status, 401);
});

// v3.64 (prod scan: each website sign-in of the owner made a web AND an admin session; with 2-step the code was asked
// on two screens). The server now answers the web sign-in of a MASTER_ADMIN with the admin step itself.
test('v3.64: website sign-in of an admin = ONE admin session, the code asked once, no web session', async () => {
  const before = (await t.gw.soda.query('auth_sessions', {}, { limit: 1000 })).length;
  const r = await t.api('POST', '/auth/login', { identifier: EMAIL, password: PW, client: 'web' }, null, WEB);
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.json.console, '/admin');
  assert.strictEqual(r.json.mfa, 'verify', 'the admin 2-step step, for the admin console');
  // the next 30 s step (the current one was spent above; the server accepts one step of clock drift)
  const v = await t.api('POST', '/auth/mfa/verify', { mfaToken: r.json.mfaToken, code: totp.totp(secret, Date.now() + 30000), client: 'admin' }, null, ADM);
  assert.strictEqual(v.status, 200, JSON.stringify(v.json));
  const rows = (await t.gw.soda.query('auth_sessions', {}, { limit: 1000 })).map((x) => x.value);
  assert.strictEqual(rows.length, before + 1, 'exactly one new session');
  const mine = rows.filter((s) => s.kind === 'web' && !s.revokedAt && s.createdAt >= Date.now() - 60000);
  assert.strictEqual(mine.length, 0, 'no website session for the admin');
  const adm = rows.filter((s) => s.kind === 'admin' && !s.revokedAt);
  assert.ok(adm.length >= 1);
  assert.ok((v.headers.get('set-cookie') || '').includes('__Host-cr_adm'), 'admin cookie set');
});

test('v3.64: a rider signing in on the website still gets a website session (unchanged)', async () => {
  await t.api('POST', '/auth/register', { name: 'Web Rider', email: 'web.rider364@coroute.test', password: PW, phone: '+919876500031',
    vehicleNo: 'TS09AB0031', emergencyContact: '+919000000003', emergencyContactName: 'Family' });
  const r = await t.api('POST', '/auth/login', { identifier: 'web.rider364@coroute.test', password: PW, client: 'web' }, null, WEB);
  assert.strictEqual(r.status, 200, JSON.stringify(r.json));
  assert.ok(!r.json.console);
  assert.ok(r.json.token);
});
