'use strict';
/**
 * v3.62 end-to-end trip planner (owner-approved 6 Dec 2026; canvases docs/design/v3.62_redesign/TripPlanner_*.dc.html,
 * decisions DECISIONS_community_operator_6dec.md). PURE rules, no storage: one itinerary schema shared by personal
 * planned trips (TRP-), club / community rides and operator trips. Storage, owners and routes: src/trip_planner.js.
 *
 *   itinerary { startDate 'YYYY-MM-DD' (Day 1, the trip's time zone), days[] (<= 14) }
 *   day       { n, kind RIDE | REST, title <= 60, start {name <= 60, point?, at 'HH:MM'}, stops[] (<= 12),
 *               km, polyline, durationS, stay | null, planB | null }
 *   stop      { id, kind FUEL | FOOD | SIGHT | REGROUP | STAY | OTHER, name <= 60, point?, at 'HH:MM', waitMin, km, note <= 60 }
 *   stay      { area <= 60 (everyone), name <= 60 + point (riders who are in, the host and leads only), checkIn 'HH:MM',
 *               note <= 120, costEstimate (whole number per rider, an estimate only: nothing is collected in CoRoute) }
 *   planB     { on, decideBy 'HH:MM' (the night before), note <= 80, stops[] (same shape), km, polyline }
 *   carry[]   { id, text <= 60, required, category gear | docs | medical | tools | rain | pillion | other, auto? } (<= 40)
 *   luggage   { saddleL 0-40 (each side), tankL 0-30, backpack none | small | any, pillionBag, note <= 120 }
 *   days of a rider (join for some days, host switch, off by default) { fromDay, toDay, joinStopId, leaveStopId }
 *
 * Safety: Required carry items never block Start (v3.57.7 rule); Plan B never removes regroups (the cleaner keeps
 * every REGROUP of the main route in Plan B); each ride day is a normal live ride (SOS, crash, ALWAYS_ON unchanged).
 * Privacy: the exact stay place and point go only to riders who are in (redact()); readiness is counts and item text.
 * Money: costEstimate is a plain number, no price / pay / booking words (the text filter refuses money asks).
 */
const TG = require('./text_guard');
const { ConvoyError } = require('./convoys');

const LIMITS = Object.freeze({
  DAYS_MAX: 14, STOPS_MAX: 12, NAME_MAX: 60, STOP_NOTE_MAX: 60, STAY_NOTE_MAX: 120, PLANB_NOTE_MAX: 80, TITLE_MAX: 60,
  CARRY_MAX: 40, CARRY_TEXT_MAX: 60, LUGGAGE_NOTE_MAX: 120, CHANGE_NOTE_MAX: 140, WAIT_MAX: 600, KM_MAX: 2000,
  COST_MAX: 100000, SADDLE_MAX: 40, TANK_MAX: 30, POLYLINE_MAX: 20000,
});
const DAY_KINDS = Object.freeze(['RIDE', 'REST']);
const STOP_KINDS = Object.freeze(['FUEL', 'FOOD', 'SIGHT', 'REGROUP', 'STAY', 'OTHER']);
const CATEGORIES = Object.freeze(['gear', 'docs', 'medical', 'tools', 'rain', 'pillion', 'other']);
const BACKPACKS = Object.freeze(['none', 'small', 'any']);
const AUTO = Object.freeze(['contact', 'medical']);
const CHANGE_KINDS = Object.freeze(['stop_removed', 'stop_added', 'stop_moved', 'time_changed', 'start_changed', 'day_added', 'day_removed',
  'stay_changed', 'planb_on', 'planb_off', 'dates_changed']);
const HHMM_RE = /^([01]\d|2[0-3]):[0-5]\d$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const ID_RE = /^[a-z0-9]{1,12}$/;
const MIN = 60000;
const DAY_MS = 86400000;

const fail = (message, code = 'BAD_ITINERARY', status = 422) => { throw new ConvoyError(message, status, code); };
const charLen = (s) => Array.from(String(s || '')).length;

/** Cleans one planner text: trims, refuses links, e-mails, phone numbers, contact handles, money asks and bad words. */
function ptext(raw, max, label) {
  if (raw === undefined || raw === null) return '';
  if (typeof raw !== 'string') fail(`${label} must be text.`, 'BAD_TEXT');
  const v = raw.replace(/[\u0000-\u001F\u007F\u200B-\u200F\u2028-\u202E\u2060-\u206F]/g, ' ').replace(/\s+/g, ' ').trim();
  if (!v) return '';
  if (charLen(v) > max) fail(`${label}: up to ${max} characters.`, 'BAD_TEXT');
  if (/(https?:\/\/|www\.|\.(com|in|net|org|io|me|ly)\b)/i.test(v) || /[^\s@]+@[^\s@]+\.[a-z]{2,}/i.test(v)) fail(`${label} cannot have links or e-mail addresses.`, 'BAD_TEXT');
  if (TG.hasAbuse(v)) fail(`${label}: please change the wording.`, 'TEXT_NOT_ALLOWED');
  if (TG.hasMoneyAsk(v)) fail(`${label} cannot ask for money. Nothing is collected in CoRoute.`, 'BAD_TEXT');
  if (TG.hasPhoneLike(v)) fail(`${label} cannot have phone numbers.`, 'BAD_TEXT');
  if (TG.hasContactHandle(v) || /(^|\s)@\S/.test(v)) fail(`${label} cannot have contact handles.`, 'BAD_TEXT');
  return v;
}
const int = (v, lo, hi, dflt = 0) => {
  const n = Math.round(Number(v));
  return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : dflt;
};
const hhmm = (v, dflt = '') => (typeof v === 'string' && HHMM_RE.test(v) ? v : dflt);
function point(v) {
  if (!v || typeof v !== 'object') return null;
  const lat = Number(v.lat), lng = Number(v.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) return null;
  return { lat: Math.round(lat * 1e6) / 1e6, lng: Math.round(lng * 1e6) / 1e6 };
}
const polyline = (v) => (typeof v === 'string' && v.length <= LIMITS.POLYLINE_MAX && /^[\x21-\x7e]*$/.test(v) ? v : '');
function newId(seen, seed) {
  let n = seed;
  let id = '';
  do { id = `s${(n++).toString(36)}${Math.floor(Math.random() * 1296).toString(36)}`.slice(0, 12); } while (seen.has(id));
  return id;
}

/** A clean stop list (<= 12). Ids stay stable; missing / duplicate ids get new ones. */
function cleanStops(raw, label = 'Stop') {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) fail(`${label}s must be a list.`);
  if (raw.length > LIMITS.STOPS_MAX) fail(`Up to ${LIMITS.STOPS_MAX} stops a day.`, 'TOO_MANY_STOPS');
  const seen = new Set();
  return raw.map((s, i) => {
    if (!s || typeof s !== 'object') fail(`${label} ${i + 1} is empty.`);
    let id = typeof s.id === 'string' && ID_RE.test(s.id) && !seen.has(s.id) ? s.id : '';
    if (!id) id = newId(seen, i);
    seen.add(id);
    const kind = STOP_KINDS.includes(String(s.kind || '').toUpperCase()) ? String(s.kind).toUpperCase() : 'OTHER';
    const name = ptext(s.name, LIMITS.NAME_MAX, `${label} name`);
    if (!name) fail(`Give ${label.toLowerCase()} ${i + 1} a name.`, 'STOP_NAME_REQUIRED');
    const pt = point(s.point);
    return {
      id, kind, name, ...(pt ? { point: pt } : {}), at: hhmm(s.at), waitMin: int(s.waitMin, 0, LIMITS.WAIT_MAX), km: int(s.km, 0, LIMITS.KM_MAX),
      note: ptext(s.note, LIMITS.STOP_NOTE_MAX, `${label} note`),
    };
  });
}

function cleanStay(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const area = ptext(raw.area, LIMITS.NAME_MAX, 'Stay area');
  const name = ptext(raw.name, LIMITS.NAME_MAX, 'Stay place');
  if (!area && !name) return null;
  if (!area) fail('Give the stay area everyone sees (a town or locality).', 'STAY_AREA_REQUIRED');
  const pt = point(raw.point);
  return {
    area, name, ...(pt ? { point: pt } : {}), checkIn: hhmm(raw.checkIn), note: ptext(raw.note, LIMITS.STAY_NOTE_MAX, 'Stay note'),
    costEstimate: int(raw.costEstimate, 0, LIMITS.COST_MAX),
  };
}

/** Plan B keeps every regroup of the main route (safety: a weather route never drops a regroup). */
function cleanPlanB(raw, mainStops) {
  if (!raw || typeof raw !== 'object') return null;
  const stops = cleanStops(raw.stops, 'Plan B stop');
  const note = ptext(raw.note, LIMITS.PLANB_NOTE_MAX, 'Plan B note');
  if (!stops.length && !note) return null;
  const regroups = (mainStops || []).filter((s) => s.kind === 'REGROUP');
  const hasRegroup = stops.some((s) => s.kind === 'REGROUP');
  if (regroups.length && !hasRegroup) {
    if (stops.length + regroups.length > LIMITS.STOPS_MAX) fail('Plan B needs a regroup stop.', 'PLANB_REGROUP');
    // Keep the main route's regroups before the stay (or at the end).
    const stayAt = stops.findIndex((s) => s.kind === 'STAY');
    const ids = new Set(stops.map((s) => s.id));
    const add = regroups.map((r) => ({ ...r, id: ids.has(r.id) ? `${r.id.slice(0, 10)}b` : r.id }));
    if (stayAt >= 0) stops.splice(stayAt, 0, ...add); else stops.push(...add);
  }
  return { on: raw.on === true, decideBy: hhmm(raw.decideBy, '20:00'), note, stops, km: int(raw.km, 0, LIMITS.KM_MAX), polyline: polyline(raw.polyline) };
}

function cleanDay(raw, n) {
  if (!raw || typeof raw !== 'object') fail(`Day ${n} is empty.`);
  const kind = DAY_KINDS.includes(String(raw.kind || '').toUpperCase()) ? String(raw.kind).toUpperCase() : 'RIDE';
  const start = raw.start && typeof raw.start === 'object' ? raw.start : {};
  const sp = point(start.point);
  const stops = cleanStops(raw.stops);
  return {
    n, kind, title: ptext(raw.title, LIMITS.TITLE_MAX, `Day ${n} title`),
    start: { name: ptext(start.name, LIMITS.NAME_MAX, `Day ${n} start`), ...(sp ? { point: sp } : {}), at: hhmm(start.at, kind === 'RIDE' ? '06:00' : '') },
    stops, km: int(raw.km, 0, LIMITS.KM_MAX * 2) || stops.reduce((m, s) => Math.max(m, s.km), 0),
    polyline: polyline(raw.polyline), durationS: int(raw.durationS, 0, 2 * DAY_MS / 1000),
    stay: cleanStay(raw.stay), planB: kind === 'RIDE' ? cleanPlanB(raw.planB, stops) : null,
  };
}

/** The whole itinerary from a request (throws 422 with a plain message). Days are renumbered 1..n in order. */
function cleanItinerary(raw) {
  if (!raw || typeof raw !== 'object') fail('Send the trip days.');
  const startDate = typeof raw.startDate === 'string' && DATE_RE.test(raw.startDate) && !Number.isNaN(Date.parse(`${raw.startDate}T00:00:00Z`)) ? raw.startDate : '';
  if (!Array.isArray(raw.days) || !raw.days.length) fail('Add at least one day.', 'NO_DAYS');
  if (raw.days.length > LIMITS.DAYS_MAX) fail(`Trips are up to ${LIMITS.DAYS_MAX} days.`, 'TOO_MANY_DAYS');
  return { startDate, days: raw.days.map((d, i) => cleanDay(d, i + 1)) };
}

/** Carry list (<= 40 items, categories, Required / Suggested). Same id rules as the v3.57.7 checklist. */
function cleanCarry(raw) {
  if (!Array.isArray(raw)) fail('Send the carry list.', 'BAD_CHECKLIST');
  if (raw.length > LIMITS.CARRY_MAX) fail(`Up to ${LIMITS.CARRY_MAX} items.`, 'TOO_MANY_ITEMS');
  const seen = new Set();
  const out = [];
  raw.forEach((x, i) => {
    if (!x || typeof x !== 'object') return;
    const text = ptext(x.text, LIMITS.CARRY_TEXT_MAX, 'Carry item');
    if (charLen(text) < 2) return;
    if (/\d{7,}/.test(text)) fail('No phone numbers on the carry list.', 'BAD_TEXT');
    let id = typeof x.id === 'string' && ID_RE.test(x.id) && !seen.has(x.id) ? x.id : '';
    if (!id) id = newId(seen, 100 + i);
    seen.add(id);
    const auto = AUTO.includes(x.auto) ? x.auto : '';
    const category = CATEGORIES.includes(x.category) ? x.category : (auto ? 'medical' : 'other');
    out.push({ id, text, required: x.required === true, category, ...(auto ? { auto } : {}) });
  });
  return out;
}

function cleanLuggage(raw) {
  if (raw === null || raw === undefined) return null;
  if (typeof raw !== 'object') fail('Send the luggage limits.');
  return {
    saddleL: int(raw.saddleL, 0, LIMITS.SADDLE_MAX), tankL: int(raw.tankL, 0, LIMITS.TANK_MAX),
    backpack: BACKPACKS.includes(raw.backpack) ? raw.backpack : 'small', pillionBag: raw.pillionBag !== false,
    note: ptext(raw.note, LIMITS.LUGGAGE_NOTE_MAX, 'Luggage note'),
  };
}

// ------------------------------------------------------------------ riders and days
/** A rider's days (join for some days). null = the whole trip. Throws on a bad range / stop. */
function cleanRiderDays(raw, itinerary) {
  if (raw === null || raw === undefined) return null;
  const days = (itinerary && itinerary.days) || [];
  const from = int(raw.fromDay, 1, days.length || 1, 0), to = int(raw.toDay, 1, days.length || 1, 0);
  if (!from || !to || from > to) fail('Pick the days you ride, first to last.', 'BAD_DAYS');
  if (from === 1 && to === days.length) return null;
  const stopOn = (n, id, fallback) => {
    const d = days[n - 1];
    if (!id || id === fallback) return fallback;
    return d && d.stops.some((s) => s.id === id) ? id : fail('Pick a stop of that day.', 'BAD_STOP');
  };
  return { fromDay: from, toDay: to, joinStopId: stopOn(from, raw.joinStopId, 'start'), leaveStopId: stopOn(to, raw.leaveStopId, 'end') };
}
const ridesDay = (riderDays, n) => !riderDays || (n >= riderDays.fromDay && n <= riderDays.toDay);
/** Riders on each day: [count of day 1, ...] for riders [{days}]. Seats are counted per day. */
function ridersPerDay(itinerary, riders) {
  const n = ((itinerary && itinerary.days) || []).length;
  return Array.from({ length: n }, (_, i) => (riders || []).filter((r) => ridesDay(r.days, i + 1)).length);
}
/** "Day 2 to 3", "Day 4", or "" (the whole trip). */
function daysLabel(riderDays) {
  if (!riderDays) return '';
  return riderDays.fromDay === riderDays.toDay ? `Day ${riderDays.fromDay}` : `Day ${riderDays.fromDay} to ${riderDays.toDay}`;
}

// ------------------------------------------------------------------ readiness
/** {done, total, requiredOpen, requiredDone, requiredTotal, suggestedDone, suggestedTotal}. Item text only, never values. */
function readiness(carry, checks) {
  const items = Array.isArray(carry) ? carry : [];
  const c = checks && typeof checks === 'object' ? checks : {};
  const req = items.filter((i) => i.required), sug = items.filter((i) => !i.required);
  const ticked = (i) => c[i.id] === true;
  return {
    done: items.filter(ticked).length, total: items.length, requiredOpen: req.filter((i) => !ticked(i)).map((i) => i.text),
    requiredDone: req.filter(ticked).length, requiredTotal: req.length, suggestedDone: sug.filter(ticked).length, suggestedTotal: sug.length,
  };
}

// ------------------------------------------------------------------ privacy
/**
 * The itinerary a viewer may see: without the exact stay place / point unless `inRide` (rider who is in, host, lead).
 * Plan B stops and stay text are kept (areas only). Returns a copy.
 */
function redact(itinerary, inRide) {
  if (!itinerary) return null;
  if (inRide) return itinerary;
  // A day that starts from a stay must not give the exact place away through its start point either.
  const gated = new Set();
  for (const d of itinerary.days) {
    if (d.stay && d.stay.point) gated.add(`${d.stay.point.lat},${d.stay.point.lng}`);
    for (const s of d.stops) if (s.kind === 'STAY' && s.point) gated.add(`${s.point.lat},${s.point.lng}`);
  }
  const startOf = (st) => (st && st.point && gated.has(`${st.point.lat},${st.point.lng}`) ? dropUndef({ ...st, point: undefined }) : st);
  return {
    ...itinerary,
    days: itinerary.days.map((d) => ({
      ...d,
      start: startOf(d.start),
      stay: d.stay ? { area: d.stay.area, name: '', checkIn: d.stay.checkIn, note: d.stay.note, costEstimate: d.stay.costEstimate, exactHidden: !!(d.stay.name || d.stay.point) } : null,
      // A STAY stop carries the area only (its name is the host's own label; its point is the exact place).
      stops: d.stops.map((s) => (s.kind === 'STAY' ? { ...s, point: undefined } : s)).map(dropUndef),
      planB: d.planB ? { ...d.planB, stops: d.planB.stops.map((s) => (s.kind === 'STAY' ? dropUndef({ ...s, point: undefined }) : s)) } : null,
    })),
  };
}
function dropUndef(o) { const out = {}; for (const [k, v] of Object.entries(o)) if (v !== undefined) out[k] = v; return out; }

// ------------------------------------------------------------------ change notice
const stopLabel = (s) => `${s.name}${s.at ? `, ${clock12(s.at)}` : ''}`;
/** "8:15 am" from "08:15". */
function clock12(at) {
  if (!HHMM_RE.test(String(at || ''))) return '';
  const [h, m] = at.split(':').map(Number);
  return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`;
}
/**
 * The changes between the published itinerary and the new one, for the one change notice:
 * [{kind, day, text, from?, to?}] (stop removed / added / moved / time changed, day added / removed, stay changed,
 * Plan B on / off, dates). Plain words; no exact stay place (areas only).
 */
function diffItinerary(prev, next) {
  const out = [];
  if (!prev || !next) return out;
  if (prev.startDate && next.startDate && prev.startDate !== next.startDate) out.push({ kind: 'dates_changed', day: 0, text: 'Trip dates changed', from: prev.startDate, to: next.startDate });
  const n = Math.max(prev.days.length, next.days.length);
  for (let i = 0; i < n; i++) {
    const a = prev.days[i], b = next.days[i];
    const day = i + 1;
    if (!a) { out.push({ kind: 'day_added', day, text: `Day added: Day ${day}`, to: b.title || (b.kind === 'REST' ? 'Rest day' : '') }); continue; }
    if (!b) { out.push({ kind: 'day_removed', day, text: `Day ${day} removed`, from: a.title || '' }); continue; }
    if (a.start.at !== b.start.at || a.start.name !== b.start.name) out.push({ kind: 'start_changed', day, text: `Day ${day}: start changed`, from: [a.start.name, clock12(a.start.at)].filter(Boolean).join(', '), to: [b.start.name, clock12(b.start.at)].filter(Boolean).join(', ') });
    const bIds = new Map(b.stops.map((s, j) => [s.id, j]));
    const aIds = new Map(a.stops.map((s, j) => [s.id, j]));
    for (const s of a.stops) if (!bIds.has(s.id)) out.push({ kind: 'stop_removed', day, text: `Day ${day}: ${s.name} removed`, from: stopLabel(s) });
    for (const s of b.stops) if (!aIds.has(s.id)) out.push({ kind: 'stop_added', day, text: `Day ${day}: ${s.name} added`, to: stopLabel(s) });
    // Moved = another place / km or another position among the stops both lists keep; else a new time only.
    const keptA = a.stops.filter((s) => bIds.has(s.id)).map((s) => s.id);
    const keptB = b.stops.filter((s) => aIds.has(s.id)).map((s) => s.id);
    for (const s of b.stops) {
      if (!aIds.has(s.id)) continue;
      const o = a.stops[aIds.get(s.id)];
      const placeMoved = o.name !== s.name || o.km !== s.km || JSON.stringify(o.point || null) !== JSON.stringify(s.point || null);
      const orderMoved = keptA.indexOf(s.id) !== keptB.indexOf(s.id);
      if (placeMoved || orderMoved) out.push({ kind: 'stop_moved', day, text: `Day ${day}: ${o.name} moved`, from: `${o.name}, ${o.km} km`, to: `${s.name}, ${s.km} km` });
      else if (o.at !== s.at && o.at && s.at) out.push({ kind: 'time_changed', day, text: `Day ${day}: ${s.name} moved`, from: clock12(o.at), to: clock12(s.at) });
    }
    const sa = a.stay, sb = b.stay;
    if (JSON.stringify(sa || null) !== JSON.stringify(sb || null)) {
      if ((sa && sa.area) !== (sb && sb.area) || (sa && sa.name) !== (sb && sb.name) || JSON.stringify((sa && sa.point) || null) !== JSON.stringify((sb && sb.point) || null)) {
        out.push({ kind: 'stay_changed', day, text: `Night ${day} stay changed`, from: (sa && sa.area) || 'No stay', to: (sb && sb.area) || 'No stay' });
      }
    }
    if (!!(a.planB && a.planB.on) !== !!(b.planB && b.planB.on)) out.push({ kind: b.planB && b.planB.on ? 'planb_on' : 'planb_off', day, text: b.planB && b.planB.on ? `Day ${day}: Plan B route is on` : `Day ${day}: back to the main route` });
  }
  return out.slice(0, 40);
}

// ------------------------------------------------------------------ time
/** Offset of a time zone at an instant, in ms (e.g. +5:30 = 19800000). Bad zone = Asia/Kolkata. */
function tzOffsetMs(ms, tz) {
  const fmt = (zone) => new Intl.DateTimeFormat('en-US', { timeZone: zone, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' });
  let f;
  try { f = fmt(tz || 'Asia/Kolkata'); } catch { f = fmt('Asia/Kolkata'); }
  const p = Object.fromEntries(f.formatToParts(new Date(ms)).map((x) => [x.type, x.value]));
  const asUtc = Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day), Number(p.hour) % 24, Number(p.minute), Number(p.second));
  return asUtc - Math.floor(ms / 1000) * 1000;
}
/** Epoch ms of 'YYYY-MM-DD' + dayOffset at 'HH:MM' local time in tz. 0 when the date is missing. */
function localMs(date, dayOffset, at, tz) {
  if (!DATE_RE.test(String(date || ''))) return 0;
  const [h, m] = HHMM_RE.test(String(at || '')) ? at.split(':').map(Number) : [6, 0];
  const naive = Date.parse(`${date}T00:00:00Z`) + dayOffset * DAY_MS + (h * 60 + m) * MIN;
  const off = tzOffsetMs(naive, tz);
  return naive - off;
}
/** 'YYYY-MM-DD' of an instant in tz. */
function dateIn(ms, tz) {
  const off = tzOffsetMs(ms, tz);
  return new Date(ms + off).toISOString().slice(0, 10);
}
/** Start of day n (1-based) of the itinerary, epoch ms (0 = no start date). */
const dayStartMs = (itinerary, n, tz) => {
  const d = itinerary && itinerary.days[n - 1];
  return d ? localMs(itinerary.startDate, n - 1, d.start.at, tz) : 0;
};
/** The first RIDE day after day n (1-based), or 0. */
function nextRideDay(itinerary, n) {
  const days = (itinerary && itinerary.days) || [];
  for (let i = n; i < days.length; i++) if (days[i].kind === 'RIDE') return i + 1;
  return 0;
}
const firstRideDay = (itinerary) => nextRideDay(itinerary, 0);

/**
 * The live ride of day n for convoys.createConvoy / the linked plan: start, stops (fuel, food, sights, regroups, in
 * order), destination (the night's stay or the last stop). Plan B replaces the stops when it is on. Points only.
 */
function dayRoute(itinerary, n) {
  const d = itinerary && itinerary.days[n - 1];
  if (!d) return null;
  const stops = d.planB && d.planB.on && d.planB.stops.length ? d.planB.stops : d.stops;
  const withPt = stops.filter((s) => s.point);
  const stayStop = [...withPt].reverse().find((s) => s.kind === 'STAY');
  const dest = (d.stay && d.stay.point ? { name: d.stay.area, ...d.stay.point } : null)
    || (stayStop ? { name: d.stay ? d.stay.area : stayStop.name, ...stayStop.point } : null)
    || (withPt.length ? { name: withPt[withPt.length - 1].name, ...withPt[withPt.length - 1].point } : null);
  const mids = withPt.filter((s) => s.kind !== 'STAY' && !(dest && s.point.lat === dest.lat && s.point.lng === dest.lng))
    .map((s) => ({ name: s.name, lat: s.point.lat, lng: s.point.lng, category: s.kind }));
  return {
    name: d.title, start: d.start.point ? { name: d.start.name || 'Start', ...d.start.point } : null, stops: mids, destination: dest,
    polyline: d.planB && d.planB.on ? d.planB.polyline : d.polyline, planB: !!(d.planB && d.planB.on),
  };
}

/** A copy for "Duplicate a past trip": days, stops, stays, carry list and luggage; no dates, riders or changes. */
function duplicateOf(doc) {
  const it = doc && doc.draft ? doc.draft : null;
  return {
    itinerary: it ? { startDate: '', days: it.days.map((d) => ({ ...d, planB: d.planB ? { ...d.planB, on: false } : null })) } : null,
    carry: (doc && doc.carry) || [], luggage: (doc && doc.luggage) || null, someDays: !!(doc && doc.someDays),
  };
}

module.exports = {
  LIMITS, DAY_KINDS, STOP_KINDS, CATEGORIES, BACKPACKS, CHANGE_KINDS,
  ptext, cleanStops, cleanStay, cleanPlanB, cleanDay, cleanItinerary, cleanCarry, cleanLuggage, cleanRiderDays, ridesDay, ridersPerDay,
  daysLabel, readiness, redact, diffItinerary, clock12, tzOffsetMs, localMs, dateIn, dayStartMs, nextRideDay, firstRideDay, dayRoute,
  duplicateOf,
};
