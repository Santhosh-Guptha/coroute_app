'use strict';
/**
 * v3.64 notification preferences by category + the send policy every push goes through (src/push.js).
 *
 * Collection `notification_prefs` { userId, categories: { rides: true, ... }, quiet: { on, start, end }, tz, updatedAt }.
 * Defaults: every category on; quiet hours ON 22:00-05:00 in the rider's time zone (default Asia/Kolkata).
 *
 * Policy (decide):
 *  - safety pushes and `lockOn` kinds (security events, ride started, regroup, trip cancelled) are always sent;
 *  - a category the rider turned off: not sent;
 *  - a sender the rider blocked, or who blocked the rider (opts.fromUserId): not sent;
 *  - inside quiet hours: sent SILENTLY (data `silent: "1"`, normal priority; the app shows it on a quiet channel
 *    without sound or vibration) unless the kind is `quietExempt` or the sender keeps its own quiet queue (`ownQuiet`).
 *
 * Routes (authenticated): GET /api/me/notification-prefs, PUT /api/me/notification-prefs
 *   PUT body: { categories?: {id: boolean}, quiet?: {on?: boolean, start?: 'HH:MM', end?: 'HH:MM'}, tz?: 'Area/City' }
 *   `safety: false` -> 400 SAFETY_ALWAYS_ON.
 */
const rateLimit = require('express-rate-limit');
const { CATEGORIES, CATEGORY_IDS, infoOf } = require('./push_catalogue');

const COLL = 'notification_prefs';
const DEFAULT_TZ = 'Asia/Kolkata';
const DEFAULT_QUIET = Object.freeze({ on: true, start: '22:00', end: '05:00' });
const HHMM = /^([01]\d|2[0-3]):([0-5]\d)$/;
const TZ_RE = /^[A-Za-z_]+(?:\/[A-Za-z0-9_+-]+){0,2}$/;
const CACHE_MS = 60 * 1000;

class PrefsError extends Error {
  constructor(message, code) { super(message); this.status = 400; this.code = code; }
}

function validTz(tz) {
  if (typeof tz !== 'string' || !TZ_RE.test(tz) || tz.length > 40) return false;
  try { new Intl.DateTimeFormat('en-GB', { timeZone: tz }).format(0); return true; } catch { return false; }
}

/** Minutes after local midnight in tz at time ms. */
function localMinutes(ms, tz) {
  try {
    const parts = new Intl.DateTimeFormat('en-GB', { timeZone: validTz(tz) ? tz : DEFAULT_TZ, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(ms));
    const h = Number(parts.find((p) => p.type === 'hour').value) % 24;
    const m = Number(parts.find((p) => p.type === 'minute').value);
    return h * 60 + m;
  } catch { return new Date(ms).getUTCHours() * 60 + new Date(ms).getUTCMinutes(); }
}

const toMin = (hhmm) => { const m = HHMM.exec(hhmm); return m ? Number(m[1]) * 60 + Number(m[2]) : 0; };

/** True when local time `ms` falls in quiet hours (start inclusive, end exclusive; windows over midnight work). */
function inQuiet(quiet, ms, tz) {
  if (!quiet || !quiet.on) return false;
  const s = toMin(quiet.start || DEFAULT_QUIET.start); const e = toMin(quiet.end || DEFAULT_QUIET.end);
  if (s === e) return false;
  const now = localMinutes(ms, tz);
  return s < e ? now >= s && now < e : now >= s || now < e;
}

function defaults() {
  return { categories: Object.fromEntries(CATEGORY_IDS.map((id) => [id, true])), quiet: { ...DEFAULT_QUIET }, tz: DEFAULT_TZ };
}

function publicPrefs(doc) {
  const d = defaults();
  const cats = { ...d.categories, ...((doc && doc.categories) || {}) };
  cats.safety = true;
  for (const k of Object.keys(cats)) if (!CATEGORY_IDS.includes(k)) delete cats[k];
  return {
    categories: cats,
    quiet: { ...d.quiet, ...((doc && doc.quiet) || {}) },
    tz: doc && validTz(doc.tz) ? doc.tz : DEFAULT_TZ,
    catalogue: CATEGORIES.map((c) => ({ id: c.id, label: c.label, locked: !!c.locked })),
  };
}

class NotificationPrefs {
  /** blockedEither: async (soda, a, b) => boolean (src/friends.js). */
  constructor({ soda, clock = Date.now, logger = console, blockedEither = null } = {}) {
    this.soda = soda; this.clock = clock; this.logger = logger;
    this.blockedEither = blockedEither || ((s, a, b) => require('./friends').blockedEither(s, a, b));
    this.cache = new Map(); // userId -> { at, prefs }
    this.ready = null;
  }

  async ensure() {
    if (!this.ready) this.ready = (async () => { await this.soda.ensureCollection(COLL); try { await this.soda.ensureIndex(COLL, { name: 'notif_prefs_user', unique: true, fields: [{ path: 'userId' }] }); } catch { /* exists */ } })().catch((e) => { this.ready = null; throw e; });
    return this.ready;
  }

  async _doc(userId) {
    await this.ensure();
    const row = await this.soda.findOne(COLL, { userId });
    return row ? { ...(row.value || row), key: row.key } : null;
  }

  async get(userId) {
    const hit = this.cache.get(userId);
    if (hit && this.clock() - hit.at < CACHE_MS) return hit.prefs;
    const prefs = publicPrefs(await this._doc(userId).catch(() => null));
    this.cache.set(userId, { at: this.clock(), prefs });
    if (this.cache.size > 20000) this.cache.delete(this.cache.keys().next().value);
    return prefs;
  }

  async set(userId, patch) {
    const b = patch && typeof patch === 'object' && !Array.isArray(patch) ? patch : {};
    const cur = publicPrefs(await this._doc(userId));
    const next = { categories: { ...cur.categories }, quiet: { ...cur.quiet }, tz: cur.tz };
    let touched = false;
    if (b.categories !== undefined) {
      if (!b.categories || typeof b.categories !== 'object' || Array.isArray(b.categories)) throw new PrefsError('categories must be an object of true / false.', 'BAD_PREF');
      for (const [k, v] of Object.entries(b.categories)) {
        if (!CATEGORY_IDS.includes(k)) throw new PrefsError(`Unknown category "${String(k).slice(0, 30)}".`, 'BAD_PREF');
        if (typeof v !== 'boolean') throw new PrefsError(`${k} must be true or false.`, 'BAD_PREF');
        if (k === 'safety' && v === false) throw new PrefsError('Safety alerts cannot be turned off.', 'SAFETY_ALWAYS_ON');
        next.categories[k] = v; touched = true;
      }
    }
    if (b.quiet !== undefined) {
      const q = b.quiet;
      if (!q || typeof q !== 'object' || Array.isArray(q)) throw new PrefsError('quiet must be an object.', 'BAD_PREF');
      if (q.on !== undefined) { if (typeof q.on !== 'boolean') throw new PrefsError('quiet.on must be true or false.', 'BAD_PREF'); next.quiet.on = q.on; touched = true; }
      for (const k of ['start', 'end']) {
        if (q[k] !== undefined) { if (typeof q[k] !== 'string' || !HHMM.test(q[k])) throw new PrefsError(`quiet.${k} must be HH:MM.`, 'BAD_PREF'); next.quiet[k] = q[k]; touched = true; }
      }
    }
    if (b.tz !== undefined) { if (!validTz(b.tz)) throw new PrefsError('Unknown time zone.', 'BAD_PREF'); next.tz = b.tz; touched = true; }
    if (!touched) throw new PrefsError('Send categories, quiet or tz.', 'BAD_PREF');
    next.categories.safety = true;
    await this.ensure();
    const doc = { userId, categories: next.categories, quiet: next.quiet, tz: next.tz, updatedAt: this.clock() };
    const row = await this.soda.findOne(COLL, { userId });
    if (row) await this.soda.replace(COLL, row.key, doc); else await this.soda.insert(COLL, doc);
    this.cache.delete(userId);
    return publicPrefs(doc);
  }

  async forgetUser(userId) {
    try { await this.ensure(); await this.soda.removeWhere(COLL, { userId }); } catch { /* best effort */ }
    this.cache.delete(userId);
  }

  /**
   * The send decision for one rider and one push. Never throws (an error = send normally: a lost safety or ride
   * notice is worse than an unwanted one).
   * @returns {{send: boolean, silent: boolean, reason?: string}}
   */
  async decide(userId, type, { fromUserId = null } = {}) {
    try {
      const info = infoOf(type);
      if (!info) return { send: true, silent: false };
      if (info.cat === 'safety') return { send: true, silent: false };
      const prefs = await this.get(userId);
      if (!info.lockOn && prefs.categories[info.cat] === false) return { send: false, silent: false, reason: 'CATEGORY_OFF' };
      if (fromUserId && fromUserId !== userId && await this.blockedEither(this.soda, userId, fromUserId)) return { send: false, silent: false, reason: 'BLOCKED' };
      const silent = !info.quietExempt && !info.ownQuiet && inQuiet(prefs.quiet, this.clock(), prefs.tz);
      return { send: true, silent };
    } catch (e) {
      this.logger.warn?.(`[notif-prefs] decide failed: ${e.message}`);
      return { send: true, silent: false };
    }
  }
}

/** GET / PUT /me/notification-prefs on the authenticated router. */
function registerNotificationPrefsRoutes({ r, prefs, wrap }) {
  const limiter = rateLimit({ windowMs: 60 * 1000, limit: 30, standardHeaders: 'draft-7', legacyHeaders: false,
    keyGenerator: (req) => req.user?.userId || req.ip, message: { error: 'Too many requests. Wait a minute.', code: 'RATE_LIMITED' } });
  r.get('/me/notification-prefs', limiter, wrap(async (req, res) => {
    res.set('Cache-Control', 'no-store').json(await prefs.get(req.user.userId));
  }));
  r.put('/me/notification-prefs', limiter, wrap(async (req, res) => {
    try {
      res.set('Cache-Control', 'no-store').json(await prefs.set(req.user.userId, req.body));
    } catch (e) {
      if (e instanceof PrefsError) return res.status(400).json({ error: e.message, code: e.code });
      throw e;
    }
  }));
}

module.exports = { NotificationPrefs, registerNotificationPrefsRoutes, PrefsError, inQuiet, localMinutes, publicPrefs, validTz, COLL, DEFAULT_QUIET, DEFAULT_TZ };
