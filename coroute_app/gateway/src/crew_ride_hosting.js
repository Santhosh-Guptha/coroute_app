'use strict';
/**
 * v3.62 community-hosted rides (owner-approved 6 Dec 2026; canvases docs/design/v3.62_redesign/CommunityRide_*.dc.html,
 * decisions DECISIONS_community_operator_6dec.md). Every community is one `crews` collection (friend crews, public
 * communities, clubs, operator clubs); the club ride layer (club_rides.js / club_ride_routes.js) already hosts rides
 * for any crewId. This module adds what differs for crews (switch `communityRidesV2`, on top of communityRides +
 * clubRidesV2; off = today's rule: only admins and co-admins host):
 *
 *   - Who can host (crew setting `settings.ridesHostedBy`): `managers` (default, today's rule), `members_checked` (a
 *     member's ride waits for an admin: `ride.crewCheck` PENDING -> OK, or CHANGES with a note) or `members` (rides go
 *     up straight away).
 *   - Only admins and co-admins pick Public (club_ride_routes.prepare refuses PUBLIC_ADMINS_ONLY), at crew level 2+
 *     with the first public ride checked by a person (the club rule). A private crew may host a public ride.
 *   - Pillion seats on crew rides (crew setting `settings.pillionSeats`, default on; operator clubs off until the
 *     operator turns it on). Each ride keeps its own `club.pillionSeats` switch.
 *
 * Routes (authenticated router):
 *   GET  /crews/:crewId/ride-settings                 members: who can host, pillion seats, may I host / pick Public
 *   PUT  /crews/:crewId/ride-settings                 admins and co-admins: {hostedBy?, pillionSeats?}
 *   POST /crews/:crewId/rides/:rideId/crew-check      admins and co-admins: {approve, note?} (publish / ask for a change)
 *
 * Community rides are non-commercial: shared-cost estimates only, nothing is collected in CoRoute; businesses use the
 * operator flow. Report reason PAID_TOUR ("This is a paid tour") is in club_rides.REPORT_REASONS.
 */
const rateLimit = require('express-rate-limit');
const CR = require('./crews');
const RR = require('./club_rides');
const { stampEvent } = require('./push');

const HOSTED_BY = Object.freeze(['managers', 'members_checked', 'members']);
const CHECK = Object.freeze({ PENDING: 'PENDING', CHANGES: 'CHANGES', OK: 'OK' });
const NOT_FOUND = { error: 'Not found.', code: 'NOT_FOUND' };
const NOT_MANAGER = { error: 'Only the crew admins can do this.', code: 'NOT_MANAGER' };
const FEATURE_OFF = { error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'communityRidesV2' };

/** The crew's "who can host" setting (unknown = managers, today's rule). */
const hostedByOf = (crew) => {
  const v = crew && crew.settings && crew.settings.ridesHostedBy;
  return HOSTED_BY.includes(v) ? v : 'managers';
};
/** May this member host a ride? `v2` = communityRidesV2 on (off: managers only). */
const canHostRide = (crew, member, v2 = true) => !!member && (CR.canManage(member) || (!!v2 && hostedByOf(crew) !== 'managers'));
/** Does this member's new ride wait for an admin? */
const needsCrewCheck = (crew, member, v2 = true) => !!v2 && !!member && !CR.canManage(member) && hostedByOf(crew) === 'members_checked';

function createCrewRideHosting({ repo, hub = null, flagsOf = () => null, clubRides = null, clock = Date.now }) {
  const soda = repo.soda;
  const strictOn = (id) => { const fl = flagsOf(); return !!fl && fl.isOn(id); };
  const on = () => strictOn('communityRides') && strictOn('clubRidesV2') && strictOn('communityRidesV2');
  const api = { on, hostedByOf, canHostRide: (crew, member) => canHostRide(crew, member, on()), needsCrewCheck: (crew, member) => needsCrewCheck(crew, member, on()) };
  api.sent = [];

  const notify = (userId, payload) => {
    const p = stampEvent({ ...payload });
    let delivered = 0;
    try { if (hub) delivered = hub.sendToUser(userId, p) || 0; } catch { /* best effort */ }
    try { if (hub && hub.push) hub.push.onSocketEvent(userId, p, { delivered }).catch(() => {}); } catch { /* best effort */ }
  };
  const managerIds = async (crewId) => (await CR.membersOf(soda, crewId)).filter((m) => CR.canManage(m)).map((m) => m.userId);
  const shortName = (u) => require('./social_routes').firstNameOf((u && u.name) || '') || 'A rider';
  const push = (ids, type, args) => {
    api.sent.push({ type, userIds: ids, ...args });
    if (api.sent.length > 100) api.sent.shift();
    if (clubRides && typeof clubRides.push === 'function') clubRides.push(ids, type, args);
  };

  /**
   * After community_routes created a ride: a member's ride in a members_checked crew waits for an admin
   * (crewCheck PENDING, CREW_RIDE_TO_CHECK to the managers). Returns { ride, pending }.
   */
  api.afterCreate = async (ride, crew, member, user) => {
    if (!api.needsCrewCheck(crew, member)) return { ride, pending: false };
    const fresh = await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, crewCheck: { state: CHECK.PENDING, at: clock(), note: '' } }), clock());
    const ids = (await managerIds(crew.crewId)).filter((x) => x !== user.userId);
    push(ids, 'CREW_RIDE_TO_CHECK', { title: crew.name, body: `${shortName(user)} wants to host "${fresh.title}". Check it and publish it.`, data: { crewId: crew.crewId, rideId: fresh.rideId } });
    return { ride: fresh, pending: true };
  };

  /** After an edit: a member host's ride that got "ask for a change" goes back to the admins. */
  api.afterEdit = async (ride, crew, member, user) => {
    if (!ride || !ride.crewCheck || ride.crewCheck.state !== CHECK.CHANGES || CR.canManage(member)) return ride;
    const fresh = await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, crewCheck: { ...(cur.crewCheck || {}), state: CHECK.PENDING, at: clock() } }), clock());
    const ids = (await managerIds(crew.crewId)).filter((x) => x !== user.userId);
    push(ids, 'CREW_RIDE_TO_CHECK', { title: crew.name, body: `${shortName(user)} changed "${fresh.title}". Check it again.`, data: { crewId: crew.crewId, rideId: fresh.rideId } });
    return fresh;
  };

  api.register = ({ r, wrap }) => {
    const perUser = (req) => req.user?.userId || req.ip;
    const limiter = (windowMs, limit) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: 'Too many changes. Wait a minute.', code: 'RATE_LIMITED' } });
    const writeLimiter = limiter(60 * 1000, 30);
    const readLimiter = limiter(60 * 1000, 120);
    const noStore = (res) => res.set('Cache-Control', 'no-store');
    const gate = (req, res, next) => (on() ? next() : noStore(res).status(404).json(FEATURE_OFF));
    const withMe = async (req) => {
      const crewId = String(req.params.crewId || '');
      if (!CR.isCrewId(crewId)) return null;
      const crew = await CR.getCrew(soda, crewId);
      if (!crew) return null;
      return { crew, me: await CR.memberOf(soda, crewId, req.user.userId) };
    };
    const settingsView = async (crew, me) => ({
      hostedBy: hostedByOf(crew),
      pillionSeats: clubRides ? await clubRides.pillionDefaultOf(crew) : true,
      canHost: canHostRide(crew, me, true),
      needsCheck: needsCrewCheck(crew, me, true),
      canPublic: !!(me && CR.canManage(me) && clubRides && await clubRides.canHostPublic(crew).catch(() => false)),
      kind: crew.club ? 'club' : 'crew',
    });

    r.get('/crews/:crewId/ride-settings', gate, readLimiter, wrap(async (req, res) => {
      const found = await withMe(req);
      if (!found || !found.me) return noStore(res).status(404).json(NOT_FOUND);
      noStore(res).json({ ok: true, ...(await settingsView(found.crew, found.me)) });
    }));

    r.put('/crews/:crewId/ride-settings', gate, writeLimiter, wrap(async (req, res) => {
      const found = await withMe(req);
      if (!found || !found.me) return res.status(404).json(NOT_FOUND);
      if (!CR.canManage(found.me)) return res.status(403).json(NOT_MANAGER);
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      const settings = { ...(found.crew.settings || {}) };
      if (b.hostedBy !== undefined) {
        if (!HOSTED_BY.includes(b.hostedBy)) return res.status(400).json({ error: 'Pick who can host a ride.', code: 'BAD_HOSTED_BY' });
        settings.ridesHostedBy = b.hostedBy;
      }
      if (b.pillionSeats !== undefined) {
        if (typeof b.pillionSeats !== 'boolean') return res.status(400).json({ error: 'Pillion seats must be on or off.', code: 'BAD_REQUEST' });
        settings.pillionSeats = b.pillionSeats;
      }
      const crew = await CR.patchCrewDoc(soda, found.crew.crewId, { settings }, clock());
      try { Promise.resolve(repo.addAuditEntry && repo.addAuditEntry({ by: req.user.userId, byUserId: req.user.userId, action: 'CREW_RIDE_SETTINGS', target: found.crew.crewId, details: `hostedBy=${settings.ridesHostedBy || 'managers'}`, at: clock() })).catch(() => {}); } catch { /* best effort */ }
      res.json({ ok: true, ...(await settingsView(crew, found.me)) });
    }));

    r.post('/crews/:crewId/rides/:rideId/crew-check', gate, writeLimiter, wrap(async (req, res) => {
      const found = await withMe(req);
      if (!found || !found.me) return res.status(404).json(NOT_FOUND);
      if (!CR.canManage(found.me)) return res.status(403).json(NOT_MANAGER);
      const ride = await CR.getRide(soda, found.crew.crewId, String(req.params.rideId || ''));
      if (!ride || !ride.crewCheck || ride.crewCheck.state === CHECK.OK) return res.status(404).json({ error: 'No ride is waiting for a check.', code: 'NO_CHECK' });
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      let note = '';
      try { note = RR.rideText(b.note, 200, 'Note to the host', { field: 'note' }); } catch (e) { return res.status(e.status || 400).json({ error: e.message, code: e.code, field: 'note' }); }
      const approve = b.approve === true;
      const state = approve ? CHECK.OK : CHECK.CHANGES;
      const fresh = await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, crewCheck: { state, at: clock(), by: req.user.userId, note } }), clock());
      if (approve) {
        push([ride.hostId], 'CLUB_RIDE_CHANGED', { title: fresh.title, body: `${shortName(req.user)} published your ride. The crew can see it now.`, data: { crewId: ride.crewId, rideId: ride.rideId } });
        if (hub) {
          for (const m of await CR.membersOf(soda, ride.crewId)) {
            if (m.userId === ride.hostId || m.userId === req.user.userId) continue;
            notify(m.userId, { type: 'CREW_RIDE_NEW', crewId: ride.crewId, crewName: found.crew.name, rideId: ride.rideId, title: fresh.title, when: require('./club_ride_routes').whenLabel(fresh.startAt) });
          }
        }
      } else {
        push([ride.hostId], 'CLUB_RIDE_CHANGED', { title: fresh.title, body: note ? `An admin asks for a change: ${note}` : 'An admin asks for a change before the crew sees your ride.', data: { crewId: ride.crewId, rideId: ride.rideId } });
      }
      res.json({ ok: true, state });
    }));
  };

  return api;
}

module.exports = { createCrewRideHosting, HOSTED_BY, CHECK, hostedByOf, canHostRide, needsCrewCheck };
