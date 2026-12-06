'use strict';
/**
 * v3.62 Upcoming trips (owner, 6 Dec 2026; canvases docs/design/v3.62_redesign/CommunityFeed_*.dc.html boards 4-7).
 * Pure Dart-like rules, no storage: the shared EventCard model, the source registry, filters, and the early join rules.
 *
 * ONE list for every upcoming trip a rider may join: community / club rides (source `community`, built by
 * src/feed_routes.js from crews.js rides with the v3.62 `club` block) and operator trips (source `operator`, supplied by
 * the operators agent through registerEventSource). The app shows them in one list with an "Operator trips" tab.
 *
 * EventCard (what GET /api/events returns in `events`; every field is optional unless marked):
 *   eventId*      stable id ('crd_...' for community rides; the operator agent picks its own prefix)
 *   source*       'community' | 'operator'
 *   title*        trip name (host text, already filtered)
 *   startAt*      ms; endAt ms (0 = same day); days (1 = day ride)
 *   kind          together | meetup | destination | long (operator: its own kinds map onto these)
 *   orgId, orgName, orgPhotoUrl, orgCity     the community / operator (never a rider)
 *   coverArt, coverUrl
 *   meetArea, destName, aboutKm              area only and a rounded distance from the viewer, never a point
 *   seats, left                              null = not limited / unknown
 *   pillionSeatsFree                         number of free pillion seats, null = unknown / not offered
 *   interestedCount, myInterest (bool), myStatus (ASKED | IN | WAITLIST | HOLD | null)
 *   opensAt                                  ms when anyone can ask (0 = open now)
 *   earlyJoin    null | { opensAt, everyoneAt, seats, taken, groups[], phase 'before'|'early'|'everyone', eligible }
 *   state        open | early | soon | full | cancelled
 *   open*        how the app opens it: { type: 'clubRide', crewId, rideId } | { type: 'operatorTrip', ...operator fields }
 *
 * Registry: the operators agent calls, once at start-up,
 *   require('./event_cards').registerEventSource('operator', async ({ viewerId, filter, now }) => [card, ...]);
 * Each card goes through normaliseCard (unknown fields dropped, source forced). A source that throws or takes longer
 * than SOURCE_TIMEOUT_MS is skipped (the list still answers).
 *
 * Early join (owner, 6 Dec 2026): a head start to ASK, never paid; at most 48 h before everyone; at most 60 % of the
 * seats; the host can turn it off; groups: followers, interested riders, past riders of the community, members.
 */

const DAY = 86400000;
const HOUR = 3600000;
const SOURCES = Object.freeze(['community', 'operator']);
const KINDS = Object.freeze(['together', 'meetup', 'destination', 'long']);
const EARLY = Object.freeze({
  WINDOW_MAX_MS: 48 * HOUR,
  SEAT_SHARE_MAX: 0.6,
  GROUPS: Object.freeze(['followers', 'interested', 'past_riders', 'members']),
});
const SOURCE_TIMEOUT_MS = 2500;
const LIST_MAX = 60;

class EventError extends Error {
  constructor(message, code, status = 400, extra = {}) { super(message); this.name = 'EventError'; this.code = code; this.status = status; Object.assign(this, extra); }
}

// ------------------------------------------------------------------ registry
const registry = new Map();
/** Adds (or replaces) a source of event cards. fn({ viewerId, filter, now }) => Promise<EventCard[]>. */
function registerEventSource(name, fn) {
  if (typeof name !== 'string' || !/^[a-z][a-z0-9_]{1,23}$/.test(name)) throw new Error('event source name');
  if (typeof fn !== 'function') throw new Error('event source fn');
  registry.set(name, fn);
}
function unregisterEventSource(name) { registry.delete(name); }
const sourceNames = () => [...registry.keys()];

/** Cards from every registered source; failures and slow sources are skipped. */
async function cardsFromSources({ viewerId, filter = {}, now = Date.now(), skip = [] } = {}) {
  const out = [];
  for (const [name, fn] of registry) {
    if (skip.includes(name)) continue;
    let timer;
    try {
      const list = await Promise.race([
        Promise.resolve().then(() => fn({ viewerId, filter, now })),
        new Promise((resolve) => { timer = setTimeout(() => resolve(null), SOURCE_TIMEOUT_MS); }),
      ]);
      for (const raw of Array.isArray(list) ? list : []) {
        const c = normaliseCard(raw, name === 'operator' ? 'operator' : 'community');
        if (c) out.push(c);
      }
    } catch { /* a broken source never breaks the list */ } finally { clearTimeout(timer); }
  }
  return out;
}

// ------------------------------------------------------------------ model
const str = (v, max) => (typeof v === 'string' ? v.slice(0, max) : '');
const numOrNull = (v) => (Number.isFinite(Number(v)) && v !== null && v !== '' ? Number(v) : null);
const int0 = (v) => (Number.isFinite(Number(v)) ? Math.max(0, Math.round(Number(v))) : 0);

/** Whitelisted EventCard (null when a required field is missing). */
function normaliseCard(raw, source) {
  if (!raw || typeof raw !== 'object') return null;
  const eventId = str(raw.eventId, 64);
  const title = str(raw.title, 120);
  const startAt = Number(raw.startAt);
  if (!eventId || !title || !Number.isFinite(startAt) || startAt <= 0) return null;
  const open = raw.open && typeof raw.open === 'object' ? { ...raw.open } : null;
  if (!open || typeof open.type !== 'string') return null;
  for (const k of Object.keys(open)) if (typeof open[k] !== 'string' && typeof open[k] !== 'number') delete open[k];
  const endAt = int0(raw.endAt);
  const ej = raw.earlyJoin && typeof raw.earlyJoin === 'object' ? {
    opensAt: int0(raw.earlyJoin.opensAt), everyoneAt: int0(raw.earlyJoin.everyoneAt), seats: int0(raw.earlyJoin.seats), taken: int0(raw.earlyJoin.taken),
    groups: Array.isArray(raw.earlyJoin.groups) ? raw.earlyJoin.groups.filter((g) => EARLY.GROUPS.includes(g)) : [],
    phase: ['before', 'early', 'everyone'].includes(raw.earlyJoin.phase) ? raw.earlyJoin.phase : 'everyone', eligible: raw.earlyJoin.eligible === true,
  } : null;
  return {
    eventId, source: SOURCES.includes(source) ? source : 'community', title, startAt: Math.round(startAt), endAt,
    days: Math.max(1, int0(raw.days) || daysOf(startAt, endAt)), kind: KINDS.includes(raw.kind) ? raw.kind : 'together',
    orgId: str(raw.orgId, 64), orgName: str(raw.orgName, 80), orgPhotoUrl: str(raw.orgPhotoUrl, 200) || null, orgCity: str(raw.orgCity, 40) || null,
    coverArt: str(raw.coverArt, 20) || null, coverUrl: str(raw.coverUrl, 200) || null,
    meetArea: str(raw.meetArea, 120), destName: str(raw.destName, 120), aboutKm: numOrNull(raw.aboutKm),
    seats: numOrNull(raw.seats), left: numOrNull(raw.left), pillionSeatsFree: numOrNull(raw.pillionSeatsFree),
    interestedCount: int0(raw.interestedCount), myInterest: raw.myInterest === true, myStatus: typeof raw.myStatus === 'string' ? raw.myStatus.slice(0, 12) : null,
    opensAt: int0(raw.opensAt), earlyJoin: ej, state: ['open', 'early', 'soon', 'full', 'cancelled'].includes(raw.state) ? raw.state : 'open',
    open,
  };
}

/** Calendar days a trip covers (India time): 1 for a day ride. */
function daysOf(startAt, endAt) {
  if (!endAt || endAt <= startAt) return 1;
  const d = (ms) => Math.floor((ms + 5.5 * HOUR) / DAY);
  return Math.max(1, Math.min(14, d(endAt) - d(startAt) + 1));
}

// ------------------------------------------------------------------ early join
/**
 * Clean early join settings for a ride (`ride.earlyJoin`). body = { on, opensAt, everyoneAt, groups, seats, notify }.
 * seatsTotal = the ride's seats. Throws EventError (EARLY_JOIN_FIELD).
 */
function validateEarlyJoin(body, { seatsTotal, startAt, now = Date.now(), prev = null } = {}) {
  const b = body && typeof body === 'object' ? body : {};
  if (b.on === false) return { on: false, updatedAt: now };
  const fail = (m, field) => { throw new EventError(m, 'EARLY_JOIN_FIELD', 400, { field }); };
  const opensAt = Number(b.opensAt); const everyoneAt = Number(b.everyoneAt);
  if (!Number.isFinite(opensAt) || !Number.isFinite(everyoneAt)) fail('Pick when early join opens and when the ride opens to everyone.', 'opensAt');
  if (everyoneAt <= opensAt) fail('"Open to everyone" must be after early join opens.', 'everyoneAt');
  if (everyoneAt - opensAt > EARLY.WINDOW_MAX_MS) fail('Early join can be at most 48 hours before everyone.', 'everyoneAt');
  const alreadyOpen = prev && prev.on && prev.opensAt <= now;
  if (!alreadyOpen && opensAt < now - 5 * 60000) fail('Early join cannot open in the past.', 'opensAt');
  if (startAt && everyoneAt >= startAt) fail('Open the ride to everyone before it starts.', 'everyoneAt');
  const max = maxEarlySeats(seatsTotal);
  if (max < 1) fail('This ride has too few seats for early join.', 'seats');
  const seats = Number(b.seats);
  if (!Number.isInteger(seats) || seats < 1 || seats > max) fail(`Early join seats: 1 to ${max} (at most 60 % of the seats).`, 'seats');
  const groups = Array.isArray(b.groups) ? [...new Set(b.groups.filter((g) => EARLY.GROUPS.includes(g)))] : [];
  if (!groups.length) fail('Pick who can join early.', 'groups');
  return { on: true, opensAt: Math.round(opensAt), everyoneAt: Math.round(everyoneAt), seats, groups, notify: b.notify !== false, updatedAt: now };
}
/** At most 60 % of the seats (rounded down). */
const maxEarlySeats = (seatsTotal) => Math.floor((Number(seatsTotal) || 0) * EARLY.SEAT_SHARE_MAX);

/** 'none' (no early join) | 'before' (nobody asks yet) | 'early' (chosen groups ask) | 'everyone'. */
function earlyPhase(ej, now = Date.now()) {
  if (!ej || !ej.on) return 'none';
  if (now < ej.opensAt) return 'before';
  if (now < ej.everyoneAt) return 'early';
  return 'everyone';
}

/**
 * May this rider ask now? null = yes (the normal ask rules follow), else { status, body } to answer with.
 * eligible = the rider is in one of ej.groups; earlyTaken = open sign-ups made before `everyoneAt`.
 */
function earlyDecision({ ej, now = Date.now(), eligible = false, earlyTaken = 0, whenLabel = (ms) => new Date(ms).toISOString() }) {
  const phase = earlyPhase(ej, now);
  if (phase === 'none' || phase === 'everyone') return null;
  if (phase === 'before') {
    return { status: 409, body: { error: `Asking opens ${whenLabel(eligible ? ej.opensAt : ej.everyoneAt)}.`, code: 'EARLY_JOIN_NOT_OPEN', opensAt: eligible ? ej.opensAt : ej.everyoneAt } };
  }
  if (!eligible) return { status: 403, body: { error: `Early join is for ${groupWords(ej.groups)}. Everyone can ask from ${whenLabel(ej.everyoneAt)}.`, code: 'EARLY_JOIN_ONLY', opensAt: ej.everyoneAt } };
  if (earlyTaken >= ej.seats) return { status: 409, body: { error: `The early join seats are taken. Everyone can ask from ${whenLabel(ej.everyoneAt)}.`, code: 'EARLY_SEATS_FULL', opensAt: ej.everyoneAt } };
  return null;
}
function groupWords(groups) {
  const w = { followers: 'followers', interested: 'interested riders', past_riders: 'past riders', members: 'members' };
  const list = (groups || []).map((g) => w[g]).filter(Boolean);
  if (list.length <= 1) return list[0] || 'some riders';
  return `${list.slice(0, -1).join(', ')} and ${list[list.length - 1]}`;
}

// ------------------------------------------------------------------ filters
/**
 * Clean list filter from a query string. from / to ms (default: now .. +90 days), kind, crewId (orgId), pillion
 * (free pillion seats only), source ('all' | 'community' | 'operator'), km (max distance, with lat / lng).
 */
function parseFilter(q = {}, now = Date.now()) {
  const n = (v) => (v === undefined || v === '' || v === null ? NaN : Number(v));
  const from = Number.isFinite(n(q.from)) ? Math.max(now - 6 * HOUR, n(q.from)) : now;
  const to = Number.isFinite(n(q.to)) ? Math.min(now + 200 * DAY, n(q.to)) : now + 90 * DAY;
  const lat = n(q.lat); const lng = n(q.lng);
  const near = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0) ? { lat, lng } : null;
  const km = Number.isFinite(n(q.km)) ? Math.max(10, Math.min(1000, n(q.km))) : null;
  return {
    from, to, near, km: near ? km : null,
    kind: KINDS.includes(q.kind) ? q.kind : null,
    orgId: typeof q.crewId === 'string' && /^[A-Za-z0-9_-]{4,64}$/.test(q.crewId) ? q.crewId : (typeof q.orgId === 'string' && /^[A-Za-z0-9_-]{4,64}$/.test(q.orgId) ? q.orgId : null),
    pillion: q.pillion === '1' || q.pillion === 'true' || q.pillion === true,
    source: ['community', 'operator'].includes(q.source) ? q.source : 'all',
  };
}

/** Cards that pass the filter, soonest first (cancelled trips last; at most LIST_MAX). */
function filterCards(cards, f) {
  const out = cards.filter((c) => {
    if (c.startAt < f.from || c.startAt > f.to) return false;
    if (f.kind && c.kind !== f.kind) return false;
    if (f.orgId && c.orgId !== f.orgId) return false;
    if (f.pillion && !(Number(c.pillionSeatsFree) > 0)) return false;
    if (f.source !== 'all' && c.source !== f.source) return false;
    if (f.km && (c.aboutKm === null || c.aboutKm === undefined || c.aboutKm > f.km)) return false;
    return true;
  });
  out.sort((a, b) => (a.state === 'cancelled') - (b.state === 'cancelled') || a.startAt - b.startAt);
  return out.slice(0, LIST_MAX);
}

/** State shown on the card. */
function cardState({ cancelled = false, seats = null, left = null, phase = 'none', now = Date.now(), opensAt = 0 }) {
  if (cancelled) return 'cancelled';
  if (phase === 'before' || (opensAt && opensAt > now && phase !== 'early')) return 'soon';
  if (phase === 'early') return 'early';
  if (seats !== null && left !== null && left <= 0) return 'full';
  return 'open';
}

module.exports = {
  SOURCES, KINDS, EARLY, SOURCE_TIMEOUT_MS, LIST_MAX, EventError,
  registerEventSource, unregisterEventSource, sourceNames, cardsFromSources,
  normaliseCard, daysOf, validateEarlyJoin, maxEarlySeats, earlyPhase, earlyDecision, groupWords, parseFilter, filterCards, cardState,
};
