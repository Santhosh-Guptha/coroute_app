'use strict';
/**
 * v3.64 field fix (5-rider ride, 2026-11-21): "if everyone stopped at the same place, don't alert that a rider stopped",
 * "when the host paused / resumed, stop the alerts; after resume only riders still stopped or away get alerts".
 *
 * One pure rule, the same as the app's lib/domain/ride/group_stop_rule.dart:
 *  - GROUP STOPPED: at least SHARE (70 %) of the positioned riders (min 2) are slow (< SLOW_KMH) within RADIUS_M of the
 *    slow riders' median centre, for HOLD_MS (60 s). A rider who went quiet (no fix for up to PARKED_MAX_MS) but whose
 *    last fix was slow and inside the circle counts as parked with the group. It ends when fewer than KEEP_SHARE (50 %)
 *    stay slow in the circle for EXIT_HOLD_MS (20 s), so a couple of riders leaving first do not end it.
 *  - Riders in the circle ("members") get no STOPPED / SEPARATED / STALE / silent-rider alerts while it lasts.
 *  - farMoving: riders outside the circle riding at MOVING_KMH or faster, more than FAR_M away (they get one
 *    "Your group has stopped" notice instead of "you are separated").
 *  - Ride PAUSED: no stop / separated / stale alerts at all; after RESUME a RESUME_GRACE_MS (3 min) grace, then the
 *    normal rules apply again to whoever is still stopped or away while the rest ride.
 * Pure: no timers; fed every couple of seconds with the room's riders.
 */
const { haversine, medianCentre } = require('./geo_math');

const RADIUS_M = 300;
const SLOW_KMH = 8;
const MOVING_KMH = 15;
const FAR_M = 1000;
const HOLD_MS = 60000;
const EXIT_HOLD_MS = 20000;
const SHARE = 0.7;
const KEEP_SHARE = 0.5;
const FRESH_MS = 2 * 60000;
const PARKED_MAX_MS = 15 * 60000;
const RESUME_GRACE_MS = 3 * 60000;

const posOk = (r) => r && Number.isFinite(r.lat) && Number.isFinite(r.lng) && !(r.lat === 0 && r.lng === 0);
const kmhOf = (r) => { const v = Number(r.speedKmh); return Number.isFinite(v) && v >= 0 ? v : 0; };

class GroupStopRule {
  constructor() { this.reset(); }

  reset() {
    this.stopped = false;
    this.since = 0;
    this.centre = null;
    this.members = new Set();
    this.farMoving = [];
    this._candSince = 0;
    this._exitSince = 0;
    this.episode = 0;
  }

  /**
   * riders: [{ userId, lat, lng, speedKmh, lastSeenEpochMs }]. Returns this (stopped, since, centre, members, farMoving).
   */
  update(riders, t) {
    const known = (riders || []).filter((r) => r && r.userId && posOk(r) && (r.lastSeenEpochMs || 0) > 0 && t - r.lastSeenEpochMs <= PARKED_MAX_MS);
    const fresh = known.filter((r) => t - r.lastSeenEpochMs <= FRESH_MS);
    const slowFresh = fresh.filter((r) => kmhOf(r) < SLOW_KMH);
    // Parked quiet riders count only as members of an existing / forming cluster, never as the cluster's whole basis.
    const slowAll = known.filter((r) => kmhOf(r) < SLOW_KMH);
    const basis = slowFresh.length >= 2 ? slowFresh : [];
    const centre = basis.length ? medianCentre(basis) : null;
    const inCircle = centre ? slowAll.filter((r) => haversine(centre.lat, centre.lng, r.lat, r.lng) <= RADIUS_M) : [];
    const n = known.length;
    const need = Math.max(2, Math.ceil(n * SHARE));
    const keep = Math.max(2, Math.ceil(n * KEEP_SHARE));
    const candidate = n >= 2 && inCircle.length >= need;
    if (!this.stopped) {
      if (candidate) {
        if (!this._candSince) this._candSince = t;
        if (t - this._candSince >= HOLD_MS) {
          this.stopped = true;
          this.since = this._candSince;
          this.episode += 1;
          this._exitSince = 0;
        }
      } else {
        this._candSince = 0;
      }
    } else if (inCircle.length >= keep) {
      this._exitSince = 0;
    } else {
      if (!this._exitSince) this._exitSince = t;
      if (t - this._exitSince >= EXIT_HOLD_MS) {
        this.stopped = false;
        this.since = 0;
        this._candSince = 0;
        this._exitSince = 0;
      }
    }
    if (this.stopped && centre) this.centre = centre;
    if (!this.stopped) this.centre = null;
    this.members = this.stopped ? new Set(inCircle.map((r) => r.userId)) : new Set();
    this.farMoving = this.stopped && this.centre
      ? fresh.filter((r) => !this.members.has(r.userId) && kmhOf(r) >= MOVING_KMH && haversine(this.centre.lat, this.centre.lng, r.lat, r.lng) > FAR_M).map((r) => r.userId)
      : [];
    return this;
  }

  /** True when the stop-type alerts about [userId] are quiet (member of the group stop). */
  isMember(userId) { return this.stopped && this.members.has(userId); }
}

/**
 * The ride-level gate: paused, resume grace, group stop. One per room (server) or per ride (app).
 */
class RideAlertGate {
  constructor() { this.rule = new GroupStopRule(); this.status = ''; this.resumedAt = 0; this.pausedAt = 0; }

  reset() { this.rule.reset(); this.status = ''; this.resumedAt = 0; this.pausedAt = 0; }

  /** tripStatus: 'STARTED' | 'PAUSED' | ...; call on every status change and on every group check. */
  observe(tripStatus, riders, t) {
    const prev = this.status;
    if (tripStatus !== prev) {
      if (tripStatus === 'PAUSED') this.pausedAt = t;
      if (prev === 'PAUSED' && tripStatus === 'STARTED') this.resumedAt = t;
      this.status = tripStatus;
    }
    if (riders) this.rule.update(riders, t);
    return this;
  }

  get paused() { return this.status === 'PAUSED'; }

  inResumeGrace(t) { return this.resumedAt > 0 && t - this.resumedAt < RESUME_GRACE_MS; }

  /** No STOPPED / SEPARATED / STALE / silent alerts about [userId] right now. */
  quietAbout(userId, t) { return this.paused || this.inResumeGrace(t) || this.rule.isMember(userId); }

  /** No such alerts about anyone (paused or within the resume grace). */
  quietAll(t) { return this.paused || this.inResumeGrace(t); }
}

module.exports = {
  GroupStopRule, RideAlertGate,
  RADIUS_M, SLOW_KMH, MOVING_KMH, FAR_M, HOLD_MS, EXIT_HOLD_MS, SHARE, KEEP_SHARE, FRESH_MS, PARKED_MAX_MS, RESUME_GRACE_MS,
};
