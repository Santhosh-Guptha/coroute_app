#!/usr/bin/env node
'use strict';
/**
 * v3.57.9 CoRoute node agent (docs/CLUSTER_PLACEMENT.md). Run on any machine that may serve CoRoute but does not run
 * the gateway yet (a Raspberry Pi, a spare VM, a voice node). Every 15 s it tells the cluster "I am here, this is what
 * I have": CPU, RAM, disk, temperature, private / WireGuard addresses, which CoRoute services are installed. The
 * machine shows up in the web admin (Servers → Cluster) as "waiting for approval"; an admin approves it, sets its
 * route address, and places services on it. When the machine is switched off the reports stop, it shows offline
 * within 45 s, and traffic placed on it goes to its backup / the default nodes.
 *
 *   CLUSTER_URL=https://coroute.devmonks.space  CLUSTER_TOKEN=...  NODE_NAME=pi8  node deploy/agent/coroute_node_agent.js
 *   (systemd: deploy/agent/coroute-node-agent.service; env in /etc/coroute/agent.env, mode 600)
 * No dependencies (Node 18+). Sends no personal data, never the public IP.
 */
const fs = require('fs');
const crypto = require('crypto');
const { execFileSync } = require('child_process');
const stats = require('../../src/cluster/node_stats');

const URL_BASE = String(process.env.CLUSTER_URL || '').replace(/\/+$/, '');
const TOKEN = String(process.env.CLUSTER_TOKEN || '');
const NODE = String(process.env.NODE_NAME || require('os').hostname()).toLowerCase().replace(/[^a-z0-9-]/g, '-').slice(0, 31);
const EVERY = Math.max(5, Number(process.env.AGENT_EVERY_S) || 15) * 1000;
if (!URL_BASE || TOKEN.length < 24) { console.error('set CLUSTER_URL and CLUSTER_TOKEN (see /etc/coroute/agent.env)'); process.exit(2); }

const machine = (() => {
  let id = '';
  try { id = fs.readFileSync('/etc/machine-id', 'utf8').trim(); } catch { id = require('os').hostname(); }
  return crypto.createHash('sha256').update(`coroute|${id}`).digest('hex').slice(0, 24);
})();

/** CoRoute units active on this machine (systemd). */
function services() {
  const units = ['coroute-gateway', 'coroute-voice', 'coroute-worker', 'coroute-intel-worker', 'coroute-valhalla', 'coroute-watchdog'];
  const out = [];
  for (const u of units) {
    try { if (execFileSync('systemctl', ['is-active', u], { encoding: 'utf8', timeout: 3000 }).trim() === 'active') out.push(u.replace('coroute-', '')); } catch { /* not active / no systemd */ }
  }
  return out;
}

let last = '';
async function beat() {
  const body = { nodeId: NODE, kind: 'agent', role: process.env.NODE_ROLE || '', version: process.env.COROUTE_VERSION || '', machine, snap: stats.snapshot(), services: services() };
  try {
    const r = await fetch(`${URL_BASE}/api/cluster/heartbeat`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Cluster-Token': TOKEN }, body: JSON.stringify(body), signal: AbortSignal.timeout(10000),
    });
    const j = await r.json().catch(() => ({}));
    const state = r.ok ? (j.retired ? 'retired' : j.approved ? 'approved' : 'waiting for approval') : `refused (${r.status} ${j.code || ''})`;
    if (state !== last) { console.log(`[agent] ${NODE}: ${state}`); last = state; }
  } catch (e) {
    if (last !== 'unreachable') { console.log(`[agent] ${NODE}: cluster not reachable (${e.name}); retrying`); last = 'unreachable'; }
  }
}
stats.cpuBusy();
beat();
setInterval(beat, EVERY);
