'use strict';
/**
 * v3.62 community feed, rider feed, follows, Upcoming trips, Interested, early join and community notices
 * (src/feed_store.js, src/feed_routes.js, src/event_cards.js; canvases CommunityFeed_* / RiderFeed_*).
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'feedadmin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const CR = require('../src/crews');
const FS = require('../src/feed_store');
const EV = require('../src/event_cards');
const { CATALOGUE } = require('../src/push_catalogue');
const { CATALOG } = require('../src/feature_flags');
const { boot } = require('./_helpers');

const DAY = 86400000;
const HOUR = 3600000;
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
let t; let admin; let seq = 0;

before(async () => {
  t = await boot();
  admin = await t.register('Feed Admin', 'feedadmin@coroute.test');
  for (const f of ['crews', 'communityRides', 'clubRidesV2', 'friends', 'communityFeed', 'riderFeed']) await t.gw.featureFlags.set(f, true, { reason: 'test' });
  const cr = t.gw.convoys.clubRides;
  cr.factsOf = async () => ({ level: 3, km: 5000, rides: 20, badges: {}, bikeType: 'adventure', bikeCc: 400 });
  cr.clubLevelOf = async () => 2;
});
after(async () => { await t.gw.shutdown(); });

async function rider(name) { seq++; return t.register(name, `feed${seq}_${Date.now()}@coroute.test`); }
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
async function community(owner, name, visibility = 'public') {
  const res = await t.api('POST', '/crews', { name, description: 'Weekend rides', visibility }, owner.token);
  assert.equal(res.status, 201, JSON.stringify(res.json));
  // Later public rides of this community list at once (its first one was checked).
  await CR.patchCrewDoc(t.soda, res.json.crew.crewId, { clubRidesPublicOkAt: Date.now() });
  return res.json.crew;
}
const MEET = { lat: 17.44, lng: 78.35, name: 'DLF gate 2 parking' };
const rideBody = (extra = {}) => ({
  title: 'Srisailam weekend', meetName: 'Gachibowli area', destName: 'Srisailam', startAt: Date.now() + 5 * DAY,
  rideKind: 'long', audience: 'public', seats: 10, approval: 'ask', waitlist: true, meetPoint: MEET, conditions: {}, ...extra,
});
async function publicRide(owner, crew, extra = {}) {
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody(extra), owner.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  return mk.json.ride;
}
const feed = () => t.gw.convoys.feed;
const sentOf = (type) => feed().sent.filter((x) => x.type === type);
const lineRoute = (n = 240, km = 30) => Array.from({ length: n }, (_, i) => [17.4 + (i / (n - 1)) * (km / 111), 78.35 + (i % 2) * 0.0001]);

// ------------------------------------------------------------------ pure
test('early join rules: 48 h window, at most 60 % of seats, groups, phases and decisions', () => {
  const now = Date.UTC(2026, 11, 6, 6);
  const ok = EV.validateEarlyJoin({ opensAt: now + HOUR, everyoneAt: now + 49 * HOUR, seats: 12, groups: ['followers', 'interested', 'nope'] }, { seatsTotal: 20, startAt: now + 5 * DAY, now });
  assert.deepEqual([ok.on, ok.seats, ok.groups], [true, 12, ['followers', 'interested']]);
  assert.throws(() => EV.validateEarlyJoin({ opensAt: now + HOUR, everyoneAt: now + 50 * HOUR, seats: 5, groups: ['followers'] }, { seatsTotal: 20, now }), (e) => e.code === 'EARLY_JOIN_FIELD' && e.field === 'everyoneAt');
  assert.throws(() => EV.validateEarlyJoin({ opensAt: now + HOUR, everyoneAt: now + 2 * HOUR, seats: 13, groups: ['followers'] }, { seatsTotal: 20, now }), (e) => e.field === 'seats', '60 % of 20 = 12');
  assert.throws(() => EV.validateEarlyJoin({ opensAt: now + HOUR, everyoneAt: now + 2 * HOUR, seats: 2, groups: [] }, { seatsTotal: 20, now }), (e) => e.field === 'groups');
  assert.throws(() => EV.validateEarlyJoin({ opensAt: now - DAY, everyoneAt: now + HOUR, seats: 2, groups: ['members'] }, { seatsTotal: 20, now }), (e) => e.field === 'opensAt');
  assert.deepEqual(EV.validateEarlyJoin({ on: false }, { seatsTotal: 20, now }).on, false, 'the host can turn it off');
  assert.equal(EV.maxEarlySeats(20), 12);
  assert.equal(EV.maxEarlySeats(1), 0);
  assert.equal(EV.earlyPhase(ok, now), 'before');
  assert.equal(EV.earlyPhase(ok, now + 2 * HOUR), 'early');
  assert.equal(EV.earlyPhase(ok, now + 50 * HOUR), 'everyone');
  assert.equal(EV.earlyPhase(null, now), 'none');
  const at = now + 2 * HOUR;
  assert.equal(EV.earlyDecision({ ej: ok, now: at, eligible: true, earlyTaken: 3 }), null);
  assert.equal(EV.earlyDecision({ ej: ok, now: at, eligible: false }).body.code, 'EARLY_JOIN_ONLY');
  assert.equal(EV.earlyDecision({ ej: ok, now: at, eligible: true, earlyTaken: 12 }).body.code, 'EARLY_SEATS_FULL');
  assert.equal(EV.earlyDecision({ ej: ok, now, eligible: true }).body.code, 'EARLY_JOIN_NOT_OPEN');
  assert.equal(EV.earlyDecision({ ej: ok, now: now + 60 * HOUR, eligible: false }), null);
  assert.match(EV.groupWords(['followers', 'interested', 'past_riders']), /followers, interested riders and past riders/);
});

test('EventCard: normalised, unknown fields dropped, filters for date, kind, community, pillion seats, source, distance', () => {
  const now = Date.now();
  const raw = { eventId: 'op_1', title: 'Coorg coffee trail', startAt: now + 10 * DAY, kind: 'long', orgId: 'op_x', pillionSeatsFree: 2, aboutKm: 120, secret: 'x', open: { type: 'operatorTrip', tripId: 'ot_1', bad: { a: 1 } } };
  const c = EV.normaliseCard(raw, 'operator');
  assert.equal(c.source, 'operator');
  assert.equal(c.secret, undefined);
  assert.equal(c.open.bad, undefined);
  assert.equal(EV.normaliseCard({ title: 'x' }, 'community'), null, 'eventId / startAt / open required');
  const d = EV.normaliseCard({ ...raw, eventId: 'crd_1', kind: 'together', pillionSeatsFree: null, aboutKm: 40, startAt: now + 2 * DAY, orgId: 'cr_1' }, 'community');
  const f = (q) => EV.filterCards([c, d], EV.parseFilter(q, now)).map((x) => x.eventId);
  assert.deepEqual(f({}), ['crd_1', 'op_1']);
  assert.deepEqual(f({ kind: 'long' }), ['op_1']);
  assert.deepEqual(f({ pillion: '1' }), ['op_1']);
  assert.deepEqual(f({ source: 'community' }), ['crd_1']);
  assert.deepEqual(f({ crewId: 'cr_1' }), ['crd_1']);
  assert.deepEqual(f({ to: String(now + 5 * DAY) }), ['crd_1']);
  assert.deepEqual(f({ lat: '17.4', lng: '78.4', km: '100' }), ['crd_1']);
  assert.equal(EV.daysOf(now, now + DAY), 2);
  assert.equal(EV.daysOf(now, 0), 1);
});

test('feed rules: text filter, notices, folding, route trimming, who sees what', () => {
  for (const bad of ['call 98765 43210', 'see www.example.com', 'Send advance to book your seat', 'dm @kiranrides', 'kiran@okaxis']) {
    assert.throws(() => FS.feedText(bad, 300, 'Comment'), (e) => e.code === 'FEED_TEXT' || e.code === 'TEXT_NOT_ALLOWED', bad);
  }
  assert.equal(FS.feedText('Dry by noon, gravel at the 3rd bend after 5:30', 300, 'Answer'), 'Dry by noon, gravel at the 3rd bend after 5:30');
  const now = Date.now();
  const n = (kind, follow, capLeft = 3, concerned = false) => FS.noticeAllowed({ kind, follow, capLeft, now, concerned });
  assert.equal(n('post', { level: 'TRIPS' }), false, 'new followers: trips only');
  assert.equal(n('post', { level: 'ALL' }), true);
  assert.equal(n('trip', { level: 'TRIPS' }), true);
  assert.equal(n('trip', { level: 'TRIPS' }, 0), false, 'daily cap');
  assert.equal(n('trip', { level: 'MUTED', mutedUntil: now + DAY }), false);
  assert.equal(n('trip', { level: 'MUTED', mutedUntil: now - 1 }), true, 'an ended mute is back to trips');
  assert.equal(n('change', { level: 'MUTED', mutedUntil: now + DAY }, 0, true), true, 'trip changes are never capped or muted');
  assert.equal(n('change', null, 0, false), false);
  assert.equal(n('seats', null, 3, true), true);
  const posts = Array.from({ length: 5 }, (_, i) => ({ scope: 'crew', crewId: 'cr_a', postId: `p${i}`, at: now - i * 1000 }));
  posts.push({ scope: 'crew', crewId: 'cr_b', postId: 'b1', at: now - 9000, dupOf: 'b0' });
  const folded = FS.foldFeed(posts);
  assert.deepEqual(folded.filter((x) => !x.folded).map((x) => x.postId), ['p0', 'p1', 'p2']);
  assert.deepEqual(folded.filter((x) => x.folded).map((x) => [x.crewId, x.count]), [['cr_a', 2], ['cr_b', 1]]);
  const route = FS.cleanRoute({ points: lineRoute(), title: 'Ananthagiri loop' });
  assert.ok(route.points.length >= 2 && route.points.length <= FS.LIMITS.ROUTE_POINTS_OUT);
  const raw = lineRoute();
  assert.notDeepEqual(route.points[0], raw[0], 'the gateway cuts the ends again');
  assert.throws(() => FS.cleanRoute({ points: lineRoute(10, 0.4) }), (e) => e.code === 'FEED_ROUTE' && e.reason === 'TOO_SHORT');
  assert.throws(() => FS.cleanRoute({ points: [[0, 0], [1, 1]] }), (e) => e.code === 'FEED_ROUTE');
  const p = { state: 'OK', audience: 'followers' };
  assert.equal(FS.canSeeRiderPost(p, { follows: true }), true);
  assert.equal(FS.canSeeRiderPost(p, { friends: true }), true);
  assert.equal(FS.canSeeRiderPost(p, {}), false);
  assert.equal(FS.canSeeRiderPost({ ...p, audience: 'public' }, {}), true);
  assert.equal(FS.canSeeRiderPost({ ...p, audience: 'public' }, { blocked: true }), false);
  assert.equal(FS.canSeeCrewPost({ state: 'OK' }, { publicCrew: false }), false, 'private crews: members only');
  assert.equal(FS.canSeeCrewPost({ state: 'OK' }, { member: true }), true);
});

test('push types and switches are in the catalogues; never in the safety category', () => {
  for (const type of ['COMMUNITY_POST', 'COMMUNITY_TRIP', 'COMMUNITY_TRIP_EARLY', 'COMMUNITY_TRIP_SEATS', 'COMMUNITY_TRIP_CHANGED', 'FEED_COMMENT']) {
    assert.ok(CATALOGUE[type], type);
    assert.equal(CATALOGUE[type].cat, 'community');
    assert.notEqual(CATALOGUE[type].quietExempt, true, 'community notices respect quiet hours');
  }
  for (const id of ['communityFeed', 'riderFeed']) {
    const f = CATALOG.find((x) => x.id === id);
    assert.ok(f && f.defaultOn === true && !f.locked, `${id} on by default`);
  }
});

// ------------------------------------------------------------------ community feed
test('follow, trip post on publish, admin posts, notice levels, daily limits, duplicates, private crews, report, unfollow', async () => {
  const host = await rider('Arjun Kumar');
  const fan = await rider('Meena Rao');
  const stranger = await rider('Sai Teja');
  const crew = await community(host, 'Deccan Riders');
  const C = `/crews/${crew.crewId}`;

  const f0 = await t.api('GET', `${C}/follow`, null, fan.token);
  assert.deepEqual([f0.status, f0.json.canFollow, f0.json.following], [200, true, false]);
  const fol = await t.api('PUT', `${C}/follow`, {}, fan.token);
  assert.deepEqual([fol.status, fol.json.level], [200, 'TRIPS'], 'new follows start at Trips only');

  // A public ride is published: the TRIP post appears and followers on Trips only hear it.
  const ride = await publicRide(host, crew);
  const tp = sentOf('COMMUNITY_TRIP').find((x) => x.data.rideId === ride.rideId);
  assert.ok(tp && tp.userIds.includes(fan.user.userId), JSON.stringify(feed().sent.slice(-3)));
  assert.equal(JSON.stringify(tp).includes('DLF gate'), false, 'never the meet point');
  const fd = await t.api('GET', '/feed/communities', null, fan.token);
  assert.equal(fd.status, 200, JSON.stringify(fd.json));
  const trip = fd.json.items.find((x) => x.kind === 'TRIP');
  assert.ok(trip && trip.event && trip.event.eventId === ride.rideId, JSON.stringify(fd.json.items));
  assert.equal(trip.crew.name, 'Deccan Riders');
  assert.equal(JSON.stringify(fd.json).includes('DLF gate'), false);

  // Admin posts: followers on Trips only are not told; Trips and posts are.
  assert.equal((await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Hello' }, fan.token)).status, 403, 'admins and co-admins only');
  const p1 = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Recce done. Mannanur to the dam is resurfaced.' }, host.token);
  assert.equal(p1.status, 201, JSON.stringify(p1.json));
  assert.equal(p1.json.notified, true);
  assert.equal(sentOf('COMMUNITY_POST').filter((x) => x.data.postId === p1.json.post.postId).length, 0, 'Trips only: no post notice');
  await t.api('PUT', `${C}/follow`, { level: 'ALL' }, fan.token);
  const p2 = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Seats open Friday 8 pm.' }, host.token);
  await new Promise((r) => setTimeout(r, 50));
  assert.ok(sentOf('COMMUNITY_POST').some((x) => x.data.postId === p2.json.post.postId && x.userIds.includes(fan.user.userId)));
  assert.equal((await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Call 98765 43210 to book' }, host.token)).json.code, 'FEED_TEXT');

  // Duplicate within 24 h: refused, then posted quietly and folded for followers.
  const dup = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'seats open friday 8 PM.' }, host.token);
  assert.deepEqual([dup.status, dup.json.code, dup.json.postId], [409, 'DUPLICATE_POST', p2.json.post.postId]);
  const quiet = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'seats open friday 8 PM.', force: true }, host.token);
  assert.deepEqual([quiet.status, quiet.json.notified], [201, false]);
  // Third notified post of the day is the last one with a notice.
  const p3 = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Weather looks fine.' }, host.token);
  assert.deepEqual([p3.json.notified, p3.json.notifiedToday], [true, 3]);
  const p4 = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Fuel stop at Kalwakurthy.' }, host.token);
  assert.equal(p4.json.notified, false, 'at most 3 notified posts a day');
  const fd2 = await t.api('GET', '/feed/communities', null, fan.token);
  assert.ok(fd2.json.items.some((x) => x.folded && x.count >= 1), 'more than 3 posts a day fold into one line');

  // The rider's own cap (lowered to 0) holds every new notice.
  assert.equal((await t.api('PUT', '/me/community-notices', { dailyCap: 9 }, fan.token)).status, 400);
  assert.equal((await t.api('PUT', '/me/community-notices', { dailyCap: 0 }, fan.token)).json.dailyCap, 0);
  const before = sentOf('COMMUNITY_TRIP').length;
  await publicRide(host, crew, { title: 'Nandi sunrise' });
  assert.equal(sentOf('COMMUNITY_TRIP').length, before, 'cap 0: nothing');
  await t.api('PUT', '/me/community-notices', { dailyCap: 3 }, fan.token);
  const mine = await t.api('GET', '/me/follows/communities', null, fan.token);
  assert.deepEqual(mine.json.follows.map((x) => [x.crew.name, x.level]), [['Deccan Riders', 'ALL']]);

  // Mute: nothing in notices for 30 days, posts still in the feed.
  const mute = await t.api('PUT', `${C}/follow`, { level: 'MUTED' }, fan.token);
  assert.ok(mute.json.mutedUntil > Date.now() + 29 * DAY);
  assert.ok((await t.api('GET', '/feed/communities', null, fan.token)).json.items.length > 0);

  // Report a community (paid tour), also unfollow.
  assert.equal((await t.api('POST', `${C}/report`, { reason: 'NOPE' }, stranger.token)).status, 400);
  const rep = await t.api('POST', `${C}/report`, { reason: 'PAID_TOUR', note: 'Post says send 2,000 advance', unfollow: true }, fan.token);
  assert.deepEqual([rep.status, rep.json.unfollowed], [201, true]);
  assert.equal((await t.api('GET', `${C}/follow`, null, fan.token)).json.following, false);
  const q = await t.api('GET', '/admin/feed/reports', null, admin.token);
  assert.ok(q.json.communities.some((x) => x.crewId === crew.crewId && x.reasons.PAID_TOUR === 1));
  assert.equal((await t.api('GET', '/admin/feed/reports', null, fan.token)).status, 403);

  // Going private removes its posts from followers' feeds at once; private crews cannot be followed.
  await t.api('PUT', `${C}/follow`, { level: 'TRIPS' }, stranger.token);
  assert.ok((await t.api('GET', '/feed/communities', null, stranger.token)).json.items.length > 0);
  await CR.patchCrewDoc(t.soda, crew.crewId, { visibility: 'private' });
  assert.equal((await t.api('GET', '/feed/communities', null, stranger.token)).json.items.length, 0);
  assert.equal((await t.api('PUT', `${C}/follow`, {}, stranger.token)).json.code, 'NOT_FOLLOWABLE');
  assert.equal((await t.api('GET', `${C}/posts`, null, stranger.token)).status, 404);
  assert.ok((await t.api('GET', `${C}/posts`, null, host.token)).json.items.length > 0, 'members still see them');
  await CR.patchCrewDoc(t.soda, crew.crewId, { visibility: 'public' });

  // Admin deletes a post.
  assert.equal((await t.api('DELETE', `${C}/posts/${p4.json.post.postId}`, null, host.token)).status, 200);
});

// ------------------------------------------------------------------ events + interest + early join + changes
test('Upcoming trips: list, interest, operator source; early join gate; waitlist from interest; changes told', async () => {
  const host = await rider('Kiran Host');
  const fan = await rider('Vijay Fan');
  const other = await rider('Ravi Other');
  const crew = await community(host, 'Bengaluru Bulls');
  const ride = await publicRide(host, crew, { title: 'Nandi Hills sunrise', seats: 5, rideKind: 'together' });

  const ev = await t.api('GET', '/events', null, other.token);
  assert.equal(ev.status, 200, JSON.stringify(ev.json));
  const card = ev.json.events.find((x) => x.eventId === ride.rideId);
  assert.ok(card, JSON.stringify(ev.json));
  assert.deepEqual([card.source, card.orgName, card.seats, card.left, card.state, card.open.type], ['community', 'Bengaluru Bulls', 5, 5, 'open', 'clubRide']);
  assert.equal(JSON.stringify(ev.json).includes('DLF gate'), false);
  assert.equal(JSON.stringify(ev.json).includes(host.user.userId), false, 'no rider ids on cards');

  const I = `/events/${crew.crewId}/${ride.rideId}/interest`;
  const yes = await t.api('POST', I, { on: true }, fan.token);
  assert.deepEqual([yes.status, yes.json.interestedCount], [200, 1]);
  const mineCard = (await t.api('GET', '/events', null, fan.token)).json.events.find((x) => x.eventId === ride.rideId);
  assert.deepEqual([mineCard.myInterest, mineCard.interestedCount], [true, 1]);
  assert.equal((await t.api('POST', I, { on: false }, other.token)).json.interestedCount, 1);
  assert.equal((await t.api('POST', I, { on: true }, host.token)).status, 409);

  // Operator trips plug in through the registry (agent D) and show in the same list with source operator.
  EV.registerEventSource('operator', async () => [{ eventId: 'op_t1', title: 'Coorg coffee trail', startAt: Date.now() + 9 * DAY, orgName: 'Coorg Moto Trails', open: { type: 'operatorTrip', tripId: 'ot_1' } }]);
  try {
    const all = await t.api('GET', '/events', null, other.token);
    assert.ok(all.json.events.some((x) => x.eventId === 'op_t1' && x.source === 'operator'));
    const ops = await t.api('GET', '/events?source=operator', null, other.token);
    assert.deepEqual(ops.json.events.map((x) => x.source), ['operator']);
    EV.registerEventSource('operator', async () => { throw new Error('down'); });
    assert.equal((await t.api('GET', '/events', null, other.token)).status, 200, 'a broken source never breaks the list');
  } finally { EV.unregisterEventSource('operator'); }

  // Early join: host only, 48 h, 60 %.
  const E = `/crews/${crew.crewId}/rides/${ride.rideId}/early-join`;
  assert.equal((await t.api('PUT', E, { opensAt: Date.now(), everyoneAt: Date.now() + DAY, seats: 2, groups: ['followers'] }, fan.token)).status, 403);
  assert.equal((await t.api('PUT', E, { opensAt: Date.now(), everyoneAt: Date.now() + DAY, seats: 4, groups: ['followers'] }, host.token)).json.field, 'seats', '60 % of 5 = 3');
  const set = await t.api('PUT', E, { opensAt: Date.now(), everyoneAt: Date.now() + DAY, seats: 1, groups: ['followers', 'interested'] }, host.token);
  assert.deepEqual([set.status, set.json.phase], [200, 'early'], JSON.stringify(set.json));
  const g = await t.api('GET', E, null, host.token);
  assert.deepEqual([g.json.maxSeats, g.json.earlyJoin.seats], [3, 1]);

  const A = `/crews/${crew.crewId}/rides/${ride.rideId}/ask`;
  const no = await t.api('POST', A, { ticks: {} }, other.token);
  assert.deepEqual([no.status, no.json.code], [403, 'EARLY_JOIN_ONLY']);
  const ok = await t.api('POST', A, { ticks: {} }, fan.token);
  assert.equal(ok.status, 201, 'interested riders ask early');
  await t.api('PUT', `/crews/${crew.crewId}/follow`, {}, other.token);
  const full = await t.api('POST', A, { ticks: {} }, other.token);
  assert.deepEqual([full.status, full.json.code], [409, 'EARLY_SEATS_FULL'], 'early seats taken');
  const evCard = (await t.api('GET', '/events', null, other.token)).json.events.find((x) => x.eventId === ride.rideId);
  assert.deepEqual([evCard.state, evCard.earlyJoin.phase, evCard.earlyJoin.eligible, evCard.earlyJoin.taken], ['early', 'early', true, 1]);
  // Host turns it off: everyone asks as usual.
  assert.equal((await t.api('PUT', E, { on: false }, host.token)).json.earlyJoin.on, false);
  assert.equal((await t.api('POST', A, { ticks: {} }, other.token)).status, 201);

  // Waitlist from interest: interested riders are offered a freed seat first.
  const set2 = await t.gw.convoys.feed.waitFirst(ride);
  assert.ok(set2.has(fan.user.userId));

  // Postponed: interested riders who have no seat yet are told (COMMUNITY_TRIP_CHANGED); route change tells joined riders too.
  const late = await rider('Late Interested');
  await t.api('POST', I, { on: true }, late.token);
  const moved = await t.api('PATCH', `/crews/${crew.crewId}/rides/${ride.rideId}`, { startAt: ride.startAt + DAY }, host.token);
  const movedOk = moved.status === 200 || (await t.api('PUT', `/crews/${crew.crewId}/rides/${ride.rideId}`, { startAt: ride.startAt + DAY }, host.token)).status === 200;
  assert.ok(movedOk, JSON.stringify(moved.json));
  const ch = sentOf('COMMUNITY_TRIP_CHANGED').find((x) => x.data.rideId === ride.rideId && x.data.change === 'date');
  assert.ok(ch && ch.userIds.includes(late.user.userId), JSON.stringify(sentOf('COMMUNITY_TRIP_CHANGED')));
  assert.equal(ch.userIds.includes(fan.user.userId), false, 'riders with a seat hear CLUB_RIDE_CHANGED instead');
});

test('job: early join opening and seats-low notices go once; past riders are remembered', async () => {
  const host = await rider('Job Host');
  const fol = await rider('Job Follower');
  const crew = await community(host, 'Ghat Road Gang');
  await t.api('PUT', `/crews/${crew.crewId}/follow`, {}, fol.token);
  const ride = await publicRide(host, crew, { title: 'Ananthagiri loop', seats: 6 });
  await t.api('PUT', `/crews/${crew.crewId}/rides/${ride.rideId}/early-join`, { opensAt: Date.now(), everyoneAt: Date.now() + DAY, seats: 3, groups: ['followers'] }, host.token);
  const r1 = await feed().tick();
  assert.ok(r1.early >= 1, JSON.stringify(r1));
  assert.ok(sentOf('COMMUNITY_TRIP_EARLY').some((x) => x.data.rideId === ride.rideId && x.userIds.includes(fol.user.userId)));
  const r2 = await feed().tick();
  assert.equal(r2.early, 0, 'once');
  await FS.addPastRider(t.soda, crew.crewId, fol.user.userId);
  assert.equal(await FS.isPastRider(t.soda, crew.crewId, fol.user.userId), true);
});

// ------------------------------------------------------------------ rider feed
test('rider feed: ride post with hidden ends, audience, follows, likes, comments, reports, saved routes, photos, blocks', async () => {
  const me = await rider('Meena Kumari');
  const friend = await rider('Priya Nair');
  const fanR = await rider('Kiran Shah');
  const stranger = await rider('Some Stranger');
  await befriend(me, friend);

  assert.equal((await t.api('POST', '/feed/rider-posts', { kind: 'QUESTION', text: 'Call me on 98765 43210' }, me.token)).json.code, 'FEED_TEXT');
  const up = await fetch(`${t.base}/feed/photos`, { method: 'POST', headers: { Authorization: `Bearer ${me.token}`, 'Content-Type': 'image/png' }, body: PNG });
  const photo = await up.json();
  assert.equal(up.status, 201, JSON.stringify(photo));
  const strangerUp = await fetch(`${t.base}/feed/photos`, { method: 'POST', headers: { Authorization: `Bearer ${stranger.token}`, 'Content-Type': 'image/png' }, body: PNG });
  const sp = await strangerUp.json();
  assert.equal((await t.api('POST', '/feed/rider-posts', { kind: 'PHOTOS', photoIds: [sp.photoId] }, me.token)).json.code, 'PHOTO_NOT_FOUND', 'only my own photos');

  const post = await t.api('POST', '/feed/rider-posts', { kind: 'RIDE', text: 'Sunrise loop to Ananthagiri.', route: { points: lineRoute(), title: 'Ananthagiri loop', durationMin: 250 }, photoIds: [photo.photoId] }, me.token);
  assert.equal(post.status, 201, JSON.stringify(post.json));
  const pid = post.json.post.postId;
  assert.equal(post.json.post.audience, 'followers', 'default: followers + friends');
  assert.equal(post.json.post.author.name, 'Meena');
  assert.equal(JSON.stringify(post.json).includes(me.user.username), false, 'never a username label');

  const ff = await t.api('GET', '/feed/riders', null, friend.token);
  assert.ok(ff.json.items.some((x) => x.postId === pid), 'friends see it');
  assert.equal((await t.api('GET', '/feed/riders', null, stranger.token)).json.items.some((x) => x.postId === pid), false);
  assert.equal((await t.api('GET', `/feed/posts/${pid}`, null, stranger.token)).status, 404);
  const img = await fetch(`${t.base}/feed/photos/${photo.photoId}`, { headers: { Authorization: `Bearer ${friend.token}` } });
  assert.equal(img.status, 200);
  assert.equal((await fetch(`${t.base}/feed/photos/${photo.photoId}`, { headers: { Authorization: `Bearer ${stranger.token}` } })).status, 404, 'photos follow the post audience');
  assert.equal((await fetch(`${t.base}/feed/photos/${sp.photoId}`, { headers: { Authorization: `Bearer ${me.token}` } })).status, 404, 'an unposted photo: only its owner');

  // Rider follow: not a friend request; the follower now sees followers-only posts.
  assert.equal((await t.api('PUT', `/riders/id/${me.user.userId}/follow`, null, me.token)).json.code, 'FOLLOW_SELF');
  const fo = await t.api('PUT', `/riders/id/${me.user.userId}/follow`, null, fanR.token);
  assert.deepEqual([fo.status, fo.json.followers], [200, 1]);
  assert.ok((await t.api('GET', '/feed/riders', null, fanR.token)).json.items.some((x) => x.postId === pid));
  assert.equal((await t.api('GET', `/riders/id/${me.user.userId}/follow`, null, fanR.token)).json.following, true);

  // Public post: anyone can see it on the profile.
  const pub = await t.api('POST', '/feed/rider-posts', { kind: 'QUESTION', text: 'How is the Srisailam ghat after the rain?', audience: 'public' }, me.token);
  const prof = await t.api('GET', `/riders/id/${me.user.userId}/posts`, null, stranger.token);
  assert.deepEqual(prof.json.items.map((x) => x.postId), [pub.json.post.postId]);
  assert.equal((await t.api('POST', '/feed/rider-posts', { kind: 'QUESTION', text: 'How is the Srisailam ghat after the rain?' }, me.token)).json.code, 'DUPLICATE_POST');

  // Likes and comments (answers), filtered; the post's rider can delete; report hides after 3.
  assert.equal((await t.api('POST', `/feed/posts/${pid}/like`, { on: true }, friend.token)).json.likeCount, 1);
  assert.equal((await t.api('POST', `/feed/posts/${pid}/like`, { on: true }, friend.token)).json.likeCount, 1, 'one like per rider');
  assert.equal((await t.api('POST', `/feed/posts/${pid}/comments`, { text: 'see www.example.com' }, friend.token)).json.code, 'FEED_TEXT');
  const c1 = await t.api('POST', `/feed/posts/${pid}/comments`, { text: 'Was the view point open this early?' }, friend.token);
  assert.equal(c1.status, 201);
  assert.ok(sentOf('FEED_COMMENT').some((x) => x.userIds.includes(me.user.userId) && x.title === 'Priya commented on your post'));
  const ans = await t.api('POST', `/feed/posts/${pub.json.post.postId}/comments`, { text: 'Dry by noon, gravel at the 3rd bend.' }, stranger.token);
  assert.equal(ans.status, 201);
  assert.ok(sentOf('FEED_COMMENT').some((x) => x.title === 'Some answered your question'));
  const cl = await t.api('GET', `/feed/posts/${pid}/comments`, null, me.token);
  assert.deepEqual(cl.json.comments.map((x) => [x.author.name, x.canDelete]), [['Priya', true]]);
  assert.equal((await t.api('DELETE', `/feed/posts/${pid}/comments/${c1.json.comment.commentId}`, null, fanR.token)).status, 403);
  assert.equal((await t.api('DELETE', `/feed/posts/${pid}/comments/${c1.json.comment.commentId}`, null, me.token)).status, 200);

  // Save the route ("Ride this route") and read it back.
  assert.equal((await t.api('POST', `/feed/posts/${pid}/save`, null, fanR.token)).json.saved, true);
  const saved = await t.api('GET', '/me/saved-routes', null, fanR.token);
  assert.deepEqual(saved.json.routes.map((x) => [x.title, x.byName]), [['Ananthagiri loop', 'Meena']]);
  const rt = await t.api('GET', `/feed/posts/${pid}/route`, null, fanR.token);
  assert.ok(rt.json.route.points.length >= 2);

  // A minor reported: hidden at once from everyone but the rider.
  assert.equal((await t.api('POST', `/feed/posts/${pid}/report`, { reason: 'MINOR' }, me.token)).status, 409, 'not my own post');
  assert.equal((await t.api('POST', `/feed/posts/${pid}/report`, { reason: 'MINOR' }, fanR.token)).status, 201);
  assert.equal((await t.api('GET', `/feed/posts/${pid}`, null, friend.token)).status, 404);
  assert.equal((await t.api('GET', '/me/saved-routes', null, fanR.token)).json.routes.length, 0, 'a hidden post leaves no saved copy');
  assert.ok((await t.api('GET', '/admin/feed/reports', null, admin.token)).json.posts.some((x) => x.postId === pid && x.hiddenFor === 'MINOR'));
  assert.equal((await t.api('POST', `/admin/feed/posts/${pid}/review`, { action: 'restore' }, admin.token)).status, 200);
  assert.equal((await t.api('GET', `/feed/posts/${pid}`, null, friend.token)).status, 200);

  // Blocks both ways hide posts, comments and follows.
  await F.block(t.soda, me.user.userId, friend.user.userId);
  assert.equal((await t.api('GET', '/feed/riders', null, friend.token)).json.items.some((x) => x.postId === pid), false);
  assert.equal((await t.api('GET', `/riders/id/${me.user.userId}/follow`, null, friend.token)).status, 404);
  await F.unblock(t.soda, me.user.userId, friend.user.userId);

  // Delete the post: its photos, likes, comments and saves go with it.
  assert.equal((await t.api('DELETE', `/feed/rider-posts/${pid}`, null, me.token)).status, 200);
  assert.equal((await fetch(`${t.base}/feed/photos/${photo.photoId}`, { headers: { Authorization: `Bearer ${me.token}` } })).status, 404);
});

test('account erase removes follows, posts, comments, likes, saves, photos and notice settings', async () => {
  const a = await rider('Erase Me');
  const b = await rider('Keep Me');
  const crew = await community(b, 'Night Owls');
  await t.api('PUT', `/crews/${crew.crewId}/follow`, {}, a.token);
  await t.api('PUT', `/riders/id/${b.user.userId}/follow`, null, a.token);
  await t.api('PUT', '/me/community-notices', { dailyCap: 1 }, a.token);
  const bp = await t.api('POST', '/feed/rider-posts', { kind: 'QUESTION', text: 'Any fuel after Mannanur?', audience: 'public' }, b.token);
  await t.api('POST', `/feed/posts/${bp.json.post.postId}/comments`, { text: 'Yes, one pump at the checkpost.' }, a.token);
  await t.api('POST', `/feed/posts/${bp.json.post.postId}/like`, { on: true }, a.token);
  await t.api('POST', '/feed/rider-posts', { kind: 'QUESTION', text: 'Is the dam road open?' }, a.token);
  assert.equal((await t.api('DELETE', '/me', { currentPassword: 'Password#123' }, a.token)).status, 200);
  for (const [coll, filter] of [[FS.COLL.follows, { userId: a.user.userId }], [FS.COLL.riderFollows, { followerId: a.user.userId }], [FS.COLL.posts, { authorId: a.user.userId }], [FS.COLL.comments, { userId: a.user.userId }], [FS.COLL.likes, { userId: a.user.userId }], [FS.COLL.noticePrefs, { userId: a.user.userId }]]) {
    assert.equal((await t.soda.query(coll, filter, { limit: 10 })).length, 0, coll);
  }
  const p = await FS.getPost(t.soda, bp.json.post.postId);
  assert.deepEqual([p.likeCount, p.commentCount], [0, 0], 'counters re-counted');
});

test('switches off: 404 and the early join gate does nothing (today\'s behaviour)', async () => {
  await t.gw.featureFlags.set('communityFeed', false, { reason: 'test' });
  await t.gw.featureFlags.set('riderFeed', false, { reason: 'test' });
  try {
    const x = await rider('Off Rider');
    assert.equal((await t.api('GET', '/feed/communities', null, x.token)).status, 404);
    assert.equal((await t.api('GET', '/feed/riders', null, x.token)).status, 404);
    assert.equal((await t.api('GET', '/events', null, x.token)).status, 404);
    assert.equal(await feed().askGate({ crewId: 'cr_x' }, { earlyJoin: { on: true, opensAt: Date.now() + DAY, everyoneAt: Date.now() + 2 * DAY, seats: 1, groups: ['followers'] } }, 'u'), null);
    assert.equal(await feed().waitFirst({ rideId: 'crd_x' }), null);
  } finally {
    await t.gw.featureFlags.set('communityFeed', true, { reason: 'test' });
    await t.gw.featureFlags.set('riderFeed', true, { reason: 'test' });
  }
});

test('web admin page: "Feed reports" is served, uses the admin API and draws no personal data', async () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const html = await (await fetch(`${t.origin}/admin`)).text();
  const m = html.match(/\/admin\/feed_reports\.js\?v=[0-9a-f]{10}/);
  assert.ok(m, 'script listed with its hash');
  assert.equal((await fetch(t.origin + m[0])).status, 200);
  assert.match(html, /href="#\/feedreports" data-section="feedreports"/, 'menu entry');
  const src = fs.readFileSync(path.join(__dirname, '..', 'public', 'admin', 'feed_reports.js'), 'utf8');
  assert.match(src, /\/admin\/feed\/reports/);
  assert.match(src, /\/admin\/feed\/posts\/' \+ encodeURIComponent\(x\.postId\) \+ '\/review/);
  assert.match(src, /CR\.sections\.feedreports\s*=/);
  for (const bad of ['authorId', 'userId', 'username', 'email', 'phone', '.note', 'innerHTML', 'lat', 'lng']) assert.equal(src.includes(bad), false, bad);
});

test('comments on community posts: same text filter; the community admin can delete; private crew posts stay hidden', async () => {
  const host = await rider('Kavya Commenthost');
  const fan = await rider('Divya Commentfan');
  const outsider = await rider('Rohan Commentout');
  const crew = await community(host, 'Comment Ghat Riders');
  const C = `/crews/${crew.crewId}`;
  await t.api('PUT', `${C}/follow`, {}, fan.token);
  const p = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Recce on Sunday, regroup at the toll.' }, host.token);
  assert.equal(p.status, 201, JSON.stringify(p.json));
  const pid = p.json.post.postId;
  assert.equal((await t.api('POST', `/feed/posts/${pid}/comments`, { text: 'call 98765 43210' }, fan.token)).json.code, 'FEED_TEXT');
  const c1 = await t.api('POST', `/feed/posts/${pid}/comments`, { text: 'Is the toll road dry now?' }, fan.token);
  assert.equal(c1.status, 201, JSON.stringify(c1.json));
  assert.ok(feed().sent.some((x) => x.type === 'FEED_COMMENT' && x.data.postId === pid && x.userIds.includes(host.user.userId)));
  const list = await t.api('GET', `/feed/posts/${pid}/comments`, null, host.token);
  assert.deepEqual(list.json.comments.map((x) => [x.author.name, x.canDelete]), [['Divya', true]]);
  assert.equal((await t.api('DELETE', `/feed/posts/${pid}/comments/${c1.json.comment.commentId}`, null, outsider.token)).status, 403);
  await CR.patchCrewDoc(t.soda, crew.crewId, { visibility: 'private' });
  assert.equal((await t.api('GET', `/feed/posts/${pid}/comments`, null, outsider.token)).status, 404);
  await CR.patchCrewDoc(t.soda, crew.crewId, { visibility: 'public' });
  assert.equal((await t.api('DELETE', `/feed/posts/${pid}/comments/${c1.json.comment.commentId}`, null, host.token)).status, 200);
});

test('admin: comments hidden after 3 reports are listed (no writer, no reporters) and can be restored or removed', async () => {
  const host = await rider('Nikhil Hiddenhost');
  const writer = await rider('Sunil Hiddenwriter');
  const crew = await community(host, 'Hidden Comment Riders');
  const C = `/crews/${crew.crewId}`;
  const p = await t.api('POST', `${C}/posts`, { kind: 'UPDATE', text: 'Night ride plan for the weekend, regroup at the fuel stop.' }, host.token);
  assert.equal(p.status, 201, JSON.stringify(p.json));
  const pid = p.json.post.postId;
  const add = async (text) => (await t.api('POST', `/feed/posts/${pid}/comments`, { text }, writer.token)).json.comment.commentId;
  const c1 = await add('Count me in for the night ride.');
  const c2 = await add('Is the ghat section lit at night?');
  const reporters = [];
  for (let i = 0; i < 3; i++) reporters.push(await rider(`Hidden Reporter ${i}`));
  for (const cid of [c1, c2]) {
    for (const [i, r] of reporters.entries()) {
      const rep = await t.api('POST', `/feed/posts/${pid}/comments/${cid}/report`, { reason: i === 0 ? 'SPAM' : 'HATE' }, r.token);
      assert.equal(rep.status, 201, JSON.stringify(rep.json));
    }
  }
  assert.equal((await t.api('GET', `/feed/posts/${pid}/comments`, null, host.token)).json.comments.length, 0, 'hidden after 3 reports');
  assert.equal((await t.api('GET', '/admin/feed/reports', null, host.token)).status, 403);
  const list = await t.api('GET', '/admin/feed/reports', null, admin.token);
  assert.equal(list.status, 200, JSON.stringify(list.json));
  const mine = list.json.comments.filter((x) => [c1, c2].includes(x.commentId));
  assert.equal(mine.length, 2);
  const one = mine.find((x) => x.commentId === c1);
  assert.equal(one.text, 'Count me in for the night ride.');
  assert.equal(one.postId, pid);
  assert.equal(one.reportCount, 3);
  assert.deepEqual(one.reasons, { SPAM: 1, HATE: 2 });
  assert.ok(one.hiddenAt > 0);
  const raw = JSON.stringify(list.json.comments);
  for (const id of [writer.user.userId, ...reporters.map((r) => r.user.userId)]) assert.ok(!raw.includes(id), 'no writer or reporter ids');
  assert.ok(!/userId|authorId|username|Sunil|Hidden Reporter/.test(raw), raw);
  // Restore: back under the post, reports cleared (one new report does not hide it again).
  assert.equal((await t.api('POST', `/admin/feed/comments/${c1}/review`, { action: 'nope' }, admin.token)).json.code, 'BAD_ACTION');
  assert.equal((await t.api('POST', `/admin/feed/comments/${c1}/review`, { action: 'restore' }, admin.token)).status, 200);
  assert.deepEqual((await t.api('GET', `/feed/posts/${pid}/comments`, null, host.token)).json.comments.map((x) => x.text), ['Count me in for the night ride.']);
  assert.equal((await t.api('POST', `/feed/posts/${pid}/comments/${c1}/report`, { reason: 'SPAM' }, reporters[0].token)).status, 201);
  assert.equal((await t.api('GET', `/feed/posts/${pid}/comments`, null, host.token)).json.comments.length, 1);
  assert.equal((await FS.getPost(t.soda, pid)).commentCount, 1);
  // Remove: gone, and off the admin list.
  assert.equal((await t.api('POST', `/admin/feed/comments/${c2}/review`, { action: 'remove' }, admin.token)).status, 200);
  assert.equal(await FS.getComment(t.soda, c2), null);
  const after = await t.api('GET', '/admin/feed/reports', null, admin.token);
  assert.ok(!after.json.comments.some((x) => [c1, c2].includes(x.commentId)));
  assert.equal((await t.api('POST', `/admin/feed/comments/${c2}/review`, { action: 'remove' }, admin.token)).status, 404);
  // The page wires the comment review.
  const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'public', 'admin', 'feed_reports.js'), 'utf8');
  assert.match(src, /\/admin\/feed\/comments\/' \+ encodeURIComponent\(x\.commentId\) \+ '\/review/);
});
