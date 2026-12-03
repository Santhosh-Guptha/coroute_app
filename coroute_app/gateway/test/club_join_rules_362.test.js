'use strict';
/**
 * v3.62 club join conditions (switch clubJoinRules; crews.js validateJoinRules / setJoinRules, crew_routes.js,
 * enforcement in community_routes.js and operator_routes.js /clubs/join). Conditions use verified riding only;
 * medical data, safety history and speed can never be conditions.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const CR = require('../src/crews');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t; let seq = 0;
before(async () => {
  t = await boot();
  await t.gw.featureFlags.set('roadCred', true, { reason: 'test' });
  await t.gw.featureFlags.set('clubJoinRules', true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

const rider = async (name) => { seq++; return t.register(name, `jr${seq}_${Date.now()}@coroute.test`); };
let g = 0;
/** Gives a rider `n` finished solo rides of `km` verified km each. */
async function rides(uid, n, km = 120) {
  for (let i = 0; i < n; i++) {
    g++;
    const gid = `GRP-JR${g}${Date.now()}`;
    const at = Date.now() - (i + 1) * 86400e3;
    await t.gw.convoys.roadCred.onTripFinished({
      meta: { groupId: gid, members: { [uid]: { userId: uid, role: 'LEAD' } }, createdByUserId: uid, startedAtEpochMs: at, endedAtEpochMs: at + 3600e3 },
      perMember: [{ userId: uid, tripDoc: { tripId: `T-${gid}` }, stats: { userId: uid, distanceM: km * 1000, statsSource: 'server', firstFixAt: at, lastFixAt: at + 3600e3 } }],
      events: [],
    });
  }
}

test('validation: only the allowed keys; medical data, safety history, speed and the rider score are impossible', () => {
  const ok = CR.validateJoinRules({ minLevel: 2, minKm: 1000, minRides: 10, badgeIds: ['ghats_explorer', 'sunrise'], leadMinLevel: 4, allowApprovalOverride: false }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS });
  assert.deepEqual(ok, { minLevel: 2, minKm: 1000, minRides: 10, badgeIds: ['ghats_explorer', 'sunrise'], leadMinLevel: 4, allowApprovalOverride: false });
  for (const k of ['medicalId', 'bloodGroup', 'allergies', 'medical', 'sosCount', 'sos', 'crashCount', 'crashes', 'incidents', 'missingRiderAlerts', 'safetyRecord',
    'maxSpeed', 'avgSpeedKmh', 'topSpeed', 'speed', 'riderScore', 'overspeedMinutes', 'emergencyContacts', 'falls']) {
    assert.throws(() => CR.validateJoinRules({ [k]: 1 }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'FORBIDDEN_CONDITION' && e.status === 400, k);
  }
  for (const k of ['age', 'city', 'bikeCc', 'homeArea']) {
    assert.throws(() => CR.validateJoinRules({ [k]: 1 }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'BAD_JOIN_RULE', k);
  }
  assert.throws(() => CR.validateJoinRules({ badgeIds: ['km5000'] }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'BAD_JOIN_RULE', 'epic patches cannot be required');
  assert.throws(() => CR.validateJoinRules({ badgeIds: ['founder'] }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'BAD_JOIN_RULE', 'legendary patches cannot be required');
  assert.throws(() => CR.validateJoinRules({ minLevel: 7 }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'BAD_JOIN_RULE');
  assert.throws(() => CR.validateJoinRules({ minKm: -5 }, { allowedBadgeIds: RC.JOINABLE_BADGE_IDS }), (e) => e.code === 'BAD_JOIN_RULE');
});

test('PUT join-rules: admin and co-admins only; forbidden keys refused over HTTP; switch off = 404', async () => {
  const admin = await rider('Rules Admin');
  const co = await rider('Rules Coadmin');
  const mem = await rider('Rules Member');
  const crew = (await t.api('POST', '/crews', { name: 'Rule Riders', visibility: 'public' }, admin.token)).json.crew;
  for (const x of [co, mem]) assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, x.token)).json.status, 'MEMBER');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}/members/${co.user.username}`, { role: 'CO_ADMIN' }, admin.token)).status, 200);

  const put = await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 500, minRides: 3 }, co.token);
  assert.equal(put.status, 200, JSON.stringify(put.json));
  assert.equal(put.json.rules.minKm, 500);
  assert.equal(put.json.rules.allowApprovalOverride, true);
  assert.deepEqual(put.json.wouldQualify, { qualify: 0, members: 3 });
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 500 }, mem.token)).json.code, 'NOT_CREW_ADMIN');
  for (const body of [{ maxSpeed: 80 }, { sosCount: 0 }, { medicalId: true }, { crashCount: 0 }, { riderScore: 70 }, { bloodGroup: 'O+' }]) {
    const r = await t.api('PUT', `/crews/${crew.crewId}/join-rules`, body, admin.token);
    assert.equal(r.status, 400, JSON.stringify(body));
    assert.equal(r.json.code, 'FORBIDDEN_CONDITION', JSON.stringify(body));
  }
  const stored = await CR.getCrew(t.soda, crew.crewId);
  assert.deepEqual(Object.keys(stored.joinRules).filter((k) => !['updatedAt', 'updatedBy'].includes(k)).sort(), ['allowApprovalOverride', 'minKm', 'minRides']);

  await t.gw.featureFlags.set('clubJoinRules', false, { reason: 'test' });
  try {
    assert.equal((await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 1 }, admin.token)).status, 404);
    assert.equal((await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, admin.token)).status, 404);
    assert.equal((await t.api('POST', `/crews/${crew.crewId}/eligibility/remind`, null, admin.token)).status, 404);
    // rules are kept but not enforced while off
    const walk = await rider('Walk In While Off');
    assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, walk.token)).json.status, 'MEMBER');
  } finally { await t.gw.featureFlags.set('clubJoinRules', true); }
});

test('joining: unmet + approval allowed -> join request; unmet + no approval -> not_eligible with the missing list; met -> in', async () => {
  const admin = await rider('Gate Admin');
  const crew = (await t.api('POST', '/crews', { name: 'Ghat Hoppers', visibility: 'public' }, admin.token)).json.crew;
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 400, minRides: 3, allowApprovalOverride: true }, admin.token)).status, 200);

  const newbie = await rider('Gate Newbie');
  const el = await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, newbie.token);
  assert.equal(el.status, 200, JSON.stringify(el.json));
  assert.equal(el.json.qualifies, false);
  assert.deepEqual(el.json.met.map((x) => [x.key, x.ok]), [['minKm', false], ['minRides', false]]);
  assert.deepEqual(el.json.missing, [{ key: 'minKm', need: 400, have: 0 }, { key: 'minRides', need: 3, have: 0 }]);

  const asked = await t.api('POST', `/communities/${crew.crewId}/join`, null, newbie.token);
  assert.equal(asked.status, 202, JSON.stringify(asked.json));
  assert.equal(asked.json.status, 'REQUESTED');
  assert.equal(asked.json.reason, 'not_eligible');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, newbie.token)).status, 404, 'not a member yet');
  const reqs = await t.api('GET', `/crews/${crew.crewId}/requests`, null, admin.token);
  assert.ok(reqs.json.requests.some((x) => x.username === newbie.user.username));

  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 400, minRides: 3, allowApprovalOverride: false }, admin.token)).status, 200);
  const other = await rider('Gate Other');
  const refused = await t.api('POST', `/communities/${crew.crewId}/join`, null, other.token);
  assert.equal(refused.status, 403);
  assert.equal(refused.json.code, 'not_eligible');
  assert.deepEqual(refused.json.missing.map((x) => x.key), ['minKm', 'minRides']);

  // The admins' approval is the override: approving the waiting request lets the rider in.
  assert.equal((await t.api('POST', `/crews/${crew.crewId}/requests/${newbie.user.username}/approve`, null, admin.token)).json.status, 'APPROVED');

  // Ride enough and join at once; remind me, then qualify.
  await t.api('POST', `/crews/${crew.crewId}/eligibility/remind`, null, other.token);
  assert.equal((await t.soda.query(RC.COLL.reminders, { crewId: crew.crewId }, { limit: 10 })).length, 1);
  await rides(other.user.userId, 4, 120);
  assert.equal((await t.soda.query(RC.COLL.reminders, { crewId: crew.crewId }, { limit: 10 })).length, 0, 'reminder sent and cleared once the rider qualifies');
  const ok = await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, other.token);
  assert.equal(ok.json.qualifies, true);
  assert.deepEqual(ok.json.missing, []);
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, other.token)).json.status, 'MEMBER');
});

test('SOS and crashes never count against a rider asking to join', async () => {
  const admin = await rider('Safe Admin');
  const crew = (await t.api('POST', '/crews', { name: 'Safe Pack', visibility: 'public' }, admin.token)).json.crew;
  await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minRides: 1, allowApprovalOverride: false }, admin.token);
  const r = await rider('Had An Sos');
  const uid = r.user.userId;
  const gid = `GRP-JRSOS${Date.now()}`;
  const at = Date.now() - 86400e3;
  await t.gw.convoys.roadCred.onTripFinished({
    meta: { groupId: gid, members: { [uid]: { userId: uid } }, createdByUserId: uid, startedAtEpochMs: at, endedAtEpochMs: at + 3600e3 },
    perMember: [{ userId: uid, tripDoc: { tripId: `T-${gid}` }, stats: { userId: uid, distanceM: 50000, statsSource: 'server', firstFixAt: at, lastFixAt: at + 3600e3 } }],
    events: [{ userId: uid, type: 'SOS' }, { userId: uid, type: 'POSSIBLE_INCIDENT' }],
  });
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, r.token)).json.qualifies, true);
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, r.token)).json.status, 'MEMBER');
});

test('eligibility numbers are only the asking rider\'s; blocked riders get 404', async () => {
  const admin = await rider('Blocky Admin');
  const crew = (await t.api('POST', '/crews', { name: 'Private Pack', visibility: 'private' }, admin.token)).json.crew;
  await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minLevel: 2 }, admin.token);
  const x = await rider('Looker');
  const v = await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, x.token);
  assert.equal(v.status, 200);
  assert.equal(v.json.member, false);
  assert.deepEqual(v.json.missing, [{ key: 'minLevel', need: 2, have: 1 }]);
  assert.ok(!JSON.stringify(v.json).includes(admin.user.userId));
  const F = require('../src/friends');
  await F.block(t.soda, admin.user.userId, x.user.userId);
  assert.equal(await F.blockedEither(t.soda, admin.user.userId, x.user.userId), true);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/eligibility`, null, x.token)).status, 404);
});

test('joining a club by code follows the same conditions (request or not_eligible)', async () => {
  const owner = await rider('Club Owner');
  const crew = (await t.api('POST', '/crews', { name: 'Code Club', visibility: 'private' }, owner.token)).json.crew;
  const operatorId = `op_${'a1b2c3d4e5f60718'}`;
  const row = await t.soda.findOne('crews', { crewId: crew.crewId });
  await t.soda.replace('crews', row.key, { ...row.value, club: { operatorId, type: 'CLUB' } });
  await t.soda.insert('operators', { operatorId, name: 'Code Club', type: 'CLUB', status: 'APPROVED', ownerId: owner.user.userId, crewId: crew.crewId,
    inviteCode: 'CodeClub01', inviteLinkOn: true, coOrganisers: [], limits: { maxMembers: 50 }, createdAt: Date.now() });
  await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minRides: 2, allowApprovalOverride: true }, owner.token);
  const a = await rider('Code Asker');
  const asked = await t.api('POST', '/clubs/join', { code: 'CodeClub01' }, a.token);
  assert.equal(asked.status, 202, JSON.stringify(asked.json));
  assert.equal(asked.json.status, 'REQUESTED');
  assert.equal(asked.json.reason, 'not_eligible');
  await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minRides: 2, allowApprovalOverride: false }, owner.token);
  const b = await rider('Code Refused');
  const no = await t.api('POST', '/clubs/join', { code: 'CodeClub01' }, b.token);
  assert.equal(no.status, 403);
  assert.equal(no.json.code, 'not_eligible');
  await rides(b.user.userId, 2, 30);
  assert.equal((await t.api('POST', '/clubs/join', { code: 'CodeClub01' }, b.token)).json.status, 'JOINED');
});
