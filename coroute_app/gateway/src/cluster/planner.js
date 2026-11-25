'use strict';
/**
 * v3.57.9 cluster placement: the planner (pure, no I/O). From the nodes that report in (their CPU, RAM, disk, how busy
 * they are, cloud or home) and each service's load (measured, else the catalog profile) it works out
 *   - capacity(node): how much CPU and memory the node can give CoRoute;
 *   - fit(service, node): fits / tight / no, with the reason (shown as the matrix in the admin console);
 *   - suggest(): a placement that keeps every node at about the same load (greedy balancing: biggest service first,
 *     each to the node that ends up least loaded), with a backup node per routed service (cloud preferred) and the
 *     rules: cloud-only services never on home hardware, live stays on the live node, the routing engine needs RAM.
 * Node shape: { id, name, cloud, approved, online, isPi, board, cores, mhz, memTotalMb, memAvailableMb, diskFreeGb,
 *   cpuBusy (0..1|null), tempC, reliability (0..1), live (true for the live node), cpuUnits? (admin override) }.
 */
const { SERVICES } = require('./catalog');

const OS_RESERVE_MB = 350;
/** One gateway process on a node (web routes and jobs share it): its base memory, added once per node. */
const GATEWAY_BASE_MB = 220;
const sharesGateway = (svc) => svc.kind === 'web' || svc.kind === 'job';
const TIGHT = 0.75;
const FULL = 0.92;

/** CPU units (≈ reference cores) a node can give: admin override, else a model guess. */
function cpuUnits(n) {
  if (Number.isFinite(n.cpuUnits) && n.cpuUnits > 0) return n.cpuUnits;
  const cores = Math.max(1, Number(n.cores) || 1);
  if (n.isPi) return /pi 5/i.test(n.board || '') ? cores * 0.6 : cores * 0.35;
  // OCI E2.1.Micro: 2 vCPUs shown, 1/8 OCPU guaranteed but bursts most of the time: count it as half a core.
  if ((Number(n.memTotalMb) || 0) < 1300) return 0.5;
  return cores * 0.8;
}

/** What a node can give CoRoute: cpu units, memory MB (after the OS), and how much it already uses. */
function capacity(n) {
  const memTotal = Math.max(0, (Number(n.memTotalMb) || 0) - OS_RESERVE_MB);
  return {
    cpu: cpuUnits(n),
    memMb: memTotal,
    reliability: n.cloud ? 1 : Math.max(0.2, Math.min(1, Number.isFinite(n.reliability) ? n.reliability : 0.7)),
  };
}

/** Load of a service: measured where known (cpu units, MB, Mbps), never below a share of the catalog profile. */
function demandOf(svc, measured = {}) {
  const m = measured[svc.id] || {};
  const p = svc.profile || { cpu: 0.05, memMb: 50, netMbps: 0.1 };
  return {
    cpu: Math.max(p.cpu * 0.3, Number(m.cpu) || p.cpu),
    memMb: Math.max(p.memMb, Number(m.memMb) || 0),
    netMbps: Math.max(p.netMbps * 0.3, Number(m.netMbps) || p.netMbps),
  };
}

/** Why a service may not run on a node ('' = allowed). */
function blockReason(svc, n, opts = {}) {
  if (!n.approved) return 'not approved yet';
  if (!n.online) return 'offline';
  if (svc.kind === 'live') return n.live ? '' : 'live stays on the live node (planned switchover only)';
  if (svc.cloudOnly && !n.cloud && !(svc.id === 'voice' && opts.allowHomeVoice)) return 'cloud only';
  if (svc.minMemMb && (Number(n.memTotalMb) || 0) < svc.minMemMb) return `needs ${Math.round(svc.minMemMb / 1024)} GB RAM`;
  if (svc.kind === 'voice' && n.live) return 'voice is moved OFF the live node';
  if (Number.isFinite(n.diskFreeGb) && n.diskFreeGb < 1) return 'disk almost full';
  if (Number.isFinite(n.tempC) && n.tempC >= 80) return 'too hot';
  return '';
}

/** fits / tight / no for each service on each node (given the node's current use + this service). */
function fitMatrix(nodes, measured = {}, opts = {}) {
  const out = {};
  for (const svc of SERVICES) {
    out[svc.id] = {};
    const d = demandOf(svc, measured);
    for (const n of nodes) {
      const why = blockReason(svc, n, opts);
      if (why) { out[svc.id][n.id] = { fit: 'no', why }; continue; }
      const c = capacity(n);
      const busy = Number.isFinite(n.cpuBusy) ? n.cpuBusy : 0.2;
      const usedMem = Math.max(0, (Number(n.memTotalMb) || 0) - (Number(n.memAvailableMb) || 0) - OS_RESERVE_MB);
      const cpuAfter = c.cpu > 0 ? (busy * c.cpu + d.cpu) / c.cpu : 9;
      const memAfter = c.memMb > 0 ? (usedMem + d.memMb) / c.memMb : 9;
      const worst = Math.max(cpuAfter, memAfter);
      out[svc.id][n.id] = worst >= FULL
        ? { fit: 'no', why: cpuAfter >= memAfter ? 'not enough CPU' : 'not enough memory', cpuPct: Math.round(cpuAfter * 100), memPct: Math.round(memAfter * 100) }
        : { fit: worst >= TIGHT ? 'tight' : 'fits', cpuPct: Math.round(cpuAfter * 100), memPct: Math.round(memAfter * 100) };
    }
  }
  return out;
}

/**
 * A balanced placement. Returns { placement: {serviceId: [nodeId primary, nodeId backup?]}, load: {nodeId: {cpuPct,
 * memPct, services:[]}}, warnings: [], worstPct }. Services with no allowed node keep [] (the gateway's default
 * routing applies: vm2 then vm1, jobs by role) and are listed in warnings.
 */
function suggest(nodes, measured = {}, opts = {}) {
  const usable = nodes.filter((n) => n.approved && n.online);
  const load = {};
  for (const n of usable) load[n.id] = { cpu: 0, memMb: 0, services: [], gateway: false };
  const caps = Object.fromEntries(usable.map((n) => [n.id, capacity(n)]));
  const util = (id, d = { cpu: 0, memMb: 0 }) => {
    const c = caps[id]; const l = load[id];
    return Math.max(c.cpu > 0 ? (l.cpu + d.cpu) / c.cpu : 9, c.memMb > 0 ? (l.memMb + d.memMb) / c.memMb : 9);
  };
  const placement = {};
  const warnings = [];
  // The live node carries live (and its own process) first.
  const liveNode = usable.find((n) => n.live);
  const liveSvc = SERVICES.find((s) => s.kind === 'live');
  if (liveNode) {
    const d = demandOf(liveSvc, measured);
    load[liveNode.id].cpu += d.cpu; load[liveNode.id].memMb += d.memMb + 120; load[liveNode.id].services.push('live');
    load[liveNode.id].gateway = true;
    placement.live = [liveNode.id];
  } else { placement.live = []; warnings.push('No live node is reporting.'); }
  // Each other node runs one gateway process (base memory) once it gets any routed service.
  const order = SERVICES.filter((s) => s.kind !== 'live').map((s) => ({ s, d: demandOf(s, measured) }))
    .sort((a, b) => (b.d.cpu + b.d.memMb / 2000) - (a.d.cpu + a.d.memMb / 2000));
  // The memory a service adds on a node: its own, plus the gateway process when it is the node's first web / job one.
  const addOn = (s, d, id) => ({ cpu: d.cpu, memMb: d.memMb + (sharesGateway(s) && !load[id].gateway ? GATEWAY_BASE_MB : 0) });
  for (const { s, d } of order) {
    const allowed = usable.filter((n) => !blockReason(s, n, opts));
    if (!allowed.length) { placement[s.id] = []; warnings.push(`${s.name}: no node can take it now (default routing applies).`); continue; }
    // Least loaded after adding it; home nodes count as a little more loaded (less reliable); cloud wins ties.
    // The live node is kept light (sockets and SOS first): it counts 30 % more loaded for everything else.
    const score = (n) => (util(n.id, addOn(s, d, n.id)) * (n.live ? 1.3 : 1)) / caps[n.id].reliability + (n.cloud ? 0 : 0.0001);
    allowed.sort((a, b) => score(a) - score(b));
    const primary = allowed[0];
    const add = addOn(s, d, primary.id);
    load[primary.id].cpu += add.cpu; load[primary.id].memMb += add.memMb; load[primary.id].services.push(s.id);
    if (sharesGateway(s)) load[primary.id].gateway = true;
    const list = [primary.id];
    if (s.kind !== 'tool') {
      const backup = allowed.slice(1).sort((a, b) => (a.cloud === b.cloud ? util(a.id) - util(b.id) : (a.cloud ? -1 : 1)))[0];
      if (backup) list.push(backup.id);
    }
    placement[s.id] = list;
  }
  for (const n of usable) if (util(n.id) >= FULL) warnings.push(`${n.name || n.id} would be over ${Math.round(FULL * 100)}% loaded. Add a node (a Raspberry Pi) or a bigger VM.`);
  const out = {};
  let worst = 0;
  for (const n of usable) {
    const c = caps[n.id]; const l = load[n.id];
    const cpuPct = c.cpu > 0 ? Math.round((l.cpu / c.cpu) * 100) : 0;
    const memPct = c.memMb > 0 ? Math.round((l.memMb / c.memMb) * 100) : 0;
    worst = Math.max(worst, cpuPct, memPct);
    out[n.id] = { cpuPct, memPct, services: l.services };
  }
  return { placement, load: out, warnings, worstPct: worst };
}

/** Problems with an admin's placement before it is saved ([] = fine). Unknown services / nodes are refused. */
function validate(placement, nodes, opts = {}) {
  const errs = [];
  const byId = new Map(nodes.map((n) => [n.id, n]));
  for (const [sid, list] of Object.entries(placement || {})) {
    const svc = SERVICES.find((s) => s.id === sid);
    if (!svc) { errs.push(`Unknown service ${sid}.`); continue; }
    if (!Array.isArray(list) || list.length > 4) { errs.push(`${svc.name}: give up to 4 nodes.`); continue; }
    if (new Set(list).size !== list.length) errs.push(`${svc.name}: a node is listed twice.`);
    for (const id of list) {
      const n = byId.get(id);
      if (!n) { errs.push(`${svc.name}: unknown node ${id}.`); continue; }
      const why = blockReason(svc, { ...n, online: true }, opts);
      if (why) errs.push(`${svc.name} on ${n.name || id}: ${why}.`);
    }
  }
  return errs;
}

/**
 * True when the suggestion is worth switching to automatically: a placed node is gone, or the busiest node would
 * drop by at least `minGain` percentage points (hysteresis: no flapping between near-equal plans).
 */
function worthSwitching(current, suggestion, nodes, { minGain = 15 } = {}) {
  const online = new Set(nodes.filter((n) => n.online && n.approved).map((n) => n.id));
  for (const list of Object.values(current.placement || {})) if (list.length && !online.has(list[0])) return true;
  return (Number(current.worstPct) || 0) - suggestion.worstPct >= minGain;
}

/** The load a placement puts on each node (same model as suggest), for showing / comparing an admin's plan. */
function loadOf(placement, nodes, measured = {}) {
  const usable = nodes.filter((n) => n.approved && n.online);
  const caps = Object.fromEntries(usable.map((n) => [n.id, capacity(n)]));
  const l = Object.fromEntries(usable.map((n) => [n.id, { cpu: 0, memMb: 0, services: [], gateway: false }]));
  for (const svc of SERVICES) {
    const id = (placement[svc.id] || []).find((x) => l[x]);
    if (!id) continue;
    const d = demandOf(svc, measured);
    const base = svc.kind === 'live' ? 120 : (sharesGateway(svc) && !l[id].gateway ? GATEWAY_BASE_MB : 0);
    l[id].cpu += d.cpu; l[id].memMb += d.memMb + base; l[id].services.push(svc.id);
    if (svc.kind === 'live' || sharesGateway(svc)) l[id].gateway = true;
  }
  let worst = 0;
  const out = {};
  for (const n of usable) {
    const cpuPct = caps[n.id].cpu > 0 ? Math.round((l[n.id].cpu / caps[n.id].cpu) * 100) : 0;
    const memPct = caps[n.id].memMb > 0 ? Math.round((l[n.id].memMb / caps[n.id].memMb) * 100) : 0;
    worst = Math.max(worst, cpuPct, memPct);
    out[n.id] = { cpuPct, memPct, services: l[n.id].services };
  }
  return { load: out, worstPct: worst };
}

module.exports = { GATEWAY_BASE_MB, cpuUnits, capacity, demandOf, blockReason, fitMatrix, suggest, validate, worthSwitching, loadOf, TIGHT, FULL, OS_RESERVE_MB };
