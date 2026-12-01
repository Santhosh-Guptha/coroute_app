'use strict';
/**
 * GeoProxy: place search, reverse geocoding and routing through free
 * OpenStreetMap services (Nominatim, OSRM), proxied by the gateway so that
 *
 *   - results are cached in Oracle (geo_cache) and shared by every rider,
 *   - the services' usage policies are respected (one queued request at a
 *     time, >= GEO_MIN_INTERVAL_MS apart, proper User-Agent with contact),
 *   - providers can be changed from the environment without an app release.
 */
const crypto = require('crypto');
const config = require('./config');
const { encodePolyline, haversine } = require('./geo_math');

const UA = () => config.providerUserAgent;
const wxMet = require('./weather_met');
const round = (n, d) => Math.round(n * 10 ** d) / 10 ** d;
const hash = (s) => crypto.createHash('sha1').update(s).digest('hex').slice(0, 24);

class GeoProxy {
  constructor({ repo, fetchImpl = globalThis.fetch, logger = console } = {}) {
    this.repo = repo; this.fetch = fetchImpl; this.log = logger;
    this.chain = Promise.resolve();
    this.lastCallAt = 0;
    this.inflight = new Map();
    this.queued = 0; // upstream calls waiting in or running through _queued
    this.tableCache = new Map(); // "lat,lng>lat,lng" (3 dp) -> { at, value } (memory LRU, never in geo_cache)
    // 3.16 weather: grid cell (0.1 deg) -> { at, value } memory LRU in front of geo_cache; upstream calls this minute.
    this.weatherCache = new Map();
    this.weatherTimes = [];
    this.hospitalInflight = new Map();
  }

  get searchEnabled() { return !!config.geoSearchUrl; }
  get routeEnabled() { return !!config.geoRouteUrl; }
  get weatherEnabled() { return !!config.weatherUrl; }

  /** Serialises upstream calls and spaces them out. */
  /**
   * v3.60 fast re-route: routing has its own polite queue (GEO_ROUTE_MIN_INTERVAL_MS, default 250 ms) so a rider's
   * new route never waits behind address look-ups, place searches or weather in the shared 1.1 s queue.
   */
  _queuedRoute(fn) {
    if (!this.routeChain) { this.routeChain = Promise.resolve(); this.routeLastAt = 0; }
    this.queued++;
    const run = this.routeChain.then(async () => {
      const wait = this.routeLastAt + config.geoRouteMinIntervalMs - Date.now();
      if (wait > 0) await new Promise((r) => setTimeout(r, wait));
      this.routeLastAt = Date.now();
      return fn();
    }).finally(() => { this.queued--; });
    this.routeChain = run.catch(() => {});
    return run;
  }

  _queued(fn) {
    this.queued++;
    const run = this.chain.then(async () => {
      const wait = this.lastCallAt + config.geoMinIntervalMs - Date.now();
      if (wait > 0) await new Promise((r) => setTimeout(r, wait));
      this.lastCallAt = Date.now();
      return fn();
    }).finally(() => { this.queued--; });
    this.chain = run.catch(() => {});
    return run;
  }

  /** Rough time (ms) a new upstream call would wait in the polite queue before it starts. */
  queueWaitMs() {
    const spacing = config.geoMinIntervalMs;
    const own = Math.max(0, this.lastCallAt + spacing - Date.now());
    return own + this.queued * Math.max(spacing, 250);
  }

  async _cached(k, ttlDays, producer, { emptyTtlMs = null } = {}) {
    const hit = await this.repo.geoCacheGet(k).catch(() => null);
    const age = hit ? Date.now() - (hit.createdAt || 0) : Infinity;
    // 3.56: "nothing found" is kept briefly only (a provider hiccup must not hide a place for a month).
    const empty = hit && emptyTtlMs !== null && Array.isArray(hit.value) && hit.value.length === 0;
    if (hit && (empty ? age < emptyTtlMs : age < ttlDays * 86400000)) return hit.value;
    if (this.inflight.has(k)) return this.inflight.get(k);
    const p = (async () => {
      const value = await producer();
      if (value !== null && value !== undefined) await this.repo.geoCachePut(k, value).catch(() => {});
      return value;
    })().finally(() => this.inflight.delete(k));
    this.inflight.set(k, p);
    return p;
  }

  async _getJson(url) {
    const res = await this.fetch(url, { headers: { 'User-Agent': UA(), Accept: 'application/json', 'Accept-Language': 'en' }, signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(`upstream ${res.status}`);
    return res.json();
  }

  /** Short, human place name for timeline entries ("HP fuel station, Shamshabad"). */
  async reverse(lat, lng) {
    if (!this.searchEnabled) return null;
    const la = round(lat, 4), ln = round(lng, 4);
    return this._cached(`rev:${la},${ln}`, config.geoCacheDays, async () => {
      try {
        const j = await this._queued(() => this._getJson(`${config.geoSearchUrl}/reverse?format=jsonv2&zoom=17&addressdetails=1&lat=${la}&lon=${ln}`));
        return shortName(j);
      } catch (e) { this.log.warn('[geo] reverse failed', e.message); return null; }
    });
  }

  /**
   * Place search for the app's search box.
   *
   * Home country first: places near the rider inside the country, then the
   * rest of the country, and only when the country has nothing, the world
   * (marked outside: true). Uses Photon, which is built for search as you
   * type; falls back to Nominatim when Photon fails or finds nothing.
   * `everywhere: true` skips the home-country pass.
   */
  async search(q, opts = {}) {
    return (await this.searchResult(q, opts)).results;
  }

  /**
   * Same as search(), with the reason when there is no answer:
   * { results } or { results: [], error: 'SEARCH_UNAVAILABLE' } (every provider failed; not cached).
   */
  async searchResult(q, { lat, lng, everywhere = false } = {}) {
    const query = String(q || '').trim().replace(/\s+/g, ' ').slice(0, 120);
    if (query.length < 3) return { results: [] };
    if (!config.geoPhotonUrl && !this.searchEnabled) return { results: [], error: 'SEARCH_UNAVAILABLE' };
    const near = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0) ? { lat: round(lat, 2), lng: round(lng, 2) } : null;
    const scope = everywhere ? 'world' : config.geoCountry;
    const k = `q3:${hash(`${query.toLowerCase()}|${near ? `${near.lat},${near.lng}` : ''}|${scope}`)}`;
    let failed = false;
    const results = await this._cached(k, config.geoCacheDays, async () => {
      let photon = null;
      let nominatim = null;
      if (config.geoPhotonUrl) photon = await this._photonSearch(query, near, everywhere).catch((e) => { this.log.warn('[geo] photon failed', e.message); return null; });
      if ((photon === null || photon.length === 0) && this.searchEnabled) {
        nominatim = await this._nominatimSearch(query, near, everywhere).catch((e) => { this.log.warn('[geo] search failed', e.message); return null; });
      }
      if (photon === null && nominatim === null) { failed = true; return null; } // not cached
      // Photon's world fallback ("outside") loses to a home-country answer from Nominatim.
      if (photon && photon.length && !(nominatim && nominatim.length && photon.every((r) => r.outside) && nominatim.some((r) => !r.outside))) return photon;
      return nominatim && nominatim.length ? nominatim : (photon || nominatim || []);
    }, { emptyTtlMs: 3600000 });
    if (results === null || results === undefined) return { results: [], ...(failed ? { error: 'SEARCH_UNAVAILABLE' } : {}) };
    return { results };
  }

  async _photonGet(params) {
    const run = async () => {
      const wait = (this.lastPhotonAt || 0) + config.geoPhotonMinIntervalMs - Date.now();
      if (wait > 0) await new Promise((r) => setTimeout(r, wait));
      this.lastPhotonAt = Date.now();
      return this._getJson(`${config.geoPhotonUrl}/api/?${params}`);
    };
    const p = (this.photonChain || Promise.resolve()).then(run);
    this.photonChain = p.catch(() => {});
    return p;
  }

  async _photonSearch(query, near, everywhere = false) {
    const base = `q=${encodeURIComponent(query)}&limit=10&lang=en`;
    const bias = near ? `&lat=${near.lat}&lon=${near.lng}&zoom=10&location_bias_scale=0.4` : '';
    const bbox = config.geoCountryBbox.length === 4 && config.geoCountryBbox.every(Number.isFinite) ? `&bbox=${config.geoCountryBbox.join(',')}` : '';
    const home = config.geoCountry.toUpperCase();
    // 1. Inside the home country, nearest first.
    let feats = everywhere ? [] : ((await this._photonGet(base + bias + bbox))?.features || []).filter((f) => !home || f.properties?.countrycode === home);
    let outside = false;
    // 2. Nothing at home: the world.
    if (feats.length === 0) {
      feats = (await this._photonGet(base + bias))?.features || [];
      outside = !everywhere;
    }
    return dedupe(feats.map((f) => photonResult(f, near, home)).filter(Boolean).map((r) => ({ ...r, outside: outside || r.outside })));
  }

  async _nominatimSearch(query, near, everywhere = false) {
    const bias = near ? `&viewbox=${round(near.lng - 1, 2)},${round(near.lat + 1, 2)},${round(near.lng + 1, 2)},${round(near.lat - 1, 2)}` : '';
    const get = (extra) => this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&addressdetails=1&limit=8&q=${encodeURIComponent(query)}${bias}${extra}`));
    let rows = config.geoCountry && !everywhere ? await get(`&countrycodes=${config.geoCountry}`) : [];
    let outside = false;
    if (!Array.isArray(rows) || rows.length === 0) { rows = await get(''); outside = !everywhere && !!config.geoCountry; }
    return dedupe((Array.isArray(rows) ? rows : []).map((r) => {
      const la = Number(r.lat), ln = Number(r.lon);
      if (!Number.isFinite(la) || !Number.isFinite(ln)) return null;
      const a = r.address || {};
      return {
        name: r.name || shortName(r) || r.display_name,
        displayName: indianLine(r.name, a.suburb || a.village || a.town || a.city, a.state_district || a.county, a.state, a.country_code !== config.geoCountry ? a.country : ''),
        lat: la, lng: ln, type: r.type || '',
        distanceM: near ? Math.round(haversine(near.lat, near.lng, la, ln)) : null,
        outside: !!(outside || (a.country_code && a.country_code !== config.geoCountry)),
      };
    }).filter(Boolean));
  }

  /** Driving route through 2..25 waypoints. Returns { distanceM, durationS, polyline, legs[] } or null. */
  async route(waypoints, opts = {}) {
    const r = await this.routeResult(waypoints, opts);
    return r.route || null;
  }

  /**
   * Driving route through 2..25 waypoints, with the reason when there is none:
   * { route } or { error: 'INVALID_WAYPOINTS' | 'ROUTE_DISABLED' | 'NO_ROUTE' | 'UPSTREAM' }.
   *
   * `startBearing` (0..359, the rider's direction of travel) asks for a route that leaves the
   * first point that way (a new route from where a rider is, so it does not start with a
   * U-turn); when no road fits that direction the plain route is used instead. Such a start
   * is rounded to about 11 m, so riders rerouting from the same spot share the cached answer.
   * Answers are cached (geo_cache, 7 days; NO_ROUTE for a minute in memory), and upstream
   * calls go through the polite queue.
   */
  async routeResult(waypoints, { startBearing } = {}) {
    if (!this.routeEnabled) return { error: 'ROUTE_DISABLED' };
    if (!Array.isArray(waypoints) || waypoints.length < 2 || waypoints.length > 25) return { error: 'INVALID_WAYPOINTS' };
    const wp = waypoints.map((p) => ({ lat: round(Number(p?.lat), 5), lng: round(Number(p?.lng), 5) }));
    if (wp.some((p) => !(Math.abs(p.lat) <= 90 && Math.abs(p.lng) <= 180))) return { error: 'INVALID_WAYPOINTS' };
    let bearing = null;
    if (startBearing !== undefined && startBearing !== null) {
      const b = Number(startBearing);
      if (!Number.isFinite(b)) return { error: 'INVALID_WAYPOINTS' };
      bearing = ((Math.round(b / 10) * 10) % 360 + 360) % 360; // 10 degree steps: shared cache entries
      wp[0] = { lat: round(wp[0].lat, 4), lng: round(wp[0].lng, 4) };
    }
    const coords = wp.map((p) => `${p.lng},${p.lat}`).join(';');
    // Round 4 (feature 13): ROUTER_KIND=valhalla routes through Valhalla's motorcycle costing (owner-gated, A1 only;
    // src/intel/router_adapter.js). Its answers get their own cache keys. The default OSRM path below is unchanged.
    const routerKind = require('./intel/config').intelConfig().routerKind;
    if (routerKind === 'valhalla') {
      const v = await this._routeValhalla(wp, coords, bearing);
      if (v.error !== 'UPSTREAM') return v;
      // Round 25: Valhalla down or timing out -> the OSRM server (as the table service uses), so a
      // rider still gets a route instead of "no route" while the motorcycle router is away.
      return this._routeOsrm(wp, coords, bearing, osrmBaseForFallback());
    }
    return this._routeOsrm(wp, coords, bearing, config.geoRouteUrl);
  }

  /** The OSRM route path (default router; also the fallback when Valhalla is down). */
  async _routeOsrm(wp, coords, bearing, routeBase) {
    const key = `r:${hash(bearing === null ? coords : `${coords}|b${bearing}`)}`;
    const miss = this.noRouteCache?.get(key);
    if (miss && Date.now() - miss < 60000) return { error: 'NO_ROUTE' };
    let failure = 'UPSTREAM';
    const route = await this._cached(key, 7, async () => {
      try {
        const path = `/route/v1/driving/${coords}?overview=full&geometries=geojson&steps=true`;
        const base = `${routeBase}${path}`;
        let j = null;
        if (bearing !== null) {
          // OSRM: one "value,range" per coordinate, empty for the others.
          const bearings = [`${bearing},60`, ...wp.slice(1).map(() => '')].join(';');
          j = await this._queuedRoute(() => this._getOsrm(`${base}&bearings=${bearings}`)).catch((e) => {
            if (e.osrmCode) return null; // no road that way near the rider: try without the direction
            throw e;
          });
          if (j && !j.routes?.length) j = null;
        }
        if (!j) {
          j = await this._queuedRoute(() => this._getOsrm(base)).catch(async (e) => {
            // Round 25: an optional second OSRM-compatible server (GEO_ROUTE_FALLBACK_URL) when the
            // first is down or times out. A real "no route" answer is not retried elsewhere.
            const fb = String(process.env.GEO_ROUTE_FALLBACK_URL || '').trim().replace(/\/+$/, '');
            if (e.osrmCode || !fb || fb === routeBase) throw e;
            this.log.warn('[geo] route upstream failed, trying the fallback router', e.message);
            return this._queuedRoute(() => this._getOsrm(`${fb}${path}`));
          });
        }
        const r = j?.routes?.[0];
        if (!r) { failure = 'NO_ROUTE'; return null; }
        const line = (r.geometry?.coordinates || []).map(([x, y]) => ({ lat: y, lng: x }));
        const steps = [];
        for (const leg of (r.legs || [])) {
          for (const s of (leg.steps || [])) {
            const name = (s.name || '').trim();
            const ref = (s.ref || '').trim();
            const d = Math.round(s.distance || 0);
            if (name || ref || d > 0) {
              steps.push({
                name,
                ref,
                distanceM: d,
                durationS: Math.round(s.duration || 0),
              });
            }
          }
        }
        return {
          distanceM: Math.round(r.distance || 0), durationS: Math.round(r.duration || 0), polyline: encodePolyline(line),
          legs: (r.legs || []).map((l) => ({ distanceM: Math.round(l.distance || 0), durationS: Math.round(l.duration || 0) })),
          steps,
        };
      } catch (e) {
        if (e.osrmCode === 'NoRoute' || e.osrmCode === 'NoSegment') failure = 'NO_ROUTE';
        else this.log.warn('[geo] route failed', e.message);
        return null;
      }
    });
    if (route) return { route };
    if (failure === 'NO_ROUTE') {
      if (!this.noRouteCache) this.noRouteCache = new Map();
      if (this.noRouteCache.size > 500) this.noRouteCache.clear();
      this.noRouteCache.set(key, Date.now());
      return { error: failure };
    }
    // Round 25: every router down. An older answer for the same waypoints (past the 7 day cache,
    // or the same trip without the start direction) beats "no route" for a rider who needs one.
    const plainKey = bearing === null ? null : `r:${hash(coords)}`;
    for (const k of [key, plainKey]) {
      if (!k) continue;
      const old = await this.repo.geoCacheGet(k).catch(() => null);
      if (old && old.value && old.value.polyline) return { route: { ...old.value, stale: true } };
    }
    return { error: failure };
  }

  /** Valhalla (costing=motorcycle) through the router adapter; same answer shape and caching rules as OSRM. */
  async _routeValhalla(wp, coords, bearing) {
    const adapter = require('./intel/router_adapter');
    const key = `rv:${hash(bearing === null ? coords : `${coords}|b${bearing}`)}`;
    const miss = this.noRouteCache?.get(key);
    if (miss && Date.now() - miss < 60000) return { error: 'NO_ROUTE' };
    let failure = 'UPSTREAM';
    const route = await this._cached(key, 7, async () => {
      try {
        const fetchOne = async (b) => {
          const { url } = adapter.buildRequest('valhalla', config.geoRouteUrl, wp, { bearing: b });
          const res = await this.fetch(url, { headers: { 'User-Agent': UA(), Accept: 'application/json' }, signal: AbortSignal.timeout(8000) });
          let j = null;
          try { j = await res.json(); } catch { j = null; }
          const code = adapter.errorCode('valhalla', j);
          if (code) { const e = new Error(`valhalla ${code}`); e.osrmCode = code; throw e; }
          return j;
        };
        let j = null;
        if (bearing !== null) j = await this._queuedRoute(() => fetchOne(bearing)).catch((e) => { if (e.osrmCode) return null; throw e; });
        if (!j) j = await this._queuedRoute(() => fetchOne(null));
        const n = adapter.normalise('valhalla', j);
        if (!n) { failure = 'NO_ROUTE'; return null; }
        return { distanceM: n.distanceM, durationS: n.durationS, polyline: encodePolyline(n.line), legs: n.legs, steps: n.steps, router: 'valhalla' };
      } catch (e) {
        if (e.osrmCode === 'NoRoute' || e.osrmCode === 'NoSegment') failure = 'NO_ROUTE';
        else this.log.warn('[geo] valhalla route failed', e.message);
        return null;
      }
    });
    if (route) return { route };
    if (failure === 'NO_ROUTE') {
      if (!this.noRouteCache) this.noRouteCache = new Map();
      if (this.noRouteCache.size > 500) this.noRouteCache.clear();
      this.noRouteCache.set(key, Date.now());
    }
    return { error: failure };
  }

  /** OSRM JSON; throws with `osrmCode` set when OSRM answered with an error code (NoRoute, NoSegment, ...). */
  async _getOsrm(url) {
    const res = await this.fetch(url, { headers: { 'User-Agent': UA(), Accept: 'application/json', 'Accept-Language': 'en' }, signal: AbortSignal.timeout(8000) });
    let j = null;
    try { j = await res.json(); } catch { j = null; }
    if (j && typeof j.code === 'string' && j.code !== 'Ok') {
      const e = new Error(`osrm ${j.code}`);
      e.osrmCode = j.code;
      throw e;
    }
    if (!res.ok) throw new Error(`upstream ${res.status}`);
    return j;
  }

  /**
   * Road distance and time from 1 to 3 sources to one destination (OSRM table service), for the
   * safety network's "can they really get there" check. Through the same polite queue, with its
   * own timeout. Answers are kept in a small memory LRU (3 dp keys, NET_OSRM_CACHE_MIN), never in
   * geo_cache. Returns [{distanceM, durationS} | null] per source, or null when routing is
   * disabled or the call failed / timed out.
   */
  async table(sources, dest, { timeoutMs = config.netOsrmTimeoutMs } = {}) {
    if (!this.routeEnabled || !Array.isArray(sources) || sources.length < 1 || sources.length > 3 || !dest) return null;
    const ok = (p) => p && Math.abs(Number(p.lat)) <= 90 && Math.abs(Number(p.lng)) <= 180;
    if (!ok(dest) || !sources.every(ok)) return null;
    const key = (p) => `${round(Number(p.lat), 3)},${round(Number(p.lng), 3)}`;
    const dk = key(dest);
    const ttl = config.netOsrmCacheMin * 60000;
    const out = new Array(sources.length).fill(undefined);
    const missing = [];
    sources.forEach((s, i) => {
      const k = `${key(s)}>${dk}`;
      const hit = this.tableCache.get(k);
      if (hit && Date.now() - hit.at < ttl) {
        this.tableCache.delete(k); this.tableCache.set(k, hit); // LRU touch
        out[i] = hit.value;
      } else {
        missing.push(i);
      }
    });
    if (!missing.length) return out;
    const pts = [...missing.map((i) => sources[i]), dest].map((p) => `${round(Number(p.lng), 5)},${round(Number(p.lat), 5)}`).join(';');
    const srcIdx = missing.map((_, i) => i).join(';');
    // Round 4: with ROUTER_KIND=valhalla, GEO_ROUTE_URL points at Valhalla, which has no OSRM table service: the safety
    // network's "can they get there" check keeps using OSRM (OSRM_TABLE_URL, default the public OSRM server).
    const tableBase = require('./intel/config').intelConfig().routerKind === 'valhalla'
      ? String(process.env.OSRM_TABLE_URL || 'https://router.project-osrm.org').trim().replace(/\/+$/, '')
      : config.geoRouteUrl;
    const url = `${tableBase}/table/v1/driving/${pts}?sources=${srcIdx}&destinations=${missing.length}&annotations=distance,duration`;
    let j = null;
    try {
      j = await this._queued(async () => {
        const res = await this.fetch(url, { headers: { 'User-Agent': UA(), Accept: 'application/json' }, signal: AbortSignal.timeout(timeoutMs) });
        if (!res.ok) throw new Error(`upstream ${res.status}`);
        return res.json();
      });
    } catch (e) {
      this.log.warn('[geo] table failed', e.message);
      return null;
    }
    if (!j || (j.code && j.code !== 'Ok') || !Array.isArray(j.distances)) return null;
    missing.forEach((srcI, row) => {
      const d = Number(j.distances?.[row]?.[0]);
      const t = Number(j.durations?.[row]?.[0]);
      const value = Number.isFinite(d) && j.distances[row][0] !== null ? { distanceM: Math.round(d), durationS: Number.isFinite(t) ? Math.round(t) : null } : null;
      out[srcI] = value;
      const k = `${key(sources[srcI])}>${dk}`;
      this.tableCache.set(k, { at: Date.now(), value });
      while (this.tableCache.size > config.netOsrmCache) this.tableCache.delete(this.tableCache.keys().next().value);
    });
    return out.map((v) => (v === undefined ? null : v));
  }

  // ---------------------------------------------------------------- 3.16 weather
  /**
   * Hourly rain forecast for 1 to 5 route points ({lat, lng, at}: `at` in epoch seconds). Points
   * are rounded to a 0.1 degree grid (about 10 km) and cached for WEATHER_CACHE_MIN (memory LRU of
   * 500 cells in front of geo_cache), so every rider on the same road shares one forecast. Missing
   * cells go upstream within a global budget of WEATHER_PER_MIN calls a minute; over budget, cached
   * cells are answered and the rest are null. Returns
   * { points: [{lat, lng, at, precipProb, precipMm, code, tempC, windKmh} | null], source, attribution }
   * or null when disabled. Nothing about the points is logged.
   *
   * 3.56 provider (WEATHER_PROVIDER, src/weather_met.js): 'metno' (default; MET Norway, free for
   * commercial use with credit; one call per cell, kept until its Expires time and revalidated with
   * If-Modified-Since) or 'open-meteo' (free tier is non-commercial; one call for all cells).
   */
  async weather(points, { detail = false } = {}) {
    if (!this.weatherEnabled || !Array.isArray(points) || !points.length) return null;
    const now = Date.now();
    const ttl = config.weatherCacheMin * 60000;
    const provider = wxMet.providerOf();
    const pk = provider === 'metno' ? 'wxm' : 'wx'; // a provider switch never reads the other's cells
    const fresh = (at, value) => now - (at || 0) < ttl || (value && Number(value.exp) > now);
    const keys = points.map((p) => ({ la: round(p.lat, 1), ln: round(p.lng, 1) })).map((g) => ({ ...g, k: `${pk}:${g.la},${g.ln}` }));
    const cells = new Map(); // k -> stored forecast
    const missing = new Map(); // k -> grid
    const stale = new Map(); // k -> expired forecast (for If-Modified-Since)
    for (const g of keys) {
      if (cells.has(g.k) || missing.has(g.k)) continue;
      const mem = this.weatherCache.get(g.k);
      if (mem && fresh(mem.at, mem.value)) { this.weatherCache.delete(g.k); this.weatherCache.set(g.k, mem); cells.set(g.k, mem.value); continue; }
      const hit = await this.repo.geoCacheGet(g.k).catch(() => null);
      if (hit && hit.value && fresh(hit.createdAt, hit.value)) { this._wxRemember(g.k, hit.value, hit.createdAt); cells.set(g.k, hit.value); continue; }
      const old = (mem && mem.value) || (hit && hit.value) || null;
      if (old) stale.set(g.k, old);
      missing.set(g.k, g);
    }
    if (missing.size) {
      this.weatherTimes = this.weatherTimes.filter((x) => now - x < 60000);
      let list = [...missing.values()];
      if (provider === 'metno') {
        // One upstream call per cell: each one counts against the minute budget.
        list = list.slice(0, Math.max(0, config.weatherPerMin - this.weatherTimes.length));
        for (let i = 0; i < list.length; i++) this.weatherTimes.push(now);
      } else if (this.weatherTimes.length < config.weatherPerMin) {
        this.weatherTimes.push(now);
      } else {
        list = [];
      }
      if (list.length) {
        const fetched = provider === 'metno' ? await this._weatherFetchMet(list, stale) : await this._weatherFetch(list);
        if (fetched) {
          list.forEach((g, i) => {
            const v = fetched[i];
            if (!v) return;
            cells.set(g.k, v);
            this._wxRemember(g.k, v, now);
            this.repo.geoCachePut(g.k, v).catch(() => {});
          });
        }
      }
    }
    const out = points.map((p, i) => {
      const f = cells.get(keys[i].k);
      if (!f || !Array.isArray(f.probs)) return null;
      const idx = Math.floor((p.at - f.hourlyFrom) / 3600);
      if (idx < 0 || idx >= f.probs.length) return null;
      const n = (v) => (Number.isFinite(v) ? v : null);
      if (n(f.probs[idx]) === null && n(f.codes[idx]) === null) return null;
      const opt = (a) => (Array.isArray(a) ? n(a[idx]) : null);
      const base = { lat: round(p.lat, 5), lng: round(p.lng, 5), at: p.at, precipProb: n(f.probs[idx]), precipMm: n(f.mm[idx]), code: n(f.codes[idx]), tempC: n(f.temps[idx]), windKmh: opt(f.winds) };
      if (!detail) return base;
      // v3.64 route weather (src/route_weather.js): the extra fields, null when the provider / an older cache lacks them.
      return { ...base, cloudPct: opt(f.clouds), gustKmh: opt(f.gusts), humidity: opt(f.hums), fogPct: opt(f.fogs), visKm: opt(f.vis), feelsC: opt(f.feels) };
    });
    return provider === 'metno'
      ? { points: out, source: wxMet.SOURCE, attribution: wxMet.ATTRIBUTION }
      : { points: out, source: 'Open-Meteo', attribution: 'Weather data by Open-Meteo.com (CC BY 4.0)' };
  }

  /**
   * 3.56 MET Norway: one call per grid cell (queued like every provider call), with the identifying
   * User-Agent their terms require. A cell we still hold is revalidated (If-Modified-Since; 304 keeps
   * it). Returns one stored forecast per cell (null where the call failed).
   */
  async _weatherFetchMet(cells, stale = new Map()) {
    const base = wxMet.baseOf(config.weatherUrl);
    const out = [];
    for (const g of cells) {
      const old = stale.get(g.k);
      try {
        const headers = { 'User-Agent': UA(), Accept: 'application/json' };
        if (old && old.lm) headers['If-Modified-Since'] = old.lm;
        const res = await this._queued(() => this.fetch(wxMet.urlOf(base, g.la, g.ln), { headers, signal: AbortSignal.timeout(8000) }));
        const hdr = (name) => (res.headers && typeof res.headers.get === 'function' ? res.headers.get(name) : null);
        const exp = wxMet.expiresMs(hdr('expires'));
        if (res.status === 304 && old) { out.push({ ...old, exp }); continue; }
        if (!res.ok) throw new Error(`upstream ${res.status}`);
        const cell = wxMet.cellOf(await res.json());
        out.push(cell ? { ...cell, exp, lm: hdr('last-modified') || null } : null);
      } catch (e) {
        this.log.warn('[geo] weather failed', String(e && e.message || e).replace(/[0-9.,-]{6,}/g, 'x'));
        out.push(null);
      }
    }
    return out;
  }

  _wxRemember(k, value, at) {
    this.weatherCache.delete(k);
    this.weatherCache.set(k, { at: at || Date.now(), value });
    while (this.weatherCache.size > 500) this.weatherCache.delete(this.weatherCache.keys().next().value);
  }

  /** One Open-Meteo call for several grid cells. Returns one stored forecast per cell (or null), or null when the call failed. */
  async _weatherFetch(cells) {
    const lat = cells.map((g) => g.la).join(','), lng = cells.map((g) => g.ln).join(',');
    const url = `${config.weatherUrl}/v1/forecast?latitude=${lat}&longitude=${lng}&hourly=precipitation_probability,precipitation,weather_code,temperature_2m,wind_speed_10m,wind_gusts_10m,cloud_cover,relative_humidity_2m,visibility,apparent_temperature&forecast_days=3&timezone=UTC`;
    let j;
    try {
      j = await this._queued(() => this._getJson(url));
    } catch (e) {
      this.log.warn('[geo] weather failed', String(e && e.message || e).replace(/[0-9.,-]{6,}/g, 'x'));
      return null;
    }
    const list = Array.isArray(j) ? j : (j && typeof j === 'object' ? [j] : []);
    return cells.map((g, i) => weatherCell(list[i]));
  }

  // ---------------------------------------------------------------- 3.16 nearest hospital
  /**
   * The nearest hospital to a point (Nominatim amenity search, bounded to about 15 km around it),
   * for the incident sheet. One upstream call per 1 km grid cell, cached 30 days; "nothing found"
   * is cached 6 hours so a rural emergency is not retried at every alert. Returns
   * { name, lat, lng, distanceM } or null. Never throws.
   */
  async nearestHospital(lat, lng) {
    if (!this.searchEnabled || !(Math.abs(Number(lat)) <= 90 && Math.abs(Number(lng)) <= 180) || !(lat || lng)) return null;
    const la = round(lat, 2), ln = round(lng, 2);
    const k = `hosp:${la},${ln}`;
    const now = Date.now();
    const hit = await this.repo.geoCacheGet(k).catch(() => null);
    if (hit && hit.value) {
      const age = now - (hit.createdAt || 0);
      if (hit.value.none ? age < 6 * 3600000 : age < config.geoCacheDays * 86400000) return hit.value.none ? null : hit.value;
    }
    if (this.hospitalInflight.has(k)) return this.hospitalInflight.get(k);
    const p = (async () => {
      let value = null;
      try {
        const box = `${round(ln - 0.15, 3)},${round(la + 0.15, 3)},${round(ln + 0.15, 3)},${round(la - 0.15, 3)}`;
        const rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&q=hospital&limit=5&bounded=1&viewbox=${box}`));
        let best = null;
        for (const r of Array.isArray(rows) ? rows : []) {
          const y = Number(r.lat), x = Number(r.lon);
          if (!Number.isFinite(y) || !Number.isFinite(x)) continue;
          const d = haversine(la, ln, y, x);
          if (!best || d < best.distanceM) best = { name: String(r.name || shortName(r) || 'Hospital').slice(0, 80), lat: round(y, 5), lng: round(x, 5), distanceM: Math.round(d) };
        }
        value = best;
      } catch (e) {
        this.log.warn('[geo] hospital lookup failed', e.message);
        return null; // not cached: the next alert in this cell may try again
      }
      await this.repo.geoCachePut(k, value || { none: true }).catch(() => {});
      return value;
    })().finally(() => this.hospitalInflight.delete(k));
    this.hospitalInflight.set(k, p);
    return p;
  }

  /**
   * Verified petrol pumps / fuel or EV charging stations near the rider (lat, lng).
   * Upstream query bounded in viewbox, cached 24 h. Returns array sorted nearest first.
   */
  async nearbyFuel(lat, lng, radiusKm = 25, fuelType = 'petrol') {
    if (!this.searchEnabled || !(Math.abs(Number(lat)) <= 90 && Math.abs(Number(lng)) <= 180) || !(lat || lng)) return [];
    const rad = Math.max(5, Math.min(50, Number(radiusKm) || 25));
    const kind = String(fuelType || 'petrol').toLowerCase() === 'ev' ? 'ev' : 'fuel';
    const la = round(lat, 2), ln = round(lng, 2);
    const k = `${kind}:${la},${ln}:${rad}`;
    const now = Date.now();
    const hit = await this.repo.geoCacheGet(k).catch(() => null);
    if (hit && Array.isArray(hit.value) && hit.value.length > 0) {
      const age = now - (hit.createdAt || 0);
      if (age < 86400000) return hit.value;
    }
    this.fuelInflight = this.fuelInflight || new Map();
    if (this.fuelInflight.has(k)) return this.fuelInflight.get(k);

    const p = (async () => {
      try {
        const delta = Math.max(0.08, Math.min(0.45, rad / 111));
        const box = `${round(ln - delta, 3)},${round(la + delta, 3)},${round(ln + delta, 3)},${round(la - delta, 3)}`;
        let rows = [];
        if (kind === 'ev') {
          rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&amenity=charging_station&limit=30&bounded=1&viewbox=${box}`)).catch(() => []);
          if (!Array.isArray(rows) || rows.length === 0) {
            rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&q=ev+charging+station&limit=25&bounded=1&viewbox=${box}`)).catch(() => []);
          }
        } else {
          // Query petrol pumps and fuel stations in viewbox
          rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&q=petrol+pump&amenity=fuel&limit=30&bounded=1&viewbox=${box}`)).catch(() => []);
          if (!Array.isArray(rows) || rows.length === 0) {
            rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&amenity=fuel&limit=30&bounded=1&viewbox=${box}`)).catch(() => []);
          }
          if (!Array.isArray(rows) || rows.length === 0) {
            rows = await this._queued(() => this._getJson(`${config.geoSearchUrl}/search?format=jsonv2&q=fuel+station&limit=25&bounded=1&viewbox=${box}`)).catch(() => []);
          }
        }

        const out = [];
        for (const r of (Array.isArray(rows) ? rows : [])) {
          const y = Number(r.lat), x = Number(r.lon);
          if (!Number.isFinite(y) || !Number.isFinite(x)) continue;
          const d = haversine(la, ln, y, x);
          if (d > rad * 1000) continue;
          const fallbackName = kind === 'ev' ? 'EV Charging Station' : 'Petrol Station';
          const rawName = String(r.name || shortName(r) || r.display_name || fallbackName).split(',')[0].trim();
          const disp = String(r.display_name || '');
          const isCoco = kind === 'fuel' && (/\bcoco\b/i.test(disp) || /\bcoco\b/i.test(rawName));
          const brandMatch = kind === 'ev'
            ? /(ather|ola|tata|zeon|statiq|chargezone|kazam|jio-bp|shell|bolt)/i.exec(`${rawName} ${disp}`)
            : /(iocl|indian\s*oil|bpcl|bharat\s*petroleum|hpcl|\bhp\b|hindustan\s*petroleum|shell|reliance|nayara|jio-bp)/i.exec(`${rawName} ${disp}`);
          const brand = brandMatch ? brandMatch[0].toUpperCase() : null;

          out.push({
            placeId: `osm:${r.osm_type || 'node'}:${r.osm_id || r.place_id || out.length}`,
            name: rawName.length > 3 ? rawName : (brand ? `${brand} ${kind === 'ev' ? 'Charger' : 'Petrol Pump'}` : fallbackName),
            lat: round(y, 5),
            lng: round(x, 5),
            category: kind === 'ev' ? 'EV' : 'FUEL',
            distanceM: Math.round(d),
            brand: brand || undefined,
            isCoco: isCoco || undefined,
            address: disp.length > 0 ? disp.slice(0, 150) : undefined,
          });
        }
        out.sort((a, b) => a.distanceM - b.distanceM);
        if (out.length > 0) {
          await this.repo.geoCachePut(k, out).catch(() => {});
        }
        return out;
      } catch (e) {
        this.log.warn('[geo] nearby fuel lookup failed', e.message);
        return [];
      }
    })().finally(() => this.fuelInflight.delete(k));

    this.fuelInflight.set(k, p);
    return p;
  }
}


/** One Open-Meteo location result reduced to what is stored: { hourlyFrom (epoch s), probs[], mm[], codes[], temps[] }. */
/** OSRM base used when Valhalla is the router and is down (same server as the table service). */
function osrmBaseForFallback() {
  return String(process.env.OSRM_TABLE_URL || 'https://router.project-osrm.org').trim().replace(/\/+$/, '');
}

function weatherCell(r) {
  const h = r && r.hourly;
  if (!h || !Array.isArray(h.time) || !h.time.length) return null;
  const t0 = h.time[0];
  const from = typeof t0 === 'number' ? t0 : Math.floor(Date.parse(/[Z+]/.test(String(t0).slice(10)) ? t0 : `${t0}Z`) / 1000);
  if (!Number.isFinite(from)) return null;
  const n = h.time.length;
  const arr = (list, int) => Array.from({ length: n }, (_, i) => {
    const v = Number(Array.isArray(list) ? list[i] : NaN);
    return Number.isFinite(v) ? (int ? Math.round(v) : Math.round(v * 10) / 10) : null;
  });
  const vis = arr(h.visibility, false).map((v) => (v == null ? null : Math.round(v / 100) / 10)); // m -> km, 1 decimal
  return { hourlyFrom: from, probs: arr(h.precipitation_probability, true), mm: arr(h.precipitation, false), codes: arr(h.weather_code, true), temps: arr(h.temperature_2m, false),
    winds: arr(h.wind_speed_10m, true), gusts: arr(h.wind_gusts_10m, true), clouds: arr(h.cloud_cover, true), hums: arr(h.relative_humidity_2m, true), vis, feels: arr(h.apparent_temperature, false) };
}

/** "Shamshabad, Rangareddy, Telangana": locality, district, state (country only when abroad). */
function indianLine(...parts) {
  const out = [];
  for (const p of parts) {
    const v = String(p || '').trim();
    if (v && !out.some((o) => o.toLowerCase() === v.toLowerCase())) out.push(v);
  }
  return out.join(', ');
}

function photonResult(f, near, home) {
  const c = f?.geometry?.coordinates;
  const p = f?.properties || {};
  if (!Array.isArray(c) || !Number.isFinite(c[0]) || !Number.isFinite(c[1])) return null;
  const lat = c[1], lng = c[0];
  const street = [p.housenumber, p.street].filter(Boolean).join(' ');
  const name = p.name || street || p.locality || p.district || p.city || p.county || p.state;
  if (!name) return null;
  return {
    name: String(name).slice(0, 100),
    displayName: indianLine(p.name ? street : '', p.locality || p.district, p.city || p.county, p.state, p.countrycode !== home ? p.country : '').slice(0, 160) || String(name),
    lat, lng, type: p.osm_value || p.type || '',
    distanceM: near ? Math.round(haversine(near.lat, near.lng, lat, lng)) : null,
    outside: !!home && p.countrycode !== home,
  };
}

/** Same place reported twice (node and way, or two providers): keep the first. */
function dedupe(list) {
  const out = [];
  for (const r of list) {
    if (out.some((o) => o.name.toLowerCase() === r.name.toLowerCase() && haversine(o.lat, o.lng, r.lat, r.lng) < 300)) continue;
    out.push(r);
  }
  return out.slice(0, 8);
}

function shortName(r) {
  if (!r) return null;
  const a = r.address || {};
  const first = r.name || a.amenity || a.shop || a.tourism || a.road || a.hamlet || a.neighbourhood || '';
  const area = a.suburb || a.village || a.town || a.city || a.county || a.state_district || a.state || '';
  const out = [first, area].filter(Boolean).filter((v, i, arr) => arr.indexOf(v) === i).join(', ');
  return (out || r.display_name || '').slice(0, 120) || null;
}

module.exports = { GeoProxy, shortName, indianLine, photonResult, dedupe };
