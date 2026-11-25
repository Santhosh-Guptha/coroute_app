'use strict';
/**
 * v3.57.9 cluster placement (src/cluster/*, docs/CLUSTER_PLACEMENT.md):
 *  - planner: capacity guesses, balanced suggestion over the 4 VMs (+ a Pi), the rules (cloud only, live pinned and
 *    kept light, voice off the live node, routing needs RAM), fit matrix, validation, hysteresis;
 *  - registry: agent heartbeats need CLUSTER_TOKEN, new machines wait for approval, a name cannot be taken over by
 *    another machine, gateway nodes report themselves;
 *  - placement: admin only, validated, versioned with rollback, applied as Caddy snippets (offline / unapproved /
 *    addressless nodes dropped; the default upstreams always last) and as job preferences;
 *  - voice node link credential.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
process.env.CLUSTER_TOKEN = 'cluster-test-token-0123456789abcdef';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'cluster.admin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const P = require('../src/cluster/planner');
const { serviceOfJob, serviceOfRouteClass, SERVICES } = require('../src/cluster/catalog');
const { voiceLinkToken, voiceLinkValid } = require('../src/voice_relay');

const TOKEN = process.env.CLUSTER_TOKEN;
const VM = (id, extra = {}) => ({ id, name: id, cloud: true, approved: true, online: true, cores: 2, memTotalMb: 968, memAvailableMb: 600, ...extra });
const FOUR = () => [VM('vm1', { live: true, memAvailableMb: 400 }), VM('vm2'), VM('vm3'), VM('vm4')];
const PI8 = { id: 'pi8', name: 'pi8', cloud: false, approved: true, online: true, isPi: true, board: 'Raspberry Pi 5 Model B', cores: 4, memTotalMb: 8000, memAvailableMb: 7200, reliability: 0.9 };

// ------------------------------------------------------------------ planner (pure)
test('capacity: micro VMs, Pis, big VMs, admin override', () => {
  assert.equal(P.cpuUnits(VM('a')), 0.5);
  assert.equal(P.cpuUnits(PI8), 2.4);
  assert.equal(P.cpuUnits({ ...PI8, board: 'Raspberry Pi 4 Model B' }), 1.4);
  assert.equal(P.cpuUnits({ cores: 4, memTotalMb: 24000 }), 3.2);
  assert.equal(P.cpuUnits({ ...VM('a'), cpuUnits: 1.5 }), 1.5);
  assert.equal(P.capacity(VM('a')).memMb, 968 - P.OS_RESERVE_MB);
  assert.ok(P.capacity(PI8).reliability < 1);
});

test('suggestion spreads the services over all four VMs; live stays on vm1 and vm1 is kept light', () => {
  const r = P.suggest(FOUR());
  assert.deepEqual(r.placement.live, ['vm1']);
  const used = new Set(Object.values(r.load).filter((l) => l.services.length).map((_, i) => i));
  assert.equal(used.size, 4, 'every VM gets work');
  const mems = ['vm2', 'vm3', 'vm4'].map((id) => r.load[id].memPct);
  assert.ok(Math.max(...mems) - Math.min(...mems) <= 10, `balanced memory on the non-live nodes ${mems}`);
  assert.ok(r.load.vm1.memPct <= Math.min(...mems), 'the live node is the lightest');
  assert.ok(r.load.vm1.services.length <= 2, 'the live node carries little else');
  assert.notEqual(r.placement.voice[0], 'vm1', 'intercom moves off the live node');
  for (const [sid, list] of Object.entries(r.placement)) {
    if (sid === 'live' || sid === 'routing') continue;
    assert.ok(list.length === 2 && list[0] !== list[1], `${sid} has a primary and a backup`);
  }
  assert.deepEqual(r.placement.routing, [], 'no VM has the RAM for the routing engine');
  assert.ok(r.warnings.some((w) => /Routing engine/.test(w)));
});

test('a Pi takes heavy work and the routing engine, never live, payments or (by default) voice', () => {
  const r = P.suggest([...FOUR(), PI8]);
  assert.deepEqual(r.placement.routing, ['pi8']);
  assert.notEqual(r.placement['web.payments'][0], 'pi8');
  assert.ok(!r.placement['web.payments'].includes('pi8'), 'payments cloud only');
  assert.ok(!r.placement.voice.includes('pi8'), 'voice cloud only by default');
  assert.ok(r.load.pi8.services.length >= 3, 'the Pi takes a fair share');
  const withHome = P.suggest([...FOUR(), PI8], {}, { allowHomeVoice: true });
  assert.ok(Array.isArray(withHome.placement.voice));
  // A Pi that is offline or not approved gets nothing.
  const off = P.suggest([...FOUR(), { ...PI8, online: false }]);
  assert.ok(!Object.values(off.placement).flat().includes('pi8'));
  const pending = P.suggest([...FOUR(), { ...PI8, approved: false }]);
  assert.ok(!Object.values(pending.placement).flat().includes('pi8'));
});

test('measured load moves services: a busy service is placed first and away from the live node', () => {
  const r = P.suggest(FOUR(), { 'web.explore': { cpu: 0.4 } });
  const node = r.placement['web.explore'][0];
  assert.notEqual(node, 'vm1');
  assert.ok(r.load[node].cpuPct >= 80, 'its node shows the CPU it needs');
  assert.ok(r.warnings.length === 0 || r.warnings.every((w) => !/vm1/.test(w)), r.warnings.join(' | '));
  // With a Pi in the cluster the busy service goes to the node with CPU to spare.
  const withPi = P.suggest([...FOUR(), PI8], { 'web.explore': { cpu: 0.4 } });
  assert.equal(withPi.placement['web.explore'][0], 'pi8');
});

test('fit matrix and validation explain why', () => {
  const nodes = [...FOUR(), PI8, { ...PI8, id: 'hot', name: 'hot', tempC: 85 }];
  const fit = P.fitMatrix(nodes);
  assert.equal(fit['web.payments'].pi8.fit, 'no');
  assert.equal(fit['web.payments'].pi8.why, 'cloud only');
  assert.equal(fit.live.vm2.fit, 'no');
  assert.equal(fit.routing.pi8.fit, 'fits');
  assert.equal(fit.routing.vm2.why, 'needs 3 GB RAM');
  assert.equal(fit['web.trips'].hot.why, 'too hot');
  assert.equal(fit.voice.vm1.why, 'voice is moved OFF the live node');
  const errs = P.validate({ 'web.payments': ['pi8'], 'web.chat': ['vm2', 'vm2'], nope: ['vm1'], 'web.trips': ['ghost'] }, nodes);
  assert.equal(errs.length, 4, errs.join(' | '));
  assert.deepEqual(P.validate({ 'web.chat': ['vm3', 'vm2'] }, nodes), []);
});

test('hysteresis: switch only for a node gone or a clear gain', () => {
  const nodes = FOUR();
  const s = P.suggest(nodes);
  assert.equal(P.worthSwitching({ placement: s.placement, worstPct: s.worstPct + 5 }, s, nodes), false);
  assert.equal(P.worthSwitching({ placement: s.placement, worstPct: s.worstPct + 20 }, s, nodes), true);
  assert.equal(P.worthSwitching({ placement: { 'web.chat': ['gone'] }, worstPct: 0 }, s, nodes), true);
});

test('catalog: job and route mapping; safety jobs are never placed', () => {
  assert.equal(serviceOfJob('intel-daily'), 'jobs.intel');
  assert.equal(serviceOfJob('sos-sms'), null);
  assert.equal(serviceOfJob('convoy-auto-end'), null);
  assert.equal(serviceOfJob('unknown-job'), null);
  assert.equal(serviceOfRouteClass('/api/trips'), 'web.trips');
  assert.equal(serviceOfRouteClass('/ws'), 'live');
  assert.equal(serviceOfRouteClass('/api/zzz'), 'web.site');
  assert.ok(SERVICES.find((s) => s.id === 'live').cloudOnly);
});

test('voice node link credential', () => {
  const secret = 'voice-link-secret-0123456789abcdef';
  const t = voiceLinkToken(secret, 1000000);
  assert.equal(voiceLinkValid(t, secret, 1000000 + 30000), true);
  assert.equal(voiceLinkValid(t, secret, 1000000 + 90000), false, 'old');
  assert.equal(voiceLinkValid(t, 'another-secret-0123456789abcdefgh', 1000000), false);
  assert.equal(voiceLinkValid('x.y', secret), false);
  assert.equal(voiceLinkValid(t, 'short', 1000000), false, 'a weak secret is refused');
});

// ------------------------------------------------------------------ registry, placement, applying
let env; let admin; let rider;
before(async () => {
  env = await boot();
  admin = await env.register('Cluster Admin', 'cluster.admin@coroute.test');
  rider = await env.register('Cluster Rider', 'cluster.rider@coroute.test');
});
after(async () => { await env.gw.shutdown(); });

const snap = (o = {}) => ({ hostname: 'pi', arch: 'arm64', platform: 'linux', board: 'Raspberry Pi 5 Model B', isPi: true,
  cpu: { cores: 4, model: 'Cortex-A76', mhz: 2400, busy: 0.1, load1: 0.2, load5: 0.2 }, mem: { totalMb: 8000, availableMb: 7000, swapTotalMb: 2048, swapFreeMb: 2048 },
  disk: { totalGb: 240, freeGb: 200 }, tempC: 48, uptimeS: 3600, addresses: { wg0: '10.77.0.18', eth0: '192.168.1.50', bad: '8.8.8.8' }, node: 'v22.0.0', ...o });
const hb = (body, token = TOKEN) => env.api('POST', '/cluster/heartbeat', body, null, token ? { 'X-Cluster-Token': token } : {});

test('agents need the token; a new machine waits for approval; a name cannot be taken by another machine', async () => {
  assert.equal((await hb({ nodeId: 'pi8', snap: snap() }, null)).status, 401);
  assert.equal((await hb({ nodeId: 'pi8', snap: snap() }, 'wrong-token-wrong-token-wrong-token!')).status, 401);
  const r = await hb({ nodeId: 'pi8', machine: 'a'.repeat(24), snap: snap() });
  assert.equal(r.status, 200, JSON.stringify(r.json));
  assert.equal(r.json.approved, false);
  assert.equal((await hb({ nodeId: 'Bad Name!', snap: snap() })).status, 422);
  const steal = await hb({ nodeId: 'pi8', machine: 'b'.repeat(24), snap: snap() });
  assert.equal(steal.status, 409);
  assert.equal(steal.json.code, 'NODE_NAME_TAKEN');
  const o = (await env.api('GET', '/admin/cluster', null, admin.token)).json;
  const pi = o.nodes.find((n) => n.nodeId === 'pi8');
  assert.equal(pi.online, true);
  assert.equal(pi.approved, false);
  assert.equal(pi.cloud, false, 'a Pi is home hardware');
  assert.deepEqual(Object.values(pi.snap.addresses).sort(), ['10.77.0.18', '192.168.1.50'], 'public addresses are never kept');
  assert.equal(pi.addr, '', 'an agent gets no route address until the admin sets one');
});

test('admin only; gateway nodes report themselves; approve + address; placement saved, versioned, rolled back', async () => {
  assert.equal((await env.api('GET', '/admin/cluster', null, rider.token)).status, 403);
  await env.gw.cluster.reportSelf();
  // Two more cloud nodes (agents) so web services can be placed.
  for (const id of ['vm3', 'vm4']) await hb({ nodeId: id, machine: id.padEnd(24, 'c').slice(0, 24).replace(/[^a-f0-9]/g, 'c'), snap: snap({ isPi: false, board: '', mem: { totalMb: 968, availableMb: 600 }, addresses: { ens3: id === 'vm3' ? '10.0.1.13' : '10.0.1.14' } }) });
  const self = env.gw.cluster.self;
  let o = (await env.api('GET', '/admin/cluster', null, admin.token)).json;
  assert.ok(o.nodes.find((n) => n.nodeId === self && n.approved), 'this gateway node registered and trusted');
  assert.equal(o.liveNode, self, 'the test gateway (role all) is the live node');
  assert.ok(o.suggestion && o.fit && o.services.length >= 10);
  // Not approved yet: refused.
  let r = await env.api('PUT', '/admin/cluster/placement', { services: { 'web.chat': ['vm3'] } }, admin.token);
  assert.equal(r.status, 422);
  for (const id of ['vm3', 'vm4', 'pi8']) {
    const a = await env.api('PUT', `/admin/cluster/nodes/${id}`, { approved: true, cloud: id !== 'pi8', addr: id === 'pi8' ? '10.77.0.18' : (id === 'vm3' ? '10.0.1.13' : '10.0.1.14') }, admin.token);
    assert.equal(a.status, 200, JSON.stringify(a.json));
  }
  assert.equal((await env.api('PUT', '/admin/cluster/nodes/pi8', { addr: '8.8.8.8' }, admin.token)).status, 422, 'public address refused');
  r = await env.api('PUT', '/admin/cluster/placement', { services: { 'web.payments': ['pi8'] } }, admin.token);
  assert.equal(r.status, 422, 'payments are cloud only');
  r = await env.api('PUT', '/admin/cluster/placement', { services: { 'web.chat': ['vm3', 'vm4'], 'web.trips': ['pi8', 'vm3'], 'jobs.intel': ['pi8'], live: ['vm4'] } }, admin.token);
  assert.equal(r.status, 200, JSON.stringify(r.json));
  assert.equal(r.json.placement.version, 1);
  assert.equal(r.json.placement.services.live, undefined, 'live is never placed by a click');
  r = await env.api('PUT', '/admin/cluster/placement', { services: { 'web.chat': ['vm4'] } }, admin.token);
  assert.equal(r.json.placement.version, 2);
  r = await env.api('POST', '/admin/cluster/rollback', { version: 1 }, admin.token);
  assert.equal(r.status, 200);
  assert.deepEqual(r.json.placement.services['web.chat'], ['vm3', 'vm4']);
  assert.equal(r.json.placement.version, 3);
  o = (await env.api('GET', '/admin/cluster', null, admin.token)).json;
  assert.deepEqual(o.effective['web.trips'], ['pi8', 'vm3']);
});

test('Caddy snippets: placed nodes first, default upstreams last; offline nodes dropped; token needed', async () => {
  assert.equal((await env.api('GET', '/cluster/caddy', null, null)).status, 401);
  env.gw.cluster.cache.at = 0;
  let c = (await env.api('GET', '/cluster/caddy', null, null, { 'X-Cluster-Token': TOKEN })).json;
  assert.match(c.matchers, /@cl_web_trips path \/api\/trips \/api\/trips\/\*/);
  assert.match(c.web, /handle @cl_web_trips \{\n\t\treverse_proxy 10\.77\.0\.18:3000 10\.0\.1\.13:3000 127\.0\.0\.1:3000 \{/);
  assert.match(c.web, /handle @cl_web_chat/);
  assert.doesNotMatch(c.web, /payments/);
  assert.equal(c.voice.includes('handle /voice'), false, 'no voice node placed');
  // pi8 goes silent: dropped from the snippet once offline (45 s).
  const realClock = env.gw.cluster.clock;
  env.gw.cluster.clock = () => realClock() + 60000;
  env.gw.cluster.cache.at = 0;
  await hb({ nodeId: 'vm3', machine: 'vm3'.padEnd(24, 'c').slice(0, 24).replace(/[^a-f0-9]/g, 'c'), snap: snap({ isPi: false, board: '', addresses: { ens3: '10.0.1.13' } }) });
  c = await env.gw.cluster.caddy();
  assert.match(c.web, /reverse_proxy 10\.0\.1\.13:3000 127\.0\.0\.1:3000/, 'the Pi is gone, its backup leads');
  env.gw.cluster.clock = realClock;
  env.gw.cluster.cache.at = 0;
});

test('job preference follows the placement; unplaced and safety jobs keep the role rule', async () => {
  const cl = env.gw.cluster;
  cl.cache.at = 0;
  await cl._cached();
  assert.equal(cl.jobPreference('intel-daily'), false, 'placed on pi8, not here');
  assert.equal(cl.jobPreference('sos-sms'), null);
  assert.equal(cl.jobPreference('retention'), null, 'not placed');
  assert.equal(await cl.shouldRunJob('intel-daily'), false);
  // The lease uses it.
  assert.equal(typeof env.gw.lease.placement, 'function');
  assert.equal(env.gw.lease._preferred({ name: 'intel-daily', prefer: 'web' }), false);
  assert.equal(env.gw.lease._preferred({ name: 'sos-sms', prefer: 'web' }), true, 'role all: safety jobs as before');
});

test('settings and auto mode', async () => {
  const s = await env.api('PUT', '/admin/cluster/settings', { auto: true, minGain: 20 }, admin.token);
  assert.equal(s.status, 200);
  assert.equal(s.json.settings.auto, true);
  const r = await env.gw.cluster.autoTick();
  assert.ok(r.applied || r.skipped === 'NO_GAIN', JSON.stringify(r));
  await env.api('PUT', '/admin/cluster/settings', { auto: false }, admin.token);
  assert.deepEqual(await env.gw.cluster.autoTick(), { skipped: 'OFF' });
});
