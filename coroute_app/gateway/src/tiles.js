'use strict';
/**
 * v3.64 map tiles through our own server: GET /tiles/:z/:x/:y.png
 *
 * Why: the web admin, operator console and live / guardian / guest pages loaded tiles straight from
 * tile.openstreetmap.org while their pages send no Referer (privacy). OpenStreetMap's tile policy refuses such
 * browser requests ("403 Access blocked"), so maps in the admin console showed 403 / access denied.
 * Now the browser asks only this server; the server asks OpenStreetMap with an identifying User-Agent and Referer
 * (as the tile usage policy requires), caches tiles in memory (LRU) and lets browsers cache them for 7 days.
 * No cookies or user data go to OpenStreetMap. Limits: zoom 0-19, valid x / y, 600 tiles a minute per network.
 *
 * TILE_UPSTREAM (default https://tile.openstreetmap.org) can point at another tile server / your own.
 * TILE_CACHE_MAX (default 4000 tiles, ~60 MB).
 */
const rateLimit = require('express-rate-limit');
const config = require('./config');

const UPSTREAM = (process.env.TILE_UPSTREAM || 'https://tile.openstreetmap.org').replace(/\/+$/, '');
const CACHE_MAX = Math.max(100, Number(process.env.TILE_CACHE_MAX) || 4000);
const TTL_MS = 7 * 24 * 3600 * 1000;

/** True when z / x / y name a real tile. */
function validTile(z, x, y) {
  if (!Number.isInteger(z) || !Number.isInteger(x) || !Number.isInteger(y)) return false;
  if (z < 0 || z > 19) return false;
  const n = 2 ** z;
  return x >= 0 && x < n && y >= 0 && y < n;
}

function createTileProxy({ fetchImpl = globalThis.fetch, logger = console, clock = Date.now } = {}) {
  const cache = new Map(); // key -> { body: Buffer, type, at }
  const inflight = new Map();
  const stats = { hits: 0, misses: 0, errors: 0 };
  const version = (() => { try { return require('../package.json').version; } catch { return '3'; } })();
  const origin = config.publicOrigin || 'https://coroute.app';
  const headers = { 'User-Agent': `CoRoute/${version} (+${origin}; tile proxy for the CoRoute admin and ride pages)`, Referer: `${origin}/`, Accept: 'image/png' };

  function put(key, v) {
    cache.delete(key);
    cache.set(key, v);
    while (cache.size > CACHE_MAX) cache.delete(cache.keys().next().value);
  }

  async function get(z, x, y) {
    const key = `${z}/${x}/${y}`;
    const hit = cache.get(key);
    if (hit && clock() - hit.at < TTL_MS) { stats.hits++; put(key, hit); return hit; }
    let p = inflight.get(key);
    if (!p) {
      stats.misses++;
      p = (async () => {
        const res = await fetchImpl(`${UPSTREAM}/${key}.png`, { headers, signal: AbortSignal.timeout(8000) });
        if (!res.ok) throw Object.assign(new Error(`upstream ${res.status}`), { status: res.status });
        const body = Buffer.from(await res.arrayBuffer());
        if (body.length > 512 * 1024) throw new Error('tile too large');
        const v = { body, type: res.headers.get('content-type') || 'image/png', at: clock() };
        put(key, v);
        return v;
      })().finally(() => inflight.delete(key));
      inflight.set(key, p);
    }
    try { return await p; } catch (e) {
      stats.errors++;
      if (hit) return hit; // a stale tile is better than a hole in the map
      throw e;
    }
  }

  const limiter = rateLimit({ windowMs: 60 * 1000, limit: 600, standardHeaders: 'draft-7', legacyHeaders: false, message: 'Too many map tiles.' });
  const handler = async (req, res) => {
    const z = Number(req.params.z), x = Number(req.params.x), y = Number(req.params.y);
    if (!validTile(z, x, y)) return res.status(404).end();
    try {
      const t = await get(z, x, y);
      res.set('Cache-Control', 'public, max-age=604800, stale-while-revalidate=86400');
      res.set('Content-Type', /^image\//.test(t.type) ? t.type : 'image/png');
      res.set('X-Content-Type-Options', 'nosniff');
      return res.send(t.body);
    } catch (e) {
      logger.warn?.(`[tiles] ${z}/${x}/${y} failed: ${String(e && e.message).slice(0, 80)}`);
      return res.status(502).set('Cache-Control', 'no-store').end();
    }
  };
  return { get, handler, limiter, stats, cache, validTile };
}

/** Mounts GET /tiles/:z/:x/:y.png on the express app. */
function attachTiles(app, opts = {}) {
  const proxy = createTileProxy(opts);
  app.get('/tiles/:z/:x/:y.png', proxy.limiter, proxy.handler);
  return proxy;
}

module.exports = { attachTiles, createTileProxy, validTile };
