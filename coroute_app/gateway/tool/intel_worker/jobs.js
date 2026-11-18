'use strict';
/**
 * v3.64 intelligence worker: the curated layers, built from raw export events in one streaming pass
 * (plain Node; DuckDB is optional and not needed at today's volume, see docs/intel_worker_runbook_v364.md).
 *
 *   hotspots      hazard events by geohash-7 (score, counts by type, riders) + SOS / crash outcomes by geohash-5
 *   places        stops by stop cell and reviews by place (stops, minutes, reasons, IST hours, stars, chips)
 *   speed         road counters by geohash-6 and time bucket + sampled positions by geohash-6 and IST hour (median)
 *   weather_risk  route weather by geohash-5 and IST hour (rain / wind / fog / heat shares, risk 0-100)
 *
 * Privacy: a cell is published only with >= kMin distinct riders (pseudonyms); safety outcomes (no rider ids) only
 * with >= kMin events. Pseudonyms in the erase list are skipped everywhere. Output carries no pseudonyms at all.
 * Memory: <= MAX_CELLS cells per layer, distinct riders counted up to RS_CAP per cell, <= 200 minutes kept per cell.
 */
const gh = require('../../src/intel/geohash');

const WEIGHTS = { skid: 3, swerve: 2, hard_brake: 1, pothole: 1, rough: 0.5 };
const RS_CAP = 64;
const MAX_CELLS = 200000;
const IST_MS = 330 * 60000;
const istHour = (t) => new Date(Number(t) + IST_MS).getUTCHours();
const fin = (v) => typeof v === 'number' && Number.isFinite(v);
const round = (v, d = 1) => (fin(v) ? Math.round(v * 10 ** d) / 10 ** d : null);

function median(arr) {
  if (!arr.length) return null;
  const a = [...arr].sort((x, y) => x - y);
  const m = Math.floor(a.length / 2);
  return a.length % 2 ? a[m] : (a[m - 1] + a[m]) / 2;
}

const addRider = (set, ph) => { if (ph && set.size < RS_CAP) set.add(ph); };
const inc = (o, k, n = 1) => { if (k != null) o[k] = (o[k] || 0) + n; };

class Aggregator {
  constructor({ kMin = 5, erased = new Set() } = {}) {
    this.kMin = kMin;
    this.erased = erased;
    this.hz = new Map(); // g7 -> { score, counts, riders }
    this.sf = new Map(); // g5 -> { n, kinds, codes, reasons, minSum, minN }
    this.st = new Map(); // stop cell or place -> { g7, n, riders, mins, reasons, guess, hours, rev }
    this.sp = new Map(); // g6 -> { tb: {}, hours: {}, riders }
    this.wx = new Map(); // g5 -> { hours: { h: {...} } }
    this.stats = { events: 0, skippedErased: 0, invalid: 0, cellsDropped: 0, byType: {} };
  }

  _cell(map, key, init) {
    let c = map.get(key);
    if (!c) {
      if (map.size >= MAX_CELLS) { this.stats.cellsDropped++; return null; }
      c = init();
      map.set(key, c);
    }
    return c;
  }

  /** One raw event (already parsed). Unknown or malformed events are counted and ignored. */
  add(e) {
    if (!e || typeof e !== 'object') { this.stats.invalid++; return; }
    if (e.ph && this.erased.has(e.ph)) { this.stats.skippedErased++; return; }
    this.stats.events++;
    inc(this.stats.byType, e.ty);
    switch (e.ty) {
      case 'hazard': return this._hazard(e);
      case 'safety': return this._safety(e);
      case 'stop': return this._stop(e);
      case 'review': return this._review(e);
      case 'road': return this._road(e);
      case 'position': return this._position(e);
      case 'weather': return this._weather(e);
      default: return undefined; // erase / crash: handled elsewhere or not curated yet
    }
  }

  _hazard(e) {
    if (!gh.isValid(String(e.g7 || '')) || String(e.g7).length !== 7 || !WEIGHTS[e.e]) { this.stats.invalid++; return; }
    const c = this._cell(this.hz, e.g7, () => ({ score: 0, counts: {}, riders: new Set() }));
    if (!c) return;
    const conf = fin(e.conf) ? Math.min(1, Math.max(0.1, e.conf)) : 1;
    c.score += WEIGHTS[e.e] * conf;
    inc(c.counts, e.e);
    addRider(c.riders, e.ph);
  }

  _safety(e) {
    const g5 = String(e.g5 || '');
    if (!gh.isValid(g5) || g5.length !== 5) { this.stats.invalid++; return; }
    const c = this._cell(this.sf, g5, () => ({ n: 0, kinds: {}, codes: {}, reasons: {}, minSum: 0, minN: 0 }));
    if (!c) return;
    c.n++;
    inc(c.kinds, e.kind === 'crash' ? 'crash' : 'sos');
    inc(c.codes, e.code);
    if (e.reason) inc(c.reasons, e.reason);
    if (fin(e.min) && e.min >= 0 && e.min < 7 * 24 * 60) { c.minSum += e.min; c.minN++; }
  }

  _place(key, g7) {
    return this._cell(this.st, key, () => ({ g7: g7 || null, n: 0, riders: new Set(), mins: [], reasons: {}, guess: {}, hours: new Array(24).fill(0),
      rev: new Map() /* ph -> { stars, t, chips, status } (latest per rider) */ }));
  }

  _stop(e) {
    const key = String(e.cell || '');
    if (!key || key.length > 64 || !fin(e.min) || e.min < 0 || e.min > 24 * 60) { this.stats.invalid++; return; }
    const c = this._place(key, gh.isValid(String(e.g7 || '')) ? e.g7 : null);
    if (!c) return;
    if (!c.g7 && gh.isValid(String(e.g7 || ''))) c.g7 = e.g7;
    c.n++;
    addRider(c.riders, e.ph);
    if (c.mins.length < 200) c.mins.push(e.min);
    if (e.reason) inc(c.reasons, e.reason);
    if (e.guess) inc(c.guess, e.guess);
    if (Number.isInteger(e.hour) && e.hour >= 0 && e.hour < 24) c.hours[e.hour]++;
  }

  _review(e) {
    const key = String(e.place || '');
    if (!key || key.length > 64 || !e.ph || !fin(e.stars) || e.stars < 1 || e.stars > 5) { this.stats.invalid++; return; }
    const c = this._place(key, gh.isValid(String(e.g7 || '')) ? e.g7 : null);
    if (!c) return;
    if (!c.g7 && gh.isValid(String(e.g7 || ''))) c.g7 = e.g7;
    if (!c.cat && e.cat) c.cat = e.cat;
    const prev = c.rev.get(e.ph);
    if (!prev || (Number(e.t) || 0) >= prev.t) {
      if (!prev && c.rev.size >= 500) return;
      c.rev.set(e.ph, { stars: e.stars, t: Number(e.t) || 0, chips: Array.isArray(e.chips) ? e.chips.slice(0, 10) : [], hidden: e.status === 'HIDDEN' });
    }
  }

  _road(e) {
    for (const row of Array.isArray(e.c) ? e.c.slice(0, 400) : []) {
      const [g6, tb, d, s] = row;
      if (!gh.isValid(String(g6 || '')) || String(g6).length !== 6 || !fin(d) || !fin(s) || d <= 0 || s <= 0 || d / s > 70) { this.stats.invalid++; continue; }
      const c = this._cell(this.sp, g6, () => ({ tb: {}, hours: {}, riders: new Set() }));
      if (!c) continue;
      const b = c.tb[tb] || (c.tb[tb] = { m: 0, s: 0 });
      b.m += d; b.s += s;
      addRider(c.riders, e.ph);
    }
  }

  _position(e) {
    const g7 = String(e.g7 || '');
    if (!gh.isValid(g7) || g7.length !== 7 || !fin(e.v) || e.v < 0 || e.v > 200 || !fin(e.t)) { this.stats.invalid++; return; }
    const c = this._cell(this.sp, g7.slice(0, 6), () => ({ tb: {}, hours: {}, riders: new Set() }));
    if (!c) return;
    const h = istHour(e.t);
    const x = c.hours[h] || (c.hours[h] = { n: 0, v: [] });
    x.n++;
    if (x.v.length < 200) x.v.push(e.v);
    addRider(c.riders, e.ph);
  }

  _weather(e) {
    const g5 = String(e.g5 || '');
    if (!gh.isValid(g5) || g5.length !== 5 || !fin(e.t)) { this.stats.invalid++; return; }
    const c = this._cell(this.wx, g5, () => ({ hours: {} }));
    if (!c) return;
    const h = istHour(e.t);
    const x = c.hours[h] || (c.hours[h] = { n: 0, rain: 0, wind: 0, fog: 0, heat: 0, cold: 0, tSum: 0, tN: 0, gustMax: 0 });
    x.n++;
    if ((fin(e.rainP) && e.rainP >= 50) || (fin(e.rainMm) && e.rainMm > 0.5)) x.rain++;
    const gust = Math.max(fin(e.gust) ? e.gust : 0, fin(e.wind) ? e.wind * 1.3 : 0);
    if (gust >= 40) x.wind++;
    x.gustMax = Math.max(x.gustMax, gust);
    if ((fin(e.vis) && e.vis < 1) || e.icon === 'fog') x.fog++;
    if (fin(e.temp)) { x.tSum += e.temp; x.tN++; if (e.temp >= 38) x.heat++; if (e.temp <= 5) x.cold++; }
  }

  /** The curated documents (no pseudonyms). Deterministic for the same input (sorted). */
  result() {
    const k = this.kMin;
    const out = [];
    const geo = (cell) => {
      const g = gh.isValid(String(cell || '')) ? cell : null;
      if (!g) return { g4: null, lat: null, lng: null };
      const c = gh.center(g);
      return { g4: g.slice(0, 4), lat: round(c.lat, 5), lng: round(c.lng, 5) };
    };
    for (const [g7, c] of this.hz) {
      if (c.riders.size < k) continue;
      out.push({ layer: 'hotspots', cell: g7, kind: 'hazard', ...geo(g7), score: round(c.score, 2), counts: c.counts, riders: c.riders.size });
    }
    for (const [g5, c] of this.sf) {
      if (c.n < k) continue;
      out.push({ layer: 'hotspots', cell: g5, kind: 'safety', ...geo(g5), events: c.n, kinds: c.kinds, codes: c.codes, reasons: c.reasons,
        avgOpenMin: c.minN ? round(c.minSum / c.minN, 0) : null });
    }
    for (const [key, c] of this.st) {
      const reviews = [...c.rev.entries()].filter(([, r]) => !r.hidden);
      const people = new Set([...c.riders, ...reviews.map(([ph]) => ph)]);
      if (people.size < k) continue;
      const chips = {};
      for (const [, r] of reviews) for (const ch of r.chips) inc(chips, ch);
      out.push({ layer: 'places', cell: key, ...geo(c.g7), cat: c.cat || null,
        stops: c.n ? { n: c.n, riders: c.riders.size, medianMin: median(c.mins), reasons: c.reasons, guess: c.guess, hours: c.hours } : null,
        reviews: reviews.length ? { n: reviews.length, avgStars: round(reviews.reduce((s, [, r]) => s + r.stars, 0) / reviews.length, 2), chips } : null,
        riders: Math.min(RS_CAP, people.size) });
    }
    for (const [g6, c] of this.sp) {
      if (c.riders.size < k) continue;
      const tb = {};
      for (const [b, v] of Object.entries(c.tb)) tb[b] = { km: round(v.m / 1000, 2), hours: round(v.s / 3600, 3), avgKmh: round((v.m / v.s) * 3.6, 1) };
      const hours = {};
      for (const [h, v] of Object.entries(c.hours)) hours[h] = { n: v.n, p50Kmh: median(v.v) };
      out.push({ layer: 'speed', cell: g6, ...geo(g6), tb, hours, riders: c.riders.size });
    }
    for (const [g5, c] of this.wx) {
      const hours = {};
      for (const [h, x] of Object.entries(c.hours)) {
        const share = (v) => round(v / x.n, 2);
        const risk = Math.min(100, Math.round(40 * x.rain / x.n + 25 * x.wind / x.n + 25 * x.fog / x.n + 10 * (x.heat + x.cold) / x.n));
        hours[h] = { n: x.n, rain: share(x.rain), wind: share(x.wind), fog: share(x.fog), heat: share(x.heat), cold: share(x.cold),
          avgTemp: x.tN ? round(x.tSum / x.tN, 1) : null, gustMax: round(x.gustMax, 0), risk };
      }
      out.push({ layer: 'weather_risk', cell: g5, ...geo(g5), hours });
    }
    out.sort((a, b) => (a.layer + a.cell).localeCompare(b.layer + b.cell));
    return out;
  }
}

module.exports = { Aggregator, median, WEIGHTS, RS_CAP };
