'use strict';
/**
 * v3.62 operatorsV2 HTTP (switch `operatorsV2` on top of `operators`; off = today's 3.56 console only).
 * Rules and storage: src/operator_trips.js. Called once from operator_routes.attachOperators (same router).
 *
 * Riders (WEB, database only)
 *   GET    /operator-trips                       Events "Operator trips" tab: one card per public trip (next date)
 *   GET    /operator-trips/:ref[?dep=rideId]     trip page + departures + my status (exact meet point only when IN)
 *   POST   /operator-trips/:tripId/departures/:rideId/{ask|leave|waitlist|take|move|move/keep|move-now|feedback}
 *   POST   /operator-trips/:tripId/{interest|report}
 *   GET    /operator-pages/:operatorId           verified business page (facts from ride data; never SOS counts)
 *   POST|DELETE /operator-pages/:operatorId/follow, POST /operator-pages/:operatorId/report
 * Staff (LIVE: under /api/operator/*, the live node, because the live board, check-in, hand-over and SOS read rooms)
 *   GET  /operator/me/mode                        my staff seats (app Operator mode)
 *   GET  /operator/:id/dashboard                  today, live, next 14 days, drafts, requests, needs attention
 *   GET|POST /operator/:id/trips, GET|PATCH /operator/:id/trips/:tripId, POST .../{duplicate|publish|unpublish|departures|materialise}
 *   PATCH /operator/:id/departures/:rideId (seats, pillion seats, early join), PUT .../crew, POST .../cancel
 *   GET  /operator/:id/requests[?rideId], POST /operator/:id/departures/:rideId/requests/:userRef/{confirm|decline},
 *        POST .../moves/:userRef/{confirm|keep}, POST .../waitlist/offer
 *   GET|POST /operator/:id/staff, PATCH|DELETE /operator/:id/staff/:username, PUT /operator/:id/settings
 *   GET  /operator/:id/ops (live board, NO speed), POST /operator/:id/departures/:rideId/message
 *   GET  /operator/:id/lead, GET .../departures/:rideId/roster, POST .../{checkin|medical-reminder|briefing|kit|start|handover|report}
 *   GET  /operator/:id/departures/:rideId/sos/:alertId   (open SOS only; owner, manager, the ride's lead and backup lead; audited)
 * Admin (WEB): POST /admin/operators/:id/verify, GET /admin/operators/:id/reports, POST /admin/operators/:id/reports/resolve
 */
const OP = require('./operators');
const OT = require('./operator_trips');
const RC = require('./road_cred');
const { requireAdmin } = require('./auth');
const { forbiddenTermIn, policyRefusal } = require('./policy_terms');

const HOUR = 3600000;
const DAY = 24 * HOUR;
const IST = 330 * 60000;
const ACTIVE = ['PLANNING', 'STARTED', 'PAUSED'];
const LIVE = ['STARTED', 'PAUSED'];
const V2_OFF = { error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'operatorsV2' };
const NOT_FOUND = { error: 'Trip not found.', code: 'TRIP_NOT_FOUND' };
const DEP_NOT_FOUND = { error: 'Departure not found.', code: 'DEPARTURE_NOT_FOUND' };
const OPS_ROLES = ['OWNER', 'MANAGER'];
/** Preset lines of "Message a trip" (free text passes the trip chat filter). */
const MESSAGE_PRESETS = Object.freeze({
  stop: 'Stop at the next safe spot.', regroup: 'Regroup at the next stop.', van: 'Support van on the way.', clear: 'All clear, ride on.',
});
const SOS_TYPES = new Set(['SOS', 'EMERGENCY', 'CRASH', 'CRASH_OR_EMERGENCY', 'MEDICAL', 'RIDER_DOWN']);

function attachOperatorTrips({ r, repo, convoys, featureFlags, hub, authed, wrap, limiters, helpers, logger = console }) {
  const soda = repo.soda;
  const { readLimiter, writeLimiter } = limiters;
  const { audit, socket, pushOf, metaOf, syncRide, originOf } = helpers;
  const v2On = () => !featureFlags || (featureFlags.isOn('operators') && featureFlags.isOn('operatorsV2'));
  const v2 = (req, res, next) => (v2On() ? next() : res.status(403).set('Cache-Control', 'no-store').json(V2_OFF));
  r.use(['/operator-trips', '/operator-pages'], (req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

  const fail = (res, e) => {
    if (e instanceof OT.TripError || e instanceof OP.OperatorError) {
      const body = { error: e.message, code: e.code };
      for (const k of ['fields', 'limit', 'why', 'opensAt', 'clashes']) if (e[k] !== undefined) body[k] = e[k];
      return res.status(e.status).json(body);
    }
    if (e && e.name === 'ConvoyError') return res.status(e.status || 400).json({ error: e.message, code: e.reason || 'CONVOY_ERROR' });
    throw e;
  };

  // ---- people (short names only; never username as the primary label, never contacts) ----
  const shortName = (u) => require('./social_routes').firstNameOf((u && u.name) || '') || 'A rider';
  const userById = async (id) => (id ? repo.findUserById(id).catch(() => null) : null);
  const usersByIds = async (ids) => {
    const map = new Map();
    for (const id of [...new Set(ids.filter(Boolean))]) { const u = await userById(id); if (u) map.set(id, u); }
    return map;
  };
  const byUsername = async (raw) => {
    const name = typeof raw === 'string' ? raw.trim().replace(/^@/, '') : '';
    if (!name) return null;
    const u = await require('./usernames').findUserByUsername(repo, name).catch(() => null);
    return u && u.status !== 'BLOCKED' ? u : null;
  };
  /** A user from a username or a userId (staff screens pass either). */
  const userRef = async (raw) => {
    const s = String(raw || '');
    const byId = /^[A-Za-z0-9_-]{6,64}$/.test(s) ? await userById(s) : null;
    return byId || byUsername(s);
  };
  const levelOf = async (userId) => {
    const rc = convoys && convoys.roadCred;
    if (!rc || !userId) return null;
    try {
      const doc = await rc.riderDoc(userId);
      const lv = RC.riderLevel(doc.counters || {}, doc.levelHigh || 1);
      return { level: lv.n, levelName: lv.name, km: Math.round(Number((doc.counters || {}).km) || 0) };
    } catch { return null; }
  };
  const initials = (name) => String(name || '').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join('') || 'OP';

  // ---- operator lookups ----
  const staffName = (op, users, uid, roleLabel) => {
    if (!uid) return null;
    const s = OP.staffOf(op).find((x) => x.userId === uid);
    return { userId: uid, name: s && s.hideName ? roleLabel : shortName(users.get(uid)), hidden: !!(s && s.hideName) };
  };
  const pushTo = (ids, msg) => {
    const p = pushOf();
    const list = [...new Set(ids.filter(Boolean))];
    if (!p || typeof p.notifyUsers !== 'function' || !list.length) return;
    Promise.resolve(p.notifyUsers(list, msg)).catch(() => {});
  };
  const tell = (ids, payload, push) => {
    for (const id of new Set(ids.filter(Boolean))) socket(id, payload);
    if (push) pushTo(ids, push);
  };
  const opsIds = (op) => OP.staffOf(op).filter((s) => OPS_ROLES.includes(s.role)).map((s) => s.userId);

  // ======================================================================== early join notice (leased job)
  // OPERATOR_EARLY_JOIN once per departure when its 48 h early-join window opens: followers and past riders of the
  // operator, minus staff and riders who already asked. Same daily cap as community notices (src/feed_store.js,
  // default 3 a day per sender, key `op:<operatorId>`); quiet hours = silent delivery (push prefs). Ids only.
  const FS = require('./feed_store');
  const whenIst = (ms) => {
    const d = new Date(ms + IST);
    const day = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][d.getUTCDay()];
    const mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.getUTCMonth()];
    return `${day} ${d.getUTCDate()} ${mon}, ${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`;
  };
  const pastRidersOf = async (operatorId, now) => (await soda.query(OT.C.requests, { operatorId, status: OT.REQ.IN }, { limit: 20000 }))
    .map((x) => x.value).filter((q) => (q.startsAt || 0) < now).map((q) => q.userId);
  const earlyJoinTick = async (now = Date.now()) => {
    const out = { departures: 0, told: 0 };
    if (!v2On()) return out;
    await OT.ensureStore(soda);
    const rows = await soda.query(OP.C.rides, { v2: true, status: OP.RIDE_STATUS.SCHEDULED, opensAt: { $gt: now, $lte: now + OT.LIMITS.EARLY_MS } }, { limit: 1000 });
    for (const row of rows) {
      const dep = { ...row.value, key: row.key };
      try {
        if (dep.earlyJoin === false || dep.earlyNoticeAt || now >= dep.startsAt) continue;
        const [op, trip] = [await OP.getOperator(soda, dep.operatorId), await OT.getTrip(soda, dep.tripId)];
        // Only verified, public, published trips. A paused / draft trip is looked at again next run (the window is 48 h).
        if (!op || !trip || !OT.publicState(op, trip).ok) continue;
        {
          const asked = new Set((await OT.requestsOfRide(soda, dep.rideId)).map((q) => q.userId));
          const staff = new Set([op.ownerId, ...OP.staffOf(op).map((x) => x.userId)]);
          const pool = [...new Set([...(await OT.followersOf(soda, op.operatorId)), ...(await pastRidersOf(op.operatorId, now))])]
            .filter((uid) => uid && !asked.has(uid) && !staff.has(uid));
          const sender = `op:${op.operatorId}`;
          const to = [];
          for (const uid of pool) {
            const capLeft = (await FS.noticePrefsOf(soda, uid)).dailyCap - await FS.noticesToday(soda, uid, sender, now);
            if (!FS.noticeAllowed({ kind: 'early', follow: null, capLeft, now, concerned: true })) continue;
            await FS.countNotice(soda, uid, sender, now);
            to.push(uid);
          }
          pushTo(to, {
            type: 'OPERATOR_EARLY_JOIN', title: OP.clean(trip.title, 80),
            body: `Early join is open for you until ${whenIst(dep.opensAt)} IST. ${OP.clean(op.name, 40)} confirms each seat.`,
            data: { tripId: trip.tripId, rideId: dep.rideId, operatorId: op.operatorId },
          });
          out.told += to.length;
          out.departures++;
        }
        const cur = await OP.getRide(soda, dep.rideId);
        if (cur) await OP.saveRide(soda, { ...cur, earlyNoticeAt: now });
      } catch (e) { logger.warn?.(`[operator] early join notice: ${e.message}`); }
    }
    return out;
  };
  if (convoys) convoys.operatorTrips = { ...(convoys.operatorTrips || {}), earlyJoinTick };

  // ======================================================================== ops alert fan-out (additive)
  // An SOS goes to the rider's own contacts and 112 first (convoys / SOS paths, untouched). The trip lead, backup lead
  // and operator ops are told IN ADDITION. Nothing here can mute or delay any safety path.
  if (convoys && typeof convoys.on === 'function' && !convoys.__operatorOpsAlerts) {
    convoys.__operatorOpsAlerts = true;
    const seen = new Set();
    convoys.on('event', (gid, ev) => {
      if (!ev || ev.type !== 'ALERT' || !ev.alert || ev.alert.resolved || !v2On()) return;
      const room = convoys.rooms && convoys.rooms.get(gid);
      if (!room || !room.meta || !room.meta.operatorRideId) return;
      const a = ev.alert;
      if (!SOS_TYPES.has(String(a.alertType || 'EMERGENCY').toUpperCase()) || seen.has(a.alertId)) return;
      seen.add(a.alertId);
      if (seen.size > 5000) seen.clear();
      (async () => {
        const ride = await OP.getRide(soda, room.meta.operatorRideId);
        if (!ride) return;
        const op = await OP.getOperator(soda, ride.operatorId);
        if (!op) return;
        const ids = [ride.leadUserId, ride.backupLeadUserId, ...opsIds(op)].filter((id) => id && id !== a.userId);
        const rider = await userById(a.userId);
        pushTo(ids, {
          type: 'OPERATOR_OPS_ALERT', title: `SOS on ${OP.clean(ride.title, 40)}`, body: `${shortName(rider)} pressed SOS. Their own contacts and 112 were alerted first.`,
          priority: 'high', ttlSec: 1800, data: { operatorId: op.operatorId, rideId: ride.rideId, alertId: a.alertId, eventId: `OPERATOR_OPS_ALERT:${a.alertId}` },
        });
      })().catch((e) => logger.warn?.(`[operator-trips] ops alert failed: ${e.message}`));
    });
  }

  // ======================================================================== rider side
  const cardOf = async (op, trip, dep, now) => {
    const seats = dep ? await OT.seatsOf(soda, dep.rideId) : { taken: 0 };
    const deps = await OT.departuresOf(soda, trip.tripId);
    return {
      kind: 'operator_trip', tripId: trip.tripId, slug: trip.slug, title: trip.title, coverArt: trip.coverArt, days: trip.days || 1,
      startArea: trip.startArea || trip.meetArea || '', destinationName: trip.destinationName || '', meetArea: trip.meetArea || '',
      operator: { operatorId: op.operatorId, name: op.name, initials: initials(op.name), verified: !!op.verified, typeLabel: OP.TYPES[op.type], city: op.city },
      rideId: dep ? dep.rideId : null, startsAt: dep ? dep.startsAt : 0, seats: dep ? OT.riderSeats(dep) : 0,
      seatsLeft: dep ? Math.max(0, OT.riderSeats(dep) - seats.taken) : 0, recurring: !!trip.recurrence,
      departures: deps.filter((d) => d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now).length,
      earlyJoin: dep ? dep.earlyJoin !== false && now < (dep.opensAt || 0) && now >= (dep.opensAt || 0) - OT.LIMITS.EARLY_MS : false,
    };
  };
  /** Public trips, next departure each. Adapter for agent C's Events "Operator trips" tab (shape close to EventCard). */
  r.get('/operator-trips', authed, v2, readLimiter, wrap(async (req, res) => {
    const now = Date.now();
    const city = String(req.query.city || '').trim().toLowerCase();
    const out = [];
    for (const trip of await OT.publishedTrips(soda)) {
      const op = await OP.getOperator(soda, trip.operatorId);
      if (!OT.publicState(op, trip).ok) continue;
      if (city && !String(op.city || '').toLowerCase().includes(city)) continue;
      const next = (await OT.departuresOf(soda, trip.tripId)).find((d) => d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now);
      if (!next) continue;
      out.push(await cardOf(op, trip, next, now));
      if (out.length >= 60) break;
    }
    out.sort((a, b) => a.startsAt - b.startsAt);
    res.json({ trips: out, tab: 'Operator trips', arrangementsLine: OT.ARRANGEMENTS_LINE });
  }));

  /**
   * Agent C's Events list (GET /api/events, src/event_cards.js): operator trips as EventCards, one per public trip (its
   * next open departure). The app opens `open.type == 'operatorTrip'` with OperatorTripPage. Area only, no rider names.
   */
  const eventCardOf = async (op, trip, dep, viewerId, now) => {
    const s = await OT.seatsOf(soda, dep.rideId);
    const seats = OT.riderSeats(dep);
    const left = Math.max(0, seats - s.taken);
    const mine = viewerId ? await OT.requestOf(soda, dep.rideId, viewerId) : null;
    const early = viewerId ? (await OT.isFollower(soda, op.operatorId, viewerId)) || (await OT.isPastRider(soda, op.operatorId, viewerId, now)) : false;
    const win = OT.windowOf(dep, now, { early });
    const opensAt = dep.opensAt || 0;
    const earlyOn = dep.earlyJoin !== false && opensAt > now;
    const interested = await OT.interestedIn(soda, trip.tripId);
    return {
      eventId: dep.rideId, title: trip.title, startAt: dep.startsAt, endAt: (trip.days || 1) > 1 ? dep.startsAt + ((trip.days || 1) - 1) * DAY : 0,
      days: trip.days || 1, kind: (trip.days || 1) > 1 ? 'long' : 'destination',
      orgId: op.operatorId, orgName: op.name, orgCity: op.city || null, coverArt: trip.coverArt || null,
      meetArea: trip.meetArea || trip.startArea || '', destName: trip.destinationName || '',
      seats, left, pillionSeatsFree: (dep.pillionSeats || 0) > 0 ? Math.max(0, dep.pillionSeats - s.pillionTaken) : null,
      interestedCount: interested.length, myInterest: !!viewerId && interested.includes(viewerId),
      myStatus: mine && OT.OPEN_REQ.includes(mine.status) ? mine.status : null,
      opensAt: opensAt > now ? opensAt : 0,
      earlyJoin: earlyOn ? {
        opensAt: opensAt - OT.LIMITS.EARLY_MS, everyoneAt: opensAt, seats: OT.earlyCap(dep), taken: 0, groups: ['followers', 'past_riders'],
        phase: now < opensAt - OT.LIMITS.EARLY_MS ? 'before' : 'early', eligible: early,
      } : null,
      state: left <= 0 ? 'full' : win === 'OPEN' ? 'open' : win === 'EARLY' ? 'early' : 'soon',
      open: { type: 'operatorTrip', tripId: trip.tripId, rideId: dep.rideId, operatorId: op.operatorId },
    };
  };
  try {
    require('./event_cards').registerEventSource('operator', async ({ viewerId, now = Date.now() } = {}) => {
      if (!v2On()) return [];
      const out = [];
      for (const trip of await OT.publishedTrips(soda)) {
        const op = await OP.getOperator(soda, trip.operatorId);
        if (!op || !OT.publicState(op, trip).ok) continue;
        const next = (await OT.departuresOf(soda, trip.tripId)).find((d) => d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now);
        if (next) out.push(await eventCardOf(op, trip, next, viewerId, now));
        if (out.length >= 60) break;
      }
      return out;
    });
  } catch (e) { logger.warn?.(`[operator-trips] events source not registered: ${e.message}`); }

  /**
   * Agent B's trip planner (src/trip_planner.js): the itinerary of an operator trip is owned by ('operator', operatorId,
   * tripId), shared by all its departures. Owner and managers edit it (host); the departure's lead / backup may switch
   * Plan B (lead); riders with a seat see the exact stay (rider); askers / waitlist / interested see the public plan.
   */
  if (convoys && convoys.tripPlanner && typeof convoys.tripPlanner.registerOwner === 'function') {
    try {
      convoys.tripPlanner.registerOwner('operator', {
        context: async (operatorId, tripId, viewerId) => {
          if (!v2On()) return null;
          const trip = await OT.getTrip(soda, tripId);
          if (!trip || trip.operatorId !== operatorId) return null;
          const op = await OP.getOperator(soda, operatorId);
          if (!op) return null;
          const now = Date.now();
          const deps = (await OT.departuresOf(soda, tripId)).filter((d) => [OP.RIDE_STATUS.SCHEDULED, OP.RIDE_STATUS.LIVE].includes(d.status));
          const next = deps.find((d) => d.status === OP.RIDE_STATUS.LIVE) || deps.find((d) => d.startsAt > now) || null;
          const staffRole = OP.staffRoleOf(op, viewerId);
          const mine = (await OT.requestsOfUser(soda, viewerId)).filter((q) => q.tripId === tripId && OT.OPEN_REQ.includes(q.status));
          const leads = deps.some((d) => d.leadUserId === viewerId || d.backupLeadUserId === viewerId || (d.leadByDay || []).some((x) => x.userId === viewerId));
          const role = ['OWNER', 'MANAGER'].includes(staffRole) ? 'host'
            : leads ? 'lead'
              : mine.some((q) => q.status === 'IN') ? 'rider'
                : mine.length || (await OT.isInterested(soda, tripId, viewerId)) ? 'interested' : null;
          const ins = next ? (await OT.requestsOfRide(soda, next.rideId)).filter((q) => q.status === 'IN') : [];
          const users = await usersByIds(ins.map((q) => q.userId));
          return {
            title: trip.title, hostId: op.ownerId, role, canView: !!role || !!staffRole || OT.publicState(op, trip).ok,
            tripId: null, startAt: next ? next.startsAt : 0, seats: next ? OT.riderSeats(next) : 0, open: trip.status !== 'ARCHIVED' && deps.length > 0,
            joined: ins.filter((q) => users.has(q.userId)).map((q) => ({ userId: q.userId, name: shortName(users.get(q.userId)) })),
            interested: await OT.interestedIn(soda, tripId),
          };
        },
      });
    } catch (e) { logger.warn?.(`[operator-trips] planner owner not registered: ${e.message}`); }
  }

  // ---- v3.62 pillion consent (only a friend, who says yes; blocks both ways) ----
  const F = require('./friends');
  /** Open requests that name `userId` as the pillion (any answer). */
  const pillionAsksOf = async (userId) => {
    await OT.ensureStore(soda);
    return (await soda.query(OT.C.requests, { pillionUserId: userId }, { limit: 200 })).map((x) => ({ ...x.value, key: x.key })).filter((q) => OT.OPEN_REQ.includes(q.status));
  };
  const blockedPair = async (a, b) => F.blockedEither(soda, a, b).catch(() => true);
  /** My friends (short names) for the "Request a seat" pillion picker. A block removes the friendship (friends.js). */
  const friendsForPillion = async (userId) => {
    const rel = await F.relationsOf(soda, userId).catch(() => new Map());
    const ids = [...rel.entries()].filter(([, v]) => v === 'FRIENDS').map(([k]) => k).slice(0, 50);
    const users = await usersByIds(ids);
    const out = [];
    for (const id of ids) {
      const u = users.get(id);
      if (!u || u.status === 'BLOCKED') continue;
      out.push({ userId: id, name: shortName(u) });
    }
    return out.sort((a, b) => a.name.localeCompare(b.name));
  };
  /** Seats a consented pair on one bike once both are in the live ride (agent A's convoys.seatApprovedPair). */
  const seatPairs = async (dep, groupId) => {
    if (!convoys || typeof convoys.seatApprovedPair !== 'function' || !groupId) return 0;
    const room = await convoys.getRoom(groupId, { required: false }).catch(() => null);
    if (!room) return 0;
    let n = 0;
    for (const q of await OT.requestsOfRide(soda, dep.rideId)) {
      const pid = q.status === 'IN' ? OT.pillionOf(q) : null;
      if (!pid || !room.riders.has(pid) || !room.riders.has(q.userId)) continue;
      if (await blockedPair(q.userId, pid)) continue;
      try { if (await convoys.seatApprovedPair(groupId, pid, q.userId)) n++; } catch (e) { logger.warn?.(`[operator-trips] pillion seat: ${e.message}`); }
    }
    return n;
  };
  if (convoys && typeof convoys.on === 'function' && !convoys.__operatorPillionSeats) {
    convoys.__operatorPillionSeats = true;
    convoys.on('event', (gid, ev) => {
      if (!ev || ev.type !== 'RIDER_UPDATE' || !ev.joined || !v2On()) return;
      const room = convoys.rooms && convoys.rooms.get(gid);
      if (!room || !room.meta || !room.meta.operatorRideId) return;
      (async () => {
        const dep = await OP.getRide(soda, room.meta.operatorRideId);
        if (dep) await seatPairs(dep, gid);
      })().catch((e) => logger.warn?.(`[operator-trips] pillion seat on join: ${e.message}`));
    });
  }

  const loadForRider = async (ref, userId) => {
    const trip = await OT.tripByRef(soda, String(ref || ''));
    if (!trip) return null;
    const op = await OP.getOperator(soda, trip.operatorId);
    if (!op) return null;
    const st = OT.publicState(op, trip);
    const staff = !!OP.staffRoleOf(op, userId);
    let mine = false;
    if (!st.ok && !staff) {
      // Riders with a seat or a request still see the trip (paused / not public any more), nobody else.
      mine = (await OT.requestsOfUser(soda, userId)).some((x) => x.tripId === trip.tripId && (OT.OPEN_REQ.includes(x.status) || x.status === 'CANCELLED'))
        || (await pillionAsksOf(userId)).some((x) => x.tripId === trip.tripId);
      if (!mine) return null;
    }
    return { trip, op, st, staff };
  };

  const departureRow = async (dep, now, early) => {
    const s = await OT.seatsOf(soda, dep.rideId);
    const reqs = await OT.requestsOfRide(soda, dep.rideId);
    const seats = OT.riderSeats(dep);
    return {
      rideId: dep.rideId, depDate: dep.depDate, startsAt: dep.startsAt, status: dep.status, seats, seatsLeft: Math.max(0, seats - s.taken),
      pillionSeats: dep.pillionSeats || 0, pillionLeft: Math.max(0, (dep.pillionSeats || 0) - s.pillionTaken),
      asking: reqs.filter((x) => x.status === 'ASKED').length, waiting: reqs.filter((x) => x.status === 'WAITLIST').length,
      window: OT.windowOf(dep, now, { early }), opensAt: dep.opensAt || 0, earlyAt: dep.earlyJoin !== false ? (dep.opensAt || 0) - OT.LIMITS.EARLY_MS : 0,
      cancelReason: dep.status === OP.RIDE_STATUS.CANCELLED ? dep.cancelReason : '', cancelNote: dep.status === OP.RIDE_STATUS.CANCELLED ? dep.cancelNote : '',
      briefingDone: !!dep.briefingDoneAt,
    };
  };
  const roadCostsFor = (trip) => (trip.roadCosts || []).filter((x) => !(trip.arrangedKinds || []).includes(x.kind));

  r.get('/operator-trips/:ref', authed, v2, readLimiter, wrap(async (req, res) => {
    const found = await loadForRider(req.params.ref, req.user.userId);
    if (!found) return res.status(404).json(NOT_FOUND);
    const { trip, op, st } = found;
    const uid = req.user.userId;
    const now = Date.now();
    const deps = (await OT.departuresOf(soda, trip.tripId)).filter((d) => d.status !== OP.RIDE_STATUS.ENDED || d.startsAt > now - 14 * DAY);
    for (const d of deps) if (d.status === OP.RIDE_STATUS.SCHEDULED) await OT.settleHolds(soda, d, now).catch(() => {});
    const early = (await OT.isFollower(soda, op.operatorId, uid)) || (await OT.isPastRider(soda, op.operatorId, uid, now));
    const rows = [];
    for (const d of deps) rows.push(await departureRow(d, now, early));
    const myReqs = (await OT.requestsOfUser(soda, uid)).filter((x) => x.tripId === trip.tripId);
    const myPillionAsks = (await pillionAsksOf(uid)).filter((x) => x.tripId === trip.tripId);
    const wanted = String(req.query.dep || '');
    const pick = deps.find((d) => d.rideId === wanted)
      || deps.find((d) => myReqs.some((x) => x.rideId === d.rideId && OT.OPEN_REQ.includes(x.status)))
      || deps.find((d) => myPillionAsks.some((x) => x.rideId === d.rideId))
      || deps.find((d) => d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now) || deps[0] || null;
    let crew = null;
    let me = null;
    let going = { count: 0, names: [] };
    if (pick) {
      const synced = await syncRide(pick);
      const users = await usersByIds([synced.leadUserId, synced.backupLeadUserId, synced.sweeperUserId, synced.supportUserId, synced.mechanicUserId]);
      const lv = synced.leadUserId ? await levelOf(synced.leadUserId) : null;
      const blv = synced.backupLeadUserId ? await levelOf(synced.backupLeadUserId) : null;
      crew = {
        lead: synced.leadUserId ? { ...staffName(op, users, synced.leadUserId, 'Trip lead'), levelName: lv ? lv.levelName : '' } : null,
        backupLead: synced.backupLeadUserId ? { ...staffName(op, users, synced.backupLeadUserId, 'Backup lead'), levelName: blv ? blv.levelName : '' } : null,
        sweeper: staffName(op, users, synced.sweeperUserId, 'Sweeper'),
        support: trip.supportVan && trip.supportVan.on ? { van: true, carriesBags: !!trip.supportVan.carriesBags, note: trip.supportVan.note || '', mechanic: staffName(op, users, synced.mechanicUserId || synced.supportUserId, 'Mechanic') } : null,
        leadByDay: (synced.leadByDay || []).map((x) => ({ day: x.day, ...staffName(op, users, x.userId, 'Trip lead') })),
      };
      const mineReq = myReqs.find((x) => x.rideId === pick.rideId) || null;
      const reqs = await OT.requestsOfRide(soda, pick.rideId);
      const ins = reqs.filter((x) => x.status === 'IN');
      const goingUsers = await usersByIds(ins.slice(0, 6).map((x) => x.userId));
      going = { count: ins.length + ins.filter((x) => OT.pillionOf(x)).length, names: ins.slice(0, 6).map((x) => shortName(goingUsers.get(x.userId))) };
      // v3.62 pillion consent: the viewer named as someone's pillion on this date (not a blocked pair).
      let asPillion = reqs.find((x) => OT.OPEN_REQ.includes(x.status) && x.pillionUserId === uid) || null;
      if (asPillion && await blockedPair(uid, asPillion.userId)) asPillion = null;
      const pairIn = !!(asPillion && asPillion.status === 'IN' && OT.pillionOf(asPillion) === uid);
      const pairUsers = await usersByIds([asPillion && asPillion.userId, mineReq && mineReq.pillionUserId]);
      let join = null;
      if (((mineReq && mineReq.status === 'IN') || pairIn) && synced.status === OP.RIDE_STATUS.LIVE && synced.groupId) {
        const meta = await metaOf(synced.groupId);
        if (meta && ACTIVE.includes(meta.tripStatus)) join = { code: meta.joinCode, url: `${originOf(req)}/join/${meta.joinCode}` };
      }
      const weatherCredit = myReqs.find((x) => x.status === 'CANCELLED' && x.weatherMoveUntil > now);
      me = {
        rideId: pick.rideId, status: mineReq ? mineReq.status : null, early, window: OT.windowOf(synced, now, { early }),
        holdUntil: mineReq && mineReq.status === 'HOLD' ? mineReq.holdUntil : 0, holdReason: mineReq && mineReq.status === 'HOLD' ? mineReq.holdReason : '',
        moveTo: mineReq ? mineReq.moveTo : null, line: mineReq && mineReq.status === 'DECLINED' ? mineReq.line : '',
        bike: mineReq ? mineReq.bike : null, withPillion: !!(mineReq && mineReq.pillionUserId),
        // My pillion: short name and answer (ASKED | YES); the exact pickup spot is mine anyway.
        pillion: mineReq && OT.OPEN_REQ.includes(mineReq.status) && mineReq.pillionUserId
          ? { name: shortName(pairUsers.get(mineReq.pillionUserId)), answer: mineReq.pillionAnswer === 'YES' ? 'YES' : 'ASKED', area: mineReq.pillionArea || '', spot: mineReq.pillionSpot || '' }
          : null,
        // Someone named me as their pillion: their short name, the pickup area; the exact spot and the meet point only after my yes.
        pillionInvite: asPillion ? {
          name: shortName(pairUsers.get(asPillion.userId)), answer: OT.pillionOf(asPillion) === uid ? 'YES' : 'ASKED', seat: asPillion.status, area: asPillion.pillionArea || '',
          spot: OT.pillionOf(asPillion) === uid ? asPillion.pillionSpot || '' : null,
        } : null,
        weatherMoveUntil: weatherCredit ? weatherCredit.weatherMoveUntil : 0, weatherFrom: weatherCredit ? weatherCredit.rideId : null,
        // Exact meet point only once the operator confirmed the seat.
        meetPoint: (mineReq && mineReq.status === 'IN') || pairIn ? trip.meetPoint || '' : null, join,
        interested: await OT.isInterested(soda, trip.tripId, uid), following: await OT.isFollower(soda, op.operatorId, uid),
        canFeedback: !!(mineReq && mineReq.status === 'IN' && synced.status === OP.RIDE_STATUS.ENDED),
        // Friends I can name as my pillion (only while I have no open request and this date takes pillions).
        pillionFriends: (synced.pillionSeats || 0) > 0 && !(mineReq && OT.OPEN_REQ.includes(mineReq.status)) && synced.status === OP.RIDE_STATUS.SCHEDULED ? await friendsForPillion(uid) : [],
      };
    }
    res.json({
      trip: {
        tripId: trip.tripId, slug: trip.slug, title: trip.title, summary: trip.summary, days: trip.days || 1, startArea: trip.startArea, destinationName: trip.destinationName,
        distanceKm: trip.distanceKm || 0, meetArea: trip.meetArea, meetTime: trip.meetTime, briefingTime: trip.briefingTime, coverArt: trip.coverArt,
        planId: trip.planId || '', planner: { kind: 'operator', ownerId: op.operatorId, rideId: trip.tripId }, itinerary: trip.itinerary || [], arranged: trip.arranged || [], notArranged: trip.notArranged || [], roadCosts: roadCostsFor(trip),
        conditions: trip.conditions || {}, faq: trip.faq || [], safety: trip.safety || { regroups: [], weatherNote: '' },
        supportVan: trip.supportVan || { on: false }, pillion: (trip.pillionSeats || 0) > 0, recurring: !!trip.recurrence,
      },
      operator: { operatorId: op.operatorId, name: op.name, initials: initials(op.name), typeLabel: OP.TYPES[op.type], city: op.city, verified: !!op.verified },
      public: st.ok, pausedWhy: st.ok ? '' : st.why,
      arrangementsLine: OT.ARRANGEMENTS_LINE, nothingCollected: OT.NOTHING_COLLECTED,
      departures: rows, selected: pick ? pick.rideId : null, crew, me, going,
      privacyLine: 'Staff see your short name, level, verified km, bike and these ticks. Never your phone, e-mail or medical details, unless you press SOS on their trip (each view is logged).',
    });
  }));

  /** Loads trip + departure for a rider write. */
  const riderDep = async (req, res) => {
    const found = await loadForRider(req.params.tripId, req.user.userId);
    const dep = found ? await OT.getDeparture(soda, String(req.params.rideId || '')) : null;
    if (!found || !dep || dep.tripId !== found.trip.tripId) { res.status(404).json(DEP_NOT_FOUND); return null; }
    return { ...found, dep };
  };
  const staffOfDep = (op, dep) => [dep.leadUserId, dep.backupLeadUserId, ...opsIds(op), ...OP.staffOf(op).filter((s) => s.canConfirm && s.role === 'TRIP_LEAD').map((s) => s.userId)];

  r.post('/operator-trips/:tripId/departures/:rideId/ask', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const b = req.body || {};
    let pillionUserId = null;
    if (b.pillionUsername || b.pillionUserId) {
      const pu = await userRef(b.pillionUsername || b.pillionUserId);
      if (!pu) return res.status(404).json({ error: 'We could not find that pillion rider.', code: 'PILLION_NOT_FOUND' });
      // v3.62 pillion consent: only a friend, never across a block (one answer for both, so a block is not revealed).
      if (pu.userId !== req.user.userId && (!(await F.areFriends(soda, req.user.userId, pu.userId).catch(() => false)) || await blockedPair(req.user.userId, pu.userId))) {
        return res.status(403).json({ error: 'You can name a friend as your pillion.', code: 'PILLION_NOT_FRIEND' });
      }
      pillionUserId = pu.userId;
    }
    const early = (await OT.isFollower(soda, x.op.operatorId, req.user.userId)) || (await OT.isPastRider(soda, x.op.operatorId, req.user.userId));
    let out;
    try { out = await OT.ask(soda, { op: x.op, trip: x.trip, dep: x.dep, userId: req.user.userId, body: { ...b, pillionUserId }, early }); } catch (e) { return fail(res, e); }
    if (!out.already && out.req.pillionUserId) {
      // The pillion is asked first; staff can confirm only after their yes. Ids only, never the pickup spot.
      tell([out.req.pillionUserId], { type: 'PILLION_ASK', tripId: x.trip.tripId, rideId: x.dep.rideId, kind: 'operator' },
        { type: 'PILLION_ASK', title: OP.clean(x.trip.title, 60), body: `${shortName(req.user)} asks you to ride pillion on ${OT.istDate(x.dep.startsAt)}. Say yes or no.`, data: { tripId: x.trip.tripId, rideId: x.dep.rideId, kind: 'operator' } });
    }
    if (!out.already) {
      tell(staffOfDep(x.op, x.dep), { type: 'OPERATOR_SEAT_REQUEST', operatorId: x.op.operatorId, rideId: x.dep.rideId },
        { type: 'OPERATOR_SEAT_REQUEST', title: 'New seat request', body: `${OP.clean(x.trip.title, 40)}, ${OT.istDate(x.dep.startsAt)}`, data: { operatorId: x.op.operatorId, rideId: x.dep.rideId } });
    }
    res.status(out.already ? 200 : 201).json({ status: out.req.status, early: out.req.early });
  }));
  /** v3.62 pillion consent: the named friend says yes or no ({ yes }). No any time before the ride takes them off. */
  r.post('/operator-trips/:tripId/departures/:rideId/pillion', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const uid = req.user.userId;
    const yes = !!(req.body && req.body.yes === true);
    const q = await OT.requestAsPillion(soda, x.dep.rideId, uid);
    if (!q) return res.status(404).json({ error: 'There is no pillion seat waiting for you.', code: 'NO_PILLION_ASK' });
    // Friends only and never across a block, checked again on the yes (older requests named anyone; unfriend after the ask).
    if (yes && (await blockedPair(uid, q.userId) || !(await F.areFriends(soda, uid, q.userId).catch(() => false)))) return res.status(404).json({ error: 'There is no pillion seat waiting for you.', code: 'NO_PILLION_ASK' });
    const own = yes ? await OT.requestOf(soda, x.dep.rideId, uid) : null;
    if (own && OT.OPEN_REQ.includes(own.status)) {
      return res.status(409).json({ error: 'You already have your own request on this date.', code: 'ALREADY_ASKED' });
    }
    let out;
    try { out = await OT.answerPillion(soda, x.dep, q, yes); } catch (e) { return fail(res, e); }
    const title = OP.clean(x.trip.title, 60);
    tell([q.userId], { type: 'PILLION_ANSWER', tripId: x.trip.tripId, rideId: x.dep.rideId, kind: 'operator', yes },
      { type: 'PILLION_ANSWER', title, body: yes ? `${shortName(req.user)} said yes to riding pillion. ${OP.clean(x.op.name, 40)} can now confirm your seats.` : `${shortName(req.user)} cannot ride pillion this time. Your request stays, for you only.`, data: { tripId: x.trip.tripId, rideId: x.dep.rideId, kind: 'operator' } });
    if (yes && q.status === 'ASKED') {
      tell(staffOfDep(x.op, x.dep), { type: 'OPERATOR_SEAT_REQUEST', operatorId: x.op.operatorId, rideId: x.dep.rideId }, null);
    }
    if (out.freed && x.dep.status === OP.RIDE_STATUS.SCHEDULED) {
      const offered = await OT.offerNext(soda, x.dep);
      if (offered) tellOffer(x, offered);
    }
    res.json({ answer: yes ? 'YES' : 'NO', status: out.req.status });
  }));
  r.post('/operator-trips/:tripId/departures/:rideId/leave', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const mine = await OT.requestOf(soda, x.dep.rideId, req.user.userId);
    if (!mine) return res.status(404).json({ error: 'You have no request on this departure.', code: 'NOT_FOUND' });
    let out;
    try { out = await OT.leave(soda, x.dep, mine); } catch (e) { return fail(res, e); }
    if (out.freed && x.dep.status === OP.RIDE_STATUS.SCHEDULED) {
      const offered = await OT.offerNext(soda, x.dep);
      if (offered) tellOffer(x, offered);
    }
    res.json({ status: out.req.status });
  }));
  const tellOffer = (x, offered) => tell([offered.userId], { type: 'OPERATOR_SEAT_OFFERED', tripId: x.trip.tripId, rideId: offered.rideId, holdUntil: offered.holdUntil },
    { type: 'OPERATOR_SEAT_OFFERED', title: 'A seat is held for you', body: `${OP.clean(x.trip.title, 40)}: take it within ${offered.holdReason === 'WEATHER' ? '24 hours' : '2 hours'}.`, data: { tripId: x.trip.tripId, rideId: offered.rideId } });
  r.post('/operator-trips/:tripId/departures/:rideId/waitlist', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    let out;
    try { out = await OT.joinWaitlist(soda, { op: x.op, trip: x.trip, dep: x.dep, userId: req.user.userId }); } catch (e) { return fail(res, e); }
    res.status(out.already ? 200 : 201).json({ status: out.req.status });
  }));
  r.post('/operator-trips/:tripId/departures/:rideId/take', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    await OT.settleHolds(soda, x.dep).catch(() => {});
    const mine = await OT.requestOf(soda, x.dep.rideId, req.user.userId);
    if (!mine) return res.status(404).json({ error: 'No seat is held for you.', code: 'NO_HOLD' });
    let out;
    try { out = await OT.take(soda, x.dep, mine); } catch (e) { return fail(res, e); }
    // A weather hold taken: the cancelled departure's credit is used up.
    if (mine.holdReason === 'WEATHER' && mine.movedFrom) {
      const old = await OT.requestOf(soda, mine.movedFrom, req.user.userId);
      if (old && old.weatherMoveUntil) await OT.putRequest(soda, { ...old, weatherMoveUntil: 0 });
    }
    res.json({ status: out.status });
  }));
  r.post('/operator-trips/:tripId/departures/:rideId/move', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const mine = await OT.requestOf(soda, x.dep.rideId, req.user.userId);
    const to = await OT.getDeparture(soda, String((req.body && req.body.toRideId) || ''));
    if (!mine) return res.status(404).json({ error: 'You have no seat on this departure.', code: 'NOT_IN' });
    let out;
    try { out = await OT.askMove(soda, x.dep, to, mine); } catch (e) { return fail(res, e); }
    tell(staffOfDep(x.op, x.dep), { type: 'OPERATOR_SEAT_REQUEST', operatorId: x.op.operatorId, rideId: x.dep.rideId, move: true },
      { type: 'OPERATOR_SEAT_REQUEST', title: 'Move asked', body: `${OP.clean(x.trip.title, 40)}: ${OT.istDate(x.dep.startsAt)} to ${OT.istDate(to.startsAt)}`, data: { operatorId: x.op.operatorId, rideId: x.dep.rideId } });
    res.json({ status: out.status, moveTo: out.moveTo });
  }));
  r.post('/operator-trips/:tripId/departures/:rideId/move/keep', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const mine = await OT.requestOf(soda, x.dep.rideId, req.user.userId);
    if (!mine || !mine.moveTo) return res.status(404).json({ error: 'No move is waiting.', code: 'NO_MOVE' });
    await OT.putRequest(soda, { ...mine, moveTo: null });
    res.json({ status: mine.status, moveTo: null });
  }));
  /** One-tap move after a weather cancel: within 24 h, straight onto another date with room (no new approval). */
  r.post('/operator-trips/:tripId/departures/:rideId/move-now', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const now = Date.now();
    const credit = await OT.requestOf(soda, x.dep.rideId, req.user.userId);
    if (!credit || credit.status !== 'CANCELLED' || !(credit.weatherMoveUntil > now)) return res.status(409).json({ error: 'The one-tap move is only for 24 hours after a weather cancel.', code: 'NO_WEATHER_MOVE' });
    const to = await OT.getDeparture(soda, String((req.body && req.body.toRideId) || ''));
    if (!to || to.tripId !== x.trip.tripId || to.status !== OP.RIDE_STATUS.SCHEDULED) return res.status(422).json({ error: 'Pick another date of this trip.', code: 'BAD_MOVE' });
    // Another auto-held seat on a different date goes back first.
    for (const other of (await OT.requestsOfUser(soda, req.user.userId)).filter((q) => q.tripId === x.trip.tripId && q.status === 'HOLD' && q.holdReason === 'WEATHER' && q.rideId !== to.rideId)) {
      const od = await OT.getDeparture(soda, other.rideId);
      if (od) await OT.leave(soda, od, other).catch(() => {});
    }
    let out;
    try { out = await OT.doMove(soda, x.dep, to, credit, now, { fromCancelled: true }); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.departure_weather_move', x.op.operatorId, { from: x.dep.rideId, to: to.rideId });
    res.json({ status: out.req.status, rideId: to.rideId });
  }));
  r.post('/operator-trips/:tripId/interest', authed, v2, writeLimiter, wrap(async (req, res) => {
    const found = await loadForRider(req.params.tripId, req.user.userId);
    if (!found) return res.status(404).json(NOT_FOUND);
    const on = await OT.setInterest(soda, found.trip.tripId, req.user.userId, !!(req.body && req.body.on !== false));
    res.json({ interested: on });
  }));
  r.post('/operator-trips/:tripId/departures/:rideId/feedback', authed, v2, writeLimiter, wrap(async (req, res) => {
    const x = await riderDep(req, res); if (!x) return;
    const dep = await syncRide(x.dep);
    let doc;
    try { doc = await OT.giveFeedback(soda, { dep, userId: req.user.userId, body: req.body || {} }); } catch (e) { return fail(res, e); }
    // "Something felt unsafe? Tell CoRoute privately": the safety review queue (a report, private).
    if (req.body && req.body.unsafe === true) {
      await OT.addReport(soda, { op: x.op, userId: req.user.userId, reason: 'UNSAFE', note: req.body.unsafeNote || '', tripId: x.trip.tripId }).catch(() => {});
    }
    res.status(201).json({ kudos: doc.kudos, tags: doc.tags });
  }));
  const reportHandler = (scope) => wrap(async (req, res) => {
    const b = req.body || {};
    let op; let tripId = null;
    if (scope === 'trip') {
      const found = await loadForRider(req.params.tripId, req.user.userId);
      if (!found) return res.status(404).json(NOT_FOUND);
      op = found.op; tripId = found.trip.tripId;
    } else {
      op = await OP.getOperator(soda, String(req.params.operatorId || ''));
      if (!op || OP.effectiveStatus(op) === OP.STATUS.PENDING) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    }
    let out;
    try { out = await OT.addReport(soda, { op, userId: req.user.userId, reason: String(b.reason || '').toUpperCase(), note: b.note, tripId }); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.reported', op.operatorId, { reason: out.report.reason, open: out.open, paused: out.paused });
    if (out.paused && !op.publicPaused) {
      // Riders with a confirmed seat are told plainly; live rides keep running.
      const users = [];
      for (const t of await OT.tripsOf(soda, op.operatorId)) {
        for (const d of await OT.departuresOf(soda, t.tripId)) {
          if (d.status !== OP.RIDE_STATUS.SCHEDULED) continue;
          for (const q of await OT.requestsOfRide(soda, d.rideId)) if (q.status === 'IN') users.push(q.userId);
        }
      }
      tell(users, { type: 'OPERATOR_TRIP_CHANGED', operatorId: op.operatorId, paused: true },
        { type: 'OPERATOR_TRIP_CHANGED', title: 'Upcoming trips are paused', body: 'Your seat is kept. We tell you as soon as it changes.', data: { operatorId: op.operatorId } });
    }
    res.status(201).json({ ok: true, line: 'Reports are private. Thank you for telling us.' });
  });
  r.post('/operator-trips/:tripId/report', authed, v2, writeLimiter, reportHandler('trip'));
  r.post('/operator-pages/:operatorId/report', authed, v2, writeLimiter, reportHandler('operator'));

  // ---- business page ----
  r.get('/operator-pages/:operatorId', authed, v2, readLimiter, wrap(async (req, res) => {
    const op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    const uid = req.user.userId;
    const own = !!(op && OP.staffRoleOf(op, uid));
    const listed = op && OP.effectiveStatus(op) === OP.STATUS.APPROVED && op.verified && OP.PUBLIC_TYPES.includes(op.type);
    const visible = op && (listed || (own && [OP.STATUS.APPROVED, OP.STATUS.SUSPENDED].includes(op.status)) || (op.status === OP.STATUS.SUSPENDED && op.verified));
    if (!visible) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    const now = Date.now();
    const trips = await OT.tripsOf(soda, op.operatorId);
    const rides = await OP.ridesOf(soda, op.operatorId);
    const feedback = await OT.feedbackOf(soda, op.operatorId);
    const followers = (await OT.followersOf(soda, op.operatorId)).length;
    const checkinRides = new Set();
    const ended = rides.filter((x) => x.status === OP.RIDE_STATUS.ENDED);
    for (const x of ended) {
      if (x.v2 && (await OT.checkinsOf(soda, x.rideId)).length) checkinRides.add(x.rideId);
      if (x.v2 && !x.attendance) x.inCount = (await OT.requestsOfRide(soda, x.rideId)).filter((q) => q.status === 'IN').length;
    }
    const levels = new Map();
    for (const lid of [...new Set(ended.map((x) => x.leadUserId).filter(Boolean))]) { const lv = await levelOf(lid); if (lv) levels.set(lid, lv.level); }
    const facts = OT.pageFacts({ rides, feedback, followers, checkinRides, trips, levels });
    const upcoming = [];
    const st = { ok: listed && !op.publicPaused };
    if (st.ok || own) {
      for (const trip of trips.filter((t) => t.status === OT.TRIP_STATUS.PUBLISHED)) {
        const next = (await OT.departuresOf(soda, trip.tripId)).find((d) => d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now);
        if (!next) continue;
        const card = await cardOf(op, trip, next, now);
        const users = await usersByIds([next.leadUserId]);
        card.lead = staffName(op, users, next.leadUserId, 'Trip lead');
        upcoming.push(card);
      }
      upcoming.sort((a, b) => a.startsAt - b.startsAt);
    }
    const staff = OP.staffOf(op).filter((s) => ['TRIP_LEAD', 'SUPPORT'].includes(s.role));
    const staffUsers = await usersByIds(staff.map((s) => s.userId));
    res.json({
      operator: {
        operatorId: op.operatorId, name: op.name, initials: initials(op.name), type: op.type, typeLabel: OP.TYPES[op.type], city: op.city, verified: !!op.verified,
        since: op.validFrom || op.createdAt || 0, about: op.description || '', paused: !!op.publicPaused || op.status === OP.STATUS.SUSPENDED,
      },
      own, verification: own && !op.verified ? 'IN_PROGRESS' : (op.verified ? 'VERIFIED' : 'NONE'),
      facts, upcoming: upcoming.slice(0, 12),
      leads: staff.map((s) => ({ name: s.hideName ? OP.STAFF_ROLES[s.role] : shortName(staffUsers.get(s.userId)), role: OP.STAFF_ROLES[s.role] })),
      me: { following: await OT.isFollower(soda, op.operatorId, uid) },
      tags: OT.TAGS, reportReasons: OT.REPORT_REASONS,
    });
  }));
  r.post('/operator-pages/:operatorId/follow', authed, v2, writeLimiter, wrap(async (req, res) => {
    const op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    if (!op || !op.verified || OP.effectiveStatus(op) !== OP.STATUS.APPROVED) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    await OT.setFollow(soda, op.operatorId, req.user.userId, true);
    res.status(201).json({ following: true });
  }));
  r.delete('/operator-pages/:operatorId/follow', authed, v2, writeLimiter, wrap(async (req, res) => {
    await OT.setFollow(soda, String(req.params.operatorId || ''), req.user.userId, false);
    res.json({ following: false });
  }));

  // ======================================================================== staff side
  /**
   * Loads req.op, req.staffRole. `roles`: allowed staff roles ([] = any staff). `dep`: also admits the departure's
   * crew listed in `crew` (lead, backup, sweeper, support, mechanic). Suspended: 403 (live rides keep running in the
   * convoy, untouched). Expired: read only.
   */
  const staff = ({ roles = [], write = false, dep = false, crew = ['lead', 'backup'] } = {}) => wrap(async (req, res, next) => {
    let op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    if (op && (op.staff || []).some((s) => s.removeAfterRide)) {
      const rides = await OP.ridesOf(soda, op.operatorId);
      op = await sweepRemovals(soda, op, async (uid) => {
        for (const x of rides) if (x.status === OP.RIDE_STATUS.LIVE && x.leadUserId === uid && (await syncRide(x)).status === OP.RIDE_STATUS.LIVE) return true;
        return false;
      });
    }
    const role = op && OP.staffRoleOf(op, req.user.userId);
    if (!op || !role || ![OP.STATUS.APPROVED, OP.STATUS.SUSPENDED].includes(op.status)) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    const st = OP.effectiveStatus(op);
    if (st === OP.STATUS.SUSPENDED) return res.status(403).json({ error: 'This operator account is suspended.', code: 'OPERATOR_SUSPENDED', reason: op.reason || '' });
    if (write && st === 'EXPIRED') return res.status(403).json({ error: 'This operator account has expired. Contact CoRoute to extend it.', code: 'OPERATOR_EXPIRED' });
    req.op = op; req.staffRole = role;
    if (dep) {
      const d = await OT.getDeparture(soda, String(req.params.rideId || ''));
      if (!d || d.operatorId !== op.operatorId) return res.status(404).json(DEP_NOT_FOUND);
      req.dep = await syncRide(d);
      const map = { lead: req.dep.leadUserId, backup: req.dep.backupLeadUserId, sweeper: req.dep.sweeperUserId, support: req.dep.supportUserId, mechanic: req.dep.mechanicUserId };
      const onCrew = crew.some((k) => map[k] === req.user.userId) || (crew.includes('lead') && (req.dep.leadByDay || []).some((x) => x.userId === req.user.userId));
      if (!(roles.length === 0 || roles.includes(role) || onCrew)) return res.status(403).json({ error: 'Your staff role cannot do this.', code: 'ROLE_NOT_ALLOWED' });
      req.onCrew = onCrew;
    } else if (roles.length && !roles.includes(role)) {
      return res.status(403).json({ error: 'Your staff role cannot do this.', code: 'ROLE_NOT_ALLOWED' });
    }
    next();
  });
  const S = '/operator/:operatorId';
  const D = `${S}/departures/:rideId`;

  r.get('/operator/me/mode', authed, v2, readLimiter, wrap(async (req, res) => {
    const out = [];
    for (const row of await soda.query(OP.C.operators, {}, { limit: 5000 })) {
      const op = { ...row.value, key: row.key };
      const role = OP.staffRoleOf(op, req.user.userId);
      if (!role || ![OP.STATUS.APPROVED, OP.STATUS.SUSPENDED].includes(op.status)) continue;
      out.push({ operatorId: op.operatorId, name: op.name, initials: initials(op.name), typeLabel: OP.TYPES[op.type], role, roleLabel: OP.STAFF_ROLES[role], status: OP.effectiveStatus(op), verified: !!op.verified });
    }
    res.json({ operators: out, note: 'Trips, recurring dates and team roles are set up on the operator web console. Here: day-to-day operations.' });
  }));

  // ---- trips ----
  const tripView = async (trip, op) => {
    const deps = await OT.departuresOf(soda, trip.tripId);
    const users = await usersByIds(deps.flatMap((d) => OT.crewIds(d)));
    const rows = [];
    for (const d of deps) {
      const s = await OT.seatsOf(soda, d.rideId);
      const reqs = await OT.requestsOfRide(soda, d.rideId);
      rows.push({
        rideId: d.rideId, depDate: d.depDate, startsAt: d.startsAt, status: d.status, maxRiders: d.maxRiders, seats: OT.riderSeats(d), taken: s.taken,
        pillionSeats: d.pillionSeats || 0, pillionTaken: s.pillionTaken, earlyJoin: d.earlyJoin !== false, opensAt: d.opensAt,
        confirmed: reqs.filter((q) => q.status === 'IN').length, asking: reqs.filter((q) => q.status === 'ASKED').length, waiting: reqs.filter((q) => q.status === 'WAITLIST').length,
        lead: staffName(op, users, d.leadUserId, 'Trip lead'), backupLead: staffName(op, users, d.backupLeadUserId, 'Backup lead'),
        sweeper: staffName(op, users, d.sweeperUserId, 'Sweeper'), support: staffName(op, users, d.supportUserId, 'Support'), mechanic: staffName(op, users, d.mechanicUserId, 'Mechanic'),
        leadByDay: (d.leadByDay || []).map((x) => ({ day: x.day, ...staffName(op, users, x.userId, 'Trip lead') })), cancelReason: d.cancelReason || '',
      });
    }
    return { ...trip, key: undefined, departures: rows, checklist: OT.publishChecklist(op, trip, deps.filter((d) => d.status === OP.RIDE_STATUS.SCHEDULED)), arrangementsLine: OT.ARRANGEMENTS_LINE };
  };
  r.get(`${S}/trips`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const trips = await OT.tripsOf(soda, req.op.operatorId);
    const out = [];
    for (const t of trips) {
      const deps = await OT.departuresOf(soda, t.tripId);
      out.push({ tripId: t.tripId, title: t.title, days: t.days, status: t.status, recurring: !!t.recurrence, departures: deps.filter((d) => d.status === OP.RIDE_STATUS.SCHEDULED).length, updatedAt: t.updatedAt });
    }
    res.json({ trips: out, verified: !!req.op.verified, publicType: OP.PUBLIC_TYPES.includes(req.op.type), paused: !!req.op.publicPaused, limits: req.op.limits });
  }));
  r.post(`${S}/trips`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    let trip;
    try {
      const fields = OT.validateTrip(req.body || {}, req.op);
      trip = await OT.createTrip(soda, req.op, req.user.userId, fields);
      if (trip.recurrence) await OT.materialise(soda, req.op, trip, req.user.userId);
    } catch (e) { return fail(res, e); }
    await audit(req, 'operator.trip_create', req.op.operatorId, { tripId: trip.tripId, title: trip.title });
    res.status(201).json({ trip: await tripView(trip, req.op) });
  }));
  const tripOf = async (req) => {
    const t = await OT.getTrip(soda, String(req.params.tripId || ''));
    return t && t.operatorId === req.op.operatorId ? t : null;
  };
  r.get(`${S}/trips/:tripId`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    // Top up the recurring departures (60 days ahead) on read; a leased job is not needed for that window.
    if (t.recurrence && t.status === OT.TRIP_STATUS.PUBLISHED && OPS_ROLES.includes(req.staffRole)) await OT.materialise(soda, req.op, t, req.user.userId).catch(() => {});
    const view = await tripView(t, req.op);
    if (!OPS_ROLES.includes(req.staffRole)) delete view.meetPoint;
    res.json({ trip: view });
  }));
  r.patch(`${S}/trips/:tripId`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    let next;
    try {
      const fields = OT.validateTrip({ ...(req.body || {}), __current: t }, req.op, { partial: true });
      next = await OT.saveTrip(soda, { ...t, ...fields });
      if (next.recurrence) await OT.materialise(soda, req.op, next, req.user.userId);
    } catch (e) { return fail(res, e); }
    await audit(req, 'operator.trip_update', req.op.operatorId, { tripId: t.tripId });
    // Plan edits reach every future departure: one change notice per rider with a seat or a request.
    if (t.status === OT.TRIP_STATUS.PUBLISHED && ['itinerary', 'meetPoint', 'meetTime', 'meetArea', 'arranged', 'notArranged'].some((k) => req.body && req.body[k] !== undefined)) {
      const ids = [];
      for (const d of await OT.departuresOf(soda, t.tripId)) if (d.status === OP.RIDE_STATUS.SCHEDULED) for (const q of await OT.requestsOfRide(soda, d.rideId)) if (OT.OPEN_REQ.includes(q.status)) ids.push(q.userId);
      tell(ids, { type: 'OPERATOR_TRIP_CHANGED', tripId: t.tripId }, { type: 'OPERATOR_TRIP_CHANGED', title: `${OP.clean(t.title, 40)}: plan updated`, body: 'Open the trip to see what changed.', data: { tripId: t.tripId } });
    }
    res.json({ trip: await tripView(next, req.op) });
  }));
  r.post(`${S}/trips/:tripId/duplicate`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    const copy = await OT.duplicateTrip(soda, req.op, t, req.user.userId);
    await audit(req, 'operator.trip_duplicate', req.op.operatorId, { from: t.tripId, tripId: copy.tripId });
    res.status(201).json({ trip: await tripView(copy, req.op) });
  }));
  r.post(`${S}/trips/:tripId/publish`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    const deps = (await OT.departuresOf(soda, t.tripId)).filter((d) => d.status === OP.RIDE_STATUS.SCHEDULED);
    const chk = OT.publishChecklist(req.op, t, deps);
    if (!req.op.verified) return res.status(409).json({ error: 'Your business must be verified by CoRoute before trips go public.', code: 'NOT_VERIFIED', checklist: chk });
    if (!chk.canPublish) return res.status(409).json({ error: 'Finish the checklist before it goes public.', code: 'CHECKLIST', checklist: chk });
    if (req.op.publicPaused) return res.status(409).json({ error: 'Public trips are paused until CoRoute reviews the reports.', code: 'TRIP_PAUSED' });
    const term = forbiddenTermIn(`${t.title}\n${t.summary}\n${(t.arranged || []).join('\n')}\n${(t.notArranged || []).join('\n')}`);
    if (term) return res.status(422).json({ error: policyRefusal(term, 'This trip'), code: 'PLAY_POLICY' });
    const first = t.status !== OT.TRIP_STATUS.PUBLISHED;
    const next = await OT.saveTrip(soda, { ...t, status: OT.TRIP_STATUS.PUBLISHED, publishedAt: t.publishedAt || Date.now() });
    if (next.recurrence) await OT.materialise(soda, req.op, next, req.user.userId).catch(() => {});
    await audit(req, 'operator.trip_publish', req.op.operatorId, { tripId: t.tripId, departures: deps.length });
    if (first) {
      const followers = await OT.followersOf(soda, req.op.operatorId);
      pushTo(followers, { type: 'OPERATOR_NEW_TRIP', title: `New trip from ${OP.clean(req.op.name, 40)}`, body: OP.clean(t.title, 80), data: { tripId: t.tripId, operatorId: req.op.operatorId } });
    }
    res.json({ trip: await tripView(next, req.op) });
  }));
  r.post(`${S}/trips/:tripId/unpublish`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    const next = await OT.saveTrip(soda, { ...t, status: OT.TRIP_STATUS.DRAFT });
    await audit(req, 'operator.trip_unpublish', req.op.operatorId, { tripId: t.tripId });
    res.json({ trip: await tripView(next, req.op) });
  }));
  r.post(`${S}/trips/:tripId/departures`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    let dep;
    try { dep = await OT.addDeparture(soda, req.op, t, String((req.body && req.body.date) || ''), req.user.userId); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.departure_add', req.op.operatorId, { tripId: t.tripId, rideId: dep.rideId, date: dep.depDate });
    res.status(201).json({ rideId: dep.rideId, depDate: dep.depDate, startsAt: dep.startsAt });
  }));
  r.post(`${S}/trips/:tripId/materialise`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true }), wrap(async (req, res) => {
    const t = await tripOf(req);
    if (!t) return res.status(404).json(NOT_FOUND);
    const out = await OT.materialise(soda, req.op, t, req.user.userId);
    res.json({ created: out.created.map((d) => d.depDate), skipped: out.skipped });
  }));

  // ---- departures: seats, crew, cancel ----
  r.patch(D, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: [] }), wrap(async (req, res) => {
    const d = req.dep;
    if (d.status !== OP.RIDE_STATUS.SCHEDULED) return res.status(409).json({ error: 'Only a departure that has not started can change.', code: 'NOT_SCHEDULED' });
    const b = req.body || {};
    const s = await OT.seatsOf(soda, d.rideId);
    const patch = {};
    if (b.maxRiders !== undefined) {
      const n = Math.floor(Number(b.maxRiders));
      if (!Number.isFinite(n) || n < 2 || n > req.op.limits.maxRidersPerRide) return res.status(422).json({ error: `Seats: 2 to ${req.op.limits.maxRidersPerRide} riders with the lead.`, code: 'BAD_SEATS' });
      // Seat-lower guard: never below the seats already confirmed or held.
      if (n - 1 < s.taken) return res.status(409).json({ error: `${s.taken} seats are already confirmed or held. Seats can't go lower than that.`, code: 'SEATS_BELOW_TAKEN', taken: s.taken });
      patch.maxRiders = n;
    }
    if (b.pillionSeats !== undefined) {
      const n = Math.max(0, Math.min(OT.LIMITS.MAX_PILLION, Math.floor(Number(b.pillionSeats)) || 0));
      if (n < s.pillionTaken) return res.status(409).json({ error: 'Pillion seats are already confirmed past that.', code: 'SEATS_BELOW_TAKEN' });
      patch.pillionSeats = n;
    }
    if (b.earlyJoin !== undefined) patch.earlyJoin = b.earlyJoin !== false;
    const next = await OP.saveRide(soda, { ...d, ...patch });
    await audit(req, 'operator.departure_update', req.op.operatorId, { rideId: d.rideId, ...patch });
    res.json({ rideId: next.rideId, maxRiders: next.maxRiders, pillionSeats: next.pillionSeats, earlyJoin: next.earlyJoin });
  }));

  /** Crew per departure with the lead rule (Road captain+; owner may lower to Road rider for day rides) and clash check. */
  r.put(`${D}/crew`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: [] }), wrap(async (req, res) => {
    const op = req.op;
    const d = req.dep;
    if (![OP.RIDE_STATUS.SCHEDULED, OP.RIDE_STATUS.LIVE].includes(d.status)) return res.status(409).json({ error: 'This departure has ended.', code: 'DEPARTURE_ENDED' });
    const b = req.body || {};
    const staffIds = new Set(OP.staffOf(op).map((s) => s.userId));
    const pick = async (raw, label, roles) => {
      if (raw === undefined) return undefined;
      if (raw === null || raw === '') return null;
      const u = await userRef(raw);
      if (!u || !staffIds.has(u.userId)) throw new OT.TripError(`The ${label} must be on your team.`, 'NOT_STAFF', 422, { fields: { [label]: 'Not on your team.' } });
      const role = OP.staffRoleOf(op, u.userId);
      if (roles && !roles.includes(role)) throw new OT.TripError(`${OP.STAFF_ROLES[role]} is not a ${label} role.`, 'ROLE_NOT_ALLOWED', 422, { fields: { [label]: 'Not a lead role.' } });
      return u.userId;
    };
    const LEADERS = ['OWNER', 'MANAGER', 'TRIP_LEAD'];
    const patch = {};
    try {
      for (const [k, label, roles] of [['lead', 'lead', LEADERS], ['backup', 'backup lead', LEADERS], ['sweeper', 'sweeper', null], ['support', 'support', null], ['mechanic', 'mechanic', null]]) {
        const v = await pick(b[`${k}Username`] ?? b[`${k}UserId`], label, roles);
        if (v !== undefined) patch[{ lead: 'leadUserId', backup: 'backupLeadUserId', sweeper: 'sweeperUserId', support: 'supportUserId', mechanic: 'mechanicUserId' }[k]] = v;
      }
      if (Array.isArray(b.leadByDay)) {
        patch.leadByDay = [];
        for (const x of b.leadByDay.slice(0, OT.LIMITS.MAX_DAYS)) {
          const day = Math.floor(Number(x && x.day));
          if (!(day >= 1 && day <= (d.days || 1))) continue;
          const uid = await pick(x.username ?? x.userId, 'lead', LEADERS);
          if (uid) patch.leadByDay.push({ day, userId: uid });
        }
      }
      const merged = { ...d, ...patch };
      if (merged.leadUserId && merged.leadUserId === merged.backupLeadUserId) throw new OT.TripError('Pick a different backup lead.', 'SAME_PERSON', 422, { fields: { backup: 'The lead cannot also be the backup lead.' } });
      // Lead rule on every lead (whole trip, per day, backup).
      const needLevel = OT.leadLevelNeeded(op, d);
      for (const uid of [merged.leadUserId, merged.backupLeadUserId, ...(merged.leadByDay || []).map((x) => x.userId)].filter(Boolean)) {
        if (![patch.leadUserId, patch.backupLeadUserId, ...((patch.leadByDay || []).map((x) => x.userId))].includes(uid)) continue;
        const lv = await levelOf(uid);
        if (lv && lv.level < needLevel) {
          throw new OT.TripError(`Trip leads need Road ${needLevel >= 4 ? 'captain' : 'rider'} level or higher.`, 'LEAD_LEVEL', 422, { fields: { lead: `Needs ${needLevel >= 4 ? 'Road captain' : 'Road rider'} or higher.` } });
        }
      }
      // Clash check: one person on two departures at the same time.
      const all = await OP.ridesOf(soda, op.operatorId);
      const clashes = [];
      for (const uid of new Set(Object.entries(patch).flatMap(([k, v]) => (k === 'leadByDay' ? v.map((x) => x.userId) : [v])).filter(Boolean))) {
        for (const c of OT.clashesOf(uid, merged, all)) clashes.push({ userId: uid, rideId: c.rideId, title: c.title, startsAt: c.startsAt });
      }
      if (clashes.length && b.force !== true) throw new OT.TripError('Someone on this crew is on another trip at the same time.', 'CREW_CLASH', 409, { clashes });
    } catch (e) { return fail(res, e); }
    const next = await OP.saveRide(soda, { ...d, ...patch });
    await audit(req, 'operator.crew_assign', op.operatorId, { rideId: d.rideId, fields: Object.keys(patch) });
    // Riders are told a new lead by short name; the backup lead and ops are told too.
    if (patch.leadUserId && patch.leadUserId !== d.leadUserId) {
      const u = await userById(patch.leadUserId);
      const ids = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN').map((q) => q.userId);
      tell([...ids, next.backupLeadUserId, ...opsIds(op)], { type: 'OPERATOR_TRIP_CHANGED', rideId: d.rideId, lead: shortName(u) },
        { type: 'OPERATOR_TRIP_CHANGED', title: `${OP.clean(d.title, 40)}, ${OT.istDate(d.startsAt)}`, body: `Your trip lead is now ${shortName(u)}.`, data: { tripId: d.tripId, rideId: d.rideId } });
    }
    res.json({ ok: true, rideId: next.rideId });
  }));

  r.post(`${D}/cancel`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: [] }), wrap(async (req, res) => {
    const b = req.body || {};
    let out;
    try { out = await OT.cancelDeparture(soda, req.dep, { reason: b.reason, note: b.note }); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.departure_cancel', req.op.operatorId, { rideId: req.dep.rideId, reason: out.dep.cancelReason, told: out.touched.length, held: out.held.length });
    const trip = await OT.getTrip(soda, req.dep.tripId);
    const interested = trip ? await OT.interestedIn(soda, trip.tripId) : [];
    const heldIds = new Set(out.held.map((h) => h.userId));
    const weather = out.dep.cancelReason === 'weather';
    const title = `${OP.clean(req.dep.title, 40)}, ${OT.istDate(req.dep.startsAt)} cancelled`;
    tell([...out.touched, ...interested], { type: 'OPERATOR_TRIP_CANCELLED', tripId: req.dep.tripId, rideId: req.dep.rideId, reason: out.dep.cancelReason },
      null);
    pushTo(out.touched.filter((id) => heldIds.has(id)), { type: 'OPERATOR_TRIP_CANCELLED', title, body: 'Cancelled for weather. A seat is held for you on the next date for 24 hours.', data: { tripId: req.dep.tripId, rideId: req.dep.rideId } });
    pushTo([...out.touched.filter((id) => !heldIds.has(id)), ...interested], { type: 'OPERATOR_TRIP_CANCELLED', title, body: weather ? 'Cancelled for weather. You can pick another date.' : 'This departure is cancelled. You can pick another date.', data: { tripId: req.dep.tripId, rideId: req.dep.rideId } });
    res.json({ ok: true, told: out.touched.length, held: out.held.length });
  }));

  // ---- requests (owner, manager; a trip lead only when the owner allowed it, on their own departures) ----
  const canConfirm = (req, d) => {
    if (OPS_ROLES.includes(req.staffRole)) return true;
    const s = OP.staffOf(req.op).find((x) => x.userId === req.user.userId);
    return !!(s && s.canConfirm && (d.leadUserId === req.user.userId || d.backupLeadUserId === req.user.userId));
  };
  const requestRow = async (q, op, users) => {
    const lv = await levelOf(q.userId);
    const why = q.early ? 'early' : (await OT.isPastRider(soda, op.operatorId, q.userId) ? 'past' : (await OT.isFollower(soda, op.operatorId, q.userId) ? 'follower' : 'new'));
    return {
      userId: q.userId, name: shortName(users.get(q.userId)), levelName: lv ? lv.levelName : '', km: lv ? lv.km : 0, status: q.status, why, early: !!q.early,
      bike: q.bike, bikeName: q.bikeName, pillion: OT.pillionOf(q) ? shortName(users.get(q.pillionUserId)) : null, pillionPending: !!(q.pillionUserId && !OT.pillionOf(q)), gear: !!q.gear, papers: !!q.papers, note: q.note,
      at: q.at, holdUntil: q.holdUntil || 0, moveTo: q.moveTo, noShows: await OT.noShowsOf(soda, op.operatorId, q.userId),
    };
  };
  r.get(`${S}/requests`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const op = req.op;
    const now = Date.now();
    const wanted = String(req.query.rideId || '');
    const out = [];
    for (const t of await OT.tripsOf(soda, op.operatorId)) {
      for (const d of await OT.departuresOf(soda, t.tripId)) {
        if (d.status !== OP.RIDE_STATUS.SCHEDULED || (wanted && d.rideId !== wanted)) continue;
        if (!OPS_ROLES.includes(req.staffRole) && ![d.leadUserId, d.backupLeadUserId].includes(req.user.userId)) continue;
        await OT.settleHolds(soda, d, now).catch(() => {});
        const reqs = await OT.requestsOfRide(soda, d.rideId);
        const open = reqs.filter((q) => OT.OPEN_REQ.includes(q.status));
        if (!open.length && wanted !== d.rideId) continue;
        const users = await usersByIds(open.flatMap((q) => [q.userId, OT.pillionOf(q)]));
        const s = await OT.seatsOf(soda, d.rideId);
        const rows = [];
        for (const q of open) rows.push(await requestRow(q, op, users));
        const deps = await OT.departuresOf(soda, t.tripId);
        out.push({
          rideId: d.rideId, tripId: t.tripId, title: t.title, depDate: d.depDate, startsAt: d.startsAt, seats: OT.riderSeats(d), seatsLeft: Math.max(0, OT.riderSeats(d) - s.taken),
          pillionSeats: d.pillionSeats || 0, pillionLeft: Math.max(0, (d.pillionSeats || 0) - s.pillionTaken), canConfirm: canConfirm(req, d), earlyCap: OT.earlyCap(d),
          asking: rows.filter((x) => x.status === 'ASKED'), waitlist: rows.filter((x) => x.status === 'WAITLIST'), held: rows.filter((x) => x.status === 'HOLD'),
          confirmed: rows.filter((x) => x.status === 'IN').length,
          moves: rows.filter((x) => x.status === 'IN' && x.moveTo).map((x) => ({ ...x, toDate: (deps.find((z) => z.rideId === x.moveTo) || {}).depDate || '' })),
        });
      }
    }
    out.sort((a, b) => a.startsAt - b.startsAt);
    res.json({ departures: out, total: out.reduce((n, x) => n + x.asking.length + x.moves.length, 0), privacyLine: 'Staff see short names, level, verified km, bike and ticks. Phone, contact and Medical ID only during an open SOS on your trip (logged).' });
  }));
  const decideReq = (approve) => wrap(async (req, res) => {
    const d = req.dep;
    if (!canConfirm(req, d)) return res.status(403).json({ error: 'Only the owner, a manager or a lead allowed by the owner confirms seats.', code: 'ROLE_NOT_ALLOWED' });
    const u = await userRef(req.params.userRef);
    const q = u ? await OT.requestOf(soda, d.rideId, u.userId) : null;
    if (!q) return res.status(404).json({ error: 'No such request.', code: 'NOT_FOUND' });
    if (approve && OT.pillionOf(q) && await blockedPair(q.userId, q.pillionUserId)) return res.status(409).json({ error: 'The pillion has not said yes yet.', code: 'PILLION_PENDING' });
    let out;
    try { out = approve ? await OT.confirm(soda, d, q) : await OT.decline(soda, q, String((req.body && req.body.line) || 'next_time')); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.seat_decision', req.op.operatorId, { rideId: d.rideId, approve });
    const ids = [q.userId, OT.pillionOf(q)];
    tell(ids, { type: 'OPERATOR_SEAT_DECIDED', tripId: d.tripId, rideId: d.rideId, status: out.status },
      { type: 'OPERATOR_SEAT_DECIDED', title: approve ? `Seat confirmed by ${OP.clean(req.op.name, 40)}` : 'Not this time', body: approve ? `${OP.clean(d.title, 40)}, ${OT.istDate(d.startsAt)}. The exact meet point is now shown.` : out.line, data: { tripId: d.tripId, rideId: d.rideId } });
    const s = await OT.seatsOf(soda, d.rideId);
    res.json({ status: out.status, seatsLeft: Math.max(0, OT.riderSeats(d) - s.taken) });
  });
  r.post(`${D}/requests/:userRef/confirm`, authed, v2, writeLimiter, staff({ write: true, dep: true }), decideReq(true));
  r.post(`${D}/requests/:userRef/decline`, authed, v2, writeLimiter, staff({ write: true, dep: true }), decideReq(false));
  r.post(`${D}/moves/:userRef/:decision`, authed, v2, writeLimiter, staff({ write: true, dep: true }), wrap(async (req, res) => {
    const d = req.dep;
    if (!canConfirm(req, d)) return res.status(403).json({ error: 'Your staff role cannot do this.', code: 'ROLE_NOT_ALLOWED' });
    const decision = String(req.params.decision);
    if (!['confirm', 'keep'].includes(decision)) return res.status(404).json({ error: 'Not found.', code: 'NOT_FOUND' });
    const u = await userRef(req.params.userRef);
    const q = u ? await OT.requestOf(soda, d.rideId, u.userId) : null;
    if (!q || !q.moveTo) return res.status(404).json({ error: 'No move is waiting.', code: 'NO_MOVE' });
    if (decision === 'keep') {
      await OT.putRequest(soda, { ...q, moveTo: null });
      tell([q.userId], { type: 'OPERATOR_MOVE_DECIDED', rideId: d.rideId, moved: false }, { type: 'OPERATOR_MOVE_DECIDED', title: 'Your seat stays as it was', body: `${OP.clean(d.title, 40)}, ${OT.istDate(d.startsAt)}`, data: { tripId: d.tripId, rideId: d.rideId } });
      return res.json({ moved: false });
    }
    const to = await OT.getDeparture(soda, q.moveTo);
    let out;
    try { out = await OT.doMove(soda, d, to, q); } catch (e) { return fail(res, e); }
    await audit(req, 'operator.departure_move', req.op.operatorId, { from: d.rideId, to: to.rideId });
    tell([q.userId], { type: 'OPERATOR_MOVE_DECIDED', rideId: to.rideId, moved: true }, { type: 'OPERATOR_MOVE_DECIDED', title: 'Move confirmed', body: `${OP.clean(d.title, 40)}: you now ride on ${OT.istDate(to.startsAt)}.`, data: { tripId: d.tripId, rideId: to.rideId } });
    if (out.offered) tellOffer({ trip: { tripId: d.tripId, title: d.title } }, out.offered);
    res.json({ moved: true, rideId: to.rideId });
  }));
  r.post(`${D}/waitlist/offer`, authed, v2, writeLimiter, staff({ write: true, dep: true }), wrap(async (req, res) => {
    if (!canConfirm(req, req.dep)) return res.status(403).json({ error: 'Your staff role cannot do this.', code: 'ROLE_NOT_ALLOWED' });
    const offered = await OT.offerNext(soda, req.dep);
    if (!offered) return res.status(409).json({ error: 'Nobody is waiting, or there is no free seat.', code: 'NO_OFFER' });
    tellOffer({ trip: { tripId: req.dep.tripId, title: req.dep.title } }, offered);
    res.json({ offered: true, holdUntil: offered.holdUntil });
  }));

  // ---- team & roles (owner) ----
  const staffRow = async (s, op, users, rides, now) => {
    const led = rides.filter((x) => x.startsAt > now - 30 * DAY && OT.crewIds(x).includes(s.userId)).length;
    const live = rides.filter((x) => x.status === OP.RIDE_STATUS.LIVE && OT.crewIds(x).includes(s.userId));
    const leadingLive = live.some((x) => x.leadUserId === s.userId);
    const lv = await levelOf(s.userId);
    const u = users.get(s.userId);
    return {
      userId: s.userId, username: (u && u.username) || '', name: shortName(u), role: s.role, roleLabel: OP.STAFF_ROLES[s.role], canConfirm: !!s.canConfirm, hideName: !!s.hideName,
      levelName: lv ? lv.levelName : '', trips30d: led, liveNow: live.length > 0, leadingLive, removeAfterRide: !!s.removeAfterRide, legacy: !!s.legacy,
    };
  };
  r.get(`${S}/staff`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const op = req.op;
    const list = OP.staffOf(op);
    const users = await usersByIds(list.map((s) => s.userId));
    const rides = [];
    for (const x of await OP.ridesOf(soda, op.operatorId)) rides.push(await syncRide(x));
    const now = Date.now();
    const rows = [];
    for (const s of list) rows.push(await staffRow(s, op, users, rides, now));
    res.json({ staff: rows, max: OP.maxStaffOf(op), roles: OP.STAFF_ROLES, settings: { dayRideLeadLevel: Number((op.opSettings || {}).dayRideLeadLevel) || OT.LIMITS.CAPTAIN_LEVEL } });
  }));
  r.post(`${S}/staff`, authed, v2, writeLimiter, staff({ roles: ['OWNER'], write: true }), wrap(async (req, res) => {
    const op = req.op;
    const b = req.body || {};
    const role = String(b.role || '').toUpperCase();
    if (!OP.STAFF_ROLES[role] || role === 'OWNER') return res.status(422).json({ error: 'Pick Manager, Trip lead, Sweeper / support or Mechanic.', code: 'BAD_ROLE' });
    const u = await byUsername(b.username);
    if (!u) return res.status(404).json({ error: 'No rider with that username.', code: 'NOT_FOUND' });
    const list = OP.staffOf(op);
    if (list.some((s) => s.userId === u.userId)) return res.status(409).json({ error: 'Already on your team.', code: 'ALREADY_STAFF' });
    if (list.length >= OP.maxStaffOf(op)) return res.status(409).json({ error: `Up to ${OP.maxStaffOf(op)} staff seats, the owner included.`, code: 'STAFF_LIMIT', limit: OP.maxStaffOf(op) });
    const staffList = [...(op.staff || []).filter((s) => s.userId !== u.userId), { userId: u.userId, role, since: Date.now(), canConfirm: role === 'TRIP_LEAD' && b.canConfirm === true, hideName: false }];
    await OP.saveOperator(soda, { ...op, staff: staffList });
    await audit(req, 'operator.staff_add', op.operatorId, { username: u.username, role });
    tell([u.userId], { type: 'OPERATOR_STAFF', operatorId: op.operatorId, role }, null);
    res.status(201).json({ ok: true, role });
  }));
  r.patch(`${S}/staff/:username`, authed, v2, writeLimiter, staff({ write: true }), wrap(async (req, res) => {
    const op = req.op;
    const u = await byUsername(req.params.username);
    const cur = u && OP.staffOf(op).find((s) => s.userId === u.userId);
    if (!cur) return res.status(404).json({ error: 'Not on your team.', code: 'NOT_FOUND' });
    const b = req.body || {};
    const self = u.userId === req.user.userId;
    // Anyone on the team can hide their own name on the public page; everything else is the owner's.
    if (!self && req.staffRole !== 'OWNER') return res.status(403).json({ error: 'Only the owner changes team roles.', code: 'OWNER_ONLY' });
    if (cur.role === 'OWNER' && b.role !== undefined) return res.status(409).json({ error: 'The owner stays the owner.', code: 'NOT_ALLOWED' });
    const role = b.role !== undefined ? String(b.role).toUpperCase() : cur.role;
    if (b.role !== undefined && (req.staffRole !== 'OWNER' || !OP.STAFF_ROLES[role] || role === 'OWNER')) return res.status(422).json({ error: 'Pick Manager, Trip lead, Sweeper / support or Mechanic.', code: 'BAD_ROLE' });
    const entry = { userId: u.userId, role, since: cur.since || Date.now(), canConfirm: req.staffRole === 'OWNER' && b.canConfirm !== undefined ? b.canConfirm === true : !!cur.canConfirm, hideName: b.hideName !== undefined ? b.hideName === true : !!cur.hideName };
    let next;
    if (cur.role === 'OWNER') next = { ...op, ownerHideName: entry.hideName };
    else next = { ...op, coOrganisers: (op.coOrganisers || []).filter((x) => x !== u.userId), staff: [...(op.staff || []).filter((s) => s.userId !== u.userId), entry] };
    await OP.saveOperator(soda, next);
    await audit(req, 'operator.staff_update', op.operatorId, { username: u.username, role, canConfirm: entry.canConfirm, hideName: entry.hideName });
    res.json({ ok: true, role, canConfirm: entry.canConfirm, hideName: entry.hideName });
  }));
  /**
   * Removal guard: a staff member is never pulled out of a live ride. mode 'handover' hands the live lead to the
   * backup lead first; 'after_ride' ends access when that ride ends; otherwise 409 LEADING_LIVE. Access ends at once
   * everywhere else; future departures they crew show "Needs a lead" (riders are told only when a new lead is set).
   */
  r.delete(`${S}/staff/:username`, authed, v2, writeLimiter, staff({ roles: ['OWNER'], write: true }), wrap(async (req, res) => {
    const op = req.op;
    const u = await userRef(req.params.username);
    const cur = u && OP.staffOf(op).find((s) => s.userId === u.userId);
    if (!cur) return res.status(404).json({ error: 'Not on your team.', code: 'NOT_FOUND' });
    if (cur.role === 'OWNER') return res.status(409).json({ error: 'The owner stays on the team.', code: 'NOT_ALLOWED' });
    const mode = String((req.body && req.body.mode) || req.query.mode || '');
    const rides = [];
    for (const x of await OP.ridesOf(soda, op.operatorId)) rides.push(await syncRide(x));
    const leading = rides.filter((x) => x.status === OP.RIDE_STATUS.LIVE && x.leadUserId === u.userId);
    if (leading.length && mode !== 'handover' && mode !== 'after_ride') {
      return res.status(409).json({
        error: `${shortName(u)} is leading a live ride now and is never pulled out of it. Hand the lead to the backup first, or end access when that ride ends.`,
        code: 'LEADING_LIVE', rides: leading.map((x) => ({ rideId: x.rideId, title: x.title, backup: !!x.backupLeadUserId })),
      });
    }
    if (leading.length && mode === 'handover') {
      for (const x of leading) {
        if (!x.backupLeadUserId) return res.status(409).json({ error: 'This ride has no backup lead to hand over to.', code: 'NO_BACKUP' });
        try { await handOver(x, u.userId, x.backupLeadUserId, 'staff_removed', req); } catch (e) { return fail(res, e); }
      }
    }
    if (leading.length && mode === 'after_ride') {
      const staffList = [...(op.staff || []).filter((s) => s.userId !== u.userId), { ...cur, legacy: undefined, removeAfterRide: true }];
      await OP.saveOperator(soda, { ...op, staff: staffList, coOrganisers: (op.coOrganisers || []).filter((x) => x !== u.userId) });
      await audit(req, 'operator.staff_remove_after_ride', op.operatorId, { username: u.username });
      return res.json({ ok: true, removed: false, afterRide: true });
    }
    // Future departures they crew lose them (shown as "Needs a lead" when it was the lead).
    let flagged = 0;
    for (const x of rides.filter((z) => z.status === OP.RIDE_STATUS.SCHEDULED && OT.crewIds(z).includes(u.userId))) {
      const patch = {};
      for (const k of ['leadUserId', 'backupLeadUserId', 'sweeperUserId', 'supportUserId', 'mechanicUserId']) if (x[k] === u.userId) patch[k] = null;
      patch.leadByDay = (x.leadByDay || []).filter((d) => d.userId !== u.userId);
      if (x.leadUserId === u.userId) flagged++;
      await OP.saveRide(soda, { ...x, ...patch });
    }
    const fresh = await OP.getOperator(soda, op.operatorId);
    await OP.saveOperator(soda, { ...fresh, staff: (fresh.staff || []).filter((s) => s.userId !== u.userId), coOrganisers: (fresh.coOrganisers || []).filter((x) => x !== u.userId) });
    await audit(req, 'operator.staff_remove', op.operatorId, { username: u.username || '', needsLead: flagged });
    res.json({ ok: true, removed: true, needsLead: flagged });
  }));
  r.put(`${S}/settings`, authed, v2, writeLimiter, staff({ roles: ['OWNER'], write: true }), wrap(async (req, res) => {
    const lvl = Number(req.body && req.body.dayRideLeadLevel) === OT.LIMITS.ROAD_RIDER_LEVEL ? OT.LIMITS.ROAD_RIDER_LEVEL : OT.LIMITS.CAPTAIN_LEVEL;
    await OP.saveOperator(soda, { ...req.op, opSettings: { ...(req.op.opSettings || {}), dayRideLeadLevel: lvl } });
    await audit(req, 'operator.settings', req.op.operatorId, { dayRideLeadLevel: lvl });
    res.json({ dayRideLeadLevel: lvl });
  }));

  // ---- dashboard ----
  r.get(`${S}/dashboard`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const op = req.op;
    const now = Date.now();
    const todayKey = OT.istDate(now);
    const trips = await OT.tripsOf(soda, op.operatorId);
    const rides = [];
    for (const x of await OP.ridesOf(soda, op.operatorId)) rides.push(await syncRide(x));
    const mineOnly = !OPS_ROLES.includes(req.staffRole);
    const visible = rides.filter((x) => !mineOnly || OT.crewIds(x).includes(req.user.userId));
    const users = await usersByIds(visible.flatMap((x) => OT.crewIds(x)));
    const live = [];
    for (const x of visible.filter((z) => z.status === OP.RIDE_STATUS.LIVE)) {
      const room = x.groupId ? await convoys.getRoom(x.groupId, { required: false }).catch(() => null) : null;
      const alerts = room ? [...room.alerts.values()].filter((a) => !a.resolved) : [];
      live.push({ rideId: x.rideId, title: x.title, lead: staffName(op, users, x.leadUserId, 'Trip lead'), backupLead: staffName(op, users, x.backupLeadUserId, 'Backup lead'), riders: room ? room.riders.size : 0, alerts: alerts.length, sos: alerts.some((a) => SOS_TYPES.has(String(a.alertType || 'EMERGENCY').toUpperCase())) });
    }
    const today = visible.filter((x) => OT.istDate(x.startsAt) === todayKey && x.status !== OP.RIDE_STATUS.CANCELLED)
      .map((x) => ({ rideId: x.rideId, title: x.title, startsAt: x.startsAt, status: x.status, lead: staffName(op, users, x.leadUserId, 'Trip lead'), needsLead: !x.leadUserId }));
    const next14 = [];
    let asking = 0; let moves = 0;
    const attention = [];
    for (const x of visible.filter((z) => z.v2 && z.status === OP.RIDE_STATUS.SCHEDULED && z.startsAt > now && z.startsAt < now + 14 * DAY).sort((a, b) => a.startsAt - b.startsAt)) {
      const s = await OT.seatsOf(soda, x.rideId);
      const reqs = await OT.requestsOfRide(soda, x.rideId);
      const a = reqs.filter((q) => q.status === 'ASKED').length;
      const m = reqs.filter((q) => q.status === 'IN' && q.moveTo).length;
      asking += a; moves += m;
      const left = Math.max(0, OT.riderSeats(x) - s.taken);
      next14.push({ rideId: x.rideId, title: x.title, startsAt: x.startsAt, seats: OT.riderSeats(x), taken: s.taken, asking: a, waiting: reqs.filter((q) => q.status === 'WAITLIST').length, lead: staffName(op, users, x.leadUserId, 'Trip lead'), backupLead: staffName(op, users, x.backupLeadUserId, 'Backup lead') });
      if (!x.leadUserId) attention.push({ kind: 'NO_LEAD', rideId: x.rideId, text: `${x.title} has no lead`, action: 'Assign a lead' });
      if (a > left) attention.push({ kind: 'OVER_ASKED', rideId: x.rideId, text: `${OT.istDate(x.startsAt)}: ${a} asking, ${left} seats left`, action: 'Review requests' });
      for (const uid of OT.crewIds(x)) {
        const c = OT.clashesOf(uid, x, rides);
        if (c.length) attention.push({ kind: 'CLASH', rideId: x.rideId, text: `${shortName(users.get(uid) || (await userById(uid)))} is on two trips`, action: 'Fix the clash' });
      }
    }
    for (const l of live.filter((z) => z.sos)) attention.unshift({ kind: 'SOS', rideId: l.rideId, text: `SOS on ${l.title}`, action: 'Open live ops' });
    res.json({
      operator: { operatorId: op.operatorId, name: op.name, initials: initials(op.name), typeLabel: OP.TYPES[op.type], verified: !!op.verified, paused: !!op.publicPaused },
      role: req.staffRole, roleLabel: OP.STAFF_ROLES[req.staffRole], now, today, live, upcoming: next14,
      drafts: mineOnly ? [] : trips.filter((t) => t.status === OT.TRIP_STATUS.DRAFT).map((t) => ({ tripId: t.tripId, title: t.title })),
      requests: { asking, moves }, attention: [...new Map(attention.map((x) => [`${x.kind}|${x.rideId}`, x])).values()].slice(0, 20),
    });
  }));

  // ---- live ops board: groups, roles, km done and alerts. NO speed, ever. ----
  r.get(`${S}/ops`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const op = req.op;
    const out = [];
    const mineOnly = !OPS_ROLES.includes(req.staffRole);
    for (const x0 of await OP.ridesOf(soda, op.operatorId)) {
      if (x0.status !== OP.RIDE_STATUS.LIVE) continue;
      const x = await syncRide(x0);
      if (x.status !== OP.RIDE_STATUS.LIVE || (mineOnly && !OT.crewIds(x).includes(req.user.userId))) continue;
      const room = await convoys.getRoom(x.groupId, { required: false }).catch(() => null);
      if (!room) continue;
      const users = await usersByIds([...room.riders.keys(), x.leadUserId, x.backupLeadUserId]);
      const alerts = [...room.alerts.values()].filter((a) => !a.resolved).map((a) => ({
        alertId: a.alertId, alertType: a.alertType || 'EMERGENCY', sos: SOS_TYPES.has(String(a.alertType || 'EMERGENCY').toUpperCase()), startedAt: a.timestamp || 0,
        rider: shortName(users.get(a.userId) || { name: a.userName }), lat: Number(a.lat) || 0, lng: Number(a.lng) || 0,
      }));
      // Group marks only: the lead (L), the sweeper (S) and SOS points. Never a speed.
      const marks = [...room.riders.values()].filter((p) => ['LEAD', 'SWEEPER'].includes(p.role)).map((p) => ({ role: p.role, lat: Number(p.lat) || 0, lng: Number(p.lng) || 0 }));
      out.push({
        rideId: x.rideId, title: x.title, groupId: x.groupId, tripStatus: room.meta.tripStatus, startedAt: x.startedAt, riders: room.riders.size,
        lead: staffName(op, users, x.leadUserId, 'Trip lead'), backupLead: staffName(op, users, x.backupLeadUserId, 'Backup lead'),
        alerts, sos: alerts.some((a) => a.sos), marks, briefingDone: !!x.briefingDoneAt,
        checkedIn: (await OT.checkinsOf(soda, x.rideId)).filter((c) => c.status === 'here').length,
        contactsAvailable: !!(op.features && op.features.rosterEmergency),
      });
    }
    out.sort((a, b) => Number(b.sos) - Number(a.sos) || a.startedAt - b.startedAt);
    res.json({ rides: out, sos: out.some((x) => x.sos), at: Date.now(), presets: MESSAGE_PRESETS });
  }));
  /** "Message a trip": an announcement to the riders of that departure (trip chat filter: no links, phones or money). */
  r.post(`${D}/message`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: ['lead', 'backup'] }), wrap(async (req, res) => {
    const d = req.dep;
    const b = req.body || {};
    const text = MESSAGE_PRESETS[b.preset] || OP.clean(b.text, 240);
    if (text.length < 3) return res.status(422).json({ error: 'Write a message.', code: 'EMPTY_MESSAGE' });
    const p = OT.textProblem(text);
    if (p) return res.status(422).json({ error: p, code: 'TEXT_REFUSED' });
    const term = forbiddenTermIn(text);
    if (term) return res.status(422).json({ error: policyRefusal(term, 'This message'), code: 'PLAY_POLICY' });
    let ids = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN').flatMap((q) => [q.userId, OT.pillionOf(q)]);
    if (d.groupId) { const room = await convoys.getRoom(d.groupId, { required: false }).catch(() => null); if (room) ids = [...ids, ...room.riders.keys()]; }
    ids = [...new Set(ids.filter((id) => id && id !== req.user.userId))];
    tell(ids, { type: 'OPERATOR_TRIP_MESSAGE', operatorId: req.op.operatorId, rideId: d.rideId, text },
      { type: 'OPERATOR_TRIP_CHANGED', title: OP.clean(`${req.op.name}: ${d.title}`, 80), body: text, data: { tripId: d.tripId, rideId: d.rideId } });
    await audit(req, 'operator.trip_message', req.op.operatorId, { rideId: d.rideId, recipients: ids.length });
    res.status(201).json({ sent: ids.length });
  }));

  // ---- trip lead view (app) ----
  r.get(`${S}/lead`, authed, v2, readLimiter, staff(), wrap(async (req, res) => {
    const op = req.op;
    const uid = req.user.userId;
    const now = Date.now();
    const trips = new Map((await OT.tripsOf(soda, op.operatorId)).map((t) => [t.tripId, t]));
    const out = [];
    for (const x0 of await OP.ridesOf(soda, op.operatorId)) {
      if (!x0.v2 || ![OP.RIDE_STATUS.SCHEDULED, OP.RIDE_STATUS.LIVE].includes(x0.status) || !OT.crewIds(x0).includes(uid)) continue;
      const x = await syncRide(x0);
      if (x.startsAt > now + 60 * DAY) continue;
      const users = await usersByIds(OT.crewIds(x));
      const reqs = (await OT.requestsOfRide(soda, x.rideId)).filter((q) => q.status === 'IN');
      const checks = await OT.checkinsOf(soda, x.rideId);
      const trip = trips.get(x.tripId) || {};
      const myRole = x.leadUserId === uid ? 'LEAD' : x.backupLeadUserId === uid ? 'BACKUP' : (x.leadByDay || []).some((d) => d.userId === uid) ? 'LEAD_DAYS' : x.sweeperUserId === uid ? 'SWEEPER' : x.supportUserId === uid ? 'SUPPORT' : 'MECHANIC';
      out.push({
        rideId: x.rideId, tripId: x.tripId, title: x.title, startsAt: x.startsAt, days: x.days || 1, status: x.status, myRole,
        leadDays: (x.leadByDay || []).filter((d) => d.userId === uid).map((d) => d.day),
        riders: reqs.length, pillions: reqs.filter((q) => OT.pillionOf(q)).length, here: checks.filter((c) => c.status === 'here').length,
        lead: staffName(op, users, x.leadUserId, 'Trip lead'), backupLead: staffName(op, users, x.backupLeadUserId, 'Backup lead'), sweeper: staffName(op, users, x.sweeperUserId, 'Sweeper'),
        support: staffName(op, users, x.supportUserId || x.mechanicUserId, 'Support'), briefingDone: !!x.briefingDoneAt, briefingTime: trip.briefingTime || '',
        kit: { total: (trip.staffKit || []).length, done: Object.values(x.kitDone || {}).filter(Boolean).length }, groupId: x.status === OP.RIDE_STATUS.LIVE ? x.groupId : null,
        reportSent: !!(x.leadReport && x.leadReport.sentAt),
      });
    }
    out.sort((a, b) => a.startsAt - b.startsAt);
    res.json({ trips: out });
  }));
  const LEAD_CREW = ['lead', 'backup'];
  r.get(`${D}/roster`, authed, v2, readLimiter, staff({ roles: OPS_ROLES, dep: true, crew: ['lead', 'backup', 'sweeper', 'support', 'mechanic'] }), wrap(async (req, res) => {
    const d = req.dep;
    const reqs = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN');
    const crew = OT.crewIds(d);
    const users = await usersByIds([...reqs.flatMap((q) => [q.userId, OT.pillionOf(q)]), ...crew]);
    const checks = new Map((await OT.checkinsOf(soda, d.rideId)).map((c) => [c.userId, c.status]));
    // Medical ID: a COUNT only (what is in it reaches staff only through the open-SOS view, logged).
    const riderIds = [...new Set(reqs.flatMap((q) => [q.userId, OT.pillionOf(q)]).filter(Boolean))];
    const withMedical = riderIds.filter((id) => { const u = users.get(id); return !!(u && (u.bloodGroup || u.allergies || u.medicalNotes)); }).length;
    const roleOf = (id) => (id === d.leadUserId ? 'LEAD' : id === d.sweeperUserId ? 'SWEEPER' : id === d.backupLeadUserId ? 'BACKUP' : '');
    const rows = [...new Set([d.leadUserId, d.sweeperUserId, d.backupLeadUserId].filter(Boolean))].map((id) => ({ userId: id, name: shortName(users.get(id)), role: roleOf(id), staff: true, pillion: null, checkin: checks.get(id) || '' }));
    for (const q of reqs) rows.push({ userId: q.userId, name: shortName(users.get(q.userId)), role: '', staff: false, pillion: OT.pillionOf(q) ? shortName(users.get(q.pillionUserId)) : null, checkin: checks.get(q.userId) || '' });
    res.json({
      rideId: d.rideId, title: d.title, startsAt: d.startsAt, riders: rows,
      here: rows.filter((x) => x.checkin === 'here').length, notYet: rows.filter((x) => !x.checkin).length, pillions: reqs.filter((q) => OT.pillionOf(q)).length,
      medical: { have: withMedical, of: riderIds.length, line: 'Optional. You see the count; what is in it only during an open SOS (logged).' },
    });
  }));
  r.post(`${D}/checkin`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: ['lead', 'backup', 'sweeper'] }), wrap(async (req, res) => {
    const d = req.dep;
    const u = await userRef(req.body && (req.body.userId || req.body.username));
    const allowed = u && ((await OT.requestsOfRide(soda, d.rideId)).some((q) => q.status === 'IN' && (q.userId === u.userId || OT.pillionOf(q) === u.userId)) || OT.crewIds(d).includes(u.userId));
    if (!allowed) return res.status(404).json({ error: 'Not on this trip.', code: 'NOT_ON_TRIP' });
    let doc;
    try { doc = await OT.setCheckin(soda, d, u.userId, String((req.body && req.body.status) || ''), req.user.userId); } catch (e) { return fail(res, e); }
    res.json({ status: doc ? doc.status : '' });
  }));
  r.post(`${D}/medical-reminder`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const d = req.dep;
    const reqs = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN');
    const ids = [...new Set(reqs.flatMap((q) => [q.userId, OT.pillionOf(q)]).filter(Boolean))];
    const users = await usersByIds(ids);
    const missing = ids.filter((id) => { const u = users.get(id); return !(u && (u.bloodGroup || u.allergies || u.medicalNotes)); });
    tell(missing, { type: 'OPERATOR_TRIP_MESSAGE', rideId: d.rideId, text: 'Add a Medical ID before the ride (optional).' },
      { type: 'OPERATOR_TRIP_CHANGED', title: OP.clean(d.title, 60), body: 'A Medical ID helps first responders. Add one in Settings (optional).', data: { tripId: d.tripId, rideId: d.rideId, kind: 'medical_reminder' } });
    res.json({ reminded: missing.length });
  }));
  r.post(`${D}/briefing`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const done = !(req.body && req.body.done === false);
    const next = await OP.saveRide(soda, { ...req.dep, briefingDoneAt: done ? Date.now() : 0, briefingBy: done ? req.user.userId : null });
    await audit(req, 'operator.briefing', req.op.operatorId, { rideId: req.dep.rideId, done });
    res.json({ briefingDone: !!next.briefingDoneAt });
  }));
  /** Staff kit list (first aid, tools, spares, van papers): staff only, never shown to riders. */
  r.get(`${D}/kit`, authed, v2, readLimiter, staff({ roles: OPS_ROLES, dep: true, crew: ['lead', 'backup', 'sweeper', 'support', 'mechanic'] }), wrap(async (req, res) => {
    const trip = await OT.getTrip(soda, req.dep.tripId);
    const items = ((trip && trip.staffKit) || []).map((label, i) => ({ id: String(i), label, done: !!(req.dep.kitDone || {})[String(i)] }));
    res.json({ items, done: items.filter((x) => x.done).length });
  }));
  r.post(`${D}/kit`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: ['lead', 'backup', 'sweeper', 'support', 'mechanic'] }), wrap(async (req, res) => {
    const id = String((req.body && req.body.id) ?? '');
    if (!/^\d{1,2}$/.test(id)) return res.status(422).json({ error: 'Pick an item.', code: 'BAD_ITEM' });
    const next = await OP.saveRide(soda, { ...req.dep, kitDone: { ...(req.dep.kitDone || {}), [id]: !!(req.body && req.body.done !== false) } });
    res.json({ done: Object.values(next.kitDone).filter(Boolean).length });
  }));
  /** The lead starts the ride: a normal convoy whose owner is the lead (seats from the operator limits). */
  r.post(`${D}/start`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const op = req.op;
    const d = req.dep;
    if (d.status !== OP.RIDE_STATUS.SCHEDULED) return res.status(409).json({ error: 'This departure is not waiting to start.', code: 'RIDE_NOT_SCHEDULED' });
    if (!d.leadUserId) return res.status(409).json({ error: 'Assign a lead first.', code: 'NO_LEAD' });
    const live = [];
    for (const x of await OP.ridesOf(soda, op.operatorId)) if (x.status === OP.RIDE_STATUS.LIVE) { const s = await syncRide(x); if (s.status === OP.RIDE_STATUS.LIVE) live.push(s); }
    if (live.length >= op.limits.maxConcurrentRides) return res.status(409).json({ error: `Your plan allows ${op.limits.maxConcurrentRides} live rides at a time.`, code: 'CONCURRENT_RIDES_LIMIT', limit: op.limits.maxConcurrentRides });
    const lead = await repo.findUserById(d.leadUserId);
    if (!lead || lead.status === 'BLOCKED') return res.status(422).json({ error: 'The lead rider account is not available.', code: 'LEAD_UNAVAILABLE' });
    const capacity = Math.max(2, Math.min(d.maxRiders + (d.pillionSeats || 0), op.limits.maxRidersPerRide + (d.pillionSeats || 0), Math.max(2, Number(require('./config').maxConvoyRiders) || 2)));
    let snap;
    try {
      snap = await convoys.createConvoy(require('./auth').identityOf(lead), { name: d.title, startPoint: d.meetName, destination: d.destinationName },
        { operator: { operatorId: op.operatorId, rideId: d.rideId, capacity } });
    } catch (e) { return fail(res, e); }
    await OP.saveRide(soda, { ...d, status: OP.RIDE_STATUS.LIVE, groupId: snap.groupId, startedAt: Date.now() });
    await audit(req, 'operator.ride_start', op.operatorId, { rideId: d.rideId, groupId: snap.groupId, capacity });
    await seatPairs(d, snap.groupId).catch(() => 0);
    const ids = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN').flatMap((q) => [q.userId, OT.pillionOf(q)]);
    tell(ids, { type: 'OPERATOR_TRIP_MESSAGE', rideId: d.rideId, started: true }, { type: 'OPERATOR_TRIP_CHANGED', title: `${OP.clean(d.title, 40)} has started`, body: 'Open the trip to join the live ride.', data: { tripId: d.tripId, rideId: d.rideId } });
    res.json({ groupId: snap.groupId, joinCode: snap.joinCode || null, capacity });
  }));

  /** Moves the live LEAD role (and the trip head) to `toUserId` in one step. SOS and crash detection never pause. */
  async function handOver(dep, fromUserId, toUserId, reason, req) {
    const room = await convoys.getRoom(dep.groupId, { required: false });
    if (!room || !LIVE.concat(['PLANNING']).includes(room.meta.tripStatus)) throw new OT.TripError('This ride is not live.', 'RIDE_NOT_LIVE', 409);
    if (!room.riders.has(toUserId)) throw new OT.TripError('The new lead must be in this ride.', 'NOT_IN_RIDE', 409);
    const owner = room.meta.tripOwnerUserId || room.meta.createdByUserId;
    await convoys.setRole(dep.groupId, { userId: owner, role: 'RIDER' }, toUserId, 'LEAD', { auto: true });
    await convoys.setTripHead(dep.groupId, { userId: owner }, toUserId).catch(() => {});
    const next = await OP.saveRide(soda, {
      ...dep, leadUserId: toUserId, backupLeadUserId: dep.backupLeadUserId === toUserId ? fromUserId : dep.backupLeadUserId,
      handovers: [...(dep.handovers || []), { at: Date.now(), from: fromUserId, to: toUserId, reason: ['unwell', 'bike', 'staying', 'staff_removed', 'other'].includes(reason) ? reason : 'other' }].slice(-20),
    });
    const op = await OP.getOperator(soda, dep.operatorId);
    const u = await userById(toUserId);
    const ids = [...room.riders.keys()].filter((id) => id !== toUserId);
    tell([...ids, ...opsIds(op)], { type: 'OPERATOR_LEAD_HANDOVER', rideId: dep.rideId, lead: shortName(u) },
      { type: 'OPERATOR_LEAD_HANDOVER', title: OP.clean(dep.title, 60), body: `${shortName(u)} is leading now.`, data: { rideId: dep.rideId, groupId: dep.groupId } });
    if (req) await audit(req, 'operator.handover', dep.operatorId, { rideId: dep.rideId, reason });
    return next;
  }
  r.post(`${D}/handover`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const d = req.dep;
    if (d.status !== OP.RIDE_STATUS.LIVE) return res.status(409).json({ error: 'This ride is not live.', code: 'RIDE_NOT_LIVE' });
    const to = await userRef((req.body && (req.body.toUserId || req.body.toUsername)) || d.backupLeadUserId);
    if (!to) return res.status(404).json({ error: 'Pick who takes over.', code: 'NOT_FOUND' });
    if (to.userId === d.leadUserId) return res.status(409).json({ error: 'They are already leading.', code: 'ALREADY_LEAD' });
    let next;
    try { next = await handOver(d, d.leadUserId, to.userId, String((req.body && req.body.reason) || 'other'), req); } catch (e) { return fail(res, e); }
    res.json({ ok: true, lead: shortName(to), leadUserId: next.leadUserId });
  }));
  r.post(`${D}/report`, authed, v2, writeLimiter, staff({ roles: OPS_ROLES, write: true, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const notes = OP.clean(req.body && req.body.notes, OT.LIMITS.LEAD_REPORT_MAX);
    const p = OT.textProblem(notes);
    if (p) return res.status(422).json({ error: p, code: 'TEXT_REFUSED' });
    const send = !!(req.body && req.body.send === true);
    const next = await OP.saveRide(soda, { ...req.dep, leadReport: { notes, by: req.user.userId, at: Date.now(), sentAt: send ? Date.now() : 0 } });
    if (send) {
      await audit(req, 'operator.trip_report', req.op.operatorId, { rideId: req.dep.rideId });
      tell(opsIds(req.op), { type: 'OPERATOR_TRIP_REPORT', rideId: req.dep.rideId }, null);
    }
    res.json({ saved: true, sent: !!next.leadReport.sentAt });
  }));
  r.get(`${D}/report`, authed, v2, readLimiter, staff({ roles: OPS_ROLES, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const d = req.dep;
    // Times and outcomes from the live ride, never a location.
    const alerts = d.groupId ? await repo.listAlerts(d.groupId, { includeResolved: true }).catch(() => []) : [];
    const reqs = (await OT.requestsOfRide(soda, d.rideId)).filter((q) => q.status === 'IN');
    const users = await usersByIds(alerts.map((a) => a.userId));
    res.json({
      rideId: d.rideId, title: d.title, status: d.status, riders: reqs.length, pillions: reqs.filter((q) => OT.pillionOf(q)).length,
      events: alerts.map((a) => ({ type: a.alertType || 'EMERGENCY', at: a.timestamp || 0, rider: shortName(users.get(a.userId) || { name: a.userName }), outcome: a.resolveReason || (a.resolved ? 'RESOLVED' : 'OPEN') })),
      handovers: (d.handovers || []).map((h) => ({ at: h.at, reason: h.reason })), notes: (d.leadReport && d.leadReport.notes) || '', sent: !!(d.leadReport && d.leadReport.sentAt),
      line: 'Private to the operator. Riders get the feedback card the next morning: kudos + tags.',
    });
  }));

  /**
   * A rider's emergency contact and Medical ID while that rider has an OPEN SOS in this departure's live ride.
   * Owner, manager, and NEW: the assigned trip lead and backup lead (also in the app). Feature rosterEmergency.
   * Every view is audited (operator.sos_contacts_viewed). Closed SOS: refused.
   */
  r.get(`${D}/sos/:alertId`, authed, v2, readLimiter, staff({ roles: OPS_ROLES, dep: true, crew: LEAD_CREW }), wrap(async (req, res) => {
    const d = req.dep;
    if (!(req.op.features && req.op.features.rosterEmergency)) return res.status(403).json({ error: 'Emergency contacts during an SOS are not part of your plan.', code: 'NOT_IN_PLAN' });
    const room = d.status === OP.RIDE_STATUS.LIVE ? await convoys.getRoom(d.groupId, { required: false }).catch(() => null) : null;
    const alert = room && room.alerts.get(String(req.params.alertId || ''));
    if (!room || !LIVE.includes(room.meta.tripStatus) || !alert || alert.resolved) {
      return res.status(403).json({ error: 'Emergency contacts are shown only while that rider has an open SOS.', code: 'NO_ACTIVE_SOS' });
    }
    const u = await repo.findUserById(alert.userId);
    const rider = room.riders.get(alert.userId) || {};
    const contact = rider.emergencyContact || (u && u.emergencyContact) || '';
    const medical = {};
    if (u && u.bloodGroup) medical.bloodGroup = String(u.bloodGroup);
    if (u && u.allergies) medical.allergies = String(u.allergies);
    if (u && u.medicalNotes) medical.notes = String(u.medicalNotes);
    await audit(req, 'operator.sos_contacts_viewed', req.op.operatorId, { rideId: d.rideId, groupId: d.groupId, alertId: alert.alertId, via: req.onCrew ? 'trip_lead' : 'ops' });
    res.json({
      rider: shortName(u), alertType: alert.alertType || 'EMERGENCY', startedAt: alert.timestamp || 0,
      riderPhone: rider.phone || '', emergencyContact: contact ? { name: rider.emergencyContactName || (u && u.emergencyContactName) || '', phone: contact } : null,
      medical: Object.keys(medical).length ? medical : null,
      lastPosition: { lat: Number(alert.lat) || Number(rider.lat) || 0, lng: Number(alert.lng) || Number(rider.lng) || 0 },
      notice: 'Shown because of an open SOS. This view was recorded in the audit log. It closes when the SOS closes.',
    });
  }));

  // ======================================================================== admin (works with the switch off)
  r.post('/admin/operators/:operatorId/verify', authed, requireAdmin, writeLimiter, wrap(async (req, res) => {
    const op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    if (!op) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    const verified = !(req.body && req.body.verified === false);
    if (verified && op.status !== OP.STATUS.APPROVED) return res.status(409).json({ error: 'Approve the operator first.', code: 'BAD_STATE' });
    const next = await OP.saveOperator(soda, { ...op, verified, verifiedAt: verified ? Date.now() : 0, verifiedBy: verified ? (req.user.email || req.user.userId) : null });
    await audit(req, verified ? 'operator.verify' : 'operator.unverify', op.operatorId, { name: op.name });
    socket(op.ownerId, { type: 'OPERATOR_STATUS', operatorId: op.operatorId, verified });
    res.json({ verified: !!next.verified });
  }));
  r.get('/admin/operators/:operatorId/reports', authed, requireAdmin, readLimiter, wrap(async (req, res) => {
    const op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    if (!op) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    const list = await OT.reportsOf(soda, op.operatorId);
    res.json({ reports: list.map((x) => ({ reportId: x.reportId, reason: x.reason, reasonLabel: OT.REPORT_REASONS[x.reason], note: x.note, status: x.status, at: x.at, tripId: x.tripId })), paused: !!op.publicPaused, verified: !!op.verified });
  }));
  r.post('/admin/operators/:operatorId/reports/resolve', authed, requireAdmin, writeLimiter, wrap(async (req, res) => {
    const op = await OP.getOperator(soda, String(req.params.operatorId || ''));
    if (!op) return res.status(404).json({ error: 'Operator not found.', code: 'OPERATOR_NOT_FOUND' });
    const b = req.body || {};
    const out = await OT.resolveReports(soda, op, { reportIds: Array.isArray(b.reportIds) ? b.reportIds : null, by: req.user.email || req.user.userId, keepPaused: b.keepPaused === true });
    await audit(req, 'operator.reports_resolved', op.operatorId, out);
    res.json(out);
  }));

  // Staff marked "remove after the ride": access ends once they lead no live ride (checked on each console read).
  return { handOver };
}

/**
 * v3.62: staff marked removeAfterRide whose live ride ended are removed (called lazily by the console / mode reads).
 * Exported for tests.
 */
async function sweepRemovals(soda, op, isLeadingLive) {
  const pending = (op.staff || []).filter((s) => s.removeAfterRide);
  if (!pending.length) return op;
  const keep = [];
  for (const s of op.staff || []) {
    if (s.removeAfterRide && !(await isLeadingLive(s.userId))) continue;
    keep.push(s);
  }
  return keep.length === (op.staff || []).length ? op : OP.saveOperator(soda, { ...op, staff: keep });
}

module.exports = { attachOperatorTrips, sweepRemovals, MESSAGE_PRESETS, IST };
