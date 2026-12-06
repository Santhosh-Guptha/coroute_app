'use strict';
/**
 * v3.62 club-hosted rides (owner-approved 5 Dec 2026; canvases docs/design/v3.62_redesign/ClubRide_*.dc.html).
 * Pure rules + storage. HTTP, pushes and the linked trip plan live in club_ride_routes.js.
 *
 * A club ride is today's hosted community ride (crews.js `crew_rides`, `crd_` ids, up to 6 months ahead) with a `club`
 * block of new fields (switch `clubRidesV2`, on top of `communityRides`):
 *   cover art, ride kind (together / meetup / destination / long; never commute), meet AREA (`meetName`, everyone) and
 *   the exact meet POINT (`club.meetPoint`, only the host, club managers and riders who are IN), stops, return time,
 *   round trip, audience (members | members_friends | public), seats, approval (ask | auto), waitlist, budget lines
 *   (the host's ESTIMATE of road costs per rider: plain numbers, nothing is collected in CoRoute), conditions (verified
 *   level / km / rides / patches, bike type and engine from the rider's Garage bike, gear and papers ticks), pace from
 *   a fixed list, about, included / not included, day plan (long rides), safety plan (Lead / Sweeper / Middle +
 *   regroups), weather note and questions.
 *
 * Seats: `club.taken` on the ride doc counts riders IN plus a held seat (HOLD, 2 h for the first rider waiting);
 * it only moves by compareAndReplace, so two nodes approving at once never overfill a ride.
 *
 * Sign-ups (`crew_ride_signups`, one per ride and rider):
 *   ASKED -> IN | DECLINED;  WAITLIST -> HOLD (2 h) -> IN (a hold not taken in time is LEFT; the next one waiting
 *   gets the seat);
 *   IN / ASKED / WAITLIST / HOLD -> LEFT (the rider) | REMOVED (the host).
 * Public rides are listed in Explore only after moderation: the club's first public ride waits for a human check in
 * the web admin (review PENDING); later ones are listed at once (OK) after the text filter. Three reports hide a public
 * ride until an admin looks again (HIDDEN).
 *
 * Never conditions: speed, rider score, SOS / crash history, medical details (FORBIDDEN_CONDITION, like club join rules).
 */
const TG = require('./text_guard');
const CR = require('./crews');
const { CLUB_RIDE_LIMITS: L, BIKE_TYPES } = require('./validate');

const COLL = Object.freeze({ signups: 'crew_ride_signups', reports: 'crew_ride_reports' });
const AUDIENCES = Object.freeze(['members', 'members_friends', 'public']);
const KINDS = Object.freeze(['together', 'meetup', 'destination', 'long']);
const APPROVAL = Object.freeze(['ask', 'auto']);
const PACES = Object.freeze(['easy', 'steady', 'long']);
const BUDGET_KINDS = Object.freeze(['fuel', 'stay', 'food', 'entry', 'tolls', 'other']);
const COVER_ARTS = Object.freeze(['club', 'hills', 'ghat', 'coast', 'forest', 'city', 'desert']);
const STATUS = Object.freeze({ ASKED: 'ASKED', IN: 'IN', WAITLIST: 'WAITLIST', HOLD: 'HOLD', DECLINED: 'DECLINED', LEFT: 'LEFT', REMOVED: 'REMOVED' });
const OPEN_STATUSES = Object.freeze(['ASKED', 'IN', 'WAITLIST', 'HOLD']);
const ROLES = Object.freeze(['LEAD', 'SWEEPER', 'MIDDLE']);
/** Fixed lines a host can send with "Not this time" (no free text: a declined rider never sees who decided). */
const DECLINE_LINES = Object.freeze({
  full: 'Not this time, the ride is full.',
  first_timers: 'Not this time, the ride is full of first-timers.',
  conditions: 'Not this time, the ride needs a bit more riding first.',
  next_time: 'Not this time. Hope to see you on the next one.',
});
// v3.62 community rides (owner, 6 Dec 2026): PAID_TOUR "This is a paid tour" (commercial hosts use the operator flow).
const REPORT_REASONS = Object.freeze(['SPAM', 'UNSAFE', 'MONEY', 'PAID_TOUR', 'OTHER']);
const CANCEL_REASONS = Object.freeze(['weather', 'road_closed', 'few_riders', 'host_unwell', 'other']);
/** Review of a public ride: listed in Explore only in OK / APPROVED. */
const REVIEW = Object.freeze({ NONE: 'NONE', PENDING: 'PENDING', OK: 'OK', APPROVED: 'APPROVED', REJECTED: 'REJECTED', HIDDEN: 'HIDDEN' });
const LISTED = new Set([REVIEW.OK, REVIEW.APPROVED]);
const CONDITION_KEYS = Object.freeze(['minLevel', 'minKm', 'minRides', 'badgeIds', 'bikeTypes', 'minCc', 'gearTick', 'papersTick', 'rainTick', 'allowAskAnyway']);
const FORBIDDEN_RE = CR.FORBIDDEN_CONDITION_RE;
/** Fields of the `club` block a request may carry (anything else in the body is ignored, like crews.validateRide). */
const V2_KEYS = Object.freeze(['coverArt', 'rideKind', 'meetPoint', 'destPoint', 'stops', 'endAt', 'roundTrip', 'audience', 'seats', 'approval',
  'waitlist', 'budget', 'conditions', 'pace', 'about', 'included', 'notIncluded', 'dayPlan', 'safety', 'weatherNote', 'faq',
  // v3.62 pillion seats (src/crew_ride_pillions.js): people in all (riders + pillions, at most 2 per bike) and the switch.
  'peopleMax', 'pillionSeats']);

class ClubRideError extends Error {
  constructor(message, code, status = 400, extra = {}) { super(message); this.name = 'ClubRideError'; this.code = code; this.status = status; Object.assign(this, extra); }
}
const fail = (message, code, status = 400, extra = {}) => { throw new ClubRideError(message, code, status, extra); };
const charLen = (s) => Array.from(String(s || '')).length;

// ------------------------------------------------------------------ text
/**
 * Host-written text other riders see. Refused: abusive words (422 TEXT_NOT_ALLOWED), links / e-mails / @handles / UPI
 * ids, phone numbers in any disguise, contact handles and money asks (400 CLUB_RIDE_TEXT with `reason`). Normal
 * numbers pass (times "5:30", "1,000 km", "60 to 80 km"): the phone rule is text_guard's, not a digit count.
 */
function rideText(raw, max, label, { field = null } = {}) {
  if (raw === undefined || raw === null) return '';
  if (typeof raw !== 'string') fail(`${label} must be text.`, 'CLUB_RIDE_TEXT', 400, { reason: 'TEXT', field });
  const v = CR.cleanText(raw);
  if (!v) return '';
  if (charLen(v) > max) fail(`${label} has up to ${max} characters.`, 'CLUB_RIDE_TEXT', 400, { reason: 'TOO_LONG', field });
  if (TG.hasAbuse(v)) fail(`${label}: please change the wording. Some words are not allowed on CoRoute.`, 'TEXT_NOT_ALLOWED', 422, { reason: 'LANGUAGE', field });
  if (/(https?:\/\/|www\.|\.(com|in|net|org|io|me|ly)\b)/i.test(v) || /[^\s@]+@[^\s@]+\.[a-z]{2,}/i.test(v)) {
    fail(`${label} cannot have links or e-mail addresses.`, 'CLUB_RIDE_TEXT', 400, { reason: 'LINK', field });
  }
  if (TG.hasMoneyAsk(v)) fail(`${label} cannot ask for money. Budget is an estimate only; nothing is collected in CoRoute.`, 'CLUB_RIDE_TEXT', 400, { reason: 'MONEY', field });
  if (TG.hasPhoneLike(v)) fail(`${label} cannot have phone numbers.`, 'CLUB_RIDE_TEXT', 400, { reason: 'NUMBER', field });
  if (TG.hasContactHandle(v) || /(^|\s)@\S/.test(v)) fail(`${label} cannot have contact handles.`, 'CLUB_RIDE_TEXT', 400, { reason: 'CONTACT', field });
  return v;
}

const textList = (raw, maxItems, maxLen, label, field) => {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) fail(`${label}: send a list.`, 'CLUB_RIDE_FIELD', 400, { field });
  if (raw.length > maxItems) fail(`${label}: up to ${maxItems} items.`, 'CLUB_RIDE_FIELD', 400, { field });
  return raw.map((x) => rideText(x, maxLen, label, { field })).filter(Boolean);
};

/** {lat, lng, name} or null. Name passes the text rules; (0, 0) and out-of-range points are refused. */
function pointOf(raw, label, field) {
  if (raw === undefined || raw === null) return null;
  if (typeof raw !== 'object' || Array.isArray(raw)) fail(`${label}: send lat and lng.`, 'CLUB_RIDE_FIELD', 400, { field });
  const lat = Number(raw.lat); const lng = Number(raw.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) {
    fail(`${label}: pick the place on the map.`, 'CLUB_RIDE_FIELD', 400, { field });
  }
  return { lat: Math.round(lat * 1e6) / 1e6, lng: Math.round(lng * 1e6) / 1e6, name: rideText(raw.name, L.PLACE_MAX, label, { field }) };
}

const int = (v, lo, hi, label, field) => {
  if (v === undefined || v === null || v === '') return null;
  const n = Number(v);
  if (!Number.isInteger(n) || n < lo || n > hi) fail(`${label} must be a whole number from ${lo} to ${hi}.`, 'CLUB_RIDE_FIELD', 400, { field });
  return n;
};
const oneOf = (v, list, label, field, dflt) => {
  if (v === undefined || v === null || v === '') return dflt;
  if (!list.includes(v)) fail(`${label}: pick one of ${list.join(', ')}.`, 'CLUB_RIDE_FIELD', 400, { field });
  return v;
};
const bool = (v, dflt) => (v === undefined || v === null ? dflt : v === true);

// ------------------------------------------------------------------ conditions
/** Clean ride conditions. Keys outside CONDITION_KEYS are refused; safety / medical / speed / score get their own code. */
function validateConditions(raw, { allowedBadgeIds = null } = {}) {
  if (raw === undefined || raw === null) return {};
  if (typeof raw !== 'object' || Array.isArray(raw)) fail('Send the conditions.', 'BAD_CONDITION', 400);
  for (const k of Object.keys(raw)) {
    if (CONDITION_KEYS.includes(k)) continue;
    if (FORBIDDEN_RE.test(k)) fail('Safety, medical details, speed and the rider score can never be conditions.', 'FORBIDDEN_CONDITION', 400, { key: String(k).slice(0, 40) });
    fail(`Unknown condition: ${String(k).slice(0, 40)}.`, 'BAD_CONDITION', 400, { key: String(k).slice(0, 40) });
  }
  const out = {};
  const minLevel = int(raw.minLevel, 1, 6, 'Rider level', 'minLevel'); if (minLevel > 1) out.minLevel = minLevel;
  const minKm = int(raw.minKm, 0, 500000, 'Verified km', 'minKm'); if (minKm) out.minKm = minKm;
  const minRides = int(raw.minRides, 0, 5000, 'Finished rides', 'minRides'); if (minRides) out.minRides = minRides;
  const minCc = int(raw.minCc, 0, L.MIN_CC_MAX, 'Engine', 'minCc'); if (minCc) out.minCc = minCc;
  if (raw.badgeIds !== undefined && raw.badgeIds !== null) {
    if (!Array.isArray(raw.badgeIds) || raw.badgeIds.length > 5) fail('Pick up to 5 patches.', 'BAD_CONDITION', 400, { key: 'badgeIds' });
    const ids = [...new Set(raw.badgeIds.map(String))];
    if (allowedBadgeIds && ids.some((x) => !allowedBadgeIds.includes(x))) fail('Only Common and Rare patches can be required.', 'BAD_CONDITION', 400, { key: 'badgeIds' });
    if (ids.length) out.badgeIds = ids;
  }
  if (raw.bikeTypes !== undefined && raw.bikeTypes !== null) {
    if (!Array.isArray(raw.bikeTypes) || raw.bikeTypes.length > L.BIKE_TYPES_MAX) fail(`Pick up to ${L.BIKE_TYPES_MAX} bike types.`, 'BAD_CONDITION', 400, { key: 'bikeTypes' });
    const ids = [...new Set(raw.bikeTypes.map(String))];
    const badId = ids.find((x) => !BIKE_TYPES.has(x));
    if (badId) fail(`Unknown bike type: ${badId.slice(0, 20)}.`, 'BAD_CONDITION', 400, { key: 'bikeTypes' });
    if (ids.length) out.bikeTypes = ids;
  }
  for (const k of ['gearTick', 'papersTick', 'rainTick']) if (raw[k] === true) out[k] = true;
  out.allowAskAnyway = raw.allowAskAnyway !== false;
  return out;
}

/**
 * Checks a rider's VERIFIED facts against the conditions. Pure. facts = { level, km, rides, badges:{id:true},
 * bikeType, bikeCc } or null (unknown: every verified row fails closed). ticks = { gear, papers, rain } the rider
 * gives when asking (shown as "You confirm", never as a check CoRoute made).
 * Returns { rows: [{key, kind 'verified'|'bike'|'tick', ok, need, have}], verifiedOk, ticksOk, met, missing:[key] }.
 */
function checkConditions(cond, facts, ticks = {}) {
  const c = cond || {};
  const f = facts || null;
  const rows = [];
  const num = (v) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  const add = (key, kind, ok, need, have) => rows.push({ key, kind, ok: !!ok, need, have });
  if (c.minLevel > 1) add('minLevel', 'verified', f && num(f.level) >= c.minLevel, c.minLevel, f ? num(f.level) : null);
  if (c.minKm > 0) add('minKm', 'verified', f && num(f.km) >= c.minKm, c.minKm, f ? Math.floor(num(f.km)) : null);
  if (c.minRides > 0) add('minRides', 'verified', f && num(f.rides) >= c.minRides, c.minRides, f ? num(f.rides) : null);
  for (const id of c.badgeIds || []) add(`badge:${id}`, 'verified', f && f.badges && !!f.badges[id], 1, f && f.badges && f.badges[id] ? 1 : 0);
  if ((c.bikeTypes || []).length) add('bikeTypes', 'bike', f && c.bikeTypes.includes(f.bikeType), c.bikeTypes, f ? f.bikeType || '' : null);
  if (c.minCc > 0) add('minCc', 'bike', f && num(f.bikeCc) >= c.minCc, c.minCc, f ? num(f.bikeCc) : null);
  const t = ticks && typeof ticks === 'object' ? ticks : {};
  if (c.gearTick) add('gearTick', 'tick', t.gear === true, true, t.gear === true);
  if (c.papersTick) add('papersTick', 'tick', t.papers === true, true, t.papers === true);
  if (c.rainTick) add('rainTick', 'tick', t.rain === true, true, t.rain === true);
  const verifiedOk = rows.filter((r) => r.kind !== 'tick').every((r) => r.ok);
  const ticksOk = rows.filter((r) => r.kind === 'tick').every((r) => r.ok);
  return { rows, verifiedOk, ticksOk, met: verifiedOk && ticksOk, missing: rows.filter((r) => !r.ok && r.kind !== 'tick').map((r) => r.key) };
}

// ------------------------------------------------------------------ budget
/** Clean budget lines [{kind, amount (whole number), note}] (the host's estimate per rider). */
function validateBudget(raw) {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw) || raw.length > L.BUDGET_LINES_MAX) fail(`Budget: up to ${L.BUDGET_LINES_MAX} lines.`, 'CLUB_RIDE_FIELD', 400, { field: 'budget' });
  return raw.map((x) => {
    if (!x || typeof x !== 'object') fail('Budget: each line needs a kind and an amount.', 'CLUB_RIDE_FIELD', 400, { field: 'budget' });
    const kind = oneOf(x.kind, BUDGET_KINDS, 'Budget kind', 'budget', 'other');
    const amount = int(x.amount, 0, L.BUDGET_AMOUNT_MAX, 'Budget amount', 'budget') || 0;
    return { kind, amount, note: rideText(x.note, L.BUDGET_NOTE_MAX, 'Budget note', { field: 'budget' }) };
  });
}
/** Sum of the estimate lines (per rider). */
const budgetTotal = (lines) => (Array.isArray(lines) ? lines.reduce((s, x) => s + (Number.isInteger(x && x.amount) ? x.amount : 0), 0) : 0);

// ------------------------------------------------------------------ the club block
/**
 * Clean `club` block from a create / edit body. `prev` = the stored block (edit: only the keys sent change).
 * `startAt` = the ride's start (endAt must be after it). Throws ClubRideError.
 */
function validateClubBlock(body, { prev = null, startAt = 0, allowedBadgeIds = null } = {}) {
  const b = body && typeof body === 'object' ? body : {};
  const out = prev ? { ...prev } : {
    coverArt: 'club', rideKind: 'together', meetPoint: null, destPoint: null, stops: [], endAt: 0, roundTrip: false, audience: 'members',
    seats: 20, approval: 'ask', waitlist: true, budget: [], conditions: { allowAskAnyway: true }, pace: 'steady', about: '', included: [],
    notIncluded: [], dayPlan: [], safety: { leadId: null, sweeperId: null, middleIds: [], regroups: [] }, weatherNote: '', faq: [], taken: 0,
    pillionSeats: false, peopleMax: 0, pillionsIn: 0,
  };
  const has = (k) => Object.prototype.hasOwnProperty.call(b, k);
  if (has('coverArt')) out.coverArt = oneOf(b.coverArt, COVER_ARTS, 'Cover', 'coverArt', 'club');
  if (has('rideKind')) out.rideKind = oneOf(b.rideKind, KINDS, 'Kind of ride', 'rideKind', 'together');
  if (has('meetPoint')) out.meetPoint = pointOf(b.meetPoint, 'Exact meet point', 'meetPoint');
  if (has('destPoint')) out.destPoint = pointOf(b.destPoint, 'Destination', 'destPoint');
  if (has('stops')) {
    if (b.stops !== null && (!Array.isArray(b.stops) || b.stops.length > L.STOPS_MAX)) fail(`Up to ${L.STOPS_MAX} stops.`, 'CLUB_RIDE_FIELD', 400, { field: 'stops' });
    out.stops = (b.stops || []).map((s) => ({ name: rideText(s && s.name, L.STOP_NAME_MAX, 'Stop', { field: 'stops' }), km: int(s && s.km, 0, 5000, 'Stop km', 'stops') || 0 }))
      .filter((s) => s.name);
  }
  if (has('endAt')) {
    const e = b.endAt === null || b.endAt === 0 ? 0 : Number(b.endAt);
    if (e && (!Number.isFinite(e) || e <= startAt || e > startAt + 14 * 86400000)) fail('Pick a return time after the start, within 14 days.', 'CLUB_RIDE_FIELD', 400, { field: 'endAt' });
    out.endAt = e ? Math.round(e) : 0;
  }
  if (has('roundTrip')) out.roundTrip = bool(b.roundTrip, false);
  if (has('audience')) out.audience = oneOf(b.audience, AUDIENCES, 'Who can come', 'audience', 'members');
  if (has('seats')) out.seats = int(b.seats, L.SEATS_MIN, L.SEATS_MAX, 'Seats', 'seats') || out.seats;
  if (has('approval')) out.approval = oneOf(b.approval, APPROVAL, 'Approval', 'approval', 'ask');
  if (has('waitlist')) out.waitlist = bool(b.waitlist, true);
  if (has('budget')) out.budget = validateBudget(b.budget);
  if (has('conditions')) out.conditions = validateConditions(b.conditions, { allowedBadgeIds });
  if (has('pace')) out.pace = oneOf(b.pace, PACES, 'Pace', 'pace', 'steady');
  if (has('about')) out.about = rideText(b.about, L.ABOUT_MAX, 'Description', { field: 'about' });
  if (has('included')) out.included = textList(b.included, L.INCLUDED_MAX, L.LIST_ITEM_MAX, 'Included', 'included');
  if (has('notIncluded')) out.notIncluded = textList(b.notIncluded, L.NOT_INCLUDED_MAX, L.LIST_ITEM_MAX, 'Not included', 'notIncluded');
  if (has('dayPlan')) {
    if (b.dayPlan !== null && (!Array.isArray(b.dayPlan) || b.dayPlan.length > L.DAYS_MAX)) fail(`Day plan: up to ${L.DAYS_MAX} days.`, 'CLUB_RIDE_FIELD', 400, { field: 'dayPlan' });
    out.dayPlan = (b.dayPlan || []).map((d) => {
      const items = Array.isArray(d && d.items) ? d.items : [];
      if (items.length > L.DAY_ITEMS_MAX) fail(`Day plan: up to ${L.DAY_ITEMS_MAX} lines a day.`, 'CLUB_RIDE_FIELD', 400, { field: 'dayPlan' });
      return {
        day: rideText(d && d.day, L.DAY_LABEL_MAX, 'Day', { field: 'dayPlan' }),
        items: items.map((x) => ({ time: rideText(x && x.time, L.DAY_TIME_MAX, 'Time', { field: 'dayPlan' }), what: rideText(x && x.what, L.DAY_WHAT_MAX, 'Day plan', { field: 'dayPlan' }) })).filter((x) => x.what),
      };
    }).filter((d) => d.items.length);
  }
  if (has('safety')) {
    const s = b.safety && typeof b.safety === 'object' ? b.safety : {};
    const id = (v) => (typeof v === 'string' && /^[A-Za-z0-9_-]{4,64}$/.test(v) ? v : null);
    const middles = Array.isArray(s.middleIds) ? [...new Set(s.middleIds.map(id).filter(Boolean))] : [];
    if (middles.length > L.MIDDLES_MAX) fail(`Up to ${L.MIDDLES_MAX} Middle riders.`, 'CLUB_RIDE_FIELD', 400, { field: 'safety' });
    if (Array.isArray(s.regroups) && s.regroups.length > L.REGROUPS_MAX) fail(`Up to ${L.REGROUPS_MAX} regroup points.`, 'CLUB_RIDE_FIELD', 400, { field: 'safety' });
    // Roles set on the roster (POST .../roster/role) stay when an edit sends only the regroup points.
    const cur = out.safety || {};
    const keep = (k, v) => (Object.prototype.hasOwnProperty.call(s, k) ? v : (cur[k] === undefined ? (k === 'middleIds' ? [] : null) : cur[k]));
    out.safety = {
      leadId: keep('leadId', id(s.leadId)), sweeperId: keep('sweeperId', id(s.sweeperId)), middleIds: keep('middleIds', middles),
      regroups: !Object.prototype.hasOwnProperty.call(s, 'regroups') ? (cur.regroups || []) : (Array.isArray(s.regroups) ? s.regroups : []).map((g) => ({ name: rideText(g && g.name, L.STOP_NAME_MAX, 'Regroup point', { field: 'safety' }), km: int(g && g.km, 0, 5000, 'Regroup km', 'safety') || 0 })).filter((g) => g.name),
    };
  }
  if (has('weatherNote')) out.weatherNote = rideText(b.weatherNote, L.WEATHER_MAX, 'Weather and cancel note', { field: 'weatherNote' });
  if (has('faq')) {
    if (b.faq !== null && (!Array.isArray(b.faq) || b.faq.length > L.FAQ_MAX)) fail(`Up to ${L.FAQ_MAX} questions.`, 'CLUB_RIDE_FIELD', 400, { field: 'faq' });
    out.faq = (b.faq || []).map((x) => ({ q: rideText(x && x.q, L.FAQ_Q_MAX, 'Question', { field: 'faq' }), a: rideText(x && x.a, L.FAQ_A_MAX, 'Answer', { field: 'faq' }) })).filter((x) => x.q && x.a);
  }
  // Kind rules (ride_kind): a destination ride has no shared meet point or stops; the day plan is for long rides.
  if (out.rideKind === 'destination') { out.meetPoint = null; out.stops = []; }
  if (out.rideKind !== 'long') out.dayPlan = [];
  if (out.rideKind === 'meetup' && !out.meetPoint && !prev) fail('A meet-up needs the exact meet point (only riders you let in see it).', 'CLUB_RIDE_FIELD', 400, { field: 'meetPoint' });
  // v3.62 pillion seats: people = bikes + pillions, from the bikes up to 2 per bike (0 = twice the bikes).
  if (has('pillionSeats')) out.pillionSeats = bool(b.pillionSeats, false);
  if (has('peopleMax')) out.peopleMax = int(b.peopleMax, 1, L.SEATS_MAX * 2, 'People in all', 'peopleMax') || 0;
  if (out.peopleMax && (out.peopleMax < out.seats || out.peopleMax > out.seats * 2)) fail(`People in all: from ${out.seats} to ${out.seats * 2} (at most 2 on a bike).`, 'CLUB_RIDE_FIELD', 400, { field: 'peopleMax' });
  const peopleNow = (out.taken || 0) + (out.pillionsIn || 0);
  if (out.pillionSeats && peopleNow > peopleMaxOf(out)) fail(`${peopleNow} people are already in. Keep room for them.`, 'SEATS_TAKEN', 409, { field: 'peopleMax' });
  if (out.seats < (out.taken || 0)) fail(`${out.taken} riders are already in. Keep at least ${out.taken} seats.`, 'SEATS_TAKEN', 409, { field: 'seats' });
  return out;
}
/** v3.62 pillion seats: people allowed in all (riders + pillions). Pillion seats off: the bikes only. */
function peopleMaxOf(club) {
  const c = club || {};
  const seats = Number(c.seats) || 0;
  if (!c.pillionSeats) return seats;
  const pm = Number(c.peopleMax) || 0;
  return pm >= seats ? Math.min(pm, seats * 2) : seats * 2;
}
/** True when the body carries any club-ride (v2) field. */
const hasClubFields = (body) => !!body && typeof body === 'object' && V2_KEYS.some((k) => Object.prototype.hasOwnProperty.call(body, k));

// ------------------------------------------------------------------ who sees, who may ask
/**
 * May this viewer see the ride? rel = { isMember, isManager, friendOfMember, blocked }.
 * members: members only. members_friends: + friends of any member. public: anyone signed in (not blocked) once the
 * review lists it, or before that only members and friends of members (the host sees "Checking your first public ride").
 */
function canSee(ride, rel) {
  const club = ride && ride.club;
  // v3.62 community rides: a member's ride waiting for a crew admin (crewCheck PENDING / CHANGES) is seen by its host
  // and the crew managers only, whatever its audience.
  if (ride && ride.crewCheck && ride.crewCheck.state !== 'OK') return !!rel.isHost || !!rel.isManager;
  if (!club) return !!rel.isMember || !!rel.publicCrew; // a v3.60 ride: today's rule (members; anyone in a public community)
  if (rel.blocked) return !!rel.isMember;
  if (rel.isMember) return true;
  if (club.audience === 'members') return false;
  if (club.audience === 'members_friends') return !!rel.friendOfMember;
  return !!rel.friendOfMember || LISTED.has((ride.review && ride.review.state) || REVIEW.NONE);
}
/** May this viewer ask to join (same as see, but members-only rides need membership and cancelled / past rides close). */
function canAsk(ride, rel, now = Date.now()) {
  if (!ride || ride.status !== 'PLANNED' || ride.startAt <= now) return false;
  return canSee(ride, rel);
}

/** How many may still ask (pending capped at 3x the seats, at least 10, like operator sign-ups). */
const askingCap = (seats) => Math.max(L.ASKING_MIN, (Number(seats) || 0) * L.ASKING_FACTOR);

/**
 * What a rider's "ask" becomes. Pure. Input: { club, check (checkConditions), askAnyway, counts {asked, waitlist} }.
 * Returns { status } or { error: code }. CONDITIONS_NOT_MET: a verified row misses and asking anyway is off (or not
 * chosen); TICKS_NEEDED: the gear / papers ticks were not given; RIDE_FULL / ASKING_FULL / WAITLIST_FULL.
 */
function askOutcome({ club, check, askAnyway = false, counts = {}, wantWaitlist = false }) {
  if (!check.ticksOk) return { error: 'TICKS_NEEDED' };
  const anyway = !check.verifiedOk;
  if (anyway && (!askAnyway || !(club.conditions && club.conditions.allowAskAnyway !== false))) return { error: 'CONDITIONS_NOT_MET' };
  const full = (club.taken || 0) >= club.seats;
  if (full || wantWaitlist) {
    if (!club.waitlist) return { error: 'RIDE_FULL' };
    if ((counts.waitlist || 0) >= L.WAITLIST_MAX) return { error: 'WAITLIST_FULL' };
    if (!full) return { error: 'NOT_FULL' };
    // A rider who does not meet a verified condition never jumps the queue: the host decides when a seat frees.
    return { status: STATUS.WAITLIST };
  }
  if (club.approval === 'auto' && !anyway) return { status: STATUS.IN };
  if ((counts.asked || 0) >= askingCap(club.seats)) return { error: 'ASKING_FULL' };
  return { status: STATUS.ASKED };
}

/** Rider-facing state of a viewer (open | full | waitlist | hold | asked | in | not_met | declined | cancelled | over | host). */
function viewerState({ ride, signup, check, isHost = false, now = Date.now() }) {
  if (ride.status === 'CANCELLED') return 'cancelled';
  if (ride.startAt < now - 6 * 3600000) return 'over';
  if (isHost) return 'host';
  const s = signup && signup.status;
  if (s === STATUS.IN) return 'in';
  if (s === STATUS.ASKED) return 'asked';
  if (s === STATUS.WAITLIST) return 'waitlist';
  if (s === STATUS.HOLD) return 'hold';
  if (s === STATUS.DECLINED) return 'declined';
  if (s === STATUS.REMOVED) return 'declined';
  const club = ride.club || {};
  if (check && !check.verifiedOk) return 'not_met';
  if ((club.taken || 0) >= (club.seats || 0)) return 'full';
  return 'open';
}

// ------------------------------------------------------------------ storage
let ready = new WeakSet();
async function ensureStore(soda) {
  if (ready.has(soda)) return;
  for (const c of Object.values(COLL)) await soda.ensureCollection(c);
  const idx = (coll, name, fields, unique = false) => soda.ensureIndex(coll, { name, unique, fields: fields.map((path) => ({ path })) });
  await idx(COLL.signups, 'crew_ride_signups_ux', ['signupKey'], true);
  await idx(COLL.signups, 'crew_ride_signups_ride_ix', ['rideId']);
  await idx(COLL.signups, 'crew_ride_signups_user_ix', ['userId']);
  await idx(COLL.reports, 'crew_ride_reports_ux', ['reportKey'], true);
  await idx(COLL.reports, 'crew_ride_reports_ride_ix', ['rideId']);
  await idx(COLL.reports, 'crew_ride_reports_user_ix', ['userId']);
  ready.add(soda);
}
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars

async function signupOf(soda, rideId, userId) {
  await ensureStore(soda);
  return withKey(await soda.findOne(COLL.signups, { signupKey: `${rideId}|${userId}` }));
}
async function signupsOf(soda, rideId) {
  await ensureStore(soda);
  return (await soda.query(COLL.signups, { rideId }, { limit: 2000 })).map(withKey).sort((a, b) => (a.at || 0) - (b.at || 0));
}
async function signupsBy(soda, userId) {
  await ensureStore(soda);
  return (await soda.query(COLL.signups, { userId }, { limit: 500 })).map(withKey);
}
async function saveSignup(soda, prev, doc) {
  await ensureStore(soda);
  if (prev) { await soda.replace(COLL.signups, prev.key, strip(doc)); return { ...strip(doc), key: prev.key }; }
  const key = await soda.insert(COLL.signups, strip(doc));
  return { ...strip(doc), key };
}

/** Reloads the ride doc (with key). */
async function freshRide(soda, rideId) {
  return withKey(await soda.findOne(CR.COLLECTIONS.rides, { rideId }));
}

/**
 * Moves the ride's seat count by `delta` (+1 / -1) with compareAndReplace; +1 fails with RIDE_FULL at the limit.
 * Returns the new ride.
 */
async function moveSeats(soda, rideId, delta, now = Date.now()) {
  for (let attempt = 0; attempt < 8; attempt++) {
    const row = await soda.findOne(CR.COLLECTIONS.rides, { rideId });
    if (!row) fail('Ride not found.', 'RIDE_NOT_FOUND', 404);
    const cur = row.value;
    const club = cur.club || {};
    const taken = Math.max(0, (club.taken || 0) + delta);
    if (delta > 0 && taken > (club.seats || 0)) fail('This ride is full.', 'RIDE_FULL', 409);
    if (delta > 0 && club.pillionSeats && taken + (club.pillionsIn || 0) > peopleMaxOf(club)) fail('This ride is full.', 'RIDE_FULL', 409);
    const next = { ...cur, club: { ...club, taken }, updatedAt: now };
    if (await soda.compareAndReplace(CR.COLLECTIONS.rides, row.key, cur, next)) return { ...next, key: row.key };
  }
  fail('Busy, try again.', 'BUSY', 503);
}

/**
 * v3.62 pillion seats: moves the ride's pillion count (people who come without a bike) by `delta` with
 * compareAndReplace; +1 fails with PEOPLE_FULL when bikes + pillions would pass peopleMaxOf, or PILLIONS_OFF.
 */
async function movePillions(soda, rideId, delta, now = Date.now()) {
  for (let attempt = 0; attempt < 8; attempt++) {
    const row = await soda.findOne(CR.COLLECTIONS.rides, { rideId });
    if (!row) fail('Ride not found.', 'RIDE_NOT_FOUND', 404);
    const cur = row.value;
    const club = cur.club || {};
    if (delta > 0 && !club.pillionSeats) fail('This ride has no pillion seats.', 'PILLIONS_OFF', 409);
    const pillionsIn = Math.max(0, (club.pillionsIn || 0) + delta);
    if (delta > 0 && (club.taken || 0) + pillionsIn > peopleMaxOf(club)) fail('This ride is full for people.', 'PEOPLE_FULL', 409);
    const next = { ...cur, club: { ...club, pillionsIn }, updatedAt: now };
    if (await soda.compareAndReplace(CR.COLLECTIONS.rides, row.key, cur, next)) return { ...next, key: row.key };
  }
  fail('Busy, try again.', 'BUSY', 503);
}

/** Writes a patch onto the fresh ride doc (compare-and-replace so a seat move in between is never lost). */
async function patchRide(soda, rideId, fn, now = Date.now()) {
  for (let attempt = 0; attempt < 8; attempt++) {
    const row = await soda.findOne(CR.COLLECTIONS.rides, { rideId });
    if (!row) fail('Ride not found.', 'RIDE_NOT_FOUND', 404);
    const cur = row.value;
    const next = { ...fn(structuredClone(cur)), updatedAt: now };
    if (await soda.compareAndReplace(CR.COLLECTIONS.rides, row.key, cur, next)) return { ...next, key: row.key };
  }
  fail('Busy, try again.', 'BUSY', 503);
}

async function addReport(soda, ride, userId, reason, note, now = Date.now()) {
  await ensureStore(soda);
  const reportKey = `${ride.rideId}|${userId}`;
  const prev = withKey(await soda.findOne(COLL.reports, { reportKey }));
  const doc = { reportKey, rideId: ride.rideId, crewId: ride.crewId, userId, reason, note, at: now };
  if (prev) await soda.replace(COLL.reports, prev.key, doc); else await soda.insert(COLL.reports, doc);
  return (await soda.query(COLL.reports, { rideId: ride.rideId }, { limit: 500 })).length;
}
async function reportsOf(soda, rideId) {
  await ensureStore(soda);
  return (await soda.query(COLL.reports, { rideId }, { limit: 500 })).map(withKey);
}

/** A ride's sign-ups and reports go with it (old rides removed by crews.ridesOf, hosts erased). */
async function forgetRide(soda, rideId) {
  await ensureStore(soda);
  await soda.removeWhere(COLL.signups, { rideId });
  await soda.removeWhere(COLL.reports, { rideId });
  await require('./crew_ride_pillions').forgetRide(soda, rideId); // v3.62 pillion seats of the ride
}
/** Account erase: the rider's sign-ups and reports go. */
async function forgetUser(soda, userId) {
  await ensureStore(soda);
  await soda.removeWhere(COLL.signups, { userId });
  await soda.removeWhere(COLL.reports, { userId });
  await require('./crew_ride_pillions').forgetUser(soda, userId); // v3.62 pillion seats, pairs, kudos, check-ins
}

/** Rounded km between two points (Explore shows "about 40 km away", never the exact point). */
function roughKm(a, b) {
  if (!a || !b) return null;
  const R = 6371; const toR = (d) => (d * Math.PI) / 180;
  const dLat = toR(b.lat - a.lat); const dLng = toR(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(toR(a.lat)) * Math.cos(toR(b.lat)) * Math.sin(dLng / 2) ** 2;
  const km = 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
  return Math.max(5, Math.round(km / 5) * 5);
}

module.exports = {
  COLL, AUDIENCES, KINDS, APPROVAL, PACES, BUDGET_KINDS, COVER_ARTS, STATUS, OPEN_STATUSES, ROLES, DECLINE_LINES, REPORT_REASONS, CANCEL_REASONS,
  REVIEW, LISTED, CONDITION_KEYS, V2_KEYS, LIMITS: L, ClubRideError,
  rideText, validateConditions, checkConditions, validateBudget, budgetTotal, validateClubBlock, hasClubFields, peopleMaxOf, movePillions,
  canSee, canAsk, askingCap, askOutcome, viewerState, roughKm,
  ensureStore, signupOf, signupsOf, signupsBy, saveSignup, freshRide, moveSeats, patchRide, addReport, reportsOf, forgetRide, forgetUser,
  _resetForTests: () => { ready = new WeakSet(); },
};
