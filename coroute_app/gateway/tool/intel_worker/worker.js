#!/usr/bin/env node
'use strict';
/**
 * v3.64 CoRoute intelligence worker (plan phase 4; runbook docs/intel_worker_runbook_v364.md).
 *
 *   node tool/intel_worker/worker.js [--day YYYY-MM-DD] [--window 30] [--dry-run]
 *
 * Reads the raw export files of the last `window` days up to `day` (default: yesterday, IST), builds the curated
 * layers (tool/intel_worker/jobs.js) and writes them to the intelligence database as a NEW run, then switches
 * `intel_cur_meta` 'latest' to it and keeps the previous run (rollback). Re-running the same day gives the same
 * documents. A run that read no events never switches (a broken source cannot blank the layers).
 *
 * Settings (environment only, never in files):
 *   INTEL_RAW_DIR | INTEL_RAW_READ_PAR_URL   raw source (tool/intel_worker/source.js)
 *   INTEL_SODA_URL, INTEL_ORACLE_USER, INTEL_ORACLE_PASSWORD   intelligence database (the INTEL_BATCH user)
 *   INTEL_K_MIN (5)                           smallest published group of riders
 *   INTEL_WORKER_WINDOW_DAYS (30)             rolling window
 */
const zlib = require('zlib');
const crypto = require('crypto');
const { Aggregator } = require('./jobs');
const { sourceFromEnv } = require('./source');

const CUR = 'intel_cur';
const META = 'intel_cur_meta';
const ERASED = 'intel_cur_erased';
const TYPES = ['erase', 'hazard', 'safety', 'stop', 'review', 'road', 'position', 'weather'];
const DAY = 86400000;

function istYesterday(now = Date.now()) { return new Date(now + 330 * 60000 - DAY).toISOString().slice(0, 10); }
function daysBack(day, n) {
  const t = Date.parse(`${day}T00:00:00Z`);
  if (!Number.isFinite(t)) throw new Error('--day must be YYYY-MM-DD');
  return Array.from({ length: n }, (_, i) => new Date(t - i * DAY).toISOString().slice(0, 10)).reverse();
}

/** Parses one gzipped NDJSON file; bad lines are counted, never fatal. */
function* parseFile(buf, stats) {
  let text;
  try { text = zlib.gunzipSync(buf, { maxOutputLength: 256 * 1024 * 1024 }).toString('utf8'); } catch { stats.badFiles++; return; }
  for (const line of text.split('\n')) {
    if (!line) continue;
    try { yield JSON.parse(line); } catch { stats.badLines++; }
  }
}

async function ensure(soda) {
  for (const c of [CUR, META, ERASED]) await soda.ensureCollection(c);
  await soda.ensureIndex(CUR, { name: `${CUR}_id_ux`, unique: true, fields: [{ path: 'id' }] }).catch(() => {});
  await soda.ensureIndex(CUR, { name: `${CUR}_read_ix`, fields: [{ path: 'layer' }, { path: 'win' }, { path: 'run' }, { path: 'g4' }] }).catch(() => {});
  await soda.ensureIndex(ERASED, { name: `${ERASED}_ph_ux`, unique: true, fields: [{ path: 'ph' }] }).catch(() => {});
}

/**
 * One run. Returns { run, switched, events, docs, counts, stats }.
 * `source` = { list(prefix), read(name) }, `soda` = intelligence database client (null with dryRun).
 */
async function run({ day = istYesterday(), windowDays = 30, source, soda, kMin = 5, dryRun = false, log = console, clock = Date.now } = {}) {
  const days = daysBack(day, Math.max(1, Math.min(180, windowDays)));
  const win = `w${days.length}`;
  if (soda) await ensure(soda);
  // 1. erase list: stored pseudonyms + erase events in this window (read first, so nothing of theirs is counted)
  const erased = new Set();
  if (soda) for (const r of await soda.query(ERASED, {}, { limit: 100000 })) erased.add(r.value.ph);
  const stats = { files: 0, badFiles: 0, badLines: 0, newErased: 0 };
  const files = {};
  for (const ty of TYPES) {
    files[ty] = [];
    for (const d of days) files[ty].push(...(await source.list(`raw/${ty}/dt=${d}/`)));
  }
  const newErased = [];
  for (const name of files.erase) {
    stats.files++;
    for (const e of parseFile(await source.read(name), stats)) {
      if (e && e.ty === 'erase' && typeof e.ph === 'string' && /^[a-f0-9]{32}$/.test(e.ph) && !erased.has(e.ph)) { erased.add(e.ph); newErased.push(e.ph); }
    }
  }
  stats.newErased = newErased.length;
  // 2. one streaming pass over everything else
  const agg = new Aggregator({ kMin, erased });
  for (const ty of TYPES.slice(1)) {
    for (const name of files[ty]) {
      stats.files++;
      let buf;
      try { buf = await source.read(name); } catch (e) { stats.badFiles++; log.warn?.(`[intel-worker] skipped a file: ${String(e && e.message).slice(0, 80)}`); continue; }
      for (const e of parseFile(buf, stats)) if (e && e.ty === ty) agg.add(e);
    }
  }
  const docs = agg.result();
  const counts = docs.reduce((o, d) => { o[d.layer] = (o[d.layer] || 0) + 1; return o; }, {});
  // Same input -> same run id (idempotent re-runs).
  const run = crypto.createHash('sha256').update(`${win}|${day}|${JSON.stringify(docs)}`).digest('hex').slice(0, 16);
  const out = { run, day, window: win, switched: false, events: agg.stats.events, docs: docs.length, counts, stats: { ...stats, ...agg.stats } };
  if (dryRun || !soda) return out;
  if (!agg.stats.events) { log.warn?.('[intel-worker] no events read: layers left as they are'); return out; }
  // 3. erase list first (it must hold even if the rest fails)
  for (const ph of newErased) await soda.upsertBy(ERASED, { ph }, { ph, at: clock() });
  // 4. write the new run (skipped when this exact run is already stored), then switch, then prune
  const already = await soda.findOne(CUR, { win, run });
  if (!already) {
    // a half-written earlier attempt of the same run id is cleared first
    await soda.removeWhere(CUR, { win, run });
    const rows = docs.map((d) => ({ id: `${d.layer}:${win}:${d.cell}:${run}`, win, run, ...d }));
    for (let i = 0; i < rows.length; i += 200) await soda.insertMany(CUR, rows.slice(i, i + 200));
  }
  const metaWin = (await soda.findOne(META, { id: `win:${win}` }))?.value || { id: `win:${win}`, runs: [] };
  const runs = [...metaWin.runs.filter((r) => r !== run), run];
  await soda.upsertBy(META, { id: 'latest' }, { id: 'latest', window: win, run, day, finishedAt: clock(), counts, events: agg.stats.events });
  for (const old of runs.slice(0, -2)) await soda.removeWhere(CUR, { win, run: old });
  await soda.upsertBy(META, { id: `win:${win}` }, { id: `win:${win}`, runs: runs.slice(-2), upd: clock() });
  out.switched = true;
  return out;
}

function sodaFromEnv(env = process.env) {
  if (!env.INTEL_SODA_URL) throw new Error('Set INTEL_SODA_URL (the intelligence database).');
  if (env.INTEL_SODA_URL === 'memory') return new (require('../../src/oracle/memory_soda').MemorySoda)();
  const { SodaClient } = require('../../src/oracle/soda');
  return new SodaClient({ baseUrl: env.INTEL_SODA_URL, user: env.INTEL_ORACLE_USER, password: env.INTEL_ORACLE_PASSWORD, timeoutMs: 30000 });
}

async function main(argv = process.argv.slice(2), env = process.env) {
  const arg = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
  const dryRun = argv.includes('--dry-run');
  const t0 = Date.now();
  const res = await run({
    day: arg('--day') || istYesterday(),
    windowDays: Number(arg('--window') || env.INTEL_WORKER_WINDOW_DAYS || 30),
    kMin: Math.max(2, Number(env.INTEL_K_MIN) || 5),
    source: sourceFromEnv(env),
    soda: dryRun ? null : sodaFromEnv(env),
    dryRun,
  });
  console.log(JSON.stringify({ ...res, seconds: Math.round((Date.now() - t0) / 1000) }));
  return res;
}

if (require.main === module) {
  main().catch((e) => { console.error(`[intel-worker] failed: ${String(e && e.message).replace(/https?:\/\/\S+/g, '<url>')}`); process.exit(1); });
}

module.exports = { run, main, daysBack, istYesterday, parseFile };
