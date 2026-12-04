'use strict';
/**
 * v3.62 "who sees my riding" (road_cred.js, road_cred_routes.js), since 4 Dec 2026 under "Who sees what"
 * (src/profile_share.js): level, Road points, patch counts and ride totals are public; patches and awards on a card
 * are a friends item. A viewer who may not see an item gets { hidden: true }, never a blank and never the value. The
 * old per-item audiences (switch ridingPrivacy) are still validated and echoed for older v3.62 builds.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t; let seq = 0;
before(async () => {
  t = await boot();
  await t.gw.featureFlags.set('roadCred', true, { reason: 'test' });
  await t.gw.featureFlags.set('ridingPrivacy', true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

const rider = async (name) => { seq++; return t.register(name, `pv${seq}_${Date.now()}@coroute.test`); };
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
let g = 0;
async function rideFor(uid, km = 150) {
  g++;
  const gid = `GRP-PV${g}${Date.now()}`;
  const at = Date.now() - 6 * 3600e3;
  await t.gw.convoys.roadCred.onTripFinished({
    meta: { groupId: gid, members: { [uid]: { userId: uid } }, createdByUserId: uid, startedAtEpochMs: at, endedAtEpochMs: at + 3600e3 },
    perMember: [{ userId: uid, tripDoc: { tripId: `T-${gid}` }, stats: { userId: uid, distanceM: km * 1000, statsSource: 'server', firstFixAt: at, lastFixAt: at + 3600e3 } }],
    events: [],
  });
}
const isHidden = (v) => v && typeof v === 'object' && !Array.isArray(v) && v.hidden === true && Object.keys(v).length === 1;

test('pure rules: audiences, defaults and validation', () => {
  assert.deepEqual(RC.privacyOf({}), { level: 'club', roadPoints: 'club', badges: 'club', awards: 'club', rideStats: 'club' });
  const rel = { self: false, friend: true, club: false };
  assert.equal(RC.canSee('everyone', rel), true);
  assert.equal(RC.canSee('friends', rel), true);
  assert.equal(RC.canSee('club', rel), false);
  assert.equal(RC.canSee('me', rel), false);
  assert.equal(RC.canSee('me', { self: true }), true);
  assert.equal(RC.cleanPrivacy({ level: 'public' }).code, 'BAD_PRIVACY');
  assert.equal(RC.cleanPrivacy({ medical: 'me' }).code, 'BAD_PRIVACY');
  assert.deepEqual(RC.cleanPrivacy({ level: 'everyone' }).privacy.level, 'everyone');
});

// v3.62 "Who sees what" (owner, 4 Dec 2026; src/profile_share.js): level, Road points, the patch count and ride
// totals are public; patches and awards on a card are a friends item ("Patches" switch, default on).
test('rider card: level, points, patch count and totals for everyone; patches and awards for friends (their switch)', async () => {
  const owner = await rider('Card Owner');
  const friend = await rider('Card Friend');
  const clubMate = await rider('Card Clubmate');
  const stranger = await rider('Card Stranger');
  await befriend(owner, friend);
  const crew = (await t.api('POST', '/crews', { name: 'Card Club', visibility: 'public' }, owner.token)).json.crew;
  await t.api('POST', `/communities/${crew.crewId}/join`, null, clubMate.token);
  await rideFor(owner.user.userId);

  const card = async (viewer) => (await t.api('GET', `/riders/${owner.user.username}/card`, null, viewer.token)).json.card;
  const s = await card(stranger);
  assert.deepEqual(s.level, { n: 1, name: 'Rookie' }, 'level: everyone');
  assert.equal(s.roadPoints, 50, 'Road points: everyone');
  assert.ok(s.badgesCount >= 1, 'patch count: everyone');
  assert.equal(s.rideStats.km, 150, 'ride totals: everyone');
  assert.ok(isHidden(s.badges) && isHidden(s.awards), 'stranger: patches and awards are a friends item');
  const c = await card(clubMate);
  assert.ok(isHidden(c.badges), 'a club mate who is not a friend does not see the patches');
  const f = await card(friend);
  assert.ok(Array.isArray(f.badges) && f.badges.some((x) => x.id === 'km100_ride'), 'friend sees patches (default on)');
  assert.ok(f.badges.every((x) => x.name), 'others only see earned patches');
  assert.ok(Array.isArray(f.awards));

  // The rider turns "Patches" off for friends: hidden for the friend too, never for the rider.
  const off = await t.api('PATCH', '/me/privacy', { friendsSee: { patches: false } }, owner.token);
  assert.equal(off.status, 200, JSON.stringify(off.json));
  assert.equal(off.json.friendsSee.patches, false);
  assert.equal(off.json.friendsSee.rideStats, true, 'a partial body keeps the other switches');
  const f2 = await card(friend);
  assert.ok(isHidden(f2.badges) && isHidden(f2.awards));
  assert.equal(f2.badgesCount, s.badgesCount, 'the count stays public');
  const self = await card(owner);
  for (const k of ['level', 'roadPoints', 'badges', 'awards', 'rideStats']) assert.ok(!isHidden(self[k]), `self sees ${k}`);
  for (const v of [s, f, c, self]) {
    const text = JSON.stringify(v);
    assert.ok(!text.includes(owner.user.userId), 'no userId');
    assert.doesNotMatch(text, /medical|blood|phone|email|lat"|lng"/i);
  }
  assert.equal((await t.api('GET', '/riders/nobody_here_x/card', null, stranger.token)).status, 404);

  // An older v3.62 build still saves audiences: validated, echoed, and "me" turns the friends item off.
  const old = await t.api('PUT', '/me/road-cred/privacy', { badges: 'club', awards: 'friends', rideStats: 'me' }, owner.token);
  assert.equal(old.status, 200, JSON.stringify(old.json));
  assert.equal(old.json.friendsSee.patches, true);
  assert.equal(old.json.friendsSee.rideStats, false);
  assert.equal((await t.api('PUT', '/me/road-cred/privacy', { level: 'public' }, owner.token)).status, 400);
  const mine = (await t.api('GET', '/me/road-cred', null, owner.token)).json;
  assert.equal(mine.privacy.rideStats, 'me', 'the old shape is echoed to the owner');
  assert.equal(mine.friendsSee.rideStats, false);
  assert.ok(Array.isArray((await card(friend)).badges));
});

test('club leaderboard: level, points and patch counts are public; an old "me" audience no longer hides them', async () => {
  const a = await rider('Board Alpha');
  const b = await rider('Board Bravo');
  const c = await rider('Board Charlie');
  const crew = (await t.api('POST', '/crews', { name: 'Board Club', visibility: 'public' }, a.token)).json.crew;
  for (const x of [b, c]) await t.api('POST', `/communities/${crew.crewId}/join`, null, x.token);
  await rideFor(a.user.userId);
  await rideFor(b.user.userId);
  await rideFor(b.user.userId);
  await t.api('PUT', '/me/road-cred/privacy', { roadPoints: 'me', level: 'me', badges: 'me' }, b.token);

  const asA = (await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=all`, null, a.token)).json.members;
  const bRow = asA.find((x) => x.username === b.user.username);
  assert.equal(bRow.roadPoints, 100);
  assert.equal(bRow.level, 1);
  assert.equal(typeof bRow.badgesCount, 'number');
  assert.equal(bRow.rank, 1);
  const aRow = asA.find((x) => x.username === a.user.username);
  assert.equal(aRow.rank, 2);
  assert.equal(aRow.roadPoints, 50);
  assert.equal(asA.length, 3, 'every member is listed');
  assert.ok(!JSON.stringify(asA).includes('hidden'));

  const asB = (await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=month`, null, b.token)).json.members;
  const meRow = asB.find((x) => x.me);
  assert.equal(meRow.username, b.user.username);
  assert.equal(meRow.rank, 1, 'the rider sees their own rank');
});

test('ridingPrivacy off: the old audience route is off, but a rider\'s stored choice is still enforced', async () => {
  const a = await rider('Default Owner');
  const fr = await rider('Default Friend');
  await befriend(a, fr);
  await rideFor(a.user.userId);
  assert.equal((await t.api('PATCH', '/me/privacy', { friendsSee: { patches: false } }, a.token)).status, 200);
  await t.gw.featureFlags.set('ridingPrivacy', false, { reason: 'test' });
  try {
    assert.equal((await t.api('PUT', '/me/road-cred/privacy', { level: 'me' }, a.token)).status, 404);
    const card = (await t.api('GET', `/riders/${a.user.username}/card`, null, fr.token)).json.card;
    assert.ok(isHidden(card.badges), 'a switch never overrides the rider\'s "off"');
    assert.equal(card.roadPoints, 50);
    assert.deepEqual((await t.api('GET', '/me/road-cred', null, a.token)).json.privacy, RC.DEFAULT_PRIVACY);
  } finally { await t.gw.featureFlags.set('ridingPrivacy', true); }
});
