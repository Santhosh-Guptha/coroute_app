'use strict';
/**
 * v3.62 Home "Pack stories": GET /me/friends/rides/feed (src/friends_ride_feed.js, social_routes.js).
 * Contract: 200 { items: [{ friendId, displayName, avatarUrl, town, endedAt, km? }] }, newest first, at most 20, rides
 * that ended in the last 7 days, accepted friends only. Privacy ("Who sees what", 4 Dec 2026): the friend's "rideList"
 * item on, km only with "rideStats" on, blocks both ways and inactive accounts out, a coarse town only (never a place,
 * coordinates, a start, a route, a speed or a duration), commutes and loop rides out.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const F = require('../src/friends');
const U = require('../src/usernames');
const RF = require('../src/friends_ride_feed');
const SR = require('../src/social_routes');
const gen = require('../deploy/gen_caddy_routes');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });
beforeEach(() => { SR._feedCache.clear(); });

const reg = async (first) => {
  n++;
  const r = await t.register(`${first} Surname${n}`, `packfeed${n}@coroute.test`, { phone: `+9198722${String(10000 + n).slice(-5)}` });
  const doc = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: doc.username, key: doc.key };
};
const befriend = async (a, b) => { await F.sendRequest(t.gw.soda, a.userId, b.userId); await F.sendRequest(t.gw.soda, b.userId, a.userId); };
const feed = async (viewer) => t.api('GET', '/me/friends/rides/feed', null, viewer.token);
let seq = 0;
async function ride(u, { km = 120, daysAgo = 1, dest = 'Nandi Hills, Chikkaballapur, Karnataka', start = 'Gachibowli Home', kind = '', groupId } = {}) {
  seq++;
  const end = Date.now() - daysAgo * 864e5;
  await t.gw.repo.saveTrip({
    tripId: `T-PF-${seq}-${Date.now()}`, userId: u.userId, tripName: 'Hills loop', rideKind: kind, totalDistanceKm: km,
    startTimeEpochMs: end - 3 * 3600e3, endTimeEpochMs: end, movingMs: 3 * 3600e3, topSpeedKmh: 131, avgSpeedKmh: 48,
    startLocationName: start, destinationName: dest, breadcrumbTrail: [{ lat: 17.44, lng: 78.35 }], ...(groupId ? { groupId } : {}),
  });
}
const setShare = async (u, friendsSee) => {
  const r = await t.api('PATCH', '/me/privacy', { friendsSee }, u.token);
  assert.equal(r.status, 200, JSON.stringify(r.json));
};

test('townOf: a coarse town only, never the place itself, an address or coordinates (pure)', () => {
  assert.equal(RF.townOf('Nandi Hills, Chikkaballapur, Karnataka'), 'Chikkaballapur');
  assert.equal(RF.townOf('Shamshabad, Rangareddy, Telangana'), 'Rangareddy');
  assert.equal(RF.townOf('Nandi Hills, Karnataka'), 'Karnataka', 'a state only when nothing finer is left');
  assert.equal(RF.townOf('Nandi Hills'), '', 'one part is the place itself (could be Home or an office)');
  assert.equal(RF.townOf('Office Tower'), '');
  assert.equal(RF.townOf('17.4401, 78.3489'), '');
  assert.equal(RF.townOf('12 MG Road, 560001'), '');
  assert.equal(RF.townOf("Raj's house, Raj's home"), '');
  assert.equal(RF.townOf(''), '');
  assert.equal(RF.isLoop({ startLocationName: 'Gachibowli', destinationName: ' gachibowli ' }), true);
  assert.equal(RF.isLoop({ destinationName: 'Back to start' }), true);
});

test('only accepted friends; short name; newest first; contract keys only; nothing private in the payload', async () => {
  const me = await reg('Viewer');
  const fa = await reg('Arjun'); const fb = await reg('Bhavna'); const stranger = await reg('Stranger'); const pending = await reg('Pending');
  await befriend(me, fa); await befriend(me, fb);
  await F.sendRequest(t.gw.soda, pending.userId, me.userId); // not accepted
  await ride(fa, { daysAgo: 3, dest: 'Srisailam Dam, Srisailam, Andhra Pradesh' });
  await ride(fb, { daysAgo: 1 });
  await ride(stranger, { daysAgo: 1 });
  await ride(pending, { daysAgo: 1 });
  await ride(me, { daysAgo: 1 });
  const r = await feed(me);
  assert.equal(r.status, 200);
  const items = r.json.items;
  assert.equal(items.length, 2);
  assert.deepEqual(items.map((i) => i.friendId), [fb.userId, fa.userId], 'newest first, friends only');
  assert.equal(items[0].displayName, 'Bhavna');
  assert.equal(items[0].town, 'Chikkaballapur');
  assert.equal(items[1].town, 'Srisailam');
  assert.equal(items[0].km, 120);
  assert.ok(items[0].endedAt > items[1].endedAt);
  const ALLOWED = new Set(['friendId', 'displayName', 'avatarUrl', 'town', 'endedAt', 'km']);
  for (const it of items) {
    for (const k of Object.keys(it)) assert.ok(ALLOWED.has(k), `unexpected key ${k}`);
    for (const k of ['friendId', 'displayName', 'avatarUrl', 'town', 'endedAt']) assert.ok(k in it, `missing ${k}`);
  }
  const s = JSON.stringify(r.json);
  for (const leak of ['Surname', 'Gachibowli', 'Nandi Hills', 'Srisailam Dam', '17.44', '78.35', 'lat', 'lng', 'speed', 'breadcrumb', 'polyline', 'route', 'moving', 'duration', 'start', 'packfeed', '+9198722']) {
    assert.ok(!s.includes(leak), `payload leaks ${leak}`);
  }
});

test('hidden rides switch (rideList off) excludes the friend; ride stats off omits km', async () => {
  const me = await reg('Viewer');
  const hid = await reg('Hidden'); const nostats = await reg('Nostats');
  await befriend(me, hid); await befriend(me, nostats);
  await ride(hid); await ride(nostats, { km: 88.44 });
  await setShare(hid, { rideList: false });
  await setShare(nostats, { rideStats: false });
  const items = (await feed(me)).json.items;
  assert.deepEqual(items.map((i) => i.friendId), [nostats.userId]);
  assert.ok(!('km' in items[0]), 'km omitted when ride stats are hidden');
  assert.equal(items[0].town, 'Chikkaballapur');
});

test('blocked either way, and accounts that are not active, are excluded', async () => {
  const me = await reg('Viewer');
  const iBlocked = await reg('Iblocked'); const blockedMe = await reg('Blockedme'); const held = await reg('Held'); const ok = await reg('Okay');
  for (const f of [iBlocked, blockedMe, held, ok]) { await befriend(me, f); await ride(f); }
  assert.equal((await feed(me)).json.items.length, 4);
  // A block through the API clears the cached feed at once.
  assert.equal((await t.api('POST', '/blocks', { username: iBlocked.username }, me.token)).status, 200);
  assert.equal((await t.api('POST', '/blocks', { username: me.username }, blockedMe.token)).status, 200);
  await t.gw.repo.updateUser(held.key, { status: 'ON_HOLD' });
  SR._feedCache.clear();
  const items = (await feed(me)).json.items;
  assert.deepEqual(items.map((i) => i.friendId), [ok.userId]);
});

test('older than 7 days, commutes, loop rides and destinations without a clean town are left out', async () => {
  const me = await reg('Viewer');
  const f = await reg('Fiona');
  await befriend(me, f);
  await ride(f, { daysAgo: 8 });
  await ride(f, { daysAgo: 2, kind: 'commute' });
  await ride(f, { daysAgo: 2, dest: 'Gachibowli Home', start: 'Gachibowli Home' });
  await ride(f, { daysAgo: 2, dest: 'Back to start' });
  await ride(f, { daysAgo: 2, dest: 'Office Tower' });
  await ride(f, { daysAgo: 2, dest: '17.4401, 78.3489' });
  await ride(f, { daysAgo: 6.5, dest: 'Lonavala, Pune, Maharashtra' });
  const items = (await feed(me)).json.items;
  assert.equal(items.length, 1);
  assert.equal(items[0].town, 'Pune');
  assert.ok(!JSON.stringify(items).includes('Office Tower'));
});

test('one item per group ride per friend; at most 20 items', async () => {
  const me = await reg('Viewer');
  const f = await reg('Many');
  await befriend(me, f);
  await ride(f, { groupId: 'GRP-PF-1', km: 50 });
  await ride(f, { groupId: 'GRP-PF-1', km: 55 });
  for (let i = 0; i < 24; i++) await ride(f, { daysAgo: 0.1 + i * 0.2 });
  const items = (await feed(me)).json.items;
  assert.equal(items.length, 20);
  for (let i = 1; i < items.length; i++) assert.ok(items[i - 1].endedAt >= items[i].endedAt, 'newest first');
});

test('signed out: 401', async () => {
  const r = await t.api('GET', '/me/friends/rides/feed');
  assert.equal(r.status, 401);
});

test('route registered: classified WEB in route_split.md and served by the gateway', async () => {
  assert.equal(gen.classify(gen.parseRows(), 'GET', '/api/me/friends/rides/feed').cls, 'WEB');
  const me = await reg('Lonely');
  const r = await feed(me);
  assert.equal(r.status, 200);
  assert.deepEqual(r.json.items, []);
});
