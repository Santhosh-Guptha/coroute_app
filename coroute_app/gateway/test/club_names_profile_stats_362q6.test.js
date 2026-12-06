'use strict';
/**
 * v3.62 emulator QA round 3 (QA6):
 *  - club boards and club invites showed usernames ("qa_captain invites you"): the club leaderboard rows and the
 *    inviter card now carry the short display name ("QA C."), the username kept for older apps;
 *  - the public profile showed "3 km longest ride / 3 km average / 0 h" beside 60 rides / 6,314 km: when the stored
 *    trips are only part of the rider's rides (Road cred knows more), the average comes from the totals and the longest
 *    ride / hours are left out.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const S = require('../src/social_routes');
const RC = require('../src/road_cred');
const U = require('../src/usernames');
const F = require('../src/friends');
const CR = require('../src/crews');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const reg = async (name) => {
  n++;
  const r = await t.register(name, `q6names_${n}_${Date.now()}@coroute.test`);
  const doc = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: doc.username };
};

test('club leaderboard rows carry the short display name, never only the username', async () => {
  const cap = await reg('QA Captain');
  const rookie = await reg('QA Rookie');
  const crew = (await t.api('POST', '/crews', { name: 'Nandi Names Riders', visibility: 'public' }, cap.token)).json.crew;
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, rookie.token)).json.status, 'MEMBER');
  const lb = await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=month`, null, rookie.token);
  assert.equal(lb.status, 200, JSON.stringify(lb.json));
  const byUser = new Map(lb.json.members.map((m) => [m.username, m]));
  assert.equal(byUser.get(cap.username).displayName, 'QA C.');
  assert.equal(byUser.get(rookie.username).displayName, 'QA R.');
  assert.ok(lb.json.members.every((m) => !('userId' in m) && !/Captain|Rookie/.test(m.displayName)), 'no surname, no id');
});

test('a club invite names the inviter by display name (username kept for older apps)', async () => {
  const cap = await reg('QA Coach');
  const friend = await reg('Ravi Kumar');
  await F.sendRequest(t.gw.soda, cap.userId, friend.userId); await F.sendRequest(t.gw.soda, friend.userId, cap.userId);
  const created = (await t.api('POST', '/crews', { name: 'Invite Names Riders', visibility: 'public' }, cap.token)).json.crew;
  const crew = await CR.getCrew(t.gw.soda, created.crewId);
  const out = await CR.inviteToCrew(t.gw.soda, crew, await t.gw.repo.findUserById(cap.userId), friend.userId);
  assert.ok(out.invite, JSON.stringify(out));
  const list = await t.api('GET', '/crews', null, friend.token);
  assert.equal(list.status, 200);
  const inv = list.json.invites.find((i) => i.crewId === created.crewId);
  assert.ok(inv, 'the invite is listed');
  assert.equal(inv.invitedBy.username, cap.username);
  assert.equal(inv.invitedBy.displayName, 'QA C.');
});

test('friend profile: stats from part of the rides give the average from the totals and no longest ride / hours', async () => {
  const cap = await reg('Partial Stats');
  const viewer = await reg('Stats Friend');
  await F.sendRequest(t.gw.soda, cap.userId, viewer.userId); await F.sendRequest(t.gw.soda, viewer.userId, cap.userId);
  await t.gw.repo.saveTrip({
    tripId: `T-Q6-${Date.now()}`, userId: cap.userId, tripName: 'Short', totalDistanceKm: 3,
    startTimeEpochMs: Date.now() - 7200e3, endTimeEpochMs: Date.now() - 3600e3, movingMs: 600e3,
  });
  await t.soda.insert(RC.COLL.riders, { userId: cap.userId, counters: { km: 6313.4, rides: 60, groupRides: 20, ledOrSwept: 5, multiDay: 0 }, levelHigh: 4 });
  S._statsCache.clear();
  const p = (await t.api('GET', `/users/${encodeURIComponent(cap.username)}/profile`, null, viewer.token)).json.profile;
  assert.equal(p.relation, 'FRIENDS');
  assert.deepEqual([p.stats.trips, p.stats.totalKm], [60, 6313.4]);
  assert.equal(p.stats.avgTripKm, 105.2, 'average = total km / rides');
  assert.ok(!('longestTripKm' in p.stats), 'no "3 km longest ride" from 1 of 60 rides');
  assert.ok(!('ridingHours' in p.stats), 'no "0 h in the saddle" from 1 of 60 rides');
  assert.ok(!('partial' in p.stats), 'the internal flag is not sent');
  const own = (await t.api('GET', '/me/stats', null, cap.token)).json.stats;
  const ownProfile = (await t.api('GET', '/me/profile', null, cap.token)).json.stats;
  assert.ok(!('partial' in own) && !('partial' in ownProfile), 'nor on the own stats');
  assert.equal(own.trips, 60);
});

test('withRoadCredTotals marks partial only when Road cred knows more than the stored trips', () => {
  const base = { trips: 9, totalKm: 900, ridingHours: 20, longestTripKm: 300, largestGroup: 4 };
  assert.equal(S.withRoadCredTotals(base, { rides: 9, km: 900 }).partial, undefined);
  assert.equal(S.withRoadCredTotals(base, { rides: 4, km: 100 }).partial, undefined);
  assert.equal(S.withRoadCredTotals(base, { rides: 10, km: 900 }).partial, true);
  assert.equal(S.withRoadCredTotals(base, { rides: 9, km: 1200 }).partial, true);
});
