'use strict';
/**
 * v3.62 profile city and bio, and "Who sees what" (owner, 4 Dec 2026; src/profile_share.js, social_routes.js,
 * auth.updateProfile):
 *  - city (a town name, letters only, 40 at most) and bio (160 at most, no phone / e-mail / link / selling) are
 *    saved through PATCH /me, returned by GET /me and GET /me/profile, and shown on the public profile (bio per
 *    "Show bio to everyone");
 *  - public (everyone): trips, km, city; friends (their switches, default on): ride stats, ride list, last ride,
 *    garage, clubs, rider score; a stranger never gets a friends item whatever the switches say;
 *  - lazy migration from the old settings; never phone, e-mail, medical, places, tracks or speed.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const F = require('../src/friends');
const U = require('../src/usernames');
const PS = require('../src/profile_share');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const reg = async (first) => {
  n++;
  const r = await t.register(`${first} Surname${n}`, `whosees${n}@coroute.test`, { phone: `+9198711${String(10000 + n).slice(-5)}` });
  const doc = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: doc.username, key: doc.key, email: `whosees${n}@coroute.test` };
};
const befriend = async (a, b) => { await F.sendRequest(t.gw.soda, a.userId, b.userId); await F.sendRequest(t.gw.soda, b.userId, a.userId); };
const profile = async (viewer, target) => (await t.api('GET', `/users/${encodeURIComponent(target.username)}/profile`, null, viewer.token)).json.profile;
let tripSeq = 0;
async function trip(u, { km = 120, kind = '', name = 'Hills loop', daysAgo = 3 } = {}) {
  tripSeq++;
  const end = Date.now() - daysAgo * 864e5;
  await t.gw.repo.saveTrip({
    tripId: `T-WS-${tripSeq}-${Date.now()}`, userId: u.userId, tripName: name, rideKind: kind, totalDistanceKm: km,
    startTimeEpochMs: end - 3 * 3600e3, endTimeEpochMs: end, movingMs: 3 * 3600e3, topSpeedKmh: 131, avgSpeedKmh: 48,
    startLocationName: 'Gachibowli Home', destinationName: 'Office Tower', breadcrumbTrail: [{ lat: 17.44, lng: 78.35 }],
  });
}

/** Deep scan: no key or value in `obj` that is private (contact, medical, places, tracks, speed, ids). */
function assertNothingPrivate(obj, u) {
  const BAD_KEY = /phone|email|emergency|blood|allerg|medical|guardian|^lat$|^lng$|points|polyline|breadcrumb|location|destination|speed|vehicleNo|userId|home|address/i;
  const walk = (v, path) => {
    if (Array.isArray(v)) return v.forEach((x, i) => walk(x, `${path}[${i}]`));
    if (v && typeof v === 'object') for (const [k, x] of Object.entries(v)) { assert.ok(!BAD_KEY.test(k), `private key ${path}.${k}`); walk(x, `${path}.${k}`); }
  };
  walk(obj, 'profile');
  const s = JSON.stringify(obj);
  for (const leak of [u.email, u.userId, 'Gachibowli', 'Office Tower', 'TS09AB', '+9198711', '17.44', '131']) assert.ok(!s.includes(leak), `leaks ${leak}`);
}

test('city and bio rules (pure)', () => {
  assert.deepEqual(PS.cleanCity('  Hyderabad  '), ['Hyderabad']);
  assert.deepEqual(PS.cleanCity('Navi   Mumbai'), ['Navi Mumbai']);
  assert.deepEqual(PS.cleanCity(''), ['']);
  assert.deepEqual(PS.cleanCity('हैदराबाद'), ['हैदराबाद']);
  assert.equal(PS.cleanCity('17.4401, 78.3489')[0], null, 'coordinates are refused');
  assert.equal(PS.cleanCity('Sector 21')[0], null, 'no digits');
  assert.equal(PS.cleanCity('x'.repeat(41))[0], null);
  assert.equal(PS.cleanCity(42)[0], null);
  assert.deepEqual(PS.cleanBio('Weekend rider.\nCoffee stops\u200B and hills.'), ['Weekend rider. Coffee stops and hills.']);
  assert.equal(PS.cleanBio('a'.repeat(160))[0].length, 160);
  assert.equal(PS.cleanBio('a'.repeat(161))[2], 'BIO_TOO_LONG');
  for (const bad of ['Call 98765 43210', 'ping +91-98765-43210', 'mail me rider@example.com']) assert.equal(PS.cleanBio(bad)[2], 'BIO_CONTACT', bad);
  for (const bad of ['see https://x.example', 'www.myrides.in', 'join wa.me/123', 'my blog ridelog.com/me']) assert.equal(PS.cleanBio(bad)[2], 'BIO_LINK', bad);
  for (const bad of ['Selling my old helmet', 'Rs 500 per ride', 'pay me on UPI', 'tour price on request']) assert.equal(PS.cleanBio(bad)[2], 'BIO_SELLING', bad);
  assert.deepEqual(PS.cleanBio('Rode 3 times to Leh in 2024'), ['Rode 3 times to Leh in 2024'], 'small numbers are fine');
});

test('share model: defaults, lazy migration from the old settings, validation, viewer gating', () => {
  assert.deepEqual(PS.shareOf({}).friends, PS.DEFAULT_FRIENDS);
  assert.equal(PS.shareOf({}).bioPublic, true);
  // Old "Ride stats: only me" -> ride stats off; badges / awards "me" -> patches off; publicStats has no friends meaning.
  const mig = PS.shareOf({ ridingPrivacy: { rideStats: 'me', badges: 'club', awards: 'me' }, publicStats: false }).friends;
  assert.equal(mig.rideStats, false);
  assert.equal(mig.patches, false);
  assert.equal(mig.rideList, true);
  // A stored choice wins over the old settings.
  assert.equal(PS.shareOf({ ridingPrivacy: { rideStats: 'me' }, friendsSee: { rideStats: true } }).friends.rideStats, true);
  assert.equal(PS.cleanFriendsSee({ speed: true }).code, 'BAD_SHARE');
  assert.equal(PS.cleanFriendsSee({ garage: 'yes' }).code, 'BAD_SHARE');
  assert.equal(PS.cleanFriendsSee([]).code, 'BAD_SHARE');
  const u = { friendsSee: { ...PS.DEFAULT_FRIENDS, garage: false }, bioPublic: false };
  const stranger = PS.visibleTo(u, {});
  assert.ok(PS.FRIEND_KEYS.every((k) => stranger[k] === false), 'a stranger gets no friends item');
  assert.equal(stranger.bio, false);
  const friend = PS.visibleTo(u, { friend: true });
  assert.equal(friend.garage, false);
  assert.equal(friend.rideList, true);
  assert.equal(friend.bio, true);
  assert.ok(Object.values(PS.visibleTo(u, { self: true })).every(Boolean));
  assert.equal(PS.visibleTo({}, {}).bio, true, 'bio is public by default');
});

test('PATCH /me saves city and bio (trimmed); bad values answer 422 with a field message; GET /me and /me/profile return them', async () => {
  const a = await reg('Asha');
  const ok = await t.api('PATCH', '/me', { city: '  Hyderabad ', bio: 'Sunday rides,   chai stops.' }, a.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.equal(ok.json.city, 'Hyderabad');
  assert.equal(ok.json.bio, 'Sunday rides, chai stops.');
  const me = (await t.api('GET', '/me', null, a.token)).json;
  assert.equal(me.city, 'Hyderabad');
  const mp = (await t.api('GET', '/me/profile', null, a.token)).json.profile;
  assert.equal(mp.city, 'Hyderabad');
  assert.equal(mp.bio, 'Sunday rides, chai stops.');
  assert.deepEqual(mp.friendsSee, PS.DEFAULT_FRIENDS);
  assert.equal(mp.bioPublic, true);
  for (const [body, field] of [
    [{ bio: 'whatsapp 9876543210' }, 'bio'], [{ bio: 'me@x.in' }, 'bio'], [{ bio: 'https://x.in' }, 'bio'],
    [{ bio: 'b'.repeat(161) }, 'bio'], [{ city: '12.97,77.59' }, 'city'], [{ city: 'c'.repeat(41) }, 'city'], [{ bio: { x: 1 } }, 'bio'],
  ]) {
    const r = await t.api('PATCH', '/me', body, a.token);
    assert.equal(r.status, 422, JSON.stringify(body));
    assert.ok(r.json.fields && r.json.fields[field], `${field} message for ${JSON.stringify(body)}`);
  }
  assert.equal((await t.api('GET', '/me', null, a.token)).json.bio, 'Sunday rides, chai stops.', 'a refused value changes nothing');
  // '' clears.
  const cleared = await t.api('PATCH', '/me', { city: '', bio: '' }, a.token);
  assert.equal(cleared.status, 200);
  assert.equal(cleared.json.city, '');
  assert.equal(cleared.json.bio, '');
});

test('public profile: stranger vs friend vs self, the rider\'s switches, bio switch, nothing private anywhere', async () => {
  const o = await reg('Owner'); const fr = await reg('Friend'); const st = await reg('Stranger');
  await befriend(o, fr);
  await t.api('PATCH', '/me', { city: 'Pune', bio: 'Long rides, early starts.', bikeModel: 'Himalayan 450', bikeCc: 452, bikeType: 'adventure' }, o.token);
  await trip(o, { km: 200, daysAgo: 2, name: 'Ghats loop' });
  await trip(o, { km: 100, daysAgo: 40, name: 'Lake run' });
  await trip(o, { km: 12, kind: 'commute', daysAgo: 1, name: 'Home to work' });
  const crew = (await t.api('POST', '/crews', { name: 'Pune Riders', visibility: 'public' }, o.token)).json.crew;
  await t.api('POST', '/crews', { name: 'Secret Pack', visibility: 'private' }, o.token);

  // Stranger: totals, city and bio; every friends item locked.
  const s = await profile(st, o);
  assert.equal(s.relation, 'NONE');
  assert.equal(s.stats.trips, 3);
  assert.equal(s.stats.totalKm, 312);
  assert.deepEqual(Object.keys(s.stats).sort(), ['totalKm', 'trips']);
  assert.equal(s.city, 'Pune');
  assert.equal(s.bio, 'Long rides, early starts.');
  assert.ok(PS.FRIEND_KEYS.every((k) => s.visible[k] === false));
  for (const k of ['rides', 'lastRide', 'garage', 'clubs']) assert.equal(s[k], undefined, `stranger: no ${k}`);
  assertNothingPrivate(s, o);

  // Friend: every item (switches default on); commutes, places, tracks and speed never.
  const f = await profile(fr, o);
  assert.equal(f.relation, 'FRIENDS');
  assert.ok(PS.FRIEND_KEYS.every((k) => f.visible[k] === true));
  assert.equal(f.stats.longestTripKm, 200);
  assert.equal(f.stats.avgTripKm, 104);
  assert.equal(f.stats.monthly.length, 6);
  assert.ok(f.stats.monthly.every((m) => /^\d{4}-\d{2}$/.test(m.month) && typeof m.km === 'number'));
  assert.ok('score' in f.stats);
  assert.deepEqual(f.rides.map((r) => r.name), ['Ghats loop', 'Lake run'], 'commutes are left out');
  assert.deepEqual(Object.keys(f.rides[0]).sort(), ['endedAt', 'km', 'name']);
  assert.deepEqual(Object.keys(f.lastRide).sort(), ['endedAt', 'km']);
  assert.equal(f.lastRide.km, 200);
  assert.deepEqual(f.garage, [{ model: 'Himalayan 450', cc: 452, type: 'adventure' }]);
  assert.deepEqual(f.clubs.map((c) => c.name), ['Pune Riders'], 'public clubs only');
  assert.equal(f.clubs[0].crewId, crew.crewId);
  assertNothingPrivate(f, o);

  // The rider turns some friends items off and the bio to friends only.
  const set = await t.api('PATCH', '/me/privacy', { friendsSee: { garage: false, rideList: false, riderScore: false }, bioPublic: false }, o.token);
  assert.equal(set.status, 200, JSON.stringify(set.json));
  assert.equal(set.json.bioPublic, false);
  assert.equal((await t.api('PATCH', '/me/privacy', { friendsSee: { speed: true } }, o.token)).status, 400);
  assert.equal((await t.api('PATCH', '/me/privacy', { bioPublic: 'no' }, o.token)).status, 400);
  const f2 = await profile(fr, o);
  assert.equal(f2.visible.garage, false);
  assert.equal(f2.garage, undefined);
  assert.equal(f2.rides, undefined);
  assert.equal(f2.stats.score, undefined);
  assert.equal(f2.stats.longestTripKm, 200, 'ride stats still on');
  assert.equal(f2.bio, 'Long rides, early starts.', 'friends see a friends-only bio');
  const rt = await t.api('GET', `/users/${o.username}/rides-together`, null, fr.token);
  assert.equal(rt.status, 403);
  assert.equal(rt.json.code, 'RIDES_HIDDEN');
  const s2 = await profile(st, o);
  assert.equal(s2.bio, undefined, 'bio to friends only');
  assert.equal(s2.city, 'Pune', 'city stays public');
  assert.equal(s2.stats.trips, 3, 'totals stay public');

  // Self sees everything whatever the switches.
  const me = await profile(o, o);
  assert.ok(Object.values(me.visible).every(Boolean));
  assert.equal(me.bio, 'Long rides, early starts.');
  assert.ok(Array.isArray(me.garage) && Array.isArray(me.rides));
  // GET /me/profile reports the stored switches.
  const mp = (await t.api('GET', '/me/profile', null, o.token)).json.profile;
  assert.equal(mp.friendsSee.garage, false);
  assert.equal(mp.friendsSee.clubs, true);
});

test('lazy migration: an old "Ride stats: only me" hides ride stats from friends until the rider saves', async () => {
  const o = await reg('Legacy'); const fr = await reg('LegacyFriend');
  await befriend(o, fr);
  await trip(o, { km: 80 });
  await t.gw.repo.updateUser(o.key, { ridingPrivacy: { level: 'club', roadPoints: 'club', badges: 'club', awards: 'club', rideStats: 'me' }, publicStats: false });
  const f = await profile(fr, o);
  assert.equal(f.visible.rideStats, false);
  assert.equal(f.stats.ridingHours, undefined);
  assert.equal(f.stats.trips, 1, 'totals are public under the new rule');
  assert.equal(f.visible.rideList, true);
  const stored = await t.gw.repo.findUserById(o.userId);
  assert.equal(stored.friendsSee, undefined, 'nothing is written until the rider saves');
  await t.api('PATCH', '/me/privacy', { friendsSee: { rideStats: true } }, o.token);
  assert.equal((await profile(fr, o)).visible.rideStats, true);
});
