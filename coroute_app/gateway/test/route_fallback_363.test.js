'use strict';
// Round 25: a rider still gets a route when the router is down: optional second OSRM server
// (GEO_ROUTE_FALLBACK_URL), and an older cached answer for the same trip as the last resort.
process.env.NODE_ENV = 'test';
process.env.GEO_ROUTE_URL = 'http://route.test';
process.env.GEO_MIN_INTERVAL_MS = '5';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { GeoProxy } = require('../src/geo');
const { Repo } = require('../src/oracle/repo');
const { MemorySoda } = require('../src/oracle/memory_soda');

const OK = { code: 'Ok', routes: [{ distance: 5200, duration: 420, geometry: { coordinates: [[78.4, 17.4], [78.42, 17.45]] }, legs: [{ distance: 5200, duration: 420, steps: [] }] }] };
const from = { lat: 17.4, lng: 78.4 };
const to = { lat: 17.45, lng: 78.42 };

function fetcher(log, { downHosts = [], noRoute = false } = {}) {
  return async (url) => {
    log.push(url);
    if (downHosts.some((h) => url.startsWith(h))) return { ok: false, status: 503, json: async () => { throw new Error('html'); } };
    if (noRoute) return { ok: false, status: 400, json: async () => ({ code: 'NoRoute', message: 'Impossible route' }) };
    return { ok: true, status: 200, json: async () => OK };
  };
}

async function make(opts) {
  const repo = new Repo(new MemorySoda());
  await repo.migrate();
  const log = [];
  const geo = new GeoProxy({ repo, fetchImpl: fetcher(log, opts), logger: { warn() {} } });
  return { repo, geo, log };
}

test('primary router down + GEO_ROUTE_FALLBACK_URL: the fallback answers', async () => {
  process.env.GEO_ROUTE_FALLBACK_URL = 'http://backup.test/';
  try {
    const { geo, log } = await make({ downHosts: ['http://route.test'] });
    const r = await geo.routeResult([from, to]);
    assert.equal(r.route.distanceM, 5200);
    assert.equal(log.length, 2);
    assert.ok(log[1].startsWith('http://backup.test/route/v1/driving/'));
  } finally {
    delete process.env.GEO_ROUTE_FALLBACK_URL;
  }
});

test('a real NO_ROUTE is not retried on the fallback', async () => {
  process.env.GEO_ROUTE_FALLBACK_URL = 'http://backup.test';
  try {
    const { geo, log } = await make({ noRoute: true });
    assert.deepEqual(await geo.routeResult([from, to]), { error: 'NO_ROUTE' });
    assert.equal(log.length, 1);
  } finally {
    delete process.env.GEO_ROUTE_FALLBACK_URL;
  }
});

test('every router down: an expired cached answer for the same trip is served, marked stale', async () => {
  const { geo, repo } = await make({ downHosts: ['http://route.test'] });
  // Same trip asked 10 days ago (past the 7 day cache).
  const ok = await (await make()).geo.routeResult([from, to]);
  const origGet = repo.geoCacheGet.bind(repo);
  repo.geoCacheGet = async () => {
    return { createdAt: Date.now() - 10 * 86400000, value: ok.route };
  };
  const r = await geo.routeResult([from, to]);
  assert.equal(r.route.stale, true);
  assert.equal(r.route.polyline, ok.route.polyline);
  repo.geoCacheGet = origGet;
});

test('every router down, nothing cached: clear UPSTREAM error (the phone keeps its last route)', async () => {
  const { geo } = await make({ downHosts: ['http://route.test'] });
  assert.deepEqual(await geo.routeResult([from, to]), { error: 'UPSTREAM' });
});

test('reroute with a start direction, router down: the plain cached route of the same trip is used', async () => {
  const healthy = await make();
  const { geo, repo } = await make({ downHosts: ['http://route.test'] });
  const plain = await healthy.geo.routeResult([from, to]);
  const store = new Map();
  repo.geoCacheGet = async (k) => store.get(k) || null;
  repo.geoCachePut = async (k, v) => { store.set(k, { createdAt: Date.now(), value: v }); };
  // The planned route (no start direction) was fetched while the router was up.
  geo.fetch = fetcher([], {});
  await geo.routeResult([from, to]);
  geo.fetch = fetcher([], { downHosts: ['http://route.test'] });
  const r = await geo.routeResult([{ lat: 17.40001, lng: 78.40001 }, to], { startBearing: 45 });
  assert.equal(r.route?.stale, true);
  assert.equal(r.route.distanceM, plain.route.distanceM);
});
