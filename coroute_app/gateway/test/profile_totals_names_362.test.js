'use strict';
/**
 * v3.62 QA (on-device QA5):
 *  - #5 one source of truth for ride totals: the own header said 60 rides / 6,313 km (Road cred counters), Home
 *    "Your miles" 1 ride / 3 km and the public profile 3 rides / 3 km (stored trips) for the same rider. GET
 *    /me/profile, /me/stats and the public profile now give the larger of the two per total (never the sum).
 *  - polish: "QA Captain" and "QA Rookie" both showed as "QA": a first word of one or two letters takes the next.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const S = require('../src/social_routes');
const RC = require('../src/road_cred');
const U = require('../src/usernames');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const reg = async (name) => {
  n++;
  const r = await t.register(name, `totals362_${n}_${Date.now()}@coroute.test`);
  const doc = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: doc.username };
};

test('withRoadCredTotals: the larger of each total, never the sum; no counters = unchanged', () => {
  const base = { trips: 3, totalKm: 3.2, ridingHours: 1, longestTripKm: 2, largestGroup: 2 };
  assert.deepEqual(S.withRoadCredTotals(base, null), base);
  assert.deepEqual(S.withRoadCredTotals(base, { rides: 60, km: 6313.44 }), { ...base, trips: 60, totalKm: 6313.4, partial: true });
  assert.deepEqual(S.withRoadCredTotals({ ...base, trips: 9, totalKm: 900 }, { rides: 4, km: 100 }), { ...base, trips: 9, totalKm: 900 });
  assert.deepEqual(S.withRoadCredTotals(base, { rides: 'x', km: -5 }), base);
});

test('own profile, own stats and the public profile give the same totals, Road cred included', async () => {
  const cap = await reg('QA Captain');
  const viewer = await reg('QA Rookie');
  await t.gw.repo.saveTrip({
    tripId: `T-TOT-${Date.now()}`, userId: cap.userId, tripName: 'Short', totalDistanceKm: 3,
    startTimeEpochMs: Date.now() - 7200e3, endTimeEpochMs: Date.now() - 3600e3, movingMs: 3600e3,
  });
  await t.soda.insert(RC.COLL.riders, { userId: cap.userId, counters: { km: 6313.4, rides: 60, groupRides: 20, ledOrSwept: 5, multiDay: 0 }, levelHigh: 4 });
  S._statsCache.clear();
  const own = (await t.api('GET', '/me/profile', null, cap.token)).json.stats;
  const mine = (await t.api('GET', '/me/stats', null, cap.token)).json.stats;
  const pub = (await t.api('GET', `/users/${encodeURIComponent(cap.username)}/profile`, null, viewer.token)).json.profile;
  assert.equal(own.trips, 60);
  assert.equal(own.totalKm, 6313.4);
  assert.deepEqual([mine.trips, mine.totalKm], [60, 6313.4]);
  assert.deepEqual([pub.stats.trips, pub.stats.totalKm], [60, 6313.4]);
  assert.equal(pub.displayName, 'QA C.', 'never just "QA", never the surname');
});

// v3.62 review (privacy): never a surname; a short first word gets only the next word's initial.
test('firstNameOf: first word; an initial gives way to the next word; a short word gets the next initial', () => {
  assert.equal(S.firstNameOf('Ravi Kumar'), 'Ravi');
  assert.equal(S.firstNameOf('QA Captain'), 'QA C.');
  assert.equal(S.firstNameOf('QA Rookie'), 'QA R.');
  assert.equal(S.firstNameOf('Jo Smith'), 'Jo S.');
  assert.equal(S.firstNameOf('K. Srinivas Rao'), 'Srinivas');
  assert.equal(S.firstNameOf('K Srinivas'), 'Srinivas');
  assert.equal(S.firstNameOf('Dr. Ravi Kumar'), 'Ravi');
  assert.equal(S.firstNameOf('K.'), 'K.');
  assert.equal(S.firstNameOf('K. S. Rao'), 'S.', 'one step, as convoys.js shortNameOf');
  assert.equal(S.firstNameOf('Al'), 'Al');
  assert.equal(S.firstNameOf(''), 'Rider');
  assert.equal(S.firstNameOf(' . '), 'Rider');
  assert.equal(S.firstNameOf('- Ravi Kumar'), 'Ravi');
  assert.equal(S.firstNameOf('🏍️ Ravi'), 'Ravi');
  assert.equal(S.firstNameOf('AB Averyveryverylongsurname'), 'AB A.');
  assert.ok(S.firstNameOf('Averyveryverylongfirstname Smith').length <= 20);
  for (const n of ['Jo Smith', 'QA Rookie', 'K. Srinivas Rao', 'Al Pacino', 'Ravi Kumar']) {
    assert.ok(!/Smith|Rookie|Rao|Pacino|Kumar/.test(S.firstNameOf(n)), `no surname for ${n}`);
  }
});
