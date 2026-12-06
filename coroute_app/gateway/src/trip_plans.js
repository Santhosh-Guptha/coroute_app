'use strict';
/**
 * v3.64 planned trips (docs/trip_plans_api_v364.md; design canvas "CoRoute Planned Trips").
 *
 * A trip planned for later is a PLAN, not a live ride: two database collections and no room in memory, so a plan
 * made 60 days ahead costs vm1 nothing and never occupies the rider's single live-ride slot (no ACTIVE_TRIP_CONFLICT,
 * no ride lock, no positions, no crash detection). Only Start (host / co-host) creates the live ride through
 * convoys.createConvoy (same join code); riders enter it with join-live (they are told by the TRIP_STARTED push).
 *
 *   trip_plans          { tripId 'TRP-XXXXXXXX', name, status PLANNED|LIVE|ENDED|CANCELLED|NOT_STARTED, scheduledAt
 *                         (0 = draft), start, destination, stops, roundTrip, speedLimitKmh, meetingPoint, hostId,
 *                         hostFirstName, cohostIds, joinCode, riderLimit, groupId (the live ride), note, sent{},
 *                         rsvpPush{lastAt, pending[]}, createdAt, updatedAt, startedAt, endedAt }
 *   trip_plan_members   { memberKey 'tripId|userId', tripId, userId, firstName, rsvp going|maybe|invited|declined,
 *                         role host|cohost|rider, invitedBy, at, headingUntil, lateEtaMin, lateAt,
 *                         prefs{muted, remindEve, remind1h}, sent{}, tripStatus, scheduledAt }  (status and time are
 *                         copied here so "my trips" and the open-plan limit are one indexed query on userId)
 *   trip_push_queue     pushes held back by quiet hours: { userId, type, msg, sendAfter }
 *
 * Who may do what: host / co-host edit, invite, start, cancel, message; members (any answer, invited included) read
 * the detail; a code holder sees a preview (first names only, no positions) and may answer. Positions never appear
 * in any answer: a rider with "Heading to the meeting point" on sends TRIP_POS over the live socket and the going
 * riders get TRIP_HEADING_POS (ws.js), inside the window only.
 *
 * Pushes: channel `trip_plans` (data.channel), tap opens the trip page; reminders are sent at most once per
 * (trip, kind, rider) (ledger in the member doc, written before the send); quiet hours 22:00-05:00 in the rider's
 * time zone (phone profile, else TRIP_PLANS_TZ) except TRIP_REMINDER_HOUR, TRIP_READY and TRIP_STARTED; a muted trip
 * still gets TRIP_STARTED and TRIP_CANCELLED. Texts carry first names and trip names only.
 */
const crypto = require('crypto');
const config = require('./config');
const F = require('./friends');
const CR = require('./crews');
const U = require('./usernames');
const { cleanText } = require('./public_ride');
const { ConvoyError, newJoinCode, sanitizePlace, cleanScheduledAt, speedLimit, firstNameOfUser } = require('./convoys');
const RK = require('./ride_kind'); // v3.57.7 ride kinds

const PLANS = 'trip_plans';
const MEMBERS = 'trip_plan_members';
const QUEUE = 'trip_push_queue';
const MIN = 60000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const TRIP_ID_RE = /^TRP-[A-Z0-9]{8}$/;
const CODE_RE = /^[A-Z0-9]{4,10}$/;
const RSVPS = ['going', 'maybe', 'declined'];
const OPEN_PLANS_MAX = 20;
const MEMBERS_MAX = 120; // invited + answered riders per plan (crew invites included)
const INVITES_PER_REQUEST = 50;
const MAX_STOPS = 20;
const HEADING_BEFORE_MS = 60 * MIN;
const HEADING_FOR_MS = 3 * HOUR;
const RSVP_PUSH_GAP_MS = 10 * MIN;
const LATE_HOST_AFTER_MS = 3 * HOUR;
const NOT_STARTED_AFTER_MS = 24 * HOUR;
const QUIET_FROM = 22;
const QUIET_TO = 5;
const QUIET_EXEMPT = new Set(['TRIP_REMINDER_HOUR', 'TRIP_READY', 'TRIP_STARTED']);
const MUTE_EXEMPT = new Set(['TRIP_STARTED', 'TRIP_CANCELLED']);
// v3.57.7 pre-ride checklist: the host's items (some required); every rider ticks their own copy.
const CHECKLIST_MAX = 40; // v3.62 trip planner: carry list up to 40 items with categories (owner, 6 Dec 2026)
const CHECK_CATEGORIES = ['gear', 'docs', 'medical', 'tools', 'rain', 'pillion', 'other'];
const CHECK_TEXT_MAX = 60;
const CHECK_ID_RE = /^[a-z0-9]{1,12}$/;
const CHECK_AUTO = ['contact', 'medical', ''];
const NUDGE_GAP_MS = 30 * MIN;

/** Cleans a checklist from a request: up to 40 items {id, text, required, auto, category?}; ids stay stable (new ones made). */
function cleanChecklist(list) {
  if (!Array.isArray(list)) return null;
  const out = [];
  const seen = new Set();
  let n = 0;
  for (const raw of list.slice(0, CHECKLIST_MAX * 2)) {
    if (!raw || typeof raw !== 'object') continue;
    const text = String(raw.text || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, CHECK_TEXT_MAX).trim();
    if (text.length < 2) continue;
    if (/https?:|www\.|@|\d{7,}/i.test(text)) continue; // no links, e-mails or phone numbers in a checklist
    let id = CHECK_ID_RE.test(String(raw.id || '')) ? String(raw.id) : '';
    while (!id || seen.has(id)) id = `i${(n++).toString(36)}${crypto.randomBytes(2).toString('hex')}`.slice(0, 12);
    seen.add(id);
    const auto = CHECK_AUTO.includes(raw.auto) ? raw.auto : '';
    const category = CHECK_CATEGORIES.includes(raw.category) ? raw.category : '';
    out.push({ id, text, required: raw.required === true, ...(auto ? { auto } : {}), ...(category ? { category } : {}) });
    if (out.length >= CHECKLIST_MAX) break;
  }
  return out;
}

/** {done, total, requiredOpen:[text]} of one rider's ticks against the plan's checklist. */
function readinessOf(checklist, checks) {
  const items = Array.isArray(checklist) ? checklist : [];
  const c = checks && typeof checks === 'object' ? checks : {};
  const done = items.filter((i) => c[i.id] === true).length;
  return { done, total: items.length, requiredOpen: items.filter((i) => i.required && c[i.id] !== true).map((i) => i.text) };
}

const ACTIONS = Object.freeze({
  TRIP_INVITE: 'going,declined', TRIP_REMINDER_HOUR: '', TRIP_MAYBE_NUDGE: 'going,declined', TRIP_READY: 'start,later10',
  TRIP_LATE_HOST: 'start,new_time,cancel', TRIP_STARTED: 'join,late',
});
const firstName = (n) => firstNameOfUser(n);
const err = (msg, status, code) => new ConvoyError(msg, status, code);

function newTripId() {
  const A = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  let s = '';
  for (let i = 0; i < 8; i++) s += A[crypto.randomInt(A.length)];
  return `TRP-${s}`;
}
const haversineKm = (a, b) => {
  const R = 6371, t = Math.PI / 180;
  const dLat = (b.lat - a.lat) * t, dLng = (b.lng - a.lng) * t;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * t) * Math.cos(b.lat * t) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(x)));
};
/** Straight-line estimate start -> stops -> destination (-> start on a round trip), km with one decimal. */
function distanceKmOf(p) {
  const pts = [p.start, ...(p.stops || []), p.roundTrip ? (p.destination || null) : p.destination].filter((x) => x && Number.isFinite(x.lat));
  if (p.roundTrip && p.start) pts.push(p.start);
  let d = 0;
  for (let i = 1; i < pts.length; i++) d += haversineKm(pts[i - 1], pts[i]);
  return Math.round(d * 10) / 10;
}
function cleanStops(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const s of list.slice(0, MAX_STOPS)) {
    const place = sanitizePlace(s);
    if (!place) continue;
    out.push({ name: String(s.name || place.name || 'Stop').slice(0, 80), lat: place.lat, lng: place.lng, category: String(s.category || 'REST').toUpperCase().slice(0, 16) });
  }
  return out;
}
function placeFrom(v, fallbackName) {
  if (typeof v === 'string') return v.trim() ? { name: v.trim().slice(0, 120) } : null;
  const p = sanitizePlace(v);
  if (p) return p;
  return fallbackName ? { name: String(fallbackName).slice(0, 120) } : null;
}
/** Hour (0-23) in a time zone; a bad zone falls back to the default one. */
function hourIn(ms, tz) {
  const fmt = (zone) => Number(new Intl.DateTimeFormat('en-GB', { timeZone: zone, hour: '2-digit', hour12: false }).format(new Date(ms)));
  try { return fmt(tz) % 24; } catch { return fmt(config.tripPlansDefaultTz) % 24; }
}
function quietAt(ms, tz) { const h = hourIn(ms, tz); return h >= QUIET_FROM || h < QUIET_TO; }
/** Local date parts in a zone. */
function partsIn(ms, tz) {
  const zone = (() => { try { new Intl.DateTimeFormat('en-GB', { timeZone: tz }); return tz; } catch { return config.tripPlansDefaultTz; } })();
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false })
    .formatToParts(new Date(ms)).filter((x) => x.type !== 'literal').map((x) => [x.type, Number(x.value)]));
  return { ...p, hour: p.hour % 24, zone };
}
/** Epoch ms of 20:00 local on the day before `ms` (the evening-before reminder). */
function eveningBefore(ms, tz) {
  const { year, month, day, zone } = partsIn(ms, tz);
  // 20:00 local of (day - 1): find the UTC instant by correcting for the zone offset at that time.
  const guess = Date.UTC(year, month - 1, day - 1, 20, 0);
  const local = partsIn(guess, zone);
  const asUtc = Date.UTC(local.year, local.month - 1, local.day, local.hour, local.minute);
  return guess - (asUtc - guess);
}
function timeLabel(ms, tz) {
  try {
    return new Intl.DateTimeFormat('en-IN', { timeZone: tz || config.tripPlansDefaultTz, weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }).format(new Date(ms));
  } catch { return new Date(ms).toISOString().slice(0, 16).replace('T', ' '); }
}
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars

class TripPlans {
  /**
   * @param {object} o
   * @param {object} o.repo      users and soda
   * @param {object} o.convoys   ConvoyManager (createConvoy / joinByCode / getConvoyMeta via repo)
   * @param {Function} [o.pushOf] () => PushService | null
   * @param {Function} [o.clock]
   */
  constructor({ repo, convoys, pushOf = () => (convoys && convoys.push) || null, clock = Date.now, logger = console } = {}) {
    this.repo = repo; this.soda = repo.soda; this.convoys = convoys; this.pushOf = pushOf; this.clock = clock; this.log = logger;
    this.ready = null;
    this.headingCache = new Map(); // `${tripId}|${userId}` -> {at, ok, to, firstName}
    this.lastPos = new Map(); // userId -> ms (TRIP_POS throttle)
  }

  async ensureStore() {
    if (!this.ready) {
      this.ready = (async () => {
        const s = this.soda;
        for (const c of [PLANS, MEMBERS, QUEUE]) await s.ensureCollection(c);
        const idx = (coll, name, fields, unique = false) => s.ensureIndex(coll, { name, unique, fields: fields.map((path) => ({ path })) });
        await idx(PLANS, 'trip_plans_id_ux', ['tripId'], true);
        await idx(PLANS, 'trip_plans_code_ix', ['joinCode']);
        await idx(PLANS, 'trip_plans_status_time_ix', ['status', 'scheduledAt']);
        await idx(MEMBERS, 'trip_plan_members_key_ux', ['memberKey'], true);
        await idx(MEMBERS, 'trip_plan_members_user_ix', ['userId']);
        await idx(MEMBERS, 'trip_plan_members_trip_ix', ['tripId']);
        await idx(QUEUE, 'trip_push_queue_after_ix', ['sendAfter']);
      })().catch((e) => { this.ready = null; throw e; });
    }
    return this.ready;
  }

  // ------------------------------------------------------------ reads
  async plan(tripId) {
    if (!TRIP_ID_RE.test(String(tripId || ''))) return null;
    await this.ensureStore();
    return withKey(await this.soda.findOne(PLANS, { tripId }));
  }
  async member(tripId, userId) {
    await this.ensureStore();
    return withKey(await this.soda.findOne(MEMBERS, { memberKey: `${tripId}|${userId}` }));
  }
  async members(tripId) {
    await this.ensureStore();
    return (await this.soda.query(MEMBERS, { tripId }, { limit: MEMBERS_MAX + 20 })).map(withKey);
  }
  /** True when a plan that has not started holds this join code (convoys never hands it to another ride). */
  async codeHeld(code) {
    if (!CODE_RE.test(String(code || ''))) return false;
    await this.ensureStore();
    return !!(await this.soda.findOne(PLANS, { joinCode: String(code), status: 'PLANNED' }));
  }
  async byCode(code) {
    const c = String(code || '').trim().toUpperCase();
    if (!CODE_RE.test(c)) return null;
    await this.ensureStore();
    const rows = (await this.soda.query(PLANS, { joinCode: c, status: { $in: ['PLANNED', 'LIVE'] } }, { limit: 5 })).map(withKey);
    return rows.sort((a, b) => b.createdAt - a.createdAt)[0] || null;
  }

  /** LIVE plans whose ride has ended become ENDED (lazy, also run by the job). */
  async _settle(plan) {
    if (!plan || plan.status !== 'LIVE' || !plan.groupId) return plan;
    const meta = await this.repo.getConvoyMeta(plan.groupId).catch(() => null);
    if (meta && meta.tripStatus !== 'ENDED') return plan;
    // v3.62 trip planner: each ride day is its own live ride. When a day's ride ends and a later ride day exists, the
    // trip goes back to PLANNED for that day (new time, reminders again) instead of ending.
    if (plan.currentDay) {
      const f = await this._itineraryOf(plan);
      const IT = require('./itinerary');
      const nd = f ? IT.nextRideDay(f.itinerary, plan.currentDay) : 0;
      const runs = { ...(plan.dayRuns || {}), [plan.currentDay]: { ...((plan.dayRuns || {})[plan.currentDay] || {}), endedAt: this.clock() } };
      if (nd) return this._toDay(plan, nd, f, { dayRuns: runs, groupId: null, currentDay: 0 });
      return this._setStatus(plan, 'ENDED', { endedAt: this.clock(), dayRuns: runs });
    }
    return this._setStatus(plan, 'ENDED', { endedAt: this.clock() });
  }
  /** v3.62 trip planner: the plan waits for ride day `n` (PLANNED, its start time, reminders sent again). */
  async _toDay(plan, n, f, extra = {}) {
    const IT = require('./itinerary');
    const at = IT.dayStartMs(f.itinerary, n, f.tz) || plan.scheduledAt;
    const next = await this._setStatus(plan, 'PLANNED', { ...extra, nextDay: n, scheduledAt: at, sent: {} });
    for (const m of await this.members(plan.tripId)) await this._saveMember(m, { scheduledAt: at, sent: {}, headingUntil: 0 }).catch(() => {});
    return next;
  }
  async _savePlan(plan, patch) {
    const next = { ...strip(plan), ...patch, updatedAt: this.clock() };
    await this.soda.replace(PLANS, plan.key, next);
    return { ...next, key: plan.key };
  }
  async _saveMember(m, patch) {
    const next = { ...strip(m), ...patch };
    await this.soda.replace(MEMBERS, m.key, next);
    return { ...next, key: m.key };
  }
  async _setStatus(plan, status, extra = {}) {
    const next = await this._savePlan(plan, { status, ...extra });
    for (const m of await this.members(plan.tripId)) {
      if (m.tripStatus !== status) await this._saveMember(m, { tripStatus: status, ...(status !== 'PLANNED' ? { headingUntil: 0 } : {}) }).catch(() => {});
    }
    this.headingCache.clear();
    return next;
  }

  counts(members) {
    const c = { going: 0, maybe: 0, invited: 0, declined: 0 };
    for (const m of members) if (c[m.rsvp] !== undefined) c[m.rsvp]++;
    return c;
  }
  _roleOf(plan, userId) {
    if (plan.hostId === userId) return 'host';
    if ((plan.cohostIds || []).includes(userId)) return 'cohost';
    return null;
  }
  isManager(plan, userId) { return !!this._roleOf(plan, userId); }

  summary(plan, me, members) {
    const mine = members.find((m) => m.userId === me) || null;
    const role = this._roleOf(plan, me) || (mine ? (mine.rsvp === 'invited' ? 'invited' : 'rider') : null);
    const canSeeCode = role === 'host' || role === 'cohost' || (mine && mine.rsvp === 'going');
    return {
      tripId: plan.tripId, name: plan.name, status: plan.status, scheduledAt: plan.scheduledAt || null,
      startName: (plan.start && plan.start.name) || '', destinationName: (plan.destination && plan.destination.name) || '',
      distanceKm: plan.distanceKm || 0, roundTrip: !!plan.roundTrip, hostId: plan.hostId, hostFirstName: plan.hostFirstName || '',
      myRole: role, myRsvp: mine ? mine.rsvp : null, counts: this.counts(members), riderLimit: plan.riderLimit || 0,
      joinCode: canSeeCode ? plan.joinCode : null, groupId: plan.status === 'LIVE' ? plan.groupId || null : null,
      updatedAt: plan.updatedAt || plan.createdAt,
      // v3.57.7 ride kinds and the calendar entry's place (meeting point, else destination / start name).
      rideKind: RK.cleanKind(plan.rideKind) || 'together',
      meetingPointName: (plan.meetingPoint && plan.meetingPoint.name) || '',
    };
  }
  detail(plan, me, members) {
    const mine = members.find((m) => m.userId === me) || null;
    const t = this.clock();
    return {
      ...this.summary(plan, me, members),
      meetingPoint: plan.meetingPoint || null, start: plan.start || null, destination: plan.destination || null, stops: plan.stops || [],
      speedLimitKmh: plan.speedLimitKmh || 0, note: plan.note || '',
      polyline: plan.polyline || '', durationS: plan.durationS || 0,
      riders: members.filter((m) => m.rsvp !== 'declined' || m.userId === me).map((m) => ({
        userId: m.userId, firstName: m.firstName, rsvp: m.rsvp, role: m.role,
        heading: plan.status === 'PLANNED' && (m.headingUntil || 0) > t, ...(m.lateEtaMin && t - (m.lateAt || 0) < 6 * HOUR ? { lateEtaMin: m.lateEtaMin } : {}),
        // v3.57.7 checklist progress: the host / co-hosts see every rider's counts, a rider only their own.
        ...((this.isManager(plan, me) || m.userId === me) && (plan.checklist || []).length && m.rsvp !== 'invited'
          ? { ready: readinessOf(plan.checklist, m.checks) } : {}),
      })),
      checklist: plan.checklist || [],
      myChecks: mine && mine.checks && typeof mine.checks === 'object' ? Object.fromEntries(Object.entries(mine.checks).filter(([, v]) => v === true)) : {},
      prefs: { muted: !!(mine && mine.prefs && mine.prefs.muted), remindEve: !(mine && mine.prefs && mine.prefs.remindEve === false), remind1h: !(mine && mine.prefs && mine.prefs.remind1h === false) },
      headingWindowOpen: this._headingWindow(plan, t),
    };
  }
  /** Invite-link preview: no rider ids, at most five first names of going riders, no codes, no positions. */
  preview(plan, me, members) {
    const mine = members.find((m) => m.userId === me) || null;
    const going = members.filter((m) => m.rsvp === 'going');
    return {
      tripId: plan.tripId, name: plan.name, status: plan.status, scheduledAt: plan.scheduledAt || null,
      startName: (plan.start && plan.start.name) || '', destinationName: (plan.destination && plan.destination.name) || '',
      meetingPointName: (plan.meetingPoint && plan.meetingPoint.name) || '', distanceKm: plan.distanceKm || 0, roundTrip: !!plan.roundTrip,
      hostFirstName: plan.hostFirstName || '', speedLimitKmh: plan.speedLimitKmh || 0,
      counts: { going: going.length }, goingFirstNames: going.slice(0, 5).map((m) => m.firstName), riderLimit: plan.riderLimit || 0,
      myRsvp: mine ? mine.rsvp : null, full: this._full(plan, members),
      rideKind: RK.cleanKind(plan.rideKind) || 'together',
    };
  }
  _full(plan, members) { return !!plan.riderLimit && members.filter((m) => m.rsvp === 'going').length >= plan.riderLimit; }

  async listFor(userId, scope = 'upcoming') {
    await this.ensureStore();
    const mine = (await this.soda.query(MEMBERS, { userId }, { limit: 500 })).map(withKey);
    const out = [];
    for (const m of mine) {
      const want = scope === 'past' ? ['ENDED', 'CANCELLED', 'NOT_STARTED', 'LIVE'] : ['PLANNED', 'LIVE'];
      if (!want.includes(m.tripStatus)) continue;
      if (scope !== 'past' && m.rsvp === 'declined') continue;
      if (scope === 'drafts' && (m.scheduledAt || 0) > 0) continue;
      if (scope === 'upcoming' && m.tripStatus === 'PLANNED' && !(m.scheduledAt > 0)) continue;
      let plan = await this.plan(m.tripId);
      if (!plan) continue;
      plan = await this._settle(plan);
      if (scope === 'past' && !['ENDED', 'CANCELLED', 'NOT_STARTED'].includes(plan.status)) continue;
      if (scope !== 'past' && !['PLANNED', 'LIVE'].includes(plan.status)) continue;
      const ms = await this.members(plan.tripId);
      out.push(await this._withChat(this.summary(plan, userId, ms), plan, userId, ms));
    }
    if (scope === 'past') out.sort((a, b) => (b.scheduledAt || b.updatedAt) - (a.scheduledAt || a.updatedAt));
    else out.sort((a, b) => (a.status === 'LIVE' ? -1 : 0) - (b.status === 'LIVE' ? -1 : 0) || (a.scheduledAt || Infinity) - (b.scheduledAt || Infinity) || b.updatedAt - a.updatedAt);
    return out.slice(0, 100);
  }
  async openCount(userId) {
    await this.ensureStore();
    const rows = (await this.soda.query(MEMBERS, { userId, tripStatus: 'PLANNED' }, { limit: 200 })).map(withKey);
    return rows.filter((m) => m.role !== 'rider' || m.rsvp === 'going' || m.rsvp === 'maybe').length;
  }
  async _view(plan, me) {
    plan = await this._settle(plan);
    const members = await this.members(plan.tripId);
    const view = await this._withChat(await this._withPeople(this.detail(plan, me, members), me), plan, me, members);
    return this._withDays(view, plan);
  }
  /**
   * v3.62 trip planner: a plan with a published itinerary carries `days` {count, rideDays, currentDay (live now, 0),
   * nextDay (the day Start begins), ran:[n], ownerKind} so the trip page shows "Start Day N". Never throws.
   */
  async _withDays(view, plan) {
    try {
      const f = await this._itineraryOf(plan);
      if (!f) return view;
      const IT = require('./itinerary');
      const it = f.itinerary;
      view.days = {
        count: it.days.length, rideDays: it.days.filter((d) => d.kind === 'RIDE').length, currentDay: plan.status === 'LIVE' ? plan.currentDay || 0 : 0,
        nextDay: plan.status === 'PLANNED' ? (plan.nextDay || IT.firstRideDay(it)) : 0, ran: Object.keys(plan.dayRuns || {}).map(Number).sort((a, b) => a - b),
        ownerKind: plan.clubRide ? 'club' : 'trip',
      };
    } catch (e) { this.log.warn?.(`[trip-plans] days: ${e.message}`); }
    return view;
  }
  /** The plan's published itinerary through the planner (null without one, or with the tripPlanner switch off). */
  async _itineraryOf(plan) {
    try { const pl = this.plannerOf && this.plannerOf(); return pl ? await pl.forPlan(plan) : null; } catch { return null; }
  }
  /**
   * v3.62 trip planner: the host published the days of a personal trip; the planned time follows the start of the next
   * ride day (only while PLANNED). Reminders start again for the new time.
   */
  async applyItineraryTime(tripId, it, tz) {
    const plan = await this.plan(tripId);
    if (!plan || plan.status !== 'PLANNED' || plan.clubRide) return null;
    const IT = require('./itinerary');
    const n = plan.nextDay || IT.firstRideDay(it);
    const at = n ? IT.dayStartMs(it, n, tz) : 0;
    if (!at || at === plan.scheduledAt) return plan;
    const fresh = await this._savePlan(plan, { scheduledAt: at, sent: {} });
    for (const m of await this.members(tripId)) await this._saveMember(m, { scheduledAt: at, sent: {} }).catch(() => {});
    return fresh;
  }
  /**
   * v3.64 trip chat (src/chat.js): chatId, unread count and whether I may write. Riders who declined have no chat.
   * Never throws (the trip page works without it).
   */
  async _withChat(view, plan, me, members) {
    try {
      const mine = members.find((m) => m.userId === me) || null;
      const manager = this.isManager(plan, me);
      if (!manager && (!mine || mine.rsvp === 'declined')) return view;
      const Ch = require('./chat');
      const chatId = Ch.tripChatIdOf(plan.tripId);
      view.chatId = chatId;
      view.chatUnread = await Ch.unreadIn(this.soda, chatId, me, this.clock()).catch(() => 0);
      view.chatCanSend = ['PLANNED', 'LIVE'].includes(plan.status) && (manager || (mine && (mine.rsvp === 'going' || mine.rsvp === 'maybe')));
    } catch (e) { this.log.warn?.(`[trip-plans] chat info: ${e.message}`); }
    return view;
  }
  /**
   * v3.64 profiles everywhere (src/people.js): each rider of the trip page gets username + picture (blocks either way
   * hide them), and the host a card, so the app can show photos and open profiles. firstName stays for older builds.
   */
  async _withPeople(view, me) {
    try {
      const P = require('./people');
      const ids = [...new Set([view.hostId, ...(view.riders || []).map((x) => x.userId)].filter(Boolean))];
      const cards = await P.peopleByIds(this.repo, ids, { viewerId: me, flagsOf: this.flagsOf || (() => null) });
      view.riders = (view.riders || []).map((x) => {
        const c = cards.get(x.userId);
        return c ? { ...x, username: c.username, avatarUrl: c.avatarUrl, ...(c.unavailable ? { unavailable: true } : {}) } : x;
      });
      const h = cards.get(view.hostId);
      if (h) view.host = h;
    } catch (e) { this.log.warn?.(`[trip-plans] people cards: ${e.message}`); }
    return view;
  }
  async get(tripId, me) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (!this.isManager(plan, me) && !(await this.member(tripId, me))) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    return this._view(plan, me);
  }
  async previewByCode(code, me) {
    const plan = await this.byCode(code);
    if (!plan) throw err('No trip found for that code.', 404, 'TRIP_NOT_FOUND');
    // v3.62 club-hosted rides: a linked plan is only for riders the host let in (the club ride page is the way in).
    if (plan.clubRide && !(await this.member(plan.tripId, me))) throw err('No trip found for that code.', 404, 'TRIP_NOT_FOUND');
    const view = this.preview(plan, me, await this.members(plan.tripId));
    // v3.64: the host's picture and username on the invitation (no user id: the viewer may not be on the trip yet).
    try {
      const P = require('./people');
      const cards = await P.peopleByIds(this.repo, [plan.hostId], { viewerId: me, flagsOf: this.flagsOf || (() => null), withId: false });
      const h = cards.get(plan.hostId);
      if (h) view.host = h;
    } catch { /* the invitation still works without the picture */ }
    return view;
  }

  // ------------------------------------------------------------ create / edit
  async _uniqueCode() {
    for (let i = 0; i < 30; i++) {
      const c = newJoinCode();
      if (await this.repo.joinCodeInUse(c)) continue;
      if (await this.codeHeld(c)) continue;
      return c;
    }
    throw err('Could not make a join code. Try again.', 503, 'CODE_BUSY');
  }

  /** POST /api/convoys with startMode 'later' (new builds). `user` = req.user. */
  async create(user, p = {}) {
    await this.ensureStore();
    const t = this.clock();
    const name = String(p.name || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80).trim();
    if (name.length < 2) throw err('Give the trip a name.', 400, 'NAME_REQUIRED');
    let scheduledAt = 0;
    if (p.scheduledAt !== undefined && p.scheduledAt !== null && p.scheduledAt !== '' && p.scheduledAt !== 0) {
      scheduledAt = cleanScheduledAt(p.scheduledAt, t);
      if (!scheduledAt) throw err('Pick a time from now up to 60 days ahead.', 422, 'BAD_TIME');
    }
    if (await this.openCount(user.userId) >= OPEN_PLANS_MAX) throw err(`You can have up to ${OPEN_PLANS_MAX} open trip plans. Cancel or finish one first.`, 409, 'TOO_MANY_PLANS');
    const access = this.convoys && typeof this.convoys._hostAccess === 'function' && config.paymentsEnabled !== false
      ? await this.convoys._hostAccess(user.userId).catch(() => null) : null;
    if (access && !access.canStartTrip) throw err('Active membership required to create a trip.', 402, 'MEMBERSHIP_EXPIRED');
    const riderLimit = Math.max(1, Math.min(500, Number(access && access.seats) || Number(config.maxConvoyRiders) || 8));
    const rideKind = RK.cleanKind(p.rideKind) || 'together';
    // v3.57.7: a destination ride / commute has no shared start (each rider starts where they are); a meet-up needs a
    // meeting point; a destination ride needs a destination with a position.
    const noStart = rideKind === 'destination' || rideKind === 'commute';
    const start = noStart ? null : placeFrom(p.start, p.startPoint || p.startLocationName);
    let destination = placeFrom(
      p.destination && typeof p.destination === 'object' ? p.destination
        : (Number.isFinite(Number(p.destLat ?? p.destinationLat)) && Number(p.destLat ?? p.destinationLat) !== 0
          ? { lat: Number(p.destLat ?? p.destinationLat), lng: Number(p.destLng ?? p.destinationLng), name: typeof p.destination === 'string' ? p.destination : (p.destinationName || '') }
          : null),
      typeof p.destination === 'string' ? p.destination : p.destinationName);
    if (rideKind === 'destination' && !(destination && Number.isFinite(Number(destination.lat)) && Number(destination.lat) !== 0)) {
      throw err('Pick where everyone meets.', 422, 'DESTINATION_REQUIRED');
    }
    const gathering = !noStart && (p.gathering === true || p.gatherAtStart === true || rideKind === 'meetup');
    const plan = {
      tripId: newTripId(), name, status: 'PLANNED', scheduledAt, start, destination, stops: noStart ? [] : cleanStops(p.stops), rideKind,
      checklist: cleanChecklist(p.checklist) || [],
      roundTrip: !noStart && p.roundTrip === true, speedLimitKmh: speedLimit(p.speedLimitKmh),
      // v3.64: the planner's encoded route line and duration (weather along the route on the trip page). Printable ASCII only.
      polyline: typeof p.polyline === 'string' && p.polyline.length <= 20000 && /^[\x21-\x7e]*$/.test(p.polyline) ? p.polyline : '',
      durationS: Math.max(0, Math.min(7 * 86400, Math.round(Number(p.durationS) || 0))),
      meetingPoint: noStart ? null : (placeFrom(p.meetingPoint) || (gathering ? start : null)),
      gathering,
      hostId: user.userId, hostFirstName: firstName(user.name), cohostIds: [], joinCode: await this._uniqueCode(), riderLimit,
      groupId: null, note: '', sent: {}, rsvpPush: { lastAt: 0, pending: [] }, createdAt: t, updatedAt: t, startedAt: 0, endedAt: 0,
    };
    if (!destination && plan.roundTrip && start) destination = null;
    plan.distanceKm = distanceKmOf(plan);
    const key = await this.soda.insert(PLANS, plan);
    await this.soda.insert(MEMBERS, this._memberDoc(plan, user, { rsvp: 'going', role: 'host', invitedBy: '' }));
    this._audit('TRIP_PLAN_CREATED', user.userId, plan.tripId);
    const stored = { ...plan, key };
    return this.summary(stored, user.userId, await this.members(plan.tripId));
  }
  _memberDoc(plan, user, { rsvp, role, invitedBy }) {
    return {
      memberKey: `${plan.tripId}|${user.userId}`, tripId: plan.tripId, userId: user.userId, firstName: firstName(user.name),
      rsvp, role, invitedBy: invitedBy || '', at: this.clock(), headingUntil: 0, lateEtaMin: 0, lateAt: 0,
      prefs: { muted: false, remindEve: true, remind1h: true }, sent: {}, tripStatus: plan.status, scheduledAt: plan.scheduledAt || 0,
    };
  }
  // ------------------------------------------------------------ v3.62 club-hosted rides (src/club_ride_routes.js)
  /**
   * One plan per club ride, made when the ride is inside the plan window (60 days) and has a rider who is in, so the
   * checklist, trip chat, calendar and Start work for the riders the host let in. Unlike create(): no open-plan cap and
   * no membership check for the host (hosting is checked when the club ride is made), the seats are the ride's, and
   * nobody joins it by code (rsvp / previewByCode refuse non-members). `link` = { crewId, rideId }. null when the start
   * is outside the window.
   */
  async createLinked(host, ride, link) {
    await this.ensureStore();
    const t = this.clock();
    const scheduledAt = cleanScheduledAt(ride.startAt, t);
    if (!scheduledAt) return null;
    const club = ride.club || {};
    const rideKind = RK.cleanKind(club.rideKind) || 'together';
    const noStart = rideKind === 'destination';
    const start = noStart ? null : (placeFrom(club.meetPoint, ride.meetName) || null);
    const destination = club.destPoint ? placeFrom(club.destPoint, ride.destName) : (ride.destName ? { name: String(ride.destName).slice(0, 120) } : null);
    const checklist = cleanChecklist([
      { id: 'contact', text: 'Emergency contact checked', required: true, auto: 'contact' },
      { id: 'medical', text: 'Medical ID filled in', required: false, auto: 'medical' },
      ...((club.conditions || {}).gearTick ? [{ id: 'gear', text: 'Full riding gear', required: true }] : []),
      ...((club.conditions || {}).papersTick ? [{ id: 'papers', text: 'Licence, RC, insurance, PUC', required: true }] : []),
      ...((club.conditions || {}).rainTick ? [{ id: 'rain', text: 'Rain gear packed', required: false }] : []),
    ]) || [];
    const plan = {
      tripId: newTripId(), name: String(ride.title || 'Club ride').slice(0, 80), status: 'PLANNED', scheduledAt, start, destination,
      stops: [], rideKind, checklist, roundTrip: !!club.roundTrip && !noStart, speedLimitKmh: 0, polyline: '', durationS: 0,
      meetingPoint: noStart ? null : start, gathering: !noStart, hostId: host.userId, hostFirstName: firstName(host.name), cohostIds: [],
      joinCode: await this._uniqueCode(), riderLimit: Math.max(2, Math.min(500, (Number(club.seats) || 1) + 1)),
      groupId: null, note: '', sent: {}, rsvpPush: { lastAt: 0, pending: [] }, createdAt: t, updatedAt: t, startedAt: 0, endedAt: 0,
      clubRide: { crewId: String(link.crewId), rideId: String(link.rideId) },
    };
    plan.distanceKm = distanceKmOf(plan);
    const key = await this.soda.insert(PLANS, plan);
    try { await this.soda.insert(MEMBERS, this._memberDoc(plan, host, { rsvp: 'going', role: 'host', invitedBy: '' })); } catch { /* raced */ }
    this._audit('TRIP_PLAN_LINKED', host.userId, plan.tripId);
    return { ...plan, key };
  }
  /** A rider the club host let in (going) or who left / was removed (declined). No push: the club ride sends its own. */
  async linkMember(tripId, user, going) {
    const plan = await this.plan(tripId);
    if (!plan || !plan.clubRide || !['PLANNED', 'LIVE'].includes(plan.status)) return null;
    const m = await this.member(tripId, user.userId);
    if (m && m.role === 'host') return m;
    const rsvp = going ? 'going' : 'declined';
    if (m) return m.rsvp === rsvp ? m : this._saveMember(m, { rsvp, at: this.clock(), ...(going ? {} : { headingUntil: 0 }) });
    if (!going) return null;
    try { await this.soda.insert(MEMBERS, this._memberDoc(plan, user, { rsvp: 'going', role: 'rider', invitedBy: plan.hostId })); } catch { /* raced */ }
    this.headingCache.clear();
    return this.member(tripId, user.userId);
  }
  /** The club ride changed (name, start time, meet point): the linked plan follows. No push. */
  async syncLinked(tripId, ride) {
    const plan = await this.plan(tripId);
    if (!plan || !plan.clubRide || plan.status !== 'PLANNED') return null;
    const club = ride.club || {};
    const t = this.clock();
    const scheduledAt = cleanScheduledAt(ride.startAt, t) || plan.scheduledAt;
    const noStart = (RK.cleanKind(club.rideKind) || 'together') === 'destination';
    const start = noStart ? null : (placeFrom(club.meetPoint, ride.meetName) || plan.start);
    const next = await this._savePlan(plan, { name: String(ride.title || plan.name).slice(0, 80), scheduledAt, start, meetingPoint: noStart ? null : start, riderLimit: Math.max(2, Math.min(500, (Number(club.seats) || 1) + 1)) });
    if (scheduledAt !== plan.scheduledAt) for (const m of await this.members(tripId)) await this._saveMember(m, { scheduledAt });
    return next;
  }
  /** The club ride was cancelled: the linked plan is cancelled without a second push (CLUB_RIDE_CANCELLED went). */
  async cancelLinked(tripId, note = '') {
    const plan = await this.plan(tripId);
    if (!plan || !plan.clubRide || !['PLANNED'].includes(plan.status)) return null;
    const c = cleanText(String(note || ''), 140);
    return this._setStatus(plan, 'CANCELLED', { note: c.ok ? c.text : '', endedAt: this.clock() });
  }

  /** A pseudo-snapshot for the POST /api/convoys answer of a plan (no room: the app goes to Trip planned). */
  convoyAnswer(summary) {
    return {
      groupId: summary.tripId, tripId: summary.tripId, name: summary.name, joinCode: summary.joinCode, tripStatus: 'PLANNING',
      plan: true, scheduledAt: summary.scheduledAt || 0, riders: [], trip: summary,
    };
  }

  async _managed(tripId, me, { statuses = ['PLANNED'] } = {}) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (!this.isManager(plan, me)) {
      if (await this.member(tripId, me)) throw err('Only the host can do this.', 403, 'NOT_HOST');
      throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    }
    if (!statuses.includes(plan.status)) throw err(plan.status === 'LIVE' ? 'The ride has already started.' : 'This trip is over.', 409, plan.status === 'LIVE' ? 'ALREADY_STARTED' : 'TRIP_OVER');
    return plan;
  }

  async update(tripId, user, p = {}) {
    let plan = await this._managed(tripId, user.userId);
    const t = this.clock();
    const patch = {};
    const changed = [];
    if (p.name !== undefined) {
      const name = String(p.name || '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80).trim();
      if (name.length < 2) throw err('Give the trip a name.', 400, 'NAME_REQUIRED');
      patch.name = name;
    }
    if (p.scheduledAt !== undefined) {
      const v = p.scheduledAt === null || p.scheduledAt === 0 ? 0 : cleanScheduledAt(p.scheduledAt, t);
      if (p.scheduledAt !== null && p.scheduledAt !== 0 && !v) throw err('Pick a time from now up to 60 days ahead.', 422, 'BAD_TIME');
      if (v !== (plan.scheduledAt || 0)) { patch.scheduledAt = v; patch.sent = {}; changed.push('time'); }
    }
    if (p.meetingPoint !== undefined) {
      const mp = p.meetingPoint;
      if (mp && typeof mp === 'object' && (Math.abs(Number(mp.lat)) > 90 || Math.abs(Number(mp.lng)) > 180)) throw err('Pick a meeting point.', 422, 'BAD_MEETING_POINT');
      patch.meetingPoint = placeFrom(mp); changed.push('meeting point');
    }
    if (p.start !== undefined) { patch.start = placeFrom(p.start); changed.push('route'); }
    if (p.destination !== undefined) { patch.destination = placeFrom(p.destination); changed.push('route'); }
    if (p.stops !== undefined) { patch.stops = cleanStops(p.stops); changed.push('route'); }
    if (p.roundTrip !== undefined) { patch.roundTrip = p.roundTrip === true; changed.push('route'); }
    if (p.speedLimitKmh !== undefined) patch.speedLimitKmh = speedLimit(p.speedLimitKmh);
    // v3.57.7 the kind of ride can change while planning (a meet-up gathers at its meeting point).
    if (p.rideKind !== undefined) {
      const k = RK.cleanKind(p.rideKind);
      if (!k) throw err('Pick the kind of ride.', 422, 'BAD_RIDE_KIND');
      if (k !== (plan.rideKind || 'together')) {
        patch.rideKind = k;
        if (k === 'meetup') patch.gathering = true;
        if (k === 'destination' || k === 'commute') { patch.gathering = false; patch.start = null; patch.meetingPoint = null; patch.roundTrip = false; }
        if (k === 'destination' && !((patch.destination !== undefined ? patch.destination : plan.destination))) throw err('Pick where everyone meets.', 422, 'DESTINATION_REQUIRED');
        changed.push('kind of ride');
      }
    }
    // v3.64 route editing: validation like create (a stop list is cleaned the same way; a destination is needed unless
    // it is a round trip with a start), and the planner's new line / duration replace the old ones (a route change
    // without a new line clears the old line, so the weather card never shows weather along the old road).
    if (changed.includes('route')) {
      const next = { ...plan, ...patch };
      const off = (v) => v && typeof v === 'object' && (!Number.isFinite(Number(v.lat)) || !Number.isFinite(Number(v.lng)) || Math.abs(Number(v.lat)) > 90 || Math.abs(Number(v.lng)) > 180);
      if (p.start !== undefined && p.start !== null && (!patch.start || off(p.start))) throw err('Pick a start point.', 422, 'BAD_START');
      if (p.destination !== undefined && p.destination !== null && (!patch.destination || off(p.destination))) throw err('Pick a destination.', 422, 'BAD_DESTINATION');
      if (!next.destination && !(next.roundTrip && next.start)) throw err('Pick a destination, or make it a round trip from the start.', 422, 'DESTINATION_REQUIRED');
      const line = typeof p.polyline === 'string' && p.polyline.length <= 20000 && /^[\x21-\x7e]*$/.test(p.polyline) ? p.polyline : '';
      patch.polyline = line;
      patch.durationS = line ? Math.max(0, Math.min(7 * 86400, Math.round(Number(p.durationS) || 0))) : 0;
    }
    plan = await this._savePlan(plan, patch);
    if (changed.includes('route')) plan = await this._savePlan(plan, { distanceKm: distanceKmOf(plan) });
    const members = await this.members(plan.tripId);
    if (patch.scheduledAt !== undefined) {
      for (const m of members) await this._saveMember(m, { scheduledAt: plan.scheduledAt || 0, sent: {} }).catch(() => {});
    }
    const what = [...new Set(changed)];
    if (what.length) {
      const to = members.filter((m) => m.userId !== user.userId && ['going', 'maybe', 'invited'].includes(m.rsvp));
      const body = what.includes('time') && plan.scheduledAt
        ? `Now ${timeLabel(plan.scheduledAt)}.` : `${firstName(user.name)} changed the ${what.join(' and ')}.`;
      const main = what.includes('time') ? 'time' : what.includes('route') ? 'route' : what[0];
      await this._push(to, plan, 'TRIP_CHANGED', { title: `${plan.name}: ${main} changed`, body });
    }
    return this._view(plan, user.userId);
  }

  // ------------------------------------------------------------ invites and answers
  async invite(tripId, user, { usernames, crewId } = {}) {
    const plan = await this._managed(tripId, user.userId);
    // v3.62 club-hosted rides: seats of a linked plan are given on the club ride page, never by invite.
    if (plan.clubRide) throw err('Riders get a seat on the club ride page.', 409, 'CLUB_RIDE_PLAN');
    const me = user.userId;
    const members = await this.members(tripId);
    const results = [];
    const notify = [];
    let targets = [];
    if (crewId) {
      const crew = CR.isCrewId(String(crewId)) ? await CR.getCrew(this.soda, String(crewId)) : null;
      if (!crew || !(await CR.memberOf(this.soda, crew.crewId, me))) throw err('Crew not found.', 404, 'CREW_NOT_FOUND');
      for (const cm of await CR.membersOf(this.soda, crew.crewId)) {
        if (cm.userId === me) continue;
        const u = await this.repo.findUserById(cm.userId).catch(() => null);
        if (u) targets.push({ username: u.username || '', user: u, viaCrew: true });
      }
    }
    const list = Array.isArray(usernames) ? usernames : (typeof usernames === 'string' ? [usernames] : []);
    if (list.length > INVITES_PER_REQUEST) throw err(`Up to ${INVITES_PER_REQUEST} riders per invite.`, 422, 'TOO_MANY_INVITEES');
    for (const raw of list) {
      if (typeof raw !== 'string') continue;
      const name = raw.trim().replace(/^@/, '');
      if (!name || name.length > 40) continue;
      const u = await U.findUserByUsername(this.repo, name).catch(() => null);
      targets.push({ username: name, user: u, viaCrew: false });
    }
    if (!targets.length) throw err('Pick at least one rider.', 422, 'NO_INVITEES');
    targets = targets.slice(0, MEMBERS_MAX);
    let total = members.length;
    for (const tg of targets) {
      const u = tg.user;
      const uname = (u && u.username) || tg.username;
      if (!u || u.status === 'BLOCKED' || u.userId === me || await F.blockedEither(this.soda, me, u.userId).catch(() => true)
        || (!tg.viaCrew && !(await F.areFriends(this.soda, me, u.userId).catch(() => false)))) {
        results.push({ username: uname, status: 'NOT_A_FRIEND' }); continue;
      }
      const existing = members.find((m) => m.userId === u.userId);
      if (existing && existing.rsvp !== 'declined') { results.push({ username: uname, status: existing.rsvp === 'invited' ? 'ALREADY_INVITED' : 'ALREADY_IN' }); continue; }
      if (this._full(plan, members)) { results.push({ username: uname, status: 'FULL' }); continue; }
      if (!existing && total >= MEMBERS_MAX) { results.push({ username: uname, status: 'FULL' }); continue; }
      if (existing) await this._saveMember(existing, { rsvp: 'invited', invitedBy: me, at: this.clock() });
      else {
        try { await this.soda.insert(MEMBERS, this._memberDoc(plan, u, { rsvp: 'invited', role: 'rider', invitedBy: me })); } catch { results.push({ username: uname, status: 'ALREADY_INVITED' }); continue; }
        total++;
      }
      results.push({ username: uname, status: 'INVITED' });
      notify.push(u.userId);
    }
    if (notify.length) {
      const when = plan.scheduledAt ? ` · ${timeLabel(plan.scheduledAt)}` : '';
      await this._push(notify.map((userId) => ({ userId })), plan, 'TRIP_INVITE', { title: `${firstName(user.name)} invited you to a trip`, body: `${plan.name}${when}` });
      this._audit('TRIP_PLAN_INVITED', me, plan.tripId, `N=${notify.length}`);
    }
    return { results, trip: await this._view(plan, me) };
  }

  async rsvp(tripId, user, { rsvp, code } = {}) {
    if (!RSVPS.includes(rsvp)) throw err('Answer going, maybe or declined.', 422, 'BAD_RSVP');
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (plan.hostId === user.userId) throw err('You host this trip.', 409, 'HOST_RSVP');
    if (!['PLANNED', 'LIVE'].includes(plan.status)) throw err('This trip is over.', 409, 'TRIP_OVER');
    let m = await this.member(tripId, user.userId);
    // v3.62 club-hosted rides: nobody joins a linked plan by code; seats are given on the club ride page.
    if (!m && plan.clubRide) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (!m) {
      const c = String(code || '').trim().toUpperCase();
      if (!c || c !== plan.joinCode) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
      const members = await this.members(tripId);
      if (members.length >= MEMBERS_MAX) throw err('This trip is full.', 409, 'TRIP_FULL');
      if (await F.blockedEither(this.soda, plan.hostId, user.userId).catch(() => false)) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
      try { await this.soda.insert(MEMBERS, this._memberDoc(plan, user, { rsvp: 'invited', role: 'rider', invitedBy: '' })); } catch { /* raced: read below */ }
      m = await this.member(tripId, user.userId);
    }
    // v3.62 club-hosted rides: a linked plan follows the club ride's seats. A rider who left, was removed or was only
    // invited never says going / maybe here (that would ride without a seat): they ask again on the club ride page.
    if (plan.clubRide && rsvp !== 'declined' && !['going', 'maybe'].includes(m.rsvp)) {
      throw err('Ask for a seat again on the club ride page.', 409, 'CLUB_RIDE_SEAT');
    }
    if (rsvp === 'going' && m.rsvp !== 'going') {
      if (this._full(plan, await this.members(tripId))) throw err('This trip is full.', 409, 'TRIP_FULL');
      if (await this.openCount(user.userId) >= OPEN_PLANS_MAX && plan.status === 'PLANNED' && m.rsvp !== 'maybe') {
        throw err(`You can have up to ${OPEN_PLANS_MAX} open trip plans.`, 409, 'TOO_MANY_PLANS');
      }
    }
    const before = m.rsvp;
    // A co-host who is no longer going stops being co-host.
    const dropCohost = rsvp !== 'going' && (plan.cohostIds || []).includes(user.userId);
    m = await this._saveMember(m, { rsvp, at: this.clock(), ...(rsvp !== 'going' ? { headingUntil: 0 } : {}), ...(dropCohost ? { role: 'rider' } : {}) });
    let fresh = plan;
    if (dropCohost) fresh = await this._savePlan(plan, { cohostIds: (plan.cohostIds || []).filter((x) => x !== user.userId) });
    if (before !== rsvp) await this._rsvpPush(fresh, user, rsvp);
    this.headingCache.clear();
    if (rsvp === 'declined' && before !== 'declined') await this._clubSeatFreed(plan, user);
    return this._view(fresh, user.userId);
  }
  /**
   * v3.62 club-hosted rides: a rider who leaves the linked plan (leave, or "can't go") leaves the club ride too, so the
   * seat frees and the waitlist moves by the club ride rules (club_ride_routes.leftLinkedPlan). Never for the host.
   * Awaited so the seat is free when the answer comes back.
   */
  async _clubSeatFreed(plan, user) {
    if (!plan.clubRide || plan.hostId === user.userId) return;
    const cr = this.convoys && this.convoys.clubRides;
    if (!cr || typeof cr.leftLinkedPlan !== 'function') return;
    try { await cr.leftLinkedPlan(plan.clubRide, user.userId); } catch (e) { this.log.warn?.(`[trip-plans] club seat: ${e.message}`); }
  }
  async _rsvpPush(plan, user, rsvp) {
    const line = `${firstName(user.name)} ${rsvp === 'going' ? 'is going' : rsvp === 'maybe' ? 'might come' : "can't go"}`;
    const rp = plan.rsvpPush || { lastAt: 0, pending: [] };
    const t = this.clock();
    if (t - (rp.lastAt || 0) >= RSVP_PUSH_GAP_MS && !(rp.pending || []).length) {
      await this._savePlan(plan, { rsvpPush: { lastAt: t, pending: [] } });
      await this._sendRsvpDigest(plan, [line]);
    } else {
      await this._savePlan(plan, { rsvpPush: { lastAt: rp.lastAt || t, pending: [...(rp.pending || []), line].slice(-10) } });
    }
  }
  async _sendRsvpDigest(plan, lines) {
    const members = await this.members(plan.tripId);
    const c = this.counts(members);
    const managers = [plan.hostId, ...(plan.cohostIds || [])].map((userId) => ({ userId }));
    await this._push(managers, plan, 'TRIP_RSVP', { title: plan.name, body: `${lines.slice(-3).join('. ')}. ${c.going} going, ${c.maybe} maybe.`, collapse: `TRIP_RSVP_${plan.tripId}` });
  }

  async leave(tripId, user) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const m = await this.member(tripId, user.userId);
    if (!m) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (plan.hostId === user.userId) {
      const next = (plan.cohostIds || [])[0];
      if (!next) throw err('Make another rider co-host first, or cancel the trip.', 409, 'HOST_MUST_HANDOVER');
      const nm = await this.member(tripId, next);
      await this._savePlan(plan, { hostId: next, hostFirstName: nm ? nm.firstName : plan.hostFirstName, cohostIds: (plan.cohostIds || []).filter((x) => x !== next) });
      if (nm) await this._saveMember(nm, { role: 'host' });
    } else if ((plan.cohostIds || []).includes(user.userId)) {
      await this._savePlan(plan, { cohostIds: plan.cohostIds.filter((x) => x !== user.userId) });
    }
    await this._saveMember(m, { rsvp: 'declined', role: 'rider', headingUntil: 0, at: this.clock() });
    const fresh = await this.plan(tripId);
    if (m.rsvp === 'going' || m.rsvp === 'maybe') await this._rsvpPush(fresh, user, 'declined');
    this.headingCache.clear();
    if (m.rsvp !== 'declined') await this._clubSeatFreed(plan, user);
    return { ok: true };
  }
  async setCohost(tripId, user, targetId) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (plan.hostId !== user.userId) throw err('Only the host can do this.', 403, 'NOT_HOST');
    const tm = await this.member(tripId, String(targetId || ''));
    if (!tm || tm.rsvp !== 'going' || tm.userId === plan.hostId) throw err('Pick a rider who is going.', 422, 'NOT_GOING');
    const fresh = await this._savePlan(plan, { cohostIds: [...new Set([...(plan.cohostIds || []), tm.userId])].slice(0, 5) });
    await this._saveMember(tm, { role: 'cohost' });
    return this._view(fresh, user.userId);
  }
  async cancel(tripId, user, { note } = {}) {
    const plan = await this._managed(tripId, user.userId);
    const c = cleanText(note == null ? '' : note, 140);
    if (!c.ok) throw err('Keep the note short, without links or phone numbers.', 422, 'BAD_NOTE');
    const fresh = await this._setStatus(plan, 'CANCELLED', { note: c.text, endedAt: this.clock() });
    const to = (await this.members(tripId)).filter((m) => m.userId !== user.userId && ['going', 'maybe', 'invited'].includes(m.rsvp));
    await this._push(to, fresh, 'TRIP_CANCELLED', { title: `${plan.name} is cancelled`, body: c.text ? `${firstName(user.name)}: ${c.text}` : `${firstName(user.name)} cancelled the trip.` });
    this._audit('TRIP_PLAN_CANCELLED', user.userId, plan.tripId);
    return { ok: true };
  }

  // ------------------------------------------------------------ ride day
  /** Host / co-host starts: the live ride is created (same code), riders are told. Returns { convoy, trip }. */
  async start(tripId, user, { day } = {}) {
    const plan = await this._managed(tripId, user.userId);
    // v3.62 trip planner: a plan with published days starts ONE day as its own live ride (Start Day N).
    const f = await this._itineraryOf(plan);
    const IT = require('./itinerary');
    let dayN = 0;
    let route = null;
    if (f) {
      dayN = day !== undefined && day !== null ? Math.round(Number(day)) : (plan.nextDay || IT.firstRideDay(f.itinerary));
      const d = f.itinerary.days[dayN - 1];
      if (!d || d.kind !== 'RIDE') throw err('Pick a ride day to start.', 422, 'BAD_DAY');
      if ((plan.dayRuns || {})[dayN]) throw err(`Day ${dayN} has already been ridden.`, 409, 'DAY_DONE');
      route = IT.dayRoute(f.itinerary, dayN);
    }
    const p = {
      name: plan.name, startMode: 'now', start: plan.start && Number.isFinite(plan.start.lat) ? plan.start : undefined,
      startPoint: (plan.start && plan.start.name) || '', destination: (plan.destination && plan.destination.name) || '',
      destLat: plan.destination && plan.destination.lat, destLng: plan.destination && plan.destination.lng,
      stops: plan.stops || [], speedLimitKmh: plan.speedLimitKmh || 0, roundTrip: !!plan.roundTrip,
      gathering: !!plan.gathering && !!(plan.meetingPoint && Number.isFinite(plan.meetingPoint.lat)),
      ...(plan.meetingPoint && Number.isFinite(plan.meetingPoint.lat) && plan.gathering ? { start: plan.meetingPoint } : {}),
      // v3.57.7: the live ride keeps the plan's kind (destination: no shared start; meet-up: gathers first).
      rideKind: RK.cleanKind(plan.rideKind) || 'together',
    };
    if (p.rideKind === 'destination' || p.rideKind === 'commute') { delete p.start; p.startPoint = ''; p.gathering = false; }
    if (route) {
      // The day's own route: its start, stops in order and the night's stay (Plan B stops when Plan B is on).
      p.name = `${plan.name} · Day ${dayN}`.slice(0, 80);
      if (route.start && p.rideKind !== 'destination' && p.rideKind !== 'commute') { p.start = route.start; p.startPoint = route.start.name || ''; p.gathering = false; }
      p.stops = route.stops;
      p.roundTrip = false;
      if (route.destination) { p.destination = route.destination.name || ''; p.destLat = route.destination.lat; p.destLng = route.destination.lng; }
    }
    const snap = await this.convoys.createConvoy(user, p, { joinCode: plan.joinCode });
    const groupId = snap.groupId || (snap.convoy && snap.convoy.groupId);
    const dayExtra = route ? { currentDay: dayN, nextDay: 0, dayRuns: { ...(plan.dayRuns || {}), [dayN]: { groupId, startedAt: this.clock() } } } : {};
    const fresh = await this._setStatus(plan, 'LIVE', { groupId, startedAt: this.clock(), joinCode: snap.joinCode || plan.joinCode, ...dayExtra });
    let to = (await this.members(tripId)).filter((m) => m.userId !== user.userId && (m.rsvp === 'going' || m.rsvp === 'maybe'));
    if (route) {
      // Riders who join for some days hear only about their days.
      const pl = this.plannerOf && this.plannerOf();
      const daysOf = pl ? await pl.daysByRider(f.docKey).catch(() => new Map()) : new Map();
      to = to.filter((m) => IT.ridesDay(daysOf.get(m.userId) || null, dayN));
    }
    await this._push(to, fresh, 'TRIP_STARTED', { title: `${firstName(user.name)} started the ride`, body: route ? `${plan.name}, Day ${dayN}. Tap Join ride.` : `${plan.name}. Tap Join ride.`, priority: 'high', ttl: 3 * HOUR });
    this._audit('TRIP_PLAN_STARTED', user.userId, plan.tripId);
    await this._seatPillions(plan, groupId);
    return { convoy: snap, trip: await this._view(fresh, user.userId) };
  }
  async joinLive(tripId, user, riderProfile = {}) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const m = await this.member(tripId, user.userId);
    if (!m && !this.isManager(plan, user.userId)) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (plan.status !== 'LIVE') throw err(plan.status === 'PLANNED' ? 'The ride has not started yet.' : 'This trip is over.', 409, plan.status === 'PLANNED' ? 'PLAN_NOT_STARTED' : 'TRIP_OVER');
    if (m && !['going', 'maybe'].includes(m.rsvp) && !this.isManager(plan, user.userId)) throw err('Say you are going first.', 409, 'NOT_GOING');
    const snap = await this.convoys.joinByCode(user, plan.joinCode, riderProfile, { invited: true });
    if (m && m.rsvp !== 'going') await this._saveMember(m, { rsvp: 'going' }).catch(() => {});
    await this._seatPillions(plan, plan.groupId || (snap && snap.groupId));
    return { convoy: snap };
  }
  /** v3.62 pillion seats (src/crew_ride_pillions.js): approved pairs of the linked community ride sit on one bike at Start. */
  async _seatPillions(plan, groupId) {
    const cp = this.convoys && this.convoys.crewRidePillions;
    if (!cp || !plan || !plan.clubRide || !groupId) return;
    try { await cp.seatPairsOnJoin(plan.clubRide, groupId); } catch (e) { this.log.warn?.(`[trip-plans] pillion seats: ${e.message}`); }
  }
  _headingWindow(plan, t = this.clock()) {
    if (plan.status !== 'PLANNED') return false;
    if (!plan.scheduledAt) return true;
    return t >= plan.scheduledAt - HEADING_BEFORE_MS && t <= plan.scheduledAt + HEADING_FOR_MS;
  }
  async heading(tripId, user, on) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const m = await this.member(tripId, user.userId);
    if (!m) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    this.headingCache.clear();
    if (!on) { await this._saveMember(m, { headingUntil: 0 }); return { ok: true, until: 0 }; }
    if (m.rsvp !== 'going') throw err('Say you are going first.', 409, 'NOT_GOING');
    if (!this._headingWindow(plan)) throw err('You can share this from 1 hour before the start.', 409, 'HEADING_TOO_EARLY');
    const until = this.clock() + HEADING_FOR_MS;
    const sent = { ...(m.sent || {}) };
    const first = !sent.TRIP_HEADING;
    sent.TRIP_HEADING = this.clock();
    await this._saveMember(m, { headingUntil: until, sent });
    if (first && plan.hostId !== user.userId) {
      await this._push([plan.hostId, ...(plan.cohostIds || [])].filter((x) => x !== user.userId).map((userId) => ({ userId })), plan, 'TRIP_HEADING',
        { title: plan.name, body: `${firstName(user.name)} is heading to the meeting point.` });
    }
    return { ok: true, until };
  }
  /**
   * TRIP_POS from the live socket (ws.js): { tripId, lat, lng }. Returns { to: [userId], payload } or null.
   * Only a going rider with heading on, inside the window, at most one position per 4 s; going riders and managers
   * get it (never invited / maybe / declined riders).
   */
  async headingPosition(user, msg = {}) {
    const tripId = String(msg.tripId || '');
    const lat = Number(msg.lat), lng = Number(msg.lng);
    if (!TRIP_ID_RE.test(tripId) || !Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) return null;
    const t = this.clock();
    if (t - (this.lastPos.get(user.userId) || 0) < 4000) return null;
    const ck = `${tripId}|${user.userId}`;
    let c = this.headingCache.get(ck);
    if (!c || t - c.at > 20000) {
      const plan = await this.plan(tripId);
      const m = plan ? await this.member(tripId, user.userId) : null;
      const ok = !!(plan && m && m.rsvp === 'going' && (m.headingUntil || 0) > t && this._headingWindow(plan, t));
      const to = ok ? (await this.members(tripId)).filter((x) => x.userId !== user.userId && (x.rsvp === 'going' || x.role !== 'rider')).map((x) => x.userId) : [];
      c = { at: t, ok, to, firstName: m ? m.firstName : '', until: m ? m.headingUntil : 0 };
      this.headingCache.set(ck, c);
      if (this.headingCache.size > 5000) this.headingCache.delete(this.headingCache.keys().next().value);
    }
    if (!c.ok || c.until <= t) return null;
    this.lastPos.set(user.userId, t);
    if (this.lastPos.size > 20000) this.lastPos.delete(this.lastPos.keys().next().value);
    return { to: c.to, payload: { type: 'TRIP_HEADING_POS', tripId, userId: user.userId, firstName: c.firstName, lat: Math.round(lat * 1e5) / 1e5, lng: Math.round(lng * 1e5) / 1e5, at: t } };
  }
  async late(tripId, user, etaMin) {
    const eta = Math.round(Number(etaMin));
    if (!Number.isFinite(eta) || eta < 5 || eta > 180) throw err('Give an ETA of 5 to 180 minutes.', 422, 'BAD_ETA');
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const m = await this.member(tripId, user.userId);
    if (!m || m.rsvp !== 'going') throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (!['PLANNED', 'LIVE'].includes(plan.status)) throw err('This trip is over.', 409, 'TRIP_OVER');
    if (this.clock() - (m.lateAt || 0) < 10 * MIN) throw err('You sent this a moment ago.', 429, 'RATE_LIMITED');
    await this._saveMember(m, { lateEtaMin: eta, lateAt: this.clock() });
    const to = (await this.members(tripId)).filter((x) => x.userId !== user.userId && (x.rsvp === 'going' || x.role !== 'rider'));
    await this._push(to, plan, 'TRIP_RUNNING_LATE', { title: plan.name, body: `${firstName(user.name)} is running late, about ${eta} min.` });
    return { ok: true };
  }
  async message(tripId, user, text) {
    const plan = await this._managed(tripId, user.userId, { statuses: ['PLANNED', 'LIVE'] });
    const c = cleanText(typeof text === 'string' ? text : '', 200);
    if (!c.ok || !c.text) throw err('Write a short message without links or phone numbers.', 422, 'BAD_MESSAGE');
    const to = (await this.members(tripId)).filter((x) => x.userId !== user.userId && (x.rsvp === 'going' || x.rsvp === 'maybe'));
    await this._push(to, plan, 'TRIP_MESSAGE', { title: `${firstName(user.name)} · ${plan.name}`, body: c.text });
    // v3.64 trip chat: the announcement is also kept in the trip's chat thread (marked as an announcement).
    await require('./chat').postTripAnnouncement(this.soda, plan.tripId, user.userId, c.text, this.clock());
    return { ok: true };
  }
  async setPrefs(tripId, user, p = {}) {
    const m = await this.member(tripId, user.userId);
    if (!m) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const prefs = { ...(m.prefs || {}) };
    for (const k of ['muted', 'remindEve', 'remind1h']) if (typeof p[k] === 'boolean') prefs[k] = p[k];
    await this._saveMember(m, { prefs });
    return { prefs: { muted: !!prefs.muted, remindEve: prefs.remindEve !== false, remind1h: prefs.remind1h !== false } };
  }

  // ------------------------------------------------------------ v3.57.7 pre-ride checklist
  /** PUT /trips/:id/checklist {items} (host / co-host): the trip's checklist. Riders' ticks of removed items drop. */
  async setChecklist(tripId, user, items) {
    const plan = await this._managed(tripId, user.userId);
    const list = cleanChecklist(items);
    if (!list) throw err('Send the checklist items.', 422, 'BAD_CHECKLIST');
    const fresh = await this._savePlan(plan, { checklist: list });
    return this._view(fresh, user.userId);
  }
  /** PUT /trips/:id/checks {checks: {itemId: bool}} (a rider going / maybe, or a manager): my ticks. */
  async setChecks(tripId, user, checks) {
    const plan = await this.plan(tripId);
    if (!plan) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const m = await this.member(tripId, user.userId);
    if (!m || (!this.isManager(plan, user.userId) && !['going', 'maybe'].includes(m.rsvp))) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (!['PLANNED', 'LIVE'].includes(plan.status)) throw err('This trip is over.', 409, 'TRIP_OVER');
    if (!checks || typeof checks !== 'object' || Array.isArray(checks)) throw err('Send your ticks.', 422, 'BAD_CHECKS');
    const ids = new Set((plan.checklist || []).map((i) => i.id));
    const next = {};
    for (const [k, v] of Object.entries({ ...(m.checks || {}), ...checks })) if (ids.has(k) && v === true) next[k] = true;
    await this._saveMember(m, { checks: next });
    return { myChecks: next, ready: readinessOf(plan.checklist, next) };
  }
  /** POST /trips/:id/nudge {userId} (host / co-host): reminds one rider of their open checklist items (30 min gap). */
  async nudge(tripId, user, targetId) {
    const plan = await this._managed(tripId, user.userId, { statuses: ['PLANNED', 'LIVE'] });
    const tm = await this.member(tripId, String(targetId || ''));
    if (!tm || !['going', 'maybe'].includes(tm.rsvp) || tm.userId === user.userId) throw err('Pick a rider who is going.', 422, 'NOT_GOING');
    const r = readinessOf(plan.checklist, tm.checks);
    if (!r.total || r.done >= r.total) return { ok: true, sent: false };
    if (this.clock() - (tm.nudgedAt || 0) < NUDGE_GAP_MS) throw err('You reminded them a moment ago.', 429, 'RATE_LIMITED');
    await this._saveMember(tm, { nudgedAt: this.clock() });
    const open = r.requiredOpen.length ? r.requiredOpen : (plan.checklist || []).filter((i) => !(tm.checks || {})[i.id]).map((i) => i.text);
    await this._push([tm], plan, 'TRIP_CHECKLIST', { title: `${plan.name}: your checklist`, body: `${firstName(user.name)} asks you to check: ${open.slice(0, 3).join(', ')}.` });
    return { ok: true, sent: true };
  }

  // ------------------------------------------------------------ pushes
  async _tzOf(userId) {
    const u = await this.repo.findUserById(userId).catch(() => null);
    const tz = u && u.lastDeviceProfile && typeof u.lastDeviceProfile.timeZone === 'string' ? u.lastDeviceProfile.timeZone : '';
    return tz || config.tripPlansDefaultTz;
  }
  /**
   * Sends one trip push to `targets` (member docs or {userId}). Muted riders are skipped (except MUTE_EXEMPT), and in
   * quiet hours the push waits in trip_push_queue until 05:00 local (except QUIET_EXEMPT). Never throws.
   */
  async _push(targets, plan, type, { title, body, collapse, priority = 'normal', ttl = 24 * 3600 } = {}) {
    const push = this.pushOf && this.pushOf();
    const t = this.clock();
    for (const tg of targets) {
      try {
        const userId = tg.userId;
        if (!userId) continue;
        const m = tg.memberKey ? tg : await this.member(plan.tripId, userId).catch(() => null);
        if (m && m.prefs && m.prefs.muted && !MUTE_EXEMPT.has(type)) continue;
        const msg = {
          type, title, body, priority, ttlSec: ttl, collapseKey: collapse || `${type}_${plan.tripId}`,
          data: { tripId: plan.tripId, channel: 'trip_plans', actions: ACTIONS[type] || '', eventId: `${type}:${plan.tripId}:${t.toString(36)}` },
        };
        if (!QUIET_EXEMPT.has(type)) {
          const tz = await this._tzOf(userId);
          if (quietAt(t, tz)) {
            await this.ensureStore();
            await this.soda.insert(QUEUE, { userId, msg, sendAfter: this._quietEnd(t, tz), createdAt: t });
            continue;
          }
        }
        if (push && typeof push.notifyUsers === 'function') await push.notifyUsers([userId], msg);
      } catch (e) { this.log.warn?.(`[trip-plans] push failed: ${e.message}`); }
    }
  }
  _quietEnd(t, tz) {
    // Next 05:00 local after t (15-minute steps, so zones with :30 / :45 offsets land on the hour; at most ~30 steps).
    const Q = 15 * MIN;
    let x = t - (t % Q) + Q;
    for (let i = 0; i < 100; i++, x += Q) if (!quietAt(x, tz)) return x;
    return t + 7 * HOUR;
  }

  /** Marks (trip, kind) as sent for this member; false when it was already sent (the ledger is written first). */
  async _claim(m, kind) {
    const sent = { ...(m.sent || {}) };
    if (sent[kind]) return false;
    sent[kind] = this.clock();
    await this._saveMember(m, { sent });
    m.sent = sent;
    return true;
  }

  /** The scheduler (leased, WEB node): reminders, host prompts, NOT_STARTED, ended rides, RSVP digests, quiet queue. */
  async tick() {
    await this.ensureStore();
    const t = this.clock();
    const out = { reminders: 0, notStarted: 0, ended: 0, queued: 0 };
    // Plans starting from 24 h before now up to ~2 days ahead (evening-before + maybe-nudge), bounded batch.
    const rows = (await this.soda.query(PLANS, { status: 'PLANNED', scheduledAt: { $gt: t - NOT_STARTED_AFTER_MS - HOUR, $lte: t + 2 * DAY } }, { limit: 500, orderBy: [{ path: 'scheduledAt', order: 'asc' }] })).map(withKey);
    for (const plan of rows) {
      if (!plan.scheduledAt) continue;
      try { out.reminders += await this._planReminders(plan, t); } catch (e) { this.log.warn?.(`[trip-plans] reminders failed: ${e.message}`); }
      if (t >= plan.scheduledAt + NOT_STARTED_AFTER_MS) {
        // v3.62 trip planner: a ride day not started moves the trip on to the next ride day; the trip ends after the
        // last day (ENDED when some day ran, else NOT_STARTED as before).
        const f = await this._itineraryOf(plan);
        if (f) {
          const IT = require('./itinerary');
          const nd = IT.nextRideDay(f.itinerary, plan.nextDay || IT.firstRideDay(f.itinerary));
          if (nd) { await this._toDay(plan, nd, f).catch(() => {}); continue; }
          if (Object.keys(plan.dayRuns || {}).length) { await this._setStatus(plan, 'ENDED', { endedAt: t }); out.ended++; continue; }
        }
        const fresh = await this._setStatus(plan, 'NOT_STARTED', { endedAt: t });
        const to = (await this.members(plan.tripId)).filter((m) => m.rsvp === 'going' || m.role !== 'rider');
        await this._push(to, fresh, 'TRIP_NOT_STARTED', { title: `${plan.name} did not start`, body: 'It moved to Past. Plan it again any time.' });
        out.notStarted++;
      }
    }
    // RSVP digests waiting for their 10-minute window.
    for (const plan of (await this.soda.query(PLANS, { status: 'PLANNED', 'rsvpPush.lastAt': { $lte: t - RSVP_PUSH_GAP_MS } }, { limit: 200 })).map(withKey)) {
      const pending = (plan.rsvpPush && plan.rsvpPush.pending) || [];
      if (!pending.length) continue;
      await this._savePlan(plan, { rsvpPush: { lastAt: t, pending: [] } });
      await this._sendRsvpDigest(plan, pending);
    }
    // LIVE plans whose ride ended.
    for (const plan of (await this.soda.query(PLANS, { status: 'LIVE' }, { limit: 200 })).map(withKey)) {
      const s = await this._settle(plan).catch(() => plan);
      if (s.status === 'ENDED') out.ended++;
    }
    // Pushes held back by quiet hours.
    const push = this.pushOf && this.pushOf();
    for (const q of (await this.soda.query(QUEUE, { sendAfter: { $lte: t } }, { limit: 200 })).map(withKey)) {
      await this.soda.remove(QUEUE, q.key).catch(() => {});
      if (t - (q.createdAt || 0) > DAY) continue; // stale
      if (push && typeof push.notifyUsers === 'function') { await push.notifyUsers([q.userId], q.msg); out.queued++; }
    }
    return out;
  }

  async _planReminders(plan, t) {
    let n = 0;
    const members = await this.members(plan.tripId);
    const at = plan.scheduledAt;
    const managers = new Set([plan.hostId, ...(plan.cohostIds || [])]);
    const counts = this.counts(members);
    for (const m of members) {
      const tz = await this._tzOf(m.userId);
      const isManager = managers.has(m.userId);
      const active = isManager || m.rsvp === 'going' || m.rsvp === 'maybe';
      if (!active) continue;
      const prefs = m.prefs || {};
      // Evening before (20:00 local), until 90 min before the start; skipped in quiet hours (no late-night reminder).
      const eve = eveningBefore(at, tz);
      if (prefs.remindEve !== false && t >= eve && t < at - 90 * MIN && !quietAt(t, tz) && await this._claim(m, 'TRIP_REMINDER_EVE')) {
        const body = isManager
          ? `${timeLabel(at, tz)}: ${counts.going} going, ${counts.maybe} maybe. Check the weather and your checklist.`
          : `${timeLabel(at, tz)} with ${plan.hostFirstName || 'the host'}. Check the weather and what to wear.`;
        await this._push([m], plan, 'TRIP_REMINDER_EVE', { title: `Tomorrow: ${plan.name}`, body });
        n++;
      }
      // Maybe riders: one nudge 24 h before (until 2 h before).
      if (m.rsvp === 'maybe' && t >= at - DAY && t < at - 2 * HOUR && !quietAt(t, tz) && await this._claim(m, 'TRIP_MAYBE_NUDGE')) {
        await this._push([m], plan, 'TRIP_MAYBE_NUDGE', { title: plan.name, body: `${timeLabel(at, tz)}. Are you going?` });
        n++;
      }
      // 1 hour before: host and going riders (quiet hours exempt).
      if ((isManager || m.rsvp === 'going') && prefs.remind1h !== false && t >= at - HOUR && t < at && await this._claim(m, 'TRIP_REMINDER_HOUR')) {
        const where = (plan.meetingPoint && plan.meetingPoint.name) || (plan.start && plan.start.name) || ((plan.rideKind === 'destination' && plan.destination && plan.destination.name) || '');
        // v3.57.7: a required checklist item still open is named in the reminder.
        const open = readinessOf(plan.checklist, m.checks).requiredOpen;
        const todo = open.length ? ` Still to do: ${open.slice(0, 2).join(', ')}.` : '';
        await this._push([m], plan, 'TRIP_REMINDER_HOUR', { title: `${plan.name} in 1 hour`, body: (where ? `Meet at ${where}.` : `${counts.going} riders are going.`) + todo });
        n++;
      }
      // At the planned time: the host (and co-hosts) are asked to start.
      if (isManager && t >= at && t < at + LATE_HOST_AFTER_MS && await this._claim(m, 'TRIP_READY')) {
        await this._push([m], plan, 'TRIP_READY', { title: `Ready to start ${plan.name}?`, body: `${counts.going} riders are going.` });
        n++;
      }
      // 3 h late and not started: start, new time or cancel (respects quiet hours: waits for the next tick).
      if (m.userId === plan.hostId && t >= at + LATE_HOST_AFTER_MS && t < at + NOT_STARTED_AFTER_MS && !quietAt(t, tz) && await this._claim(m, 'TRIP_LATE_HOST')) {
        await this._push([m], plan, 'TRIP_LATE_HOST', { title: `${plan.name} has not started`, body: 'Start now, pick a new time or cancel.' });
        n++;
      }
    }
    return n;
  }

  /** Operational log line (ids and codes only; plans are not safety events, so the safety audit is not used). */
  _audit(kind, userId, tripId, extra = '') {
    try { this.log.info?.(`[trip-plans] ${kind} ${tripId}${extra ? ` ${extra}` : ''}`); } catch { /* best effort */ }
  }

  /** Account erase: the rider's member docs go; their plans are cancelled. */
  async forgetUser(userId) {
    await this.ensureStore();
    try { const pl = this.plannerOf && this.plannerOf(); if (pl) await pl.forgetUser(userId); } catch { /* best effort */ }
    for (const m of (await this.soda.query(MEMBERS, { userId }, { limit: 500 })).map(withKey)) {
      if (m.role === 'host' && m.tripStatus === 'PLANNED') {
        const plan = await this.plan(m.tripId);
        if (plan && plan.hostId === userId) await this._setStatus(plan, 'CANCELLED', { endedAt: this.clock() }).catch(() => {});
      }
      await this.soda.remove(MEMBERS, m.key).catch(() => {});
    }
    await this.soda.query(QUEUE, { userId }, { limit: 200 }).then((rows) => Promise.all(rows.map((r) => this.soda.remove(QUEUE, r.key)))).catch(() => {});
  }
}

module.exports = { TripPlans, cleanChecklist, readinessOf, CHECKLIST_MAX, TRIP_ID_RE, quietAt, eveningBefore, distanceKmOf, OPEN_PLANS_MAX, QUIET_EXEMPT, MUTE_EXEMPT, PLANS, MEMBERS, QUEUE };
