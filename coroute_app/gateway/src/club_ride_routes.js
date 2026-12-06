'use strict';
/**
 * v3.62 club-hosted rides: HTTP, privacy, pushes and the linked trip plan (rules and storage: src/club_rides.js).
 * Owner answers (5 Dec 2026): amounts are plain numbers ("About 2,850 per rider"), nothing is collected in CoRoute; on
 * approval the rider gets a linked trip plan (TRP-) once the ride is inside the 60-day plan window (job + lazy); public
 * rides only for clubs at level 2+ and approved operators; a club's FIRST public ride waits for a human check in the
 * web admin; "friends of members" = friends of any club member.
 *
 *   const clubRides = createClubRides({ repo, hub, flagsOf, roadCredOf, tripPlansOf });   // before community routes
 *   registerCommunityRoutes({ ..., clubRides });   // list filter, create / edit / cancel hooks
 *   clubRides.register({ r, wrap, requireAdmin }); // the routes below, AFTER the community routes
 *
 * Routes (authenticated router; `communityRides` gates /crews/:crewId/rides/*, `clubRidesV2` gates these: off = 404):
 *   GET    /crews/:crewId/rides/:rideId                 ride page for this viewer (meetPoint only for host / managers / IN)
 *   POST   /crews/:crewId/rides/:rideId/ask             {note?, ticks:{gear,papers,rain}, askAnyway?, waitlist?}
 *   POST   /crews/:crewId/rides/:rideId/take            take the seat held for me (HOLD -> IN)
 *   POST   /crews/:crewId/rides/:rideId/leave           leave the ride, the waitlist or my request
 *   GET    /crews/:crewId/rides/:rideId/requests        host: requests, waitlist and roster
 *   POST   /crews/:crewId/rides/:rideId/decide          host: {userId, approve, line?}
 *   POST   /crews/:crewId/rides/:rideId/waitlist/promote host: {userId}
 *   POST   /crews/:crewId/rides/:rideId/roster/role     host: {userId, role LEAD|SWEEPER|MIDDLE|null}
 *   POST   /crews/:crewId/rides/:rideId/roster/remove   host: {userId}
 *   POST   /crews/:crewId/rides/:rideId/message         host: {text, to: in|asked|waitlist|all}
 *   POST   /crews/:crewId/rides/:rideId/cancel          host: {reason, note?} (with notice to everyone who asked)
 *   POST   /crews/:crewId/rides/:rideId/report          {reason SPAM|UNSAFE|MONEY|OTHER, note?}
 *   GET    /explore/club-rides?lat=&lng=&km=&city=      public rides that passed review: area only, counts only
 *   GET    /admin/club-rides/review                     web admin queue: first public rides and hidden (reported) rides
 *   POST   /admin/club-rides/:rideId/review             {approve, note?}
 *
 * Privacy: riders are short names ("Kiran S." rule of social_routes.firstNameOf) and pictures; the host never sees a
 * rider's phone, e-mail or medical details; no positions anywhere; Explore carries no rider names or ids. Never
 * conditions: speed, rider score, SOS / crash history, medical details.
 */
const rateLimit = require('express-rate-limit');
const CR = require('./crews');
const RR = require('./club_rides');
const F = require('./friends');
const A = require('./avatars');
const { stampEvent } = require('./push');

const DAY = 86400000;
const PLAN_WINDOW_MS = 60 * DAY; // trip plans (convoys.cleanScheduledAt)
const NOT_FOUND = { error: 'Ride not found.', code: 'RIDE_NOT_FOUND' };
const NOT_HOST = { error: 'Only the host and the club admins can do this.', code: 'NOT_RIDE_HOST' };
const FEATURE_OFF = { error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'clubRidesV2' };

function whenLabel(ms) {
  try {
    return new Intl.DateTimeFormat('en-IN', { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata' })
      .format(new Date(ms)).replace(/\s+/g, ' ');
  } catch { return ''; }
}

function createClubRides({ repo, hub = null, flagsOf = () => null, roadCredOf = () => null, tripPlansOf = () => null, clock = Date.now, logger = console }) {
  const soda = repo.soda;
  const strictOn = (id) => { const fl = flagsOf(); return !!fl && fl.isOn(id); };
  const on = () => strictOn('communityRides') && strictOn('clubRidesV2');
  const shortName = (u) => require('./social_routes').firstNameOf((u && u.name) || '') || 'A rider';
  const avatarOf = (u) => (strictOn('profilePhotos') && u && u.avatarId ? A.avatarUrlOf(u.avatarId) : null);
  const card = (u) => (u ? { userId: u.userId, name: shortName(u), avatarUrl: avatarOf(u) } : null);
  const cardNoId = (u) => (u ? { name: shortName(u), avatarUrl: avatarOf(u) } : null);

  const usersByIds = async (ids) => {
    const map = new Map();
    const list = [...new Set(ids.filter(Boolean))];
    for (let i = 0; i < list.length; i += 100) {
      const rows = await soda.query('users', { userId: { $in: list.slice(i, i + 100) } }, { limit: 100 });
      for (const row of rows) map.set(row.value.userId, { ...row.value, key: row.key });
    }
    return map;
  };
  const gone = (u) => !u || u.status === 'BLOCKED';

  // ---------------------------------------------------------------- pushes (ids and names only, never a meet point)
  const api = {};
  api.sent = []; // last pushes (tests read it; capped)
  const push = (userIds, type, { title, body, data = {}, collapse = null }) => {
    const ids = [...new Set((userIds || []).filter(Boolean))];
    if (!ids.length) return;
    api.sent.push({ type, userIds: ids, title, body, data });
    if (api.sent.length > 200) api.sent.shift();
    const payload = stampEvent({ type: 'CLUB_RIDE_UPDATE', crewId: data.crewId, rideId: data.rideId, event: type });
    for (const id of ids) { try { if (hub) hub.sendToUser(id, payload); } catch { /* best effort */ } }
    try {
      const p = hub && hub.push;
      if (p && typeof p.notifyUsers === 'function') {
        Promise.resolve(p.notifyUsers(ids, { type, title: String(title || '').slice(0, 80), body: String(body || '').slice(0, 180), data: { ...data, eventId: `${type}:${data.rideId || ''}:${clock()}` }, collapseKey: collapse || `clubride_${data.rideId || ''}` })).catch(() => {});
      }
    } catch { /* pushes never break a write */ }
  };

  // ---------------------------------------------------------------- relations
  /** {isMember, isManager, isHost, friendOfMember, blocked, publicCrew, me (member doc)} for a viewer. */
  async function relation(crew, ride, viewerId) {
    const me = await CR.memberOf(soda, crew.crewId, viewerId);
    const out = { me, isMember: !!me, isManager: CR.canManage(me), isHost: !!ride && ride.hostId === viewerId, friendOfMember: false, blocked: false, publicCrew: CR.visibilityOf(crew) === 'public' };
    if (!me) {
      out.blocked = await F.blockedEither(soda, viewerId, crew.adminId).catch(() => true)
        || (!!ride && await F.blockedEither(soda, viewerId, ride.hostId).catch(() => true));
      if (!out.blocked) {
        // "Friends of members" = friends of any club member: one read of the viewer's edges, intersected with the roster.
        const rel = await F.relationsOf(soda, viewerId).catch(() => new Map());
        const friends = new Set([...rel.entries()].filter(([, v]) => v === 'FRIENDS').map(([k]) => k));
        if (friends.size) out.friendOfMember = (await CR.membersOf(soda, crew.crewId)).some((m) => friends.has(m.userId));
      }
    }
    return out;
  }

  /** The rider's verified facts for conditions (null when Road cred is not reachable: conditions fail closed). */
  api.factsOf = async (userId) => {
    const rc = roadCredOf();
    if (!rc) return null;
    try {
      const RC = require('./road_cred');
      const doc = await rc.riderDoc(userId);
      const u = await repo.findUserById(userId).catch(() => null);
      return {
        level: RC.riderLevel(doc.counters || {}, doc.levelHigh || 1).n, km: Number((doc.counters || {}).km) || 0, rides: Number((doc.counters || {}).rides) || 0,
        badges: doc.badges || {}, bikeType: (u && typeof u.bikeType === 'string') ? u.bikeType : '', bikeCc: Number(u && u.bikeCc) || 0,
      };
    } catch { return null; }
  };

  /** Club level (Road cred) for the public-ride rule; 1 when unknown. */
  api.clubLevelOf = async (crewId) => {
    const rc = roadCredOf();
    if (!rc) return 1;
    try {
      const RC = require('./road_cred');
      const rides = await rc.clubRidesOf(crewId);
      const row = typeof rc._clubRow === 'function' ? await rc._clubRow(crewId) : null;
      return RC.clubLevel(RC.clubCountersOf(rides), (row && row.value && row.value.levelHigh) || 1).n;
    } catch { return 1; }
  };
  /** Public rides: clubs at level 2+ and approved operators (owner, 5 Dec 2026). */
  api.canHostPublic = async (crew) => {
    if (crew.club) {
      try {
        const OP = require('./operators');
        const op = await OP.operatorOfCrew(soda, crew.crewId);
        if (op && OP.effectiveStatus(op, clock()) === 'APPROVED') return true;
      } catch { /* fall through to the level rule */ }
    }
    return (await api.clubLevelOf(crew.crewId)) >= 2;
  };

  /** v3.62 pillion seats: the crew's default for new rides (operator clubs: off unless the operator turned it on). */
  api.pillionDefaultOf = async (crew) => {
    const st = (crew && crew.settings) || {};
    if (typeof st.pillionSeats === 'boolean') return st.pillionSeats;
    if (crew && crew.club) {
      try { const OP = require('./operators'); if (await OP.operatorOfCrew(soda, crew.crewId)) return false; } catch { /* not an operator club */ }
    }
    return true;
  };

  const allowedBadges = () => { try { return require('./road_cred').JOINABLE_BADGE_IDS; } catch { return null; } };

  // ---------------------------------------------------------------- hooks for community_routes.js
  api.on = on;
  /**
   * v3.62 community rides + pillion seats: hooks other modules set (src/crew_ride_pillions.js). Each is optional and
   * best effort: riderGone(ride, userId, why) when a rider leaves / is removed / the ride is cancelled; cardExtras and
   * viewExtras(ride, viewerId, ctx) add fields to a list card and the ride page.
   */
  api.hooks = { riderGone: null, cardExtras: null, viewExtras: null };
  const hook = async (name, ...args) => {
    const fn = api.hooks[name];
    if (typeof fn !== 'function') return name === 'riderGone' ? null : {};
    try { return (await fn(...args)) || {}; } catch (e) { logger.warn?.(`[club-rides] ${name}: ${e.message}`); return {}; }
  };
  api.strictOn = strictOn;

  /** Rides this viewer may see (list of the club's Rides tab). v3.60 rides keep today's rule. */
  api.filterVisible = async (crew, rides, viewerId) => {
    if (!on()) return rides;
    let rel = null;
    const out = [];
    for (const r of rides) {
      if (!r.club) { out.push(r); continue; }
      rel = rel || await relation(crew, null, viewerId);
      if (RR.canSee(r, { ...rel, isHost: r.hostId === viewerId })) out.push(r);
    }
    return out;
  };

  /** Card fields added to a list item (never the meet point). */
  api.cardFields = async (ride, viewerId) => {
    if (!on() || !ride.club) return {};
    const c = ride.club;
    const s = await RR.signupOf(soda, ride.rideId, viewerId);
    const going = (await RR.signupsOf(soda, ride.rideId)).filter((x) => x.status === RR.STATUS.IN);
    const users = await usersByIds(going.slice(0, 3).map((x) => x.userId));
    return {
      clubRide: true, kind: c.rideKind, coverArt: c.coverArt, audience: c.audience, seats: c.seats, taken: c.taken || 0, waitlist: !!c.waitlist,
      budgetTotal: RR.budgetTotal(c.budget), minLevel: (c.conditions && c.conditions.minLevel) || 1, endAt: c.endAt || 0,
      goingCount: going.length, goingNames: going.slice(0, 3).map((x) => users.get(x.userId)).filter((u) => !gone(u)).map((u) => shortName(u)),
      myStatus: s && RR.OPEN_STATUSES.includes(s.status) ? s.status : null,
      review: ride.hostId === viewerId ? ((ride.review && ride.review.state) || RR.REVIEW.NONE) : undefined,
      // v3.62 community rides: a member's ride waiting for a crew admin (host and managers only see it at all).
      crewCheck: ride.crewCheck ? ride.crewCheck.state : undefined,
      ...(await hook('cardExtras', ride, viewerId)),
    };
  };

  /**
   * Validates the club block of a create / edit (throws ClubRideError / CrewError). Public: level 2+ club or approved
   * operator; the review state follows (first public ride PENDING, later ones OK). Returns { club, review } or null
   * when the body has no club fields and the ride is a v3.60 ride.
   */
  api.prepare = async (crew, body, prevRide = null, { member = null, force = false } = {}) => {
    if (!on()) return null;
    if (!force && !RR.hasClubFields(body) && !(prevRide && prevRide.club)) return null;
    // v3.62 community rides (owner, 6 Dec 2026): only crew admins and co-admins pick Public, also when members host.
    if (member && !CR.canManage(member) && body && body.audience === 'public' && !(prevRide && prevRide.club && prevRide.club.audience === 'public')) {
      throw new RR.ClubRideError('Only the crew admins can make a ride public.', 'PUBLIC_ADMINS_ONLY', 403, { field: 'audience' });
    }
    // v3.62 pillion seats: a new ride follows the crew's setting (on unless the crew turned it off; operator clubs only
    // when the operator turns it on), unless the host chose.
    if (!prevRide && body && typeof body === 'object' && body.pillionSeats === undefined) body = { ...body, pillionSeats: await api.pillionDefaultOf(crew) };
    const startAt = Number(body && body.startAt !== undefined ? body.startAt : (prevRide ? prevRide.startAt : 0)) || 0;
    const club = RR.validateClubBlock(body, { prev: prevRide && prevRide.club ? prevRide.club : null, startAt, allowedBadgeIds: allowedBadges() });
    // Old v3.60 fields (title, meeting place, destination, notes) are filtered by crews.validateRide; run the money and
    // phone rules on them too (an estimate never asks for money).
    for (const [k, label] of [['title', 'Ride name'], ['meetName', 'Meet area'], ['destName', 'Destination'], ['notes', 'Notes']]) {
      if (body && typeof body[k] === 'string') RR.rideText(body[k], 300, label, { field: k });
    }
    const prevState = (prevRide && prevRide.review && prevRide.review.state) || RR.REVIEW.NONE;
    let review = { state: RR.REVIEW.NONE };
    if (club.audience === 'public') {
      if (!(await api.canHostPublic(crew))) throw new RR.ClubRideError('Public rides are for clubs at level 2 and up, and approved operators. Pick "Club members" or "Members and their friends".', 'PUBLIC_NOT_ALLOWED', 403, { field: 'audience' });
      if (prevState === RR.REVIEW.HIDDEN) review = { ...prevRide.review };
      else if ([RR.REVIEW.OK, RR.REVIEW.APPROVED, RR.REVIEW.PENDING].includes(prevState)) review = { ...prevRide.review };
      else review = { state: crew.clubRidesPublicOkAt ? RR.REVIEW.OK : RR.REVIEW.PENDING, at: clock() };
    }
    return { club, review };
  };

  /** Stores the club block on the ride after crews.createRide / updateRide; tells riders who are in about a change. */
  api.afterSave = async (ride, prepared, { created = false, byUser = null, prevRide = null } = {}) => {
    if (!prepared) return ride;
    const fresh = await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, club: { ...prepared.club, taken: (cur.club && cur.club.taken) || 0 }, review: prepared.review }), clock());
    if (!created && prevRide) {
      const moved = prevRide.startAt !== fresh.startAt || prevRide.meetName !== fresh.meetName
        || JSON.stringify((prevRide.club || {}).meetPoint || null) !== JSON.stringify(fresh.club.meetPoint || null);
      if (moved) {
        const ids = (await RR.signupsOf(soda, ride.rideId)).filter((s) => RR.OPEN_STATUSES.includes(s.status)).map((s) => s.userId);
        push(ids.filter((x) => x !== (byUser && byUser.userId)), 'CLUB_RIDE_CHANGED', { title: fresh.title, body: `New plan: ${whenLabel(fresh.startAt)}. Open the ride to see what changed.`, data: { crewId: fresh.crewId, rideId: fresh.rideId } });
      }
      if (fresh.tripId) await tripsDo((tp) => tp.syncLinked(fresh.tripId, fresh));
    }
    // v3.62 community feed (src/feed_routes.js): the TRIP post once a public ride is listed; interested riders hear changes.
    if (typeof api.hooks.afterSave === 'function') { try { await api.hooks.afterSave(fresh, { created, prevRide, byUser }); } catch (e) { logger.warn?.(`[club-rides] afterSave hook: ${e.message}`); } }
    if (prepared.review.state === RR.REVIEW.PENDING) api.audit('CLUB_RIDE_REVIEW_QUEUED', byUser && byUser.userId, fresh.rideId);
    return fresh;
  };

  /** Called by community_routes DELETE and by POST .../cancel: everyone who asked hears it; the linked plan is cancelled. */
  api.onCancelled = async (ride, byUser, { reason = 'other', note = '' } = {}) => {
    if (!on() && !ride.club) return;
    const fresh = await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, status: 'CANCELLED', cancel: { reason, note, at: clock(), byName: shortName(byUser) } }), clock()).catch(() => ride);
    const ids = (await RR.signupsOf(soda, ride.rideId)).filter((s) => RR.OPEN_STATUSES.includes(s.status)).map((s) => s.userId).filter((x) => x !== byUser.userId);
    if (ids.length) push(ids, 'CLUB_RIDE_CANCELLED', { title: ride.title, body: note ? `Cancelled: ${note}` : 'The host cancelled this ride.', data: { crewId: ride.crewId, rideId: ride.rideId } });
    if (fresh.tripId) await tripsDo((tp) => tp.cancelLinked(fresh.tripId, note));
    await hook('riderGone', fresh, null, 'cancelled');
  };

  const tripsDo = async (fn) => { const tp = tripPlansOf(); if (!tp) return null; try { return await fn(tp); } catch (e) { logger.warn?.(`[club-rides] trip plan: ${e.message}`); return null; } };

  /** Linked trip plan: made once the ride is inside the 60-day window and someone is in; IN riders are going. */
  api.ensureLinkedPlan = async (ride) => {
    if (!ride || !ride.club || ride.status !== 'PLANNED' || ride.tripId) return ride;
    if (ride.startAt - clock() > PLAN_WINDOW_MS || ride.startAt <= clock()) return ride;
    const ins = (await RR.signupsOf(soda, ride.rideId)).filter((s) => s.status === RR.STATUS.IN);
    if (!ins.length) return ride;
    const tp = tripPlansOf();
    if (!tp) return ride;
    // Claim the link first (compare-and-replace) so two nodes never make two plans.
    let claimed = false;
    const marked = await RR.patchRide(soda, ride.rideId, (cur) => { if (cur.tripId || cur.tripLinking) return cur; claimed = true; return { ...cur, tripLinking: clock() }; }, clock()).catch(() => null);
    if (!claimed || !marked) return marked || ride;
    const host = await repo.findUserById(ride.hostId).catch(() => null);
    const plan = host ? await tripsDo((t) => t.createLinked(host, marked, { crewId: ride.crewId, rideId: ride.rideId })) : null;
    const fresh = await RR.patchRide(soda, ride.rideId, (cur) => { const { tripLinking, ...rest } = cur; return plan ? { ...rest, tripId: plan.tripId } : rest; }, clock()); // eslint-disable-line no-unused-vars
    if (plan) {
      const users = await usersByIds(ins.map((s) => s.userId));
      for (const s of ins) { const u = users.get(s.userId); if (!gone(u)) await tripsDo((t) => t.linkMember(plan.tripId, u, true)); }
    }
    return fresh;
  };
  const linkRider = async (ride, userId, going) => {
    if (!ride.tripId) { if (going) await api.ensureLinkedPlan(ride); return; }
    const u = await repo.findUserById(userId).catch(() => null);
    if (u) await tripsDo((t) => t.linkMember(ride.tripId, u, going));
  };

  /** Leased job: linked plans for rides that entered the window; expired seat holds go to the next rider waiting. */
  api.tick = async () => {
    if (!on()) return { linked: 0, holds: 0 };
    await RR.ensureStore(soda);
    const t = clock();
    const out = { linked: 0, holds: 0 };
    const rows = (await soda.query(CR.COLLECTIONS.rides, { status: 'PLANNED', startAt: { $gt: t, $lte: t + PLAN_WINDOW_MS } }, { limit: 500 })).map((r) => ({ ...r.value, key: r.key }));
    for (const ride of rows) {
      if (!ride.club) continue;
      if (!ride.tripId) { const f = await api.ensureLinkedPlan(ride).catch(() => ride); if (f && f.tripId) out.linked++; }
    }
    const holds = (await soda.query(RR.COLL.signups, { status: RR.STATUS.HOLD, holdUntil: { $lte: t } }, { limit: 200 })).map((r) => ({ ...r.value, key: r.key }));
    for (const h of holds) {
      try {
        await RR.saveSignup(soda, h, { ...h, status: RR.STATUS.LEFT, decidedAt: t, holdUntil: 0, missedHold: true });
        const ride = await RR.moveSeats(soda, h.rideId, -1, t);
        await offerSeat(ride);
        out.holds++;
      } catch (e) { logger.warn?.(`[club-rides] hold: ${e.message}`); }
    }
    return out;
  };

  /** A seat freed: the first rider waiting gets it held for 2 hours (CLUB_RIDE_WAITLIST_SEAT). */
  async function offerSeat(ride) {
    if (!ride || !ride.club || !ride.club.waitlist || ride.status !== 'PLANNED' || ride.startAt <= clock()) return;
    if ((ride.club.taken || 0) >= ride.club.seats) return;
    // v3.62 community feed (src/feed_routes.js): riders who said Interested are offered a freed seat first, then everyone in order.
    let first = null;
    if (typeof api.hooks.waitFirst === 'function') { try { first = await api.hooks.waitFirst(ride); } catch { first = null; } }
    const rank = (x) => (first && first.has(x.userId) ? 0 : 1);
    const next = (await RR.signupsOf(soda, ride.rideId)).filter((s) => s.status === RR.STATUS.WAITLIST && !s.needsHost).sort((a, b) => rank(a) - rank(b) || (a.waitAt || a.at) - (b.waitAt || b.at))[0];
    if (!next) return;
    try { await RR.moveSeats(soda, ride.rideId, +1, clock()); } catch { return; }
    const holdUntil = Math.min(clock() + RR.LIMITS.HOLD_MS, ride.startAt);
    await RR.saveSignup(soda, next, { ...next, status: RR.STATUS.HOLD, holdUntil, decidedAt: clock() });
    push([next.userId], 'CLUB_RIDE_WAITLIST_SEAT', { title: ride.title, body: 'A seat opened up for you. Take it within 2 hours.', data: { crewId: ride.crewId, rideId: ride.rideId } });
  }
  api.offerSeat = offerSeat;

  async function clearRole(ride, userId) {
    const sf = ride.club.safety;
    if (sf.leadId !== userId && sf.sweeperId !== userId && !sf.middleIds.includes(userId)) return ride;
    return RR.patchRide(soda, ride.rideId, (cur) => {
      const x = cur.club.safety;
      return { ...cur, club: { ...cur.club, safety: { ...x, leadId: x.leadId === userId ? null : x.leadId, sweeperId: x.sweeperId === userId ? null : x.sweeperId, middleIds: x.middleIds.filter((m) => m !== userId) } } };
    }, clock());
  }

  /**
   * A rider leaves the ride, the waitlist or their request (POST .../leave, or the linked trip plan: `fromPlan`, the
   * plan already says declined). A seat they had (IN / HOLD) frees, their role is cleared, the first rider waiting gets
   * it held (offerSeat: riders who asked anyway never jump the queue) and the host hears it. Returns LEFT, or null when
   * there was nothing open.
   */
  async function leaveRide(ride, userId, { fromPlan = false } = {}) {
    const s = await RR.signupOf(soda, ride.rideId, userId);
    if (!s || !RR.OPEN_STATUSES.includes(s.status)) return null;
    const hadSeat = s.status === RR.STATUS.IN || s.status === RR.STATUS.HOLD;
    await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.LEFT, decidedAt: clock(), holdUntil: 0, role: null, ...(fromPlan ? { viaPlan: true } : {}) });
    // v3.62 pillion seats: a pillion frees a people place, not a bike; seat pairs of this rider end (hook).
    if (hadSeat && s.seat === 'pillion') {
      const moved = await RR.movePillions(soda, ride.rideId, -1, clock()).catch(() => ride);
      if (!fromPlan) await linkRider(moved, userId, false);
      await hook('riderGone', moved, userId, 'left');
      return RR.STATUS.LEFT;
    }
    await hook('riderGone', ride, userId, 'left');
    if (hadSeat) {
      const moved = await RR.moveSeats(soda, ride.rideId, -1, clock());
      if (!fromPlan) await linkRider(moved, userId, false);
      const fresh = await clearRole(moved, userId);
      await offerSeat(fresh);
      push([moved.hostId], 'CLUB_RIDE_REQUEST', { title: moved.title, body: `${shortName(await repo.findUserById(userId).catch(() => null))} left the ride. A seat is free.`, data: { crewId: moved.crewId, rideId: moved.rideId } });
    }
    return RR.STATUS.LEFT;
  }
  api.leaveRide = leaveRide;
  api.linkRider = (ride, userId, going) => linkRider(ride, userId, going);
  api.usersByIds = usersByIds;
  api.push = push;
  api.relation = (crew, ride, viewerId) => relation(crew, ride, viewerId);
  api.shortName = shortName;
  api.avatarOf = avatarOf;

  /** v3.62: the rider left the linked trip plan (TripPlans.leave / rsvp declined): they leave the club ride too. */
  api.leftLinkedPlan = async (link, userId) => {
    if (!link || !CR.isRideId(String(link.rideId || ''))) return null;
    const ride = await RR.freshRide(soda, String(link.rideId));
    if (!ride || !ride.club || ride.crewId !== String(link.crewId) || ride.hostId === userId) return null;
    return leaveRide(ride, userId, { fromPlan: true });
  };

  api.audit = (action, userId, target, details = '') => {
    try { Promise.resolve(repo.addAuditEntry && repo.addAuditEntry({ by: userId || 'system', byUserId: userId || null, action, target, details, at: clock() })).catch(() => {}); } catch { /* best effort */ }
  };

  // ---------------------------------------------------------------- the ride page for a viewer
  async function rideView(crew, ride, viewerId, rel) {
    const c = ride.club;
    const signups = await RR.signupsOf(soda, ride.rideId);
    const mine = signups.find((s) => s.userId === viewerId) || null;
    const isHost = ride.hostId === viewerId;
    const manage = isHost || rel.isManager;
    const inRide = manage || (mine && mine.status === RR.STATUS.IN);
    const facts = isHost ? null : await api.factsOf(viewerId);
    const check = RR.checkConditions(c.conditions, facts, mine ? mine.ticks : {});
    const ins = signups.filter((s) => s.status === RR.STATUS.IN);
    // Who is going: short names, friends first (no ids, no positions).
    const rels = await F.relationsOf(soda, viewerId).catch(() => new Map());
    const goingUsers = await usersByIds([ride.hostId, ...ins.map((s) => s.userId), c.safety.leadId, c.safety.sweeperId, ...c.safety.middleIds].filter(Boolean));
    const goingSorted = ins.map((s) => goingUsers.get(s.userId)).filter((u) => !gone(u))
      .sort((a, b) => (rels.get(b.userId) === 'FRIENDS') - (rels.get(a.userId) === 'FRIENDS'));
    const host = goingUsers.get(ride.hostId);
    const state = RR.viewerState({ ride, signup: mine, check, isHost, now: clock() });
    const waiters = signups.filter((s) => s.status === RR.STATUS.WAITLIST).sort((a, b) => (a.waitAt || a.at) - (b.waitAt || b.at));
    const roleCard = (id) => (id && goingUsers.get(id) && !gone(goingUsers.get(id)) ? cardNoId(goingUsers.get(id)) : null);
    const t = clock();
    return {
      rideId: ride.rideId, crewId: ride.crewId, title: ride.title, status: ride.status, startAt: ride.startAt, when: whenLabel(ride.startAt), endAt: c.endAt || 0,
      cancel: ride.status === 'CANCELLED' ? (ride.cancel || { reason: 'other', note: '', at: ride.updatedAt, byName: host ? shortName(host) : '' }) : null,
      club: {
        name: crew.name, photoUrl: crew.photoId ? A.avatarUrlOf(crew.photoId) : null,
        coverUrl: crew.cover && crew.cover.coverId ? A.avatarUrlOf(crew.cover.coverId) : null, city: crew.city || null,
        look: { stampInk: null, ringText: null, accent: null, ...(crew.look || {}) },
      },
      host: host && !gone(host) ? cardNoId(host) : null,
      kind: c.rideKind, coverArt: c.coverArt, audience: c.audience, pace: c.pace,
      meetArea: ride.meetName, meetPoint: inRide ? c.meetPoint : null, meetPointHidden: !inRide && !!c.meetPoint,
      destName: ride.destName || '', destPoint: inRide ? c.destPoint : null, stops: c.stops, roundTrip: !!c.roundTrip, notes: ride.notes || '',
      seats: c.seats, taken: c.taken || 0, left: Math.max(0, c.seats - (c.taken || 0)), asking: signups.filter((s) => s.status === RR.STATUS.ASKED).length, waiting: waiters.length,
      approval: c.approval, waitlist: !!c.waitlist,
      budget: c.budget, budgetTotal: RR.budgetTotal(c.budget),
      conditions: c.conditions, check: isHost ? null : { rows: check.rows, verifiedOk: check.verifiedOk, known: !!facts },
      about: c.about, included: c.included, notIncluded: c.notIncluded, dayPlan: c.dayPlan, faq: c.faq, weatherNote: c.weatherNote,
      safety: { lead: roleCard(c.safety.leadId) || (host ? cardNoId(host) : null), sweeper: roleCard(c.safety.sweeperId), middles: c.safety.middleIds.map(roleCard).filter(Boolean), regroups: c.safety.regroups },
      going: { count: goingSorted.length, names: goingSorted.slice(0, 5).map((u) => ({ name: shortName(u), avatarUrl: avatarOf(u), friend: rels.get(u.userId) === 'FRIENDS' })) },
      me: {
        state, isHost, canManage: manage, status: mine ? mine.status : null, askedAt: mine ? mine.at : null, line: mine && mine.status === RR.STATUS.DECLINED ? (RR.DECLINE_LINES[mine.line] || RR.DECLINE_LINES.next_time) : null,
        waitPos: mine && mine.status === RR.STATUS.WAITLIST ? waiters.findIndex((w) => w.userId === viewerId) + 1 : null,
        holdUntil: mine && mine.status === RR.STATUS.HOLD ? mine.holdUntil : null,
        canAsk: !manage && RR.canAsk(ride, { ...rel, isHost }, t) && !(mine && RR.OPEN_STATUSES.includes(mine.status)),
        canAskAnyway: !check.verifiedOk && c.conditions.allowAskAnyway !== false,
        rideDay: ride.status === 'PLANNED' && inRide && ride.startAt - t < 18 * 3600000 && t - ride.startAt < 24 * 3600000,
        tripId: inRide ? ride.tripId || null : null,
      },
      review: manage ? ((ride.review && ride.review.state) || RR.REVIEW.NONE) : undefined,
      // v3.62 community rides: crew or club wording, the crew check of a member's ride (host and managers only).
      community: { kind: crew.club ? 'club' : 'crew', hostIsManager: !!(host && await CR.memberOf(soda, crew.crewId, host.userId).then((m) => CR.canManage(m)).catch(() => false)) },
      crewCheck: manage && ride.crewCheck ? { state: ride.crewCheck.state, note: ride.crewCheck.note || '' } : null,
      pillionSeats: !!c.pillionSeats, peopleMax: RR.peopleMaxOf(c), pillionsIn: c.pillionsIn || 0,
      ...(await hook('viewExtras', ride, viewerId, { crew, rel, manage, inRide })),
    };
  }

  // ---------------------------------------------------------------- routes
  api.register = ({ r, wrap, requireAdmin }) => {
    const perUser = (req) => req.user?.userId || req.ip;
    const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
    const readLimiter = limiter(60 * 1000, 120, 'Too many requests. Wait a minute.');
    const askLimiter = limiter(DAY, 30, 'Too many ride requests today. Try again tomorrow.');
    const decideLimiter = limiter(60 * 1000, 60, 'Too many changes. Wait a minute.');
    const messageLimiter = limiter(DAY, 20, 'Too many messages to riders today. Try again tomorrow.');
    const reportLimiter = limiter(DAY, 10, 'Too many reports today. Try again tomorrow.');
    const exploreLimiter = limiter(60 * 1000, 60, 'Too many requests. Wait a minute.');
    const noStore = (res) => res.set('Cache-Control', 'no-store');
    const gate = (req, res, next) => (on() ? next() : noStore(res).status(404).json(FEATURE_OFF));
    const sendErr = (res, e) => {
      if (e instanceof RR.ClubRideError || e instanceof CR.CrewError) return res.status(e.status).json({ error: e.message, code: e.code, ...(e.reason ? { reason: e.reason } : {}), ...(e.field ? { field: e.field } : {}), ...(e.key ? { key: e.key } : {}) });
      throw e;
    };
    const P = '/crews/:crewId/rides/:rideId';

    /** { crew, ride, rel } when this viewer may see the club ride, else null (404: never says whether it exists). */
    const load = async (req) => {
      const crewId = String(req.params.crewId || '');
      if (!CR.isCrewId(crewId)) return null;
      const crew = await CR.getCrew(soda, crewId);
      if (!crew) return null;
      const ride = await CR.getRide(soda, crewId, String(req.params.rideId || ''));
      if (!ride || !ride.club) return null;
      const rel = await relation(crew, ride, req.user.userId);
      if (!RR.canSee(ride, { ...rel, isHost: ride.hostId === req.user.userId })) return null;
      return { crew, ride, rel };
    };
    const manager = (found, req) => found.ride.hostId === req.user.userId || found.rel.isManager;

    r.get(P, gate, readLimiter, wrap(async (req, res) => {
      let found = await load(req);
      if (!found) return noStore(res).status(404).json(NOT_FOUND);
      // Lazy linked plan for a rider who is in (the job does the same every few minutes).
      if (!found.ride.tripId && found.ride.club && (await RR.signupOf(soda, found.ride.rideId, req.user.userId) || {}).status === RR.STATUS.IN) {
        const f = await api.ensureLinkedPlan(found.ride).catch(() => null);
        if (f) found = { ...found, ride: f };
      }
      noStore(res).json({ ok: true, ride: await rideView(found.crew, found.ride, req.user.userId, found.rel) });
    }));

    r.post(`${P}/ask`, gate, askLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { crew, ride, rel } = found;
      const me = req.user.userId;
      if (ride.hostId === me) return res.status(409).json({ error: 'You host this ride.', code: 'HOST_RIDE' });
      if (!RR.canAsk(ride, rel, clock())) return res.status(409).json({ error: ride.status === 'CANCELLED' ? 'This ride was cancelled.' : 'This ride is closed.', code: 'RIDE_CLOSED' });
      // v3.62 early join (src/feed_routes.js, switch communityFeed): before "open to everyone" only the chosen groups ask,
      // up to the early seats. Best effort: a failing hook never blocks asking.
      if (typeof api.hooks.askGate === 'function') {
        let gate = null;
        try { gate = await api.hooks.askGate(crew, ride, me); } catch (e) { logger.warn?.(`[club-rides] askGate: ${e.message}`); }
        if (gate && gate.status) return res.status(gate.status).json(gate.body);
      }
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        const note = RR.rideText(b.note, RR.LIMITS.ASK_NOTE_MAX, 'Note to the host', { field: 'note' });
        const prev = await RR.signupOf(soda, ride.rideId, me);
        if (prev && RR.OPEN_STATUSES.includes(prev.status)) return res.json({ ok: true, status: prev.status, already: true });
        if (prev && [RR.STATUS.DECLINED, RR.STATUS.REMOVED].includes(prev.status)) return res.status(403).json({ error: 'The host did not let you in on this ride.', code: 'NOT_THIS_TIME' });
        const ticks = { gear: !!(b.ticks && b.ticks.gear === true), papers: !!(b.ticks && b.ticks.papers === true), rain: !!(b.ticks && b.ticks.rain === true) };
        const facts = await api.factsOf(me);
        const check = RR.checkConditions(ride.club.conditions, facts, ticks);
        const all = await RR.signupsOf(soda, ride.rideId);
        const counts = { asked: all.filter((s) => s.status === RR.STATUS.ASKED).length, waitlist: all.filter((s) => s.status === RR.STATUS.WAITLIST).length };
        // Without Road cred the server cannot check verified rows: never a seat at once, the host decides.
        const club = facts ? ride.club : { ...ride.club, approval: 'ask' };
        const out = RR.askOutcome({ club, check, askAnyway: b.askAnyway === true, counts, wantWaitlist: b.waitlist === true });
        if (out.error) {
          const msg = {
            TICKS_NEEDED: 'Confirm the gear and papers the ride asks for.', CONDITIONS_NOT_MET: 'You do not meet every condition of this ride yet.',
            RIDE_FULL: 'This ride is full.', WAITLIST_FULL: 'The waitlist is full.', ASKING_FULL: 'This ride has too many requests waiting. Try again later.', NOT_FULL: 'There are seats left: ask to join instead.',
          }[out.error];
          return res.status(out.error === 'CONDITIONS_NOT_MET' || out.error === 'TICKS_NEEDED' ? 403 : 409).json({ error: msg, code: out.error, missing: check.missing });
        }
        let status = out.status;
        if (status === RR.STATUS.IN) {
          try { await RR.moveSeats(soda, ride.rideId, +1, clock()); } catch (e) {
            if (e.code !== 'RIDE_FULL') throw e;
            if (!ride.club.waitlist) return res.status(409).json({ error: 'This ride is full.', code: 'RIDE_FULL' });
            status = RR.STATUS.WAITLIST;
          }
        }
        const doc = {
          signupKey: `${ride.rideId}|${me}`, rideId: ride.rideId, crewId: crew.crewId, userId: me, status, note, ticks, missing: check.missing,
          anyway: !check.verifiedOk, needsHost: !check.verifiedOk, at: clock(), waitAt: status === RR.STATUS.WAITLIST ? clock() : 0, decidedAt: status === RR.STATUS.IN ? clock() : 0, role: null, holdUntil: 0,
        };
        await RR.saveSignup(soda, prev, doc);
        const managerIds = [ride.hostId, ...(await CR.membersOf(soda, crew.crewId)).filter((m) => CR.canManage(m)).map((m) => m.userId)];
        const who = shortName(await repo.findUserById(me).catch(() => null));
        if (status === RR.STATUS.ASKED) push(managerIds, 'CLUB_RIDE_REQUEST', { title: ride.title, body: `${who} asked to join${check.verifiedOk ? '' : ' (asked anyway)'}.`, data: { crewId: crew.crewId, rideId: ride.rideId } });
        if (status === RR.STATUS.IN) { push([ride.hostId], 'CLUB_RIDE_REQUEST', { title: ride.title, body: `${who} joined the ride.`, data: { crewId: crew.crewId, rideId: ride.rideId } }); await linkRider(await RR.freshRide(soda, ride.rideId), me, true); }
        res.status(201).json({ ok: true, status });
      } catch (e) { sendErr(res, e); }
    }));

    r.post(`${P}/take`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const s = await RR.signupOf(soda, found.ride.rideId, req.user.userId);
      if (!s || s.status !== RR.STATUS.HOLD || (s.holdUntil || 0) < clock()) return res.status(409).json({ error: 'No seat is held for you now.', code: 'NO_HOLD' });
      await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.IN, holdUntil: 0, decidedAt: clock() });
      await linkRider(await RR.freshRide(soda, found.ride.rideId), req.user.userId, true);
      res.json({ ok: true, status: RR.STATUS.IN });
    }));

    r.post(`${P}/leave`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      res.json({ ok: true, status: await leaveRide(found.ride, req.user.userId) });
    }));

    r.get(`${P}/requests`, gate, readLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found || !manager(found, req)) return noStore(res).status(404).json(NOT_FOUND);
      const { crew, ride } = found;
      const all = (await RR.signupsOf(soda, ride.rideId)).filter((s) => RR.OPEN_STATUSES.includes(s.status));
      const users = await usersByIds(all.map((s) => s.userId));
      const members = new Set((await CR.membersOf(soda, crew.crewId)).map((m) => m.userId));
      const plan = ride.tripId ? await tripsDo(async (t) => ({ p: await t.plan(ride.tripId), m: await t.members(ride.tripId) })) : null;
      const readiness = (uid) => {
        if (!plan || !plan.p) return null;
        const m = (plan.m || []).find((x) => x.userId === uid);
        return m ? require('./trip_plans').readinessOf(plan.p.checklist, m.checks) : null;
      };
      const rows = [];
      for (const s of all) {
        const u = users.get(s.userId);
        if (gone(u)) continue;
        const facts = await api.factsOf(s.userId);
        const check = RR.checkConditions(ride.club.conditions, facts, s.ticks);
        // Tag: member, or the member friend who brought them (short name only).
        let tag = members.has(s.userId) ? { kind: 'member' } : { kind: 'new' };
        if (!members.has(s.userId)) {
          const rel = await F.relationsOf(soda, s.userId).catch(() => new Map());
          const friendIn = [...rel.entries()].find(([k, v]) => v === 'FRIENDS' && members.has(k));
          if (friendIn) { const fu = (await usersByIds([friendIn[0]])).get(friendIn[0]); tag = { kind: 'friend_of', name: fu ? shortName(fu) : '' }; }
        }
        let levelName = null;
        try { if (facts) levelName = require('./road_cred').RIDER_LEVELS[facts.level - 1].name; } catch { /* name optional */ }
        const sf = ride.club.safety;
        rows.push({
          userId: s.userId, name: shortName(u), avatarUrl: avatarOf(u), status: s.status, note: s.note || '', at: s.at, anyway: !!s.anyway,
          level: facts ? facts.level : null, levelName, km: facts ? Math.floor(facts.km) : null, rides: facts ? facts.rides : null, tag,
          check: check.rows, holdUntil: s.status === RR.STATUS.HOLD ? s.holdUntil : null,
          role: sf.leadId === s.userId ? 'LEAD' : sf.sweeperId === s.userId ? 'SWEEPER' : sf.middleIds.includes(s.userId) ? 'MIDDLE' : null,
          ready: s.status === RR.STATUS.IN ? readiness(s.userId) : null,
        });
      }
      const by = (st) => rows.filter((x) => x.status === st);
      noStore(res).json({
        ok: true, seats: ride.club.seats, taken: ride.club.taken || 0, asking: by(RR.STATUS.ASKED), waitlist: [...by(RR.STATUS.HOLD), ...by(RR.STATUS.WAITLIST)],
        roster: by(RR.STATUS.IN).sort((a, b) => (b.role ? 1 : 0) - (a.role ? 1 : 0)), declineLines: Object.entries(RR.DECLINE_LINES).map(([id, text]) => ({ id, text })),
        tripId: ride.tripId || null, review: (ride.review && ride.review.state) || RR.REVIEW.NONE,
      });
    }));

    r.post(`${P}/decide`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const s = await RR.signupOf(soda, found.ride.rideId, String(b.userId || ''));
      if (!s || ![RR.STATUS.ASKED, RR.STATUS.WAITLIST].includes(s.status)) return res.status(404).json({ error: 'No such request.', code: 'NO_REQUEST' });
      const ride = found.ride;
      if (b.approve === true) {
        try { await RR.moveSeats(soda, ride.rideId, +1, clock()); } catch (e) { return sendErr(res, e); }
        await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.IN, decidedAt: clock(), needsHost: false });
        push([s.userId], 'CLUB_RIDE_DECIDED', { title: ride.title, body: `${shortName(req.user)} let you in. The ride is in your calendar and My trips.`, data: { crewId: ride.crewId, rideId: ride.rideId } });
        await linkRider(await RR.freshRide(soda, ride.rideId), s.userId, true);
        return res.json({ ok: true, status: RR.STATUS.IN });
      }
      const line = Object.prototype.hasOwnProperty.call(RR.DECLINE_LINES, b.line) ? b.line : 'next_time';
      await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.DECLINED, decidedAt: clock(), line });
      // A declined rider never learns who decided: the push names the club, not the host.
      push([s.userId], 'CLUB_RIDE_DECIDED', { title: ride.title, body: RR.DECLINE_LINES[line], data: { crewId: ride.crewId, rideId: ride.rideId } });
      res.json({ ok: true, status: RR.STATUS.DECLINED });
    }));

    r.post(`${P}/waitlist/promote`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      const s = await RR.signupOf(soda, found.ride.rideId, String((req.body && req.body.userId) || ''));
      if (!s || s.status !== RR.STATUS.WAITLIST) return res.status(404).json({ error: 'This rider is not waiting.', code: 'NO_REQUEST' });
      try { await RR.moveSeats(soda, found.ride.rideId, +1, clock()); } catch (e) { return sendErr(res, e); }
      await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.IN, decidedAt: clock(), needsHost: false });
      push([s.userId], 'CLUB_RIDE_DECIDED', { title: found.ride.title, body: 'You are in. The ride is in your calendar and My trips.', data: { crewId: found.ride.crewId, rideId: found.ride.rideId } });
      await linkRider(await RR.freshRide(soda, found.ride.rideId), s.userId, true);
      res.json({ ok: true, status: RR.STATUS.IN });
    }));

    r.post(`${P}/roster/role`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const uid = String(b.userId || '');
      const role = b.role === null ? null : String(b.role || '');
      if (role !== null && !RR.ROLES.includes(role)) return res.status(400).json({ error: 'Pick Lead, Sweeper or Middle.', code: 'BAD_ROLE' });
      const s = await RR.signupOf(soda, found.ride.rideId, uid);
      if (uid !== found.ride.hostId && (!s || s.status !== RR.STATUS.IN)) return res.status(409).json({ error: 'Pick a rider who is in.', code: 'NOT_IN' });
      const fresh = await RR.patchRide(soda, found.ride.rideId, (cur) => {
        const x = cur.club.safety;
        const sf = { ...x, leadId: x.leadId === uid ? null : x.leadId, sweeperId: x.sweeperId === uid ? null : x.sweeperId, middleIds: x.middleIds.filter((m) => m !== uid) };
        if (role === 'LEAD') sf.leadId = uid;
        if (role === 'SWEEPER') sf.sweeperId = uid;
        if (role === 'MIDDLE' && sf.middleIds.length < RR.LIMITS.MIDDLES_MAX) sf.middleIds = [...sf.middleIds, uid];
        return { ...cur, club: { ...cur.club, safety: sf } };
      }, clock());
      res.json({ ok: true, safety: { leadId: fresh.club.safety.leadId, sweeperId: fresh.club.safety.sweeperId, middleIds: fresh.club.safety.middleIds } });
    }));

    r.post(`${P}/roster/remove`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      const s = await RR.signupOf(soda, found.ride.rideId, String((req.body && req.body.userId) || ''));
      if (!s || !RR.OPEN_STATUSES.includes(s.status)) return res.status(404).json({ error: 'This rider is not on the ride.', code: 'NOT_IN' });
      const hadSeat = s.status === RR.STATUS.IN || s.status === RR.STATUS.HOLD;
      await RR.saveSignup(soda, s, { ...s, status: RR.STATUS.REMOVED, decidedAt: clock(), holdUntil: 0, line: 'next_time' });
      await hook('riderGone', found.ride, s.userId, 'removed');
      if (hadSeat && s.seat === 'pillion') {
        // v3.62 pillion seats: a pillion frees a people place, not a bike.
        const ride = await RR.movePillions(soda, found.ride.rideId, -1, clock()).catch(() => found.ride);
        await linkRider(ride, s.userId, false);
      } else if (hadSeat) {
        const ride = await RR.moveSeats(soda, found.ride.rideId, -1, clock());
        await linkRider(ride, s.userId, false);
        await offerSeat(await clearRole(ride, s.userId));
      }
      push([s.userId], 'CLUB_RIDE_DECIDED', { title: found.ride.title, body: RR.DECLINE_LINES.next_time, data: { crewId: found.ride.crewId, rideId: found.ride.rideId } });
      res.json({ ok: true, status: RR.STATUS.REMOVED });
    }));

    r.post(`${P}/message`, gate, messageLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        const text = RR.rideText(b.text, RR.LIMITS.MESSAGE_MAX, 'Message', { field: 'text' });
        if (!text) return res.status(400).json({ error: 'Write a short message.', code: 'EMPTY_MESSAGE' });
        const to = ['in', 'asked', 'waitlist', 'all'].includes(b.to) ? b.to : 'in';
        const want = { in: [RR.STATUS.IN], asked: [RR.STATUS.ASKED], waitlist: [RR.STATUS.WAITLIST, RR.STATUS.HOLD], all: RR.OPEN_STATUSES }[to];
        const ids = (await RR.signupsOf(soda, found.ride.rideId)).filter((s) => want.includes(s.status)).map((s) => s.userId).filter((x) => x !== req.user.userId);
        push(ids, 'CLUB_RIDE_MESSAGE', { title: `${shortName(req.user)} · ${found.ride.title}`, body: text, data: { crewId: found.ride.crewId, rideId: found.ride.rideId } });
        // Riders who are in also find it in the ride chat (the linked trip's chat), marked as an announcement.
        if (found.ride.tripId && (to === 'in' || to === 'all')) {
          await require('./chat').postTripAnnouncement(soda, found.ride.tripId, req.user.userId, text, clock()).catch(() => {});
        }
        res.json({ ok: true, sentTo: ids.length });
      } catch (e) { sendErr(res, e); }
    }));

    r.post(`${P}/cancel`, gate, decideLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (!manager(found, req)) return res.status(403).json(NOT_HOST);
      if (found.ride.status !== 'PLANNED') return res.status(409).json({ error: 'This ride was cancelled.', code: 'RIDE_CANCELLED' });
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      try {
        const reason = RR.CANCEL_REASONS.includes(b.reason) ? b.reason : 'other';
        const note = RR.rideText(b.note, RR.LIMITS.CANCEL_NOTE_MAX, 'Note to riders', { field: 'note' });
        const interested = (await CR.rsvpsOf(soda, found.ride.rideId).catch(() => [])).filter((x) => x.answer === 'INTERESTED').map((x) => x.userId);
        await CR.cancelRide(soda, found.ride);
        await api.onCancelled(found.ride, req.user, { reason, note });
        // Riders who only said Interested (v3.60 answer) hear it the old way (CREW_RIDE_CANCELLED).
        const signed = new Set((await RR.signupsOf(soda, found.ride.rideId)).map((s) => s.userId));
        try { require('./push_events').bus.emit('crewRideCancelled', { userIds: interested.filter((x) => !signed.has(x)), crewId: found.crew.crewId, crewName: found.crew.name, rideId: found.ride.rideId, title: found.ride.title, byUserId: req.user.userId }); } catch { /* never in the way */ }
        res.json({ ok: true, status: 'CANCELLED' });
      } catch (e) { sendErr(res, e); }
    }));

    r.post(`${P}/report`, gate, reportLimiter, wrap(async (req, res) => {
      const found = await load(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      if (found.ride.hostId === req.user.userId) return res.status(409).json({ error: 'You host this ride.', code: 'HOST_RIDE' });
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const reason = RR.REPORT_REASONS.includes(b.reason) ? b.reason : null;
      if (!reason) return res.status(400).json({ error: 'Pick a reason.', code: 'BAD_REASON' });
      // The note goes to moderators only; it is kept short and plain (no filter refusal: a report must always arrive).
      const note = CR.cleanText(typeof b.note === 'string' ? b.note : '').slice(0, RR.LIMITS.REPORT_NOTE_MAX);
      const n = await RR.addReport(soda, found.ride, req.user.userId, reason, note, clock());
      const state = (found.ride.review && found.ride.review.state) || RR.REVIEW.NONE;
      if (n >= RR.LIMITS.REPORTS_TO_HIDE && RR.LISTED.has(state)) {
        await RR.patchRide(soda, found.ride.rideId, (cur) => ({ ...cur, review: { ...(cur.review || {}), state: RR.REVIEW.HIDDEN, hiddenAt: clock(), prev: state } }), clock());
        api.audit('CLUB_RIDE_HIDDEN_BY_REPORTS', null, found.ride.rideId, `N=${n}`);
      }
      res.status(201).json({ ok: true });
    }));

    // ---- Explore: public rides that passed review. Area only, counts only (no rider names or ids).
    r.get('/explore/club-rides', gate, exploreLimiter, wrap(async (req, res) => {
      await RR.ensureStore(soda);
      const t = clock();
      const lat = Number(req.query.lat); const lng = Number(req.query.lng);
      const near = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0) ? { lat, lng } : null;
      const maxKm = Math.max(10, Math.min(500, Number(req.query.km) || 150));
      const city = CR.cleanText(typeof req.query.city === 'string' ? req.query.city : '').toLowerCase().slice(0, 40);
      const rows = (await soda.query(CR.COLLECTIONS.rides, { status: 'PLANNED', 'review.state': { $in: [...RR.LISTED] } }, { limit: 1000 })).map((x) => ({ ...x.value, key: x.key }));
      const crews = new Map();
      const out = [];
      for (const ride of rows) {
        if (!ride.club || ride.club.audience !== 'public' || ride.startAt <= t) continue;
        if (await F.blockedEither(soda, req.user.userId, ride.hostId).catch(() => true)) continue;
        if (!crews.has(ride.crewId)) crews.set(ride.crewId, await CR.getCrew(soda, ride.crewId));
        const crew = crews.get(ride.crewId);
        if (!crew) continue;
        const where = ride.club.meetPoint || ride.club.destPoint;
        const km = near && where ? RR.roughKm(near, where) : null;
        if (near && (km === null || km > maxKm)) continue;
        if (!near && city && !(String(crew.city || '').toLowerCase().includes(city) || String(ride.meetName || '').toLowerCase().includes(city))) continue;
        const going = (await RR.signupsOf(soda, ride.rideId)).filter((s) => s.status === RR.STATUS.IN).length;
        out.push({
          rideId: ride.rideId, crewId: ride.crewId, title: ride.title, startAt: ride.startAt, when: whenLabel(ride.startAt), endAt: ride.club.endAt || 0,
          kind: ride.club.rideKind, coverArt: ride.club.coverArt, coverUrl: crew.cover && crew.cover.coverId ? A.avatarUrlOf(crew.cover.coverId) : null,
          clubName: crew.name, clubPhotoUrl: crew.photoId ? A.avatarUrlOf(crew.photoId) : null, clubCity: crew.city || null,
          meetArea: ride.meetName, destName: ride.destName || '', aboutKm: km, seats: ride.club.seats, left: Math.max(0, ride.club.seats - (ride.club.taken || 0)),
          budgetTotal: RR.budgetTotal(ride.club.budget), minLevel: (ride.club.conditions && ride.club.conditions.minLevel) || 1, goingCount: going,
          // v3.62 community rides: crew or club ride; free pillion seats (count only).
          communityKind: crew.club ? 'club' : 'crew', ...(await hook('cardExtras', ride, null)),
        });
      }
      out.sort((a, b) => (a.aboutKm ?? 0) - (b.aboutKm ?? 0) || a.startAt - b.startAt);
      noStore(res).json({ ok: true, rides: out.slice(0, 30) });
    }));

    // ---- web admin: first public rides and hidden rides
    r.get('/admin/club-rides/review', requireAdmin, wrap(async (req, res) => {
      await RR.ensureStore(soda);
      const rows = (await soda.query(CR.COLLECTIONS.rides, { 'review.state': { $in: [RR.REVIEW.PENDING, RR.REVIEW.HIDDEN] } }, { limit: 500 })).map((x) => ({ ...x.value, key: x.key }));
      const out = [];
      for (const ride of rows) {
        if (!ride.club) continue;
        const crew = await CR.getCrew(soda, ride.crewId);
        const reports = await RR.reportsOf(soda, ride.rideId);
        const c = ride.club;
        out.push({
          rideId: ride.rideId, crewId: ride.crewId, clubName: crew ? crew.name : '', title: ride.title, startAt: ride.startAt, status: ride.status, state: ride.review.state, audience: c.audience, meetArea: ride.meetName || '',
          texts: { meetArea: ride.meetName, destName: ride.destName || '', notes: ride.notes || '', about: c.about, included: c.included, notIncluded: c.notIncluded, weatherNote: c.weatherNote, faq: c.faq, budgetNotes: c.budget.map((x) => x.note).filter(Boolean), stops: c.stops.map((x) => x.name), dayPlan: c.dayPlan },
          budgetTotal: RR.budgetTotal(c.budget), reports: reports.map((x) => ({ reason: x.reason, note: x.note, at: x.at })),
        });
      }
      noStore(res).json({ ok: true, rides: out.sort((a, b) => a.startAt - b.startAt) });
    }));

    r.post('/admin/club-rides/:rideId/review', requireAdmin, wrap(async (req, res) => {
      const rideId = String(req.params.rideId || '');
      if (!CR.isRideId(rideId)) return res.status(404).json(NOT_FOUND);
      const ride = await RR.freshRide(soda, rideId);
      if (!ride || !ride.club) return res.status(404).json(NOT_FOUND);
      const approve = !!(req.body && req.body.approve === true);
      const note = CR.cleanText(typeof (req.body && req.body.note) === 'string' ? req.body.note : '').slice(0, 200);
      const state = approve ? RR.REVIEW.APPROVED : RR.REVIEW.REJECTED;
      await RR.patchRide(soda, rideId, (cur) => ({ ...cur, review: { ...(cur.review || {}), state, reviewedAt: clock(), reviewedBy: req.user.userId, note } }), clock());
      if (approve) { try { await CR.patchCrewDoc(soda, ride.crewId, { clubRidesPublicOkAt: clock() }); } catch { /* the next public ride is checked again */ } }
      api.audit(approve ? 'CLUB_RIDE_APPROVED' : 'CLUB_RIDE_REJECTED', req.user.userId, rideId);
      push([ride.hostId], 'CLUB_RIDE_CHANGED', { title: ride.title, body: approve ? 'Your public ride is checked and now shows in Explore.' : 'Your ride stays open to the club, but it is not listed in Explore.', data: { crewId: ride.crewId, rideId } });
      res.json({ ok: true, state });
    }));
  };

  return api;
}

module.exports = { createClubRides, whenLabel, PLAN_WINDOW_MS };
