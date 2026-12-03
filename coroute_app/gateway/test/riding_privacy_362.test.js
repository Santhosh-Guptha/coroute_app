'use strict';
/**
 * v3.62 "who sees my riding" (switch ridingPrivacy; road_cred.js privacy, road_cred_routes.js). Each item
 * (level, roadPoints, badges, awards, rideStats) is everyone | club | friends | me, default club. A viewer who may
 * not see an item gets { hidden: true }, never a blank and never the value. A rider who hides their points sits
 * unranked (rank null) for others and still sees their own rank.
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

test('rider card: hidden items come back as {hidden:true}; friends, club and everyone follow the setting', async () => {
  const owner = await rider('Card Owner');
  const friend = await rider('Card Friend');
  const clubMate = await rider('Card Clubmate');
  const stranger = await rider('Card Stranger');
  await befriend(owner, friend);
  const crew = (await t.api('POST', '/crews', { name: 'Card Club', visibility: 'public' }, owner.token)).json.crew;
  await t.api('POST', `/communities/${crew.crewId}/join`, null, clubMate.token);
  await rideFor(owner.user.userId);

  const put = await t.api('PUT', '/me/road-cred/privacy', { level: 'everyone', roadPoints: 'friends', badges: 'club', awards: 'me', rideStats: 'me' }, owner.token);
  assert.equal(put.status, 200, JSON.stringify(put.json));
  assert.equal((await t.api('PUT', '/me/road-cred/privacy', { level: 'public' }, owner.token)).status, 400);
  assert.equal((await t.api('PUT', '/me/road-cred/privacy', { medicalId: 'me' }, owner.token)).status, 400);

  const card = async (viewer) => (await t.api('GET', `/riders/${owner.user.username}/card`, null, viewer.token)).json.card;
  const s = await card(stranger);
  assert.deepEqual(s.level, { n: 1, name: 'Rookie' }, 'level: everyone');
  for (const k of ['roadPoints', 'badges', 'awards', 'rideStats']) assert.ok(isHidden(s[k]), `stranger: ${k} hidden`);
  const f = await card(friend);
  assert.equal(f.roadPoints, 50, 'friends see points');
  assert.ok(isHidden(f.badges), 'friend who is not in the club does not see club items');
  const c = await card(clubMate);
  assert.ok(isHidden(c.roadPoints));
  assert.ok(Array.isArray(c.badges) && c.badges.some((x) => x.id === 'km100_ride'));
  assert.ok(c.badges.every((x) => x.name), 'others only see earned patches');
  const self = await card(owner);
  for (const k of ['level', 'roadPoints', 'badges', 'awards', 'rideStats']) assert.ok(!isHidden(self[k]), `self sees ${k}`);
  assert.equal(self.rideStats.km, 150);
  for (const v of [s, f, c, self]) {
    const text = JSON.stringify(v);
    assert.ok(!text.includes(owner.user.userId), 'no userId');
    assert.doesNotMatch(text, /medical|blood|phone|email|lat"|lng"/i);
  }
  assert.equal((await t.api('GET', '/riders/nobody_here_x/card', null, stranger.token)).status, 404);
  // my own view returns the setting
  assert.equal((await t.api('GET', '/me/road-cred', null, owner.token)).json.privacy.awards, 'me');
});

test('club leaderboard: hidden points are {hidden:true} with rank null for others; the rider still sees their own rank', async () => {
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
  assert.ok(isHidden(bRow.roadPoints));
  assert.ok(isHidden(bRow.level));
  assert.ok(isHidden(bRow.badgesCount));
  assert.equal(bRow.rank, null, 'hidden points sit unranked');
  const aRow = asA.find((x) => x.username === a.user.username);
  assert.equal(aRow.rank, 1);
  assert.equal(aRow.roadPoints, 50);
  assert.equal(asA.length, 3, 'every member is listed');

  const asB = (await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=month`, null, b.token)).json.members;
  const meRow = asB.find((x) => x.me);
  assert.equal(meRow.username, b.user.username);
  assert.equal(meRow.roadPoints, 100);
  assert.equal(meRow.rank, 1, 'the rider sees their own rank');
});

test('ridingPrivacy off: the setting cannot be changed and everyone reads the default (club)', async () => {
  const a = await rider('Default Owner');
  const s = await rider('Default Stranger');
  await rideFor(a.user.userId);
  await t.api('PUT', '/me/road-cred/privacy', { level: 'everyone', roadPoints: 'everyone' }, a.token);
  await t.gw.featureFlags.set('ridingPrivacy', false, { reason: 'test' });
  try {
    assert.equal((await t.api('PUT', '/me/road-cred/privacy', { level: 'me' }, a.token)).status, 404);
    const card = (await t.api('GET', `/riders/${a.user.username}/card`, null, s.token)).json.card;
    assert.ok(isHidden(card.level) && isHidden(card.roadPoints), 'not in a club together: club default hides');
    assert.deepEqual((await t.api('GET', '/me/road-cred', null, a.token)).json.privacy, RC.DEFAULT_PRIVACY);
  } finally { await t.gw.featureFlags.set('ridingPrivacy', true); }
});
