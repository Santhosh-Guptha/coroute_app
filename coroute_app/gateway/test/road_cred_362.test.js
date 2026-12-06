'use strict';
/**
 * v3.62 road cred (src/road_cred.js, src/road_cred_routes.js; contract docs/design/v3.62_redesign/CONTRACT_v3.62.md).
 * Pins the hard rules: levels per the tables and never down, speed is never an input, SOS / crashes never lower
 * anything (and still earn the finish points), ride rewards are idempotent, caps hold, mystery patches carry no name,
 * switch off = 404.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t; let seq = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const rider = async (name) => { seq++; return t.register(name, `rc${seq}_${Date.now()}@coroute.test`); };
const flags = (id, on) => t.gw.featureFlags.set(id, on, { reason: 'test' });
const rc = () => t.gw.convoys.roadCred;
let gseq = 0;

/** A finished ride as TimelineEngine.finishTrip hands it to the hook. */
function ride({ riders, km = 120, startedAt = Date.parse('2026-11-14T03:00:00Z'), lead = null, sweep = null, events = [], dest = true, allArrived = true, tripDay = 1, extraStats = {}, groupId = null }) {
  gseq++;
  const gid = groupId || `GRP-RC${gseq}${Date.now()}`;
  const members = {};
  const arrivals = {};
  for (const uid of riders) {
    members[uid] = { userId: uid, role: uid === lead ? 'LEAD' : uid === sweep ? 'SWEEPER' : 'PACK' };
    if (allArrived) arrivals[uid] = { arrivedAt: startedAt + 3 * 3600e3 };
  }
  const meta = {
    groupId: gid, name: 'Sunday loop', members, createdByUserId: riders[0], tripOwnerUserId: riders[0], tripDay,
    startedAtEpochMs: startedAt, endedAtEpochMs: startedAt + 4 * 3600e3,
    ...(dest ? { destinationLat: 17.1, destinationLng: 78.2, destinationArrivals: arrivals, destinationAllReachedAt: allArrived ? startedAt + 3 * 3600e3 : 0 } : {}),
  };
  const perMember = riders.map((uid) => ({
    userId: uid, analysis: { points: [{}, {}] }, tripDoc: { tripId: `TRIP-${gid}-${uid}` },
    stats: { userId: uid, distanceM: km * 1000, statsSource: 'server', firstFixAt: startedAt, lastFixAt: startedAt + 4 * 3600e3, ...extraStats },
  }));
  return { meta, perMember, events };
}

const ledgerOf = async (uid) => (await t.soda.query(RC.COLL.ledger, { userId: uid }, { limit: 1000 })).map((x) => x.value);

test('levels follow the contract tables, each level needs the ones below, and never go down', () => {
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, {}), 1);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 500, rides: 5 }), 2);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 499, rides: 50 }), 1);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 2000, rides: 5, groupRides: 20 }), 3);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 2000, rides: 4, groupRides: 20 }), 1, 'level 3 also needs level 2');
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 5000, rides: 50, groupRides: 20, ledOrSwept: 5 }), 4);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 15000, rides: 50, groupRides: 20, ledOrSwept: 5, multiDay: 3 }), 5);
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 15000, rides: 49, groupRides: 20, ledOrSwept: 5, multiDay: 3 }), 3, 'level 5 also needs level 4');
  assert.equal(RC.computeLevel(RC.RIDER_LEVELS, { km: 40000, rides: 150, groupRides: 20, ledOrSwept: 25, multiDay: 3 }), 6);
  // never down
  const v = RC.riderLevel({ km: 0 }, 4);
  assert.equal(v.n, 4);
  assert.equal(v.name, 'Road captain');
  assert.deepEqual(v.next.needs.map((x) => x.key).sort(), ['groupRides', 'km', 'ledOrSwept', 'multiDay', 'rides']);
  // clubs: all-home share needed from level 2
  assert.equal(RC.computeLevel(RC.CLUB_LEVELS, { groupRides: 10, allHomeRate: 0.9 }), 2);
  assert.equal(RC.computeLevel(RC.CLUB_LEVELS, { groupRides: 10, allHomeRate: 0.89 }), 1);
  assert.equal(RC.computeLevel(RC.CLUB_LEVELS, { groupRides: 50, km: 10000, allHomeRate: 1 }), 3);
  assert.equal(RC.computeLevel(RC.CLUB_LEVELS, { groupRides: 1000, km: 500000, multiDay: 5, allHomeRate: 0.95 }), 6);
  assert.equal(RC.clubLevel({ groupRides: 0 }, 3).n, 3, 'club levels never go down either');
});

test('speed is never an input: ride facts, counters and points ignore every speed field; the source reads none', () => {
  const base = ride({ riders: ['u1', 'u2'], lead: 'u1' });
  const fast = ride({ riders: ['u1', 'u2'], lead: 'u1', groupId: base.meta.groupId, extraStats: { avgKmh: 140, maxKmh: 190, movingMs: 3600e3 },
    events: [{ userId: 'u1', type: 'OVERSPEED', data: { limitKmh: 80, maxKmh: 190 }, durationMs: 600000 }] });
  fast.meta.speedLimitKmh = 80;
  const a = RC.rideFactsOf({ meta: base.meta, pm: base.perMember[0], events: base.events, finishers: 2 });
  const b = RC.rideFactsOf({ meta: fast.meta, pm: fast.perMember[0], events: fast.events, finishers: 2 });
  assert.deepEqual(a, b);
  assert.deepEqual(RC.countersOf([a]), RC.countersOf([b]));
  const src = fs.readFileSync(path.join(__dirname, '..', 'src', 'road_cred.js'), 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, '');
  assert.doesNotMatch(src, /kmh|OVERSPEED|movingMs|\.speed|speedLimit/i, 'road_cred.js code reads no speed field');
  for (const k of Object.keys(RC.countersOf([]))) assert.doesNotMatch(k, /speed|kmh|fast/i, k);
});

test('switch off: every road cred route answers 404', async () => {
  await flags('roadCred', false);
  const a = await rider('Off Rider');
  for (const [m, p, body] of [['GET', '/me/road-cred'], ['GET', '/me/road-cred/history'], ['PUT', '/me/road-cred/pins', { badgeIds: [] }],
    ['PUT', '/me/road-cred/equip', {}], ['POST', '/me/road-cred/reveal/sunrise'], ['GET', '/me/challenges'], ['POST', '/me/challenges/sunrise_3/join'],
    ['PUT', '/me/road-cred/privacy', { level: 'me' }], [`GET`, `/riders/${a.user.username}/card`]]) {
    const r = await t.api(m, p, body || null, a.token);
    assert.equal(r.status, 404, `${m} ${p}`);
    assert.equal(r.json.code, 'FEATURE_OFF');
  }
  const crew = (await t.api('POST', '/crews', { name: 'Off Pack', visibility: 'public' }, a.token)).json.crew;
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/leaderboard`, null, a.token)).status, 404);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, a.token)).status, 404);
});

test('ride rewards are idempotent per (rider, ride, reason); a rebuilt report never counts twice', async () => {
  await flags('roadCred', true);
  const a = await rider('Idem Lead');
  const b = await rider('Idem Pack');
  const r = ride({ riders: [a.user.userId, b.user.userId], lead: a.user.userId, sweep: b.user.userId });
  await rc().onTripFinished(r);
  const first = await ledgerOf(a.user.userId);
  const docA = await rc().riderDoc(a.user.userId);
  await rc().onTripFinished(r);
  await rc().onTripFinished(r);
  assert.deepEqual((await ledgerOf(a.user.userId)).map((e) => e.idemKey).sort(), first.map((e) => e.idemKey).sort());
  assert.deepEqual((await rc().riderDoc(a.user.userId)).counters, docA.counters);
  assert.equal(docA.rp, first.reduce((s, e) => s + e.delta, 0));
  const reasons = first.map((e) => e.reason).sort();
  assert.deepEqual(reasons, ['full_pack', 'hosted', 'pack_together', 'ride_finished']);
  assert.ok(first.every((e) => e.rideId === r.meta.groupId && !('userId' in { username: e.username })));
  assert.equal(docA.counters.rides, 1);
  assert.equal(docA.counters.km, 120);
  assert.equal(docA.counters.groupRides, 1);
  assert.equal(docA.counters.ledOrSwept, 1);
  const docB = await rc().riderDoc(b.user.userId);
  assert.equal(docB.counters.swept, 1);
  // A solo ride's creator is never counted as leading.
  const solo = ride({ riders: [a.user.userId], lead: a.user.userId });
  await rc().onTripFinished(solo);
  const after = await rc().riderDoc(a.user.userId);
  assert.equal(after.counters.rides, 2);
  assert.equal(after.counters.ledOrSwept, 1);
});

test('SOS or a crash never lowers anything: same points and counters, the ride still earns its finish points', async () => {
  const a = await rider('Calm One');
  const b = await rider('Calm Two');
  const c = await rider('Sos One');
  const d = await rider('Sos Two');
  const plain = ride({ riders: [a.user.userId, b.user.userId], lead: a.user.userId });
  const sos = ride({ riders: [c.user.userId, d.user.userId], lead: c.user.userId, events: [
    { userId: c.user.userId, type: 'SOS', data: { status: 'CONFIRMED_ACCIDENT' } },
    { userId: d.user.userId, type: 'POSSIBLE_INCIDENT' }, { userId: c.user.userId, type: 'INCIDENT_CHECK' },
    { userId: d.user.userId, type: 'SEPARATED', durationMs: 600000 },
  ] });
  await rc().onTripFinished(plain);
  await rc().onTripFinished(sos);
  const pa = await rc().riderDoc(a.user.userId);
  const pc = await rc().riderDoc(c.user.userId);
  assert.equal(pc.rp, pa.rp, 'same road points');
  assert.deepEqual(pc.counters, pa.counters, 'same counters');
  assert.ok((await ledgerOf(c.user.userId)).some((e) => e.reason === 'ride_finished' && e.delta === 50));
  assert.equal((await rc().riderDoc(d.user.userId)).rp, (await rc().riderDoc(b.user.userId)).rp);
  // Club all-home share: SOS / crash rides are left out of both sides; an incomplete ride without SOS counts.
  const cc = RC.clubCountersOf([
    { group: true, km: 100, allHome: true, safetyEvent: false },
    { group: true, km: 100, allHome: false, safetyEvent: true },
    { group: true, km: 100, allHome: false, safetyEvent: true },
  ]);
  assert.equal(cc.allHomeRate, 1);
  assert.equal(cc.groupRides, 3, 'SOS rides still count as club group rides');
  assert.equal(RC.hadSafetyEvent(sos.events), true);
  // levelHigh is kept even when nothing new comes in
  await rc()._mutate(c.user.userId, (x) => { x.levelHigh = 3; return x; });
  await rc().onTripFinished(ride({ riders: [c.user.userId], events: [{ userId: c.user.userId, type: 'SOS' }] }));
  assert.equal((await rc().refreshRider(c.user.userId)).levelHigh, 3);
});

test('caps hold: helpful votes 10 a day, 300 a day for reviews, kudos and helpful votes together', async () => {
  const a = await rider('Capped');
  const uid = a.user.userId;
  let got = 0;
  for (let i = 0; i < 15; i++) if (await rc().award(uid, 'review_helpful', { ref: `h${i}` })) got++;
  assert.equal(got, 10, 'review_helpful max 10 a day');
  let kudos = 0;
  for (let i = 0; i < 5; i++) if (await rc().award(uid, 'kudos_received', { ref: `k${i}` })) kudos++;
  assert.equal(kudos, 3, 'kudos max 3 a day per receiver');
  for (let i = 0; i < 40; i++) await rc().award(uid, 'review', { ref: `r${i}` });
  const today = (await ledgerOf(uid)).filter((e) => RC.CAP_GROUP.has(e.reason));
  assert.equal(today.reduce((s, e) => s + e.delta, 0), 300, 'daily cap of 300 RP');
  // ride points are not inside the review cap
  assert.ok(await rc().award(uid, 'ride_finished', { rideId: 'GRP-CAPRIDE' }));
  // pure helper
  assert.equal(RC.capDelta('review', 10, [{ reason: 'review', delta: 295 }]), 5);
  assert.equal(RC.capDelta('ride_finished', 50, [{ reason: 'review', delta: 300 }]), 50);
});

test('patches: epic / legendary not yet earned carry no name; earned once, kept; pins at most 3 and earned only', async () => {
  const list = RC.badgeList({ km: 100 }, {}, []);
  for (const x of list) {
    if (['epic', 'legendary'].includes(x.tier)) assert.equal(x.name, undefined, x.id);
    else assert.equal(typeof x.name, 'string');
    assert.ok(x.hint && x.tier);
  }
  const counts = RC.BADGES.reduce((m, x) => ({ ...m, [x.tier]: (m[x.tier] || 0) + 1 }), {});
  assert.ok(RC.BADGES.length >= 20 && counts.common && counts.rare && counts.epic && counts.legendary);
  assert.ok(RC.JOINABLE_BADGE_IDS.every((id) => ['common', 'rare'].includes(RC.BADGE_BY_ID.get(id).tier)));
  const earned = RC.badgeList({ km: 5000 }, { km5000: { earnedAt: 1 } }, ['km5000']).find((x) => x.id === 'km5000');
  assert.equal(earned.name, 'Five thousand');
  assert.equal(earned.pinned, true);

  const a = await rider('Patch Rider');
  await rc().onTripFinished(ride({ riders: [a.user.userId], km: 150, startedAt: Date.parse('2026-11-14T00:30:00Z') /* 6:00 IST */ }));
  const me = await t.api('GET', '/me/road-cred', null, a.token);
  assert.equal(me.status, 200, JSON.stringify(me.json));
  const got = me.json.badges.filter((x) => x.state === 'earned').map((x) => x.id).sort();
  assert.deepEqual(got, ['km100_ride', 'sunrise']);
  assert.ok(me.json.badges.filter((x) => x.state !== 'earned' && ['epic', 'legendary'].includes(x.tier)).every((x) => !('name' in x)));
  assert.deepEqual(Object.keys(me.json).sort(), ['awards', 'badges', 'counters', 'equipped', 'friendsSee', 'level', 'ok', 'privacy', 'roadPoints', 'streakWeeks', 'unlocks']);
  assert.equal(me.json.level.n, 1);
  assert.ok(me.json.level.next.needs.find((x) => x.key === 'km'));
  assert.equal((await t.api('PUT', '/me/road-cred/pins', { badgeIds: ['sunrise', 'km100_ride', 'km300_ride'] }, a.token)).json.code, 'NOT_EARNED');
  assert.equal((await t.api('PUT', '/me/road-cred/pins', { badgeIds: ['a', 'b', 'c', 'd'] }, a.token)).json.code, 'TOO_MANY_PINS');
  assert.deepEqual((await t.api('PUT', '/me/road-cred/pins', { badgeIds: ['sunrise'] }, a.token)).json.pins, ['sunrise']);
  assert.equal((await t.api('POST', '/me/road-cred/reveal/km5000', null, a.token)).status, 404);
  assert.equal((await t.api('POST', '/me/road-cred/reveal/sunrise', null, a.token)).json.badge.revealSeen, true);
  // unlocks: level 1 cannot wear the level-4 frame
  assert.equal((await t.api('PUT', '/me/road-cred/equip', { profileFrame: 'silver' }, a.token)).json.code, 'NOT_UNLOCKED');
  assert.equal((await t.api('PUT', '/me/road-cred/equip', { stampInk: 'teal' }, a.token)).json.equipped.stampInk, 'teal');
  assert.equal((await t.api('PUT', '/me/road-cred/equip', { speedo: 'red' }, a.token)).status, 400);
  // history grouped by ride
  const h = await t.api('GET', '/me/road-cred/history', null, a.token);
  assert.equal(h.json.groups[0].entries[0].reason, 'ride_finished');
  assert.ok(h.json.groups.every((g) => !JSON.stringify(g).includes(a.user.userId)), 'no userId in the history');
});

test('awards: Sweeper of the month = most club rides swept that month; a tie goes to whoever got there first', () => {
  const m = '2026-11';
  const rides = [
    { group: true, month: m, endedAt: 1, sweptBy: ['bob'], riders: ['amy', 'bob'], hostId: 'amy' },
    { group: true, month: m, endedAt: 2, sweptBy: ['amy'], riders: ['amy', 'bob'], hostId: 'amy' },
    { group: true, month: m, endedAt: 3, sweptBy: ['amy'], riders: ['amy', 'bob', 'cat'], hostId: 'bob' },
    { group: true, month: m, endedAt: 4, sweptBy: ['bob'], riders: ['amy', 'bob'], hostId: 'bob' },
    { group: true, month: '2026-10', endedAt: 0, sweptBy: ['cat', 'cat'], riders: ['cat'] },
  ];
  const aw = RC.awardsOf(rides, m);
  const sweeper = aw.find((x) => x.id === 'sweeper_of_month');
  assert.equal(sweeper.userId, 'amy', 'amy reached 2 sweeps at t=3, bob at t=4');
  assert.equal(sweeper.count, 2);
  assert.equal(aw.find((x) => x.id === 'pack_host_of_month').userId, 'amy');
});

test('club ride feeds the club: counters, level, leaderboard and challenges through the routes', async () => {
  const a = await rider('Club Host');
  const b = await rider('Club Mate');
  const crew = (await t.api('POST', '/crews', { name: 'Deccan Test Riders', visibility: 'public' }, a.token)).json.crew;
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, b.token)).json.status, 'MEMBER');
  const r = ride({ riders: [a.user.userId, b.user.userId], lead: a.user.userId, sweep: b.user.userId, startedAt: Date.now() - 5 * 3600e3 });
  r.meta.crewId = crew.crewId;
  await rc().onTripFinished(r);
  assert.ok((await ledgerOf(b.user.userId)).some((e) => e.reason === 'club_ride'));
  const v = await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, b.token);
  assert.equal(v.status, 200, JSON.stringify(v.json));
  assert.equal(v.json.counters.groupRides, 1);
  assert.equal(v.json.counters.km, 240);
  assert.equal(v.json.level.n, 1);
  assert.ok(v.json.awards.some((x) => x.id === 'sweeper_of_month' && x.rider.username === b.user.username));
  const lb = await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=week`, null, b.token);
  assert.equal(lb.status, 200);
  assert.equal(lb.json.members.length, 2);
  assert.ok(lb.json.members.every((m) => typeof m.username === 'string' && !('userId' in m)));
  const outsider = await rider('Not In Club');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/leaderboard`, null, outsider.token)).status, 404);
  const ch = await t.api('GET', '/me/challenges', null, b.token);
  assert.ok(ch.json.challenges.some((c) => c.id === 'club_all_home_20' && c.crewId === crew.crewId && c.progress.done === 1));
  assert.equal((await t.api('POST', '/me/challenges/nope/join', null, b.token)).status, 404);
  const j = await t.api('POST', '/me/challenges/group_4/join', null, b.token);
  assert.ok(j.json.challenges.find((c) => c.id === 'group_4').joined);
});

test('ride hook is wired after the rider score and never throws into the ride path', async () => {
  const src = fs.readFileSync(path.join(__dirname, '..', 'src', 'timeline.js'), 'utf8');
  assert.match(src, /riderScore\.onTripFinished[\s\S]{0,400}roadCred\.onTripFinished/);
  assert.ok(t.gw.convoys.roadCred instanceof RC.RoadCred);
  // a broken repo read inside the hook is swallowed
  const broken = new RC.RoadCred({ soda: t.soda, repo: { findUserById: async () => { throw new Error('db down'); } }, flagsOf: () => t.gw.featureFlags, logger: { warn() {} } });
  await broken.onTripFinished(ride({ riders: ['u_x'] }));
  await broken.onTripFinished({ meta: null, perMember: null, events: null });
});

// v3.62 QA (QA5 #6): the club page named "qa_private" as Sweeper of the month to another member although that rider
// keeps patches and awards to themselves. Hidden riders are not named; the others show their display name.
test('club awards: a rider who hides patches is not named to other members; display name otherwise', async () => {
  const a = await rider('QA Captain');
  const b = await rider('QA Private');
  const crew = (await t.api('POST', '/crews', { name: 'Award Privacy Riders', visibility: 'public' }, a.token)).json.crew;
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, b.token)).json.status, 'MEMBER');
  const r = ride({ riders: [a.user.userId, b.user.userId], lead: a.user.userId, sweep: b.user.userId, startedAt: Date.now() - 5 * 3600e3 });
  r.meta.crewId = crew.crewId;
  await rc().onTripFinished(r);
  const shown = (await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, a.token)).json.awards.find((x) => x.id === 'sweeper_of_month');
  assert.equal(shown.rider.displayName, 'QA P.', 'the short display name (never "QA" for both riders, never the surname)');
  assert.equal(shown.rider.username, b.user.username, 'older apps read the username');
  assert.equal((await t.api('PATCH', '/me/privacy', { friendsSee: { patches: false } }, b.token)).status, 200);
  const hidden = (await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, a.token)).json.awards.find((x) => x.id === 'sweeper_of_month');
  assert.deepEqual(hidden.rider, { hidden: true });
  assert.ok(!JSON.stringify(hidden).includes(b.user.username), 'the username is not sent');
  const own = (await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, b.token)).json.awards.find((x) => x.id === 'sweeper_of_month');
  assert.equal(own.rider.displayName, 'QA P.', 'the rider still sees their own award');
});

// v3.62: a rider with no display name was shown by username on the club board and as Sweeper of the month
// (firstNameOf(u.name || u.username)). The shared short-name rule now falls back to "Rider", never the username.
test('club board and Sweeper of the month: no display name shows "Rider", never the username', async () => {
  const a = await rider('QA Boardlead');
  const b = await rider('Nameless Sweeper');
  const crew = (await t.api('POST', '/crews', { name: 'No Name Board Riders', visibility: 'public' }, a.token)).json.crew;
  assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, b.token)).json.status, 'MEMBER');
  const r = ride({ riders: [a.user.userId, b.user.userId], lead: a.user.userId, sweep: b.user.userId, startedAt: Date.now() - 5 * 3600e3 });
  r.meta.crewId = crew.crewId;
  await rc().onTripFinished(r);
  const doc = await t.gw.repo.findUserById(b.user.userId);
  await t.gw.repo.updateUser(doc.key, { name: '' });
  const uname = doc.username;
  assert.ok(uname, 'the rider has a username');
  const award = (await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, a.token)).json.awards.find((x) => x.id === 'sweeper_of_month');
  assert.equal(award.rider.displayName, 'Rider');
  assert.notEqual(award.rider.displayName, uname);
  const lb = await t.api('GET', `/crews/${crew.crewId}/leaderboard?period=month`, null, a.token);
  assert.equal(lb.status, 200, JSON.stringify(lb.json));
  const row = lb.json.members.find((m) => m.username === uname);
  assert.equal(row.displayName, 'Rider');
  assert.equal(lb.json.members.find((m) => m.username !== uname).displayName, 'QA B.', 'a named rider keeps the short name');
});
