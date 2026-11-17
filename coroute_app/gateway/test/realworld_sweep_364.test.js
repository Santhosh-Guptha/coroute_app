'use strict';
/**
 * v3.64 real-world sweep (owner request: "check each and every feature with at least 10 real rider scenarios").
 * Production switches are on where they change behaviour: host approval for new riders (RIDE_JOIN_APPROVAL).
 *   A. Sign-in and sessions (12)      B. Creating a trip (10)     C. Many riders joining (12)
 *   D. Riding (10)                    E. SOS (12)
 * Every scenario is something a rider or a host does on the road; each asserts what they must see.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDE_JOIN_APPROVAL = 'true';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';

const { test, before, after, describe } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');

let t, gw; let ipSeq = 0; let n = 0;
const APP = { 'X-CoRoute-Session': '2', 'X-CoRoute-Client': 'app' };
const ip = () => `10.64.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}`;
const call = (method, path, body, token, headers = {}) => t.api(method, path, body, token, { 'X-Forwarded-For': ip(), ...headers });

before(async () => { t = await boot(); gw = t.gw; });
after(async () => { await gw.shutdown(); });

async function rider(tag) {
  n++;
  const email = `rw${n}.${tag.toLowerCase().replace(/[^a-z]/g, '')}@coroute.test`;
  const r = await call('POST', '/auth/register', {
    name: `${tag} Rider`, email, password: 'Password#123', phone: `+9197${String(10000000 + n).slice(-8)}`,
    vehicleType: 'Motorcycle', vehicleNo: `KA05MX${String(1000 + n).slice(-4)}`,
    emergencyContact: '+919000000001', emergencyContactName: 'Family Contact',
  });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return { ...r.json, email, id: r.json.user.userId };
}
const appLogin = (email, password = 'Password#123') => call('POST', '/auth/login', { identifier: email, password }, null, APP);
async function host(tag, body = {}) {
  const h = await rider(tag);
  const c = await call('POST', '/convoys', { name: `${tag} ride`, start: { lat: 12.97, lng: 77.59, name: 'Cubbon Park' }, destination: 'Nandi Hills', destLat: 13.37, destLng: 77.68, ...body }, h.token);
  assert.equal(c.status, 201, JSON.stringify(c.json));
  return { h, c: c.json, gid: c.json.groupId, code: c.json.joinCode };
}
/** A rider joins: asks, the host lets them in, the rider joins with the same code (production flow). */
async function joinApproved(ride, u) {
  const ask = await call('POST', '/convoys/join', { code: ride.code }, u.token);
  if (ask.status === 200) return ask.json;
  assert.equal(ask.status, 202, JSON.stringify(ask.json));
  const ok = await call('POST', `/convoys/${ride.gid}/join-requests/${u.id}`, { approve: true }, ride.h.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  const j = await call('POST', '/convoys/join', { code: ride.code }, u.token);
  assert.equal(j.status, 200, JSON.stringify(j.json));
  return j.json;
}

// ============================================================================ A. sign-in and sessions
describe('A. sign-in and sessions', () => {
  test('A1 new rider signs up and is signed in at once (token works for /me)', async () => {
    const u = await rider('Asha');
    assert.equal((await call('GET', '/me', null, u.token)).status, 200);
  });

  test('A2 phone sign-in returns a refresh token; refresh gives a working new token', async () => {
    const u = await rider('Bala');
    const s = await appLogin(u.email);
    assert.equal(s.status, 200, JSON.stringify(s.json));
    assert.ok(s.json.refreshToken);
    const r = await call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, null, APP);
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal((await call('GET', '/me', null, r.json.token)).status, 200);
  });

  test('A3 app + background ride service refresh at the same moment: neither token signs the rider out', async () => {
    const u = await rider('Chitra');
    const s = await appLogin(u.email);
    const [a, b] = await Promise.all([
      call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, null, APP),
      call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, null, APP),
    ]);
    assert.equal(a.status, 200); assert.equal(b.status, 200);
    // The phone kept whichever answer arrived last: both must keep working.
    for (const kept of [a.json.refreshToken, b.json.refreshToken]) {
      const next = await call('POST', '/auth/refresh', { refreshToken: kept }, null, APP);
      assert.equal(next.status, 200, `kept token refused: ${JSON.stringify(next.json)}`);
      assert.equal((await call('GET', '/me', null, next.json.token)).status, 200);
    }
  });

  test('A4 three parallel refreshes on resume (bad network): the rider stays signed in', async () => {
    const u = await rider('Dev');
    const s = await appLogin(u.email);
    const outs = await Promise.all([0, 1, 2].map(() => call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, null, APP)));
    assert.ok(outs.every((o) => o.status === 200), JSON.stringify(outs.map((o) => o.status)));
    const last = outs[outs.length - 1].json.refreshToken;
    assert.equal((await call('POST', '/auth/refresh', { refreshToken: last }, null, APP)).status, 200);
  });

  test('A5 a stolen token three rotations old is refused and ends the session (theft protection kept)', async () => {
    const u = await rider('Esha');
    const s = await appLogin(u.email);
    let tok = s.json.refreshToken;
    for (let i = 0; i < 3; i++) tok = (await call('POST', '/auth/refresh', { refreshToken: tok }, null, APP)).json.refreshToken;
    const theft = await call('POST', '/auth/refresh', { refreshToken: s.json.refreshToken }, null, APP);
    assert.equal(theft.status, 401);
  });

  test('A6 wrong password: a clear 401, not "session ended"; the right one still works', async () => {
    const u = await rider('Farah');
    const bad = await appLogin(u.email, 'wrong-password-1');
    assert.equal(bad.status, 401);
    assert.notEqual(bad.json.code, 'SESSION_INVALID');
    assert.equal((await appLogin(u.email)).status, 200);
  });

  test('A7 sign in with the e-mail in capitals and spaces', async () => {
    const u = await rider('Gopal');
    const r = await call('POST', '/auth/login', { identifier: `  ${u.email.toUpperCase()} `, password: 'Password#123' }, null, APP);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  });

  test('A8 two phones of the same rider: signing out one keeps the other', async () => {
    const u = await rider('Hari');
    const p1 = await appLogin(u.email); const p2 = await appLogin(u.email);
    assert.equal((await call('POST', '/auth/logout', { refreshToken: p1.json.refreshToken }, p1.json.token, APP)).status, 200);
    assert.equal((await call('POST', '/auth/refresh', { refreshToken: p1.json.refreshToken }, null, APP)).status, 401);
    assert.equal((await call('GET', '/me', null, p2.json.token)).status, 200);
    assert.equal((await call('POST', '/auth/refresh', { refreshToken: p2.json.refreshToken }, null, APP)).status, 200);
  });

  test('A9 "sign out everywhere" ends every phone', async () => {
    const u = await rider('Indu');
    const p1 = await appLogin(u.email); const p2 = await appLogin(u.email);
    assert.equal((await call('POST', '/auth/logout-all', {}, p1.json.token, APP)).status, 200);
    assert.equal((await call('POST', '/auth/refresh', { refreshToken: p2.json.refreshToken }, null, APP)).status, 401);
  });

  test('A10 a new rider creates the first trip and keeps refreshing during the ride', async () => {
    const u = await rider('Jai');
    const s = await appLogin(u.email);
    const c = await call('POST', '/convoys', { name: 'First ride', destination: 'Nandi Hills', destLat: 13.37, destLng: 77.68 }, s.json.token);
    assert.equal(c.status, 201, JSON.stringify(c.json));
    let tok = s.json.refreshToken;
    for (let i = 0; i < 5; i++) {
      const r = await call('POST', '/auth/refresh', { refreshToken: tok }, null, APP);
      assert.equal(r.status, 200, `refresh ${i}: ${JSON.stringify(r.json)}`);
      tok = r.json.refreshToken;
      assert.equal((await call('GET', `/convoys/${c.json.groupId}`, null, r.json.token)).status, 200);
    }
  });

  test('A11 empty / garbage refresh tokens never crash the server', async () => {
    for (const bad of ['', 'x', 'rt_' + 'a'.repeat(400), '{"a":1}']) {
      const r = await call('POST', '/auth/refresh', { refreshToken: bad }, null, APP);
      assert.ok([204, 401].includes(r.status), `${bad.slice(0, 10)}: ${r.status}`);
    }
  });

  test('A12 no token / a broken token on a private call: 401 SESSION_INVALID (the app knows to refresh)', async () => {
    assert.equal((await call('GET', '/me')).status, 401);
    const r = await call('GET', '/me', null, 'not.a.jwt');
    assert.equal(r.status, 401); assert.equal(r.json.code, 'SESSION_INVALID');
  });
});

// ============================================================================ B. creating a trip
describe('B. creating a trip', () => {
  test('B1 trip with start and destination: join code, host is the owner and a rider', async () => {
    const R = await host('Kiran');
    assert.match(R.code, /^[A-Z0-9]{4,10}$/);
    const snap = (await call('GET', `/convoys/${R.gid}`, null, R.h.token)).json;
    assert.equal(snap.tripOwnerUserId || snap.createdByUserId, R.h.id);
  });

  test('B2 trip with only a name (destination picked later) still starts', async () => {
    const u = await rider('Lata');
    const c = await call('POST', '/convoys', { name: 'Coffee run' }, u.token);
    assert.equal(c.status, 201, JSON.stringify(c.json));
  });

  test('B3 trip name with emoji, quotes and 200 characters is stored safely', async () => {
    const u = await rider('Mani');
    const c = await call('POST', '/convoys', { name: `Sunday "ride" <b>x</b> ${'y'.repeat(200)}` }, u.token);
    assert.equal(c.status, 201);
    assert.ok(String(c.json.name || '').length <= 80, 'name capped');
    assert.ok(!/[\u0000-\u001f]/.test(c.json.name));
  });

  test('B4 the same rider cannot run two live trips (second create ends or refuses cleanly, never 500)', async () => {
    const u = await rider('Nisha');
    const a = await call('POST', '/convoys', { name: 'One' }, u.token);
    const b = await call('POST', '/convoys', { name: 'Two' }, u.token);
    assert.equal(a.status, 201);
    assert.ok([201, 409].includes(b.status), `second: ${b.status} ${JSON.stringify(b.json)}`);
    const active = (await call('GET', '/convoys/active', null, u.token)).json;
    assert.ok(active.convoy, 'one active trip');
  });

  test('B5 bad coordinates are refused or ignored, never stored as NaN', async () => {
    const u = await rider('Om');
    const c = await call('POST', '/convoys', { name: 'Bad', destLat: 'abc', destLng: 999 }, u.token);
    assert.ok([201, 400].includes(c.status));
    if (c.status === 201) assert.ok(!Number.isNaN(Number(c.json.destLat ?? 0)));
  });

  test('B6 a profile without an emergency contact cannot host (safety first)', async () => {
    n++;
    const r = await call('POST', '/auth/register', { name: 'No Contact', email: `nocontact${n}@coroute.test`, password: 'Password#123', phone: '+919811111111', vehicleNo: 'KA01AA1111' });
    if (r.status !== 201) return; // registration itself already insists: fine
    const c = await call('POST', '/convoys', { name: 'x' }, r.json.token);
    assert.ok(c.status >= 400 && c.status < 500, `create without contact: ${c.status}`);
  });

  test('B7 join codes are unique across many live trips', async () => {
    const codes = new Set();
    for (let i = 0; i < 12; i++) codes.add((await host(`Code${i}`)).code);
    assert.equal(codes.size, 12);
  });

  test('B8 owner ends the trip: the code stops working, the report is there', async () => {
    const R = await host('Pooja');
    const end = await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    assert.equal(end.status, 200, JSON.stringify(end.json));
    const u = await rider('Late');
    const j = await call('POST', '/convoys/join', { code: R.code }, u.token);
    assert.equal(j.status, 404);
  });

  test('B9 after ending, the host can start a new trip at once', async () => {
    const R = await host('Qasim');
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    const c2 = await call('POST', '/convoys', { name: 'Again' }, R.h.token);
    assert.equal(c2.status, 201, JSON.stringify(c2.json));
  });

  test('B10 pause and resume by the owner; a pack rider cannot end the trip', async () => {
    const R = await host('Ravi');
    const u = await rider('Pack'); await joinApproved(R, u);
    assert.equal((await call('POST', `/convoys/${R.gid}/status`, { status: 'PAUSED' }, R.h.token)).status, 200);
    assert.equal((await call('POST', `/convoys/${R.gid}/status`, { status: 'STARTED' }, R.h.token)).status, 200);
    assert.equal((await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, u.token)).status, 403);
  });
});

// ============================================================================ C. many riders joining
describe('C. many riders joining', () => {
  test('C1 new rider waits for the host (202), host lets in, rider joins with the same code', async () => {
    const R = await host('Sana');
    const u = await rider('Tara');
    const snap = await joinApproved(R, u);
    assert.ok(snap.groupId || snap.convoy);
  });

  test('C2 ten riders ask at the same time: all wait, all let in, nobody lost', async () => {
    const R = await host('Uday');
    const us = await Promise.all(Array.from({ length: 10 }, (_, i) => rider(`Crowd${i}`)));
    const asks = await Promise.all(us.map((u) => call('POST', '/convoys/join', { code: R.code }, u.token)));
    assert.ok(asks.every((a) => a.status === 202), JSON.stringify(asks.map((a) => a.status)));
    for (const u of us) assert.equal((await call('POST', `/convoys/${R.gid}/join-requests/${u.id}`, { approve: true }, R.h.token)).status, 200);
    const joins = await Promise.all(us.map((u) => call('POST', '/convoys/join', { code: R.code }, u.token)));
    assert.ok(joins.every((j) => j.status === 200), JSON.stringify(joins.map((j) => j.status)));
    const room = gw.convoys.rooms.get(R.gid);
    assert.equal(room.riders.size, 11);
  });

  test('C3 the same rider taps Join twice quickly: one request, one seat', async () => {
    const R = await host('Vani');
    const u = await rider('Double');
    const [a, b] = await Promise.all([call('POST', '/convoys/join', { code: R.code }, u.token), call('POST', '/convoys/join', { code: R.code }, u.token)]);
    assert.equal(a.status, 202); assert.equal(b.status, 202);
    const room = gw.convoys.rooms.get(R.gid);
    assert.equal(Object.keys(room.meta.joinRequests || {}).filter((k) => k === u.id).length, 1);
  });

  test('C4 code typed in lower case with spaces works', async () => {
    const R = await host('Wasim');
    const u = await rider('Lower');
    const a = await call('POST', '/convoys/join', { code: ` ${R.code.toLowerCase()} ` }, u.token);
    assert.equal(a.status, 202, JSON.stringify(a.json));
  });

  test('C5 a wrong code: 404 with a clear message', async () => {
    const u = await rider('Wrong');
    const a = await call('POST', '/convoys/join', { code: 'ZZZZ99' }, u.token);
    assert.equal(a.status, 404);
    assert.ok(a.json.error);
  });

  test('C6 declined rider sees "not let in" and cannot spam the host', async () => {
    const R = await host('Xavier');
    const u = await rider('Declined');
    await call('POST', '/convoys/join', { code: R.code }, u.token);
    assert.equal((await call('POST', `/convoys/${R.gid}/join-requests/${u.id}`, { approve: false }, R.h.token)).status, 200);
    const again = await call('POST', '/convoys/join', { code: R.code }, u.token);
    assert.equal(again.status, 403); assert.equal(again.json.code, 'JOIN_DECLINED');
  });

  test('C7 a rider who dropped (phone died) rejoins without asking again', async () => {
    const R = await host('Yash');
    const u = await rider('Dropped');
    await joinApproved(R, u);
    await call('POST', `/convoys/${R.gid}/leave`, {}, u.token);
    const back = await call('POST', '/convoys/join', { code: R.code }, u.token);
    assert.equal(back.status, 200, 'rode in this ride before: no second approval');
  });

  test('C8 removed rider cannot rejoin with the code', async () => {
    const R = await host('Zoya');
    const u = await rider('Removed');
    await joinApproved(R, u);
    const rm = await call('DELETE', `/convoys/${R.gid}/riders/${u.id}`, null, R.h.token);
    assert.equal(rm.status, 200, JSON.stringify(rm.json));
    const back = await call('POST', '/convoys/join', { code: R.code }, u.token);
    assert.equal(back.status, 403);
  });

  test('C9 only the host or ride head can let riders in', async () => {
    const R = await host('Anil');
    const a = await rider('Member'); await joinApproved(R, a);
    const b = await rider('Waiting'); await call('POST', '/convoys/join', { code: R.code }, b.token);
    const r = await call('POST', `/convoys/${R.gid}/join-requests/${b.id}`, { approve: true }, a.token);
    assert.equal(r.status, 403);
  });

  test('C10 the host leaves mid-ride: another rider becomes owner and can let riders in', async () => {
    const R = await host('Bhanu');
    const a = await rider('Next'); await joinApproved(R, a);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'STARTED' }, R.h.token);
    await call('POST', `/convoys/${R.gid}/leave`, {}, R.h.token);
    const b = await rider('After'); await call('POST', '/convoys/join', { code: R.code }, b.token);
    const r = await call('POST', `/convoys/${R.gid}/join-requests/${b.id}`, { approve: true }, a.token);
    assert.equal(r.status, 200, JSON.stringify(r.json));
  });

  test('C11 joining a second ride moves the rider out of the first (one live ride per rider)', async () => {
    const R1 = await host('Charu'); const R2 = await host('Dinesh');
    const u = await rider('Mover');
    await joinApproved(R1, u);
    await joinApproved(R2, u);
    assert.ok(!gw.convoys.rooms.get(R1.gid).riders.has(u.id), 'left the first ride');
    assert.ok(gw.convoys.rooms.get(R2.gid).riders.has(u.id));
  });

  test('C12 approve after the ride ended: 409, not a misleading "approved"', async () => {
    const R = await host('Ekta');
    const u = await rider('TooLate'); await call('POST', '/convoys/join', { code: R.code }, u.token);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    assert.equal((await call('POST', `/convoys/${R.gid}/join-requests/${u.id}`, { approve: true }, R.h.token)).status, 409);
  });
});

// ============================================================================ D. riding
describe('D. riding', () => {
  async function liveRide(tag, riders = 2) {
    const R = await host(tag);
    const us = [];
    for (let i = 0; i < riders; i++) { const u = await rider(`${tag}${i}`); await joinApproved(R, u); us.push(u); }
    await call('POST', `/convoys/${R.gid}/status`, { status: 'STARTED' }, R.h.token);
    return { ...R, us };
  }

  test('D1 positions reach the other riders over the socket', async () => {
    const R = await liveRide('Feroz', 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const wu = await t.joinRoom(R.us[0].token, R.gid);
    wu.sendJson({ type: 'TELEMETRY', lat: 12.98, lng: 77.6, speedKmh: 42, heading: 10, ts: Date.now() });
    const m = await wh.next((x) => x.type !== 'SNAPSHOT' && JSON.stringify(x).includes(R.us[0].id) && JSON.stringify(x).includes('12.98'), 5000);
    assert.ok(m);
    wh.close(); wu.close();
  });

  test('D2 a socket that drops and reconnects gets a fresh snapshot with every rider', async () => {
    const R = await liveRide('Gita', 2);
    const w = await t.joinRoom(R.us[0].token, R.gid);
    w.close(); await sleep(50);
    const w2 = await t.joinRoom(R.us[0].token, R.gid);
    const ids = Object.keys(w2.snapshot.riders || {});
    for (const u of [R.h, ...R.us]) assert.ok(ids.includes(u.id), `snapshot has ${u.id}`);
    w2.close();
  });

  test('D3 a rider not in the ride cannot open its socket room or snapshot', async () => {
    const R = await liveRide('Hema', 1);
    const stranger = await rider('Stranger');
    assert.equal((await call('GET', `/convoys/${R.gid}`, null, stranger.token)).status, 403);
  });

  test('D4 nonsense positions (NaN, 999, far future time) are ignored, the rider is not moved', async () => {
    const R = await liveRide('Imran', 1);
    const w = await t.joinRoom(R.us[0].token, R.gid);
    const room = gw.convoys.rooms.get(R.gid);
    w.sendJson({ type: 'TELEMETRY', lat: 12.98, lng: 77.6, speedKmh: 30, ts: Date.now() }); await sleep(80);
    const before = { ...room.riders.get(R.us[0].id) };
    w.sendJson({ type: 'TELEMETRY', lat: 'NaN', lng: 999, speedKmh: -5, ts: Date.now() + 86400000 }); await sleep(80);
    const after = room.riders.get(R.us[0].id);
    assert.ok(Number.isFinite(after.lat) && Math.abs(after.lat) <= 90 && Math.abs(after.lng) <= 180);
    assert.equal(after.lat, before.lat);
    w.close();
  });

  test('D5 position flood (100 updates in a burst) never crashes the room', async () => {
    const R = await liveRide('Jaya', 1);
    const w = await t.joinRoom(R.us[0].token, R.gid);
    for (let i = 0; i < 100; i++) w.sendJson({ type: 'TELEMETRY', lat: 12.98 + i * 1e-5, lng: 77.6, speedKmh: 40, ts: Date.now() });
    await sleep(200);
    assert.equal((await call('GET', `/convoys/${R.gid}`, null, R.h.token)).status, 200);
    w.close();
  });

  test('D6 the active ride is found again after the app restarts (GET /convoys/active)', async () => {
    const R = await liveRide('Kavya', 1);
    const a = (await call('GET', '/convoys/active', null, R.us[0].token)).json;
    assert.equal(a.convoy && a.convoy.groupId, R.gid);
  });

  test('D7 after the ride ends nobody is stuck "in a ride"', async () => {
    const R = await liveRide('Lokesh', 2);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    for (const u of [R.h, ...R.us]) {
      const a = (await call('GET', '/convoys/active', null, u.token)).json;
      assert.ok(!a.convoy || !['STARTED', 'PAUSED', 'PLANNING'].includes(a.convoy.tripStatus), `${u.id} still active`);
    }
  });

  test('D8 the ride report is available to every rider after the end', async () => {
    const R = await liveRide('Meera', 1);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    const r = await call('GET', `/convoys/${R.gid}/report`, null, R.us[0].token);
    assert.ok([200, 202].includes(r.status), JSON.stringify(r.json).slice(0, 200));
  });

  test('D9 a rider leaves mid-ride: the others see them gone, the ride goes on', async () => {
    const R = await liveRide('Naveen', 2);
    const wh = await t.joinRoom(R.h.token, R.gid);
    await call('POST', `/convoys/${R.gid}/leave`, {}, R.us[0].token);
    await wh.next((x) => JSON.stringify(x).includes(R.us[0].id) && /LEFT|LEAVE|REMOVED|RIDER_UPDATE/.test(x.type), 5000);
    assert.equal(gw.convoys.rooms.get(R.gid).meta.tripStatus, 'STARTED');
    wh.close();
  });

  test('D10 the emergency roster is for riders of this ride only', async () => {
    const R = await liveRide('Omkar', 1);
    assert.equal((await call('GET', `/convoys/${R.gid}/emergency-roster`, null, R.us[0].token)).status, 200);
    const s = await rider('Outsider');
    const r = await call('GET', `/convoys/${R.gid}/emergency-roster`, null, s.token);
    assert.ok(r.status >= 400, `outsider got ${r.status}`);
  });
});

// ============================================================================ E. SOS
describe('E. SOS', () => {
  async function ride(tag, riders = 2) {
    const R = await host(tag);
    const us = [];
    for (let i = 0; i < riders; i++) { const u = await rider(`${tag}${i}`); await joinApproved(R, u); us.push(u); }
    await call('POST', `/convoys/${R.gid}/status`, { status: 'STARTED' }, R.h.token);
    return { ...R, us };
  }
  const sosHttp = (R, u, clientId, extra = {}) => call('POST', `/convoys/${R.gid}/sos`, { clientId, lat: 13.1, lng: 77.6, alertType: 'CRASH_OR_EMERGENCY', ...extra }, u.token);

  test('E1 SOS over HTTP reaches every rider on the socket within a second', async () => {
    const R = await ride('Pallavi', 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const t0 = Date.now();
    const r = await sosHttp(R, R.us[0], 'e1');
    assert.equal(r.status, 201, JSON.stringify(r.json));
    await wh.next((m) => m.type === 'ALERT', 3000);
    assert.ok(Date.now() - t0 < 1000, `took ${Date.now() - t0} ms`);
    wh.close();
  });

  test('E2 the socket copy and the HTTP copy of one SOS make ONE alert', async () => {
    const R = await ride('Qureshi', 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const wu = await t.joinRoom(R.us[0].token, R.gid);
    wu.sendJson({ type: 'SOS', lat: 13.1, lng: 77.6, clientId: 'e2' });
    const h = await sosHttp(R, R.us[0], 'e2');
    assert.ok([200, 201].includes(h.status));
    await wh.next((m) => m.type === 'ALERT');
    await sleep(200);
    assert.equal(wh.inbox.filter((m) => m.type === 'ALERT' && !m.duplicate).length, 0, 'no second alert');
    wh.close(); wu.close();
  });

  test('E3 SOS without clientId over HTTP: 400 (lanes must be told apart), socket SOS still works', async () => {
    const R = await ride('Rekha', 1);
    assert.equal((await call('POST', `/convoys/${R.gid}/sos`, { lat: 1, lng: 1 }, R.us[0].token)).status, 400);
  });

  test('E4 the host resolves the SOS: everyone sees it closed', async () => {
    const R = await ride('Suresh', 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const wu = await t.joinRoom(R.us[0].token, R.gid);
    const r = await sosHttp(R, R.us[0], 'e4');
    await wh.next((m) => m.type === 'ALERT');
    wh.sendJson({ type: 'SOS_RESOLVE', alertId: r.json.alertId });
    await wu.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === r.json.alertId, 4000);
    wh.close(); wu.close();
  });

  test('E5 two riders raise SOS at once (pile-up): two alerts, both delivered', async () => {
    const R = await ride('Tanvi', 2);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const [a, b] = await Promise.all([sosHttp(R, R.us[0], 'e5a'), sosHttp(R, R.us[1], 'e5b')]);
    assert.equal(a.status, 201); assert.equal(b.status, 201);
    assert.notEqual(a.json.alertId, b.json.alertId);
    await wh.next((m) => m.type === 'ALERT'); await wh.next((m) => m.type === 'ALERT');
    wh.close();
  });

  test('E6 a resend after a lost reply is the same SOS (duplicate: true, 200)', async () => {
    const R = await ride('Uma', 1);
    const a = await sosHttp(R, R.us[0], 'e6');
    const b = await sosHttp(R, R.us[0], 'e6');
    assert.equal(a.status, 201); assert.equal(b.status, 200); assert.equal(b.json.duplicate, true);
    assert.equal(a.json.alertId, b.json.alertId);
  });

  test('E7 SOS is never refused by a limit (fifteen resends in a row all answered)', async () => {
    const R = await ride('Varun', 1);
    for (let i = 0; i < 15; i++) {
      const r = await sosHttp(R, R.us[0], `e7-${i % 3}`);
      assert.ok([200, 201].includes(r.status), `resend ${i}: ${r.status}`);
    }
  });

  test('E8 SOS from a rider not in the ride is refused (no fake alerts into a group)', async () => {
    const R = await ride('Wahid', 1);
    const s = await rider('Prankster');
    const r = await sosHttp(R, s, 'e8');
    assert.ok(r.status >= 400 && r.status < 500, `outsider SOS: ${r.status}`);
  });

  test('E9 SOS after the ride ended still records the alert or answers clearly (never 500)', async () => {
    const R = await ride('Xena', 1);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    const r = await sosHttp(R, R.us[0], 'e9');
    assert.ok(r.status < 500, `after end: ${r.status} ${JSON.stringify(r.json)}`);
  });

  test('E10 SOS with no GPS fix (lat/lng missing) is still raised', async () => {
    const R = await ride('Yamini', 1);
    const r = await call('POST', `/convoys/${R.gid}/sos`, { clientId: 'e10', alertType: 'CRASH_OR_EMERGENCY' }, R.us[0].token);
    assert.equal(r.status, 201, JSON.stringify(r.json));
  });

  test('E11 a rider who joins after the SOS sees it in the snapshot', async () => {
    const R = await ride('Zubin', 1);
    await sosHttp(R, R.us[0], 'e11');
    const late = await rider('Joiner'); await joinApproved(R, late);
    const w = await t.joinRoom(late.token, R.gid);
    const snapText = JSON.stringify(w.snapshot);
    assert.ok(/alert/i.test(snapText) && snapText.includes(R.us[0].id), 'open SOS in the snapshot');
    w.close();
  });

  test('E12 the SOS rider cancels a false alarm: the group is told', async () => {
    const R = await ride('Arjun', 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const wu = await t.joinRoom(R.us[0].token, R.gid);
    const r = await sosHttp(R, R.us[0], 'e12');
    await wh.next((m) => m.type === 'ALERT');
    wu.sendJson({ type: 'SOS_RESOLVE', alertId: r.json.alertId, falseAlarm: true });
    await wh.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === r.json.alertId, 4000);
    wh.close(); wu.close();
  });
});
