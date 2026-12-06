'use strict';
/**
 * ConvoyManager - the single authority for live convoy state.
 *
 *  - Holds each active convoy ("room") in memory for sub-millisecond reads.
 *  - Applies every mutation server-side (per-rider patches, never whole-document
 *    overwrites), so two riders can never clobber each other's position.
 *  - Persists to Oracle with write-behind throttling (telemetry) or immediately
 *    (messages, alerts, config, membership).
 *  - Emits domain events which the WebSocket hub fans out *only* to the room.
 */
const { EventEmitter } = require('events');
const crypto = require('crypto');
const config = require('./config');
const RK = require('./ride_kind'); // v3.57.7 ride kinds
const { featurePolicy, policyPatch, roomAnalytics } = require('./feature_policy');
const { resolvePlan, clampSeats } = require('./entitlements');
const { FeatureAnalytics } = require('./feature_analytics');
const { ACTIVE_STATUSES } = require('./oracle/repo');
const { haversine, encodePolyline, decodePolyline, pointToSegment, distanceToPolyline } = require('./geo_math');
const SAFE_MEET_CATEGORIES = new Set(['FUEL', 'FOOD', 'REST', 'PARKING', 'JUNCTION', 'LAYBY', 'LEAD_WAIT']);
const { scrub, scrubConvoyMeta, mentions } = require('./anonymise');
const { validPhone, roleOf } = require('./validate');
const { realContactNumber } = require('./auth');
const { applyPublicRidePatch, publicRideView } = require('./public_ride_settings');
const { rescueIdFor } = require('./rescue_beacon'); // Round 10 rescue beacon id

const STOP_CATEGORIES = new Set(['FUEL', 'FOOD', 'REST', 'MEETING', 'SCENIC', 'TOLL', 'OTHER', 'HOSPITAL', 'REPAIR', 'STAY', 'PHARMACY', 'TYRE', 'WASHROOM', 'ATM', 'POLICE', 'PARKING']);
/** The chat card posted when a rider asks the group to wait (plain text, no emoji). */
const WAIT_MESSAGE = 'Asked the group for a 2 minute stop. Please regroup safely.';
// 3.55 bike / pillion swap: a pending ask lasts 2 minutes; a rider may ask a few times per 10 minutes.
const SWAP_KINDS = new Set(['BIKES', 'PILLION']);
const SWAP_ID = /^SWP-[0-9A-F]{12}$/;
const SWAP_TTL_MS = 2 * 60000;
const SWAP_RATE_MAX = 4;
const SWAP_RATE_WINDOW_MS = 10 * 60000;
// Item 6: unified ask-then-approve seat and bike changes (SWAP_BIKES, CHANGE_PLACES, SIT_PILLION, HAND_OVER_BIKE, BECOME_PILLION).
const SEAT_CHANGE_KINDS = new Set(['SWAP_BIKES', 'CHANGE_PLACES', 'SIT_PILLION', 'HAND_OVER_BIKE', 'BECOME_PILLION']);
const SEAT_CHANGE_ID = /^SCA-[0-9A-F]{12}$/;
const SEAT_CHANGE_TTL_MS = 2 * 60000;
const SEAT_CHANGE_RATE_MAX = 4;
const SEAT_CHANGE_RATE_WINDOW_MS = 10 * 60000;
/** 3.55 live bike change (RIDER_VEHICLE): at most one applied update per rider per window. */
const VEHICLE_RATE_MS = 10000;
const VEHICLE_MODEL_MAX = 40;
const VEHICLE_COLOUR_HEX = /^#[0-9A-Fa-f]{6}$/;
/** A colour name as the garage keeps it ("Kaza Brown", "Gunmetal Grey"): letters first, at most 20 characters. */
const VEHICLE_COLOUR_NAME = /^\p{L}[\p{L}\p{M}\p{N} .'\-/]{0,19}$/u;
/** 3.55 bike type (garage bike shape, map marker): one of these ids, '' when unknown (older apps). */
const VEHICLE_KINDS = new Set(['commuter', 'scooter', 'sport', 'cruiser', 'adventure', 'offroad', 'electric', 'retro']);
/** 3.55 pillion seat: the rider may decline a new pillion within this window (and remove one any time). */
const PILLION_DECLINE_MS = 60000;
const PILLION_RATE_MAX = 6;
const PILLION_RATE_WINDOW_MS = 10 * 60000;
const MAX_STOPS = 20;
const RESPONSE_KINDS = new Set(['GOING', 'WITH_THEM', 'CANCEL']);
const PRESENCE = new Set(['ONLINE', 'NO_SIGNAL', 'APP_CLOSED']);
const LIVE_STATUSES = ['STARTED', 'PAUSED'];
/** v3.64 ride lifecycle: the moves allowed from each state (ENDED is allowed from any; a repeat is a no-op). */
const TRIP_MOVES = { PLANNING: ['STARTED'], STARTED: ['PAUSED'], PAUSED: ['STARTED'] };
/** v3.64 a planned start: up to 60 days ahead; a time in the past (beyond 5 minutes) or junk reads as none. */
const SCHEDULE_MAX_MS = 60 * 24 * 3600 * 1000;
function cleanScheduledAt(v, t = Date.now()) {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return 0;
  if (n < t - 5 * 60000 || n > t + SCHEDULE_MAX_MS) return 0;
  return Math.round(n);
}
/** Alert storm guard: once a rider has SOS_STORM_MAX open alerts of one kind raised within SOS_DEDUPE_MS,
 * further presses (any clientId, any socket) are answered as duplicates of the latest one. */
const SOS_DEDUPE_MS = (() => { const n = parseInt(process.env.SOS_DEDUPE_MS || '', 10); return Number.isFinite(n) && n >= 0 ? n : 60000; })();
const SOS_STORM_MAX = 2;
/** v3.62: closed-app SOS pushes per rider per 10 minutes (the SOS itself is never limited). */
const SOS_PUSH_MAX = 6;
/**
 * v3.62 part D (item 30): a rider who closed this many of their own manual SOS as cancelled / false alarm in the last
 * 24 h gets a small "frequent false alarms" note on their next SOS, for the Lead and the admin list only. A NOTE ONLY:
 * the SOS is still delivered, loud and with the same status; nothing is held, delayed, downgraded or capped.
 */
const SOS_FREQUENT_CANCELS = 3;
const SOS_CANCEL_WINDOW_MS = 24 * 3600000;
/** Telemetry alone touches the convoy document at most this often (ride liveness for the stale-convoy job). */
const META_TOUCH_MS = 10 * 60000;

// ---- EmergencyEvent (3.15): the SOS alert doc, extended ----
/** v3.57.4 owner cover: the Trip owner silent this long (and another app rider seen within OWNER_COVER_SEEN_MS). */
const OWNER_AWAY_MS = Math.max(5, Number(config.ownerAwayMin) || 15) * 60000;
const OWNER_COVER_SEEN_MS = 2 * 60000;
/** v3.57.4: a stale ride with an open emergency is kept this long after its last update (autoEndStaleConvoys). */
const STALE_EMERGENCY_KEEP_MS = 7 * 24 * 3600 * 1000;
const EMERGENCY_OPEN = ['CHECKING', 'CONFIRMED_ACCIDENT', 'ASSISTANCE_REQUESTED', 'RESPONDER_ASSIGNED', 'ASSISTANCE_ARRIVED'];
const EMERGENCY_TERMINAL = ['RESOLVED', 'FALSE_ALARM', 'CANCELLED', 'PEER_VERIFIED_SAFE', 'EXPIRED'];
const EMERGENCY_SOURCES = new Set(['MANUAL', 'CRASH_AUTO', 'NEED_HELP', 'NOTIFICATION', 'MEMBER_REPORT', 'NEARBY_REPORT', 'WEARABLE']);
const RESOLVE_REASONS = new Set(['RESOLVED', 'FALSE_ALARM', 'CANCELLED', 'PEER_VERIFIED_SAFE']);
const HIGH_TYPES = new Set(['EMERGENCY', 'CRASH_OR_EMERGENCY', 'CRASH', 'MEDICAL', 'RIDER_DOWN']);
const CHECK_VOTES = new Set(['OK', 'HELP', 'NOT_IN_SIGHT']);
/** Allowed transitions: next status -> statuses it may come from (1.2 + 3.58.2 Calm Alerts). */
const TRANSITIONS = {
  CONFIRMED_ACCIDENT: ['CHECKING'],
  ASSISTANCE_REQUESTED: ['CHECKING', 'CONFIRMED_ACCIDENT', 'RESPONDER_ASSIGNED'],
  RESPONDER_ASSIGNED: ['CONFIRMED_ACCIDENT', 'ASSISTANCE_REQUESTED'],
  ASSISTANCE_ARRIVED: ['CONFIRMED_ACCIDENT', 'ASSISTANCE_REQUESTED', 'RESPONDER_ASSIGNED'],
  PEER_VERIFIED_SAFE: EMERGENCY_OPEN,
  RESOLVED: EMERGENCY_OPEN, FALSE_ALARM: EMERGENCY_OPEN, CANCELLED: EMERGENCY_OPEN, EXPIRED: EMERGENCY_OPEN,
};
/** Rider profile keys the safety network reads from the live rider record (server only). */
const ASSIST_RIDER_KEYS = ['assistHelp', 'assistAsk'];

/** Status of an alert; docs written before 3.15 have none. */
function statusOf(a) {
  if (a && typeof a.status === 'string' && (EMERGENCY_OPEN.includes(a.status) || EMERGENCY_TERMINAL.includes(a.status))) {
    // A resolved doc always reads as closed (old gateway resolving a 3.15 doc, or the reverse).
    if (a.resolved && EMERGENCY_OPEN.includes(a.status)) return 'RESOLVED';
    return a.status;
  }
  return a && a.resolved ? 'RESOLVED' : 'ASSISTANCE_REQUESTED';
}
/** v3.58.2 Calm Alerts level: 'CHECKING' | 'EMERGENCY' | 'CLEAR'. */
function levelOf(a) {
  const st = statusOf(a);
  if (st === 'CHECKING') return 'CHECKING';
  if (EMERGENCY_TERMINAL.includes(st) || a?.resolved) return 'CLEAR';
  return 'EMERGENCY';
}
function sourceOf(a) {
  if (a && EMERGENCY_SOURCES.has(a.source)) return a.source;
  return a && a.auto ? 'CRASH_AUTO' : 'MANUAL';
}
function severityOf(alertType, source) {
  if (source === 'CRASH_AUTO') return 'CRITICAL';
  return HIGH_TYPES.has(alertType) ? 'HIGH' : 'LOW';
}

/** v3.64: re-ask the routing service after a straight-line fallback (ms after each failure). */
const ROUTE_RETRY_MS = process.env.NODE_ENV === 'test' ? [] : [20000, 60000, 180000]; // tests set convoys.routeRetryMs

class ConvoyError extends Error {
  /** reason: machine-readable cause. The app leaves a convoy only for NOT_MEMBER / CONVOY_GONE, never for other errors. */
  constructor(message, status = 400, reason = undefined) { super(message); this.status = status; this.name = 'ConvoyError'; this.reason = reason; }
}

/**
 * The only rider fields a client message may change. Role, profile (phone, vehicle,
 * emergency contact) and co-riding are never taken from a socket message: role and
 * co-riding are set by server code paths only, the profile comes from the users table.
 */
const TELEMETRY_FIELDS = ['lat', 'lng', 'speedKmh', 'heading', 'batteryLevel', 'isCharging', 'statusReason', 'statusMessage', 'stoppedSince', 'fuelEstimate', 'micMuted', 'isSpeaking', 'fatigueLevel'];

const shortId = (n = 4) => crypto.randomBytes(n).toString('hex').toUpperCase();
// v3.60 join codes: 6 letters and digits, never the look-alikes 0/O, 1/I/L (at least one letter and one digit).
const CODE_LETTERS = 'ABCDEFGHJKMNPQRSTUVWXYZ';
const CODE_DIGITS = '23456789';
const CODE_ALPHABET = CODE_LETTERS + CODE_DIGITS;
function newJoinCode() {
  for (;;) {
    let c = '';
    for (let i = 0; i < 6; i++) c += CODE_ALPHABET[crypto.randomInt(CODE_ALPHABET.length)];
    if (/[A-Z]/.test(c) && /[0-9]/.test(c)) return c;
  }
}
// v3.60 join approval: a waiting request lasts 30 minutes; a declined rider can ask again after 10 minutes.
const JOIN_REQUEST_TTL_MS = 30 * 60000;
const JOIN_DECLINE_COOLDOWN_MS = 10 * 60000;
const JOIN_REQUESTS_MAX = 20;
const firstNameOfUser = (n) => shortNameOf(n, 40) || 'Rider'; // v3.62 QA5: same short-name rule as firstNameOf
const now = () => Date.now();

function num(v, def = 0) { const n = Number(v); return Number.isFinite(n) ? n : def; }
/** Group speed limit in km/h: 0 means off, otherwise 20-200 in whole km/h. */
function speedLimit(v) { const n = Math.round(num(v, 0)); return n <= 0 ? 0 : Math.max(20, Math.min(200, n)); }
/** 3.16 lower limit near stops and in towns: 0 means off, otherwise 20-100 whole km/h. */
function townLimit(v) { const n = Math.round(num(v, 0)); return n <= 0 ? 0 : Math.max(20, Math.min(100, n)); }
/** Live emergency link token: 24 random bytes as base64url = 32 chars of A-Z a-z 0-9 _ -. Only its hash is ever stored. */
function newLiveToken() { return crypto.randomBytes(24).toString('base64url'); }
function sha256(s) { return crypto.createHash('sha256').update(String(s)).digest('hex'); }
// v3.62 QA5: two riders called "QA ..." are not both "QA" in SOS texts ("QA C.", "QA R."). Same rule as
// social_routes firstNameOf; '' when empty (callers add a fallback).
function shortNameOf(name, max) {
  const words = String(name || '').trim().split(/\s+/).filter(Boolean);
  if (!words.length) return '';
  // v3.62 privacy review: never a surname. Punctuation alone -> the next word, or '' (the caller's fallback applies);
  // an initial ("K.", "K") -> the next word; two letters + a next word -> its initial ("QA Rookie" -> "QA R.",
  // "Jo Smith" -> "Jo S."). Same rule as the app's StatusText.
  const first = words[0];
  const next = words.length > 1 ? words[1] : null;
  const letters = Array.from(first.replace(/[^\p{L}\p{N}]/gu, '')).length;
  let out = first;
  if (letters === 0) out = next || '';
  else if ((letters === 1 || first.endsWith('.')) && next) out = next;
  else if (letters <= 2 && next) out = `${first} ${Array.from(next)[0]}.`;
  return out.slice(0, max).trim();
}
function firstNameOf(name) { return shortNameOf(name, 20); }
function clampLat(v) { return Math.max(-90, Math.min(90, num(v))); }
function clampLng(v) { return Math.max(-180, Math.min(180, num(v))); }

class ConvoyManager extends EventEmitter {
  /** @param {import('./oracle/repo').Repo} repo */
  constructor(repo, opts = {}) {
    super();
    this.repo = repo;
    this.rooms = new Map(); // groupId -> room
    this.featureAnalytics = new FeatureAnalytics();
    this.persistIntervalMs = opts.persistIntervalMs ?? config.riderPersistIntervalMs;
    this.log = opts.logger || console;
    /** async (waypoints[]) => { distanceM, durationS, polyline, legs[] } | null. Set by app.js (GeoProxy). */
    this.router = opts.router || null;
    this.routeSeq = new Map(); // groupId -> latest route request number (stale answers are ignored)
    /** 3.16: GeoProxy (nearest hospital) and SafetyAudit, set by app.js; both optional. */
    this.geo = opts.geo || null;
    this.audit = opts.audit || null;
    /** 3.16 live emergency links: sha256(token) -> { gid, alertId } for open alerts of loaded rooms. */
    this.liveLinks = new Map();
    /** Two-node live mirror (src/mirror.js), set by app.js. Null: single node, behaviour as before. */
    this.mirror = opts.mirror || null;
    /** v3.58.2 Calm Alerts: deadline and veto timers per alertId. */
    this._checkTimers = new Map();
    if (typeof this.setMaxListeners === 'function') this.setMaxListeners(Math.max(20, this.getMaxListeners()));
    this.on('roomEnded', (_gid, endedRoom) => {
      if (endedRoom && endedRoom.alerts) {
        for (const alertId of endedRoom.alerts.keys()) this._clearCheckTimers(alertId);
      }
    });
  }

  // ------------------------------------------------------------ two-node mirror
  /** True when the peer gateway runs this room's background automation (timeline ticks, expiry, discovery). */
  passive(groupId) { return !!this.mirror && !this.mirror.authoritative(groupId); }

  /**
   * LIVE_RIDER_CAP: a rider who is not live anywhere yet is refused while the cap is reached
   * (503 SERVER_BUSY). Riders already riding, rejoining or reconnecting are never refused (callers decide).
   */
  _admitNewRider(userId) {
    if (this.mirror && this.mirror.capReached(userId)) throw new ConvoyError('Server busy, try in a few minutes', 503, 'SERVER_BUSY');
  }

  /** Index (or drop) the live link of one alert after it was changed by the peer gateway. */
  _indexLiveLink(groupId, a) {
    if (!a || !a.liveLink || !a.liveLink.hash) return;
    if (!a.resolved && !a.liveLink.revokedAt) this.liveLinks.set(a.liveLink.hash, { gid: groupId, alertId: a.alertId });
    else this.liveLinks.delete(a.liveLink.hash);
  }

  /**
   * Durable room events (alerts, resolves, SOS responses, chat). The caller stored it first; then the room
   * hears it, the peer gateway acknowledges it (bounded wait, never when it is down) and only then the
   * sender gets its echo. A failed store (persisted = false) still reaches the room and the peer (safety
   * first) but the sender gets no echo, so the phone keeps resending by clientId.
   * The synchronous part (room + peer) runs before the first await: callers may fire side effects right after.
   */
  async _durable(groupId, type, payload, { sender = null, persisted = true } = {}) {
    if (['ALERT', 'ALERT_RESOLVED', 'SOS_RESPONSE'].includes(type)) this.featureAnalytics.record('safety', true);
    const full = { type, ts: now(), ...payload };
    const split = !!sender && (!persisted || !!(this.mirror && this.mirror.linked()));
    this.emit('event', groupId, full, split ? { exceptUser: sender } : undefined);
    const ack = this.mirror ? this.mirror.local(groupId, full, { durable: true }) : null;
    if (ack) await ack;
    if (split && persisted) this.emit('echo', groupId, full, sender);
    if (!persisted) this.log.warn(`[convoys] ${type} in ${groupId} not stored: sent to the room, sender not acknowledged (it will retry)`);
    return persisted;
  }

  /** Marks a record (alert or message id) of a room as not yet stored / stored again. */
  _setUnsaved(room, id, unsaved) {
    if (unsaved) (room.unsaved || (room.unsaved = new Set())).add(id);
    else if (room.unsaved) room.unsaved.delete(id);
  }

  _audit(row) { try { if (this.audit) this.audit.add(row); } catch { /* never in the way */ } }

  // ---------------------------------------------------------------- rooms
  async _loadRoom(groupId) {
    const meta = await this.repo.getConvoyMeta(groupId);
    if (!meta) return null;
    const [riders, messages, alerts] = await Promise.all([
      this.repo.listRiders(groupId),
      this.repo.listMessages(groupId),
      this.repo.listAlerts(groupId),
    ]);
    const room = {
      groupId,
      meta,
      riders: new Map(riders.map((r) => [r.userId, stripKey(r)])),
      messages,
      alerts: new Map(alerts.map((a) => [a.alertId, stripKey(a)])),
      dirty: new Set(),
      lastPersist: new Map(),
      persistTimer: null,
      regroup: meta.activeRegroup || null,
      metaSavedAt: now(),
    };
    // An ended ride is read-only history: answered from this copy, never kept among the live rooms
    // (a late JOIN, status call or telemetry for it must not pin it in memory or revive its timers).
    if (meta.tripStatus === 'ENDED') return room;
    this.rooms.set(groupId, room);
    this.fixDoubleLead(room, { announce: false });
    // Pending bike / pillion swap asks survive a restart or failover (meta.pendingSwaps & meta.pendingSeatChanges).
    this._swapsOf(room, now());
    this._seatChangesOf(room, now());
    // 3.16: live link index from the open alerts (the token itself is never stored, only its hash).
    const restartedRed = [];
    for (const a of room.alerts.values()) {
      if (!a.resolved && a.liveLink && a.liveLink.hash && !a.liveLink.revokedAt) this.liveLinks.set(a.liveLink.hash, { gid: groupId, alertId: a.alertId });
      // v3.58.2 Calm Alerts rule 2: a gateway restart during CHECKING escalates immediately to red.
      if (!a.resolved && statusOf(a) === 'CHECKING') {
        const nextSt = a.source === 'CRASH_AUTO' || a.auto ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED';
        const t = now();
        a.status = nextSt;
        a.confirmedAt = a.confirmedAt || t;
        a.lastUpdateAt = t;
        a.check = { ...(a.check || {}), vetoUntil: 0, escalatedReason: 'RESTART' };
        restartedRed.push(a);
        this.repo.updateAlert(groupId, a.alertId, {
          status: a.status, confirmedAt: a.confirmedAt, lastUpdateAt: a.lastUpdateAt, check: a.check,
        }).catch((e) => this.log.warn('[convoys] restart escalate save failed', e.message));
      }
    }
    // 3.15: the safety network rebuilds its incidents from open alerts of a room loaded after a restart.
    this.emit('roomLoaded', groupId);
    for (const a of restartedRed) {
      this._pushSos(room, a, 'RAISED');
      const gw = this.emergencyGateway;
      if (gw && !a.clientSentSms && !a.serverDispatchedByGateway && typeof gw.dispatchForSos === 'function') {
        gw.dispatchForSos({ groupId, user: { userId: a.userId, name: a.userName }, alert: a }).catch(() => {});
      }
    }
    return room;
  }

  async getRoom(groupId, { required = true } = {}) {
    let room = this.rooms.get(groupId);
    if (!room) room = await this._loadRoom(groupId);
    if (!room && required) throw new ConvoyError('Convoy not found.', 404, 'CONVOY_GONE');
    return room;
  }

  _touch(room) { room.meta.updatedAt = now(); }

  /** Full ConvoyModel JSON as the Flutter app expects it. */
  /** `admin`: for the fleet feed and admins (alerts without medical info). `calm`: app supports calm1 (v3.58.2). */
  snapshot(room, { admin = false, calm = true, viewerUserId = null } = {}) {
    const m = room.meta;
    // v3.62 part D: the Lead (or an admin) also sees the "frequent false alarms" note of an open SOS (reconnect, other node).
    let lead = false;
    try { lead = admin || (!!viewerUserId && this.isLead(room, { userId: viewerUserId })); } catch { lead = false; }
    return {
      groupId: m.groupId,
      name: m.name,
      joinCode: m.joinCode,
      createdByUserId: m.createdByUserId,
      createdByUserName: m.createdByUserName,
      // v3.63 QA: who holds the ride now (hand-over when the host leaves); a reconnecting phone needs it.
      tripOwnerUserId: m.tripOwnerUserId || m.createdByUserId,
      tripHeadUserId: m.tripHeadUserId || null,
      startLocationName: m.startLocationName || '',
      destinationName: m.destinationName || '',
      destinationLat: m.destinationLat || 0,
      destinationLng: m.destinationLng || 0,
      tripStatus: m.tripStatus,
      createdAtEpochMs: m.createdAtEpochMs,
      endedAtEpochMs: m.endedAtEpochMs || 0,
      riders: Object.fromEntries([...room.riders.entries()].map(([k, v]) => [k, publicRider(v)])),
      activeAlerts: [...room.alerts.values()].filter((a) => !a.resolved).map((a) => publicAlert(a, {
        medical: !admin, summary: this._summary(room.groupId, a.alertId), calm, viewerUserId, lead,
      })),
      messages: room.messages.slice(-200),
      stopPoints: m.stopPoints || [],
      // v3.60: riders waiting for the host to let them in (userId -> first name).
      pendingMembers: this._pendingMembers(m),
      waitRequests: m.waitRequests || {},
      distanceThresholdMeters: m.distanceThresholdMeters ?? 1000,
      stopThresholdSeconds: m.stopThresholdSeconds ?? 180,
      voiceGuidanceEnabled: m.voiceGuidanceEnabled ?? true,
      speedLimitKmh: m.speedLimitKmh || 0,
      townLimitKmh: m.townLimitKmh || 0,
      gathering: m.gathering ? { lat: m.gathering.lat, lng: m.gathering.lng, name: m.gathering.name || '', startedAt: m.gathering.startedAt || 0 } : null,
      // v3.57.7 ride kinds: the kind and whether the group alerts apply right now (meet-up phase 1 / destination: no).
      ...RK.publicKind(m),
      ...(m.tripDay ? { tripDay: m.tripDay } : {}),
      ...(m.overnightHalt ? { overnightHalt: true } : {}),
      ...(m.parkingNotes && Object.keys(m.parkingNotes).length ? { parkingNotes: m.parkingNotes } : {}),
      ...(m.gatheringDelayMin ? { gatheringDelayMin: m.gatheringDelayMin } : {}),
      featurePolicy: featurePolicy(m.featurePolicy),
      featureAnalytics: roomAnalytics(room),
      routeBreadcrumbs: m.routeBreadcrumbs || [],
      start: m.start || null,
      route: m.route ? publicRoute(m.route) : null,
      destinationArrivals: m.destinationArrivals || {},
      members: Object.values(m.members || {}).map((x) => ({ userId: x.userId, name: x.name, role: x.role, joinedAt: x.joinedAt, leftAt: x.leftAt || 0 })),
      // 3.15: social visibility (group's choice) and the group default for nearby assistance.
      visibility: m.visibility === 'PUBLIC' ? 'PUBLIC' : 'PRIVATE',
      discovery: m.discovery === true,
      assistDefault: m.assistDefault !== false,
      publicRide: publicRideView(m.publicRide),
      activeRegroup: room.regroup || m.activeRegroup || null,
      meetPoint: (!this.featureFlags || (this.featureFlags.isOn('rideTogether') && this.featureFlags.isOn('meetPoint')))
        ? (room.meetPoint || null)
        : null,
      // Seats of this ride, host included: the host's membership seats (never the server ceiling).
      capacity: this._storedCapacity(m),
      capacityPlan: m.capacityPlan || null,
      // 3.56 access mode: the group features of this ride ('all', or the list a hybrid free tier includes).
      groupFeatures: Array.isArray(m.groupFeatures) ? [...m.groupFeatures] : 'all',
      // A 1-seat ride (host plan); kept for older builds. v3.64 apps have one ride type and read riderCount.
      soloRide: this.isSoloRide(room),
      // v3.64 lifecycle: planned start, actual start, pause bookkeeping, round trip.
      scheduledAt: Number(m.scheduledAt) || 0,
      startedAtEpochMs: Number(m.startedAtEpochMs) || (m.tripStatus === 'PLANNING' ? 0 : Number(m.createdAtEpochMs) || 0),
      pausedAt: Number(m.pausedAt) || 0,
      pausedTotalMs: Number(m.pausedTotalMs) || 0,
      roundTrip: m.roundTrip === true,
      turnaround: m.turnaround || null,
      // 3.55: automatic riding roles (front rider leads, last one sweeps), off unless the lead turned it on.
      autoRoles: m.autoRoles === true,
      // 3.55 buddy pairs (large groups): {userId: buddyId}, empty when not assigned.
      buddies: m.buddies && typeof m.buddies === 'object' ? m.buddies : {},
    };
  }

  /**
   * A SOLO ride: its host rides on Community (or the legacy Individual plan), so the ride has one
   * seat. Talk, messages, wait requests, regroup and lead/sweep roles are group features and are
   * refused in it (403 SOLO_RIDE); every safety feature works the same. With payments off every
   * ride is a group ride. A host who upgrades during the ride turns it into a group ride at once.
   */
  isSoloRide(room) {
    if (config.paymentsEnabled === false || !room || !room.meta) return false;
    return this._storedCapacity(room.meta) <= 1;
  }

  /** Throws 403 SOLO_RIDE for a group feature used in a solo ride. */
  _requireGroupRide(room) {
    if (this.isSoloRide(room)) {
      throw new ConvoyError('Talk, messages and regroup start when another rider joins. This ride has one seat on the host\'s plan.', 403, 'SOLO_RIDE');
    }
  }

  /** The capacity stored on the convoy; rides from before capacities were stored read as the ceiling. */
  _storedCapacity(meta) {
    const cap = Number(meta && meta.capacity);
    return Number.isFinite(cap) && cap >= 1 ? clampSeats(cap) : clampSeats(config.maxConvoyRiders);
  }

  /**
   * The seats of `room` now: the host's active plan (an upgrade during the ride raises it and is
   * stored and announced), else what was stored when the ride started (a plan ending mid-ride, the
   * host falling back to Community's one seat, never shrinks a ride already under way).
   * Payments off: the server ceiling.
   */
  async _currentCapacity(room) {
    if (config.paymentsEnabled === false) return clampSeats(config.maxConvoyRiders);
    // 3.56 operator rides (src/operator_routes.js, operators.operatorCapacity): seats and group features
    // come from the operator's limits, set when the console starts the ride; the host's plan is not used.
    if (room.meta.operatorId) return this._storedCapacity(room.meta);
    const ownerId = room.meta.tripOwnerUserId || room.meta.createdByUserId;
    const access = await this._hostAccess(ownerId);
    // 3.56 access mode: a ride limited to some group features (hybrid free tier) gets them all once
    // its host may have them all (plan bought, or the admin switched to free / paid-with-plan).
    let changed = false;
    if (Array.isArray(room.meta.groupFeatures) && access.groupFeatures === null) {
      room.meta.groupFeatures = null;
      changed = true;
    }
    if (access.seats >= 1 && access.seats > this._storedCapacity(room.meta)) {
      room.meta.capacity = access.seats;
      room.meta.capacityPlan = access.plan.category;
      changed = true;
    }
    if (changed) {
      this._touch(room);
      await this.repo.saveConvoyMeta(room.meta);
      this._emit(room.groupId, 'CONFIG', this._configPayload(room));
    }
    return this._storedCapacity(room.meta);
  }

  /**
   * 3.56: what the host of a ride may do, from the plan AND the admin access mode (access_mode.js):
   * { plan, seats, canStartTrip, groupFeatures (null = every group feature), freeTier }.
   * Without an access mode service (unit tests) it is the plan alone, as before.
   */
  async _hostAccess(userId) {
    const plan = await resolvePlan(this.repo, userId);
    if (!this.accessMode) return { plan, seats: plan.seats, canStartTrip: plan.canStartTrip, groupFeatures: null, freeTier: false };
    const caps = await this.accessMode.capabilitiesOf(userId, { plan });
    return {
      plan, seats: caps.maxRiders, canStartTrip: plan.canStartTrip,
      groupFeatures: caps.groupFeatures === 'all' ? null : [...caps.groupFeatures], freeTier: !!caps.freeTier,
    };
  }

  /** The first of `ids` (feature switch ids) the ride `groupId` leaves out (hybrid free tier), or null. */
  rideFeatureOff(groupId, ids) {
    const room = groupId ? this.rooms.get(groupId) : null;
    if (!room || !room.meta || !Array.isArray(room.meta.groupFeatures)) return null;
    return require('./access_mode').lockedFeature(room.meta.groupFeatures, ids);
  }

  /** After an access mode change: every live ride takes the seats / features its host has now (never fewer). */
  async refreshAllCapacities() {
    for (const room of [...this.rooms.values()]) {
      if (!ACTIVE_STATUSES.includes(room.meta.tripStatus)) continue;
      await this._currentCapacity(room).catch((e) => this.log.warn('[convoys] capacity refresh failed', e.message));
    }
  }

  /** Hybrid free tier: the ride counts as one hosted group ride of the month when the first other rider joins. */
  _countFreeHosting(room, ownerId) {
    if (!this.accessMode || !room.meta.freeTierHost || room.meta.hostedCounted) return;
    room.meta.hostedCounted = true;
    this._touch(room);
    this.repo.saveConvoyMeta(room.meta).catch(() => {});
    this.accessMode.countHostedRide(ownerId).catch((e) => this.log.warn('[convoys] hosted ride count failed', e.message));
  }

  /**
   * After the host's plan changed (bought, upgraded): their live rides take the new seats at once,
   * so every rider sees the right count/capacity without waiting for the next join.
   */
  async refreshHostCapacity(userId) {
    if (!userId) return;
    for (const room of [...this.rooms.values()]) {
      if (!ACTIVE_STATUSES.includes(room.meta.tripStatus)) continue;
      if ((room.meta.tripOwnerUserId || room.meta.createdByUserId) !== userId) continue;
      await this._currentCapacity(room);
    }
  }

  /** { network, ownNearest } of an alert from the safety network (memory only), or null. */
  _summary(groupId, alertId) {
    try { return this.network ? this.network.summaryFor(groupId, alertId) : null; } catch { return null; }
  }

  async getSnapshot(groupId, opts = {}) { return this.snapshot(await this.getRoom(groupId), opts); }

  async isMember(groupId, userId) {
    const room = await this.getRoom(groupId, { required: false });
    return !!room && room.riders.has(userId) && ACTIVE_STATUSES.includes(room.meta.tripStatus);
  }

  _emit(groupId, type, payload = {}) {
    if (['ALERT', 'ALERT_RESOLVED', 'SOS_RESPONSE'].includes(type)) this.featureAnalytics.record('safety', true);
    const full = { type, ts: now(), ...payload };
    this.emit('event', groupId, full);
    // Replicated to the peer gateway (state + the same room message for its sockets).
    if (this.mirror) this.mirror.local(groupId, full);
  }

  // ------------------------------------------------------------ lifecycle
  /**
   * The rider's single-active-trip lock, or null when it is stale: its convoy ended, was
   * dissolved by an admin or no longer exists (a crash between the end and the lock release,
   * older builds). A stale lock is released, so it can never keep a rider off every ride.
   * When the convoy cannot be read (database trouble) the lock is kept: fail safe.
   */
  async _activeLock(userId) {
    const lock = await this.repo.getActiveTrip(userId);
    if (!lock || !lock.groupId) return lock;
    const live = this.rooms.get(lock.groupId);
    let meta = live ? live.meta : undefined;
    if (!live) {
      try { meta = await this.repo.getConvoyMeta(lock.groupId); } catch { return lock; }
    }
    if (meta && ACTIVE_STATUSES.includes(meta.tripStatus)) return lock;
    await this.repo.releaseActiveTrip(userId).catch(() => {});
    return null;
  }

  /**
   * `opts.operator` (server only, src/operator_routes.js): { operatorId, rideId, capacity } starts an
   * operator ride: the seats come from the operator's limits and every group feature is on; the
   * host's personal plan and access mode are not consulted (the one-active-trip rule still applies).
   */
  async createConvoy(user, p, opts = {}) {
    // v3.64: control characters removed and the length capped (a 2,000-character name broke every list and card).
    const name = String(p.name || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80).trim();
    if (name.length < 2) throw new ConvoyError('Convoy name is required.');
    this._admitNewRider(user.userId);

    // Concurrency-safe single active trip enforcement when monetization/membership is active
    let capacity = clampSeats(config.maxConvoyRiders);
    let capacityPlan = null;
    let groupFeatures = null;
    let freeTierHost = false;
    if (config.paymentsEnabled !== false) {
      const active = await this._activeLock(user.userId);
      if (active && ['PLANNING', 'STARTED', 'PAUSED'].includes(active.status)) {
        throw new ConvoyError('You already have an active trip. End or leave it first.', 409, 'ACTIVE_TRIP_CONFLICT');
      }
      // The host's plan (membership, or a legacy tier until it ends) and the admin access mode
      // (3.56, access_mode.js) decide the seats of the ride and, on a hybrid free tier, its group features.
      const access = opts.operator
        ? { canStartTrip: true, seats: Number(opts.operator.capacity) || 2, plan: { category: 'operator' }, groupFeatures: null, freeTier: false }
        : await this._hostAccess(user.userId);
      if (!access.canStartTrip) {
        throw new ConvoyError('Active membership required to create a trip.', 402, 'MEMBERSHIP_EXPIRED');
      }
      capacity = clampSeats(access.seats);
      capacityPlan = access.plan.category;
      groupFeatures = access.groupFeatures;
      freeTierHost = access.freeTier;
    }

    // Leave any other non-active residues
    await this.leaveAll(user.userId);
    // Phone, vehicle and emergency contact come from the account, never from the request.
    const riderInput = { ...clientRiderInput(p.rider), ...profileOf(await this.repo.findUserById(user.userId)) };

    let joinCode;
    // v3.64 planned trips (src/trip_plans.js): a plan keeps its code when it starts (opts.joinCode, if still free);
    // a new ride never takes a code that a waiting plan holds.
    const planHolds = async (c) => !!(this.tripPlans && await this.tripPlans.codeHeld(c).catch(() => false));
    if (opts.joinCode && /^[A-Z0-9]{4,10}$/.test(String(opts.joinCode)) && !(await this.repo.joinCodeInUse(String(opts.joinCode)))) {
      joinCode = String(opts.joinCode);
    } else {
      do { joinCode = newJoinCode(); } while (await this.repo.joinCodeInUse(joinCode) || await planHolds(joinCode));
    }

    const t = now();
    const groupId = `GRP-${shortId(4)}`;
    // v3.64 one ride type, rider-started: the new app sends startMode 'later' (plan / schedule; the host taps Start)
    // or 'now'. Older builds send neither and their rides start at once, as before. scheduledAt = a planned start.
    const scheduledAt = cleanScheduledAt(p.scheduledAt, t);
    const startNow = p.startMode === 'now' || (p.startMode !== 'later' && !scheduledAt);
    const roundTrip = p.roundTrip === true;
    // v3.57.7 ride kinds (src/ride_kind.js). A meet-up gathers at its start; a destination ride has no shared start
    // (each rider rides from wherever they are) and never gathers. Older builds send no kind: as before.
    const rideKind = RK.cleanKind(p.rideKind);
    const gatherAtStart = rideKind === 'destination' || rideKind === 'commute' ? false : (p.gathering === true || rideKind === 'meetup');
    const meta = await this.repo.createConvoyMeta({
      groupId,
      name,
      joinCode,
      createdByUserId: user.userId,
      tripOwnerUserId: user.userId,
      tripHeadUserId: user.userId,
      createdByUserName: user.name,
      startLocationName: String(p.startPoint || p.startLocationName || p.start?.name || '').slice(0, 120),
      start: sanitizePlace(p.start),
      // v3.63 QA: a client sending destination as an object ({ name, lat, lng }) showed "[object Object]".
      destinationName: String((typeof p.destination === 'string' && p.destination)
        || (p.destination && typeof p.destination === 'object' && typeof p.destination.name === 'string' && p.destination.name)
        || (typeof p.destinationName === 'string' && p.destinationName) || '').slice(0, 120),
      destinationLat: clampLat(p.destLat ?? p.destinationLat),
      destinationLng: clampLng(p.destLng ?? p.destinationLng),
      tripStatus: startNow ? 'STARTED' : 'PLANNING',
      createdAtEpochMs: t,
      startedAtEpochMs: startNow ? t : 0,
      scheduledAt: startNow ? 0 : scheduledAt,
      ...(roundTrip ? { roundTrip: true } : {}),
      distanceThresholdMeters: p.distanceThresholdMeters !== undefined
        ? num(p.distanceThresholdMeters, RK.defaultThresholds(rideKind).distanceThresholdMeters)
        : RK.defaultThresholds(rideKind).distanceThresholdMeters,
      stopThresholdSeconds: p.stopThresholdSeconds !== undefined
        ? num(p.stopThresholdSeconds, RK.defaultThresholds(rideKind).stopThresholdSeconds)
        : RK.defaultThresholds(rideKind).stopThresholdSeconds,
      voiceGuidanceEnabled: p.voiceGuidanceEnabled !== false,
      speedLimitKmh: speedLimit(p.speedLimitKmh),
      routeBreadcrumbs: sanitizeBreadcrumbs(p.routeBreadcrumbs),
      stopPoints: sanitizeStops(p.stops, { by: user, status: 'PLANNED' }),
      waitRequests: {},
      capacity,
      capacityPlan,
      // 3.56 access mode: null = every group feature; a list on a hybrid free-tier ride.
      groupFeatures,
      freeTierHost,
      ...(opts.operator ? { operatorId: String(opts.operator.operatorId), operatorRideId: String(opts.operator.rideId) } : {}),
      // v3.60 meet first: riders come from different places and gather at the start; the host starts from there.
      ...(gatherAtStart && sanitizePlace(p.start) ? { gathering: { ...sanitizePlace(p.start), startedAt: 0, createdAt: t } } : {}),
      ...(rideKind ? { rideKind } : {}),
      members: { [user.userId]: memberRecord(user, { ...riderInput, role: 'LEAD' }, t) },
    });
    const rider = buildRider(user, { ...riderInput, role: 'LEAD' }, t);
    await this.repo.upsertRider(groupId, rider);

    const room = {
      groupId, meta, riders: new Map([[rider.userId, rider]]), messages: [], alerts: new Map(),
      dirty: new Set(), lastPersist: new Map(), persistTimer: null, regroup: null, metaSavedAt: t,
    };
    this.rooms.set(groupId, room);
    if (this.mirror) this.mirror.roomCreated(room);
    await this.repo.setActiveTrip(user.userId, { groupId, role: 'OWNER', status: meta.tripStatus });
    this.emit('fleet');
    const at = meta.start || (rider.lat || rider.lng ? { lat: rider.lat, lng: rider.lng, name: '' } : null);
    if (startNow) this.emit('activity', groupId, { type: 'TRIP_STARTED', user, name, lat: at?.lat, lng: at?.lng, placeName: at?.name || meta.startLocationName || '' });
    if (!meta.start && at) meta.start = { lat: at.lat, lng: at.lng, name: meta.startLocationName || '' };
    // v3.64 round trip: the ride comes back to its start. A destination picked becomes the turnaround point
    // (start -> stops -> turnaround -> start); without one the stops are the loop.
    if (roundTrip && meta.start) {
      if ((meta.destinationLat || meta.destinationLng) && !(meta.destinationLat === meta.start.lat && meta.destinationLng === meta.start.lng)) {
        meta.turnaround = { lat: meta.destinationLat, lng: meta.destinationLng, name: meta.destinationName || '' };
      }
      meta.destinationLat = meta.start.lat;
      meta.destinationLng = meta.start.lng;
      meta.destinationName = meta.start.name || meta.startLocationName || 'Back to start';
      await this.repo.saveConvoyMeta(meta).catch((e) => this.log.warn('[convoys] round trip save failed', e.message));
    }
    this.recomputeRoute(groupId).catch((e) => this.log.warn('[convoys] route failed', e.message));
    return this.snapshot(room);
  }

  /** userId -> first name of the riders waiting for approval (expired ones left out). */
  _pendingMembers(m, t = now()) {
    const out = {};
    for (const [uid, r] of Object.entries(m.joinRequests || {})) if (r && t - r.at < JOIN_REQUEST_TTL_MS) out[uid] = r.name || 'Rider';
    return out;
  }

  /** True when this rider must wait for the host: a new rider joining by code (v3.60). */
  _needsApproval(room, userId, { invited = false } = {}) {
    if (config.rideJoinApproval === false || invited) return false;
    const m = room.meta;
    if (room.riders.has(userId)) return false;
    if (userId === (m.tripOwnerUserId || m.createdByUserId) || userId === m.tripHeadUserId) return false;
    if (m.operatorId) return false; // operator rides: the operator already approved the sign-up
    if (m.members && m.members[userId]) return false; // rode in this ride before (re-join after a drop)
    return !(m.approvedJoins && m.approvedJoins[userId]);
  }

  /** Records (or refreshes) a join request and tells the ride. Returns the PENDING answer for the joiner. */
  async _requestJoin(room, user) {
    const m = room.meta;
    const t = now();
    const declined = m.declinedJoins && m.declinedJoins[user.userId];
    if (declined && t - declined < JOIN_DECLINE_COOLDOWN_MS) {
      throw new ConvoyError('The host did not let you in. You can ask again in a few minutes.', 403, 'JOIN_DECLINED');
    }
    const live = this._pendingMembers(m, t);
    if (!live[user.userId] && Object.keys(live).length >= JOIN_REQUESTS_MAX) {
      throw new ConvoyError('Too many riders are waiting to join. Try again in a few minutes.', 429, 'JOIN_QUEUE_FULL');
    }
    const fresh = !live[user.userId];
    const requests = {};
    for (const [uid, r] of Object.entries(m.joinRequests || {})) if (live[uid]) requests[uid] = r;
    requests[user.userId] = { at: fresh ? t : requests[user.userId].at, name: firstNameOfUser(user.name) };
    m.joinRequests = requests;
    this._touch(room);
    await this.repo.saveConvoyMeta(m);
    if (fresh) this._emit(room.groupId, 'JOIN_REQUEST', { userId: user.userId, name: requests[user.userId].name, pendingMembers: this._pendingMembers(m, t) });
    return { pending: true, status: 'PENDING', groupId: room.groupId, name: m.name, message: 'Waiting for the host to let you in.' };
  }

  /**
   * v3.60: the host or the ride head lets a waiting rider in (approve) or not. The rider is told over their socket
   * (JOIN_APPROVED / JOIN_DECLINED) and joins with the same code; approved riders are not asked again in this ride.
   */
  /** v3.58 live arrival board nudge: reminds a rider in the room who has not arrived yet (15 min cooldown). */
  async nudgeMember(groupId, byUser, targetUserId) {
    const room = await this.getRoom(groupId);
    const fromId = byUser.userId;
    const toId = String(targetUserId || '').trim();
    if (!room.riders.has(fromId)) throw new ConvoyError('You are not in this ride.', 403, 'NOT_IN_CONVOY');
    if (!toId || toId === fromId || !room.riders.has(toId)) throw new ConvoyError('Pick another rider in this ride.', 422, 'BAD_TARGET');
    this._arrivalNudges = this._arrivalNudges || new Map();
    const key = `${groupId}:${toId}`;
    const last = this._arrivalNudges.get(key) || 0;
    const t = now();
    if (t - last < 15 * 60000) return { ok: true, sent: false, reason: 'cooldown' };
    this._arrivalNudges.set(key, t);
    const fromName = room.riders.get(fromId)?.name || byUser.name || 'Your crew';
    this._emit(groupId, 'ARRIVAL_NUDGE', { fromUserId: fromId, fromName, targetUserId: toId, at: t });
    if (this.push && typeof this.push.notifyUsers === 'function') {
      this.push.notifyUsers([toId], {
        type: 'RIDE_ARRIVAL_NUDGE',
        title: `${fromName} nudged you`,
        body: `Your group is waiting on ${room.meta.name || 'the ride'}.`,
        data: { groupId },
      }).catch(() => {});
    }
    return { ok: true, sent: true };
  }

  /** v3.58: stores a short "I'm parked here" spot note for riders arriving later (destination / meetup). */
  async setParkingNote(groupId, byUser, { note = '', lat = null, lng = null } = {}) {
    const room = await this.getRoom(groupId);
    const uid = byUser.userId;
    if (!room.riders.has(uid)) throw new ConvoyError('You are not in this ride.', 403, 'NOT_IN_CONVOY');
    const clean = String(note || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80).trim();
    const prev = room.meta.parkingNotes || {};
    const next = { ...prev };
    if (!clean) {
      delete next[uid];
    } else {
      next[uid] = {
        userId: uid,
        name: room.riders.get(uid)?.name || byUser.name || 'Rider',
        note: clean,
        ...(Number.isFinite(Number(lat)) && Number(lat) !== 0 ? { lat: clampLat(lat), lng: clampLng(lng) } : {}),
        at: now(),
      };
    }
    room.meta.parkingNotes = next;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'PARKING_NOTES', { parkingNotes: next });
    return { ok: true, parkingNotes: next };
  }

  /** v3.58: multi-day overnight halt on a long trip (keeps ride paused cleanly without stale expiry). */
  async setOvernightHalt(groupId, byUser, halt) {
    const room = await this.getRoom(groupId);
    const m = room.meta;
    if (byUser.userId !== (m.tripOwnerUserId || m.createdByUserId) && byUser.userId !== m.tripHeadUserId) {
      throw new ConvoyError('Only the host or the ride head can do this.', 403, 'NOT_HOST');
    }
    const want = !!halt;
    const t = now();
    if (want) {
      m.overnightHalt = true;
      m.tripDay = Number(m.tripDay) || 1;
      await this.setTripStatus(groupId, 'PAUSED');
    } else {
      if (m.overnightHalt) m.tripDay = (Number(m.tripDay) || 1) + 1;
      m.overnightHalt = false;
      await this.setTripStatus(groupId, 'STARTED');
    }
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'LONG_DAY', { tripDay: Number(m.tripDay) || 1, overnightHalt: !!m.overnightHalt, at: t });
    return { ok: true, tripDay: Number(m.tripDay) || 1, overnightHalt: !!m.overnightHalt };
  }

  async decideJoin(groupId, byUser, targetUserId, approve) {
    const room = await this.getRoom(groupId);
    const m = room.meta;
    const by = byUser.userId;
    if (by !== (m.tripOwnerUserId || m.createdByUserId) && by !== m.tripHeadUserId) {
      throw new ConvoyError('Only the host or the ride head can let riders in.', 403, 'NOT_HOST');
    }
    // v3.63 QA: a stale "Let in" card tapped after the ride ended said "approved" though nobody can join.
    if (m.tripStatus && !ACTIVE_STATUSES.includes(m.tripStatus)) {
      throw new ConvoyError('This ride has ended.', 409, 'RIDE_ENDED');
    }
    const pending = this._pendingMembers(m);
    if (!pending[targetUserId]) throw new ConvoyError('This rider is no longer waiting.', 404, 'NO_REQUEST');
    const requests = { ...(m.joinRequests || {}) };
    delete requests[targetUserId];
    m.joinRequests = requests;
    if (approve) m.approvedJoins = { ...(m.approvedJoins || {}), [targetUserId]: now() };
    else m.declinedJoins = { ...(m.declinedJoins || {}), [targetUserId]: now() };
    this._touch(room);
    await this.repo.saveConvoyMeta(m);
    this._emit(groupId, 'JOIN_REQUEST_UPDATE', { userId: targetUserId, approved: !!approve, pendingMembers: this._pendingMembers(m) });
    this.emit('userMessage', groupId, targetUserId, { type: approve ? 'JOIN_APPROVED' : 'JOIN_DECLINED', groupId, name: m.name, ts: now() });
    return { ok: true, approved: !!approve, pendingMembers: this._pendingMembers(m) };
  }

  /**
   * v3.60 meet first: the host (or ride head) starts the ride from the meeting point (everyone there, or ready to go).
   * `meetingPoint` {lat, lng, name} moves the meeting point while still gathering.
   */
  async updateGathering(groupId, byUser, { start = false, meetingPoint = null, delayMin = 0 } = {}) {
    const room = await this.getRoom(groupId);
    const m = room.meta;
    if (byUser.userId !== (m.tripOwnerUserId || m.createdByUserId) && byUser.userId !== m.tripHeadUserId) {
      throw new ConvoyError('Only the host or the ride head can do this.', 403, 'NOT_HOST');
    }
    if (!m.gathering) throw new ConvoyError('This ride does not meet first.', 409, 'NO_GATHERING');
    if (m.gathering.startedAt) throw new ConvoyError('The ride has already started.', 409, 'ALREADY_STARTED');
    if (delayMin > 0) {
      const clamped = Math.max(5, Math.min(60, Math.round(delayMin)));
      m.gatheringDelayMin = clamped;
      this._touch(room);
      await this.repo.saveConvoyMeta(m);
      this._emit(groupId, 'GATHERING', { gathering: { lat: m.gathering.lat, lng: m.gathering.lng, name: m.gathering.name || '', startedAt: m.gathering.startedAt || 0 }, gatheringDelayMin: clamped, ...RK.publicKind(m) });
      const targets = [...room.riders.keys()].filter((u) => u !== byUser.userId);
      if (targets.length && this.push && typeof this.push.notifyUsers === 'function') {
        this.push.notifyUsers(targets, {
          type: 'GATHERING_DELAY',
          title: `Meet-up delayed by ${clamped} min`,
          body: `${m.name || 'Your ride'} start shifted at the meeting point.`,
          data: { groupId },
        }).catch(() => {});
      }
      return { ok: true, gathering: m.gathering, gatheringDelayMin: clamped };
    }
    if (meetingPoint) {
      const place = sanitizePlace(meetingPoint);
      if (!place) throw new ConvoyError('Pick a meeting point on the map.', 400, 'BAD_PLACE');
      m.gathering = { ...m.gathering, ...place };
      m.start = place;
      m.startLocationName = place.name || m.startLocationName;
    }
    if (start) m.gathering = { ...m.gathering, startedAt: now() };
    this._touch(room);
    await this.repo.saveConvoyMeta(m);
    this._emit(groupId, 'GATHERING', { gathering: { lat: m.gathering.lat, lng: m.gathering.lng, name: m.gathering.name || '', startedAt: m.gathering.startedAt || 0 }, ...RK.publicKind(m) });
    if (meetingPoint) this.recomputeRoute(groupId).catch((e) => this.log.warn('[convoys] route failed', e.message));
    // v3.64: a planned ride starts when the host starts it from the meeting point.
    if (start && m.tripStatus === 'PLANNING') await this.setTripStatus(groupId, 'STARTED');
    return { ok: true, gathering: m.gathering };
  }

  async joinByCode(user, code, riderProfile = {}, { invited = false } = {}) {
    const clean = String(code || '').trim().toUpperCase();
    if (!/^[A-Z0-9]{4,10}$/.test(clean)) throw new ConvoyError('Invalid join code.');
    const meta = await this.repo.getActiveConvoyByJoinCode(clean);
    if (!meta) {
      // v3.64 planned trips: the code of a plan that has not started (older builds join with the code once it starts).
      if (this.tripPlans && await this.tripPlans.codeHeld(clean).catch(() => false)) {
        // v3.64: the plan's id, so the app opens the invitation directly (the id alone grants nothing:
        // GET /trips/:id answers members and invited riders only; the code holder answers with the code).
        const plan = typeof this.tripPlans.byCode === 'function' ? await this.tripPlans.byCode(clean).catch(() => null) : null;
        const e = new ConvoyError('This ride has not started yet. Join when the host starts it.', 409, 'PLAN_NOT_STARTED');
        if (plan && plan.tripId) e.extra = { tripId: plan.tripId };
        throw e;
      }
      throw new ConvoyError('No active convoy found for that code.', 404);
    }

    const room = await this.getRoom(meta.groupId);
    if (!room.riders.has(user.userId) && room.meta.joinBlocked && room.meta.joinBlocked[user.userId]) {
      throw new ConvoyError('The Trip owner removed you from this group.', 403, 'JOIN_BLOCKED');
    }
    if (this._needsApproval(room, user.userId, { invited })) return this._requestJoin(room, user);
    // Live-rider cap: a rider already in this ride (re-join, re-sync) is never refused.
    if (!room.riders.has(user.userId)) this._admitNewRider(user.userId);
    // Concurrency-safe single active trip check: cannot participate in multiple active trips simultaneously
    if (!room.riders.has(user.userId)) {
      if (config.paymentsEnabled !== false) {
        const existingTrip = await this._activeLock(user.userId);
        if (existingTrip && existingTrip.groupId !== meta.groupId && ['PLANNING', 'STARTED', 'PAUSED'].includes(existingTrip.status)) {
          throw new ConvoyError('You are already participating in another active trip. Leave or end it first.', 409, 'ACTIVE_TRIP_CONFLICT');
        }
      }
    }

    // Capacity: the host's membership seats (host included), never the global ceiling.
    const ownerId = meta.tripOwnerUserId || meta.createdByUserId;
    const allowedCapacity = await this._currentCapacity(room);
    if (allowedCapacity <= 1 && !room.riders.has(user.userId) && user.userId !== ownerId) {
      throw new ConvoyError("This ride is full: the host's plan has one seat. Ask the host to add seats.", 409, 'SOLO_TRIP_ONLY');
    }
    // Removed from the owner's membership group: no new join (a rider already riding is never dropped).
    if (!room.riders.has(user.userId) && room.meta.joinBlocked && room.meta.joinBlocked[user.userId]) {
      throw new ConvoyError('The Trip owner removed you from this group.', 403, 'JOIN_BLOCKED');
    }
    // A seat is held from this check until the rider is in, so concurrent joins never overfill the ride.
    const joining = room.joining || (room.joining = new Set());
    const isNew = !room.riders.has(user.userId) && !joining.has(user.userId);
    if (isNew && room.riders.size + joining.size >= allowedCapacity) {
      throw new ConvoyError(`This convoy is full (${allowedCapacity} riders).`, 409, 'CONVOY_FULL');
    }
    if (isNew) joining.add(user.userId);
    if (isNew && user.userId !== ownerId) this._countFreeHosting(room, ownerId);
    try {
      if (!room.riders.has(user.userId)) await this.leaveAll(user.userId, { except: meta.groupId });

      const existing = room.riders.get(user.userId);
      const profile = profileOf(await this.repo.findUserById(user.userId));
      const rider = buildRider(user, { ...(existing || {}), ...clientRiderInput(riderProfile), ...profile, role: existing?.role || 'PACK' }, now());
      // 3.55: a bike swapped in this ride stays swapped when the rider re-joins (the profile is unchanged).
      if (existing?.rideVehicle) Object.assign(rider, existing.rideVehicle, { rideVehicle: existing.rideVehicle });
      if (existing?.bikeParked) rider.bikeParked = true;
      if (existing?.bikeOwnerId) rider.bikeOwnerId = existing.bikeOwnerId;
      if (existing?.parkedBike) rider.parkedBike = existing.parkedBike;
      if (existing?.roleAt) rider.roleAt = existing.roleAt;
      room.riders.set(rider.userId, rider);
      const prev = room.meta.members?.[rider.userId];
      const record = memberRecord(user, rider, existing ? (prev?.joinedAt || rider.joinedAt) : now());
      record.firstJoinedAt = prev?.firstJoinedAt || prev?.joinedAt || record.joinedAt;
      room.meta.members = { ...(room.meta.members || {}), [rider.userId]: record };
      if (room.meta.joinRequests && room.meta.joinRequests[rider.userId]) {
        const rest = { ...room.meta.joinRequests }; delete rest[rider.userId]; room.meta.joinRequests = rest;
      }
      await this.repo.upsertRider(room.groupId, rider);
      this._touch(room);
      await this.repo.saveConvoyMeta(room.meta);
      await this.repo.setActiveTrip(user.userId, {
        groupId: room.groupId,
        role: user.userId === (room.meta.tripOwnerUserId || room.meta.createdByUserId) ? 'OWNER' : (user.userId === room.meta.tripHeadUserId ? 'HEAD' : 'PARTICIPANT'),
        status: room.meta.tripStatus || 'STARTED',
      });
      this._emit(room.groupId, 'RIDER_UPDATE', { rider: publicRider(rider), joined: !existing });
      this.emit('fleet');
      return this.snapshot(room);
    } finally {
      if (isNew) joining.delete(user.userId);
    }
  }

  /** Removes the rider from every active convoy they are in (except `except`). */
  async leaveAll(userId, { except } = {}) {
    for (const room of this.rooms.values()) {
      if (room.groupId !== except && room.riders.has(userId)) await this.leave(room.groupId, userId);
    }
    const dbMembership = await this.repo.findActiveMembership(userId);
    if (dbMembership && dbMembership.groupId !== except) await this.leave(dbMembership.groupId, userId);
  }

  async leave(groupId, userId) {
    // The single-active-trip lock is released only when it is for THIS convoy: leaving some other
    // (stale, ended or foreign) convoy must never unlock the ride the rider is on now.
    const releaseIfHere = async () => {
      const lock = await this.repo.getActiveTrip(userId).catch(() => null);
      if (lock && lock.groupId === groupId) await this.repo.releaseActiveTrip(userId);
    };
    const room = await this.getRoom(groupId, { required: false });
    // An ended convoy keeps its record as it was at the end (a late "leave" must not move leftAt);
    // a convoy the rider is not in is left untouched.
    if (!room || !ACTIVE_STATUSES.includes(room.meta.tripStatus) || !room.riders.has(userId)) {
      await this.repo.removeRider(groupId, userId);
      await releaseIfHere();
      return;
    }
    const rider = room.riders.get(userId);
    room.riders.delete(userId);
    room.dirty.delete(userId);
    if (room.meta.members?.[userId]) room.meta.members[userId].leftAt = now();
    await this.repo.removeRider(groupId, userId);
    await releaseIfHere();
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    if (rider) this._emit(groupId, 'RIDER_LEFT', { userId, name: rider.name });
    // 3.55 pillion seat: a rider who leaves takes no pillion along (the pillion is shown alone again
    // and picks another bike); a pillion who leaves frees the seat. Never throws into leave().
    if (rider) await this._pillionLeft(room, rider).catch((e) => this.log.warn('[convoys] pillion unlink failed', e.message));
    await this._cancelSeatChangesFor(room, userId).catch(() => {});
    // 3.55 safety review: since 3.55 any rider can hold LEAD. When that rider leaves, the ride must
    // not be left without a lead (incident/BEHIND notify lists, sweeper distress and the riders'
    // "who leads" all read role LEAD): the owner, if still riding, takes the front again. Same rule
    // as "PACK for the lead" in setRole(). Never throws into leave().
    if (rider && room.riders.size > 0 && this._roleOfRider(room, rider) === 'LEAD') {
      const ownerId = room.meta.createdByUserId;
      const anyLead = [...room.riders.values()].some((r) => this._roleOfRider(room, r) === 'LEAD');
      if (!anyLead && ownerId && room.riders.has(ownerId)) {
        await this._commitRoles(room, new Map([[ownerId, 'LEAD']]), { userId: 'SYSTEM', name: '' }, { target: ownerId })
          .catch((e) => this.log.warn('[convoys] lead hand-back failed', e.message));
      }
    }
    // v3.63 QA: the Trip owner left a live ride (joined another ride, account deleted, left from another phone):
    // the riders still on the road were stuck with nobody able to end, pause, let riders in or lead. The ride is
    // handed to the Trip head if riding, else the Lead, else the rider who joined first (never a browser guest).
    // v3.57.4 owner cover: the absent owner left for good; the cover simply stays the owner.
    if (room.meta.ownerAwayUserId && room.meta.ownerAwayUserId === userId) { room.meta.ownerAwayUserId = ''; room.meta.ownerCoverSince = 0; }
    if (rider && room.riders.size > 0 && userId === (room.meta.tripOwnerUserId || room.meta.createdByUserId)) {
      await this._handOverOwner(room).catch((e) => this.log.warn('[convoys] owner hand-over failed', e.message));
    }
    this.emit('fleet');
    if (room.riders.size === 0 && ACTIVE_STATUSES.includes(room.meta.tripStatus)) {
      await this.setTripStatus(groupId, 'ENDED', { system: true });
    }
  }

  /**
   * v3.57.4 owner cover. During a live ride, when the Trip owner has not been heard from for OWNER_AWAY_MS while
   * another app rider is online, that rider (Trip head, else the Lead, else the earliest joiner) looks after the ride:
   * they become the Trip owner for now (TRIP_OWNER_CHANGED with reason OWNER_UNREACHABLE), so the group can pause,
   * resume, let riders in and end the ride. The owner gets the ride back the moment their phone is heard again
   * (reason OWNER_BACK). The absent owner can never be removed by their cover (removeRider).
   * Called on telemetry; cheap (in memory), throttled per room; database writes only on a change.
   */
  _ownerWatch(room, fromUserId) {
    const m = room.meta;
    if (!['STARTED', 'PAUSED'].includes(m.tripStatus)) return;
    const t = now();
    if (m.ownerAwayUserId && m.ownerAwayUserId === fromUserId) {
      this._ownerBack(room).catch((e) => this.log.warn('[convoys] owner hand-back failed', e.message));
      return;
    }
    if (t - (room.ownerWatchAt || 0) < 60000) return;
    room.ownerWatchAt = t;
    if (m.ownerAwayUserId) return; // already covered
    const ownerId = m.tripOwnerUserId || m.createdByUserId;
    const owner = room.riders.get(ownerId);
    if (!owner || ownerId === fromUserId) return; // an owner who left is handled by leave()
    const last = Number(owner.lastSeenEpochMs) || 0;
    if (!last || t - last < OWNER_AWAY_MS) return;
    this._coverForOwner(room, ownerId, t).catch((e) => this.log.warn('[convoys] owner cover failed', e.message));
  }

  async _coverForOwner(room, ownerId, t) {
    const m = room.meta;
    if (room.ownerCoverBusy || m.ownerAwayUserId) return null;
    const online = [...room.riders.values()].filter((r) => r && r.isGuest !== true && r.userId !== ownerId
      && t - (Number(r.lastSeenEpochMs) || 0) < OWNER_COVER_SEEN_MS);
    if (!online.length) return null; // nobody reachable either (a dead zone for the whole group): nothing changes
    const joinedAt = (r) => Number((m.members && m.members[r.userId] && m.members[r.userId].joinedAt) || r.joinedAt || 0) || Number.MAX_SAFE_INTEGER;
    const pick = online.find((r) => r.userId === m.tripHeadUserId)
      || online.find((r) => this._roleOfRider(room, r) === 'LEAD')
      || [...online].sort((a, b) => joinedAt(a) - joinedAt(b))[0];
    room.ownerCoverBusy = true;
    try {
      m.ownerAwayUserId = ownerId;
      m.ownerCoverSince = t;
      m.tripOwnerUserId = pick.userId;
      this._touch(room);
      await this.repo.saveConvoyMeta(m);
      this._emit(room.groupId, 'TRIP_OWNER_CHANGED', { tripOwnerUserId: pick.userId, name: pick.name || '', previousOwnerUserId: ownerId, reason: 'OWNER_UNREACHABLE' });
      this.log.info?.(`[convoys] ${room.groupId}: owner unreachable, ride covered by another rider`);
      return pick.userId;
    } finally {
      room.ownerCoverBusy = false;
    }
  }

  /** The absent owner's phone is heard again: the ride goes back to them (if they are still in it). */
  async _ownerBack(room) {
    const m = room.meta;
    const ownerId = m.ownerAwayUserId;
    if (!ownerId || room.ownerCoverBusy) return false;
    room.ownerCoverBusy = true;
    try {
      const cover = m.tripOwnerUserId;
      m.ownerAwayUserId = '';
      m.ownerCoverSince = 0;
      if (!room.riders.has(ownerId) || !['STARTED', 'PAUSED'].includes(m.tripStatus)) { await this.repo.saveConvoyMeta(m); return false; }
      m.tripOwnerUserId = ownerId;
      this._touch(room);
      await this.repo.saveConvoyMeta(m);
      const owner = room.riders.get(ownerId);
      this._emit(room.groupId, 'TRIP_OWNER_CHANGED', { tripOwnerUserId: ownerId, name: (owner && owner.name) || '', previousOwnerUserId: cover, reason: 'OWNER_BACK' });
      return true;
    } finally {
      room.ownerCoverBusy = false;
    }
  }

  /** v3.63: picks and installs the next Trip owner of a live ride whose owner left (see leave()). */
  async _handOverOwner(room) {
    const m = room.meta;
    const app = [...room.riders.values()].filter((r) => r && r.isGuest !== true);
    if (!app.length) return null; // only browser guests left: they keep riding; nobody can manage (owner may rejoin)
    const joinedAt = (r) => Number((m.members && m.members[r.userId] && m.members[r.userId].joinedAt) || r.joinedAt || 0) || Number.MAX_SAFE_INTEGER;
    const pick = app.find((r) => r.userId === m.tripHeadUserId)
      || app.find((r) => this._roleOfRider(room, r) === 'LEAD')
      || [...app].sort((a, b) => joinedAt(a) - joinedAt(b))[0];
    const prevOwner = m.tripOwnerUserId || m.createdByUserId;
    m.tripOwnerUserId = pick.userId;
    if (!m.tripHeadUserId || m.tripHeadUserId === prevOwner || !room.riders.has(m.tripHeadUserId)) m.tripHeadUserId = pick.userId;
    this._touch(room);
    await this.repo.saveConvoyMeta(m);
    await this.repo.setActiveTrip(pick.userId, { groupId: room.groupId, role: 'OWNER', status: m.tripStatus || 'STARTED' }).catch(() => {});
    this._emit(room.groupId, 'TRIP_OWNER_CHANGED', { tripOwnerUserId: pick.userId, name: pick.name || '', previousOwnerUserId: prevOwner });
    const anyLead = [...room.riders.values()].some((r) => this._roleOfRider(room, r) === 'LEAD');
    if (!anyLead) {
      await this._commitRoles(room, new Map([[pick.userId, 'LEAD']]), { userId: 'SYSTEM', name: '' }, { target: pick.userId })
        .catch((e) => this.log.warn('[convoys] lead for new owner failed', e.message));
    }
    return pick.userId;
  }

  /**
   * v3.64 schedule (or clear) the planned start of a ride that has not started. Host or ride head only.
   * Members get TRIP_SCHEDULE. Starting stays a tap by the host (POST /convoys/:id/status STARTED).
   */
  async scheduleRide(groupId, byUser, scheduledAt) {
    const room = await this.getRoom(groupId);
    const m = room.meta;
    if (byUser.userId !== (m.tripOwnerUserId || m.createdByUserId) && byUser.userId !== m.tripHeadUserId) {
      throw new ConvoyError('Only the host or the ride head can schedule the ride.', 403, 'NOT_HOST');
    }
    if (m.tripStatus !== 'PLANNING') throw new ConvoyError('The ride has already started.', 409, 'ALREADY_STARTED');
    const clear = scheduledAt === null || scheduledAt === 0 || scheduledAt === '';
    const at = clear ? 0 : cleanScheduledAt(scheduledAt);
    if (!clear && !at) throw new ConvoyError('Pick a start time within the next 60 days.', 400, 'BAD_TIME');
    m.scheduledAt = at;
    this._touch(room);
    await this.repo.saveConvoyMeta(m);
    this._emit(groupId, 'TRIP_SCHEDULE', { scheduledAt: at });
    return { ok: true, scheduledAt: at };
  }

  async setTripStatus(groupId, status, { system = false, force = false } = {}) {
    if (!['PLANNING', 'STARTED', 'PAUSED', 'ENDED'].includes(status)) throw new ConvoyError('Invalid trip status.');
    const room = await this.getRoom(groupId);
    // v3.64 safety: a rider's SOS / crash alert still open means someone may be down. The host cannot end the ride
    // (that dissolved the group: nobody saw the alarm any more, and the alert stayed open in the database for ever).
    // Close the SOS first ("I am safe" / Resolve). Only the system (last rider left, stale ride) or a platform admin
    // ends it anyway; then each open alert is closed with resolveReason RIDE_ENDED and audited.
    const openAlerts = status === 'ENDED' && room.meta.tripStatus !== 'ENDED'
      ? [...room.alerts.values()].filter((a) => !a.resolved && EMERGENCY_OPEN.includes(statusOf(a))) : [];
    if (openAlerts.length && !system && !force) {
      const who = openAlerts[0].userName ? firstNameOfUser(openAlerts[0].userName) : 'A rider';
      throw new ConvoyError(`${who}'s SOS is still open. Make sure ${who === 'A rider' ? 'they are' : who + ' is'} safe and close the SOS before ending the ride.`, 409, 'OPEN_EMERGENCY');
    }
    if (room.meta.tripStatus === 'ENDED') {
      // An ended ride is final: a retried "end" (timeout, double tap) must not move its end time,
      // and a late pause/resume must never bring it back (its report, trips and reviews stand).
      if (this.rooms.get(groupId) === room) this.rooms.delete(groupId); // loaded only to answer this
      if (status === 'ENDED') return 'ENDED';
      throw new ConvoyError('This ride has ended.', 409, 'RIDE_ENDED');
    }
    // v3.64 lifecycle: PLANNING (planned / scheduled) -> STARTED <-> PAUSED -> ENDED. A repeat is a no-op
    // (double tap, retry); going back to planning or pausing a ride that has not started is refused.
    const from = room.meta.tripStatus || 'STARTED';
    if (status === from && status !== 'ENDED') return status;
    if (status !== 'ENDED' && !TRIP_MOVES[from]?.includes(status)) {
      const msg = from === 'PLANNING' ? 'Start the ride first.' : 'The ride has already started.';
      throw new ConvoyError(msg, 409, 'BAD_TRANSITION');
    }
    const tNow = now();
    if (status === 'STARTED' && from === 'PLANNING') {
      room.meta.startedAtEpochMs = tNow;
      if (room.meta.gathering && !room.meta.gathering.startedAt) room.meta.gathering = { ...room.meta.gathering, startedAt: tNow };
    }
    if (status === 'PAUSED') room.meta.pausedAt = tNow;
    if (from === 'PAUSED' && status !== 'PAUSED') {
      room.meta.pausedTotalMs = (Number(room.meta.pausedTotalMs) || 0) + Math.max(0, tNow - (Number(room.meta.pausedAt) || tNow));
      room.meta.pausedAt = 0;
    }
    room.meta.tripStatus = status;
    if (status === 'ENDED') {
      room.meta.endedAtEpochMs = now();
      // Durable, location-free record of who rode together (kept forever).
      room.meta.memberSummary = Object.values(room.meta.members || {});
      room.meta.riderCount = room.meta.memberSummary.length;
      // Pending swap and seat-change asks end with the ride.
      for (const x of (room.swaps || new Map()).values()) clearTimeout(x.timer);
      if (room.swaps) room.swaps.clear();
      delete room.meta.pendingSwaps;
      for (const x of (room.seatChanges || new Map()).values()) clearTimeout(x.timer);
      if (room.seatChanges) room.seatChanges.clear();
      delete room.meta.pendingSeatChanges;
    }
    this._touch(room);
    await this.flushRoom(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'TRIP_STATUS', { tripStatus: status, system, startedAtEpochMs: room.meta.startedAtEpochMs || 0, pausedAt: room.meta.pausedAt || 0, pausedTotalMs: room.meta.pausedTotalMs || 0 });
    if (status === 'STARTED' && from === 'PLANNING') {
      const owner = room.meta.members?.[room.meta.tripOwnerUserId || room.meta.createdByUserId] || {};
      const at = room.meta.start;
      this.emit('activity', groupId, { type: 'TRIP_STARTED', user: { userId: owner.userId || room.meta.createdByUserId, name: owner.name || room.meta.createdByUserName || '' }, name: room.meta.name, lat: at?.lat, lng: at?.lng, placeName: at?.name || room.meta.startLocationName || '' });
      const ownerId = room.meta.tripOwnerUserId || room.meta.createdByUserId;
      for (const uid of room.riders.keys()) {
        this.repo.setActiveTrip(uid, { groupId, role: uid === ownerId ? 'OWNER' : (uid === room.meta.tripHeadUserId ? 'HEAD' : 'PARTICIPANT'), status: 'STARTED' }).catch(() => {});
      }
    }
    if (status === 'ENDED') {
      this._emit(groupId, 'DISSOLVED', { reason: 'TRIP_ENDED' });
    }
    this.emit('fleet');
    if (status === 'ENDED') {
      await this.repo.releaseAllActiveTripsForGroup(groupId);
      // v3.64: alerts still open when the system / an admin ended the ride are closed, never left open for ever.
      for (const a of openAlerts) {
        const t = now();
        Object.assign(a, { status: 'RESOLVED', resolved: true, resolvedAt: t, resolvedBy: 'SYSTEM', resolveReason: 'RIDE_ENDED' });
        await this.repo.resolveAlert(groupId, a.alertId, 'SYSTEM', { status: 'RESOLVED', resolveReason: 'RIDE_ENDED', resolvedAt: t, lastUpdateAt: t })
          .catch((e) => this.log.warn('[convoys] ride-end alert close failed', e.message));
        this._audit({ kind: 'SOS_CLOSED_RIDE_END', actorId: 'SYSTEM', subjectId: a.userId, alertId: a.alertId, groupId, detail: force ? 'ADMIN_END' : 'SYSTEM_END' });
      }
      clearTimeout(room.persistTimer);
      this.rooms.delete(groupId);
      // 3.15: the safety network and discovery close everything of this room (no DB change).
      this.emit('roomEnded', groupId, room);
      // Medical info lives only as long as the ride.
      for (const a of room.alerts.values()) delete a.medical;
      await this.repo.stripAlertMedical(groupId).catch((e) => this.log.warn('[convoys] medical strip failed', e.message));
    }
    return status;
  }

  // ------------------------------------------------------------ telemetry
  /**
   * Applies a telemetry/status patch to one rider. Memory first, DB later.
   * Only TELEMETRY_FIELDS are read from the patch, each coerced to its type;
   * `trusted` (server code only) also allows the co-riding fields.
   */
  patchRider(room, userId, patch, { emit = true, trusted = false } = {}) {
    if (room.meta.tripStatus === 'ENDED') return null;
    const current = room.riders.get(userId);
    if (!current) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const clean = sanitizeTelemetry(patch);
    const next = { ...current, ...clean };
    if (!featurePolicy(room.meta.featurePolicy).groupFuelEnabled) next.fuelEstimate = null;
    if (trusted && patch) {
      if (patch.isCoRiding !== undefined) next.isCoRiding = !!patch.isCoRiding;
      if (patch.ridingWithUserId !== undefined && patch.ridingWithUserId !== null) next.ridingWithUserId = String(patch.ridingWithUserId).slice(0, 64);
    }
    // Round 10 offline link: a position forwarded by a bridge phone (src/mesh_bridge.js) carries the bridge's user id;
    // anything from the rider's own socket clears it (direct again).
    if (trusted && patch && patch.viaBridge) {
      next.viaBridge = String(patch.viaBridge).slice(0, 64);
      next.viaBridgeAt = now();
    } else if (next.viaBridge) {
      next.viaBridge = '';
      next.viaBridgeAt = 0;
    }
    const t = now();
    next.lastSeenEpochMs = t;
    if (clean.speedKmh !== undefined) {
      if (next.speedKmh > 20) next.fastSince = current.fastSince > 0 ? current.fastSince : t;
      else next.fastSince = 0;
    } else if (current.fastSince) {
      next.fastSince = current.fastSince;
    }
    room.riders.set(userId, next);
    room.dirty.add(userId);
    this._schedulePersist(room);
    if (clean.speedKmh !== undefined) {
      for (const a of room.alerts.values()) {
        if (a && !a.resolved && a.userId === userId && statusOf(a) === 'CHECKING' && (a.check?.votes || []).some((v) => v.vote === 'OK') && !(a.check?.vetoUntil > 0)) {
          this._maybeStartCheckVeto(room, a, t);
        }
      }
    }
    // v3.57.4: the Trip owner's phone unreachable for long (battery dead, crash, no coverage) must not leave the
    // riders unable to pause, regroup, let riders in or end the ride (_ownerWatch; at most once a minute per room).
    if (clean.lat !== undefined && !trusted) this._ownerWatch(room, userId);
    if (clean.lat !== undefined && clean.lng !== undefined) this.emit('telemetry', room.groupId, next);
    if (emit) this._emit(room.groupId, 'RIDER_UPDATE', { rider: publicRider(next) });
    return next;
  }

  _schedulePersist(room) {
    if (room.persistTimer) return;
    room.persistTimer = setTimeout(() => {
      room.persistTimer = null;
      // Two nodes: the room is written by a node that holds sockets of it (both may during a hand-back).
      if (this.mirror && !this.mirror.shouldPersist(room.groupId)) { room.dirty.clear(); return; }
      this.flushRoom(room).catch((e) => this.log.warn('[convoys] persist failed', e.message));
    }, this.persistIntervalMs);
    if (room.persistTimer.unref) room.persistTimer.unref();
  }

  /**
   * Writes the live state of a room: ONE room snapshot document with every rider (repo.saveRoomSnapshot)
   * instead of one write per rider; repo.listRiders lays it over the convoy_riders documents, which are
   * still written at once on join, leave and role changes. The convoy document is touched at most every
   * META_TOUCH_MS for telemetry alone (it only keeps the ride from looking stale).
   * `perRider`: also rewrite the changed riders' own documents (account deletion scrubs them).
   * A failed write keeps the riders dirty for the next round.
   */
  async flushRoom(room, { perRider = false } = {}) {
    const ids = [...room.dirty];
    room.dirty.clear();
    if (!ids.length) return;
    try {
      if (perRider || typeof this.repo.saveRoomSnapshot !== 'function') {
        await Promise.all(ids.map(async (userId) => {
          const rider = room.riders.get(userId);
          if (rider) await this.repo.upsertRider(room.groupId, rider);
        }));
      }
      if (typeof this.repo.saveRoomSnapshot === 'function') {
        await this.repo.saveRoomSnapshot(room.groupId, { riders: [...room.riders.values()], positionsAt: now() });
      }
    } catch (e) {
      for (const id of ids) if (room.riders.has(id)) room.dirty.add(id);
      if (this.rooms.get(room.groupId) === room) this._schedulePersist(room);
      throw e;
    }
    if (now() - (room.metaSavedAt || 0) >= META_TOUCH_MS) {
      room.metaSavedAt = now();
      this._touch(room);
      await this.repo.saveConvoyMeta(room.meta);
    }
  }

  async flushAll() {
    for (const room of this.rooms.values()) {
      clearTimeout(room.persistTimer); room.persistTimer = null;
      if (this.mirror && !this.mirror.shouldPersist(room.groupId)) continue;
      await this.flushRoom(room).catch(() => {});
    }
  }

  // ------------------------------------------------------ chat / alerts
  async sendMessage(groupId, user, { text, isQuickCard = false, cardType = 'CUSTOM', clientId = '', sentAt } = {}) {
    const room = await this.getRoom(groupId);
    const isMember = room.riders.has(user.userId);
    const isCreator = room.meta.createdByUserId === user.userId;
    const isAdmin = user.role === 'ADMIN' || user.role === 'MASTER_ADMIN';
    if (!isMember && !isCreator && !isAdmin) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    this._requireGroupRide(room);
    const clean = String(text || '').trim().slice(0, 500);
    if (!clean) throw new ConvoyError('Message text is required.');
    const t = now();
    const msg = {
      messageId: `MSG-${shortId(4)}`, senderId: user.userId, senderName: user.name, text: clean,
      timestamp: t, isQuickCard: !!isQuickCard, cardType: String(cardType || 'CUSTOM').slice(0, 24),
    };
    // Outbox (3.14): the phone's id for this message, and when it was written (it may have waited for signal).
    if (clientId) {
      msg.clientId = clientId;
      msg.sentAt = clampTime(sentAt, t - 6 * 3600000, t, t);
      // Sent before but not stored (database trouble): store that one now, never a second copy.
      const prev = room.unsaved && room.unsaved.size ? room.messages.find((m) => m.senderId === user.userId && m.clientId === clientId) : null;
      if (prev && room.unsaved.has(prev.messageId)) return this._retryUnsavedMessage(room, prev);
    }
    return this._postMessage(room, msg, { sender: user.userId });
  }

  /**
   * Stores a chat message, then tells the room and the peer gateway (durable: see _durable). `sender`: the
   * rider whose echo waits for the store and the peer. A failed store still reaches the room; the sender
   * gets no echo and no ACK (silent error), and the resend with the same clientId stores it again.
   */
  async _postMessage(room, msg, { sender = null } = {}) {
    room.messages.push(msg);
    if (room.messages.length > 500) room.messages.splice(0, room.messages.length - 500);
    let persisted = true;
    try { await this.repo.addMessage(room.groupId, msg); } catch (e) {
      persisted = false;
      this._setUnsaved(room, msg.messageId, true);
      this.log.warn('[convoys] message store failed', e.message);
    }
    await this._durable(room.groupId, 'MESSAGE', { message: msg }, { sender, persisted });
    if (!persisted) throw notStored();
    return msg;
  }

  /** A resent chat message (same rider, same clientId) whose first store failed: stored now, then echoed. */
  async _retryUnsavedMessage(room, msg) {
    try { await this.repo.addMessage(room.groupId, msg); } catch (e) {
      this.log.warn('[convoys] message store failed again', e.message);
      throw notStored();
    }
    this._setUnsaved(room, msg.messageId, false);
    if (this.mirror) this.mirror.replicate(room.groupId, { saved: [msg.messageId] });
    this.emit('echo', room.groupId, { type: 'MESSAGE', ts: now(), message: msg }, msg.senderId);
    return msg;
  }

  async requestWait(groupId, user) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    this._requireGroupRide(room);
    room.meta.waitRequests = { ...(room.meta.waitRequests || {}), [user.name]: now() };
    // Expire stale wait requests (>2 min) while we are here.
    for (const [k, v] of Object.entries(room.meta.waitRequests)) if (now() - v > 150000) delete room.meta.waitRequests[k];
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'WAIT_REQUESTS', { waitRequests: room.meta.waitRequests });
    // A system card in the chat (SYSTEM is not a rider, so it is posted directly; requestedBy lets
    // account deletion find it).
    return this._postMessage(room, {
      messageId: `MSG-${shortId(4)}`, senderId: 'SYSTEM', senderName: user.name, requestedBy: user.userId,
      text: WAIT_MESSAGE, timestamp: now(), isQuickCard: true, cardType: 'WAIT_2MIN',
    }).catch(() => null);
  }

  /**
   * Round 4 ride lock (src/ride_lock.js): the rider signed in on another phone with an e-mail code during this ride.
   * The rider stays in the ride (the new phone joins it); the group is told "<rider> switched phones" (system card +
   * RIDER_HANDOVER). Alerts are never touched: an open SOS stays open and visible to the group and contacts.
   * Returns true when the room was found and told.
   */
  async noteHandover(groupId, userId, name = '') {
    const room = await this.getRoom(groupId, { required: false });
    if (!room) return false;
    const rider = room.riders.get(userId);
    const who = String((rider && rider.name) || name || 'A rider').slice(0, 60);
    if (rider) { rider.handedOverAt = now(); room.dirty.add(userId); }
    this._emit(groupId, 'RIDER_HANDOVER', { userId, name: who });
    await this._postMessage(room, {
      messageId: `MSG-${shortId(4)}`, senderId: 'SYSTEM', senderName: who, requestedBy: userId,
      text: `${who} switched phones`, timestamp: now(), isQuickCard: true, cardType: 'PHONE_SWITCH',
    }).catch(() => null);
    return true;
  }

  /**
   * Raises an SOS. Idempotent per (rider, clientId): a phone that retries an SOS after a
   * dead zone (it never saw the echo) gets the existing alert back instead of a second one.
   * 3.14 extras (all optional, old apps send none): auto (raised by crash detection),
   * speedBeforeKmh, impactG, occurredAt. The rider's optional medical info is attached for the
   * group while the alert is open (a failed read never blocks the SOS).
   * Returns { alert, duplicate } (alert as stored, use publicAlert for the wire).
   */
  async raiseSos(groupId, user, msg = {}) {
    // The same SOS (same rider, same clientId) can arrive again while the first copy is still
    // being stored: a double press, the CRASH upgrade of a waiting SOS, a resend after a
    // reconnect. Later copies wait for the first and are answered as duplicates (one alert).
    const raw = msg && msg.clientId;
    const cid = raw === undefined || raw === null ? '' : String(raw).slice(0, 64);
    if (!cid) return this._raiseSosSerial(groupId, user, msg);
    const inflight = this.sosInFlight || (this.sosInFlight = new Map());
    const k = `${groupId}|${user.userId}|${cid}`;
    const first = inflight.get(k);
    if (first) {
      const r = await first;
      return { alert: r.alert, duplicate: true, persisted: r.persisted !== false };
    }
    const p = this._raiseSosSerial(groupId, user, msg);
    inflight.set(k, p);
    try { return await p; } finally { inflight.delete(k); }
  }

  /**
   * One SOS at a time per rider and room: a burst of presses (new clientIds, two phones, crash detection
   * plus a manual press) arriving together waits for the first to be stored, so the alert storm guard in
   * _raiseSos sees it and answers the rest as duplicates (one ALERT, one SMS round).
   */
  _raiseSosSerial(groupId, user, msg) {
    const chains = this.sosChain || (this.sosChain = new Map());
    const k = `${groupId}|${user.userId}`;
    const prev = chains.get(k) || Promise.resolve();
    const p = prev.catch(() => {}).then(() => this._raiseSos(groupId, user, msg));
    chains.set(k, p);
    p.catch(() => {}).finally(() => { if (chains.get(k) === p) chains.delete(k); });
    return p;
  }

  /** Track whether a rider's connected socket supports Calm Alerts (v3.58.2). */
  markCalmUser(groupId, userId, enabled) {
    const room = this.rooms.get(groupId);
    if (!room || !userId) return;
    if (!room.calmUsers) room.calmUsers = new Set();
    if (enabled) room.calmUsers.add(userId);
    else room.calmUsers.delete(userId); // rejoined from an app without Calm Alerts
  }

  /** v3.62: does this rider's connected app understand `cap`? Live sockets first (hub), then what the JOIN said. */
  _riderHasCap(room, userId, cap) {
    if (typeof this.userHasCap === 'function' && this.userHasCap(userId, cap)) return true;
    if (cap === 'calm1') return !!(room && room.calmUsers && room.calmUsers.has(userId));
    return false;
  }

  _clearCheckTimers(alertId) {
    const h = this._checkTimers.get(alertId);
    if (!h) return;
    if (h.deadline) clearTimeout(h.deadline);
    if (h.veto) clearTimeout(h.veto);
    if (h.closeVeto) clearTimeout(h.closeVeto);
    this._checkTimers.delete(alertId);
  }

  _timerEntry(alertId) {
    let h = this._checkTimers.get(alertId);
    if (!h) { h = { deadline: null, veto: null, closeVeto: null }; this._checkTimers.set(alertId, h); }
    return h;
  }

  /** v3.58.2 rule 3: nearest 1-2 riders with a fresh fix (< 15 s) within 350 m, or a BLE neighbour. */
  _checkCandidates(room, subjectUserId, lat, lng, t, msg = {}) {
    const subject = room.riders.get(subjectUserId);
    const bleSet = new Set(Array.isArray(msg.bleNeighborIds) ? msg.bleNeighborIds.map(String) : []);
    if (msg.viaBridge) bleSet.add(String(msg.viaBridge));
    if (subject?.viaBridge) bleSet.add(String(subject.viaBridge));
    for (const r of room.riders.values()) {
      if (r.viaBridge && r.viaBridge === subjectUserId) bleSet.add(r.userId);
    }
    const radiusM = Math.max(50, config.sosCheckRadiusM || 350);
    const out = [];
    const hasSubjectFix = Number.isFinite(lat) && Number.isFinite(lng) && !(lat === 0 && lng === 0);
    for (const r of room.riders.values()) {
      if (!r || !r.userId || r.userId === subjectUserId || r.isGuest === true) continue;
      // v3.62 (switches ON by default): only apps that announced 'calm1' (v3.58.2+) can answer SOS_CHECK_ASK. An older
      // app is never asked, so it can never hold the red alert for the riders who can see it.
      if (!this._riderHasCap(room, r.userId, 'calm1')) continue;
      const ageMs = t - (Number(r.lastSeenEpochMs) || 0);
      const freshFix = r.lastSeenEpochMs > 0 && ageMs >= 0 && ageMs < 15000;
      const hasRiderFix = Number.isFinite(r.lat) && Number.isFinite(r.lng) && !(r.lat === 0 && r.lng === 0) && !r.zoneHidden;
      const distM = hasSubjectFix && hasRiderFix ? Math.round(haversine(lat, lng, r.lat, r.lng)) : null;
      const near = freshFix && distM !== null && distM <= radiusM;
      const ble = bleSet.has(r.userId);
      if (!near && !ble) continue;
      out.push({ userId: r.userId, name: firstNameOf(r.name) || 'Rider', distM, ble, freshFix });
    }
    out.sort((a, b) => {
      const da = a.distM !== null ? a.distM : 999999;
      const db = b.distM !== null ? b.distM : 999999;
      if (da !== db) return da - db;
      return a.userId.localeCompare(b.userId);
    });
    return out.slice(0, 2);
  }

  /**
   * v3.62 pillion seats (NEEDS SAFETY REVIEW): the pillion seated on the subject's bike goes first in the peer check
   * (marked `pillion`). Not already a candidate (no fresh fix nearby, no BLE): added as `forced` only when `mayForce`
   * (the crash countdown runs) or another rider is asked anyway, so the alert never waits longer because of them.
   * Old apps without 'calm1' and guests are never asked. At most 2 asked, as before.
   */
  _pillionFirst(room, subjectUserId, list, mayForce) {
    const p = this._pillionOf(room, subjectUserId);
    if (!p || p.isGuest === true || !this._riderHasCap(room, p.userId, 'calm1')) return list;
    const inList = list.find((c) => c.userId === p.userId);
    if (inList) return [{ ...inList, pillion: true }, ...list.filter((c) => c.userId !== p.userId)].slice(0, 2);
    if (!mayForce && !list.length) return list;
    return [{ userId: p.userId, name: firstNameOf(p.name) || 'Rider', distM: null, ble: false, freshFix: false, pillion: true, forced: true }, ...list].slice(0, 2);
  }

  /** True if rider's live fix has stayed > 20 km/h for >= 3 s continuously. */
  _isRiderMovingSteady20(room, alert, t) {
    const r = room?.riders?.get(alert.userId);
    if (!r) return false;
    const age = t - (Number(r.lastSeenEpochMs) || 0);
    if (age < 0 || age > 15000) return false;
    if (!(Number(r.speedKmh) > 20)) return false;
    return !!(r.fastSince > 0 && t - r.fastSince >= 3000);
  }

  _scheduleDeadlineTimer(groupId, a, t = now()) {
    if (!a.check || !(a.check.deadlineAt > 0)) return;
    const h = this._timerEntry(a.alertId);
    if (h.deadline) clearTimeout(h.deadline);
    const delay = Math.max(10, a.check.deadlineAt - t);
    h.deadline = setTimeout(() => {
      h.deadline = null;
      this._onCheckDeadline(groupId, a.alertId).catch((e) => this.log.warn('[convoys] check deadline failed', e.message));
    }, delay);
    if (h.deadline.unref) h.deadline.unref();
  }

  async _onCheckDeadline(groupId, alertId) {
    const room = this.rooms.get(groupId);
    const a = room?.alerts.get(alertId);
    if (!a || a.resolved || statusOf(a) !== 'CHECKING') return;
    if (a.check?.vetoUntil && a.check.vetoUntil > now()) return; // veto timer owns resolution now
    const nextStatus = a.source === 'CRASH_AUTO' || a.auto ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED';
    await this._escalateCheckToRed(groupId, alertId, { by: 'SYSTEM', reason: 'DEADLINE', nextStatus });
  }

  _maybeStartCheckVeto(room, a, t = now()) {
    if (!a || a.resolved || statusOf(a) !== 'CHECKING' || !a.check) return false;
    if (a.check.vetoUntil > 0) return true;
    const okPeers = new Set((a.check.votes || []).filter((v) => v.vote === 'OK').map((v) => v.by));
    if (!okPeers.size) return false;
    const moving = this._isRiderMovingSteady20(room, a, t);
    if (!(okPeers.size >= 2 || (okPeers.size >= 1 && moving))) {
      a.check.rollUpRequired = true;
      return false;
    }
    const vetoMs = Math.max(1000, (config.sosVetoS || 10) * 1000);
    a.check.rollUpRequired = false;
    a.check.vetoUntil = t + vetoMs;
    const okVotes = (a.check.votes || []).filter((v) => v.vote === 'OK');
    const latestOk = okVotes[okVotes.length - 1];
    if (latestOk) {
      a.check.checkerId = latestOk.by;
      a.check.checkerName = latestOk.byName || firstNameOf(room.riders.get(latestOk.by)?.name) || 'Rider';
    }
    const h = this._timerEntry(a.alertId);
    if (h.deadline) { clearTimeout(h.deadline); h.deadline = null; }
    if (h.veto) clearTimeout(h.veto);
    h.veto = setTimeout(() => {
      h.veto = null;
      this._finishCheckVeto(room.groupId, a.alertId).catch((e) => this.log.warn('[convoys] check veto finish failed', e.message));
    }, vetoMs);
    if (h.veto.unref) h.veto.unref();
    this.repo.updateAlert(room.groupId, a.alertId, { check: a.check, lastUpdateAt: t }).catch(() => {});
    this.emitEmergencyUpdate(room.groupId, a.alertId);
    return true;
  }

  async _finishCheckVeto(groupId, alertId) {
    const room = this.rooms.get(groupId);
    const a = room?.alerts.get(alertId);
    if (!a || a.resolved || statusOf(a) !== 'CHECKING') return null;
    const t = now();
    const okPeers = new Set((a.check?.votes || []).filter((v) => v.vote === 'OK').map((v) => v.by));
    if (!(okPeers.size >= 2 || (okPeers.size >= 1 && this._isRiderMovingSteady20(room, a, t)))) {
      // Stopped moving / condition no longer met before veto closed: let deadline or red take over.
      a.check.vetoUntil = 0;
      const nextStatus = a.source === 'CRASH_AUTO' || a.auto ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED';
      return this._escalateCheckToRed(groupId, alertId, { by: 'SYSTEM', reason: 'DEADLINE', nextStatus });
    }
    this._clearCheckTimers(alertId);
    const checkerId = a.check?.checkerId || [...okPeers][0] || 'SYSTEM';
    return this.setEmergencyStatus(groupId, alertId, 'PEER_VERIFIED_SAFE', { by: checkerId });
  }

  async _escalateCheckToRed(groupId, alertId, { by = 'SYSTEM', reason = 'DEADLINE', nextStatus = 'ASSISTANCE_REQUESTED' } = {}) {
    const room = this.rooms.get(groupId);
    const a = room?.alerts.get(alertId);
    if (!a || a.resolved || statusOf(a) !== 'CHECKING') return null;
    // Mutate synchronously before awaits so simultaneous OK votes in the same ms lose cleanly to HELP/red.
    const t = now();
    this._clearCheckTimers(alertId);
    a.status = nextStatus;
    a.confirmedAt = t;
    a.lastUpdateAt = t;
    a.check = { ...(a.check || {}), vetoUntil: 0, escalatedReason: reason, escalatedBy: by, escalatedAt: t };
    await this.repo.updateAlert(groupId, alertId, {
      status: a.status, confirmedAt: a.confirmedAt, lastUpdateAt: a.lastUpdateAt, check: a.check,
    }).catch((e) => this.log.warn('[convoys] escalate save failed', e.message));
    const ownerDoc = await withTimeout(this.repo.findUserById(a.userId), 1000).catch(() => null);
    // v3.58.2 review: the Medical ID is not fetched again later for an alert that started in CHECKING.
    if (!a.medical) {
      const m = medicalOf(ownerDoc);
      if (m) { a.medical = m; this.repo.updateAlert(groupId, alertId, { medical: m }).catch(() => {}); }
    }
    this.emit('activity', groupId, { type: 'EMERGENCY_STATUS', alert: a });
    try {
      this.emit('emergency', groupId, a, 'RAISED', { owner: ownerInfo(ownerDoc) });
    } catch (e) { this.log.warn('[convoys] emergency raised hook failed', e.message); }
    this._lookupHospital(room, a);
    this._pushSos(room, a, 'RAISED');
    if (this.emergencyGateway && !a.clientSentSms && !a.serverDispatchedByGateway && typeof this.emergencyGateway.dispatchForSos === 'function') {
      this.emergencyGateway.dispatchForSos({ groupId, user: { userId: a.userId, name: a.userName }, alert: a }).catch(() => {});
    }
    this._emit(groupId, 'ALERT', { alert: publicAlert(a, { summary: this._summary(groupId, alertId) }), upgradedFromChecking: true });
    this.emitEmergencyUpdate(groupId, alertId);
    this.emit('fleet');
    return a;
  }

  _sendCheckAsks(room, alert) {
    if (!alert.check || !Array.isArray(alert.check.askedIds) || !alert.check.askedIds.length) return;
    const first = firstNameOf(alert.userName) || 'Rider';
    for (const uid of alert.check.askedIds) {
      const distM = alert.check.askedDistances ? alert.check.askedDistances[uid] : null;
      this.emit('userMessage', room.groupId, uid, {
        type: 'SOS_CHECK_ASK',
        alertId: alert.alertId,
        userId: alert.userId,
        userName: alert.userName || first,
        firstName: first,
        lat: alert.lat,
        lng: alert.lng,
        source: sourceOf(alert),
        speedKmh: alert.speedKmh ?? null,
        distM: distM ?? null,
        deadlineAt: alert.check.deadlineAt || 0,
        countdownEndsAt: alert.check.countdownEndsAt || 0,
        reason: alert.check.reason || 'CRASH_AUTO',
      });
    }
    this._pushCheckAsk(room, alert);
  }

  _pushCheckAsk(room, alert) {
    try {
      const push = this.push;
      const ids = alert.check?.askedIds || [];
      if (!push || typeof push.notifyUsers !== 'function' || !ids.length) return;
      const pushed = this._checkAskPushed || (this._checkAskPushed = new Set());
      pushed.add(alert.alertId);
      if (pushed.size > 5000) pushed.delete(pushed.values().next().value);
      const first = firstNameOf(alert.userName) || 'A rider';
      const ride = String((room.meta && room.meta.name) || 'your ride').slice(0, 60);
      push.notifyUsers(ids, {
        type: 'SOS_CHECK_ASK',
        title: `Can you see ${first}?`,
        body: `Possible fall in ${ride}. Tap if you see them.`,
        data: { groupId: room.groupId, alertId: alert.alertId, eventId: `SOS_CHECK:${alert.alertId}` },
        collapseKey: `sos_${alert.alertId}`,
        skipConnected: true,
        urgent: true,
      }).catch(() => {});
    } catch (e) { this.log.warn('[convoys] check push failed', e.message); }
  }

  async _raiseSos(groupId, user, msg = {}) {
    // msg.type is the socket message type ('SOS'), not the kind of SOS (alertType).
    const { lat, lng, type, alertType, clientId } = msg || {};
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const cid = clientId === undefined || clientId === null ? '' : String(clientId).slice(0, 64);
    // Medical info / owner settings are fetched next to the duplicate check (never one after the other).
    // v3.61: a profile slower than 1.5 s never holds the SOS back; its Medical ID is added when it lands (_lateMedical).
    const ownerLate = Promise.resolve().then(() => this.repo.findUserById(user.userId));
    ownerLate.catch(() => {});
    const ownerP = withTimeout(ownerLate, 1500).catch(() => null);
    if (cid) {
      for (const a of room.alerts.values()) {
        if (a.userId === user.userId && a.clientId === cid) {
          if (!a.resolved && statusOf(a) === 'CHECKING') {
            const forceRed = msg.confirmedLate === true || msg.immediateRed === true;
            const countdownEnd = msg.countdownEnded === true && !(a.check?.votes || []).some((v) => v.vote === 'OK') && !(a.check?.vetoUntil > now());
            if (forceRed || countdownEnd) {
              const nextSt = a.source === 'CRASH_AUTO' || a.auto ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED';
              await this._escalateCheckToRed(groupId, a.alertId, { by: user.userId, reason: forceRed ? 'OWNER_CONFIRM' : 'COUNTDOWN_END', nextStatus: nextSt });
            }
          }
          // Its first store failed: stored now (the sender is answered only once it is).
          const persisted = room.unsaved && room.unsaved.has(a.alertId) ? await this._retryUnsavedAlert(room, a) : true;
          return { alert: a, duplicate: true, persisted };
        }
      }
      // Already resolved and no longer in memory: still the same SOS, never a new one. Stored but open and
      // not in this room's memory (the gateway that took it went down before the peer heard of it): adopted.
      // A slow or failing database never holds back (or loses) an SOS: after the wait it is treated as new.
      const stored = await withTimeout(this.repo.findAlertByClientId(groupId, user.userId, cid), config.sosLookupWaitMs).catch(() => null);
      if (stored) return { alert: this._adoptStoredAlert(room, stripKey(stored), user.userId), duplicate: true, persisted: true };
    }
    const t = now();
    const kind = sosType(alertType || (type === 'SOS' ? '' : type));
    // Alert storm guard: a burst of presses from several phones/sockets with new clientIds never floods
    // the group (a second distinct SOS still goes out; the server SMS gateway texts once per minute).
    let recent = 0, latest = null;
    for (const a of room.alerts.values()) {
      if (a.userId === user.userId && !a.resolved && a.alertType === kind && t - (Number(a.timestamp) || 0) < SOS_DEDUPE_MS) {
        recent++;
        if (!latest || (a.timestamp || 0) >= (latest.timestamp || 0)) latest = a;
      }
    }
    if (latest && recent >= SOS_STORM_MAX) return { alert: latest, duplicate: true };
    const details = {};
    const speed = boundedNumber(msg.speedBeforeKmh, 0, 300);
    if (speed !== null) details.speedBeforeKmh = speed;
    const impact = boundedNumber(msg.impactG, 0, 50);
    if (impact !== null) details.impactG = impact;
    // 3.15: where it came from (old apps send nothing: crash alerts read as CRASH_AUTO, the rest MANUAL).
    const src = typeof msg.source === 'string' && EMERGENCY_SOURCES.has(msg.source) && !['MEMBER_REPORT', 'NEARBY_REPORT'].includes(msg.source)
      ? msg.source : (msg.auto === true ? 'CRASH_AUTO' : 'MANUAL');
    const auto = msg.auto === true || src === 'CRASH_AUTO';
    const latC = clampLat(lat);
    const lngC = clampLng(lng);

    // v3.58.2 Calm Alerts rules 1, 2, 3, 8:
    const queuedForMs = boundedNumber(msg.queuedForMs, 0, 24 * 3600000) ?? 0;
    const movedSinceM = boundedNumber(msg.movedSinceM, 0, 1000000) ?? 0;
    const confirmedLate = msg.confirmedLate === true;
    const immediateRed = msg.immediateRed === true;
    const isLateSos = queuedForMs > (config.sosLateQueuedMs ?? 30000) && movedSinceM > (config.sosLateMovedM ?? 250);
    // v3.58.2 review: admin switches (feature_flags.js, default off until the field QA passes).
    const flagOn = (id) => !this.featureFlags || this.featureFlags.isOn(id);
    const calmOn = flagOn('calmAlerts');
    const askPeers = calmOn && flagOn('peerCheck');
    const eligibleForChecking = !confirmedLate && !immediateRed && (src === 'CRASH_AUTO' || (isLateSos && calmOn && flagOn('lateSosPrompt')));
    let candidates = eligibleForChecking && askPeers ? this._checkCandidates(room, user.userId, latC, lngC, t, msg) : [];
    // v3.58.2 review: the phone now sends a crash alarm when its 30 s countdown STARTS. With nobody to ask
    // (or Calm Alerts switched off) it must still wait for the countdown, exactly like before Calm Alerts:
    // never red before the rider could tap "I'm OK". It turns red at the countdown end (no extra wait).
    const countdownHold = src === 'CRASH_AUTO' && !confirmedLate && !immediateRed
      && Number.isFinite(Number(msg.countdownEndsAt)) && Number(msg.countdownEndsAt) > t + 1000;
    // v3.62 pillion seats (owner, 6 Dec 2026; NEEDS SAFETY REVIEW, switch pillionPeerCheck): a crash detected on the
    // rider's phone asks the pillion seated on that bike first. Never adds time: a pillion asked only because they are
    // the pillion (`forced`, no fresh fix nearby) is added only while the crash countdown already runs or another
    // rider is asked anyway, and never brings the 15 s extra wait (extraMs counts real candidates only).
    if (src === 'CRASH_AUTO' && eligibleForChecking && askPeers && flagOn('pillionPeerCheck')) {
      candidates = this._pillionFirst(room, user.userId, candidates, countdownHold);
    }
    const realAsked = candidates.filter((c) => !c.forced).length;
    const enterChecking = (eligibleForChecking && realAsked > 0) || countdownHold;

    let checkData = null;
    if (enterChecking) {
      const countdownEndsAt = src === 'CRASH_AUTO' && Number.isFinite(Number(msg.countdownEndsAt)) && Number(msg.countdownEndsAt) > t
        ? clampTime(msg.countdownEndsAt, t, t + 60000, t)
        : 0;
      // Extra time only when somebody was asked; a countdown hold with nobody asked ends at the countdown.
      const extraMs = realAsked ? Math.max(1000, (config.sosCheckExtraS ?? 15) * 1000) : 0;
      const deadlineAt = (countdownEndsAt > t ? countdownEndsAt : t) + extraMs;
      checkData = {
        askedIds: candidates.map((c) => c.userId),
        askedNames: Object.fromEntries(candidates.map((c) => [c.userId, c.name])),
        askedDistances: Object.fromEntries(candidates.map((c) => [c.userId, c.distM])),
        votes: [],
        deadlineAt,
        vetoUntil: 0,
        countdownEndsAt,
        checkerId: '',
        checkerName: '',
        rollUpRequired: false,
        reason: isLateSos && src !== 'CRASH_AUTO' ? 'LATE_SOS' : (candidates.length ? 'CRASH_AUTO' : 'COUNTDOWN'),
        ownerHasCalm: room.calmUsers ? room.calmUsers.has(user.userId) : false,
        createdAt: t,
      };
    }

    const alert = {
      alertId: `SOS-${crypto.randomUUID()}`, userId: user.userId, userName: user.name,
      lat: latC, lng: lngC, alertType: kind, timestamp: t, resolved: false,
      ...(cid ? { clientId: cid } : {}),
      // The phone already texted its contacts: the server SMS gateway does not text them again.
      ...(msg.clientSentSms === true || msg.clientDispatched === true ? { clientSentSms: true } : {}),
      auto,
      details,
      ...(queuedForMs > 0 ? { queuedForMs } : {}),
      ...(movedSinceM > 0 ? { movedSinceM } : {}),
      ...(confirmedLate ? { confirmedLate: true } : {}),
      ...(checkData ? { check: checkData } : { check: { ownerHasCalm: room.calmUsers ? room.calmUsers.has(user.userId) : false } }),
      occurredAt: clampTime(msg.occurredAt, t - 6 * 3600000, t + 60000, t),
      responders: {},
      ...this._emergencyFields(room, {
        lat: latC, lng: lngC, msg, source: src, alertType: kind, t,
        ...(enterChecking ? { status: 'CHECKING' } : {}),
      }),
    };
    if (enterChecking) this._scheduleDeadlineTimer(room.groupId, alert, t);
    // Round 10 rescue beacon: the 16-bit id the phone's locator sound / BLE carries (src/rescue_beacon.js).
    alert.rescueId = rescueIdFor({ msgRescueId: msg.rescueId, clientId: cid, alertId: alert.alertId });
    const ownerDoc = await ownerP;
    // v3.62 part D (item 30): from the profile already fetched above (no new lookup, no new wait). Note only.
    try {
      const n = recentSelfCancels(ownerDoc, t);
      if (n >= SOS_FREQUENT_CANCELS && !auto && src !== 'CRASH_AUTO') alert.frequentFalseAlarms = n;
    } catch { /* a note never stops an SOS */ }
    await this._storeAlert(room, alert, ownerDoc, { sender: user.userId });
    if (!ownerDoc && !enterChecking) this._lateMedical(room.groupId, alert.alertId, ownerLate);
    if (alert.frequentFalseAlarms) this._sendFalseAlarmNote(room, alert);
    return { alert, duplicate: false, persisted: !(room.unsaved && room.unsaved.has(alert.alertId)) };
  }

  /**
   * v3.61: the rider's profile answered after the SOS went out (slower than 1.5 s): the Medical ID is added to the
   * still-open alert, stored, and the room gets the same ALERT again (same alertId: the app updates it in place, no
   * second alarm). Waits at most SOS_MEDICAL_LATE_MS. Never throws.
   */
  _lateMedical(groupId, alertId, ownerLate) {
    withTimeout(ownerLate, config.sosMedicalLateMs)
      .then(async (doc) => {
        const m = medicalOf(doc);
        if (!m) return;
        const room = this.rooms.get(groupId);
        const a = room?.alerts.get(alertId);
        if (!a || a.resolved || a.medical) return;
        a.medical = m;
        await this.repo.updateAlert(groupId, alertId, { medical: m }).catch((e) => this.log.warn('[convoys] late medical save failed', e.message));
        if (a.resolved) return;
        const full = { type: 'ALERT', ts: now(), alert: publicAlert(a, { summary: this._summary(groupId, alertId) }) };
        this.emit('event', groupId, full, { exceptUser: a.userId });
        if (this.mirror) this.mirror.local(groupId, full);
      })
      .catch(() => {});
  }

  /**
   * v3.62 part D (item 30): the "frequent false alarms" note goes to the Lead(s) only (SOS_NOTE on their sockets), after
   * the ALERT went out to everyone. Never to the rider themself or the pack; old apps ignore the type. Never throws.
   */
  _sendFalseAlarmNote(room, a) {
    try {
      const n = Number(a.frequentFalseAlarms) || 0;
      if (n <= 0 || a.resolved) return;
      const payload = { type: 'SOS_NOTE', alertId: a.alertId, userId: a.userId, frequentFalseAlarms: n, ts: now() };
      for (const id of room.riders.keys()) {
        if (!id || id === a.userId || !this.isLead(room, { userId: id })) continue;
        this.emit('echo', room.groupId, payload, id);
      }
    } catch (e) { this.log.warn('[convoys] false alarm note failed', e.message); }
  }

  /**
   * v3.61: push the SOS (or its close) to riders of this ride with no live socket (app closed or killed). Riders on a
   * socket here or on the peer node already got the ALERT. Text only: first name and ride name, never a position or
   * medical info. Not awaited; never throws.
   */
  _pushSos(room, a, kind) {
    try {
      const push = this.push;
      if (!push || typeof push.notifyUsers !== 'function' || !room || !a) return;
      const ids = [...room.riders.keys()].filter((id) => id && id !== a.userId);
      if (!ids.length) return;
      // v3.62 security: these pushes skip every push throttle, so one rider raising and closing SOS over and over could
      // flood the group's phones. At most SOS_PUSH_MAX per rider per 10 min go by push; the SOS itself (sockets, texts,
      // contacts) is never limited. A close is pushed only when its SOS was.
      const t = now();
      const book = this._sosPushAt || (this._sosPushAt = new Map());
      const sent = this._sosPushed || (this._sosPushed = new Set());
      if (kind === 'RAISED') {
        const list = (book.get(a.userId) || []).filter((x) => t - x < 10 * 60000);
        if (list.length >= SOS_PUSH_MAX) {
          book.set(a.userId, list);
          const capped = this._sosCapped || (this._sosCapped = new Set());
          capped.add(a.alertId); if (capped.size > 5000) capped.delete(capped.values().next().value);
          return;
        }
        list.push(t); book.set(a.userId, list);
        sent.add(a.alertId);
        if (sent.size > 5000) sent.delete(sent.values().next().value);
        if (book.size > 5000) book.delete(book.keys().next().value);
      } else if (this._sosCapped && this._sosCapped.delete(a.alertId)) {
        return; // its SOS was not pushed (cap): no close either
      } else if (!sent.delete(a.alertId)) {
        // v3.62b: raised on the OTHER node (two-node pair) -> no local record. The close is still pushed so the alarm
        // notification is replaced, under its own cap (one rider cannot flood the group with closes either).
        const ck = `close:${a.userId}`;
        const list = (book.get(ck) || []).filter((x) => t - x < 10 * 60000);
        if (list.length >= SOS_PUSH_MAX || t - (Number(a.timestamp) || 0) > 6 * 3600000) { book.set(ck, list); return; }
        list.push(t); book.set(ck, list);
      }
      const first = String(a.userName || 'A rider').trim().split(/\s+/)[0] || 'A rider';
      const ride = String((room.meta && room.meta.name) || 'your ride').slice(0, 60);
      const crash = a.alertType === 'CRASH' || a.auto === true;
      const raised = kind === 'RAISED';
      const st = statusOf(a);
      const clearOnly = !raised && (st === 'PEER_VERIFIED_SAFE' || (this._checkAskPushed && this._checkAskPushed.delete(a.alertId))) && !sent.has(a.alertId);
      const clearIds = clearOnly && a.check?.askedIds?.length ? a.check.askedIds.filter((id) => id && id !== a.userId) : ids;
      const pushData = { groupId: room.groupId, alertId: a.alertId, eventId: `SOS:${a.alertId}:${raised ? 'R' : 'C'}` };
      if (clearOnly) pushData.eventId = `SOS:${a.alertId}:K`;
      push.notifyUsers(clearOnly ? clearIds : ids, {
        type: raised ? 'GROUP_SOS' : (clearOnly ? 'SOS_CLEAR' : 'GROUP_SOS_RESOLVED'),
        title: raised ? (crash ? `Crash alert: ${first}` : `SOS: ${first} needs help`) : (clearOnly ? `${first} is OK` : `${first}'s SOS is closed`),
        body: raised ? `${ride}. Open CoRoute to see where and help.` : (clearOnly ? `False alarm in ${ride}. Ride on.` : `${ride}. No help needed now.`),
        // v3.64: a stable id per alert and kind, so both gateway nodes never push the same SOS twice (push de-dup).
        data: pushData,
        collapseKey: `sos_${a.alertId}`,
        skipConnected: true,
        urgent: true,
      }).catch(() => {});
    } catch (e) { this.log.warn('[convoys] sos push failed', e.message); }
  }

  /** Stores again an alert whose first store failed (a resend with its clientId). True once it is stored. */
  async _retryUnsavedAlert(room, a) {
    // Its first write is still running (slow database): wait for that one instead of writing a second row.
    const inflight = this.pendingAlertStores && this.pendingAlertStores.get(a.alertId);
    if (inflight) {
      try { await inflight; this._setUnsaved(room, a.alertId, false); return true; } catch { /* failed: written again below */ }
    }
    try {
      const there = a.clientId ? await this.repo.findAlertByClientId(room.groupId, a.userId, a.clientId) : null;
      if (!there) await this.repo.addAlert(room.groupId, a);
    } catch (e) {
      this.log.warn('[convoys] alert store failed again', e.message);
      return false;
    }
    this._setUnsaved(room, a.alertId, false);
    if (this.mirror) this.mirror.replicate(room.groupId, { saved: [a.alertId] });
    return true;
  }

  /** An open alert found in the database but not in this room's memory joins the room (everyone hears it). */
  _adoptStoredAlert(room, a, senderId) {
    if (a.resolved || room.alerts.has(a.alertId) || this.rooms.get(room.groupId) !== room) return room.alerts.get(a.alertId) || a;
    room.alerts.set(a.alertId, a);
    this._indexLiveLink(room.groupId, a);
    const full = { type: 'ALERT', ts: now(), alert: publicAlert(a, { summary: this._summary(room.groupId, a.alertId) }) };
    this.emit('event', room.groupId, full, { exceptUser: senderId });
    if (this.mirror) this.mirror.local(room.groupId, full);
    this.emit('fleet');
    this.emit('roomLoaded', room.groupId); // the safety network gives it its incident back
    return a;
  }

  /** The 3.15 EmergencyEvent fields of a new alert. */
  _emergencyFields(room, { lat, lng, msg = {}, source, alertType, t, status }) {
    const out = {
      status: status || (source === 'CRASH_AUTO' ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED'),
      source,
      severity: severityOf(alertType, source),
      confirmedAt: t,
      lastUpdateAt: t,
      routeIndex: routeIndexOf(room.meta, lat, lng),
    };
    const heading = boundedNumber(msg.heading, -100000, 100000);
    if (heading !== null) out.heading = Math.round((((heading % 360) + 360) % 360) * 10) / 10;
    const sp = boundedNumber(msg.speedKmh, 0, 300);
    if (sp !== null) out.speedKmh = sp;
    const acc = boundedNumber(msg.accuracyM, 0, 5000);
    if (acc !== null) out.accuracyM = Math.round(acc);
    return out;
  }

  /**
   * Stores a new alert, tells the room (ALERT, never throttled, before any network work) and hands
   * it to the safety network ('emergency' RAISED, not awaited). `ownerDoc`: the subject's users doc
   * (medical info for the group; assistance settings and false alarm history for the network).
   */
  async _storeAlert(room, alert, ownerDoc, { sender = null } = {}) {
    const medical = medicalOf(ownerDoc);
    if (medical) alert.medical = medical;
    room.alerts.set(alert.alertId, alert);
    // Round 8: "SOS pending delivery" to the twin first (lane 0, before the database write and the fan-out). If this
    // node dies before the ALERT reaches the room, the twin finishes the delivery (src/mirror.js sosPending / drain).
    if (this.mirror && typeof this.mirror.sosPending === 'function') { try { this.mirror.sosPending(room.groupId, alert); } catch (e) { this.log.warn('[convoys] sos pending replicate failed', e.message); } }
    // Stored first. A failed store is logged and the alert still goes out (safety first); the sender gets
    // no echo, so the phone resends with the same clientId and the store is tried again.
    // A slow store never delays the fan-out past SOS_STORE_WAIT_MS: the alert goes out as unsaved and is marked
    // saved when the late write lands (a resend with the same clientId retries a failed one).
    let persisted = true;
    const store = Promise.resolve().then(() => this.repo.addAlert(room.groupId, alert));
    let waitTimer;
    const outcome = await Promise.race([
      store.then(() => 'ok', (e) => { this.log.warn('[convoys] alert store failed', e && e.message); return 'fail'; }),
      new Promise((resolve) => { waitTimer = setTimeout(() => resolve('slow'), config.sosStoreWaitMs); if (waitTimer.unref) waitTimer.unref(); }),
    ]).finally(() => clearTimeout(waitTimer));
    if (outcome !== 'ok') {
      persisted = false;
      this._setUnsaved(room, alert.alertId, true);
      if (outcome === 'slow') {
        this.log.warn('[convoys] alert store slow, sent first');
        const pending = this.pendingAlertStores || (this.pendingAlertStores = new Map());
        pending.set(alert.alertId, store);
        store.catch(() => {}).finally(() => { if (pending.get(alert.alertId) === store) pending.delete(alert.alertId); });
        store.then(() => {
          if (room.unsaved && room.unsaved.has(alert.alertId)) {
            this._setUnsaved(room, alert.alertId, false);
            if (this.mirror && typeof this.mirror.replicate === 'function') this.mirror.replicate(room.groupId, { saved: [alert.alertId] });
          }
        }, () => {});
      }
    }
    const isChecking = statusOf(alert) === 'CHECKING';
    const delivered = this._durable(room.groupId, 'ALERT', { alert: publicAlert(alert, { summary: this._summary(room.groupId, alert.alertId) }) }, { sender, persisted });
    this.emit('fleet');
    if (isChecking) {
      try {
        this.emit('emergency', room.groupId, alert, 'CHECKING', { owner: ownerInfo(ownerDoc) });
      } catch (e) { this.log.warn('[convoys] emergency checking hook failed', e.message); }
      this._sendCheckAsks(room, alert);
      this.emitEmergencyUpdate(room.groupId, alert.alertId);
      await delivered;
      return alert;
    }
    try {
      this.emit('emergency', room.groupId, alert, 'RAISED', { owner: ownerInfo(ownerDoc) });
    } catch (e) { this.log.warn('[convoys] emergency hook failed', e.message); }
    this._lookupHospital(room, alert);
    this._pushSos(room, alert, 'RAISED');
    await delivered;
    return alert;
  }

  /**
   * 3.16: nearest hospital for the incident sheet. Runs after the ALERT went out and is never awaited:
   * one lookup per alert (memory flag), only for HIGH / CRITICAL alerts, only when the polite OSM queue
   * is short. On success the alert gets `nearestHospital` (stored) and the room an EMERGENCY_UPDATE.
   */
  _lookupHospital(room, alert) {
    if (alert.hospitalTried || alert.nearestHospital) return;
    alert.hospitalTried = true;
    if (!this.geo || typeof this.geo.nearestHospital !== 'function') return;
    if (!['HIGH', 'CRITICAL'].includes(alert.severity || severityOf(alert.alertType, sourceOf(alert)))) return;
    if (typeof this.geo.queueWaitMs === 'function' && this.geo.queueWaitMs() >= config.hospitalMaxWaitMs) return;
    if (!(alert.lat || alert.lng)) return;
    const gid = room.groupId, alertId = alert.alertId;
    Promise.resolve()
      .then(() => this.geo.nearestHospital(alert.lat, alert.lng))
      .then(async (h) => {
        if (!h || !h.name) return;
        const cur = this.rooms.get(gid)?.alerts.get(alertId);
        if (!cur || cur.resolved) return;
        cur.nearestHospital = { name: String(h.name).slice(0, 80), lat: h.lat, lng: h.lng, distanceM: Math.round(h.distanceM) };
        await this.repo.updateAlert(gid, alertId, { nearestHospital: cur.nearestHospital }).catch(() => {});
        this.emitEmergencyUpdate(gid, alertId);
      })
      .catch((e) => this.log.warn('[convoys] hospital lookup failed', e.message));
  }

  /**
   * Closes or cancels an SOS. `reason` (3.15): RESOLVED (default), FALSE_ALARM, CANCELLED.
   * Any member or an admin resolves; FALSE_ALARM / CANCELLED count only from the owner (the
   * subject) or an admin, otherwise it is RESOLVED. The owner's cancel within
   * EMERGENCY_CANCEL_GRACE_S while nobody outside the group was asked is CANCELLED, later FALSE_ALARM.
   */
  async resolveSos(groupId, user, alertId, reason = 'RESOLVED', { calm = true } = {}) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId) && user.role !== 'MASTER_ADMIN') throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const a = room.alerts.get(alertId);
    if (!a || a.resolved) {
      if (a) {
        delete a.medical;
        // A repeated resolve (the phone saw no echo): stored again, then echoed.
        let persisted = true;
        try { await this.repo.resolveAlert(groupId, alertId, user.userId); } catch (e) { persisted = false; this.log.warn('[convoys] resolve failed', e.message); }
        if (persisted) this._setUnsaved(room, `res:${alertId}`, false);
        await this._durable(groupId, 'ALERT_RESOLVED', { alertId, by: user.userId, status: statusOf(a) }, { sender: user.userId, persisted });
        this.emit('fleet');
        return true;
      }
      // If alert is not in memory, ensure it actually exists in persistent storage before emitting resolution
      const exists = await this.repo.resolveAlert(groupId, alertId, user.userId);
      if (exists) {
        this._emit(groupId, 'ALERT_RESOLVED', { alertId, by: user.userId, status: 'RESOLVED' });
        this.emit('fleet');
        return true;
      }
      return false;
    }
    const r = typeof reason === 'string' && RESOLVE_REASONS.has(reason.toUpperCase()) ? reason.toUpperCase() : 'RESOLVED';
    const owner = a.userId === user.userId;
    const t = now();
    let next = 'RESOLVED';
    if (owner) {
      this._clearCheckTimers(alertId);
      a.pendingClose = null;
      if (r !== 'RESOLVED') {
        const notified = this.network ? this.network.notifiedCount(groupId, alertId) : 0;
        const within = statusOf(a) === 'CHECKING' || t - (a.confirmedAt || a.timestamp || 0) <= config.emergencyCancelGraceS * 1000;
        next = r === 'PEER_VERIFIED_SAFE' ? 'PEER_VERIFIED_SAFE' : (within && notified === 0 ? 'CANCELLED' : 'FALSE_ALARM');
      }
      const closed = await this.setEmergencyStatus(groupId, alertId, next, { by: user.userId });
      // v3.62 part D (item 30): the rider's own cancel of a button SOS is counted (crash detection and peer checks
      // are not the rider's doing). Not awaited; separate from falseAlarmAt, so no help is ever limited by it.
      if (closed && (next === 'CANCELLED' || next === 'FALSE_ALARM') && !a.auto && sourceOf(a) !== 'CRASH_AUTO' && !a.reportedBy) {
        Promise.resolve().then(() => this.repo.addSosSelfCancel(user.userId, t)).catch(() => {});
      }
      return true;
    }
    // v3.58.2 review: while CHECKING, a non-owner "handled" is an OK vote, so the rule-5 guard (2 riders, or a
    // moving rider, plus the 10 s veto) decides; nobody closes a stopped rider's check alone. Admin excepted.
    if (statusOf(a) === 'CHECKING' && user.role !== 'MASTER_ADMIN') {
      const res = await this.checkVote(groupId, user, alertId, 'OK');
      return res && res.ignored ? false : true;
    }
    // v3.58.2 Calm Alerts rule 7 + round 3 owner decision: non-owner SOS_RESOLVE requires presence
    // (< 100 m fresh fix), WITH_THEM, Lead, or MASTER_ADMIN for every build when guardedClose is on.
    const isAdmin = user.role === 'MASTER_ADMIN';
    const isLead = this.isLead(room, user);
    const hasWithThem = a.responders && a.responders[user.userId]?.kind === 'WITH_THEM';
    const caller = room.riders.get(user.userId);
    const ageMs = caller ? t - (Number(caller.lastSeenEpochMs) || 0) : Infinity;
    const freshFix = !!(caller && caller.lastSeenEpochMs > 0 && ageMs >= 0 && ageMs < 15000
      && Number.isFinite(caller.lat) && Number.isFinite(caller.lng) && !(caller.lat === 0 && caller.lng === 0) && !caller.zoneHidden);
    const nearAlert = freshFix && (a.lat !== 0 || a.lng !== 0)
      && haversine(caller.lat, caller.lng, a.lat, a.lng) <= (config.sosClosePresenceM ?? 100);
    const guardOn = !this.featureFlags || this.featureFlags.isOn('guardedClose');
    if (guardOn && !(isAdmin || isLead || hasWithThem || nearAlert)) {
      throw new ConvoyError('Only a rider with them, nearby (< 100 m), the Lead, or an admin can close this SOS.', 403, 'CLOSE_NEEDS_PRESENCE');
    }
    if (isAdmin && r !== 'RESOLVED') next = r === 'PEER_VERIFIED_SAFE' ? 'PEER_VERIFIED_SAFE' : 'FALSE_ALARM';
    const ownerHasCalm = !!(a.check?.ownerHasCalm || room.calmUsers?.has(a.userId));
    if (ownerHasCalm) {
      const vetoMs = Math.max(1000, (config.sosVetoS || 10) * 1000);
      a.pendingClose = { by: user.userId, byName: firstNameOf(user.name) || 'Rider', targetStatus: next, vetoUntil: t + vetoMs };
      a.check = { ...(a.check || {}), vetoUntil: a.pendingClose.vetoUntil, checkerId: user.userId, checkerName: a.pendingClose.byName };
      const h = this._timerEntry(alertId);
      if (h.closeVeto) clearTimeout(h.closeVeto);
      h.closeVeto = setTimeout(() => {
        h.closeVeto = null;
        const curRoom = this.rooms.get(groupId);
        const curA = curRoom?.alerts.get(alertId);
        if (!curA || curA.resolved || !curA.pendingClose) return;
        const target = curA.pendingClose.targetStatus || 'RESOLVED';
        const byId = curA.pendingClose.by || user.userId;
        curA.pendingClose = null;
        this._clearCheckTimers(alertId);
        this.setEmergencyStatus(groupId, alertId, target, { by: byId }).catch(() => {});
      }, vetoMs);
      if (h.closeVeto.unref) h.closeVeto.unref();
      this.emit('userMessage', groupId, a.userId, {
        type: 'SOS_ASK_OK',
        alertId: a.alertId,
        byUserId: user.userId,
        byName: a.pendingClose.byName,
        vetoUntil: a.pendingClose.vetoUntil,
        closing: true,
        ts: t,
      });
      this.emitEmergencyUpdate(groupId, alertId);
      return { ok: true, pendingVeto: true, vetoUntil: a.pendingClose.vetoUntil };
    }
    this._clearCheckTimers(alertId);
    await this.setEmergencyStatus(groupId, alertId, next, { by: user.userId });
    return true;
  }

  /** v3.58.2 Calm Alerts rules 4 & 5: peer vote during CHECKING ('OK' | 'HELP' | 'NOT_IN_SIGHT'). */
  async checkVote(groupId, user, alertId, vote) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const v = typeof vote === 'string' ? vote.trim().toUpperCase() : '';
    if (!CHECK_VOTES.has(v)) throw new ConvoyError('Vote must be OK, HELP or NOT_IN_SIGHT.', 400, 'BAD_VOTE');
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a || a.resolved || statusOf(a) !== 'CHECKING') {
      return { ok: false, ignored: true, status: a ? statusOf(a) : 'GONE' };
    }
    if (a.userId === user.userId) throw new ConvoyError('You cannot vote on your own alert.', 403, 'OWN_ALERT');
    // Evaluate vote synchronously before any await so simultaneous HELP and OK in the same ms always resolve to HELP.
    const t = now();
    const rider = room.riders.get(user.userId);
    const distM = rider && Number.isFinite(rider.lat) && Number.isFinite(rider.lng) && !(rider.lat === 0 && rider.lng === 0) && (a.lat !== 0 || a.lng !== 0)
      ? Math.round(haversine(a.lat, a.lng, rider.lat, rider.lng)) : null;
    a.check = a.check || { askedIds: [], askedNames: {}, votes: [], deadlineAt: 0, vetoUntil: 0 };
    // v3.58.2 review: HELP / NOT_IN_SIGHT count from anyone (safe direction); an OK only from a rider who was
    // asked or has a fresh fix within the check radius, so a far member can never help close the alert.
    if (v === 'OK') {
      const asked = Array.isArray(a.check.askedIds) && a.check.askedIds.includes(user.userId);
      const ageMs = rider ? t - (Number(rider.lastSeenEpochMs) || 0) : Infinity;
      const fresh = rider && rider.lastSeenEpochMs > 0 && ageMs >= 0 && ageMs < 15000;
      const inRadius = fresh && distM !== null && distM <= Math.max(50, config.sosCheckRadiusM || 350);
      if (!asked && !inRadius) {
        return { ok: false, ignored: true, reason: 'NOT_NEAR', status: statusOf(a), level: levelOf(a), check: publicCheck(a) };
      }
    }
    const votes = [...(a.check.votes || [])].filter((x) => x.by !== user.userId);
    votes.push({ by: user.userId, byName: firstNameOf(user.name) || 'Rider', vote: v, distM, at: t });
    a.check.votes = votes;
    a.lastUpdateAt = t;

    if (v === 'HELP') {
      await this._escalateCheckToRed(groupId, alertId, { by: user.userId, reason: 'PEER_HELP', nextStatus: 'CONFIRMED_ACCIDENT' });
      return { ok: true, status: 'CONFIRMED_ACCIDENT', level: 'EMERGENCY', check: publicCheck(a) };
    }
    if (v === 'NOT_IN_SIGHT') {
      await this._escalateCheckToRed(groupId, alertId, { by: user.userId, reason: 'NOT_IN_SIGHT', nextStatus: 'ASSISTANCE_REQUESTED' });
      return { ok: true, status: 'ASSISTANCE_REQUESTED', level: 'EMERGENCY', check: publicCheck(a) };
    }
    // OK vote: check rule 5 (2 different peers OR 1 peer + moving > 20 km/h steady 3 s -> 10 s veto; stopped + 1 OK -> rollUpRequired).
    const vetoStarted = this._maybeStartCheckVeto(room, a, t);
    await this.repo.updateAlert(groupId, alertId, { check: a.check, lastUpdateAt: t }).catch(() => {});
    this.emitEmergencyUpdate(groupId, alertId);
    return { ok: true, status: statusOf(a), level: levelOf(a), vetoStarted, rollUpRequired: a.check.rollUpRequired === true, check: publicCheck(a) };
  }

  /** v3.58.2 Calm Alerts rule 6: owner taps "Keep SOS open" during veto -> red at once (or keeps red open). */
  async vetoKeep(groupId, user, alertId) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a || a.resolved) return { ok: false, status: a ? statusOf(a) : 'GONE' };
    if (a.userId !== user.userId) throw new ConvoyError('Only the alert owner can keep their SOS open.', 403, 'NOT_OWNER');
    const t = now();
    if (statusOf(a) === 'CHECKING') {
      const nextSt = a.source === 'CRASH_AUTO' || a.auto ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED';
      await this._escalateCheckToRed(groupId, alertId, { by: user.userId, reason: 'OWNER_VETO_KEEP', nextStatus: nextSt });
      return { ok: true, status: statusOf(a), level: levelOf(a) };
    }
    const h = this._checkTimers.get(alertId);
    if (h && h.closeVeto) { clearTimeout(h.closeVeto); h.closeVeto = null; }
    a.pendingClose = null;
    if (a.check) a.check.vetoUntil = 0;
    a.lastUpdateAt = t;
    await this.repo.updateAlert(groupId, alertId, { check: a.check || {}, lastUpdateAt: t }).catch(() => {});
    this.emitEmergencyUpdate(groupId, alertId);
    return { ok: true, status: statusOf(a), level: levelOf(a) };
  }

  /** v3.58.2 Calm Alerts rule 7: far member taps "Ask Ravi if he's OK" -> prompt sent to owner. */
  async askOk(groupId, user, alertId) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a || a.resolved) return { ok: false, status: a ? statusOf(a) : 'GONE' };
    if (a.userId === user.userId) throw new ConvoyError('You cannot ask yourself.', 403, 'OWN_ALERT');
    const t = now();
    const byName = firstNameOf(user.name) || 'Rider';
    a.check = { ...(a.check || {}), askOkBy: user.userId, askOkByName: byName, askOkAt: t };
    this.emit('userMessage', groupId, a.userId, {
      type: 'SOS_ASK_OK',
      alertId: a.alertId,
      byUserId: user.userId,
      byName,
      closing: false,
      ts: t,
    });
    this.emitEmergencyUpdate(groupId, alertId);
    return { ok: true, status: statusOf(a) };
  }

  /**
   * The only writer of EmergencyEvent status changes (3.15). Checks the transition table, persists,
   * updates the alert's SOS timeline entry, tells the safety network and the room. Terminal states
   * close the alert like 3.14 did (resolved, medical removed, ALERT_RESOLVED + status).
   * Returns the alert, or null when the change is not allowed (closed, unknown, same status).
   */
  async setEmergencyStatus(groupId, alertId, next, { by = 'SYSTEM' } = {}) {
    // Live convoys only (every caller already has the room in memory; an ended ride is never loaded back).
    const room = this.rooms.get(groupId);
    const a = room?.alerts.get(alertId);
    if (!a || a.resolved) return null;
    const cur = statusOf(a);
    if (!TRANSITIONS[next] || !TRANSITIONS[next].includes(cur)) return null;
    const t = now();
    a.status = next;
    a.lastUpdateAt = t;
    if (EMERGENCY_TERMINAL.includes(next)) {
      this._clearCheckTimers(alertId);
      a.pendingClose = null;
      a.resolved = true; a.resolvedAt = t; a.resolvedBy = by; a.resolveReason = next === 'EXPIRED' ? 'EXPIRED' : next;
      delete a.medical;
      // 3.16: a live link dies with the alert.
      const linkPatch = this._revokeLink(groupId, a, t, 'SYSTEM') ? { liveLink: a.liveLink } : {};
      let persisted = true;
      await this.repo.resolveAlert(groupId, alertId, by, { status: next, resolveReason: a.resolveReason, lastUpdateAt: t, ...(a.check ? { check: a.check } : {}), ...(a.netResponders ? { netResponders: a.netResponders } : {}), ...linkPatch })
        .catch((e) => { persisted = false; this.log.warn('[convoys] resolve failed', e.message); });
      if (!persisted) this._setUnsaved(room, `res:${alertId}`, true);
      this.emit('activity', groupId, { type: 'EMERGENCY_STATUS', alert: a });
      // Stored first, then the room and the peer gateway, then the echo to the rider who resolved it.
      const delivered = this._durable(groupId, 'ALERT_RESOLVED', {
        alertId, by, status: next, level: 'CLEAR',
        ...(a.check ? { check: publicCheck(a) } : {}),
      }, { sender: by && by !== 'SYSTEM' ? by : null, persisted });
      this.emit('fleet');
      this._hook('RESOLVED', groupId, a);
      this._pushSos(room, a, 'RESOLVED');
      await delivered;
      return a;
    }
    await this.repo.updateAlert(groupId, alertId, { status: next, lastUpdateAt: t }).catch((e) => this.log.warn('[convoys] status save failed', e.message));
    this.emit('activity', groupId, { type: 'EMERGENCY_STATUS', alert: a });
    this._hook('STATUS', groupId, a);
    this.emitEmergencyUpdate(groupId, alertId);
    this.emit('fleet');
    return a;
  }

  _hook(kind, groupId, a) {
    try { this.emit('emergency', groupId, a, kind, {}); } catch (e) { this.log.warn('[convoys] emergency hook failed', e.message); }
  }

  /**
   * EMERGENCY_UPDATE to the room's 3.15 sockets (cap net1): status, latest known position, the
   * nearby assistance summary and the nearest own member. Old apps never get it.
   */
  emitEmergencyUpdate(groupId, alertId) {
    const room = this.rooms.get(groupId);
    const a = room?.alerts.get(alertId);
    if (!a) return false;
    const sum = this._summary(groupId, alertId) || {};
    const pos = sum.position || { lat: a.lat, lng: a.lng };
    const payload = {
      type: 'EMERGENCY_UPDATE', alertId, status: statusOf(a), level: levelOf(a), lastUpdateAt: a.lastUpdateAt || a.timestamp || 0,
      lat: pos.lat, lng: pos.lng,
      network: sum.network || { state: 'OFF', stage: 0, notified: 0, onScene: false, responders: [] },
      ownNearest: sum.ownNearest || null,
      ...(a.check ? { check: publicCheck(a) } : {}),
      ...(a.pendingClose ? { pendingClose: { by: a.pendingClose.by, byName: a.pendingClose.byName, vetoUntil: a.pendingClose.vetoUntil } } : {}),
      // 3.16: known once the lookup answered (never delays anything).
      ...(a.nearestHospital ? { nearestHospital: a.nearestHospital } : {}),
      ts: now(),
    };
    this.emit('capEvent', groupId, 'net1', payload);
    if (this.mirror) this.mirror.local(groupId, payload, { cap: 'net1' });
    return true;
  }

  // ------------------------------------------------------ live emergency links (3.16)
  /**
   * A public link https://<origin>/e/<token> to the rider's live position during an open SOS,
   * made by the alert owner or the lead. The token (24 random bytes, base64url) is returned once
   * and never stored: the alert keeps sha256(token), expiry, creator and revocation. One valid link
   * per alert (409 LINK_ACTIVE while one lives), at most LIVE_LINK_PER_ALERT links per alert (429).
   * Returns { token, expiresAt } (the URL is built by the REST layer from the request origin).
   */
  async createLiveLink(groupId, user, alertId) {
    const room = await this.getRoom(groupId);
    this._requireMember(room, user);
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a || a.resolved) throw new ConvoyError('That alert is no longer open.', 404, 'ALERT_CLOSED');
    if (a.userId !== user.userId && !this.isLead(room, user)) throw new ConvoyError('Only the rider, the Trip owner or Lead can share a live link.', 403, 'NOT_ALLOWED');
    const t = now();
    const cur = a.liveLink;
    if (cur && cur.hash && !cur.revokedAt && cur.expiresAt > t) {
      const e = new ConvoyError('A live link is already active.', 409, 'LINK_ACTIVE');
      e.expiresAt = cur.expiresAt;
      throw e;
    }
    if (cur && cur.hash) this._revokeLink(groupId, a, t, user.userId, cur.expiresAt <= t ? 'EXPIRE' : 'REVOKE');
    const count = (a.liveLinkCount || 0) + 1;
    if (count > config.liveLinkPerAlert) throw new ConvoyError('No more live links can be made for this alert.', 429, 'LINK_LIMIT');
    const token = newLiveToken();
    const hash = sha256(token);
    a.liveLink = { hash, expiresAt: t + config.liveLinkMin * 60000, createdBy: user.userId, createdAt: t, revokedAt: 0 };
    a.liveLinkCount = count;
    this.liveLinks.set(hash, { gid: groupId, alertId: a.alertId });
    await this.repo.updateAlert(groupId, a.alertId, { liveLink: a.liveLink, liveLinkCount: count }).catch((e) => this.log.warn('[convoys] live link save failed', e.message));
    this._audit({ kind: 'LIVE_LINK', actorId: user.userId, subjectId: a.userId, alertId: a.alertId, groupId, detail: 'CREATE' });
    this.emitEmergencyUpdate(groupId, a.alertId);
    return { token, expiresAt: a.liveLink.expiresAt };
  }

  /** Owner, lead or admin stops a live link early. Idempotent. */
  async revokeLiveLink(groupId, user, alertId) {
    const room = await this.getRoom(groupId);
    if (user.role !== 'MASTER_ADMIN') this._requireMember(room, user);
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a) throw new ConvoyError('That alert is no longer open.', 404, 'ALERT_CLOSED');
    if (a.userId !== user.userId && !this.isLead(room, user)) throw new ConvoyError('Only the rider, the Trip owner or Lead can stop a live link.', 403, 'NOT_ALLOWED');
    if (this._revokeLink(groupId, a, now(), user.userId)) {
      await this.repo.updateAlert(groupId, a.alertId, { liveLink: a.liveLink }).catch(() => {});
      if (!a.resolved) this.emitEmergencyUpdate(groupId, a.alertId);
    }
    return true;
  }

  /** Marks the alert's link revoked (memory + index) and audits it. Returns true when something changed. */
  _revokeLink(groupId, a, t, by, detail = 'REVOKE') {
    const l = a.liveLink;
    if (!l || !l.hash || l.revokedAt) return false;
    l.revokedAt = t;
    this.liveLinks.delete(l.hash);
    this._audit({ kind: 'LIVE_LINK', actorId: by, subjectId: a.userId, alertId: a.alertId, groupId, detail });
    return true;
  }

  /**
   * What the public page shows for a link hash: { firstName, lat, lng, at, active: true, expiresAt }
   * or null (unknown, expired, revoked, resolved). The position is the rider's current one in the
   * room when it is fresher than the alert's, else the alert's. Nothing else leaves.
   */
  /**
   * liveView, after making sure the live rooms are loaded: after a gateway restart only rooms a
   * rider re-joined are in memory, so a guardian's link to an injured (offline) rider read as
   * "expired". On the first miss the active rooms are loaded once (a live room stays in memory
   * until it ends; a failed load is tried again after 10 s) and it is asked again.
   */
  async liveViewLoaded(hash) {
    const v = this.liveView(hash);
    if (v || typeof hash !== 'string' || this._liveWarmed) return v;
    const t = now();
    if (this._liveWarmAt && t - this._liveWarmAt < 10000) return null;
    this._liveWarmAt = t;
    let metas;
    try { metas = await this.repo.listActiveConvoyMeta(); } catch { return null; }
    for (const m of metas) {
      if (!this.rooms.has(m.groupId)) await this.getRoom(m.groupId, { required: false }).catch(() => null);
    }
    this._liveWarmed = true;
    return this.liveView(hash);
  }

  liveView(hash) {
    const ref = typeof hash === 'string' ? this.liveLinks.get(hash) : null;
    if (!ref) return null;
    const room = this.rooms.get(ref.gid);
    const a = room?.alerts.get(ref.alertId);
    const l = a && a.liveLink;
    if (!a || !l || l.hash !== hash || a.resolved || l.revokedAt) { this.liveLinks.delete(hash); return null; }
    const t = now();
    if (l.expiresAt <= t) {
      this._revokeLink(ref.gid, a, t, 'SYSTEM', 'EXPIRE');
      this.repo.updateAlert(ref.gid, a.alertId, { liveLink: a.liveLink }).catch(() => {});
      return null;
    }
    const alertAt = a.lastUpdateAt || a.timestamp || 0;
    const rider = room.riders.get(a.userId);
    let lat = a.lat, lng = a.lng, at = alertAt;
    if (rider && (rider.lat || rider.lng) && (rider.lastSeenEpochMs || 0) >= alertAt) { lat = rider.lat; lng = rider.lng; at = rider.lastSeenEpochMs; }
    return { firstName: firstNameOf(a.userName || rider?.name), lat: +Number(lat).toFixed(5), lng: +Number(lng).toFixed(5), at, active: true, expiresAt: l.expiresAt };
  }

  // ------------------------------------------------------ riding roles (3.16 sweeper, 3.55 lead/middle/sweeper)
  /**
   * Riding roles: LEAD (front), PACK (middle) and SWEEPER (back). One LEAD and at most one SWEEPER.
   * The owner of the ride keeps the owner's rights whatever their riding role (isLead() checks the
   * owner first), so a role change never takes the ride away from its owner.
   *
   *  - LEAD for a rider: the current lead takes the rider's old role (a swap: lead <-> sweeper or
   *    lead <-> middle).
   *  - SWEEPER for a rider: the previous sweeper becomes PACK. For the current lead, the previous
   *    sweeper (or else the owner) takes the lead.
   *  - PACK for the lead: the owner takes the lead back (refused with NEED_LEAD when the lead is
   *    the owner: pick the new lead first).
   * Every changed rider goes out as RIDER_UPDATE (old apps apply `role`), the timeline gets
   * ROLE_CHANGED, and 3.55 apps get ROLE_CHANGE with the changes so the riders concerned are told
   * to change position (front / middle / back). `auto`: from automatic roles (the ride's order).
   */
  async setRole(groupId, user, userId, role, { auto = false } = {}) {
    const room = await this.getRoom(groupId);
    if (!auto) this._requireLead(room, user);
    this._requireGroupRide(room);
    const r = roleOf(role);
    if (!r) throw new ConvoyError('Role must be LEAD, SWEEPER or PACK.', 400, 'BAD_ROLE');
    const uid = typeof userId === 'string' && userId.length <= 64 ? userId : '';
    const target = uid ? room.riders.get(uid) : null;
    if (!target) throw new ConvoyError('That rider is not in this convoy.', 404, 'NOT_MEMBER');
    const plan = this._rolePlan(room, uid, r);
    return this._commitRoles(room, plan, user, { auto, target: uid });
  }

  /** Swaps the riding roles of two riders (e.g. the lead and the sweeper change places). */
  async swapRoles(groupId, user, userId, withUserId) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    this._requireGroupRide(room);
    const a = room.riders.get(String(userId || ''));
    const b = room.riders.get(String(withUserId || ''));
    if (!a || !b) throw new ConvoyError('Both riders must be in this convoy.', 404, 'NOT_MEMBER');
    if (a.userId === b.userId) throw new ConvoyError('Pick two different riders.', 400, 'BAD_ROLE');
    const ra = this._roleOfRider(room, a), rb = this._roleOfRider(room, b);
    const plan = new Map([[a.userId, rb], [b.userId, ra]]);
    return this._commitRoles(room, plan, user, { auto: false, target: a.userId });
  }

  /** The lead switches automatic roles on or off (3.55; off by default). */
  async setAutoRoles(groupId, user, on) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    this._requireGroupRide(room);
    const next = on === true;
    if (!!room.meta.autoRoles === next) return { autoRoles: next };
    room.meta.autoRoles = next;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'AUTO_ROLES', { autoRoles: next, byUserId: user.userId, byName: user.name || '' });
    this.emit('activity', groupId, { type: 'AUTO_ROLES', user: { userId: user.userId, name: user.name || '' }, on: next });
    return { autoRoles: next };
  }

  /**
   * Automatic roles (called by the timeline engine with the fresh riders ordered front to back along
   * the route): the front rider leads and the last one sweeps. No-op unless the lead switched it on.
   * The engine applies its own hold time and minimum gap so roles never flicker in a tight pack.
   */
  async applyAutoRoles(groupId, orderedIds) {
    const room = this.rooms.get(groupId);
    if (!room || !room.meta.autoRoles || this.isSoloRide(room) || !Array.isArray(orderedIds) || orderedIds.length < 2) return null;
    // Single writer: only the node that owns the room (src/mirror.js authoritative) computes automatic
    // roles. During a two-node split both nodes saw the riders and each picked a lead, which could
    // briefly show two LEADs. The other node only applies what the owner replicates.
    if (this.passive(groupId)) return null;
    this.fixDoubleLead(room);
    const ids = orderedIds.filter((id) => room.riders.has(id));
    if (ids.length < 2) return null;
    const front = ids[0], back = ids[ids.length - 1];
    const plan = new Map();
    for (const r of room.riders.values()) {
      const want = r.userId === front ? 'LEAD' : (r.userId === back ? 'SWEEPER' : (ids.includes(r.userId) ? 'PACK' : null));
      if (want && this._roleOfRider(room, r) !== want) plan.set(r.userId, want);
    }
    // A rider not in the order (offline) who holds LEAD or SWEEPER gives it up to the riders who are.
    for (const r of room.riders.values()) {
      if (ids.includes(r.userId)) continue;
      const cur = this._roleOfRider(room, r);
      if ((cur === 'LEAD' && plan.has(front)) || (cur === 'SWEEPER' && plan.has(back))) plan.set(r.userId, 'PACK');
    }
    if (!plan.size) return null;
    // Replicated with the meta: a node taking the room over keeps the AUTO_ROLE_EVERY_MS spacing.
    room.meta.autoRolesAt = now();
    return this._commitRoles(room, plan, { userId: 'AUTO', name: 'Auto roles' }, { auto: true, target: front });
  }

  /**
   * Invariant: a ride has one LEAD. If a merged or loaded state ever holds two (a two-node split, an
   * old peer), the rider who became lead first (earlier `roleAt`, then the smaller userId) keeps it
   * and the others ride in the middle (PACK). Both nodes decide the same from the same state; the
   * owning node (`announce`, default: when not passive) tells the room with RIDER_UPDATE.
   * Returns the demoted rider ids.
   */
  fixDoubleLead(room, { announce = !this.passive(room.groupId) } = {}) {
    if (!room || !room.riders) return [];
    const leads = [...room.riders.values()].filter((r) => this._roleOfRider(room, r) === 'LEAD');
    if (leads.length < 2) return [];
    leads.sort((a, b) => (Number(a.roleAt) || 0) - (Number(b.roleAt) || 0) || String(a.userId).localeCompare(String(b.userId)));
    const demoted = [];
    for (const r of leads.slice(1)) {
      // Keeps the rider's roleAt: the fix is not a new role change (both nodes stay identical).
      const next = { ...r, role: 'PACK' };
      room.riders.set(r.userId, next);
      if (room.meta.members?.[r.userId]) room.meta.members[r.userId] = { ...room.meta.members[r.userId], role: 'PACK' };
      room.dirty.add(r.userId);
      demoted.push(r.userId);
    }
    this.log.warn(`[convoys] two leads in ${room.groupId}: kept ${leads[0].userId}, ${demoted.length} moved to PACK`);
    if (announce && this.rooms.get(room.groupId) === room) {
      this._schedulePersist(room);
      for (const id of demoted) {
        const r = room.riders.get(id);
        this.repo.upsertRider(room.groupId, r).catch(() => {});
        this._emit(room.groupId, 'RIDER_UPDATE', { rider: publicRider(r) });
      }
    }
    return demoted;
  }

  /** The riding role of a rider: the owner without a stored role counts as the lead (older rides). */
  _roleOfRider(room, r) {
    if (r.role === 'LEAD' || r.role === 'SWEEPER' || r.role === 'PACK') return r.role;
    return room.meta.createdByUserId === r.userId ? 'LEAD' : 'PACK';
  }

  /** userId -> new role for one change, following the rules of setRole(). */
  _rolePlan(room, uid, r) {
    const riders = [...room.riders.values()];
    const roleNow = (x) => this._roleOfRider(room, x);
    const target = room.riders.get(uid);
    const was = roleNow(target);
    const plan = new Map();
    if (was === r) return plan;
    const sweeper = riders.find((x) => x.userId !== uid && roleNow(x) === 'SWEEPER');
    const ownerId = room.meta.createdByUserId;
    if (r === 'LEAD') {
      for (const x of riders) if (x.userId !== uid && roleNow(x) === 'LEAD') plan.set(x.userId, was === 'SWEEPER' ? 'SWEEPER' : 'PACK');
    } else {
      if (r === 'SWEEPER' && sweeper) plan.set(sweeper.userId, 'PACK');
      if (was === 'LEAD') {
        // The lead moves back: someone must take the front.
        let next = null;
        if (r === 'SWEEPER' && sweeper) next = sweeper.userId;
        else if (ownerId && ownerId !== uid && room.riders.has(ownerId)) next = ownerId;
        if (!next) throw new ConvoyError('Choose who leads first: make another rider the lead.', 409, 'NEED_LEAD');
        plan.set(next, 'LEAD');
      }
    }
    plan.set(uid, r);
    return plan;
  }

  /** Applies a role plan: saves, sends RIDER_UPDATE per rider, ROLE_CHANGE once, timeline entries. */
  async _commitRoles(room, plan, user, { auto = false, target = null } = {}) {
    const groupId = room.groupId;
    const changes = [];
    for (const [uid, role] of plan) {
      const r = room.riders.get(uid);
      if (!r) continue;
      const from = this._roleOfRider(room, r);
      if (from === role && r.role === role) continue;
      const next = this._applyRole(room, uid, role);
      changes.push({ userId: uid, name: r.name || '', from, to: role, rider: next });
    }
    if (!changes.length) return target ? room.riders.get(target) : null;
    room.meta.rolesChangedAt = now();
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    for (const c of changes) {
      // Its own document now; the room snapshot (laid over it on load) is rewritten with the next flush.
      room.dirty.add(c.userId);
      this._schedulePersist(room);
      await this.repo.upsertRider(groupId, c.rider).catch((e) => this.log.warn('[convoys] role save failed', e.message));
      this._emit(groupId, 'RIDER_UPDATE', { rider: publicRider(c.rider) });
    }
    this._emit(groupId, 'ROLE_CHANGE', {
      changes: changes.map((c) => ({ userId: c.userId, name: c.name, from: c.from, to: c.to })),
      byUserId: user.userId, byName: user.name || '', auto,
    });
    for (const c of changes) {
      this.emit('activity', groupId, { type: 'ROLE_CHANGED', user: { userId: c.userId, name: c.name }, role: c.to, from: c.from, byUserId: user.userId, auto });
    }
    this.emit('fleet');
    return target ? room.riders.get(target) : null;
  }

  _applyRole(room, uid, role) {
    // roleAt: when this rider's role last changed (fixDoubleLead keeps the earlier lead).
    const next = { ...room.riders.get(uid), role, roleAt: now() };
    room.riders.set(uid, next);
    if (room.meta.members?.[uid]) room.meta.members[uid] = { ...room.meta.members[uid], role };
    return next;
  }

  /**
   * "Rider down here" (3.15 REPORT_DOWN). With subjectUserId (a rider of my room, not me): a member
   * report for that rider (their open alert is returned when there is one). Without: a nearby
   * report (someone outside the group) as an alert in my room, the reporter on scene.
   * The point must be within NET_REPORT_MAX_M of my last position. Returns { alert, duplicate }.
   */
  async reportDown(groupId, user, msg = {}) {
    const room = await this.getRoom(groupId);
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const lat = Number(msg.lat), lng = Number(msg.lng);
    if (msg.lat === null || msg.lng === null || typeof msg.lat === 'boolean' || typeof msg.lng === 'boolean' ||
        !Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) {
      throw new ConvoyError('Send the position of the rider.', 400, 'BAD_POSITION');
    }
    let subject = null;
    if (msg.subjectUserId !== undefined && msg.subjectUserId !== null && msg.subjectUserId !== '') {
      const sid = typeof msg.subjectUserId === 'string' && msg.subjectUserId.length <= 64 ? msg.subjectUserId : '';
      subject = sid && sid !== user.userId ? room.riders.get(sid) : null;
      if (!subject) throw new ConvoyError('That rider is not in your group.', 403, 'NOT_ALLOWED');
    }
    if (!(me.lat || me.lng) || haversine(me.lat, me.lng, lat, lng) > config.netReportMaxM) {
      throw new ConvoyError('You can report a rider only near your own position.', 422, 'TOO_FAR');
    }
    const t = now();
    const log = this.reportDownLog || (this.reportDownLog = new Map());
    const recent = (log.get(user.userId) || []).filter((x) => t - x < 600000);
    if (recent.length >= config.reportDownPer10Min) throw new ConvoyError('Slow down.', 429);
    recent.push(t);
    log.set(user.userId, recent);
    if (log.size > 5000) for (const [k, v] of log) if (!v.some((x) => t - x < 600000)) log.delete(k);

    if (subject) {
      const open = [...room.alerts.values()].find((a) => a.userId === subject.userId && !a.resolved);
      if (open) {
        if (!open.reportedBy) {
          open.reportedBy = user.userId; open.reportedByName = user.name;
          await this.repo.updateAlert(groupId, open.alertId, { reportedBy: user.userId, reportedByName: user.name }).catch(() => {});
          if (this.mirror) this.mirror.replicate(groupId, { alerts: [open] });
        }
        return { alert: open, duplicate: true };
      }
    }
    const base = {
      alertId: `SOS-${crypto.randomUUID()}`, lat: clampLat(lat), lng: clampLng(lng), alertType: 'RIDER_DOWN', timestamp: t, resolved: false,
      auto: false, details: {}, occurredAt: t, responders: {}, reportedBy: user.userId, reportedByName: user.name,
    };
    if (subject) {
      const alert = {
        ...base, userId: subject.userId, userName: subject.name,
        ...this._emergencyFields(room, { lat: base.lat, lng: base.lng, msg: { heading: msg.heading }, source: 'MEMBER_REPORT', alertType: 'RIDER_DOWN', t, status: 'ASSISTANCE_REQUESTED' }),
      };
      const doc = await withTimeout(this.repo.findUserById(subject.userId), 1500).catch(() => null);
      await this._storeAlert(room, alert, doc, { sender: user.userId });
      if (room.unsaved && room.unsaved.has(alert.alertId)) throw notStored();
      return { alert, duplicate: false };
    }
    const alert = {
      ...base, userId: user.userId, userName: user.name,
      ...this._emergencyFields(room, { lat: base.lat, lng: base.lng, msg: { heading: msg.heading }, source: 'NEARBY_REPORT', alertType: 'RIDER_DOWN', t, status: 'ASSISTANCE_ARRIVED' }),
    };
    // The injured person is not the reporter: no medical info of the reporter is attached.
    await this._storeAlert(room, alert, null, { sender: user.userId });
    if (room.unsaved && room.unsaved.has(alert.alertId)) throw notStored();
    return { alert, duplicate: false };
  }

  /**
   * "I'm going" / "I'm with them" / cancel, by a convoy member for someone else's open alert.
   * Returns { changed, responders }.
   */
  async respondSos(groupId, user, { alertId, kind } = {}) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const k = typeof kind === 'string' ? kind.toUpperCase() : '';
    if (!RESPONSE_KINDS.has(k)) throw new ConvoyError('Answer with GOING, WITH_THEM or CANCEL.', 400);
    const a = typeof alertId === 'string' ? room.alerts.get(alertId) : null;
    if (!a || a.resolved) throw new ConvoyError('That alert is no longer open.', 404, 'ALERT_CLOSED');
    if (a.userId === user.userId) throw new ConvoyError('You cannot respond to your own alert.', 403, 'OWN_ALERT');
    const map = { ...(a.responders || {}) };
    const t = now();
    const prev = map[user.userId];
    const unsavedKey = `resp:${a.alertId}`;
    // The same answer again after its store failed: stored now (the ACK waits for it).
    const unchanged = async () => {
      if (room.unsaved && room.unsaved.has(unsavedKey)) {
        try { await this.repo.updateAlert(groupId, a.alertId, { responders: a.responders || {} }); } catch { throw notStored(); }
        this._setUnsaved(room, unsavedKey, false);
      }
      return { changed: false, responders: respondersList(map) };
    };
    if (k === 'CANCEL') {
      if (!prev) return unchanged();
      delete map[user.userId];
    } else {
      if (prev && prev.kind === k) return unchanged();
      if (!prev && Object.keys(map).length >= config.sosRespondersMax) throw new ConvoyError('Enough riders are already responding.', 409, 'RESPONDERS_FULL');
      map[user.userId] = { userId: user.userId, name: user.name, kind: k, at: t };
    }
    a.responders = map;
    let persisted = true;
    try { await this.repo.updateAlert(groupId, a.alertId, { responders: map }); } catch (e) {
      persisted = false;
      this.log.warn('[convoys] SOS response store failed', e.message);
    }
    this._setUnsaved(room, unsavedKey, !persisted);
    const responders = respondersList(map);
    await this._durable(groupId, 'SOS_RESPONSE', { alertId: a.alertId, userId: user.userId, name: user.name, kind: k === 'CANCEL' ? null : k, at: t, responders }, { sender: user.userId, persisted });
    this.emit('activity', groupId, { type: 'SOS_RESPONSE', user, alert: a, kind: k, at: t, responders });
    this.emit('fleet');
    // 3.15 lifecycle: own-group responders move the emergency too.
    const st = statusOf(a);
    if (k === 'GOING' && (st === 'CONFIRMED_ACCIDENT' || st === 'ASSISTANCE_REQUESTED')) {
      await this.setEmergencyStatus(groupId, a.alertId, 'RESPONDER_ASSIGNED', { by: user.userId });
    } else if (k === 'WITH_THEM' && st !== 'ASSISTANCE_ARRIVED') {
      await this.setEmergencyStatus(groupId, a.alertId, 'ASSISTANCE_ARRIVED', { by: user.userId });
    } else if (k === 'CANCEL' && st === 'RESPONDER_ASSIGNED' && !Object.values(map).some((x) => x && x.kind === 'GOING')
      && !(this.network && this.network.hasActiveResponder(groupId, a.alertId))) {
      await this.setEmergencyStatus(groupId, a.alertId, 'ASSISTANCE_REQUESTED', { by: user.userId });
    }
    if (!persisted) throw notStored();
    return { changed: true, responders };
  }

  // ------------------------------------------------------ presence (3.14)
  /**
   * Online / no signal / app closed for one rider. Changes no telemetry and no lastSeen.
   * Broadcasts PRESENCE to the room and emits 'presence' for the timeline. Rooms not in memory are skipped.
   */
  setPresence(groupId, userId, presence) {
    if (!PRESENCE.has(presence)) return null;
    const room = this.rooms.get(groupId);
    const rider = room?.riders.get(userId);
    if (!rider) return null;
    if (rider.presence === presence) return rider;
    const at = now();
    const next = { ...rider, presence, presenceAt: at };
    room.riders.set(userId, next);
    room.dirty.add(userId);
    this._schedulePersist(room);
    this._emit(groupId, 'PRESENCE', { userId, presence, at });
    this.emit('presence', groupId, { userId, presence, at, rider: next });
    return next;
  }

  /**
   * The rider changed their phone, emergency contact or emergency-text opt-out: update their record
   * in the live ride (the opt-out stays server side) and tell the room to fetch the SMS roster again.
   */
  async applyProfile(userId, user, keys = null) {
    const rooms = [...this.rooms.values()].filter((r) => r.riders.has(userId));
    if (!rooms.length) {
      const meta = await this.repo.findActiveMembership(userId).catch(() => null);
      const room = meta && await this.getRoom(meta.groupId, { required: false }).catch(() => null);
      if (room && room.riders.has(userId)) rooms.push(room);
    }
    const p = profileOf(user);
    // 3.15: only the nearby-assistance switches changed: no roster refresh for the room.
    const rosterChange = !Array.isArray(keys) || keys.some((k) => !ASSIST_RIDER_KEYS.includes(k));
    for (const room of rooms) {
      const cur = room.riders.get(userId);
      const next = {
        ...cur, phone: p.phone, emergencyContact: p.emergencyContact, emergencyContactName: p.emergencyContactName, smsOptOut: p.smsOptOut,
        assistHelp: p.assistHelp, assistAsk: p.assistAsk,
      };
      room.riders.set(userId, next);
      room.dirty.add(userId);
      this._schedulePersist(room);
      if (this.mirror) this.mirror.replicate(room.groupId, { riders: [next] });
      if (cur.phone !== next.phone || cur.emergencyContact !== next.emergencyContact || cur.emergencyContactName !== next.emergencyContactName) {
        this._emit(room.groupId, 'RIDER_UPDATE', { rider: publicRider(next) });
      }
      if (rosterChange) this._emit(room.groupId, 'ROSTER_CHANGED', {});
    }
    return rooms.length;
  }

  // ------------------------------------------------------ 3.55 live bike change
  /**
   * RIDER_VEHICLE: the rider picked another garage bike during the ride, so the colour (and model)
   * the group sees follow at once instead of on the next join. Validated (riderVehicleInput), at
   * most one per rider per VEHICLE_RATE_MS (409 VEHICLE_RATE: the app keeps the latest and sends it
   * after the window), and refused for a pillion or a rider whose bike was swapped in this ride (the
   * swap decides that rider's bike). Applied to this ride's rider record only, never the profile;
   * the change goes out as RIDER_UPDATE (old apps apply vehicleColor and ignore vehicleModel) and
   * is in every later snapshot.
   */
  async setRiderVehicle(groupId, user, msg) {
    const room = await this.getRoom(groupId);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const v = riderVehicleInput(msg);
    if (me.isCoRiding || String(me.vehicleNo || '').toUpperCase() === 'PILLION') {
      throw new ConvoyError('A pillion has no bike of their own in this ride.', 409, 'PILLION_RIDER');
    }
    if (me.rideVehicle) throw new ConvoyError('You swapped bikes in this ride. The swapped bike stays.', 409, 'BIKE_SWAPPED');
    const t = now();
    const log = room.vehicleLog || (room.vehicleLog = new Map());
    const last = log.get(me.userId) || 0;
    if (t - last < VEHICLE_RATE_MS) throw new ConvoyError('Bike changed a moment ago. Try again in a few seconds.', 409, 'VEHICLE_RATE');
    const next = { ...me, ...v };
    if (next.vehicleColor === me.vehicleColor && (next.vehicleModel || '') === (me.vehicleModel || '')
      && (next.vehicleKind || '') === (me.vehicleKind || '') && !!next.bikeComplete === !!me.bikeComplete) return publicRider(me);
    log.set(me.userId, t);
    room.riders.set(me.userId, next);
    room.dirty.add(me.userId);
    this._touch(room);
    this._schedulePersist(room);
    this._emit(groupId, 'RIDER_UPDATE', { rider: publicRider(next) });
    return publicRider(next);
  }

  // ------------------------------------------------------ 3.55 pillion seat
  /** True when the record is a pillion or currently has no active bike (seated, pillion account, or parked). */
  _isPillionRecord(r) {
    return !!r && (!!r.isCoRiding || String(r.vehicleNo || '').toUpperCase() === 'PILLION' || !!r.bikeParked);
  }

  /** True if any alert in this room is currently unresolved (CHECKING or open SOS). */
  _hasOpenEmergency(room) {
    if (!room || !room.alerts) return false;
    for (const a of room.alerts.values()) {
      if (a && !a.resolved) return true;
    }
    return false;
  }

  _bikeDetailsOf(r) {
    return {
      vehicleNo: r.vehicleNo || '',
      vehicleType: r.vehicleType || 'Motorcycle',
      vehicleColor: r.vehicleColor || 'Black',
      vehicleModel: r.vehicleModel || '',
      vehicleKind: r.vehicleKind || '',
      bikeComplete: r.bikeComplete === true,
    };
  }

  _pillionBikeRecord(r, fallbackColor = 'Black') {
    return {
      vehicleNo: 'PILLION',
      vehicleType: 'Pillion Rider',
      vehicleColor: r.vehicleColor || fallbackColor,
      vehicleModel: '',
      vehicleKind: '',
      bikeComplete: false,
    };
  }

  /** The rider seated as pillion on `riderId`'s bike, or null. */
  _pillionOf(room, riderId) {
    for (const r of room.riders.values()) if (r.isCoRiding && r.ridingWithUserId === riderId) return r;
    return null;
  }

  /**
   * PILLION_SEAT {withUserId}: the caller confirms which bike they ride pillion on. The target must be
   * a rider of this group ride with a bike of their own (not a pillion), without a pillion, and not the
   * caller; the caller must not carry a pillion. Applied to this ride's rider records (isCoRiding,
   * ridingWithUserId, pillionSeatAt; persisted in the room snapshot and replicated like the rest),
   * broadcast as RIDER_UPDATE + PILLION_SEATED to everyone. The rider may decline within
   * PILLION_DECLINE_MS (and remove the pillion any time) with PILLION_UNSEAT. Rate limited per rider.
   */
  async seatPillion(groupId, user, withUserId) {
    // v3.62 (seatChangeApproval ON by default): PILLION_SEAT is the 3.55 message. Apps from 3.59 send SEAT_CHANGE_ASK
    // themselves while the switch is on, so a PILLION_SEAT comes from an older app that cannot park or hand over a bike
    // and cannot answer an approval: it keeps the 3.55 instant seat (the bike owner can still decline within 60 s).
    // A 3.62+ app announces 'seat2' and always goes through the approval, so it cannot skip the ask this way.
    if (this.featureFlags && this.featureFlags.isOn('seatChangeApproval') && this._riderHasCap(null, user.userId, 'seat2')) {
      return this.askSeatChange(groupId, user, { kind: 'SIT_PILLION', targetUserId: withUserId, legacyPillionErrorCodes: true });
    }
    const room = await this.getRoom(groupId);
    this._requireGroupRide(room);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const uid = typeof withUserId === 'string' && withUserId.length <= 64 ? withUserId : '';
    if (!uid) throw new ConvoyError('Pick the rider whose bike you sit on.', 400, 'BAD_PILLION');
    if (uid === me.userId) throw new ConvoyError('You cannot ride pillion on your own bike.', 400, 'BAD_PILLION');
    const target = room.riders.get(uid);
    if (!target) throw new ConvoyError('That rider is not in this convoy.', 404, 'NOT_MEMBER');
    if (this._isPillionRecord(target)) throw new ConvoyError('That rider is a pillion and has no bike in this ride.', 409, 'TARGET_PILLION');
    if (me.isCoRiding && me.ridingWithUserId === uid) {
      return { riderUserId: uid, declineBy: (me.pillionSeatAt || 0) + PILLION_DECLINE_MS, already: true };
    }
    const taken = this._pillionOf(room, uid);
    if (taken && taken.userId !== me.userId) throw new ConvoyError('That bike already has a pillion.', 409, 'SEAT_TAKEN');
    if (this._pillionOf(room, me.userId)) throw new ConvoyError('Someone rides pillion on your bike. Remove them first.', 409, 'HAS_PILLION');
    const t = now();
    const log = room.pillionLog || (room.pillionLog = new Map());
    const recent = (log.get(me.userId) || []).filter((x) => t - x < PILLION_RATE_WINDOW_MS);
    if (recent.length >= PILLION_RATE_MAX) throw new ConvoyError('Too many seat changes. Try again in a few minutes.', 409, 'PILLION_RATE');
    recent.push(t);
    log.set(me.userId, recent);
    // Moving from one bike to another: the first rider is told the seat is free.
    if (me.isCoRiding && me.ridingWithUserId && room.riders.has(me.ridingWithUserId)) {
      this._emit(groupId, 'PILLION_UNSEATED', {
        pillion: this._who(me), rider: this._who(room.riders.get(me.ridingWithUserId)), reason: 'MOVED', byUserId: me.userId,
      });
    }
    const next = { ...me, isCoRiding: true, ridingWithUserId: uid, pillionSeatAt: t };
    await this._saveRiderNow(room, next);
    const declineBy = t + PILLION_DECLINE_MS;
    this._emit(groupId, 'PILLION_SEATED', {
      pillion: this._who(next),
      rider: { ...this._who(target), vehicleModel: target.vehicleModel || '', vehicleColor: target.vehicleColor || '', vehicleKind: target.vehicleKind || '' },
      at: t, declineBy,
    });
    this.emit('activity', groupId, { type: 'CORIDE', user: { userId: me.userId, name: me.name || user.name || '' }, withUserId: uid });
    return { riderUserId: uid, declineBy };
  }

  /**
   * PILLION_UNSEAT {userId?}: the pillion gets off (no userId, or their own), or the rider declines
   * (within PILLION_DECLINE_MS: reason DECLINED) or removes (later: REMOVED) the pillion on their bike.
   * Never feature-gated (getting off is always allowed). Broadcast as RIDER_UPDATE + PILLION_UNSEATED.
   */
  async unseatPillion(groupId, user, pillionUserId) {
    const room = await this.getRoom(groupId);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const pid = typeof pillionUserId === 'string' && pillionUserId.length <= 64 && pillionUserId ? pillionUserId : me.userId;
    const pillion = room.riders.get(pid);
    if (!pillion || !pillion.isCoRiding || !pillion.ridingWithUserId) {
      throw new ConvoyError('Nobody rides pillion there now.', 409, 'NOT_SEATED');
    }
    let reason;
    if (pid === me.userId) reason = 'PILLION_LEFT';
    else if (pillion.ridingWithUserId === me.userId) reason = now() - (pillion.pillionSeatAt || 0) <= PILLION_DECLINE_MS ? 'DECLINED' : 'REMOVED';
    else throw new ConvoyError('Only the rider of that bike can remove their pillion.', 403, 'NOT_YOUR_PILLION');
    await this._unlinkPillion(room, pillion, reason, me.userId);
    return { reason };
  }

  /** Clears one pillion link and tells everyone (RIDER_UPDATE + PILLION_UNSEATED). */
  async _unlinkPillion(room, pillion, reason, byUserId) {
    const riderRec = room.riders.get(pillion.ridingWithUserId);
    const riderWho = riderRec ? this._who(riderRec) : { userId: pillion.ridingWithUserId, name: '' };
    const next = { ...pillion, isCoRiding: false, ridingWithUserId: '', pillionSeatAt: 0 };
    await this._saveRiderNow(room, next);
    this._emit(room.groupId, 'PILLION_UNSEATED', { pillion: this._who(next), rider: riderWho, reason, byUserId });
    this.emit('activity', room.groupId, { type: 'CORIDE', user: { userId: next.userId, name: next.name || '' }, withUserId: '' });
  }

  /** After `left` left the room: their pillion is unlinked (RIDER_LEFT), or their seat is freed (PILLION_LEFT). */
  async _pillionLeft(room, left) {
    for (const r of [...room.riders.values()]) {
      if (r.isCoRiding && r.ridingWithUserId === left.userId) await this._unlinkPillion(room, r, 'RIDER_LEFT', left.userId);
    }
    if (left.isCoRiding && left.ridingWithUserId && room.riders.has(left.ridingWithUserId)) {
      this._emit(room.groupId, 'PILLION_UNSEATED', {
        pillion: this._who(left), rider: this._who(room.riders.get(left.ridingWithUserId)), reason: 'PILLION_LEFT', byUserId: left.userId,
      });
    }
  }

  /**
   * v3.62 pillion seats before the ride (src/crew_ride_pillions.js): a pair the bike's rider already said yes to on the
   * community ride page is seated at Start, as SIT_PILLION applies it, without the ask and without the 60 s decline
   * window (owner, 6 Dec 2026: "an approved pair is seated automatically at Start"). Skipped (false) when either is not
   * in the room yet, the pillion is already seated, the bike has another pillion, the rider is a pillion, the ride
   * ended, the pillion switch is off, or an SOS / safety check is open (never during an emergency).
   */
  async seatApprovedPair(groupId, pillionId, riderId) {
    if (this.featureFlags && !this.featureFlags.isOn('pillionSeat')) return false;
    const room = await this.getRoom(groupId).catch(() => null);
    if (!room || !room.meta || room.meta.tripStatus === 'ENDED' || this._hasOpenEmergency(room)) return false;
    const me = room.riders.get(pillionId);
    const target = room.riders.get(riderId);
    if (!me || !target || pillionId === riderId) return false;
    if (me.isCoRiding && me.ridingWithUserId === riderId) return false;
    if (me.isCoRiding || this._isPillionRecord(target) || this._pillionOf(room, riderId) || this._pillionOf(room, pillionId)) return false;
    const t = now();
    const pRec = this._pillionBikeRecord(me);
    const nextMe = { ...me, ...pRec, rideVehicle: pRec, isCoRiding: true, ridingWithUserId: riderId, pillionSeatAt: t, bikeOwnerId: '' };
    delete nextMe.fuelEstimate;
    await this._saveRiderNow(room, nextMe);
    this._emit(groupId, 'PILLION_SEATED', {
      pillion: this._who(nextMe),
      rider: { ...this._who(target), vehicleModel: target.vehicleModel || '', vehicleColor: target.vehicleColor || '', vehicleKind: target.vehicleKind || '' },
      at: t, declineBy: t, approved: true, preRide: true,
    });
    this.emit('activity', groupId, { type: 'CORIDE', user: { userId: me.userId, name: me.name || '' }, withUserId: riderId });
    return true;
  }

  _who(r) { return { userId: r.userId, name: r.name || '' }; }

  /** A rider record changed by the server: memory, its own document now, the snapshot soon, RIDER_UPDATE. */
  async _saveRiderNow(room, next) {
    room.riders.set(next.userId, next);
    room.dirty.add(next.userId);
    this._touch(room);
    this._schedulePersist(room);
    await this.repo.upsertRider(room.groupId, next).catch((e) => this.log.warn('[convoys] rider save failed', e.message));
    this._emit(room.groupId, 'RIDER_UPDATE', { rider: publicRider(next) });
  }

  // ------------------------------------------------------ 3.55 bike / pillion swap
  /**
   * Two riders of a group ride swap their bikes (BIKES), or a rider and their pillion change places
   * (PILLION). The requester asks, only the other rider answers, within SWAP_TTL_MS. Pending asks
   * are kept in the convoy meta (`pendingSwaps`, server only, never in a snapshot): saved with the
   * meta and replicated to the peer gateway like the rest of the room, so a restart or failover keeps
   * them until they expire (the node that owns the room tells the requester). Applied to the rider
   * records of this ride, never to the account profile; `rideVehicle`
   * (server only) keeps the swapped bike over the profile when the rider re-joins this ride.
   * Personal messages (SWAP_ASK to the target, SWAP_RESULT to the requester) go out as the
   * 'userMessage' event (the hub sends them to that rider's sockets, through the peer if needed);
   * SWAP_DONE and RIDER_UPDATEs go to the room. Older apps ignore the new types.
   */
  async requestSwap(groupId, user, withUserId, kind) {
    const room = await this.getRoom(groupId);
    this._requireGroupRide(room);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const k = SWAP_KINDS.has(kind) ? kind : null;
    if (!k) throw new ConvoyError('Swap kind must be BIKES or PILLION.', 400, 'BAD_SWAP');
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const uid = typeof withUserId === 'string' && withUserId.length <= 64 ? withUserId : '';
    const other = uid ? room.riders.get(uid) : null;
    if (!other) throw new ConvoyError('That rider is not in this convoy.', 404, 'NOT_MEMBER');
    if (other.userId === me.userId) throw new ConvoyError('Pick another rider to swap with.', 400, 'BAD_SWAP');
    const paired = this._pillionPair(me, other);
    if (k === 'PILLION' && !paired) throw new ConvoyError('You can only swap with your own rider or pillion.', 409, 'NOT_PAIRED');
    if (k === 'BIKES' && (me.isCoRiding || other.isCoRiding)) {
      throw new ConvoyError('A pillion has no bike to swap. Swap rider and pillion instead.', 409, 'PILLION_RIDER');
    }
    const t = now();
    const swaps = this._swapsOf(room, t);
    const pair = [me.userId, other.userId].sort().join('|');
    for (const x of swaps.values()) {
      if (x.pair === pair) throw new ConvoyError('A swap between you two is already waiting for an answer.', 409, 'SWAP_PENDING');
    }
    // A few asks per rider per window, so nobody can keep popping prompts on another phone.
    const log = room.swapLog || (room.swapLog = new Map());
    const recent = (log.get(me.userId) || []).filter((x) => t - x < SWAP_RATE_WINDOW_MS);
    if (recent.length >= SWAP_RATE_MAX) throw new ConvoyError('Too many swap requests. Try again in a few minutes.', 409, 'SWAP_RATE'); // 409, not 429: the phone outbox must not keep retrying it
    recent.push(t);
    log.set(me.userId, recent);
    const requestId = `SWP-${crypto.randomBytes(6).toString('hex').toUpperCase()}`;
    const pending = {
      requestId, kind: k, pair, fromUserId: me.userId, fromName: me.name || user.name || '', toUserId: other.userId,
      toName: other.name || '', at: t, expiresAt: t + SWAP_TTL_MS, timer: null,
    };
    swaps.set(requestId, pending);
    this._swapTimer(room, pending, t);
    await this._storeSwaps(room);
    this.emit('userMessage', groupId, other.userId, {
      type: 'SWAP_ASK', groupId, requestId, fromUserId: pending.fromUserId, fromName: pending.fromName, kind: k, expiresAt: pending.expiresAt,
    });
    return { requestId, expiresAt: pending.expiresAt };
  }

  /** The asked rider answers. Only they may; an unknown or expired request is 404 SWAP_EXPIRED. */
  async answerSwap(groupId, user, requestId, accept) {
    const room = await this.getRoom(groupId);
    const id = typeof requestId === 'string' && SWAP_ID.test(requestId) ? requestId : '';
    const swaps = this._swapsOf(room, now());
    const pending = id ? swaps.get(id) : null;
    if (!pending) throw new ConvoyError('This swap request has expired.', 404, 'SWAP_EXPIRED');
    if (pending.toUserId !== user.userId) throw new ConvoyError('Only the rider who was asked can answer.', 403, 'NOT_SWAP_TARGET');
    swaps.delete(id);
    clearTimeout(pending.timer);
    await this._storeSwaps(room);
    if (accept !== true) {
      this.emit('userMessage', groupId, pending.fromUserId, { type: 'SWAP_RESULT', groupId, requestId: id, accepted: false, kind: pending.kind, byUserId: user.userId, byName: pending.toName });
      return { accepted: false };
    }
    // Checked again: someone may have left, the ride ended or the pair split meanwhile.
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const a = room.riders.get(pending.fromUserId), b = room.riders.get(pending.toUserId);
    if (!a || !b) throw new ConvoyError('That rider is not in this convoy.', 404, 'NOT_MEMBER');
    let nextA, nextB;
    const bike = (r) => ({ vehicleNo: r.vehicleNo || '', vehicleType: r.vehicleType || 'Motorcycle', vehicleColor: r.vehicleColor || 'Black' });
    if (pending.kind === 'PILLION') {
      if (!this._pillionPair(a, b)) throw new ConvoyError('You are no longer riding together.', 409, 'NOT_PAIRED');
      const pillion = a.isCoRiding && a.ridingWithUserId === b.userId ? a : b;
      const driver = pillion === a ? b : a;
      const drive = bike(driver);
      const ride = { vehicleNo: 'PILLION', vehicleType: 'Pillion Rider', vehicleColor: pillion.vehicleColor || drive.vehicleColor };
      const newDriver = { ...pillion, ...drive, rideVehicle: drive, isCoRiding: false, ridingWithUserId: '' };
      const newPillion = { ...driver, ...ride, rideVehicle: ride, isCoRiding: true, ridingWithUserId: pillion.userId };
      [nextA, nextB] = pillion === a ? [newDriver, newPillion] : [newPillion, newDriver];
    } else {
      if (a.isCoRiding || b.isCoRiding) throw new ConvoyError('A pillion has no bike to swap.', 409, 'PILLION_RIDER');
      const ba = bike(a), bb = bike(b);
      nextA = { ...a, ...bb, rideVehicle: bb };
      nextB = { ...b, ...ba, rideVehicle: ba };
    }
    room.riders.set(a.userId, nextA);
    room.riders.set(b.userId, nextB);
    this._touch(room);
    for (const r of [nextA, nextB]) {
      // Like a role change: its own document now, the room snapshot follows with the next flush.
      room.dirty.add(r.userId);
      this._schedulePersist(room);
      await this.repo.upsertRider(groupId, r).catch((e) => this.log.warn('[convoys] swap save failed', e.message));
      this._emit(groupId, 'RIDER_UPDATE', { rider: publicRider(r) });
    }
    const who = (r) => ({ userId: r.userId, name: r.name || '', vehicleNo: r.vehicleNo || '', vehicleType: r.vehicleType || '' });
    if (pending.kind === 'PILLION') {
      const ownerOfBike = (r) => r.bikeOwnerId || r.userId;
      // Preserve bikeOwnerId when switching driver and pillion via legacy 3.55 flow.
      const prevDriver = a.isCoRiding ? b : a;
      const prevOwner = ownerOfBike(prevDriver);
      const driverNow = nextA.isCoRiding ? nextB : nextA;
      const pillionNow = nextA.isCoRiding ? nextA : nextB;
      driverNow.bikeOwnerId = prevOwner === driverNow.userId ? '' : prevOwner;
      pillionNow.bikeOwnerId = '';
    } else {
      const oa = a.bikeOwnerId || a.userId;
      const ob = b.bikeOwnerId || b.userId;
      nextA.bikeOwnerId = ob === nextA.userId ? '' : ob;
      nextB.bikeOwnerId = oa === nextB.userId ? '' : oa;
    }
    delete nextA.fuelEstimate;
    delete nextB.fuelEstimate;
    this._emit(groupId, 'SWAP_DONE', { kind: pending.kind, requestId: id, a: who(nextA), b: who(nextB) });
    this.emit('activity', groupId, {
      type: 'VEHICLE_SWAP', user: { userId: a.userId, name: a.name || '' }, kind: pending.kind,
      withUserId: b.userId, withName: b.name || '', vehicleNo: nextA.vehicleNo || '', withVehicleNo: nextB.vehicleNo || '',
    });
    if (pending.kind === 'PILLION') {
      // The co-riding timeline entries follow who is the pillion now.
      for (const r of [nextA, nextB]) this.emit('activity', groupId, { type: 'CORIDE', user: { userId: r.userId, name: r.name || '' }, withUserId: r.isCoRiding ? r.ridingWithUserId : '' });
    }
    this.emit('fleet');
    return { accepted: true, a: who(nextA), b: who(nextB) };
  }

  /** True when one of the two rides pillion with the other. */
  _pillionPair(a, b) {
    return (!!a.isCoRiding && a.ridingWithUserId === b.userId) || (!!b.isCoRiding && b.ridingWithUserId === a.userId);
  }

  /**
   * The room's pending swap asks, following the stored / replicated `meta.pendingSwaps` (asks made or
   * answered on the peer, or before a restart), expired ones dropped (their requesters told, as by
   * the timer). Every ask has a timer on this node.
   */
  _swapsOf(room, t) {
    const swaps = room.swaps || (room.swaps = new Map());
    const stored = room.meta.pendingSwaps && typeof room.meta.pendingSwaps === 'object' ? room.meta.pendingSwaps : {};
    if (room.meta.tripStatus === 'ENDED') {
      for (const x of swaps.values()) clearTimeout(x.timer);
      swaps.clear();
      return swaps;
    }
    for (const [id, x] of swaps) if (!stored[id]) { clearTimeout(x.timer); swaps.delete(id); }
    for (const [id, x] of Object.entries(stored)) {
      if (!SWAP_ID.test(id) || !x || typeof x !== 'object' || !Number.isFinite(x.expiresAt)) continue;
      if (!swaps.has(id)) swaps.set(id, { ...x, requestId: id, timer: null });
      this._swapTimer(room, swaps.get(id), t);
    }
    for (const [id, x] of swaps) if (x.expiresAt <= t) this._expireSwap(room.groupId, id);
    return swaps;
  }

  /** Starts the expiry timer of an ask on this node (once). */
  _swapTimer(room, pending, t, delay = null) {
    if (pending.timer) return;
    const ms = delay ?? Math.max(0, pending.expiresAt - t);
    pending.timer = setTimeout(() => { pending.timer = null; this._expireSwap(room.groupId, pending.requestId); }, ms);
    if (pending.timer.unref) pending.timer.unref();
  }

  /**
   * Writes the room's pending asks into the meta at once (plain objects, no timers), then saves the
   * meta and replicates it to the peer. A failed save is logged: the ask still works on this node.
   */
  async _storeSwaps(room) {
    const plain = {};
    for (const [id, x] of room.swaps || []) {
      const { timer, ...rest } = x;
      plain[id] = rest;
    }
    if (Object.keys(plain).length) room.meta.pendingSwaps = plain; else delete room.meta.pendingSwaps;
    this._touch(room);
    if (this.mirror) this.mirror.replicate(room.groupId, { meta: room.meta });
    await this.repo.saveConvoyMeta(room.meta).catch((e) => this.log.warn('[convoys] swap save failed', e.message));
  }

  /**
   * No answer in time: the requester hears it was not accepted. Told by the node that owns the room;
   * the other node keeps the ask until the owner's change arrives (or takes over after a failover).
   */
  _expireSwap(groupId, requestId) {
    const room = this.rooms.get(groupId);
    const pending = room?.swaps?.get(requestId);
    if (!pending) return;
    clearTimeout(pending.timer);
    pending.timer = null;
    if (this.passive(groupId) && now() - pending.expiresAt < SWAP_TTL_MS) {
      this._swapTimer(room, pending, now(), 5000);
      return;
    }
    room.swaps.delete(requestId);
    this._storeSwaps(room).catch(() => {});
    this.emit('userMessage', groupId, pending.fromUserId, { type: 'SWAP_RESULT', groupId, requestId, accepted: false, kind: pending.kind, expired: true });
  }

  // ------------------------------------------------------ Item 6: unified seat & bike change requests (ask-then-approve)
  async askSeatChange(groupId, user, msg = {}) {
    const room = await this.getRoom(groupId);
    this._requireGroupRide(room);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    if (this._hasOpenEmergency(room)) throw new ConvoyError('An SOS or safety check is in progress. Finish that first.', 409, 'SOS_ACTIVE');
    const me = room.riders.get(user.userId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    const kind = typeof msg.kind === 'string' && SEAT_CHANGE_KINDS.has(msg.kind.toUpperCase()) ? msg.kind.toUpperCase() : '';
    if (!kind) throw new ConvoyError('Unsupported seat change request.', 400, 'BAD_SEAT_CHANGE');
    const legacyErr = msg.legacyPillionErrorCodes === true;
    const targetUserId = typeof msg.targetUserId === 'string' && msg.targetUserId.length <= 64 ? msg.targetUserId : '';
    const handoverToUserId = typeof msg.handoverToUserId === 'string' && msg.handoverToUserId.length <= 64 ? msg.handoverToUserId : '';
    const park = msg.park === true;
    const validated = this._validateSeatChange(room, me.userId, { kind, targetUserId, handoverToUserId, park, legacyErr });
    const t = now();
    const pendingMap = this._seatChangesOf(room, t);
    const involved = new Set([me.userId, ...validated.approvers]);
    for (const x of pendingMap.values()) {
      const otherSet = [x.fromUserId, ...(Array.isArray(x.approvers) ? x.approvers : [])];
      if (otherSet.some((uid) => involved.has(uid))) {
        throw new ConvoyError('One open seat request per rider at a time.', 409, 'SEAT_CHANGE_PENDING');
      }
    }
    const log = room.seatChangeLog || (room.seatChangeLog = new Map());
    const recent = (log.get(me.userId) || []).filter((x) => t - x < SEAT_CHANGE_RATE_WINDOW_MS);
    if (recent.length >= SEAT_CHANGE_RATE_MAX) {
      throw new ConvoyError('Too many seat change requests. Try again in a few minutes.', 409, 'SEAT_CHANGE_RATE');
    }
    recent.push(t);
    log.set(me.userId, recent);
    const requestId = `SCA-${crypto.randomBytes(6).toString('hex').toUpperCase()}`;
    const pending = {
      requestId,
      kind,
      fromUserId: me.userId,
      fromName: me.name || user.name || '',
      targetUserId: validated.target.userId,
      targetName: validated.target.name || '',
      handoverToUserId: validated.handover ? validated.handover.userId : '',
      handoverToName: validated.handover ? (validated.handover.name || '') : '',
      park: !!park,
      approvers: validated.approvers,
      approvals: {},
      at: t,
      expiresAt: t + SEAT_CHANGE_TTL_MS,
      timer: null,
    };
    pendingMap.set(requestId, pending);
    this._seatChangeTimer(room, pending, t);
    await this._storeSeatChanges(room);
    for (const approverId of validated.approvers) {
      const roleForYou = kind === 'BECOME_PILLION'
        ? (approverId === pending.handoverToUserId ? 'TAKE_BIKE' : 'HOST_PILLION')
        : (kind === 'HAND_OVER_BIKE' ? 'TAKE_BIKE' : (kind === 'SIT_PILLION' ? 'HOST_PILLION' : kind));
      this.emit('userMessage', groupId, approverId, {
        type: 'SEAT_CHANGE_ASK',
        groupId,
        requestId,
        kind,
        fromUserId: pending.fromUserId,
        fromName: pending.fromName,
        targetUserId: pending.targetUserId,
        targetName: pending.targetName,
        handoverToUserId: pending.handoverToUserId,
        handoverToName: pending.handoverToName,
        park: pending.park,
        roleForYou,
        approvalsRequired: validated.approvers.length,
        expiresAt: pending.expiresAt,
      });
    }
    return { requestId, expiresAt: pending.expiresAt, approvers: validated.approvers, pending: true };
  }

  _validateSeatChange(room, callerId, { kind, targetUserId, handoverToUserId, park, legacyErr = false }) {
    const me = room.riders.get(callerId);
    if (!me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    if (!targetUserId) {
      throw new ConvoyError(legacyErr ? 'Pick the rider whose bike you sit on.' : 'Pick a rider for this seat change.', 400, legacyErr ? 'BAD_PILLION' : 'BAD_SEAT_CHANGE');
    }
    if (targetUserId === me.userId) {
      throw new ConvoyError(legacyErr ? 'You cannot ride pillion on your own bike.' : 'Pick another rider.', 400, legacyErr ? 'BAD_PILLION' : 'BAD_SEAT_CHANGE');
    }
    const target = room.riders.get(targetUserId);
    if (!target) throw new ConvoyError('That rider is not in this convoy.', 404, 'NOT_MEMBER');
    const mePillion = this._isPillionRecord(me);
    const targetPillion = this._isPillionRecord(target);
    const mySeatedPillion = this._pillionOf(room, me.userId);
    const targetSeatedPillion = this._pillionOf(room, target.userId);

    switch (kind) {
      case 'SWAP_BIKES': {
        if (mePillion || targetPillion) {
          throw new ConvoyError('Both riders need an active bike to swap bikes.', 409, 'PILLION_RIDER');
        }
        return { target, handover: null, approvers: [target.userId] };
      }
      case 'CHANGE_PLACES': {
        if (!this._pillionPair(me, target)) {
          throw new ConvoyError('You can only change places with your own rider or pillion.', 409, 'NOT_PAIRED');
        }
        return { target, handover: null, approvers: [target.userId] };
      }
      case 'SIT_PILLION': {
        if (!mePillion) {
          throw new ConvoyError('Choose whether to hand over or park your own bike first.', 409, 'HAS_OWN_BIKE');
        }
        if (mySeatedPillion) {
          throw new ConvoyError('Someone rides pillion on your bike. Hand it over or unseat first.', 409, 'HAS_PILLION');
        }
        if (targetPillion) {
          throw new ConvoyError('That rider is a pillion and has no bike in this ride.', 409, 'TARGET_PILLION');
        }
        if (me.isCoRiding && me.ridingWithUserId === target.userId) {
          throw new ConvoyError('You are already seated on this bike.', 409, 'ALREADY_SEATED');
        }
        if (targetSeatedPillion && targetSeatedPillion.userId !== me.userId) {
          throw new ConvoyError('That bike already has a pillion.', 409, 'SEAT_TAKEN');
        }
        return { target, handover: null, approvers: [target.userId] };
      }
      case 'HAND_OVER_BIKE': {
        if (mePillion) {
          throw new ConvoyError('You have no active bike to hand over.', 409, 'PILLION_RIDER');
        }
        if (!targetPillion) {
          throw new ConvoyError('That rider already has a bike in this ride.', 409, 'TARGET_HAS_BIKE');
        }
        if (mySeatedPillion && mySeatedPillion.userId !== target.userId) {
          throw new ConvoyError('Your current pillion must approve or unseat before handing over to someone else.', 409, 'HAS_PILLION');
        }
        return { target, handover: null, approvers: [target.userId] };
      }
      case 'BECOME_PILLION': {
        if (mePillion) {
          throw new ConvoyError('You are already without an active bike; ask to sit pillion instead.', 409, 'NOT_RIDING_BIKE');
        }
        if (targetPillion) {
          throw new ConvoyError('That rider has no bike in this ride.', 409, 'TARGET_PILLION');
        }
        if (targetSeatedPillion && targetSeatedPillion.userId !== me.userId) {
          throw new ConvoyError('That bike already has a pillion.', 409, 'SEAT_TAKEN');
        }
        const hasHandover = !!handoverToUserId;
        if (hasHandover === park) {
          throw new ConvoyError('Choose either to hand over your bike or leave it parked.', 400, 'NEED_BIKE_DISPOSAL');
        }
        if (park) {
          if (mySeatedPillion) {
            throw new ConvoyError('Someone rides pillion on your bike. Hand over to them instead of parking.', 409, 'HAS_PILLION');
          }
          return { target, handover: null, approvers: [target.userId] };
        }
        if (handoverToUserId === me.userId || handoverToUserId === target.userId) {
          throw new ConvoyError('Pick another rider to take over your bike.', 400, 'BAD_SEAT_CHANGE');
        }
        const handover = room.riders.get(handoverToUserId);
        if (!handover) throw new ConvoyError('Hand-over rider is not in this convoy.', 404, 'NOT_MEMBER');
        if (!this._isPillionRecord(handover)) {
          throw new ConvoyError('Hand-over rider already has a bike.', 409, 'TARGET_HAS_BIKE');
        }
        if (mySeatedPillion && mySeatedPillion.userId !== handover.userId) {
          throw new ConvoyError('Hand over your bike to the pillion currently seated with you.', 409, 'HAS_PILLION');
        }
        return { target, handover, approvers: [target.userId, handover.userId] };
      }
      default:
        throw new ConvoyError('Unsupported seat change request.', 400, 'BAD_SEAT_CHANGE');
    }
  }

  async answerSeatChange(groupId, user, requestId, accept) {
    const room = await this.getRoom(groupId);
    if (room.meta.tripStatus === 'ENDED') throw new ConvoyError('This ride has ended.', 409, 'TRIP_ENDED');
    const t = now();
    const pendingMap = this._seatChangesOf(room, t);
    const id = typeof requestId === 'string' && SEAT_CHANGE_ID.test(requestId) ? requestId : '';
    const pending = id ? pendingMap.get(id) : null;
    if (!pending) throw new ConvoyError('This seat change request has expired.', 404, 'SEAT_CHANGE_EXPIRED');
    if (!Array.isArray(pending.approvers) || !pending.approvers.includes(user.userId)) {
      throw new ConvoyError('Only the asked rider can answer.', 403, 'NOT_SEAT_TARGET');
    }
    if (this._hasOpenEmergency(room)) {
      throw new ConvoyError('An SOS or safety check is in progress. Finish that first.', 409, 'SOS_ACTIVE');
    }
    const responder = room.riders.get(user.userId);
    const byName = responder?.name || user.name || '';
    if (accept !== true) {
      pendingMap.delete(id);
      clearTimeout(pending.timer);
      await this._storeSeatChanges(room);
      const notifyIds = new Set([pending.fromUserId, ...pending.approvers.filter((uid) => uid !== user.userId)]);
      for (const uid of notifyIds) {
        this.emit('userMessage', groupId, uid, {
          type: 'SEAT_CHANGE_RESULT',
          groupId,
          requestId: id,
          accepted: false,
          kind: pending.kind,
          byUserId: user.userId,
          byName,
          fromUserId: pending.fromUserId,
          fromName: pending.fromName,
        });
      }
      return { accepted: false };
    }
    pending.approvals = { ...(pending.approvals || {}), [user.userId]: true };
    const missing = pending.approvers.filter((uid) => !pending.approvals[uid]);
    if (missing.length > 0) {
      await this._storeSeatChanges(room);
      this.emit('userMessage', groupId, pending.fromUserId, {
        type: 'SEAT_CHANGE_PROGRESS',
        groupId,
        requestId: id,
        kind: pending.kind,
        approvedByUserId: user.userId,
        approvedByName: byName,
        approvedCount: pending.approvers.length - missing.length,
        approvalsRequired: pending.approvers.length,
        remainingUserIds: missing,
      });
      return { accepted: true, pending: true, approvals: Object.keys(pending.approvals) };
    }
    pendingMap.delete(id);
    clearTimeout(pending.timer);
    await this._storeSeatChanges(room);

    // Re-validate seats right before applying (members or seats might have changed while waiting).
    try {
      this._validateSeatChange(room, pending.fromUserId, {
        kind: pending.kind,
        targetUserId: pending.targetUserId,
        handoverToUserId: pending.handoverToUserId,
        park: pending.park,
      });
    } catch (e) {
      this.emit('userMessage', groupId, pending.fromUserId, {
        type: 'SEAT_CHANGE_RESULT',
        groupId,
        requestId: id,
        accepted: false,
        kind: pending.kind,
        reason: e.reason || 'BAD_SEAT_CHANGE',
      });
      throw e;
    }

    return this._applySeatChange(room, pending, t);
  }

  async _applySeatChange(room, pending, t) {
    const groupId = room.groupId;
    const me = room.riders.get(pending.fromUserId);
    const target = room.riders.get(pending.targetUserId);
    const handover = pending.handoverToUserId ? room.riders.get(pending.handoverToUserId) : null;
    const changed = [];
    const bikeFuelHints = {};
    const freshFuelOf = (r) => (r?.fuelEstimate && Number.isFinite(Number(r.fuelEstimate.usableKm)) && (t - (Number(r.fuelEstimate.updatedAt) || 0) < 120000))
      ? Number(r.fuelEstimate.usableKm) : null;
    const ownerOf = (r) => (r && r.bikeOwnerId) ? r.bikeOwnerId : r.userId;

    switch (pending.kind) {
      case 'SWAP_BIKES': {
        const ba = this._bikeDetailsOf(me);
        const bb = this._bikeDetailsOf(target);
        const ownerA = ownerOf(me);
        const ownerB = ownerOf(target);
        const fuelA = freshFuelOf(me);
        const fuelB = freshFuelOf(target);
        if (fuelB !== null) bikeFuelHints[me.userId] = fuelB;
        if (fuelA !== null) bikeFuelHints[target.userId] = fuelA;
        const nextMe = { ...me, ...bb, rideVehicle: bb, bikeOwnerId: ownerB === me.userId ? '' : ownerB, bikeParked: false };
        const nextTarget = { ...target, ...ba, rideVehicle: ba, bikeOwnerId: ownerA === target.userId ? '' : ownerA, bikeParked: false };
        delete nextMe.fuelEstimate;
        delete nextTarget.fuelEstimate;
        changed.push(nextMe, nextTarget);
        this.emit('activity', groupId, {
          type: 'VEHICLE_SWAP', user: { userId: me.userId, name: me.name || '' }, kind: 'BIKES',
          withUserId: target.userId, withName: target.name || '', vehicleNo: nextMe.vehicleNo || '', withVehicleNo: nextTarget.vehicleNo || '',
        });
        break;
      }
      case 'CHANGE_PLACES': {
        const pillion = me.isCoRiding && me.ridingWithUserId === target.userId ? me : target;
        const driver = pillion === me ? target : me;
        const drive = this._bikeDetailsOf(driver);
        const driveOwner = ownerOf(driver);
        const driverFuel = freshFuelOf(driver);
        if (driverFuel !== null) bikeFuelHints[pillion.userId] = driverFuel;
        const ride = this._pillionBikeRecord(driver, drive.vehicleColor);
        const nextDriver = {
          ...pillion, ...drive, rideVehicle: drive,
          isCoRiding: false, ridingWithUserId: '', pillionSeatAt: 0, bikeParked: false,
          bikeOwnerId: driveOwner === pillion.userId ? '' : driveOwner,
        };
        const nextPillion = {
          ...driver, ...ride, rideVehicle: ride,
          isCoRiding: true, ridingWithUserId: pillion.userId, pillionSeatAt: t, bikeParked: !!driver.bikeParked, bikeOwnerId: '',
        };
        delete nextDriver.fuelEstimate;
        delete nextPillion.fuelEstimate;
        changed.push(nextDriver, nextPillion);
        this.emit('activity', groupId, {
          type: 'VEHICLE_SWAP', user: { userId: me.userId, name: me.name || '' }, kind: 'PILLION',
          withUserId: target.userId, withName: target.name || '', vehicleNo: nextDriver.vehicleNo || '', withVehicleNo: nextPillion.vehicleNo || '',
        });
        for (const r of [nextDriver, nextPillion]) {
          this.emit('activity', groupId, { type: 'CORIDE', user: { userId: r.userId, name: r.name || '' }, withUserId: r.isCoRiding ? r.ridingWithUserId : '' });
        }
        break;
      }
      case 'SIT_PILLION': {
        if (me.isCoRiding && me.ridingWithUserId && room.riders.has(me.ridingWithUserId)) {
          this._emit(groupId, 'PILLION_UNSEATED', {
            pillion: this._who(me), rider: this._who(room.riders.get(me.ridingWithUserId)), reason: 'MOVED', byUserId: me.userId,
          });
        }
        const pRec = this._pillionBikeRecord(me);
        const nextMe = {
          ...me, ...pRec, rideVehicle: pRec,
          isCoRiding: true, ridingWithUserId: target.userId, pillionSeatAt: t, bikeOwnerId: '',
        };
        delete nextMe.fuelEstimate;
        changed.push(nextMe);
        const targetFuel = freshFuelOf(target);
        if (targetFuel !== null) bikeFuelHints[me.userId] = targetFuel;
        this._emit(groupId, 'PILLION_SEATED', {
          pillion: this._who(nextMe),
          rider: { ...this._who(target), vehicleModel: target.vehicleModel || '', vehicleColor: target.vehicleColor || '', vehicleKind: target.vehicleKind || '' },
          at: t, declineBy: t, approved: true,
        });
        this.emit('activity', groupId, { type: 'CORIDE', user: { userId: me.userId, name: me.name || '' }, withUserId: target.userId });
        break;
      }
      case 'HAND_OVER_BIKE': {
        if (target.isCoRiding && target.ridingWithUserId && target.ridingWithUserId !== me.userId && room.riders.has(target.ridingWithUserId)) {
          this._emit(groupId, 'PILLION_UNSEATED', {
            pillion: this._who(target), rider: this._who(room.riders.get(target.ridingWithUserId)), reason: 'MOVED', byUserId: me.userId,
          });
        }
        const bike = this._bikeDetailsOf(me);
        const owner = ownerOf(me);
        const myFuel = freshFuelOf(me);
        if (myFuel !== null) bikeFuelHints[target.userId] = myFuel;
        const pRec = this._pillionBikeRecord(me, bike.vehicleColor);
        const nextTarget = {
          ...target, ...bike, rideVehicle: bike,
          isCoRiding: false, ridingWithUserId: '', pillionSeatAt: 0, bikeParked: false,
          bikeOwnerId: owner === target.userId ? '' : owner,
        };
        const nextMe = {
          ...me, ...pRec, rideVehicle: pRec,
          isCoRiding: false, ridingWithUserId: '', pillionSeatAt: 0, bikeParked: false, bikeOwnerId: '',
        };
        delete nextTarget.fuelEstimate;
        delete nextMe.fuelEstimate;
        changed.push(nextTarget, nextMe);
        if (target.isCoRiding) {
          this.emit('activity', groupId, { type: 'CORIDE', user: { userId: target.userId, name: target.name || '' }, withUserId: '' });
        }
        break;
      }
      case 'BECOME_PILLION': {
        const myBike = this._bikeDetailsOf(me);
        const myOwner = ownerOf(me);
        const myFuel = freshFuelOf(me);
        const targetFuel = freshFuelOf(target);
        if (targetFuel !== null) bikeFuelHints[me.userId] = targetFuel;
        const pRec = this._pillionBikeRecord(me, myBike.vehicleColor);
        const nextMe = {
          ...me, ...pRec, rideVehicle: pRec,
          isCoRiding: true, ridingWithUserId: target.userId, pillionSeatAt: t,
          bikeParked: !!pending.park,
          ...(pending.park ? { parkedBike: myBike } : {}),
          bikeOwnerId: '',
        };
        delete nextMe.fuelEstimate;
        if (handover) {
          if (handover.isCoRiding && handover.ridingWithUserId && handover.ridingWithUserId !== me.userId && room.riders.has(handover.ridingWithUserId)) {
            this._emit(groupId, 'PILLION_UNSEATED', {
              pillion: this._who(handover), rider: this._who(room.riders.get(handover.ridingWithUserId)), reason: 'MOVED', byUserId: me.userId,
            });
          }
          if (myFuel !== null) bikeFuelHints[handover.userId] = myFuel;
          const nextHandover = {
            ...handover, ...myBike, rideVehicle: myBike,
            isCoRiding: false, ridingWithUserId: '', pillionSeatAt: 0, bikeParked: false,
            bikeOwnerId: myOwner === handover.userId ? '' : myOwner,
          };
          delete nextHandover.fuelEstimate;
          if (handover.isCoRiding) {
            this.emit('activity', groupId, { type: 'CORIDE', user: { userId: handover.userId, name: handover.name || '' }, withUserId: '' });
          }
          changed.push(nextHandover);
        }
        changed.push(nextMe);
        this.emit('activity', groupId, { type: 'CORIDE', user: { userId: me.userId, name: me.name || '' }, withUserId: target.userId });
        break;
      }
    }

    for (const r of changed) {
      room.riders.set(r.userId, r);
      room.dirty.add(r.userId);
      this._schedulePersist(room);
      await this.repo.upsertRider(groupId, r).catch((e) => this.log.warn('[convoys] seat change save failed', e.message));
      this._emit(groupId, 'RIDER_UPDATE', { rider: publicRider(r) });
    }
    this._touch(room);
    const byUid = new Map(changed.map((r) => [r.userId, r]));
    const leadInfoLine = this._seatLeadInfoLine({
      kind: pending.kind,
      fromRider: byUid.get(me.userId) || me,
      targetRider: byUid.get(target.userId) || target,
      handoverRider: handover ? (byUid.get(handover.userId) || handover) : null,
      park: !!pending.park,
    });
    const summaryRiders = changed.map((r) => ({ userId: r.userId, name: r.name || '', vehicleNo: r.vehicleNo || '', vehicleType: r.vehicleType || '', bikeParked: !!r.bikeParked, bikeOwnerId: r.bikeOwnerId || '' }));
    this._emit(groupId, 'SEAT_CHANGED', {
      kind: pending.kind,
      requestId: pending.requestId,
      fromUserId: me.userId,
      fromName: me.name || '',
      targetUserId: target.userId,
      targetName: target.name || '',
      handoverToUserId: handover ? handover.userId : '',
      handoverToName: handover ? (handover.name || '') : '',
      park: !!pending.park,
      leadInfoLine,
      ...(Object.keys(bikeFuelHints).length ? { bikeFuelHints } : {}),
      riders: summaryRiders,
    });
    this.emit('fleet');
    return { accepted: true, kind: pending.kind, leadInfoLine, riders: summaryRiders };
  }

  _seatLeadInfoLine({ kind, fromRider, targetRider, handoverRider, park }) {
    const f = firstNameOf(fromRider?.name) || 'Rider';
    const r = firstNameOf(targetRider?.name) || 'Rider';
    const h = firstNameOf(handoverRider?.name) || 'Rider';
    switch (kind) {
      case 'SWAP_BIKES': return `${f} and ${r} swapped bikes`;
      case 'CHANGE_PLACES': return fromRider && !fromRider.isCoRiding ? `${f} now rides; ${r} rides pillion` : `${r} now rides; ${f} rides pillion`;
      case 'SIT_PILLION': return `${f} now rides pillion with ${r}`;
      case 'HAND_OVER_BIKE': return `${r} now rides ${f}'s bike`;
      case 'BECOME_PILLION':
        if (park) return `${f} parked their bike and rides pillion with ${r}`;
        return `${f} rides pillion with ${r}; ${h} now rides ${f}'s bike`;
      default: return 'Seat change applied';
    }
  }

  _seatChangesOf(room, t) {
    const map = room.seatChanges || (room.seatChanges = new Map());
    const stored = room.meta.pendingSeatChanges && typeof room.meta.pendingSeatChanges === 'object' ? room.meta.pendingSeatChanges : {};
    if (room.meta.tripStatus === 'ENDED') {
      for (const x of map.values()) clearTimeout(x.timer);
      map.clear();
      return map;
    }
    for (const [id, x] of map) if (!stored[id]) { clearTimeout(x.timer); map.delete(id); }
    for (const [id, x] of Object.entries(stored)) {
      if (!SEAT_CHANGE_ID.test(id) || !x || typeof x !== 'object' || !Number.isFinite(x.expiresAt)) continue;
      if (!map.has(id)) map.set(id, { ...x, requestId: id, timer: null });
      this._seatChangeTimer(room, map.get(id), t);
    }
    for (const [id, x] of map) if (x.expiresAt <= t) this._expireSeatChange(room.groupId, id);
    return map;
  }

  _seatChangeTimer(room, pending, t, delay = null) {
    if (pending.timer) return;
    const ms = delay ?? Math.max(0, pending.expiresAt - t);
    pending.timer = setTimeout(() => { pending.timer = null; this._expireSeatChange(room.groupId, pending.requestId); }, ms);
    if (pending.timer.unref) pending.timer.unref();
  }

  async _storeSeatChanges(room) {
    const plain = {};
    for (const [id, x] of room.seatChanges || []) {
      const { timer, ...rest } = x;
      plain[id] = rest;
    }
    if (Object.keys(plain).length) room.meta.pendingSeatChanges = plain; else delete room.meta.pendingSeatChanges;
    this._touch(room);
    if (this.mirror) this.mirror.replicate(room.groupId, { meta: room.meta });
    await this.repo.saveConvoyMeta(room.meta).catch((e) => this.log.warn('[convoys] seat change save failed', e.message));
  }

  _expireSeatChange(groupId, requestId) {
    const room = this.rooms.get(groupId);
    const pending = room?.seatChanges?.get(requestId);
    if (!pending) return;
    clearTimeout(pending.timer);
    pending.timer = null;
    if (this.passive(groupId) && now() - pending.expiresAt < SEAT_CHANGE_TTL_MS) {
      this._seatChangeTimer(room, pending, now(), 5000);
      return;
    }
    room.seatChanges.delete(requestId);
    this._storeSeatChanges(room).catch(() => {});
    this.emit('userMessage', groupId, pending.fromUserId, {
      type: 'SEAT_CHANGE_RESULT', groupId, requestId, accepted: false, kind: pending.kind, expired: true,
    });
  }

  async _cancelSeatChangesFor(room, userId) {
    const map = room?.seatChanges;
    if (!map || !map.size) return;
    let changed = false;
    for (const [id, x] of [...map.entries()]) {
      if (x.fromUserId === userId || (Array.isArray(x.approvers) && x.approvers.includes(userId))) {
        clearTimeout(x.timer);
        map.delete(id);
        changed = true;
      }
    }
    if (changed) await this._storeSeatChanges(room);
  }

  // ------------------------------------------------------ outbox dedupe (3.14)
  /** True when this rider's message with this clientId was already applied in this room. */
  seenClientId(room, userId, clientId, type) {
    const map = room.clientIds || (room.clientIds = new Map());
    const k = `${userId}:${clientId}`;
    const at = map.get(k);
    if (at !== undefined) {
      if (now() - at <= config.clientIdTtlH * 3600000) return true;
      map.delete(k);
    }
    // Chat survives a gateway restart: the stored messages carry their clientId (one not stored yet is not "seen").
    if (type === 'CHAT') return room.messages.some((m) => m.senderId === userId && m.clientId === clientId && !(room.unsaved && room.unsaved.has(m.messageId)));
    return false;
  }

  rememberClientId(room, userId, clientId) {
    const map = room.clientIds || (room.clientIds = new Map());
    const k = `${userId}:${clientId}`;
    map.delete(k);
    map.set(k, now());
    if (this.mirror) this.mirror.replicate(room.groupId, { cids: [[k, map.get(k)]] });
    const cutoff = now() - config.clientIdTtlH * 3600000;
    for (const [key, at] of map) { if (at >= cutoff && map.size <= config.clientIdCache) break; map.delete(key); }
  }

  // ------------------------------------------------------ SMS roster (3.14)
  /**
   * Phone numbers for the caller's own SMS fallback during a live ride: every other rider with a
   * usable number who did not opt out (user id, role and number only), plus the caller's own
   * emergency contact. Built from memory. Throws 403 NOT_MEMBER / 409 RIDE_NOT_ACTIVE.
   */
  async emergencyRoster(groupId, userId) {
    const gid = typeof groupId === 'string' && groupId.length <= 64 ? groupId : '';
    let room = gid ? this.rooms.get(gid) : null;
    if (gid && !room) {
      // Only live convoys are loaded into memory; an ended one answers from its stored record.
      const meta = await this.repo.getConvoyMeta(gid);
      if (meta && ACTIVE_STATUSES.includes(meta.tripStatus)) room = await this.getRoom(gid, { required: false });
      else if (meta && meta.members?.[userId] && !(meta.members[userId].leftAt >= (meta.members[userId].joinedAt || 0))) {
        throw new ConvoyError('The ride is not active.', 409, 'RIDE_NOT_ACTIVE');
      }
    }
    const me = room?.riders.get(userId);
    if (!room || !me) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    if (!LIVE_STATUSES.includes(room.meta.tripStatus)) throw new ConvoyError('The ride is not active.', 409, 'RIDE_NOT_ACTIVE');
    const t = now();
    const mine = digits(validPhone(me.phone));
    const seen = new Set(mine ? [mine] : []);
    const rank = (r) => (r.role === 'LEAD' || room.meta.createdByUserId === r.userId ? 0 : r.role === 'SWEEPER' ? 1 : 2);
    const members = [];
    for (const r of [...room.riders.values()].sort((a, b) => rank(a) - rank(b))) {
      if (r.userId === userId || r.smsOptOut === true) continue;
      const phone = validPhone(r.phone);
      const key = digits(phone);
      if (!phone || seen.has(key)) continue;
      seen.add(key);
      members.push({ userId: r.userId, role: rank(r) === 0 ? 'LEAD' : (r.role || 'PACK'), phone });
    }
    const contactPhone = validPhone(me.emergencyContact);
    return {
      groupId: room.groupId, generatedAt: t, validUntil: t + config.rosterValidH * 3600000, cap: config.smsMaxRecipients,
      members,
      emergencyContact: contactPhone ? { name: String(me.emergencyContactName || ''), phone: contactPhone } : null,
    };
  }

  // ------------------------------------------------------ admin emergencies (3.14)
  /** Every open alert in every live convoy, newest first. No medical info, no phone numbers. */
  async emergencies() {
    const metas = await this.repo.listActiveConvoyMeta();
    const out = [];
    const seen = new Set();
    const rooms = [];
    for (const m of metas) {
      const room = await this.getRoom(m.groupId, { required: false });
      if (room) { rooms.push(room); seen.add(room.groupId); }
    }
    for (const room of this.rooms.values()) if (!seen.has(room.groupId)) rooms.push(room);
    for (const room of rooms) {
      if (!ACTIVE_STATUSES.includes(room.meta.tripStatus)) continue;
      const leadId = room.meta.createdByUserId && room.riders.has(room.meta.createdByUserId)
        ? room.meta.createdByUserId
        : [...room.riders.values()].find((r) => r.role === 'LEAD')?.userId;
      const lead = leadId ? { userId: leadId, name: room.riders.get(leadId)?.name || '' } : null;
      for (const a of room.alerts.values()) {
        if (a.resolved) continue;
        const rider = room.riders.get(a.userId);
        const sum = this._summary(room.groupId, a.alertId);
        const net = sum?.network;
        const u = await this.repo.findUserById(a.userId).catch(() => null);
        out.push({
          status: statusOf(a), source: sourceOf(a), severity: a.severity || severityOf(a.alertType, sourceOf(a)),
          network: net
            ? { state: net.state, stage: net.stage, notified: net.notified, responders: net.responders.map((x) => ({ name: x.name, status: x.status, etaS: x.etaS ?? null })) }
            : { state: 'OFF', stage: 0, notified: 0, responders: [] },
          falseAlarms30d: falseAlarmCount(u, now()),
          // v3.62 part D (item 30): own SOS cancelled in the 24 h before this one (>= 3 only; a note, never a limit).
          frequentFalseAlarms: Number(a.frequentFalseAlarms) || 0,
          groupId: room.groupId, convoyName: room.meta.name || '', alertId: a.alertId, alertType: a.alertType || 'EMERGENCY', auto: !!a.auto,
          userId: a.userId, userName: a.userName || rider?.name || '', lat: a.lat || 0, lng: a.lng || 0,
          startedAt: a.timestamp || 0, occurredAt: a.occurredAt || a.timestamp || 0,
          presence: rider?.presence || '', lastSeenAt: rider?.lastSeenEpochMs || 0, riders: room.riders.size, lead,
          responders: respondersList(a.responders),
        });
      }
    }
    return out.sort((x, y) => y.startedAt - x.startedAt);
  }

  // ------------------------------------------------------ stops / config
  /**
   * Logs one rider's arrival / departure / pass at a planned stop (stopId) or
   * the destination (stopId null). Marks the stop visited once every rider
   * currently in the convoy has reached it. Returns { allReachedNow, count }.
   */
  async recordVisit(groupId, stopId, rider, patch) {
    const room = this.rooms.get(groupId);
    if (!room) return null;
    const entry = (prev) => ({ ...(prev || {}), name: rider.name, ...patch });
    const everyone = [...room.riders.keys()];
    let allReachedNow = false;
    if (stopId) {
      const stop = (room.meta.stopPoints || []).find((s) => s.stopId === stopId);
      if (!stop) return null;
      const arrivals = { ...(stop.arrivals || {}), [rider.userId]: entry(stop.arrivals?.[rider.userId]) };
      const all = everyone.length > 0 && everyone.every((u) => arrivals[u]?.arrivedAt);
      allReachedNow = all && !stop.isVisited;
      room.meta.stopPoints = room.meta.stopPoints.map((s) => (s.stopId === stopId ? { ...s, arrivals, ...(all ? { isVisited: true, visitedAt: s.visitedAt || now() } : {}) } : s));
      this._touch(room);
      await this.repo.saveConvoyMeta(room.meta);
      this._emit(groupId, 'STOPS', { stopPoints: room.meta.stopPoints });
    } else {
      const arrivals = { ...(room.meta.destinationArrivals || {}), [rider.userId]: entry(room.meta.destinationArrivals?.[rider.userId]) };
      const all = everyone.length > 0 && everyone.every((u) => arrivals[u]?.arrivedAt);
      allReachedNow = all && !room.meta.destinationAllReachedAt;
      room.meta.destinationArrivals = arrivals;
      if (allReachedNow) room.meta.destinationAllReachedAt = now();
      this._touch(room);
      await this.repo.saveConvoyMeta(room.meta);
      this._emit(groupId, 'DESTINATION_ARRIVALS', { destinationArrivals: arrivals, allReachedAt: room.meta.destinationAllReachedAt || 0 });
    }
    return { allReachedNow, count: everyone.length };
  }

  /**
   * Lead rights (pause / resume, riding roles, stops and route, regroup, buddy pairs, live links of
   * others, hazard broadcast): the Trip owner, a platform master admin, or a Lead the owner picked.
   * 3.55 (owner decision, Nov 9): the Trip head is NOT here. A trip head who also rides as a picked
   * Lead keeps these rights by that riding role. With automatic roles on, the riding LEAD is simply
   * whoever is at the front, so it does not carry the lead's rights.
   */
  isLead(room, user) {
    const rider = room.riders.get(user.userId);
    const isOwner = room.meta.tripOwnerUserId === user.userId || room.meta.createdByUserId === user.userId;
    const ridingLead = rider?.role === 'LEAD' && room.meta.autoRoles !== true;
    return user.role === 'MASTER_ADMIN' || isOwner || ridingLead;
  }

  /** The Trip head of this trip (secondary owner chosen by the Trip owner). */
  isTripHead(room, user) {
    return !!room?.meta?.tripHeadUserId && !!user && room.meta.tripHeadUserId === user.userId;
  }

  /**
   * Group settings (CONFIG: speed limits, thresholds, voice, visibility, feature policy, public ride,
   * automatic roles): everyone with lead rights, plus the Trip head. 3.55 owner decision: changing
   * the trip's settings is the only extra power of the Trip head.
   */
  canChangeSettings(room, user) {
    if (!room || !user) return false;
    return this.isLead(room, user) || this.isTripHead(room, user);
  }

  /**
   * Management rights of this trip (end the trip, remove riders): the Trip owner (creator) and
   * platform admins (ADMIN, MASTER_ADMIN). 3.55 owner decision: the Trip head can NOT end the trip
   * or remove riders; choosing the Trip head stays with the Trip owner. Riding roles never give these.
   */
  canManage(room, user) {
    if (!room || !user) return false;
    const m = room.meta;
    return user.role === 'ADMIN' || user.role === 'MASTER_ADMIN'
      || (m.tripOwnerUserId || m.createdByUserId) === user.userId || m.createdByUserId === user.userId;
  }

  _requireMember(room, user) {
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
  }

  _requireLead(room, user) {
    this._requireMember(room, user);
    if (!this.isLead(room, user)) throw new ConvoyError('Only the Trip owner or Lead can do this.', 403, 'NOT_LEAD');
  }

  async _saveStops(room, { route = true } = {}) {
    // Keep orderIndex 1..n in list order.
    room.meta.stopPoints = (room.meta.stopPoints || []).map((s, i) => ({ ...s, orderIndex: i + 1 }));
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(room.groupId, 'STOPS', { stopPoints: room.meta.stopPoints });
    if (route) this.recomputeRoute(room.groupId).catch((e) => this.log.warn('[convoys] route failed', e.message));
  }

  /**
   * The lead adds a planned stop; anyone else's stop becomes a suggestion the lead accepts or declines.
   * Lead only, optional: `insertBefore` (a stopId) puts the stop before that stop instead of at the end
   * (riding order), and `replaceStopId` removes an open (planned, not visited) MEETING stop in the same
   * change when the new stop is a MEETING stop ("Meet here" moves the meeting point). Unknown ids are ignored.
   */
  async addStop(groupId, user, p) {
    const room = await this.getRoom(groupId);
    this._requireMember(room, user);
    const lead = this.isLead(room, user);
    let list = [...(room.meta.stopPoints || [])];
    const [stop] = sanitizeStops([p], { by: user, status: lead ? 'PLANNED' : 'SUGGESTED' });
    if (!stop) throw new ConvoyError('Pick a place for the stop.');
    if (lead && stop.category === 'MEETING' && typeof p.replaceStopId === 'string' && p.replaceStopId) {
      list = list.filter((s) => !(s.stopId === p.replaceStopId && s.category === 'MEETING' && s.status === 'PLANNED' && !s.isVisited));
    }
    if (list.length >= MAX_STOPS) throw new ConvoyError(`A trip can have at most ${MAX_STOPS} stops.`);
    const at = lead && typeof p.insertBefore === 'string' && p.insertBefore ? list.findIndex((s) => s.stopId === p.insertBefore) : -1;
    if (at >= 0) list.splice(at, 0, stop); else list.push(stop);
    room.meta.stopPoints = list;
    await this._saveStops(room, { route: lead });
    this.emit('activity', groupId, { type: lead ? 'STOP_ADDED' : 'STOP_SUGGESTED', user, stop });
    return stop;
  }

  async suggestStop(groupId, user, p) {
    const room = await this.getRoom(groupId);
    this._requireMember(room, user);
    const [stop] = sanitizeStops([p], { by: user, status: 'SUGGESTED' });
    if (!stop) throw new ConvoyError('Pick a place for the stop.');
    if ((room.meta.stopPoints || []).length >= MAX_STOPS) throw new ConvoyError(`A trip can have at most ${MAX_STOPS} stops.`);
    room.meta.stopPoints = [...(room.meta.stopPoints || []), stop];
    await this._saveStops(room, { route: false });
    this.emit('activity', groupId, { type: 'STOP_SUGGESTED', user, stop });
    return stop;
  }

  /** Lead: accept (becomes a planned stop) or decline (removed) a suggestion. */
  async decideStop(groupId, user, stopId, accept) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    const stop = (room.meta.stopPoints || []).find((s) => s.stopId === stopId);
    if (!stop || stop.status !== 'SUGGESTED') throw new ConvoyError('That suggestion is no longer open.', 404);
    if (accept) {
      room.meta.stopPoints = room.meta.stopPoints.map((s) => (s.stopId === stopId ? { ...s, status: 'PLANNED', acceptedBy: user.userId } : s));
    } else {
      room.meta.stopPoints = room.meta.stopPoints.filter((s) => s.stopId !== stopId);
    }
    await this._saveStops(room, { route: accept });
    if (accept) this.emit('activity', groupId, { type: 'STOP_ADDED', user, stop: { ...stop, status: 'PLANNED' }, suggestedBy: stop.suggestedByName });
    return true;
  }

  async removeStop(groupId, user, stopId) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    const before = (room.meta.stopPoints || []).length;
    room.meta.stopPoints = (room.meta.stopPoints || []).filter((s) => s.stopId !== stopId);
    if (room.meta.stopPoints.length === before) return false;
    await this._saveStops(room);
    this.emit('activity', groupId, { type: 'ROUTE_CHANGED', user, change: 'STOP_REMOVED' });
    return true;
  }

  async skipStop(groupId, user, stopId) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    const stop = (room.meta.stopPoints || []).find((s) => s.stopId === stopId);
    if (!stop) throw new ConvoyError('Stop not found.', 404);
    room.meta.stopPoints = room.meta.stopPoints.map((s) => (s.stopId === stopId ? { ...s, status: 'SKIPPED', skippedBy: user.userId } : s));
    await this._saveStops(room);
    this.emit('activity', groupId, { type: 'STOP_SKIPPED', user, stop });
    return true;
  }

  /** Lead: new stop order (list of stopIds). Unknown ids are ignored; stops not listed keep their place at the end. */
  async reorderStops(groupId, user, order) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    const ids = Array.isArray(order) ? order.map(String) : [];
    const byId = new Map((room.meta.stopPoints || []).map((s) => [s.stopId, s]));
    const next = [];
    for (const id of ids) if (byId.has(id)) { next.push(byId.get(id)); byId.delete(id); }
    room.meta.stopPoints = [...next, ...byId.values()];
    await this._saveStops(room);
    this.emit('activity', groupId, { type: 'ROUTE_CHANGED', user, change: 'STOPS_REORDERED' });
    return room.meta.stopPoints;
  }

  /** Lead: change the start and/or the destination. */
  async setRoute(groupId, user, { start, destination } = {}) {
    const room = await this.getRoom(groupId);
    this._requireLead(room, user);
    const s = sanitizePlace(start);
    const d = sanitizePlace(destination);
    if (!s && !d) throw new ConvoyError('Pick a place.');
    if (s) { room.meta.start = s; room.meta.startLocationName = s.name || room.meta.startLocationName; }
    if (d) { room.meta.destinationLat = d.lat; room.meta.destinationLng = d.lng; room.meta.destinationName = d.name || 'Destination'; }
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'DESTINATION', {
      destinationName: room.meta.destinationName, destinationLat: room.meta.destinationLat, destinationLng: room.meta.destinationLng,
      start: room.meta.start || null, startLocationName: room.meta.startLocationName || '',
    });
    this.emit('activity', groupId, { type: 'ROUTE_CHANGED', user, change: d ? 'DESTINATION' : 'START', place: d || s });
    this.recomputeRoute(groupId).catch((e) => this.log.warn('[convoys] route failed', e.message));
    return true;
  }

  /** Waypoints: start, planned (not skipped, not suggested, not yet visited) stops in order, destination. */
  routeWaypoints(meta) {
    const wp = [];
    if (meta.start) wp.push({ lat: meta.start.lat, lng: meta.start.lng });
    for (const s of meta.stopPoints || []) {
      if (s.status === 'SUGGESTED' || s.status === 'SKIPPED') continue;
      wp.push({ lat: s.lat, lng: s.lng, stopId: s.stopId });
    }
    // v3.64 round trip: out to the turnaround, then back to the start (the destination).
    if (meta.roundTrip && meta.turnaround && Number.isFinite(meta.turnaround.lat)) wp.push({ lat: meta.turnaround.lat, lng: meta.turnaround.lng });
    if (meta.destinationLat || meta.destinationLng) wp.push({ lat: meta.destinationLat, lng: meta.destinationLng });
    return wp.length > 25 ? [...wp.slice(0, 24), wp[wp.length - 1]] : wp;
  }

  /**
   * Computes the driving route through every waypoint (free OSRM through the
   * gateway cache). If the routing service is unavailable the route is the
   * straight line between the points, marked approximate, so the app always
   * has something to show and measure against.
   */
  async recomputeRoute(groupId, { attempt = 0 } = {}) {
    const room = await this.getRoom(groupId, { required: false });
    if (!room) return null;
    const wp = this.routeWaypoints(room.meta);
    const seq = (this.routeSeq.get(groupId) || 0) + 1;
    this.routeSeq.set(groupId, seq);
    if (wp.length < 2) {
      room.meta.route = null;
      await this.repo.saveConvoyMeta(room.meta);
      this._emit(groupId, 'ROUTE', { route: null });
      return null;
    }
    let r = null;
    if (this.router) {
      try { r = await this.router(wp); } catch { r = null; }
    }
    if (this.routeSeq.get(groupId) !== seq || !this.rooms.has(groupId)) return null; // a newer request won
    const route = r ? { ...r, approximate: false } : straightRoute(wp);
    route.waypoints = wp;
    route.computedAt = now();
    room.meta.route = route;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'ROUTE', { route: publicRoute(route) });
    // v3.64 (field report "planned route slow / no re-route"): a straight-line fallback used to stay for the
    // whole ride (no turns, no re-route: the app never re-routes off an approximate line). Ask the routing
    // service again a few times in the background; a newer route request or a closed room stops it.
    const retryMs = this.routeRetryMs || ROUTE_RETRY_MS;
    if (route.approximate && this.router && attempt < retryMs.length) {
      const t = setTimeout(() => {
        if (this.routeSeq.get(groupId) !== seq || !this.rooms.has(groupId)) return;
        this.recomputeRoute(groupId, { attempt: attempt + 1 }).catch((e) => this.log.warn('[convoys] route retry failed', e.message));
      }, retryMs[attempt]);
      t.unref?.();
    }
    return route;
  }

  async setStopVisited(groupId, user, stopId, isVisited) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    room.meta.stopPoints = (room.meta.stopPoints || []).map((s) => (s.stopId === stopId ? { ...s, isVisited: !!isVisited } : s));
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'STOPS', { stopPoints: room.meta.stopPoints });
  }

  async setRegroup(groupId, user, payload = {}) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    this._requireGroupRide(room);
    const rider = room.riders.get(user.userId);
    // Trip owner, a Lead the owner picked (isLead: never an automatic front rider), or the sweeper.
    // 3.55: not the Trip head as such (settings only), unless they ride as that Lead or sweeper.
    const isLeadOrSweeper = this.isLead(room, user) || rider.role === 'SWEEPER';
    if (!isLeadOrSweeper) {
      throw new ConvoyError('Only the Trip owner, Lead or sweeper can set a regroup point.', 403, 'NOT_AUTHORIZED');
    }
    const lat = num(payload.lat);
    const lng = num(payload.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
      throw new ConvoyError('Valid coordinates required for regroup point.', 400);
    }
    const t = now();
    const regroup = {
      regroupId: `RG-${shortId(4)}`,
      stopId: payload.stopId ? String(payload.stopId) : null,
      lat: clampLat(lat),
      lng: clampLng(lng),
      name: String(payload.name || 'Regroup Ahead').trim().slice(0, 100) || 'Regroup Ahead',
      suggestedByUserId: user.userId,
      suggestedByName: user.name || rider.name || '',
      targetAction: String(payload.targetAction || 'PULL_OVER_AND_WAIT').slice(0, 50),
      targetKmh: Number.isFinite(num(payload.targetKmh)) ? Math.round(num(payload.targetKmh)) : 40,
      createdAt: t,
      expiresAt: t + (config.regroupTimeoutMin || 25) * 60000,
      resolved: false,
    };
    room.regroup = regroup;
    room.meta.activeRegroup = regroup;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'REGROUP_ACTIVE', { groupId, regroup });
    this.emit('activity', groupId, {
      type: 'REGROUP_INITIATED',
      user,
      lat: regroup.lat,
      lng: regroup.lng,
      placeName: regroup.name,
      regroup,
    });
    return regroup;
  }

  async clearRegroup(groupId, user, reason = 'COMPLETED') {
    const room = await this.getRoom(groupId, { required: false });
    if (!room || (!room.regroup && !room.meta?.activeRegroup)) return null;
    const prev = room.regroup || room.meta.activeRegroup;
    room.regroup = null;
    delete room.meta.activeRegroup;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    const completedAt = now();
    this._emit(groupId, 'REGROUP_COMPLETED', {
      groupId,
      regroup: prev,
      reason,
      completedAt,
    });
    this.emit('activity', groupId, {
      type: 'REGROUP_COMPLETED',
      user: user || { userId: 'SYSTEM', name: 'System' },
      lat: prev ? prev.lat : null,
      lng: prev ? prev.lng : null,
      placeName: prev ? prev.name : '',
      reason,
      completedAt,
    });
    return prev;
  }

  /**
   * Phase 2 Ride Together: Lead/co-lead sets or clears an ephemeral safe meeting point.
   * Validated against safe-place category or stopped speed; never logged with coordinates.
   */
  async setMeetPoint(groupId, user, payload = {}) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    this._requireGroupRide(room);
    const flagOn = (id) => !this.featureFlags || this.featureFlags.isOn(id);
    if (!flagOn('rideTogether') || !flagOn('meetPoint')) {
      throw new ConvoyError('This feature is turned off for now.', 403, 'FEATURE_OFF');
    }
    const rider = room.riders.get(user.userId);
    const isCoLead = rider?.role === 'CO_LEAD' && room.meta.autoRoles !== true;
    if (!this.isLead(room, user) && !isCoLead) {
      throw new ConvoyError('Only the Trip owner, Lead or co-lead can set a meeting point.', 403, 'NOT_AUTHORIZED');
    }
    const t = now();
    if (payload.clear === true) {
      room.meetPoint = null;
      this._touch(room);
      this._emit(groupId, 'MEET_POINT', { groupId, meetPoint: null, clearedBy: user.userId, ts: t });
      return null;
    }
    if (room.lastMeetPointAt && t - room.lastMeetPointAt < 20000) {
      throw new ConvoyError('Wait 20 seconds before changing the meeting point.', 429, 'RATE_LIMIT');
    }
    const lat = num(payload.lat);
    const lng = num(payload.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || (lat === 0 && lng === 0)) {
      throw new ConvoyError('Valid coordinates required for meeting point.', 400, 'BAD_MEET_POINT');
    }
    const rawCat = String(payload.category || '').trim().toUpperCase();
    const fallbackWait = payload.fallbackWait === true;
    // Review fix (Claude): a meeting point is ALWAYS a safe place (fuel, food, rest, parking, junction bay, lay-by)
    // or the "Lead will wait ahead" fallback, stopped or not (plan: never a highway median). Being stopped is not
    // enough, and an unknown category is never relabelled as PARKING.
    const isSafePlace = (SAFE_MEET_CATEGORIES.has(rawCat) && rawCat !== 'LEAD_WAIT') || fallbackWait;
    if (!isSafePlace) {
      throw new ConvoyError('Pick a safe place (fuel, food, rest stop, lay-by) for the meeting point.', 400, 'BAD_MEET_POINT');
    }
    const cleanName = String(payload.placeName || (fallbackWait ? 'Lead will wait ahead' : 'Meeting point'))
      .replace(/[\u0000-\u001f]/g, ' ')
      .trim()
      .slice(0, 48) || (fallbackWait ? 'Lead will wait ahead' : 'Meeting point');
    const first = String(user.name || rider?.name || 'Lead').trim().split(/\s+/)[0] || 'Lead';
    room.lastMeetPointAt = t;
    room.meetPoint = {
      meetId: `MP-${shortId(4)}`,
      lat: clampLat(lat),
      lng: clampLng(lng),
      placeName: cleanName,
      category: fallbackWait ? 'LEAD_WAIT' : rawCat,
      fallbackWait,
      setBy: user.userId,
      setByName: first,
      ts: t,
    };
    this._touch(room);
    this._emit(groupId, 'MEET_POINT', { groupId, meetPoint: room.meetPoint, ts: t });
    return room.meetPoint;
  }

  /**
   * Phase 2 Ride Together: Lead updates route when detouring > 300 m off planned line.
   * Detours <= 300 m are ignored without spamming followers. Zero coordinates are logged.
   */
  async setRouteFollow(groupId, user, payload = {}) {
    const room = await this.getRoom(groupId);
    if (!room.riders.has(user.userId)) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    this._requireGroupRide(room);
    const flagOn = (id) => !this.featureFlags || this.featureFlags.isOn(id);
    if (!flagOn('rideTogether') || !flagOn('followLead')) {
      throw new ConvoyError('This feature is turned off for now.', 403, 'FEATURE_OFF');
    }
    const rider = room.riders.get(user.userId);
    const isCoLead = rider?.role === 'CO_LEAD' && room.meta.autoRoles !== true;
    if (!this.isLead(room, user) && !isCoLead) {
      throw new ConvoyError('Only the Trip owner, Lead or co-lead can update group route.', 403, 'NOT_AUTHORIZED');
    }

    const lat = num(payload.lat ?? rider?.lat, NaN);
    const lng = num(payload.lng ?? rider?.lng, NaN);
    let detourM = payload.detourM !== undefined && payload.detourM !== null ? Number(payload.detourM) : NaN;
    if (!Number.isFinite(detourM) && room.meta.route && room.meta.route.polyline && Number.isFinite(lat) && Number.isFinite(lng) && (lat !== 0 || lng !== 0)) {
      const line = decodePolyline(room.meta.route.polyline, 20000);
      if (line.length >= 2) {
        const distRes = distanceToPolyline({ lat, lng }, line);
        if (distRes && Number.isFinite(distRes.dist)) detourM = distRes.dist;
      }
    }
    if (room.meta.route && Number.isFinite(detourM) && detourM <= 300 && payload.force !== true) {
      return { updated: false, detourM: Math.round(detourM), reason: 'WITHIN_300M' };
    }

    let poly = typeof payload.polyline === 'string' && payload.polyline.trim() ? payload.polyline.trim().slice(0, 120000) : '';
    if (!poly && Array.isArray(payload.points) && payload.points.length >= 2) {
      const pts = payload.points
        .map((p) => (Array.isArray(p) ? { lat: num(p[0]), lng: num(p[1]) } : { lat: num(p?.lat), lng: num(p?.lng) }))
        .filter((p) => Number.isFinite(p.lat) && Number.isFinite(p.lng));
      if (pts.length >= 2) poly = encodePolyline(pts);
    }
    if (!poly && room.meta.route && room.meta.route.polyline) {
      poly = room.meta.route.polyline;
    }
    if (!poly) throw new ConvoyError('Route geometry required.', 400, 'BAD_ROUTE');

    const t = now();
    const nextRoute = {
      distanceM: Math.max(0, Math.round(num(payload.distanceM) || room.meta.route?.distanceM || 0)),
      durationS: Math.max(0, Math.round(num(payload.durationS) || room.meta.route?.durationS || 0)),
      polyline: poly,
      legs: Array.isArray(payload.legs) ? payload.legs : (room.meta.route?.legs || []),
      approximate: payload.approximate === true,
      computedAt: t,
    };
    room.meta.route = nextRoute;
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    const first = String(user.name || rider?.name || 'Lead').trim().split(/\s+/)[0] || 'Lead';
    const pub = publicRoute(nextRoute);
    this._emit(groupId, 'ROUTE_FOLLOW', {
      groupId,
      route: pub,
      leadUserId: user.userId,
      leadName: first,
      detourM: Number.isFinite(detourM) ? Math.round(detourM) : 0,
      ts: t,
    });
    this._emit(groupId, 'ROUTE', { route: pub });
    return { updated: true, route: pub, detourM: Number.isFinite(detourM) ? Math.round(detourM) : 0 };
  }

  async updateConfig(groupId, user, patch) {
    const room = await this.getRoom(groupId);
    const operation = (room.configWrite || Promise.resolve()).catch(() => {}).then(() => this._updateConfig(groupId, user, patch));
    room.configWrite = operation;
    try { return await operation; }
    catch (e) { this.featureAnalytics.record('configuration', false); throw e; }
  }

  async _updateConfig(groupId, user, patch) {
    const room = await this.getRoom(groupId);
    const rider = room.riders.get(user.userId);
    if (!rider) throw new ConvoyError('Not a member of this convoy.', 403, 'NOT_MEMBER');
    // 3.55: the Trip owner, a lead the owner picked (never a front rider chosen by automatic roles)
    // and the Trip head (owner decision: the trip head can change the trip's settings, nothing more).
    if (!this.canChangeSettings(room, user)) {
      throw new ConvoyError('Only the Trip owner, Trip head or Lead can change group settings.', 403, 'NOT_LEAD');
    }
    const updated = structuredClone(room.meta);
    let nextPolicy;
    if (patch.featurePolicy !== undefined) {
      try { nextPolicy = policyPatch(updated.featurePolicy, patch.featurePolicy); }
      catch (e) { throw new ConvoyError(e.message, 400); }
    }
    if (patch.distanceThresholdMeters !== undefined) updated.distanceThresholdMeters = Math.max(100, Math.min(20000, num(patch.distanceThresholdMeters, 1000)));
    if (patch.stopThresholdSeconds !== undefined) updated.stopThresholdSeconds = Math.max(30, Math.min(3600, num(patch.stopThresholdSeconds, 180)));
    if (patch.voiceGuidanceEnabled !== undefined) updated.voiceGuidanceEnabled = !!patch.voiceGuidanceEnabled;
    if (patch.speedLimitKmh !== undefined) updated.speedLimitKmh = speedLimit(patch.speedLimitKmh);
    // 3.16: lower limit near stops and in towns (0 = off; wrong types read as off).
    if (patch.townLimitKmh !== undefined && patch.townLimitKmh !== null && typeof patch.townLimitKmh !== 'boolean') updated.townLimitKmh = townLimit(patch.townLimitKmh);
    // 3.15: social visibility and the group default for nearby assistance (wrong types are ignored).
    if (patch.visibility === 'PUBLIC' || patch.visibility === 'PRIVATE') updated.visibility = patch.visibility;
    if (typeof patch.discovery === 'boolean') updated.discovery = patch.discovery;
    if (typeof patch.assistDefault === 'boolean') updated.assistDefault = patch.assistDefault;
    // Public ride (every plan; the host decides, the rider of a solo ride is its host).
    if (patch.publicRide && typeof patch.publicRide === 'object') updated.publicRide = applyPublicRidePatch(updated.publicRide, patch.publicRide);
    if (nextPolicy) updated.featurePolicy = nextPolicy;
    updated.updatedAt = now();
    await this.repo.saveConvoyMeta(updated);
    room.meta = updated;
    this.featureAnalytics.record('configuration', true);
    if (nextPolicy && !nextPolicy.groupFuelEnabled) {
      for (const [id, rider] of room.riders) {
        rider.fuelEstimate = null; room.dirty.add(id);
        this._emit(groupId, 'RIDER_UPDATE', { rider: publicRider(rider) });
      }
      this._schedulePersist(room);
    }
    this._emit(groupId, 'CONFIG', this._configPayload(room));
  }

  /** The CONFIG event: group settings and the ride's seats. */
  _configPayload(room) {
    const { distanceThresholdMeters, stopThresholdSeconds, voiceGuidanceEnabled } = room.meta;
    return {
      distanceThresholdMeters, stopThresholdSeconds, voiceGuidanceEnabled, speedLimitKmh: room.meta.speedLimitKmh || 0,
      townLimitKmh: room.meta.townLimitKmh || 0,
      featurePolicy: featurePolicy(room.meta.featurePolicy),
      visibility: room.meta.visibility === 'PUBLIC' ? 'PUBLIC' : 'PRIVATE', discovery: room.meta.discovery === true, assistDefault: room.meta.assistDefault !== false,
      publicRide: publicRideView(room.meta.publicRide),
      capacity: this._storedCapacity(room.meta),
      capacityPlan: room.meta.capacityPlan || null,
      soloRide: this.isSoloRide(room),
      // 3.56 access mode: 'all', or the group features a hybrid free-tier ride includes.
      groupFeatures: Array.isArray(room.meta.groupFeatures) ? [...room.meta.groupFeatures] : 'all',
      // 3.55 fix: every group setting rides in CONFIG, so one CONFIG brings a rider fully up to date
      // (automatic roles decide whether a front rider has lead rights; before it came only in
      // AUTO_ROLES and a missed one stayed wrong until the next full snapshot).
      autoRoles: room.meta.autoRoles === true,
    };
  }

  /**
   * Account deletion: removes the rider from every convoy loaded in memory (name, ids and
   * contact details replaced, their messages, wait card and SOS alerts dropped) and saves
   * those convoys, so a later flush can never write the old details back.
   * Returns the groupIds of all loaded convoys (their metadata in memory is authoritative).
   */
  async forgetUser(id) {
    const live = new Set();
    for (const room of this.rooms.values()) {
      live.add(room.groupId);
      const uid = id.userId;
      const before = room.messages.length;
      room.messages = room.messages.filter((m) => m.senderId !== uid && !(m.senderId === 'SYSTEM' && (m.requestedBy === uid || (id.name && m.senderName === id.name))));
      let touched = room.messages.length !== before;
      if (room.clientIds) for (const k of [...room.clientIds.keys()]) if (k.startsWith(`${uid}:`)) room.clientIds.delete(k);
      for (const [alertId, a] of [...room.alerts.entries()]) {
        if (a.userId === uid) {
          // Their SOS goes, and with it any public live link to it (index entry included).
          if (a.liveLink && a.liveLink.hash) this.liveLinks.delete(a.liveLink.hash);
          room.alerts.delete(alertId); touched = true;
        } else if (mentions(a, id)) { room.alerts.set(alertId, scrub(a, id)); touched = true; }
      }
      for (const [rid, r] of [...room.riders.entries()]) {
        if (mentions(r, id)) { room.riders.set(rid, scrub(r, id)); room.dirty.add(rid); touched = true; }
      }
      if (mentions(room.meta, id)) { room.meta = scrubConvoyMeta(room.meta, id); touched = true; }
      if (touched) {
        await this.repo.saveConvoyMeta(room.meta);
        await this.flushRoom(room, { perRider: true }).catch(() => {});
      }
    }
    return live;
  }

  // ---------------------------------------------------------------- admin
  async fleet() {
    const metas = await this.repo.listActiveConvoyMeta();
    const out = [];
    for (const m of metas) {
      const room = await this.getRoom(m.groupId, { required: false });
      if (room) out.push(this.snapshot(room, { admin: true }));
    }
    return out;
  }

  async adminDissolve(groupId) {
    const room = await this.getRoom(groupId, { required: false });
    if (room) {
      this._emit(groupId, 'DISSOLVED', {});
      clearTimeout(room.persistTimer);
      this.rooms.delete(groupId);
      this.emit('roomEnded', groupId, room);
    }
    await this.repo.deleteConvoyCascade(groupId);
    // Its riders are free to ride again (the lock used to outlive the dissolved convoy).
    await this.repo.releaseAllActiveTripsForGroup(groupId).catch(() => {});
    this.emit('fleet');
  }

  async adminBroadcast(user, message) {
    const clean = String(message || '').trim().slice(0, 300);
    if (!clean) throw new ConvoyError('Message is required.');
    const entry = { message: clean, timestamp: now(), byUserId: user.userId };
    await this.repo.addBroadcast(entry);
    this.emit('broadcast', entry);
    return entry;
  }

  // ------------------------------------------------------- housekeeping
  async setTripHead(groupId, user, targetUserId) {
    const room = await this.getRoom(groupId);
    const isOwner = (room.meta.tripOwnerUserId || room.meta.createdByUserId) === user.userId || user.role === 'ADMIN' || user.role === 'MASTER_ADMIN';
    if (!isOwner) throw new ConvoyError('Only the Trip owner can choose the Trip head.', 403, 'OWNER_ONLY');

    if (!targetUserId || !room.riders.has(targetUserId)) {
      throw new ConvoyError('Target rider is not in this convoy.', 404, 'NOT_MEMBER');
    }

    // 3.55 (owner decision): the Trip head can change the trip's settings only. Choosing a trip head
    // no longer moves the riding roles; the owner picks a Lead separately (Riding role), and a trip
    // head who rides as that Lead has the Lead's rights by that role.
    room.meta.tripHeadUserId = targetUserId;
    const newHead = room.riders.get(targetUserId);

    await this.repo.setActiveTrip(targetUserId, { groupId, role: 'HEAD', status: room.meta.tripStatus || 'STARTED' });
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    this._emit(groupId, 'TRIP_HEAD_CHANGED', { tripHeadUserId: targetUserId, name: newHead.name });
    return { ok: true, tripHeadUserId: targetUserId };
  }

  async removeRider(groupId, user, targetUserId) {
    const room = await this.getRoom(groupId);
    // Trip owner (and platform admins) only: the Trip head can change settings, not remove riders.
    if (!this.canManage(room, user)) throw new ConvoyError('Only the Trip owner can remove riders.', 403, 'OWNER_ONLY');

    const ownerId = room.meta.tripOwnerUserId || room.meta.createdByUserId;
    if (targetUserId === ownerId || (room.meta.ownerAwayUserId && targetUserId === room.meta.ownerAwayUserId)) {
      // v3.57.4: also the absent owner whose ride is being looked after (owner cover).
      throw new ConvoyError('The Trip owner cannot be removed. End the trip instead.', 400, 'CANNOT_REMOVE_OWNER');
    }

    if (!room.riders.has(targetUserId)) {
      throw new ConvoyError('Rider is not in this convoy.', 404, 'NOT_MEMBER');
    }

    // The trip head role goes back to the owner. Riding roles are not touched here: leave() hands
    // the LEAD back to the owner when the removed rider was the Lead (never two LEADs).
    if (room.meta.tripHeadUserId === targetUserId) room.meta.tripHeadUserId = ownerId;
    // v3.64 QA: a removed rider rejoined at once with the same code ("rode in this ride before" skipped the host's
    // approval). Removed = kept out of THIS ride; the host's earlier approval is withdrawn too.
    room.meta.joinBlocked = { ...(room.meta.joinBlocked || {}), [String(targetUserId)]: now() };
    if (room.meta.approvedJoins && room.meta.approvedJoins[targetUserId]) {
      const rest = { ...room.meta.approvedJoins }; delete rest[targetUserId]; room.meta.approvedJoins = rest;
    }

    await this.leave(groupId, targetUserId);
    return { ok: true, removedUserId: targetUserId };
  }

  /**
   * Stops a rider from joining this live ride again (membership owner removed them). Never removes a rider
   * who is in the ride now: they keep the group's SOS network until they leave or the ride ends.
   */
  async blockFutureJoin(groupId, userId) {
    const room = await this.getRoom(groupId, { required: false });
    if (!room || !ACTIVE_STATUSES.includes(room.meta.tripStatus) || !userId) return false;
    room.meta.joinBlocked = { ...(room.meta.joinBlocked || {}), [String(userId)]: now() };
    this._touch(room);
    await this.repo.saveConvoyMeta(room.meta);
    return true;
  }

  async autoEndStaleConvoys(cutoffMs) {
    // v3.64: a ride scheduled for later is not stale before its start time has passed.
    const stale = (await this.repo.listStaleActiveConvoys(cutoffMs)).filter((m) => !(m.tripStatus === 'PLANNING' && Number(m.scheduledAt) > cutoffMs));
    let ended = 0;
    for (const m of stale) {
      try {
        // v3.57.4: a quiet ride with an emergency nobody closed is NOT tidied away: ending it would close the SOS
        // as "ride ended" and take it off the emergency screens. It stays open (and visible to admins) for up to
        // STALE_EMERGENCY_KEEP_MS after the ride's last update; then it ends like any other stale ride.
        if (m.overnightHalt && now() - (Number(m.updatedAt) || 0) < STALE_EMERGENCY_KEEP_MS) {
          continue;
        }
        if (now() - (Number(m.updatedAt) || 0) < STALE_EMERGENCY_KEEP_MS) {
          const open = (await this.repo.listAlerts(m.groupId).catch(() => [])).filter((a) => !a.resolved);
          if (open.length) { this.log.warn(`[convoys] stale ride ${m.groupId} kept: ${open.length} emergency alert(s) still open`); continue; }
        }
        await this.setTripStatus(m.groupId, 'ENDED', { system: true });
        ended++;
      } catch { /* ignore */ }
    }
    return ended;
  }
}

function memberRecord(user, rider, joinedAt) {
  return {
    userId: user.userId, name: user.name, role: rider.role || 'PACK', vehicleType: rider.vehicleType || '',
    vehicleNo: rider.vehicleNo || '', joinedAt: joinedAt || rider.joinedAt || Date.now(),
  };
}

function sanitizeStops(list, { by, status }) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const p of list.slice(0, MAX_STOPS)) {
    const place = sanitizePlace(p);
    if (!place) continue;
    const cat = String(p.category || 'REST').toUpperCase();
    out.push({
      stopId: `STOP-${shortId(3)}`, name: String(p.name || place.name || 'Stop').slice(0, 80), lat: place.lat, lng: place.lng,
      orderIndex: out.length + 1, category: STOP_CATEGORIES.has(cat) ? cat : 'OTHER', isVisited: false,
      status, plannedDwellMin: Math.max(0, Math.min(600, Math.round(num(p.plannedDwellMin, 0)))),
      suggestedBy: by?.userId || '', suggestedByName: by?.name || '', createdAt: now(),
    });
  }
  return out;
}

function straightRoute(wp) {
  const legs = [];
  for (let i = 1; i < wp.length; i++) {
    const d = haversine(wp[i - 1].lat, wp[i - 1].lng, wp[i].lat, wp[i].lng);
    legs.push({ distanceM: Math.round(d), durationS: Math.round(d / (45 / 3.6)) }); // 45 km/h estimate
  }
  return {
    approximate: true,
    distanceM: legs.reduce((a, l) => a + l.distanceM, 0),
    durationS: legs.reduce((a, l) => a + l.durationS, 0),
    polyline: encodePolyline(wp),
    legs,
  };
}

function publicRoute(r) {
  return { distanceM: r.distanceM || 0, durationS: r.durationS || 0, polyline: r.polyline || '', legs: r.legs || [], approximate: !!r.approximate, computedAt: r.computedAt || 0 };
}

function sanitizePlace(p) {
  if (!p || typeof p !== 'object') return null;
  const lat = Number(p.lat), lng = Number(p.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || (lat === 0 && lng === 0)) return null;
  return { lat: clampLat(lat), lng: clampLng(lng), name: String(p.name || '').slice(0, 120) };
}

/** Typed copy of the telemetry fields present in a client message (unknown fields are dropped). */
function sanitizeTelemetry(patch) {
  const out = {};
  if (!patch || typeof patch !== 'object') return out;
  const has = (k) => patch[k] !== undefined && patch[k] !== null;
  // v3.64 QA: a broken fix ("NaN", 999, a lone lat) moved the rider to 0,0 (the sea) on every map and in an SOS.
  // A position is applied only as a pair of real numbers in range; (0, 0) without a privacy zone is "no fix".
  if (has('lat') || has('lng')) {
    const la = typeof patch.lat === 'number' ? patch.lat : (typeof patch.lat === 'string' && patch.lat.trim() !== '' ? Number(patch.lat) : NaN);
    const lo = typeof patch.lng === 'number' ? patch.lng : (typeof patch.lng === 'string' && patch.lng.trim() !== '' ? Number(patch.lng) : NaN);
    if (Number.isFinite(la) && Number.isFinite(lo) && Math.abs(la) <= 90 && Math.abs(lo) <= 180 && !(la === 0 && lo === 0)) {
      out.lat = clampLat(la); out.lng = clampLng(lo);
    }
  }
  if (has('speedKmh')) out.speedKmh = Math.max(0, Math.min(300, num(patch.speedKmh)));
  if (has('heading')) out.heading = ((num(patch.heading) % 360) + 360) % 360;
  if (has('batteryLevel')) out.batteryLevel = Math.max(0, Math.min(100, Math.round(num(patch.batteryLevel, 100))));
  if (has('isCharging')) out.isCharging = !!patch.isCharging;
  if (has('statusReason')) out.statusReason = String(patch.statusReason).slice(0, 24);
  if (has('statusMessage')) out.statusMessage = String(patch.statusMessage).slice(0, 140);
  if (has('stoppedSince')) out.stoppedSince = Math.max(0, Math.min(now() + 60000, Math.round(num(patch.stoppedSince))));
  if (has('micMuted')) out.micMuted = !!patch.micMuted;
  // v3.63 privacy zones: the rider is near a saved place; the phone sends no position (0, 0) and the server
  // stores none either (a coordinate sent anyway is dropped). Never set during the rider's own emergency (phone rule).
  if (has('zoneHidden')) {
    out.zoneHidden = patch.zoneHidden === true;
    if (out.zoneHidden) { out.lat = 0; out.lng = 0; out.heading = 0; }
  }
  if (has('isSpeaking')) out.isSpeaking = !!patch.isSpeaking;
  // 3.55 group break planner: only a fatigue level 0..3 (whole number), never the raw signals behind it.
  if (has('fatigueLevel')) {
    const f = typeof patch.fatigueLevel === 'number' && Number.isFinite(patch.fatigueLevel) ? Math.round(patch.fatigueLevel) : NaN;
    if (f >= 0 && f <= 3) { out.fatigueLevel = f; out.fatigueAt = now(); }
  }
  if (Object.hasOwn(patch, 'fuelEstimate')) {
    const f = patch.fuelEstimate;
    out.fuelEstimate = f && Number.isFinite(f.usableKm) && f.usableKm >= 0 && f.usableKm <= 15000
      && Number.isFinite(f.confirmedAt) && f.confirmedAt > 0 && f.confirmedAt <= now() + 60000
      ? { usableKm: Math.floor(f.usableKm), confirmedAt: f.confirmedAt, updatedAt: now() } : null;
  }
  return out;
}

/** Profile fields shown to convoy-mates, always from the users table (never from the client). */
function profileOf(u) {
  if (!u) return {};
  const pillion = (u.vehicleType || '').trim().toLowerCase() === 'pillion rider' || (u.vehicleNo || '').trim().toUpperCase() === 'PILLION';
  return {
    // Guest placeholder numbers are nobody's real contact: never shown to the group or texted.
    phone: realContactNumber(u, 'phone'),
    vehicleType: pillion ? 'Pillion Rider' : String(u.vehicleType || 'Motorcycle'),
    vehicleNo: pillion ? 'PILLION' : String(u.vehicleNo || ''),
    emergencyContact: realContactNumber(u, 'emergencyContact'),
    emergencyContactName: realContactNumber(u, 'emergencyContact') ? String(u.emergencyContactName || '') : '',
    smsOptOut: !!u.smsOptOut, // server only: never in publicRider
    // 3.15 nearby assistance, server only (never in publicRider).
    assistHelp: u.assistHelp !== false,
    assistAsk: u.assistAsk !== false,
  };
}

/** What the safety network needs from the subject's users doc at raise (memory only). */
function ownerInfo(u) {
  if (!u) return null;
  return {
    assistAsk: typeof u.assistAsk === 'boolean' ? u.assistAsk : undefined,
    falseAlarmAt: Array.isArray(u.falseAlarmAt) ? u.falseAlarmAt.filter(Number.isFinite) : [],
  };
}

/** False alarms of a user within ABUSE_WINDOW_D. */
function falseAlarmCount(u, t) {
  const list = u && Array.isArray(u.falseAlarmAt) ? u.falseAlarmAt : [];
  return list.filter((x) => Number.isFinite(x) && t - x <= config.abuseWindowD * 86400000).length;
}

/** v3.62 part D (item 30): own SOS the rider cancelled (or closed as a false alarm) in the rolling 24 h before [t]. */
function recentSelfCancels(u, t) {
  const list = u && Array.isArray(u.sosSelfCancelAt) ? u.sosSelfCancelAt : [];
  return list.filter((x) => Number.isFinite(x) && x <= t && t - x <= SOS_CANCEL_WINDOW_MS).length;
}

/** Segment index of the point on the group's route polyline (within NET_ON_ROUTE_M), or null. */
function routeIndexOf(meta, lat, lng) {
  const poly = meta && meta.route && meta.route.polyline;
  if (typeof poly !== 'string' || !poly || !(lat || lng)) return null;
  const line = decodePolyline(poly, 50000);
  if (!line || line.length < 2) return null;
  let best = null;
  for (let i = 0; i < line.length - 1; i++) {
    const d = pointToSegment({ lat, lng }, line[i], line[i + 1]).dist;
    if (!best || d < best.d) best = { d, i };
  }
  return best && best.d <= config.netOnRouteM ? best.i : null;
}

/** What a client may send about itself when creating or joining: position, heading, battery and bike colour. */
function clientRiderInput(p) {
  const out = sanitizeTelemetry({ lat: p?.lat, lng: p?.lng, heading: p?.heading, batteryLevel: p?.batteryLevel, isCharging: p?.isCharging });
  if (p && p.vehicleColor !== undefined && p.vehicleColor !== null) out.vehicleColor = String(p.vehicleColor).slice(0, 20);
  // 3.55: the garage bike's model, when a newer app sends it (anything invalid is simply dropped).
  if (p && typeof p.vehicleModel === 'string') {
    const m = cleanVehicleModel(p.vehicleModel);
    if (m !== null) out.vehicleModel = m;
  }
  // 3.55 bike type and "bike details complete" (the new app enforces the details; older apps send
  // neither and are never refused, the rider is only marked incomplete).
  if (p && typeof p.vehicleKind === 'string' && VEHICLE_KINDS.has(p.vehicleKind)) out.vehicleKind = p.vehicleKind;
  if (p && typeof p.bikeComplete === 'boolean') out.bikeComplete = p.bikeComplete;
  return out;
}

/** Control and direction-override characters out, spaces collapsed; null when longer than VEHICLE_MODEL_MAX. */
function cleanVehicleModel(raw) {
  const m = String(raw).replace(/[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/g, ' ').replace(/\s+/g, ' ').trim();
  return m.length <= VEHICLE_MODEL_MAX ? m : null;
}

/**
 * 3.55 RIDER_VEHICLE body: {vehicleColor?, vehicleModel?}, at least one. The colour is a name as the
 * garage keeps it (letters first, at most 20 characters) or #RRGGBB, '' for "no colour" (shown as the
 * default); the model is plain text of at most 40 characters. Anything else is 400 BAD_VEHICLE.
 */
function riderVehicleInput(msg) {
  const out = {};
  const bad = (m) => new ConvoyError(m, 400, 'BAD_VEHICLE');
  if (msg && msg.vehicleColor !== undefined && msg.vehicleColor !== null) {
    if (typeof msg.vehicleColor !== 'string') throw bad('Bike colour must be text.');
    const c = msg.vehicleColor.replace(/\s+/g, ' ').trim();
    if (c && !VEHICLE_COLOUR_HEX.test(c) && !VEHICLE_COLOUR_NAME.test(c)) throw bad('Bike colour must be a colour name or #RRGGBB.');
    out.vehicleColor = VEHICLE_COLOUR_HEX.test(c) ? c.toUpperCase() : c;
  }
  if (msg && msg.vehicleModel !== undefined && msg.vehicleModel !== null) {
    if (typeof msg.vehicleModel !== 'string') throw bad('Bike model must be text.');
    const m = cleanVehicleModel(msg.vehicleModel);
    if (m === null) throw bad(`Bike model can be at most ${VEHICLE_MODEL_MAX} characters.`);
    out.vehicleModel = m;
  }
  if (msg && msg.vehicleKind !== undefined && msg.vehicleKind !== null) {
    if (typeof msg.vehicleKind !== 'string' || (msg.vehicleKind !== '' && !VEHICLE_KINDS.has(msg.vehicleKind))) throw bad('Unknown bike type.');
    out.vehicleKind = msg.vehicleKind;
  }
  if (msg && typeof msg.bikeComplete === 'boolean' && Object.keys(out).length) out.bikeComplete = msg.bikeComplete;
  if (!Object.keys(out).length) throw bad('Send the bike colour or model.');
  return out;
}

function stripKey(o) { const { key, ...rest } = o; return rest; }

/** Thrown when a durable record could not be stored: the sender gets nothing (no ERROR, no ACK) and resends. */
function notStored() {
  const e = new ConvoyError('Not stored yet.', 503, 'NOT_STORED');
  e.silent = true;
  return e;
}

function publicRider(r) {
  // Everything the convoy-mates need; nothing they don't.
  return {
    userId: r.userId, name: r.name, vehicleType: r.vehicleType || 'Motorcycle', vehicleColor: r.vehicleColor || 'Black',
    vehicleModel: r.vehicleModel || '', // 3.55: garage bike model ('' when unknown; old apps ignore it)
    // 3.55 bike type (map marker shape) and complete bike details; pillion seat time (decline window).
    vehicleKind: r.vehicleKind || '', bikeComplete: r.bikeComplete === true, pillionSeatAt: r.isCoRiding ? (r.pillionSeatAt || 0) : 0,
    lat: r.lat || 0, lng: r.lng || 0, speedKmh: r.speedKmh || 0, heading: r.heading || 0,
    batteryLevel: r.batteryLevel ?? 100, isCharging: !!r.isCharging, role: r.role || 'PACK',
    statusReason: r.statusReason || '', statusMessage: r.statusMessage || '', lastSeenEpochMs: r.lastSeenEpochMs || 0,
    phone: r.phone || '', emergencyContact: r.emergencyContact || '', emergencyContactName: r.emergencyContactName || '',
    vehicleNo: r.vehicleNo || '', isCoRiding: !!r.isCoRiding, ridingWithUserId: r.ridingWithUserId || '', stoppedSince: r.stoppedSince || 0,
    ...(r.bikeParked ? { bikeParked: true } : {}),
    ...(r.bikeOwnerId && r.bikeOwnerId !== r.userId ? { bikeOwnerId: r.bikeOwnerId } : {}),
    presence: r.presence || '', presenceAt: r.presenceAt || 0,
    fuelEstimate: r.fuelEstimate && now() - r.fuelEstimate.updatedAt < 120000 ? r.fuelEstimate : null,
    micMuted: !!r.micMuted,
    isSpeaking: !!r.isSpeaking,
    zoneHidden: !!r.zoneHidden, // v3.63: "Location hidden near a saved place" (lat / lng are 0)
    // Round 10 offline link: the rider has no signal and is reached through this rider's phone (bridge), while recent.
    viaBridge: r.viaBridge && now() - (r.viaBridgeAt || 0) < 30000 ? r.viaBridge : '',
    // 3.55: fatigue level 0..3, only while recent (10 min); 0 for older apps that never send it.
    fatigueLevel: Number.isInteger(r.fatigueLevel) && Number.isFinite(r.fatigueAt) && now() - r.fatigueAt < 600000 ? r.fatigueLevel : 0,
    // v3.63: a rider in a browser (guest, src/guest_service.js): the app shows a "Browser" badge.
    isGuest: r.isGuest === true,
  };
}

function buildRider(user, p, t) {
  return {
    ...publicRider({
      ...p,
      userId: user.userId,
      name: user.name,
      lat: p.lat, lng: p.lng, speedKmh: 0, heading: num(p.heading),
      lastSeenEpochMs: t,
      ...(user.isGuest === true ? { isGuest: true, vehicleType: 'Browser', vehicleKind: '' } : {}),
    }),
    joinedAt: p.joinedAt || t,
    smsOptOut: !!p.smsOptOut,
    assistHelp: p.assistHelp !== false,
    assistAsk: p.assistAsk !== false,
  };
}

/** A number within [min, max] rounded to 1 decimal, or null when absent / not a number. */
function boundedNumber(v, min, max) {
  if (v === undefined || v === null || v === '' || typeof v === 'boolean') return null;
  const n = Number(v);
  if (!Number.isFinite(n)) return null;
  return Math.round(Math.max(min, Math.min(max, n)) * 10) / 10;
}

/** An epoch ms time clamped to [min, max]; `def` when absent or not a number. */
function clampTime(v, min, max, def) {
  const n = Number(v);
  if (v === undefined || v === null || typeof v === 'boolean' || !Number.isFinite(n)) return def;
  return Math.round(Math.max(min, Math.min(max, n)));
}

/** SOS kind: upper case A-Z and _ (1 to 24), else EMERGENCY. */
function sosType(v) {
  const s = typeof v === 'string' ? v.trim().toUpperCase() : '';
  return /^[A-Z_]{1,24}$/.test(s) ? s : 'EMERGENCY';
}

/** The optional medical info of a users document, or null when nothing is filled in. */
function medicalOf(u) {
  if (!u) return null;
  const m = {};
  if (u.bloodGroup) m.bloodGroup = String(u.bloodGroup);
  if (u.allergies) m.allergies = String(u.allergies);
  if (u.medicalNotes) m.notes = String(u.medicalNotes);
  return Object.keys(m).length ? m : null;
}

function respondersList(map) {
  return Object.values(map || {}).filter((r) => r && r.userId)
    .map((r) => ({ userId: r.userId, name: r.name || '', kind: r.kind, at: r.at || 0 }))
    .sort((a, b) => a.at - b.at);
}

/** Sanitized Calm Alerts summary (never carries coordinates). */
function publicCheck(a) {
  const c = a && a.check;
  if (!c || typeof c !== 'object') return null;
  if (!Array.isArray(c.askedIds) && !c.askOkBy && !c.vetoUntil && !c.escalatedReason) return null;
  return {
    askedIds: Array.isArray(c.askedIds) ? [...c.askedIds] : [],
    askedNames: c.askedNames && typeof c.askedNames === 'object' ? { ...c.askedNames } : {},
    askedDistances: c.askedDistances && typeof c.askedDistances === 'object' ? { ...c.askedDistances } : {},
    votes: Array.isArray(c.votes) ? c.votes.map((v) => ({ by: v.by, byName: v.byName || '', vote: v.vote, distM: v.distM ?? null, at: v.at || 0 })) : [],
    deadlineAt: c.deadlineAt || 0,
    vetoUntil: c.vetoUntil || 0,
    countdownEndsAt: c.countdownEndsAt || 0,
    checkerId: c.checkerId || '',
    checkerName: c.checkerName || '',
    reason: c.reason || '',
    escalatedReason: c.escalatedReason || '',
    rollUpRequired: c.rollUpRequired === true,
    ...(c.askOkBy ? { askOkBy: c.askOkBy, askOkByName: c.askOkByName || '', askOkAt: c.askOkAt || 0 } : {}),
  };
}

/**
 * An alert as sent on the wire: responders as a list; medical info only for the convoy room
 * (`medical: false` for admins and the fleet feed), and only while the alert is open.
 */
function publicAlert(a, { medical = true, summary = null, calm = true, viewerUserId = null, lead = false } = {}) {
  // v3.62 part D: frequentFalseAlarms is for the Lead / admin only (lead: true), never in the room-wide ALERT.
  const { key, groupId, medical: med, responders, network, ownNearest, liveLink, liveLinkCount, hospitalTried, check: rawCheck, pendingClose, frequentFalseAlarms, ...rest } = a;
  const source = sourceOf(a);
  const st = statusOf(a);
  const isLegacyStatusCheck = !calm && st === 'CHECKING';
  const isLegacyPeerSafe = !calm && st === 'PEER_VERIFIED_SAFE';
  const wireStatus = isLegacyStatusCheck
    ? (a.auto || source === 'CRASH_AUTO' ? 'CONFIRMED_ACCIDENT' : 'ASSISTANCE_REQUESTED')
    : (isLegacyPeerSafe ? 'FALSE_ALARM' : st);
  const hideCoordsForPack = calm && st === 'CHECKING' && viewerUserId && viewerUserId !== a.userId
    && !(Array.isArray(rawCheck?.askedIds) && rawCheck.askedIds.includes(viewerUserId));
  const out = {
    ...rest,
    ...(hideCoordsForPack ? { lat: 0, lng: 0 } : {}),
    auto: !!a.auto, details: a.details || {}, occurredAt: a.occurredAt || a.timestamp || 0, responders: respondersList(responders),
    // 3.15 EmergencyEvent fields (old docs get derived values; old apps ignore them).
    status: wireStatus, source, severity: a.severity || severityOf(a.alertType, source),
    ...(isLegacyStatusCheck ? { legacyStatus: 'CHECKING', resolved: false } : {}),
    heading: Number.isFinite(a.heading) ? a.heading : null,
    speedKmh: Number.isFinite(a.speedKmh) ? a.speedKmh : null,
    accuracyM: Number.isFinite(a.accuracyM) ? a.accuracyM : null,
    routeIndex: Number.isInteger(a.routeIndex) ? a.routeIndex : null,
    confirmedAt: a.confirmedAt || a.timestamp || 0,
    lastUpdateAt: a.lastUpdateAt || a.timestamp || 0,
    reportedBy: a.reportedBy || '', reportedByName: a.reportedByName || '',
    resolveReason: isLegacyPeerSafe ? 'FALSE_ALARM' : (a.resolveReason || null),
    // Round 10 rescue beacon id (older stored alerts: derived the same way).
    rescueId: a.rescueId || rescueIdFor({ clientId: a.clientId, alertId: a.alertId }),
  };
  if (calm) {
    out.level = levelOf(a);
    const pc = publicCheck(a);
    if (pc) out.check = pc;
    if (pendingClose) out.pendingClose = { by: pendingClose.by, byName: pendingClose.byName, vetoUntil: pendingClose.vetoUntil };
  }
  if (summary && summary.network && !hideCoordsForPack) out.network = summary.network;
  if (summary && summary.ownNearest !== undefined && !hideCoordsForPack) out.ownNearest = summary.ownNearest;
  if (medical && med && !a.resolved && st !== 'CHECKING') out.medical = med;
  // 3.16: the live link's times only (never the hash), and the nearest hospital once known.
  if (liveLink && liveLink.hash) out.liveLink = { expiresAt: liveLink.expiresAt || 0, revokedAt: liveLink.revokedAt || 0 };
  if (a.nearestHospital && a.nearestHospital.name) out.nearestHospital = a.nearestHospital;
  if (lead && Number(frequentFalseAlarms) > 0 && viewerUserId !== a.userId) out.frequentFalseAlarms = Number(frequentFalseAlarms);
  return out;
}

function digits(phone) { return String(phone || '').replace(/[^0-9]/g, '').slice(-10); }

function withTimeout(p, ms) {
  let timer;
  const t = new Promise((resolve) => { timer = setTimeout(() => resolve(null), ms); if (timer.unref) timer.unref(); });
  return Promise.race([Promise.resolve(p), t]).finally(() => clearTimeout(timer));
}

function sanitizeBreadcrumbs(list) {
  if (!Array.isArray(list)) return [];
  return list.slice(0, 5000)
    .filter((p) => p && Number.isFinite(Number(p.lat)) && Number.isFinite(Number(p.lng)))
    .map((p) => ({ lat: clampLat(p.lat), lng: clampLng(p.lng) }));
}

module.exports = {
  ConvoyManager, ConvoyError, publicRider, publicAlert, publicCheck, levelOf, sanitizeTelemetry, TELEMETRY_FIELDS, WAIT_MESSAGE, LIVE_STATUSES,
  statusOf, sourceOf, severityOf, falseAlarmCount, ownerInfo, EMERGENCY_OPEN, EMERGENCY_TERMINAL, EMERGENCY_SOURCES, CHECK_VOTES,
  townLimit, sha256, riderVehicleInput, VEHICLE_RATE_MS,
  // v3.64 planned trips (src/trip_plans.js) use the same rules for places, stops, times, codes and limits.
  newJoinCode, sanitizePlace, cleanScheduledAt, speedLimit, firstNameOfUser, SCHEDULE_MAX_MS,
  VEHICLE_KINDS, PILLION_DECLINE_MS, PILLION_RATE_MAX, PILLION_RATE_WINDOW_MS,
  SEAT_CHANGE_KINDS, SEAT_CHANGE_TTL_MS, SEAT_CHANGE_RATE_MAX, SEAT_CHANGE_RATE_WINDOW_MS,
};
