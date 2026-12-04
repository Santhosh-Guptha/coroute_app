'use strict';
/**
 * v3.64 profiles everywhere (src/people.js, social_routes.js, docs/profiles_everywhere_v364.md):
 * pictures + covers visible to other signed-in riders, one person card shape, profile by id only with a shared
 * context, blocks both ways, "show my ride totals" switch, rider reports, trip plan riders with pictures.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const F = require('../src/friends');
const U = require('../src/usernames');
const P = require('../src/people');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const reg = async (first) => {
  n++;
  const r = await t.register(`${first} Lastname${n}`, `people${n}@coroute.test`, { phone: `+9198700${String(10000 + n).slice(-5)}` });
  const doc = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  // A picture and a cover (ids only; the image bytes are not needed for these checks).
  await t.gw.repo.updateUser(doc.key, { avatarId: `av_${String(n).padStart(24, 'a')}`, coverId: `cv_${String(n).padStart(24, 'b')}` });
  return { ...r, userId: r.user.userId, username: doc.username, email: `people${n}@coroute.test` };
};
const profile = (who, username) => t.api('GET', `/users/${encodeURIComponent(username)}/profile`, null, who.token);
const SENSITIVE = /phone|email|emergency|blood|allerg|medical|guardian|payment|^lat|^lng|location|home|vehicle|^role|^name$|userId/i;
const noPii = (obj, u) => {
  const s = JSON.stringify(obj);
  for (const k of Object.keys(obj.profile || {})) assert.ok(!SENSITIVE.test(k), `field ${k}`);
  for (const v of [u.email, u.userId, `Lastname`]) assert.ok(!s.includes(v), `leaks ${v}`);
};

test('person card: first name only, picture, unavailable for blocked/deleted, never contact details', () => {
  const c = P.personCard({ userId: 'usr_x', username: 'Rider_1', name: 'Asha Verma', avatarId: `av_${'c'.repeat(24)}`, email: 'a@b.c', phone: '+91' });
  assert.deepEqual(Object.keys(c).sort(), ['avatarUrl', 'displayName', 'userId', 'username']);
  assert.equal(c.displayName, 'Asha');
  assert.equal(c.avatarUrl, `/api/avatars/av_${'c'.repeat(24)}`);
  assert.equal(P.personCard({ userId: 'usr_x', username: 'R', name: 'A', avatarId: `av_${'c'.repeat(24)}` }, { photosOn: false }).avatarUrl, null);
  assert.equal(P.personCard({ userId: 'usr_x', username: 'R' }, { hidden: true }).unavailable, true);
  assert.equal(P.personCard({ userId: 'usr_x', username: 'R' }, { hidden: true }).username, '');
  assert.equal(P.personCard({ userId: 'usr_x', username: 'R', status: 'BLOCKED' }).unavailable, true);
  assert.equal(P.personCard(null, { withId: false }).displayName, 'Rider');
  assert.deepEqual(P.actionsFor('NONE'), ['add_friend', 'invite_to_trip', 'block', 'report']);
  assert.ok(P.actionsFor('FRIENDS').includes('message'));
  assert.deepEqual(P.actionsFor('BLOCKED'), ['unblock']);
  assert.equal(P.monthOf(Date.UTC(2025, 10, 3)), 'Nov 2025');
});

test('other riders see picture, cover, member since and trips/km; friends also hours/score; totals are always public (v3.62)', async () => {
  const a = await reg('Asha'); const b = await reg('Bala');
  const v = await profile(a, b.username);
  assert.equal(v.status, 200);
  const p = v.json.profile;
  assert.equal(p.relation, 'NONE');
  assert.equal(p.displayName, 'Bala');
  assert.match(p.avatarUrl, /^\/api\/avatars\/av_/);
  assert.match(p.coverUrl, /^\/api\/covers\/cv_/);
  assert.match(p.memberSince, /^[A-Z][a-z]{2} \d{4}$/);
  assert.deepEqual(Object.keys(p.stats).sort(), ['totalKm', 'trips']);
  assert.ok(p.actions.includes('add_friend') && p.actions.includes('report') && !p.actions.includes('message'));
  noPii(v.json, b);
  // v3.62 "Who sees what" (owner): trips and km are always public. Older apps may still save "Show my ride totals to
  // everyone" (validated, 200), but it no longer hides the totals.
  assert.equal((await t.api('PATCH', '/me/privacy/public-stats', { publicStats: 'no' }, b.token)).status, 400);
  assert.equal((await t.api('PATCH', '/me/privacy/public-stats', { publicStats: false }, b.token)).status, 200);
  assert.deepEqual(Object.keys((await profile(a, b.username)).json.profile.stats).sort(), ['totalKm', 'trips']);
  await F.sendRequest(t.gw.soda, a.userId, b.userId); await F.sendRequest(t.gw.soda, b.userId, a.userId);
  const fp = (await profile(a, b.username)).json.profile;
  assert.equal(fp.relation, 'FRIENDS');
  assert.deepEqual(Object.keys(fp.stats).sort(), ['avgTripKm', 'level', 'longestTripKm', 'monthly', 'ridingHours', 'score', 'totalKm', 'trips']);
  assert.ok(fp.actions.includes('message'));
});

test('blocks both ways: blocked by them = 404 (by name and by id), blocked by me = bare card; pictures hidden in lists', async () => {
  const a = await reg('Chitra'); const b = await reg('Dev'); const c = await reg('Esha');
  await F.block(t.gw.soda, c.userId, a.userId); // c blocked a
  assert.equal((await profile(a, c.username)).status, 404);
  assert.equal((await t.api('GET', `/users/id/${c.userId}/profile`, null, a.token)).status, 404);
  await F.block(t.gw.soda, a.userId, b.userId); // a blocked b
  const bare = (await profile(a, b.username)).json.profile;
  assert.equal(bare.relation, 'BLOCKED');
  assert.equal(bare.avatarUrl, null);
  assert.equal(bare.coverUrl, undefined);
  assert.equal(bare.stats, undefined);
  assert.deepEqual(bare.actions, ['unblock']);
  const cards = await P.peopleByIds(t.gw.repo, [b.userId, c.userId], { viewerId: a.userId });
  assert.equal(cards.get(b.userId).unavailable, true);
  assert.equal(cards.get(c.userId).avatarUrl, null);
});

test('profile by id needs a shared context (friends, ride, trip plan, crew); ids can not be used to map people', async () => {
  const a = await reg('Farah'); const b = await reg('Girish');
  const byId = (q = '') => t.api('GET', `/users/id/${b.userId}/profile${q}`, null, a.token);
  assert.equal((await byId()).status, 404, 'no shared context');
  assert.equal((await t.api('GET', '/users/id/not-an-id/profile', null, a.token)).status, 404);
  // A ride both are in.
  const ride = await t.api('POST', '/convoys', { name: 'Shared ride' }, b.token);
  assert.equal(ride.status, 201, JSON.stringify(ride.json));
  assert.equal((await byId(`?group=${ride.json.groupId}`)).status, 404, 'not in the ride yet');
  const join = await t.api('POST', '/convoys/join', { code: ride.json.joinCode }, a.token);
  assert.ok(join.status < 300, JSON.stringify(join.json));
  const ok = await byId(`?group=${ride.json.groupId}`);
  assert.equal(ok.status, 200);
  assert.equal(ok.json.profile.username, b.username);
  assert.ok(!('userId' in ok.json.profile), 'the profile never carries the id');
  noPii(ok.json, b);
  // Riders of the ride: username + first name + picture.
  const names = await t.api('GET', `/convoys/${ride.json.groupId}/usernames`, null, a.token);
  assert.equal(names.json.riders[b.userId].displayName, 'Girish');
  assert.match(names.json.riders[b.userId].avatarUrl, /^\/api\/avatars\//);
});

test('trip plan riders carry username + picture; the invitation shows the host card without an id', async () => {
  const NEW = { 'X-CoRoute-Build': '10037' };
  const h = await reg('Hari'); const r = await reg('Indu');
  const p = await t.api('POST', '/convoys', { name: 'Plan with faces', startMode: 'later', scheduledAt: Date.now() + 3 * 86400000,
    start: { lat: 17.44, lng: 78.35, name: 'Start' }, destination: { lat: 17.24, lng: 77.86, name: 'End' } }, h.token, NEW);
  assert.equal(p.status, 201, JSON.stringify(p.json));
  const prev = await t.api('GET', `/trips/by-code/${p.json.joinCode}`, null, r.token, NEW);
  assert.equal(prev.status, 200, JSON.stringify(prev.json));
  assert.equal(prev.json.trip.host.username, h.username);
  assert.ok(!('userId' in prev.json.trip.host));
  const rs = await t.api('POST', `/trips/${p.json.tripId}/rsvp`, { rsvp: 'going', code: p.json.joinCode }, r.token, NEW);
  assert.equal(rs.status, 200, JSON.stringify(rs.json));
  const d = await t.api('GET', `/trips/${p.json.tripId}`, null, h.token, NEW);
  const rider = d.json.trip.riders.find((x) => x.userId === r.userId);
  assert.equal(rider.username, r.username);
  assert.match(rider.avatarUrl, /^\/api\/avatars\//);
  assert.equal(d.json.trip.host.username, h.username);
  // A shared trip plan opens the profile by id.
  assert.equal((await t.api('GET', `/users/id/${h.userId}/profile?trip=${p.json.tripId}`, null, r.token)).status, 200);
});

test('report a rider: reasons checked, one per reason a day, admin list, never about myself', async () => {
  const a = await reg('Jaya'); const b = await reg('Kabir');
  const rep = (body, who = a, name = b.username) => t.api('POST', `/users/${encodeURIComponent(name)}/report`, body, who.token);
  assert.equal((await rep({ reason: 'nope' })).status, 400);
  assert.equal((await rep({ reason: 'fake_profile', note: 'Not a real person' })).status, 201);
  assert.equal((await rep({ reason: 'fake_profile' })).json.duplicate, true);
  assert.equal((await rep({ reason: 'spam' }, a, a.username)).status, 404);
  const rows = await t.gw.soda.query('user_reports', { targetId: b.userId }, { limit: 10 });
  assert.equal(rows.length, 1);
  assert.equal(rows[0].value.reason, 'fake_profile');
  assert.equal((await t.api('GET', '/admin/user-reports', null, a.token)).status, 403);
});
