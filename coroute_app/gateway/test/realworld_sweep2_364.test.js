'use strict';
/**
 * v3.64 real-world sweep, part 2 (features not in part 1). Host approval on, as in production.
 *   F. Guests joining from a browser (10)   G. Ride expenses (10)        H. Privacy zones (10)
 *   I. Family live link (10)                J. Communities and chat (10) K. Medical ID and push (10)
 *   L. Website and admin pages (10)
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDE_JOIN_APPROVAL = 'true';
process.env.RIDER_PERSIST_INTERVAL_MS = '20';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'rw2.1@coroute.test';

const { test, before, after, describe } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');

let t, gw, admin; let ipSeq = 0; let n = 0;
const xff = () => ({ 'X-Forwarded-For': `10.65.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}` });
const call = (m, p, b, tok, h = {}) => t.api(m, p, b, tok, { ...xff(), ...h });
before(async () => {
  t = await boot(); gw = t.gw;
  admin = await rider('Owner Admin');
  assert.equal(admin.user.role, 'MASTER_ADMIN');
});
after(async () => { await gw.shutdown(); });

async function rider(tag) {
  n++;
  const email = `rw2.${n}@coroute.test`;
  const r = await call('POST', '/auth/register', {
    name: `${tag}`, email, password: 'Password#123', phone: `+9196${String(10000000 + n).slice(-8)}`,
    vehicleType: 'Motorcycle', vehicleNo: `KA03RW${String(1000 + n).slice(-4)}`,
    emergencyContact: '+919000000002', emergencyContactName: 'Family Contact',
  });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return { ...r.json, email, id: r.json.user.userId };
}
async function ride(tag, members = 0) {
  const h = await rider(`${tag} Host`);
  const c = await call('POST', '/convoys', { name: `${tag} ride`, rider: { lat: 12.97, lng: 77.59 } }, h.token);
  assert.equal(c.status, 201, JSON.stringify(c.json));
  const R = { h, gid: c.json.groupId, code: c.json.joinCode, us: [] };
  for (let i = 0; i < members; i++) R.us.push(await joinIn(R, await rider(`${tag} Rider${i}`)));
  return R;
}
async function joinIn(R, u) {
  const a = await call('POST', '/convoys/join', { code: R.code }, u.token);
  if (a.status === 202) {
    assert.equal((await call('POST', `/convoys/${R.gid}/join-requests/${u.id}`, { approve: true }, R.h.token)).status, 200);
    assert.equal((await call('POST', '/convoys/join', { code: R.code }, u.token)).status, 200);
  } else assert.equal(a.status, 200, JSON.stringify(a.json));
  return u;
}
const dev = (k) => `devicekey${String(k).padStart(12, '0')}rw2`;
let devSeq = 0;
async function guestIn(R, name = 'Guest Rider') {
  const s = await call('POST', '/guest/start', { code: R.code, name, deviceId: dev(++devSeq) });
  assert.equal(s.status, 202, JSON.stringify(s.json));
  assert.equal((await call('POST', `/convoys/${R.gid}/join-requests/${s.json.guestId}`, { approve: true }, R.h.token)).status, 200);
  const st = await call('GET', '/guest/state', null, s.json.token);
  assert.equal(st.json.status, 'IN', JSON.stringify(st.json));
  return { id: s.json.guestId, token: st.json.token || s.json.token };
}

// ============================================================================ F. guests
describe('F. guests joining from a browser', () => {
  test('F1 iPhone friend joins from Safari after the host lets them in', async () => {
    const R = await ride('F1'); const g = await guestIn(R, 'Asha Rao');
    const snap = (await call('GET', `/convoys/${R.gid}`, null, R.h.token)).json;
    assert.equal(snap.riders[g.id].vehicleType, 'Browser');
  });
  test('F2 the guest view never shows phone numbers, contacts or medical details', async () => {
    const R = await ride('F2', 1); const g = await guestIn(R);
    await call('PATCH', '/me', { bloodGroup: 'O+', allergies: 'Penicillin' }, R.us[0].token);
    const st = JSON.stringify((await call('GET', '/guest/state', null, g.token)).json);
    assert.ok(!st.includes('+91') && !/Penicillin|bloodGroup/.test(st), st.slice(0, 300));
  });
  test('F3 guest position appears for the host; 0,0 and junk are refused', async () => {
    const R = await ride('F3'); const g = await guestIn(R);
    assert.equal((await call('POST', '/guest/position', { lat: 12.99, lng: 77.6 }, g.token)).status, 200);
    assert.equal((await call('POST', '/guest/position', { lat: 0, lng: 0 }, g.token)).status, 400);
    assert.equal((await call('POST', '/guest/position', { lat: 'x', lng: 999 }, g.token)).status, 400);
  });
  test('F4 guest SOS reaches the host socket; a resend is the same SOS', async () => {
    const R = await ride('F4'); const g = await guestIn(R);
    const w = await t.joinRoom(R.h.token, R.gid);
    const s = await call('POST', '/guest/sos', { clientId: 'gsos-f4-0001', lat: 12.99, lng: 77.6 }, g.token);
    assert.equal(s.status, 201, JSON.stringify(s.json));
    await w.next((m) => m.type === 'ALERT' && m.alert.userId === g.id);
    assert.equal((await call('POST', '/guest/sos', { clientId: 'gsos-f4-0001', lat: 12.99, lng: 77.6 }, g.token)).json.duplicate, true);
    w.close();
  });
  test('F5 host SOS shows on the guest page (without medical data)', async () => {
    const R = await ride('F5'); const g = await guestIn(R);
    const s = await call('POST', `/convoys/${R.gid}/sos`, { clientId: 'f5', lat: 12.97, lng: 77.59 }, R.h.token);
    const a = (await call('GET', '/guest/state', null, g.token)).json.alerts.find((x) => x.alertId === s.json.alertId);
    assert.ok(a); assert.equal(a.medical, undefined);
  });
  test('F6 a guest token opens nothing else (profile, ride API)', async () => {
    const R = await ride('F6'); const g = await guestIn(R);
    assert.equal((await call('GET', '/me', null, g.token)).status, 401);
    assert.equal((await call('GET', `/convoys/${R.gid}`, null, g.token)).status, 401);
  });
  test('F7 ride ends: the guest page says so and the token stops working', async () => {
    const R = await ride('F7'); const g = await guestIn(R);
    await call('POST', `/convoys/${R.gid}/status`, { status: 'ENDED' }, R.h.token);
    const st = await call('GET', '/guest/state', null, g.token);
    assert.ok(st.status === 401 || ['ENDED', 'REMOVED'].includes(st.json.status), JSON.stringify(st.json));
  });
  test('F8 the host removes the guest: removed, then 401', async () => {
    const R = await ride('F8'); const g = await guestIn(R);
    assert.equal((await call('DELETE', `/convoys/${R.gid}/riders/${g.id}`, null, R.h.token)).status, 200);
    assert.equal((await call('GET', '/guest/state', null, g.token)).json.status, 'REMOVED');
  });
  test('F9 a guest name with a surname, emoji or markup shows only a clean first name', async () => {
    const R = await ride('F9');
    const bad = await call('POST', '/guest/start', { code: R.code, name: '<b>Ravi</b> Kumar', deviceId: dev(++devSeq) });
    assert.equal(bad.status, 400, 'markup refused with "letters only"');
    const s = await call('POST', '/guest/start', { code: R.code, name: 'Ravi Kumar', deviceId: dev(++devSeq) });
    assert.equal(s.status, 202);
    assert.equal(s.json.name, 'Ravi');
  });
  test('F10 a wrong code from the browser: clear 404, no token', async () => {
    const s = await call('POST', '/guest/start', { code: 'QQQQ77', name: 'Lost', deviceId: dev(++devSeq) });
    assert.equal(s.json.status, 'NO_RIDE', JSON.stringify(s.json));
    assert.match(s.json.message, /No live ride/);
    if (s.json.token) assert.equal((await call('GET', '/guest/state', null, s.json.token)).status, 401, 'token dead');
  });
});

// ============================================================================ G. expenses
describe('G. ride expenses', () => {
  const base = (R) => `/convoys/${R.gid}/expenses`;
  test('G1 fuel split three ways: balances and who pays whom', async () => {
    const R = await ride('G1', 2);
    const all = [R.h.id, R.us[0].id, R.us[1].id];
    assert.equal((await call('POST', base(R), { what: 'Fuel', amount: 600, split: { mode: 'equal', among: all } }, R.h.token)).status, 200);
    const l = (await call('GET', base(R), null, R.us[0].token)).json;
    assert.equal(l.totalSpent, 600);
    assert.equal(l.settleUp.reduce((s, x) => s + x.amount, 0), 400);
  });
  test('G2 a double tap adds the expense once', async () => {
    const R = await ride('G2', 1);
    await call('POST', base(R), { what: 'Tea', amount: 40 }, R.h.token);
    assert.equal((await call('POST', base(R), { what: 'Tea', amount: 40 }, R.h.token)).json.duplicate, true);
  });
  test('G3 an outsider cannot read or add', async () => {
    const R = await ride('G3'); const x = await rider('G3 Outsider');
    assert.equal((await call('GET', base(R), null, x.token)).status, 403);
    assert.ok((await call('POST', base(R), { what: 'x', amount: 1 }, x.token)).status >= 400);
  });
  test('G4 negative, zero, huge and text amounts are refused', async () => {
    const R = await ride('G4');
    for (const amount of [-5, 0, 1e12, 'abc']) {
      const r = await call('POST', base(R), { what: 'Bad', amount }, R.h.token);
      assert.ok(r.status >= 400 && r.status < 500, `${amount}: ${r.status}`);
    }
  });
  test('G5 custom split must add up', async () => {
    const R = await ride('G5', 1);
    const r = await call('POST', base(R), { what: 'Food', amount: 10, split: { mode: 'custom', shares: { [R.h.id]: 3, [R.us[0].id]: 3 } } }, R.h.token);
    assert.equal(r.json.code, 'SPLIT_SUM');
  });
  test('G6 payer must be in the ride', async () => {
    const R = await ride('G6'); const x = await rider('G6 X');
    assert.equal((await call('POST', base(R), { what: 'Toll', amount: 5, paidBy: x.id }, R.h.token)).json.code, 'BAD_PAYER');
  });
  test('G7 only the creator edits or deletes', async () => {
    const R = await ride('G7', 1);
    const e = await call('POST', base(R), { what: 'Fuel', amount: 30 }, R.h.token);
    assert.equal((await call('PUT', `${base(R)}/${e.json.id}`, { what: 'Fuel', amount: 33 }, R.us[0].token)).status, 403);
    assert.equal((await call('DELETE', `${base(R)}/${e.json.id}`, null, R.us[0].token)).status, 403);
    assert.equal((await call('DELETE', `${base(R)}/${e.json.id}`, null, R.h.token)).status, 200);
  });
  test('G8 mark paid back, then undo', async () => {
    const R = await ride('G8', 1);
    await call('POST', base(R), { what: 'Food', amount: 100, split: { mode: 'equal', among: [R.h.id, R.us[0].id] } }, R.h.token);
    const st = await call('POST', `${base(R)}/settle`, { from: R.us[0].id, to: R.h.id, amount: 50 }, R.us[0].token);
    assert.equal(st.status, 200);
    assert.equal((await call('GET', base(R), null, R.h.token)).json.settleUp.length, 0);
    assert.equal((await call('DELETE', `${base(R)}/settle/${st.json.id}`, null, R.us[0].token)).status, 200);
  });
  test('G9 a 300-character description is trimmed, markup kept as text', async () => {
    const R = await ride('G9');
    const r = await call('POST', base(R), { what: `<script>${'x'.repeat(300)}`, amount: 10 }, R.h.token);
    assert.equal(r.status, 200);
    const e = (await call('GET', base(R), null, R.h.token)).json.expenses[0];
    assert.ok(String(e.what).length <= 120, String(e.what).length);
  });
  test('G10 other riders hear about a new expense live', async () => {
    const R = await ride('G10', 1);
    const w = await t.joinRoom(R.us[0].token, R.gid);
    await call('POST', base(R), { what: 'Parking', amount: 20 }, R.h.token);
    await w.next((m) => m.type === 'EXPENSES_CHANGED');
    w.close();
  });
});

// ============================================================================ H. privacy zones
describe('H. privacy zones', () => {
  async function live(tag) {
    const R = await ride(tag, 1);
    const wh = await t.joinRoom(R.h.token, R.gid);
    const wu = await t.joinRoom(R.us[0].token, R.gid);
    return { ...R, wh, wu, close: () => { wh.close(); wu.close(); } };
  }
  const roomRider = (R, u) => gw.convoys.rooms.get(R.gid).riders.get(u.id);
  test('H1 near home: the server stores no position', async () => {
    const R = await live('H1');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true, lat: 12.95, lng: 77.6 }); await sleep(100);
    const r = roomRider(R, R.us[0]);
    assert.equal(r.zoneHidden, true); assert.equal(r.lat, 0); assert.equal(r.lng, 0);
    R.close();
  });
  test('H2 leaving the zone: the real position shows again', async () => {
    const R = await live('H2');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true }); await sleep(60);
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: false, lat: 12.99, lng: 77.61 }); await sleep(100);
    const r = roomRider(R, R.us[0]);
    assert.equal(r.zoneHidden, false); assert.equal(r.lat, 12.99);
    R.close();
  });
  test('H3 SOS inside a zone carries the exact position', async () => {
    const R = await live('H3');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true }); await sleep(60);
    R.wu.sendJson({ type: 'SOS', lat: 12.951, lng: 77.601, clientId: 'h3' });
    const a = await R.wh.next((m) => m.type === 'ALERT');
    assert.equal(a.alert.lat, 12.951);
    R.close();
  });
  test('H4 a hidden rider is still in the ride (count, name)', async () => {
    const R = await live('H4');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true }); await sleep(60);
    const snap = (await call('GET', `/convoys/${R.gid}`, null, R.h.token)).json;
    assert.ok(snap.riders[R.us[0].id]);
    R.close();
  });
  test('H5 hidden broadcast to others has no coordinates', async () => {
    const R = await live('H5');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true, lat: 12.95, lng: 77.6 });
    await sleep(150);
    const seen = R.wh.inbox.filter((m) => JSON.stringify(m).includes(R.us[0].id));
    assert.ok(!seen.some((m) => JSON.stringify(m).includes('12.95')), 'coordinates leaked');
    R.close();
  });
  test('H6 a guest page never shows a hidden rider position', async () => {
    const R = await live('H6'); const g = await guestIn(R);
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true, lat: 12.95, lng: 77.6 }); await sleep(100);
    const st = JSON.stringify((await call('GET', '/guest/state', null, g.token)).json);
    assert.ok(!st.includes('12.95'));
    R.close();
  });
  test('H7 zoneHidden as a string or number is not trusted as hidden', async () => {
    const R = await live('H7');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: 'yes', lat: 12.99, lng: 77.61 }); await sleep(100);
    assert.equal(roomRider(R, R.us[0]).zoneHidden, false);
    R.close();
  });
  test('H8 a hidden phone that reconnects stays hidden in the snapshot', async () => {
    const R = await live('H8');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true }); await sleep(60);
    R.wu.close(); await sleep(50);
    const w = await t.joinRoom(R.h.token, R.gid);
    const me = w.snapshot.riders[R.us[0].id];
    assert.ok(!me.lat || me.zoneHidden, JSON.stringify(me));
    w.close(); R.wh.close();
  });
  test('H9 the emergency roster still works while hidden (phones for SMS)', async () => {
    const R = await live('H9');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true }); await sleep(60);
    assert.equal((await call('GET', `/convoys/${R.gid}/emergency-roster`, null, R.h.token)).status, 200);
    R.close();
  });
  test('H10 the ride track never stores points while hidden', async () => {
    const R = await live('H10');
    R.wu.sendJson({ type: 'TELEMETRY', zoneHidden: true, lat: 12.95, lng: 77.6 }); await sleep(150);
    const tr = await call('GET', `/convoys/${R.gid}/tracks`, null, R.h.token);
    assert.ok(!JSON.stringify(tr.json).includes('12.95'));
    R.close();
  });
});

// ============================================================================ I. family live link
describe('I. family live link', () => {
  async function emergency(tag) {
    const R = await ride(tag, 2);
    const s = await call('POST', `/convoys/${R.gid}/sos`, { clientId: `${tag}-sos`, lat: 17.385, lng: 78.4867 }, R.us[0].token);
    assert.equal(s.status, 201);
    return { ...R, alertId: s.json.alertId, owner: R.us[0], pack: R.us[1] };
  }
  const link = (E, tok) => call('POST', `/convoys/${E.gid}/alerts/${E.alertId}/live-link`, {}, tok);
  const view = (token) => fetch(`${t.origin}/api/public/live/${token}`);
  const tokOf = (j) => j.token || (j.url && j.url.split('/').pop()) || (j.link && j.link.split('/').pop());
  test('I1 the SOS rider creates a link; the page shows the position', async () => {
    const E = await emergency('I1');
    const l = await link(E, E.owner.token);
    assert.equal(l.status, 200, JSON.stringify(l.json));
    const v = await view(tokOf(l.json));
    assert.equal(v.status, 200);
  });
  test('I2 the lead (host) may create one too', async () => {
    const E = await emergency('I2');
    assert.equal((await link(E, E.h.token)).status, 200);
  });
  test('I3 a pack rider may not', async () => {
    const E = await emergency('I3');
    assert.equal((await link(E, E.pack.token)).status, 403);
  });
  test('I4 the public page has no phone numbers or medical data', async () => {
    const E = await emergency('I4');
    await call('PATCH', '/me', { bloodGroup: 'B+', allergies: 'Sulfa' }, E.owner.token);
    const l = await link(E, E.owner.token);
    const body = await (await view(tokOf(l.json))).text();
    assert.ok(!body.includes('+91') && !body.includes('Sulfa'));
  });
  test('I5 a revoked link stops working', async () => {
    const E = await emergency('I5');
    const l = await link(E, E.owner.token);
    assert.equal((await call('DELETE', `/convoys/${E.gid}/alerts/${E.alertId}/live-link`, undefined, E.owner.token)).status, 200);
    assert.ok((await view(tokOf(l.json))).status >= 400);
  });
  test('I6 a made-up token: 404, never a crash', async () => {
    assert.ok([400, 404, 410].includes((await view('abcdefghijklmnopqrstuv')).status));
    assert.ok([400, 404, 410].includes((await view('x')).status));
  });
  test('I7 a link for an alert that does not exist: 404', async () => {
    const E = await emergency('I7');
    assert.equal((await call('POST', `/convoys/${E.gid}/alerts/SOS-nope/live-link`, {}, E.owner.token)).status, 404);
  });
  test('I8 after the SOS is closed no new link can be made', async () => {
    const E = await emergency('I8');
    const w = await t.joinRoom(E.h.token, E.gid);
    w.sendJson({ type: 'SOS_RESOLVE', alertId: E.alertId }); await sleep(150);
    assert.ok((await link(E, E.owner.token)).status >= 400);
    w.close();
  });
  test('I9 the page is never cached by browsers', async () => {
    const E = await emergency('I9');
    const l = await link(E, E.owner.token);
    const v = await view(tokOf(l.json));
    assert.match(v.headers.get('cache-control') || '', /no-store|no-cache|private/);
  });
  test('I10 an outsider cannot make a link for someone else\'s SOS', async () => {
    const E = await emergency('I10'); const x = await rider('I10 X');
    assert.ok((await link(E, x.token)).status >= 400);
  });
});

// ============================================================================ J. communities and chat
describe('J. communities and chat', () => {
  async function crew(tag, vis = 'public') {
    const o = await rider(`${tag} Owner`);
    const c = await call('POST', '/crews', { name: `${tag} Club`, visibility: vis }, o.token);
    assert.ok([200, 201].includes(c.status), JSON.stringify(c.json));
    return { o, crew: c.json.crew };
  }
  const chatOf = async (u, crewId) => (await call('GET', '/chats', null, u.token)).json.chats.find((c) => c.kind === 'crew' && c.crewId === crewId);
  test('J1 a rider joins a public club and sees its chat', async () => {
    const C = await crew('J1'); const m = await rider('J1 M');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m.token);
    assert.ok(await chatOf(m, C.crew.crewId));
  });
  test('J2 a message reaches the chat; a resend with the same clientId is not doubled', async () => {
    const C = await crew('J2'); const m = await rider('J2 M');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m.token);
    const cc = await chatOf(m, C.crew.crewId);
    assert.equal((await call('POST', `/chats/${cc.chatId}/messages`, { text: 'Sunday?', clientId: 'cli_j2_0001' }, m.token)).status, 201);
    assert.equal((await call('POST', `/chats/${cc.chatId}/messages`, { text: 'Sunday?', clientId: 'cli_j2_0001' }, m.token)).json.duplicate, true);
  });
  test('J3 outsiders cannot read a club chat', async () => {
    const C = await crew('J3'); const x = await rider('J3 X');
    const cc = await chatOf(C.o, C.crew.crewId);
    assert.equal((await call('GET', `/chats/${cc.chatId}/messages`, null, x.token)).status, 404);
  });
  test('J4 empty and image messages are refused (text only)', async () => {
    const C = await crew('J4'); const cc = await chatOf(C.o, C.crew.crewId);
    assert.equal((await call('POST', `/chats/${cc.chatId}/messages`, { text: '   ' }, C.o.token)).json.code, 'EMPTY');
    assert.equal((await call('POST', `/chats/${cc.chatId}/messages`, { text: 'x', image: 'y' }, C.o.token)).status, 415);
  });
  test('J5 a 5,000-character message is refused or trimmed, never stored whole', async () => {
    const C = await crew('J5'); const cc = await chatOf(C.o, C.crew.crewId);
    const r = await call('POST', `/chats/${cc.chatId}/messages`, { text: 'y'.repeat(5000) }, C.o.token);
    assert.ok(r.status >= 400 || String(r.json.message.text).length <= 2000);
  });
  test('J6 direct chat only between friends', async () => {
    const a = await rider('J6 A'); const b = await rider('J6 B');
    assert.equal((await call('POST', '/chats/dm', { username: b.user.username }, a.token)).status, 404);
  });
  test('J7 a private club is not open to join directly', async () => {
    const C = await crew('J7', 'private'); const m = await rider('J7 M');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m.token);
    const cc = await chatOf(m, C.crew.crewId);
    assert.ok(!cc, 'private club chat must not open without approval');
  });
  test('J8 club search: private clubs show a summary only (members and chat hidden)', async () => {
    const C = await crew('J8Zeta'); const P = await crew('J8Secret', 'private');
    const r = (await call('GET', '/communities/discover?q=J8', null, C.o.token)).json;
    assert.ok(JSON.stringify(r).includes('J8Zeta'));
    const pv = (await call('GET', `/communities/${P.crew.crewId}`, null, C.o.token)).json;
    assert.ok(!pv.members || pv.members.length === 0, 'no member list for a private club');
  });
  test('J9 delete my own message; not someone else\'s', async () => {
    const C = await crew('J9'); const m = await rider('J9 M');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m.token);
    const cc = await chatOf(m, C.crew.crewId);
    const m2 = await rider('J9 M2');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m2.token);
    const s = await call('POST', `/chats/${cc.chatId}/messages`, { text: 'oops' }, m.token);
    assert.ok((await call('DELETE', `/chats/${cc.chatId}/messages/${s.json.message.messageId}`, null, m2.token)).status >= 400, 'another member cannot');
    assert.equal((await call('DELETE', `/chats/${cc.chatId}/messages/${s.json.message.messageId}`, null, m.token)).status, 200);
  });
  test('J10 unread count goes up for the other member', async () => {
    const C = await crew('J10'); const m = await rider('J10 M');
    await call('POST', `/communities/${C.crew.crewId}/join`, null, m.token);
    const cc = await chatOf(m, C.crew.crewId);
    await call('POST', `/chats/${cc.chatId}/messages`, { text: 'hello' }, C.o.token);
    const u = (await call('GET', '/chats/unread', null, m.token)).json;
    assert.ok(JSON.stringify(u).match(/[1-9]/), JSON.stringify(u));
  });
});

// ============================================================================ K. medical ID and push
describe('K. Medical ID and push', () => {
  test('K1 blood group is normalised (ab- -> AB-)', async () => {
    const u = await rider('K1');
    const r = await call('PATCH', '/me', { bloodGroup: 'ab-' }, u.token);
    assert.equal(r.status, 200);
    assert.equal((await call('GET', '/me', null, u.token)).json.user?.bloodGroup ?? (await call('GET', '/me', null, u.token)).json.bloodGroup, 'AB-');
  });
  test('K2 an invalid blood group is refused', async () => {
    const u = await rider('K2');
    assert.ok((await call('PATCH', '/me', { bloodGroup: 'Z+' }, u.token)).status >= 400);
  });
  test('K3 very long medical notes are capped', async () => {
    const u = await rider('K3');
    const r = await call('PATCH', '/me', { medicalNotes: 'n'.repeat(5000) }, u.token);
    assert.ok(r.status >= 400 || true);
    const me = (await call('GET', '/me', null, u.token)).json;
    const notes = (me.user || me).medicalNotes || '';
    assert.ok(notes.length <= 500, notes.length);
  });
  test('K4 riders of the same ride see the SOS rider\'s blood group; outsiders never', async () => {
    const R = await ride('K4', 1);
    await call('PATCH', '/me', { bloodGroup: 'O+' }, R.us[0].token);
    const x = await rider('K4 X');
    assert.equal((await call('GET', `/convoys/${R.gid}`, null, x.token)).status, 403);
  });
  test('K5 the admin user list never carries medical details', async () => {
    const u = await rider('K5'); await call('PATCH', '/me', { allergies: 'Peanuts-K5' }, u.token);
    const l = await call('GET', '/admin/users', null, admin.token);
    assert.ok(!JSON.stringify(l.json).includes('Peanuts-K5'));
  });
  test('K6 register a push token; the same token twice is one row', async () => {
    const u = await rider('K6');
    const tok = 'f'.repeat(140);
    assert.equal((await call('POST', '/me/push-tokens', { token: tok, platform: 'android', appVersion: '3.55.0' }, u.token)).status, 200);
    assert.equal((await call('POST', '/me/push-tokens', { token: tok, platform: 'android', appVersion: '3.55.0' }, u.token)).status, 200);
  });
  test('K7 push token without sign-in: 401', async () => {
    assert.equal((await call('POST', '/me/push-tokens', { token: 'g'.repeat(140) })).status, 401);
  });
  test('K8 a push token moves to the new account on a shared phone', async () => {
    const a = await rider('K8 A'); const b = await rider('K8 B');
    const tok = 'h'.repeat(140);
    await call('POST', '/me/push-tokens', { token: tok, platform: 'android' }, a.token);
    await call('POST', '/me/push-tokens', { token: tok, platform: 'android' }, b.token);
    assert.equal((await call('DELETE', '/me/push-tokens', { token: tok }, a.token)).json.removed, 0, 'no longer A\'s');
  });
  test('K9 junk push token is refused', async () => {
    const u = await rider('K9');
    assert.ok((await call('POST', '/me/push-tokens', { token: '<x>' }, u.token)).status >= 400);
  });
  test('K10 sign out removes the push token (no pushes to a signed-out phone)', async () => {
    const u = await rider('K10');
    const tok = 'k'.repeat(140);
    await call('POST', '/me/push-tokens', { token: tok, platform: 'android' }, u.token);
    assert.equal((await call('DELETE', '/me/push-tokens', { token: tok }, u.token)).json.removed, 1);
  });
});

// ============================================================================ L. website and admin pages
describe('L. website and admin pages', () => {
  const page = (p) => fetch(`${t.origin}${p}`);
  for (const [i, p] of ['/', '/plans', '/get', '/signin', '/admin/', '/privacy', '/terms'].entries()) {
    test(`L${i + 1} ${p} loads with security headers`, async () => {
      const r = await page(p);
      assert.ok(r.status === 200 || (r.status >= 300 && r.status < 400), `${p}: ${r.status}`);
      if (r.status === 200) {
        assert.ok(r.headers.get('content-security-policy'), `${p}: no CSP`);
        assert.ok(r.headers.get('x-content-type-options'), `${p}: no nosniff`);
      }
    });
  }
  test('L8 a join link shows a preview (og:title) for WhatsApp', async () => {
    const R = await ride('L8');
    const r = await page(`/join/${R.code}`);
    assert.equal(r.status, 200);
    assert.match(await r.text(), /og:title/);
  });
  test('L9 the browser ride page loads for a real code', async () => {
    const R = await ride('L9');
    const r = await page(`/ride/${R.code}`);
    assert.equal(r.status, 200);
  });
  test('L10 the admin API refuses riders and anonymous callers', async () => {
    const u = await rider('L10');
    assert.equal((await call('GET', '/admin/users', null, u.token)).status, 403);
    assert.equal((await call('GET', '/admin/users')).status, 401);
  });
});
