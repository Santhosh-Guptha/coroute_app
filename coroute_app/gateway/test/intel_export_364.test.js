'use strict';
// v3.64 intelligence raw export (src/intel_export.js), curated reader (src/intel_curated.js) and the worker
// (tool/intel_worker). Off by default; pseudonymised; consenting riders only; never in the way of rides / SOS.
process.env.NODE_ENV = 'test';
const { test, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const zlib = require('zlib');
const { EventEmitter } = require('events');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { IntelExport, attachIntelExport, exportConfig, whyOff, pseudonymizer } = require('../src/intel_export');
const { CuratedReader } = require('../src/intel_curated');
const worker = require('../tool/intel_worker/worker');
const { dirSource } = require('../tool/intel_worker/source');
const { Aggregator } = require('../tool/intel_worker/jobs');
const { makeEngine, ride, consentAll, quiet } = require('./_intel_helpers');

const KEY = 'k'.repeat(40);
const SCRATCH = fs.mkdtempSync(path.join(process.env.CLAUDE_SCRATCH || os.tmpdir(), 'intel-export-'));
after(() => fs.rmSync(SCRATCH, { recursive: true, force: true }));
let dirN = 0;
const newDir = () => path.join(SCRATCH, `d${++dirN}`);

const cfgOf = (over = {}) => ({ ...exportConfig({}), enabled: true, pseudoKey: KEY, parUrl: 'https://upload.example.test/p/x/o/', spoolDir: newDir(), ...over });
const consentOf = (map) => ({ peek: (u) => map[u], get: async (u) => map[u] === true });
const okFetch = (calls) => async (url, opts) => { calls.push({ url, opts }); return { ok: true, status: 200 }; };
const readSpool = (dir) => fs.existsSync(dir) ? fs.readdirSync(dir).filter((n) => n.endsWith('.ndjson.gz')).map((n) => zlib.gunzipSync(fs.readFileSync(path.join(dir, n))).toString()).join('') : '';
const PII = /@|\+91\d{10}|\b\d{10}\b/;

test('off by default: no listeners, no timers, no files, record() does nothing', async () => {
  assert.equal(exportConfig({}).enabled, false);
  const convoys = new EventEmitter();
  const intel = { consent: consentOf({}) };
  const before = convoys.listenerCount('event') + convoys.listenerCount('emergency');
  const ex = attachIntelExport({ intel, convoys, logger: quiet, cfg: exportConfig({}) });
  assert.equal(ex.enabled, false);
  assert.equal(convoys.listenerCount('event') + convoys.listenerCount('emergency'), before);
  assert.equal(intel.exporter, undefined, 'engine hook not set');
  assert.equal(ex.timers.length, 0);
  assert.equal(ex.record('hazard', { e: 'skid' }, 'u1'), false);
  assert.equal(await ex.flush(), 0);
  assert.equal(await ex.upload(), 0);
  assert.equal(fs.existsSync(ex.cfg.spoolDir) && fs.readdirSync(ex.cfg.spoolDir).some((n) => n.includes(process.pid)), false);
});

test('also off without a long key or an https target (never a weak pseudonym)', () => {
  assert.match(whyOff({ ...cfgOf(), pseudoKey: '' }), /INTEL_PSEUDO_KEY/);
  assert.match(whyOff({ ...cfgOf(), pseudoKey: 'short' }), /INTEL_PSEUDO_KEY/);
  assert.match(whyOff({ ...cfgOf(), parUrl: 'http://example.test/' }), /https/);
  assert.equal(whyOff(cfgOf()), '');
});

test('pseudonyms: stable, keyed, and no raw id / e-mail / phone in the files', async () => {
  const a = pseudonymizer(KEY), b = pseudonymizer('z'.repeat(40));
  assert.equal(a.rider('user-1'), a.rider('user-1'));
  assert.notEqual(a.rider('user-1'), b.rider('user-1'));
  assert.match(a.rider('user-1'), /^[a-f0-9]{32}$/);
  const uid = 'rider.name@example.com';
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({ [uid]: true }) });
  ex.record('hazard', { e: 'skid', g7: 'tdr1v9q', hb: 2, sb: 1, t: Date.now(), conf: 1 }, uid);
  ex.fromRaw({ uid, k: 'ride', t: Date.now(), d: { c: [['tdr1v9', 3, 500, 40, 10, 2000]], s: [] } });
  await ex.flush();
  const out = readSpool(ex.cfg.spoolDir);
  assert.ok(out.includes(a.rider(uid)));
  assert.ok(!out.includes(uid));
  assert.ok(!PII.test(out), 'no e-mail or phone in the export');
});

test('positions: one per 30 s, geohash-7, speed in 5 km/h steps, time in 30 s steps', async () => {
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({ u1: true }) });
  const acc = { uid: 'u1', gid: 'G1', heading: 93 };
  const t0 = Date.UTC(2026, 10, 10, 4, 30, 7);
  for (const dt of [0, 10000, 20000, 31000, 45000, 62000]) ex.samplePosition(acc, { lat: 12.97161234, lng: 77.59461234, t: t0 + dt, v: 47.6 });
  await ex.flush();
  const rows = readSpool(ex.cfg.spoolDir).trim().split('\n').map((l) => JSON.parse(l));
  assert.equal(rows.length, 3);
  for (const r of rows) {
    assert.equal(r.ty, 'position');
    assert.equal(r.g7.length, 7);
    assert.equal(r.v, 50);
    assert.equal(r.t % 30000, 0);
    assert.equal(r.hb, 2);
    assert.ok(!('lat' in r) && !('lng' in r) && !('uid' in r));
  }
});

test('consent: off = nothing; unknown = checked again before writing', async () => {
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({ off: false, later: undefined }) });
  assert.equal(ex.record('hazard', { e: 'skid', g7: 'tdr1v9q', t: Date.now() }, 'off'), false);
  ex.record('hazard', { e: 'skid', g7: 'tdr1v9q', t: Date.now() }, 'later'); // get() answers false
  await ex.flush();
  assert.equal(readSpool(ex.cfg.spoolDir), '');
  assert.equal(ex.stats.noConsent, 2);
});

test('bounded: event buffer cap and spool cap drop the oldest', async () => {
  const ex = new IntelExport({ cfg: cfgOf({ maxEvents: 100, batchEvents: 50 }), logger: quiet, consent: consentOf({}) });
  for (let i = 0; i < 250; i++) ex.record('weather', { g5: 'tdr1v', t: Date.now(), temp: i });
  assert.equal(ex.buf.length, 100);
  assert.equal(ex.stats.dropped, 150);
  const small = new IntelExport({ cfg: cfgOf({ spoolMaxMb: 1, batchEvents: 2000 }), logger: quiet, consent: consentOf({}) });
  const noise = () => require('crypto').randomBytes(24).toString('hex');
  for (let round = 0; round < 14; round++) {
    for (let i = 0; i < 2000; i++) small.record('weather', { g5: 'tdr1v', t: Date.now(), icon: noise(), x: noise(), y: noise() });
    await small.flush();
  }
  const total = fs.readdirSync(small.cfg.spoolDir).reduce((s, n) => s + fs.statSync(path.join(small.cfg.spoolDir, n)).size, 0);
  assert.ok(total <= 1024 * 1024, `spool ${total} bytes`);
  assert.ok(small.stats.filesDropped > 0);
});

test('upload: PUT to raw/<type>/dt=/hh=/ then the spool file is gone', async () => {
  const calls = [];
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({}), fetchImpl: okFetch(calls), nodeName: 'vm1' });
  ex.record('weather', { g5: 'tdr1v', t: Date.UTC(2026, 10, 17, 9, 15), temp: 24 });
  assert.equal(await ex.tick(), 1);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].opts.method, 'PUT');
  assert.match(calls[0].url, /^https:\/\/upload\.example\.test\/p\/x\/o\/raw\/weather\/dt%3D2026-11-17\/hh%3D09\/vm1-\d+-\d+-\d+\.ndjson\.gz$/);
  assert.equal(fs.readdirSync(ex.cfg.spoolDir).length, 0);
  assert.equal(ex.stats.uploaded, 1);
});

test('a dead target never throws: backoff, then the file is dropped after 3 tries; secrets not in the error', async () => {
  const clock = { now: Date.now() };
  let n = 0;
  const failing = async () => { n++; throw new Error('connect ECONNREFUSED https://upload.example.test/p/secret-token/o/'); };
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({}), fetchImpl: failing, clock: () => clock.now });
  ex.record('weather', { g5: 'tdr1v', t: clock.now, temp: 20 });
  await ex.tick();
  assert.equal(n, 1);
  await ex.upload(); // not due yet
  assert.equal(n, 1);
  clock.now += 61000; await ex.upload();
  clock.now += 5 * 60000 + 1000; await ex.upload();
  assert.equal(n, 3);
  assert.equal(fs.readdirSync(ex.cfg.spoolDir).length, 0, 'dropped after 3 failures');
  assert.equal(ex.stats.filesDropped, 1);
  assert.ok(!ex.stats.lastError.includes('secret-token'));
  // a hanging target times out (timeout honoured through AbortSignal)
  const hang = (url, { signal }) => new Promise((res, rej) => signal.addEventListener('abort', () => rej(new Error('aborted'))));
  const ex2 = new IntelExport({ cfg: cfgOf({ timeoutMs: 1000 }), logger: quiet, consent: consentOf({}), fetchImpl: hang });
  ex2.record('weather', { g5: 'tdr1v', t: Date.now(), temp: 20 });
  const t0 = Date.now();
  const keep = setInterval(() => {}, 100); // AbortSignal.timeout timers do not hold the test process open
  try { await ex2.tick(); } finally { clearInterval(keep); }
  assert.ok(Date.now() - t0 < 5000);
  // while the node sheds load nothing is uploaded
  const calls = [];
  const ex3 = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({}), fetchImpl: okFetch(calls), shedding: () => true });
  ex3.record('weather', { g5: 'tdr1v', t: Date.now(), temp: 20 });
  await ex3.tick();
  assert.equal(calls.length, 0);
});

test('hooks never throw into ride flows, whatever they are given', () => {
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: { peek() { throw new Error('boom'); }, get: async () => { throw new Error('boom'); } } });
  assert.doesNotThrow(() => ex.onEmergency('G', { lat: 'x', status: 'RESOLVED', userId: 'u' }, 'RESOLVED'));
  assert.doesNotThrow(() => ex.onEmergency('G', null, 'RESOLVED'));
  assert.doesNotThrow(() => ex.onRoomEvent('G', { type: 'WEATHER_UPDATE', weather: { samples: [null, { lat: 1 }, 'x'] } }));
  assert.doesNotThrow(() => ex.samplePosition({ uid: 'u', gid: 'g' }, { lat: NaN, t: 'x' }));
  assert.doesNotThrow(() => ex.fromRaw({ k: 'evs', d: { e: [null, 5] } }));
  assert.doesNotThrow(() => ex.record('hazard', { e: 'skid' }, 'u'));
});

test('SOS / crash outcomes and weather are codes and cells only (no rider id, no text)', async () => {
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({ u1: true }) });
  const raised = Date.UTC(2026, 10, 17, 10, 0);
  ex.onEmergency('G1', { userId: 'u1', type: 'SOS', status: 'RESOLVED', resolveReason: 'RIDE_ENDED', lat: 12.9716, lng: 77.5946, raisedAt: raised, resolvedAt: raised + 12 * 60000, message: 'help me at home' }, 'RESOLVED');
  ex.onRoomEvent('G1', { type: 'WEATHER_UPDATE', weather: { samples: [{ lat: 12.9716, lng: 77.5946, at: Math.floor(raised / 1000), tempC: 18.44, precipProb: 70, hasData: true, icon: 'rain', name: 'Home street' }] } });
  await ex.flush();
  const out = readSpool(ex.cfg.spoolDir);
  const rows = out.trim().split('\n').map((l) => JSON.parse(l));
  const s = rows.find((r) => r.ty === 'safety');
  assert.deepEqual([s.kind, s.code, s.reason, s.min, s.g5.length], ['sos', 'RESOLVED', 'RIDE_ENDED', 12, 5]);
  assert.ok(!('ph' in s));
  const w = rows.find((r) => r.ty === 'weather');
  assert.equal(w.temp, 18.4); assert.equal(w.rainP, 70); assert.equal(w.g5.length, 5);
  assert.ok(!out.includes('help me') && !out.includes('Home street') && !out.includes('u1'));
});

test('engine integration: a consenting rider\'s trimmed ride exports positions + road counters; others nothing', async () => {
  const env = makeEngine();
  await env.engine.init();
  await consentAll(env, ['yes']);
  await env.engine.consent.set('no', false);
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: env.engine.consent, clock: () => env.clock.now });
  env.engine.exporter = ex;
  const legs = [{ deg: 90, km: 4, kmh: 40 }];
  ride(env, { userId: 'yes', gid: 'R1', legs });
  ride(env, { userId: 'no', gid: 'R2', legs });
  env.engine.onRoomEnded('R1'); env.engine.onRoomEnded('R2');
  await env.engine.flushRaw();
  await ex.flush();
  const rows = readSpool(ex.cfg.spoolDir).trim().split('\n').map((l) => JSON.parse(l));
  const ps = pseudonymizer(KEY);
  const pos = rows.filter((r) => r.ty === 'position');
  assert.ok(pos.length >= 6 && pos.length <= 12, `positions ${pos.length}`); // ~6 min ride, trimmed ends, one per 30 s
  assert.ok(pos.every((r) => r.ph === ps.rider('yes')));
  assert.ok(rows.some((r) => r.ty === 'road' && r.ph === ps.rider('yes')));
  assert.ok(!rows.some((r) => r.ph === ps.rider('no')));
});

test('pull: stops and reviews since the watermark, consenting riders only, never the review text or name', async () => {
  const soda = new MemorySoda();
  const now = Date.UTC(2026, 10, 17, 8, 0);
  await soda.insert('rider_stops', { stopId: 's1', userId: 'yes', cellId: 'cell:1:2', lat: 12.97, lng: 77.59, minutes: 35, guess: 'FOOD', reason: 'food', startedAt: now - 3600000, updatedAt: now });
  await soda.insert('rider_stops', { stopId: 's2', userId: 'no', cellId: 'cell:1:3', lat: 12.97, lng: 77.6, minutes: 20, updatedAt: now });
  await soda.insert('place_reviews', { reviewId: 'pr_1', userId: 'yes', placeId: 'cell:1:2', placeName: 'Raju Dhaba', category: 'food', lat: 12.97, lng: 77.59, rating: 4, text: 'call me on 9876543210', chips: ['tasty'], status: 'PUBLISHED', updatedAt: now });
  const ex = new IntelExport({ cfg: cfgOf(), logger: quiet, consent: consentOf({ yes: true, no: false }), clock: () => now });
  assert.deepEqual(await ex.pull(soda), { stops: 1, reviews: 1 });
  assert.deepEqual(await ex.pull(soda), { stops: 0, reviews: 0 }, 'watermark moved on');
  await ex.flush();
  const out = readSpool(ex.cfg.spoolDir);
  assert.ok(out.includes('"stars":4') && out.includes('"cell":"cell:1:2"'));
  assert.ok(!out.includes('Raju') && !out.includes('9876543210') && !out.includes('call me'));
});

// ------------------------------------------------------------------------------------------------- worker
function writeRaw(root, type, day, events) {
  const dir = path.join(root, 'raw', type, `dt=${day}`, 'hh=10');
  fs.mkdirSync(dir, { recursive: true });
  const n = fs.readdirSync(dir).length;
  fs.writeFileSync(path.join(dir, `vm1-${n}.ndjson.gz`), zlib.gzipSync(events.map((e) => JSON.stringify({ v: 1, ty: type, ...e })).join('\n') + '\n'));
}

function fixture(root) {
  const day = '2026-11-17';
  const t = Date.UTC(2026, 10, 17, 4, 30); // 10:00 IST
  const ph = (i) => i.toString(16).padStart(32, '0');
  // 5 riders skid at one cell (published), 4 at another (not: k = 5)
  writeRaw(root, 'hazard', day, [...[1, 2, 3, 4, 5].map((i) => ({ ph: ph(i), e: 'skid', g7: 'tdr1v9q', t })), ...[1, 2, 3, 4].map((i) => ({ ph: ph(i), e: 'pothole', g7: 'tdr1v9r', t }))]);
  writeRaw(root, 'stop', '2026-11-16', [1, 2, 3, 4, 5, 6].map((i) => ({ ph: ph(i), cell: 'cell:1:2', g7: 'tdr1v9q', min: 20 + i * 2, reason: 'FOOD', hour: 13, t })));
  writeRaw(root, 'review', day, [{ ph: ph(1), place: 'cell:1:2', stars: 2, t: t - 1000 }, { ph: ph(1), place: 'cell:1:2', stars: 4, t, chips: ['tasty'] }, { ph: ph(2), place: 'cell:1:2', stars: 5, t, chips: ['tasty', 'clean'] }]);
  writeRaw(root, 'position', day, [1, 2, 3, 4, 5].flatMap((i) => [{ ph: ph(i), g7: 'tdr1v9q', v: 40 + i * 5, t }]));
  writeRaw(root, 'road', day, [1, 2, 3, 4, 5].map((i) => ({ ph: ph(i), t, c: [['tdr1v9', 3, 1000, 90, 0, 0]] })));
  writeRaw(root, 'weather', day, [{ g5: 'tdr1v', t, rainP: 80, temp: 22 }, { g5: 'tdr1v', t, rainP: 10, temp: 24, gust: 45 }]);
  writeRaw(root, 'safety', day, [1, 2, 3, 4, 5].map(() => ({ kind: 'sos', code: 'RESOLVED', reason: 'BY_RIDER', g5: 'tdr1v', t, min: 10 })));
  return { day, ph };
}

test('worker: aggregates the fixture right, k-anonymous, no pseudonyms in the output', async () => {
  const root = newDir();
  const { day } = fixture(root);
  const soda = new MemorySoda();
  const res = await worker.run({ day, windowDays: 2, source: dirSource(root), soda, kMin: 5, log: quiet });
  assert.equal(res.switched, true);
  const docs = (await soda.query('intel_cur', {}, { limit: 1000 })).map((r) => r.value);
  const hz = docs.filter((d) => d.layer === 'hotspots' && d.kind === 'hazard');
  assert.deepEqual(hz.map((d) => d.cell), ['tdr1v9q'], 'the 4-rider cell is not published');
  assert.equal(hz[0].score, 15); assert.equal(hz[0].riders, 5);
  const sf = docs.find((d) => d.kind === 'safety');
  assert.equal(sf.events, 5); assert.equal(sf.avgOpenMin, 10);
  const pl = docs.find((d) => d.layer === 'places');
  assert.equal(pl.stops.n, 6); assert.equal(pl.stops.medianMin, 27); assert.equal(pl.stops.hours[13], 6);
  assert.equal(pl.reviews.n, 2); assert.equal(pl.reviews.avgStars, 4.5, 'latest review per rider'); assert.equal(pl.reviews.chips.tasty, 2);
  const sp = docs.find((d) => d.layer === 'speed');
  assert.equal(sp.cell, 'tdr1v9'); assert.equal(sp.tb['3'].avgKmh, 40); assert.equal(sp.hours['10'].p50Kmh, 55);
  const wx = docs.find((d) => d.layer === 'weather_risk');
  assert.equal(wx.hours['10'].rain, 0.5); assert.equal(wx.hours['10'].wind, 0.5); assert.equal(wx.hours['10'].risk, 33);
  assert.ok(!JSON.stringify(docs).match(/0{20,}[1-9a-f]/), 'no pseudonyms in curated output');
  const meta = (await soda.findOne('intel_cur_meta', { id: 'latest' })).value;
  assert.equal(meta.run, res.run); assert.equal(meta.window, 'w2');
});

test('worker: re-running the same day is idempotent; erase removes a rider; an empty source never switches', async () => {
  const root = newDir();
  const { day, ph } = fixture(root);
  const soda = new MemorySoda();
  const a = await worker.run({ day, windowDays: 2, source: dirSource(root), soda, kMin: 5, log: quiet });
  const n1 = (await soda.query('intel_cur', {}, { limit: 1000 })).length;
  const b = await worker.run({ day, windowDays: 2, source: dirSource(root), soda, kMin: 5, log: quiet });
  assert.equal(b.run, a.run);
  assert.equal((await soda.query('intel_cur', {}, { limit: 1000 })).length, n1, 'no duplicates');
  // rider 5 deletes the account: hotspot falls to 4 riders -> no longer published
  writeRaw(root, 'erase', day, [{ ph: ph(5), t: Date.now() }]);
  const c = await worker.run({ day, windowDays: 2, source: dirSource(root), soda, kMin: 5, log: quiet });
  assert.notEqual(c.run, a.run);
  const cur = (await soda.query('intel_cur', { run: c.run }, { limit: 1000 })).map((r) => r.value);
  assert.ok(!cur.some((d) => d.kind === 'hazard'));
  assert.ok(await soda.findOne('intel_cur_erased', { ph: ph(5) }));
  // later runs keep honouring the stored erase list even without the erase file
  // empty window: nothing read -> 'latest' stays
  const d = await worker.run({ day: '2026-01-01', windowDays: 1, source: dirSource(newDir()), soda, kMin: 5, log: quiet });
  assert.equal(d.switched, false);
  assert.equal((await soda.findOne('intel_cur_meta', { id: 'latest' })).value.run, c.run);
  // only the newest 2 runs of a window are kept
  const runs = new Set((await soda.query('intel_cur', {}, { limit: 1000 })).map((r) => r.value.run));
  assert.ok(runs.size <= 2);
});

test('worker aggregator ignores malformed and out-of-range rows', () => {
  const agg = new Aggregator({ kMin: 1 });
  for (const e of [null, { ty: 'hazard', g7: 'bad', e: 'skid' }, { ty: 'position', g7: 'tdr1v9q', v: 900, t: 1 }, { ty: 'review', place: 'x', stars: 9, ph: 'a' }, { ty: 'road', c: [['tdr1v9', 0, 1000, 1, 0, 0]] }]) agg.add(e);
  assert.equal(agg.result().length, 0);
  assert.ok(agg.stats.invalid >= 5);
});

test('curated reader: off by default; on = serves the latest run per tile, cached, stale on error', async () => {
  const root = newDir();
  const { day } = fixture(root);
  const soda = new MemorySoda();
  await worker.run({ day, windowDays: 2, source: dirSource(root), soda, kMin: 5, log: quiet });
  assert.deepEqual(await new CuratedReader({ soda, logger: quiet }).layer('hotspots', { tiles: ['tdr1'] }), []);
  const rd = new CuratedReader({ soda, logger: quiet, enabled: true });
  const cells = await rd.layer('hotspots', { tiles: ['tdr1'] });
  assert.equal(cells.length, 2);
  assert.ok(cells.every((c) => !('run' in c) && !('id' in c)));
  await rd.layer('hotspots', { tiles: ['tdr1'] });
  assert.equal(rd.stats.hits, 1);
  rd.cache.peek('hotspots:w2:' + (await rd.meta()).run + ':tdr1').at = 0; // expire
  soda.query = async () => { throw new Error('db down'); };
  assert.equal((await rd.layer('hotspots', { tiles: ['tdr1'] })).length, 2, 'stale answer while the database is down');
  assert.deepEqual(await rd.layer('nope', { tiles: ['tdr1'] }), []);
});

test('gateway boot: export off and /api/intel/curated answers enabled:false by default', async () => {
  const { boot } = require('./_helpers');
  const t = await boot();
  try {
    assert.equal(t.gw.intel.exportStatus().enabled, false);
    assert.equal(t.gw.intel.exporter, undefined);
    const u = await t.register('Curated Reader', 'curated.reader364@coroute.test');
    const r = await t.api('GET', '/intel/curated/hotspots?tiles=tdr1', null, u.token);
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.enabled, false);
  } finally { await t.gw.shutdown(); }
});

// v3.64 ops: upload-link expiry warning (INTEL_RAW_EXPIRES_AT) and failures; the public health shows a flag only.
test('upload link expiry: no default date, warns under 14 days, public health is a flag only', () => {
  assert.strictEqual(exportConfig({}).expiresAt, 0, 'no hard-coded expiry');
  const now = Date.parse('2027-02-10T00:00:00Z');
  const cfg = cfgOf({ expiresAt: Date.parse('2027-02-16T10:12:12Z') });
  const ex = new IntelExport({ cfg, logger: quiet, consent: consentOf({}), clock: () => now });
  const st = ex.status();
  assert.strictEqual(st.daysUntilExpiry, 6);
  assert.ok(st.alerts.some((a) => /expires in 6 days/.test(a)));
  const fresh = new IntelExport({ cfg: cfgOf({ expiresAt: now + 60 * 86400000 }), logger: quiet, consent: consentOf({}), clock: () => now });
  assert.deepStrictEqual(fresh.status().alerts, []);
  fresh.stats.uploadFailed = 2;
  assert.strictEqual(fresh.status().alerts.length, 1);
  assert.ok(!JSON.stringify(st).includes('upload.example.test'), 'the upload link never appears in status');
});
