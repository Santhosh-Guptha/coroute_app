'use strict';
/**
 * v3.62 community-hosted rides (src/crew_ride_hosting.js) and pillion seats before the ride (src/crew_ride_pillions.js):
 * who can host (admins by default, members with an admin check, members), only admins pick Public, the crew check
 * hides a member's ride until published, PAID_TOUR reports; pillion seats: offer, visibility ("who can ask", blocks),
 * 18+ self-confirmation, the bike's rider says yes, the pillion counts toward people (never bikes) and joins the ride,
 * exact pickup only after a yes and only to the pair and the host, cancellation told at once, host Pillions tab and
 * removal, no phone numbers in notes, the switches, push types and pure rules.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'commride.admin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const RR = require('../src/club_rides');
const PS = require('../src/crew_ride_pillions');
const HO = require('../src/crew_ride_hosting');
const { CATALOGUE } = require('../src/push_catalogue');
const { CATALOG } = require('../src/feature_flags');
const { boot } = require('./_helpers');

const DAY = 86400000;
let t; let seq = 0;
const facts = new Map();

before(async () => {
  t = await boot();
  await t.register('Comm Ride Admin', 'commride.admin@coroute.test');
  for (const f of ['crews', 'communityRides', 'clubRidesV2', 'friends', 'communityRidesV2', 'pillionSeatsV2']) await t.gw.featureFlags.set(f, true, { reason: 'test' });
  const cr = t.gw.convoys.clubRides;
  cr.factsOf = async (uid) => ({ level: 1, km: 0, rides: 0, badges: {}, bikeType: '', bikeCc: 0, ...(facts.get(uid) || {}) });
  cr.clubLevelOf = async () => 2;
});
after(async () => { await t.gw.shutdown(); });

async function rider(name) { seq++; return t.register(name, `commride${seq}_${Date.now()}@coroute.test`); }
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
async function crewOf(owner, name, extra = {}) {
  const res = await t.api('POST', '/crews', { name, description: 'Friends who ride', ...extra }, owner.token);
  assert.equal(res.status, 201, JSON.stringify(res.json));
  return res.json.crew;
}
async function join(crew, owner, who) {
  await t.api('POST', `/communities/${crew.crewId}/join`, null, who.token);
  await t.api('POST', `/crews/${crew.crewId}/requests/${who.user.username}/approve`, null, owner.token);
}
const rideBody = (extra = {}) => ({ title: 'Ananthagiri sunrise loop', meetName: 'Lingampally area', destName: 'Ananthagiri', startAt: Date.now() + 3 * DAY, rideKind: 'together', audience: 'members', seats: 4, approval: 'auto', waitlist: true, ...extra });

// ------------------------------------------------------------------ pure
test('pure: people cap, seat counts, who can ask, no-show reminder, kudos cap, offer text rules', () => {
  assert.equal(RR.peopleMaxOf({ seats: 12, pillionSeats: false, peopleMax: 16 }), 12, 'pillion seats off: bikes only');
  assert.equal(RR.peopleMaxOf({ seats: 12, pillionSeats: true, peopleMax: 16 }), 16);
  assert.equal(RR.peopleMaxOf({ seats: 12, pillionSeats: true }), 24, 'unset: at most 2 per bike');
  assert.throws(() => RR.validateClubBlock({ seats: 10, pillionSeats: true, peopleMax: 25 }), (e) => e.field === 'peopleMax');
  assert.equal(RR.validateClubBlock({ seats: 10, pillionSeats: true, peopleMax: 14 }).peopleMax, 14);
  const c = PS.seatCounts({ club: { seats: 12, taken: 5, pillionsIn: 1, pillionSeats: true, peopleMax: 16 }, riders: 6, offers: ['a', 'b', 'c'], yesPairs: [{ riderId: 'a' }], looking: ['x'] });
  assert.deepEqual([c.riders, c.seatsFree, c.riding, c.looking], [6, 2, 1, 1]);
  const full = PS.seatCounts({ club: { seats: 4, taken: 4, pillionsIn: 2, pillionSeats: true, peopleMax: 6 }, riders: 5, offers: ['a', 'b'], yesPairs: [] });
  assert.equal(full.seatsFree, 0, 'free seats stop showing when people is reached');
  assert.equal(PS.seatVisible('ride', { canSeeRide: true }), true);
  assert.equal(PS.seatVisible('friends_crews', { canSeeRide: true }), false);
  assert.equal(PS.seatVisible('friends_crews', { canSeeRide: true, crewMates: true }), true);
  assert.equal(PS.seatVisible('ridden_with', { canSeeRide: true, riddenWith: true }), true);
  assert.equal(PS.seatVisible('ride', { canSeeRide: true, blocked: true }), false, 'blocks hide seats');
  const now = Date.now();
  assert.equal(PS.needsReminder([now - 10 * DAY], now), false);
  assert.equal(PS.needsReminder([now - 10 * DAY, now - 80 * DAY], now), true);
  assert.equal(PS.needsReminder([now - 10 * DAY, now - 95 * DAY], now), false, 'only the last 90 days');
  assert.equal(PS.kudosLeft([now - 1000, now - 2000], now), 1);
  assert.equal(PS.kudosLeft([now - 1000, now - 2000, now - 3000], now), 0, 'max 3 a day');
  assert.throws(() => PS.validateOffer({ note: 'call 98765 43210' }), (e) => e.code === 'CLUB_RIDE_TEXT');
  assert.throws(() => PS.validateOffer({ pickupArea: 'GPay me the share' }), (e) => e.code === 'CLUB_RIDE_TEXT');
  assert.equal(PS.validateOffer({ who: 'women' }).who, 'ride', 'women-only is not offered yet');
  assert.ok(RR.REPORT_REASONS.includes('PAID_TOUR'));
  assert.equal(HO.hostedByOf({}), 'managers', 'admins host by default');
});

test('catalogues: push types and switches (default on)', () => {
  for (const type of ['CREW_RIDE_TO_CHECK', 'PILLION_ASK', 'PILLION_ANSWER', 'PILLION_CANCELLED', 'PILLION_LOOKING', 'PILLION_REMINDER', 'RIDE_BUDDY']) assert.ok(CATALOGUE[type], type);
  for (const id of ['communityRidesV2', 'pillionSeatsV2', 'pillionPeerCheck']) {
    const f = CATALOG.find((x) => x.id === id);
    assert.ok(f && f.defaultOn === true && !f.locked, id);
  }
});

// ------------------------------------------------------------------ community rides
test('who can host: admins by default; members with an admin check; the ride is hidden until published; only admins pick Public', async () => {
  const admin = await rider('Arjun Kumar');
  const member = await rider('Sai Teja');
  const other = await rider('Meena Rao');
  const crew = await crewOf(admin, 'Ghat Road Gang');
  await join(crew, admin, member);
  await join(crew, admin, other);

  const before = await t.api('GET', `/crews/${crew.crewId}/rides`, null, member.token);
  assert.equal(before.json.canHost, false);
  assert.equal(before.json.kind, 'crew');
  assert.equal((await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody(), member.token)).status, 403, 'default: admins only');
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/ride-settings`, { hostedBy: 'members' }, member.token)).status, 403);
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/ride-settings`, { hostedBy: 'anyone' }, admin.token)).status, 400);
  const set = await t.api('PUT', `/crews/${crew.crewId}/ride-settings`, { hostedBy: 'members_checked' }, admin.token);
  assert.equal(set.status, 200, JSON.stringify(set.json));
  assert.equal(set.json.hostedBy, 'members_checked');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/ride-settings`, null, member.token)).json.needsCheck, true);

  const pub = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ audience: 'public' }), member.token);
  assert.equal(pub.status, 403);
  assert.equal(pub.json.code, 'PUBLIC_ADMINS_ONLY');

  const sent0 = t.gw.convoys.clubRides.sent.length;
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ title: 'Osman Sagar chai loop' }), member.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const rideId = mk.json.ride.rideId;
  assert.equal(mk.json.ride.crewCheck, 'PENDING');
  assert.ok(t.gw.convoys.clubRides.sent.slice(sent0).some((p) => p.type === 'CREW_RIDE_TO_CHECK' && p.userIds.includes(admin.user.userId)));
  const P = `/crews/${crew.crewId}/rides/${rideId}`;
  assert.equal((await t.api('GET', P, null, other.token)).status, 404, 'waiting for an admin: other members do not see it');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/rides`, null, other.token)).json.rides.some((r) => r.rideId === rideId), false);
  const asHost = await t.api('GET', P, null, member.token);
  assert.equal(asHost.json.ride.crewCheck.state, 'PENDING');
  assert.equal(asHost.json.ride.community.kind, 'crew');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/rides`, null, admin.token)).json.rides.find((r) => r.rideId === rideId).crewCheck, 'PENDING');

  // Ask for a change, the member edits, it goes back to the admins; then publish.
  assert.equal((await t.api('POST', `${P}/crew-check`, { approve: true }, member.token)).status, 403);
  const ch = await t.api('POST', `${P}/crew-check`, { approve: false, note: 'Add the regroup point please' }, admin.token);
  assert.equal(ch.json.state, 'CHANGES');
  const ed = await t.api('PATCH', P.replace(/\/$/, ''), { notes: 'Regroup at the dam' }, member.token);
  assert.equal(ed.status, 200, JSON.stringify(ed.json));
  assert.equal((await t.api('GET', P, null, member.token)).json.ride.crewCheck.state, 'PENDING');
  const ok = await t.api('POST', `${P}/crew-check`, { approve: true }, admin.token);
  assert.equal(ok.json.state, 'OK');
  assert.equal((await t.api('GET', P, null, other.token)).status, 200, 'published: the crew sees it');

  // "Any member": straight up.
  await t.api('PUT', `/crews/${crew.crewId}/ride-settings`, { hostedBy: 'members' }, admin.token);
  const mk2 = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ title: 'Vikarabad forest run' }), member.token);
  assert.equal(mk2.status, 201);
  assert.equal(mk2.json.ride.crewCheck, undefined);

  // Report reason "This is a paid tour".
  const rep = await t.api('POST', `${P}/report`, { reason: 'PAID_TOUR', note: 'asks a fee' }, other.token);
  assert.equal(rep.status, 201, JSON.stringify(rep.json));
});

test('switch communityRidesV2 off: today\'s rule (members never host)', async () => {
  const admin = await rider('Prakash Nair');
  const member = await rider('Lokesh Babu');
  const crew = await crewOf(admin, 'Weekend Pack');
  await join(crew, admin, member);
  await t.api('PUT', `/crews/${crew.crewId}/ride-settings`, { hostedBy: 'members' }, admin.token);
  await t.gw.featureFlags.set('communityRidesV2', false, { reason: 'test' });
  try {
    assert.equal((await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody(), member.token)).status, 403);
    assert.equal((await t.api('GET', `/crews/${crew.crewId}/ride-settings`, null, admin.token)).status, 404);
  } finally { await t.gw.featureFlags.set('communityRidesV2', true, { reason: 'test' }); }
});

// ------------------------------------------------------------------ pillion seats
test('pillion seats: offer, visibility, 18+, the rider says yes, people (not bikes), exact pickup only for the pair and the host, cancel told at once', async () => {
  const host = await rider('Ravi Kumar');
  const kiran = await rider('Kiran Sharma');
  const divya = await rider('Divya Reddy');
  const sai = await rider('Sainath Teja');
  const crew = await crewOf(host, 'Ananthagiri Gang');
  for (const x of [kiran, divya, sai]) await join(crew, host, x);
  facts.set(kiran.user.userId, { level: 3, km: 6313, bikeType: 'adventure' });

  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ seats: 3, peopleMax: 4, pillionSeats: true }), host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const P = `/crews/${crew.crewId}/rides/${mk.json.ride.rideId}`;
  assert.equal((await t.api('POST', `${P}/ask`, { ticks: {} }, kiran.token)).json.status, 'IN');

  // Offer: an 18+ confirmation is needed; a phone number in the note is refused.
  assert.equal((await t.api('PUT', `${P}/seats/mine`, { mode: 'offer', offer: { helmet: 'spare' } }, kiran.token)).json.code, 'ADULT_NEEDED');
  assert.equal((await t.api('PUT', `${P}/seats/mine`, { mode: 'offer', adult: true, offer: { note: 'ping 98765 43210' } }, kiran.token)).status, 400);
  const off = await t.api('PUT', `${P}/seats/mine`, { mode: 'offer', adult: true, offer: { helmet: 'spare', gear: ['jacket', 'gloves'], pickupArea: 'Kondapur area', pickupPoint: { lat: 17.46, lng: 78.36, name: 'Kondapur metro pillar 1102' }, pickupTime: '5:00 am', who: 'ride', note: 'Small backpack only.' } }, kiran.token);
  assert.equal(off.status, 200, JSON.stringify(off.json));

  const dv = await t.api('GET', `${P}/seats`, null, divya.token);
  assert.equal(dv.status, 200, JSON.stringify(dv.json));
  assert.equal(dv.json.counts.seatsFree, 1);
  assert.equal(dv.json.free.length, 1);
  assert.equal(dv.json.free[0].name, 'Kiran', 'short name');
  assert.equal(dv.json.free[0].pickupArea, 'Kondapur area');
  assert.equal(JSON.stringify(dv.json).includes('pillar 1102'), false, 'area only before a yes');
  assert.equal(dv.json.free[0].levelName, 'Pack rider');

  const ask0 = await t.api('POST', `${P}/seats/${kiran.user.userId}/ask`, { ticks: { medical: true, contact: true, gear: true } }, divya.token);
  assert.equal(ask0.json.code, 'ADULT_NEEDED');
  const ask = await t.api('POST', `${P}/seats/${kiran.user.userId}/ask`, { ticks: { adult: true, medical: true, contact: true, gear: true }, helmet: 'spare', note: 'First time on a ghat road.' }, divya.token);
  assert.equal(ask.status, 201, JSON.stringify(ask.json));
  assert.equal((await t.api('POST', `${P}/seats/${kiran.user.userId}/ask`, { ticks: { adult: true } }, divya.token)).json.code, 'ASK_OPEN', 'one open ask per ride');
  assert.ok(t.gw.convoys.crewRidePillions.sent.some((p) => p.type === 'PILLION_ASK' && p.userIds.includes(kiran.user.userId)));
  assert.equal((await t.api('POST', `${P}/seats/decide`, { pairId: ask.json.pairId, yes: true }, divya.token)).status, 403, 'the bike\'s rider decides');

  const yes = await t.api('POST', `${P}/seats/decide`, { pairId: ask.json.pairId, yes: true }, kiran.token);
  assert.equal(yes.status, 200, JSON.stringify(yes.json));
  const signup = await RR.signupOf(t.soda, mk.json.ride.rideId, divya.user.userId);
  assert.deepEqual([signup.status, signup.seat], ['IN', 'pillion']);
  const ride = await RR.freshRide(t.soda, mk.json.ride.rideId);
  assert.deepEqual([ride.club.taken, ride.club.pillionsIn], [1, 1], 'a pillion counts toward people, never the bikes');

  const dv2 = await t.api('GET', `${P}/seats`, null, divya.token);
  assert.equal(dv2.json.me.pairs[0].status, 'YES');
  assert.equal(dv2.json.me.pairs[0].pickupPoint.name, 'Kondapur metro pillar 1102', 'the pair sees the exact pickup');
  const sv = await t.api('GET', `${P}/seats`, null, sai.token);
  assert.equal(JSON.stringify(sv.json).includes('pillar 1102'), false, 'nobody else does');
  assert.equal(sv.json.free.length, 0, 'the seat is taken');
  const page = await t.api('GET', P, null, sai.token);
  assert.equal(page.json.ride.seatsLine.riding, 1);
  const hostTab = await t.api('GET', `${P}/pillions`, null, host.token);
  assert.equal(hostTab.status, 200);
  assert.equal(hostTab.json.pairs[0].pickupPoint.name, 'Kondapur metro pillar 1102', 'the host sees every pair');
  assert.equal((await t.api('GET', `${P}/pillions`, null, sai.token)).status, 404);

  // Sai looks for a seat; nobody has a free one now. People cap: 1 bike + 1 pillion of 4.
  const lk = await t.api('POST', `${P}/seats/looking`, { on: true, area: 'Miyapur', gear: ['helmet', 'jacket'] }, sai.token);
  assert.equal(lk.status, 200, JSON.stringify(lk.json));

  // Kiran leaves: Divya is told at once, still on the ride.
  const n0 = t.gw.convoys.crewRidePillions.sent.length;
  assert.equal((await t.api('POST', `${P}/leave`, null, kiran.token)).status, 200);
  assert.ok(t.gw.convoys.crewRidePillions.sent.slice(n0).some((p) => p.type === 'PILLION_CANCELLED' && p.userIds.includes(divya.user.userId)));
  assert.equal((await RR.signupOf(t.soda, mk.json.ride.rideId, divya.user.userId)).status, 'IN');
  assert.equal((await t.api('GET', `${P}/seats`, null, divya.token)).json.me.pairs.find((p) => p.status === 'YES'), undefined);
});

test('pillion seats: "friends and crew mates" hides a seat from others; a block hides it; host removes a pair; rider offers to someone looking', async () => {
  const host = await rider('Bharat Joshi');
  const vikram = await rider('Vikram Patel');
  const friend = await rider('Rohit Mehta');
  const stranger = await rider('Some Stranger');
  const crew = await crewOf(host, 'Deccan Friends', { visibility: 'public' });
  await join(crew, host, vikram);
  await befriend(vikram, friend);
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ audience: 'public', seats: 4, pillionSeats: true }), host.token);
  assert.equal(mk.status, 201, JSON.stringify(mk.json));
  const P = `/crews/${crew.crewId}/rides/${mk.json.ride.rideId}`;
  // Public rides wait for the review; members and friends of members see it meanwhile. Approve it for the test.
  await RR.patchRide(t.soda, mk.json.ride.rideId, (cur) => ({ ...cur, review: { state: 'APPROVED' } }));
  await t.api('POST', `${P}/ask`, { ticks: {} }, vikram.token);
  await t.api('PUT', `${P}/seats/mine`, { mode: 'offer', adult: true, offer: { who: 'friends_crews', pickupArea: 'Lingampally area' } }, vikram.token);

  assert.equal((await t.api('GET', `${P}/seats`, null, friend.token)).json.free.length, 1);
  assert.equal((await t.api('GET', `${P}/seats`, null, stranger.token)).json.free.length, 0, 'friends and crew mates only');
  assert.equal((await t.api('POST', `${P}/seats/${vikram.user.userId}/ask`, { ticks: { adult: true } }, stranger.token)).json.code, 'SEAT_TAKEN');

  // The stranger looks for a seat; Vikram may not offer (his "who" excludes them); his friend asks instead.
  await t.api('POST', `${P}/seats/looking`, { on: true, area: 'Miyapur' }, stranger.token);
  assert.equal((await t.api('POST', `${P}/seats/offer/${stranger.user.userId}`, null, vikram.token)).json.code, 'NOT_LOOKING');
  const ask = await t.api('POST', `${P}/seats/${vikram.user.userId}/ask`, { ticks: { adult: true } }, friend.token);
  assert.equal(ask.status, 201, JSON.stringify(ask.json));
  await t.api('POST', `${P}/seats/decide`, { pairId: ask.json.pairId, yes: true, adult: true }, vikram.token);
  const rm = await t.api('POST', `${P}/seats/remove`, { pairId: ask.json.pairId }, host.token);
  assert.equal(rm.json.status, 'REMOVED');

  // A block hides the seat both ways.
  await F.block(t.soda, vikram.user.userId, friend.user.userId).catch(async () => { await t.api('POST', `/friends/${friend.user.username}/block`, null, vikram.token); });
  assert.equal((await t.api('GET', `${P}/seats`, null, friend.token)).json.free.length, 0);
});

test('switch pillionSeatsV2 off: the seat routes answer 404; ride pillion switch off refuses offers', async () => {
  const host = await rider('Meena R');
  const r1 = await rider('Arun B');
  const crew = await crewOf(host, 'Chai Riders');
  await join(crew, host, r1);
  const mk = await t.api('POST', `/crews/${crew.crewId}/rides`, rideBody({ pillionSeats: false }), host.token);
  const P = `/crews/${crew.crewId}/rides/${mk.json.ride.rideId}`;
  await t.api('POST', `${P}/ask`, { ticks: {} }, r1.token);
  assert.equal((await t.api('PUT', `${P}/seats/mine`, { mode: 'offer', adult: true }, r1.token)).json.code, 'PILLIONS_OFF');
  await t.gw.featureFlags.set('pillionSeatsV2', false, { reason: 'test' });
  try {
    assert.equal((await t.api('GET', `${P}/seats`, null, r1.token)).status, 404);
  } finally { await t.gw.featureFlags.set('pillionSeatsV2', true, { reason: 'test' }); }
});
