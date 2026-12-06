'use strict';
/**
 * v3.62 operatorsV2 (owner decisions 6 Dec 2026, docs/design/v3.62_redesign/DECISIONS_community_operator_6dec.md;
 * canvases Operator_Page_*, Operator_Trip_*, Operator_Console_Web, Operator_Mode_App, Operator_Scenarios).
 * Pure rules + storage of operator TRIPS and their DEPARTURES. HTTP lives in operator_trip_routes.js.
 *
 *   operator_trips         one trip plan (title, itinerary days, arranged / not arranged, own road costs for the
 *                          items the operator does NOT arrange, conditions, FAQ, safety plan, support van, staff kit,
 *                          pillion seats, early join, recurrence). DRAFT -> PUBLISHED (verified operators only).
 *   operator_rides         (operators.js) each DEPARTURE is a normal operator ride doc with `v2: true, tripId, depDate`
 *                          plus crew (lead, backup lead, lead per day, sweeper, support, mechanic), pillionSeats,
 *                          opensAt, earlyJoin, briefing, staff kit ticks, the lead's end-of-trip report. So Start,
 *                          End, live view, attendance and the capacity hook keep working unchanged.
 *   operator_seat_counts   seats taken per departure (riders IN + held seats, pillions counted). Moves only by
 *                          compareAndReplace: two nodes confirming at once can never pass the seats.
 *   operator_seat_requests one per departure and rider: ASKED -> IN | DECLINED; WAITLIST -> HOLD (2 h; 24 h after a
 *                          weather cancel) -> IN; IN -> LEFT | MOVED | REMOVED; any open -> CANCELLED (departure off).
 *   operator_follows, operator_trip_interest, operator_feedback (kudos + fixed tags + private note), operator_reports
 *   (FAKE / MONEY / UNSAFE / POSING / PAID_TOUR / OTHER; 3 open reports pause PUBLIC trips, live rides never pause),
 *   operator_checkins (here / no-show, private to the operator, no-shows forgotten after 12 months).
 *
 * Money (hard rule): no prices, fees, pay / book links anywhere. Arranged items never carry an amount; the own
 * road-cost estimate only lists kinds the operator does not arrange; every free-text field passes the money-ask and
 * contact filters of club rides (src/text_guard.js). Riders see one neutral, non-tappable line: ARRANGEMENTS_LINE.
 * Never: speed, SOS or incident counts on any public surface.
 */
const crypto = require('crypto');
const TG = require('./text_guard');
const OP = require('./operators');

const C = Object.freeze({
  trips: 'operator_trips', seats: 'operator_seat_counts', requests: 'operator_seat_requests', follows: 'operator_follows',
  interest: 'operator_trip_interest', feedback: 'operator_feedback', reports: 'operator_reports', checkins: 'operator_checkins',
});
const MIN = 60000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const IST = 330 * MIN;

const LIMITS = Object.freeze({
  MAX_DAYS: 14, AHEAD_DAYS: 60, EARLY_MS: 48 * HOUR, EARLY_SHARE: 0.6, HOLD_MS: 2 * HOUR, WEATHER_HOLD_MS: 24 * HOUR,
  KUDOS_PER_DAY: 3, PAUSE_REPORTS: 3, NOSHOW_TTL_MS: 365 * DAY, NOTE_MAX: 200, FEEDBACK_NOTE_MAX: 280, REPORT_NOTE_MAX: 300,
  LEAD_REPORT_MAX: 600, WAITLIST_FACTOR: 3, MAX_PILLION: 10, CAPTAIN_LEVEL: 4, ROAD_RIDER_LEVEL: 2,
});
const ARRANGEMENTS_LINE = 'The operator will share any trip arrangements with you directly.';
const NOTHING_COLLECTED = 'Nothing is collected in CoRoute.';
const TRIP_STATUS = Object.freeze({ DRAFT: 'DRAFT', PUBLISHED: 'PUBLISHED' });
const REQ = Object.freeze({ ASKED: 'ASKED', IN: 'IN', WAITLIST: 'WAITLIST', HOLD: 'HOLD', DECLINED: 'DECLINED', LEFT: 'LEFT', MOVED: 'MOVED', REMOVED: 'REMOVED', CANCELLED: 'CANCELLED' });
const OPEN_REQ = Object.freeze(['ASKED', 'IN', 'WAITLIST', 'HOLD']);
const COST_KINDS = Object.freeze(['fuel', 'food', 'entry', 'tolls', 'stay', 'other']);
const COVER_ARTS = Object.freeze(['hills', 'ghat', 'coast', 'forest', 'city', 'desert', 'heritage']);
/** Fixed kudos tags (about the trip, never a named staff member). */
const TAGS = Object.freeze({
  clear_briefings: 'Clear briefings', well_organised: 'Well organised', steady_pace: 'Steady group pace', good_regroups: 'Good regroups',
  helpful_support: 'Helpful support crew', good_stays: 'Good stays and food',
});
const REPORT_REASONS = Object.freeze({
  FAKE: 'Not a real business', MONEY: 'Asked me for money in chat', UNSAFE: 'Unsafe riding on a trip',
  POSING: 'A community posing as a business, or the other way', PAID_TOUR: 'This is a paid tour run as a community ride', OTHER: 'Something else',
});
const DECLINE_LINES = Object.freeze({
  full: 'Not this time, the departure is full.', conditions: 'Not this time, this trip needs a bit more riding first.',
  next_time: 'Not this time. Hope to see you on another date.',
});
const CANCEL_REASONS = Object.freeze(['weather', 'road_closed', 'few_riders', 'other']);

class TripError extends Error {
  constructor(message, code, status = 422, extra = {}) { super(message); this.name = 'TripError'; this.code = code; this.status = status; Object.assign(this, extra); }
}
const fail = (message, code = 'BAD_REQUEST', status = 422, extra) => { throw new TripError(message, code, status, extra); };

const hex = (n) => crypto.randomBytes(n).toString('hex');
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars
const TRIP_RE = /^ot_[a-f0-9]{16}$/;
const TSLUG_RE = /^[a-z0-9-]{3,60}-[a-f0-9]{6}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;
const isTripId = (v) => typeof v === 'string' && TRIP_RE.test(v);
const isTripSlug = (v) => typeof v === 'string' && TSLUG_RE.test(v);

const ensured = new WeakSet();
async function ensureStore(soda) {
  if (ensured.has(soda)) return;
  await OP.ensureStore(soda);
  for (const c of Object.values(C)) await soda.ensureCollection(c);
  const idx = (coll, name, fields, unique = false) => soda.ensureIndex(coll, { name, unique, fields: fields.map((path) => ({ path })) });
  await idx(C.trips, 'operator_trips_id_ux', ['tripId'], true);
  await idx(C.trips, 'operator_trips_slug_ux', ['slug'], true);
  await idx(C.trips, 'operator_trips_op_ix', ['operatorId']);
  await idx(C.seats, 'operator_seat_counts_ux', ['rideId'], true);
  await idx(C.requests, 'operator_seat_requests_ux', ['reqKey'], true);
  await idx(C.requests, 'operator_seat_requests_ride_ix', ['rideId']);
  await idx(C.requests, 'operator_seat_requests_user_ix', ['userId']);
  await idx(C.requests, 'operator_seat_requests_pillion_ix', ['pillionUserId']); // v3.62 pillion consent: "asked me"
  await idx(C.follows, 'operator_follows_ux', ['followKey'], true);
  await idx(C.follows, 'operator_follows_op_ix', ['operatorId']);
  await idx(C.interest, 'operator_trip_interest_ux', ['interestKey'], true);
  await idx(C.feedback, 'operator_feedback_ux', ['feedbackKey'], true);
  await idx(C.feedback, 'operator_feedback_op_ix', ['operatorId']);
  await idx(C.reports, 'operator_reports_op_ix', ['operatorId']);
  await idx(C.checkins, 'operator_checkins_ux', ['checkinKey'], true);
  await idx(C.checkins, 'operator_checkins_ride_ix', ['rideId']);
  ensured.add(soda);
}

// ------------------------------------------------------------------ text
const clean = (raw, max) => OP.clean(raw, max);
const LINK_RE = /(https?:\/\/|www\.|\b[a-z0-9-]+\.(com|in|net|org|co|io|me|app|link)\b)/i;
/** An amount next to an arranged item: a currency sign / word or a number of 3+ digits ("2,100", "500"). */
const AMOUNT_RE = /(₹|\brs\.?\s*\d|\binr\b|\brupees?\b|\d[\d,.]{2,}|\/-)/i;
/** '' = fine, else the words to show for a free-text value. */
function textProblem(s) {
  if (!s) return '';
  if (TG.hasMoneyAsk(s)) return 'Keep money out of CoRoute: no amounts, payment words or payment ids.';
  if (TG.hasPhoneLike(s) || TG.hasContactHandle(s) || OP.CONTACT_IN_TEXT.test(s)) return 'Leave phone numbers, e-mail addresses and handles out.';
  if (LINK_RE.test(s)) return 'Links to other sites are not allowed on trips.';
  return '';
}
function cleanList(raw, maxItems, maxLen) {
  return (Array.isArray(raw) ? raw : []).map((x) => clean(x, maxLen)).filter(Boolean).slice(0, maxItems);
}
const int = (v, lo, hi, def) => {
  const n = Math.floor(Number(v));
  if (!Number.isFinite(n)) return def;
  return Math.max(lo, Math.min(hi, n));
};

/** Clean trip fields from the console (create, or a partial edit). Throws TripError with `fields`. */
function validateTrip(b = {}, op, { partial = false } = {}) {
  const fields = {};
  const out = {};
  const has = (k) => !partial || b[k] !== undefined;
  const text = (k, max, min = 0, label = 'This field') => {
    if (!has(k)) return;
    out[k] = clean(b[k], max);
    if (out[k].length < min) fields[k] = `${label}: ${min} to ${max} characters.`;
    else { const p = textProblem(out[k]); if (p) fields[k] = p; }
  };
  text('title', 80, 3, 'Trip name');
  text('summary', 300);
  text('startArea', 80);
  text('destinationName', 80);
  text('meetArea', 80);
  text('meetPoint', 160);
  if (has('days')) out.days = int(b.days, 1, LIMITS.MAX_DAYS, 1);
  if (has('distanceKm')) out.distanceKm = int(b.distanceKm, 0, 5000, 0);
  for (const k of ['meetTime', 'briefingTime']) {
    if (!has(k)) continue;
    const v = String(b[k] || '');
    if (v && !TIME_RE.test(v)) fields[k] = 'Use a time like 05:30.';
    else out[k] = v;
  }
  if (has('coverArt')) out.coverArt = COVER_ARTS.includes(b.coverArt) ? b.coverArt : 'hills';
  if (has('planId')) out.planId = /^[A-Za-z0-9_-]{1,40}$/.test(String(b.planId || '')) ? String(b.planId) : '';
  if (has('itinerary')) {
    const days = (Array.isArray(b.itinerary) ? b.itinerary : []).slice(0, LIMITS.MAX_DAYS);
    out.itinerary = days.map((d, i) => ({
      day: i + 1, title: clean(d && d.title, 60),
      items: (Array.isArray(d && d.items) ? d.items : []).slice(0, 12).map((it) => ({ time: TIME_RE.test(String(it && it.time)) ? it.time : '', text: clean(it && it.text, 120) })).filter((it) => it.text),
    }));
    for (const d of out.itinerary) for (const it of [{ text: d.title }, ...d.items]) { const p = textProblem(it.text); if (p) fields.itinerary = p; }
  }
  if (has('arranged')) {
    out.arranged = cleanList(b.arranged, 12, 100);
    for (const s of out.arranged) {
      if (AMOUNT_RE.test(s)) fields.arranged = 'What the operator arranges never carries an amount.';
      else { const p = textProblem(s); if (p) fields.arranged = p; }
    }
  }
  if (has('notArranged')) {
    out.notArranged = cleanList(b.notArranged, 12, 100);
    for (const s of out.notArranged) { const p = AMOUNT_RE.test(s) ? 'Put amounts in your road-cost estimate, not here.' : textProblem(s); if (p) fields.notArranged = p; }
  }
  if (has('arrangedKinds')) out.arrangedKinds = [...new Set((Array.isArray(b.arrangedKinds) ? b.arrangedKinds : []).filter((k) => COST_KINDS.includes(k)))];
  if (has('roadCosts')) {
    out.roadCosts = (Array.isArray(b.roadCosts) ? b.roadCosts : []).slice(0, 6).map((x) => ({
      kind: COST_KINDS.includes(x && x.kind) ? x.kind : 'other', label: clean(x && x.label, 60), amount: int(x && x.amount, 0, 100000, 0), note: clean(x && x.note, 80),
    })).filter((x) => x.label);
    for (const x of out.roadCosts) { const p = textProblem(`${x.label} ${x.note}`) || (AMOUNT_RE.test(`${x.label} ${x.note}`) ? 'Put the number in the amount box only.' : ''); if (p) fields.roadCosts = p; }
  }
  if (has('conditions')) {
    const c = b.conditions || {};
    out.conditions = { minLevel: int(c.minLevel, 1, 6, 1), minCc: int(c.minCc, 0, 2000, 0), gear: c.gear !== false, papers: c.papers !== false, operatorBikes: !!c.operatorBikes, pace: clean(c.pace, 80) };
    const p = textProblem(out.conditions.pace); if (p) fields.conditions = p;
  }
  if (has('faq')) {
    out.faq = (Array.isArray(b.faq) ? b.faq : []).slice(0, 5).map((x) => ({ q: clean(x && x.q, 120), a: clean(x && x.a, 300) })).filter((x) => x.q && x.a);
    for (const x of out.faq) { const p = textProblem(`${x.q} ${x.a}`); if (p) fields.faq = p; }
  }
  if (has('safety')) {
    const s = b.safety || {};
    out.safety = {
      regroups: (Array.isArray(s.regroups) ? s.regroups : []).slice(0, 10).map((x) => ({ name: clean(x && x.name, 60), km: int(x && x.km, 0, 5000, 0) })).filter((x) => x.name),
      weatherNote: clean(s.weatherNote, 200),
    };
    for (const x of [...out.safety.regroups.map((r) => r.name), out.safety.weatherNote]) { const p = textProblem(x); if (p) fields.safety = p; }
  }
  if (has('supportVan')) {
    const v = b.supportVan || {};
    out.supportVan = { on: !!v.on, carriesBags: !!v.on && !!v.carriesBags, note: clean(v.note, 120) };
    const p = textProblem(out.supportVan.note); if (p) fields.supportVan = p;
  }
  if (has('staffKit')) out.staffKit = cleanList(b.staffKit, 20, 60);
  if (has('pillionSeats')) out.pillionSeats = int(b.pillionSeats, 0, LIMITS.MAX_PILLION, 0);
  if (has('earlyJoin')) out.earlyJoin = b.earlyJoin !== false;
  if (has('opensDaysBefore')) out.opensDaysBefore = int(b.opensDaysBefore, 1, LIMITS.AHEAD_DAYS, 14);
  if (has('seats')) {
    const lim = (op && op.limits && op.limits.maxRidersPerRide) || 50;
    const n = Math.floor(Number(b.seats ?? lim));
    if (!Number.isFinite(n) || n < 2) fields.seats = 'At least 2 riders with the lead.';
    else if (n > lim) fields.seats = `Your plan allows up to ${lim} riders per departure.`;
    else out.seats = n;
  }
  if (has('recurrence')) {
    const r = b.recurrence;
    if (!r) out.recurrence = null;
    else {
      const wd = Math.floor(Number(r.weekday));
      if (!(wd >= 0 && wd <= 6) || !DATE_RE.test(String(r.from || '')) || !DATE_RE.test(String(r.until || '')) || String(r.until) < String(r.from)) {
        fields.recurrence = 'Pick a weekday and a from / until date.';
      } else {
        out.recurrence = { weekday: wd, from: String(r.from), until: String(r.until), skip: (Array.isArray(r.skip) ? r.skip : []).filter((d) => DATE_RE.test(String(d))).slice(0, 30) };
      }
    }
  }
  // Own road costs only for what the operator does not arrange.
  const kinds = out.arrangedKinds || (b.__current && b.__current.arrangedKinds) || [];
  for (const x of out.roadCosts || []) if (kinds.includes(x.kind)) fields.roadCosts = 'Road costs are only for things the operator does not arrange.';
  if (Object.keys(fields).length) fail(Object.values(fields)[0], 'INVALID_TRIP', 422, { fields });
  return out;
}

// ------------------------------------------------------------------ time helpers (IST)
const istDate = (ms) => new Date(ms + IST).toISOString().slice(0, 10);
/** Epoch ms of an IST date + 'HH:MM'. */
function istMs(date, time = '06:00') {
  const [h, m] = (TIME_RE.test(time) ? time : '06:00').split(':').map(Number);
  return Date.parse(`${date}T00:00:00Z`) - IST + (h * 60 + m) * MIN;
}
/** Dates of a recurrence between `fromMs` and `toMs` (IST, YYYY-MM-DD). Pure. */
function recurrenceDates(rec, fromMs, toMs) {
  if (!rec) return [];
  const out = [];
  const skip = new Set(rec.skip || []);
  let d = Date.parse(`${rec.from}T00:00:00Z`);
  const end = Math.min(Date.parse(`${rec.until}T00:00:00Z`), Date.parse(`${istDate(toMs)}T00:00:00Z`));
  const start = Date.parse(`${istDate(fromMs)}T00:00:00Z`);
  for (let i = 0; d <= end && i < 400; i++, d += DAY) {
    if (d < start) continue;
    if (new Date(d).getUTCDay() !== rec.weekday) continue;
    const s = new Date(d).toISOString().slice(0, 10);
    if (!skip.has(s)) out.push(s);
  }
  return out;
}

// ------------------------------------------------------------------ trips
function slugOf(title) { return OP.slugOf(title); }
async function getTrip(soda, tripId) {
  if (!isTripId(tripId)) return null;
  await ensureStore(soda);
  return withKey(await soda.findOne(C.trips, { tripId }));
}
async function tripByRef(soda, ref) {
  await ensureStore(soda);
  if (isTripId(ref)) return getTrip(soda, ref);
  if (isTripSlug(ref)) return withKey(await soda.findOne(C.trips, { slug: ref }));
  return null;
}
async function tripsOf(soda, operatorId) {
  await ensureStore(soda);
  return (await soda.query(C.trips, { operatorId }, { limit: 2000 })).map(withKey).sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0));
}
async function publishedTrips(soda) {
  await ensureStore(soda);
  return (await soda.query(C.trips, { status: TRIP_STATUS.PUBLISHED }, { limit: 5000 })).map(withKey);
}
async function saveTrip(soda, trip) {
  const next = { ...strip(trip), updatedAt: Date.now() };
  await soda.replace(C.trips, trip.key, next);
  return { ...next, key: trip.key };
}
const TRIP_DEFAULTS = Object.freeze({
  summary: '', days: 1, startArea: '', destinationName: '', distanceKm: 0, meetArea: '', meetPoint: '', meetTime: '06:00', briefingTime: '',
  coverArt: 'hills', planId: '', itinerary: [], arranged: [], notArranged: [], arrangedKinds: [], roadCosts: [], conditions: { minLevel: 1, minCc: 0, gear: true, papers: true, operatorBikes: false, pace: '' },
  faq: [], safety: { regroups: [], weatherNote: '' }, supportVan: { on: false, carriesBags: false, note: '' }, staffKit: [], pillionSeats: 0,
  earlyJoin: true, opensDaysBefore: 14, recurrence: null,
});
async function createTrip(soda, op, by, fields, now = Date.now()) {
  await ensureStore(soda);
  const trip = {
    ...structuredClone(TRIP_DEFAULTS), ...fields, tripId: `ot_${hex(8)}`, operatorId: op.operatorId, slug: slugOf(fields.title),
    seats: fields.seats || Math.min(16, op.limits.maxRidersPerRide), status: TRIP_STATUS.DRAFT, createdBy: by, createdAt: now, updatedAt: now, publishedAt: 0,
  };
  trip.key = await soda.insert(C.trips, trip);
  return trip;
}
async function duplicateTrip(soda, op, trip, by, now = Date.now()) {
  const { key, tripId, slug, status, publishedAt, createdAt, updatedAt, createdBy, ...rest } = trip; // eslint-disable-line no-unused-vars
  return createTrip(soda, op, by, { ...structuredClone(rest), title: clean(`${trip.title} (copy)`, 80), recurrence: null }, now);
}

/** Whether a trip may be shown to the public (and take new requests). */
function publicState(op, trip) {
  if (!op || !trip) return { ok: false, why: 'NOT_FOUND' };
  if (trip.status !== TRIP_STATUS.PUBLISHED) return { ok: false, why: 'DRAFT' };
  if (OP.effectiveStatus(op) !== OP.STATUS.APPROVED) return { ok: false, why: OP.effectiveStatus(op) };
  if (!op.verified) return { ok: false, why: 'NOT_VERIFIED' };
  if (!OP.PUBLIC_TYPES.includes(op.type)) return { ok: false, why: 'PRIVATE_TYPE' };
  if (op.publicPaused) return { ok: false, why: 'PAUSED' };
  return { ok: true, why: '' };
}
/** The "Before it goes public" checklist of the console. */
function publishChecklist(op, trip, departures = []) {
  const items = [
    { key: 'verified', ok: !!op.verified, label: 'Verified business' },
    { key: 'type', ok: OP.PUBLIC_TYPES.includes(op.type), label: 'A tour operator, rental tours or riding school' },
    { key: 'plan', ok: (trip.itinerary || []).length > 0 || !!trip.planId, label: 'Plan, stays and day stops' },
    { key: 'amounts', ok: !(trip.arranged || []).some((s) => AMOUNT_RE.test(s)), label: 'Arranged items carry no amounts' },
    { key: 'text', ok: true, label: 'Text passed the money-ask filter' },
    { key: 'meetPoint', ok: !!trip.meetPoint, label: 'Exact meet point set; shown only after a seat is confirmed' },
    { key: 'leads', ok: departures.every((d) => d.leadUserId), label: departures.filter((d) => !d.leadUserId).length ? `${departures.filter((d) => !d.leadUserId).length} departures still need a lead` : 'Every departure has a lead', warnOnly: true },
  ];
  return { items, canPublish: items.filter((x) => !x.warnOnly).every((x) => x.ok) };
}

// ------------------------------------------------------------------ departures
async function departuresOf(soda, tripId) {
  await ensureStore(soda);
  return (await soda.query(OP.C.rides, { tripId }, { limit: 2000 })).map(withKey).filter((r) => r.v2).sort((a, b) => a.startsAt - b.startsAt);
}
async function getDeparture(soda, rideId) {
  const r = await OP.getRide(soda, rideId);
  return r && r.v2 ? r : null;
}
function departureDoc(op, trip, date, by, now) {
  const startsAt = istMs(date, trip.meetTime || '06:00');
  return {
    rideId: `or_${hex(8)}`, operatorId: op.operatorId, slug: OP.slugOf(trip.title), title: trip.title, startsAt, month: OP.istMonth(startsAt),
    meetName: trip.meetArea || '', destinationName: trip.destinationName || '', notes: '', maxRiders: trip.seats,
    leadUserId: null, sweeperUserId: null, publicSignup: false, requireApproval: true, signups: [], status: OP.RIDE_STATUS.SCHEDULED,
    groupId: null, createdBy: by, createdAt: now, updatedAt: now, startedAt: 0, endedAt: 0, publishedAt: 0, invited: 0,
    v2: true, tripId: trip.tripId, depDate: date, days: trip.days || 1, pillionSeats: trip.pillionSeats || 0,
    opensAt: startsAt - (trip.opensDaysBefore || 14) * DAY, earlyJoin: trip.earlyJoin !== false,
    backupLeadUserId: null, leadByDay: [], supportUserId: null, mechanicUserId: null,
    cancelReason: '', cancelNote: '', briefingDoneAt: 0, kitDone: {}, leadReport: null, handovers: [],
  };
}
/** Adds a departure on `date` (IST). Refused past 60 days ahead, in the past, twice on one date or over the month limit. */
async function addDeparture(soda, op, trip, date, by, now = Date.now()) {
  if (!DATE_RE.test(String(date || ''))) fail('Pick a date.', 'INVALID_DATE');
  const doc = departureDoc(op, trip, date, by, now);
  if (doc.startsAt < now) fail('That date has passed.', 'INVALID_DATE');
  if (doc.startsAt > now + LIMITS.AHEAD_DAYS * DAY + DAY) fail(`Departures can be set up to ${LIMITS.AHEAD_DAYS} days ahead.`, 'TOO_FAR_AHEAD');
  const existing = await departuresOf(soda, trip.tripId);
  if (existing.some((d) => d.depDate === date && d.status !== OP.RIDE_STATUS.CANCELLED)) fail('This trip already leaves on that date.', 'DUPLICATE_DATE', 409);
  if ((await OP.ridesInMonth(soda, op.operatorId, doc.startsAt)) >= op.limits.maxRidesPerMonth) {
    fail(`Your plan allows ${op.limits.maxRidesPerMonth} departures a month; ${OP.istMonth(doc.startsAt)} is full.`, 'RIDES_PER_MONTH_LIMIT', 409, { limit: op.limits.maxRidesPerMonth });
  }
  doc.key = await soda.insert(OP.C.rides, doc);
  return doc;
}
/** Creates the recurrence's departures in the next 60 days that do not exist yet. Returns { created, skipped }. */
async function materialise(soda, op, trip, by, now = Date.now()) {
  const dates = recurrenceDates(trip.recurrence, now, now + LIMITS.AHEAD_DAYS * DAY);
  const have = new Set((await departuresOf(soda, trip.tripId)).map((d) => d.depDate));
  const created = [];
  const skipped = [];
  for (const date of dates) {
    if (have.has(date)) continue;
    try { created.push(await addDeparture(soda, op, trip, date, by, now)); } catch (e) {
      if (e instanceof TripError) skipped.push({ date, code: e.code }); else throw e;
    }
  }
  return { created, skipped };
}

// ------------------------------------------------------------------ seats (compare-and-replace)
async function seatsOf(soda, rideId) {
  await ensureStore(soda);
  const row = await soda.findOne(C.seats, { rideId });
  return row ? { taken: row.value.taken || 0, pillionTaken: row.value.pillionTaken || 0 } : { taken: 0, pillionTaken: 0 };
}
const riderSeats = (dep) => Math.max(1, (dep.maxRiders || 2) - 1); // the lead rides in one seat
/** Moves the seat counters; adding past the seats (or pillion seats) fails with DEPARTURE_FULL. */
async function moveSeats(soda, dep, delta, pDelta = 0) {
  await ensureStore(soda);
  for (let attempt = 0; attempt < 10; attempt++) {
    const row = await soda.findOne(C.seats, { rideId: dep.rideId });
    const cur = row ? row.value : { rideId: dep.rideId, taken: 0, pillionTaken: 0 };
    const taken = Math.max(0, (cur.taken || 0) + delta);
    const pillionTaken = Math.max(0, (cur.pillionTaken || 0) + pDelta);
    if (delta > 0 && taken > riderSeats(dep)) fail(`This departure is full (${riderSeats(dep)} seats).`, 'DEPARTURE_FULL', 409);
    if (pDelta > 0 && pillionTaken > (dep.pillionSeats || 0)) fail('The pillion seats of this departure are taken.', 'PILLION_FULL', 409);
    const next = { rideId: dep.rideId, taken, pillionTaken, updatedAt: Date.now() };
    if (!row) {
      try { await soda.insert(C.seats, next); return next; } catch (e) { if (e && e.status === 409) continue; throw e; }
    }
    if (await soda.compareAndReplace(C.seats, row.key, row.value, next)) return next;
  }
  fail('Busy, try again.', 'BUSY', 503);
}
const need = (req) => ({ seats: req.pillionUserId ? 2 : 1, pillion: req.pillionUserId ? 1 : 0 });
/**
 * v3.62 pillion consent. The pillion of a request counts for access (trip messages, pushes, roster, check-in, the
 * exact meet point, the live ride) only once they said yes. Older requests without an answer are pending. Pure.
 * Seats (need) still count every named pillion, so the counters stay right for older rows.
 */
const pillionOf = (req) => (req && req.pillionUserId && req.pillionAnswer === 'YES' ? req.pillionUserId : null);
/** The consent fields a move / weather hold carries over. Pure. */
const pillionFieldsOf = (req) => ({ pillionAnswer: req.pillionAnswer || null, pillionAt: req.pillionAt || 0, pillionArea: req.pillionArea || '', pillionSpot: req.pillionSpot || '' });

// ------------------------------------------------------------------ requests
async function requestOf(soda, rideId, userId) {
  await ensureStore(soda);
  return withKey(await soda.findOne(C.requests, { reqKey: `${rideId}|${userId}` }));
}
async function requestsOfRide(soda, rideId) {
  await ensureStore(soda);
  return (await soda.query(C.requests, { rideId }, { limit: 2000 })).map(withKey).sort((a, b) => a.at - b.at);
}
async function requestsOfUser(soda, userId) {
  await ensureStore(soda);
  return (await soda.query(C.requests, { userId }, { limit: 2000 })).map(withKey);
}
async function putRequest(soda, req) {
  const doc = { ...strip(req), updatedAt: Date.now() };
  if (req.key) { await soda.replace(C.requests, req.key, doc); return { ...doc, key: req.key }; }
  try { const key = await soda.insert(C.requests, doc); return { ...doc, key }; } catch (e) {
    if (e && e.status === 409) fail('You already asked for this departure.', 'ALREADY_ASKED', 409);
    throw e;
  }
}

/**
 * Window of a departure for a viewer: OPEN | EARLY (followers / past riders, 48 h before opening) | NOT_OPEN | CLOSED.
 * Pure.
 */
function windowOf(dep, now, { early = false } = {}) {
  if (!dep || dep.status !== OP.RIDE_STATUS.SCHEDULED || now >= dep.startsAt) return 'CLOSED';
  const opens = dep.opensAt || 0;
  if (now >= opens) return 'OPEN';
  if (dep.earlyJoin !== false && early && now >= opens - LIMITS.EARLY_MS) return 'EARLY';
  return 'NOT_OPEN';
}
/** Early seats at most 60 % of the rider seats. Pure. */
const earlyCap = (dep) => Math.floor(riderSeats(dep) * LIMITS.EARLY_SHARE);

async function isFollower(soda, operatorId, userId) {
  await ensureStore(soda);
  return !!(await soda.findOne(C.follows, { followKey: `${operatorId}|${userId}` }));
}
/** A rider who had a seat on an earlier departure of this operator. */
async function isPastRider(soda, operatorId, userId, now = Date.now()) {
  for (const r of await requestsOfUser(soda, userId)) {
    if (r.operatorId !== operatorId || r.status !== REQ.IN) continue;
    if ((r.startsAt || 0) < now) return true;
  }
  return false;
}

/**
 * A rider asks for a seat. body: { bike: 'own'|'operator', bikeName, pillionUserId, gear, papers, note }.
 * Pillion only when the departure has pillion seats. Never takes a seat: staff confirm.
 */
async function ask(soda, { op, trip, dep, userId, body = {}, early = false, now = Date.now() }) {
  const st = publicState(op, trip);
  if (!st.ok) fail('This trip is not taking requests right now.', 'TRIP_PAUSED', 409, { why: st.why });
  const win = windowOf(dep, now, { early });
  if (win === 'CLOSED') fail('Requests for this departure are closed.', 'DEPARTURE_CLOSED', 409);
  if (win === 'NOT_OPEN') fail('This departure is not open yet.', 'NOT_OPEN', 409, { opensAt: dep.opensAt });
  const prev = await requestOf(soda, dep.rideId, userId);
  if (prev && OPEN_REQ.includes(prev.status)) return { req: prev, already: true };
  if (prev && prev.status === REQ.DECLINED) fail('The operator did not confirm a seat on this departure.', 'DECLINED', 403);
  // v3.62 pillion consent: a rider who said yes to ride pillion on this date does not take a seat of their own too.
  if ((await requestsOfRide(soda, dep.rideId)).some((r) => OPEN_REQ.includes(r.status) && pillionOf(r) === userId)) fail('You ride pillion on this date.', 'ALREADY_PILLION', 409);
  const bike = body.bike === 'operator' ? 'operator' : 'own';
  if (bike === 'operator' && !(trip.conditions && trip.conditions.operatorBikes)) fail('This trip does not offer the operator\'s bikes.', 'NO_OPERATOR_BIKES');
  let pillionUserId = null;
  let pillionArea = '';
  let pillionSpot = '';
  if (body.pillionUserId) {
    if (!(dep.pillionSeats > 0)) fail('This departure does not take pillions.', 'NO_PILLION');
    if (body.pillionUserId === userId) fail('Pick another rider as your pillion.', 'BAD_PILLION');
    pillionUserId = String(body.pillionUserId);
    // v3.62 pillion consent: a rider (or a pillion) of this departure already cannot be named again.
    const taken = (await requestsOfRide(soda, dep.rideId)).some((r) => OPEN_REQ.includes(r.status) && r.userId !== userId
      && (r.userId === pillionUserId || (r.pillionUserId === pillionUserId && r.pillionAnswer !== 'NO')));
    if (taken) fail('This friend is already on this departure.', 'PILLION_TAKEN', 409);
    pillionArea = clean(body.pillionArea, 60);
    pillionSpot = clean(body.pillionSpot, 80);
    const pp = textProblem(`${pillionArea} ${pillionSpot}`.trim());
    if (pp) fail(pp, 'TEXT_REFUSED');
  }
  if ((trip.conditions || {}).gear !== false && body.gear !== true) fail('Tick that you have full riding gear.', 'GEAR_TICK');
  if ((trip.conditions || {}).papers !== false && body.papers !== true) fail('Tick that your licence and papers are valid.', 'PAPERS_TICK');
  const note = clean(body.note, LIMITS.NOTE_MAX);
  const p = textProblem(note);
  if (p) fail(p, 'TEXT_REFUSED');
  const req = {
    ...(prev ? { key: prev.key } : {}), reqKey: `${dep.rideId}|${userId}`, rideId: dep.rideId, tripId: trip.tripId, operatorId: op.operatorId, userId,
    startsAt: dep.startsAt, status: REQ.ASKED, bike, bikeName: clean(body.bikeName, 60), pillionUserId, gear: body.gear === true, papers: body.papers === true,
    // v3.62 pillion consent: the named friend says yes (PILLION_ASK / PILLION_ANSWER) before staff can confirm.
    pillionAnswer: pillionUserId ? 'ASKED' : null, pillionAt: pillionUserId ? now : 0, pillionArea, pillionSpot,
    note, early: win === 'EARLY', at: now, decidedAt: 0, holdUntil: 0, holdReason: '', moveTo: null, line: '',
  };
  return { req: await putRequest(soda, req), already: false };
}

async function leave(soda, dep, req, now = Date.now()) {
  if (!OPEN_REQ.includes(req.status)) return { req, freed: false };
  const held = req.status === REQ.IN || req.status === REQ.HOLD;
  if (held) { const n = need(req); await moveSeats(soda, dep, -n.seats, -n.pillion); }
  const next = await putRequest(soda, { ...req, status: REQ.LEFT, decidedAt: now, holdUntil: 0, moveTo: null });
  return { req: next, freed: held };
}

async function joinWaitlist(soda, { op, trip, dep, userId, now = Date.now() }) {
  const st = publicState(op, trip);
  if (!st.ok) fail('This trip is not taking requests right now.', 'TRIP_PAUSED', 409, { why: st.why });
  if (dep.status !== OP.RIDE_STATUS.SCHEDULED) fail('Requests for this departure are closed.', 'DEPARTURE_CLOSED', 409);
  const prev = await requestOf(soda, dep.rideId, userId);
  if (prev && OPEN_REQ.includes(prev.status)) return { req: prev, already: true };
  const waiting = (await requestsOfRide(soda, dep.rideId)).filter((r) => r.status === REQ.WAITLIST).length;
  if (waiting >= riderSeats(dep) * LIMITS.WAITLIST_FACTOR) fail('The waitlist of this departure is full.', 'WAITLIST_FULL', 409);
  const req = {
    ...(prev ? { key: prev.key } : {}), reqKey: `${dep.rideId}|${userId}`, rideId: dep.rideId, tripId: trip.tripId, operatorId: op.operatorId, userId,
    startsAt: dep.startsAt, status: REQ.WAITLIST, bike: 'own', bikeName: '', pillionUserId: null, gear: true, papers: true, note: '', early: false,
    at: now, decidedAt: 0, holdUntil: 0, holdReason: '', moveTo: null, line: '',
  };
  return { req: await putRequest(soda, req), already: false };
}

/**
 * v3.62 pillion consent: confirm and the pillion's answer run one at a time per departure on this node, and each
 * re-reads the request first, so a "no" said while staff confirm is never overwritten by the confirm.
 */
const _rideLocks = new Map();
async function withRideLock(rideId, fn) {
  const prev = _rideLocks.get(rideId) || Promise.resolve();
  let release;
  const mine = new Promise((r) => { release = r; });
  const chain = prev.then(() => mine);
  _rideLocks.set(rideId, chain);
  await prev.catch(() => {});
  try { return await fn(); } finally { release(); if (_rideLocks.get(rideId) === chain) _rideLocks.delete(rideId); }
}
const fresh = async (soda, req) => (req && req.rideId && req.userId ? (await requestOf(soda, req.rideId, req.userId)) || req : req);

/** Staff confirm: takes the seat(s) atomically. Early requests before opening stay within 60 % of the seats. */
async function confirm(soda, dep, reqIn, now = Date.now()) {
  return withRideLock(dep.rideId, async () => {
  const req = await fresh(soda, reqIn);
  if (req.status === REQ.IN) return req;
  if (![REQ.ASKED, REQ.WAITLIST].includes(req.status)) fail('This request is not waiting.', 'NOT_WAITING', 409);
  // v3.62 pillion consent: a named pillion who has not said yes (older requests included) blocks the confirm.
  if (req.pillionUserId && !pillionOf(req)) fail('The pillion has not said yes yet.', 'PILLION_PENDING', 409);
  if (req.early && now < (dep.opensAt || 0)) {
    const earlyIn = (await requestsOfRide(soda, dep.rideId)).filter((r) => r.status === REQ.IN && r.early).length;
    if (earlyIn >= earlyCap(dep)) fail(`Early join is capped at ${earlyCap(dep)} seats (60 %). Confirm after it opens to everyone.`, 'EARLY_CAP', 409);
  }
  const n = need(req);
  await moveSeats(soda, dep, n.seats, n.pillion);
  try {
    return await putRequest(soda, { ...req, status: REQ.IN, decidedAt: now, line: '' });
  } catch (e) { await moveSeats(soda, dep, -n.seats, -n.pillion).catch(() => {}); throw e; }
  });
}
async function decline(soda, req, lineKey, now = Date.now()) {
  if (![REQ.ASKED, REQ.WAITLIST].includes(req.status)) fail('This request is not waiting.', 'NOT_WAITING', 409);
  return putRequest(soda, { ...req, status: REQ.DECLINED, decidedAt: now, line: DECLINE_LINES[lineKey] || DECLINE_LINES.next_time });
}

/** v3.62 pillion consent: the open request of this departure that names `userId` as its pillion (or null). */
async function requestAsPillion(soda, rideId, userId) {
  return (await requestsOfRide(soda, rideId)).find((r) => OPEN_REQ.includes(r.status) && r.pillionUserId === userId) || null;
}
/**
 * v3.62 pillion consent: the named pillion answers. YES (only while asked) makes the pair; NO (any time before the
 * ride) takes the pillion off the request, and a held / confirmed seat gives the pillion seat back.
 * Returns { req, freed } (freed: seats went back).
 */
async function answerPillion(soda, dep, reqIn, yes, now = Date.now()) {
  return withRideLock(dep.rideId, async () => {
  const req = await fresh(soda, reqIn);
  if (!req || !OPEN_REQ.includes(req.status) || !req.pillionUserId) fail('There is no pillion seat waiting for you.', 'NO_PILLION_ASK', 404);
  if (dep.status !== OP.RIDE_STATUS.SCHEDULED) fail('This departure is not waiting to start.', 'DEPARTURE_CLOSED', 409);
  if (yes) {
    if (req.pillionAnswer === 'YES') return { req, freed: false };
    return { req: await putRequest(soda, { ...req, pillionAnswer: 'YES', pillionAt: now }), freed: false };
  }
  const held = req.status === REQ.IN || req.status === REQ.HOLD;
  if (held) await moveSeats(soda, dep, -1, -1);
  const next = await putRequest(soda, { ...req, pillionUserId: null, pillionAnswer: 'NO', pillionAt: now, pillionArea: '', pillionSpot: '' });
  return { req: next, freed: held };
  });
}

/** Holds seat(s) for the first rider waiting (2 h). Returns the held request or null (nobody waiting / no room). */
async function offerNext(soda, dep, now = Date.now(), holdMs = LIMITS.HOLD_MS) {
  const first = (await requestsOfRide(soda, dep.rideId)).find((r) => r.status === REQ.WAITLIST);
  if (!first) return null;
  try { await moveSeats(soda, dep, need(first).seats, need(first).pillion); } catch (e) {
    if (e instanceof TripError && /FULL/.test(e.code)) return null;
    throw e;
  }
  return putRequest(soda, { ...first, status: REQ.HOLD, holdUntil: now + holdMs, holdReason: 'WAITLIST' });
}
/** The rider takes a held seat in time. */
async function take(soda, dep, req, now = Date.now()) {
  if (req.status !== REQ.HOLD) fail('No seat is held for you.', 'NO_HOLD', 409);
  if (req.holdUntil <= now) fail('The hold has run out.', 'HOLD_EXPIRED', 409);
  return putRequest(soda, { ...req, status: REQ.IN, decidedAt: now, holdUntil: 0, holdReason: '' });
}
/** Holds that ran out: seats released, the next rider waiting gets one. Returns the requests that expired. */
async function settleHolds(soda, dep, now = Date.now()) {
  const expired = (await requestsOfRide(soda, dep.rideId)).filter((r) => r.status === REQ.HOLD && r.holdUntil <= now);
  const offered = [];
  for (const r of expired) {
    await moveSeats(soda, dep, -need(r).seats, -need(r).pillion);
    await putRequest(soda, { ...r, status: REQ.LEFT, decidedAt: now, holdUntil: 0, line: 'The held seat ran out.' });
    if (dep.status === OP.RIDE_STATUS.SCHEDULED) { const o = await offerNext(soda, dep, now); if (o) offered.push(o); }
  }
  return { expired, offered };
}

/** Rider asks to move to another departure of the same trip (seat kept until staff confirm). */
async function askMove(soda, from, to, req) {
  if (req.status !== REQ.IN) fail('Only a confirmed seat can be moved.', 'NOT_IN', 409);
  if (!to || to.tripId !== from.tripId || to.rideId === from.rideId || to.status !== OP.RIDE_STATUS.SCHEDULED) fail('Pick another date of this trip.', 'BAD_MOVE');
  return putRequest(soda, { ...req, moveTo: to.rideId });
}
/**
 * Staff confirm a move (or a rider's one-tap move after a weather cancel): seat taken on `to` first (atomic), then
 * released on `from`; the freed seat is offered to the first rider waiting. Returns { req: the new IN request, offered }.
 */
async function doMove(soda, from, to, req, now = Date.now(), { fromCancelled = false } = {}) {
  const n = need(req);
  if (n.pillion && !(to.pillionSeats > 0)) fail('That date does not take pillions.', 'NO_PILLION', 409);
  const prevTo = await requestOf(soda, to.rideId, req.userId);
  if (prevTo && prevTo.status === REQ.IN) fail('You already have a seat on that date.', 'ALREADY_IN', 409);
  // A seat already held for this rider on `to` (weather auto-hold) turns into the seat.
  if (prevTo && prevTo.status === REQ.HOLD) {
    const inReq = await putRequest(soda, { ...prevTo, status: REQ.IN, decidedAt: now, holdUntil: 0, holdReason: '', movedFrom: from.rideId });
    if (!fromCancelled) await moveSeats(soda, from, -n.seats, -n.pillion);
    await putRequest(soda, { ...req, status: fromCancelled ? REQ.CANCELLED : REQ.MOVED, decidedAt: now, moveTo: null, weatherMoveUntil: 0 });
    return { req: inReq, offered: fromCancelled ? null : await offerNext(soda, from, now) };
  }
  await moveSeats(soda, to, n.seats, n.pillion);
  const inReq = await putRequest(soda, {
    ...(prevTo ? { key: prevTo.key } : {}), reqKey: `${to.rideId}|${req.userId}`, rideId: to.rideId, tripId: to.tripId, operatorId: req.operatorId, userId: req.userId,
    startsAt: to.startsAt, status: REQ.IN, bike: req.bike, bikeName: req.bikeName, pillionUserId: req.pillionUserId, ...pillionFieldsOf(req), gear: req.gear, papers: req.papers, note: req.note,
    early: false, at: now, decidedAt: now, holdUntil: 0, holdReason: '', moveTo: null, line: '', movedFrom: from.rideId,
  });
  if (!fromCancelled) await moveSeats(soda, from, -n.seats, -n.pillion);
  await putRequest(soda, { ...req, status: fromCancelled ? REQ.CANCELLED : REQ.MOVED, decidedAt: now, moveTo: null, weatherMoveUntil: 0 });
  return { req: inReq, offered: fromCancelled ? null : await offerNext(soda, from, now) };
}

/**
 * Cancels a departure. Every open request is CANCELLED and told. After a weather cancel each confirmed rider gets a
 * seat HELD for 24 h on the next date of the trip with room (one tap to keep it) and may move to any other date for
 * 24 h. Returns { dep, touched: [userIds], held: [{userId, rideId}] }.
 */
async function cancelDeparture(soda, dep, { reason = 'other', note = '', now = Date.now() } = {}) {
  if (dep.status !== OP.RIDE_STATUS.SCHEDULED) fail('Only a departure that has not started can be cancelled.', 'NOT_SCHEDULED', 409);
  const why = CANCEL_REASONS.includes(reason) ? reason : 'other';
  const cleanNote = clean(note, 160);
  const p = textProblem(cleanNote);
  if (p) fail(p, 'TEXT_REFUSED');
  const saved = await OP.saveRide(soda, { ...dep, status: OP.RIDE_STATUS.CANCELLED, endedAt: now, cancelReason: why, cancelNote: cleanNote });
  const reqs = await requestsOfRide(soda, dep.rideId);
  const others = why === 'weather' ? (await departuresOf(soda, dep.tripId)).filter((d) => d.rideId !== dep.rideId && d.status === OP.RIDE_STATUS.SCHEDULED && d.startsAt > now) : [];
  const touched = [];
  const held = [];
  for (const r of reqs) {
    if (!OPEN_REQ.includes(r.status)) continue;
    touched.push(r.userId);
    // v3.62: a pillion who said yes is told too (they ride on this departure).
    if (pillionOf(r)) touched.push(pillionOf(r));
    const wasIn = r.status === REQ.IN;
    await putRequest(soda, { ...r, status: REQ.CANCELLED, decidedAt: now, holdUntil: 0, weatherMoveUntil: wasIn && why === 'weather' ? now + LIMITS.WEATHER_HOLD_MS : 0, keptStatus: r.status });
    if (!wasIn || why !== 'weather') continue;
    for (const d of others) {
      const prev = await requestOf(soda, d.rideId, r.userId);
      if (prev && OPEN_REQ.includes(prev.status)) break;
      if (r.pillionUserId && !(d.pillionSeats > 0)) continue;
      try { await moveSeats(soda, d, need(r).seats, need(r).pillion); } catch (e) { if (e instanceof TripError) continue; throw e; }
      await putRequest(soda, {
        ...(prev ? { key: prev.key } : {}), reqKey: `${d.rideId}|${r.userId}`, rideId: d.rideId, tripId: d.tripId, operatorId: r.operatorId, userId: r.userId,
        startsAt: d.startsAt, status: REQ.HOLD, bike: r.bike, bikeName: r.bikeName, pillionUserId: r.pillionUserId, ...pillionFieldsOf(r), gear: r.gear, papers: r.papers, note: r.note,
        early: false, at: now, decidedAt: 0, holdUntil: now + LIMITS.WEATHER_HOLD_MS, holdReason: 'WEATHER', moveTo: null, line: '', movedFrom: dep.rideId,
      });
      held.push({ userId: r.userId, rideId: d.rideId });
      break;
    }
  }
  await soda.removeWhere(C.seats, { rideId: dep.rideId }).catch(() => {});
  return { dep: saved, touched, held };
}

// ------------------------------------------------------------------ follows, interest, feedback, reports
async function setFollow(soda, operatorId, userId, on, now = Date.now()) {
  await ensureStore(soda);
  const followKey = `${operatorId}|${userId}`;
  const row = await soda.findOne(C.follows, { followKey });
  if (on && !row) await soda.insert(C.follows, { followKey, operatorId, userId, at: now }).catch((e) => { if (!(e && e.status === 409)) throw e; });
  if (!on && row) await soda.remove(C.follows, row.key);
  return on;
}
async function followersOf(soda, operatorId) {
  await ensureStore(soda);
  return (await soda.query(C.follows, { operatorId }, { limit: 20000 })).map((x) => x.value.userId);
}
async function setInterest(soda, tripId, userId, on, now = Date.now()) {
  await ensureStore(soda);
  const interestKey = `${tripId}|${userId}`;
  const row = await soda.findOne(C.interest, { interestKey });
  if (on && !row) await soda.insert(C.interest, { interestKey, tripId, userId, at: now }).catch((e) => { if (!(e && e.status === 409)) throw e; });
  if (!on && row) await soda.remove(C.interest, row.key);
  return on;
}
async function isInterested(soda, tripId, userId) {
  await ensureStore(soda);
  return !!(await soda.findOne(C.interest, { interestKey: `${tripId}|${userId}` }));
}
async function interestedIn(soda, tripId) {
  await ensureStore(soda);
  return (await soda.query(C.interest, { tripId }, { limit: 20000 })).map((x) => x.value.userId);
}

/**
 * After an ENDED departure a rider who had a seat gives the trip kudos (max 3 a day across trips) and fixed tags,
 * plus an optional private note to the operator. "Something felt unsafe" goes to the CoRoute safety review (report).
 */
async function giveFeedback(soda, { dep, userId, body = {}, now = Date.now() }) {
  await ensureStore(soda);
  if (dep.status !== OP.RIDE_STATUS.ENDED) fail('Feedback opens when the trip has ended.', 'NOT_ENDED', 409);
  const req = await requestOf(soda, dep.rideId, userId);
  if (!req || req.status !== REQ.IN) fail('Only riders who had a seat can give feedback.', 'NOT_A_RIDER', 403);
  const feedbackKey = `${dep.rideId}|${userId}`;
  const prev = withKey(await soda.findOne(C.feedback, { feedbackKey }));
  const kudos = body.kudos === true;
  if (kudos && !(prev && prev.kudos)) {
    const today = (await soda.query(C.feedback, { userId }, { limit: 500 })).filter((x) => x.value.kudos && x.value.at > now - DAY).length;
    if (today >= LIMITS.KUDOS_PER_DAY) fail(`Up to ${LIMITS.KUDOS_PER_DAY} kudos a day.`, 'KUDOS_LIMIT', 429);
  }
  const tags = [...new Set((Array.isArray(body.tags) ? body.tags : []).filter((t) => TAGS[t]))];
  const note = clean(body.note, LIMITS.FEEDBACK_NOTE_MAX);
  const p = textProblem(note);
  if (p) fail(p, 'TEXT_REFUSED');
  const doc = { feedbackKey, rideId: dep.rideId, tripId: dep.tripId, operatorId: dep.operatorId, userId, kudos, tags, note, at: now };
  if (prev) await soda.replace(C.feedback, prev.key, doc); else await soda.insert(C.feedback, doc);
  return doc;
}
async function feedbackOf(soda, operatorId) {
  await ensureStore(soda);
  return (await soda.query(C.feedback, { operatorId }, { limit: 20000 })).map((x) => x.value);
}

/** A report. Three OPEN reports pause the operator's public trips (live rides never pause). Returns { open, paused }. */
async function addReport(soda, { op, userId, reason, note = '', tripId = null, now = Date.now() }) {
  await ensureStore(soda);
  if (!REPORT_REASONS[reason]) fail('Pick a reason.', 'BAD_REASON');
  const cleanNote = clean(note, LIMITS.REPORT_NOTE_MAX);
  const all = (await soda.query(C.reports, { operatorId: op.operatorId }, { limit: 5000 })).map(withKey);
  const mine = all.find((r) => r.userId === userId && r.status === 'OPEN');
  const doc = { reportId: mine ? mine.reportId : `orp_${hex(8)}`, operatorId: op.operatorId, tripId, userId, reason, note: cleanNote, status: 'OPEN', at: now };
  if (mine) await soda.replace(C.reports, mine.key, doc); else await soda.insert(C.reports, doc);
  const open = all.filter((r) => r.status === 'OPEN' && r.userId !== userId).length + 1;
  let paused = !!op.publicPaused;
  if (!paused && open >= LIMITS.PAUSE_REPORTS) {
    await OP.saveOperator(soda, { ...op, publicPaused: true, pausedAt: now, pausedWhy: 'REPORTS' });
    paused = true;
  }
  return { open, paused, report: doc };
}
async function reportsOf(soda, operatorId) {
  await ensureStore(soda);
  return (await soda.query(C.reports, { operatorId }, { limit: 5000 })).map(withKey).sort((a, b) => b.at - a.at);
}
/** Admin closes open reports; the pause lifts when fewer than 3 stay open (unless `keepPaused`). */
async function resolveReports(soda, op, { reportIds = null, by = null, keepPaused = false, now = Date.now() } = {}) {
  let left = 0;
  for (const r of await reportsOf(soda, op.operatorId)) {
    if (r.status !== 'OPEN') continue;
    if (reportIds && !reportIds.includes(r.reportId)) { left++; continue; }
    await soda.replace(C.reports, r.key, { ...strip(r), status: 'CLOSED', closedAt: now, closedBy: by });
  }
  const unpause = !keepPaused && left < LIMITS.PAUSE_REPORTS && op.publicPaused;
  const next = unpause ? await OP.saveOperator(soda, { ...op, publicPaused: false, pausedAt: 0, pausedWhy: '' }) : op;
  return { open: left, paused: !!next.publicPaused };
}

// ------------------------------------------------------------------ check-in
async function checkinsOf(soda, rideId) {
  await ensureStore(soda);
  return (await soda.query(C.checkins, { rideId }, { limit: 2000 })).map((x) => x.value);
}
async function setCheckin(soda, dep, userId, status, by, now = Date.now()) {
  await ensureStore(soda);
  const checkinKey = `${dep.rideId}|${userId}`;
  const row = await soda.findOne(C.checkins, { checkinKey });
  if (status === 'clear') { if (row) await soda.remove(C.checkins, row.key); return null; }
  if (!['here', 'noshow'].includes(status)) fail('Use here or noshow.', 'BAD_STATUS');
  const doc = { checkinKey, rideId: dep.rideId, operatorId: dep.operatorId, userId, status, by, at: now };
  if (row) await soda.replace(C.checkins, row.key, doc); else await soda.insert(C.checkins, doc);
  return doc;
}
/** No-shows of a rider with this operator in the last 12 months (private to the operator). */
async function noShowsOf(soda, operatorId, userId, now = Date.now()) {
  await ensureStore(soda);
  return (await soda.query(C.checkins, { operatorId }, { limit: 20000 })).map((x) => x.value)
    .filter((c) => c.userId === userId && c.status === 'noshow' && c.at > now - LIMITS.NOSHOW_TTL_MS).length;
}

// ------------------------------------------------------------------ crew
/** Days [start, end) a departure keeps its crew busy. */
const busyRange = (d) => [d.startsAt - 2 * HOUR, d.startsAt + Math.max(1, d.days || 1) * DAY - 6 * HOUR];
/** Crew ids of a departure. */
function crewIds(d) {
  return [d.leadUserId, d.backupLeadUserId, d.sweeperUserId, d.supportUserId, d.mechanicUserId, ...((d.leadByDay || []).map((x) => x.userId))].filter(Boolean);
}
/** Departures (other than `dep`) of the operator where `userId` is crew and the times overlap. Pure on the list. */
function clashesOf(userId, dep, all) {
  const [a0, a1] = busyRange(dep);
  return all.filter((d) => d.rideId !== dep.rideId && d.status !== OP.RIDE_STATUS.CANCELLED && d.status !== OP.RIDE_STATUS.ENDED && crewIds(d).includes(userId))
    .filter((d) => { const [b0, b1] = busyRange(d); return a0 < b1 && b0 < a1; });
}
/** Minimum Road cred level of a lead: Road captain (4); the owner can lower it to Road rider (2) for day rides. */
function leadLevelNeeded(op, dep) {
  const lowered = Number(op && op.opSettings && op.opSettings.dayRideLeadLevel) === LIMITS.ROAD_RIDER_LEVEL;
  return lowered && (dep.days || 1) <= 1 ? LIMITS.ROAD_RIDER_LEVEL : LIMITS.CAPTAIN_LEVEL;
}

// ------------------------------------------------------------------ public facts (from CoRoute ride data)
/**
 * Facts for the business page. Only process facts CoRoute measures; never SOS or incident counts.
 * `levels` maps a lead's userId to their Road cred level (missing = unknown).
 */
function pageFacts({ rides, feedback, followers, checkinRides, trips, levels = new Map() }) {
  const ended = rides.filter((r) => r.status === OP.RIDE_STATUS.ENDED);
  const riders = ended.reduce((s, r) => s + ((r.attendance && r.attendance.joined) || r.inCount || 0), 0);
  const kudos = feedback.filter((f) => f.kudos).length;
  const tagCounts = {};
  for (const f of feedback) for (const t of f.tags || []) tagCounts[t] = (tagCounts[t] || 0) + 1;
  const tags = Object.entries(tagCounts).sort((a, b) => b[1] - a[1]).map(([id, count]) => ({ id, label: TAGS[id], count }));
  const leads = [...new Set(ended.map((r) => r.leadUserId).filter(Boolean))];
  const captains = leads.filter((u) => (levels.get(u) || 0) >= LIMITS.CAPTAIN_LEVEL).length;
  const tripById = new Map(trips.map((t) => [t.tripId, t]));
  const multiDay = ended.filter((r) => (r.days || 1) >= 2);
  return {
    tripsRun: ended.length, ridersHosted: riders, kudos, followers,
    tags: tags.slice(0, 6),
    process: [
      { key: 'leadSweeper', label: 'Lead and sweeper on every trip', source: 'From the riding roles in each live ride', have: ended.filter((r) => r.leadUserId && r.sweeperUserId).length, of: ended.length },
      { key: 'captains', label: 'Trip leads are Road captain or higher', source: 'Road cred level, checked by CoRoute', have: captains, of: leads.length },
      { key: 'briefing', label: 'Briefing done before roll-out', source: 'The lead marks it in the app; riders see it', have: ended.filter((r) => r.briefingDoneAt).length, of: ended.length },
      { key: 'van', label: 'Support van on trips of 2+ days', source: 'Set per trip by the operator', have: multiDay.filter((r) => (tripById.get(r.tripId) || {}).supportVan && tripById.get(r.tripId).supportVan.on).length, of: multiDay.length },
      { key: 'checkin', label: 'Check-in at the start and the end', source: 'Attendance from the live ride', have: ended.filter((r) => checkinRides.has(r.rideId)).length, of: ended.length },
    ],
    noSosCounts: 'We never show SOS or incident counts. Pressing SOS is always the right call.',
  };
}

module.exports = {
  C, COLLECTIONS: C, LIMITS, ARRANGEMENTS_LINE, NOTHING_COLLECTED, TRIP_STATUS, REQ, OPEN_REQ, COST_KINDS, COVER_ARTS, TAGS, REPORT_REASONS,
  DECLINE_LINES, CANCEL_REASONS, TripError, ensureStore, textProblem, validateTrip, recurrenceDates, istDate, istMs, getTrip, tripByRef, tripsOf,
  publishedTrips, saveTrip, createTrip, duplicateTrip, publicState, publishChecklist, departuresOf, getDeparture, addDeparture, materialise,
  seatsOf, riderSeats, moveSeats, need, pillionOf, pillionFieldsOf, requestAsPillion, answerPillion, requestOf, requestsOfRide, requestsOfUser, putRequest, windowOf, earlyCap, isFollower, isPastRider, ask, leave,
  joinWaitlist, confirm, decline, offerNext, take, settleHolds, askMove, doMove, cancelDeparture, setFollow, followersOf, setInterest, isInterested,
  interestedIn, giveFeedback, feedbackOf, addReport, reportsOf, resolveReports, checkinsOf, setCheckin, noShowsOf, crewIds, clashesOf, leadLevelNeeded,
  pageFacts, isTripId, isTripSlug, AMOUNT_RE,
};
