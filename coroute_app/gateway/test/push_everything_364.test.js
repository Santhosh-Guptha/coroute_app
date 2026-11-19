'use strict';
// v3.64 "push notifications for everything": catalogue, per-category preferences, quiet hours (silent), blocks,
// de-dup, digests, the new event pushes (ride room, security, moderation, community rides, app update,
// e-mail reminders) and GET/PUT /api/me/notification-prefs. FCM is a fake transport.
process.env.NODE_ENV = 'test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('events');
const { boot } = require('./_helpers');
const { MemorySoda } = require('../src/oracle/memory_soda');
const P = require('../src/push');
const { NotificationPrefs, inQuiet } = require('../src/notification_prefs');
const { PushEvents, bus, buildOf } = require('../src/push_events');
const { CATALOGUE, CATEGORY_IDS } = require('../src/push_catalogue');

const tok = (n) => `fcmtoken_${String(n).padStart(4, '0')}_${'x'.repeat(40)}`;

/** A PushService on MemorySoda with a capturing transport; clock is settable. */
async function rig({ at = Date.parse('2026-11-19T06:30:00Z') /* 12:00 IST */, blocked = [] } = {}) {
  const soda = new MemorySoda();
  const sent = [];
  let now = at;
  const clock = () => now;
  const push = new P.PushService({ soda, transport: async (m) => { sent.push(m.message); return { status: 200, body: {} }; }, clock, perUserLimit: 1000 });
  const blockSet = new Set(blocked.map(([a, b]) => `${a}|${b}`));
  push.prefs = new NotificationPrefs({ soda, clock, blockedEither: async (s, a, b) => blockSet.has(`${a}|${b}`) || blockSet.has(`${b}|${a}`) });
  for (const [i, u] of ['u_host', 'u_a', 'u_b', 'u_c'].entries()) await push.registerToken(u, { token: tok(i + 1), appVersion: i === 1 ? '3.56.0+10036' : '3.57.0+10037' });
  return { soda, push, sent, setNow: (v) => { now = v; }, of: (type) => sent.filter((m) => m.data.type === type) };
}

let t;
before(async () => { t = await boot({ pushTransport: async () => ({ status: 200, body: {} }) }); });
after(async () => { if (t) await t.gw.shutdown(); });

test('catalogue: every type has a known category; safety is the only locked category', () => {
  for (const [type, info] of Object.entries(CATALOGUE)) {
    assert.ok(CATEGORY_IDS.includes(info.cat), type);
    assert.match(type, /^[A-Z][A-Z_]{2,31}$/, 'push.js TYPE_RE');
  }
  assert.equal(CATALOGUE.GROUP_SOS.cat, 'safety');
  const m = P.buildMessage(tok(1), { type: 'RIDE_REGROUP', title: 'x', body: 'y' });
  assert.equal(m.message.data.cat, 'rides');
  assert.equal(m.message.android.priority, 'HIGH');
});

test('prefs: category off mutes, lockOn and safety still go, blocked sender mutes', async () => {
  const r = await rig({ blocked: [['u_a', 'u_b']] });
  await r.push.prefs.set('u_a', { categories: { social: false, rides: false } });
  await r.push.notifyUsers(['u_a'], { type: 'FRIEND_REQUEST', title: 'Friend request', body: 'x' });
  assert.equal(r.of('FRIEND_REQUEST').length, 0, 'social off');
  await r.push.notifyUsers(['u_a'], { type: 'TRIP_STARTED', title: 'Ride started', body: 'x', data: { tripId: 'TRP-AAAAAAAA' } });
  assert.equal(r.of('TRIP_STARTED').length, 1, 'ride started is lockOn');
  await r.push.notifyUsers(['u_a'], { type: 'GROUP_SOS', title: 'SOS', body: 'x', urgent: true });
  assert.equal(r.of('GROUP_SOS').length, 1, 'safety never muted');
  await r.push.notifyUsers(['u_a'], { type: 'SECURITY_NEW_DEVICE', title: 'x', body: 'y' });
  assert.equal(r.of('SECURITY_NEW_DEVICE').length, 1, 'security is lockOn');
  await r.push.notifyUsers(['u_a', 'u_c'], { type: 'CHAT_MESSAGE', title: 'x', body: 'y', fromUserId: 'u_b' });
  assert.deepEqual(r.of('CHAT_MESSAGE').map((m) => m.token), [tok(4)], 'u_a blocked u_b: no push to u_a');
  await assert.rejects(() => r.push.prefs.set('u_a', { categories: { safety: false } }), (e) => e.code === 'SAFETY_ALWAYS_ON');
});

test('quiet hours: silent outside exempt kinds, own-quiet kinds untouched, windows over midnight', async () => {
  const r = await rig({ at: Date.parse('2026-11-19T17:30:00Z') /* 23:00 IST */ });
  await r.push.notifyUsers(['u_c'], { type: 'FRIEND_ACCEPTED', title: 'x', body: 'y' });
  await r.push.notifyUsers(['u_c'], { type: 'RIDE_REGROUP', title: 'x', body: 'y', data: { groupId: 'g1' } });
  await r.push.notifyUsers(['u_c'], { type: 'TRIP_INVITE', title: 'x', body: 'y', data: { tripId: 'TRP-AAAAAAAA' } });
  assert.equal(r.of('FRIEND_ACCEPTED')[0].data.silent, '1');
  assert.equal(r.of('FRIEND_ACCEPTED')[0].android.priority, 'NORMAL');
  assert.equal(r.of('RIDE_REGROUP')[0].data.silent, undefined, 'quiet-exempt');
  assert.equal(r.of('TRIP_INVITE')[0].data.silent, undefined, 'trip plans keep their own quiet queue');
  await r.push.prefs.set('u_c', { quiet: { on: false } });
  await r.push.notifyUsers(['u_c'], { type: 'POLL_CREATED', title: 'x', body: 'y' });
  assert.equal(r.of('POLL_CREATED')[0].data.silent, undefined, 'quiet hours off');
  const q = { on: true, start: '22:00', end: '05:00' };
  assert.equal(inQuiet(q, Date.parse('2026-11-19T22:00:00Z'), 'Asia/Kolkata'), true, '22:00Z = 03:30 IST: quiet');
  assert.equal(inQuiet(q, Date.parse('2026-11-19T00:00:00Z'), 'Asia/Kolkata'), false, '05:30 IST: not quiet');
  assert.equal(inQuiet({ on: true, start: '13:00', end: '15:00' }, Date.parse('2026-11-19T08:00:00Z'), 'Asia/Kolkata'), true, 'daytime window');
});

test('de-dup by eventId and digest of noisy kinds', async () => {
  const r = await rig();
  const msg = { type: 'FRIEND_REQUEST', title: 'x', body: 'y', data: { requestId: 'fr_1', eventId: 'FRIEND_REQUEST:fr_1' } };
  await r.push.notifyUsers(['u_c'], msg);
  await r.push.notifyUsers(['u_c'], msg);
  assert.equal(r.of('FRIEND_REQUEST').length, 1);
  const d = { type: 'CREW_RIDE_ANSWER', title: 'Sunday ride', body: 'Kiran is interested', data: { rideId: 'cr_1' } };
  await r.push.notifyDigest('u_host', d, { key: 'cr_1', windowMs: 60, summary: (n) => ({ body: `Kiran and ${n} more are interested` }) });
  r.push.notifyDigest('u_host', { ...d, body: 'Priya is interested' }, { key: 'cr_1', windowMs: 60, summary: (n) => ({ body: `Priya and ${n} more are interested` }) });
  r.push.notifyDigest('u_host', { ...d, body: 'Arjun is interested' }, { key: 'cr_1', windowMs: 60, summary: (n) => ({ body: `Arjun and ${n} more are interested` }) });
  assert.equal(r.of('CREW_RIDE_ANSWER').length, 1, 'first at once, others held');
  await new Promise((res) => setTimeout(res, 150));
  const all = r.of('CREW_RIDE_ANSWER');
  assert.equal(all.length, 2, 'one summary');
  assert.equal(all[1].data.body, 'Arjun and 2 more are interested');
  assert.equal(all[1].data.digest, '2');
  r.push.stopDigests();
});

test('ride room events: join request, regroup, role, pause/resume, route digest, weather, ride ended (riders without a socket)', async () => {
  const r = await rig();
  const convoys = new EventEmitter();
  const room = { meta: { name: 'Sunday breakfast', createdByUserId: 'u_host', tripHeadUserId: 'u_a' }, riders: new Map([['u_host', {}], ['u_a', {}], ['u_b', {}]]) };
  convoys.rooms = new Map([['g1', room]]);
  const pe = new PushEvents({ convoys, pushOf: () => r.push, logger: { warn() {} } }).attach();
  const flush = () => new Promise((res) => setTimeout(res, 20));
  convoys.emit('event', 'g1', { type: 'JOIN_REQUEST', userId: 'u_c', name: 'Ravi Teja' });
  convoys.emit('event', 'g1', { type: 'REGROUP_ACTIVE', regroup: { name: 'Shell pump', byUserId: 'u_host', regroupId: 'rg1' } });
  convoys.emit('event', 'g1', { type: 'ROLE_CHANGE', byUserId: 'u_host', changes: [{ userId: 'u_b', to: 'SWEEPER' }], ts: 1 });
  convoys.emit('event', 'g1', { type: 'TRIP_STATUS', tripStatus: 'PAUSED', pausedAt: 5 });
  convoys.emit('event', 'g1', { type: 'TRIP_STATUS', tripStatus: 'STARTED', ts: 6 });
  convoys.emit('event', 'g1', { type: 'WEATHER_UPDATE', material: true, banner: 'Rain ahead near Shamirpet in 30 min', reasons: ['rain'], ts: 7 });
  convoys.emit('event', 'g1', { type: 'WEATHER_UPDATE', material: false, banner: null, reasons: [], ts: 8 });
  convoys.emit('activity', 'g1', { type: 'STOP_ADDED', user: { userId: 'u_host' }, stop: { name: 'Tea stall' } });
  await flush();
  assert.deepEqual(r.of('RIDE_JOIN_REQUEST').map((m) => m.token).sort(), [tok(1), tok(2)], 'owner and ride head');
  assert.match(r.of('RIDE_JOIN_REQUEST')[0].data.body, /^Ravi asked/);
  assert.deepEqual(r.of('RIDE_REGROUP').map((m) => m.token).sort(), [tok(2), tok(3)], 'not the rider who called it');
  assert.equal(r.of('RIDE_ROLE_CHANGED')[0].data.body, 'Your role is now sweeper');
  assert.equal(r.of('RIDE_PAUSED').length, 3);
  assert.equal(r.of('RIDE_RESUMED').length, 3);
  assert.equal(r.of('RIDE_WEATHER').length, 3, 'material change only');
  assert.equal(r.of('RIDE_ROUTE_CHANGED').length, 2);
  for (const m of r.sent) assert.ok(!/@|\+91/.test(`${m.data.title} ${m.data.body}`));
  convoys.emit('roomEnded', 'g1', room);
  await flush();
  assert.equal(r.of('RIDE_ENDED').length, 3);
  assert.match(r.of('RIDE_ENDED')[0].data.title, /Sunday breakfast ended/);
  pe.detach(); r.push.stopDigests();
});

test('security events chain after the e-mail notice; moderation, community ride and app update via the bus', async () => {
  const r = await rig();
  const mails = [];
  const auth = { onSecurityEvent: (type) => mails.push(type) };
  const repo = { soda: r.soda };
  const pe = new PushEvents({ auth, repo, pushOf: () => r.push, logger: { warn() {} } }).attach();
  auth.onSecurityEvent('NEW_DEVICE', { userId: 'u_a' }, { device: 'Pixel 8', at: 1 });
  auth.onSecurityEvent('PASSWORD_CHANGED', { userId: 'u_a' }, {});
  bus.emit('reviewModerated', { userId: 'u_b', reviewId: 'pr_1', placeName: 'Raju dhaba', action: 'hide', pointsChanged: true });
  bus.emit('crewRideCancelled', { userIds: ['u_a', 'u_b', 'u_host'], byUserId: 'u_host', crewId: 'c1', crewName: 'Deccan riders', rideId: 'cr_9', title: 'Sunday loop' });
  const n = await pe.onAppUpdate({ latestBuild: 10037 });
  const again = await pe.onAppUpdate({ latestBuild: 10037 });
  await new Promise((res) => setTimeout(res, 20));
  assert.deepEqual(mails, ['NEW_DEVICE', 'PASSWORD_CHANGED'], 'e-mail notice still runs first');
  assert.equal(r.of('SECURITY_NEW_DEVICE')[0].data.target, 'security');
  assert.match(r.of('SECURITY_NEW_DEVICE')[0].data.body, /Pixel 8/);
  assert.equal(r.of('SECURITY_PASSWORD_CHANGED').length, 1);
  assert.match(r.of('REVIEW_MODERATED')[0].data.body, /Raju dhaba is hidden.*points were taken back/);
  assert.equal(r.of('CREW_RIDE_CANCELLED').length, 2, 'not the organiser who cancelled');
  assert.equal(n, 1, 'only the phone on build 10036');
  assert.equal(again, 0, 'once per build');
  assert.equal(buildOf('3.57.0+10037'), 10037);
  assert.equal(buildOf('3.57.0'), 0);
  pe.detach();
});

test('e-mail confirmation reminders: 5 days and 1 day before, once each', async () => {
  const day = 24 * 3600 * 1000;
  const r = await rig();
  const now = Date.parse('2026-11-19T06:30:00Z');
  await r.soda.insert('users', { userId: 'u_a', email: 'a@x.test', emailVerifyDeadline: now + 5 * day - 30 * 60000 });
  await r.soda.insert('users', { userId: 'u_b', email: 'b@x.test', emailVerifyDeadline: now + 10 * day });
  await r.soda.insert('users', { userId: 'u_c', email: 'c@x.test', emailVerifyDeadline: now + day - 60000, emailVerified: true });
  const pe = new PushEvents({ repo: { soda: r.soda }, pushOf: () => r.push, clock: () => now, logger: { warn() {} } });
  assert.equal((await pe.tick()).reminders, 1);
  assert.equal((await pe.tick()).reminders, 0, 'once');
  pe.clock = () => now + 4 * day;
  assert.equal((await pe.tick()).reminders, 1, 'u_a with one day left; u_b is outside the window');
  await new Promise((res) => setTimeout(res, 20));
  assert.equal(r.of('EMAIL_CONFIRM_REMINDER').length, 2);
  assert.ok(r.of('EMAIL_CONFIRM_REMINDER').every((m) => !/@/.test(m.data.body)));
});

test('GET / PUT /api/me/notification-prefs', async () => {
  const u = await t.register('Prefs Rider', 'prefs.rider364@coroute.test');
  const g = await t.api('GET', '/me/notification-prefs', null, u.token);
  assert.equal(g.status, 200);
  assert.equal(g.json.categories.safety, true);
  assert.equal(g.json.quiet.start, '22:00');
  assert.ok(g.json.catalogue.find((c) => c.id === 'safety').locked);
  const p = await t.api('PUT', '/me/notification-prefs', { categories: { community: false }, quiet: { start: '23:00', end: '06:30' }, tz: 'Asia/Dubai' }, u.token);
  assert.equal(p.status, 200, JSON.stringify(p.json));
  assert.equal(p.json.categories.community, false);
  assert.equal(p.json.quiet.end, '06:30');
  assert.equal(p.json.tz, 'Asia/Dubai');
  for (const bad of [{ categories: { safety: false } }, { categories: { nope: true } }, { quiet: { start: '25:00' } }, { tz: 'Mars/Base' }, {}]) {
    const b = await t.api('PUT', '/me/notification-prefs', bad, u.token);
    assert.equal(b.status, 400, JSON.stringify(bad));
  }
  assert.equal((await t.api('GET', '/me/notification-prefs')).status, 401);
});
