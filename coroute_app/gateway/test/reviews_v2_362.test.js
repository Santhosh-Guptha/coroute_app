'use strict';
/**
 * v3.62 reviews v2 (switch reviewsV2; road_and_places.js, stop_intel.js): rider chips, helpful votes with a cap,
 * delete with a 10 s undo, my reviews, a report reason, route filters on /places/suggest, and road points for
 * reviews while roadCred is on.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'rv2.admin362@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const SI = require('../src/stop_intel');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t; let seq = 0; let place = 0;
before(async () => {
  t = await boot();
  await t.gw.featureFlags.set('reviewsV2', true, { reason: 'test' });
  await t.gw.featureFlags.set('roadCred', true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

const rider = async (name) => { seq++; return t.register(name, `rv${seq}_${Date.now()}@coroute.test`); };
const review = (token, body = {}) => {
  place++;
  return t.api('POST', '/places/reviews', { placeId: `osm:node:${9000 + place}`, placeName: 'Hill Top Dhaba', category: 'food', lat: 17.4 + place * 0.01, lng: 78.4, rating: 5, ...body }, token);
};

test('switch off: helpful, delete, restore and my reviews answer 404; the report reason is ignored', async () => {
  const a = await rider('Off Writer');
  const b = await rider('Off Reader');
  const rv = (await review(a.token)).json.review;
  await t.gw.featureFlags.set('reviewsV2', false, { reason: 'test' });
  try {
    assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/helpful`, null, b.token)).status, 404);
    assert.equal((await t.api('DELETE', `/places/reviews/${rv.reviewId}`, null, a.token)).status, 404);
    assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/restore`, null, a.token)).status, 404);
    assert.equal((await t.api('GET', '/me/place-reviews', null, a.token)).status, 404);
    assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/report`, { reason: 'nonsense' }, b.token)).status, 200);
  } finally { await t.gw.featureFlags.set('reviewsV2', true); }
});

test('helpful votes: one per rider per review, never your own, count kept on edit, the writer earns capped points', async () => {
  const w = await rider('Helpful Writer');
  const rv = (await review(w.token, { chips: ['rider_friendly', 'covered_parking'] })).json.review;
  assert.deepEqual(rv.chips, ['rider_friendly', 'covered_parking']);
  assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/helpful`, null, w.token)).json.code, 'OWN_REVIEW');
  const voters = [];
  for (let i = 0; i < 12; i++) voters.push(await rider(`Voter ${i}`));
  for (const v of voters) assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/helpful`, null, v.token)).status, 201);
  const again = await t.api('POST', `/places/reviews/${rv.reviewId}/helpful`, null, voters[0].token);
  assert.equal(again.json.already, true);
  assert.equal(again.json.helpfulCount, 12);
  const raw = (await t.soda.findOne('place_reviews', { reviewId: rv.reviewId })).value;
  assert.equal(raw.helpfulCount, 12);
  assert.ok(!JSON.stringify(raw).includes(voters[0].user.userId), 'no voter id on the review');
  const ledger = (await t.soda.query(RC.COLL.ledger, { userId: w.user.userId }, { limit: 100 })).map((x) => x.value);
  assert.equal(ledger.filter((e) => e.reason === 'review_helpful').length, 10, 'helpful points max 10 a day');
  assert.equal(ledger.filter((e) => e.reason === 'review').length, 1);
  // An edit keeps the count and never pays the review points again.
  await t.api('POST', '/places/reviews', { placeId: raw.placeId, placeName: 'Hill Top Dhaba', category: 'food', lat: raw.lat, lng: raw.lng, rating: 4 }, w.token);
  assert.equal((await t.soda.findOne('place_reviews', { reviewId: rv.reviewId })).value.helpfulCount, 12);
  assert.equal((await t.soda.query(RC.COLL.ledger, { userId: w.user.userId, reason: 'review' }, { limit: 10 })).length, 1);
  const mine = await t.api('GET', '/me/place-reviews', null, w.token);
  assert.equal(mine.status, 200);
  assert.equal(mine.json.reviews.find((x) => x.reviewId === rv.reviewId).helpfulCount, 12);
  assert.ok(mine.json.chips.some((c) => c.id === 'good_value' && c.label === 'Worth the stop'));
  for (const id of ['rider_friendly', 'open_late', 'covered_parking', 'gear_drying', 'hot_water', 'quiet', 'fuel_quality', 'shade', 'worth_stop', 'good_for_pack']) {
    assert.ok(mine.json.chips.some((c) => c.id === id), id);
  }
  assert.ok(SI.BIKE_CHIPS.includes('covered_parking'), 'covered parking counts as bike friendly');
});

test('helpful votes a rider can give are capped per day', async () => {
  const v = await rider('Busy Voter');
  const writer = await rider('Many Reviews');
  let last = null;
  for (let i = 0; i < 31; i++) {
    // Stored directly: the writer's own review limit (30 a day) is not what this test is about.
    const reviewId = `pr_${String(i).padStart(2, '0')}${'c'.repeat(22)}`;
    await t.gw.repo.savePlaceReview({ reviewId, placeId: `osm:node:${8000 + i}`, placeName: 'Stop', category: 'food', lat: 18, lng: 79, rating: 4, text: '', chips: [],
      userId: writer.user.userId, userName: 'Many', status: 'PUBLISHED', uploads: [], createdAt: Date.now(), updatedAt: Date.now() });
    last = await t.api('POST', `/places/reviews/${reviewId}/helpful`, null, v.token);
  }
  assert.equal(last.status, 429);
  assert.equal(last.json.code, 'HELPFUL_DAY_CAP');
});

test('delete is soft with a 10 s undo; restore brings the review and its points back; later it is gone', async () => {
  const a = await rider('Undo Writer');
  const rv = (await review(a.token)).json.review;
  const rp = async () => (await t.gw.convoys.roadCred.riderDoc(a.user.userId)).rp;
  assert.equal(await rp(), 10);
  const del = await t.api('DELETE', `/places/reviews/${rv.reviewId}`, null, a.token);
  assert.equal(del.status, 200);
  assert.ok(del.json.undoUntil > Date.now());
  assert.equal(await rp(), 0, 'points taken back');
  const pub = await t.api('GET', `/places/reviews?placeId=${encodeURIComponent(rv.placeId)}`, null, a.token);
  assert.equal(pub.json.reviews.length, 0, 'not shown while deleted');
  const res = await t.api('POST', `/places/reviews/${rv.reviewId}/restore`, null, a.token);
  assert.equal(res.status, 200, JSON.stringify(res.json));
  assert.equal(res.json.review.status, 'PUBLISHED');
  assert.equal(await rp(), 10, 'points back');
  // Another rider cannot delete it.
  const b = await rider('Not The Writer');
  assert.equal((await t.api('DELETE', `/places/reviews/${rv.reviewId}`, null, b.token)).status, 404);
  // Too late: the undo window is over (moved back in the store, no sleeping).
  await t.api('DELETE', `/places/reviews/${rv.reviewId}`, null, a.token);
  const row = await t.soda.findOne('place_reviews', { reviewId: rv.reviewId });
  await t.soda.replace('place_reviews', row.key, { ...row.value, deletedAt: Date.now() - 11000 });
  const late = await t.api('POST', `/places/reviews/${rv.reviewId}/restore`, null, a.token);
  assert.equal(late.status, 410);
  assert.equal(late.json.code, 'UNDO_EXPIRED');
  assert.equal(await t.soda.findOne('place_reviews', { reviewId: rv.reviewId }), null, 'removed for good');
  assert.equal(await rp(), 0);
  // Writing the same place again does not pay the review points again (no farming by delete and re-post).
  await t.api('POST', '/places/reviews', { placeId: rv.placeId, placeName: 'Hill Top Dhaba', category: 'food', lat: 17.5, lng: 78.4, rating: 5 }, a.token);
});

test('report reason: optional, from the list only', async () => {
  const a = await rider('Reported Writer');
  const b = await rider('Reporter');
  const rv = (await review(a.token)).json.review;
  assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/report`, { reason: 'spam_words' }, b.token)).json.code, 'BAD_REASON');
  assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/report`, { reason: 'fake' }, b.token)).status, 200);
  assert.deepEqual((await t.soda.findOne('place_reviews', { reviewId: rv.reviewId })).value.reportReasons, { fake: 1 });
  const c = await rider('Reporter Two');
  assert.equal((await t.api('POST', `/places/reviews/${rv.reviewId}/report`, null, c.token)).status, 200, 'reason is optional');
});

test('route filters on /places/suggest: bike parking, open late, stays', async () => {
  const a = await rider('Filter Writer');
  const base = { category: 'food', lat: 12.9, rating: 5 };
  await t.api('POST', '/places/reviews', { ...base, placeId: 'osm:node:7001', placeName: 'Late Chai', lng: 77.6, chips: ['open_late'] }, a.token);
  await t.api('POST', '/places/reviews', { ...base, placeId: 'osm:node:7002', placeName: 'Covered Dhaba', lng: 77.62, chips: ['covered_parking'] }, a.token);
  await t.api('POST', '/places/reviews', { ...base, placeId: 'osm:node:7003', placeName: 'Plain Stop', lng: 77.64 }, a.token);
  await t.api('POST', '/places/reviews', { ...base, category: 'stay', placeId: 'osm:node:7004', placeName: 'Hill Stay', lng: 77.63 }, a.token);
  const q = (extra) => t.api('GET', `/places/suggest?lat=12.9&lng=77.62&kind=food${extra}`, null, a.token);
  const all = await q('');
  assert.equal(all.status, 200, JSON.stringify(all.json));
  assert.equal(all.json.places.length, 3);
  assert.deepEqual((await q('&openLate=1')).json.places.map((p) => p.name), ['Late Chai']);
  assert.deepEqual((await q('&bikeParking=1')).json.places.map((p) => p.name), ['Covered Dhaba']);
  assert.ok((await q('&stays=1')).json.places.some((p) => p.name === 'Hill Stay'));
  // pure
  const rows = [{ status: 'PUBLISHED', category: 'food', lat: 1, lng: 1, placeId: 'x', userId: 'u', rating: 5, createdAt: 1, chips: ['open_late'] }];
  assert.equal(SI.rankPlaces(rows, { line: [{ lat: 1, lng: 1 }], filters: { bikeParking: true } }).length, 0);
  assert.equal(SI.rankPlaces(rows, { line: [{ lat: 1, lng: 1 }], filters: { openLate: true } }).length, 1);
  // off: filters ignored
  await t.gw.featureFlags.set('reviewsV2', false, { reason: 'test' });
  try { assert.equal((await q('&openLate=1')).json.places.length, 3); } finally { await t.gw.featureFlags.set('reviewsV2', true); }
});

test('a review hidden by an admin takes its road points back (shown in the logbook); shown again, they return', async () => {
  const reg = await t.register('Rv2 Admin', 'rv2.admin362@coroute.test');
  const login = await t.api('POST', '/auth/login', { identifier: 'rv2.admin362@coroute.test', password: 'Password#123', client: 'admin' }, null, { 'X-CoRoute-Client': 'admin' });
  const adm = login.json.token ? login.json : reg;
  const H = { 'X-CoRoute-Client': 'admin' };
  const a = await rider('Hidden Writer');
  const rv = (await review(a.token)).json.review;
  assert.equal((await t.gw.convoys.roadCred.riderDoc(a.user.userId)).rp, 10);
  const hide = await t.api('PUT', `/admin/place-reviews/${rv.reviewId}`, { action: 'hide' }, adm.token, H);
  assert.equal(hide.status, 200, JSON.stringify(hide.json));
  assert.equal((await t.gw.convoys.roadCred.riderDoc(a.user.userId)).rp, 0);
  const h = await t.api('GET', '/me/road-cred/history', null, a.token);
  assert.ok(h.json.groups.some((g) => g.entries.some((e) => e.reason === 'takeback' && e.delta === -10)));
  assert.equal((await t.api('PUT', `/admin/place-reviews/${rv.reviewId}`, { action: 'publish' }, adm.token, H)).status, 200);
  assert.equal((await t.gw.convoys.roadCred.riderDoc(a.user.userId)).rp, 10);
});
