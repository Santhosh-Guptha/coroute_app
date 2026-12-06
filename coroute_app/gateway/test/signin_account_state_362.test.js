'use strict';
/**
 * v3.62 negative scenarios, part B (sign-in and account state):
 *  #19 ride lock: a phone is told plainly it can move the ride ("Sign in here" = the e-mail code handover), with the
 *      exact wait when the riding phone went silent; a website keeps "end it on that phone"; after the move the old
 *      phone's refused calls say why (reason RIDE_HANDOVER, code still SESSION_INVALID) and its open SOS stays.
 *  #21 account deleted / on hold / blocked: the refresh that follows an expired short token answers the account's
 *      own code (ACCOUNT_GONE / ACCOUNT_ON_HOLD / ACCOUNT_BLOCKED), not a plain SESSION_INVALID; a plain expired
 *      token still refreshes.
 */
process.env.NODE_ENV = 'test';
process.env.PUBLIC_ORIGIN = 'https://coroute.example';
process.env.BLIND_INDEX_KEY = Buffer.alloc(32, 6).toString('base64');

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');
const config = require('../src/config');
const { boot } = require('./_helpers');

let env; let ipSeq = 0;
const mails = [];
const mailTransport = { sendMail: async (m) => { mails.push(m); return { messageId: `m${mails.length}` }; } };
const ip = () => `10.89.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}`;
const APP2 = { 'X-CoRoute-Session': '2', 'X-CoRoute-Client': 'app', 'X-CoRoute-Build': '10053' };
const DEV_A = { id: 'devA-362-0123456789abcdef', installId: 'instA-362-0123456789abcdef', label: 'Pixel 7', platform: 'android' };
const DEV_B = { id: 'devB-362-0123456789abcdef', installId: 'instB-362-0123456789abcdef', label: 'Galaxy S24', platform: 'android' };

before(async () => { env = await boot({ mailTransport }); });
after(async () => { await env.gw.shutdown(); });

const call = (method, path, body, token, headers = {}) => env.api(method, path, body, token, { 'X-Forwarded-For': ip(), ...headers });
async function rider(tag) {
  const r = await call('POST', '/auth/register', {
    name: `State ${tag}`, email: `state.${tag}@coroute.test`, password: 'Password#123', phone: '+919876543210',
    vehicleNo: 'TS09AB1234', emergencyContact: '+919000000001', emergencyContactName: 'Family Contact',
  });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return { ...r.json, email: `state.${tag}@coroute.test` };
}
const login = (email, device, { headers = APP2, client } = {}) =>
  call('POST', '/auth/login', { identifier: email, password: 'Password#123', ...(device ? { device } : {}), ...(client ? { client } : {}) }, null, client ? {} : headers);
const codeIn = (m) => /\b(\d{6})\b/.exec(m.text)[1];
/** A short access token of this session that ran out an hour ago (the app then refreshes). */
function expiredAccess(userId, sid) {
  const past = Math.floor(Date.now() / 1000) - 3600;
  return jwt.sign({ sub: userId, sid, typ: 'at', pv: 0, iat: past, exp: past + 900 }, config.jwtSecret, { issuer: 'coroute-gateway' });
}

async function onRide(tag) {
  const u = await rider(tag);
  const phone = await login(u.email, DEV_A);
  assert.equal(phone.status, 200, JSON.stringify(phone.json));
  const c = await call('POST', '/convoys', { name: `Ride ${tag}` }, phone.json.token);
  assert.equal(c.status, 201, JSON.stringify(c.json));
  const ws = await env.joinRoom(phone.json.token, c.json.groupId);
  return { u, phone, groupId: c.json.groupId, ws };
}

test('#19 a phone is told it can move the ride; a website keeps "end it on that phone"; no wait while the riding phone is seen', async () => {
  const { u, ws } = await onRide('msg');
  const b = await login(u.email, DEV_B);
  assert.equal(b.status, 423, JSON.stringify(b.json));
  assert.equal(b.json.code, 'RIDE_ACTIVE_ELSEWHERE');
  assert.equal(b.json.error, "You're in a ride on another phone. End the ride there, or sign in here to move the ride to this phone.");
  assert.equal(b.json.device, 'Pixel 7');
  assert.equal(b.json.canMove, true);
  assert.equal(b.json.otherPhoneSilent, false, 'the riding phone was just seen');
  assert.ok(b.json.unlocksInSec > 0 && b.json.unlocksInSec <= config.rideLockStaleMin * 60);
  assert.ok(b.json.lockToken);
  const web = await login(u.email, null, { client: 'web' });
  assert.equal(web.status, 423);
  assert.equal(web.json.error, "You're on a ride on Pixel 7. End the ride on that phone to sign in here.");
  assert.equal(web.json.canMove, false);
  ws.close();
});

test('#19 a riding phone that went silent: the exact wait until the lock ends by itself', async () => {
  const { u, phone, ws } = await onRide('wait');
  const r = await env.gw.soda.findOne('auth_sessions', { sessionId: phone.json.sessionId });
  const seen = Date.now() - 4 * 60000; // silent for 4 minutes
  await env.gw.soda.replace('auth_sessions', r.key, { ...r.value, lastSeenAt: seen, rideSeenAt: seen });
  env.gw.sessions.invalidateLocal({ sids: [phone.json.sessionId] });
  const b = await login(u.email, DEV_B);
  assert.equal(b.status, 423, JSON.stringify(b.json));
  assert.equal(b.json.otherPhoneSilent, true);
  const expected = config.rideLockStaleMin * 60 - 4 * 60;
  assert.ok(Math.abs(b.json.unlocksInSec - expected) <= 3, `unlocksInSec ${b.json.unlocksInSec} ~ ${expected}`);
  ws.close();
});

test('#19 "Sign in here" (code handover): the old phone is told why on REST and on refresh; the open SOS stays', async () => {
  const { u, phone, groupId, ws } = await onRide('move');
  ws.sendJson({ type: 'SOS', lat: 17.3, lng: 78.4, clientId: 'sos-362-move' });
  const own = await ws.next((m) => m.type === 'ALERT');
  const b = await login(u.email, DEV_B);
  mails.length = 0;
  assert.equal((await call('POST', '/auth/ride-lock/code', { lockToken: b.json.lockToken })).status, 202);
  const code = codeIn(mails.find((m) => m.to === u.email && /Ride sign-in code/.test(m.subject)));
  const ok = await call('POST', '/auth/ride-lock/verify', { lockToken: b.json.lockToken, code }, null, APP2);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.equal(ok.json.handedOver, true);
  // Old phone, REST: still SESSION_INVALID (every build signs out), now with the reason and plain words.
  const me = await call('GET', '/me', null, phone.json.token);
  assert.equal(me.status, 401);
  assert.equal(me.json.code, 'SESSION_INVALID');
  assert.equal(me.json.reason, 'RIDE_HANDOVER');
  assert.match(me.json.error, /signed in on another phone during your ride/);
  // Old phone, refresh (the app confirms SESSION_INVALID with one refresh first): the same words.
  const rf = await call('POST', '/auth/refresh', { refreshToken: phone.json.refreshToken });
  assert.equal(rf.status, 401);
  assert.equal(rf.json.code, 'SESSION_INVALID');
  assert.equal(rf.json.reason, 'RIDE_HANDOVER');
  // The open SOS is untouched; the old socket keeps safety-only mode.
  await ws.next((x) => x.type === 'SAFETY_ONLY');
  assert.equal(env.gw.convoys.rooms.get(groupId).alerts.get(own.alert.alertId).resolved, false);
  ws.close();
});

test('#21 a plain expired short token answers TOKEN_EXPIRED and the refresh works (no sign-out)', async () => {
  const u = await rider('plain');
  const s = await login(u.email, DEV_A);
  const r = await call('GET', '/me', null, expiredAccess(u.user.userId, s.json.sessionId));
  assert.equal(r.status, 401);
  assert.equal(r.json.code, 'TOKEN_EXPIRED');
  // The app sends its expired access token along with the refresh (v3.62): still a normal refresh.
  const rf = await call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, expiredAccess(u.user.userId, s.json.sessionId));
  assert.equal(rf.status, 200, JSON.stringify(rf.json));
  assert.ok(rf.json.token);
});

for (const status of ['ON_HOLD', 'BLOCKED']) {
  test(`#21 account ${status} while signed in: GET /me and the refresh answer ACCOUNT_${status}`, async () => {
    const u = await rider(`st${status.toLowerCase()}`);
    const s = await login(u.email, DEV_A);
    await env.gw.auth.setUserStatus({ userId: 'admin-test' }, u.user.userId, status, 'test');
    const me = await call('GET', '/me', null, s.json.token);
    assert.equal(me.status, 403);
    assert.equal(me.json.code, `ACCOUNT_${status}`);
    // The usual path on a phone: the short token ran out, the refresh learns it.
    const rf = await call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, expiredAccess(u.user.userId, s.json.sessionId));
    assert.equal(rf.status, 403, JSON.stringify(rf.json));
    assert.equal(rf.json.code, `ACCOUNT_${status}`);
    // Back to ACTIVE: the revoked session is just a session that ended (the rider signs in again).
    await env.gw.auth.setUserStatus({ userId: 'admin-test' }, u.user.userId, 'ACTIVE');
    const again = await call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken });
    assert.equal(again.json.code, 'SESSION_INVALID');
  });
}

test('#21 account deleted on another phone: the refresh with the expired Bearer token answers ACCOUNT_GONE', async () => {
  const u = await rider('gone');
  const a = await login(u.email, DEV_A);
  const other = await login(u.email, DEV_B);
  assert.equal((await call('DELETE', '/me', { currentPassword: 'Password#123' }, other.json.token)).status, 200);
  const me = await call('GET', '/me', null, a.json.token);
  assert.equal(me.json.code, 'ACCOUNT_GONE');
  const rf = await call('POST', '/auth/refresh', { refreshToken: a.json.refreshToken }, expiredAccess(u.user.userId, a.json.sessionId));
  assert.equal(rf.status, 401, JSON.stringify(rf.json));
  assert.equal(rf.json.code, 'ACCOUNT_GONE');
  // Without a Bearer token naming that session nothing is told about any account.
  const bare = await call('POST', '/auth/refresh', { refreshToken: a.json.refreshToken });
  assert.equal(bare.json.code, 'SESSION_INVALID');
  const forged = await call('POST', '/auth/refresh', { refreshToken: a.json.refreshToken }, expiredAccess(u.user.userId, 'S-other'));
  assert.equal(forged.json.code, 'SESSION_INVALID');
});
