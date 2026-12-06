'use strict';
/**
 * v3.62 end-to-end trip planner: storage, owners and notices (pure rules: src/itinerary.js; routes:
 * src/trip_planner_routes.js; API: docs/trip_plans_api_v364.md "Trip planner").
 *
 * ONE generic planner for every kind of trip. An itinerary belongs to an OWNER record, named by
 * (ownerKind, ownerId, rideId):
 *   trip      a personal planned trip:       ownerId = rideId = the TRP- id (src/trip_plans.js)
 *   club      a club / community ride:       ownerId = crewId, rideId = crd_ id (src/club_rides.js)
 *   operator  an operator trip (agent D):    registered with planner.registerOwner('operator', adapter)
 * An owner adapter answers one question: `context(ownerId, rideId, viewerId)` -> null (no such record) or
 *   { title, hostId, role: 'host' | 'lead' | 'rider' | 'interested' | null, canView, joined: [{userId, name}],
 *     interested: [userId], tripId (the TRP- plan whose Start makes each day's live ride, or null), startAt, seats,
 *     open (record still planned / live), tz }
 * so access rules stay with the owner (club seats, operator staff) and the planner never copies them.
 *
 * Collections:
 *   planner_docs    { docKey 'kind|ownerId|rideId', ownerKind, ownerId, rideId, hostId, title, tz, draft (itinerary the
 *                     host edits), published (what riders see, or null), rev, publishedRev, publishedAt, changes[] +
 *                     changeNote (the last change notice), carry[] (<= 40), luggage, someDays, createdAt, updatedAt }
 *   planner_riders  { riderKey 'docKey|userId', docKey, userId, days (join for some days, null = whole trip),
 *                     checks {itemId: true}, seenRev, nudgedAt, at }
 * The carry list is mirrored into the TRP plan's v3.57.7 checklist (so reminders, nudge, old apps and Start hints keep
 * working) and ticks are written to both; readiness reads both (union).
 *
 * Pushes (catalogue: TRIP_PLAN_CHANGED, TRIP_PLAN_B; channel trip_plans): one change notice per publish to joined +
 * interested riders; Plan B to every rider of that day. Data: ownerKind, ownerId, rideId, tripId?, crewId? (ids only).
 */
const IT = require('./itinerary');
const RR = require('./club_rides');
const CR = require('./crews');
const TEMPLATES = require('./trip_templates.json');
const { ConvoyError } = require('./convoys');

const DOCS = 'planner_docs';
const RIDERS = 'planner_riders';
const KINDS_RE = /^[a-z]{2,12}$/;
const ID_RE = /^[A-Za-z0-9_\-]{2,64}$/;
const NUDGE_GAP_MS = 30 * 60000;
const err = (msg, status, code) => new ConvoyError(msg, status, code);
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars
const shortName = (name) => require('./social_routes').firstNameOf(name || '') || 'Rider';

class TripPlanner {
  constructor({ repo, tripPlansOf = () => null, pushOf = () => null, flagsOf = () => null, clock = Date.now, logger = console, defaultTz = 'Asia/Kolkata' } = {}) {
    this.repo = repo; this.soda = repo.soda; this.tripPlansOf = tripPlansOf; this.pushOf = pushOf; this.flagsOf = flagsOf;
    this.clock = clock; this.log = logger; this.defaultTz = defaultTz; this.ready = null;
    this.owners = new Map();
    this.sent = []; // last pushes (tests)
    this.registerOwner('trip', this._tripOwner());
    this.registerOwner('club', this._clubOwner());
  }

  /** Switch `tripPlanner` (default ON). Off: routes answer 404 and Start ignores itineraries (today's behaviour). */
  on() { const f = this.flagsOf(); return !f || typeof f.isOn !== 'function' ? true : f.isOn('tripPlanner'); }

  /** Agent D (operators) and others: registerOwner('operator', { context(ownerId, rideId, viewerId) }). */
  registerOwner(kind, adapter) {
    if (!KINDS_RE.test(kind) || !adapter || typeof adapter.context !== 'function') throw new Error('bad planner owner');
    this.owners.set(kind, adapter);
  }

  async ensureStore() {
    if (!this.ready) {
      this.ready = (async () => {
        await this.soda.ensureCollection(DOCS);
        await this.soda.ensureCollection(RIDERS);
        const idx = (c, name, fields, unique = false) => this.soda.ensureIndex(c, { name, unique, fields: fields.map((path) => ({ path })) });
        await idx(DOCS, 'planner_docs_key_ux', ['docKey'], true);
        await idx(DOCS, 'planner_docs_host_ix', ['hostId']);
        await idx(RIDERS, 'planner_riders_key_ux', ['riderKey'], true);
        await idx(RIDERS, 'planner_riders_doc_ix', ['docKey']);
        await idx(RIDERS, 'planner_riders_user_ix', ['userId']);
      })().catch((e) => { this.ready = null; throw e; });
    }
    return this.ready;
  }

  keyOf(kind, ownerId, rideId) {
    const k = String(kind || '');
    const r = String(rideId || '');
    const o = k === 'trip' ? r : String(ownerId || '');
    if (!this.owners.has(k) || !ID_RE.test(o) || !ID_RE.test(r)) return null;
    return `${k}|${o}|${r}`;
  }
  async doc(docKey) { await this.ensureStore(); return withKey(await this.soda.findOne(DOCS, { docKey })); }
  async riders(docKey) { await this.ensureStore(); return (await this.soda.query(RIDERS, { docKey }, { limit: 600 })).map(withKey); }
  async rider(docKey, userId) { await this.ensureStore(); return withKey(await this.soda.findOne(RIDERS, { riderKey: `${docKey}|${userId}` })); }

  /** Owner context + key. Throws 404 when the record does not exist or the viewer may not see it. */
  async _ctx(kind, ownerId, rideId, viewerId, { need = 'view' } = {}) {
    const docKey = this.keyOf(kind, ownerId, rideId);
    if (!docKey) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    const [k, o, r] = docKey.split('|');
    const c = await this.owners.get(k).context(o, r, viewerId).catch((e) => { this.log.warn?.(`[planner] owner ${k}: ${e.message}`); return null; });
    if (!c || !(c.canView || c.role)) throw err('Trip not found.', 404, 'TRIP_NOT_FOUND');
    if (need === 'host' && c.role !== 'host') throw err('Only the host can change the plan.', 403, 'NOT_HOST');
    if (need === 'planb' && c.role !== 'host' && c.role !== 'lead') throw err('Only the host or the trip lead can switch Plan B.', 403, 'NOT_HOST');
    return { ...c, kind: k, ownerId: o, rideId: r, docKey, tz: c.tz || this.defaultTz };
  }

  async _saveDoc(doc, patch) {
    const next = { ...strip(doc), ...patch, updatedAt: this.clock() };
    await this.soda.replace(DOCS, doc.key, next);
    return { ...next, key: doc.key };
  }
  async _ensureDoc(ctx, userId) {
    let d = await this.doc(ctx.docKey);
    if (d) return d;
    const t = this.clock();
    const doc = {
      docKey: ctx.docKey, ownerKind: ctx.kind, ownerId: ctx.ownerId, rideId: ctx.rideId, hostId: ctx.hostId || userId, title: String(ctx.title || '').slice(0, 80),
      tz: ctx.tz, draft: null, published: null, rev: 0, publishedRev: 0, publishedAt: 0, changes: [], changeNote: '', carry: [], luggage: null, someDays: false,
      createdAt: t, updatedAt: t,
    };
    try { await this.soda.insert(DOCS, doc); } catch { /* raced: read it back */ }
    d = await this.doc(ctx.docKey);
    return d;
  }
  async _saveRider(docKey, userId, patch) {
    const cur = await this.rider(docKey, userId);
    if (cur) {
      const next = { ...strip(cur), ...patch, at: this.clock() };
      await this.soda.replace(RIDERS, cur.key, next);
      return next;
    }
    const doc = { riderKey: `${docKey}|${userId}`, docKey, userId, days: null, checks: {}, seenRev: 0, nudgedAt: 0, at: this.clock(), ...patch };
    try { await this.soda.insert(RIDERS, doc); } catch { return this._saveRider(docKey, userId, patch); }
    return doc;
  }

  /** Ticks of the linked TRP plan's members (v3.57.7 checklist), by userId. */
  async _planChecks(ctx) {
    const tp = this.tripPlansOf();
    if (!tp || !ctx.tripId) return new Map();
    const ms = await tp.members(ctx.tripId).catch(() => []);
    return new Map(ms.map((m) => [m.userId, m.checks || {}]));
  }

  // ------------------------------------------------------------------ reads
  /** The planner view for this viewer (the host sees the draft; riders see the published plan, stay exact if in). */
  async view(kind, ownerId, rideId, user) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId);
    const doc = await this.doc(ctx.docKey);
    const isHost = ctx.role === 'host';
    const inRide = isHost || ctx.role === 'lead' || ctx.role === 'rider';
    const riderDocs = doc ? await this.riders(ctx.docKey) : [];
    const byUser = new Map(riderDocs.map((r) => [r.userId, r]));
    const planChecks = await this._planChecks(ctx);
    const checksOf = (uid) => ({ ...(planChecks.get(uid) || {}), ...((byUser.get(uid) || {}).checks || {}) });
    const carry = (doc && doc.carry) || [];
    const mine = byUser.get(user.userId) || null;
    const shownItinerary = isHost ? (doc && doc.draft) : (doc && doc.published ? IT.redact(doc.published, inRide) : null);
    const out = {
      ownerKind: ctx.kind, ownerId: ctx.ownerId, rideId: ctx.rideId, title: ctx.title || (doc && doc.title) || '', tz: ctx.tz, tripId: inRide ? ctx.tripId || null : null,
      startAt: ctx.startAt || 0, open: ctx.open !== false,
      itinerary: shownItinerary || null, published: !!(doc && doc.published), rev: doc ? doc.rev : 0, publishedRev: doc ? doc.publishedRev : 0,
      publishedAt: doc ? doc.publishedAt : 0, changes: doc ? doc.changes || [] : [], changeNote: doc ? doc.changeNote || '' : '',
      carry, luggage: (doc && doc.luggage) || null, someDays: !!(doc && doc.someDays),
      me: {
        role: ctx.role, inRide, canEdit: isHost, canPlanB: isHost || ctx.role === 'lead', days: mine ? mine.days || null : null,
        checks: Object.fromEntries(Object.entries(checksOf(user.userId)).filter(([, v]) => v === true)),
        ready: IT.readiness(carry, checksOf(user.userId)), seenRev: mine ? mine.seenRev || 0 : 0,
      },
      limits: { days: IT.LIMITS.DAYS_MAX, stops: IT.LIMITS.STOPS_MAX, carry: IT.LIMITS.CARRY_MAX },
      servedAt: this.clock(),
    };
    if (isHost) {
      out.pendingChanges = doc && doc.published && doc.draft ? IT.diffItinerary(doc.published, doc.draft) : [];
      out.draftChanged = !!(doc && doc.draft && (!doc.published || out.pendingChanges.length));
    }
    if (isHost || ctx.role === 'lead') {
      const joined = ctx.joined || [];
      const riders = joined.map((j) => {
        const r = byUser.get(j.userId);
        const days = r ? r.days || null : null;
        return { userId: j.userId, name: j.name, days, daysLabel: IT.daysLabel(days), ready: carry.length ? IT.readiness(carry, checksOf(j.userId)) : null };
      });
      out.riders = riders;
      const it = (doc && (doc.published || doc.draft)) || null;
      out.perDay = it ? IT.ridersPerDay(it, riders) : [];
      out.seats = ctx.seats || 0;
      out.counts = { joined: joined.length, interested: (ctx.interested || []).length };
    }
    return out;
  }

  /** My hosted itineraries, newest first (the "Duplicate a past trip" list). Titles, days and dates only. */
  async mine(user) {
    await this.ensureStore();
    const rows = (await this.soda.query(DOCS, { hostId: user.userId }, { limit: 100 })).map(withKey).filter((d) => d.draft || d.published);
    rows.sort((a, b) => b.updatedAt - a.updatedAt);
    const out = [];
    for (const d of rows.slice(0, 20)) {
      const it = d.published || d.draft;
      out.push({ ownerKind: d.ownerKind, ownerId: d.ownerId, rideId: d.rideId, title: d.title, days: it.days.length, startDate: it.startDate || '', riders: (await this.riders(d.docKey)).length, updatedAt: d.updatedAt });
    }
    return out;
  }

  templates() { return { version: TEMPLATES.version, carry: TEMPLATES.carry, templates: TEMPLATES.templates }; }

  // ------------------------------------------------------------------ host writes
  /** PUT: the host saves the draft and / or the carry list, luggage, join-for-some-days switch. */
  async save(kind, ownerId, rideId, user, body = {}) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId, { need: 'host' });
    if (ctx.open === false) throw err('This trip is over.', 409, 'TRIP_OVER');
    let doc = await this._ensureDoc(ctx, user.userId);
    const patch = { title: String(ctx.title || doc.title || '').slice(0, 80) };
    if (body.itinerary !== undefined) {
      const it = IT.cleanItinerary(body.itinerary);
      // Plan B on / off is switched with POST /planb; a save keeps the published switch so a draft never flips it.
      if (doc.published) for (const d of it.days) { const p = doc.published.days[d.n - 1]; if (d.planB && p && p.planB) d.planB.on = !!p.planB.on; }
      patch.draft = it; patch.rev = (doc.rev || 0) + 1;
    }
    if (body.carry !== undefined) patch.carry = IT.cleanCarry(body.carry);
    if (body.luggage !== undefined) patch.luggage = IT.cleanLuggage(body.luggage);
    if (body.someDays !== undefined) patch.someDays = body.someDays === true;
    doc = await this._saveDoc(doc, patch);
    if (patch.carry) await this._mirrorCarry(ctx, patch.carry);
    return this.view(kind, ownerId, rideId, user);
  }

  async _mirrorCarry(ctx, carry) {
    const tp = this.tripPlansOf();
    if (!tp || !ctx.tripId) return;
    try {
      const plan = await tp.plan(ctx.tripId);
      if (!plan || !['PLANNED', 'LIVE'].includes(plan.status)) return;
      const { cleanChecklist } = require('./trip_plans');
      await tp._savePlan(plan, { checklist: cleanChecklist(carry) || [] });
    } catch (e) { this.log.warn?.(`[planner] carry mirror: ${e.message}`); }
  }

  /**
   * POST publish {note}: riders now see the draft. After the first publish, the changes go out as ONE notice to joined +
   * interested riders (TRIP_PLAN_CHANGED). A personal trip's planned time follows Day 1's start.
   */
  async publish(kind, ownerId, rideId, user, { note } = {}) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId, { need: 'host' });
    if (ctx.open === false) throw err('This trip is over.', 409, 'TRIP_OVER');
    const doc = await this.doc(ctx.docKey);
    if (!doc || !doc.draft) throw err('Plan at least one day first.', 409, 'NO_DAYS');
    const changeNote = IT.ptext(note, IT.LIMITS.CHANGE_NOTE_MAX, 'Note to riders');
    const first = !doc.published;
    const changes = first ? [] : IT.diffItinerary(doc.published, doc.draft);
    if (!first && !changes.length && !changeNote) return { ...(await this.view(kind, ownerId, rideId, user)), told: 0 };
    const fresh = await this._saveDoc(doc, {
      published: doc.draft, publishedRev: doc.rev, publishedAt: this.clock(),
      ...(first ? { changes: [], changeNote: '' } : { changes, changeNote }),
    });
    if (ctx.kind === 'trip') await this._syncTripTime(ctx, fresh.published);
    let told = 0;
    if (!first) {
      const to = [...new Set([...(ctx.joined || []).map((j) => j.userId), ...(ctx.interested || [])])].filter((id) => id !== user.userId);
      const n = changes.length;
      const body = changeNote ? `${shortName(user.name)}: ${changeNote}` : (n ? `${changes[0].text}${n > 1 ? ` and ${n - 1} more` : ''}.` : 'See what changed.');
      this._push(to, ctx, 'TRIP_PLAN_CHANGED', { title: `${ctx.title || 'Trip'}: trip changed`, body });
      told = to.length;
    }
    return { ...(await this.view(kind, ownerId, rideId, user)), told };
  }

  async _syncTripTime(ctx, it) {
    const tp = this.tripPlansOf();
    if (!tp || !it || !it.startDate) return;
    try { if (typeof tp.applyItineraryTime === 'function') await tp.applyItineraryTime(ctx.tripId, it, ctx.tz); } catch (e) { this.log.warn?.(`[planner] trip time: ${e.message}`); }
  }

  /** POST planb {day, on}: the host or trip lead switches a day's Plan B; every rider of that day is told at once. */
  async setPlanB(kind, ownerId, rideId, user, { day, on } = {}) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId, { need: 'planb' });
    const doc = await this.doc(ctx.docKey);
    const n = Math.round(Number(day));
    const pub = doc && doc.published;
    const d = pub && pub.days[n - 1];
    if (!d || d.kind !== 'RIDE' || !d.planB) throw err('That day has no Plan B route.', 409, 'NO_PLAN_B');
    const flip = (it) => (it && it.days[n - 1] && it.days[n - 1].planB ? { ...it, days: it.days.map((x, i) => (i === n - 1 ? { ...x, planB: { ...x.planB, on: on === true } } : x)) } : it);
    if (!!d.planB.on === (on === true)) return this.view(kind, ownerId, rideId, user);
    const change = { kind: on === true ? 'planb_on' : 'planb_off', day: n, text: on === true ? `Day ${n}: Plan B route is on` : `Day ${n}: back to the main route` };
    await this._saveDoc(doc, { published: flip(pub), draft: flip(doc.draft), changes: [change], changeNote: on === true ? (d.planB.note || '') : '', publishedAt: this.clock() });
    const riderDocs = await this.riders(ctx.docKey);
    const daysOf = new Map(riderDocs.map((r) => [r.userId, r.days || null]));
    const to = [...new Set([ctx.hostId, ...(ctx.joined || []).filter((j) => IT.ridesDay(daysOf.get(j.userId) || null, n)).map((j) => j.userId)])].filter((id) => id && id !== user.userId);
    this._push(to, ctx, 'TRIP_PLAN_B', {
      title: on === true ? `Day ${n}: Plan B route` : `Day ${n}: main route again`,
      body: on === true ? `${shortName(user.name)} switched to Plan B${d.planB.note ? `: ${d.planB.note}` : '.'}` : `${shortName(user.name)} switched back to the main route.`,
    });
    return this.view(kind, ownerId, rideId, user);
  }

  /** POST nudge {userId}: reminds one joined rider of the open carry items (30 min gap; existing TRIP_CHECKLIST push). */
  async nudge(kind, ownerId, rideId, user, targetId) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId, { need: 'host' });
    const target = (ctx.joined || []).find((j) => j.userId === String(targetId || ''));
    if (!target || target.userId === user.userId) throw err('Pick a rider who is in.', 422, 'NOT_GOING');
    const doc = await this.doc(ctx.docKey);
    const carry = (doc && doc.carry) || [];
    const r = await this.rider(ctx.docKey, target.userId);
    const checks = { ...((await this._planChecks(ctx)).get(target.userId) || {}), ...((r && r.checks) || {}) };
    const ready = IT.readiness(carry, checks);
    if (!ready.total || ready.done >= ready.total) return { ok: true, sent: false };
    if (r && this.clock() - (r.nudgedAt || 0) < NUDGE_GAP_MS) throw err('You reminded them a moment ago.', 429, 'RATE_LIMITED');
    await this._saveRider(ctx.docKey, target.userId, { nudgedAt: this.clock() });
    const open = ready.requiredOpen.length ? ready.requiredOpen : carry.filter((i) => checks[i.id] !== true).map((i) => i.text);
    this._push([target.userId], ctx, 'TRIP_CHECKLIST', { title: `${ctx.title || 'Trip'}: your carry list`, body: `${shortName(user.name)} asks you to pack: ${open.slice(0, 3).join(', ')}.` });
    return { ok: true, sent: true };
  }

  /** POST duplicate {fromKind, fromOwnerId, fromRideId}: copies days, stops, stays, carry list and luggage (no dates / riders). */
  async duplicate(kind, ownerId, rideId, user, { fromKind, fromOwnerId, fromRideId } = {}) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId, { need: 'host' });
    const fromKey = this.keyOf(fromKind, fromOwnerId, fromRideId);
    const src = fromKey ? await this.doc(fromKey) : null;
    if (!src || src.hostId !== user.userId || !(src.published || src.draft)) throw err('Pick one of your own trips.', 404, 'TRIP_NOT_FOUND');
    const doc = await this._ensureDoc(ctx, user.userId);
    if (doc.published) throw err('This trip is already published. Edit its days instead.', 409, 'ALREADY_PUBLISHED');
    const copy = IT.duplicateOf({ ...src, draft: src.published || src.draft });
    copy.itinerary.startDate = (doc.draft && doc.draft.startDate) || '';
    await this._saveDoc(doc, { draft: copy.itinerary, rev: (doc.rev || 0) + 1, carry: copy.carry, luggage: copy.luggage, someDays: copy.someDays });
    if (copy.carry.length) await this._mirrorCarry(ctx, copy.carry);
    return this.view(kind, ownerId, rideId, user);
  }

  // ------------------------------------------------------------------ rider writes
  /** PUT checks {checks:{itemId: bool}}: my carry-list ticks (riders who are in, interested riders and the host). */
  async setChecks(kind, ownerId, rideId, user, checks) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId);
    if (!ctx.role) throw err('Join the trip first.', 409, 'NOT_GOING');
    if (!checks || typeof checks !== 'object' || Array.isArray(checks)) throw err('Send your ticks.', 422, 'BAD_CHECKS');
    const doc = await this.doc(ctx.docKey);
    const ids = new Set(((doc && doc.carry) || []).map((i) => i.id));
    const cur = await this.rider(ctx.docKey, user.userId);
    const base = { ...((await this._planChecks(ctx)).get(user.userId) || {}), ...((cur && cur.checks) || {}) };
    const next = {};
    for (const [k, v] of Object.entries({ ...base, ...checks })) if (ids.has(k) && v === true) next[k] = true;
    await this._saveRider(ctx.docKey, user.userId, { checks: next });
    // Mirror to the linked plan (reminders name the required items still open).
    const tp = this.tripPlansOf();
    if (tp && ctx.tripId) {
      try {
        const m = await tp.member(ctx.tripId, user.userId);
        const plan = m ? await tp.plan(ctx.tripId) : null;
        if (m && plan) {
          const pIds = new Set((plan.checklist || []).map((i) => i.id));
          await tp._saveMember(m, { checks: Object.fromEntries(Object.keys(next).filter((k) => pIds.has(k)).map((k) => [k, true])) });
        }
      } catch (e) { this.log.warn?.(`[planner] ticks mirror: ${e.message}`); }
    }
    return { myChecks: next, ready: IT.readiness((doc && doc.carry) || [], next) };
  }

  /**
   * PUT days {fromDay, toDay, joinStopId, leaveStopId} | {all: true}: join for some days (only when the host turned it
   * on). Seats are counted per day: a day already full for riders who are in -> 409 DAY_FULL.
   */
  async setDays(kind, ownerId, rideId, user, body = {}) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId);
    if (!ctx.role || ctx.role === 'host') throw err('Ask to join the trip first.', 409, 'NOT_GOING');
    const doc = await this.doc(ctx.docKey);
    const it = doc && doc.published;
    if (!it) throw err('The host has not shared the days yet.', 409, 'NO_DAYS');
    const days = body.all === true ? null : IT.cleanRiderDays(body, it);
    if (days && !doc.someDays) throw err('This trip is for the whole trip only.', 409, 'SOME_DAYS_OFF');
    if (days && ctx.seats) {
      const riderDocs = await this.riders(ctx.docKey);
      const daysOf = new Map(riderDocs.map((r) => [r.userId, r.days || null]));
      const others = (ctx.joined || []).filter((j) => j.userId !== user.userId).map((j) => ({ days: daysOf.get(j.userId) || null }));
      const per = IT.ridersPerDay(it, others);
      for (let n = days.fromDay; n <= days.toDay; n++) if (per[n - 1] >= ctx.seats) throw err(`Day ${n} is full.`, 409, 'DAY_FULL');
    }
    await this._saveRider(ctx.docKey, user.userId, { days });
    return { days, label: IT.daysLabel(days) };
  }

  /** POST seen {rev}: the rider read the change notice ("Keep my seat"). */
  async seen(kind, ownerId, rideId, user, rev) {
    const ctx = await this._ctx(kind, ownerId, rideId, user.userId);
    const r = Math.max(0, Math.round(Number(rev) || 0));
    await this._saveRider(ctx.docKey, user.userId, { seenRev: r });
    return { ok: true, seenRev: r };
  }

  // ------------------------------------------------------------------ for trip_plans.js (each ride day = its own live ride)
  /** The published itinerary of a TRP plan (its own, or its club ride's), with the doc key and time zone; or null. */
  async forPlan(plan) {
    if (!plan || !this.on()) return null;
    const key = plan.clubRide ? this.keyOf('club', plan.clubRide.crewId, plan.clubRide.rideId)
      : plan.plannerOwner ? this.keyOf(plan.plannerOwner.kind, plan.plannerOwner.ownerId, plan.plannerOwner.rideId)
        : this.keyOf('trip', plan.tripId, plan.tripId);
    const doc = key ? await this.doc(key).catch(() => null) : null;
    if (!doc || !doc.published || !doc.published.startDate) return null;
    return { docKey: key, itinerary: doc.published, tz: doc.tz || this.defaultTz };
  }
  /** userId -> days (null = whole trip) for the riders of a doc. */
  async daysByRider(docKey) {
    return new Map((await this.riders(docKey)).map((r) => [r.userId, r.days || null]));
  }

  _push(userIds, ctx, type, { title, body }) {
    const ids = [...new Set((userIds || []).filter(Boolean))];
    if (!ids.length) return;
    const data = {
      channel: 'trip_plans', ownerKind: ctx.kind, ownerId: ctx.ownerId, rideId: ctx.rideId, ...(ctx.tripId ? { tripId: ctx.tripId } : {}),
      ...(ctx.kind === 'club' ? { crewId: ctx.ownerId } : {}), actions: '', eventId: `${type}:${ctx.rideId}:${this.clock().toString(36)}`,
    };
    this.sent.push({ type, userIds: ids, title, body, data });
    if (this.sent.length > 100) this.sent.shift();
    try {
      const p = this.pushOf();
      if (p && typeof p.notifyUsers === 'function') {
        Promise.resolve(p.notifyUsers(ids, { type, title: String(title || '').slice(0, 80), body: String(body || '').slice(0, 180), data, collapseKey: `${type}_${ctx.rideId}` })).catch(() => {});
      }
    } catch { /* pushes never break a write */ }
  }

  async forgetUser(userId) {
    await this.ensureStore();
    for (const r of (await this.soda.query(RIDERS, { userId }, { limit: 600 })).map(withKey)) await this.soda.remove(RIDERS, r.key).catch(() => {});
  }

  // ------------------------------------------------------------------ built-in owners
  _tripOwner() {
    return {
      context: async (ownerId, rideId, viewerId) => {
        const tp = this.tripPlansOf();
        if (!tp) return null;
        const plan = await tp.plan(rideId);
        if (!plan || plan.clubRide) return null; // a club ride's plan is planned on the club ride
        const members = await tp.members(rideId);
        const mine = members.find((m) => m.userId === viewerId) || null;
        const role = tp.isManager(plan, viewerId) ? 'host'
          : mine && mine.rsvp === 'going' ? 'rider' : mine && (mine.rsvp === 'maybe' || mine.rsvp === 'invited') ? 'interested' : null;
        return {
          title: plan.name, hostId: plan.hostId, role, canView: !!role, tripId: plan.tripId, startAt: plan.scheduledAt || 0,
          seats: plan.riderLimit || 0, open: ['PLANNED', 'LIVE'].includes(plan.status),
          joined: members.filter((m) => m.rsvp === 'going').map((m) => ({ userId: m.userId, name: m.firstName || 'Rider' })),
          interested: members.filter((m) => m.rsvp === 'maybe' || m.rsvp === 'invited').map((m) => m.userId),
        };
      },
    };
  }
  _clubOwner() {
    return {
      context: async (crewId, rideId, viewerId) => {
        await RR.ensureStore(this.soda).catch(() => {});
        const ride = await RR.freshRide(this.soda, rideId);
        if (!ride || ride.crewId !== crewId || !ride.club) return null;
        const c = ride.club;
        const me = await CR.memberOf(this.soda, crewId, viewerId).catch(() => null);
        const signups = await RR.signupsOf(this.soda, rideId).catch(() => []);
        const mine = signups.find((s) => s.userId === viewerId) || null;
        const manager = ride.hostId === viewerId || CR.canManage(me);
        const leadId = c.safety && c.safety.leadId;
        const ins = signups.filter((s) => s.status === RR.STATUS.IN);
        const role = manager ? 'host'
          : mine && mine.status === RR.STATUS.IN ? (leadId === viewerId ? 'lead' : 'rider')
            : mine && ['ASKED', 'WAITLIST', 'HOLD'].includes(mine.status) ? 'interested' : null;
        const listed = c.audience === 'public' && ride.review && ['OK', 'APPROVED'].includes(ride.review.state);
        const names = new Map();
        const ids = ins.map((s) => s.userId);
        for (let i = 0; i < ids.length; i += 100) {
          for (const row of await this.soda.query('users', { userId: { $in: ids.slice(i, i + 100) } }, { limit: 100 })) {
            if (row.value.status !== 'BLOCKED') names.set(row.value.userId, shortName(row.value.name));
          }
        }
        return {
          title: ride.title, hostId: ride.hostId, role, canView: !!role || !!me || listed, tripId: ride.tripId || null, startAt: ride.startAt || 0,
          seats: Number(c.seats) || 0, open: ride.status === 'PLANNED' || ride.status === 'LIVE',
          joined: ins.filter((s) => names.has(s.userId)).map((s) => ({ userId: s.userId, name: names.get(s.userId) })),
          interested: signups.filter((s) => ['ASKED', 'WAITLIST', 'HOLD'].includes(s.status)).map((s) => s.userId),
        };
      },
    };
  }
}

module.exports = { TripPlanner, DOCS, RIDERS };
