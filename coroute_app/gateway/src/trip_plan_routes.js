'use strict';
/**
 * v3.64 planned trips: HTTP routes (docs/trip_plans_api_v364.md). The service is convoys.tripPlans (src/trip_plans.js).
 *
 * GET /trips and GET /trips/:tripId are shared with the ride records (routes.js): a plan list needs ?scope=, a plan id
 * is TRP-XXXXXXXX; anything else falls through to the records (next()). Register BEFORE those record routes.
 * Classes (deploy/route_split.md): database only = WEB; start, join-live and heading touch live rooms / sockets = LIVE.
 */
const rateLimit = require('express-rate-limit');
const { TRIP_ID_RE } = require('./trip_plans');

const SCOPES = ['upcoming', 'drafts', 'past'];

function registerTripPlanRoutes({ r, convoys, wrap, ensureProfileComplete, requireVerifiedForNewRide, rideLock = null, markRiding = () => {} }) {
  const svc = () => convoys.tripPlans;
  const per = (req) => `tp:${req.user.userId}`;
  const lim = (windowMs, limit, msg, extra = {}) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: per, message: { error: msg, code: 'RATE_LIMITED' }, ...extra });
  const readLimiter = lim(60000, 120, 'Too many requests. Wait a minute.');
  const writeLimiter = lim(60000, 30, 'Too many changes. Wait a minute.');
  const inviteLimiter = lim(3600000, 30, 'Too many invites. Try again later.');
  const messageLimiter = lim(3600000, 5, 'You sent several messages already. Try again later.');
  const codeLimiter = lim(15 * 60000, 20, 'Too many wrong codes. Try again later.', { skipSuccessfulRequests: true });
  const noStore = (req, res, next) => { res.set('Cache-Control', 'no-store'); next(); };
  const id = (req) => String(req.params.tripId || '');
  const ready = (req, res, next) => (svc() ? next() : res.status(503).json({ error: 'Trip plans are not available right now.', code: 'UNAVAILABLE' }));

  r.get('/trips', (req, res, next) => (SCOPES.includes(String(req.query.scope || '')) ? next() : next('route')), ready, noStore, readLimiter,
    wrap(async (req, res) => res.json({ trips: await svc().listFor(req.user.userId, String(req.query.scope)) })));
  r.get('/trips/by-code/:code', ready, noStore, codeLimiter, wrap(async (req, res) => res.json({ trip: await svc().previewByCode(req.params.code, req.user.userId) })));
  r.get('/trips/:tripId', (req, res, next) => (TRIP_ID_RE.test(id(req)) ? next() : next('route')), ready, noStore, readLimiter,
    wrap(async (req, res) => res.json({ trip: await svc().get(id(req), req.user.userId) })));
  r.patch('/trips/:tripId', ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ trip: await svc().update(id(req), req.user, req.body || {}) })));
  r.post('/trips/:tripId/invite', ready, noStore, inviteLimiter, wrap(async (req, res) => res.json(await svc().invite(id(req), req.user, req.body || {}))));
  r.post('/trips/:tripId/rsvp', ready, noStore, writeLimiter, wrap(async (req, res) => {
    const b = req.body || {};
    if (b.rsvp === 'going') await requireVerifiedForNewRide(req); // after the grace period, as for joining a ride
    res.json({ trip: await svc().rsvp(id(req), req.user, { rsvp: b.rsvp, code: b.code }) });
  }));
  r.post('/trips/:tripId/leave', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().leave(id(req), req.user))));
  r.post('/trips/:tripId/cohost', ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ trip: await svc().setCohost(id(req), req.user, req.body?.userId) })));
  r.post('/trips/:tripId/cancel', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().cancel(id(req), req.user, { note: req.body?.note }))));
  r.post('/trips/:tripId/late', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().late(id(req), req.user, req.body?.etaMin))));
  r.post('/trips/:tripId/message', ready, noStore, messageLimiter, wrap(async (req, res) => res.json(await svc().message(id(req), req.user, req.body?.text))));
  r.put('/trips/:tripId/prefs', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().setPrefs(id(req), req.user, req.body || {}))));
  // v3.57.7 pre-ride checklist (database; the nudge pushes one rider).
  r.put('/trips/:tripId/checklist', ready, noStore, writeLimiter, wrap(async (req, res) => res.json({ trip: await svc().setChecklist(id(req), req.user, req.body?.items) })));
  r.put('/trips/:tripId/checks', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().setChecks(id(req), req.user, req.body?.checks))));
  r.post('/trips/:tripId/nudge', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().nudge(id(req), req.user, req.body?.userId))));
  // LIVE: live rooms and sockets.
  r.post('/trips/:tripId/heading', ready, noStore, writeLimiter, wrap(async (req, res) => res.json(await svc().heading(id(req), req.user, req.body?.on === true))));
  r.post('/trips/:tripId/start', ready, noStore, writeLimiter, wrap(async (req, res) => {
    await ensureProfileComplete(req);
    if (rideLock) await rideLock.assertCanRide(req.user.userId, req.sessionSid, { reason: 'start' });
    const out = await svc().start(id(req), req.user, { day: req.body?.day }); // v3.62 trip planner: Start Day N
    markRiding(req, out.convoy);
    res.json(out);
  }));
  r.post('/trips/:tripId/join-live', ready, noStore, writeLimiter, wrap(async (req, res) => {
    await ensureProfileComplete(req);
    await requireVerifiedForNewRide(req);
    if (rideLock) await rideLock.assertCanRide(req.user.userId, req.sessionSid, { reason: 'join' });
    const out = await svc().joinLive(id(req), req.user, req.body?.rider || {});
    markRiding(req, out.convoy);
    res.json(out);
  }));
}

module.exports = { registerTripPlanRoutes };
