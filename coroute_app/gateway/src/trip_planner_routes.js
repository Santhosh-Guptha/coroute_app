'use strict';
/**
 * v3.62 trip planner routes (service: src/trip_planner.js; API: docs/trip_plans_api_v364.md "Trip planner").
 * All database only = WEB (deploy/route_split.md). Switch `tripPlanner` (default ON): off = 404 FEATURE_OFF.
 *
 *   GET  /trip-templates                                   built-in templates + the carry items they use
 *   GET  /planner/mine                                     my hosted itineraries (Duplicate a past trip)
 *   GET  /planner/:kind/:ownerId/:rideId                   the planner view for this viewer
 *   PUT  /planner/:kind/:ownerId/:rideId                   host: {itinerary?, carry?, luggage?, someDays?}
 *   POST /planner/:kind/:ownerId/:rideId/publish           host: {note?} (change notice after the first publish)
 *   POST /planner/:kind/:ownerId/:rideId/planb             host or trip lead: {day, on}
 *   POST /planner/:kind/:ownerId/:rideId/duplicate         host: {fromKind, fromOwnerId, fromRideId}
 *   POST /planner/:kind/:ownerId/:rideId/nudge             host: {userId}
 *   PUT  /planner/:kind/:ownerId/:rideId/checks            rider: {checks}
 *   PUT  /planner/:kind/:ownerId/:rideId/days              rider: {fromDay, toDay, joinStopId, leaveStopId} | {all:true}
 *   POST /planner/:kind/:ownerId/:rideId/seen              rider: {rev}
 */
const rateLimit = require('express-rate-limit');

function registerTripPlannerRoutes({ r, wrap, plannerOf }) {
  const svc = () => plannerOf();
  const per = (req) => `tpl:${req.user.userId}`;
  const lim = (windowMs, limit, msg) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: per, message: { error: msg, code: 'RATE_LIMITED' } });
  const readLimiter = lim(60000, 120, 'Too many requests. Wait a minute.');
  const writeLimiter = lim(60000, 40, 'Too many changes. Wait a minute.');
  const publishLimiter = lim(3600000, 20, 'You published several times already. Try again later.');
  const noStore = (req, res, next) => { res.set('Cache-Control', 'no-store'); next(); };
  const ready = (req, res, next) => {
    const s = svc();
    if (!s) return res.status(503).json({ error: 'The trip planner is not available right now.', code: 'UNAVAILABLE' });
    if (!s.on()) return res.status(404).json({ error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'tripPlanner' });
    return next();
  };
  const P = '/planner/:kind/:ownerId/:rideId';
  const a = (req) => [req.params.kind, req.params.ownerId, req.params.rideId, req.user];

  r.get('/trip-templates', ready, readLimiter, wrap(async (req, res) => { res.set('Cache-Control', 'private, max-age=3600'); res.json(svc().templates()); }));
  r.get('/planner/mine', ready, noStore, readLimiter, wrap(async (req, res) => res.json({ trips: await svc().mine(req.user) })));
  r.get(P, ready, noStore, readLimiter, wrap(async (req, res) => res.json({ planner: await svc().view(...a(req)) })));
  r.put(P, ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ planner: await svc().save(...a(req), req.body || {}) })));
  r.post(`${P}/publish`, ready, noStore, publishLimiter, wrap(async (req, res) => {
    const out = await svc().publish(...a(req), { note: req.body?.note });
    const { told, ...planner } = out;
    res.json({ planner, told });
  }));
  r.post(`${P}/planb`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ planner: await svc().setPlanB(...a(req), { day: req.body?.day, on: req.body?.on === true }) })));
  r.post(`${P}/duplicate`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ planner: await svc().duplicate(...a(req), req.body || {}) })));
  r.post(`${P}/nudge`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().nudge(...a(req), req.body?.userId))));
  r.put(`${P}/checks`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().setChecks(...a(req), req.body?.checks))));
  r.put(`${P}/days`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().setDays(...a(req), req.body || {}))));
  r.post(`${P}/seen`, ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().seen(...a(req), req.body?.rev))));
}

module.exports = { registerTripPlannerRoutes };
