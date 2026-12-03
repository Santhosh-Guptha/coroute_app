'use strict';
/**
 * v3.64 Stops, stays and food intelligence (task #52).
 *
 * The phone notices where a rider stopped (any place, mapped or not: radius 120 m, lib/domain/places/stop_dwell.dart):
 *   15-60 min  -> likely FOOD (dhaba, restaurant, cafe)        -> "How was the food?"
 *   >= 120 min -> likely STAY (hotel, homestay)                -> "How was the stay?"
 *   60-120 min, or unclear -> "Why did you stop here?" (Food / Stay / Fuel / Break / Repair / Sightseeing / Other)
 * The question is asked only when stopped or after the ride, never while riding, never during an SOS.
 *
 *   POST /api/places/stops                   the phone reports one stop (private; proof that the rider was there)
 *   POST /api/places/stops/:stopId/reason    "Why did you stop here?" answer (+2 points)
 *   GET  /api/places/suggest                 the best food / stays along a route or around a point (+ fuel/break signals)
 *   POST /api/places/reviews/:reviewId/report a rider flags a review (3 riders: hidden until an admin checks)
 *   GET  /api/me/review-points               my review points (for future rewards) and the latest entries
 *   GET  /api/admin/review-points            points leaderboard for the admin (user ids, no other personal data)
 *
 * Review points (ledger `review_points`, unique entryId => idempotent):
 *   REVIEW +10, TAGS +5 (at least one chip), TEXT +5 (20+ characters), SUGGESTED +5 (a place CoRoute suggested),
 *   STOP_REASON +2. Rules against abuse: points only for a review backed by a stop the rider really made there
 *   (reported stop of >= 10 min, at most 250 m away, within the last 48 h, and not contradicted by the ride track),
 *   once per stop and once per place per 24 h, at most POINTS_DAY_CAP points a day. An admin hiding a review takes its
 *   points back (REVERSAL entries).
 *
 * Privacy: stops are stored per rider with coordinates rounded to the ~80 m cell (no tracks), deleted with the account
 * and after 90 days. Public output (suggestions) has places only: name, category, rounded position, stars, counts,
 * top chips. Never user ids, names, or single-rider stop data (fuel / break signals need 2+ different riders).
 */
const crypto = require('crypto');
const rateLimit = require('express-rate-limit');
const { haversine, pointToSegment, decodePolyline } = require('./geo_math');

const DAY = 86400000;
const STOPS = 'rider_stops';
const POINTS = 'review_points';
const CELL_DEG = 0.0007; // ~78 m north-south
const CLUSTER_M = 80;
const STOP_ID = /^st_[a-zA-Z0-9_-]{6,40}$/;
const REASONS = Object.freeze(['food', 'stay', 'fuel', 'break', 'repair', 'sightseeing', 'other']);
const POINT_RULES = Object.freeze({ REVIEW: 10, TAGS: 5, TEXT: 5, SUGGESTED: 5, STOP_REASON: 2 });
const POINTS_DAY_CAP = 60;
// v3.62 reviews v2: covered parking also counts as bike friendly.
const BIKE_CHIPS = Object.freeze(['bike_parking', 'safe_parking', 'safe', 'covered_parking']);
/** v3.62 rider chips (reviewsV2). `good_value` stays readable; new apps label it "Worth the stop". */
const REVIEW_CHIPS_V2 = Object.freeze([
  { id: 'rider_friendly', label: 'Rider friendly' }, { id: 'open_late', label: 'Open late' }, { id: 'covered_parking', label: 'Covered parking' },
  { id: 'gear_drying', label: 'Gear drying' }, { id: 'hot_water', label: 'Hot water' }, { id: 'quiet', label: 'Quiet' },
  { id: 'fuel_quality', label: 'Good fuel' }, { id: 'shade', label: 'Shade' }, { id: 'worth_stop', label: 'Worth the stop' },
  { id: 'good_for_pack', label: 'Good for a pack' }, { id: 'good_value', label: 'Worth the stop', legacy: true },
]);
/** v3.62 route filters of /places/suggest (reviewsV2): a place passes when one of its riders used a matching chip. */
const ROUTE_FILTERS = Object.freeze({
  bikeParking: Object.freeze(['bike_parking', 'covered_parking', 'safe_parking']),
  toilets: Object.freeze(['clean_toilets', 'toilets']),
  openLate: Object.freeze(['open_late']),
});
const REPORT_REASONS = Object.freeze(['fake', 'rude', 'contact', 'wrong_place', 'other']);
const STOP_KEEP_DAYS = 90;
const MAX_CLAIM_DISTANCE_M = 250;
const MIN_REVIEW_DWELL_MIN = 10;
// Profanity is refused at once by cleanText (public_ride.js). These words are allowed but can be unfair claims about a
// business (or a sign of danger an admin should see), so the text waits for an admin look before others read it.
const FLAG_WORDS = /\b(fraud|scam|cheat(ed|ing|er)?|thie(f|ves)|stole|robbed|drunk|drugs?|harass\w*|unsafe for women|fight|police case|food poisoning)\b/i;

// ------------------------------------------------------------------ pure rules

/** What a stop of [minutes] probably was: { guess: 'food'|'stay'|null, ask: true when the rider should be asked why }. */
function classifyDwell(minutes) {
  const m = Number(minutes);
  if (!Number.isFinite(m) || m < 15) return { guess: null, ask: false };
  if (m <= 60) return { guess: 'food', ask: false };
  if (m < 120) return { guess: null, ask: true };
  return { guess: 'stay', ask: false };
}

/** The ~80 m cell of a position: `cell:<i>:<j>` (east-west steps scaled by latitude, so cells stay roughly square). */
function cellOf(lat, lng) {
  const i = Math.round(lat / CELL_DEG);
  const band = Math.cos((Math.round(lat) * Math.PI) / 180) || 1;
  const j = Math.round(lng / (CELL_DEG / Math.max(0.2, band)));
  return `cell:${i}:${j}`;
}

/** Centre of a cell (rounded to 5 decimals). */
function cellCentre(cellId) {
  const m = /^cell:(-?\d+):(-?\d+)$/.exec(String(cellId || ''));
  if (!m) return null;
  const lat = Number(m[1]) * CELL_DEG;
  const band = Math.cos((Math.round(lat) * Math.PI) / 180) || 1;
  const lng = Number(m[2]) * (CELL_DEG / Math.max(0.2, band));
  return { lat: Math.round(lat * 1e5) / 1e5, lng: Math.round(lng * 1e5) / 1e5 };
}

const validPos = (lat, lng) => Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 85 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);

/** True when the text needs an admin look before others see it (stars still count). */
function needsModeration(text) { return FLAG_WORDS.test(String(text || '')); }

/** Points a review earns: [{ kind, points }]. */
function reviewPointsFor({ chips = [], text = '', suggested = false } = {}) {
  const out = [{ kind: 'REVIEW', points: POINT_RULES.REVIEW }];
  if (Array.isArray(chips) && chips.length) out.push({ kind: 'TAGS', points: POINT_RULES.TAGS });
  if (String(text || '').trim().length >= 20) out.push({ kind: 'TEXT', points: POINT_RULES.TEXT });
  if (suggested) out.push({ kind: 'SUGGESTED', points: POINT_RULES.SUGGESTED });
  return out;
}

/**
 * Checks a claimed stop against the ride track (when one exists): VERIFIED (points near the place for at least half of
 * the claimed time), NO_DATA (no track points in that window), or CONTRADICTED (the track shows the rider far away).
 */
function checkTrack(points, { lat, lng, from, to }) {
  const inWin = (points || []).filter((p) => p.ts >= from && p.ts <= to && validPos(p.lat, p.lng));
  if (inWin.length < 2) return 'NO_DATA';
  const near = inWin.filter((p) => haversine(p.lat, p.lng, lat, lng) <= MAX_CLAIM_DISTANCE_M);
  const far = inWin.filter((p) => haversine(p.lat, p.lng, lat, lng) > 1500);
  if (far.length > inWin.length / 2) return 'CONTRADICTED';
  if (near.length >= 2 && near[near.length - 1].ts - near[0].ts >= (to - from) / 2) return 'VERIFIED';
  return near.length ? 'VERIFIED' : 'CONTRADICTED';
}

/** Distance from p to a line (metres); a 1-point line is a point. */
function distToLine(p, line) {
  if (!line || !line.length) return Infinity;
  if (line.length === 1) return haversine(p.lat, p.lng, line[0].lat, line[0].lng);
  let best = Infinity;
  for (let i = 1; i < line.length; i++) best = Math.min(best, pointToSegment(p, line[i - 1], line[i]).dist);
  return best;
}

/** Which kinds to suggest at a local hour (0-23) when the rider asked for "auto". */
function kindsForHour(hour) {
  const h = Number.isInteger(hour) ? hour : 13;
  if (h >= 18 || h < 5) return ['stay', 'food'];
  return ['food'];
}

/**
 * Groups reviews into places by ~80 m cell (a named place and "a stop here" reviews of the same spot merge) and ranks
 * them. Pure: `reviews` are stored review docs, `line` the route (or one point), `now` the clock.
 *   score = 0.45 * stars (bayesian, prior 3.5 x 3) + 0.2 * riders (log) + 0.15 * recency + 0.15 * bike friendly
 *           - 0.15 * distance from the route (0 at the line, 1 at maxSideM) [+ 0.1 near the destination for stays]
 */
function rankPlaces(reviews, { line, kinds = ['food'], now = Date.now(), maxSideM = 2000, dest = null, limit = 8, filters = null } = {}) {
  const wanted = Object.entries(filters || {}).filter(([k, on]) => on && ROUTE_FILTERS[k]).map(([k]) => ROUTE_FILTERS[k]);
  // Greedy clustering within CLUSTER_M of a cluster's centre (a fixed grid would split a place on a cell edge).
  const clusters = [];
  const rows = (reviews || []).filter((r) => r && r.status === 'PUBLISHED' && kinds.includes(r.category) && validPos(r.lat, r.lng))
    .sort((a, b) => (String(a.placeId).startsWith('cell:') ? 1 : 0) - (String(b.placeId).startsWith('cell:') ? 1 : 0));
  for (const r of rows) {
    let best = null; let bestD = CLUSTER_M;
    for (const c of clusters) {
      const d = haversine(r.lat, r.lng, c.lat, c.lng);
      if (d <= bestD || (c.ids.has(r.placeId) && !String(r.placeId).startsWith('cell:'))) { best = c; bestD = Math.min(bestD, d); }
    }
    if (!best) { best = { lat: r.lat, lng: r.lng, list: [], ids: new Set() }; clusters.push(best); }
    best.list.push(r);
    best.ids.add(r.placeId);
    best.lat = best.list.reduce((a, x) => a + x.lat, 0) / best.list.length;
    best.lng = best.list.reduce((a, x) => a + x.lng, 0) / best.list.length;
  }
  const out = [];
  for (const c of clusters) {
    c.cell = cellOf(c.lat, c.lng);
    const latest = new Map(); // one rating per rider (the newest)
    for (const r of c.list) { const p = latest.get(r.userId); if (!p || r.createdAt > p.createdAt) latest.set(r.userId, r); }
    const list = [...latest.values()];
    if (wanted.length && !wanted.every((chips) => list.some((r) => (r.chips || []).some((ch) => chips.includes(ch))))) continue;
    const n = list.length;
    const sum = list.reduce((a, r) => a + (Number(r.rating) || 0), 0);
    const avg = Math.round((sum / n) * 10) / 10;
    if (n >= 3 && avg < 2.5) continue; // riders agree it is poor: never suggested
    const bayes = (3 * 3.5 + sum) / (3 + n);
    const newest = Math.max(...list.map((r) => Number(r.createdAt) || 0));
    const ageDays = Math.max(0, (now - newest) / DAY);
    const chipCount = new Map();
    for (const r of list) for (const ch of (Array.isArray(r.chips) ? r.chips : [])) chipCount.set(ch, (chipCount.get(ch) || 0) + 1);
    const bike = list.filter((r) => (r.chips || []).some((ch) => BIKE_CHIPS.includes(ch))).length / n;
    const names = new Map();
    for (const r of list) { const nm = String(r.placeName || '').trim(); if (nm && nm !== 'Place' && !/^a stop/i.test(nm)) names.set(nm, (names.get(nm) || 0) + 1); }
    const name = [...names.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] || null;
    const cats = new Map();
    for (const r of list) cats.set(r.category, (cats.get(r.category) || 0) + 1);
    const category = [...cats.entries()].sort((a, b) => b[1] - a[1])[0][0];
    const lat = Math.round((list.reduce((a, r) => a + r.lat, 0) / n) * 1e4) / 1e4;
    const lng = Math.round((list.reduce((a, r) => a + r.lng, 0) / n) * 1e4) / 1e4;
    const d = distToLine({ lat, lng }, line);
    if (d > maxSideM) continue;
    const placeIds = new Map();
    for (const r of list) placeIds.set(r.placeId, (placeIds.get(r.placeId) || 0) + 1);
    const placeId = [...placeIds.entries()].sort((a, b) => (b[1] - a[1]) || (String(a[0]).startsWith('cell:') ? 1 : -1))[0][0];
    let score = 0.45 * (bayes / 5) + 0.2 * (Math.log1p(n) / Math.log1p(20)) + 0.15 * Math.exp(-ageDays / 120) + 0.15 * bike - 0.15 * Math.min(1, d / maxSideM);
    if (dest && category === 'stay' && haversine(lat, lng, dest.lat, dest.lng) <= 10000) score += 0.1;
    const topChips = [...chipCount.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([id]) => id);
    const why = [`${avg.toFixed(1)}★ from ${n} rider${n === 1 ? '' : 's'}`];
    if (bike >= 0.5) why.push('Bike friendly');
    if (ageDays <= 30) why.push('Reviewed recently');
    out.push({
      cellId: c.cell, placeId, name: name || (category === 'stay' ? 'A stay riders used' : 'A food stop riders used'), category,
      lat, lng, rating: avg, count: n, riders: n, lastReviewDay: new Date(newest).toISOString().slice(0, 10),
      topChips, bikeFriendly: bike >= 0.5, distanceM: Math.round(d), score: Math.round(score * 1000) / 1000, why,
    });
  }
  return out.sort((a, b) => b.score - a.score).slice(0, limit);
}

/** Fuel / break / repair / sightseeing spots seen from 2+ different riders' stops (no single rider is identifiable). */
function stopSignals(stops, { line, maxSideM = 2000, now = Date.now(), limit = 10 } = {}) {
  const by = new Map();
  for (const s of stops || []) {
    if (!s || !['fuel', 'break', 'repair', 'sightseeing'].includes(s.reason)) continue;
    if (now - (Number(s.startedAt) || 0) > STOP_KEEP_DAYS * DAY) continue;
    const k = `${s.cellId}|${s.reason}`;
    const cur = by.get(k) || { cellId: s.cellId, kind: s.reason, users: new Set(), last: 0 };
    cur.users.add(s.userId);
    cur.last = Math.max(cur.last, Number(s.startedAt) || 0);
    by.set(k, cur);
  }
  const out = [];
  for (const v of by.values()) {
    if (v.users.size < 2) continue;
    const c = cellCentre(v.cellId);
    if (!c) continue;
    const d = distToLine(c, line);
    if (d > maxSideM) continue;
    out.push({ kind: v.kind, lat: Math.round(c.lat * 1e4) / 1e4, lng: Math.round(c.lng * 1e4) / 1e4, riders: v.users.size, distanceM: Math.round(d) });
  }
  return out.sort((a, b) => b.riders - a.riders || a.distanceM - b.distanceM).slice(0, limit);
}

// ------------------------------------------------------------------ store

class StopIntel {
  constructor({ repo, soda, tracks = null, clock = Date.now, logger = console }) {
    this.repo = repo;
    this.soda = soda || repo.soda;
    this.tracks = tracks;
    this.clock = clock;
    this.logger = logger;
    this.ready = Promise.all([
      this.soda.ensureCollection(STOPS), this.soda.ensureCollection(POINTS),
    ]).then(() => Promise.all([
      this.soda.ensureIndex?.(POINTS, { name: 'review_points_entry_uq', unique: true, fields: [{ path: 'entryId' }] }),
      this.soda.ensureIndex?.(STOPS, { name: 'rider_stops_id_uq', unique: true, fields: [{ path: 'stopId' }] }),
    ])).catch((e) => logger.warn?.(`[stop_intel] collections not ready: ${e.message}`));
  }

  /** One stop the phone noticed. Idempotent per stopId (a resend updates the end time). */
  async reportStop(userId, b) {
    await this.ready;
    const now = this.clock();
    const stopId = String(b.stopId || '');
    const lat = Number(b.lat), lng = Number(b.lng);
    const startedAt = Math.round(Number(b.startedAt)), endedAt = Math.round(Number(b.endedAt) || now);
    if (!STOP_ID.test(stopId)) throw httpError(400, 'Unknown stop.', 'BAD_STOP');
    if (!validPos(lat, lng)) throw httpError(400, 'The stop has no position.', 'BAD_STOP');
    if (!Number.isFinite(startedAt) || startedAt < now - 2 * DAY || startedAt > now + 60000 || endedAt < startedAt || endedAt > now + 60000) {
      throw httpError(400, 'The stop times do not add up.', 'BAD_STOP_TIME');
    }
    const minutes = Math.min(24 * 60, Math.floor((endedAt - startedAt) / 60000));
    const cellId = cellOf(lat, lng);
    const c = cellCentre(cellId);
    const prev = await this.soda.findOne(STOPS, { stopId });
    if (prev && prev.value.userId !== userId) throw httpError(409, 'Unknown stop.', 'BAD_STOP');
    const groupId = typeof b.groupId === 'string' && /^[\w-]{1,64}$/.test(b.groupId) ? b.groupId : (prev?.value.groupId || null);
    const cls = classifyDwell(minutes);
    const doc = {
      stopId, userId, cellId, lat: c.lat, lng: c.lng, startedAt, endedAt, minutes, groupId,
      guess: cls.guess, ask: cls.ask, reason: prev?.value.reason || null,
      track: prev?.value.track || null, createdAt: prev?.value.createdAt || now, updatedAt: now,
    };
    if (this.tracks && groupId) {
      try {
        const by = await this.tracks.load(groupId, { userId, from: startedAt, to: endedAt });
        doc.track = checkTrack(by.get(userId) || [], { lat, lng, from: startedAt, to: endedAt });
      } catch { /* the track is a bonus check, never in the way */ }
    }
    if (prev) await this.soda.replace(STOPS, prev.key, doc); else await this.soda.insert(STOPS, doc);
    return { stopId, minutes, guess: cls.guess, ask: cls.ask, cellId };
  }

  async setReason(userId, stopId, reason) {
    await this.ready;
    if (!STOP_ID.test(String(stopId))) throw httpError(400, 'Unknown stop.', 'BAD_STOP');
    if (!REASONS.includes(reason)) throw httpError(400, `Pick one of: ${REASONS.join(', ')}.`, 'BAD_REASON');
    const row = await this.soda.findOne(STOPS, { stopId: String(stopId), userId });
    if (!row) throw httpError(404, 'Unknown stop.', 'NOT_FOUND');
    await this.soda.replace(STOPS, row.key, { ...row.value, reason, updatedAt: this.clock() });
    const awarded = row.value.reason ? [] : await this._award(userId, [{ kind: 'STOP_REASON', points: POINT_RULES.STOP_REASON }], { ref: stopId, stopKey: `stop|${stopId}`, placeId: row.value.cellId, label: reasonLabel(reason) });
    return { ok: true, reason, review: reason === 'food' || reason === 'stay', awarded };
  }

  /**
   * Points for a saved review. Returns { awarded: [...], points, reason } (reason says why nothing was given).
   * `review` is the stored doc; `claim` = { stopId, suggested } from the phone.
   */
  async awardReview(userId, review, claim = {}) {
    await this.ready;
    const now = this.clock();
    const stopId = String(claim.stopId || '');
    if (!STOP_ID.test(stopId)) return { awarded: [], points: 0, reason: 'NO_STOP' };
    const stop = await this.soda.findOne(STOPS, { stopId, userId });
    if (!stop) return { awarded: [], points: 0, reason: 'NO_STOP' };
    const s = stop.value;
    if (now - s.startedAt > 2 * DAY) return { awarded: [], points: 0, reason: 'STOP_TOO_OLD' };
    if (s.minutes < MIN_REVIEW_DWELL_MIN) return { awarded: [], points: 0, reason: 'STOP_TOO_SHORT' };
    if (haversine(s.lat, s.lng, review.lat, review.lng) > MAX_CLAIM_DISTANCE_M) return { awarded: [], points: 0, reason: 'NOT_THERE' };
    if (s.track === 'CONTRADICTED') return { awarded: [], points: 0, reason: 'NOT_THERE' };
    // once per place per 24 h (a phone with many stop ids at one place earns once)
    const recent = await this.soda.query(POINTS, { userId, placeId: review.placeId, kind: 'REVIEW', at: { $gt: now - DAY } }, { limit: 1 });
    if (recent.length) return { awarded: [], points: 0, reason: 'ALREADY_TODAY' };
    const parts = reviewPointsFor({ chips: review.chips, text: review.text, suggested: claim.suggested === true });
    const awarded = await this._award(userId, parts, { ref: review.reviewId, stopKey: `stop|${stopId}`, placeId: review.placeId, label: review.placeName });
    return { awarded, points: awarded.reduce((a, x) => a + x.points, 0), reason: awarded.length ? null : 'ALREADY_COUNTED' };
  }

  /** An admin hid a review: its points go (one REVERSAL per review). */
  async reverseFor(reviewId) {
    await this.ready;
    const rows = await this.soda.query(POINTS, { ref: String(reviewId) }, { limit: 50 });
    const given = rows.map((r) => r.value).filter((v) => v.points > 0);
    if (!given.length) return 0;
    const total = given.reduce((a, v) => a + v.points, 0);
    const v = given[0];
    try {
      await this.soda.insert(POINTS, { entryId: `${v.userId}|REVERSAL|${reviewId}`, userId: v.userId, kind: 'REVERSAL', points: -total, ref: String(reviewId), placeId: v.placeId, label: v.label, at: this.clock() });
    } catch (e) { if (!isDuplicate(e)) throw e; return 0; }
    return total;
  }

  /** A review shown again by an admin: the reversal goes (points back). */
  async restoreFor(reviewId) {
    await this.ready;
    return this.soda.removeWhere(POINTS, { ref: String(reviewId), kind: 'REVERSAL' });
  }

  async _award(userId, parts, { ref, stopKey, placeId, label }) {
    const now = this.clock();
    const dayStart = Math.floor(now / DAY) * DAY;
    const today = await this.soda.query(POINTS, { userId, at: { $gte: dayStart } }, { limit: 500 });
    let left = POINTS_DAY_CAP - today.reduce((a, r) => a + Math.max(0, Number(r.value.points) || 0), 0);
    const out = [];
    for (const p of parts) {
      if (left <= 0) break;
      const pts = Math.min(p.points, left);
      const doc = { entryId: `${userId}|${p.kind}|${stopKey}`, userId, kind: p.kind, points: pts, ref: String(ref), placeId: placeId || null, label: String(label || '').slice(0, 80), at: now };
      try { await this.soda.insert(POINTS, doc); } catch (e) { if (isDuplicate(e)) continue; throw e; }
      left -= pts;
      out.push({ kind: p.kind, points: pts });
    }
    return out;
  }

  async pointsOf(userId) {
    await this.ready;
    const rows = await this.soda.query(POINTS, { userId }, { orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }], limit: 5000 });
    const list = rows.map((r) => r.value);
    const total = Math.max(0, list.reduce((a, v) => a + (Number(v.points) || 0), 0));
    const dayStart = Math.floor(this.clock() / DAY) * DAY;
    const today = list.filter((v) => v.at >= dayStart && v.points > 0).reduce((a, v) => a + v.points, 0);
    const reviews = new Set(list.filter((v) => v.kind === 'REVIEW').map((v) => v.ref)).size;
    return {
      total, today, dayCap: POINTS_DAY_CAP, reviews, rules: POINT_RULES,
      entries: list.slice(0, 20).map((v) => ({ kind: v.kind, points: v.points, at: v.at, place: v.label || null })),
    };
  }

  async leaderboard(limit = 50) {
    await this.ready;
    const by = new Map();
    for await (const page of this.soda.scan ? this.soda.scan(POINTS) : [[]]) {
      for (const r of page) by.set(r.value.userId, (by.get(r.value.userId) || 0) + (Number(r.value.points) || 0));
    }
    return [...by.entries()].map(([userId, total]) => ({ userId, total })).sort((a, b) => b.total - a.total).slice(0, limit);
  }

  async stopsNear(box) {
    await this.ready;
    const rows = await this.soda.query(STOPS, { lat: { $gte: box.s, $lte: box.n }, reason: { $exists: true } }, { limit: 3000 });
    return rows.map((r) => r.value).filter((v) => v.lng >= box.w && v.lng <= box.e && v.reason);
  }

  async purgeOld() {
    await this.ready;
    return this.soda.removeWhere(STOPS, { startedAt: { $lt: this.clock() - STOP_KEEP_DAYS * DAY } });
  }

  async eraseUser(userId) {
    await this.ready;
    await this.soda.removeWhere(STOPS, { userId: String(userId) }).catch(() => 0);
    await this.soda.removeWhere(POINTS, { userId: String(userId) }).catch(() => 0);
  }
}

function reasonLabel(r) {
  return { food: 'Food stop', stay: 'Stay', fuel: 'Fuel stop', break: 'Break', repair: 'Repair stop', sightseeing: 'Sightseeing', other: 'Stop' }[r] || 'Stop';
}

const isDuplicate = (e) => e && (e.status === 409 || /unique|ORA-00001/i.test(`${e.message} ${JSON.stringify(e.body || '')}`));

function httpError(status, message, code) { return Object.assign(new Error(message), { status, code, expose: true }); }

function boxOf(line, padM) {
  let s = 90, n = -90, w = 180, e = -180;
  for (const p of line) { s = Math.min(s, p.lat); n = Math.max(n, p.lat); w = Math.min(w, p.lng); e = Math.max(e, p.lng); }
  const dLat = padM / 111320;
  const dLng = padM / (111320 * Math.max(0.2, Math.cos(((s + n) / 2) * Math.PI / 180)));
  return { s: s - dLat, n: n + dLat, w: w - dLng, e: e + dLng };
}

/** Thins a long route to at most ~400 points (enough for a 2 km corridor). */
function thin(line, max = 400) {
  if (line.length <= max) return line;
  const step = Math.ceil(line.length / max);
  const out = line.filter((_, i) => i % step === 0);
  if (out[out.length - 1] !== line[line.length - 1]) out.push(line[line.length - 1]);
  return out;
}

// ------------------------------------------------------------------ routes

/** Mounted from road_and_places.js (inside the /places feature switch). */
function registerStopIntelRoutes({ r, repo, wrap, requireAdmin, intel, reporterKeyOf, intelEngine = null, flagsOf = () => null }) {
  const v2On = () => { const fl = flagsOf(); return !!fl && fl.isOn('reviewsV2'); };
  const limit = (windowMs, n) => rateLimit({ windowMs, limit: n, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: (req) => req.user?.userId || req.ip, validate: false, message: { error: 'Too many requests. Try again later.', code: 'RATE_LIMITED' } });
  const stopLimiter = limit(60 * 60 * 1000, 40);
  const suggestLimiter = limit(60 * 1000, 30);
  const reportLimiter = limit(24 * 60 * 60 * 1000, 20);
  const send = (res, e) => res.status(e.status || 500).json({ error: e.expose ? e.message : 'Something went wrong.', code: e.code || 'ERROR' });

  r.post('/places/stops', stopLimiter, wrap(async (req, res) => {
    try { res.status(201).json({ ok: true, ...(await intel.reportStop(req.user.userId, req.body || {})) }); } catch (e) { if (!e.expose) throw e; send(res, e); }
  }));

  r.post('/places/stops/:stopId/reason', stopLimiter, wrap(async (req, res) => {
    try { res.json(await intel.setReason(req.user.userId, req.params.stopId, String(req.body?.reason || '').toLowerCase())); } catch (e) { if (!e.expose) throw e; send(res, e); }
  }));

  r.get('/places/suggest', suggestLimiter, wrap(async (req, res) => {
    const q = req.query || {};
    const lat = Number(q.lat), lng = Number(q.lng);
    let line = null; let dest = null;
    const gid = String(q.groupId || '').slice(0, 64);
    if (gid) {
      const meta = await repo.getConvoyMeta(gid).catch(() => null);
      if (!meta) return res.status(404).json({ error: 'Ride not found.', code: 'NOT_FOUND' });
      if (!(meta.members && meta.members[req.user.userId]) && (meta.tripOwnerUserId || meta.createdByUserId) !== req.user.userId) return res.status(403).json({ error: 'Not a member of this ride.', code: 'NOT_MEMBER' });
      const poly = meta.route && meta.route.polyline;
      const decoded = typeof poly === 'string' && poly ? decodePolyline(poly, 20000) : null;
      if (decoded && decoded.length >= 2) line = thin(decoded);
      if (validPos(Number(meta.destinationLat), Number(meta.destinationLng))) dest = { lat: Number(meta.destinationLat), lng: Number(meta.destinationLng) };
      if (!line && dest && validPos(lat, lng)) line = [{ lat, lng }, dest];
    }
    if (!line) {
      if (!validPos(lat, lng)) return res.status(400).json({ error: 'Send lat and lng (and toLat / toLng), or groupId.', code: 'BAD_REQUEST' });
      const tl = Number(q.toLat), tg = Number(q.toLng);
      if (validPos(tl, tg)) { dest = { lat: tl, lng: tg }; line = [{ lat, lng }, dest]; } else line = [{ lat, lng }];
    }
    const box = boxOf(line, 2500);
    if (box.n - box.s > 6 || box.e - box.w > 6) return res.status(400).json({ error: 'That route is too long to search at once.', code: 'TOO_LONG' });
    const kindQ = String(q.kind || 'auto');
    const hour = Number.parseInt(q.hour, 10);
    const kinds = kindQ === 'food' || kindQ === 'stay' ? [kindQ] : kindQ === 'both' ? ['food', 'stay'] : kindsForHour(hour);
    // v3.62 route filters (reviewsV2): bikeParking / toilets / openLate need a matching rider chip; stays adds stays.
    const on1 = (k) => String(q[k] || '') === '1';
    const filters = v2On() ? { bikeParking: on1('bikeParking'), toilets: on1('toilets'), openLate: on1('openLate') } : null;
    if (v2On() && on1('stays') && !kinds.includes('stay')) kinds.push('stay');
    if (filters && filters.toilets) for (const k of ['fuel', 'toilet']) if (!kinds.includes(k)) kinds.push(k);
    const maxSideM = line.length === 1 ? 15000 : 2000;
    const big = line.length === 1 ? boxOf(line, maxSideM) : box;
    const [reviews, stops] = await Promise.all([repo.placeReviewsIn(big, { limit: 3000 }), intel.stopsNear(big).catch(() => [])]);
    const places = rankPlaces(reviews, { line, kinds, now: Date.now(), maxSideM, dest, filters });
    const signals = stopSignals(stops, { line, maxSideM });
    // Road intelligence (src/intel/engine.js): stops many riders make (k-anonymous cells), e.g. a popular tea break.
    if (intelEngine && typeof intelEngine.stops === 'function') {
      try {
        const popular = await intelEngine.stops({ bbox: big });
        for (const p of popular.slice(0, 300)) {
          const d = distToLine(p, line);
          if (d > maxSideM) continue;
          signals.push({ kind: p.fuel ? 'fuel' : 'popular_stop', lat: Math.round(p.lat * 1e4) / 1e4, lng: Math.round(p.lng * 1e4) / 1e4, typicalMin: p.typicalMin || null, popularity: p.popularity || 0, name: p.place?.name || null, distanceM: Math.round(d) });
        }
        signals.sort((a, b) => (b.riders || b.popularity / 10 || 0) - (a.riders || a.popularity / 10 || 0));
        signals.splice(12);
      } catch { /* intelligence is a bonus */ }
    }
    res.set('Cache-Control', 'private, max-age=120').json({ ok: true, kinds, places, signals, askReview: places.length > 0, ...(filters ? { filters } : {}) });
  }));

  r.post('/places/reviews/:reviewId/report', reportLimiter, wrap(async (req, res) => {
    const id = String(req.params.reviewId || '');
    const rev = /^pr_[a-f0-9]{24}$/.test(id) ? await repo.findPlaceReview(id) : null;
    if (!rev || rev.status !== 'PUBLISHED') return res.status(404).json({ error: 'Review not found.', code: 'NOT_FOUND' });
    if (rev.userId === req.user.userId) return res.status(400).json({ error: 'This is your own review.', code: 'OWN_REVIEW' });
    // v3.62 (reviewsV2): an optional reason. Unknown reasons are refused while the switch is on, ignored while off.
    const reason = req.body && req.body.reason !== undefined ? String(req.body.reason) : null;
    if (v2On() && reason !== null && !REPORT_REASONS.includes(reason)) return res.status(400).json({ error: 'Pick fake, rude, contact, wrong_place or other.', code: 'BAD_REASON' });
    const k = reporterKeyOf(req.user.userId);
    const keys = Array.isArray(rev.reportKeys) ? rev.reportKeys : [];
    if (keys.includes(k)) return res.json({ ok: true, already: true });
    const { key, ...clean } = rev;
    void key;
    const reportKeys = [...keys, k].slice(-50);
    const next = { ...clean, reportKeys, reports: reportKeys.length, flagged: true, updatedAt: Date.now() };
    if (v2On() && reason) next.reportReasons = { ...(clean.reportReasons || {}), [reason]: ((clean.reportReasons || {})[reason] || 0) + 1 };
    if (reportKeys.length >= 3) { next.status = 'HIDDEN'; next.hiddenBy = 'REPORTS'; }
    await repo.savePlaceReview(next);
    res.json({ ok: true, hidden: next.status === 'HIDDEN' });
  }));

  r.get('/me/review-points', wrap(async (req, res) => {
    res.set('Cache-Control', 'no-store').json({ ok: true, ...(await intel.pointsOf(req.user.userId)) });
  }));

  r.get('/admin/review-points', requireAdmin, wrap(async (req, res) => {
    res.set('Cache-Control', 'no-store').json({ ok: true, rules: POINT_RULES, dayCap: POINTS_DAY_CAP, top: await intel.leaderboard(100) });
  }));
}

/** Account erase also removes stops and points (wraps repo.deleteUserCascade once). */
function attachErase(repo, intel) {
  if (typeof repo.deleteUserCascade !== 'function' || repo.__stopIntelErase) return;
  const cascade = repo.deleteUserCascade.bind(repo);
  repo.deleteUserCascade = async (user, opts) => {
    const out = await cascade(user, opts);
    if (user && user.userId) await intel.eraseUser(user.userId).catch(() => {});
    return out;
  };
  repo.__stopIntelErase = true;
}

module.exports = {
  StopIntel, registerStopIntelRoutes, attachErase, classifyDwell, cellOf, cellCentre, rankPlaces, stopSignals, checkTrack,
  reviewPointsFor, needsModeration, kindsForHour, POINT_RULES, POINTS_DAY_CAP, REASONS, STOPS, POINTS, STOP_ID,
  BIKE_CHIPS, REVIEW_CHIPS_V2, ROUTE_FILTERS, REPORT_REASONS,
};
