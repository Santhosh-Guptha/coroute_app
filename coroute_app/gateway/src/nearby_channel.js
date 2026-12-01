'use strict';
/**
 * Phase 1 Talk, build 3: Friends Channel + Opt-in Nearby Riders Channel.
 * (`docs/NEXT_AGENT_PROMPT_channels.md`).
 *
 * Privacy & Safety invariants:
 * - Both channels are gated on admin switches (`friendsChannel`, `nearbyChannel`, default OFF).
 * - Friends channel: ACCEPTED, non-blocked friends who are online, riding (in a ride or moved in
 *   the last 10 min) and opted in; never sends location; never allows shadow/pending edges.
 * - Nearby channel: OFF by default, opt-in per ride (clears on ride end / SOS / CHECKING / close),
 *   requires persisted 18+ confirmation (`adultConfirmed === true`), account age >= 7 days,
 *   not moderation-disabled (`nearbyDisabled`). Server matches coarse ~2 km grid + 3x3 neighbours
 *   and ONLY reveals `{ from, firstName, bikeType?, distanceLabel }` ("under 1 km", "about 2 km").
 *   Exact coordinates, route, ride name, group or phone NEVER leave the server or appear in logs.
 * - Nearby reports go into existing `user_reports` (with 20 s audio never stored). 3 distinct
 *   reporters in 24 h auto-disables Nearby for that account until admin review.
 */
const { haversine } = require('./geo_math');
const F = require('./friends');

const SEVEN_DAYS_MS = 7 * 24 * 3600 * 1000;
const DAY_MS = 24 * 3600 * 1000;
const RIDING_WINDOW_MS = 10 * 60 * 1000;
const NEARBY_STALE_MS = 10 * 60 * 1000;
const NEARBY_CELL_DEG = 0.018; // ~2.0 km latitude step
const NEARBY_MAX_RADIUS_M = 2500;
const NEARBY_RATE_MIN_MS = 30 * 1000; // 1 talk per 30 s
const NEARBY_RATE_HOUR_MAX = 20; // 20 per hour
const FRIENDS_MAX_STREAM_MS = 30 * 1000;
const NEARBY_MAX_STREAM_MS = 20 * 1000;
const AUTO_DISABLE_THRESHOLD = 3;

const NEARBY_QUICK_CARDS = Object.freeze({
  need_help: 'Need help?',
  fuel_nearby: 'Fuel nearby?',
  road_ahead_ok: 'Road ahead OK?',
  thanks: 'Thanks',
});

// Fixed allowlist for public Nearby/Friends bike labels shown on receiver lines (never free text).
const PUBLIC_BIKE_TYPES = Object.freeze({
  scooter: 'scooter',
  commuter: 'commuter',
  sport: 'sport',
  cruiser: 'cruiser',
  adventure: 'adventure',
  tourer: 'tourer',
  ev: 'EV',
});

function normalizePublicBikeType(raw) {
  if (typeof raw !== 'string') return '';
  const key = raw.trim().toLowerCase();
  return PUBLIC_BIKE_TYPES[key] || '';
}

function roundedDistanceLabel(meters) {
  if (!Number.isFinite(meters) || meters < 1000) return 'under 1 km';
  const km = Math.max(1, Math.round(meters / 1000));
  return `about ${km} km`;
}

function firstNameOf(name) {
  const s = String(name || '').trim().split(/\s+/)[0] || '';
  return s.slice(0, 32) || 'Rider';
}

function cellOf(lat, lng) {
  return {
    cx: Math.floor(lat / NEARBY_CELL_DEG),
    cy: Math.floor(lng / NEARBY_CELL_DEG),
  };
}

class ChannelsManager {
  /**
   * @param {{hub: any, repo: any, soda: any, featureFlags?: any, logger?: any, clock?: () => number}} deps
   */
  constructor({ hub, repo, soda, featureFlags = null, logger = console, clock = Date.now }) {
    this.hub = hub;
    this.repo = repo;
    this.soda = soda || repo?.soda || null;
    this.featureFlags = featureFlags;
    this.log = logger;
    this.clock = clock;

    // Friends opt-in map: userId -> boolean (hydrated from user record & toggled by prefs)
    this.friendsOptIn = new Map();
    // Ephemeral per-ride Nearby state: userId -> { optInAt, lat, lng, updatedAt, bikeType, firstName }
    this.nearby = new Map();
    // Grid index: `${cx}|${cy}` -> Set<userId>
    this.cells = new Map();
    // Last known riding/moving timestamp: userId -> ms
    this.lastRidingAt = new Map();
    // Nearby rate limits: userId -> { lastAt, hourStamps: number[] }
    this.nearbyRates = new Map();
  }

  _syncUserCache(userId, patch) {
    const socks = this.hub?.byUser?.get(userId);
    if (!socks) return;
    for (const ws of socks) {
      if (ws.user) Object.assign(ws.user, patch);
    }
  }

  _flagOn(id) {
    return !this.featureFlags || typeof this.featureFlags.isOn !== 'function' || this.featureFlags.isOn(id);
  }

  async resolveUser(userOrId) {
    const uid = typeof userOrId === 'string' ? userOrId : userOrId?.userId;
    if (!uid) return null;
    if (this.repo && typeof this.repo.findUserById === 'function') {
      const full = await this.repo.findUserById(uid).catch(() => null);
      if (full) {
        if (typeof full.friendsChannelOn === 'boolean' && !this.friendsOptIn.has(uid)) {
          this.friendsOptIn.set(uid, full.friendsChannelOn);
        }
        return full;
      }
    }
    return typeof userOrId === 'object' ? userOrId : null;
  }

  hasFriendsOn(user) {
    if (!user) return false;
    if (this.friendsOptIn.has(user.userId)) return this.friendsOptIn.get(user.userId) === true;
    return user.friendsChannelOn === true;
  }

  async setFriendsOptIn(userOrId, enabled) {
    const user = (await this.resolveUser(userOrId)) || userOrId;
    if (!user?.userId) return { ok: false, status: 401, code: 'UNAUTHORIZED', enabled: false };
    const on = !!enabled;
    this.friendsOptIn.set(user.userId, on);
    user.friendsChannelOn = on;
    this._syncUserCache(user.userId, { friendsChannelOn: on });
    if (this.repo && user.key && typeof this.repo.updateUser === 'function') {
      await this.repo.updateUser(user.key, { friendsChannelOn: on }).catch(() => null);
    }
    this.log.info?.(`[channels] channel=FRIENDS action=${on ? 'opt_in' : 'opt_out'}`);
    return { ok: true, enabled: on };
  }

  noteActivity(userId, { lat = null, lng = null, speedKmh = 0, bikeType = null, name = null } = {}) {
    if (!userId) return;
    const t = this.clock();
    if (speedKmh > 2 || (Number.isFinite(lat) && Number.isFinite(lng) && (lat !== 0 || lng !== 0))) {
      this.lastRidingAt.set(userId, t);
    }
    const entry = this.nearby.get(userId);
    if (entry && Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && (lat !== 0 || lng !== 0)) {
      this._placeInCell(entry, lat, lng, t, bikeType, name);
    }
  }

  isRidingNow(userId, now = this.clock()) {
    // Either attached to any live convoy room with open socket OR moved/active in last 10 min
    if (this.hub && this.hub.convoys && this.hub.convoys.rooms) {
      for (const room of this.hub.convoys.rooms.values()) {
        if (room.meta?.tripStatus !== 'ENDED' && room.riders?.has(userId)) {
          const r = room.riders.get(userId);
          if (r && r.presence !== 'APP_CLOSED' && now - (r.lastSeenEpochMs || now) <= RIDING_WINDOW_MS) {
            return true;
          }
        }
      }
    }
    const last = this.lastRidingAt.get(userId) || 0;
    return now - last <= RIDING_WINDOW_MS;
  }

  /** True if rider currently has an open SOS or CHECKING alert in any active convoy. */
  hasOpenEmergency(userId) {
    if (!this.hub?.convoys?.rooms) return false;
    for (const room of this.hub.convoys.rooms.values()) {
      if (!room.alerts) continue;
      for (const a of room.alerts.values()) {
        if (a.userId === userId && !a.resolved) return true;
      }
    }
    return false;
  }

  checkNearbyEligibility(user, now = this.clock()) {
    if (!this._flagOn('nearbyChannel')) {
      return { ok: false, code: 'FEATURE_OFF', status: 403, message: 'Nearby channel is turned off.' };
    }
    if (!user) return { ok: false, code: 'UNAUTHORIZED', status: 401, message: 'Sign in first.' };
    if (user.nearbyDisabled) {
      return { ok: false, code: 'NEARBY_DISABLED', status: 403, message: 'Nearby channel is off for this account pending admin review.' };
    }
    if (user.adultConfirmed !== true) {
      return { ok: false, code: 'ADULT_CONFIRM_REQUIRED', status: 403, message: 'Confirm that you are 18 or older to join Nearby.' };
    }
    const createdAt = Number(user.createdAt) || 0;
    if (createdAt <= 0 || now - createdAt < SEVEN_DAYS_MS) {
      return { ok: false, code: 'ACCOUNT_TOO_NEW', status: 403, message: 'Nearby is available once your account is 7 days old.' };
    }
    if (this.hasOpenEmergency(user.userId)) {
      this.disableNearbyForUser(user.userId, 'emergency');
      return { ok: false, code: 'EMERGENCY_ACTIVE', status: 409, message: 'Nearby is unavailable during SOS or a safety check.' };
    }
    return { ok: true };
  }

  async confirmAdult(userOrId, confirmed) {
    if (confirmed !== true) {
      return { ok: false, status: 400, code: 'BAD_CONFIRMATION', message: 'Adult confirmation (18+) is required.' };
    }
    const user = await this.resolveUser(userOrId);
    if (!user?.userId) return { ok: false, status: 401, code: 'UNAUTHORIZED', message: 'Sign in first.' };
    const now = this.clock();
    user.adultConfirmed = true;
    user.adultConfirmedAt = now;
    this._syncUserCache(user.userId, { adultConfirmed: true, adultConfirmedAt: now });
    if (this.repo && user.key && typeof this.repo.updateUser === 'function') {
      await this.repo.updateUser(user.key, { adultConfirmed: true, adultConfirmedAt: now });
    }
    this.log.info?.('[channels] channel=NEARBY action=adult_confirmed');
    return { ok: true, adultConfirmed: true };
  }

  async setNearbyOptIn(userOrId, { enabled, lat = null, lng = null, bikeType = null } = {}) {
    const uid = typeof userOrId === 'string' ? userOrId : userOrId?.userId;
    if (!uid) return { ok: false, status: 401, code: 'UNAUTHORIZED', message: 'Sign in first.' };
    if (!enabled) {
      this.disableNearbyForUser(uid, 'opt_out');
      return { ok: true, enabled: false };
    }
    const user = (await this.resolveUser(userOrId)) || userOrId;
    const elig = this.checkNearbyEligibility(user);
    if (!elig.ok) return elig;

    const now = this.clock();
    // Use passed position OR rider's current convoy position if available on server.
    let useLat = Number.isFinite(lat) ? lat : null;
    let useLng = Number.isFinite(lng) ? lng : null;
    if ((useLat == null || useLng == null || (useLat === 0 && useLng === 0)) && this.hub?.convoys?.rooms) {
      for (const room of this.hub.convoys.rooms.values()) {
        const r = room.riders?.get(uid);
        if (r && Number.isFinite(r.lat) && Number.isFinite(r.lng) && (r.lat !== 0 || r.lng !== 0)) {
          useLat = r.lat;
          useLng = r.lng;
          break;
        }
      }
    }

    const prev = this.nearby.get(uid);
    if (prev) this._removeFromCell(prev);

    const publicBike = bikeType !== undefined && bikeType !== null
      ? normalizePublicBikeType(bikeType)
      : normalizePublicBikeType(user.publicBikeType);
    const entry = {
      userId: uid,
      firstName: firstNameOf(user.name),
      bikeType: publicBike,
      lat: Number.isFinite(useLat) ? useLat : 0,
      lng: Number.isFinite(useLng) ? useLng : 0,
      cellKey: null,
      optInAt: now,
      updatedAt: now,
    };
    this.nearby.set(uid, entry);
    if (entry.lat !== 0 || entry.lng !== 0) {
      this._placeInCell(entry, entry.lat, entry.lng, now, entry.bikeType, user.name);
    }
    this.log.info?.(`[channels] channel=NEARBY action=opt_in activeCount=${this.nearby.size}`);
    return { ok: true, enabled: true };
  }

  disableNearbyForUser(userId, reason = 'ended') {
    const prev = this.nearby.get(userId);
    if (!prev) return false;
    this._removeFromCell(prev);
    this.nearby.delete(userId);
    this.log.info?.(`[channels] channel=NEARBY action=opt_out reason=${reason} activeCount=${this.nearby.size}`);
    return true;
  }

  _placeInCell(entry, lat, lng, t, bikeType, name) {
    this._removeFromCell(entry);
    entry.lat = lat;
    entry.lng = lng;
    entry.updatedAt = t;
    if (bikeType !== undefined && bikeType !== null) entry.bikeType = normalizePublicBikeType(bikeType);
    if (name) entry.firstName = firstNameOf(name);
    const { cx, cy } = cellOf(lat, lng);
    const key = `${cx}|${cy}`;
    entry.cellKey = key;
    let set = this.cells.get(key);
    if (!set) { set = new Set(); this.cells.set(key, set); }
    set.add(entry.userId);
  }

  _removeFromCell(entry) {
    if (!entry.cellKey) return;
    const set = this.cells.get(entry.cellKey);
    if (set) {
      set.delete(entry.userId);
      if (!set.size) this.cells.delete(entry.cellKey);
    }
    entry.cellKey = null;
  }

  checkAndConsumeNearbyRate(userId, now = this.clock()) {
    let r = this.nearbyRates.get(userId);
    if (!r) { r = { lastAt: 0, hourStamps: [] }; this.nearbyRates.set(userId, r); }
    r.hourStamps = r.hourStamps.filter((ts) => now - ts < 3600 * 1000);
    if (r.lastAt && now - r.lastAt < NEARBY_RATE_MIN_MS) {
      const waitSec = Math.ceil((NEARBY_RATE_MIN_MS - (now - r.lastAt)) / 1000);
      return { ok: false, code: 'RATE_LIMIT', message: `Wait ${waitSec} s before talking in Nearby again.` };
    }
    if (r.hourStamps.length >= NEARBY_RATE_HOUR_MAX) {
      return { ok: false, code: 'RATE_LIMIT', message: 'Nearby hourly talk limit reached (20/hour).' };
    }
    r.lastAt = now;
    r.hourStamps.push(now);
    return { ok: true };
  }

  /**
   * Returns eligible Nearby listeners for [speakerId] using 3x3 ~2 km grid cells.
   * Only `{ userId, distanceLabel }` is returned to server routing — never coords.
   */
  async nearbyListenersFor(speakerId, now = this.clock()) {
    if (!this._flagOn('nearbyChannel')) return [];
    const me = this.nearby.get(speakerId);
    if (!me || (me.lat === 0 && me.lng === 0) || now - me.updatedAt > NEARBY_STALE_MS) return [];
    if (this.hasOpenEmergency(speakerId)) {
      this.disableNearbyForUser(speakerId, 'emergency');
      return [];
    }
    const { cx, cy } = cellOf(me.lat, me.lng);
    const out = [];
    for (let dx = -1; dx <= 1; dx++) {
      for (let dy = -1; dy <= 1; dy++) {
        const set = this.cells.get(`${cx + dx}|${cy + dy}`);
        if (!set) continue;
        for (const uid of [...set]) {
          if (uid === speakerId) continue;
          const peer = this.nearby.get(uid);
          if (!peer || now - peer.updatedAt > NEARBY_STALE_MS) continue;
          if (this.hasOpenEmergency(uid)) { this.disableNearbyForUser(uid, 'emergency'); continue; }
          if (!this._hasOpenUserSocket(uid)) continue;
          const d = haversine(me.lat, me.lng, peer.lat, peer.lng);
          if (!Number.isFinite(d) || d > NEARBY_MAX_RADIUS_M) continue;
          if (this.soda && await F.blockedEither(this.soda, speakerId, uid)) continue;
          out.push({
            userId: uid,
            speakerFirstName: me.firstName,
            speakerBikeType: me.bikeType || undefined,
            distanceLabel: roundedDistanceLabel(d),
          });
        }
      }
    }
    return out;
  }

  _hasOpenUserSocket(uid) {
    const set = this.hub?.byUser?.get(uid);
    if (!set) return false;
    for (const ws of set) {
      if (ws.allowed && !ws.safetyOnly && ws.readyState === 1) return true;
    }
    return false;
  }

  /**
   * Server-managed Friends room for [speakerId] checked at talk START.
   * Listeners = ACCEPTED friends, NOT blocked either way, online, Friends ON, riding now.
   */
  async friendListenersFor(speakerId, now = this.clock()) {
    if (!this._flagOn('friendsChannel') || !this.soda) return [];
    const list = await F.listFor(this.soda, speakerId);
    const out = [];
    for (const e of list.friends) {
      if (e.status !== 'ACCEPTED' || e.shadow) continue;
      const fid = e.a === speakerId ? e.b : e.a;
      if (!fid || fid === speakerId) continue;
      if (await F.blockedEither(this.soda, speakerId, fid)) continue;
      const socks = this.hub?.byUser?.get(fid);
      if (!socks) continue;
      let hasActiveSocket = false;
      let onlineFriendsOn = false;
      for (const ws of socks) {
        if (ws.allowed && !ws.safetyOnly && ws.readyState === 1) {
          hasActiveSocket = true;
          if (this.hasFriendsOn(ws.user)) onlineFriendsOn = true;
        }
      }
      if (!hasActiveSocket) continue;
      if (!onlineFriendsOn) {
        const fullFriend = await this.resolveUser(fid);
        if (!fullFriend || fullFriend.friendsChannelOn !== true) continue;
      }
      if (!this.isRidingNow(fid, now)) continue;
      out.push(fid);
    }
    return out;
  }

  async sendNearbyQuickCard(ws, cardId) {
    const user = (await this.resolveUser(ws.user)) || ws.user;
    const elig = this.checkNearbyEligibility(user);
    if (!elig.ok) {
      this.hub.sendError(ws, elig.status, elig.message, elig.code);
      return false;
    }
    const entry = this.nearby.get(ws.user.userId);
    if (!entry) {
      this.hub.sendError(ws, 409, 'Turn Nearby on for this ride first.', 'NEARBY_NOT_JOINED');
      return false;
    }
    const text = NEARBY_QUICK_CARDS[cardId];
    if (!text) {
      this.hub.sendError(ws, 400, 'Unknown quick card.', 'BAD_CARD');
      return false;
    }
    const now = this.clock();
    const rate = this.checkAndConsumeNearbyRate(ws.user.userId, now);
    if (!rate.ok) {
      this.hub.sendError(ws, 429, rate.message, rate.code);
      return false;
    }
    const listeners = await this.nearbyListenersFor(ws.user.userId, now);
    for (const target of listeners) {
      this.hub.sendToUser(target.userId, {
        type: 'NEARBY_QUICK_CARD',
        cardId,
        text,
        from: ws.user.userId,
        firstName: target.speakerFirstName,
        ...(target.speakerBikeType ? { bikeType: target.speakerBikeType } : {}),
        distanceLabel: target.distanceLabel,
        ts: now,
      });
    }
    this.log.info?.(`[channels] channel=NEARBY action=quick_card card=${cardId} delivered=${listeners.length}`);
    return true;
  }

  /**
   * Records a Nearby report into `user_reports` (zero audio stored). Optional 1-tap block.
   * 3 reports from distinct reporters in 24 h auto-disables Nearby on target until admin review.
   */
  async reportNearbyRider({ reporterId, targetUserId, reason = 'nearby_voice', note = '', blockAlso = true }) {
    if (!this._flagOn('nearbyChannel')) {
      return { ok: false, status: 403, code: 'FEATURE_OFF', message: 'Nearby channel is turned off.' };
    }
    if (!targetUserId || targetUserId === reporterId) {
      return { ok: false, status: 400, code: 'BAD_TARGET', message: 'Invalid rider.' };
    }
    const target = await this.repo.findUserById(targetUserId).catch(() => null);
    if (!target) {
      return { ok: false, status: 404, code: 'NOT_FOUND', message: 'Rider not found.' };
    }
    const now = this.clock();
    if (blockAlso && this.soda) {
      await F.block(this.soda, reporterId, targetUserId, { now }).catch(() => null);
    }
    if (this.soda) {
      await this.soda.ensureCollection('user_reports');
      const reportKey = `nearby|${reporterId}|${targetUserId}`;
      const prev = await this.soda.findOne('user_reports', { reportKey }).catch(() => null);
      const cleanNote = String(note || '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 200);
      const cleanReason = String(reason || 'nearby_voice').replace(/[^A-Za-z0-9_]/g, '').slice(0, 40) || 'nearby_voice';
      if (!prev || now - (Number(prev.value.createdAt) || 0) >= DAY_MS) {
        await this.soda.insert('user_reports', {
          reportKey,
          reporterId,
          targetId: targetUserId,
          reason: cleanReason,
          note: cleanNote,
          source: 'NEARBY',
          audioStored: false,
          status: 'OPEN',
          createdAt: now,
        });
      }
      // Count distinct reporters in last 24 h
      const rows = await this.soda.query('user_reports', { targetId: targetUserId }, { limit: 200 }).catch(() => []);
      const distinct = new Set();
      for (const r of rows) {
        const v = r.value;
        if (v && v.source === 'NEARBY' && now - (Number(v.createdAt) || 0) <= DAY_MS && v.reporterId) {
          distinct.add(v.reporterId);
        }
      }
      if (distinct.size >= AUTO_DISABLE_THRESHOLD && !target.nearbyDisabled) {
        await this.repo.updateUser(target.key, {
          nearbyDisabled: true,
          nearbyDisabledAt: now,
          nearbyDisabledReason: '3_REPORTS_24H',
        });
        this._syncUserCache(targetUserId, { nearbyDisabled: true });
        this.disableNearbyForUser(targetUserId, 'auto_disabled_3_reports');
        this.hub?.sendToUser(targetUserId, {
          type: 'NEARBY_DISABLED',
          reason: 'REPORTS',
          ts: now,
        });
        this.log.info?.(`[channels] channel=NEARBY action=auto_disabled reports24h=${distinct.size}`);
        return { ok: true, blocked: !!blockAlso, autoDisabled: true, reports24h: distinct.size };
      }
      this.log.info?.(`[channels] channel=NEARBY action=report reports24h=${distinct.size}`);
      return { ok: true, blocked: !!blockAlso, autoDisabled: !!target.nearbyDisabled, reports24h: distinct.size };
    }
    return { ok: true, blocked: !!blockAlso, autoDisabled: false, reports24h: 1 };
  }

  async listDisabledNearby() {
    if (!this.soda) return [];
    const rows = await this.soda.query('users', { nearbyDisabled: true }, { limit: 200 }).catch(() => []);
    const out = [];
    for (const r of rows) {
      const u = r.value || {};
      if (!u.userId) continue;
      const repRows = await this.soda.query('user_reports', { targetId: u.userId }, { limit: 50 }).catch(() => []);
      const nearbyReps = repRows.filter((x) => x.value && x.value.source === 'NEARBY').length;
      out.push({
        userId: u.userId,
        username: u.username || null,
        name: firstNameOf(u.name),
        nearbyDisabledAt: u.nearbyDisabledAt || null,
        nearbyDisabledReason: u.nearbyDisabledReason || null,
        nearbyReportCount: nearbyReps,
      });
    }
    out.sort((a, b) => (b.nearbyDisabledAt || 0) - (a.nearbyDisabledAt || 0));
    return out;
  }

  async restoreNearbyAccount(userId, { by = 'admin', now = this.clock() } = {}) {
    if (!userId) return { ok: false, status: 400, code: 'BAD_TARGET', message: 'Missing rider id.' };
    const u = await this.repo?.findUserById?.(userId).catch(() => null);
    if (!u) return { ok: false, status: 404, code: 'NOT_FOUND', message: 'Rider not found.' };
    if (this.repo && u.key && typeof this.repo.updateUser === 'function') {
      await this.repo.updateUser(u.key, {
        nearbyDisabled: false,
        nearbyRestoredAt: now,
        nearbyRestoredBy: String(by || 'admin').slice(0, 80),
      });
    }
    this._syncUserCache(userId, { nearbyDisabled: false });
    // Reset current open NEARBY reports on this user so 3 fresh reports would be required again.
    if (this.soda) {
      const rows = await this.soda.query('user_reports', { targetId: userId }, { limit: 200 }).catch(() => []);
      for (const r of rows) {
        if (r.value && r.value.source === 'NEARBY' && r.value.status === 'OPEN') {
          await this.soda.replace('user_reports', r.key, { ...r.value, status: 'RESOLVED', resolvedAt: now, resolvedBy: by }).catch(() => null);
        }
      }
    }
    if (typeof this.repo?.addAuditEntry === 'function') {
      await this.repo.addAuditEntry({ at: now, by, action: 'nearby.restore', target: userId }).catch(() => null);
    }
    this.hub?.sendToUser(userId, { type: 'NEARBY_RESTORED', ts: now });
    return { ok: true, userId, nearbyDisabled: false };
  }
}

module.exports = {
  ChannelsManager,
  NEARBY_QUICK_CARDS,
  PUBLIC_BIKE_TYPES,
  normalizePublicBikeType,
  SEVEN_DAYS_MS,
  RIDING_WINDOW_MS,
  NEARBY_MAX_RADIUS_M,
  NEARBY_RATE_MIN_MS,
  NEARBY_RATE_HOUR_MAX,
  FRIENDS_MAX_STREAM_MS,
  NEARBY_MAX_STREAM_MS,
  AUTO_DISABLE_THRESHOLD,
  roundedDistanceLabel,
  firstNameOf,
};
