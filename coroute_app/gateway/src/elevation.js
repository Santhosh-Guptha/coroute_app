'use strict';
/**
 * v3.62 climb on share cards: total climb and descent of a recorded track from the GPS height each point carries
 * (`alt` metres, `altAcc` vertical accuracy metres; uploaded by v3.62+ apps in the TRACK chunk, see tracks.js).
 *
 * A port of the app's lib/domain/ride/elevation_gain.dart: same numbers, same steps, same results for the same track
 * (gateway/test/elevation_362.test.js and test/domain/ride/elevation_gain_test.dart pin the same expected values).
 * Keep the two in step.
 *
 *   1. Only moving points (v >= 3 km/h) with a height and a vertical accuracy of at most 20 m. A point without a
 *      vertical accuracy is not used (older phones, emulators): then the climb is unknown (null), never 0.
 *   2. Spikes out: a height further than 25 m + 4 m/s x seconds from the last kept one; 3 rejected in a row that agree
 *      re-anchor (the kept height was the wrong one).
 *   3. Cut at gaps of more than 2 minutes (tunnels, dead zones); stretches of fewer than 3 points are dropped.
 *   4. Each stretch: median (±10 s, at least 2 points a side), then moving average (±15 s, at least 2 points a side).
 *   5. Hysteresis of 5 m over the whole ride; across a gap the height change counts (the rider did ride it).
 *
 * Source of truth (decided v3.62): the server computes the climb from the uploaded track when its points carry
 * heights (like distance, it is then the exact number for every device of the rider and for rides synced later);
 * without a usable track it uses the climb the phone computed from its own track (`clientStats.climbM`), the same way
 * as the other trip numbers (report.js deviceStats). Unknown stays unknown: a record never gets climbM 0 for "unknown".
 */

const RULES = Object.freeze({
  maxVerticalAccuracyM: 20,
  minMovingKmh: 3,
  minAltM: -500,
  maxAltM: 9000,
  spikeM: 25,
  maxClimbMps: 4,
  reanchorAfter: 3,
  gapMs: 2 * 60 * 1000,
  medianHalfMs: 10 * 1000,
  medianMinSide: 2,
  averageHalfMs: 15 * 1000,
  averageMinSide: 2,
  hysteresisM: 5,
  minFixes: 10,
  minSegmentFixes: 3,
});

function usable(p) {
  if (!p || !Number.isFinite(p.ts)) return false;
  if (!(Number(p.v) >= RULES.minMovingKmh)) return false;
  const alt = p.alt, acc = p.altAcc;
  if (typeof alt !== 'number' || !Number.isFinite(alt) || alt < RULES.minAltM || alt > RULES.maxAltM) return false;
  return typeof acc === 'number' && Number.isFinite(acc) && acc > 0 && acc <= RULES.maxVerticalAccuracyM;
}

/** Median then moving average of one stretch ([{ ts, alt }], time-sorted). */
function smooth(seg) {
  const n = seg.length;
  const window = (i, halfMs, minSide) => {
    let a = i, b = i;
    while (a > 0 && (seg[i].ts - seg[a - 1].ts <= halfMs || i - a < minSide)) a--;
    while (b < n - 1 && (seg[b + 1].ts - seg[i].ts <= halfMs || b - i < minSide)) b++;
    return [a, b];
  };
  const med = new Array(n);
  for (let i = 0; i < n; i++) {
    const [a, b] = window(i, RULES.medianHalfMs, RULES.medianMinSide);
    const w = [];
    for (let k = a; k <= b; k++) w.push(seg[k].alt);
    w.sort((x, y) => x - y);
    const m = w.length >> 1;
    med[i] = w.length % 2 ? w[m] : (w[m - 1] + w[m]) / 2;
  }
  const out = new Array(n);
  for (let i = 0; i < n; i++) {
    const [a, b] = window(i, RULES.averageHalfMs, RULES.averageMinSide);
    let sum = 0;
    for (let k = a; k <= b; k++) sum += med[k];
    out[i] = sum / (b - a + 1);
  }
  return out;
}

/**
 * The climb of `points` ([{ ts, v, alt, altAcc }], any order; best the cleaned track, never a simplified trail).
 * Returns { climbM, descentM, maxAltM, minAltM, fixes } or null when too few points have a usable height.
 * maxAltM / minAltM are GPS (ellipsoid) heights: for checks only, never shown as "altitude".
 */
function elevationGain(points) {
  const fixes = [];
  for (const p of points || []) if (usable(p)) fixes.push({ ts: p.ts, alt: p.alt });
  fixes.sort((a, b) => a.ts - b.ts);
  if (fixes.length < RULES.minFixes) return null;

  const far = (a, b) => Math.abs(b.alt - a.alt) > RULES.spikeM + RULES.maxClimbMps * (Math.abs(b.ts - a.ts) / 1000);
  const kept = [];
  let rejected = [];
  for (const f of fixes) {
    if (kept.length && f.ts === kept[kept.length - 1].ts) continue;
    if (!kept.length || !far(kept[kept.length - 1], f)) { kept.push(f); rejected = []; continue; }
    if (rejected.length && far(rejected[rejected.length - 1], f)) rejected = [];
    rejected.push(f);
    if (rejected.length >= RULES.reanchorAfter) { kept.push(...rejected); rejected = []; }
  }

  const segs = [];
  let cur = [];
  for (const f of kept) {
    if (cur.length && f.ts - cur[cur.length - 1].ts > RULES.gapMs) { segs.push(cur); cur = []; }
    cur.push(f);
  }
  if (cur.length) segs.push(cur);

  const series = [];
  let used = 0;
  for (const seg of segs) {
    if (seg.length < RULES.minSegmentFixes) continue;
    used += seg.length;
    for (const v of smooth(seg)) series.push(v);
  }
  if (used < RULES.minFixes || !series.length) return null;

  let climb = 0, descent = 0;
  let ref = series[0], hi = series[0], lo = series[0];
  for (const v of series) {
    if (v > hi) hi = v;
    if (v < lo) lo = v;
    if (v - ref >= RULES.hysteresisM) { climb += v - ref; ref = v; }
    else if (ref - v >= RULES.hysteresisM) { descent += ref - v; ref = v; }
  }
  return { climbM: climb, descentM: descent, maxAltM: hi, minAltM: lo, fixes: used };
}

module.exports = { elevationGain, ELEVATION_RULES: RULES };
