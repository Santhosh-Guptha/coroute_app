'use strict';
/**
 * v3.57.4 safety audit (S1): SOS delivery receipts, push fallback and the "nobody has seen it" re-alert.
 *
 * The gap it closes. A group SOS reaches the other riders by socket (ALERT) and, for riders WITHOUT a live
 * socket, by push (GROUP_SOS, skipConnected). "Live socket" only means the TCP connection still looks open on
 * the server: a phone that just lost signal, switched network, or whose app was frozen / killed by the phone
 * maker's battery manager keeps looking connected for up to a minute. Those riders got neither the ALERT nor
 * the push, and nobody knew.
 *
 * Now:
 *  1. A phone that actually received the ALERT and raised its alarm answers SOS_SEEN (apps with the 'seen1'
 *     capability). The room hears SOS_SEEN_BY {alertId, seen, total} (capability 'seen1' only), so the rider in
 *     trouble sees "Alarm reached 3 of 4 riders".
 *  2. FALLBACK_MS after the raise (8 s), every rider who has not confirmed and has not answered the SOS is
 *     pushed as well, even with a socket that looks open. Same eventId as the first push, so a rider who was
 *     already pushed is not pushed twice (push de-dup). An older app on an open socket (no 'seen1') is left
 *     alone, exactly as before: it got the ALERT and cannot confirm.
 *  3. UNSEEN_MS after the raise (45 s), when still nobody confirmed or answered and the alert is open, the
 *     riders are pushed once more (a new eventId, so it rings again). The rider's own phone shows "No rider has
 *     confirmed yet: call 112 or your contact" from the same facts (app side, works without the server).
 *
 * Memory only (an alert is minutes old when this matters); nothing here is stored, nothing is awaited by the
 * SOS path, and a failure here never touches the ALERT, the first push or the emergency texts.
 * The push cap of v3.62 still holds: an SOS that was not pushed because its rider hit the cap gets no fallback.
 */
const FALLBACK_MS = Math.max(2000, Number(process.env.SOS_SEEN_FALLBACK_MS) || 8000);
const UNSEEN_MS = Math.max(FALLBACK_MS + 5000, Number(process.env.SOS_UNSEEN_REALERT_MS) || 45000);
const CAP = 'seen1';
const MAX_TRACKED = 500;

class SosReceipts {
  constructor({ convoys, hub = null, pushOf = null, logger = console, clock = Date.now, fallbackMs = FALLBACK_MS, unseenMs = UNSEEN_MS, timers = true } = {}) {
    this.convoys = convoys; this.hub = hub; this.pushOf = pushOf || (() => convoys && convoys.push);
    this.log = logger; this.clock = clock; this.fallbackMs = fallbackMs; this.unseenMs = unseenMs; this.timers = timers;
    this.byAlert = new Map(); // alertId -> { gid, alertId, senderId, at, seen: Map(uid -> ts), t1, t2, fallbackDone, realerted }
    this._onEmergency = (gid, alert, kind) => { try { this._hook(gid, alert, kind); } catch (e) { this.log.warn('[sos-receipts] hook failed', e && e.message); } };
    this._onRoomEnded = (gid) => { for (const s of [...this.byAlert.values()]) if (s.gid === gid) this._drop(s.alertId); };
  }

  attach() {
    this.convoys.on('emergency', this._onEmergency);
    this.convoys.on('roomEnded', this._onRoomEnded);
    return this;
  }

  stop() {
    for (const id of [...this.byAlert.keys()]) this._drop(id);
    if (this.convoys && this.convoys.off) { this.convoys.off('emergency', this._onEmergency); this.convoys.off('roomEnded', this._onRoomEnded); }
  }

  _hook(gid, alert, kind) {
    if (!alert || !alert.alertId) return;
    if (kind === 'RAISED') return this._track(gid, alert);
    if (kind === 'RESOLVED' || alert.resolved) this._drop(alert.alertId);
  }

  _track(gid, alert) {
    if (this.byAlert.has(alert.alertId)) return;
    if (this.byAlert.size >= MAX_TRACKED) this._drop(this.byAlert.keys().next().value);
    const s = { gid, alertId: alert.alertId, senderId: alert.userId, at: this.clock(), seen: new Map(), t1: null, t2: null, fallbackDone: false, realerted: false };
    this.byAlert.set(alert.alertId, s);
    if (!this.timers) return;
    s.t1 = setTimeout(() => this.runFallback(alert.alertId), this.fallbackMs);
    s.t2 = setTimeout(() => this.runUnseen(alert.alertId), this.unseenMs);
    if (s.t1.unref) s.t1.unref();
    if (s.t2.unref) s.t2.unref();
  }

  _drop(alertId) {
    const s = this.byAlert.get(alertId);
    if (!s) return;
    clearTimeout(s.t1); clearTimeout(s.t2);
    this.byAlert.delete(alertId);
  }

  _room(s) { return this.convoys.rooms && this.convoys.rooms.get(s.gid); }
  _alert(s) { const room = this._room(s); return room ? room.alerts.get(s.alertId) : null; }

  /** The riders an SOS is for: everyone in the ride but its own rider. */
  _audience(s) {
    const room = this._room(s);
    return room ? [...room.riders.keys()].filter((id) => id && id !== s.senderId) : [];
  }

  /** Confirmed (SOS_SEEN) or answered (I'm going / with them): this rider knows. */
  _knows(s, uid) {
    if (s.seen.has(uid)) return true;
    const a = this._alert(s);
    return !!(a && a.responders && a.responders[uid]);
  }

  counts(alertId) {
    const s = this.byAlert.get(alertId);
    if (!s) return null;
    const audience = this._audience(s);
    return { alertId, seen: audience.filter((uid) => this._knows(s, uid)).length, total: audience.length };
  }

  /**
   * A rider's phone raised the alarm for this alert (socket message SOS_SEEN). Idempotent. Never for the
   * rider's own alert, a closed alert or a rider outside the ride. Tells the room (capability 'seen1').
   */
  seen(gid, user, alertId) {
    const s = typeof alertId === 'string' ? this.byAlert.get(alertId) : null;
    const uid = user && user.userId;
    if (!s || s.gid !== gid || !uid || uid === s.senderId) return { ok: false };
    const room = this._room(s);
    const a = this._alert(s);
    if (!room || !room.riders.has(uid) || !a || a.resolved) return { ok: false };
    if (!s.seen.has(uid)) {
      s.seen.set(uid, this.clock());
      const c = this.counts(alertId);
      this.convoys.emit('capEvent', gid, CAP, { type: 'SOS_SEEN_BY', alertId, seen: c.seen, total: c.total });
    }
    return { ok: true, ...this.counts(alertId) };
  }

  /** True when this rider has an open socket here that cannot confirm (an app without 'seen1'): it got the ALERT. */
  _oldAppOnline(uid) {
    const hub = this.hub;
    if (!hub || typeof hub.online !== 'function') return false;
    return hub.online(uid) && !hub.online(uid, CAP);
  }

  _capped(s) { const c = this.convoys._sosCapped; return !!(c && c.has(s.alertId)); }

  _push(s, ids, round) {
    const push = this.pushOf();
    const room = this._room(s);
    const a = this._alert(s);
    if (!push || typeof push.notifyUsers !== 'function' || !room || !a || !ids.length) return 0;
    const first = String(a.userName || 'A rider').trim().split(/\s+/)[0] || 'A rider';
    const ride = String((room.meta && room.meta.name) || 'your ride').slice(0, 60);
    const crash = a.alertType === 'CRASH' || a.auto === true;
    Promise.resolve(push.notifyUsers(ids, {
      type: 'GROUP_SOS',
      title: crash ? `Crash alert: ${first}` : `SOS: ${first} needs help`,
      body: round === 2 ? `${ride}. Nobody has answered yet. Open CoRoute to see where and help.` : `${ride}. Open CoRoute to see where and help.`,
      // Round 1 shares the first push's id (a rider already pushed is skipped by the push de-dup); round 2 rings again.
      data: { groupId: room.groupId, alertId: a.alertId, eventId: round === 2 ? `SOS:${a.alertId}:R2` : `SOS:${a.alertId}:R` },
      collapseKey: `sos_${a.alertId}`,
      skipConnected: false,
      urgent: true,
    })).catch(() => {});
    return ids.length;
  }

  /** 8 s after the raise: push every rider who has not confirmed or answered (see the header). Returns the ids pushed. */
  runFallback(alertId) {
    const s = this.byAlert.get(alertId);
    if (!s || s.fallbackDone) return [];
    s.fallbackDone = true;
    const a = this._alert(s);
    if (!a || a.resolved) { this._drop(alertId); return []; }
    if (this._capped(s)) return [];
    const ids = this._audience(s).filter((uid) => !this._knows(s, uid) && !this._oldAppOnline(uid));
    try { this._push(s, ids, 1); } catch (e) { this.log.warn('[sos-receipts] fallback push failed', e && e.message); }
    return ids;
  }

  /** 45 s after the raise: nobody confirmed or answered and the alert is still open -> one more push that rings again. */
  runUnseen(alertId) {
    const s = this.byAlert.get(alertId);
    if (!s || s.realerted) return [];
    const a = this._alert(s);
    if (!a || a.resolved) { this._drop(alertId); return []; }
    const audience = this._audience(s);
    if (!audience.length || audience.some((uid) => this._knows(s, uid))) return [];
    s.realerted = true;
    if (this._capped(s)) return [];
    const ids = audience.filter((uid) => !this._oldAppOnline(uid));
    try { this._push(s, ids, 2); } catch (e) { this.log.warn('[sos-receipts] re-alert push failed', e && e.message); }
    this.log.warn(`[sos-receipts] SOS in ${s.gid} not confirmed by any rider after ${Math.round((this.clock() - s.at) / 1000)} s: pushed again`);
    return ids;
  }
}

module.exports = { SosReceipts, SOS_SEEN_CAP: CAP, FALLBACK_MS, UNSEEN_MS };
