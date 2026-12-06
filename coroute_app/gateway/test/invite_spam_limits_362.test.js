'use strict';
/**
 * v3.62 negative scenarios, part E (29): invite spam. A rider (or a hijacked account / script) floods friend requests,
 * crew invites, club (operator) roster invites and crew ride invites. Each route has a per-rider limiter; this file
 * checks the limit is reached exactly at its documented size, that refused / unknown-target calls count too (a
 * spammer cannot probe names for free), that the 429 is the plain RATE_LIMITED body, that another rider is not
 * limited by the spammer, and that spamming one real target gives that target one notification, not dozens.
 *
 * Limits under test (per rider): friend requests 20 / day (social_routes.js requestLimiter), crew invites 50 / day
 * (crew_routes.js inviteLimiter), club roster invites 300 requests / day (operator_routes.js inviteLimiter), crew ride
 * invites 30 requests / hour (crew_ride_invites.js sendLimiter). Own boot(): the limiters start empty.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'spamadmin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');

let t;
let admin;
const pushes = [];
let seq = 0;

before(async () => {
  t = await boot();
  // One address per token (the register / auth limiter is per IP), as operators_356.test.js does.
  const ips = new Map();
  const call = t.api;
  t.api = (m, p, b, token, hd = {}) => {
    if (!ips.has(token)) ips.set(token, `198.51.${100 + (ips.size >> 8)}.${ips.size % 256}`);
    return call(m, p, b, token, { 'X-Forwarded-For': ips.get(token), ...hd });
  };
  admin = await rider('Spam Test Admin', 'spamadmin@coroute.test');
  t.gw.hub.push = {
    notifyUsers: async (ids, opts) => { pushes.push({ ids, type: opts && opts.type }); return { sent: ids.length }; },
    onSocketEvent: async (userId, payload) => { pushes.push({ ids: [userId], type: payload && payload.type }); return null; },
  };
});
after(async () => { await t.gw.shutdown(); });

async function rider(name, email) {
  seq++;
  const r = await t.api('POST', '/auth/register', {
    name, email: email || `spam${seq}_${Date.now()}@coroute.test`, password: 'Password#123',
    phone: `+9196${String(10000000 + seq).slice(-8)}`, vehicleType: 'Motorcycle', vehicleNo: `KA05SP${String(1000 + seq).slice(-4)}`,
    emergencyContact: '+919000000077', emergencyContactName: 'Family Contact',
  }, null, { 'X-Forwarded-For': `203.0.117.${seq % 250}` });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return r.json;
}
const setFlag = async (id, enabled) => {
  const r = await t.api('PUT', `/admin/features/${id}`, { enabled, reason: 'test' }, admin.token);
  assert.ok(r.status === 200, `flag ${id}: ${r.status} ${JSON.stringify(r.json)}`);
};
const pushesTo = (userId, type) => pushes.filter((p) => p.ids.includes(userId) && (!type || p.type === type)).length;
function assertLimited(res, what) {
  assert.equal(res.status, 429, `${what}: ${res.status} ${JSON.stringify(res.json)}`);
  assert.equal(res.json.code, 'RATE_LIMITED', what);
  assert.equal(typeof res.json.error, 'string');
  assert.ok(!/stack|Error:|at \w+ \(/.test(res.json.error), 'plain words, no stack');
}

test('friend requests: 20 a day; unknown names and repeats count; one target gets one notice; others not limited', async () => {
  const spammer = await rider('Friend Spammer');
  const target = await rider('Friend Target');
  const bystander = await rider('Friend Bystander');
  const before0 = pushesTo(target.user.userId, 'FRIEND_REQUEST');

  // The same real target again and again: one request, one notification (the rest are idempotent).
  let n = 0;
  for (let i = 0; i < 5; i++, n++) {
    const r = await t.api('POST', '/friends/requests', { username: target.user.username }, spammer.token);
    assert.ok([200, 202].includes(r.status), JSON.stringify(r.json));
  }
  // Unknown names (probing): 404, still counted.
  for (let i = 0; n < 20; i++, n++) {
    const r = await t.api('POST', '/friends/requests', { username: `NoSuchRider_${i}q` }, spammer.token);
    assert.equal(r.status, 404);
  }
  assertLimited(await t.api('POST', '/friends/requests', { username: bystander.user.username }, spammer.token), 'friend request 21');
  // Limited calls do nothing: the bystander has no request from the spammer.
  const bList = await t.api('GET', '/friends', null, bystander.token);
  assert.equal((bList.json.incoming || []).filter((x) => x.username === spammer.user.username).length, 0);
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(pushesTo(target.user.userId, 'FRIEND_REQUEST') - before0, 1, 'one notice for the spammed target');
  assert.equal(pushesTo(bystander.user.userId, 'FRIEND_REQUEST'), 0);

  // The limit is per rider: the bystander can still send.
  const ok = await t.api('POST', '/friends/requests', { username: target.user.username }, bystander.token);
  assert.ok([200, 202].includes(ok.status), JSON.stringify(ok.json));
});

test('crew invites: 50 a day per rider; refused (not a friend) and unknown names count; 51st is 429', async () => {
  const spammer = await rider('Crew Spammer');
  const other = await rider('Crew Other Admin');
  const victim = await rider('Crew Victim');
  const c = await t.api('POST', '/crews', { name: 'Spam crew' }, spammer.token);
  assert.equal(c.status, 201, JSON.stringify(c.json));
  const crewId = c.json.crew.crewId;
  const before0 = pushesTo(victim.user.userId, 'CREW_INVITE');
  for (let i = 0; i < 50; i++) {
    const name = i % 2 ? victim.user.username : `NoSuchRider_${i}c`;
    const r = await t.api('POST', `/crews/${crewId}/invites`, { username: name }, spammer.token);
    assert.equal(r.status, 404, `not a friend / unknown answer the same: ${JSON.stringify(r.json)}`);
  }
  assertLimited(await t.api('POST', `/crews/${crewId}/invites`, { username: victim.user.username }, spammer.token), 'crew invite 51');
  // A batch counts as one call but is capped at the batch size.
  assertLimited(await t.api('POST', `/crews/${crewId}/invites`, { usernames: [victim.user.username, 'NoSuchRider_x'] }, spammer.token), 'crew batch after limit');
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(pushesTo(victim.user.userId, 'CREW_INVITE') - before0, 0, 'a stranger is never notified');
  // Another crew admin is not limited by the spammer.
  const c2 = await t.api('POST', '/crews', { name: 'Calm crew' }, other.token);
  const r2 = await t.api('POST', `/crews/${c2.json.crew.crewId}/invites`, { username: victim.user.username }, other.token);
  assert.equal(r2.status, 404, 'answered (not a friend), not limited');
});

test('crew invite batch is capped per call (no 1,000 names in one request)', async () => {
  const spammer = await rider('Crew Batch Spammer');
  const c = await t.api('POST', '/crews', { name: 'Batch crew' }, spammer.token);
  const names = Array.from({ length: 21 }, (_, i) => `NoSuchRider_${i}b`);
  const r = await t.api('POST', `/crews/${c.json.crew.crewId}/invites`, { usernames: names }, spammer.token);
  assert.equal(r.status, 400);
  assert.equal(r.json.code, 'BAD_REQUEST');
});

test('club roster invites: 300 requests a day per club rider, each capped at 50 names; 301st is 429', async () => {
  const owner = await rider('Club Spam Owner');
  const victim = await rider('Club Victim');
  const app = {
    type: 'TOUR_OPERATOR', name: 'Spam Moto Tours', city: 'Hyderabad', email: 'hello@spammoto.example', phone: '+91 98480 54321',
    website: 'spammoto.example', expectedRiders: 40, description: 'Weekend tours with a support van for riders.',
  };
  const ap = await t.api('POST', '/operators/apply', app, owner.token);
  if (ap.status === 403 && ap.json.code === 'FEATURE_OFF') {
    await setFlag('operators', true);
  }
  const ap2 = ap.status === 201 ? ap : await t.api('POST', '/operators/apply', app, owner.token);
  assert.equal(ap2.status, 201, JSON.stringify(ap2.json));
  const opId = ap2.json.application.operatorId;
  const appr = await t.api('POST', `/admin/operators/${opId}/approve`, {
    limits: { maxMembers: 5, maxConcurrentRides: 1, maxRidesPerMonth: 2, maxRidersPerRide: 3, coOrganisers: 1 },
    features: { multiGroupDashboard: true, rosterEmergency: true, attendance: true, rideCalendar: true, broadcast: true, exportReports: false },
    validityDays: 90,
  }, admin.token);
  assert.equal(appr.status, 200, JSON.stringify(appr.json));

  // A real victim first: one invite, one push; repeats are ALREADY_INVITED (no second push).
  const first = await t.api('POST', `/operator/${opId}/roster/invites`, { usernames: [victim.user.username] }, owner.token);
  assert.equal(first.status, 201, JSON.stringify(first.json));
  const pushBase = pushesTo(victim.user.userId, 'CREW_INVITE');
  assert.ok(pushBase >= 1);
  for (let i = 1; i < 300; i++) {
    const body = i % 50 === 0 ? { usernames: [victim.user.username] } : { usernames: [`NoSuchRider_${i}k`] };
    const r = await t.api('POST', `/operator/${opId}/roster/invites`, body, owner.token);
    assert.ok([200, 201].includes(r.status), `${i}: ${r.status} ${JSON.stringify(r.json)}`);
  }
  assertLimited(await t.api('POST', `/operator/${opId}/roster/invites`, { usernames: [victim.user.username] }, owner.token), 'club invite 301');
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(pushesTo(victim.user.userId, 'CREW_INVITE'), pushBase, 'repeated invites never notify the same rider again');
  const many = Array.from({ length: 80 }, (_, i) => `NoSuchRider_${i}m`);
  // Over the limit the size check never runs; the 50-name cap itself is checked through the results of a fresh rider below.
  const owner2 = await rider('Club Spam Owner Two');
  const ap3 = await t.api('POST', '/operators/apply', { ...app, name: 'Second Moto Tours', email: 'hi@second.example' }, owner2.token);
  assert.equal(ap3.status, 201, JSON.stringify(ap3.json));
  const op2 = ap3.json.application.operatorId;
  assert.equal((await t.api('POST', `/admin/operators/${op2}/approve`, { validityDays: 30 }, admin.token)).status, 200);
  const capped = await t.api('POST', `/operator/${op2}/roster/invites`, { usernames: many }, owner2.token);
  assert.equal(capped.status, 200, JSON.stringify(capped.json));
  assert.equal(capped.json.results.length, 50, 'at most 50 names are looked at per request');
});

test('crew ride invites: 30 requests an hour per rider (failed calls count); then 429', async () => {
  await setFlag('crews', true);
  await setFlag('crewRides', true);
  const host = await rider('Ride Invite Spammer');
  const other = await rider('Ride Invite Other');
  const c = await t.api('POST', '/crews', { name: 'Ride spam crew' }, host.token);
  const crewId = c.json.crew.crewId;
  for (let i = 0; i < 30; i++) {
    // No ride of the host's with this id: refused, but the call is counted.
    const r = await t.api('POST', `/crews/${crewId}/ride-invites`, { groupId: `GRP-NOPE${i}`, usernames: ['NoSuchRider_r'] }, host.token);
    assert.ok([403, 404].includes(r.status), `${i}: ${r.status} ${JSON.stringify(r.json)}`);
  }
  assertLimited(await t.api('POST', `/crews/${crewId}/ride-invites`, { groupId: 'GRP-NOPE', usernames: ['NoSuchRider_r'] }, host.token), 'ride invite 31');
  const r2 = await t.api('POST', `/crews/${crewId}/ride-invites`, { groupId: 'GRP-NOPE', usernames: ['NoSuchRider_r'] }, other.token);
  assert.notEqual(r2.status, 429, 'another rider is not limited by the spammer');
});
