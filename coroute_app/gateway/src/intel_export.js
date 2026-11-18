'use strict';
/**
 * v3.64 intelligence raw export (plan phase 3: docs/CoRoute_intelligence_platform_plan_v364.md, runbook
 * docs/intel_worker_runbook_v364.md). OFF unless INTEL_EXPORT_ENABLED=true AND INTEL_PSEUDO_KEY (>= 32 chars) AND an
 * upload target (INTEL_RAW_PAR_URL) are set. Disabled = no listeners, no timers, no files, no work.
 *
 * What leaves this server (gzipped NDJSON, one file per type per flush, raw/<type>/dt=YYYY-MM-DD/hh=HH/<node>-...):
 *   position  ph, rh, g7 cell, speed (5 km/h steps), heading bucket, time (30 s steps); one per 30 s per rider, taken
 *             from the intel engine's already TRIMMED track (first / last 300 m never exported); consenting riders only
 *   road      ph, the engine's per-cell road counters (geohash-6, time bucket, metres, seconds, turn, speed sum) + stops
 *   hazard    ph, type, geohash-7, heading / speed bucket, time, confidence (app event batches)
 *   safety    SOS / crash: kind + status code + reason code, geohash-5, time (hour), minutes open. No rider id, no text
 *   crash     crash alarm outcome codes only (ok / sent, feedback real / false, shadow verdict). No features, no position
 *   stop      ph, stop cell (~80 m) + its geohash-7, minutes, guess, reason, IST hour (rider_stops, consenting riders)
 *   review    ph, place id / cell, category, stars, chips, status, flagged. NEVER the text or the place name
 *   weather   route weather the riders were shown: geohash-5, hour, temperature, rain, wind, cloud, visibility, icon
 *   erase     ph of an account that was deleted (the worker drops that pseudonym everywhere)
 * ph = HMAC-SHA256(INTEL_PSEUDO_KEY, 'rider|' + userId) (first 32 hex). The key never leaves this server and is never logged.
 * No names, e-mails, phones, medical details, device ids, message texts or exact positions are ever written.
 *
 * Safety: record() is synchronous, O(1) and never throws; uploads run on timers (unref'd), with a timeout, at most one
 * at a time, skipped while the node sheds load. A slow or dead target only fills the bounded spool (oldest files
 * dropped) — rides, SOS and every request path are never waited on.
 */
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');
const zlib = require('zlib');
const gh = require('./intel/geohash');

const TYPES = ['position', 'road', 'hazard', 'safety', 'crash', 'stop', 'review', 'weather', 'erase'];
const HAZARD_TYPES = new Set(['skid', 'swerve', 'hard_brake', 'pothole', 'rough']);
const STATE = 'intel_export_state';
const MAX_TRIES = 3;
const BACKOFF_MS = [60000, 5 * 60000, 15 * 60000];

const num = (v) => (Number.isFinite(Number(v)) ? Number(v) : null);
const r1 = (v) => (Number.isFinite(Number(v)) ? Math.round(Number(v) * 10) / 10 : null);
const validPos = (lat, lng) => Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
const istHour = (t) => new Date(t + 330 * 60000).getUTCHours();
const code = (s, max = 32) => String(s || '').toUpperCase().replace(/[^A-Z0-9_]/g, '').slice(0, max) || null;

/** Settings from the environment (read once per start; documented in deploy/.env.example). */
function exportConfig(env = process.env) {
  const int = (k, d, lo, hi) => { const n = Number(env[k]); return Number.isFinite(n) && n > 0 ? Math.min(hi, Math.max(lo, Math.floor(n))) : d; };
  return {
    enabled: String(env.INTEL_EXPORT_ENABLED || '').toLowerCase() === 'true',
    pseudoKey: env.INTEL_PSEUDO_KEY || '',
    parUrl: (env.INTEL_RAW_PAR_URL || '').trim(),
    token: env.INTEL_RAW_TOKEN || '',
    spoolDir: (env.INTEL_EXPORT_SPOOL_DIR || '').trim() || path.join(os.tmpdir(), 'coroute-intel-spool'),
    spoolMaxMb: int('INTEL_EXPORT_SPOOL_MAX_MB', 50, 1, 2000),
    everyMin: int('INTEL_EXPORT_EVERY_MIN', 15, 1, 240),
    maxEvents: int('INTEL_EXPORT_MAX_EVENTS', 20000, 100, 500000),
    batchEvents: int('INTEL_EXPORT_BATCH_EVENTS', 5000, 10, 100000),
    timeoutMs: int('INTEL_EXPORT_TIMEOUT_MS', 15000, 1000, 120000),
    posSampleS: int('INTEL_EXPORT_POS_SAMPLE_S', 30, 5, 600),
    // Expiry of the upload link (PAR), e.g. 2027-02-16T10:12:12Z. Unset = no expiry warning. Update it when the link is renewed.
    expiresAt: env.INTEL_RAW_EXPIRES_AT ? (Date.parse(env.INTEL_RAW_EXPIRES_AT) || 0) : 0,
  };
}

/** Why the export is off ('' = it can run). */
function whyOff(cfg) {
  if (!cfg.enabled) return 'INTEL_EXPORT_ENABLED is not true';
  if (!cfg.pseudoKey || cfg.pseudoKey.length < 32) return 'INTEL_PSEUDO_KEY is missing or shorter than 32 characters';
  if (!/^https:\/\//i.test(cfg.parUrl) && !(process.env.NODE_ENV === 'test' && /^http:\/\/127\.0\.0\.1/.test(cfg.parUrl))) return 'INTEL_RAW_PAR_URL must be an https:// upload URL';
  return '';
}

function pseudonymizer(key) {
  const h = (s) => crypto.createHmac('sha256', key).update(s).digest('hex');
  return { rider: (uid) => h(`rider|${uid}`).slice(0, 32), ride: (gid) => h(`ride|${gid}`).slice(0, 24) };
}

class IntelExport {
  constructor({ cfg = exportConfig(), logger = console, clock = Date.now, fetchImpl = globalThis.fetch, nodeName = 'node', consent = null, shedding = () => false } = {}) {
    this.cfg = cfg;
    this.log = logger;
    this.clock = clock;
    this.fetchImpl = fetchImpl;
    this.node = String(nodeName).replace(/[^A-Za-z0-9_-]/g, '').slice(0, 32) || 'node';
    this.consent = consent; // { get(uid) -> Promise<bool>, peek(uid) -> bool|undefined }
    this.shedding = shedding;
    this.off = whyOff(cfg);
    this.enabled = !this.off;
    this.ps = this.enabled ? pseudonymizer(cfg.pseudoKey) : null;
    this.buf = [];
    this.pending = []; // events waiting for a consent answer: { uid, ev }
    this.lastPos = new WeakMap(); // engine accumulator -> last exported t
    this.seq = 0;
    this.timers = [];
    this.retry = new Map(); // spool file -> { tries, nextAt }
    this._uploading = null;
    this.stats = { recorded: 0, dropped: 0, noConsent: 0, files: 0, uploaded: 0, uploadFailed: 0, filesDropped: 0, bytesUploaded: 0, lastUploadAt: 0, lastError: '' };
  }

  // ------------------------------------------------------------------------------------------- recording (sync)
  /** Adds one event. Never throws, never awaits. `uid` (optional) is checked for consent and replaced by ph. */
  record(type, ev, uid = null) {
    if (!this.enabled) return false;
    try {
      if (!TYPES.includes(type) || !ev || typeof ev !== 'object') return false;
      const e = { ty: type, ...ev };
      if (uid) {
        const on = this.consent && typeof this.consent.peek === 'function' ? this.consent.peek(uid) : undefined;
        if (on === false) { this.stats.noConsent++; return false; }
        e.ph = this.ps.rider(uid);
        if (on !== true) { this._push(this.pending, { uid, e }); return true; } // checked at flush
      }
      this._push(this.buf, e);
      return true;
    } catch (err) {
      this.log.warn?.(`[intel-export] record: ${String(err && err.message).slice(0, 80)}`);
      return false;
    }
  }

  _push(list, item) {
    list.push(item);
    this.stats.recorded++;
    while (this.buf.length + this.pending.length > this.cfg.maxEvents) {
      (this.pending.length ? this.pending : this.buf).shift();
      this.stats.dropped++;
    }
  }

  /** Engine hook: one committed (trimmed) point of a consenting rider; exported once per posSampleS. */
  samplePosition(acc, p) {
    if (!this.enabled || !acc || !p) return;
    try {
      const step = this.cfg.posSampleS * 1000;
      const last = this.lastPos.get(acc) || 0;
      if (p.t - last < step) return;
      this.lastPos.set(acc, p.t);
      if (!validPos(p.lat, p.lng)) return;
      this.record('position', {
        rh: this.ps.ride(acc.gid), g7: gh.encode(p.lat, p.lng, 7), v: Math.round((Number(p.v) || 0) / 5) * 5,
        hb: Number.isFinite(acc.heading) ? Math.round(((acc.heading % 360) + 360) % 360 / 45) % 8 : -1,
        t: Math.floor(p.t / step) * step,
      }, acc.uid);
    } catch { /* never in the way of telemetry */ }
  }

  /** Engine hook: a raw row that passed the consent check (before it is written to intel_raw). */
  fromRaw(r) {
    if (!this.enabled || !r) return;
    try {
      if (r.k === 'ride') {
        this.record('road', { t: r.t, te: r.te || r.t, c: (r.d?.c || []).slice(0, 400), s: (r.d?.s || []).slice(0, 50) }, r.uid);
      } else if (r.k === 'evs') {
        for (const x of (r.d?.e || []).slice(0, 200)) {
          const [ty, g7, hb, sb, ts, conf] = x;
          if (ty === 'sos' || ty === 'crash') this.record('safety', { kind: ty, code: 'RAISED', g5: String(g7).slice(0, 5), t: Math.floor(Number(ts) / 3600000) * 3600000 });
          else if (HAZARD_TYPES.has(ty)) this.record('hazard', { e: ty, g7, hb, sb, t: ts, conf }, r.uid);
        }
      } else if (r.k === 'crash') {
        const d = r.d || {};
        this.record('crash', { o: d.o === 'sent' ? 'sent' : 'ok', ...(d.fb ? { fb: d.fb } : {}), ...(d.sh ? { sh: d.sh.fires ? 1 : 0 } : {}), t: Math.floor(r.t / 3600000) * 3600000 });
      }
    } catch { /* never in the way */ }
  }

  /** convoys 'emergency' (gid, alert, kind): the outcome of an SOS / crash alert as codes. */
  onEmergency(gid, alert, kind) {
    if (!this.enabled || kind !== 'RESOLVED' || !alert) return;
    try {
      if (this.consent?.peek && alert.userId && this.consent.peek(alert.userId) === false) return;
      const lat = Number(alert.lat), lng = Number(alert.lng);
      const raised = Number(alert.raisedAt || alert.createdAt) || 0;
      const at = Number(alert.resolvedAt) || this.clock();
      const isCrash = /CRASH|RIDER_DOWN/.test(String(alert.type || '')) || ['CRASH_AUTO', 'WEARABLE', 'NEED_HELP'].includes(String(alert.source || ''));
      this.record('safety', {
        kind: isCrash ? 'crash' : 'sos', code: code(alert.status || 'RESOLVED'), reason: code(alert.resolveReason),
        g5: validPos(lat, lng) ? gh.encode(lat, lng, 5) : null, t: Math.floor(at / 3600000) * 3600000,
        min: raised ? Math.max(0, Math.round((at - raised) / 60000)) : null,
      });
    } catch { /* never in the way */ }
  }

  /** convoys 'event' (gid, ev): WEATHER_UPDATE carries the route weather the riders were shown. */
  onRoomEvent(gid, ev) {
    if (!this.enabled || !ev || ev.type !== 'WEATHER_UPDATE') return;
    try {
      const samples = Array.isArray(ev.weather?.samples) ? ev.weather.samples.slice(0, 20) : [];
      for (const s of samples) {
        const lat = Number(s.lat), lng = Number(s.lng);
        if (!validPos(lat, lng) || s.hasData === false) continue;
        const atMs = Number(s.at) > 1e12 ? Number(s.at) : Number(s.at) * 1000;
        this.record('weather', {
          g5: gh.encode(lat, lng, 5), t: Number.isFinite(atMs) ? Math.floor(atMs / 3600000) * 3600000 : Math.floor(this.clock() / 3600000) * 3600000,
          temp: r1(s.tempC), feels: r1(s.feelsC), rainP: num(s.precipProb), rainMm: r1(s.precipMm), wind: r1(s.windKmh), gust: r1(s.gustKmh),
          cloud: num(s.cloudPct), vis: r1(s.visKm), icon: typeof s.icon === 'string' ? s.icon.slice(0, 16) : null,
        });
      }
    } catch { /* never in the way */ }
  }

  /** Account deleted: the worker drops this pseudonym from every curated layer. */
  onErase(userId) {
    if (!this.enabled || !userId) return;
    try { this._push(this.buf, { ty: 'erase', ph: this.ps.rider(userId), t: this.clock() }); } catch { /* best effort */ }
  }

  // ------------------------------------------------------------------------------------------- pull (lease holder)
  /** Stops and reviews written since the last run (watermarks in intel_export_state); consenting riders only. */
  async pull(soda, { limit = 500 } = {}) {
    if (!this.enabled || !soda) return { stops: 0, reviews: 0 };
    await soda.ensureCollection(STATE).catch(() => {});
    const out = { stops: 0, reviews: 0 };
    const wm = async (id) => (await soda.findOne(STATE, { id }).catch(() => null))?.value?.at || 0;
    const save = (id, at) => soda.upsertBy(STATE, { id }, { id, at, upd: this.clock() }).catch(() => {});
    const step = async (id, coll, fn) => {
      const since = await wm(id);
      let rows = [];
      try { rows = await soda.query(coll, { updatedAt: { $gt: since } }, { limit, orderBy: [{ path: 'updatedAt', datatype: 'number', order: 'asc' }] }); } catch { return 0; }
      let max = since, n = 0;
      for (const row of rows) {
        const v = row.value || {};
        max = Math.max(max, Number(v.updatedAt) || 0);
        if (!v.userId || !(await this.consent?.get?.(v.userId).catch(() => false))) { this.stats.noConsent++; continue; }
        if (fn(v)) n++;
      }
      if (max > since) await save(id, max);
      return n;
    };
    out.stops = await step('stops', 'rider_stops', (v) => {
      const lat = Number(v.lat), lng = Number(v.lng);
      return this.record('stop', {
        cell: String(v.cellId || '').slice(0, 40), g7: validPos(lat, lng) ? gh.encode(lat, lng, 7) : null, min: num(v.minutes),
        guess: code(v.guess, 16), reason: code(v.reason, 16), hour: Number.isFinite(Number(v.startedAt)) ? istHour(Number(v.startedAt)) : null,
        t: Math.floor((Number(v.startedAt) || this.clock()) / 900000) * 900000,
      }, v.userId);
    });
    out.reviews = await step('reviews', 'place_reviews', (v) => {
      const lat = Number(v.lat), lng = Number(v.lng);
      return this.record('review', {
        place: String(v.placeId || '').slice(0, 64), g7: validPos(lat, lng) ? gh.encode(lat, lng, 7) : null,
        cat: code(v.category, 16), stars: Math.max(1, Math.min(5, Math.round(Number(v.rating) || 0))) || null,
        chips: (Array.isArray(v.chips) ? v.chips : []).filter((c) => /^[a-z][a-z0-9_]{0,31}$/.test(c)).slice(0, 10),
        status: code(v.status, 16), flagged: v.flagged === true, t: Number(v.updatedAt) || this.clock(),
      }, v.userId);
    });
    return out;
  }

  // ------------------------------------------------------------------------------------------- spool + upload
  /** Moves the buffer into gzipped spool files (one per type per hour, ≤ batchEvents lines each). */
  async flush() {
    if (!this.enabled) return 0;
    // events of riders whose consent was unknown when recorded
    const pend = this.pending.splice(0);
    for (const { uid, e } of pend) {
      const ok = await Promise.resolve(this.consent?.get?.(uid)).catch(() => false);
      if (ok) this.buf.push(e); else this.stats.noConsent++;
    }
    if (!this.buf.length) return 0;
    const all = this.buf.splice(0);
    const groups = new Map();
    for (const e of all) {
      const t = Number(e.t) || this.clock();
      const d = new Date(t);
      const key = `${e.ty}|${d.toISOString().slice(0, 10)}|${String(d.getUTCHours()).padStart(2, '0')}`;
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(e);
    }
    await fs.promises.mkdir(this.cfg.spoolDir, { recursive: true, mode: 0o700 });
    let files = 0;
    for (const [key, list] of groups) {
      const [ty, dt, hh] = key.split('|');
      for (let i = 0; i < list.length; i += this.cfg.batchEvents) {
        const body = list.slice(i, i + this.cfg.batchEvents).map((e) => JSON.stringify({ v: 1, ...e })).join('\n') + '\n';
        const gz = zlib.gzipSync(body);
        const name = `raw__${ty}__dt=${dt}__hh=${hh}__${this.node}-${this.clock()}-${process.pid}-${++this.seq}.ndjson.gz`;
        await fs.promises.writeFile(path.join(this.cfg.spoolDir, name), gz, { mode: 0o600 });
        files++;
      }
    }
    this.stats.files += files;
    await this._bound();
    return files;
  }

  /** Keeps the spool under spoolMaxMb (oldest files dropped and counted). */
  async _bound() {
    const list = await this._spoolFiles();
    let total = list.reduce((s, f) => s + f.size, 0);
    const max = this.cfg.spoolMaxMb * 1024 * 1024;
    for (const f of list) {
      if (total <= max) break;
      await fs.promises.unlink(f.path).catch(() => {});
      this.retry.delete(f.name);
      total -= f.size;
      this.stats.filesDropped++;
    }
  }

  async _spoolFiles() {
    let names = [];
    try { names = await fs.promises.readdir(this.cfg.spoolDir); } catch { return []; }
    const out = [];
    for (const name of names.filter((n) => n.startsWith('raw__') && n.endsWith('.ndjson.gz'))) {
      try { const st = await fs.promises.stat(path.join(this.cfg.spoolDir, name)); out.push({ name, path: path.join(this.cfg.spoolDir, name), size: st.size, mtime: st.mtimeMs }); } catch { /* gone */ }
    }
    return out.sort((a, b) => a.mtime - b.mtime || a.name.localeCompare(b.name));
  }

  /** Object name in the raw zone for a spool file name. */
  static objectName(file) { return file.replace(/^raw__([a-z]+)__(dt=[0-9-]+)__(hh=\d\d)__/, 'raw/$1/$2/$3/'); }

  /** Uploads due spool files (one at a time). Dropped after MAX_TRIES failures. Never throws. */
  upload() {
    if (!this.enabled) return Promise.resolve(0);
    if (this._uploading) return this._uploading;
    this._uploading = (async () => {
      if (this.shedding()) return 0;
      let n = 0;
      for (const f of await this._spoolFiles()) {
        const r = this.retry.get(f.name);
        if (r && r.nextAt > this.clock()) continue;
        try {
          const body = await fs.promises.readFile(f.path);
          const url = this.cfg.parUrl.replace(/\/?$/, '/') + IntelExport.objectName(f.name).split('/').map(encodeURIComponent).join('/');
          const headers = { 'Content-Type': 'application/gzip', 'Content-Length': String(body.length) };
          if (this.cfg.token) headers.Authorization = `Bearer ${this.cfg.token}`;
          const res = await this.fetchImpl(url, { method: 'PUT', headers, body, signal: AbortSignal.timeout(this.cfg.timeoutMs) });
          if (!res || !res.ok) throw new Error(`upload ${res ? res.status : 'no answer'}`);
          await fs.promises.unlink(f.path).catch(() => {});
          this.retry.delete(f.name);
          this.stats.uploaded++; this.stats.bytesUploaded += body.length; this.stats.lastUploadAt = this.clock();
          n++;
        } catch (e) {
          const tries = (r?.tries || 0) + 1;
          this.stats.uploadFailed++;
          this.stats.lastError = String(e && e.message).replace(/https?:\/\/\S+/g, '<url>').slice(0, 80); // the PAR URL is a secret
          if (tries >= MAX_TRIES) {
            await fs.promises.unlink(f.path).catch(() => {});
            this.retry.delete(f.name);
            this.stats.filesDropped++;
            this.log.warn?.(`[intel-export] a batch was dropped after ${MAX_TRIES} failed uploads (${this.stats.lastError})`);
          } else {
            this.retry.set(f.name, { tries, nextAt: this.clock() + BACKOFF_MS[tries - 1] });
          }
          if (tries < MAX_TRIES) break; // the target is down: try the rest later (no retry storm)
        }
      }
      return n;
    })().catch(() => 0).finally(() => { this._uploading = null; });
    return this._uploading;
  }

  async tick() {
    try { await this.flush(); } catch (e) { this.log.warn?.(`[intel-export] spool write failed: ${String(e && e.message).slice(0, 80)}`); }
    return this.upload();
  }

  start() {
    if (!this.enabled) return;
    const t1 = setInterval(() => { this.tick().catch(() => {}); }, this.cfg.everyMin * 60000);
    const t2 = setInterval(() => { this.upload().catch(() => {}); }, 60000); // retries of earlier files
    for (const t of [t1, t2]) { t.unref?.(); this.timers.push(t); }
  }

  async stop() {
    for (const t of this.timers) clearInterval(t);
    this.timers = [];
    if (this.enabled) await this.flush().catch(() => {}); // kept in the spool; uploaded after the restart
  }

  status() {
    const alerts = [];
    if (this.stats.uploadFailed > 0) {
      alerts.push(`Upload failures detected: ${this.stats.uploadFailed} failed (last error: ${this.stats.lastError || 'unknown'})`);
    }
    if (this.cfg.expiresAt) {
      const msLeft = this.cfg.expiresAt - this.clock();
      const daysLeft = Math.floor(msLeft / 86400000);
      if (daysLeft < 14) {
        alerts.push(daysLeft <= 0 ? 'PAR upload URL has expired! Renew immediately.' : `PAR upload URL expires in ${daysLeft} days (${new Date(this.cfg.expiresAt).toISOString().slice(0, 10)}) - renewal required.`);
      }
    }
    return {
      enabled: this.enabled,
      off: this.off || null,
      buffered: this.buf.length + this.pending.length,
      expiresAt: this.cfg.expiresAt ? new Date(this.cfg.expiresAt).toISOString() : null,
      daysUntilExpiry: this.cfg.expiresAt ? Math.floor((this.cfg.expiresAt - this.clock()) / 86400000) : null,
      alerts,
      ...this.stats
    };
  }
}

/**
 * Wires the export into the gateway (src/app.js). Returns the IntelExport (enabled or not). When off, nothing is
 * registered: zero listeners, zero timers.
 */
function attachIntelExport({ intel, convoys, soda, repo, lease, shedder, metrics, logger = console, nodeName, cfg = exportConfig(), fetchImpl, clock } = {}) {
  const ex = new IntelExport({ cfg, logger, nodeName, consent: intel?.consent || null, shedding: () => !!(shedder && shedder.shedding && shedder.shedding()),
    ...(fetchImpl ? { fetchImpl } : {}), ...(clock ? { clock } : {}) });
  if (!ex.enabled) {
    if (cfg.enabled) logger.warn?.(`[intel-export] not started: ${ex.off}`);
    return ex;
  }
  if (intel) intel.exporter = ex;
  if (convoys && typeof convoys.on === 'function') {
    convoys.on('emergency', (gid, alert, kind) => ex.onEmergency(gid, alert, kind));
    convoys.on('event', (gid, ev) => ex.onRoomEvent(gid, ev));
  }
  if (repo && !repo.__intelExportCascade && typeof repo.deleteUserCascade === 'function') {
    repo.__intelExportCascade = true;
    const cascade = repo.deleteUserCascade.bind(repo);
    repo.deleteUserCascade = async (user, opts) => {
      const out = await cascade(user, opts);
      if (user && user.userId) ex.onErase(user.userId);
      return out;
    };
  }
  if (lease && soda) lease.run('intel-export-pull', cfg.everyMin * 60000, () => ex.pull(soda), { firstDelayMs: 5 * 60000 });
  if (metrics && typeof metrics.source === 'function') {
    metrics.source(() => [{ name: 'coroute_intel_export_total', help: 'Intelligence raw export counters (this node).', type: 'counter',
      values: ['recorded', 'dropped', 'noConsent', 'files', 'uploaded', 'uploadFailed', 'filesDropped', 'bytesUploaded'].map((k) => [{ kind: k }, ex.stats[k]]) }]);
  }
  ex.start();
  logger.info?.('[intel-export] raw export on (pseudonymised, consenting riders only)');
  return ex;
}

module.exports = { IntelExport, attachIntelExport, exportConfig, whyOff, pseudonymizer, TYPES };
