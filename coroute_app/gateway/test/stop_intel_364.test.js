'use strict';
// v3.64 stops, stays and food intelligence: dwell classes, stop proof for review points, idempotency and abuse limits,
// cell places, suggestions ranking, privacy of public output, reports / moderation, admin hide takes points back.
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'stopadmin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const si = require('../src/stop_intel');

let t;
before(async () => { t = await boot(); });
after(async () => { if (t) await t.gw.shutdown(); });

const MIN = 60000;
let seq = 0;
const sid = () => `st_test${String(++seq).padStart(4, '0')}abc`;
async function stop(token, { lat = 17.4, lng = 78.4, minutes = 30, ago = 5, stopId = sid() } = {}) {
  const endedAt = Date.now() - ago * MIN;
  const r = await t.api('POST', '/places/stops', { stopId, lat, lng, startedAt: endedAt - minutes * MIN, endedAt }, token);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return { stopId, ...r.json };
}
const review = (token, body) => t.api('POST', '/places/reviews', { placeId: 'osm:node:1', placeName: 'Sri Sai Dhaba', category: 'food', lat: 17.4, lng: 78.4, rating: 5, ...body }, token);

test('pure: dwell classes, cells, points', () => {
  assert.deepEqual(si.classifyDwell(10), { guess: null, ask: false });
  assert.deepEqual(si.classifyDwell(15), { guess: 'food', ask: false });
  assert.deepEqual(si.classifyDwell(60), { guess: 'food', ask: false });
  assert.deepEqual(si.classifyDwell(90), { guess: null, ask: true });
  assert.deepEqual(si.classifyDwell(120), { guess: 'stay', ask: false });
  assert.deepEqual(si.classifyDwell(600), { guess: 'stay', ask: false });
  assert.equal(si.cellOf(17.40001, 78.40001), si.cellOf(17.40002, 78.40003), 'a few metres: same cell');
  assert.notEqual(si.cellOf(17.4, 78.4), si.cellOf(17.402, 78.4), '220 m: another cell');
  const c = si.cellCentre(si.cellOf(17.4, 78.4));
  assert.ok(Math.abs(c.lat - 17.4) < 0.0005 && Math.abs(c.lng - 78.4) < 0.0005);
  assert.equal(si.reviewPointsFor({ chips: ['tasty'], text: 'Great parathas and quick service', suggested: true }).reduce((a, x) => a + x.points, 0), 25);
  assert.equal(si.reviewPointsFor({}).reduce((a, x) => a + x.points, 0), 10);
  assert.ok(si.needsModeration('the owner is a fraud'));
  assert.ok(!si.needsModeration('Lovely chai'));
  assert.deepEqual(si.kindsForHour(13), ['food']);
  assert.deepEqual(si.kindsForHour(20), ['stay', 'food']);
});

test('pure: track check', () => {
  const now = 1e12;
  const near = [0, 5, 10, 20, 29].map((m) => ({ ts: now + m * MIN, lat: 17.4, lng: 78.4 }));
  assert.equal(si.checkTrack(near, { lat: 17.4, lng: 78.4, from: now, to: now + 30 * MIN }), 'VERIFIED');
  const far = near.map((p) => ({ ...p, lat: 17.6 }));
  assert.equal(si.checkTrack(far, { lat: 17.4, lng: 78.4, from: now, to: now + 30 * MIN }), 'CONTRADICTED');
  assert.equal(si.checkTrack([], { lat: 17.4, lng: 78.4, from: now, to: now + 30 * MIN }), 'NO_DATA');
});

test('stop report: validated, classified, stored rounded to the cell (no exact position)', async () => {
  const a = await t.register('Stop Asha', 'stop.asha@coroute.test');
  const s = await stop(a.token, { lat: 17.412345, lng: 78.456789, minutes: 25 });
  assert.equal(s.guess, 'food');
  assert.equal(s.ask, false);
  const s2 = await stop(a.token, { minutes: 90 });
  assert.equal(s2.ask, true);
  const stored = [...t.soda.collections.get('rider_stops').values()].find((x) => x.stopId === s.stopId);
  assert.notEqual(stored.lat, 17.412345);
  assert.ok(Math.abs(stored.lat - 17.412345) < 0.0005);
  // bad input
  assert.equal((await t.api('POST', '/places/stops', { stopId: 'x', lat: 17, lng: 78, startedAt: Date.now() - MIN }, a.token)).status, 400);
  assert.equal((await t.api('POST', '/places/stops', { stopId: sid(), lat: 17, lng: 78, startedAt: Date.now() - 5 * 86400000 }, a.token)).status, 400);
  assert.equal((await t.api('POST', '/places/stops', { stopId: sid(), lat: 0, lng: 0, startedAt: Date.now() - MIN }, a.token)).status, 400);
  // someone else's stop id cannot be taken over
  const b = await t.register('Stop Bala', 'stop.bala@coroute.test');
  assert.equal((await t.api('POST', '/places/stops', { stopId: s.stopId, lat: 17, lng: 78, startedAt: Date.now() - 20 * MIN }, b.token)).status, 409);
});

test('reason answer: +2 once; food/stay ask for a review', async () => {
  const a = await t.register('Reason Ravi', 'reason.ravi@coroute.test');
  const s = await stop(a.token, { minutes: 80 });
  const r1 = await t.api('POST', `/places/stops/${s.stopId}/reason`, { reason: 'food' }, a.token);
  assert.equal(r1.status, 200);
  assert.equal(r1.json.review, true);
  assert.deepEqual(r1.json.awarded, [{ kind: 'STOP_REASON', points: 2 }]);
  const r2 = await t.api('POST', `/places/stops/${s.stopId}/reason`, { reason: 'break' }, a.token);
  assert.deepEqual(r2.json.awarded, [], 'no second points for changing the answer');
  assert.equal((await t.api('POST', `/places/stops/${s.stopId}/reason`, { reason: 'party' }, a.token)).status, 400);
  const other = await t.register('Reason Other', 'reason.other@coroute.test');
  assert.equal((await t.api('POST', `/places/stops/${s.stopId}/reason`, { reason: 'food' }, other.token)).status, 404);
  const p = await t.api('GET', '/me/review-points', null, a.token);
  assert.equal(p.json.total, 2);
});

test('review points: need a real stop; idempotent per stop; once per place a day; text/tags/suggested bonus', async () => {
  const a = await t.register('Points Priya', 'points.priya@coroute.test');
  // no stop: review saved, no points
  const r0 = await review(a.token, {});
  assert.equal(r0.status, 201);
  assert.equal(r0.json.points.points, 0);
  assert.equal(r0.json.points.reason, 'NO_STOP');
  // a real stop at the place
  const s = await stop(a.token, { minutes: 40 });
  const r1 = await review(a.token, { stopId: s.stopId, chips: ['tasty'], text: 'Hot parathas, safe bike parking', suggested: true });
  assert.equal(r1.json.points.points, 25, JSON.stringify(r1.json.points));
  assert.equal(r1.json.points.total, 25);
  // the same stop again (edit): nothing more
  const r2 = await review(a.token, { stopId: s.stopId, rating: 4 });
  assert.equal(r2.json.points.points, 0);
  // another stop, same place, same day: nothing more
  const s2 = await stop(a.token, { minutes: 30 });
  const r3 = await review(a.token, { stopId: s2.stopId });
  assert.equal(r3.json.points.reason, 'ALREADY_TODAY');
  // a stop elsewhere does not prove this place
  const far = await stop(a.token, { lat: 17.5, lng: 78.5, minutes: 30 });
  const r4 = await review(a.token, { placeId: 'osm:node:2', stopId: far.stopId });
  assert.equal(r4.json.points.reason, 'NOT_THERE');
  // a short stop is not a stay
  const short = await stop(a.token, { lat: 17.43, lng: 78.43, minutes: 5 });
  const r5 = await review(a.token, { placeId: 'osm:node:3', lat: 17.43, lng: 78.43, stopId: short.stopId });
  assert.equal(r5.json.points.reason, 'STOP_TOO_SHORT');
  // someone else's stop id earns nothing
  const b = await t.register('Points Bob', 'points.bob@coroute.test');
  const r6 = await review(b.token, { stopId: s.stopId });
  assert.equal(r6.json.points.reason, 'NO_STOP');
  const me = await t.api('GET', '/me/review-points', null, a.token);
  assert.equal(me.json.total, 25);
  assert.equal(me.json.reviews, 1);
  assert.ok(me.json.entries.every((e) => !('userId' in e)));
});

test('daily cap: at most 60 points a day', async () => {
  const a = await t.register('Cap Chitra', 'cap.chitra@coroute.test');
  let total = 0;
  for (let i = 0; i < 4; i++) {
    const lat = 17.6 + i * 0.01;
    const s = await stop(a.token, { lat, lng: 78.6, minutes: 30 });
    const r = await review(a.token, { placeId: `osm:node:cap${i}`, lat, lng: 78.6, stopId: s.stopId, chips: ['tasty'], text: 'Lovely food, quick and clean place', suggested: true });
    total = r.json.points.total;
  }
  assert.equal(total, si.POINTS_DAY_CAP);
});

test('unmapped place: the server picks the cell id; named + cell reviews of one spot merge in suggestions', async () => {
  const a = await t.register('Cell Dev', 'cell.dev@coroute.test');
  const s = await stop(a.token, { lat: 18.0001, lng: 79.0001, minutes: 150 });
  const r = await t.api('POST', '/places/reviews', { placeId: 'cell:1:1', category: 'stay', lat: 18.0001, lng: 79.0001, rating: 5, chips: ['bike_parking'], stopId: s.stopId }, a.token);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  assert.equal(r.json.review.placeId, si.cellOf(18.0001, 79.0001), 'phone-sent cell ignored');
  assert.equal(r.json.review.placeName, 'A stay');
  const b = await t.register('Cell Bina', 'cell.bina@coroute.test');
  await t.api('POST', '/places/reviews', { placeId: 'osm:node:stay9', placeName: 'Hill View Homestay', category: 'stay', lat: 18.0002, lng: 79.0002, rating: 4, chips: ['bike_parking', 'clean'] }, b.token);
  const sug = await t.api('GET', '/places/suggest?lat=17.95&lng=79.0&toLat=18.05&toLng=79.0&kind=stay', null, a.token);
  assert.equal(sug.status, 200, JSON.stringify(sug.json));
  const p = sug.json.places.find((x) => x.name === 'Hill View Homestay');
  assert.ok(p, JSON.stringify(sug.json.places));
  assert.equal(p.count, 2, 'merged by cell');
  assert.equal(p.bikeFriendly, true);
  assert.equal(p.placeId, 'osm:node:stay9', 'the named place id wins');
});

test('suggestions: ranked by stars, riders, recency, bike chips, distance; poor places never; privacy of output', async () => {
  const riders = [];
  for (let i = 0; i < 4; i++) riders.push(await t.register(`Sug Rider ${i}`, `sug.rider${i}@coroute.test`));
  const put = (u, id, name, lat, rating, chips = []) => t.api('POST', '/places/reviews', { placeId: id, placeName: name, category: 'food', lat, lng: 80.0, rating, chips, text: 'Sug test words here' }, u.token);
  // Great dhaba near the route, 4 riders, bike parking
  for (const u of riders) await put(u, 'osm:node:g1', 'Great Dhaba', 19.1, 5, ['bike_parking']);
  // OK cafe, 1 rider
  await put(riders[0], 'osm:node:c1', 'Okay Cafe', 19.2, 4);
  // Poor place, 3 riders agree
  for (const u of riders.slice(0, 3)) await put(u, 'osm:node:p1', 'Bad Place', 19.15, 1);
  // Far away from the route (5 km east)
  await t.api('POST', '/places/reviews', { placeId: 'osm:node:f1', placeName: 'Far Dhaba', category: 'food', lat: 19.12, lng: 80.05, rating: 5 }, riders[1].token);
  const q = await t.api('GET', '/places/suggest?lat=19.0&lng=80.0&toLat=19.3&toLng=80.0&kind=food', null, riders[0].token);
  assert.equal(q.status, 200);
  const names = q.json.places.map((x) => x.name);
  assert.equal(names[0], 'Great Dhaba');
  assert.ok(names.includes('Okay Cafe'));
  assert.ok(!names.includes('Bad Place'), 'riders agree it is poor');
  assert.ok(!names.includes('Far Dhaba'), 'beyond 2 km from the route');
  const json = JSON.stringify(q.json);
  for (const u of riders) { assert.ok(!json.includes(u.user.userId)); assert.ok(!json.includes('Sug Rider')); }
  assert.ok(!/userId|userName|firstName/.test(json));
  // bad requests
  assert.equal((await t.api('GET', '/places/suggest', null, riders[0].token)).status, 400);
  assert.equal((await t.api('GET', '/places/suggest?lat=10&lng=70&toLat=20&toLng=80', null, riders[0].token)).status, 400);
});

test('fuel / break signals need two different riders', async () => {
  const a = await t.register('Sig A', 'sig.a@coroute.test');
  const b = await t.register('Sig B', 'sig.b@coroute.test');
  const s1 = await stop(a.token, { lat: 20.1, lng: 81.0, minutes: 12 });
  await t.api('POST', `/places/stops/${s1.stopId}/reason`, { reason: 'fuel' }, a.token);
  let q = await t.api('GET', '/places/suggest?lat=20.0&lng=81.0&toLat=20.2&toLng=81.0', null, a.token);
  assert.equal(q.json.signals.length, 0, 'one rider: not shown');
  const s2 = await stop(b.token, { lat: 20.1001, lng: 81.0001, minutes: 10 });
  await t.api('POST', `/places/stops/${s2.stopId}/reason`, { reason: 'fuel' }, b.token);
  q = await t.api('GET', '/places/suggest?lat=20.0&lng=81.0&toLat=20.2&toLng=81.0', null, a.token);
  assert.equal(q.json.signals.length, 1);
  assert.equal(q.json.signals[0].kind, 'fuel');
  assert.equal(q.json.signals[0].riders, 2);
});

test('moderation: rude text hidden from others; 3 reports hide; admin hide takes points back, publish returns them', async () => {
  const w = await t.register('Mod Writer', 'mod.writer@coroute.test');
  const s = await stop(w.token, { lat: 21.0, lng: 82.0, minutes: 30 });
  const r = await t.api('POST', '/places/reviews', { placeId: 'osm:node:m1', placeName: 'Mod Dhaba', category: 'food', lat: 21.0, lng: 82.0, rating: 2, text: 'they cheated on the bill, ok tea', stopId: s.stopId }, w.token);
  assert.equal(r.json.review.flagged, true);
  const id = r.json.review.reviewId;
  const reader = await t.register('Mod Reader', 'mod.reader@coroute.test');
  const seen = await t.api('GET', '/places/reviews?placeId=osm:node:m1', null, reader.token);
  assert.equal(seen.json.reviews[0].text, '', 'flagged text not shown to others');
  assert.equal(seen.json.reviews[0].rating, 2);
  // reports
  assert.equal((await t.api('POST', `/places/reviews/${id}/report`, {}, w.token)).status, 400, 'not your own');
  const reps = [];
  for (let i = 0; i < 3; i++) reps.push(await t.register(`Rep ${i}`, `mod.rep${i}@coroute.test`));
  await t.api('POST', `/places/reviews/${id}/report`, {}, reps[0].token);
  const again = await t.api('POST', `/places/reviews/${id}/report`, {}, reps[0].token);
  assert.equal(again.json.already, true, 'one report per rider');
  await t.api('POST', `/places/reviews/${id}/report`, {}, reps[1].token);
  const third = await t.api('POST', `/places/reviews/${id}/report`, {}, reps[2].token);
  assert.equal(third.json.hidden, true);
  // admin
  const admin = await t.register('Stop Admin', 'stopadmin@coroute.test');
  const flagged = await t.api('GET', '/admin/place-reviews?flagged=1', null, admin.token);
  assert.ok(flagged.json.reviews.some((x) => x.reviewId === id && x.reports === 3));
  const before = (await t.api('GET', '/me/review-points', null, w.token)).json.total;
  assert.ok(before > 0);
  // hidden by reports -> admin publishes (points kept), then hides (points go), then publishes (back)
  await t.api('PUT', `/admin/place-reviews/${id}`, { action: 'publish' }, admin.token);
  await t.api('PUT', `/admin/place-reviews/${id}`, { action: 'hide' }, admin.token);
  assert.equal((await t.api('GET', '/me/review-points', null, w.token)).json.total, 0);
  // a resend by the writer does not re-publish a hidden review
  const re = await t.api('POST', '/places/reviews', { placeId: 'osm:node:m1', placeName: 'Mod Dhaba', category: 'food', lat: 21.0, lng: 82.0, rating: 5 }, w.token);
  assert.equal(re.json.review.status, 'HIDDEN');
  await t.api('PUT', `/admin/place-reviews/${id}`, { action: 'publish' }, admin.token);
  assert.equal((await t.api('GET', '/me/review-points', null, w.token)).json.total, before);
  const lb = await t.api('GET', '/admin/review-points', null, admin.token);
  assert.equal(lb.status, 200);
  assert.equal((await t.api('GET', '/admin/review-points', null, w.token)).status, 403);
});

test('account erase removes stops and points', async () => {
  const a = await t.register('Erase Esha', 'erase.esha@coroute.test');
  const s = await stop(a.token, { lat: 22.0, lng: 83.0, minutes: 20 });
  await t.api('POST', `/places/stops/${s.stopId}/reason`, { reason: 'break' }, a.token);
  const user = await t.gw.repo.findUserById(a.user.userId);
  await t.gw.repo.deleteUserCascade(user);
  const left = [...t.soda.collections.get('rider_stops').values(), ...t.soda.collections.get('review_points').values()].filter((x) => x.userId === a.user.userId);
  assert.equal(left.length, 0);
});
