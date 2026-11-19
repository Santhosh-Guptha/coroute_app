'use strict';
/**
 * v3.63 in-app update control (web admin > Configuration > App update). The admin sets, without a VM edit or restart:
 *   minBuild      builds below it MUST update (the app shows the update screen; never during a ride or an SOS:
 *                 the app waits until the ride is over)
 *   latestBuild   builds below it are ASKED to update (a dismissible banner, at most once a day)
 *   message       optional short text shown on the update screen / banner (max 200 chars)
 * Stored in subscription_config k='app_update'. Not saved yet = the VM values MIN_APP_BUILD / LATEST_APP_BUILD.
 * The effective minBuild is never lower than MIN_APP_BUILD from the VM (a hard floor the admin cannot undo by mistake).
 * GET /api/meta carries minBuild / latestBuild / updateMessage (the app reads it at start, on resume and every 6 h).
 * GET|PUT /api/admin/app-update (MASTER_ADMIN to save, audited); the page shows how many riders a value would lock out.
 */
const rateLimit = require('express-rate-limit');
const config = require('./config');
const { COLLECTIONS: C } = require('./oracle/repo');

const DOC_KEY = 'app_update';
const TTL_MS = 30000;
const cache = new WeakMap();

function clean(raw) {
  const floor = Math.max(0, Number(config.minAppBuild) || 0);
  const r = raw && typeof raw === 'object' ? raw : null;
  const min = r && Number.isInteger(r.minBuild) ? r.minBuild : floor;
  const latest = r && Number.isInteger(r.latestBuild) ? r.latestBuild : Math.max(Number(config.latestAppBuild) || 0, min);
  return {
    minBuild: Math.max(floor, min),
    latestBuild: Math.max(Math.max(floor, min), latest),
    message: r && typeof r.message === 'string' ? r.message.slice(0, 200) : '',
    saved: !!r, updatedAt: (r && r.updatedAt) || 0, updatedBy: (r && r.updatedBy) || '', vmFloor: floor,
  };
}

function forRepo(repo) {
  const soda = repo.soda;
  let st = cache.get(soda);
  if (!st) { st = { at: 0, v: clean(null) }; cache.set(soda, st); }
  const api = {
    now() { if (Date.now() - st.at > TTL_MS) api.get().catch(() => {}); return st.v; },
    async get() {
      if (Date.now() - st.at < TTL_MS) return st.v;
      try {
        const r = await soda.findOne(C.subscriptionConfig, { k: DOC_KEY });
        st.v = clean(r ? r.value : null); st.at = Date.now();
      } catch { /* keep the last known */ }
      return st.v;
    },
    async save({ minBuild, latestBuild, message }, by) {
      const doc = { k: DOC_KEY, minBuild, latestBuild: Math.max(minBuild, latestBuild), message: String(message || '').trim().slice(0, 200), updatedAt: Date.now(), updatedBy: String(by || 'admin').slice(0, 120) };
      await soda.upsertBy(C.subscriptionConfig, { k: DOC_KEY }, doc);
      st.v = clean(doc); st.at = Date.now();
      return st.v;
    },
    _reset() { st.at = 0; },
  };
  return api;
}

function registerAppUpdateRoutes({ r, repo, auth, wrap, requireAdmin }) {
  const au = forRepo(repo);
  const lim = rateLimit({ windowMs: 60 * 1000, limit: 20, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: (req) => `au:${req.user ? req.user.userId : req.ip}` });
  const view = async () => {
    const v = await au.get();
    const builds = auth && typeof auth.appBuilds === 'function' ? await auth.appBuilds({ days: 30, minBuild: v.minBuild, latestBuild: v.latestBuild }).catch(() => null) : null;
    return { ok: true, ...v, builds };
  };
  r.get('/admin/app-update', requireAdmin, wrap(async (req, res) => { res.set('Cache-Control', 'no-store').json(await view()); }));
  r.put('/admin/app-update', requireAdmin, lim, wrap(async (req, res) => {
    if (!req.user || req.user.role !== 'MASTER_ADMIN') return res.status(403).json({ error: 'Only a master admin can change the app update rule.', code: 'FORBIDDEN' });
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    const minBuild = Number(b.minBuild), latestBuild = Number(b.latestBuild);
    if (!Number.isInteger(minBuild) || minBuild < 0 || minBuild > 999999) return res.status(400).json({ error: 'Minimum build must be a whole number.', code: 'BAD_BUILD', field: 'minBuild' });
    if (!Number.isInteger(latestBuild) || latestBuild < 0 || latestBuild > 999999) return res.status(400).json({ error: 'Latest build must be a whole number.', code: 'BAD_BUILD', field: 'latestBuild' });
    if (b.message !== undefined && typeof b.message !== 'string') return res.status(400).json({ error: 'Message must be text.', code: 'BAD_MESSAGE' });
    if (minBuild < (Number(config.minAppBuild) || 0)) return res.status(400).json({ error: `The server requires at least build ${config.minAppBuild} (MIN_APP_BUILD).`, code: 'BELOW_FLOOR', field: 'minBuild' });
    const by = req.user.email || req.user.userId;
    const before = await au.get();
    await au.save({ minBuild, latestBuild, message: b.message || '' }, by);
    // v3.64 push (src/push_events.js): a newer latest build is announced once to phones on an older build.
    if (latestBuild > (Number(before.latestBuild) || 0)) { try { require('./push_events').bus.emit('appUpdate', { latestBuild }); } catch { /* never in the way */ } }
    if (typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({ by, byUserId: req.user.userId, action: 'app.update.rule', target: 'app_update', details: { from: { minBuild: before.minBuild, latestBuild: before.latestBuild }, to: { minBuild, latestBuild } }, at: Date.now() }).catch(() => {});
    }
    res.json(await view());
  }));
}

module.exports = { forRepo, registerAppUpdateRoutes, clean, DOC_KEY };
