'use strict';
/**
 * v3.62 Road cred HTTP routes (contract: docs/design/v3.62_redesign/CONTRACT_v3.62.md). Rules and storage live in
 * road_cred.js. All routes are WEB (database only) and answer 404 FEATURE_OFF while `roadCred` is off
 * (`PUT /me/road-cred/privacy` also needs `ridingPrivacy`).
 *
 * registerRoadCredRoutes({ r, repo, hub, wrap, flagsOf, roadCredOf }) once, on the authenticated router, after
 * registerCrewRoutes (the /crews switch guard runs first).
 *
 * Privacy: no userId leaves these routes (usernames only); hidden items are { hidden: true }, never a blank or the
 * value; medical data, phone, e-mail and positions are never read here. v3.62 "Who sees what" (src/profile_share.js):
 * level, Road points and patch counts are public; patches and awards on a card are a friends item.
 */
const rateLimit = require('express-rate-limit');
const U = require('./usernames');
const F = require('./friends');
const CR = require('./crews');
const RC = require('./road_cred');
const PS = require('./profile_share');

const OFF = (feature) => ({ error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature });
const NOT_FOUND = { error: 'Crew not found.', code: 'CREW_NOT_FOUND' };
const RIDER_NOT_FOUND = { error: 'Rider not found.', code: 'NOT_FOUND' };

function registerRoadCredRoutes({ r, repo, hub = null, wrap, flagsOf = () => null, roadCredOf = () => null }) {
  const soda = repo.soda;
  const perUser = (req) => req.user?.userId || req.ip;
  const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
  const readLimiter = limiter(60 * 1000, 120, 'Too many requests. Wait a minute.');
  const writeLimiter = limiter(60 * 1000, 40, 'Too many changes. Wait a minute.');
  const noStore = (res) => res.set('Cache-Control', 'no-store');
  const rcOf = () => { const rc = roadCredOf(); if (rc && hub && !rc.hub) rc.hub = hub; return rc; };
  const isOn = (id) => { const fl = flagsOf(); return !!fl && fl.isOn(id); };
  // Off = 404 (the screens behind it do not exist for the app yet).
  const gate = (...ids) => (req, res, next) => {
    const off = ids.find((id) => !isOn(id));
    if (off || !rcOf()) return noStore(res).status(404).json(OFF(off || ids[0]));
    return next();
  };
  const roadCred = gate('roadCred');
  const me = async (req) => U.ensureUsername(repo, await repo.findUserById(req.user.userId)).catch(() => repo.findUserById(req.user.userId));

  r.get('/me/road-cred', roadCred, readLimiter, wrap(async (req, res) => {
    noStore(res).json({ ok: true, ...(await rcOf().meView(req.user.userId, await me(req))) });
  }));

  r.get('/me/road-cred/history', roadCred, readLimiter, wrap(async (req, res) => {
    const before = Number(req.query.before);
    noStore(res).json({ ok: true, ...(await rcOf().history(req.user.userId, { before: Number.isFinite(before) && before > 0 ? before : null })) });
  }));

  // Older v3.62 builds: the audiences are still validated and echoed, and translated into "Who sees what"
  // (src/profile_share.js: "me" turns the matching friends item off). Newer builds use PATCH /me/privacy friendsSee.
  r.put('/me/road-cred/privacy', gate('roadCred', 'ridingPrivacy'), writeLimiter, wrap(async (req, res) => {
    const user = await repo.findUserById(req.user.userId);
    const out = RC.cleanPrivacy(req.body, RC.privacyOf(user));
    if (!out.ok) return res.status(400).json({ error: out.error, code: out.code });
    const friendsSee = PS.friendsFromAudiences(req.body, PS.shareOf(user).friends);
    await repo.updateUser(user.key, { ridingPrivacy: out.privacy, friendsSee });
    noStore(res).json({ ok: true, privacy: out.privacy, friendsSee });
  }));

  r.put('/me/road-cred/pins', roadCred, writeLimiter, wrap(async (req, res) => {
    const ids = req.body && Array.isArray(req.body.badgeIds) ? [...new Set(req.body.badgeIds.map((x) => String(x)))] : null;
    if (!ids) return res.status(400).json({ error: 'Send badgeIds.', code: 'BAD_PINS' });
    if (ids.length > RC.MAX_PINS) return res.status(400).json({ error: `Pin up to ${RC.MAX_PINS} patches.`, code: 'TOO_MANY_PINS' });
    const rc = rcOf();
    const doc = await rc.riderDoc(req.user.userId);
    if (ids.some((id) => !(doc.badges || {})[id])) return res.status(400).json({ error: 'Pin patches you have earned.', code: 'NOT_EARNED' });
    await rc._mutate(req.user.userId, (d) => { d.pins = ids; return d; });
    noStore(res).json({ ok: true, pins: ids });
  }));

  r.post('/me/road-cred/reveal/:badgeId', roadCred, writeLimiter, wrap(async (req, res) => {
    const id = String(req.params.badgeId || '');
    const rc = rcOf();
    const doc = await rc.riderDoc(req.user.userId);
    if (!RC.BADGE_BY_ID.has(id) || !(doc.badges || {})[id]) return res.status(404).json({ error: 'Patch not earned yet.', code: 'NOT_EARNED' });
    await rc._mutate(req.user.userId, (d) => { d.badges[id] = { ...d.badges[id], revealSeen: true }; return d; });
    const x = RC.BADGE_BY_ID.get(id);
    // v3.62: earned, so the real line (`detail`, and `hint` for older apps), never the teaser.
    noStore(res).json({ ok: true, badge: { id, tier: x.tier, name: x.name, hint: x.detail, detail: x.detail, revealSeen: true } });
  }));

  r.put('/me/road-cred/equip', roadCred, writeLimiter, wrap(async (req, res) => {
    const b = req.body && typeof req.body === 'object' && !Array.isArray(req.body) ? req.body : null;
    if (!b) return res.status(400).json({ error: 'Send what to wear.', code: 'BAD_EQUIP' });
    const rc = rcOf();
    const doc = await rc.refreshRider(req.user.userId);
    const unlocks = RC.unlockList(RC.riderLevel(doc.counters, doc.levelHigh).n, doc.badges);
    const patch = {};
    for (const [slot, id] of Object.entries(b)) {
      if (!RC.SLOTS.includes(slot)) return res.status(400).json({ error: `Unknown item: ${String(slot).slice(0, 30)}.`, code: 'BAD_EQUIP' });
      const u = unlocks.find((x) => x.slot === slot && x.id === id);
      if (!u) return res.status(400).json({ error: 'Unknown look.', code: 'BAD_EQUIP' });
      if (!u.unlocked) return res.status(403).json({ error: 'Ride more to unlock this look.', code: 'NOT_UNLOCKED', slot, need: u.hint });
      patch[slot] = id;
    }
    const next = await rc._mutate(req.user.userId, (d) => { d.equipped = { ...RC.DEFAULT_EQUIP, ...(d.equipped || {}), ...patch }; return d; });
    noStore(res).json({ ok: true, equipped: next.equipped });
  }));

  r.get('/me/challenges', roadCred, readLimiter, wrap(async (req, res) => {
    noStore(res).json({ ok: true, ...(await rcOf().challengesFor(req.user.userId)) });
  }));

  r.post('/me/challenges/:id/join', roadCred, writeLimiter, wrap(async (req, res) => {
    const crewId = req.body && typeof req.body.crewId === 'string' ? req.body.crewId : null;
    const out = await rcOf().joinChallenge(req.user.userId, String(req.params.id || ''), { crewId });
    if (!out) return res.status(404).json({ error: 'Challenge not found.', code: 'NOT_FOUND' });
    noStore(res).json({ ok: true, ...out });
  }));

  r.get('/riders/:username/card', roadCred, readLimiter, wrap(async (req, res) => {
    const target = await U.findUserByUsername(repo, String(req.params.username || '').slice(0, 40)).catch(() => null);
    if (!target || target.status === 'BLOCKED') return noStore(res).status(404).json(RIDER_NOT_FOUND);
    if (target.userId !== req.user.userId && await F.blockedEither(soda, req.user.userId, target.userId)) return noStore(res).status(404).json(RIDER_NOT_FOUND);
    noStore(res).json({ ok: true, card: await rcOf().cardFor(req.user.userId, target) });
  }));

  const memberCrew = async (req) => {
    const crewId = String(req.params.crewId || '');
    if (!CR.isCrewId(crewId)) return null;
    const crew = await CR.getCrew(soda, crewId);
    if (!crew || !(await CR.memberOf(soda, crewId, req.user.userId))) return null;
    return crew;
  };

  r.get('/crews/:crewId/leaderboard', roadCred, readLimiter, wrap(async (req, res) => {
    const crew = await memberCrew(req);
    if (!crew) return noStore(res).status(404).json(NOT_FOUND);
    const period = ['week', 'month', 'all'].includes(String(req.query.period)) ? String(req.query.period) : 'all';
    noStore(res).json({ ok: true, crewId: crew.crewId, ...(await rcOf().crewLeaderboard(crew.crewId, req.user.userId, period)), note: 'Speed never counts. Using SOS or having a crash never lowers anything.' });
  }));

  r.get('/crews/:crewId/road-cred', roadCred, readLimiter, wrap(async (req, res) => {
    const crew = await memberCrew(req);
    if (!crew) return noStore(res).status(404).json(NOT_FOUND);
    const rc = rcOf();
    await rc.settleAwards(crew.crewId).catch(() => []);
    noStore(res).json({ ok: true, crewId: crew.crewId, ...(await rc.clubView(crew.crewId, { viewerId: req.user.userId })), roadPoints: await clubPoints(rc, crew.crewId) });
  }));

  /**
   * v3.62 club Road points total: the sum over every member (Road points are public under "Who sees what");
   * `hiddenMembers` stays in the answer for older builds and is always 0.
   */
  async function clubPoints(rc, crewId) {
    const members = await CR.membersOf(soda, crewId);
    const month = RC.monthKey(rc.now());
    let total = 0; let monthTotal = 0; let counted = 0;
    for (const m of members) {
      const u = await repo.findUserById(m.userId).catch(() => null);
      if (!u || u.status === 'BLOCKED') continue;
      const doc = await rc.riderDoc(m.userId);
      total += Number(doc.rp) || 0;
      monthTotal += Number(doc.rpMonth && doc.rpMonth[month]) || 0;
      counted++;
    }
    return { total, month: monthTotal, countedMembers: counted, hiddenMembers: 0 };
  }

  // v3.62 the Road points values table (so the app shows the gateway's numbers instead of a copy).
  r.get('/road-cred/values', roadCred, readLimiter, wrap(async (req, res) => {
    noStore(res).json({ ok: true, ...valuesTable() });
  }));
}

/**
 * v3.62 GET /road-cred/values body: every reason with its points (from RC.POINTS; `variable` where the value comes
 * from the event: challenge rewards, take-backs), its label, its daily cap, and the level tables.
 */
function valuesTable() {
  const VARIABLE = new Set(['challenge_done', 'takeback']);
  const values = Object.entries(RC.POINTS).map(([reason, points]) => ({
    reason, points: VARIABLE.has(reason) ? null : points, variable: VARIABLE.has(reason), label: RC.REASON_TEXT[reason] || reason,
    perDayMax: RC.CAPS[reason] || null, inDailyCap: RC.CAP_GROUP.has(reason), ride: RC.RIDE_REASONS.has(reason),
  }));
  const levels = (list) => list.map((l, i) => ({ n: l.n, name: l.name, needs: RC.cumulativeNeeds(list, i) }));
  return {
    values, dailyCap: { points: RC.CAPS.groupDaily, reasons: [...RC.CAP_GROUP] },
    riderLevels: levels(RC.RIDER_LEVELS), clubLevels: levels(RC.CLUB_LEVELS),
    note: 'Bragging rights only. Speed never earns anything, and SOS or a crash never costs anything.',
  };
}

module.exports = { registerRoadCredRoutes, valuesTable };
