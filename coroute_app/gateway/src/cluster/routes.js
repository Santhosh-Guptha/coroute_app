'use strict';
/**
 * v3.57.9 cluster placement routes (docs/CLUSTER_PLACEMENT.md).
 *   POST /api/cluster/heartbeat        node agent report (X-Cluster-Token: CLUSTER_TOKEN)        -> {ok, approved}
 *   GET  /api/cluster/caddy            the entrance's Caddy snippets (X-Cluster-Token)           -> {version, hash, matchers, web, voice}
 *   GET  /api/admin/cluster            nodes, measured load, placement, suggestion, fit matrix (admin)
 *   PUT  /api/admin/cluster/placement  {services: {serviceId: [nodeId...]}} (admin, audited)
 *   POST /api/admin/cluster/apply-suggestion                                                    (admin, audited)
 *   POST /api/admin/cluster/rollback   {version}                                                 (admin, audited)
 *   PUT  /api/admin/cluster/settings   {auto, allowHomeVoice, minGain}                           (admin, audited)
 *   PUT  /api/admin/cluster/nodes/:id  {approved, retired, cloud, addr, label, cpuUnits, resetMachine} (admin, audited)
 *   DELETE /api/admin/cluster/nodes/:id                                                         (admin, audited)
 */
const crypto = require('crypto');
const express = require('express');
const rateLimit = require('express-rate-limit');

function tokenOk(req, token) {
  const got = String(req.get('x-cluster-token') || '');
  if (!token || token.length < 24 || got.length !== token.length) return false;
  return crypto.timingSafeEqual(Buffer.from(got), Buffer.from(token));
}

function clusterRouters({ cluster, config, requireAuth, requireAdmin, gate, audit = () => {} }) {
  const fail = (res, e) => res.status(e.status || 500).json({ error: e.status ? e.message : 'Something went wrong.', code: e.code || 'ERROR', ...(e.errors ? { errors: e.errors } : {}) });
  const wrap = (fn) => (req, res) => Promise.resolve(fn(req, res)).catch((e) => fail(res, e));

  const node = express.Router();
  node.use(express.json({ limit: '32kb' }));
  node.use(rateLimit({ windowMs: 60000, limit: 30, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: (req) => `cl:${req.ip}`,
    message: { error: 'Too many reports.', code: 'RATE_LIMITED' } }));
  node.use((req, res, next) => {
    res.set('Cache-Control', 'no-store');
    if (!tokenOk(req, config.clusterToken)) return res.status(401).json({ error: 'Not a CoRoute node.', code: 'CLUSTER_TOKEN' });
    return next();
  });
  node.post('/heartbeat', wrap(async (req, res) => res.json(await cluster.heartbeat(req.body || {}))));
  node.get('/caddy', wrap(async (req, res) => res.json(await cluster.caddy())));

  const admin = express.Router();
  admin.use(express.json({ limit: '64kb' }));
  admin.use(requireAuth(gate), requireAdmin);
  admin.get('/', wrap(async (req, res) => res.json(await cluster.overview())));
  admin.put('/placement', wrap(async (req, res) => {
    const out = await cluster.savePlacement((req.body || {}).services, req.user.email || req.user.userId);
    await audit(req, 'cluster.placement', String(out.version), { services: Object.keys(out.services).length });
    res.json({ placement: out });
  }));
  admin.post('/apply-suggestion', wrap(async (req, res) => {
    const o = await cluster.overview();
    const services = { ...o.suggestion.placement };
    delete services.live;
    const out = await cluster.savePlacement(services, req.user.email || req.user.userId);
    await audit(req, 'cluster.placement_suggested', String(out.version), { worstPct: o.suggestion.worstPct });
    res.json({ placement: out });
  }));
  admin.post('/rollback', wrap(async (req, res) => {
    const cur = await cluster.placement();
    const v = Number((req.body || {}).version);
    const h = cur.history.find((x) => x.version === v);
    if (!h) return res.status(404).json({ error: 'That version is not kept any more.', code: 'NO_VERSION' });
    const out = await cluster.savePlacement(h.services, req.user.email || req.user.userId);
    await audit(req, 'cluster.placement_rollback', String(out.version), { to: v });
    return res.json({ placement: out });
  }));
  admin.put('/settings', wrap(async (req, res) => {
    const out = await cluster.setSettings(req.body || {}, req.user.email || req.user.userId);
    await audit(req, 'cluster.settings', null, { auto: out.auto, allowHomeVoice: out.allowHomeVoice, minGain: out.minGain });
    res.json({ settings: out });
  }));
  admin.put('/nodes/:id', wrap(async (req, res) => {
    const out = await cluster.updateNode(req.params.id, req.body || {});
    await audit(req, 'cluster.node', req.params.id, { approved: out.approved, retired: out.retired, cloud: out.cloud, addr: !!out.addr });
    res.json({ node: out });
  }));
  admin.delete('/nodes/:id', wrap(async (req, res) => {
    const out = await cluster.removeNode(req.params.id);
    await audit(req, 'cluster.node_removed', req.params.id, {});
    res.json(out);
  }));
  return { node, admin };
}

module.exports = { clusterRouters, tokenOk };
