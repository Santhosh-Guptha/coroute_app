'use strict';
/**
 * v3.64 maps in the admin console showed 403: OpenStreetMap refuses browser tile requests without a Referer (our
 * pages send none). Tiles now come through /tiles/z/x/y.png: the server asks upstream with an identifying
 * User-Agent and Referer, caches, and the pages' CSP allows only our own images.
 */
process.env.NODE_ENV = 'test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const { validTile } = require('../src/tiles');
const fs = require('fs'); const path = require('path');

let t; const calls = [];
const PNG = Buffer.from('89504e470d0a1a0a0000000d49484452', 'hex');
before(async () => {
  t = await boot({ tileFetch: async (url, opts) => {
    calls.push({ url, headers: opts.headers });
    if (url.includes('/19/1/1.png')) return new Response('nope', { status: 403 });
    return new Response(PNG, { status: 200, headers: { 'content-type': 'image/png' } });
  } });
});
after(async () => { await t.gw.shutdown(); });

test('a tile is served from our server, identified upstream, then cached', async () => {
  const r = await fetch(`${t.origin}/tiles/12/2950/1890.png`);
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('content-type'), 'image/png');
  assert.match(r.headers.get('cache-control'), /max-age=604800/);
  assert.deepEqual(Buffer.from(await r.arrayBuffer()), PNG);
  assert.match(calls[0].url, /^https:\/\/tile\.openstreetmap\.org\/12\/2950\/1890\.png$/);
  assert.match(calls[0].headers['User-Agent'], /^CoRoute\//);
  assert.ok(calls[0].headers.Referer, 'a Referer upstream, as the tile policy requires');
  const n = calls.length;
  assert.equal((await fetch(`${t.origin}/tiles/12/2950/1890.png`)).status, 200);
  assert.equal(calls.length, n, 'second request from the cache');
});

test('invalid tiles are 404 without asking upstream; upstream errors are 502, never cached', async () => {
  const n = calls.length;
  for (const p of ['/tiles/20/1/1.png', '/tiles/3/8/1.png', '/tiles/a/b/c.png', '/tiles/-1/0/0.png']) assert.equal((await fetch(t.origin + p)).status, 404, p);
  assert.equal(calls.length, n);
  assert.equal((await fetch(`${t.origin}/tiles/19/1/1.png`)).status, 502);
});

test('validTile', () => {
  assert.equal(validTile(0, 0, 0), true);
  assert.equal(validTile(2, 3, 3), true);
  assert.equal(validTile(2, 4, 0), false);
  assert.equal(validTile(19, 524287, 524287), true);
});

test('no page loads tiles from OpenStreetMap directly any more; CSPs allow only our images', async () => {
  const files = ['public/admin/explore.js', 'public/admin/intel.js', 'public/operator/map.js', 'public/assets/live.js', 'public/assets/guardian.js', 'public/ride/ride.js'];
  for (const f of files) assert.ok(!fs.readFileSync(path.join(__dirname, '..', f), 'utf8').includes('tile.openstreetmap.org'), f);
  const admin = await fetch(`${t.origin}/admin/`);
  assert.ok(!String(admin.headers.get('content-security-policy')).includes('openstreetmap'));
});
