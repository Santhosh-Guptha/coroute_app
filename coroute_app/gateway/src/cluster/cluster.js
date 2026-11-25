'use strict';
/**
 * v3.57.9 cluster placement (docs/CLUSTER_PLACEMENT.md): which node handles which service, decided by the admin in
 * the web admin (Servers → Cluster), suggested by the planner from what every node reports.
 *
 *  - Registry: every gateway node reports itself every 15 s (machine stats + its own measured load per service).
 *    Any other machine (a Raspberry Pi, a spare VM) runs deploy/agent/coroute_node_agent.js, which POSTs the same
 *    report to /api/cluster/heartbeat with CLUSTER_TOKEN. A new machine is "waiting for approval" until an admin
 *    approves it and gives it its route address (private / WireGuard IP). Online = reported in the last 45 s.
 *  - Placement: { serviceId: [nodeId, ...] } (order = preference), versioned, audited, last 20 kept. Applied by:
 *      web routes  Caddy on the entrance (vm1) imports the snippet from GET /api/cluster/caddy
 *                  (deploy/cluster/apply_placement.sh, every 30 s; validated before reload; the gateway's own default
 *                  routing stays as the last fallback, so a wrong or empty placement can never cut a route);
 *      jobs        JobLease asks shouldRunJob(): placed nodes are preferred, others take over when they are gone;
 *      voice       Caddy sends /voice to the placed voice node (src/voice_node.js);
 *      live        shown and measured only (moving it is a planned switchover).
 *  - Auto mode (off by default): every 5 min the suggestion replaces the placement when a placed node is gone or the
 *    busiest node would drop by MIN_GAIN points (no flapping).
 * Never touches SOS, crash or emergency text paths.
 */
const crypto = require('crypto');
const os = require('os');
const { SERVICES, serviceOf, serviceOfJob, serviceOfRouteClass } = require('./catalog');
const P = require('./planner');
const stats = require('./node_stats');

const NODES = 'cluster_nodes';
const STATE = 'cluster_state';
const ONLINE_MS = 45000;
const NAME_RE = /^[a-z0-9][a-z0-9-]{0,30}$/;
const ADDR_RE = /^(10|172|192|100)\.\d{1,3}\.\d{1,3}\.\d{1,3}$/;

const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars
const num = (v, lo, hi) => { if (v === null || v === undefined || v === '') return null; const n = Number(v); return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : null; };

class Cluster {
  constructor({ soda, config = {}, metrics = null, hub = null, nodeName = os.hostname(), role = 'all', clock = Date.now, logger = console } = {}) {
    this.soda = soda; this.config = config; this.metrics = metrics; this.hub = hub; this.self = nodeName; this.role = role;
    this.clock = clock; this.log = logger;
    this.ready = null;
    this.cache = { at: 0, placement: null, nodes: null };
    this.prevRoute = null; // last cumulative per-route-class counters of this node
    this.timer = null;
  }

  async ensure() {
    if (!this.ready) {
      this.ready = (async () => {
        await this.soda.ensureCollection(NODES);
        await this.soda.ensureCollection(STATE);
        await this.soda.ensureIndex(NODES, { name: 'cluster_nodes_id_ux', unique: true, fields: [{ path: 'nodeId' }] });
        await this.soda.ensureIndex(STATE, { name: 'cluster_state_id_ux', unique: true, fields: [{ path: 'id' }] });
      })().catch((e) => { this.ready = null; throw e; });
    }
    return this.ready;
  }

  // ------------------------------------------------------------------ registry
  /** This node's load per service since the last report: requests/s and handler seconds/s (from src/metrics.js). */
  _selfRates() {
    const m = this.metrics;
    if (!m || !m.httpDuration) return {};
    const cur = {};
    for (const [k, s] of m.httpDuration.series) {
      const r = /route="([^"]*)"/.exec(k);
      const svc = serviceOfRouteClass(r ? r[1] : '/');
      const c = cur[svc] || (cur[svc] = { n: 0, sec: 0 });
      c.n += s.count; c.sec += s.sum;
    }
    const t = this.clock();
    const prev = this.prevRoute;
    this.prevRoute = { t, cur };
    if (!prev || t <= prev.t) return {};
    const dt = (t - prev.t) / 1000;
    const out = {};
    for (const [svc, c] of Object.entries(cur)) {
      const p = prev.cur[svc] || { n: 0, sec: 0 };
      out[svc] = { rps: Math.max(0, (c.n - p.n) / dt), busy: Math.max(0, (c.sec - p.sec) / dt) };
    }
    const hs = this.hub && this.hub.stats;
    if (hs) {
      out.live = { ...(out.live || { rps: 0, busy: 0 }), sockets: Number(this.hub.wss && this.hub.wss.clients ? this.hub.wss.clients.size : 0) || 0 };
      if (Number.isFinite(hs.voiceSpeakers)) out.voice = { ...(out.voice || { rps: 0, busy: 0 }), streams: hs.voiceSpeakers };
    }
    return out;
  }

  /** The report of this gateway process (written straight to the database; no HTTP). */
  async reportSelf() {
    try {
      const snap = stats.snapshot();
      const mu = process.memoryUsage();
      await this._upsert({
        nodeId: this.self, kind: 'gateway', role: this.role, version: this.config.version || process.env.npm_package_version || '',
        snap, process: { rssMb: Math.round(mu.rss / 1048576), heapMb: Math.round(mu.heapUsed / 1048576) }, rates: this._selfRates(),
        machine: this._machineHash(),
      }, { trusted: true });
    } catch (e) { this.log.warn?.(`[cluster] self report: ${e.message}`); }
  }

  _machineHash() {
    let id = '';
    try { id = require('fs').readFileSync('/etc/machine-id', 'utf8').trim(); } catch { id = os.hostname(); }
    return crypto.createHash('sha256').update(`coroute|${id}`).digest('hex').slice(0, 24);
  }

  start() {
    if (this.timer) return;
    this.reportSelf();
    this.timer = setInterval(() => this.reportSelf(), 15000);
    if (this.timer.unref) this.timer.unref();
  }
  stop() { clearInterval(this.timer); this.timer = null; }

  /** POST /api/cluster/heartbeat from a node agent (token already checked). Returns { ok, approved, nodeId }. */
  async heartbeat(body = {}) {
    const nodeId = String(body.nodeId || '').trim().toLowerCase();
    if (!NAME_RE.test(nodeId)) throw Object.assign(new Error('Give the node a short name (a-z, 0-9, -).'), { status: 422, code: 'BAD_NODE' });
    const machine = /^[a-f0-9]{24}$/.test(String(body.machine || '')) ? body.machine : '';
    const doc = await this._upsert({
      nodeId, kind: body.kind === 'gateway' ? 'gateway' : 'agent', role: String(body.role || '').slice(0, 16), version: String(body.version || '').slice(0, 24),
      snap: this._cleanSnap(body.snap), process: null, rates: this._cleanRates(body.rates), machine, services: Array.isArray(body.services) ? body.services.slice(0, 20).map(String) : [],
    }, { trusted: false });
    return { ok: true, nodeId, approved: !!doc.approved, retired: !!doc.retired };
  }

  _cleanSnap(s) {
    const x = s && typeof s === 'object' ? s : {};
    const cpu = x.cpu || {}; const mem = x.mem || {}; const disk = x.disk || {};
    return {
      hostname: String(x.hostname || '').slice(0, 63), arch: String(x.arch || '').slice(0, 12), platform: String(x.platform || '').slice(0, 12),
      board: String(x.board || '').slice(0, 80), isPi: x.isPi === true,
      cpu: { cores: num(cpu.cores, 1, 256) || 1, model: String(cpu.model || '').slice(0, 80), mhz: num(cpu.mhz, 0, 10000) || 0, busy: num(cpu.busy, 0, 1), load1: num(cpu.load1, 0, 999), load5: num(cpu.load5, 0, 999) },
      mem: { totalMb: num(mem.totalMb, 0, 4194304) || 0, availableMb: num(mem.availableMb, 0, 4194304) || 0, swapTotalMb: num(mem.swapTotalMb, 0, 4194304) || 0, swapFreeMb: num(mem.swapFreeMb, 0, 4194304) || 0 },
      disk: { totalGb: num(disk.totalGb, 0, 1e6), freeGb: num(disk.freeGb, 0, 1e6) },
      tempC: num(x.tempC, -40, 150), uptimeS: num(x.uptimeS, 0, 1e9) || 0,
      addresses: Object.fromEntries(Object.entries(x.addresses || {}).slice(0, 8).filter(([, v]) => ADDR_RE.test(String(v))).map(([k, v]) => [String(k).slice(0, 15), String(v)])),
      node: String(x.node || '').slice(0, 16),
    };
  }

  _cleanRates(r) {
    const out = {};
    for (const [k, v] of Object.entries(r && typeof r === 'object' ? r : {})) {
      if (!serviceOf(k) || !v || typeof v !== 'object') continue;
      out[k] = { rps: num(v.rps, 0, 1e6) || 0, busy: num(v.busy, 0, 1e4) || 0, ...(v.sockets != null ? { sockets: num(v.sockets, 0, 1e7) } : {}), ...(v.streams != null ? { streams: num(v.streams, 0, 1e6) } : {}) };
    }
    return out;
  }

  async _upsert(rep, { trusted }) {
    await this.ensure();
    const t = this.clock();
    const row = await this.soda.findOne(NODES, { nodeId: rep.nodeId });
    const prev = row ? row.value : null;
    if (prev && prev.machine && rep.machine && prev.machine !== rep.machine && !trusted) {
      throw Object.assign(new Error('Another machine already uses this node name.'), { status: 409, code: 'NODE_NAME_TAKEN' });
    }
    const snap = this._cleanSnap(rep.snap);
    // Availability: minutes seen in the last 7 days (for the reliability of home nodes).
    const seenMin = prev && t - (prev.lastSeenAt || 0) < 120000 ? (prev.seenMin || 0) + (t - prev.lastSeenAt) / 60000 : (prev ? prev.seenMin || 0 : 0);
    const firstSeenAt = prev ? prev.firstSeenAt : t;
    const windowMin = Math.max(1, Math.min(7 * 1440, (t - firstSeenAt) / 60000));
    const doc = {
      ...(prev || {}), nodeId: rep.nodeId, kind: rep.kind, role: rep.role, version: rep.version, snap, process: rep.process, rates: rep.rates,
      machine: (prev && prev.machine) || rep.machine || '', services: rep.services || (prev && prev.services) || [],
      lastSeenAt: t, firstSeenAt, seenMin: Math.min(seenMin, windowMin), reliability: Math.round(Math.min(1, seenMin / windowMin) * 100) / 100,
      approved: prev ? !!prev.approved : !!trusted, retired: prev ? !!prev.retired : false,
      cloud: prev && typeof prev.cloud === 'boolean' ? prev.cloud : !snap.isPi,
      addr: prev && prev.addr ? prev.addr : (trusted ? this._guessAddr(snap) : ''),
      label: prev && prev.label ? prev.label : rep.nodeId,
    };
    if (row) await this.soda.replace(NODES, row.key, doc); else await this.soda.insert(NODES, doc);
    this.cache.at = 0;
    return doc;
  }

  /** A gateway node's route address: its WireGuard address, else its private address. */
  _guessAddr(snap) {
    const a = snap.addresses || {};
    return a.wg0 || Object.values(a).find((v) => ADDR_RE.test(v)) || '';
  }

  async nodes() {
    await this.ensure();
    const t = this.clock();
    const rows = (await this.soda.query(NODES, {}, { limit: 200 })).map((r) => r.value);
    return rows.map((n) => ({ ...n, online: !n.retired && t - (n.lastSeenAt || 0) < ONLINE_MS }));
  }

  /** Node shape for the planner. */
  _plannerNodes(list, liveId) {
    return list.filter((n) => !n.retired).map((n) => ({
      id: n.nodeId, name: n.label || n.nodeId, cloud: !!n.cloud, approved: !!n.approved, online: !!n.online, isPi: !!(n.snap && n.snap.isPi),
      board: n.snap ? n.snap.board : '', cores: n.snap ? n.snap.cpu.cores : 1, mhz: n.snap ? n.snap.cpu.mhz : 0,
      memTotalMb: n.snap ? n.snap.mem.totalMb : 0, memAvailableMb: n.snap ? n.snap.mem.availableMb : 0, diskFreeGb: n.snap ? n.snap.disk.freeGb : null,
      cpuBusy: n.snap ? n.snap.cpu.busy : null, tempC: n.snap ? n.snap.tempC : null, reliability: n.reliability, cpuUnits: n.cpuUnits,
      live: n.nodeId === liveId,
    }));
  }

  /** Measured load per service, summed over the nodes that report it (cpu units ≈ handler busy seconds per second). */
  measured(list) {
    const out = {};
    for (const n of list) {
      if (!n.online) continue;
      for (const [svc, r] of Object.entries(n.rates || {})) {
        const o = out[svc] || (out[svc] = { cpu: 0, rps: 0, sockets: 0, streams: 0 });
        o.cpu += (r.busy || 0) * 0.5; o.rps += r.rps || 0; o.sockets += r.sockets || 0; o.streams += r.streams || 0;
      }
    }
    if (out.live) out.live.cpu += out.live.sockets * 0.0004; // position fan-out per connected rider
    if (out.voice) { out.voice.cpu += out.voice.streams * 0.01; out.voice.netMbps = out.voice.streams * 0.4; }
    return out;
  }

  // ------------------------------------------------------------------ placement
  async _state(id) {
    await this.ensure();
    const r = await this.soda.findOne(STATE, { id });
    return r ? { ...r.value, key: r.key } : null;
  }
  async _saveState(id, value) {
    const cur = await this._state(id);
    const doc = { ...value, id };
    if (cur) await this.soda.replace(STATE, cur.key, doc); else await this.soda.insert(STATE, doc);
    this.cache.at = 0;
    return doc;
  }

  async settings() {
    const s = (await this._state('settings')) || {};
    return { auto: s.auto === true, allowHomeVoice: s.allowHomeVoice === true, minGain: Number.isFinite(s.minGain) ? s.minGain : 15 };
  }
  async setSettings(p = {}, by = 'admin') {
    const cur = await this.settings();
    const next = {
      auto: typeof p.auto === 'boolean' ? p.auto : cur.auto,
      allowHomeVoice: typeof p.allowHomeVoice === 'boolean' ? p.allowHomeVoice : cur.allowHomeVoice,
      minGain: num(p.minGain, 5, 60) ?? cur.minGain,
      updatedBy: by, updatedAt: this.clock(),
    };
    await this._saveState('settings', next);
    return next;
  }

  async placement() {
    const p = await this._state('placement');
    return p ? { version: p.version || 0, services: p.services || {}, updatedBy: p.updatedBy || '', updatedAt: p.updatedAt || 0, history: p.history || [] }
      : { version: 0, services: {}, updatedBy: '', updatedAt: 0, history: [] };
  }

  /** Saves an admin's (or the auto mode's) placement after the checks. Returns the new placement. */
  async savePlacement(services, by = 'admin') {
    const list = await this.nodes();
    const opts = await this.settings();
    const pn = this._plannerNodes(list, this._liveId(list));
    const clean = {};
    for (const [sid, ids] of Object.entries(services || {})) {
      if (!serviceOf(sid) || serviceOf(sid).kind === 'live') continue; // live is never placed by a click
      clean[sid] = (Array.isArray(ids) ? ids : []).map((x) => String(x).toLowerCase()).filter(Boolean);
    }
    const errs = P.validate(clean, pn, opts);
    if (errs.length) throw Object.assign(new Error(errs.join(' ')), { status: 422, code: 'BAD_PLACEMENT', errors: errs });
    const cur = await this.placement();
    const history = [{ version: cur.version, services: cur.services, updatedBy: cur.updatedBy, updatedAt: cur.updatedAt }, ...cur.history].filter((h) => h.version > 0).slice(0, 20);
    const next = { version: cur.version + 1, services: clean, updatedBy: by, updatedAt: this.clock(), history };
    await this._saveState('placement', next);
    return next;
  }

  _liveId(list) {
    const live = list.filter((n) => n.online && n.kind === 'gateway' && (n.role === 'live' || n.role === 'all'));
    return (live.find((n) => n.role === 'live') || live[0] || {}).nodeId || null;
  }

  /** Everything the admin page shows. */
  async overview() {
    const list = await this.nodes();
    const opts = await this.settings();
    const liveId = this._liveId(list);
    const pn = this._plannerNodes(list, liveId);
    const measured = this.measured(list);
    const current = await this.placement();
    // Unplaced services run where the default routing sends them (the web node, else the live node): count them
    // there, so "busiest node now" and the suggestion are compared on the same work.
    const webNode = (list.find((n) => n.online && n.kind === 'gateway' && n.role === 'web') || {}).nodeId || liveId;
    const eff = this._effective(current.services, list);
    const withDefaults = { live: liveId ? [liveId] : [] };
    for (const s of SERVICES) {
      if (s.kind === 'live' || s.kind === 'tool') continue;
      withDefaults[s.id] = (eff[s.id] && eff[s.id].length) ? eff[s.id] : (s.kind === 'voice' ? (liveId ? [liveId] : []) : (webNode ? [webNode] : []));
    }
    const curLoad = P.loadOf(withDefaults, pn, measured);
    const suggestion = P.suggest(pn, measured, opts);
    return {
      self: this.self, liveNode: liveId, settings: opts,
      services: SERVICES.map((s) => ({ id: s.id, name: s.name, kind: s.kind, about: s.about, cloudOnly: !!s.cloudOnly, pinned: !!s.pinned })),
      nodes: list.map((n) => ({ ...n, capacity: P.capacity(this._plannerNodes([n], liveId)[0] || {}) })).sort((a, b) => a.nodeId.localeCompare(b.nodeId)),
      measured, placement: current, currentLoad: curLoad, suggestion, fit: P.fitMatrix(pn, measured, opts),
      effective: this._effective(current.services, list),
    };
  }

  /** The placement as it is applied right now: offline / unapproved / addressless nodes dropped. */
  _effective(services, list) {
    const byId = new Map(list.map((n) => [n.nodeId, n]));
    const out = {};
    for (const [sid, ids] of Object.entries(services || {})) {
      out[sid] = ids.filter((id) => { const n = byId.get(id); return n && n.online && n.approved && !n.retired && n.addr; });
    }
    return out;
  }

  async updateNode(nodeId, p = {}) {
    await this.ensure();
    const row = await this.soda.findOne(NODES, { nodeId: String(nodeId || '') });
    if (!row) throw Object.assign(new Error('Node not found.'), { status: 404, code: 'NODE_NOT_FOUND' });
    const n = { ...row.value };
    if (typeof p.approved === 'boolean') n.approved = p.approved;
    if (typeof p.retired === 'boolean') n.retired = p.retired;
    if (typeof p.cloud === 'boolean') n.cloud = p.cloud;
    if (p.addr !== undefined) {
      if (p.addr && !ADDR_RE.test(String(p.addr))) throw Object.assign(new Error('Use the private or WireGuard address (10.x, 172.x, 192.168.x, 100.x).'), { status: 422, code: 'BAD_ADDR' });
      n.addr = String(p.addr || '');
    }
    if (p.label !== undefined) n.label = String(p.label || n.nodeId).replace(/[^\w .-]/g, '').slice(0, 30) || n.nodeId;
    if (p.cpuUnits !== undefined) n.cpuUnits = p.cpuUnits === null ? undefined : num(p.cpuUnits, 0.1, 128);
    if (p.resetMachine === true) n.machine = '';
    await this.soda.replace(NODES, row.key, n);
    this.cache.at = 0;
    return n;
  }

  async removeNode(nodeId) {
    await this.ensure();
    const row = await this.soda.findOne(NODES, { nodeId: String(nodeId || '') });
    if (!row) return { ok: true };
    if (row.value.kind === 'gateway' && Date.now() - (row.value.lastSeenAt || 0) < ONLINE_MS) throw Object.assign(new Error('A running gateway node cannot be removed (retire it first).'), { status: 409, code: 'NODE_RUNNING' });
    await this.soda.remove(NODES, row.key);
    this.cache.at = 0;
    return { ok: true };
  }

  // ------------------------------------------------------------------ applying
  async _cached() {
    const t = this.clock();
    if (t - this.cache.at < 15000 && this.cache.placement) return this.cache;
    const [placement, nodes] = await Promise.all([this.placement(), this.nodes()]);
    this.cache = { at: t, placement, nodes };
    return this.cache;
  }

  /**
   * JobLease hook: true = this node is a placed node for the job's service, false = another online node is placed,
   * null = no placement for it (role preference as before). Never throws (null on error).
   */
  async shouldRunJob(name) {
    try {
      const svc = serviceOfJob(name);
      if (!svc) return null;
      const c = await this._cached();
      const eff = this._effective(c.placement.services, c.nodes)[svc] || [];
      if (!eff.length) return null;
      return eff.includes(this.self);
    } catch { return null; }
  }
  /** Sync version for JobLease (_preferred is synchronous): uses the last cached answer, refreshes in the background. */
  jobPreference(name) {
    const svc = serviceOfJob(name);
    if (!svc || !this.cache.placement) { this._cached().catch(() => {}); return null; }
    if (this.clock() - this.cache.at > 15000) this._cached().catch(() => {});
    const eff = this._effective(this.cache.placement.services, this.cache.nodes)[svc] || [];
    return eff.length ? eff.includes(this.self) : null;
  }

  /**
   * The Caddy snippets for the entrance (vm1): `matchers` at site level, `web` INSIDE the WEB handle (before its default
   * reverse_proxy), `voice` ABOVE `handle @live`. The gateway's default upstreams stay last, so nothing is ever unrouted.
   */
  async caddy() {
    const c = await this._cached();
    const eff = this._effective(c.placement.services, c.nodes);
    const addrOf = new Map(c.nodes.map((n) => [n.nodeId, n.addr]));
    // CLUSTER_WEB_FALLBACK on vm1: "<vm2-private-ip>:3000 127.0.0.1:3000" (default: this node only).
    const fallback = String(this.config.clusterWebFallback || '127.0.0.1:3000');
    const proxy = (ups, extra = '') => [
      `\t\treverse_proxy ${ups} {`,
      '\t\t\tlb_policy first', '\t\t\tlb_try_duration 5s', '\t\t\tlb_try_interval 250ms', '\t\t\tfail_duration 30s', '\t\t\tmax_fails 3',
      `\t\t\thealth_uri ${extra ? '/voice/health' : '/api/health/live'}`, '\t\t\thealth_interval 10s', '\t\t\thealth_timeout 5s', '\t\t\thealth_fails 3', '\t\t\thealth_passes 2',
      '\t\t\tflush_interval -1', ...(extra ? ['\t\t\tstream_close_delay 5m'] : []), '\t\t}'];
    const head = ['# Generated by the cluster placement (web admin → Servers → Cluster). Do not edit: replaced every 30 s.', `# version ${c.placement.version}`];
    const matchers = [...head];
    const web = [...head];
    for (const s of SERVICES) {
      if (s.kind !== 'web' || s.catchAll) continue;
      const ups = (eff[s.id] || []).map((id) => `${addrOf.get(id)}:3000`);
      if (!ups.length || !s.paths.length) continue;
      const name = `cl_${s.id.replace(/\W/g, '_')}`;
      matchers.push(`@${name} path ${s.paths.join(' ')}`);
      web.push(`\thandle @${name} {`, ...proxy(`${ups.join(' ')} ${fallback}`), '\t}');
    }
    const site = (eff['web.site'] || []).map((id) => `${addrOf.get(id)}:3000`);
    if (site.length) web.push('\thandle {', ...proxy(`${site.join(' ')} ${fallback}`), '\t}');
    const voiceUps = (eff.voice || []).map((id) => `${addrOf.get(id)}:${serviceOf('voice').port}`);
    const voice = ['# Generated by the cluster placement (intercom node). Do not edit.', `# version ${c.placement.version}`];
    if (voiceUps.length) voice.push('handle /voice* {', ...proxy(`${voiceUps.join(' ')} 127.0.0.1:3010`, 'voice').map((l) => l.slice(1)), '}');
    const text = `${matchers.join('\n')}\n||\n${web.join('\n')}\n||\n${voice.join('\n')}`;
    return {
      version: c.placement.version, hash: crypto.createHash('sha256').update(text).digest('hex').slice(0, 16),
      matchers: `${matchers.join('\n')}\n`, web: `${web.join('\n')}\n`, voice: `${voice.join('\n')}\n`,
    };
  }

  // ------------------------------------------------------------------ auto mode
  /** Leased job (cluster-auto, every 5 min): applies the suggestion when it is clearly better. */
  async autoTick() {
    const opts = await this.settings();
    if (!opts.auto) return { skipped: 'OFF' };
    const o = await this.overview();
    const nodes = this._plannerNodes(o.nodes, o.liveNode);
    if (!P.worthSwitching({ placement: o.placement.services, worstPct: o.currentLoad.worstPct }, o.suggestion, nodes, { minGain: opts.minGain })) return { skipped: 'NO_GAIN' };
    const services = { ...o.suggestion.placement };
    delete services.live;
    const next = await this.savePlacement(services, 'auto');
    this.log.info?.(`[cluster] auto placement v${next.version} (busiest ${o.currentLoad.worstPct}% -> ${o.suggestion.worstPct}%)`);
    return { applied: next.version };
  }
}

module.exports = { Cluster, NODES, STATE, ONLINE_MS };
