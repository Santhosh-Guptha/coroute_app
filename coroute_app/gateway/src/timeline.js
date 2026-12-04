'use strict';
/**
 * TimelineEngine: turns everything that happens in a convoy into one ordered
 * group timeline (collection trip_events), shared by every member.
 *
 * Two kinds of entries:
 *   instant   JOINED, LEFT, STOP_ADDED, STATUS, STOP_PASSED, STOP_ALL_REACHED, DESTINATION_ALL_REACHED, TRIP_*,
 *             SOS_RESPONSE (a rider going to / with an SOS rider), CHECK_IN (rider said they are OK)
 *   interval  STOPPED, SEPARATED, OFF_ROUTE, OFFLINE, SOS, CORIDE, MOVING, STOP_REACHED, DESTINATION_REACHED (time at the place),
 *             OVERSPEED (over the group speed limit), POSSIBLE_INCIDENT (hard stop, then still), NO_REPLY (solo check-in)
 *             (open while it lasts; closed with endedAt/durationMs)
 *   3.16      instant ROLE_CHANGED (sweeper set or removed), FOLLOW_UP (still okay after a crash alarm);
 *   3.55      instant VEHICLE_SWAP (two riders swapped bikes, or a rider and their pillion changed places);
 *             interval STALE_UPDATE (a moving rider stopped sending fixes), LOW_BATTERY (15% and not charging),
 *             BEHIND_SWEEPER (a rider fell behind the sweeper on the route)
 *
 * Live entries are computed from telemetry the moment they happen
 * (confidence "live"). When the trip ends, the report builder re-derives
 * stops and moving stretches from the full uploaded GPS tracks and replaces
 * the live STOPPED entries with exact ones (confidence "confirmed").
 *
 * Every entry is broadcast only to its own convoy room (TIMELINE /
 * TIMELINE_UPDATE). Reads through REST are limited to the viewer's own
 * membership window (see visibleWindow()).
 */
const crypto = require('crypto');
const config = require('./config');
const { haversine, distanceToPolyline, alongRoute, medianCentre, decodePolyline } = require('./geo_math');
const { deviceStats } = require('./report');
const { buildTripReport } = require('./report');
const { scrub, mentions } = require('./anonymise');
const { ConvoyError, sourceOf } = require('./convoys');
// v3.64 field fix: group stop / paused / resume grace quiet the stop-type alerts (same rule as the app).
const { RideAlertGate } = require('./group_stop');
const RK = require('./ride_kind'); // v3.57.7 ride kinds: which group alerts apply

/** Stale rule: gaps longer than this are dead zones, not the rider's rhythm; ring of the last GAP_RING gaps. */
const GAP_MAX_S = 300;
const GAP_RING = 10;
const FRESH_MS = 2 * 60000;
const HOLD_MS = 60000; // a condition must last this long before it becomes an entry
// 3.55 automatic riding roles: a new front / back rider must hold this long and be this far
// ahead of / behind the current lead / sweeper; roles change at most once per AUTO_ROLE_EVERY_MS.
const AUTO_ROLE_HOLD_MS = 45000;
const AUTO_ROLE_GAP_M = 150;
const AUTO_ROLE_EVERY_MS = 120000;
const MAX_TS = Number.MAX_SAFE_INTEGER;
/** Off-route is checked at most this often per rider (HOLD_MS decides anyway; the phone has its own check). */
const OFF_ROUTE_CHECK_MS = 5000;
/**
 * Separation, sweeper, regroup and automatic-role rules run on telemetry at most this often per
 * convoy (3.55 alert latency review: 2 s, was 5 s; each run is O(riders) plus the sub-cluster check).
 */
const GROUP_CHECK_MS = 2000;

const newId = () => `EV-${crypto.randomBytes(6).toString('hex').toUpperCase()}`;

/**
 * 3.55 pillion seat: the riders of [list] once per bike. A seated pillion (isCoRiding with
 * ridingWithUserId naming a rider in [list] who is not a pillion) rides on that bike, so they are
 * left out of the group checks (separation, behind the sweeper, splits, automatic roles) and never
 * alerted about apart from their rider. When their rider is not in [list] (not fresh), the
 * pillion stays and stands for the bike. [keep]: also keep a pillion for whom this returns true.
 */
function oncePerBike(list, keep) {
  const byId = new Map(list.map((r) => [r.userId, r]));
  return list.filter((r) => {
    if (r.bikeParked && String(r.vehicleNo || '').toUpperCase() === 'PILLION' && !r.isCoRiding) {
      return !!(keep && keep(r));
    }
    if (!r.isCoRiding || !r.ridingWithUserId || r.ridingWithUserId === r.userId) return true;
    const bike = byId.get(r.ridingWithUserId);
    if (!bike || bike.isCoRiding) return true;
    return !!(keep && keep(r));
  });
}

/** A bike partner's answer (status time) this recent counts for the whole bike (missing-rider check). */
const BIKE_ANSWER_WINDOW_MS = 15 * 60000;

/**
 * 3.55 pillion pair: the other person on [rider]'s bike (their rider when [rider] is a seated
 * pillion, or the pillion seated on [rider]'s bike), or null. Same link rule as oncePerBike.
 */
function bikePartnerOf(room, rider) {
  if (!room || !rider) return null;
  if (rider.isCoRiding && rider.ridingWithUserId && rider.ridingWithUserId !== rider.userId) {
    const bike = room.riders.get(rider.ridingWithUserId);
    return bike && !bike.isCoRiding ? bike : null;
  }
  if (rider.isCoRiding) return null;
  for (const p of room.riders.values()) {
    if (p.userId !== rider.userId && p.isCoRiding && p.ridingWithUserId === rider.userId) return p;
  }
  return null;
}

/** The period of a convoy a user may see: from their first join until they left (or forever while in it). */
function visibleWindow(meta, user) {
  if (!meta) return null;
  if (user.role === 'MASTER_ADMIN') return { from: 0, to: MAX_TS };
  const m = meta.members?.[user.userId];
  if (!m) return null;
  const from = Math.min(m.firstJoinedAt || m.joinedAt || 0, m.joinedAt || MAX_TS);
  const left = m.leftAt && m.leftAt >= (m.joinedAt || 0) ? m.leftAt : 0;
  return { from, to: left || MAX_TS };
}

function eventVisible(ev, win, userId) {
  if (ev.userId && ev.userId === userId) return true;
  const end = ev.endedAt || (ev.open ? MAX_TS : ev.startedAt);
  return ev.startedAt <= win.to && end >= win.from;
}

class TimelineEngine {
  constructor({ convoys, repo, tracks, geo = null, logger = console, tickMs = config.timelineTickMs, clock = Date.now }) {
    this.convoys = convoys; this.repo = repo; this.tracks = tracks; this.geo = geo; this.log = logger; this.now = clock;
    this.states = new Map(); // groupId -> state
    this.pending = new Set();
    this.rebuilds = new Map(); // groupId -> timer
    this.rebuildUsers = new Map(); // groupId -> Set of riders whose track changed since the report
    this.stats = { offRouteChecks: 0, offRouteFullScans: 0, reportBuilds: 0, reportRidersAnalysed: 0, reportRidersReused: 0 };

    convoys.on('telemetry', (gid, rider) => this._guard(this.onTelemetry(gid, rider)));
    convoys.on('event', (gid, payload) => this._guard(this.onConvoyEvent(gid, payload)));
    convoys.on('activity', (gid, act) => this._guard(this.onActivity(gid, act)));
    convoys.on('presence', (gid, p) => this._guard(this.onPresence(gid, p)));

    this.timer = setInterval(() => this._guard(this.tick()), tickMs);
    if (this.timer.unref) this.timer.unref();
  }

  stop() {
    clearInterval(this.timer);
    for (const t of this.rebuilds.values()) clearTimeout(t);
    this.rebuilds.clear();
  }

  /**
   * A phone uploaded points after the report was built: rebuild it once uploads settle. With
   * `userId` only that rider's part is redone (their track, stops, trip document); the other rows
   * of the report are kept. Without it (unknown uploader) everything is rebuilt.
   */
  scheduleRebuild(gid, userId = null) {
    clearTimeout(this.rebuilds.get(gid));
    let users = this.rebuildUsers.get(gid);
    if (!users) { users = new Set(); this.rebuildUsers.set(gid, users); }
    users.add(userId || '*');
    const t = setTimeout(() => {
      this.rebuilds.delete(gid);
      const set = this.rebuildUsers.get(gid) || new Set(['*']);
      this.rebuildUsers.delete(gid);
      this._guard(this.finishTrip(gid, { only: set.has('*') ? null : set }));
    }, config.reportRebuildMs);
    if (t.unref) t.unref();
    this.rebuilds.set(gid, t);
  }

  /**
   * Account deletion: drops the rider's in-memory state, so nothing is written for them later.
   * Open entries are written again when they close: the rider's own (an open SOS, a stop) are
   * dropped, and other riders' entries that name them (a co-ride with them) are anonymised
   * with the same `id` the database erase uses.
   */
  forgetUser(userId, id = null) {
    for (const st of this.states.values()) {
      st.riders.delete(userId);
      for (const [slot, ev] of [...st.open.entries()]) {
        if (slot.endsWith(`:${userId}`) || ev.userId === userId) st.open.delete(slot);
        else if (id && mentions(ev, id)) st.open.set(slot, scrub(ev, id));
      }
    }
  }

  /** Waits for all in-flight work (tests, graceful shutdown). */
  async idle() { while (this.pending.size) await Promise.allSettled([...this.pending]); }

  _guard(p) {
    const tracked = Promise.resolve(p).catch((e) => this.log.warn('[timeline]', e.message)).finally(() => this.pending.delete(tracked));
    this.pending.add(tracked);
    return tracked;
  }

  // ------------------------------------------------------------- state
  async _state(gid) {
    let st = this.states.get(gid);
    if (st) { await st.ready; return st; }
    st = { open: new Map(), riders: new Map(), routeRef: null, route: null, lastSepCheck: 0, ready: null, isSplit: false, splitSince: 0, splitPacks: null, gate: new RideAlertGate(), gateEpisode: 0 };
    st.ready = (async () => {
      const open = await this.repo.listOpenEvents(gid).catch(() => []);
      for (const ev of open) if (ev.slot) st.open.set(ev.slot, ev);
    })();
    this.states.set(gid, st);
    await st.ready;
    return st;
  }

  _rs(st, userId) {
    let r = st.riders.get(userId);
    if (!r) { r = { cluster: null, sepSince: 0, offSince: 0, visits: {}, lastFixAt: 0, gaps: [], behindSince: 0, segIndex: null, distressSince: 0 }; st.riders.set(userId, r); }
    return r;
  }

  _name(gid, userId) {
    const room = this.convoys.rooms.get(gid);
    return room?.riders.get(userId)?.name || room?.meta.members?.[userId]?.name || '';
  }

  _route(st, meta) {
    const src = (Array.isArray(meta.route?.waypoints) && meta.route.waypoints.length >= 2)
      ? meta.route.waypoints
      : (meta.route?.polyline || meta.routeBreadcrumbs);
    if (src !== st.routeRef) {
      st.routeRef = src;
      st.route = typeof src === 'string' ? decodePolyline(src) : (Array.isArray(src) && src.length >= 2 ? src : null);
    }
    return st.route;
  }

  // ----------------------------------------------------------- writing
  /** v3.57.7 ride kinds: false when this ride's kind (or meet-up phase 1) has no group alerts of this type. */
  _kindAllows(gid, type) {
    const room = this.convoys.rooms.get(gid);
    return !room || RK.eventAllowed(room.meta, type);
  }

  async _instant(gid, ev) {
    if (!this._kindAllows(gid, ev.type)) return null;
    const t = ev.startedAt || this.now();
    return this._write(gid, { ...ev, startedAt: t, endedAt: t, durationMs: 0, open: false }, 'TIMELINE');
  }

  async _open(gid, st, slot, ev) {
    if (st.open.has(slot)) return st.open.get(slot);
    if (!this._kindAllows(gid, ev.type)) return null;
    const doc = { ...ev, slot, open: true, endedAt: null, durationMs: 0 };
    st.open.set(slot, doc);
    return this._write(gid, doc, 'TIMELINE');
  }

  async _close(gid, st, slot, endedAt = this.now(), extra = {}) {
    const ev = st.open.get(slot);
    if (!ev) return null;
    st.open.delete(slot);
    ev.open = false;
    ev.endedAt = Math.max(endedAt, ev.startedAt);
    ev.durationMs = ev.endedAt - ev.startedAt;
    ev.data = { ...(ev.data || {}), ...(extra.data || {}) };
    ev.updatedAt = this.now();
    await this.repo.upsertEvent(ev).catch((e) => this.log.warn('[timeline] save failed', e.message));
    this.convoys._emit(gid, 'TIMELINE_UPDATE', { event: publicEvent(ev) });
    return ev;
  }

  async _write(gid, ev, kind) {
    const t = this.now();
    const doc = {
      eventId: ev.eventId || newId(), groupId: gid, userId: ev.userId || null, userName: ev.userName || (ev.userId ? this._name(gid, ev.userId) : ''),
      type: ev.type, startedAt: ev.startedAt, endedAt: ev.endedAt ?? null, durationMs: ev.durationMs || 0,
      lat: Number.isFinite(ev.lat) && ev.lat !== 0 ? +ev.lat.toFixed(5) : null,
      lng: Number.isFinite(ev.lng) && ev.lng !== 0 ? +ev.lng.toFixed(5) : null,
      placeName: ev.placeName || '', data: ev.data || {}, source: ev.source || 'server', confidence: ev.confidence || 'live',
      open: !!ev.open, slot: ev.slot || null, createdAt: t, updatedAt: t,
    };
    Object.assign(ev, doc);
    await this.repo.upsertEvent(doc).catch((e) => this.log.warn('[timeline] save failed', e.message));
    this.convoys._emit(gid, kind, { event: publicEvent(doc) });
    if (doc.lat !== null && !doc.placeName && this.geo) this._guard(this._enrichPlace(gid, ev));
    return ev;
  }

  /** Place name for a point, or '' (never holds the report up for long). */
  async _placeName(lat, lng) {
    const timeout = new Promise((r) => { const t = setTimeout(() => r(null), config.geoReverseTimeoutMs); if (t.unref) t.unref(); });
    return (await Promise.race([this.geo.reverse(lat, lng).catch(() => null), timeout])) || '';
  }

  async _enrichPlace(gid, ev) {
    const name = await this.geo.reverse(ev.lat, ev.lng);
    if (!name) return;
    ev.placeName = name;
    ev.updatedAt = this.now();
    await this.repo.upsertEvent(ev);
    this.convoys._emit(gid, 'TIMELINE_UPDATE', { event: publicEvent(ev) });
  }

  // ------------------------------------------------------------ inputs
  async onTelemetry(gid, rider) {
    // v3.63 privacy zones: a hidden rider (no position near a saved place) is alive: offline / stale entries close and
    // the battery is watched, but no position rule runs (stops, off route, speed, separation, incident).
    if (rider && rider.zoneHidden) return this._hiddenAlive(gid, rider);
    if (!rider || !Number.isFinite(rider.lat) || (rider.lat === 0 && rider.lng === 0)) return;
    const room = this.convoys.rooms.get(gid);
    if (!room) return;
    const st = await this._state(gid);
    const rs = this._rs(st, rider.userId);
    const t = rider.lastSeenEpochMs || this.now();
    // 3.16 stale rule: the rider's own rhythm (last GAP_RING intervals between fixes, dead zones excluded).
    if (rs.lastFixAt > 0 && t > rs.lastFixAt) {
      const gapS = (t - rs.lastFixAt) / 1000;
      if (gapS <= GAP_MAX_S) { rs.gaps.push(gapS); if (rs.gaps.length > GAP_RING) rs.gaps.shift(); }
    }
    rs.lastFixAt = t;
    const who = { userId: rider.userId, userName: rider.name };

    // Back online?
    if (st.open.has(`OFFLINE:${rider.userId}`)) await this._close(gid, st, `OFFLINE:${rider.userId}`, t);
    // 3.16: updates resumed.
    if (st.open.has(`STALE:${rider.userId}`)) await this._close(gid, st, `STALE:${rider.userId}`, t, { data: { result: 'RESUMED' } });
    // 3.16: low battery (the phone reports its level with every fix).
    await this._battery(gid, st, room, rider, t);

    // Possible incident (hard stop, then still): server side, so riders on older apps get it too.
    await this._incident(gid, st, rs, room, rider, t);

    // Stops (same rule as the report: stay inside the radius for the stop threshold).
    const minStopMs = (room.meta.stopThresholdSeconds ?? 180) * 1000;
    const p = { lat: rider.lat, lng: rider.lng, ts: t };
    const slotStop = `STOPPED:${rider.userId}`;
    // v3.64: paused ride or the 3 min after Resume: no stop is counted (it starts again after the grace).
    if (st.gate && st.gate.quietAll(t) && !st.open.has(slotStop)) rs.cluster = null;
    const c = rs.cluster;
    if (st.gate && st.gate.quietAll(t) && !st.open.has(slotStop)) {
      rs.cluster = { first: p, last: p, sumLat: p.lat, sumLng: p.lng, n: 1 };
    } else if (!c) {
      rs.cluster = { first: p, last: p, sumLat: p.lat, sumLng: p.lng, n: 1 };
    } else {
      const centre = { lat: c.sumLat / c.n, lng: c.sumLng / c.n };
      const d = haversine(centre.lat, centre.lng, p.lat, p.lng);
      const stopped = st.open.has(slotStop);
      if (d <= config.stopRadiusM || (stopped && d <= config.stopExitM)) {
        c.last = p; c.sumLat += p.lat; c.sumLng += p.lng; c.n++;
        if (!stopped && c.last.ts - c.first.ts >= minStopMs) {
          const ctr = { lat: c.sumLat / c.n, lng: c.sumLng / c.n };
          // v3.64: a stop together with the group is recorded (report) but marked, so no rider is alerted about it.
          const groupStop = !!(st.gate && st.gate.rule.isMember(rider.userId));
          await this._open(gid, st, slotStop, { ...who, type: 'STOPPED', startedAt: c.first.ts, lat: ctr.lat, lng: ctr.lng, data: { reason: rider.statusReason || '', ...(groupStop ? { groupStop: true } : {}) } });
        }
      } else {
        if (stopped) await this._close(gid, st, slotStop, c.last.ts);
        rs.cluster = { first: p, last: p, sumLat: p.lat, sumLng: p.lng, n: 1 };
      }
    }

    // Planned stops and destination: every rider's arrival and departure is logged.
    const m = room.meta;
    for (const s of m.stopPoints || []) {
      if (!s.lat || s.status === 'SUGGESTED' || s.status === 'SKIPPED') continue;
      await this._visit(gid, st, rs, rider, p, t, { key: s.stopId, lat: s.lat, lng: s.lng, name: s.name, stopId: s.stopId });
    }
    if (m.destinationLat || m.destinationLng) {
      await this._visit(gid, st, rs, rider, p, t, { key: 'DEST', lat: m.destinationLat, lng: m.destinationLng, name: m.destinationName || 'the destination', stopId: null });
    }

    // Off route. At most every OFF_ROUTE_CHECK_MS per rider (fixes come every second; the entry
    // needs HOLD_MS anyway), and near the rider's last route segment first: a full scan of a long
    // route only when the rider is not near it there (see SERVER_LOAD.md).
    const route = this._route(st, m);
    const slotOff = `OFF_ROUTE:${rider.userId}`;
    if (route && (!rs.offCheckAt || t - rs.offCheckAt >= OFF_ROUTE_CHECK_MS || t < rs.offCheckAt)) {
      rs.offCheckAt = t;
      this.stats.offRouteChecks++;
      const limit = m.offRouteMeters || config.offRouteM;
      const near = alongRoute(p, route, { fromIndex: rs.segIndex, maxLateralM: limit });
      if (near) rs.segIndex = near.segIndex;
      else this.stats.offRouteFullScans++;
      if (!near) {
        if (!rs.offSince) rs.offSince = t;
        if (!st.open.has(slotOff) && t - rs.offSince >= HOLD_MS) {
          const r = distanceToPolyline(p, route);
          await this._open(gid, st, slotOff, { ...who, type: 'OFF_ROUTE', startedAt: rs.offSince, lat: p.lat, lng: p.lng, data: { distanceM: Math.round(r ? r.dist : limit) } });
        }
      } else if (near.lateralM < limit * 0.7) {
        rs.offSince = 0;
        if (st.open.has(slotOff)) await this._close(gid, st, slotOff, t);
      }
    }

    // Group speed limit, lowered near stops and in towns (3.16) when the lead set a town limit.
    await this._speed(gid, st, rs, rider, p, t, m.speedLimitKmh || 0, this._activeLimit(m, p));

    // Separation and the sweeper rules, at most every GROUP_CHECK_MS per convoy, or on same-timestamp batches.
    if (t - st.lastSepCheck >= GROUP_CHECK_MS || t === st.lastSepCheck) {
      st.lastSepCheck = t;
      await this._observeGate(gid, st, room, t);
      await this._checkSubClusters(gid, st, room, t);
      await this._checkSeparation(gid, st, room, t);
      await this._checkSweeper(gid, st, room, t);
      await this._checkAutoRoles(gid, st, room, t);
      await this._checkSweeperDistress(gid, st, room, t);
      await this._checkRegroupConvergence(gid, st, room, t);
      await this._rideKindTick(gid, room, t);
    }
  }

  /**
   * v3.57.7 ride kinds: a meet-up moves to phase 2 by itself when every rider is at the meeting point; a destination
   * ride ends by itself 15 min after the last rider arrived (never while an alert is open). Never throws.
   */
  async _rideKindTick(gid, room, t) {
    try {
      const m = room.meta;
      if (m.gathering && !m.gathering.startedAt && RK.meetupAllHere(m, room.riders.values(), t)) {
        const owner = m.tripHeadUserId || m.tripOwnerUserId || m.createdByUserId;
        await this.convoys.updateGathering(gid, { userId: owner }, { start: true });
      }
      const openAlerts = [...room.alerts.values()].filter((a) => !a.resolved).length;
      if (RK.shouldAutoEnd(m, t, { openAlerts })) await this.convoys.setTripStatus(gid, 'ENDED', { system: true });
    } catch (e) { this.log.warn('[timeline] ride kind tick', e.message); }
  }

  /** v3.63: telemetry of a rider whose position is hidden near a saved place (no coordinates). */
  async _hiddenAlive(gid, rider) {
    const room = this.convoys.rooms.get(gid);
    if (!room) return;
    const st = await this._state(gid);
    const t = rider.lastSeenEpochMs || this.now();
    const rs = this._rs(st, rider.userId);
    rs.lastFixAt = t;
    rs.cluster = null; // no stop is built from missing positions
    if (st.open.has(`OFFLINE:${rider.userId}`)) await this._close(gid, st, `OFFLINE:${rider.userId}`, t);
    if (st.open.has(`STALE:${rider.userId}`)) await this._close(gid, st, `STALE:${rider.userId}`, t, { data: { result: 'RESUMED' } });
    await this._battery(gid, st, room, rider, t);
  }

  /**
   * 3.16 speed by context: { limit, context } for a fix. Within TOWN_RADIUS_M of the start, the
   * destination or a planned stop the town limit applies (the lower of the two when both are set).
   * One distance per place per fix, at most about 22 places.
   */
  _activeLimit(m, p) {
    const group = m.speedLimitKmh || 0;
    const town = m.townLimitKmh || 0;
    if (!town) return { limit: group, context: 'GROUP' };
    const R = config.townRadiusM;
    const near = (lat, lng) => (lat || lng) && haversine(lat, lng, p.lat, p.lng) <= R;
    let inTown = (m.start && near(m.start.lat, m.start.lng)) || near(m.destinationLat || 0, m.destinationLng || 0);
    if (!inTown) {
      for (const s of m.stopPoints || []) {
        if (!s.lat || s.status === 'SUGGESTED' || s.status === 'SKIPPED') continue;
        if (near(s.lat, s.lng)) { inTown = true; break; }
      }
    }
    if (!inTown) return { limit: group, context: 'GROUP' };
    return { limit: group > 0 ? Math.min(group, town) : town, context: 'TOWN' };
  }

  /**
   * Arrival at a planned stop or the destination. Inside the radius AND slow
   * (under 15 km/h) or inside for 30 s counts as reached; riding through
   * without slowing is logged as passed. Leaving closes the visit with its
   * duration. When every rider in the convoy has reached it, the stop is
   * marked visited for the group.
   */
  async _visit(gid, st, rs, rider, p, t, target) {
    rs.visits = rs.visits || {};
    const v = rs.visits[target.key] || (rs.visits[target.key] = { inside: false, enteredAt: 0, reached: false, done: false });
    if (v.done) return;
    const d = haversine(target.lat, target.lng, p.lat, p.lng);
    const dest = target.key === 'DEST';
    // v3.57.5: a destination (town, temple area) gets a wider radius than a planned stop.
    const R = dest ? Math.max(config.reachRadiusM, config.destReachRadiusM) : config.reachRadiusM;
    const who = { userId: rider.userId, userName: rider.name };
    const slot = `VISIT:${target.key}:${rider.userId}`;
    if (d <= R) {
      if (!v.inside) { v.inside = true; v.enteredAt = t; }
      if (!v.reached && ((rider.speedKmh ?? 99) < 15 || t - v.enteredAt >= 30000)) {
        v.reached = true;
        await this._open(gid, st, slot, {
          ...who, type: dest ? 'DESTINATION_REACHED' : 'STOP_REACHED', startedAt: v.enteredAt, lat: target.lat, lng: target.lng,
          placeName: target.name, data: { stopId: target.stopId, name: target.name },
        });
        const res = await this.convoys.recordVisit(gid, target.stopId, rider, { arrivedAt: v.enteredAt }).catch(() => null);
        if (res?.allReachedNow) {
          await this._instant(gid, { type: dest ? 'DESTINATION_ALL_REACHED' : 'STOP_ALL_REACHED', startedAt: t, lat: target.lat, lng: target.lng, placeName: target.name, data: { stopId: target.stopId, name: target.name, riders: res.count } });
        }
      }
    } else if (v.inside && d > R * 1.3) {
      v.inside = false;
      if (v.reached) {
        v.done = true;
        await this._close(gid, st, slot, t);
        await this.convoys.recordVisit(gid, target.stopId, rider, { leftAt: t }).catch(() => null);
      } else {
        v.done = true;
        await this._instant(gid, { ...who, type: 'STOP_PASSED', startedAt: t, lat: target.lat, lng: target.lng, placeName: target.name, data: { stopId: target.stopId, name: target.name, destination: dest } });
        await this.convoys.recordVisit(gid, target.stopId, rider, { passedAt: t }).catch(() => null);
      }
    }
  }

  /**
   * Group speed limit. Riding above (limit + tolerance) for overspeedHoldMs
   * opens an OVERSPEED entry for that rider, so a single GPS spike never
   * counts. Riding at or under the limit for overspeedClearMs closes it with
   * its duration and top speed. Every episode is logged; only the first one
   * is announced to the group (data.notify). A repeat by the same rider
   * before overspeedRenotifyMs has passed since their last episode ended is
   * logged without a new notification.
   */
  async _speed(gid, st, rs, rider, p, t, groupLimit, active = null) {
    const limit = active ? active.limit : groupLimit;
    const context = active ? active.context : 'GROUP';
    const slot = `OVERSPEED:${rider.userId}`;
    const open = st.open.get(slot);
    if (!limit) {
      rs.overSince = 0; rs.underSince = 0; rs.overPeak = 0;
      if (open) await this._close(gid, st, slot, t);
      return;
    }
    const v = Math.round(Number(rider.speedKmh) || 0);
    if (v > limit + config.overspeedToleranceKmh) {
      rs.underSince = 0;
      if (open) {
        if (v > (open.data.maxKmh || 0)) open.data.maxKmh = v;
        return;
      }
      if (!rs.overSince) { rs.overSince = t; rs.overPeak = v; rs.overAt = { lat: p.lat, lng: p.lng }; return; }
      rs.overPeak = Math.max(rs.overPeak || 0, v);
      if (t - rs.overSince < config.overspeedHoldMs) return;
      rs.overCount = (rs.overCount || 0) + 1;
      const notify = !rs.overEndedAt || rs.overSince - rs.overEndedAt >= config.overspeedRenotifyMs;
      await this._open(gid, st, slot, {
        userId: rider.userId, userName: rider.name, type: 'OVERSPEED', startedAt: rs.overSince,
        lat: rs.overAt?.lat ?? p.lat, lng: rs.overAt?.lng ?? p.lng,
        data: { limitKmh: limit, maxKmh: rs.overPeak, count: rs.overCount, notify, context },
      });
      rs.overSince = 0;
    } else if (v <= limit) {
      rs.overSince = 0;
      if (!open) return;
      if (!rs.underSince) rs.underSince = t;
      if (t - rs.underSince >= config.overspeedClearMs) await this._endOverspeed(gid, st, rs, slot);
    }
  }

  async _endOverspeed(gid, st, rs, slot) {
    const at = rs.underSince;
    rs.underSince = 0;
    rs.overEndedAt = at;
    await this._close(gid, st, slot, at);
  }

  /**
   * v3.64 field fix (group stopped together, paused, resumed): feeds the ride's alert gate (src/group_stop.js) and
   * quiets what it covers. A group stop marks the members' open STOPPED entries (kept for the report, never alerted),
   * closes their SEPARATED / STALE / BEHIND entries, and tells the far riders who keep riding, once per episode
   * (GROUP_STOPPED, notify = those riders). Paused or the 3 min after Resume: every SEPARATED / STALE / BEHIND entry
   * closes and every open STOPPED is marked; nothing of that kind opens until the grace ends.
   */
  async _observeGate(gid, st, room, t) {
    const riders = oncePerBike([...room.riders.values()].filter((r) => r.lat || r.lng));
    const g = st.gate.observe(room.meta.tripStatus, riders, t);
    const quietAll = g.quietAll(t);
    const result = g.paused ? 'PAUSED' : 'RESUMED';
    for (const [slot, ev] of [...st.open.entries()]) {
      const cut = slot.indexOf(':');
      if (cut < 0) continue;
      const kind = slot.slice(0, cut);
      const uid = slot.slice(cut + 1);
      if (!['STOPPED', 'SEPARATED', 'STALE', 'BEHIND'].includes(kind)) continue;
      const member = g.rule.isMember(uid);
      if (!quietAll && !member) continue;
      if (kind === 'STOPPED') {
        const mark = quietAll ? { quiet: result } : { groupStop: true };
        if (ev.data && Object.keys(mark).every((k) => ev.data[k] === mark[k])) continue;
        ev.data = { ...(ev.data || {}), ...mark };
        await this._update(gid, ev);
        continue;
      }
      await this._close(gid, st, slot, t, { data: { result: quietAll ? result : 'GROUP_STOPPED' } });
      const rs = st.riders.get(uid);
      if (rs) { if (kind === 'SEPARATED') rs.sepSince = 0; if (kind === 'BEHIND') rs.behindSince = 0; }
    }
    if (g.rule.stopped && g.rule.episode !== st.gateEpisode) {
      st.gateEpisode = g.rule.episode;
      const c = g.rule.centre;
      if (g.rule.farMoving.length && c) {
        await this._instant(gid, { type: 'GROUP_STOPPED', startedAt: t, lat: c.lat, lng: c.lng, data: { riders: g.rule.members.size, notify: [...g.rule.farMoving], episode: g.rule.episode } });
      }
    }
  }

  async _checkSeparation(gid, st, room, t) {
    const all = [...room.riders.values()].filter((r) => t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng));
    const fresh = oncePerBike(all);
    // A seated pillion is never separated from their own bike: forget / close their own entry.
    if (fresh.length !== all.length) {
      const counted = new Set(fresh.map((r) => r.userId));
      for (const r of all) {
        if (counted.has(r.userId)) continue;
        this._rs(st, r.userId).sepSince = 0;
        const slot = `SEPARATED:${r.userId}`;
        if (st.open.has(slot)) await this._close(gid, st, slot, t, { data: { result: 'PILLION' } });
      }
    }
    if (fresh.length < 2) return;
    const limit = room.meta.distanceThresholdMeters ?? 1000;
    const centre = medianCentre(fresh);
    for (const r of fresh) {
      let d;
      if (fresh.length === 2) {
        const other = fresh.find((o) => o.userId !== r.userId);
        d = haversine(r.lat, r.lng, other.lat, other.lng);
      } else {
        d = haversine(r.lat, r.lng, centre.lat, centre.lng);
      }
      const rs = this._rs(st, r.userId);
      const slot = `SEPARATED:${r.userId}`;
      // v3.64: paused, resume grace or stopped with the group: no separation is counted.
      if (st.gate && st.gate.quietAbout(r.userId, t)) { rs.sepSince = 0; continue; }
      if (d > limit) {
        if (!rs.sepSince) rs.sepSince = t;
        const open = st.open.get(slot);
        if (open) { open.data.maxDistanceM = Math.max(open.data.maxDistanceM || 0, Math.round(d)); continue; }
        if (t - rs.sepSince >= HOLD_MS) {
          // v3.64: the group stopped and this rider rode on: the app shows "Your group has stopped" to them.
          const gs = st.gate && st.gate.rule.stopped ? { groupStopped: true } : {};
          await this._open(gid, st, slot, { userId: r.userId, userName: r.name, type: 'SEPARATED', startedAt: rs.sepSince, lat: r.lat, lng: r.lng, data: { distanceM: Math.round(d), maxDistanceM: Math.round(d), limitM: limit, ...gs } });
        }
      } else if (d < limit * 0.8) {
        rs.sepSince = 0;
        if (st.open.has(slot)) await this._close(gid, st, slot, t);
      }
    }
  }

  /** Periodic: offline detection, stale riders (3.16). */
  async tick() {
    const t = this.now();
    for (const [gid, room] of this.convoys.rooms) {
      if (!['STARTED', 'PAUSED'].includes(room.meta.tripStatus)) continue;
      if (this.convoys.passive && this.convoys.passive(gid)) continue; // run by the peer gateway (src/mirror.js)
      const st = await this._state(gid);
      await this._observeGate(gid, st, room, t); // v3.64: status and group stop also without new telemetry
      const limit = (room.meta.offlineAlertMinutes || config.offlineAlertMinutes) * 60000;
      const typical = this._typicalGap(st);
      const staleS = Math.max(config.staleMinS, config.staleFactor * typical);
      for (const r of room.riders.values()) {
        const last = r.lastSeenEpochMs || 0;
        const slot = `OFFLINE:${r.userId}`;
        if (last && t - last >= limit && !st.open.has(slot)) {
          await this._open(gid, st, slot, { userId: r.userId, userName: r.name, type: 'OFFLINE', startedAt: last, lat: r.lat, lng: r.lng, data: { cause: 'NO_SIGNAL' } });
        }
        await this._stale(gid, st, room, r, t, { typical, staleS });
        await this._escalateOffline(gid, st, room, r, t);
        const rsi = st.riders.get(r.userId);
        if (rsi?.hardStop) await this._maybeOpenIncident(gid, st, rsi, room, r, t);
        // A rider who slowed down and then parked sends few fixes: end the episode here.
        const rs = st.riders.get(r.userId);
        const over = `OVERSPEED:${r.userId}`;
        if (rs?.underSince && st.open.has(over) && t - rs.underSince >= config.overspeedClearMs) await this._endOverspeed(gid, st, rs, over);
      }
      await this._checkSweeperDistress(gid, st, room, t);
      await this._checkRegroupConvergence(gid, st, room, t);
    }
  }

  async onConvoyEvent(gid, payload) {
    switch (payload.type) {
      case 'RIDER_UPDATE':
        if (payload.joined) {
          const r = payload.rider;
          await this._state(gid);
          await this._instant(gid, { userId: r.userId, userName: r.name, type: 'JOINED', lat: r.lat, lng: r.lng });
        }
        return;
      case 'RIDER_LEFT': {
        const st = await this._state(gid);
        for (const slot of [...st.open.keys()]) if (slot.endsWith(`:${payload.userId}`)) await this._close(gid, st, slot);
        st.riders.delete(payload.userId);
        await this._instant(gid, { userId: payload.userId, userName: payload.name, type: 'LEFT' });
        return;
      }
      case 'ALERT': {
        const a = payload.alert;
        const st = await this._state(gid);
        const data = { alertId: a.alertId, alertType: a.alertType, auto: !!a.auto, responders: [], source: sourceOf(a) };
        if (a.reportedBy) { data.reportedBy = a.reportedBy; data.reportedByName = a.reportedByName || this._name(gid, a.reportedBy); }
        if (a.details && Number.isFinite(a.details.speedBeforeKmh)) data.speedBeforeKmh = a.details.speedBeforeKmh;
        await this._open(gid, st, `SOS:${a.alertId}`, { userId: a.userId, userName: a.userName, type: 'SOS', startedAt: a.timestamp, lat: a.lat, lng: a.lng, data });
        // An SOS replaces a possible incident of the same rider.
        await this._close(gid, st, `INCIDENT:${a.userId}`, this.now(), { data: { result: 'SOS' } });
        return;
      }
      case 'ALERT_RESOLVED': {
        const st = await this._state(gid);
        await this._close(gid, st, `SOS:${payload.alertId}`, this.now(), {
          data: { resolvedBy: payload.by, resolvedByName: this._name(gid, payload.by), ...(payload.status ? { status: payload.status } : {}) },
        });
        return;
      }
      case 'TRIP_STATUS': {
        const st = await this._state(gid);
        const map = { PAUSED: 'TRIP_PAUSED', STARTED: 'TRIP_RESUMED', ENDED: 'TRIP_ENDED', PLANNING: 'TRIP_PLANNING' };
        if (payload.tripStatus === 'ENDED') {
          for (const slot of [...st.open.keys()]) await this._close(gid, st, slot);
          await this._instant(gid, { type: 'TRIP_ENDED', data: { system: !!payload.system } });
          if (config.reportDelayMs > 0) await new Promise((r) => { const t = setTimeout(r, config.reportDelayMs); if (t.unref) t.unref(); });
          await this.finishTrip(gid);
          this.states.delete(gid);
          return;
        }
        await this._instant(gid, { type: map[payload.tripStatus] || 'TRIP_STATUS', data: { status: payload.tripStatus } });
        // v3.64: pause / resume quiets stop-type alerts at once (closes, marks; 3 min grace after Resume).
        const room = this.convoys.rooms.get(gid);
        if (room) await this._observeGate(gid, st, { ...room, meta: { ...room.meta, tripStatus: payload.tripStatus } }, this.now());
        return;
      }
      default:
    }
  }

  async onActivity(gid, act) {
    const st = await this._state(gid);
    const who = act.user ? { userId: act.user.userId, userName: act.user.name } : {};
    switch (act.type) {
      case 'TRIP_STARTED':
        return this._instant(gid, { ...who, type: 'TRIP_STARTED', lat: act.lat, lng: act.lng, placeName: act.placeName || '', data: { name: act.name } });
      case 'STOP_ADDED':
        return this._instant(gid, { ...who, type: 'STOP_ADDED', lat: act.stop.lat, lng: act.stop.lng, placeName: act.stop.name, data: { stopId: act.stop.stopId, name: act.stop.name, category: act.stop.category, suggestedBy: act.suggestedBy || '' } });
      case 'STOP_SUGGESTED':
        return this._instant(gid, { ...who, type: 'STOP_SUGGESTED', lat: act.stop.lat, lng: act.stop.lng, placeName: act.stop.name, data: { stopId: act.stop.stopId, name: act.stop.name, category: act.stop.category } });
      case 'STOP_SKIPPED':
        return this._instant(gid, { ...who, type: 'STOP_SKIPPED', placeName: act.stop.name, data: { stopId: act.stop.stopId, name: act.stop.name } });
      // v3.63: a road hazard the lead logged (counted in the trip report as hazards logged).
      case 'ROAD_HAZARD':
        return this._instant(gid, { ...who, type: 'ROAD_HAZARD', lat: act.lat, lng: act.lng, placeName: '', data: { classification: String(act.classification || '').slice(0, 30) } });
      case 'ROUTE_CHANGED':
        return this._instant(gid, { ...who, type: 'ROUTE_CHANGED', lat: act.place?.lat, lng: act.place?.lng, placeName: act.place?.name || '', data: { change: act.change } });
      case 'STATUS': {
        const open = st.open.get(`STOPPED:${act.user.userId}`);
        if (open && act.reason) { open.data.reason = act.reason; open.updatedAt = this.now(); await this.repo.upsertEvent(open).catch(() => {}); this.convoys._emit(gid, 'TIMELINE_UPDATE', { event: publicEvent(open) }); }
        if (!act.reason) return null;
        return this._instant(gid, { ...who, type: 'STATUS', lat: act.lat, lng: act.lng, data: { reason: act.reason, message: act.message || '' } });
      }
      case 'SOS_RESPONSE': {
        const a = act.alert;
        await this._instant(gid, {
          ...who, type: 'SOS_RESPONSE', startedAt: act.at,
          data: { alertId: a.alertId, kind: act.kind, forUserId: a.userId, forUserName: a.userName || this._name(gid, a.userId) },
        });
        const open = st.open.get(`SOS:${a.alertId}`);
        if (open) {
          open.data = { ...(open.data || {}), responders: act.responders };
          open.updatedAt = this.now();
          await this.repo.upsertEvent(open).catch((e) => this.log.warn('[timeline] save failed', e.message));
          this.convoys._emit(gid, 'TIMELINE_UPDATE', { event: publicEvent(open) });
        }
        return null;
      }
      // 3.15: the emergency's status and the nearby responder (first name, status, ETA) on the open SOS entry.
      case 'EMERGENCY_STATUS':
      case 'EMERGENCY_NETWORK': {
        const open = act.alert && st.open.get(`SOS:${act.alert.alertId}`);
        if (!open) return null;
        const data = { ...(open.data || {}), status: act.alert.status || open.data?.status };
        if (act.type === 'EMERGENCY_NETWORK' && act.network) data.network = { name: String(act.network.name || ''), status: act.network.status, etaS: act.network.etaS ?? null };
        open.data = data;
        await this._update(gid, open);
        return null;
      }
      case 'ROLE_CHANGED':
        return this._instant(gid, { ...who, type: 'ROLE_CHANGED', data: { role: act.role, from: act.from || '', byUserId: act.byUserId || '', auto: act.auto === true } });
      // 3.55: two riders swapped bikes (BIKES), or a rider and their pillion changed places (PILLION).
      case 'VEHICLE_SWAP':
        return this._instant(gid, { ...who, type: 'VEHICLE_SWAP', data: {
          kind: act.kind === 'PILLION' ? 'PILLION' : 'BIKES', withUserId: act.withUserId || '', withName: act.withName || this._name(gid, act.withUserId),
          vehicleNo: String(act.vehicleNo || '').slice(0, 20), withVehicleNo: String(act.withVehicleNo || '').slice(0, 20),
        } });
      case 'REGROUP_INITIATED': {
        const rg = act.regroup;
        await this._open(gid, st, 'REGROUP', {
          ...who,
          type: 'REGROUP_INITIATED',
          startedAt: rg?.createdAt || this.now(),
          lat: act.lat,
          lng: act.lng,
          placeName: act.placeName || '',
          data: {
            regroupId: rg?.regroupId,
            suggestedByUserId: rg?.suggestedByUserId,
            targetAction: rg?.targetAction,
            targetKmh: rg?.targetKmh,
          },
        });
        return null;
      }
      case 'REGROUP_COMPLETED': {
        if (st.open.has('REGROUP')) {
          await this._close(gid, st, 'REGROUP', act.completedAt || this.now(), {
            data: { reason: act.reason || 'COMPLETED' },
          });
        }
        await this._instant(gid, {
          ...who,
          type: 'REGROUP_COMPLETED',
          startedAt: act.completedAt || this.now(),
          lat: act.lat,
          lng: act.lng,
          placeName: act.placeName || '',
          data: { reason: act.reason || 'COMPLETED' },
        });
        return null;
      }
      case 'CORIDE': {
        const slot = `CORIDE:${act.user.userId}`;
        if (act.withUserId) return this._open(gid, st, slot, { ...who, type: 'CORIDE', startedAt: this.now(), data: { withUserId: act.withUserId, withName: this._name(gid, act.withUserId) } });
        return this._close(gid, st, slot);
      }
      default:
        return null;
    }
  }

  // ------------------------------------------------------- safety (3.14)
  /** Saves an open entry's changed data and pushes it to the room. */
  async _update(gid, ev) {
    ev.updatedAt = this.now();
    await this.repo.upsertEvent(ev).catch((e) => this.log.warn('[timeline] save failed', e.message));
    this.convoys._emit(gid, 'TIMELINE_UPDATE', { event: publicEvent(ev) });
  }

  /** True when the point is within INCIDENT_STOP_NEAR_M of a planned stop or the destination. */
  _nearPlannedStop(meta, lat, lng) {
    const R = config.incidentStopNearM;
    for (const s of meta.stopPoints || []) {
      if (!s.lat || s.status === 'SUGGESTED' || s.status === 'SKIPPED') continue;
      if (haversine(s.lat, s.lng, lat, lng) <= R) return true;
    }
    if ((meta.destinationLat || meta.destinationLng) && haversine(meta.destinationLat, meta.destinationLng, lat, lng) <= R) return true;
    return false;
  }

  /**
   * C3 possible incident: from INCIDENT_FROM_KMH or more to INCIDENT_STOP_KMH or less within
   * INCIDENT_STOP_WITHIN_S marks a hard stop; still (slow, inside INCIDENT_STILL_RADIUS_M) for
   * INCIDENT_STILL_S opens POSSIBLE_INCIDENT for the lead(s) and the nearest riders. Moving on closes it.
   */
  async _incident(gid, st, rs, room, rider, t) {
    const speed = Number(rider.speedKmh) || 0;
    const slot = `INCIDENT:${rider.userId}`;
    const open = st.open.get(slot);
    if (open && (speed >= 15 || (Number.isFinite(open.lat) && open.lat !== null && haversine(open.lat, open.lng, rider.lat, rider.lng) > 100))) {
      await this._close(gid, st, slot, t, { data: { result: 'MOVED' } });
    }
    if (rs.hardStop && (speed > config.incidentStopKmh || haversine(rs.hardStop.lat, rs.hardStop.lng, rider.lat, rider.lng) > config.incidentStillRadiusM)) {
      rs.hardStop = null;
      // v3.57.4: the rider being asked ("You stopped suddenly") is moving about: the question goes away, nobody is paged.
      const asked = st.open.get(slot);
      if (asked && asked.type === 'INCIDENT_CHECK') await this._close(gid, st, slot, t, { data: { result: 'MOVED' } });
    }
    if (speed >= config.incidentFromKmh) {
      rs.fastAt = t; rs.fastKmh = speed;
    } else if (speed <= config.incidentStopKmh && !rs.hardStop && rs.fastAt && t - rs.fastAt <= config.incidentStopWithinS * 1000) {
      rs.hardStop = { at: t, lat: rider.lat, lng: rider.lng, fromKmh: Math.round(rs.fastKmh || 0), opened: false };
      rs.fastAt = 0;
    }
    if (rs.hardStop) await this._maybeOpenIncident(gid, st, rs, room, rider, t);
  }

  /**
   * v3.57.4 staged and corroborated (the numbers and their reasons: src/config.js incidentAskS ...). The 3.14 rule paged
   * the lead 2 min after ANY quick stop away from a planned stop (a tea stall, a photo, a phone that stopped sending in
   * the background): the false alerts riders complained about. Now:
   *  1. phone still reporting  -> INCIDENT_CHECK: only the rider is asked ("You stopped suddenly. Tap I'm OK").
   *     No answer / reason / riding on within INCIDENT_ASK_S -> POSSIBLE_INCIDENT (reason HARD_STOP) for the lead.
   *  2. phone silent since the stop, others report from near there -> POSSIBLE_INCIDENT (reason SILENT_AFTER_STOP)
   *     at once after the still time: this is the crash the phone itself cannot report.
   *  3. phone silent and nobody reports from near there (a dead zone, or riding alone) -> the same, but only after
   *     INCIDENT_STILL_DEADZONE_S, marked deadZone.
   * Never while the ride is paused, in the grace after Resume, or while this rider is stopped with the group.
   */
  async _maybeOpenIncident(gid, st, rs, room, rider, t) {
    const hs = rs.hardStop;
    if (!hs || hs.opened || t - hs.at < config.incidentStillS * 1000) return;
    if (room.meta.tripStatus !== 'STARTED') return;
    if (st.gate && st.gate.quietAbout(rider.userId, t)) return; // paused / resume grace / parked with the group
    // The group stopped together (red light, toll queue, jam): every rider made the same hard stop.
    // Wait longer before paging the lead; riders who stopped beside a fallen rider are already there.
    if (t - hs.at < config.incidentStillGroupS * 1000 && this._stoppedWithOthers(room, rider.userId, hs, t)) return;
    const slot = `INCIDENT:${rider.userId}`;
    const current = room.riders.get(rider.userId) || rider;
    const openEv = st.open.get(slot);
    if (openEv && openEv.type !== 'INCIDENT_CHECK') { hs.opened = true; return; }
    if (current.statusReason) { // the rider said why they stopped
      if (openEv) await this._close(gid, st, slot, t, { data: { result: 'REASON' } });
      return;
    }
    if ([...room.alerts.values()].some((a) => !a.resolved && a.userId === rider.userId)) return;
    if (this._nearPlannedStop(room.meta, hs.lat, hs.lng)) { hs.opened = true; return; }

    const lastSeen = Number(current.lastSeenEpochMs) || 0;
    const silent = !lastSeen || t - lastSeen >= config.incidentSilentS * 1000;
    const base = { userId: rider.userId, userName: rider.name, startedAt: hs.at, lat: hs.lat, lng: hs.lng };
    if (!silent && config.incidentAskS > 0) {
      // Stage 1: the phone is alive. Ask the rider first; the lead hears only when nobody answers.
      if (!openEv) {
        hs.askedAt = t;
        await this._open(gid, st, slot, { ...base, type: 'INCIDENT_CHECK', data: { fromKmh: hs.fromKmh, reason: 'HARD_STOP', notify: [], auto: true } });
        return;
      }
      if (t - (hs.askedAt || t) < config.incidentAskS * 1000) return;
    }
    let deadZone = false;
    if (silent) {
      const others = [...room.riders.values()].filter((r) => r.userId !== rider.userId && (r.lat || r.lng) && t - (r.lastSeenEpochMs || 0) <= FRESH_MS);
      const network = others.some((r) => haversine(hs.lat, hs.lng, r.lat, r.lng) <= config.incidentNetNearM);
      if (!network) {
        if (t - hs.at < config.incidentStillDeadzoneS * 1000) return; // probably just no coverage there: wait
        deadZone = true;
      }
    }
    hs.opened = true;
    if (openEv) await this._close(gid, st, slot, t, { data: { result: 'NO_ANSWER' } });
    await this._open(gid, st, slot, {
      ...base, type: 'POSSIBLE_INCIDENT',
      data: {
        fromKmh: hs.fromKmh, reason: silent ? 'SILENT_AFTER_STOP' : 'HARD_STOP', ...(deadZone ? { deadZone: true } : {}),
        ...(silent && lastSeen ? { silentS: Math.round((t - lastSeen) / 1000) } : {}), ...(openEv ? { asked: true } : {}),
        notify: this._incidentNotify(room, rider.userId, hs, t), auto: true,
      },
    });
  }

  /** True when another rider seen in the last 2 min is slow (15 km/h or less) within INCIDENT_GROUP_NEAR_M of the stop. */
  _stoppedWithOthers(room, subjectId, at, t) {
    for (const r of room.riders.values()) {
      if (r.userId === subjectId || !(r.lat || r.lng) || t - (r.lastSeenEpochMs || 0) > FRESH_MS) continue;
      if ((Number(r.speedKmh) || 0) > 15) continue;
      if (haversine(at.lat, at.lng, r.lat, r.lng) <= config.incidentGroupNearM) return true;
    }
    return false;
  }

  /** Lead(s) and sweeper(s), plus the INCIDENT_NEAREST nearest other riders seen in the last 2 minutes. */
  _incidentNotify(room, subjectId, at, t) {
    const notify = [];
    const subject = room.riders.get(subjectId);
    const isSweeperDistress = subject?.role === 'SWEEPER';

    for (const r of room.riders.values()) {
      if (r.userId === subjectId) continue;
      if (r.role === 'LEAD' || room.meta.createdByUserId === r.userId) {
        notify.push(r.userId);
      } else if (!isSweeperDistress && r.role === 'SWEEPER') {
        notify.push(r.userId);
      }
    }
    // Reverse-escalation: sweeper distress is routed only to Lead(s) to avoid moving pack panic
    if (isSweeperDistress) {
      return notify;
    }
    const near = [...room.riders.values()]
      .filter((r) => r.userId !== subjectId && !notify.includes(r.userId) && t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng))
      .map((r) => ({ id: r.userId, d: haversine(at.lat, at.lng, r.lat, r.lng) }))
      .sort((a, b) => a.d - b.d)
      .slice(0, Math.max(0, config.incidentNearest));
    for (const n of near) notify.push(n.id);
    return notify;
  }

  /**
   * B3: offline for NO_SIGNAL_ESCALATE_MIN after riding at NO_SIGNAL_MIN_KMH or more, away from
   * planned stops and not a clean app close: marked escalated (the lead is alerted by the apps).
   */
  async _escalateOffline(gid, st, room, r, t) {
    const ev = st.open.get(`OFFLINE:${r.userId}`);
    if (!ev || ev.data?.escalated || ev.data?.cause === 'APP_CLOSED') return;
    if (t - ev.startedAt < config.noSignalEscalateMin * 60000) return;
    if (st.gate && st.gate.quietAbout(r.userId, t)) return; // v3.64: not while paused / parked with the group
    const kmh = Number(r.speedKmh) || 0;
    if (kmh < config.noSignalMinKmh) return;
    if ((r.lat || r.lng) && this._nearPlannedStop(room.meta, r.lat, r.lng)) return;
    ev.data = { ...(ev.data || {}), escalated: true, lastKmh: Math.round(kmh) };
    await this._update(gid, ev);
  }

  /** Presence (BYE, socket close): a clean app close opens OFFLINE at once (no 5 min wait). */
  async onPresence(gid, p) {
    if (p.presence !== 'APP_CLOSED') return;
    const room = this.convoys.rooms.get(gid);
    if (!room || !['STARTED', 'PAUSED'].includes(room.meta.tripStatus)) return;
    const st = await this._state(gid);
    const r = p.rider || room.riders.get(p.userId);
    if (!r) return;
    const slot = `OFFLINE:${p.userId}`;
    const open = st.open.get(slot);
    if (st.open.has(`STALE:${p.userId}`)) await this._close(gid, st, `STALE:${p.userId}`, this.now(), { data: { result: 'APP_CLOSED' } });
    if (open) {
      if (open.data?.cause !== 'APP_CLOSED') { open.data = { ...(open.data || {}), cause: 'APP_CLOSED' }; await this._update(gid, open); }
      return;
    }
    await this._open(gid, st, slot, {
      userId: r.userId, userName: r.name, type: 'OFFLINE', startedAt: r.lastSeenEpochMs || this.now(), lat: r.lat, lng: r.lng, data: { cause: 'APP_CLOSED' },
    });
  }

  /** JOIN with prevExit KILLED: Android closed the app; the open OFFLINE entry says so. */
  async markKilled(gid, userId, downFrom) {
    const st = await this._state(gid);
    const ev = st.open.get(`OFFLINE:${userId}`);
    if (!ev) return false;
    ev.data = { ...(ev.data || {}), cause: 'KILLED', ...(downFrom ? { downFrom } : {}) };
    await this._update(gid, ev);
    return true;
  }

  /**
   * CHECK_IN from the solo check-in. NO_REPLY opens NO_REPLY:<uid> (once while open).
   * OK closes the rider's possible incident and no-reply entries and logs CHECK_IN when it closed one.
   */
  async checkIn(gid, user, msg = {}) {
    const room = await this.convoys.getRoom(gid);
    const rider = room.riders.get(user.userId);
    if (!rider) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const result = msg.result;
    if (result !== 'OK' && result !== 'NO_REPLY') throw new ConvoyError('Check-in result must be OK or NO_REPLY.', 400);
    const followUp = msg.context === 'FOLLOW_UP';
    // 3.16: the follow-up after a crash alarm only says "still okay"; it never opens or closes anything.
    if (followUp && result !== 'OK') throw new ConvoyError('A follow-up check-in can only be OK.', 400, 'BAD_RESULT');
    const st = await this._state(gid);
    const t = this.now();
    const num = (v) => (v === null || v === undefined || typeof v === 'boolean' || v === '' ? NaN : Number(v));
    const lat = Number.isFinite(num(msg.lat)) ? Math.max(-90, Math.min(90, num(msg.lat))) : rider.lat;
    const lng = Number.isFinite(num(msg.lng)) ? Math.max(-180, Math.min(180, num(msg.lng))) : rider.lng;
    if (followUp) {
      await this._instant(gid, { userId: user.userId, userName: rider.name, type: 'FOLLOW_UP', startedAt: t, lat, lng, data: { result: 'OK' } });
      return { followUp: true };
    }
    // 3.55 pillion pair (owner decision): one bike, one answer. The other phone on this bike (the
    // rider, or the seated pillion) answering the missing-rider check counts for both.
    const partner = bikePartnerOf(room, rider);
    if (result === 'NO_REPLY') {
      if (partner && msg.context === 'MISSING_RIDER') {
        // The partner's "no answer" is already with the lead: no second entry for the same bike.
        if (st.open.has(`NO_REPLY:${partner.userId}`)) return { opened: false, sameBike: partner.userId };
        // The partner answered this stop (I'm OK, a stop reason, Need help): nothing to tell.
        const answeredAt = partner.statusReason ? Number(partner.stoppedSince) || 0 : 0;
        if (answeredAt && t - answeredAt <= BIKE_ANSWER_WINDOW_MS && t - answeredAt >= -BIKE_ANSWER_WINDOW_MS) return { opened: false, answeredOnBike: partner.userId };
      }
      const awayM = Number.isFinite(num(msg.awayM)) ? Math.round(Math.max(0, Math.min(500000, num(msg.awayM)))) : 0;
      // 3.55 missing-rider check (the phone decided; the server only relays): the lead's text says why.
      const why = msg.context === 'MISSING_RIDER' ? { context: 'MISSING_RIDER' } : {};
      await this._open(gid, st, `NO_REPLY:${user.userId}`, { userId: user.userId, userName: rider.name, type: 'NO_REPLY', startedAt: t, lat, lng, data: { awayM, ...why } });
      return { opened: true };
    }
    const rs = st.riders.get(user.userId);
    if (rs) rs.hardStop = null;
    let closed = 0;
    for (const slot of [`INCIDENT:${user.userId}`, `NO_REPLY:${user.userId}`]) {
      if (await this._close(gid, st, slot, t, { data: { result: 'OK' } })) closed++;
    }
    // ... and the bike partner's "no answer" too (never their possible incident: that is their own alarm).
    if (partner && await this._close(gid, st, `NO_REPLY:${partner.userId}`, t, { data: { result: 'OK', answeredBy: 'BIKE_PARTNER' } })) closed++;
    if (closed) await this._instant(gid, { userId: user.userId, userName: rider.name, type: 'CHECK_IN', startedAt: t, lat, lng, data: { result: 'OK' } });
    return { closed };
  }

  // ------------------------------------------------------- safety (3.16)
  /** Riders to tell about a rider's trouble: the lead(s) and the sweeper (never the rider). */
  _leadsAndSweeper(room, subjectId) {
    const out = [];
    for (const r of room.riders.values()) {
      if (r.userId === subjectId) continue;
      if (r.role === 'LEAD' || room.meta.createdByUserId === r.userId) out.push(r.userId);
    }
    for (const r of room.riders.values()) if (r.userId !== subjectId && r.role === 'SWEEPER' && !out.includes(r.userId)) out.push(r.userId);
    return out;
  }

  /** The group's typical gap between fixes (s): median of each rider's median gap (riders with 3 gaps or more), default 20. */
  _typicalGap(st) {
    const meds = [];
    for (const rs of st.riders.values()) {
      if (!rs.gaps || rs.gaps.length < 3) continue;
      meds.push(median(rs.gaps));
    }
    return meds.length ? median(meds) : 20;
  }

  /**
   * Stale rider (item 10): riding (last speed 1 km/h or more, parked phones heartbeat slowly on
   * purpose), online as far as presence knows, no OFFLINE entry yet, and no fix for longer than
   * max(STALE_MIN_S, STALE_FACTOR x the group's typical gap). Closed by the next fix (RESUMED),
   * replaced when OFFLINE opens (OFFLINE), on leave and at trip end.
   */
  async _stale(gid, st, room, r, t, { typical, staleS }) {
    const slot = `STALE:${r.userId}`;
    const open = st.open.get(slot);
    if (st.open.has(`OFFLINE:${r.userId}`) || r.presence === 'APP_CLOSED') {
      if (open) await this._close(gid, st, slot, t, { data: { result: st.open.has(`OFFLINE:${r.userId}`) ? 'OFFLINE' : 'APP_CLOSED' } });
      return;
    }
    if (open) return;
    if (st.gate && st.gate.quietAbout(r.userId, t)) return; // v3.64: paused, resume grace or parked with the group
    const last = r.lastSeenEpochMs || 0;
    if (!last || !(r.lat || r.lng) || (Number(r.speedKmh) || 0) < 1) return;
    const gapS = (t - last) / 1000;
    if (gapS < staleS) return;
    await this._open(gid, st, slot, {
      userId: r.userId, userName: r.name, type: 'STALE_UPDATE', startedAt: last, lat: r.lat, lng: r.lng,
      data: { gapS: Math.round(gapS), typicalS: Math.round(typical), notify: this._leadsAndSweeper(room, r.userId) },
    });
  }

  /**
   * Low battery (item 12): at or under BATTERY_LOW_PCT and not charging opens LOW_BATTERY:<uid> for
   * the lead and sweeper; the level is updated only when it drops by 5 or more; charging or
   * BATTERY_OK_PCT closes it (CHARGING / RECOVERED), as do leave and trip end.
   */
  async _battery(gid, st, room, rider, t) {
    const level = Number(rider.batteryLevel);
    if (!Number.isFinite(level)) return;
    const charging = rider.isCharging === true;
    const slot = `BATTERY:${rider.userId}`;
    const open = st.open.get(slot);
    if (open) {
      if (charging) return this._close(gid, st, slot, t, { data: { result: 'CHARGING' } });
      if (level >= config.batteryOkPct) return this._close(gid, st, slot, t, { data: { result: 'RECOVERED' } });
      if ((open.data.level ?? 100) - level >= 5) { open.data = { ...open.data, level: Math.round(level) }; await this._update(gid, open); }
      return null;
    }
    if (level > config.batteryLowPct || charging) return null;
    return this._open(gid, st, slot, {
      userId: rider.userId, userName: rider.name, type: 'LOW_BATTERY', startedAt: t, lat: rider.lat, lng: rider.lng,
      data: { level: Math.round(level), notify: this._leadsAndSweeper(room, rider.userId) },
    });
  }

  /**
   * Sweeper rule (item 11), every 5 s with the separation check: with a fresh, positioned sweeper,
   * every other fresh rider further than SWEEPER_BEHIND_M behind them (along the route when both
   * project on it within 300 m; by distance to the destination without a route) for HOLD_MS opens
   * BEHIND:<uid> for the sweeper and the lead. Closed under 100 m behind, and all at once when the
   * sweeper changes or leaves.
   */
  async _checkSweeper(gid, st, room, t) {
    const fresh = (r) => t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng);
    const sweeper = [...room.riders.values()].find((r) => r.role === 'SWEEPER');
    const sid = sweeper ? sweeper.userId : null;
    if (st.sweeperId !== sid) {
      st.sweeperId = sid;
      for (const slot of [...st.open.keys()]) if (slot.startsWith('BEHIND:')) await this._close(gid, st, slot, t, { data: { result: 'SWEEPER_CHANGED' } });
      for (const rs of st.riders.values()) rs.behindSince = 0;
    }
    if (!sweeper || !fresh(sweeper)) return;
    const m = room.meta;
    const route = this._route(st, m);
    const dest = (m.destinationLat || m.destinationLng) ? { lat: m.destinationLat, lng: m.destinationLng } : null;
    if (!route && !dest) return;
    const srs = this._rs(st, sid);
    let sAlong = null;
    if (route) {
      const on = alongRoute({ lat: sweeper.lat, lng: sweeper.lng }, route, { fromIndex: srs.segIndex });
      if (on) { sAlong = on.alongM; srs.segIndex = on.segIndex; }
    }
    // 3.55 pillion seat: one check per bike (a seated pillion is behind exactly when their rider is).
    const counted = new Set(oncePerBike([...room.riders.values()].filter(fresh)).map((r) => r.userId));
    for (const r of room.riders.values()) {
      if (r.userId === sid || !fresh(r)) continue;
      const rs = this._rs(st, r.userId);
      if (!counted.has(r.userId)) {
        rs.behindSince = 0;
        if (st.open.has(`BEHIND:${r.userId}`)) await this._close(gid, st, `BEHIND:${r.userId}`, t, { data: { result: 'PILLION' } });
        continue;
      }
      let behindM = null;
      if (route && sAlong !== null) {
        const on = alongRoute({ lat: r.lat, lng: r.lng }, route, { fromIndex: rs.segIndex });
        if (on) { rs.segIndex = on.segIndex; behindM = sAlong - on.alongM; }
      } else if (!route && dest) {
        behindM = haversine(r.lat, r.lng, dest.lat, dest.lng) - haversine(sweeper.lat, sweeper.lng, dest.lat, dest.lng);
      }
      if (behindM === null) continue;
      const slot = `BEHIND:${r.userId}`;
      const open = st.open.get(slot);
      if (st.gate && st.gate.quietAbout(r.userId, t)) { rs.behindSince = 0; continue; } // v3.64
      if (behindM > config.sweeperBehindM) {
        if (!rs.behindSince) rs.behindSince = t;
        if (open) {
          if (Math.round(behindM) > (open.data.maxDistanceM || 0)) open.data.maxDistanceM = Math.round(behindM);
          continue;
        }
        if (t - rs.behindSince >= HOLD_MS) {
          await this._open(gid, st, slot, {
            userId: r.userId, userName: r.name, type: 'BEHIND_SWEEPER', startedAt: rs.behindSince, lat: r.lat, lng: r.lng,
            data: { distanceM: Math.round(behindM), maxDistanceM: Math.round(behindM), sweeperId: sid, sweeperName: sweeper.name || '', notify: [sid, ...this._leadsAndSweeper(room, r.userId).filter((x) => x !== sid)] },
          });
        }
      } else if (behindM < 100) {
        rs.behindSince = 0;
        if (open) await this._close(gid, st, slot, t);
      }
    }
  }

  /**
   * 3.55 automatic riding roles: when the lead turned them on, the rider at the front leads and the
   * last one sweeps. Order is along the route (or the distance left to the destination without a
   * route). A new front / back rider must hold for AUTO_ROLE_HOLD_MS and be AUTO_ROLE_GAP_M past the
   * current lead / sweeper, and roles change at most once per AUTO_ROLE_EVERY_MS, so a tight pack
   * never flickers. A lead or sweeper who went offline is replaced by the riders who are online.
   */
  async _checkAutoRoles(gid, st, room, t) {
    if (!room.meta.autoRoles || typeof this.convoys.applyAutoRoles !== 'function') { st.autoKey = null; return; }
    // 3.55 admin feature switches: automatic roles (or riding roles as a whole) turned off for everyone.
    const ff = this.convoys.featureFlags;
    if (ff && (!ff.isOn('autoRoles') || !ff.isOn('rideRoles'))) { st.autoKey = null; return; }
    // Single writer (two nodes): only the node that owns the room computes automatic roles. The
    // other forgets its candidate, so after a takeover the new owner waits the full AUTO_ROLE_HOLD_MS
    // before it changes anything (and then recomputes once).
    if (this.convoys.passive && this.convoys.passive(gid)) { st.autoKey = null; return; }
    // The last automatic change on either node (replicated meta) keeps the spacing across a takeover.
    if (st.autoLastAt && t - st.autoLastAt < AUTO_ROLE_EVERY_MS) return;
    const metaAuto = Number(room.meta.autoRolesAt) || 0;
    if (!st.autoLastAt && metaAuto && t >= metaAuto && t - metaAuto < AUTO_ROLE_EVERY_MS) return;
    const m = room.meta;
    // 3.55 pillion seat: a seated pillion is never picked as the automatic lead or sweeper (one who
    // already holds a role keeps being compared, so nothing flips).
    const fresh = oncePerBike([...room.riders.values()].filter((r) => t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng)),
      (r) => r.role === 'LEAD' || r.role === 'SWEEPER' || m.createdByUserId === r.userId);
    if (fresh.length < 2) { st.autoKey = null; return; }
    const route = this._route(st, m);
    const dest = (m.destinationLat || m.destinationLng) ? { lat: m.destinationLat, lng: m.destinationLng } : null;
    if (!route && !dest) return;
    const roleOf = (r) => r.role || (m.createdByUserId === r.userId ? 'LEAD' : 'PACK');
    const pos = [];
    for (const r of fresh) {
      let a = null;
      if (route) {
        const rs = this._rs(st, r.userId);
        const on = alongRoute({ lat: r.lat, lng: r.lng }, route, { fromIndex: rs.segIndex });
        if (on) { rs.segIndex = on.segIndex; a = on.alongM; }
      } else {
        a = -haversine(r.lat, r.lng, dest.lat, dest.lng);
      }
      if (a !== null) pos.push({ id: r.userId, a, role: roleOf(r) });
    }
    if (pos.length < 2) { st.autoKey = null; return; }
    pos.sort((x, y) => y.a - x.a);
    const front = pos[0];
    const back = pos[pos.length - 1];
    const curLead = pos.find((p) => p.role === 'LEAD');
    const curSweep = pos.find((p) => p.role === 'SWEEPER');
    const leadId = !curLead || (curLead.id !== front.id && front.a - curLead.a >= AUTO_ROLE_GAP_M) ? front.id : curLead.id;
    let sweepId = !curSweep || (curSweep.id !== back.id && curSweep.a - back.a >= AUTO_ROLE_GAP_M) ? back.id : curSweep.id;
    // 3.55 safety review: the sweeper role must not "jump" onto a rider who is dropping behind the
    // sweeper. That rider is exactly who BEHIND_SWEEPER (300 m, 60 s) and SWEEPER_DISTRESS exist
    // for; moving the role would close those alerts as SWEEPER_CHANGED and tell the lagging (maybe
    // broken-down) rider "you are now the sweeper". So the current sweeper keeps the role while a
    // BEHIND / SWEEPER_DISTRESS alert is open, or when the new back rider is already further behind
    // them than the BEHIND distance (the alert is on its way). Also when the sweeper went silent with
    // a distress alert open: the role stays with them until the alert closes.
    const sweeperNow = [...room.riders.values()].find((r) => roleOf(r) === 'SWEEPER');
    let keepSweeper = false;
    if (sweeperNow) {
      const alarm = [...st.open.keys()].some((k) => k.startsWith('BEHIND:') || k === `SWEEPER_DISTRESS:${sweeperNow.userId}`);
      const dropping = curSweep && curSweep.id === sweeperNow.userId && sweepId !== curSweep.id && curSweep.a - back.a > config.sweeperBehindM;
      if (alarm || dropping) { sweepId = sweeperNow.userId; keepSweeper = true; }
    }
    if (sweepId === leadId && !keepSweeper) sweepId = (leadId === front.id ? back : front).id;
    if (sweepId === leadId) return;
    if (curLead && sweeperNow && curLead.id === leadId && sweeperNow.userId === sweepId) { st.autoKey = null; return; }
    const key = `${leadId}|${sweepId}`;
    if (st.autoKey !== key) { st.autoKey = key; st.autoSince = t; return; }
    if (t - st.autoSince < AUTO_ROLE_HOLD_MS) return;
    const middle = pos.map((p) => p.id).filter((id) => id !== leadId && id !== sweepId);
    st.autoKey = null;
    st.autoLastAt = t;
    await this.convoys.applyAutoRoles(gid, [leadId, ...middle, sweepId]);
  }

  /**
   * REQ-11: Sub-cluster split detection.
   * Along-route 1D clustering detects splits (e.g. Lead Pack and Trail Pack split by toll plazas or signals)
   * when gap exceeds convoySplitThresholdM for convoySplitHoldS. Suppresses individual SEPARATED alarms.
   */
  async _checkSubClusters(gid, st, room, t) {
    // 3.55 pillion seat: a pack is counted in bikes, so one bike two-up is never a "pack of two".
    const fresh = oncePerBike([...room.riders.values()].filter((r) => t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng)));
    if (fresh.length < 2) {
      if (st.isSplit) {
        st.isSplit = false;
        st.splitSince = 0;
        st.splitPacks = null;
        if (st.open.has('CONVOY_SPLIT')) {
          await this._close(gid, st, 'CONVOY_SPLIT', t, { data: { result: 'INSUFFICIENT_RIDERS' } });
        }
        this.convoys._emit(gid, 'CONVOY_SPLIT_RESOLVED', { type: 'CONVOY_SPLIT_RESOLVED', groupId: gid, timestamp: t });
      }
      return;
    }

    const route = this._route(st, room.meta);
    let mapped = [];
    if (route && route.length >= 2) {
      for (const r of fresh) {
        const rs = this._rs(st, r.userId);
        const on = alongRoute({ lat: r.lat, lng: r.lng }, route, { fromIndex: rs.segIndex });
        if (on) {
          rs.segIndex = on.segIndex;
          mapped.push({ rider: r, alongM: on.alongM });
        }
      }
    }

    let maxGapM = 0;
    let splitIdx = -1;
    let leadPackRiders = [];
    let trailPackRiders = [];
    let leadAlongMin = 0, leadAlongMax = 0;
    let trailAlongMin = 0, trailAlongMax = 0;

    const threshold = room.meta.convoySplitThresholdM || config.convoySplitThresholdM || 1200;
    const holdMs = (room.meta.convoySplitHoldS || config.convoySplitHoldS || 45) * 1000;

    if (route && mapped.length >= 4) {
      mapped.sort((a, b) => b.alongM - a.alongM);
      for (let i = 0; i < mapped.length - 1; i++) {
        const gap = mapped[i].alongM - mapped[i + 1].alongM;
        if (gap > maxGapM) {
          maxGapM = gap;
          splitIdx = i;
        }
      }
      if (splitIdx >= 0) {
        const candLead = mapped.slice(0, splitIdx + 1).map((m) => m.rider);
        const candTrail = mapped.slice(splitIdx + 1).map((m) => m.rider);
        if (candLead.length >= 2 && candTrail.length >= 2) {
          leadPackRiders = candLead;
          trailPackRiders = candTrail;
          const leadAlongs = mapped.slice(0, splitIdx + 1).map((m) => m.alongM);
          const trailAlongs = mapped.slice(splitIdx + 1).map((m) => m.alongM);
          leadAlongMin = Math.round(Math.min(...leadAlongs));
          leadAlongMax = Math.round(Math.max(...leadAlongs));
          trailAlongMin = Math.round(Math.min(...trailAlongs));
          trailAlongMax = Math.round(Math.max(...trailAlongs));
        } else {
          maxGapM = 0;
        }
      }
    }

    if (maxGapM >= threshold && leadPackRiders.length > 0 && trailPackRiders.length > 0) {
      if (!st.splitSince) st.splitSince = t;
      if (t - st.splitSince >= holdMs) {
        const leadSpeeds = leadPackRiders.map((r) => Number(r.speedKmh) || 0);
        const trailSpeeds = trailPackRiders.map((r) => Number(r.speedKmh) || 0);
        const avgLeadSpeed = leadSpeeds.reduce((a, b) => a + b, 0) / leadPackRiders.length;
        const avgTrailSpeed = trailSpeeds.reduce((a, b) => a + b, 0) / trailPackRiders.length;

        const packs = [
          {
            packId: 'LEAD',
            name: 'Lead Pack',
            count: leadPackRiders.length,
            riderCount: leadPackRiders.length,
            leadUserId: leadPackRiders[0].userId,
            leadName: leadPackRiders[0].name,
            leadRider: leadPackRiders[0].name,
            avgSpeedKmh: +avgLeadSpeed.toFixed(1),
            speedKmh: Math.round(avgLeadSpeed),
            alongRouteMinM: leadAlongMin,
            alongRouteMaxM: leadAlongMax,
            riderIds: leadPackRiders.map((r) => r.userId),
          },
          {
            packId: 'TRAIL',
            name: 'Trail Pack',
            count: trailPackRiders.length,
            riderCount: trailPackRiders.length,
            leadUserId: trailPackRiders[0].userId,
            leadName: trailPackRiders[0].name,
            leadRider: trailPackRiders[0].name,
            avgSpeedKmh: +avgTrailSpeed.toFixed(1),
            speedKmh: Math.round(avgTrailSpeed),
            alongRouteMinM: trailAlongMin,
            alongRouteMaxM: trailAlongMax,
            gapMeters: Math.round(maxGapM),
            splitReason: 'TOLL_PLAZA_OR_SIGNAL',
            riderIds: trailPackRiders.map((r) => r.userId),
          },
        ];

        st.isSplit = true;
        st.splitPacks = packs;

        const open = st.open.get('CONVOY_SPLIT');
        if (!open) {
          await this._open(gid, st, 'CONVOY_SPLIT', {
            type: 'CONVOY_SPLIT',
            startedAt: st.splitSince,
            lat: leadPackRiders[0].lat,
            lng: leadPackRiders[0].lng,
            data: {
              gapMeters: Math.round(maxGapM),
              leadCount: leadPackRiders.length,
              trailCount: trailPackRiders.length,
              leadName: leadPackRiders[0].name,
              trailLeadName: trailPackRiders[0].name,
              reason: 'TOLL_PLAZA_OR_SIGNAL',
            },
          });
        } else {
          open.data = {
            ...open.data,
            gapMeters: Math.round(maxGapM),
            leadCount: leadPackRiders.length,
            trailCount: trailPackRiders.length,
          };
          open.updatedAt = this.now();
        }

        this.convoys._emit(gid, 'CONVOY_SPLIT', {
          type: 'CONVOY_SPLIT',
          groupId: gid,
          timestamp: t,
          packs,
        });
      }
    } else if (maxGapM < threshold * 0.7) {
      st.splitSince = 0;
      if (st.isSplit) {
        st.isSplit = false;
        st.splitPacks = null;
        if (st.open.has('CONVOY_SPLIT')) {
          await this._close(gid, st, 'CONVOY_SPLIT', t, { data: { result: 'REGROUPED' } });
        }
        this.convoys._emit(gid, 'CONVOY_SPLIT_RESOLVED', {
          type: 'CONVOY_SPLIT_RESOLVED',
          groupId: gid,
          timestamp: t,
        });
      }
    }
  }

  /**
   * REQ-13: Dedicated Sweeper Distress Monitor & Reverse-Escalation Safeguard.
   * If Sweeper halts (< 5 km/h) or drops offline (> 90 s) while Lead or main pack
   * is moving (> 35 km/h) for > 90 s, triggers SWEEPER_DISTRESS alert.
   */
  async _checkSweeperDistress(gid, st, room, t) {
    const sweeper = [...room.riders.values()].find((r) => r.role === 'SWEEPER');
    if (!sweeper) {
      for (const slot of [...st.open.keys()]) {
        if (slot.startsWith('SWEEPER_DISTRESS:')) await this._close(gid, st, slot, t, { data: { result: 'NO_SWEEPER' } });
      }
      return;
    }
    const lead = [...room.riders.values()].find((r) => r.role === 'LEAD' || r.userId === room.meta.createdByUserId);
    const leadSpeed = Number(lead?.speedKmh) || 0;
    const packMoving = [...room.riders.values()].some((r) => r.userId !== sweeper.userId && (Number(r.speedKmh) || 0) > config.sweeperPackMovingKmh);
    const mainPackMoving = leadSpeed > config.sweeperPackMovingKmh || packMoving;

    const sweeperSpeed = Number(sweeper.speedKmh) || 0;
    const lastSeen = sweeper.lastSeenEpochMs || 0;
    const holdMs = config.sweeperDistressHoldS * 1000;
    const sweeperOffline = !lastSeen || (t - lastSeen > holdMs);
    const sweeperHalted = !sweeperOffline && (sweeperSpeed < config.sweeperHaltKmh);

    const srs = this._rs(st, sweeper.userId);
    const slot = `SWEEPER_DISTRESS:${sweeper.userId}`;

    if (mainPackMoving && (sweeperHalted || sweeperOffline)) {
      if (!srs.distressSince) {
        srs.distressSince = sweeperOffline ? lastSeen : t;
      }
      const dur = t - srs.distressSince;
      if (dur >= holdMs) {
        if (!st.open.has(slot)) {
          const distBehindLead = (lead && Number.isFinite(lead.lat) && Number.isFinite(sweeper.lat))
            ? haversine(sweeper.lat, sweeper.lng, lead.lat, lead.lng) : 0;
          const status = sweeperHalted ? 'HALTED_UNEXPECTEDLY' : 'DROPPED_OFFLINE';
          const payload = {
            type: 'SWEEPER_DISTRESS',
            groupId: gid,
            timestamp: t,
            sweeperId: sweeper.userId,
            sweeperName: sweeper.name || 'Sweeper',
            lat: sweeper.lat,
            lng: sweeper.lng,
            status,
            distanceBehindLeadM: Math.round(distBehindLead),
            haltDurationSec: Math.round(dur / 1000),
            notify: this._leadsAndSweeper(room, sweeper.userId).filter((id) => id !== sweeper.userId),
          };
          await this._open(gid, st, slot, {
            userId: sweeper.userId,
            userName: sweeper.name,
            type: 'SWEEPER_DISTRESS',
            startedAt: srs.distressSince,
            lat: sweeper.lat,
            lng: sweeper.lng,
            data: payload,
          });
          this.convoys._emit(gid, 'SWEEPER_DISTRESS', payload);
        }
      }
    } else {
      if (sweeperSpeed >= 15 || (!mainPackMoving && sweeperSpeed >= 5)) {
        srs.distressSince = 0;
        if (st.open.has(slot)) {
          await this._close(gid, st, slot, t, { data: { result: 'RESOLVED' } });
          this.convoys._emit(gid, 'SWEEPER_DISTRESS_RESOLVED', {
            type: 'SWEEPER_DISTRESS_RESOLVED',
            groupId: gid,
            sweeperId: sweeper.userId,
            timestamp: t,
          });
        }
      }
    }
  }

  /**
   * REQ-12: Dynamic Rendezvous & Regroup Ahead convergence tracking.
   * Tracks convergence when activeRegroup is set; completes when all active riders are within 150m,
   * or expires after regroupTimeoutMin (25 min).
   */
  async _checkRegroupConvergence(gid, st, room, t) {
    const rg = room.regroup || room.meta?.activeRegroup;
    if (!rg || rg.resolved) return;
    if (t >= (rg.expiresAt || (rg.createdAt + config.regroupTimeoutMin * 60000))) {
      await this.convoys.clearRegroup(gid, { userId: 'SYSTEM', name: 'System' }, 'EXPIRED');
      return;
    }
    const fresh = [...room.riders.values()].filter((r) => t - (r.lastSeenEpochMs || 0) <= FRESH_MS && (r.lat || r.lng));
    if (fresh.length < 2) return;
    const R = config.regroupReachRadiusM || 150;
    const allWithin = fresh.every((r) => haversine(r.lat, r.lng, rg.lat, rg.lng) <= R);
    if (allWithin) {
      rg.resolved = true;
      await this.convoys.clearRegroup(gid, { userId: 'SYSTEM', name: 'System' }, 'COMPLETED');
    }
  }

  // ------------------------------------------------------------- report
  /**
   * Builds the trip report from the full tracks and replaces live stops with exact ones. Runs once
   * when the trip ends; after that only for late uploads, and then (`only`) just for the riders
   * whose track changed. Riders without a track on the server fall back to the numbers their
   * phone computed from its own track (sent with the trip), then to the live timeline.
   */
  async finishTrip(gid, { only = null } = {}) {
    const meta = await this.repo.getConvoyMeta(gid);
    if (!meta) return null;
    const incremental = !!(only && only.size && meta.report && Array.isArray(meta.report.members));
    const onlySet = incremental ? only : null;
    let tracksByUser = new Map();
    if (this.tracks) {
      if (onlySet) {
        for (const uid of onlySet) {
          const one = await this.tracks.load(gid, { userId: uid });
          if (one.has(uid)) tracksByUser.set(uid, one.get(uid));
        }
      } else tracksByUser = await this.tracks.load(gid);
    }
    // Only the points recorded while each rider was in the convoy count.
    for (const [uid, pts] of tracksByUser) {
      const m = meta.members?.[uid];
      if (!m) { tracksByUser.delete(uid); continue; }
      const from = (m.firstJoinedAt || m.joinedAt || 0) - 60000;
      const to = (m.leftAt && m.leftAt >= (m.joinedAt || 0) ? m.leftAt : (meta.endedAtEpochMs || this.now())) + 60000;
      tracksByUser.set(uid, pts.filter((p) => p.ts >= from && p.ts <= to));
    }
    const events = await this.repo.listEvents(gid, { limit: 20000 });
    // Riders with no track on the server: the trip their phone saved (numbers + trail) if any.
    const deviceTrips = new Map();
    for (const m of Object.values(meta.members || {})) {
      if (onlySet && !onlySet.has(m.userId)) continue;
      if ((tracksByUser.get(m.userId) || []).length >= 2) continue;
      const trip = await this.repo.getTrip(`TRIP-${String(gid).replace('GRP-', '')}-${m.userId}`).catch(() => null);
      if (trip && trip.source === 'device' && trip.userId === m.userId) deviceTrips.set(m.userId, trip);
    }
    const deviceStatsByUser = new Map([...deviceTrips].map(([uid, trip]) => [uid, trip.clientStats]));
    // v3.62 climb: the climb on the phone's own trip record, for riders whose track never reached the server.
    const deviceClimbByUser = new Map([...deviceTrips].map(([uid, trip]) => [uid, trip.climbM]));
    const { report, perMember } = buildTripReport({ meta, tracksByUser, events, deviceStatsByUser, deviceClimbByUser, only: onlySet, previous: onlySet ? meta.report : null });
    this.stats.reportBuilds++;
    for (const pm of perMember) {
      if (pm.reused) { this.stats.reportRidersReused++; continue; }
      this.stats.reportRidersAnalysed++;
      // The phone's own trail and numbers stay when the server never got the track.
      const dev = deviceTrips.get(pm.userId);
      if (pm.tripDoc && dev && deviceStats(dev.clientStats)) {
        pm.tripDoc.breadcrumbTrail = Array.isArray(dev.breadcrumbTrail) ? dev.breadcrumbTrail : [];
        pm.tripDoc.statsSource = 'device';
      }
    }

    for (const pm of perMember) {
      if (!pm.analysis || pm.analysis.points.length < 2) continue; // no uploaded track (older app): keep live entries
      const live = events.filter((e) => e.userId === pm.userId && (e.type === 'STOPPED' || e.type === 'MOVING'));
      for (const e of live) await this.repo.removeEvent(e.eventId).catch(() => {});
      const reasonAt = (s) => live.find((e) => e.type === 'STOPPED' && e.startedAt <= s.endTs && (e.endedAt || s.endTs) >= s.startTs)?.data?.reason || '';
      for (const s of pm.analysis.stops) {
        await this._write(gid, {
          userId: pm.userId, userName: pm.name, type: 'STOPPED', startedAt: s.startTs, endedAt: s.endTs, durationMs: s.durationMs,
          lat: s.lat, lng: s.lng, confidence: 'confirmed', data: { reason: reasonAt(s), open: !!s.open },
        }, 'TIMELINE_UPDATE');
      }
      for (const g of pm.analysis.segments) {
        await this._write(gid, {
          userId: pm.userId, userName: pm.name, type: 'MOVING', startedAt: g.startTs, endedAt: g.endTs, durationMs: g.durationMs,
          confidence: 'confirmed', data: { distanceM: Math.round(g.distanceM), avgKmh: +g.avgKmh.toFixed(1), maxKmh: g.maxKmh },
        }, 'TIMELINE_UPDATE');
      }
    }

    // Where each rider actually started and finished (names only, kept with the report).
    if (this.geo) {
      for (const pm of perMember) {
        const pts = pm.analysis?.points || [];
        if (pts.length < 2) continue;
        const first = pts[0], last = pts[pts.length - 1];
        const [startPlace, endPlace] = await Promise.all([this._placeName(first.lat, first.lng), this._placeName(last.lat, last.lng)]);
        const row = report.members.find((x) => x.userId === pm.userId);
        if (row) { row.startPlace = startPlace; row.endPlace = endPlace; }
      }
    }

    const fresh = await this.repo.getConvoyMeta(gid);
    const rebuilt = !!fresh?.report; // a later rebuild after late uploads
    await this.repo.saveConvoyMeta({ ...fresh, report });
    for (const pm of perMember) {
      if (!pm.tripDoc) continue; // kept from the previous report (incremental rebuild)
      if (!(await this.repo.findUserById(pm.userId))) continue; // never resurrect a deleted account
      if (rebuilt && !(await this.repo.getTrip(pm.tripDoc.tripId).catch(() => null))) continue; // the rider deleted this trip
      await this.repo.saveTrip(pm.tripDoc);
    }
    // 3.55 rider score: one ride per analysed member (numbers only; never blocks the report).
    if (this.convoys.riderScore) await this.convoys.riderScore.onTripFinished({ meta: fresh || meta, perMember, events }).catch(() => {});
    // v3.62 road cred counters and ride points (src/road_cred.js): numbers only, never throws into the report.
    if (this.convoys.roadCred) {
      try { await this.convoys.roadCred.onTripFinished({ meta: fresh || meta, perMember, events }); } catch (e) { this.log?.warn?.(`[road-cred] ${e.message}`); }
    }
    // 3.57 ride summary e-mail (lifecycle_emails.js): queued once per rider, sent after a delay; never awaited.
    if (this.convoys.tripMemory) { try { this.convoys.tripMemory.onTripFinished({ meta: fresh || meta, perMember }); } catch { /* never blocks the report */ } }
    this.convoys._emit(gid, 'REPORT_READY', { groupId: gid });
    return report;
  }
}

function publicEvent(ev) {
  const { slot, key, ...rest } = ev;
  return rest;
}

function median(list) {
  const s = [...list].sort((a, b) => a - b);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

module.exports = { TimelineEngine, visibleWindow, eventVisible, publicEvent, oncePerBike, bikePartnerOf };
