'use strict';
/**
 * v3.64 route weather (#53, src/route_weather.js): samples along the route at the hour the rider gets there, gear
 * advice, the departure hint, caching through the weather proxy, graceful degrade, the per-rider limit, and the live
 * WEATHER_UPDATE (first answer = badges only; later only on a material change or new badges).
 */
process.env.NODE_ENV = 'test';
process.env.WEATHER_URL = 'http://met.test';
delete process.env.WEATHER_PROVIDER;
delete process.env.WEATHER_MET_URL;
process.env.WEATHER_PER_MIN = '200';
process.env.WEATHER_USER_PER_MIN = '8';
process.env.GEO_MIN_INTERVAL_MS = '0';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const RW = require('../src/route_weather');
const { encodePolyline } = require('../src/geo_math');

const hourMs = 3600000;
const hour0 = Math.floor(Date.now() / hourMs) * hourMs;
let calls = 0;
let down = false;
/** The fake world: rain north of 17.5° in the first hour, dry later; 24 °C, light wind. Lat >= 25: very cold. */
function world(lat, i) {
  if (lat >= 25) return { t: 4, wind: 3, gust: 6, cloud: 90, hum: 80, mm: 0, sym: 'cloudy' };
  if (lat >= 17.5 && i <= 1) return { t: 22, wind: 4, gust: 9, cloud: 100, hum: 95, mm: 2.2, sym: 'rain' };
  return { t: 24, wind: 3, gust: 6, cloud: 20, hum: 50, mm: 0, sym: 'fair_day' };
}
function metJson(lat) {
  const ts = [];
  for (let i = 0; i < 72; i++) {
    const w = world(lat, i);
    ts.push({ time: new Date(hour0 + i * hourMs).toISOString().replace('.000Z', 'Z'), data: {
      instant: { details: { air_temperature: w.t, wind_speed: w.wind, wind_speed_of_gust: w.gust, cloud_area_fraction: w.cloud, relative_humidity: w.hum } },
      next_1_hours: { summary: { symbol_code: w.sym }, details: { precipitation_amount: w.mm } },
    } });
  }
  return { properties: { timeseries: ts } };
}
async function fakeFetch(url) {
  if (!String(url).includes('met.test')) return { ok: false, status: 404, headers: { get: () => null }, json: async () => ({}) };
  calls++;
  const lat = Number(new URL(url).searchParams.get('lat'));
  const h = { get: (k) => (String(k).toLowerCase() === 'expires' ? new Date(Date.now() + 2 * hourMs).toUTCString() : null) };
  if (down) return { ok: false, status: 503, headers: h, json: async () => ({}) };
  return { ok: true, status: 200, headers: h, json: async () => metJson(lat) };
}

/** A straight north line from (lat0, 78.4), n km long. */
function northLine(lat0, km) {
  const pts = [];
  for (let k = 0; k <= km; k += 2) pts.push({ lat: lat0 + k / 111.2, lng: 78.4 });
  return pts;
}

let t, rider, other;
before(async () => {
  t = await boot({ geoFetch: fakeFetch });
  rider = await t.register('Weather Rider', 'wx.rider364@coroute.test');
  other = await t.register('Other Rider', 'wx.other364@coroute.test');
});
after(async () => { if (t) await t.gw.shutdown(); });

test('pure: samples every ~30 km with the start, stops and the destination at the expected time', () => {
  const line = northLine(17.0, 200);
  const s = RW.sampleRoute(line, { durationS: 4 * 3600, departS: 1000, stops: [{ name: 'Midway Dhaba', lat: 17.0 + 95 / 111.2, lng: 78.401 }], destinationName: 'Hill Top' });
  assert.equal(s[0].kind, 'start');
  assert.equal(s[s.length - 1].kind, 'destination');
  assert.equal(s[s.length - 1].name, 'Hill Top');
  assert.ok(s.some((x) => x.name === 'Midway Dhaba' && x.kind === 'stop'));
  assert.ok(s.length >= 7 && s.length <= RW.MAX_SAMPLES, String(s.length));
  for (let i = 1; i < s.length; i++) assert.ok(s[i].km > s[i - 1].km && s[i].at >= s[i - 1].at);
  assert.ok(Math.abs(s[s.length - 1].at - (1000 + 4 * 3600)) <= 1);
  const long = RW.sampleRoute(northLine(10, 1200), { durationS: 20 * 3600, departS: 0 });
  assert.equal(long.length, RW.MAX_SAMPLES, 'capped');
  assert.equal(long[long.length - 1].kind, 'destination');
  // a slower group stretches the times
  const slow = RW.sampleRoute(line, { durationS: 2 * 3600, departS: 0, speedKmh: 40 });
  assert.ok(slow[slow.length - 1].at >= 4.9 * 3600);
});

test('pure: feels-like, riding chill and icons', () => {
  assert.ok(RW.rideFeels(10, 60) < 6, 'a 10 °C ride at 60 km/h feels about 5 °C');
  assert.equal(RW.rideFeels(30, 60), 30);
  assert.ok(RW.feelsLike(36, 5, 60) > 40, 'humid heat');
  assert.equal(RW.iconOf({ code: 95 }), 'storm');
  assert.equal(RW.iconOf({ precipMm: 6, precipProb: 90 }), 'heavy_rain');
  assert.equal(RW.iconOf({ precipProb: 70, precipMm: 1 }), 'rain');
  assert.equal(RW.iconOf({ code: 45 }), 'fog');
  assert.equal(RW.iconOf({ cloudPct: 85 }), 'cloudy');
  assert.equal(RW.iconOf({ cloudPct: 40 }), 'partly');
  assert.equal(RW.iconOf({ cloudPct: 5, precipProb: 0 }), 'clear');
});

const S = (o) => ({ lat: 17, lng: 78, km: 0, name: '', kind: 'road', at: 0, hasData: true, icon: 'clear', tempC: 24, feelsC: 24, windKmh: 5, gustKmh: 10, precipProb: 0, precipMm: 0, code: 1, ...o });
test('pure: gear advice for cold, rain, heat, wind, fog and good weather', () => {
  const ids = (samples) => RW.advise(samples, RW.summarize(samples)).map((a) => a.id);
  assert.deepEqual(ids([S({}), S({ km: 30 })]), ['GOOD']);
  assert.ok(ids([S({ tempC: 6 })]).includes('COLD'));
  assert.ok(ids([S({ tempC: 16 })]).includes('COOL'));
  assert.ok(ids([S({ tempC: 2 })]).includes('ICE'));
  const rain = RW.advise([S({}), S({ km: 60, name: 'Warangal', precipProb: 80, precipMm: 1.5, code: 63 })], RW.summarize([S({}), S({ km: 60, name: 'Warangal', precipProb: 80, precipMm: 1.5, code: 63 })]), { tzOffsetMin: 0 });
  assert.equal(rain[0].id, 'RAIN');
  assert.match(rain[0].text, /near Warangal/);
  assert.match(rain[0].text, /rain suit/i);
  const storm = ids([S({ code: 95 })]);
  assert.equal(storm[0], 'STORM');
  // 13:00 IST = 07:30 UTC
  const noonAt = Math.floor(Date.UTC(2026, 10, 18, 7, 30) / 1000);
  const heat = ids([S({ tempC: 38, feelsC: 41, at: noonAt })]);
  assert.ok(heat.includes('HEAT') && heat.includes('HEAT_NOON'));
  assert.ok(ids([S({ gustKmh: 45 })]).includes('WIND'));
  assert.ok(ids([S({ gustKmh: 70 })]).includes('WIND_STRONG'));
  assert.ok(ids([S({ code: 45 })]).includes('FOG'));
  assert.ok(ids([S({ tempC: 12 }), S({ km: 90, tempC: 30 })]).includes('LAYERS'));
  assert.ok(ids([S({}), S({ km: 30, hasData: false }), S({ km: 60, hasData: false })]).includes('PARTIAL'));
});

test('pure: material change and the departure hint', () => {
  const rep = (samples) => ({ summary: RW.summarize(samples), advice: RW.advise(samples, RW.summarize(samples)) });
  const dry = rep([S({}), S({ km: 30 })]);
  const wet = rep([S({}), S({ km: 30, precipProb: 90, precipMm: 3, code: 63 })]);
  assert.equal(RW.materialChange(null, dry).material, false, 'first check: badges only');
  assert.equal(RW.materialChange(dry, dry).material, false);
  const c = RW.materialChange(dry, wet);
  assert.deepEqual(c.reasons, ['RAIN_AHEAD']);
  assert.equal(c.level, 'warn');
  assert.match(RW.bannerFor(c, wet), /Rain likely/);
  assert.deepEqual(RW.materialChange(wet, dry).reasons, ['RAIN_CLEARED']);
  const cold = rep([S({ tempC: 8 }), S({ km: 30, tempC: 8 })]);
  assert.ok(RW.materialChange(dry, cold).reasons.includes('COLDER'));
  assert.equal(RW.pickDeparture({ score: 1 }, [{ shiftMin: 60, score: 0 }]), null, 'nothing to avoid');
  const d = RW.pickDeparture({ score: 6, reason: 'rain' }, [{ shiftMin: -60, score: 5 }, { shiftMin: 60, score: 0 }, { shiftMin: 120, score: 0 }], { place: 'Warangal' });
  assert.equal(d.shiftMin, 60);
  assert.equal(d.text, 'Leave 1 hour later to avoid the rain near Warangal.');
});

const plan = (body, tok = rider.token) => t.api('POST', '/geo/weather/route', body, tok);

test('planning: rain ahead, gear advice, a departure hint; the second ask is served from the cache', async () => {
  calls = 0;
  const line = northLine(17.0, 140);
  const r = await plan({ polyline: encodePolyline(line), durationS: 3600, departAt: Math.floor(Date.now() / 1000), destinationName: 'North Point' });
  assert.equal(r.status, 200, JSON.stringify(r.json));
  assert.equal(r.json.available, true);
  assert.ok(r.json.samples.length >= 5);
  const north = r.json.samples.filter((s) => s.lat >= 17.5);
  assert.ok(north.some((s) => s.icon === 'rain' || s.icon === 'drizzle'), JSON.stringify(north.map((s) => s.icon)));
  assert.ok(r.json.samples.some((s) => s.cloudPct != null && s.tempC != null && s.feelsC != null && s.gustKmh != null));
  assert.ok(r.json.advice.some((a) => a.id === 'RAIN'));
  assert.ok(r.json.departure && r.json.departure.shiftMin > 0, JSON.stringify(r.json.departure));
  assert.ok(r.json.advice.some((a) => a.id === 'DEPART'));
  assert.match(r.json.attribution, /MET Norway/);
  assert.ok(!JSON.stringify(r.json).includes(rider.user.userId), 'no rider data in the answer');
  const used = calls;
  assert.ok(used > 0 && used <= 12, `one call per cell (${used})`);
  const again = await plan({ polyline: encodePolyline(line), durationS: 3600, departAt: Math.floor(Date.now() / 1000) });
  assert.equal(again.status, 200);
  assert.equal(calls, used, 'cached cells: no new upstream calls');
});

test('planning: cold route -> warm-gear advice; points form works', async () => {
  const pts = northLine(25.2, 60).map((p) => [p.lat, p.lng]);
  const r = await plan({ points: pts, durationS: 3600 });
  assert.equal(r.status, 200);
  const ids = r.json.advice.map((a) => a.id);
  assert.ok(ids.includes('COLD'), ids.join(','));
  assert.ok(r.json.samples.every((s) => s.icon === 'cloudy'));
});

test('provider down: 200 with available:false (never an error); bad input: 422', async () => {
  down = true;
  try {
    const r = await plan({ points: northLine(30.2, 40).map((p) => [p.lat, p.lng]) });
    assert.equal(r.status, 200);
    assert.equal(r.json.available, false);
  } finally { down = false; }
  const bad = await plan({ points: [[1, 2]] });
  assert.equal(bad.status, 422);
  const bad2 = await plan({ polyline: 'not a polyline \u0001' });
  assert.equal(bad2.status, 422);
});

test('per-rider limit applies to the route weather too', async () => {
  const body = { points: northLine(17.0, 20).map((p) => [p.lat, p.lng]) };
  let last = null;
  for (let i = 0; i < 9; i++) last = await plan(body, other.token);
  assert.equal(last.status, 429);
});

test('live ride: first update shows badges, nothing repeats, a material change gets a banner; members only', async () => {
  const c = await t.api('POST', '/convoys', { name: 'Weather ride' }, rider.token);
  assert.ok(c.status < 300, JSON.stringify(c.json));
  const gid = c.json.groupId || c.json.convoy?.groupId;
  const room = t.gw.convoys.rooms.get(gid);
  assert.ok(room);
  room.meta.tripStatus = 'STARTED';
  room.meta.route = { polyline: encodePolyline(northLine(19.0, 120)), durationS: 2 * 3600, distanceM: 120000 };
  const me = room.riders.get(rider.user.userId);
  Object.assign(me, { lat: 19.0 + 30 / 111.2, lng: 78.4, lastSeenEpochMs: Date.now() });
  const rw = t.gw.geo.routeWeather;
  // the live part with a controllable forecast (the proxy and its cache are covered above)
  let temp = 24;
  let asked = null;
  const realWeather = t.gw.geo.weather.bind(t.gw.geo);
  t.gw.geo.weather = async (pts) => { asked = pts; return { points: pts.map((p) => ({ ...p, precipProb: 0, precipMm: 0, code: 1, tempC: temp, windKmh: 5, gustKmh: 8, cloudPct: 10 })), source: 'X', attribution: 'X' }; };
  const events = [];
  const on = (g, ev) => { if (g === gid && ev.type === 'WEATHER_UPDATE') events.push(ev); };
  t.gw.convoys.on('event', on);
  try {
    const first = await rw.liveCheck(gid, { force: true });
    assert.equal(first.emitted, true);
    assert.equal(events.length, 1);
    assert.equal(events[0].material, false);
    assert.ok(events[0].weather.samples.length >= 3);
    assert.ok(Math.min(...asked.map((p) => p.lat)) >= 19.0 + 25 / 111.2, 'from the group position forward');
    assert.ok(events[0].weather.samples[0].km >= 25, 'km along the whole route');
    assert.equal(await rw.liveCheck(gid), null, 'not again before ROUTE_WEATHER_EVERY_MIN');
    const same = await rw.liveCheck(gid, { force: true });
    assert.equal(same.emitted, false, 'no change, no message');
    temp = 9;
    const colder = await rw.liveCheck(gid, { force: true });
    assert.equal(colder.emitted, true);
    const ev = events[events.length - 1];
    assert.equal(ev.material, true);
    assert.ok(ev.reasons.includes('COLDER'));
    assert.match(ev.banner, /cold/i);
    const got = await t.api('GET', `/convoys/${gid}/weather`, null, rider.token);
    assert.equal(got.status, 200);
    assert.ok(got.json.weather && got.json.weather.samples.length >= 3);
    const no = await t.api('GET', `/convoys/${gid}/weather`, null, other.token);
    assert.equal(no.status, 403);
    // tick picks live rides only and respects the spacing
    assert.equal(await rw.tick(), 0, 'just checked');
    room.meta.tripStatus = 'ENDED';
    assert.equal(await rw.liveCheck(gid, { force: true }), null, 'ended rides are not checked');
    assert.equal(rw.latest(gid), null);
  } finally {
    t.gw.convoys.off('event', on);
    t.gw.geo.weather = realWeather;
    room.meta.tripStatus = 'STARTED';
    await t.api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, rider.token);
  }
});

test('live ride: TRIP_STATUS event with tripStatus=STARTED schedules live weather check', async () => {
  const c = await t.api('POST', '/convoys', { name: 'Trip status weather' }, rider.token);
  assert.ok(c.status < 300, JSON.stringify(c.json));
  const gid = c.json.groupId || c.json.convoy?.groupId;
  const room = t.gw.convoys.rooms.get(gid);
  assert.ok(room);
  room.meta.tripStatus = 'STARTED';
  room.meta.route = { polyline: encodePolyline(northLine(19.0, 120)), durationS: 2 * 3600, distanceM: 120000 };
  const me = room.riders.get(rider.user.userId);
  Object.assign(me, { lat: 19.0 + 30 / 111.2, lng: 78.4, lastSeenEpochMs: Date.now() });
  const rw = t.gw.geo.routeWeather;
  const realSoonMs = rw.soonMs;
  const realWeather = t.gw.geo.weather.bind(t.gw.geo);
  rw.soonMs = 20;
  let called = 0;
  t.gw.geo.weather = async (pts) => {
    called += 1;
    return { points: pts.map((p) => ({ ...p, precipProb: 0, precipMm: 0, code: 1, tempC: 24, windKmh: 5, gustKmh: 8, cloudPct: 10 })), source: 'X', attribution: 'X' };
  };
  try {
    t.gw.convoys.emit('event', gid, { type: 'TRIP_STATUS', tripStatus: 'STARTED' });
    await new Promise((r) => setTimeout(r, 120));
    assert.equal(called, 1);
  } finally {
    rw.soonMs = realSoonMs;
    t.gw.geo.weather = realWeather;
    await t.api('POST', `/convoys/${gid}/status`, { status: 'ENDED' }, rider.token);
  }
});
