'use strict';
/**
 * v3.64 push log (daily issue collection, docs/DAILY_ISSUE_COLLECTION.md).
 *
 * One row per push attempt per rider, so the daily report can answer "why did this rider get the same alert
 * three times", "did pushes go out after the ride ended / after they signed out" and "why did nobody get it".
 *
 *   { at, type, category, eventId, userKey, groupId, tripId, tokens, result, sessionActive, err, node, expiresAt }
 *
 * result: sent | failed | pruned | dedup_skipped | skipped_connected | pref_off | blocked | quiet_silent (sent,
 *         silent) | no_token | throttled | digest_queued | token_removed
 *
 * Privacy: never the raw userId, a name, the token, the title or the body. userKey = HMAC-SHA256 of the userId with
 * BLIND_INDEX_KEY (fallback: a fixed salt for test/dev), first 16 hex chars; tool/support/daily_report.js computes
 * the same key to join with sessions and rides.
 *
 * Load: rows are buffered in memory and written in ONE insertMany every FLUSH_MS (5 s) or at FLUSH_MAX rows, so
 * a burst of pushes never becomes a burst of database calls (the 2026-11-21 ride showed SODA 429s). The buffer is
 * capped (MAX_BUFFER, oldest dropped and counted); a failed flush is retried once later and then dropped. Logging
 * never throws into, or waits inside, the push path. Rows expire after RETENTION_DAYS (14); purge() removes them.
 */
const crypto = require('crypto');

const COLLECTION = 'push_log';
const RETENTION_DAYS = 14;
const FLUSH_MS = 5000;
const FLUSH_MAX = 200;
const MAX_BUFFER = 2000;
const DAY = 86400000;
const RESULTS = new Set(['sent', 'failed', 'pruned', 'dedup_skipped', 'skipped_connected', 'pref_off', 'blocked', 'quiet_silent',
  'no_token', 'throttled', 'digest_queued', 'token_removed']);
const SHORT = /^[A-Za-z0-9_.:-]{1,80}$/;

function keyMaterial(env = process.env) {
  const k = String(env.BLIND_INDEX_KEY || '').trim();
  return k || 'coroute-push-log-dev-salt';
}

/** Stable pseudonymous key of a user (16 hex). Same function in tool/support/daily_report.js. */
function userKeyOf(userId, env = process.env) {
  return crypto.createHmac('sha256', keyMaterial(env)).update(`pushlog|${String(userId || '')}`).digest('hex').slice(0, 16);
}

const short = (v) => (typeof v === 'string' && SHORT.test(v) ? v : null);

class PushLog {
  constructor({ soda, logger = console, clock = Date.now, env = process.env, node = '', flushMs = FLUSH_MS, sessionActiveOf = null } = {}) {
    this.soda = soda; this.logger = logger; this.clock = clock; this.env = env; this.node = String(node || '').slice(0, 20);
    this.flushMs = flushMs;
    this.buf = [];
    this.retry = [];
    this.retried = new WeakSet();
    this.stats = { logged: 0, written: 0, dropped: 0, flushFailed: 0 };
    this.timer = null;
    this.ready = null;
    this.flushing = null;
    /** Optional async (userId) => boolean|null: does the user have a live session (cached by the caller). */
    this.sessionActiveOf = sessionActiveOf;
    this.sessionCache = new Map(); // userId -> { at, v }
  }

  async ensure() {
    if (!this.ready) {
      this.ready = (async () => {
        await this.soda.ensureCollection(COLLECTION);
        if (typeof this.soda.ensureIndex === 'function') {
          await this.soda.ensureIndex(COLLECTION, { name: 'push_log_at_ix', fields: [{ path: 'at', datatype: 'number' }] }).catch(() => {});
          await this.soda.ensureIndex(COLLECTION, { name: 'push_log_exp_ix', fields: [{ path: 'expiresAt', datatype: 'number' }] }).catch(() => {});
        }
      })().catch((e) => { this.ready = null; throw e; });
    }
    return this.ready;
  }

  /** Session state of a user, cached 5 minutes (one lookup per user per 5 min at most). Never throws. */
  async _session(userId) {
    if (typeof this.sessionActiveOf !== 'function') return null;
    const now = this.clock();
    const c = this.sessionCache.get(userId);
    if (c && now - c.at < 5 * 60000) return c.v;
    let v = null;
    try { v = await this.sessionActiveOf(userId); } catch { v = null; }
    this.sessionCache.set(userId, { at: now, v: typeof v === 'boolean' ? v : null });
    if (this.sessionCache.size > 20000) this.sessionCache.delete(this.sessionCache.keys().next().value);
    return typeof v === 'boolean' ? v : null;
  }

  /** Records one attempt. Synchronous for the caller (fire and forget); never throws. */
  record(userId, opts) {
    try {
      const { type = '', category = '', data = null, result, tokens = 0, err = '', reason = '' } = opts || {};
      if (!RESULTS.has(result)) return;
      const at = this.clock();
      const d = data && typeof data === 'object' ? data : {};
      const row = {
        at,
        type: String(type || '').replace(/[^A-Z0-9_]/g, '').slice(0, 40),
        category: String(category || '').replace(/[^a-z_]/g, '').slice(0, 20),
        eventId: short(d.eventId) || '',
        userKey: userKeyOf(userId, this.env),
        groupId: short(d.groupId) || '',
        tripId: short(d.tripId) || '',
        tokens: Math.max(0, Math.min(99, Number(tokens) || 0)),
        result,
        err: String(err || '').replace(/[^A-Z0-9_]/g, '').slice(0, 40),
        reason: String(reason || '').replace(/[^a-z_]/g, '').slice(0, 30),
        node: this.node,
        sessionActive: null,
        expiresAt: at + RETENTION_DAYS * DAY,
      };
      this.stats.logged++;
      if (this.buf.length >= MAX_BUFFER) { this.buf.shift(); this.stats.dropped++; }
      this.buf.push(row);
      // Session state is filled in asynchronously before the flush (cached; never in the push path).
      if (typeof this.sessionActiveOf === 'function' && userId) {
        this._session(userId).then((v) => { row.sessionActive = v; }).catch(() => {});
      }
      if (this.buf.length >= FLUSH_MAX) this.flush().catch(() => {});
      else this._schedule();
    } catch { /* logging never breaks a push */ }
  }

  _schedule() {
    if (this.timer || this.flushMs <= 0) return;
    this.timer = setTimeout(() => { this.timer = null; this.flush().catch(() => {}); }, this.flushMs);
    if (this.timer.unref) this.timer.unref();
  }

  /** Writes the buffer in one insertMany. Concurrent calls share one flush. */
  async flush() {
    if (this.flushing) return this.flushing;
    if (this.timer) { clearTimeout(this.timer); this.timer = null; }
    const rows = this.retry.concat(this.buf.splice(0, FLUSH_MAX));
    this.retry = [];
    if (!rows.length) return 0;
    this.flushing = (async () => {
      try {
        await this.ensure();
        if (typeof this.soda.insertMany === 'function') await this.soda.insertMany(COLLECTION, rows);
        else for (const r of rows) await this.soda.insert(COLLECTION, r);
        this.stats.written += rows.length;
        return rows.length;
      } catch (e) {
        this.stats.flushFailed++;
        // One retry with the next flush; rows that already failed once are dropped (no pile-up during 429s).
        const fresh = rows.filter((r) => !this.retried.has(r));
        this.stats.dropped += rows.length - fresh.length;
        for (const r of fresh) this.retried.add(r);
        this.retry = fresh.slice(-MAX_BUFFER);
        this.logger.warn?.(`[push-log] flush failed (${rows.length} rows): ${String(e && e.message).slice(0, 120)}`);
        return 0;
      } finally {
        this.flushing = null;
        if (this.buf.length || this.retry.length) this._schedule();
      }
    })();
    return this.flushing;
  }

  /** Removes expired rows (small batches). Returns how many. Never throws. */
  async purge(now = this.clock()) {
    let removed = 0;
    try {
      await this.ensure();
      for (let i = 0; i < 10; i++) {
        const rows = await this.soda.query(COLLECTION, { expiresAt: { $lt: now } }, { limit: 100 });
        if (!rows.length) break;
        for (const r of rows) { await this.soda.remove(COLLECTION, r.key).catch(() => {}); removed++; }
        if (rows.length < 100) break;
      }
    } catch (e) { this.logger.warn?.(`[push-log] purge failed: ${String(e && e.message).slice(0, 120)}`); }
    return removed;
  }

  async stop() {
    if (this.timer) { clearTimeout(this.timer); this.timer = null; }
    await this.flush().catch(() => {});
  }
}

module.exports = { PushLog, userKeyOf, COLLECTION, RETENTION_DAYS, FLUSH_MS, FLUSH_MAX, MAX_BUFFER, RESULTS };
