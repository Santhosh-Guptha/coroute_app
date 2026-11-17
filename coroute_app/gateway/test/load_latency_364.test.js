'use strict';
/**
 * v3.64 load and latency: 20 live rides x 8 riders (160 sockets) sending positions every second, then an SOS in
 * every ride at once. Every rider of the ride must get the ALERT, p95 under 500 ms on one node (in-memory store).
 * Real numbers on the VMs differ (network, Oracle); this guards against server-side slowdowns.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.RIDER_PERSIST_INTERVAL_MS = '200';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');

let t; let ipSeq = 0;
const xff = () => ({ 'X-Forwarded-For': `10.66.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}` });
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

test('160 riders in 20 rides: positions flowing, 20 simultaneous SOS delivered fast', { timeout: 120000 }, async () => {
  const RIDES = 20, PER = 8;
  let n = 0;
  const reg = async () => {
    n++;
    const r = await t.api('POST', '/auth/register', { name: `Load ${n}`, email: `load${n}@coroute.test`, password: 'Password#123', phone: `+9195${String(10000000 + n).slice(-8)}`,
      vehicleNo: `KA01LD${String(1000 + n).slice(-4)}`, emergencyContact: '+919000000003', emergencyContactName: 'Family Contact' }, null, xff());
    assert.equal(r.status, 201, JSON.stringify(r.json));
    return r.json;
  };
  const rides = [];
  for (let i = 0; i < RIDES; i++) {
    const host = await reg();
    const c = (await t.api('POST', '/convoys', { name: `Load ride ${i}` }, host.token, xff())).json;
    const members = [host];
    for (let k = 1; k < PER; k++) {
      const u = await reg();
      assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, u.token, xff())).status, 200);
      members.push(u);
    }
    rides.push({ gid: c.groupId, members, sockets: [] });
  }
  for (const r of rides) {
    for (const m of r.members) r.sockets.push(await t.joinRoom(m.token, r.gid));
  }
  // 5 seconds of positions from everyone (1 per second each = 160 msg/s).
  for (let s = 0; s < 5; s++) {
    for (const r of rides) r.sockets.forEach((w, k) => w.sendJson({ type: 'TELEMETRY', lat: 12.9 + k * 0.001 + s * 0.0005, lng: 77.6, speedKmh: 50, ts: Date.now() }));
    await sleep(1000);
  }
  // Every ride: rider 3 raises SOS at the same moment.
  const lat = [];
  const t0 = Date.now();
  const waits = [];
  for (const r of rides) {
    r.sockets[3].sendJson({ type: 'SOS', lat: 12.95, lng: 77.6, clientId: `load-${r.gid}` });
    r.sockets.forEach((w, k) => {
      if (k === 3) return;
      waits.push(w.next((m) => m.type === 'ALERT', 8000).then(() => lat.push(Date.now() - t0)));
    });
  }
  await Promise.all(waits);
  lat.sort((a, b) => a - b);
  const p95 = lat[Math.floor(lat.length * 0.95)];
  console.log(`SOS fan-out: ${lat.length} deliveries, p50 ${lat[Math.floor(lat.length / 2)]} ms, p95 ${p95} ms, max ${lat[lat.length - 1]} ms`);
  assert.equal(lat.length, RIDES * (PER - 1), 'every rider got the alert');
  assert.ok(p95 < 500, `p95 ${p95} ms`);
  // The server still answers quickly afterwards.
  const q0 = Date.now();
  assert.equal((await t.api('GET', `/convoys/${rides[0].gid}`, null, rides[0].members[0].token, xff())).status, 200);
  assert.ok(Date.now() - q0 < 1000);
  for (const r of rides) r.sockets.forEach((w) => w.close());
});
