'use strict';
/**
 * v3.64 "push notifications for everything" (docs/push_catalogue_v364.md): the pushes that come from events
 * other modules already raise. Kept in one place so the texts and rules live together.
 *
 *  - Ride room events (convoys 'event' / 'activity' / 'roomEnded'), to riders of that ride WITHOUT a live socket
 *    (a live app already shows them): join request (to the owner and the ride head), regroup, you lead / your role,
 *    pause / resume, route changed (digest), live weather change (material only), ride ended + summary.
 *    Never SOS: safety pushes stay in convoys._pushSos (urgent path).
 *  - Account and security (auth.onSecurityEvent, chained after the e-mail notice): new sign-in on another device,
 *    password / e-mail / 2-step changed, recovery code used, sign-in attempts blocked.
 *  - bus events from other modules (`bus.emit(...)`): review moderated, community ride answers (digest to the
 *    organiser), community ride cancelled, app update published.
 *  - Hourly job: e-mail confirmation reminders (5 days and 1 day before the 7-day grace ends).
 *
 * Texts: first names / usernames, ride and community names only; never phone, e-mail, medical data or positions.
 * Every push goes through PushService.notifyUsers, so categories, quiet hours, blocks and de-dup apply.
 */
const { EventEmitter } = require('events');

const bus = new EventEmitter();
bus.setMaxListeners(50);

const LEDGER = 'push_ledger';
const DAY = 24 * 3600 * 1000;
const HOUR = 3600 * 1000;

const first = (n) => String(n || '').trim().split(/\s+/)[0].slice(0, 30) || 'A rider';
const rideName = (room) => String((room && room.meta && room.meta.name) || 'your ride').slice(0, 60);
const ROLE_LABELS = { LEAD: 'ride lead', HEAD: 'ride lead', SWEEPER: 'sweeper', MARSHAL: 'marshal', NAVIGATOR: 'navigator', MEDIC: 'first aid', PARTICIPANT: 'rider', RIDER: 'rider' };
const roleLabel = (r) => ROLE_LABELS[String(r || '').toUpperCase()] || String(r || 'rider').toLowerCase().replace(/_/g, ' ');

/** Build number from a push token's appVersion ("3.57.0+10037" -> 10037; unknown -> 0). */
function buildOf(appVersion) {
  const m = /\+(\d{1,7})$/.exec(String(appVersion || ''));
  return m ? Number(m[1]) : 0;
}

class PushEvents {
  constructor({ convoys = null, auth = null, repo = null, pushOf = () => null, logger = console, clock = Date.now } = {}) {
    this.convoys = convoys; this.auth = auth; this.repo = repo; this.pushOf = pushOf; this.logger = logger; this.clock = clock;
    this.status = new Map(); // groupId -> last trip status (pause / resume)
    this.stats = { sent: 0 };
    this.ready = null;
  }

  get push() { const p = this.pushOf(); return p && typeof p.notifyUsers === 'function' ? p : null; }

  _send(ids, msg) {
    const p = this.push;
    if (!p || !ids.length) return;
    this.stats.sent++;
    Promise.resolve(p.notifyUsers(ids, msg)).catch(() => {});
  }

  _room(groupId) {
    const c = this.convoys;
    return c && c.rooms && typeof c.rooms.get === 'function' ? c.rooms.get(groupId) : null;
  }

  _riders(room, except = []) {
    if (!room || !room.riders) return [];
    const ex = new Set(except.filter(Boolean));
    return [...room.riders.keys()].filter((u) => !ex.has(u));
  }

  attach() {
    const c = this.convoys;
    if (c && typeof c.on === 'function') {
      c.on('event', (groupId, ev) => { try { this.onRoomEvent(groupId, ev); } catch (e) { this.logger.warn?.(`[push-events] ${e.message}`); } });
      c.on('activity', (groupId, ev) => { try { this.onActivity(groupId, ev); } catch (e) { this.logger.warn?.(`[push-events] ${e.message}`); } });
      c.on('roomEnded', (groupId, room) => { try { this.onRoomEnded(groupId, room); } catch (e) { this.logger.warn?.(`[push-events] ${e.message}`); } });
    }
    if (this.auth) {
      const prev = this.auth.onSecurityEvent;
      this.auth.onSecurityEvent = (type, user, data) => {
        try { if (prev) prev(type, user, data); } catch { /* the e-mail notice never blocks the push */ }
        try { this.onSecurity(type, user, data); } catch (e) { this.logger.warn?.(`[push-events] ${e.message}`); }
      };
    }
    this._bus = {
      reviewModerated: (a) => this.onReviewModerated(a),
      crewRideAnswer: (a) => this.onCrewRideAnswer(a),
      crewRideCancelled: (a) => this.onCrewRideCancelled(a),
      appUpdate: (a) => { this.onAppUpdate(a).catch(() => {}); },
    };
    for (const [k, fn] of Object.entries(this._bus)) bus.on(k, fn);
    return this;
  }

  detach() { if (this._bus) for (const [k, fn] of Object.entries(this._bus)) bus.off(k, fn); this._bus = null; }

  // ------------------------------------------------------------------ ride room
  onRoomEvent(groupId, ev) {
    if (!ev || !ev.type) return;
    const room = this._room(groupId);
    if (!room) return;
    const name = rideName(room);
    const data = { groupId };
    switch (ev.type) {
      case 'JOIN_REQUEST': {
        const m = room.meta || {};
        const to = [m.tripOwnerUserId || m.createdByUserId, m.tripHeadUserId].filter((u) => u && u !== ev.userId);
        this._send([...new Set(to)], { type: 'RIDE_JOIN_REQUEST', title: name, body: `${first(ev.name)} asked to join the ride`, data: { ...data, eventId: `JR:${groupId}:${ev.userId}` }, collapseKey: `joinreq_${groupId}`, skipConnected: true, fromUserId: ev.userId });
        break;
      }
      case 'REGROUP_ACTIVE': {
        const rg = ev.regroup || {};
        const by = rg.byUserId || rg.createdBy || (rg.by && rg.by.userId) || null;
        const where = rg.name ? ` at ${String(rg.name).slice(0, 60)}` : '';
        this._send(this._riders(room, [by]), { type: 'RIDE_REGROUP', title: `Regroup${where}`, body: `${name}: the group is regrouping. Open CoRoute to see where.`, data: { ...data, eventId: `RG:${groupId}:${rg.regroupId || rg.at || ''}` }, collapseKey: `regroup_${groupId}`, skipConnected: true });
        break;
      }
      case 'TRIP_HEAD_CHANGED':
        if (ev.tripHeadUserId) this._send([ev.tripHeadUserId], { type: 'RIDE_LEAD_CHANGED', title: name, body: 'You are now leading this ride', data: { ...data, eventId: `HD:${groupId}:${ev.tripHeadUserId}:${ev.ts || ''}` }, collapseKey: `lead_${groupId}`, skipConnected: true });
        break;
      case 'ROLE_CHANGE':
        if (ev.auto) break;
        for (const ch of Array.isArray(ev.changes) ? ev.changes : []) {
          if (!ch || !ch.userId || ch.userId === ev.byUserId) continue;
          this._send([ch.userId], { type: 'RIDE_ROLE_CHANGED', title: name, body: `Your role is now ${roleLabel(ch.to)}`, data: { ...data, eventId: `RL:${groupId}:${ch.userId}:${ch.to}:${ev.ts || ''}` }, collapseKey: `role_${groupId}`, skipConnected: true });
        }
        break;
      case 'TRIP_STATUS': {
        const prev = this.status.get(groupId);
        this.status.set(groupId, ev.tripStatus);
        if (this.status.size > 5000) this.status.delete(this.status.keys().next().value);
        if (ev.tripStatus === 'PAUSED' && prev !== 'PAUSED') {
          this._send(this._riders(room), { type: 'RIDE_PAUSED', title: name, body: 'The ride is paused', data: { ...data, eventId: `PS:${groupId}:${ev.pausedAt || ev.ts || ''}` }, collapseKey: `status_${groupId}`, skipConnected: true });
        } else if (ev.tripStatus === 'STARTED' && prev === 'PAUSED') {
          this._send(this._riders(room), { type: 'RIDE_RESUMED', title: name, body: 'The ride is moving again', data: { ...data, eventId: `RS:${groupId}:${ev.ts || ''}` }, collapseKey: `status_${groupId}`, skipConnected: true });
        }
        break;
      }
      case 'WEATHER_UPDATE':
        if (ev.material && ev.banner) {
          const b = typeof ev.banner === 'string' ? ev.banner : (ev.banner.text || ev.banner.title || '');
          if (b) this._send(this._riders(room), { type: 'RIDE_WEATHER', title: `Weather ahead on ${name}`, body: String(b).slice(0, 200), data: { ...data, eventId: `WX:${groupId}:${(ev.reasons || []).join('-')}:${Math.floor((ev.ts || this.clock()) / (30 * 60000))}` }, collapseKey: `weather_${groupId}`, skipConnected: true });
        }
        break;
      default:
    }
  }

  onActivity(groupId, ev) {
    if (!ev || (ev.type !== 'ROUTE_CHANGED' && ev.type !== 'STOP_ADDED')) return;
    const room = this._room(groupId);
    const p = this.push;
    if (!room || !p) return;
    const by = ev.user && ev.user.userId;
    const name = rideName(room);
    const body = ev.type === 'STOP_ADDED' ? `New stop${ev.stop && ev.stop.name ? `: ${String(ev.stop.name).slice(0, 60)}` : ''}` : 'The route changed';
    for (const uid of this._riders(room, [by])) {
      const msg = { type: 'RIDE_ROUTE_CHANGED', title: name, body, data: { groupId }, collapseKey: `route_${groupId}`, skipConnected: true };
      if (typeof p.notifyDigest === 'function') p.notifyDigest(uid, msg, { key: groupId, summary: (n) => ({ title: name, body: `${n + 1} route changes. Open CoRoute for the latest route.` }) });
      else this._send([uid], msg);
    }
  }

  onRoomEnded(groupId, room) {
    this.status.delete(groupId);
    const r = room || this._room(groupId);
    if (!r) return;
    this._send(this._riders(r), { type: 'RIDE_ENDED', title: `${rideName(r)} ended`, body: 'Your ride summary is ready. How was the ride?', data: { groupId, eventId: `END:${groupId}` }, collapseKey: `ended_${groupId}`, skipConnected: true });
  }

  // ------------------------------------------------------------------ security
  onSecurity(type, user, data = {}) {
    const uid = user && user.userId;
    if (!uid) return;
    const at = data.at || this.clock();
    const map = {
      NEW_DEVICE: { type: 'SECURITY_NEW_DEVICE', title: 'New sign-in to your account', body: `Signed in on ${String(data.device || 'a new device').slice(0, 40)}. Not you? Open Security and sign out other devices.` },
      PASSWORD_CHANGED: { type: 'SECURITY_PASSWORD_CHANGED', title: 'Password changed', body: 'Your CoRoute password was changed. Not you? Reset it now.' },
      EMAIL_CHANGED: { type: 'SECURITY_EMAIL_CHANGED', title: 'E-mail address changed', body: 'The e-mail on your CoRoute account was changed. Not you? Open Security.' },
      MFA_ENABLED: { type: 'SECURITY_MFA_CHANGED', title: '2-step verification on', body: '2-step verification is now on for your account.' },
      MFA_DISABLED: { type: 'SECURITY_MFA_CHANGED', title: '2-step verification off', body: '2-step verification was turned off. Not you? Open Security.' },
      MFA_RECOVERY_USED: { type: 'SECURITY_RECOVERY_USED', title: 'Recovery code used', body: 'A recovery code was used to sign in. Not you? Open Security.' },
      ACCOUNT_LOCKED: { type: 'SECURITY_ACCOUNT_LOCKED', title: 'Sign-in attempts blocked', body: 'Too many wrong sign-in attempts. Sign-in is paused for a while to protect your account.' },
    };
    const m = map[type];
    if (!m) return;
    this._send([uid], { ...m, data: { target: 'security', eventId: `${m.type}:${uid}:${Math.floor(at / 60000)}` }, collapseKey: m.type });
  }

  // ------------------------------------------------------------------ bus events
  /** {userId, reviewId, placeName, action: 'hide'|'publish', pointsChanged} */
  onReviewModerated(a = {}) {
    if (!a.userId || !['hide', 'publish'].includes(a.action)) return;
    const place = String(a.placeName || 'a place').slice(0, 60);
    const body = a.action === 'hide'
      ? `Your review of ${place} is hidden after a check.${a.pointsChanged ? ' Its review points were taken back.' : ''}`
      : `Your review of ${place} is visible again.${a.pointsChanged ? ' Its review points are back.' : ''}`;
    this._send([a.userId], { type: 'REVIEW_MODERATED', title: 'Your place review', body, data: { reviewId: a.reviewId, eventId: `RM:${a.reviewId}:${a.action}` }, collapseKey: `review_${a.reviewId}` });
  }

  /** {hostId, crewId, rideId, title, fromUserId, fromName, answer} -> the organiser, as a digest per ride. */
  onCrewRideAnswer(a = {}) {
    const p = this.push;
    if (!p || !a.hostId || a.hostId === a.fromUserId || a.answer !== 'INTERESTED') return;
    const title = String(a.title || 'Community ride').slice(0, 60);
    const msg = { type: 'CREW_RIDE_ANSWER', title, body: `${first(a.fromName)} is interested`, data: { crewId: a.crewId, rideId: a.rideId }, collapseKey: `crewans_${a.rideId}`, fromUserId: a.fromUserId };
    if (typeof p.notifyDigest === 'function') p.notifyDigest(a.hostId, msg, { key: a.rideId, summary: (n) => ({ title, body: `${first(a.fromName)} and ${n} more are interested` }) });
    else this._send([a.hostId], msg);
  }

  /** {userIds, crewId, rideId, title, crewName, byUserId} -> riders who said they are interested. */
  onCrewRideCancelled(a = {}) {
    const ids = (Array.isArray(a.userIds) ? a.userIds : []).filter((u) => u && u !== a.byUserId);
    this._send(ids, { type: 'CREW_RIDE_CANCELLED', title: String(a.crewName || 'Community ride').slice(0, 60), body: `${String(a.title || 'A ride').slice(0, 60)} is cancelled`, data: { crewId: a.crewId, rideId: a.rideId, eventId: `CRC:${a.rideId}` }, collapseKey: `crewride_${a.rideId}` });
  }

  async _ledger(entryId) {
    const soda = this.repo && this.repo.soda;
    if (!soda) return false;
    if (!this.ready) this.ready = (async () => { await soda.ensureCollection(LEDGER); await soda.ensureIndex?.(LEDGER, { name: 'push_ledger_uq', unique: true, fields: [{ path: 'entryId' }] }); })().catch((e) => { this.ready = null; throw e; });
    await this.ready;
    if (await soda.findOne(LEDGER, { entryId })) return false;
    try { await soda.insert(LEDGER, { entryId, at: this.clock() }); return true; } catch { return false; }
  }

  /** {latestBuild}: once per build, riders whose phone runs an older known build. */
  async onAppUpdate(a = {}) {
    const latest = Number(a.latestBuild) || 0;
    const p = this.push;
    if (!latest || !p || !this.repo || !this.repo.soda) return 0;
    if (!(await this._ledger(`APP_UPDATE|${latest}`))) return 0;
    const rows = await this.repo.soda.query('push_tokens', {}, { limit: 20000 });
    const ids = [...new Set(rows.map((r) => r.value).filter((v) => { const b = buildOf(v.appVersion); return b > 0 && b < latest; }).map((v) => v.userId))];
    for (let i = 0; i < ids.length; i += 200) {
      await p.notifyUsers(ids.slice(i, i + 200), { type: 'APP_UPDATE', title: 'CoRoute update available', body: 'A new version with fixes and improvements is ready. Update from the Play Store.', data: { target: 'update', eventId: `UPD:${latest}` }, collapseKey: 'app_update' });
    }
    return ids.length;
  }

  // ------------------------------------------------------------------ hourly job
  /** E-mail confirmation reminders: 5 days and 1 day before the grace period ends (src/auth.js emailVerifyState). */
  async tick() {
    const soda = this.repo && this.repo.soda;
    if (!soda || !this.push) return { reminders: 0 };
    const now = this.clock();
    const rows = await soda.query('users', { emailVerifyDeadline: { $gt: now, $lte: now + 5 * DAY } }, { limit: 500 });
    let n = 0;
    for (const r of rows) {
      const u = r.value || {};
      if (!u.userId || u.emailVerified === true || u.emailVerified === false || u.provider === 'google') continue;
      const left = u.emailVerifyDeadline - now;
      const step = left <= DAY ? 1 : (left <= 5 * DAY && left > 4 * DAY - HOUR ? 5 : 0);
      if (!step) continue;
      if (!(await this._ledger(`EMAIL_CONFIRM|${u.userId}|${u.emailVerifyDeadline}|${step}`))) continue;
      this._send([u.userId], { type: 'EMAIL_CONFIRM_REMINDER', title: 'Confirm your e-mail', body: step === 1 ? 'Confirm your e-mail by tomorrow to keep starting new rides. SOS always works.' : 'Confirm your e-mail within 5 days to keep starting new rides.', data: { target: 'account', eventId: `EC:${u.userId}:${step}` }, collapseKey: 'email_confirm' });
      n++;
    }
    return { reminders: n };
  }
}

module.exports = { PushEvents, bus, buildOf, roleLabel, LEDGER };
