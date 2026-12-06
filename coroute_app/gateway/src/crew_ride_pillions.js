'use strict';
/**
 * v3.62 pillion seats before the ride (owner-approved 6 Dec 2026; canvases docs/design/v3.62_redesign/
 * Pillion_Seats_*.dc.html, Pillion_Scenarios*.dc.html; decisions DECISIONS_community_operator_6dec.md). Switch
 * `pillionSeatsV2` (on top of communityRides + clubRidesV2), and per ride `club.pillionSeats` (crew default on;
 * operator clubs only when the operator turns it on).
 *
 * Model (collection `crew_ride_pillions`, one `docKey` per document, `kind`):
 *   seat    one per ride and person: how they come (solo | offer | own_pillion | pillion), the offer (helmet spare /
 *           own, gear the pillion brings, pickup AREA, exact pickup point (only the pair and the host, after a yes),
 *           pickup time, who can ask: ride | friends_crews | ridden_with, note) and "looking for a seat".
 *   pair    a rider and a pillion: ASKED -> YES | NO; ASKED | YES -> CANCELLED (either side, a rider who left, a block)
 *           | REMOVED (the host) | NO_SHOW (the rider, on ride day). from = pillion (asked for the seat) | rider_offer.
 *           One open (ASKED / YES) pair per pillion per ride, one YES per bike.
 *   pref    per person: ride buddy opt-in (Road captain and up), no-shows of the last 90 days.
 *   buddy   a beginner and an experienced rider on one ride: ASKED -> YES | NO.
 *   kudos   fixed thank-you tags after the ride (max 3 a day from one person; no stars).
 *   checkin ride-day check-in at the meet (riders and pillions tick separately).
 *
 * A pillion comes onto the ride when the bike's rider says yes (owner: "the bike's rider approves; the host sees every
 * pair and can remove anyone"): their club-ride sign-up is written IN with seat 'pillion', it counts toward the
 * ride's people (club.pillionsIn, never the bikes) and they join the linked trip plan (chat, checklist, Start).
 * At Start, a YES pair is seated on one bike automatically (convoys.seatApprovedPair, no decline window).
 *
 * Privacy: short names; pickup AREA until a yes, the exact spot only to the pair and the host; no phone numbers or
 * links in any note (club_rides.rideText); no positions before the ride; the bike's level / verified km / rides
 * together / mutual friends are counts only. Blocks hide seats both ways and cancel a shared seat. 18+ is the
 * existing self-confirmation (users.adultConfirmed), no ID upload. Safety alerts (SOS, crash, ALWAYS_ON) never
 * depend on any of this: comfort choices only change who sees a seat.
 *
 * Non-commercial: fuel share is only an Expenses split suggestion after the ride (app). No price words anywhere.
 */
const crypto = require('crypto');
const rateLimit = require('express-rate-limit');
const CR = require('./crews');
const RR = require('./club_rides');
const F = require('./friends');

const COLL = 'crew_ride_pillions';
const DAY = 86400000;
const MODES = Object.freeze(['solo', 'offer', 'own_pillion', 'pillion']);
const WHO = Object.freeze(['ride', 'friends_crews', 'ridden_with']);
const GEAR = Object.freeze(['jacket', 'gloves', 'shoes', 'rain']);
const HELMET = Object.freeze(['spare', 'own']);
const PAIR = Object.freeze({ ASKED: 'ASKED', YES: 'YES', NO: 'NO', CANCELLED: 'CANCELLED', REMOVED: 'REMOVED', NO_SHOW: 'NO_SHOW' });
const OPEN = Object.freeze(['ASKED', 'YES']);
const LATE_LINES = Object.freeze({ late5: 'is running 5 minutes late.', late10: 'is running 10 minutes late.', cant: "can't come." });
const KUDOS_TAGS = Object.freeze({ safe_steady: 'Safe and steady', great_pickup: 'Great pickup', good_company: 'Good company', helped_gear: 'Helped with gear', patient: 'Patient with a new rider', good_lead: 'Good lead' });
const LIMITS = Object.freeze({ NOTE_MAX: 120, AREA_MAX: 60, PLACE_MAX: 80, TIME_MAX: 12, KUDOS_PER_DAY: 3, NO_SHOW_WINDOW_MS: 90 * DAY, NO_SHOWS_FOR_REMINDER: 2, BUDDY_MIN_LEVEL: 4, BEGINNER_MAX_LEVEL: 2 });

class PillionError extends Error {
  constructor(message, code, status = 400, extra = {}) { super(message); this.name = 'PillionError'; this.code = code; this.status = status; Object.assign(this, extra); }
}
const fail = (message, code, status = 400, extra = {}) => { throw new PillionError(message, code, status, extra); };

// ------------------------------------------------------------------ pure rules
/** Clean offer from a body (throws ClubRideError / PillionError). */
function validateOffer(raw) {
  const o = raw && typeof raw === 'object' ? raw : {};
  const helmet = HELMET.includes(o.helmet) ? o.helmet : 'own';
  const gear = Array.isArray(o.gear) ? [...new Set(o.gear.filter((g) => GEAR.includes(g)))] : [];
  const who = WHO.includes(o.who) ? o.who : 'ride';
  const pickupArea = RR.rideText(o.pickupArea, LIMITS.AREA_MAX, 'Pickup area', { field: 'pickupArea' });
  let pickupPoint = null;
  if (o.pickupPoint && typeof o.pickupPoint === 'object') {
    const lat = Number(o.pickupPoint.lat); const lng = Number(o.pickupPoint.lng);
    const name = RR.rideText(o.pickupPoint.name, LIMITS.PLACE_MAX, 'Exact pickup spot', { field: 'pickupPoint' });
    const okPos = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
    if (okPos || name) pickupPoint = { lat: okPos ? Math.round(lat * 1e6) / 1e6 : null, lng: okPos ? Math.round(lng * 1e6) / 1e6 : null, name };
  }
  const pickupTime = RR.rideText(o.pickupTime, LIMITS.TIME_MAX, 'Pickup time', { field: 'pickupTime' });
  const note = RR.rideText(o.note, LIMITS.NOTE_MAX, 'Note for your pillion', { field: 'note' });
  return { helmet, gear, who, pickupArea, pickupPoint, pickupTime, note };
}

/**
 * May `viewer` see `rider`'s offered seat? Pure. rel = { blocked, friends, crewMates, riddenWith, canSeeRide }.
 * Comfort choices only change who sees a seat (never safety alerts).
 */
function seatVisible(who, rel) {
  if (!rel || rel.blocked || !rel.canSeeRide) return false;
  if (who === 'friends_crews') return !!rel.friends || !!rel.crewMates;
  if (who === 'ridden_with') return !!rel.friends || !!rel.riddenWith;
  return true;
}

/**
 * Seat counts for the ride page ("6 riders · 2 pillion seats free · 1 pillion riding along · 1 looking"). Pure.
 * input: { club, riders (bike riders in, host included), offers [userId], yesPairs [{riderId}], looking [userId] }.
 */
function seatCounts({ club, riders = 0, offers = [], yesPairs = [], looking = [] }) {
  const on = !!(club && club.pillionSeats);
  const taken = new Set(yesPairs.map((p) => p.riderId));
  const people = (club && club.taken ? club.taken : 0) + (club && club.pillionsIn ? club.pillionsIn : 0);
  const room = on ? Math.max(0, RR.peopleMaxOf(club) - people) : 0;
  const free = on ? Math.min(room, offers.filter((id) => !taken.has(id)).length) : 0;
  return { on, riders, seatsFree: free, riding: yesPairs.length, looking: on ? looking.length : 0, peopleMax: RR.peopleMaxOf(club || {}), people, bikesMax: (club && club.seats) || 0,
    // v3.62 QA: bike seats taken, host not counted (like seats / peopleMax and the roster's "19 seats open").
    bikesIn: (club && club.taken) || 0 };
}

/** Recent no-shows (timestamps) inside the 90-day window. */
const recentNoShows = (list, now = Date.now()) => (Array.isArray(list) ? list.filter((x) => Number(x) > now - LIMITS.NO_SHOW_WINDOW_MS) : []);
/** Night-before reminder for a pillion with 2+ no-shows in 90 days (no ban). */
const needsReminder = (list, now = Date.now()) => recentNoShows(list, now).length >= LIMITS.NO_SHOWS_FOR_REMINDER;

/** Kudos sent by one person in the last 24 h may not pass 3. */
const kudosLeft = (sentAts, now = Date.now()) => Math.max(0, LIMITS.KUDOS_PER_DAY - (Array.isArray(sentAts) ? sentAts.filter((x) => x > now - DAY).length : 0));

// ------------------------------------------------------------------ storage
let ready = new WeakSet();
async function ensureStore(soda) {
  if (ready.has(soda)) return;
  await soda.ensureCollection(COLL);
  const idx = (name, fields, unique = false) => soda.ensureIndex(COLL, { name, unique, fields: fields.map((path) => ({ path })) });
  await idx('crew_ride_pillions_ux', ['docKey'], true);
  await idx('crew_ride_pillions_ride_ix', ['rideId']);
  await idx('crew_ride_pillions_user_ix', ['userId']);
  await idx('crew_ride_pillions_rider_ix', ['riderId']);
  await idx('crew_ride_pillions_pillion_ix', ['pillionId']);
  ready.add(soda);
}
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars
async function getDoc(soda, docKey) { await ensureStore(soda); return withKey(await soda.findOne(COLL, { docKey })); }
async function saveDoc(soda, prev, doc) {
  await ensureStore(soda);
  if (prev) { await soda.replace(COLL, prev.key, strip(doc)); return { ...strip(doc), key: prev.key }; }
  const key = await soda.insert(COLL, strip(doc));
  return { ...strip(doc), key };
}
async function rideDocs(soda, rideId) { await ensureStore(soda); return (await soda.query(COLL, { rideId }, { limit: 3000 })).map(withKey); }
const seatKey = (rideId, userId) => `seat|${rideId}|${userId}`;
const prefKey = (userId) => `pref|${userId}`;

/** Account erase: every pillion document of this person goes. */
async function forgetUser(soda, userId) {
  await ensureStore(soda);
  for (const f of ['userId', 'riderId', 'pillionId', 'fromId', 'toId', 'newId', 'buddyId']) await soda.removeWhere(COLL, { [f]: userId });
}
async function forgetRide(soda, rideId) { await ensureStore(soda); await soda.removeWhere(COLL, { rideId }); }

/** v3.62 for operators (agent D): turn a ride's pillion seats on or off (operator trips: only when the operator does). */
async function setPillionSeats(soda, rideId, on, now = Date.now()) {
  return RR.patchRide(soda, rideId, (cur) => ({ ...cur, club: { ...(cur.club || {}), pillionSeats: on === true } }), now);
}

// ------------------------------------------------------------------ service + routes
function createCrewRidePillions({ repo, flagsOf = () => null, clubRides, convoys = null, roadCredOf = () => null, clock = Date.now, logger = console }) {
  const soda = repo.soda;
  const strictOn = (id) => { const fl = flagsOf(); return !!fl && fl.isOn(id); };
  const on = () => strictOn('communityRides') && strictOn('clubRidesV2') && strictOn('pillionSeatsV2');
  const api = { on, sent: [] };
  const push = (ids, type, args) => {
    const list = [...new Set((ids || []).filter(Boolean))];
    if (!list.length) return;
    api.sent.push({ type, userIds: list, ...args });
    if (api.sent.length > 200) api.sent.shift();
    clubRides.push(list, type, { ...args, collapse: args.collapse || `pillion_${(args.data && args.data.rideId) || ''}_${type}` });
  };
  const name = (u) => clubRides.shortName(u);
  const userOf = async (id) => (id ? repo.findUserById(id).catch(() => null) : null);

  /** All pillion documents of a ride, split by kind. */
  async function state(rideId) {
    const docs = await rideDocs(soda, rideId);
    const by = (k) => docs.filter((d) => d.kind === k);
    return { seats: by('seat'), pairs: by('pair'), buddies: by('buddy'), checkins: by('checkin'), kudos: by('kudos') };
  }
  /** Bike riders in (the host included) and pillions in, from the club-ride sign-ups. */
  async function roster(ride) {
    const signups = (await RR.signupsOf(soda, ride.rideId)).filter((s) => s.status === RR.STATUS.IN);
    const bikes = new Set([ride.hostId, ...signups.filter((s) => s.seat !== 'pillion').map((s) => s.userId)]);
    const pillions = new Set(signups.filter((s) => s.seat === 'pillion').map((s) => s.userId));
    return { bikes, pillions, signups };
  }
  const ridesTogetherCache = new Map();
  async function groupsOf(userId) {
    const c = ridesTogetherCache.get(userId);
    if (c && clock() - c.at < 10 * 60000) return c.set;
    const set = new Set((await repo.listTripsForUser(userId, 100).catch(() => [])).map((t) => t && t.groupId).filter(Boolean));
    ridesTogetherCache.set(userId, { at: clock(), set });
    if (ridesTogetherCache.size > 2000) ridesTogetherCache.delete(ridesTogetherCache.keys().next().value);
    return set;
  }
  async function ridesTogether(a, b) {
    const [x, y] = await Promise.all([groupsOf(a), groupsOf(b)]);
    let n = 0; for (const g of x) if (y.has(g)) n++;
    return n;
  }
  async function friendSet(userId) {
    const rel = await F.relationsOf(soda, userId).catch(() => new Map());
    return new Set([...rel.entries()].filter(([, v]) => v === 'FRIENDS').map(([k]) => k));
  }

  /** Relation of a viewer to a rider for seat visibility. */
  async function relTo(crew, ride, viewerId, riderId, ctx = {}) {
    const blocked = await F.blockedEither(soda, viewerId, riderId).catch(() => true);
    if (blocked) return { blocked: true };
    const friends = (ctx.myFriends || await friendSet(viewerId)).has(riderId);
    const crewMates = !!(await CR.memberOf(soda, crew.crewId, viewerId)) && !!(await CR.memberOf(soda, crew.crewId, riderId));
    const offer = ctx.offer;
    const riddenWith = offer && offer.who === 'ridden_with' && !friends ? (await ridesTogether(viewerId, riderId)) > 0 : false;
    return { blocked: false, friends, crewMates, riddenWith, canSeeRide: ctx.canSeeRide !== false };
  }

  async function factsCard(u, viewerId, ctx = {}) {
    const facts = await clubRides.factsOf(u.userId);
    let levelName = null;
    try { if (facts) levelName = require('./road_cred').RIDER_LEVELS[Math.max(0, facts.level - 1)].name; } catch { /* optional */ }
    const theirs = await friendSet(u.userId);
    const mine = ctx.myFriends || await friendSet(viewerId);
    let mutual = 0; for (const f of theirs) if (mine.has(f)) mutual++;
    return {
      userId: u.userId, name: name(u), avatarUrl: clubRides.avatarOf(u), level: facts ? facts.level : null, levelName,
      bikeType: facts ? facts.bikeType || '' : '', bike: String(u.bikeModel || '').slice(0, 40), km: facts ? Math.floor(facts.km) : null,
      ridesTogether: viewerId && viewerId !== u.userId ? await ridesTogether(viewerId, u.userId) : 0, mutualFriends: mutual, friend: mine.has(u.userId),
    };
  }

  // ---------------------------------------------------------------- hooks into the club ride layer
  /** Card fields: free pillion seats (count) and pillions riding along. */
  clubRides.hooks.cardExtras = async (ride) => {
    if (!on() || !ride.club || !ride.club.pillionSeats) return {};
    const st = await state(ride.rideId);
    const ro = await roster(ride);
    const yes = st.pairs.filter((p) => p.status === PAIR.YES);
    const offers = st.seats.filter((s) => s.mode === 'offer' && ro.bikes.has(s.userId)).map((s) => s.userId);
    const c = seatCounts({ club: ride.club, riders: ro.bikes.size, offers, yesPairs: yes, looking: [] });
    return { pillionSeats: true, pillionSeatsFree: c.seatsFree, pillionsRiding: c.riding, peopleMax: c.peopleMax };
  };
  /** Ride day (check-in, late lines, no-show): 3 h before the start to 12 h after. Thanks: from the start, a week. */
  const rideDayOf = (ride) => { const t = clock(); return ride.status === 'PLANNED' && t >= ride.startAt - 3 * 3600000 && t <= ride.startAt + 12 * 3600000; };
  const afterStartOf = (ride) => { const t = clock(); return t >= ride.startAt && t <= ride.startAt + 7 * DAY; };

  /** Free pillion seats of a ride for the community cards (agent C's feed hook); null = no pillion seats. */
  api.pillionFreeOf = async (ride) => {
    if (!ride || !ride.club) return null;
    const x = await clubRides.hooks.cardExtras(ride);
    return x && typeof x.pillionSeatsFree === 'number' ? x.pillionSeatsFree : null;
  };
  /** Ride page fields: the counts line and my seat (mode, open pair). */
  clubRides.hooks.viewExtras = async (ride, viewerId) => {
    if (!on() || !ride.club) return {};
    const st = await state(ride.rideId);
    const ro = await roster(ride);
    const yes = st.pairs.filter((p) => p.status === PAIR.YES);
    const offers = st.seats.filter((s) => s.mode === 'offer' && ro.bikes.has(s.userId)).map((s) => s.userId);
    const looking = st.seats.filter((s) => s.mode === 'pillion' && s.looking && s.looking.on && !yes.some((p) => p.pillionId === s.userId)).map((s) => s.userId);
    const mine = st.seats.find((s) => s.userId === viewerId);
    const myPair = st.pairs.find((p) => OPEN.includes(p.status) && (p.pillionId === viewerId || p.riderId === viewerId));
    return {
      seatsLine: seatCounts({ club: ride.club, riders: ro.bikes.size, offers, yesPairs: yes, looking }),
      mySeat: viewerId ? { mode: mine ? mine.mode : (ro.bikes.has(viewerId) ? 'solo' : null), looking: !!(mine && mine.looking && mine.looking.on), pair: myPair ? { pairId: myPair.pairId, status: myPair.status, withRider: myPair.pillionId === viewerId } : null } : null,
    };
  };
  /** A rider left / was removed / the ride was cancelled: their seat pairs end, the other side is told at once. */
  clubRides.hooks.riderGone = async (ride, userId, why) => {
    const st = await state(ride.rideId);
    for (const p of st.pairs.filter((x) => OPEN.includes(x.status) && (why === 'cancelled' || x.riderId === userId || x.pillionId === userId))) {
      await saveDoc(soda, p, { ...p, status: PAIR.CANCELLED, decidedAt: clock(), reason: why });
      if (why === 'cancelled') continue;
      if (p.riderId === userId) await tellPillionCancelled(ride, p, await userOf(userId));
      else if (p.status === PAIR.YES || p.from === 'rider_offer') push([p.riderId], 'PILLION_CANCELLED', { title: ride.title, body: `${name(await userOf(userId))} is not coming. Your pillion seat is free again.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
    }
    if (userId) {
      const seat = await getDoc(soda, seatKey(ride.rideId, userId));
      if (seat) await soda.remove(COLL, seat.key).catch(() => {});
    }
  };

  /** The pillion hears at once and is offered other free seats (count in the push; the app opens the list). */
  async function tellPillionCancelled(ride, pair, riderUser) {
    const left = await freeSeatsCount(ride, pair.pillionId);
    push([pair.pillionId], 'PILLION_CANCELLED', {
      title: ride.title,
      body: `${name(riderUser)} can't take you. You are still on the ride.${left ? ` ${left} other free seat${left === 1 ? '' : 's'}: take a look.` : ' Tell the ride you are looking for a seat.'}`,
      data: { crewId: ride.crewId, rideId: ride.rideId, pairId: pair.pairId, otherSeats: String(left) },
    });
  }
  async function freeSeatsCount(ride, viewerId) {
    try {
      const crew = await CR.getCrew(soda, ride.crewId);
      return crew ? (await freeSeatsFor(crew, ride, viewerId)).length : 0;
    } catch { return 0; }
  }

  /** Free seats this viewer may ask for (offers of bike riders in, no YES pair yet, visible by "who can ask"). */
  async function freeSeatsFor(crew, ride, viewerId, { canSeeRide = true } = {}) {
    if (!ride.club || !ride.club.pillionSeats) return [];
    const st = await state(ride.rideId);
    const ro = await roster(ride);
    const yesRiders = new Set(st.pairs.filter((p) => p.status === PAIR.YES).map((p) => p.riderId));
    const c = seatCounts({ club: ride.club, riders: ro.bikes.size, offers: [], yesPairs: [] });
    const amIn = ro.pillions.has(viewerId);
    if (!amIn && c.people >= c.peopleMax) return [];
    const myFriends = await friendSet(viewerId);
    const out = [];
    const offers = st.seats.filter((s) => s.mode === 'offer' && ro.bikes.has(s.userId) && !yesRiders.has(s.userId) && s.userId !== viewerId);
    const users = await clubRides.usersByIds(offers.map((s) => s.userId));
    for (const s of offers) {
      const u = users.get(s.userId);
      if (!u || u.status === 'BLOCKED') continue;
      const rel = await relTo(crew, ride, viewerId, s.userId, { myFriends, offer: s.offer, canSeeRide });
      if (!seatVisible(s.offer.who, rel)) continue;
      const card = await factsCard(u, viewerId, { myFriends });
      const mineAsk = st.pairs.find((p) => p.riderId === s.userId && p.pillionId === viewerId && OPEN.includes(p.status));
      out.push({ ...card, helmet: s.offer.helmet, gear: s.offer.gear, pickupArea: s.offer.pickupArea, note: s.offer.note, who: s.offer.who, myAsk: mineAsk ? mineAsk.status : null, pairId: mineAsk ? mineAsk.pairId : null });
    }
    // Friends and riders you know first, then the rest.
    return out.sort((a, b) => (b.friend - a.friend) || (b.ridesTogether - a.ridesTogether) || (b.mutualFriends - a.mutualFriends));
  }
  api.freeSeatsFor = freeSeatsFor;

  async function adultOk(userId) { const u = await userOf(userId); return !!(u && u.adultConfirmed === true); }
  async function confirmAdult(userId) {
    const u = await userOf(userId);
    if (!u || u.adultConfirmed === true) return;
    const t = clock();
    // The same self-confirmation as Nearby riders (users.adultConfirmed): no ID upload.
    try { await repo.updateUser(u.key, { adultConfirmed: true, adultConfirmedAt: t }); } catch (e) { logger.warn?.(`[pillions] adult: ${e.message}`); }
  }

  /** Writes the pillion's sign-up IN (seat 'pillion') when the bike's rider says yes: a people place, the trip plan. */
  async function seatOnRide(ride, pillionId) {
    const prev = await RR.signupOf(soda, ride.rideId, pillionId);
    if (prev && prev.status === RR.STATUS.IN) {
      if (prev.seat === 'pillion') return ride;
      fail('You are on this ride with your bike. Leave it first to ride pillion.', 'HAS_BIKE_SEAT', 409);
    }
    if (prev && [RR.STATUS.DECLINED, RR.STATUS.REMOVED].includes(prev.status)) fail('The host did not let this rider in on this ride.', 'NOT_THIS_TIME', 403);
    const moved = await RR.movePillions(soda, ride.rideId, +1, clock());
    // A waiting bike request of the same person is replaced: they come as a pillion now.
    if (prev && (prev.status === RR.STATUS.HOLD)) await RR.moveSeats(soda, ride.rideId, -1, clock()).catch(() => {});
    await RR.saveSignup(soda, prev && prev.status !== RR.STATUS.IN ? prev : null, {
      signupKey: `${ride.rideId}|${pillionId}`, rideId: ride.rideId, crewId: ride.crewId, userId: pillionId, status: RR.STATUS.IN, seat: 'pillion',
      note: '', ticks: {}, missing: [], anyway: false, needsHost: false, at: clock(), waitAt: 0, decidedAt: clock(), role: null, holdUntil: 0,
    });
    await clubRides.linkRider(moved, pillionId, true);
    return moved;
  }

  // ---------------------------------------------------------------- seated at Start
  /**
   * The linked trip plan went live / a rider joined the live ride (trip_plans start / joinLive): every YES pair
   * whose rider and pillion are both in the room is seated on one bike at once (no 60 s decline: the pair agreed).
   */
  api.seatPairsOnJoin = async (link, groupId) => {
    if (!on() || !link || !link.rideId || !convoys || typeof convoys.seatApprovedPair !== 'function') return 0;
    let n = 0;
    for (const p of (await state(String(link.rideId))).pairs.filter((x) => x.status === PAIR.YES)) {
      try { if (await convoys.seatApprovedPair(groupId, p.pillionId, p.riderId)) n++; } catch (e) { logger.warn?.(`[pillions] seat at start: ${e.message}`); }
    }
    return n;
  };

  // ---------------------------------------------------------------- night-before reminder (leased job)
  api.tick = async () => {
    if (!on()) return { reminded: 0 };
    await ensureStore(soda);
    const t = clock();
    let reminded = 0;
    const rows = (await soda.query(COLL, { kind: 'pair', status: PAIR.YES }, { limit: 1000 })).map(withKey);
    for (const p of rows) {
      if (p.remindedAt) continue;
      const ride = await RR.freshRide(soda, p.rideId);
      if (!ride || ride.status !== 'PLANNED') continue;
      const ahead = ride.startAt - t;
      if (ahead <= 2 * 3600000 || ahead > 16 * 3600000) continue;
      const pref = await getDoc(soda, prefKey(p.pillionId));
      if (!needsReminder(pref && pref.noShows, t)) continue;
      await saveDoc(soda, p, { ...p, remindedAt: t });
      push([p.pillionId], 'PILLION_REMINDER', { title: ride.title, body: 'Still coming tomorrow? Confirm your pillion seat, or cancel so the rider knows.', data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      reminded++;
    }
    return { reminded };
  };

  // ---------------------------------------------------------------- routes
  api.register = ({ r, wrap }) => {
    const perUser = (req) => req.user?.userId || req.ip;
    const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
    const readLimiter = limiter(60 * 1000, 120, 'Too many requests. Wait a minute.');
    const writeLimiter = limiter(60 * 1000, 40, 'Too many changes. Wait a minute.');
    const askLimiter = limiter(DAY, 5, 'Up to 5 seat requests a day. Try again tomorrow.');
    const offerLimiter = limiter(DAY, 10, 'Too many seat offers today. Try again tomorrow.');
    const noStore = (res) => res.set('Cache-Control', 'no-store');
    const gate = (req, res, next) => (on() ? next() : noStore(res).status(404).json({ error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'pillionSeatsV2' }));
    const NOT_FOUND = { error: 'Ride not found.', code: 'RIDE_NOT_FOUND' };
    const sendErr = (res, e) => {
      if (e instanceof PillionError || e instanceof RR.ClubRideError || e instanceof CR.CrewError) return res.status(e.status).json({ error: e.message, code: e.code, ...(e.reason ? { reason: e.reason } : {}), ...(e.field ? { field: e.field } : {}) });
      throw e;
    };
    const P = '/crews/:crewId/rides/:rideId';
    const load = async (req) => {
      const crewId = String(req.params.crewId || '');
      if (!CR.isCrewId(crewId)) return null;
      const crew = await CR.getCrew(soda, crewId);
      if (!crew) return null;
      const ride = await CR.getRide(soda, crewId, String(req.params.rideId || ''));
      if (!ride || !ride.club) return null;
      const rel = await clubRides.relation(crew, ride, req.user.userId);
      const isHost = ride.hostId === req.user.userId;
      if (!RR.canSee(ride, { ...rel, isHost })) return null;
      return { crew, ride, rel, isHost, manage: isHost || rel.isManager };
    };
    const planned = (ride) => ride.status === 'PLANNED' && ride.startAt > clock();
    const needPillions = (ride) => { if (!ride.club.pillionSeats) fail('This ride has no pillion seats.', 'PILLIONS_OFF', 409); };
    const pairOf = async (ride, pairId) => {
      const p = await getDoc(soda, `pair|${String(pairId || '')}`);
      return p && p.rideId === ride.rideId ? p : null;
    };
    const pairView = (p, users, { exact }) => ({
      pairId: p.pairId, status: p.status, from: p.from, at: p.at, helmet: p.helmet || 'own', note: p.note || '',
      rider: users.get(p.riderId) ? { userId: p.riderId, name: name(users.get(p.riderId)), avatarUrl: clubRides.avatarOf(users.get(p.riderId)) } : null,
      pillion: users.get(p.pillionId) ? { userId: p.pillionId, name: name(users.get(p.pillionId)), avatarUrl: clubRides.avatarOf(users.get(p.pillionId)) } : null,
      ticks: p.ticks || {}, late: p.late || null,
      // The exact pickup spot: only after a yes, only to the pair and the host.
      pickupPoint: exact && p.status === PAIR.YES ? p.pickupPoint || null : null, pickupTime: p.status === PAIR.YES ? p.pickupTime || '' : '',
      pickupArea: p.pickupArea || '',
    });

    // ---- the seats view for me
    r.get(`${P}/seats`, gate, readLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return noStore(res).status(404).json(NOT_FOUND);
      const { crew, ride } = found;
      const me = req.user.userId;
      const st = await state(ride.rideId);
      const ro = await roster(ride);
      const yes = st.pairs.filter((p) => p.status === PAIR.YES);
      const offers = st.seats.filter((s) => s.mode === 'offer' && ro.bikes.has(s.userId)).map((s) => s.userId);
      const lookingDocs = st.seats.filter((s) => s.mode === 'pillion' && s.looking && s.looking.on && !yes.some((p) => p.pillionId === s.userId));
      const mine = st.seats.find((s) => s.userId === me) || null;
      const myPairs = st.pairs.filter((p) => p.riderId === me || p.pillionId === me).filter((p) => OPEN.includes(p.status) || p.decidedAt > clock() - 2 * DAY);
      const users = await clubRides.usersByIds([...myPairs.flatMap((p) => [p.riderId, p.pillionId]), ...lookingDocs.map((s) => s.userId)]);
      const iRide = ro.bikes.has(me);
      const myOffer = mine && (mine.mode === 'offer' || mine.mode === 'own_pillion') ? mine.offer : null;
      // Riders with a free seat see who is looking (short name, pickup area, gear), filtered by their own "who".
      const lookingOut = [];
      if (iRide && myOffer && !yes.some((p) => p.riderId === me)) {
        const myFriends = await friendSet(me);
        for (const s of lookingDocs) {
          const u = users.get(s.userId);
          if (!u || s.userId === me) continue;
          const rel = await relTo(crew, ride, s.userId, me, { myFriends: await friendSet(s.userId), offer: myOffer });
          if (!seatVisible(myOffer.who, rel)) continue;
          lookingOut.push({ ...(await factsCard(u, me, { myFriends })), pickupArea: s.looking.area || '', note: s.looking.note || '', gear: s.looking.gear || [] });
        }
      }
      // Beginner ride buddy: Road captain and up on this ride who opted in (shown to riders at level 2 or below).
      let buddies = [];
      const myFacts = await clubRides.factsOf(me);
      if (myFacts && myFacts.level <= LIMITS.BEGINNER_MAX_LEVEL && (iRide || ro.pillions.has(me))) {
        const ids = [...ro.bikes].filter((x) => x !== me);
        const bu = await clubRides.usersByIds(ids);
        for (const id of ids) {
          const pref = await getDoc(soda, prefKey(id));
          if (!pref || !pref.buddyOptIn) continue;
          const f = await clubRides.factsOf(id);
          if (!f || f.level < LIMITS.BUDDY_MIN_LEVEL || !bu.get(id) || await F.blockedEither(soda, me, id).catch(() => true)) continue;
          const b = st.buddies.find((x) => x.newId === me && x.buddyId === id && ['ASKED', 'YES'].includes(x.status));
          buddies.push({ ...(await factsCard(bu.get(id), me)), myAsk: b ? b.status : null });
        }
      }
      // Ride buddy requests waiting for MY answer (short names only).
      const buddyAskDocs = st.buddies.filter((x) => x.buddyId === me && x.status === 'ASKED');
      const buddyUsers = await clubRides.usersByIds(buddyAskDocs.map((x) => x.newId));
      const buddyAsks = buddyAskDocs.filter((x) => buddyUsers.get(x.newId)).map((x) => ({ userId: x.newId, name: name(buddyUsers.get(x.newId)), avatarUrl: clubRides.avatarOf(buddyUsers.get(x.newId)) }));
      noStore(res).json({
        ok: true, pillionSeats: !!ride.club.pillionSeats,
        counts: seatCounts({ club: ride.club, riders: ro.bikes.size, offers, yesPairs: yes, looking: lookingDocs.map((s) => s.userId) }),
        me: {
          userId: me, mode: mine ? mine.mode : (iRide ? 'solo' : null), inRide: iRide || ro.pillions.has(me), isHost: found.isHost, adult: await adultOk(me),
          offer: myOffer, looking: mine && mine.looking ? mine.looking : null,
          pairs: myPairs.map((p) => pairView(p, users, { exact: true })),
          buddyAsks,
          // The app shows ride-day lines (late, check-in, did not come) and thanks only when they can work.
          rideDay: rideDayOf(ride), afterStart: afterStartOf(ride),
        },
        free: planned(ride) && !iRide ? await freeSeatsFor(crew, ride, me) : [],
        looking: lookingOut,
        buddies,
        kudosTags: Object.entries(KUDOS_TAGS).map(([id, text]) => ({ id, text })),
      });
    }));

    // ---- how I come + my offer
    r.put(`${P}/seats/mine`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const me = req.user.userId;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        if (!planned(ride)) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        const mode = MODES.includes(b.mode) ? b.mode : null;
        if (!mode) fail('Pick how you are coming.', 'BAD_MODE', 400);
        if (mode !== 'solo') needPillions(ride);
        const ro = await roster(ride);
        const signup = await RR.signupOf(soda, ride.rideId, me);
        const bikeOpen = found.isHost || (signup && RR.OPEN_STATUSES.includes(signup.status) && signup.seat !== 'pillion');
        if ((mode === 'offer' || mode === 'own_pillion') && !bikeOpen) fail('Ask to join with your bike first.', 'NO_BIKE_SEAT', 409);
        if (mode === 'pillion' && ro.bikes.has(me)) fail('You are on this ride with your bike. Leave it first to ride pillion.', 'HAS_BIKE_SEAT', 409);
        if (mode === 'offer' || mode === 'own_pillion') {
          const adultNow = b.adult === true;
          if (!(await adultOk(me)) && !adultNow) fail('Pillions and riders who take one must be 18 or older.', 'ADULT_NEEDED', 403);
          if (adultNow) await confirmAdult(me);
        }
        const offer = mode === 'offer' || mode === 'own_pillion' ? validateOffer(b.offer) : null;
        const prev = await getDoc(soda, seatKey(ride.rideId, me));
        // Taking a seat back: an open pair on my bike is cancelled, the pillion told at once.
        if (prev && (prev.mode === 'offer' || prev.mode === 'own_pillion') && mode !== prev.mode) {
          for (const p of (await state(ride.rideId)).pairs.filter((x) => x.riderId === me && OPEN.includes(x.status))) {
            await saveDoc(soda, p, { ...p, status: PAIR.CANCELLED, decidedAt: clock(), reason: 'seat_taken_back' });
            await tellPillionCancelled(ride, p, req.user);
          }
        }
        const doc = { ...(prev || {}), kind: 'seat', docKey: seatKey(ride.rideId, me), rideId: ride.rideId, crewId: ride.crewId, userId: me, mode, offer, looking: mode === 'pillion' ? (prev && prev.looking) || null : null, updatedAt: clock() };
        await saveDoc(soda, prev, doc);
        // A YES pair keeps its exact pickup in step with the offer.
        if (offer) for (const p of (await state(ride.rideId)).pairs.filter((x) => x.riderId === me && x.status === PAIR.YES)) await saveDoc(soda, p, { ...p, pickupArea: offer.pickupArea, pickupPoint: offer.pickupPoint || p.pickupPoint || null, pickupTime: offer.pickupTime || p.pickupTime || '' });
        res.json({ ok: true, mode, offer });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- ask a rider for their free seat
    r.post(`${P}/seats/:riderId/ask`, gate, askLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { crew, ride } = found;
      const me = req.user.userId;
      const riderId = String(req.params.riderId || '');
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        if (!planned(ride)) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        needPillions(ride);
        if (riderId === me || found.isHost) fail('You ride your own bike on this ride.', 'HAS_BIKE_SEAT', 409);
        if (!RR.canAsk(ride, found.rel, clock())) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        const ticks = b.ticks && typeof b.ticks === 'object' ? b.ticks : {};
        if (!(await adultOk(me))) {
          if (ticks.adult !== true) fail('Pillions must be 18 or older. Confirm it once in your profile.', 'ADULT_NEEDED', 403);
          await confirmAdult(me);
        }
        const st = await state(ride.rideId);
        if (st.pairs.some((p) => p.pillionId === me && OPEN.includes(p.status))) fail('You already have a seat request open on this ride. Cancel it first.', 'ASK_OPEN', 409);
        const ro = await roster(ride);
        if (ro.bikes.has(me)) fail('You are on this ride with your bike. Leave it first to ride pillion.', 'HAS_BIKE_SEAT', 409);
        const seat = st.seats.find((s) => s.userId === riderId && s.mode === 'offer');
        if (!seat || !ro.bikes.has(riderId) || st.pairs.some((p) => p.riderId === riderId && p.status === PAIR.YES)) fail('This seat is not free any more.', 'SEAT_TAKEN', 409);
        const rel = await relTo(crew, ride, me, riderId, { offer: seat.offer });
        if (!seatVisible(seat.offer.who, rel)) fail('This seat is not free any more.', 'SEAT_TAKEN', 409);
        const signup = await RR.signupOf(soda, ride.rideId, me);
        if (signup && [RR.STATUS.DECLINED, RR.STATUS.REMOVED].includes(signup.status)) fail('The host did not let you in on this ride.', 'NOT_THIS_TIME', 403);
        if (!ro.pillions.has(me)) {
          const c = seatCounts({ club: ride.club, riders: ro.bikes.size });
          if (c.people >= c.peopleMax) fail('This ride is full for people.', 'PEOPLE_FULL', 409);
        }
        const helmet = b.helmet === 'spare' && seat.offer.helmet === 'spare' ? 'spare' : 'own';
        const note = RR.rideText(b.note, LIMITS.NOTE_MAX, 'Note to the rider', { field: 'note' });
        const pairId = `pp_${crypto.randomBytes(8).toString('hex')}`;
        const pair = {
          kind: 'pair', docKey: `pair|${pairId}`, pairId, rideId: ride.rideId, crewId: ride.crewId, riderId, pillionId: me, status: PAIR.ASKED, from: 'pillion',
          helmet, note, ticks: { adult: true, medical: ticks.medical === true, contact: ticks.contact === true, gear: ticks.gear === true },
          pickupArea: seat.offer.pickupArea || '', at: clock(), decidedAt: 0,
        };
        await saveDoc(soda, null, pair);
        push([riderId], 'PILLION_ASK', { title: ride.title, body: `${name(req.user)} asks for your pillion seat. You say yes or no.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId } });
        res.status(201).json({ ok: true, pairId, status: PAIR.ASKED });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- the other side says yes or no (the bike's rider for a request; the pillion for an offer)
    r.post(`${P}/seats/decide`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const me = req.user.userId;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        const p = await pairOf(ride, b.pairId);
        if (!p || p.status !== PAIR.ASKED) fail('No such seat request.', 'NO_REQUEST', 404);
        const decider = p.from === 'pillion' ? p.riderId : p.pillionId;
        if (decider !== me) fail('Only the other person decides.', 'NOT_YOURS', 403);
        if (!planned(ride)) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        if (b.yes !== true) {
          await saveDoc(soda, p, { ...p, status: PAIR.NO, decidedAt: clock() });
          const to = me === p.riderId ? p.pillionId : p.riderId;
          // A kind line; the asker never learns why.
          push([to], 'PILLION_ANSWER', { title: ride.title, body: me === p.riderId ? 'Not this time for that seat. Other riders may have one free.' : `${name(req.user)} said no thanks to your seat.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
          return res.json({ ok: true, status: PAIR.NO });
        }
        needPillions(ride);
        if (!(await adultOk(me))) {
          if (b.adult !== true) fail('Pillions and riders who take one must be 18 or older.', 'ADULT_NEEDED', 403);
          await confirmAdult(me);
        }
        const st = await state(ride.rideId);
        if (st.pairs.some((x) => x.riderId === p.riderId && x.status === PAIR.YES)) fail('This bike already has a pillion.', 'SEAT_TAKEN', 409);
        if (st.pairs.some((x) => x.pillionId === p.pillionId && x.status === PAIR.YES)) fail('This pillion already has a seat.', 'HAS_SEAT', 409);
        if (await F.blockedEither(soda, p.riderId, p.pillionId).catch(() => true)) fail('This seat is not free any more.', 'SEAT_TAKEN', 409);
        const ro = await roster(ride);
        if (!ro.bikes.has(p.riderId)) fail('This rider is not on the ride any more.', 'SEAT_TAKEN', 409);
        await seatOnRide(ride, p.pillionId);
        const seat = st.seats.find((s) => s.userId === p.riderId);
        const offer = (seat && seat.offer) || {};
        let pickupPoint = offer.pickupPoint || null;
        let pickupTime = offer.pickupTime || '';
        if (me === p.riderId && b.pickupPoint) pickupPoint = validateOffer({ pickupPoint: b.pickupPoint }).pickupPoint;
        if (me === p.riderId && b.pickupTime) pickupTime = RR.rideText(b.pickupTime, LIMITS.TIME_MAX, 'Pickup time', { field: 'pickupTime' });
        await saveDoc(soda, p, { ...p, status: PAIR.YES, decidedAt: clock(), pickupPoint, pickupTime, pickupArea: offer.pickupArea || p.pickupArea || '' });
        // Other open asks of this pillion end; their "looking" note comes down.
        for (const x of st.pairs.filter((y) => y.pillionId === p.pillionId && y.pairId !== p.pairId && y.status === PAIR.ASKED)) await saveDoc(soda, x, { ...x, status: PAIR.CANCELLED, decidedAt: clock(), reason: 'seated' });
        const ps = await getDoc(soda, seatKey(ride.rideId, p.pillionId));
        await saveDoc(soda, ps, { ...(ps || {}), kind: 'seat', docKey: seatKey(ride.rideId, p.pillionId), rideId: ride.rideId, crewId: ride.crewId, userId: p.pillionId, mode: 'pillion', offer: null, looking: null, updatedAt: clock() });
        const other = me === p.riderId ? p.pillionId : p.riderId;
        push([other], 'PILLION_ANSWER', { title: ride.title, body: me === p.riderId ? `${name(req.user)} said yes. Open the ride for the exact pickup spot.` : `${name(req.user)} took your seat. Share the pickup in the ride chat.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
        res.json({ ok: true, status: PAIR.YES });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- "looking for a seat"
    r.post(`${P}/seats/looking`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride, crew } = found;
      const me = req.user.userId;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        if (!planned(ride)) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        needPillions(ride);
        if (found.isHost || (await roster(ride)).bikes.has(me)) fail('You ride your own bike on this ride.', 'HAS_BIKE_SEAT', 409);
        if (!RR.canAsk(ride, found.rel, clock())) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        const onNow = b.on !== false;
        const area = RR.rideText(b.area, LIMITS.AREA_MAX, 'Pickup area', { field: 'area' });
        const note = RR.rideText(b.note, LIMITS.NOTE_MAX, 'Note', { field: 'note' });
        const gear = Array.isArray(b.gear) ? [...new Set(b.gear.filter((g) => GEAR.includes(g) || g === 'helmet'))] : [];
        const prev = await getDoc(soda, seatKey(ride.rideId, me));
        const wasOn = !!(prev && prev.looking && prev.looking.on);
        await saveDoc(soda, prev, { ...(prev || {}), kind: 'seat', docKey: seatKey(ride.rideId, me), rideId: ride.rideId, crewId: ride.crewId, userId: me, mode: 'pillion', offer: null, looking: onNow ? { on: true, area, note, gear, at: clock() } : null, updatedAt: clock() });
        if (onNow && !wasOn) {
          // Riders with a free seat who could see this person hear it (collapsed per ride).
          const st = await state(ride.rideId);
          const ro = await roster(ride);
          const yesRiders = new Set(st.pairs.filter((p) => p.status === PAIR.YES).map((p) => p.riderId));
          const to = [];
          for (const s of st.seats.filter((x) => x.mode === 'offer' && ro.bikes.has(x.userId) && !yesRiders.has(x.userId) && x.userId !== me)) {
            const rel = await relTo(crew, ride, me, s.userId, { offer: s.offer });
            if (seatVisible(s.offer.who, rel)) to.push(s.userId);
          }
          push(to, 'PILLION_LOOKING', { title: ride.title, body: `${name(req.user)} is looking for a pillion seat${area ? ` near ${area}` : ''}.`, data: { crewId: ride.crewId, rideId: ride.rideId } });
        }
        res.json({ ok: true, looking: onNow });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- a rider offers their seat to someone looking (or to their own pillion)
    r.post(`${P}/seats/offer/:pillionId`, gate, offerLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride, crew } = found;
      const me = req.user.userId;
      const pillionId = String(req.params.pillionId || '');
      try {
        if (!planned(ride)) fail('This ride is closed.', 'RIDE_CLOSED', 409);
        needPillions(ride);
        const st = await state(ride.rideId);
        const ro = await roster(ride);
        const mine = st.seats.find((s) => s.userId === me && (s.mode === 'offer' || s.mode === 'own_pillion'));
        if (!mine || !ro.bikes.has(me)) fail('Offer your pillion seat first.', 'NO_OFFER', 409);
        if (pillionId === me || ro.bikes.has(pillionId)) fail('This rider comes with a bike.', 'HAS_BIKE_SEAT', 409);
        if (st.pairs.some((p) => p.riderId === me && p.status === PAIR.YES)) fail('Your seat is taken already.', 'SEAT_TAKEN', 409);
        if (st.pairs.some((p) => p.pillionId === pillionId && OPEN.includes(p.status))) fail('This rider already has a seat or a request open.', 'HAS_SEAT', 409);
        const lk = st.seats.find((s) => s.userId === pillionId && s.mode === 'pillion' && s.looking && s.looking.on);
        const friends = await F.areFriends(soda, me, pillionId).catch(() => false);
        // Someone looking on this ride, or (own pillion) a friend.
        if (!lk && !(mine.mode === 'own_pillion' && friends)) fail('This rider is not looking for a seat.', 'NOT_LOOKING', 409);
        if (await F.blockedEither(soda, me, pillionId).catch(() => true)) fail('This rider is not looking for a seat.', 'NOT_LOOKING', 409);
        if (lk) {
          const rel = await relTo(crew, ride, pillionId, me, { offer: mine.offer });
          if (!seatVisible(mine.offer.who, rel)) fail('This rider is not looking for a seat.', 'NOT_LOOKING', 409);
        }
        const pairId = `pp_${crypto.randomBytes(8).toString('hex')}`;
        await saveDoc(soda, null, {
          kind: 'pair', docKey: `pair|${pairId}`, pairId, rideId: ride.rideId, crewId: ride.crewId, riderId: me, pillionId, status: PAIR.ASKED, from: 'rider_offer',
          helmet: mine.offer.helmet === 'spare' ? 'spare' : 'own', note: mine.offer.note || '', ticks: {}, pickupArea: mine.offer.pickupArea || '', at: clock(), decidedAt: 0,
        });
        push([pillionId], 'PILLION_ASK', { title: ride.title, body: `${name(req.user)} offers you a pillion seat${mine.offer.pickupArea ? `, pickup ${mine.offer.pickupArea}` : ''}. Say yes and they share the exact spot.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId } });
        res.status(201).json({ ok: true, pairId, status: PAIR.ASKED });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- either side cancels (told at once; the pillion is offered other seats)
    r.post(`${P}/seats/cancel`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const me = req.user.userId;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const p = await pairOf(ride, b.pairId);
      if (!p || !OPEN.includes(p.status) || (p.riderId !== me && p.pillionId !== me)) return res.status(404).json({ error: 'No such seat.', code: 'NO_REQUEST' });
      await saveDoc(soda, p, { ...p, status: PAIR.CANCELLED, decidedAt: clock(), reason: me === p.riderId ? 'rider' : 'pillion' });
      if (me === p.riderId) await tellPillionCancelled(ride, p, req.user);
      else push([p.riderId], 'PILLION_CANCELLED', { title: ride.title, body: p.status === PAIR.YES ? `${name(req.user)} can't come as your pillion. Your seat is free again.` : `${name(req.user)} took back the seat request.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      res.json({ ok: true, status: PAIR.CANCELLED });
    }));

    // ---- the pillion is running late (quick lines, no free text)
    r.post(`${P}/seats/late`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const p = await pairOf(ride, b.pairId);
      if (!p || p.status !== PAIR.YES || p.pillionId !== req.user.userId) return res.status(404).json({ error: 'No such seat.', code: 'NO_REQUEST' });
      const line = Object.prototype.hasOwnProperty.call(LATE_LINES, b.line) ? b.line : null;
      if (!line) return res.status(400).json({ error: 'Pick a line.', code: 'BAD_LINE' });
      if (line === 'cant') {
        await saveDoc(soda, p, { ...p, status: PAIR.CANCELLED, decidedAt: clock(), reason: 'pillion_cant' });
        push([p.riderId, ride.hostId].filter((x) => x !== req.user.userId), 'PILLION_CANCELLED', { title: ride.title, body: `${name(req.user)} ${LATE_LINES.cant}`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
        return res.json({ ok: true, status: PAIR.CANCELLED });
      }
      await saveDoc(soda, p, { ...p, late: { line, at: clock() } });
      push([p.riderId], 'PILLION_ANSWER', { title: ride.title, body: `${name(req.user)} ${LATE_LINES[line]}`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      res.json({ ok: true, line });
    }));

    // ---- the rider marks a no-show at the pickup (ride day); 2 in 90 days = a night-before reminder, never a ban
    r.post(`${P}/seats/no-show`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const p = await pairOf(ride, b.pairId);
      if (!p || p.status !== PAIR.YES || p.riderId !== req.user.userId) return res.status(404).json({ error: 'No such seat.', code: 'NO_REQUEST' });
      const t = clock();
      if (t < ride.startAt - 3 * 3600000 || t > ride.startAt + 12 * 3600000) return res.status(409).json({ error: 'Only on ride day, at the pickup.', code: 'NOT_RIDE_DAY' });
      await saveDoc(soda, p, { ...p, status: PAIR.NO_SHOW, decidedAt: t });
      const pref = await getDoc(soda, prefKey(p.pillionId));
      await saveDoc(soda, pref, { ...(pref || {}), kind: 'pref', docKey: prefKey(p.pillionId), userId: p.pillionId, noShows: [...recentNoShows(pref && pref.noShows, t), t].slice(-10), updatedAt: t });
      const left = await freeSeatsCount(ride, p.pillionId);
      push([p.pillionId], 'PILLION_CANCELLED', { title: ride.title, body: `${name(req.user)} rode on without you.${left ? ' Other free seats are on the ride page.' : ''}`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      if (ride.hostId !== req.user.userId) push([ride.hostId], 'PILLION_CANCELLED', { title: ride.title, body: `${name(req.user)} rode on without their pillion.`, data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      res.json({ ok: true, status: PAIR.NO_SHOW });
    }));

    // ---- host: every pair, riders looking, check-in, ride buddies (the Pillions tab)
    r.get(`${P}/pillions`, gate, readLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found || !found.manage) return noStore(res).status(404).json(NOT_FOUND);
      const { ride } = found;
      const st = await state(ride.rideId);
      const ro = await roster(ride);
      const ids = [...ro.bikes, ...ro.pillions, ...st.pairs.flatMap((p) => [p.riderId, p.pillionId]), ...st.buddies.flatMap((x) => [x.newId, x.buddyId])];
      const users = await clubRides.usersByIds(ids);
      const yes = st.pairs.filter((p) => p.status === PAIR.YES);
      const lookingDocs = st.seats.filter((s) => s.mode === 'pillion' && s.looking && s.looking.on && !yes.some((p) => p.pillionId === s.userId));
      const offers = st.seats.filter((s) => s.mode === 'offer' && ro.bikes.has(s.userId)).map((s) => s.userId);
      const here = new Set(st.checkins.filter((c) => c.here).map((c) => c.userId));
      const card = (id) => (users.get(id) ? { userId: id, name: name(users.get(id)), avatarUrl: clubRides.avatarOf(users.get(id)) } : null);
      noStore(res).json({
        ok: true,
        counts: seatCounts({ club: ride.club, riders: ro.bikes.size, offers, yesPairs: yes, looking: lookingDocs.map((s) => s.userId) }),
        pairs: st.pairs.filter((p) => OPEN.includes(p.status)).map((p) => pairView(p, users, { exact: true })),
        freeSeats: offers.filter((id) => !yes.some((p) => p.riderId === id)).map(card).filter(Boolean),
        looking: lookingDocs.map((s) => ({ ...card(s.userId), pickupArea: s.looking.area || '' })).filter((x) => x.userId),
        pillionsNoSeat: [...ro.pillions].filter((id) => !yes.some((p) => p.pillionId === id)).map(card).filter(Boolean),
        buddies: st.buddies.filter((x) => ['ASKED', 'YES'].includes(x.status)).map((x) => ({ status: x.status, beginner: card(x.newId), buddy: card(x.buddyId) })),
        checkin: { here: [...here].filter((id) => ro.bikes.has(id) || ro.pillions.has(id)), people: ro.bikes.size + ro.pillions.size, open: rideDayOf(ride) },
      });
    }));

    r.post(`${P}/seats/remove`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!found.manage) return res.status(403).json({ error: 'Only the host and the crew admins can do this.', code: 'NOT_RIDE_HOST' });
      const { ride } = found;
      const p = await pairOf(ride, (req.body || {}).pairId);
      if (!p || !OPEN.includes(p.status)) return res.status(404).json({ error: 'No such seat.', code: 'NO_REQUEST' });
      await saveDoc(soda, p, { ...p, status: PAIR.REMOVED, decidedAt: clock(), by: req.user.userId });
      push([p.riderId, p.pillionId].filter((x) => x !== req.user.userId), 'PILLION_CANCELLED', { title: ride.title, body: 'The host changed the pillion seats on this ride. Open the ride to see yours.', data: { crewId: ride.crewId, rideId: ride.rideId, pairId: p.pairId } });
      res.json({ ok: true, status: PAIR.REMOVED });
    }));

    // ---- ride-day check-in at the meet (myself, or the host for anyone in)
    r.post(`${P}/checkin`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const who = b.userId ? String(b.userId) : req.user.userId;
      if (who !== req.user.userId && !found.manage) return res.status(403).json({ error: 'Only the host and the crew admins can do this.', code: 'NOT_RIDE_HOST' });
      const t = clock();
      if (ride.status !== 'PLANNED' || t < ride.startAt - 3 * 3600000 || t > ride.startAt + 12 * 3600000) return res.status(409).json({ error: 'Check-in opens on ride day.', code: 'NOT_RIDE_DAY' });
      const ro = await roster(ride);
      if (!ro.bikes.has(who) && !ro.pillions.has(who)) return res.status(404).json({ error: 'This rider is not on the ride.', code: 'NOT_IN' });
      const key = `checkin|${ride.rideId}|${who}`;
      const prev = await getDoc(soda, key);
      await saveDoc(soda, prev, { kind: 'checkin', docKey: key, rideId: ride.rideId, crewId: ride.crewId, userId: who, here: b.here !== false, by: req.user.userId, at: t });
      res.json({ ok: true, here: b.here !== false });
    }));

    // ---- kudos after the ride: fixed tags, max 3 a day from one person, no stars
    r.post(`${P}/kudos`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const me = req.user.userId;
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const to = String(b.toUserId || '');
      const tags = Array.isArray(b.tags) ? [...new Set(b.tags.filter((x) => Object.prototype.hasOwnProperty.call(KUDOS_TAGS, x)))].slice(0, 3) : [];
      const t = clock();
      if (!tags.length) return res.status(400).json({ error: 'Pick what you want to thank them for.', code: 'BAD_TAGS' });
      if (t < ride.startAt || t > ride.startAt + 7 * DAY) return res.status(409).json({ error: 'Say thanks after the ride, within a week.', code: 'NOT_AFTER_RIDE' });
      const ro = await roster(ride);
      const onRide = (id) => ro.bikes.has(id) || ro.pillions.has(id);
      if (to === me || !onRide(me) || !onRide(to)) return res.status(404).json({ error: 'This rider was not on the ride with you.', code: 'NOT_IN' });
      await ensureStore(soda);
      const mineToday = (await soda.query(COLL, { kind: 'kudos', fromId: me }, { limit: 50 })).map((x) => x.value.at);
      if (kudosLeft(mineToday, t) <= 0) return res.status(429).json({ error: 'Up to 3 thank-yous a day.', code: 'KUDOS_LIMIT' });
      const key = `kudos|${ride.rideId}|${me}|${to}`;
      if (await getDoc(soda, key)) return res.json({ ok: true, already: true });
      await saveDoc(soda, null, { kind: 'kudos', docKey: key, rideId: ride.rideId, crewId: ride.crewId, fromId: me, toId: to, tags, at: t });
      const rc = roadCredOf();
      if (rc && typeof rc.award === 'function') { try { await rc.award(to, 'kudos_received', { rideId: ride.rideId, ref: `kudos:${ride.rideId}:${me}` }); } catch { /* road points are optional */ } }
      res.status(201).json({ ok: true });
    }));

    // ---- beginner ride buddy (Road captain and up who opted in; they say yes first; not a riding role)
    r.put('/me/ride-buddy', gate, writeLimiter, wrap(async (req, res) => {
      const optIn = !!(req.body && req.body.optIn === true);
      const prev = await getDoc(soda, prefKey(req.user.userId));
      await saveDoc(soda, prev, { ...(prev || {}), kind: 'pref', docKey: prefKey(req.user.userId), userId: req.user.userId, buddyOptIn: optIn, noShows: (prev && prev.noShows) || [], updatedAt: clock() });
      res.json({ ok: true, optIn });
    }));
    r.get('/me/ride-buddy', gate, readLimiter, wrap(async (req, res) => {
      const prev = await getDoc(soda, prefKey(req.user.userId));
      const f = await clubRides.factsOf(req.user.userId);
      noStore(res).json({ ok: true, optIn: !!(prev && prev.buddyOptIn), canOffer: !!(f && f.level >= LIMITS.BUDDY_MIN_LEVEL) });
    }));
    r.post(`${P}/buddy/ask`, gate, offerLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const me = req.user.userId;
      const buddyId = String((req.body || {}).buddyId || '');
      if (!planned(ride)) return res.status(409).json({ error: 'This ride is closed.', code: 'RIDE_CLOSED' });
      const ro = await roster(ride);
      if (!(ro.bikes.has(me) || ro.pillions.has(me)) || !ro.bikes.has(buddyId) || buddyId === me) return res.status(404).json({ error: 'This rider is not on the ride.', code: 'NOT_IN' });
      const pref = await getDoc(soda, prefKey(buddyId));
      const f = await clubRides.factsOf(buddyId);
      if (!pref || !pref.buddyOptIn || !f || f.level < LIMITS.BUDDY_MIN_LEVEL || await F.blockedEither(soda, me, buddyId).catch(() => true)) return res.status(409).json({ error: 'This rider is not offering help on this ride.', code: 'NOT_A_BUDDY' });
      const key = `buddy|${ride.rideId}|${me}`;
      const prev = await getDoc(soda, key);
      if (prev && ['ASKED', 'YES'].includes(prev.status)) return res.status(409).json({ error: 'You already asked a ride buddy.', code: 'ASK_OPEN' });
      await saveDoc(soda, prev, { kind: 'buddy', docKey: key, rideId: ride.rideId, crewId: ride.crewId, newId: me, buddyId, status: 'ASKED', at: clock() });
      push([buddyId], 'RIDE_BUDDY', { title: ride.title, body: `${name(req.user)} is new to group rides and asks you to ride near them. You say yes or no.`, data: { crewId: ride.crewId, rideId: ride.rideId } });
      res.status(201).json({ ok: true, status: 'ASKED' });
    }));
    r.post(`${P}/buddy/decide`, gate, writeLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      const b = req.body || {};
      const prev = await getDoc(soda, `buddy|${ride.rideId}|${String(b.newId || '')}`);
      if (!prev || prev.buddyId !== req.user.userId || prev.status !== 'ASKED') return res.status(404).json({ error: 'No such request.', code: 'NO_REQUEST' });
      const status = b.yes === true ? 'YES' : 'NO';
      await saveDoc(soda, prev, { ...prev, status, decidedAt: clock() });
      push([prev.newId], 'RIDE_BUDDY', { title: ride.title, body: status === 'YES' ? `${name(req.user)} will ride near you and help at the stops.` : 'Not this time. The Sweeper looks out for everyone on the ride.', data: { crewId: ride.crewId, rideId: ride.rideId } });
      res.json({ ok: true, status });
    }));
  };

  return api;
}

module.exports = {
  COLL, MODES, WHO, GEAR, HELMET, PAIR, OPEN, LATE_LINES, KUDOS_TAGS, LIMITS, PillionError,
  validateOffer, seatVisible, seatCounts, recentNoShows, needsReminder, kudosLeft,
  ensureStore, forgetUser, forgetRide, setPillionSeats, createCrewRidePillions,
  _resetForTests: () => { ready = new WeakSet(); },
};
