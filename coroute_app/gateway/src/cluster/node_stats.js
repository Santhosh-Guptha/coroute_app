'use strict';
/**
 * v3.57.9 cluster placement: what this machine has right now, read from the OS only (no dependencies, so the
 * standalone node agent deploy/agent/coroute_node_agent.js can use it on a fresh Pi). Never reads files outside
 * /proc, /sys and the root filesystem's free space; no personal data.
 */
const os = require('os');
const fs = require('fs');

const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return ''; } };

function memInfo() {
  const text = read('/proc/meminfo');
  const kb = (k) => { const m = new RegExp(`^${k}:\\s+(\\d+)`, 'm').exec(text); return m ? Number(m[1]) : null; };
  const total = kb('MemTotal');
  return {
    totalMb: Math.round((total ?? os.totalmem() / 1024) / 1024),
    availableMb: Math.round((kb('MemAvailable') ?? os.freemem() / 1024) / 1024),
    swapTotalMb: Math.round((kb('SwapTotal') || 0) / 1024),
    swapFreeMb: Math.round((kb('SwapFree') || 0) / 1024),
  };
}

function diskInfo(path = '/') {
  try {
    const s = fs.statfsSync(path);
    const gb = (n) => Math.round((n * s.bsize) / 1e8) / 10;
    return { totalGb: gb(s.blocks), freeGb: gb(s.bavail) };
  } catch { return { totalGb: null, freeGb: null }; }
}

function tempC() {
  const t = Number(read('/sys/class/thermal/thermal_zone0/temp').trim());
  return Number.isFinite(t) && t > 0 ? Math.round(t / 100) / 10 : null;
}

/** "Raspberry Pi 5 Model B Rev 1.0", or '' (VMs have no device tree model). */
function boardModel() { return read('/proc/device-tree/model').replace(/\u0000/g, '').trim().slice(0, 80); }

/** IPv4 addresses by interface (private / tunnel only are useful for routing; the public one is not reported). */
function addresses() {
  const out = {};
  for (const [name, list] of Object.entries(os.networkInterfaces())) {
    for (const a of list || []) if (a.family === 'IPv4' && !a.internal) out[name] = a.address;
  }
  return out;
}

/** CPU busy share since the previous call (0..1), from os.cpus() times. */
let lastCpu = null;
function cpuBusy() {
  const now = os.cpus().reduce((acc, c) => { const t = c.times; acc.idle += t.idle; acc.total += t.user + t.nice + t.sys + t.irq + t.idle; return acc; }, { idle: 0, total: 0 });
  const prev = lastCpu; lastCpu = now;
  if (!prev || now.total <= prev.total) return null;
  return Math.max(0, Math.min(1, 1 - (now.idle - prev.idle) / (now.total - prev.total)));
}

/** One snapshot of this machine. */
function snapshot() {
  const cpus = os.cpus();
  const model = boardModel();
  return {
    hostname: os.hostname().slice(0, 63),
    arch: os.arch(),
    platform: os.platform(),
    board: model,
    isPi: /raspberry pi/i.test(model),
    cpu: { cores: cpus.length, model: (cpus[0] && cpus[0].model || '').slice(0, 80), mhz: cpus[0] ? cpus[0].speed : 0, busy: cpuBusy(), load1: os.loadavg()[0], load5: os.loadavg()[1] },
    mem: memInfo(),
    disk: diskInfo('/'),
    tempC: tempC(),
    uptimeS: Math.round(os.uptime()),
    addresses: addresses(),
    node: process.version,
  };
}

module.exports = { snapshot, memInfo, diskInfo, cpuBusy, addresses };
