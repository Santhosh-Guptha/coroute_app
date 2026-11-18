'use strict';
/**
 * v3.64 curated intelligence layers (plan phase 4): written nightly by the intelligence worker
 * (tool/intel_worker/worker.js) into `intel_cur` / `intel_cur_meta` (routed to the intelligence database when
 * INTEL_SODA_URL is set, like every intel_* collection). Production only READS them: per geohash-4 tile, cached
 * 10 minutes, stale answers kept when the database is slow or down. Never used on the SOS / ride path.
 * OFF unless INTEL_CURATED_ENABLED=true (then GET /api/intel/curated/:layer answers).
 *
 * Layers: hotspots (hazard + safety cells), places (stop / review clusters), speed (average speed by road cell and
 * IST hour), weather_risk (geohash-5 cell and hour). Every published cell has >= INTEL_K_MIN riders (the worker drops
 * smaller ones), except weather_risk (no riders in it).
 */
const gh = require('./intel/geohash');
const { Lru } = require('./intel/math');

const CUR = 'intel_cur';
const META = 'intel_cur_meta';
const LAYERS = ['hotspots', 'places', 'speed', 'weather_risk'];
const TTL_MS = 10 * 60000;

class CuratedReader {
  constructor({ soda, logger = console, clock = Date.now, enabled = String(process.env.INTEL_CURATED_ENABLED || '').toLowerCase() === 'true', ttlMs = TTL_MS } = {}) {
    Object.assign(this, { soda, log: logger, clock, enabled, ttlMs });
    this.cache = new Lru(300);
    this.metaCache = { at: 0, value: null };
    this.stats = { reads: 0, hits: 0, stale: 0, errors: 0 };
  }

  /** The newest finished run ({ day, window, finishedAt, counts }) or null. */
  async meta() {
    if (this.metaCache.value && this.clock() - this.metaCache.at < this.ttlMs) return this.metaCache.value;
    try {
      const row = await this.soda.findOne(META, { id: 'latest' });
      this.metaCache = { at: this.clock(), value: row ? row.value : null };
    } catch (e) {
      this.stats.errors++;
      this.metaCache.at = this.clock(); // keep the old value, try again later
    }
    return this.metaCache.value;
  }

  /** Cells of one layer for geohash-4 tiles (or a bbox, covered by ≤ 16 tiles). */
  async layer(name, area = {}) {
    if (!this.enabled || !LAYERS.includes(name)) return [];
    const m = await this.meta();
    if (!m || !m.window || !m.run) return [];
    let tiles = Array.isArray(area.tiles) ? area.tiles.filter((t) => gh.isValid(t) && t.length === 4) : [];
    if (!tiles.length && area.bbox) tiles = gh.cover(area.bbox, 4, 16);
    tiles = [...new Set(tiles)].slice(0, 16);
    const out = [];
    for (const g4 of tiles) out.push(...(await this._tile(name, m.window, m.run, g4)));
    return out;
  }

  async _tile(name, win, run, g4) {
    const k = `${name}:${win}:${run}:${g4}`;
    const hit = this.cache.get(k);
    if (hit && this.clock() - hit.at < this.ttlMs) { this.stats.hits++; return hit.cells; }
    try {
      this.stats.reads++;
      const rows = await this.soda.query(CUR, { layer: name, win, run, g4 }, { limit: 2000 });
      const cells = rows.map((r) => { const { id: _i, win: _w, run: _r, ...v } = r.value; return v; });
      this.cache.set(k, { at: this.clock(), cells });
      return cells;
    } catch (e) {
      this.stats.errors++;
      if (hit) { this.stats.stale++; return hit.cells; }
      this.log.warn?.(`[intel-curated] read failed: ${String(e && e.message).slice(0, 80)}`);
      return [];
    }
  }

  async status() {
    return { enabled: this.enabled, latest: this.enabled ? await this.meta() : null, ...this.stats };
  }
}

module.exports = { CuratedReader, CUR, META, LAYERS };
