'use strict';
/**
 * CoRoute daily issue report (read-only). docs/DAILY_ISSUE_COLLECTION.md
 *
 *   node tool/support/daily_report.js --date 2026-11-21 [--tz Asia/Kolkata] [--out support/out/daily/2026-11-21]
 *
 * Collects, for one local day: the rides (convoys + planned trips active that day), per ride the riders as
 * pseudonyms R1..Rn (first name only + a stable userKey), the group timeline (trip_events) and alerts, group-stop
 * and resume analysis, per-rider track quality (track_chunks), push log stats (push_log), ride/safety diagnostic
 * logs (diag_logs, incl. RIDE_SUMMARY lines), device profiles (brand counts), session revocations and safety audit
 * codes. Writes report.json + REPORT.md with "Issue detectors" mapped to the owner's field issue list.
 *
 * Invariants (same as tool/support/user_dossier.js): READ-ONLY (write methods throw), credentials only from the
 * environment, NO e-mail / phone / medical / tokens / full names / raw user ids in the output, coordinates rounded
 * to 2 decimals (~1 km). Output goes to support/out/ (gitignored).
 */
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const { createReadOnlySoda, roundCoords } = require('./user_dossier');
const { userKeyOf } = require('../../src/push_log');

const MIN = 60000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const STOP_TYPES = new Set(['STOPPED', 'SEPARATED', 'OFFLINE']);
const GROUP_RADIUS_M = 300;
const GROUP_SHARE = 0.8;

// ------------------------------------------------------------------ helpers
function haversine(aLat, aLng, bLat, bLng) {
  const R = 6371000; const r = Math.PI / 180;
  const dLat = (bLat - aLat) * r; const dLng = (bLng - aLng) * r;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos(aLat * r) * Math.cos(bLat * r) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(s));
}
function pct(arr, p) {
  if (!arr.length) return null;
  const a = [...arr].sort((x, y) => x - y);
  return a[Math.min(a.length - 1, Math.floor((p / 100) * a.length))];
}
function firstName(n) { return String(n || '').trim().split(/\s+/)[0].replace(/[^\p{L}\p{N}'-]/gu, '').slice(0, 20) || 'Rider'; }
const scrub = (s) => String(s == null ? '' : s)
  .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '<email>')
  .replace(/\+?\d[\d\s-]{8,}\d/g, '<num>').slice(0, 200);

/** Start/end (ms) of a local calendar day in an IANA time zone. */
function dayBounds(dateStr, tz = 'Asia/Kolkata') {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) throw new Error('--date must be YYYY-MM-DD');
  const [y, m, d] = dateStr.split('-').map(Number);
  const guess = Date.UTC(y, m - 1, d, 12);
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' })
    .formatToParts(new Date(guess)).reduce((o, p) => { o[p.type] = p.value; return o; }, {});
  const asLocal = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour, +parts.minute);
  const offset = asLocal - guess; // local - UTC
  const start = Date.UTC(y, m - 1, d) - offset;
  return { start, end: start + DAY, offsetMin: Math.round(offset / MIN) };
}
const fmt = (ms, offMin) => (ms ? new Date(ms + offMin * MIN).toISOString().slice(11, 16) : '-');

// ------------------------------------------------------------------ pure analysis (exported for tests)
const { decodePolyline } = require('../../src/geo_math');
/** track_chunks docs -> sorted points {ts, lat, lng, v, acc}. */
function chunkPoints(chunks) {
  const list = [];
  for (const c of chunks) {
    const pts = Array.isArray(c.points) ? c.points : decodePolyline(c.enc || '');
    for (let i = 0; i < pts.length; i++) {
      const p = pts[i];
      list.push({ ts: Number.isFinite(p.ts) ? p.ts : (c.startTs || 0) + (c.t ? c.t[i] || 0 : 0), lat: p.lat, lng: p.lng,
        v: p.v !== undefined ? p.v : (c.v ? c.v[i] : null), acc: p.acc !== undefined ? p.acc : (c.acc ? c.acc[i] : null) });
    }
  }
  list.sort((a, b) => a.ts - b.ts);
  const out = [];
  for (const p of list) if (!out.length || out[out.length - 1].ts !== p.ts) out.push(p);
  return out;
}
/** Per-rider track quality during [from, to]. */
function trackQuality(points, from, to) {
  const pts = points.filter((p) => p.ts >= from && p.ts <= to);
  const q = { fixes: pts.length, gapsOver60s: 0, gapsOver5min: 0, longestGapMin: 0, speedNullPct: null, speedJumps: 0, accP50: null, accP95: null, firstFix: pts[0] ? pts[0].ts : 0, lastFix: pts.length ? pts[pts.length - 1].ts : 0 };
  if (!pts.length) return q;
  let nulls = 0; const acc = [];
  for (let i = 0; i < pts.length; i++) {
    const p = pts[i];
    if (p.v == null || !Number.isFinite(p.v) || p.v < 0) nulls++;
    if (Number.isFinite(p.acc) && p.acc > 0) acc.push(p.acc);
    if (i) {
      const gap = p.ts - pts[i - 1].ts;
      if (gap > MIN) q.gapsOver60s++;
      if (gap > 5 * MIN) q.gapsOver5min++;
      q.longestGapMin = Math.max(q.longestGapMin, Math.round(gap / MIN));
      const a = pts[i - 1];
      if (Number.isFinite(a.v) && Number.isFinite(p.v) && gap <= 10000 && Math.abs(p.v - a.v) > 40) q.speedJumps++;
    }
  }
  q.speedNullPct = Math.round((nulls / pts.length) * 100);
  q.accP50 = pct(acc, 50); q.accP95 = pct(acc, 95);
  return q;
}
/** The fix of a rider nearest to `ts` within ±maxMs, or null. */
function fixAt(points, ts, maxMs = 90000) {
  let best = null;
  for (const p of points) { const d = Math.abs(p.ts - ts); if (d <= maxMs && (!best || d < Math.abs(best.ts - ts))) best = p; }
  return best;
}
/**
 * Group-stop analysis: for each STOPPED / SEPARATED / OFFLINE event, were most riders together (≥80 % within
 * 300 m of each other's centre) and slow? -> "alert while group stopped together". Also alerts raised while the
 * ride was paused, and alerts still open > 3 min after a resume while the rider moved again.
 */
function groupStopAnalysis(events, pointsByUser, riderIds) {
  const out = { stopAlerts: 0, whileGroupTogether: [], whilePaused: [], afterResume: [] };
  const status = events.filter((e) => e.type === 'TRIP_PAUSED' || e.type === 'TRIP_RESUMED').sort((a, b) => a.startedAt - b.startedAt);
  const pausedAt = (t) => { let p = false; for (const s of status) { if (s.startedAt > t) break; p = s.type === 'TRIP_PAUSED'; } return p; };
  for (const e of events) {
    if (!STOP_TYPES.has(e.type)) continue;
    out.stopAlerts++;
    const fixes = riderIds.map((u) => fixAt(pointsByUser.get(u) || [], e.startedAt)).filter(Boolean);
    if (fixes.length >= 2) {
      const c = { lat: fixes.reduce((s, f) => s + f.lat, 0) / fixes.length, lng: fixes.reduce((s, f) => s + f.lng, 0) / fixes.length };
      const near = fixes.filter((f) => haversine(c.lat, c.lng, f.lat, f.lng) <= GROUP_RADIUS_M && (!Number.isFinite(f.v) || f.v < 8));
      if (near.length / riderIds.length >= GROUP_SHARE) out.whileGroupTogether.push({ eventId: e.eventId, type: e.type, at: e.startedAt, together: near.length, riders: riderIds.length });
    }
    if (pausedAt(e.startedAt)) out.whilePaused.push({ eventId: e.eventId, type: e.type, at: e.startedAt });
    for (const r of status.filter((s) => s.type === 'TRIP_RESUMED' && s.startedAt > e.startedAt)) {
      const end = e.endedAt || Infinity;
      if (end - r.startedAt > 3 * MIN) {
        const moved = (pointsByUser.get(e.userId) || []).some((p) => p.ts > r.startedAt && p.ts < r.startedAt + 3 * MIN && Number.isFinite(p.v) && p.v >= 10);
        if (moved) out.afterResume.push({ eventId: e.eventId, type: e.type, at: e.startedAt, resumedAt: r.startedAt });
      }
      break;
    }
  }
  return out;
}
/** Push log stats for a set of rows. sessionsByKey: userKey -> true when a live session exists now. */
function pushStats(rows, { rideEnds = new Map() } = {}) {
  const byType = {}; const byResult = {}; const dupKey = new Map();
  let afterRideEnd = 0; let noSession = 0;
  for (const r of rows) {
    byType[r.type || '(token)'] = (byType[r.type || '(token)'] || 0) + 1;
    byResult[r.result] = (byResult[r.result] || 0) + 1;
    if (r.result === 'sent' || r.result === 'quiet_silent') {
      if (r.eventId) { const k = `${r.userKey}|${r.eventId}`; dupKey.set(k, (dupKey.get(k) || 0) + 1); }
      const end = r.groupId && rideEnds.get(r.groupId);
      if (end && r.at > end + 2 * MIN && /^(RIDE|SOS|REGROUP|GROUP|CRASH|RIDER|ALERT|TRIP_STARTED|STOP|LIVE)/.test(r.type)) afterRideEnd++;
      if (r.sessionActive === false) noSession++;
    }
  }
  const duplicates = [...dupKey.values()].filter((n) => n > 1).length;
  // Same type to the same user within 2 minutes without an eventId (repeat without de-dup).
  const sameTypeBursts = [];
  const sorted = rows.filter((r) => r.result === 'sent' && r.type).sort((a, b) => a.at - b.at);
  const last = new Map();
  for (const r of sorted) { const k = `${r.userKey}|${r.type}`; const p = last.get(k); if (p && r.at - p < 2 * MIN) sameTypeBursts.push({ type: r.type, at: r.at }); last.set(k, r.at); }
  return { total: rows.length, byType, byResult, duplicateEventDeliveries: duplicates, sameTypeWithin2Min: sameTypeBursts.length, afterRideEnd, toUsersWithoutLiveSession: noSession };
}
/** Diagnostic log lines (JSONL entries {t,l,c,e,f}) -> counts + RIDE_SUMMARY fields. */
function diagDigest(lines) {
  const byCat = {}; const events = {}; let summary = null; let errors = 0;
  for (const ln of lines) {
    let o; try { o = typeof ln === 'string' ? JSON.parse(ln) : ln; } catch { continue; }
    if (!o || typeof o.e !== 'string') continue;
    byCat[o.c || 'other'] = (byCat[o.c || 'other'] || 0) + 1;
    const key = `${o.c || 'other'}.${o.e}`;
    events[key] = (events[key] || 0) + 1;
    if (o.l === 'E') errors++;
    if (o.e === 'ride_summary' && o.f && typeof o.f === 'object') summary = { ...o.f };
  }
  const top = Object.entries(events).sort((a, b) => b[1] - a[1]).slice(0, 25);
  const pick = (re) => Object.entries(events).filter(([k]) => re.test(k)).reduce((s, [, n]) => s + n, 0);
  return { byCat, errors, top, rideSummary: summary,
    crashTriggers: pick(/^crash\./), sos: pick(/^sos\./), reconnects: pick(/^realtime\..*(reconnect|closed|dead)/), intercomIssues: pick(/^intercom\..*(drop|fail|error|lost|underrun|stall)/), killGaps: pick(/kill|closed_during|ride_gap/) };
}

// ------------------------------------------------------------------ collection
async function q(soda, coll, filter, limit = 5000) {
  try { return (await soda.query(coll, filter, { limit })).map((r) => r.value); } catch (e) {
    if (/404|not found|unknown collection/i.test(String(e && e.message))) return [];
    throw e;
  }
}

async function readDiagLines(soda, id, maxBytes = 3 * 1024 * 1024) {
  try {
    const rows = await soda.query('diag_log_chunks', { id }, { limit: 1000 });
    if (!rows.length) return null;
    rows.sort((a, b) => a.value.i - b.value.i);
    const gz = Buffer.concat(rows.map((r) => Buffer.from(r.value.data, 'base64')));
    if (gz.length > maxBytes) return null;
    return zlib.gunzipSync(gz, { maxOutputLength: 64 * 1024 * 1024 }).toString('utf8').split('\n').filter(Boolean);
  } catch { return null; }
}

async function buildReport(rawSoda, { date, tz = 'Asia/Kolkata', env = process.env, now = Date.now() } = {}) {
  const soda = createReadOnlySoda(rawSoda);
  const { start, end, offsetMin } = dayBounds(date, tz);
  const key = (uid) => userKeyOf(uid, env);
  const report = { date, tz, generatedAt: new Date(now).toISOString(), window: { start, end }, rides: [], push: null, diag: [], devices: { byBrand: {}, riders: [] }, sessions: {}, safetyAudit: {}, detectors: [], notes: [] };

  // Rides overlapping the day.
  const convoys = (await q(soda, 'convoys', { createdAtEpochMs: { $gte: start - 3 * DAY, $lte: end } }, 3000))
    .filter((c) => (c.endedAtEpochMs || now) >= start);
  const plans = (await q(soda, 'trip_plans', { updatedAt: { $gte: start - 3 * DAY } }, 3000))
    .filter((p) => (p.startedAt && p.startedAt < end && (p.endedAt || now) >= start) || (p.scheduledAt >= start && p.scheduledAt < end));
  const planByGroup = new Map(plans.filter((p) => p.groupId).map((p) => [p.groupId, p]));
  const rideEnds = new Map();
  const allRiderIds = new Set();

  for (const c of convoys) {
    const members = Object.values(c.members || {});
    const ids = members.map((m) => m.userId).filter(Boolean);
    ids.forEach((u) => allRiderIds.add(u));
    const alias = new Map(ids.map((u, i) => [u, `R${i + 1}`]));
    const from = Math.max(start, c.createdAtEpochMs || start);
    const to = Math.min(end, c.endedAtEpochMs || now);
    if (c.endedAtEpochMs) rideEnds.set(c.groupId, c.endedAtEpochMs);
    const events = (await q(soda, 'trip_events', { groupId: c.groupId }, 20000)).filter((e) => e.startedAt >= start - DAY && e.startedAt < end + DAY);
    const alerts = await q(soda, 'alerts', { groupId: c.groupId }, 2000);
    const chunks = await q(soda, 'track_chunks', { groupId: c.groupId }, 20000);
    const pointsByUser = new Map();
    for (const u of ids) pointsByUser.set(u, chunkPoints(chunks.filter((ch) => ch.userId === u)));
    const plan = planByGroup.get(c.groupId);
    const ride = {
      groupId: c.groupId, tripId: plan ? plan.tripId : null, name: scrub(c.name).slice(0, 40), status: c.tripStatus,
      start: c.createdAtEpochMs || 0, end: c.endedAtEpochMs || 0, startLocal: fmt(c.createdAtEpochMs, offsetMin), endLocal: fmt(c.endedAtEpochMs, offsetMin),
      riders: members.map((m) => ({ alias: alias.get(m.userId), firstName: firstName(m.name), role: m.role || '', userKey: key(m.userId),
        joined: fmt(m.joinedAt, offsetMin), left: fmt(m.leftAt, offsetMin), track: trackQuality(pointsByUser.get(m.userId) || [], from, to) })),
      timeline: events.sort((a, b) => a.startedAt - b.startedAt).map((e) => ({ at: fmt(e.startedAt, offsetMin), type: e.type, rider: alias.get(e.userId) || '',
        durationMin: e.durationMs ? Math.round(e.durationMs / MIN) : (e.endedAt ? Math.round((e.endedAt - e.startedAt) / MIN) : null),
        reason: e.data && e.data.reason ? scrub(e.data.reason).slice(0, 30) : '', place: roundCoords(e.lat, e.lng) })),
      eventCounts: events.reduce((o, e) => { o[e.type] = (o[e.type] || 0) + 1; return o; }, {}),
      alerts: alerts.filter((a) => (a.timestamp || 0) >= start - DAY && (a.timestamp || 0) < end + DAY).map((a) => {
        const fix = fixAt(pointsByUser.get(a.userId) || [], a.timestamp || 0, 60000);
        const hadCheck = !!(a.check && typeof a.check === 'object');
        const cleared = ['PEER_VERIFIED_SAFE', 'FALSE_ALARM', 'CANCELLED'].includes(a.status);
        return { at: fmt(a.timestamp, offsetMin), kind: a.alertType || a.kind || 'SOS', source: a.source || (a.auto ? 'CRASH_AUTO' : 'MANUAL'), auto: !!a.auto,
          rider: alias.get(a.userId) || '', status: a.status || (a.resolved ? 'RESOLVED' : 'ACTIVE'), resolvedAfterMin: a.resolvedAt ? Math.round((a.resolvedAt - a.timestamp) / MIN) : null,
          resolvedBy: a.resolvedBy === 'SYSTEM' ? 'SYSTEM' : (a.resolvedBy ? (alias.get(a.resolvedBy) || 'other') : ''), resolveReason: a.resolveReason || '',
          hadCheck,
          checkOutcome: hadCheck ? (cleared ? 'CLEAR' : (a.check.escalatedReason || ['CONFIRMED_ACCIDENT', 'ASSISTANCE_REQUESTED', 'RESPONDER_ASSIGNED', 'ASSISTANCE_ARRIVED', 'RESOLVED'].includes(a.status) ? 'RED' : 'OPEN')) : null,
          toClearSec: hadCheck && cleared && a.resolvedAt >= (a.timestamp || 0) ? Math.round((a.resolvedAt - a.timestamp) / 1000) : null,
          toRedSec: a.confirmedAt >= (a.timestamp || 0) && !cleared ? Math.round((a.confirmedAt - a.timestamp) / 1000) : null,
          riderSpeedKmh: fix && Number.isFinite(fix.v) ? fix.v : null, impactG: a.details && Number.isFinite(a.details.impactG) ? a.details.impactG : null };
      }),
      groupStop: null,
    };
    const gs = groupStopAnalysis(events, pointsByUser, ids);
    ride.groupStop = { stopAlerts: gs.stopAlerts, whileGroupTogether: gs.whileGroupTogether.length, whilePaused: gs.whilePaused.length, afterResume: gs.afterResume.length,
      examples: gs.whileGroupTogether.slice(0, 5).map((x) => ({ at: fmt(x.at, offsetMin), type: x.type, together: `${x.together}/${x.riders}` })) };
    report.rides.push(ride);
  }
  if (!convoys.length) report.notes.push('No rides overlapped this day.');

  // Push log.
  const plog = await q(soda, 'push_log', { at: { $gte: start, $lt: end } }, 50000);
  report.push = plog.length ? pushStats(plog, { rideEnds }) : null;
  if (!plog.length) report.notes.push('push_log is empty for this day (needs gateway 3.57.3+ with PUSH_LOG on).');

  // Diagnostic logs of the riders (and any ride_end log of the day).
  const diag = (await q(soda, 'diag_logs', { at: { $gte: start, $lt: end + 6 * HOUR } }, 2000));
  const riderKeys = new Map([...allRiderIds].map((u) => [u, key(u)]));
  for (const d of diag.slice(0, 60)) {
    if (!allRiderIds.has(d.userId) && d.reason !== 'ride_end') continue;
    const entry = { at: fmt(d.at, offsetMin), reason: d.reason, rideId: d.rideId || '', userKey: riderKeys.get(d.userId) || key(d.userId), build: d.build || '', device: scrub(d.device).slice(0, 40), os: d.os || '', lines: d.lines || 0, bytes: d.bytes || 0, errors: d.errors || 0 };
    if (d.storage === 'db' || !d.storage) {
      const lines = await readDiagLines(soda, d.id);
      if (lines) entry.digest = diagDigest(lines);
    } else entry.note = 'stored in Object Storage: read it in the web admin (Diagnostics)';
    report.diag.push(entry);
  }

  // Devices and sessions of the riders.
  const revoked = {}; let reuse = 0;
  for (const uid of allRiderIds) {
    const u = (await q(soda, 'users', { userId: uid }, 1))[0];
    const sess = await q(soda, 'auth_sessions', { userId: uid }, 50);
    const prof = (u && u.lastDeviceProfile) || (sess.find((s) => s.device) || {}).device || null;
    if (prof) {
      const brand = String(prof.manufacturer || 'unknown').toLowerCase();
      report.devices.byBrand[brand] = (report.devices.byBrand[brand] || 0) + 1;
      report.devices.riders.push({ userKey: key(uid), manufacturer: prof.manufacturer || '', model: prof.model || '', osVersion: prof.osVersion || '', sdkInt: prof.sdkInt || null,
        appBuild: prof.appBuild || null, batteryOptimizationExempt: prof.batteryOptimizationExempt ?? null, powerSaveMode: prof.powerSaveMode ?? null,
        locationPermission: prof.locationPermission || '', backgroundLocation: prof.backgroundLocation || '', notificationPermission: prof.notificationPermission || '' });
    } else report.devices.riders.push({ userKey: key(uid), profile: 'none (app older than 3.57 or never sent)' });
    for (const s of sess) {
      if (s.revokedAt >= start && s.revokedAt < end) { const r = s.revokeReason || 'UNKNOWN'; revoked[r] = (revoked[r] || 0) + 1; if (/REUSE/i.test(r)) reuse++; }
    }
  }
  report.sessions = { revokedByReason: revoked, refreshReuse: reuse, liveNow: null };

  const audit = await q(soda, 'safety_audit', { at: { $gte: start, $lt: end } }, 5000);
  report.safetyAudit = audit.reduce((o, a) => { const k = a.kind || a.code || 'UNKNOWN'; o[k] = (o[k] || 0) + 1; return o; }, {});

  report.calmAlerts = (() => {
    const all = report.rides.flatMap((x) => x.alerts);
    const bySource = {};
    let checkingTotal = 0; let checkingToClear = 0; let checkingToRed = 0;
    const toClearSec = []; const toRedSec = [];
    for (const a of all) {
      bySource[a.source] = (bySource[a.source] || 0) + 1;
      if (a.hadCheck) {
        checkingTotal++;
        if (a.checkOutcome === 'CLEAR') { checkingToClear++; if (a.toClearSec != null) toClearSec.push(a.toClearSec); }
        else if (a.checkOutcome === 'RED') { checkingToRed++; if (a.toRedSec != null) toRedSec.push(a.toRedSec); }
      } else if (a.toRedSec != null) toRedSec.push(a.toRedSec);
    }
    return {
      bySource,
      checkingTotal,
      checkingToClear,
      checkingToRed,
      clearPct: checkingTotal ? Math.round((checkingToClear / checkingTotal) * 100) : null,
      redPct: checkingTotal ? Math.round((checkingToRed / checkingTotal) * 100) : null,
      medianToClearSec: pct(toClearSec, 50),
      medianToRedSec: pct(toRedSec, 50),
    };
  })();

  report.detectors = detectors(report);
  return report;
}

// ------------------------------------------------------------------ issue detectors
function detectors(r) {
  const rides = r.rides;
  const sum = (f) => rides.reduce((s, x) => s + f(x), 0);
  const riders = rides.flatMap((x) => x.riders);
  const out = [];
  const add = (id, issue, found, evidence, missing = '') => out.push({ id, issue, status: found === null ? 'not enough data' : (found ? 'evidence found' : 'not seen'), evidence, missing });
  const together = sum((x) => x.groupStop.whileGroupTogether);
  add('D1', 'Stop alerts while everyone stopped at the same place', rides.length ? together > 0 : null,
    `${together} STOPPED/SEPARATED/OFFLINE alerts fired while >=80 % of riders were within 300 m and slow (of ${sum((x) => x.groupStop.stopAlerts)} stop-type alerts).`,
    'App-side group alerts (silent rider, stopped rider cards) are only in ride_end diagnostic logs.');
  add('D2', 'Alerts not cleared after the owner resumed', rides.length ? sum((x) => x.groupStop.afterResume + x.groupStop.whilePaused) > 0 : null,
    `${sum((x) => x.groupStop.whilePaused)} raised while paused, ${sum((x) => x.groupStop.afterResume)} still open >3 min after resume while the rider moved.`);
  const badSpeed = riders.filter((x) => x.track.fixes > 20 && (x.track.speedNullPct > 20 || x.track.speedJumps > 5));
  add('D3', 'Speed unavailable / fluctuating', riders.some((x) => x.track.fixes) ? badSpeed.length > 0 : null,
    `${badSpeed.length} of ${riders.length} riders with >20 % fixes without speed or >5 jumps of >40 km/h in <10 s.`,
    'The cockpit speed source (GPS vs computed) is only in ride_end RIDE_SUMMARY.');
  const p = r.push;
  add('D4', 'Repeated push notifications for the same alert', p ? (p.duplicateEventDeliveries + p.sameTypeWithin2Min) > 0 : null,
    p ? `${p.duplicateEventDeliveries} same-eventId repeats, ${p.sameTypeWithin2Min} same type to the same rider within 2 min.` : 'push_log empty.',
    p ? '' : 'Deploy gateway with push_log (PUSH_LOG=1).');
  add('D5', 'Pushes after ride end / after logout', p ? (p.afterRideEnd + p.toUsersWithoutLiveSession) > 0 : null,
    p ? `${p.afterRideEnd} ride pushes >2 min after the ride ended, ${p.toUsersWithoutLiveSession} pushes to riders with no live session.` : 'push_log empty.');
  const gaps = riders.filter((x) => x.track.gapsOver5min > 0);
  add('D6', 'Background tracking stops (incl. Samsung)', riders.some((x) => x.track.fixes) ? gaps.length > 0 : null,
    `${gaps.length} riders with GPS gaps >5 min during the ride; devices by brand: ${JSON.stringify(r.devices.byBrand)}.`,
    r.devices.riders.some((d) => d.profile) ? 'Some riders have no device profile (older app).' : '');
  const rec = r.diag.reduce((s, d) => s + (d.digest ? d.digest.reconnects : 0), 0);
  add('D7', '4G / network problems', r.diag.length ? rec > 0 : null, `${rec} reconnect/closed events in ${r.diag.length} diagnostic logs; server-side 429/502 times are in SUMMARY.md (collector).`,
    r.diag.length ? '' : 'No diagnostic logs from the riders: needs the app ride_end upload (3.57.3+).');
  const ic = r.diag.reduce((s, d) => s + (d.digest ? d.digest.intercomIssues : 0), 0);
  add('D8', 'Intercom fails while moving', r.diag.length ? ic > 0 : null, `${ic} intercom drop/fail events in diagnostic logs.`, 'voice_log metadata and intercom stats in RIDE_SUMMARY.');
  const fake = rides.flatMap((x) => x.alerts).filter((a) => (a.auto || a.source !== 'MANUAL') && (/FALSE|CANCEL/i.test(a.status + a.resolveReason) || (a.riderSpeedKmh != null && a.riderSpeedKmh >= 15)));
  const crashTrig = r.diag.reduce((s, d) => s + (d.digest ? d.digest.crashTriggers : 0), 0);
  add('D9', 'False alerts while riding', rides.length ? fake.length > 0 || crashTrig > 0 : null,
    `${fake.length} automatic alerts cancelled as false or raised while the rider moved >=15 km/h; ${crashTrig} crash-detector events in diagnostic logs.`,
    'Phone placement and sensor peaks per trigger are only in ride_end logs.');
  add('D10', 'Split expenses screen', null, 'UX request: no data needed.');
  return out;
}

// ------------------------------------------------------------------ markdown
function toMarkdown(r) {
  const L = [];
  L.push(`# CoRoute daily issue report ${r.date} (${r.tz})`, '', `Generated ${r.generatedAt}. Read-only; riders are pseudonyms (R1..), first names only.`, '');
  L.push('## Issue detectors', '', '| # | Issue | Status | Evidence | Missing |', '|---|---|---|---|---|');
  for (const d of r.detectors) L.push(`| ${d.id} | ${d.issue} | ${d.status} | ${d.evidence.replace(/\|/g, '/')} | ${(d.missing || '').replace(/\|/g, '/')} |`);
  L.push('', '## Rides', '');
  for (const x of r.rides) {
    L.push(`### ${x.name || x.groupId} (${x.groupId}${x.tripId ? ` / ${x.tripId}` : ''}) ${x.startLocal}–${x.endLocal} ${x.status}`, '');
    L.push('| Rider | Role | Fixes | Gaps >5 min | Longest gap | Speed null % | Speed jumps | Acc p50/p95 |', '|---|---|---|---|---|---|---|---|');
    for (const rd of x.riders) L.push(`| ${rd.alias} ${rd.firstName} | ${rd.role} | ${rd.track.fixes} | ${rd.track.gapsOver5min} | ${rd.track.longestGapMin} min | ${rd.track.speedNullPct ?? '-'} | ${rd.track.speedJumps} | ${rd.track.accP50 ?? '-'}/${rd.track.accP95 ?? '-'} |`);
    L.push('', `Events: ${JSON.stringify(x.eventCounts)}`, `Group-stop: ${JSON.stringify(x.groupStop)}`, '');
    if (x.alerts.length) {
      L.push('| Time | Kind | Source | Rider | Status | Resolved after | By | Reason | Speed | Impact g |', '|---|---|---|---|---|---|---|---|---|---|');
      for (const a of x.alerts) L.push(`| ${a.at} | ${a.kind} | ${a.source} | ${a.rider} | ${a.status} | ${a.resolvedAfterMin ?? '-'} | ${a.resolvedBy} | ${a.resolveReason} | ${a.riderSpeedKmh ?? '-'} | ${a.impactG ?? '-'} |`);
      L.push('');
    }
  }
  L.push('## Push notifications', '', r.push ? '```json\n' + JSON.stringify(r.push, null, 2) + '\n```' : 'No push_log rows.', '');
  if (r.calmAlerts) L.push('## Calm Alerts (counts only)', '', '```json\n' + JSON.stringify(r.calmAlerts, null, 2) + '\n```', '');
  L.push('## Diagnostic logs', '');
  for (const d of r.diag) L.push(`- ${d.at} ${d.reason} ${d.rideId} build ${d.build} ${d.device} lines ${d.lines} errors ${d.errors}${d.digest ? ` · crash ${d.digest.crashTriggers} · sos ${d.digest.sos} · reconnects ${d.digest.reconnects} · intercom issues ${d.digest.intercomIssues}${d.digest.rideSummary ? ` · RIDE_SUMMARY ${JSON.stringify(d.digest.rideSummary)}` : ''}` : (d.note ? ` · ${d.note}` : '')}`);
  if (!r.diag.length) L.push('None.');
  L.push('', '## Devices', '', `By brand: ${JSON.stringify(r.devices.byBrand)}`, '');
  for (const d of r.devices.riders) L.push(`- ${d.userKey}: ${d.profile || `${d.manufacturer} ${d.model} Android ${d.osVersion} build ${d.appBuild} batteryExempt=${d.batteryOptimizationExempt} powerSave=${d.powerSaveMode} location=${d.locationPermission}/${d.backgroundLocation}`}`);
  L.push('', '## Sessions and safety audit', '', `Sessions revoked today: ${JSON.stringify(r.sessions.revokedByReason)} (refresh reuse ${r.sessions.refreshReuse})`, `Safety audit codes: ${JSON.stringify(r.safetyAudit)}`, '');
  if (r.notes.length) L.push('## Notes', '', ...r.notes.map((n) => `- ${n}`), '');
  return L.join('\n');
}

// ------------------------------------------------------------------ CLI
async function runCli() {
  const args = process.argv.slice(2);
  const get = (k, d) => { const i = args.indexOf(k); return i >= 0 && args[i + 1] ? args[i + 1] : d; };
  const yesterday = new Date(Date.now() + 330 * MIN - DAY).toISOString().slice(0, 10);
  const date = get('--date', yesterday);
  const tz = get('--tz', 'Asia/Kolkata');
  const out = get('--out', path.join(process.cwd(), 'support', 'out', 'daily', date));
  let config; try { config = require('../../src/config'); } catch { config = {}; }
  const { SodaClient } = require('../../src/oracle/soda');
  const baseUrl = config.sodaUrl || process.env.ORACLE_SODA_URL;
  const user = config.oracleUser || process.env.ORACLE_USER;
  const pass = config.oraclePassword || process.env.ORACLE_PASSWORD;
  if (!baseUrl || !user || !pass) { console.error('Database configuration missing (ORACLE_SODA_URL, ORACLE_USER, ORACLE_PASSWORD).'); process.exit(1); }
  const soda = new SodaClient({ baseUrl, user, password: pass, timeoutMs: config.oracleTimeoutMs || 20000 });
  const report = await buildReport(soda, { date, tz });
  fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, 'report.json'), JSON.stringify(report, null, 2));
  fs.writeFileSync(path.join(out, 'REPORT.md'), toMarkdown(report));
  console.log(`[daily_report] ${date}: ${report.rides.length} rides, ${report.diag.length} diag logs, push rows ${report.push ? report.push.total : 0}. Written to ${out}`);
}

if (require.main === module) runCli().catch((e) => { console.error('[daily_report] failed:', e && e.message); process.exit(1); });

module.exports = { dayBounds, chunkPoints, trackQuality, groupStopAnalysis, pushStats, diagDigest, detectors, buildReport, toMarkdown, fixAt };
