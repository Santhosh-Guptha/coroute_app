'use strict';
/**
 * v3.62 Road cred (docs/design/v3.62_redesign/CONTRACT_v3.62.md): rider and club levels, road points (RP ledger),
 * patches (badges), monthly awards, challenges, unlocks and the per-item "who sees my riding" privacy.
 *
 * v3.62 "Who sees what" (owner, 4 Dec 2026; src/profile_share.js) replaces the per-item audiences for other riders:
 * level, Road points, the patch count and the ride totals on a card are public; the patches themselves and awards
 * are a friends item (the rider's "Patches" switch). The stored audiences (`ridingPrivacy`) are only echoed back to
 * the owner for older v3.62 builds and feed the lazy migration.
 *
 * Hard rules (pinned by test/road_cred_362.test.js and test/riding_privacy_362.test.js):
 *  - Bragging rights only: never money, prices or prizes.
 *  - Speed is never an input. Ride facts are built from an allowlist (distance, time of day, group size, roles,
 *    trip day, arrivals); no average / top speed, no over-the-limit episode and no plausibility filter on speed.
 *  - Safety never costs anything. SOS, crashes, Calm Alerts and missing-rider checks are never read to lower a
 *    point, a level or a club record. A ride with an SOS or a crash still earns its finish points; it is only left
 *    out of the club's all-home share (top and bottom).
 *  - Levels are computed from verified counters and never go down (levelHigh).
 *  - Medical data and exact home locations are never stored here or sent.
 *
 * Storage (MemorySoda / ORDS SODA):
 *   road_cred_riders      one doc per rider: cached counters, levelHigh, earned badges, pins, equipped, RP totals,
 *                         review counters, joined challenges, awards won
 *   road_cred_rides       one numbers-only record per rider and ride (unique `userId|rideId`); counters are a pure
 *                         fold over these records, so a report rebuilt after late uploads never counts twice
 *   road_points           the RP ledger (unique idemKey: `userId|rideId|reason` for ride reasons, `userId|reason|ref`
 *                         for the others); a 409 on insert means "already awarded"
 *   road_cred_club_rides  one record per club and ride (unique `crewId|groupId`)
 *   road_cred_clubs       club levelHigh and settled monthly awards
 *   road_cred_reminders   "remind me when I qualify" subscriptions (unique `crewId|userId`)
 *
 * Ride facts are recorded even while the `roadCred` switch is off (no cold start when it is turned on); points,
 * patches-earned pushes, level-up pushes and awards only happen while it is on.
 */
const crypto = require('crypto');

const COLL = Object.freeze({
  riders: 'road_cred_riders', rides: 'road_cred_rides', ledger: 'road_points',
  clubRides: 'road_cred_club_rides', clubs: 'road_cred_clubs', reminders: 'road_cred_reminders',
});
const DAY = 864e5;
const IST = 5.5 * 3600e3;
const MAX_RIDE_KM = 3000; // one ride's verified km is capped (a broken track never makes a Legend)
const SCAN_MAX = 5000;

// ------------------------------------------------------------------ levels
const RIDER_LEVELS = Object.freeze([
  { n: 1, name: 'Rookie', needs: {} },
  { n: 2, name: 'Road rider', needs: { km: 500, rides: 5 } },
  { n: 3, name: 'Pack rider', needs: { km: 2000, groupRides: 20 } },
  { n: 4, name: 'Road captain', needs: { km: 5000, rides: 50, ledOrSwept: 5 } },
  { n: 5, name: 'Tour master', needs: { km: 15000, multiDay: 3 } },
  { n: 6, name: 'Legend', needs: { km: 40000, rides: 150, ledOrSwept: 25 } },
]);
const CLUB_LEVELS = Object.freeze([
  { n: 1, name: 'Garage crew', needs: {} },
  { n: 2, name: 'Weekend pack', needs: { groupRides: 10, allHomeRate: 0.9 } },
  { n: 3, name: 'Highway crew', needs: { groupRides: 50, km: 10000, allHomeRate: 0.9 } },
  { n: 4, name: 'Touring club', needs: { groupRides: 150, km: 50000, multiDay: 5, allHomeRate: 0.9 } },
  { n: 5, name: 'Iron brigade', needs: { groupRides: 400, km: 150000, allHomeRate: 0.9 } },
  { n: 6, name: 'Legends club', needs: { groupRides: 1000, km: 500000, allHomeRate: 0.9 } },
]);

const num = (v) => { const n = Number(v); return Number.isFinite(n) && n > 0 ? n : 0; };

/** The needs of level index `idx` including every level below it (each level also needs all the levels below). */
function cumulativeNeeds(levels, idx) {
  const out = {};
  for (let i = 0; i <= idx && i < levels.length; i++) for (const [k, v] of Object.entries(levels[i].needs)) out[k] = Math.max(out[k] || 0, v);
  return out;
}
const meets = (c, needs) => Object.entries(needs).every(([k, v]) => num(c && c[k]) >= v);

/** Highest level whose (cumulative) needs the counters meet. Pure. */
function computeLevel(levels, counters) {
  let n = 1;
  for (let i = 1; i < levels.length; i++) {
    if (!meets(counters, cumulativeNeeds(levels, i))) break;
    n = levels[i].n;
  }
  return n;
}

/** { n, name, next: { n, name, needs:[{key, have, need}] } | null }. Levels never go down: max(computed, levelHigh). */
function levelView(levels, counters, levelHigh = 1) {
  const n = Math.max(computeLevel(levels, counters), Math.min(levels.length, Math.max(1, Math.floor(num(levelHigh)) || 1)));
  const cur = levels[n - 1];
  if (n >= levels.length) return { n, name: cur.name, next: null };
  const nx = levels[n];
  const needs = Object.entries(cumulativeNeeds(levels, n)).map(([key, need]) => ({ key, have: Math.round(num(counters && counters[key]) * 100) / 100, need }));
  return { n, name: cur.name, next: { n: nx.n, name: nx.name, needs } };
}
const riderLevel = (counters, levelHigh = 1) => levelView(RIDER_LEVELS, counters, levelHigh);
const clubLevel = (counters, levelHigh = 1) => levelView(CLUB_LEVELS, counters, levelHigh);

// ------------------------------------------------------------------ time helpers (IST)
const istDayNo = (ms) => Math.floor((Number(ms) + IST) / DAY);
const dayKey = (ms) => new Date(Number(ms) + IST).toISOString().slice(0, 10);
const monthKey = (ms) => new Date(Number(ms) + IST).toISOString().slice(0, 7);
/** Monday-based IST week number (days since 1970-01-01 of that Monday). */
const weekKey = (ms) => { const d = istDayNo(ms); return d - ((d + 3) % 7); };
const istMinutes = (ms) => { const d = new Date(Number(ms) + IST); return d.getUTCHours() * 60 + d.getUTCMinutes(); };
const istMonth = (ms) => new Date(Number(ms) + IST).getUTCMonth() + 1;

// ------------------------------------------------------------------ ride facts (allowlisted, never speed)
const SAFETY_EVENT_TYPES = new Set(['SOS', 'SOS_RESPONSE', 'POSSIBLE_INCIDENT', 'INCIDENT_CHECK', 'FOLLOW_UP', 'SWEEPER_DISTRESS']);
const GHAT_RE = /\b(ghat|ghats|ghaat|pass|hills?)\b/i;

/**
 * One rider's numbers for one finished ride. Inputs are read by name only (allowlist); nothing about speed is
 * read. `verifiedKm` counts only a track the server analysed (statsSource 'server'); a phone-only ride still
 * counts as a finished ride.
 */
function rideFactsOf({ meta, pm, events, finishers }) {
  const m = meta || {};
  const st = (pm && pm.stats) || {};
  const uid = pm.userId;
  const startedAt = num(st.firstFixAt) || num(m.startedAtEpochMs) || num(m.createdAtEpochMs);
  const endedAt = num(st.lastFixAt) || num(st.leftAt) || num(m.endedAtEpochMs) || startedAt;
  const totalKm = Math.min(MAX_RIDE_KM, num(st.distanceM) / 1000);
  const verifiedKm = st.statsSource === 'server' ? Math.round(totalKm * 10) / 10 : 0;
  const groupSize = Math.max(1, finishers);
  const group = groupSize >= 2;
  const mine = (events || []).filter((e) => e && e.userId === uid);
  const finalRole = m.members && m.members[uid] ? String(m.members[uid].role || '') : '';
  const roleSeen = (r) => finalRole === r || mine.some((e) => e.type === 'ROLE_CHANGED' && e.data && e.data.role === r);
  const led = group && roleSeen('LEAD');
  const swept = group && roleSeen('SWEEPER');
  const hostId = m.tripOwnerUserId || m.createdByUserId || '';
  const arrivals = m.destinationArrivals || {};
  const stops = Array.isArray(m.stopPoints) ? m.stopPoints : [];
  const startMin = istMinutes(startedAt);
  const endMin = istMinutes(endedAt);
  const names = [m.name, m.destinationName].filter((x) => typeof x === 'string').join(' ');
  return {
    rideId: String(m.groupId || ''),
    startedAt, endedAt,
    finished: totalKm >= 1,
    verifiedKm,
    group, groupSize,
    led, swept, ledOrSwept: led || swept,
    hosted: group && uid === hostId,
    multiDay: num(m.tripDay) >= 2,
    sunrise: startMin >= 180 && startMin < 390, // starts between 3:00 and 6:30 am
    night: endMin >= 21 * 60 || endMin < 180, // finishes after 9 pm
    monsoon: [6, 7, 8, 9].includes(istMonth(startedAt)),
    ghat: GHAT_RE.test(names),
    arrived: !!(arrivals[uid] && arrivals[uid].arrivedAt),
    hasDestination: Number.isFinite(Number(m.destinationLat)) && Number(m.destinationLat) !== 0,
    allArrived: num(m.destinationAllReachedAt) > 0,
    stopsAll: stops.length > 0 && stops.every((s) => s && s.arrivals && s.arrivals[uid] && s.arrivals[uid].arrivedAt),
  };
}

/** True when a ride had an SOS or a crash / possible-incident entry (used only to LEAVE a ride out of all-home). */
function hadSafetyEvent(events) {
  return (events || []).some((e) => e && SAFETY_EVENT_TYPES.has(e.type));
}

/** Rider counters: a pure fold over the rider's ride records plus the review counters kept on the rider doc. */
function countersOf(rides, extra = {}) {
  const c = {
    km: 0, rides: 0, groupRides: 0, ledOrSwept: 0, led: 0, swept: 0, multiDay: 0, hosted: 0,
    longestRideKm: 0, sunriseRides: 0, nightRides: 0, monsoonRides: 0, ghatRides: 0, maxGroupSize: 0,
    reviews: num(extra.reviews), foodReviews: num(extra.foodReviews), helpfulReceived: num(extra.helpfulReceived), foundedClub: num(extra.foundedClub) ? 1 : 0,
  };
  for (const r of rides || []) {
    if (!r || !r.finished) continue;
    c.rides++;
    c.km += num(r.verifiedKm);
    c.longestRideKm = Math.max(c.longestRideKm, num(r.verifiedKm));
    if (r.group) c.groupRides++;
    if (r.ledOrSwept) c.ledOrSwept++;
    if (r.led) c.led++;
    if (r.swept) c.swept++;
    if (r.multiDay) c.multiDay++;
    if (r.hosted) c.hosted++;
    if (r.sunrise) c.sunriseRides++;
    if (r.night) c.nightRides++;
    if (r.monsoon) c.monsoonRides++;
    if (r.ghat) c.ghatRides++;
    c.maxGroupSize = Math.max(c.maxGroupSize, num(r.groupSize));
  }
  c.km = Math.round(c.km * 10) / 10;
  c.longestRideKm = Math.round(c.longestRideKm * 10) / 10;
  return c;
}

/** Club counters from its ride records. Rides with SOS or a crash stay out of both sides of allHomeRate. */
function clubCountersOf(clubRides) {
  const c = { groupRides: 0, km: 0, multiDay: 0, allHomeRate: 1, allHomeRides: 0, allHomeCounted: 0 };
  for (const r of clubRides || []) {
    if (!r || !r.group) continue;
    c.groupRides++;
    c.km += num(r.km);
    if (r.multiDay) c.multiDay++;
    if (r.safetyEvent || r.allHome == null) continue; // left out: safety never counts against a club
    c.allHomeCounted++;
    if (r.allHome) c.allHomeRides++;
  }
  c.km = Math.round(c.km);
  c.allHomeRate = c.allHomeCounted ? Math.round((c.allHomeRides / c.allHomeCounted) * 1000) / 1000 : 1;
  return c;
}

/** Consecutive IST weeks with a finished ride, ending this week or last week. */
function streakWeeksOf(rides, now = Date.now()) {
  const weeks = new Set((rides || []).filter((r) => r && r.finished).map((r) => weekKey(r.endedAt)));
  let w = weekKey(now);
  if (!weeks.has(w)) w -= 7;
  let n = 0;
  while (weeks.has(w)) { n++; w -= 7; }
  return n;
}

// ------------------------------------------------------------------ badges (patches)
const TIERS = Object.freeze(['common', 'rare', 'epic', 'legendary']);
// v3.62: `detail` is what an Epic / Legendary patch was for, sent only once it is earned (its `hint` is a teaser).
const b = (id, tier, name, hint, counter, total, detail = '') => Object.freeze({ id, tier, name, hint, detail: detail || hint, rule: Object.freeze({ counter, total }) });
const BADGES = Object.freeze([
  b('km100_ride', 'common', '100 km club', 'One ride of 100 km, start to finish', 'longestRideKm', 100),
  b('km300_ride', 'common', '300 km club', 'One ride of 300 km, start to finish', 'longestRideKm', 300),
  b('sunrise', 'common', 'Sunrise rider', 'A ride that starts before 6:30 am', 'sunriseRides', 1),
  b('night_rider', 'common', 'Night rider', 'A ride that finishes after 9 pm', 'nightRides', 1),
  b('pack_starter', 'common', 'Pack starter', 'Your first group ride', 'groupRides', 1),
  b('crew_of_7', 'common', 'Crew of 7', 'A group ride with 7 riders or more', 'maxGroupSize', 7),
  b('first_host', 'common', 'First host', 'Host a group ride', 'hosted', 1),
  b('chai_regular', 'common', 'Chai stop regular', 'Review 5 food stops you used', 'foodReviews', 5),
  b('ghats_explorer', 'rare', 'Ghats explorer', 'Ride 3 ghat roads', 'ghatRides', 3),
  b('sweeper', 'rare', 'Sweeper', 'Sweep a group ride', 'swept', 1),
  b('first_500_trip', 'rare', 'First 500 km trip', 'One ride of 500 km', 'longestRideKm', 500),
  b('monsoon_rider', 'rare', 'Monsoon rider', '3 rides in the monsoon months', 'monsoonRides', 3),
  b('km1000', 'rare', '1,000 km club', '1,000 verified km', 'km', 1000),
  b('dawn_patrol', 'rare', 'Dawn patrol', '10 rides that start before 6:30 am', 'sunriseRides', 10),
  b('trusted_reviewer', 'rare', 'Trusted reviewer', 'Riders marked your reviews helpful 10 times', 'helpfulReceived', 10),
  b('chai_legend', 'epic', 'Chai stop legend', 'Something waits after 25 food stop reviews', 'foodReviews', 25, 'Reviewed 25 food stops'),
  b('tail_gunner', 'epic', 'Tail gunner', 'Something waits on your 5th sweep', 'swept', 5, 'Swept 5 group rides'),
  b('km5000', 'epic', 'Five thousand', 'Something waits past 5,000 km', 'km', 5000, 'Rode past 5,000 km'),
  b('first_multi_day', 'epic', 'First multi-day trip', 'Something waits on a trip of two days or more', 'multiDay', 1, 'Rode a trip of two days or more'),
  b('long_hauler', 'legendary', 'Long hauler', 'Something waits past 15,000 km', 'km', 15000, 'Rode past 15,000 km'),
  b('road_marshal', 'legendary', 'Road marshal', 'Something waits after 25 rides led', 'led', 25, 'Led 25 rides'),
  b('founder', 'legendary', 'Founder', 'Something waits for a club you start', 'foundedClub', 1, 'Started a club'),
]);
const BADGE_BY_ID = new Map(BADGES.map((x) => [x.id, x]));
const MYSTERY = new Set(['epic', 'legendary']);
const MAX_PINS = 3;
/** Badge ids a club may require (Common and Rare only: Epic and Legendary stay a surprise). */
const JOINABLE_BADGE_IDS = Object.freeze(BADGES.filter((x) => x.tier === 'common' || x.tier === 'rare').map((x) => x.id));

/** Badge ids the counters reach now (earned once, kept for ever). */
function reachedBadges(counters) {
  return BADGES.filter((x) => num(counters && counters[x.rule.counter]) >= x.rule.total).map((x) => x.id);
}

/** The rider's own badge list. Locked and in-progress epic / legendary badges carry no `name`. Pure. */
function badgeList(counters, earned = {}, pins = []) {
  return BADGES.map((x) => {
    const e = earned[x.id];
    const have = num(counters && counters[x.rule.counter]);
    const state = e ? 'earned' : have > 0 ? 'progress' : 'locked';
    const out = {
      id: x.id, tier: x.tier, hint: x.hint, state,
      progress: { done: Math.min(x.rule.total, Math.floor(have)), total: x.rule.total },
      earnedAt: e ? e.earnedAt : null, revealSeen: !!(e && e.revealSeen), pinned: pins.includes(x.id),
    };
    if (state === 'earned' || !MYSTERY.has(x.tier)) out.name = x.name;
    // v3.62: once earned, the real line (`detail`, and `hint` too so older apps stop showing the teaser). A locked or
    // in-progress Epic / Legendary patch keeps only its teaser.
    if (state === 'earned') { out.detail = x.detail; out.hint = x.detail; }
    return out;
  });
}

// ------------------------------------------------------------------ road points
const POINTS = Object.freeze({
  ride_finished: 50, pack_together: 20, checkins_on_time: 10, hosted: 40, full_pack: 25, checklist_done: 15,
  helped_rider: 60, invite_rode: 70, club_ride: 20, review: 10, review_photo: 5, review_helpful: 1,
  kudos_received: 5, vote_award: 10, setup_step: 5, challenge_done: 0, takeback: 0,
});
const RIDE_REASONS = new Set(['ride_finished', 'pack_together', 'checkins_on_time', 'hosted', 'full_pack', 'checklist_done', 'club_ride']);
const CAP_GROUP = new Set(['review', 'review_photo', 'review_helpful', 'kudos_received']);
const CAPS = Object.freeze({ groupDaily: 300, review_helpful: 10, kudos_received: 3 });
const REASON_TEXT = Object.freeze({
  ride_finished: 'Finished ride', pack_together: 'Kept the pack together', checkins_on_time: 'Checked in at every stop',
  hosted: 'Hosted the ride', full_pack: 'Everyone reached the destination', checklist_done: 'Pre-ride checklist done',
  helped_rider: 'Helped a stuck rider', invite_rode: 'Invite joined and rode', club_ride: 'Club ride bonus',
  review: 'Reviewed a stop', review_photo: 'Added a photo', review_helpful: 'A rider found your review helpful',
  kudos_received: 'Kudos from a rider', vote_award: 'Voted in the club awards', setup_step: 'Set-up step done',
  challenge_done: 'Challenge done', takeback: 'Fair play',
});

/** Clip `delta` so the day's capped reasons stay inside the caps. Pure: `today` = today's entries of this rider. */
function capDelta(reason, delta, today) {
  if (!CAP_GROUP.has(reason) || delta <= 0) return delta;
  const groupSum = today.filter((e) => CAP_GROUP.has(e.reason) && e.delta > 0).reduce((s, e) => s + e.delta, 0);
  let room = Math.max(0, CAPS.groupDaily - groupSum);
  // Per-reason caps are counts a day (helpful votes 10, kudos 3 per receiver).
  if (CAPS[reason]) room = Math.min(room, Math.max(0, CAPS[reason] - today.filter((e) => e.reason === reason && e.delta > 0).length) * POINTS[reason]);
  return Math.min(delta, room);
}

// ------------------------------------------------------------------ challenges
const CHALLENGES = Object.freeze([
  { id: 'sunrise_3', scope: 'me', title: 'Ride 3 sunrise routes this month', metric: 'sunriseRides', total: 3, rp: 200 },
  { id: 'group_4', scope: 'me', title: 'Ride 4 group rides this month', metric: 'groupRides', total: 4, rp: 120 },
  { id: 'review_3', scope: 'me', title: 'Review 3 stops you used this month', metric: 'reviews', total: 3, rp: 60 },
  // v3.62: the design's "zero missing-rider alerts" would make a safety check cost something; all-home rides
  // (SOS / crash rides left out) are counted instead.
  { id: 'club_all_home_20', scope: 'club', title: 'Club: 20 group rides with everyone home this month', metric: 'allHomeRides', total: 20, rp: 0, reward: 'Tight pack club patch' },
]);
const CHALLENGE_BY_ID = new Map(CHALLENGES.map((x) => [x.id, x]));

function monthStatsOf(rides, month, extraMonth = {}) {
  const s = { rides: 0, groupRides: 0, sunriseRides: 0, km: 0, reviews: num(extraMonth.reviews) };
  for (const r of rides || []) {
    if (!r || !r.finished || monthKey(r.endedAt) !== month) continue;
    s.rides++;
    if (r.group) s.groupRides++;
    if (r.sunrise) s.sunriseRides++;
    s.km += num(r.verifiedKm);
  }
  return s;
}

function daysLeftInMonth(now) {
  const d = new Date(now + IST);
  const end = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1) - IST;
  return Math.max(0, Math.ceil((end - now) / DAY));
}

// ------------------------------------------------------------------ unlocks
const UNLOCKS = Object.freeze([
  { slot: 'shareCard', id: 'classic' }, { slot: 'shareCard', id: 'pack', level: 2 }, { slot: 'shareCard', id: 'ghats', badge: 'ghats_explorer' }, { slot: 'shareCard', id: 'gold_thread', level: 5 },
  { slot: 'stampInk', id: 'teal' }, { slot: 'stampInk', id: 'rust', level: 3 }, { slot: 'stampInk', id: 'gold', level: 6 },
  { slot: 'cockpitTheme', id: 'default' }, { slot: 'cockpitTheme', id: 'night', badge: 'night_rider' }, { slot: 'cockpitTheme', id: 'monsoon', badge: 'monsoon_rider' },
  { slot: 'profileFrame', id: 'none' }, { slot: 'profileFrame', id: 'bronze', level: 2 }, { slot: 'profileFrame', id: 'silver', level: 4 }, { slot: 'profileFrame', id: 'gold', level: 6 },
]);
const SLOTS = Object.freeze(['shareCard', 'stampInk', 'cockpitTheme', 'profileFrame']);
const DEFAULT_EQUIP = Object.freeze({ shareCard: 'classic', stampInk: 'teal', cockpitTheme: 'default', profileFrame: 'none' });

function unlockList(level, earned = {}) {
  return UNLOCKS.map((u) => {
    const unlocked = (!u.level || level >= u.level) && (!u.badge || !!earned[u.badge]);
    const hint = u.level ? `Level ${u.level}` : u.badge ? `${BADGE_BY_ID.get(u.badge).tier} patch` : 'Everyone';
    return { slot: u.slot, id: u.id, unlocked, hint };
  });
}

// ------------------------------------------------------------------ privacy
const PRIVACY_KEYS = Object.freeze(['level', 'roadPoints', 'badges', 'awards', 'rideStats']);
const AUDIENCES = Object.freeze(['everyone', 'club', 'friends', 'me']);
const DEFAULT_PRIVACY = Object.freeze({ level: 'club', roadPoints: 'club', badges: 'club', awards: 'club', rideStats: 'club' });
const HIDDEN = Object.freeze({ hidden: true });

function privacyOf(user) {
  const p = (user && user.ridingPrivacy) || {};
  const out = {};
  for (const k of PRIVACY_KEYS) out[k] = AUDIENCES.includes(p[k]) ? p[k] : DEFAULT_PRIVACY[k];
  return out;
}

/** Validates a PUT body. Returns { ok, privacy } or { ok:false, error, code }. Unknown keys / values are refused. */
function cleanPrivacy(body, current = DEFAULT_PRIVACY) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'Send who sees each item.', code: 'BAD_PRIVACY' };
  const out = { ...current };
  for (const [k, v] of Object.entries(body)) {
    if (!PRIVACY_KEYS.includes(k)) return { ok: false, error: `Unknown item: ${String(k).slice(0, 30)}.`, code: 'BAD_PRIVACY' };
    if (!AUDIENCES.includes(v)) return { ok: false, error: 'Pick everyone, club, friends or me.', code: 'BAD_PRIVACY' };
    out[k] = v;
  }
  return { ok: true, privacy: out };
}

/** May a viewer with relation {self, friend, club} see an item set to `audience`? Pure. */
function canSee(audience, rel) {
  if (rel.self) return true;
  if (audience === 'everyone') return true;
  if (audience === 'club') return !!rel.club;
  if (audience === 'friends') return !!rel.friend;
  return false;
}

// ------------------------------------------------------------------ awards (pure)
/** Monthly club titles from the club's ride records of `month`. Ties go to whoever reached the count first. */
function awardsOf(clubRides, month) {
  const rides = (clubRides || []).filter((r) => r && r.group && r.month === month).sort((a, b) => a.endedAt - b.endedAt);
  const pick = (listOf) => {
    const count = new Map();
    const reached = new Map();
    for (const r of rides) {
      for (const uid of new Set(listOf(r))) {
        const n = (count.get(uid) || 0) + 1;
        count.set(uid, n);
        reached.set(`${uid}|${n}`, r.endedAt);
      }
    }
    let best = null;
    for (const [uid, n] of count) {
      const at = reached.get(`${uid}|${n}`);
      if (!best || n > best.n || (n === best.n && at < best.at)) best = { userId: uid, n, at };
    }
    return best;
  };
  const out = [];
  const sweeper = pick((r) => r.sweptBy || []);
  if (sweeper) out.push({ id: 'sweeper_of_month', name: 'Sweeper of the month', userId: sweeper.userId, count: sweeper.n, line: `Swept ${sweeper.n} club ride${sweeper.n === 1 ? '' : 's'}` });
  const host = pick((r) => (r.hostId ? [r.hostId] : []));
  if (host) out.push({ id: 'pack_host_of_month', name: 'Pack host of the month', userId: host.userId, count: host.n, line: `Hosted ${host.n} club ride${host.n === 1 ? '' : 's'}` });
  const present = pick((r) => r.riders || []);
  if (present) out.push({ id: 'ever_present_of_month', name: 'Always there', userId: present.userId, count: present.n, line: `Rode ${present.n} club ride${present.n === 1 ? '' : 's'}` });
  return out;
}

/** Eligibility of a rider against a club's join rules. Pure. `have` values are for the asking rider only. */
function eligibilityOf(rules, { level = 1, counters = {}, earned = {} } = {}) {
  const met = [];
  const missing = [];
  const add = (key, ok, need, have) => { met.push({ key, ok }); if (!ok) missing.push({ key, need, have }); };
  const r = rules || {};
  if (r.minLevel > 1) add('minLevel', level >= r.minLevel, r.minLevel, level);
  if (r.minKm > 0) add('minKm', num(counters.km) >= r.minKm, r.minKm, Math.floor(num(counters.km)));
  if (r.minRides > 0) add('minRides', num(counters.rides) >= r.minRides, r.minRides, num(counters.rides));
  for (const id of r.badgeIds || []) add(`badge:${id}`, !!earned[id], 1, earned[id] ? 1 : 0);
  return { qualifies: missing.length === 0, met, missing };
}

// ------------------------------------------------------------------ service
const hex = (n) => crypto.randomBytes(n).toString('hex');
const withKey = (row) => (row ? { ...row.value, key: row.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars

class RoadCred {
  /** @param {{soda:any, repo:any, flagsOf?:() => any, logger?:any, clock?:() => number}} opts */
  constructor({ soda, repo, flagsOf = () => null, logger = console, clock = Date.now }) {
    this.soda = soda; this.repo = repo; this.flagsOf = flagsOf; this.log = logger; this.now = clock;
    this.hub = null; // set by routes.js (socket + push notices)
    this._ready = null;
    this.stats = { ridesRecorded: 0, pointsAwarded: 0, hookErrors: 0 };
  }

  isOn(id = 'roadCred') { const f = this.flagsOf(); return !!f && f.isOn(id); }

  /** The rider's stored per-item audiences (older v3.62 builds only; other riders see by src/profile_share.js). */
  privacy(user) { return this.isOn('ridingPrivacy') ? privacyOf(user) : { ...DEFAULT_PRIVACY }; }

  /** v3.62 "Who sees what": may this viewer see the rider's patches and awards (a friends item)? Enforced always. */
  patchesVisible(user, rel) { return require('./profile_share').visibleTo(user, rel).patches; }

  init() {
    if (!this._ready) {
      this._ready = (async () => {
        const idx = async (c, name, fields, unique = false) => this.soda.ensureIndex(c, { name, unique, fields: fields.map((p) => (typeof p === 'string' ? { path: p } : p)) });
        for (const c of Object.values(COLL)) await this.soda.ensureCollection(c);
        await idx(COLL.riders, 'road_cred_riders_user_ux', ['userId'], true);
        await idx(COLL.rides, 'road_cred_rides_key_ux', ['rideKey'], true);
        await idx(COLL.rides, 'road_cred_rides_user_ix', ['userId']);
        await idx(COLL.ledger, 'road_points_idem_ux', ['idemKey'], true);
        await idx(COLL.ledger, 'road_points_user_ix', ['userId', { path: 'at', datatype: 'number' }]);
        await idx(COLL.clubRides, 'road_cred_club_rides_ux', ['clubRideKey'], true);
        await idx(COLL.clubRides, 'road_cred_club_rides_crew_ix', ['crewId']);
        await idx(COLL.clubs, 'road_cred_clubs_ux', ['crewId'], true);
        await idx(COLL.reminders, 'road_cred_reminders_ux', ['reminderKey'], true);
        await idx(COLL.reminders, 'road_cred_reminders_user_ix', ['userId']);
      })().catch((e) => { this._ready = null; throw e; });
    }
    return this._ready;
  }

  // ---------------------------------------------------------------- notices
  _notify(userId, payload) {
    const hub = this.hub;
    if (!hub || !userId) return;
    try {
      const p = require('./push').stampEvent({ ...payload });
      let delivered = 0;
      try { delivered = hub.sendToUser(userId, p) || 0; } catch { /* best effort */ }
      if (hub.push) hub.push.onSocketEvent(userId, p, { delivered }).catch(() => {});
    } catch { /* notices never break anything */ }
  }

  // ---------------------------------------------------------------- rider doc
  async _riderRow(userId) {
    await this.init();
    return this.soda.findOne(COLL.riders, { userId: String(userId) });
  }

  async riderDoc(userId) {
    const row = await this._riderRow(userId);
    return row ? row.value : this._blank(userId);
  }

  _blank(userId) {
    return { userId: String(userId), counters: countersOf([]), levelHigh: 1, badges: {}, pins: [], equipped: { ...DEFAULT_EQUIP }, rp: 0, rpWeek: {}, rpMonth: {}, extra: {}, extraMonth: {}, challenges: {}, awards: [], updatedAt: 0 };
  }

  /** Compare-and-replace of one rider doc (two nodes finishing reports never lose an update). */
  async _mutate(userId, fn) {
    for (let attempt = 0; attempt < 6; attempt++) {
      const row = await this._riderRow(userId);
      const base = row ? row.value : this._blank(userId);
      const next = fn(structuredClone(base)) || base;
      next.updatedAt = this.now();
      if (!row) {
        try { await this.soda.insert(COLL.riders, next); return next; } catch (e) { if (e.status === 409) continue; throw e; }
      }
      if (await this.soda.compareAndReplace(COLL.riders, row.key, row.value, next)) return next;
    }
    throw new Error('[road-cred] busy, try again');
  }

  async ridesOf(userId) {
    await this.init();
    return (await this.soda.query(COLL.rides, { userId: String(userId) }, { limit: SCAN_MAX })).map((x) => x.value);
  }

  /**
   * Rebuilds the cached counters, keeps levelHigh and earned badges (never removed), and tells the rider about a
   * new level or patch while the switch is on. Returns the doc.
   */
  async refreshRider(userId) {
    const rides = await this.ridesOf(userId);
    const on = this.isOn();
    let gained = { level: null, badges: [] };
    const doc = await this._mutate(userId, (d) => {
      d.counters = countersOf(rides, d.extra || {});
      const before = Math.max(1, num(d.levelHigh) || 1);
      const lv = computeLevel(RIDER_LEVELS, d.counters);
      d.levelHigh = Math.max(before, lv);
      gained = { level: d.levelHigh > before ? d.levelHigh : null, badges: [] };
      d.badges = d.badges || {};
      for (const id of reachedBadges(d.counters)) {
        if (d.badges[id]) continue;
        d.badges[id] = { earnedAt: this.now(), revealSeen: false };
        gained.badges.push(id);
      }
      d.streakWeeks = streakWeeksOf(rides, this.now());
      return d;
    });
    if (on) {
      if (gained.level) this._notify(userId, { type: 'LEVEL_UP', level: gained.level, levelName: RIDER_LEVELS[gained.level - 1].name });
      for (const id of gained.badges) {
        const x = BADGE_BY_ID.get(id);
        this._notify(userId, { type: 'PATCH_EARNED', badgeId: id, tier: x.tier, badgeName: x.name });
      }
      await this._settleChallenges(userId, rides, doc).catch((e) => this.log.warn?.(`[road-cred] challenges: ${e.message}`));
      await this._checkReminders(userId).catch((e) => this.log.warn?.(`[road-cred] reminders: ${e.message}`));
    }
    return doc;
  }

  async bumpExtra(userId, key, by = 1, { month = null } = {}) {
    await this._mutate(userId, (d) => {
      d.extra = d.extra || {};
      d.extra[key] = num(d.extra[key]) + by;
      if (month) {
        d.extraMonth = d.extraMonth || {};
        const m = d.extraMonth[month] || {};
        m[key] = num(m[key]) + by;
        d.extraMonth[month] = m;
        for (const k of Object.keys(d.extraMonth).sort().slice(0, -3)) delete d.extraMonth[k];
      }
      return d;
    });
    return this.refreshRider(userId);
  }

  // ---------------------------------------------------------------- ledger
  /**
   * Adds one RP entry. Idempotent: ride reasons by (userId, rideId, reason), others by (userId, reason, ref).
   * Returns the entry, or null (switch off, already awarded, capped to 0). Never throws on a duplicate.
   */
  async award(userId, reason, { rideId = null, ref = null, delta = null, text = null, at = null, force = false } = {}) {
    if (!userId || !Object.hasOwn(POINTS, reason)) return null;
    if (!force && !this.isOn()) return null;
    await this.init();
    const t = at || this.now();
    let d = delta == null ? POINTS[reason] : Math.round(Number(delta));
    if (!Number.isFinite(d) || d === 0) return null;
    const idemKey = RIDE_REASONS.has(reason) && rideId ? `${userId}|${rideId}|${reason}` : `${userId}|${reason}|${ref || rideId || hex(8)}`;
    if (await this.soda.findOne(COLL.ledger, { idemKey })) return null;
    if (CAP_GROUP.has(reason) && d > 0) {
      const today = (await this.soda.query(COLL.ledger, { userId: String(userId), day: dayKey(t) }, { limit: 1000 })).map((x) => x.value);
      d = capDelta(reason, d, today);
      if (d <= 0) return null;
    }
    const user = await this.repo.findUserById(userId).catch(() => null);
    const entry = {
      entryId: `rp_${hex(10)}`, idemKey, userId: String(userId), username: (user && user.username) || '',
      at: t, day: dayKey(t), month: monthKey(t), week: weekKey(t), delta: d, reason,
      rideId: rideId || null, ref: ref || null, text: (text || REASON_TEXT[reason] || '').slice(0, 120),
    };
    try { await this.soda.insert(COLL.ledger, entry); } catch (e) { if (e.status === 409) return null; throw e; }
    await this._addRp(userId, d, t);
    this.stats.pointsAwarded++;
    return entry;
  }

  async _addRp(userId, d, t) {
    const wk = String(weekKey(t)); const mo = monthKey(t);
    await this._mutate(userId, (doc) => {
      doc.rp = Math.max(0, (Number(doc.rp) || 0) + d);
      doc.rpWeek = doc.rpWeek || {}; doc.rpMonth = doc.rpMonth || {};
      doc.rpWeek[wk] = (Number(doc.rpWeek[wk]) || 0) + d;
      doc.rpMonth[mo] = (Number(doc.rpMonth[mo]) || 0) + d;
      for (const k of Object.keys(doc.rpWeek).sort((a, b) => Number(a) - Number(b)).slice(0, -8)) delete doc.rpWeek[k];
      for (const k of Object.keys(doc.rpMonth).sort().slice(0, -13)) delete doc.rpMonth[k];
      return doc;
    });
  }

  /** Takes back the points of `ref` (e.g. a hidden or deleted review). Idempotent per (userId, ref). */
  async takeback(userId, ref, { text = 'Fair play: points taken back' } = {}) {
    await this.init();
    const rows = (await this.soda.query(COLL.ledger, { userId: String(userId), ref: String(ref) }, { limit: 50 })).map((x) => x.value);
    const sum = rows.reduce((s, e) => s + e.delta, 0);
    if (sum <= 0) return null;
    return this.award(userId, 'takeback', { ref: `takeback:${ref}:${rows.length}`, delta: -sum, text, force: true });
  }

  /** Undoes a takeback of `ref` (a review shown again, a delete undone within 10 s). */
  async undoTakeback(userId, ref) {
    await this.init();
    const rows = (await this.soda.query(COLL.ledger, { userId: String(userId), reason: 'takeback' }, { limit: 1000 })).map(withKey)
      .filter((e) => String(e.ref || '').startsWith(`takeback:${ref}:`));
    for (const e of rows) {
      await this.soda.remove(COLL.ledger, e.key);
      await this._addRp(userId, -e.delta, e.at);
    }
    return rows.length;
  }

  async history(userId, { before = null, limit = 60 } = {}) {
    await this.init();
    const filter = { userId: String(userId) };
    if (Number(before) > 0) filter.at = { $lt: Number(before) };
    const rows = (await this.soda.query(COLL.ledger, filter, { orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }], limit: Math.min(200, limit) })).map((x) => x.value);
    const groups = [];
    for (const e of rows) {
      const g = groups[groups.length - 1];
      const id = e.rideId || null;
      const item = { at: e.at, delta: e.delta, reason: e.reason, text: e.text, ...(e.ref && !String(e.ref).startsWith('takeback:') ? { ref: e.ref } : {}) };
      if (g && id && g.rideId === id) { g.entries.push(item); g.total += e.delta; } else groups.push({ rideId: id, at: e.at, total: e.delta, entries: [item] });
    }
    return { groups, next: rows.length ? rows[rows.length - 1].at : null };
  }

  // ---------------------------------------------------------------- ride hook
  /**
   * Hook from TimelineEngine.finishTrip (after the rider score). Records one numbers-only ride record per
   * analysed member, the club ride, ride points (switch on), and refreshes levels / patches. Never throws.
   */
  async onTripFinished({ meta, perMember, events }) {
    try {
      if (!meta || !meta.groupId) return;
      const fresh = (perMember || []).filter((pm) => pm && !pm.reused && pm.tripDoc && pm.stats);
      if (!fresh.length) return;
      // Group size = riders of this ride who rode at least 1 km (riders kept from an earlier build included).
      const finishers = Math.max(1, (perMember || []).filter((pm) => pm && pm.stats && num(pm.stats.distanceM) >= 1000).length);
      const crewId = await this._crewOfRide(meta).catch(() => null);
      const safety = hadSafetyEvent(events);
      const factsBy = new Map();
      for (const pm of fresh) {
        try {
          if (!(await this.repo.findUserById(pm.userId))) continue;
          const f = rideFactsOf({ meta, pm, events, finishers });
          if (!f.rideId) continue;
          factsBy.set(pm.userId, f);
          await this._saveRide(pm.userId, { ...f, crewId: crewId || null });
        } catch (e) { this.stats.hookErrors++; this.log.warn?.(`[road-cred] ride not recorded: ${e.message}`); }
      }
      if (crewId) await this._recordClubRide(crewId, meta, factsBy, safety).catch((e) => this.log.warn?.(`[road-cred] club ride: ${e.message}`));
      for (const [uid, f] of factsBy) {
        try {
          if (this.isOn() && f.finished) await this._rideAwards(uid, f, { meta, crewId });
          await this.refreshRider(uid);
        } catch (e) { this.stats.hookErrors++; this.log.warn?.(`[road-cred] ride points: ${e.message}`); }
      }
    } catch (e) {
      this.stats.hookErrors++;
      this.log.warn?.(`[road-cred] trip hook failed: ${e.message}`);
    }
  }

  async _saveRide(userId, facts) {
    await this.init();
    const rideKey = `${userId}|${facts.rideId}`;
    const doc = { rideKey, userId: String(userId), ...facts, savedAt: this.now() };
    const row = await this.soda.findOne(COLL.rides, { rideKey });
    if (row) await this.soda.replace(COLL.rides, row.key, doc);
    else {
      try { await this.soda.insert(COLL.rides, doc); } catch (e) {
        if (e.status !== 409) throw e;
        const again = await this.soda.findOne(COLL.rides, { rideKey });
        if (again) await this.soda.replace(COLL.rides, again.key, doc);
      }
    }
    this.stats.ridesRecorded++;
  }

  async _rideAwards(userId, f, { meta, crewId }) {
    const rideId = f.rideId;
    await this.award(userId, 'ride_finished', { rideId });
    if (f.group && f.hasDestination && f.arrived) await this.award(userId, 'pack_together', { rideId });
    if (f.stopsAll) await this.award(userId, 'checkins_on_time', { rideId });
    if (f.hosted) {
      await this.award(userId, 'hosted', { rideId });
      if (f.hasDestination && f.allArrived) await this.award(userId, 'full_pack', { rideId });
    }
    if (crewId) {
      const CR = require('./crews');
      if (await CR.memberOf(this.soda, crewId, userId).catch(() => null)) await this.award(userId, 'club_ride', { rideId });
    }
    if (await this._checklistDone(meta, userId).catch(() => false)) await this.award(userId, 'checklist_done', { rideId });
  }

  /** The planned trip behind the ride (trip_plans.groupId) and this rider's ticks: every item ticked. */
  async _checklistDone(meta, userId) {
    const TP = require('./trip_plans');
    const plan = await this.soda.findOne(TP.PLANS, { groupId: meta.groupId });
    if (!plan || !Array.isArray(plan.value.checklist) || !plan.value.checklist.length) return false;
    const m = await this.soda.findOne(TP.MEMBERS, { memberKey: `${plan.value.tripId}|${userId}` });
    if (!m) return false;
    const r = TP.readinessOf(plan.value.checklist, m.value.checks);
    return r.total > 0 && r.done >= r.total;
  }

  /** The club behind a ride: a crew ride invite of this ride, or the operator's club crew. */
  async _crewOfRide(meta) {
    if (meta.crewId) return String(meta.crewId);
    const inv = await this.soda.findOne('ride_invites', { groupId: meta.groupId }).catch(() => null);
    if (inv && inv.value && inv.value.crewId) return inv.value.crewId;
    if (meta.operatorId) {
      const op = await require('./operators').getOperator(this.soda, meta.operatorId).catch(() => null);
      if (op && op.crewId) return op.crewId;
    }
    return null;
  }

  async _recordClubRide(crewId, meta, factsBy, safety) {
    await this.init();
    const CR = require('./crews');
    const clubRideKey = `${crewId}|${meta.groupId}`;
    const row = await this.soda.findOne(COLL.clubRides, { clubRideKey });
    const prev = row ? row.value : null;
    const riders = new Set(prev ? prev.riders : []);
    const kmBy = { ...(prev ? prev.kmBy : {}) };
    const sweptBy = new Set(prev ? prev.sweptBy : []);
    for (const [uid, f] of factsBy) {
      if (!f.finished || !(await CR.memberOf(this.soda, crewId, uid).catch(() => null))) continue;
      riders.add(uid);
      kmBy[uid] = num(f.verifiedKm);
      if (f.swept) sweptBy.add(uid);
    }
    const anyFacts = [...factsBy.values()][0] || {};
    const hostId = meta.tripOwnerUserId || meta.createdByUserId || null;
    const doc = {
      clubRideKey, crewId, groupId: meta.groupId,
      endedAt: (prev && prev.endedAt) || num(meta.endedAtEpochMs) || anyFacts.endedAt || this.now(),
      riders: [...riders], kmBy, km: Object.values(kmBy).reduce((s, v) => s + num(v), 0),
      sweptBy: [...sweptBy], hostId: hostId && riders.has(hostId) ? hostId : null,
      group: riders.size >= 2 || (prev && prev.group) || false,
      multiDay: num(meta.tripDay) >= 2,
      safetyEvent: !!(safety || (prev && prev.safetyEvent)),
      // All home: everyone reached the destination. Rides without a destination are not counted either way.
      allHome: anyFacts.hasDestination ? !!anyFacts.allArrived : null,
    };
    doc.month = monthKey(doc.endedAt);
    if (row) await this.soda.replace(COLL.clubRides, row.key, doc);
    else {
      try { await this.soda.insert(COLL.clubRides, doc); } catch (e) {
        if (e.status !== 409) throw e;
        const again = await this.soda.findOne(COLL.clubRides, { clubRideKey });
        if (again) await this.soda.replace(COLL.clubRides, again.key, doc);
      }
    }
    await this.refreshClub(crewId);
  }

  // ---------------------------------------------------------------- clubs
  async clubRidesOf(crewId) {
    await this.init();
    return (await this.soda.query(COLL.clubRides, { crewId }, { limit: SCAN_MAX })).map((x) => x.value);
  }

  async _clubRow(crewId) {
    await this.init();
    return this.soda.findOne(COLL.clubs, { crewId });
  }

  /** Club counters, levelHigh (never down), the founder patch and settled monthly awards. */
  async refreshClub(crewId) {
    const rides = await this.clubRidesOf(crewId);
    const counters = clubCountersOf(rides);
    const lv = computeLevel(CLUB_LEVELS, counters);
    let row = await this._clubRow(crewId);
    let doc = row ? row.value : { crewId, levelHigh: 1, awards: {}, settled: [] };
    const before = num(doc.levelHigh) || 1;
    doc = { ...doc, levelHigh: Math.max(before, lv), counters, updatedAt: this.now() };
    if (row) await this.soda.replace(COLL.clubs, row.key, doc);
    else { try { await this.soda.insert(COLL.clubs, doc); } catch (e) { if (e.status !== 409) throw e; row = await this._clubRow(crewId); if (row) await this.soda.replace(COLL.clubs, row.key, doc); } }
    if (doc.levelHigh >= 2) {
      const crew = await require('./crews').getCrew(this.soda, crewId).catch(() => null);
      if (crew && crew.adminId) {
        const r = await this.riderDoc(crew.adminId);
        if (!num(r.extra && r.extra.foundedClub)) await this.bumpExtra(crew.adminId, 'foundedClub', 1);
      }
    }
    if (this.isOn()) await this.settleAwards(crewId, rides).catch((e) => this.log.warn?.(`[road-cred] awards: ${e.message}`));
    return doc;
  }

  /** Closed months (up to 3 back) get their awards once; winners hear about it. */
  async settleAwards(crewId, rides = null) {
    const list = rides || await this.clubRidesOf(crewId);
    const current = monthKey(this.now());
    const months = [...new Set(list.map((r) => r.month))].filter((m) => m && m < current).sort().slice(-3);
    const row = await this._clubRow(crewId);
    if (!row) return [];
    const doc = row.value;
    const settled = new Set(doc.settled || []);
    const fresh = [];
    for (const m of months) {
      if (settled.has(m)) continue;
      const awards = awardsOf(list, m);
      doc.awards = { ...(doc.awards || {}), [m]: awards };
      settled.add(m);
      fresh.push(...awards.map((a) => ({ ...a, month: m })));
    }
    if (!fresh.length) return [];
    doc.settled = [...settled].sort().slice(-24);
    await this.soda.replace(COLL.clubs, row.key, doc);
    const crew = await require('./crews').getCrew(this.soda, crewId).catch(() => null);
    for (const a of fresh) {
      await this._mutate(a.userId, (d) => {
        d.awards = (d.awards || []).filter((x) => !(x.id === a.id && x.crewId === crewId && x.month === a.month));
        d.awards.push({ id: a.id, name: a.name, crewId, crewName: (crew && crew.name) || '', month: a.month, line: a.line, at: this.now() });
        d.awards = d.awards.slice(-60);
        return d;
      });
      this._notify(a.userId, { type: 'AWARD_WON', awardId: a.id, awardName: a.name, crewId, crewName: (crew && crew.name) || '', month: a.month });
    }
    return fresh;
  }

  async clubView(crewId, { viewerId } = {}) {
    const rides = await this.clubRidesOf(crewId);
    const counters = clubCountersOf(rides);
    const row = await this._clubRow(crewId);
    const levelHigh = row ? num(row.value.levelHigh) : 1;
    const level = clubLevel(counters, levelHigh);
    const month = monthKey(this.now());
    const monthRides = rides.filter((r) => r.month === month && r.group);
    const monthAllHome = monthRides.filter((r) => !r.safetyEvent && r.allHome === true).length;
    const challenges = CHALLENGES.filter((c) => c.scope === 'club').map((c) => ({
      id: c.id, scope: 'club', title: c.title, progress: { done: Math.min(c.total, monthAllHome), total: c.total }, endsInDays: daysLeftInMonth(this.now()), reward: c.reward || null,
    }));
    const awardsStored = row ? row.value.awards || {} : {};
    const awardsOut = [];
    for (const m of Object.keys(awardsStored).sort().reverse().slice(0, 3)) for (const a of awardsStored[m]) awardsOut.push({ ...a, month: m, settled: true });
    for (const a of awardsOf(rides, month)) awardsOut.push({ ...a, month, settled: false });
    const users = new Map();
    const card = [];
    for (const a of awardsOut) {
      if (!users.has(a.userId)) users.set(a.userId, await this.repo.findUserById(a.userId).catch(() => null));
      const u = users.get(a.userId);
      if (!u) continue;
      // v3.62 "Who sees what": the club's own awards (who won the club's month) are shown to its members; a rider's
      // awards on their profile card are a friends item (cardFor).
      // v3.62 QA: a rider who keeps patches and awards to themselves (friends switch "patches" off, or the old
      // ridingPrivacy awards / badges "me") is not named to other members: the award shows, the rider is hidden.
      // The name shown is the display name (the username stays for older apps).
      const self = viewerId && String(viewerId) === String(a.userId);
      if (!self && require('./profile_share').shareOf(u).friends.patches === false) {
        card.push({ id: a.id, name: a.name, month: a.month, settled: a.settled, rider: HIDDEN });
        continue;
      }
      // v3.62: no display name -> 'Rider' (firstNameOf('')), never the username.
      const displayName = require('./social_routes').firstNameOf(u.name || '');
      card.push({ id: a.id, name: a.name, month: a.month, settled: a.settled, rider: { username: u.username || '', displayName, line: a.line } });
    }
    const { allHomeRides, allHomeCounted, ...shown } = counters; // eslint-disable-line no-unused-vars
    return { level, counters: shown, challenges, awards: card };
  }

  // ---------------------------------------------------------------- privacy relation
  async relation(viewerId, targetId) {
    if (!viewerId || !targetId) return { self: false, friend: false, club: false };
    if (viewerId === targetId) return { self: true, friend: true, club: true };
    const F = require('./friends');
    const CR = require('./crews');
    const friend = await F.areFriends(this.soda, viewerId, targetId).catch(() => false);
    const mine = new Set((await CR.membershipsOf(this.soda, viewerId).catch(() => [])).map((m) => m.crewId));
    const theirs = (await CR.membershipsOf(this.soda, targetId).catch(() => [])).map((m) => m.crewId);
    return { self: false, friend: !!friend, club: theirs.some((id) => mine.has(id)) };
  }

  // ---------------------------------------------------------------- views
  async meView(userId, user) {
    const doc = await this.refreshRider(userId);
    const rides = await this.ridesOf(userId);
    const level = riderLevel(doc.counters, doc.levelHigh);
    return {
      level, roadPoints: num(doc.rp), streakWeeks: streakWeeksOf(rides, this.now()),
      counters: { km: doc.counters.km, rides: doc.counters.rides, groupRides: doc.counters.groupRides, ledOrSwept: doc.counters.ledOrSwept, multiDay: doc.counters.multiDay },
      badges: badgeList(doc.counters, doc.badges, doc.pins || []),
      awards: (doc.awards || []).slice().reverse(),
      unlocks: unlockList(level.n, doc.badges),
      equipped: { ...DEFAULT_EQUIP, ...(doc.equipped || {}) },
      privacy: this.privacy(user),
      friendsSee: require('./profile_share').shareOf(user).friends, // v3.62 "Who sees what"
    };
  }

  /**
   * A rider card as `viewerId` may see it (v3.62 "Who sees what"): level, Road points, the patch count and the ride
   * totals for everyone; the patches and awards only for friends while the rider's "Patches" switch is on (else
   * {hidden:true}, never a blank). Earned badges only (never a mystery).
   */
  async cardFor(viewerId, target) {
    const rel = await this.relation(viewerId, target.userId);
    const doc = await this.riderDoc(target.userId);
    const level = riderLevel(doc.counters, doc.levelHigh);
    const earned = BADGES.filter((x) => doc.badges && doc.badges[x.id]).map((x) => ({ id: x.id, tier: x.tier, name: x.name, detail: x.detail, earnedAt: doc.badges[x.id].earnedAt, pinned: (doc.pins || []).includes(x.id) }));
    const patches = this.patchesVisible(target, rel);
    return {
      username: target.username || '',
      level: { n: level.n, name: level.name },
      roadPoints: num(doc.rp),
      badgesCount: earned.length,
      badges: patches ? earned : HIDDEN,
      awards: patches ? (doc.awards || []).slice().reverse().map((a) => ({ id: a.id, name: a.name, crewName: a.crewName, month: a.month, line: a.line })) : HIDDEN,
      rideStats: { km: doc.counters.km, rides: doc.counters.rides, groupRides: doc.counters.groupRides, ledOrSwept: doc.counters.ledOrSwept },
    };
  }

  /** Every member with { username, level, roadPoints, badgesCount, rank } (v3.62: all public, "Who sees what"). */
  async crewLeaderboard(crewId, viewerId, period = 'all') {
    const CR = require('./crews');
    const members = await CR.membersOf(this.soda, crewId);
    const t = this.now();
    const wk = String(weekKey(t)); const mo = monthKey(t);
    const rows = [];
    for (const m of members) {
      const u = await this.repo.findUserById(m.userId).catch(() => null);
      if (!u || u.status === 'BLOCKED') continue;
      const doc = await this.riderDoc(m.userId);
      const pts = period === 'week' ? num(doc.rpWeek && doc.rpWeek[wk]) : period === 'month' ? num(doc.rpMonth && doc.rpMonth[mo]) : num(doc.rp);
      const lv = riderLevel(doc.counters, doc.levelHigh);
      rows.push({
        self: m.userId === viewerId, pts, pointsVisible: true,
        out: {
          username: u.username || '',
          // v3.62 QA6: club boards show the short display name ("QA C."), not the username.
          // No display name -> 'Rider', never the username.
          displayName: require('./social_routes').firstNameOf(u.name || ''),
          level: lv.n,
          roadPoints: pts,
          badgesCount: Object.keys(doc.badges || {}).length,
        },
      });
    }
    const ranked = rows.filter((r) => r.pointsVisible || r.self).sort((a, b) => b.pts - a.pts || a.out.username.localeCompare(b.out.username));
    const rankOf = new Map();
    let last = null; let rank = 0;
    ranked.forEach((r, i) => { if (last === null || r.pts !== last) { rank = i + 1; last = r.pts; } rankOf.set(r, rank); });
    // A rider who hides their points still sees their own rank; others see rank null for them.
    const list = rows.map((r) => ({ ...r.out, rank: r.pointsVisible || r.self ? rankOf.get(r) : null, ...(r.self ? { me: true } : {}) }));
    list.sort((a, b) => (a.rank == null) - (b.rank == null) || (a.rank || 0) - (b.rank || 0) || a.username.localeCompare(b.username));
    return { period, members: list };
  }

  // ---------------------------------------------------------------- challenges
  async challengesFor(userId) {
    const doc = await this.riderDoc(userId);
    const rides = await this.ridesOf(userId);
    const month = monthKey(this.now());
    const stats = monthStatsOf(rides, month, (doc.extraMonth || {})[month]);
    const out = CHALLENGES.filter((c) => c.scope === 'me').map((c) => {
      const j = (doc.challenges || {})[`${c.id}:${month}`];
      return { id: c.id, scope: 'me', title: c.title, rp: c.rp, joined: !!j, done: !!(j && j.doneAt), progress: { done: Math.min(c.total, num(stats[c.metric])), total: c.total }, endsInDays: daysLeftInMonth(this.now()) };
    });
    const CR = require('./crews');
    const clubs = [];
    for (const m of (await CR.membershipsOf(this.soda, userId).catch(() => [])).slice(0, 10)) {
      const crew = await CR.getCrew(this.soda, m.crewId).catch(() => null);
      if (!crew) continue;
      const v = await this.clubView(crew.crewId, { viewerId: userId });
      for (const c of v.challenges) clubs.push({ ...c, crewId: crew.crewId, crewName: crew.name, joined: !!(doc.challenges || {})[`${c.id}:${month}:${crew.crewId}`] });
    }
    return { month, challenges: [...out, ...clubs], note: 'No challenge ever asks you to ride faster or farther than is safe.' };
  }

  async joinChallenge(userId, id, { crewId = null } = {}) {
    const c = CHALLENGE_BY_ID.get(String(id || ''));
    if (!c) return null;
    if (c.scope === 'club') {
      const CR = require('./crews');
      if (!crewId || !(await CR.memberOf(this.soda, crewId, userId).catch(() => null))) return null;
    }
    const month = monthKey(this.now());
    const key = c.scope === 'club' ? `${c.id}:${month}:${crewId}` : `${c.id}:${month}`;
    await this._mutate(userId, (d) => {
      d.challenges = d.challenges || {};
      if (!d.challenges[key]) d.challenges[key] = { at: this.now() };
      for (const k of Object.keys(d.challenges)) if (!k.includes(`:${month}`) && d.challenges[k].at < this.now() - 100 * DAY) delete d.challenges[k];
      return d;
    });
    await this._settleChallenges(userId).catch(() => {});
    return this.challengesFor(userId);
  }

  async _settleChallenges(userId, rides = null, doc = null) {
    const d = doc || await this.riderDoc(userId);
    const list = rides || await this.ridesOf(userId);
    const month = monthKey(this.now());
    const stats = monthStatsOf(list, month, (d.extraMonth || {})[month]);
    for (const c of CHALLENGES.filter((x) => x.scope === 'me')) {
      const key = `${c.id}:${month}`;
      const j = (d.challenges || {})[key];
      if (!j || j.doneAt || num(stats[c.metric]) < c.total) continue;
      await this._mutate(userId, (x) => { x.challenges = x.challenges || {}; x.challenges[key] = { ...(x.challenges[key] || j), doneAt: this.now() }; return x; });
      if (c.rp > 0) await this.award(userId, 'challenge_done', { ref: key, delta: c.rp, text: `Challenge done: ${c.title}` });
    }
  }

  // ---------------------------------------------------------------- join rules
  /** null when the club has no rules or the switch is off; else { qualifies, met, missing, allowApprovalOverride }. */
  async checkJoin(crew, userId) {
    if (!crew || !crew.joinRules || !this.isOn('clubJoinRules')) return null;
    const out = await this.eligibility(crew, userId);
    return { ...out, allowApprovalOverride: crew.joinRules.allowApprovalOverride === true };
  }

  /** Read only (cached counters; they are rebuilt whenever a ride or review lands), so a check never writes or pushes. */
  async eligibility(crew, userId) {
    const doc = await this.riderDoc(userId);
    const level = riderLevel(doc.counters, doc.levelHigh).n;
    const rules = crew.joinRules || {};
    const out = eligibilityOf(rules, { level, counters: doc.counters, earned: doc.badges || {} });
    return { ...out, canLead: !(rules.leadMinLevel > 1) || level >= rules.leadMinLevel };
  }

  async remind(crewId, userId) {
    await this.init();
    const reminderKey = `${crewId}|${userId}`;
    if (await this.soda.findOne(COLL.reminders, { reminderKey })) return { subscribed: true };
    try { await this.soda.insert(COLL.reminders, { reminderKey, crewId, userId: String(userId), at: this.now() }); } catch (e) { if (e.status !== 409) throw e; }
    return { subscribed: true };
  }

  async _checkReminders(userId) {
    await this.init();
    const rows = (await this.soda.query(COLL.reminders, { userId: String(userId) }, { limit: 50 })).map(withKey);
    if (!rows.length || !this.isOn('clubJoinRules')) return;
    const CR = require('./crews');
    for (const r of rows) {
      const crew = await CR.getCrew(this.soda, r.crewId).catch(() => null);
      if (!crew || await CR.memberOf(this.soda, crew.crewId, userId)) { await this.soda.remove(COLL.reminders, r.key).catch(() => {}); continue; }
      const doc = await this.riderDoc(userId);
      const e = eligibilityOf(crew.joinRules || {}, { level: riderLevel(doc.counters, doc.levelHigh).n, counters: doc.counters, earned: doc.badges || {} });
      if (!e.qualifies) continue;
      await this.soda.remove(COLL.reminders, r.key).catch(() => {});
      this._notify(userId, { type: 'CLUB_ELIGIBLE', crewId: crew.crewId, crewName: crew.name });
    }
  }

  // ---------------------------------------------------------------- erase
  async eraseUser(userId) {
    await this.init();
    const uid = String(userId);
    for (const c of [COLL.riders, COLL.rides, COLL.ledger, COLL.reminders]) await this.soda.removeWhere(c, { userId: uid }).catch(() => {});
    for (const row of (await this.soda.query(COLL.clubRides, {}, { limit: SCAN_MAX }).catch(() => [])).map(withKey)) {
      if (!(row.riders || []).includes(uid) && row.hostId !== uid) continue;
      const kmBy = { ...(row.kmBy || {}) }; delete kmBy[uid];
      const next = { ...strip(row), riders: row.riders.filter((x) => x !== uid), sweptBy: (row.sweptBy || []).filter((x) => x !== uid), hostId: row.hostId === uid ? null : row.hostId, kmBy };
      await this.soda.replace(COLL.clubRides, row.key, next).catch(() => {});
    }
  }
}

/** Account erase also removes road cred (wraps repo.deleteUserCascade once). */
function attachErase(repo, rc) {
  if (!repo || typeof repo.deleteUserCascade !== 'function' || repo.__roadCredErase) return;
  const cascade = repo.deleteUserCascade.bind(repo);
  repo.deleteUserCascade = async (user, opts) => {
    const out = await cascade(user, opts);
    if (user && user.userId) await rc.eraseUser(user.userId).catch(() => {});
    return out;
  };
  repo.__roadCredErase = true;
}

module.exports = {
  RoadCred, attachErase, COLL, RIDER_LEVELS, CLUB_LEVELS, BADGES, BADGE_BY_ID, JOINABLE_BADGE_IDS, TIERS, MAX_PINS, POINTS, RIDE_REASONS,
  CAP_GROUP, CAPS, REASON_TEXT, CHALLENGES, UNLOCKS, SLOTS, DEFAULT_EQUIP, PRIVACY_KEYS, AUDIENCES, DEFAULT_PRIVACY, HIDDEN,
  computeLevel, cumulativeNeeds, levelView, riderLevel, clubLevel, rideFactsOf, hadSafetyEvent, countersOf, clubCountersOf,
  streakWeeksOf, reachedBadges, badgeList, capDelta, unlockList, privacyOf, cleanPrivacy, canSee, awardsOf, eligibilityOf,
  monthStatsOf, monthKey, weekKey, dayKey,
};
