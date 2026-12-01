'use strict';
/**
 * v3.64 route weather (#53): the weather a rider or group will meet ALONG the route, at the hour they get there,
 * with plain gear advice (jacket, rain suit, gloves, hydration...) and a departure-time hint while planning, and
 * live updates during a ride (WEATHER_UPDATE to the room only when something material changed).
 *
 * Data: the existing gateway weather proxy (src/geo.js weather(), provider adapter src/weather_met.js). Default
 * provider is MET Norway (free for commercial use with credit, CC BY 4.0 / NLOD 2.0). WEATHER_PROVIDER=open-meteo
 * switches to Open-Meteo, whose FREE tier is for non-commercial use only (a paid Open-Meteo plan or another
 * provider can be plugged into the same adapter). WEATHER_URL / WEATHER_CACHE_MIN / WEATHER_PER_MIN apply as before:
 * every point is a 0.1 degree grid cell cached >= 30 min, upstream calls stay inside the per-minute budget, and
 * phones never call a weather provider directly. No weather is never an error: the answer says available:false.
 *
 * Planning:  POST /api/geo/weather/route  { polyline | points, durationS, departAt, speedKmh, stops, tzOffsetMin }
 * Live:      the leased job (prefer the live node) checks STARTED / PAUSED rides every ROUTE_WEATHER_EVERY_MIN (30)
 *            from the group's rearmost rider forward; GET /api/convoys/:groupId/weather returns the latest one.
 * Nothing about riders (names, ids, exact positions) is in a weather answer: sample points are on the route line.
 */
const config = require('./config');
const { haversine, decodePolyline } = require('./geo_math');
const { ValidationError } = require('./validate');

const MAX_SAMPLES = 12;
const LIVE_STATUSES = ['STARTED', 'PAUSED'];

// ------------------------------------------------------------------ pure helpers

const num = (v) => (v === null || v === undefined || v === '' || typeof v === 'boolean' ? NaN : Number(v));
const fin = (v) => typeof v === 'number' && Number.isFinite(v);

/** Input of the planning endpoint -> { line, durationS, departS, speedKmh, stops, tzOffsetMin }. Throws ValidationError. */
function parseRouteInput(body, nowS = Math.floor(Date.now() / 1000)) {
  const b = body && typeof body === 'object' ? body : {};
  let line = null;
  if (typeof b.polyline === 'string' && b.polyline) {
    if (b.polyline.length > 200000) throw new ValidationError('Route is too long.', { polyline: 'Route is too long.' });
    line = decodePolyline(b.polyline, 20000);
  } else if (Array.isArray(b.points) && b.points.length <= 5000) {
    line = b.points.map((p) => (Array.isArray(p) ? { lat: num(p[0]), lng: num(p[1]) } : { lat: num(p && p.lat), lng: num(p && p.lng) }));
  }
  if (!line || line.length < 2) throw new ValidationError('Send the route (polyline or 2+ points).', { polyline: 'Send the route.' });
  for (const p of line) {
    if (!Number.isFinite(p.lat) || !Number.isFinite(p.lng) || Math.abs(p.lat) > 90 || Math.abs(p.lng) > 180) {
      throw new ValidationError('Route points need valid lat and lng.', { points: 'Invalid point.' });
    }
  }
  let departS = b.departAt === undefined || b.departAt === null ? nowS : num(b.departAt);
  if (!Number.isFinite(departS)) throw new ValidationError('departAt must be a time (epoch seconds).', { departAt: 'Invalid time.' });
  if (departS > 1e11) departS = Math.round(departS / 1000);
  departS = Math.round(Math.max(nowS - 3600, Math.min(nowS + 46 * 3600, departS)));
  const dur = num(b.durationS);
  const speed = num(b.speedKmh);
  const tz = num(b.tzOffsetMin);
  const stops = Array.isArray(b.stops) ? b.stops.slice(0, 25).map((s) => ({
    name: String((s && s.name) || '').trim().slice(0, 60), lat: num(s && s.lat), lng: num(s && s.lng),
  })).filter((s) => Number.isFinite(s.lat) && Number.isFinite(s.lng) && Math.abs(s.lat) <= 90 && Math.abs(s.lng) <= 180) : [];
  return {
    line,
    durationS: Number.isFinite(dur) && dur > 0 ? Math.min(7 * 86400, Math.round(dur)) : 0,
    departS,
    speedKmh: Number.isFinite(speed) ? Math.max(10, Math.min(150, speed)) : 0,
    stops,
    destinationName: String(b.destinationName || '').trim().slice(0, 60),
    tzOffsetMin: Number.isFinite(tz) ? Math.max(-720, Math.min(840, Math.round(tz))) : 330,
  };
}

function cumulativeKm(line) {
  const cum = [0];
  for (let i = 1; i < line.length; i++) cum.push(cum[i - 1] + haversine(line[i - 1].lat, line[i - 1].lng, line[i].lat, line[i].lng) / 1000);
  return cum;
}

function pointAtKm(line, cum, km) {
  if (km <= 0) return { lat: line[0].lat, lng: line[0].lng };
  let i = 1;
  while (i < cum.length - 1 && cum[i] < km) i++;
  const a = line[i - 1], b = line[i];
  const seg = cum[i] - cum[i - 1];
  const t = seg > 0 ? Math.max(0, Math.min(1, (km - cum[i - 1]) / seg)) : 0;
  return { lat: a.lat + (b.lat - a.lat) * t, lng: a.lng + (b.lng - a.lng) * t };
}

/** Km along the line of the vertex nearest to p (and its distance in km). */
function kmOf(line, cum, p) {
  let best = 0, bestD = Infinity;
  const step = line.length > 4000 ? Math.ceil(line.length / 4000) : 1;
  for (let i = 0; i < line.length; i += step) {
    const d = haversine(line[i].lat, line[i].lng, p.lat, p.lng);
    if (d < bestD) { bestD = d; best = i; }
  }
  return { km: cum[best], offKm: bestD / 1000, index: best };
}

/**
 * Sample points along the route: the start, the destination, named stops near the line (within 3 km), and plain
 * points every `everyKm`, at most `max`. Each gets km along the route and its expected time
 * (departS + duration x km / total). The duration is the route's, or total / speedKmh when slower or missing.
 */
function sampleRoute(line, { durationS = 0, departS, speedKmh = 0, stops = [], destinationName = '', everyKm = 30, max = MAX_SAMPLES } = {}) {
  if (!Array.isArray(line) || line.length < 2) return [];
  const cum = cumulativeKm(line);
  const total = cum[cum.length - 1];
  let dur = durationS > 0 ? durationS : total / 45 * 3600;
  if (speedKmh > 0) dur = Math.max(dur, total / speedKmh * 3600);
  const out = [{ km: 0, name: '', kind: 'start' }];
  if (total > 0.5) out.push({ km: total, name: destinationName, kind: 'destination' });
  for (const s of stops) {
    const k = kmOf(line, cum, s);
    if (k.offKm > 3) continue;
    if (out.some((o) => Math.abs(o.km - k.km) < 5)) {
      const near = out.find((o) => Math.abs(o.km - k.km) < 5);
      if (near && !near.name && s.name) near.name = s.name;
      continue;
    }
    out.push({ km: k.km, name: s.name, kind: 'stop' });
  }
  const step = Math.max(5, everyKm);
  for (let km = step; km < total - step * 0.4; km += step) {
    if (out.some((o) => Math.abs(o.km - km) < step * 0.4)) continue;
    out.push({ km, name: '', kind: 'road' });
  }
  out.sort((a, b) => a.km - b.km);
  // Over the limit: drop plain road points, evenly (never the ends or stops).
  while (out.length > max) {
    const roads = out.map((o, i) => ({ o, i })).filter((x) => x.o.kind === 'road');
    if (!roads.length) { out.splice(max - 1, out.length - max); break; } // keep the ends: remove extra stops before the end
    // remove the road point whose neighbours are closest together
    let bestI = roads[0].i, bestGap = Infinity;
    for (const r of roads) {
      const gap = out[r.i + 1].km - out[r.i - 1].km;
      if (gap < bestGap) { bestGap = gap; bestI = r.i; }
    }
    out.splice(bestI, 1);
  }
  if (out[out.length - 1].kind !== 'destination' && total > 0.5) {
    out[out.length - 1] = { km: total, name: destinationName, kind: 'destination' };
  }
  return out.map((o) => {
    const p = pointAtKm(line, cum, o.km);
    return { lat: Math.round(p.lat * 1e4) / 1e4, lng: Math.round(p.lng * 1e4) / 1e4, km: Math.round(o.km * 10) / 10, name: o.name, kind: o.kind,
      at: Math.round(departS + (total > 0 ? dur * o.km / total : 0)) };
  });
}

/** Standard wind chill (°C, wind km/h). */
function windChill(t, v) {
  const p = Math.pow(Math.max(5, v), 0.16);
  return 13.12 + 0.6215 * t - 11.37 * p + 0.3965 * t * p;
}

/** Heat index (°C) from temperature and relative humidity (Rothfusz, NOAA). */
function heatIndex(t, rh) {
  const f = t * 9 / 5 + 32;
  const hi = -42.379 + 2.04901523 * f + 10.14333127 * rh - 0.22475541 * f * rh - 0.00683783 * f * f - 0.05481717 * rh * rh
    + 0.00122874 * f * f * rh + 0.00085282 * f * rh * rh - 0.00000199 * f * f * rh * rh;
  return (hi - 32) * 5 / 9;
}

/** Feels-like standing still: wind chill at or below 10 °C, heat index from 27 °C (with humidity), else the air. */
function feelsLike(t, windKmh, humidity) {
  if (!fin(t)) return null;
  if (t <= 10 && fin(windKmh) && windKmh > 4.8) return Math.round(windChill(t, windKmh) * 10) / 10;
  if (t >= 27 && fin(humidity)) return Math.round(Math.max(t, heatIndex(t, humidity)) * 10) / 10;
  return t;
}

/**
 * What a rider feels at riding speed: the moving air chills well above 10 °C (a 18 °C morning at 60 km/h feels
 * like ~16 °C, 10 °C feels like ~5 °C). Above 20 °C the air is taken as is (heat uses feelsLike).
 */
function rideFeels(t, speedKmh = 60, windKmh = 0) {
  if (!fin(t)) return null;
  if (t > 20) return t;
  const v = Math.max(5, (fin(speedKmh) ? speedKmh : 60) + 0.5 * (fin(windKmh) ? windKmh : 0));
  return Math.round(Math.min(t, windChill(t, v)) * 10) / 10;
}

const isStormCode = (c) => fin(c) && c >= 95;
const isSnowCode = (c) => fin(c) && ((c >= 71 && c <= 77) || c === 85 || c === 86);
const isWetCode = (c) => fin(c) && ((c >= 51 && c <= 67) || (c >= 80 && c <= 82) || c >= 95);

/** Wet hour: chance >= 50 %, >= 0.5 mm, or a rain / shower / storm code. */
function isWet(s) {
  return !!s && ((fin(s.precipProb) && s.precipProb >= 50) || (fin(s.precipMm) && s.precipMm >= 0.5) || isWetCode(s.code));
}
const isHeavy = (s) => !!s && ((fin(s.precipMm) && s.precipMm >= 4) || s.code === 65 || s.code === 82 || s.code === 67);
const isFoggy = (s) => !!s && (s.code === 45 || s.code === 48 || (fin(s.fogPct) && s.fogPct >= 50) || (fin(s.visKm) && s.visKm < 1));

/** One icon per sample for the map badge (same names in the app, lib/domain/weather/route_weather.dart). */
function iconOf(s) {
  if (!s) return 'unknown';
  if (isStormCode(s.code)) return 'storm';
  if (isSnowCode(s.code)) return 'snow';
  if (isWet(s)) return isHeavy(s) ? 'heavy_rain' : (fin(s.code) && s.code >= 51 && s.code <= 57 ? 'drizzle' : 'rain');
  if (isFoggy(s)) return 'fog';
  if (fin(s.gustKmh) && s.gustKmh >= 50) return 'wind';
  if ((fin(s.cloudPct) && s.cloudPct >= 70) || s.code === 3) return 'cloudy';
  if ((fin(s.cloudPct) && s.cloudPct >= 30) || s.code === 2) return 'partly';
  return 'clear';
}

/** "3 PM" in the rider's time zone (offset minutes, India +330 by default). */
function hourText(atS, tzOffsetMin = 330) {
  const d = new Date((atS + tzOffsetMin * 60) * 1000);
  let h = d.getUTCHours();
  if (d.getUTCMinutes() >= 30) h = (h + 1) % 24;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12} ${h < 12 ? 'AM' : 'PM'}`;
}
const localHour = (atS, tz = 330) => new Date((atS + tz * 60) * 1000).getUTCHours();

/** The sample's own name, else the nearest named sample before it, else "km N". */
function placeOf(samples, i) {
  if (samples[i] && samples[i].name) return samples[i].name;
  for (let j = i - 1; j >= 0; j--) if (samples[j].name) return `after ${samples[j].name}`;
  if (i === 0) return 'the start';
  return `km ${Math.round(samples[i].km)}`;
}

/** Summary of the samples with data. */
function summarize(samples, { speedKmh = 60 } = {}) {
  const have = samples.filter((s) => s && s.hasData);
  const sum = { coverage: samples.length ? have.length / samples.length : 0, minTemp: null, maxTemp: null, minRideFeels: null, maxFeels: null,
    rainWindows: [], storm: false, maxGust: null, maxWind: null, fogAt: null, cloudyShare: 0 };
  if (!have.length) return sum;
  let cloudy = 0;
  let win = null;
  samples.forEach((s, i) => {
    if (!s.hasData) { win = null; return; }
    if (fin(s.tempC)) { sum.minTemp = sum.minTemp == null ? s.tempC : Math.min(sum.minTemp, s.tempC); sum.maxTemp = sum.maxTemp == null ? s.tempC : Math.max(sum.maxTemp, s.tempC); }
    const rf = rideFeels(s.tempC, speedKmh, s.windKmh);
    if (fin(rf)) sum.minRideFeels = sum.minRideFeels == null ? rf : Math.min(sum.minRideFeels, rf);
    if (fin(s.feelsC)) sum.maxFeels = sum.maxFeels == null ? s.feelsC : Math.max(sum.maxFeels, s.feelsC);
    if (fin(s.gustKmh)) sum.maxGust = sum.maxGust == null ? s.gustKmh : Math.max(sum.maxGust, s.gustKmh);
    if (fin(s.windKmh)) sum.maxWind = sum.maxWind == null ? s.windKmh : Math.max(sum.maxWind, s.windKmh);
    if (isStormCode(s.code)) sum.storm = true;
    if (isFoggy(s) && sum.fogAt == null) sum.fogAt = i;
    if (s.icon === 'cloudy' || s.icon === 'partly') cloudy++;
    if (isWet(s)) {
      if (!win) { win = { from: i, to: i, heavy: false, storm: false }; sum.rainWindows.push(win); }
      win.to = i;
      if (isHeavy(s)) win.heavy = true;
      if (isStormCode(s.code)) win.storm = true;
    } else {
      win = null;
    }
  });
  sum.cloudyShare = Math.round((cloudy / have.length) * 100) / 100;
  for (const k of ['minTemp', 'maxTemp', 'minRideFeels', 'maxFeels']) if (fin(sum[k])) sum[k] = Math.round(sum[k]);
  return sum;
}

/**
 * Plain gear and safety advice for the rider or group, most serious first.
 * Each { id, level: 'danger' | 'warn' | 'info', text }.
 */
function advise(samples, sum, { tzOffsetMin = 330 } = {}) {
  const out = [];
  if (!sum || sum.coverage === 0) return out;
  const at = (i) => hourText(samples[i].at, tzOffsetMin);
  for (const w of sum.rainWindows) {
    const place = placeOf(samples, w.from);
    if (w.storm) {
      out.push({ id: 'STORM', level: 'danger', text: `Thunderstorm likely ${place === 'the start' ? 'at the start' : `near ${place}`} around ${at(w.from)}. Don't ride through it: wait in a solid building, not under trees or a flyover.` });
    } else if (w.heavy) {
      out.push({ id: 'HEAVY_RAIN', level: 'warn', text: `Heavy rain ${place === 'the start' ? 'at the start' : `near ${place}`} around ${at(w.from)}. Rain suit, boot covers and an anti-fog visor; slow down and double your gap.` });
    } else {
      out.push({ id: 'RAIN', level: 'warn', text: `Rain likely ${place === 'the start' ? 'at the start' : `near ${place}`} around ${at(w.from)}. Pack a rain suit and boot covers, use an anti-fog visor, and brake gently on wet roads.` });
    }
    if (out.filter((a) => ['STORM', 'HEAVY_RAIN', 'RAIN'].includes(a.id)).length >= 2) break;
  }
  const rf = sum.minRideFeels;
  if (fin(rf) && rf < 8) {
    out.push({ id: 'COLD', level: 'warn', text: `Very cold at riding speed (feels like ${rf}°C). Thermal base layer, winter gloves, a neck warmer and a warm jacket with the liner in.` });
  } else if (fin(rf) && rf < 15) {
    out.push({ id: 'COOL', level: 'info', text: `Cool at riding speed (feels like ${rf}°C). Wear a warm riding jacket with the liner and full gloves.` });
  }
  if (fin(sum.minTemp) && sum.minTemp <= 3) {
    out.push({ id: 'ICE', level: 'warn', text: 'Frost or ice possible early morning and at night, mostly on bridges and shaded bends. Go easy there.' });
  }
  const hot = Math.max(fin(sum.maxFeels) ? sum.maxFeels : -99, fin(sum.maxTemp) ? sum.maxTemp : -99);
  if (hot >= 35) {
    out.push({ id: 'HEAT', level: 'warn', text: `Hot: up to ${Math.round(hot)}°C. Mesh jacket, a cooling vest if you have one, and drink water every 30–45 minutes.` });
    const noon = samples.some((s) => s.hasData && Math.max(s.tempC ?? -99, s.feelsC ?? -99) >= 35 && localHour(s.at, tzOffsetMin) >= 12 && localHour(s.at, tzOffsetMin) < 15);
    if (noon) out.push({ id: 'HEAT_NOON', level: 'info', text: 'Avoid riding 12–3 PM in this heat: plan a long shaded break then.' });
  } else if (hot >= 30) {
    out.push({ id: 'WARM', level: 'info', text: `Warm: up to ${Math.round(hot)}°C. Ventilated jacket, carry water and use sunscreen.` });
  }
  const gust = Math.max(fin(sum.maxGust) ? sum.maxGust : 0, fin(sum.maxWind) ? sum.maxWind * 1.3 : 0);
  if (gust >= 40) {
    const i = samples.findIndex((s) => s.hasData && Math.max(s.gustKmh ?? 0, (s.windKmh ?? 0) * 1.3) >= 40);
    const where = i >= 0 ? ` near ${placeOf(samples, i)}` : '';
    out.push(gust >= 60
      ? { id: 'WIND_STRONG', level: 'danger', text: `Very strong gusts up to ${Math.round(gust)} km/h${where}. Consider waiting; if you ride, keep a loose grip and slow down on bridges and open stretches.` }
      : { id: 'WIND', level: 'warn', text: `Gusty wind up to ${Math.round(gust)} km/h${where}. Loose grip, and take care on bridges, open stretches and when trucks pass.` });
  }
  if (sum.fogAt != null) {
    const i = sum.fogAt;
    out.push({ id: 'FOG', level: 'warn', text: `Fog or low visibility ${i === 0 ? 'at the start' : `near ${placeOf(samples, i)}`} around ${at(i)}. Hi-vis vest, headlight on low beam, slow down${i === 0 ? ', or wait for it to lift' : ''}.` });
  }
  if (fin(sum.minTemp) && fin(sum.maxTemp) && sum.maxTemp - sum.minTemp >= 10) {
    out.push({ id: 'LAYERS', level: 'info', text: `From ${sum.minTemp}°C to ${sum.maxTemp}°C on the way. Layer up with a removable liner.` });
  }
  if (!out.length) out.push({ id: 'GOOD', level: 'info', text: 'Good riding weather on the route. Carry a light rain layer anyway.' });
  if (sum.coverage < 0.5) out.push({ id: 'PARTIAL', level: 'info', text: 'Weather is missing for part of the route.' });
  const rank = { danger: 0, warn: 1, info: 2 };
  return out.sort((a, b) => rank[a.level] - rank[b.level]);
}

/** Lower is better: rain, storms, fog, heat and cold at the hours ridden. */
function scoreOf(samples, sum) {
  let s = 0;
  for (const x of samples) {
    if (!x.hasData) continue;
    if (isStormCode(x.code)) s += 6; else if (isHeavy(x)) s += 4; else if (isWet(x)) s += 3;
    if (isFoggy(x)) s += 2;
    if (Math.max(x.tempC ?? -99, x.feelsC ?? -99) >= 38) s += 1;
  }
  if (fin(sum.minRideFeels) && sum.minRideFeels < 5) s += 1;
  return s;
}

/**
 * Departure hint: the best of the shifted departures when it is clearly better (score 2+ lower) than the plan and
 * the plan has rain, storm or fog. { shiftMin, text } or null.
 */
function pickDeparture(current, options, { place = '' } = {}) {
  if (!current || current.score < 2) return null;
  let best = null;
  for (const o of options) if (o && (!best || o.score < best.score || (o.score === best.score && Math.abs(o.shiftMin) < Math.abs(best.shiftMin)))) best = o;
  if (!best || current.score - best.score < 2) return null;
  const h = Math.abs(best.shiftMin) / 60;
  const span = h === 1 ? '1 hour' : `${h} hours`;
  const what = current.reason || 'rain';
  return { shiftMin: best.shiftMin, text: `Leave ${span} ${best.shiftMin < 0 ? 'earlier' : 'later'} to avoid the ${what}${place ? ` near ${place}` : ''}.` };
}

/** Badge signature: icons + temperatures to 2 °C (changes that move the map). */
function badgeSig(samples) {
  return samples.map((s) => (s.hasData ? `${s.icon}:${fin(s.tempC) ? Math.round(s.tempC / 2) : '-'}` : '-')).join('|');
}

/**
 * What changed between two live checks that the group should hear about.
 * { material, reasons: [...codes], level: 'danger'|'warn'|'info'|null }
 */
function materialChange(prev, next) {
  const reasons = [];
  if (!next || !next.summary) return { material: false, reasons, level: null };
  const a = (prev && prev.summary) || null, b = next.summary;
  if (!a) return { material: false, reasons, level: null }; // the first check: badges only
  const rainA = a.rainWindows.length > 0, rainB = b.rainWindows.length > 0;
  const stormA = a.rainWindows.some((w) => w.storm), stormB = b.rainWindows.some((w) => w.storm);
  if (stormB && !stormA) reasons.push('STORM_AHEAD');
  else if (rainB && !rainA) reasons.push('RAIN_AHEAD');
  if (rainA && !rainB) reasons.push('RAIN_CLEARED');
  if (fin(a.minRideFeels) && fin(b.minRideFeels) && a.minRideFeels - b.minRideFeels >= 5) reasons.push('COLDER');
  const g = (s) => Math.max(fin(s.maxGust) ? s.maxGust : 0, fin(s.maxWind) ? s.maxWind * 1.3 : 0);
  if (g(b) >= 40 && g(a) < 40) reasons.push('WIND');
  if (b.fogAt != null && a.fogAt == null) reasons.push('FOG');
  const hot = (s) => Math.max(fin(s.maxFeels) ? s.maxFeels : -99, fin(s.maxTemp) ? s.maxTemp : -99);
  if (hot(b) >= 35 && hot(a) < 35) reasons.push('HEAT');
  const level = reasons.includes('STORM_AHEAD') ? 'danger'
    : reasons.some((r) => ['RAIN_AHEAD', 'COLDER', 'WIND', 'FOG', 'HEAT'].includes(r)) ? 'warn' : reasons.length ? 'info' : null;
  return { material: reasons.length > 0, reasons, level };
}

/** The one banner line for a material change. */
function bannerFor(change, report) {
  if (!change || !change.material) return '';
  const adv = report.advice || [];
  const pick = (ids) => adv.find((a) => ids.includes(a.id));
  const map = { STORM_AHEAD: ['STORM'], RAIN_AHEAD: ['HEAVY_RAIN', 'RAIN'], COLDER: ['COLD', 'COOL', 'ICE'], WIND: ['WIND_STRONG', 'WIND'], FOG: ['FOG'], HEAT: ['HEAT'] };
  for (const r of change.reasons) {
    if (r === 'RAIN_CLEARED') continue;
    const a = pick(map[r] || []);
    if (a) return a.text;
  }
  if (change.reasons.includes('RAIN_CLEARED')) return 'Rain ahead has cleared on your route.';
  return '';
}

// ------------------------------------------------------------------ service

class RouteWeather {
  constructor({ geo, convoys = null, logger = console, clock = () => Date.now(), canRunLive = () => true } = {}) {
    this.geo = geo;
    this.convoys = convoys;
    this.log = logger;
    this.clock = clock;
    this.canRunLive = canRunLive;
    this.live = new Map(); // groupId -> { at, report, sig }
    this.everyMs = Math.max(5, config.routeWeatherEveryMin) * 60000;
    this.maxPerTick = 15;
    this.soonMs = process.env.NODE_ENV === 'test' ? 0 : 30000;
    this._soon = new Map();
    this.stats = { checks: 0, updates: 0, material: 0, errors: 0 };
    this._onEvent = (gid, ev) => {
      const started = ev?.type === 'TRIP_STATUS' && (ev.tripStatus === 'STARTED' || ev.status === 'STARTED');
      if (!ev || (ev.type !== 'ROUTE' && !started)) return;
      if (!this.canRunLive() || this.soonMs <= 0) return;
      if (this._soon.has(gid)) return;
      const t = setTimeout(() => { this._soon.delete(gid); this.liveCheck(gid, { force: true }).catch(() => {}); }, this.soonMs);
      t.unref?.();
      this._soon.set(gid, t);
    };
    if (convoys && typeof convoys.on === 'function') convoys.on('event', this._onEvent);
  }

  get available() { return !!(this.geo && this.geo.weatherEnabled); }

  /** Readings for the samples at the given departure shift (null when weather is off). */
  async _read(samples, shiftS = 0) {
    const nowS = Math.floor(this.clock() / 1000);
    const pts = samples.map((s) => ({ lat: s.lat, lng: s.lng, at: Math.max(nowS - 3600, s.at + shiftS) }));
    const res = await this.geo.weather(pts, { detail: true });
    if (!res) return null;
    return { res, list: res.points || [] };
  }

  _merge(samples, list, speedKmh, shiftS = 0) {
    return samples.map((s, i) => {
      const r = list[i];
      const base = { lat: s.lat, lng: s.lng, km: s.km, name: s.name, kind: s.kind, at: s.at + shiftS };
      if (!r) return { ...base, hasData: false, icon: 'unknown' };
      const feels = fin(r.feelsC) ? r.feelsC : feelsLike(r.tempC, r.windKmh, r.humidity);
      const x = { ...base, hasData: true, tempC: r.tempC, feelsC: feels, rideFeelsC: rideFeels(r.tempC, speedKmh, r.windKmh), cloudPct: r.cloudPct ?? null,
        precipProb: r.precipProb, precipMm: r.precipMm, windKmh: r.windKmh, gustKmh: r.gustKmh ?? null, visKm: r.visKm ?? null, fogPct: r.fogPct ?? null, code: r.code };
      x.icon = iconOf(x);
      return x;
    });
  }

  /**
   * Weather along a route. `planning` adds the departure hint (shifted departures read from the same cached cells).
   * Never throws for provider trouble: { available: false } instead.
   */
  async forRoute(input, { planning = true } = {}) {
    const speed = input.speedKmh > 0 ? input.speedKmh : 60;
    const samples = sampleRoute(input.line, input);
    const empty = { available: false, departAt: input.departS, samples: [], summary: null, advice: [], departure: null, generatedAt: this.clock() };
    if (!this.available || !samples.length) return empty;
    let first;
    try { first = await this._read(samples); } catch (e) { this.stats.errors++; this.log.warn?.(`[route-weather] read failed: ${String(e && e.message).slice(0, 80)}`); return empty; }
    if (!first) return empty;
    const merged = this._merge(samples, first.list, speed);
    const summary = summarize(merged, { speedKmh: speed });
    if (summary.coverage === 0) return { ...empty, samples: merged, source: first.res.source, attribution: first.res.attribution };
    const advice = advise(merged, summary, input);
    let departure = null;
    if (planning) {
      const cur = { score: scoreOf(merged, summary), reason: summary.rainWindows.some((w) => w.storm) ? 'storm' : summary.rainWindows.length ? 'rain' : summary.fogAt != null ? 'fog' : 'weather' };
      if (cur.score >= 2) {
        const nowS = Math.floor(this.clock() / 1000);
        const opts = [];
        for (const shiftMin of [-60, 60, -120, 120]) {
          const shiftS = shiftMin * 60;
          if (input.departS + shiftS < nowS - 600 || input.departS + shiftS > nowS + 46 * 3600) continue;
          try {
            const r = await this._read(samples, shiftS);
            if (!r) continue;
            const m = this._merge(samples, r.list, speed, shiftS);
            const sm = summarize(m, { speedKmh: speed });
            if (sm.coverage < summary.coverage) continue; // not comparable
            opts.push({ shiftMin, score: scoreOf(m, sm) });
          } catch { /* skip that option */ }
        }
        const w = summary.rainWindows[0];
        departure = pickDeparture(cur, opts, { place: w ? (placeOf(merged, w.from) === 'the start' ? '' : placeOf(merged, w.from)) : '' });
        if (departure) advice.push({ id: 'DEPART', level: 'info', text: departure.text });
      }
    }
    return { available: true, departAt: input.departS, samples: merged, summary, advice, departure, source: first.res.source, attribution: first.res.attribution, generatedAt: this.clock() };
  }

  /** The group's rearmost rider's km along the route (riders seen in the last 15 min), or 0. */
  _progressKm(room, line, cum) {
    const t = this.clock();
    let min = null;
    for (const r of room.riders.values()) {
      if (!(r.lat || r.lng) || t - (r.lastSeenEpochMs || 0) > 15 * 60000) continue;
      const k = kmOf(line, cum, r);
      if (k.offKm > 5) continue;
      min = min == null ? k.km : Math.min(min, k.km);
    }
    return min || 0;
  }

  /** One live check of a ride; emits WEATHER_UPDATE when it is the first answer, a material change, or new badges. */
  async liveCheck(groupId, { force = false } = {}) {
    const room = this.convoys && this.convoys.rooms ? this.convoys.rooms.get(groupId) : null;
    if (!room || !LIVE_STATUSES.includes(room.meta.tripStatus)) { this.live.delete(groupId); return null; }
    const prev = this.live.get(groupId);
    if (!force && prev && this.clock() - prev.at < this.everyMs) return null;
    const route = room.meta.route;
    const line = route && typeof route.polyline === 'string' ? decodePolyline(route.polyline, 50000) : null;
    if (!line || line.length < 2) return null;
    const cum = cumulativeKm(line);
    const total = cum[cum.length - 1];
    const fromKm = this._progressKm(room, line, cum);
    let startIdx = 0;
    while (startIdx < cum.length - 2 && cum[startIdx + 1] <= fromKm) startIdx++;
    const rest = line.slice(startIdx);
    if (rest.length < 2) return null;
    const restKm = total - cum[startIdx];
    const durationS = route.durationS > 0 && total > 0 ? route.durationS * restKm / total : 0;
    const stops = (room.meta.stopPoints || []).filter((s) => !s.isVisited && Number.isFinite(Number(s.lat))).map((s) => ({ name: String(s.name || '').slice(0, 60), lat: Number(s.lat), lng: Number(s.lng) }));
    this.stats.checks++;
    const report = await this.forRoute({ line: rest, durationS, departS: Math.floor(this.clock() / 1000), speedKmh: 0, stops,
      destinationName: String(room.meta.destinationName || '').slice(0, 60), tzOffsetMin: 330 }, { planning: false });
    if (!report.available) { if (prev) prev.at = this.clock(); return null; }
    // km relative to the group's position -> along the whole route
    for (const s of report.samples) s.km = Math.round((s.km + cum[startIdx]) * 10) / 10;
    const change = materialChange(prev && prev.report, report);
    const sig = badgeSig(report.samples);
    this.live.set(groupId, { at: this.clock(), report, sig });
    if (prev && !change.material && prev.sig === sig) return { emitted: false, change };
    const payload = { weather: compact(report), material: change.material, reasons: change.reasons, level: change.level, banner: bannerFor(change, report) };
    this.stats.updates++;
    if (change.material) this.stats.material++;
    this.convoys._emit(groupId, 'WEATHER_UPDATE', payload);
    return { emitted: true, change, payload };
  }

  /** Leased job: every live ride with a route, at most maxPerTick per run, oldest check first. */
  async tick() {
    if (!this.convoys || !this.available) return 0;
    for (const gid of [...this.live.keys()]) if (!this.convoys.rooms.has(gid)) this.live.delete(gid);
    const due = [];
    for (const [gid, room] of this.convoys.rooms) {
      if (!LIVE_STATUSES.includes(room.meta.tripStatus) || !room.meta.route) continue;
      const p = this.live.get(gid);
      if (p && this.clock() - p.at < this.everyMs) continue;
      due.push({ gid, at: p ? p.at : 0 });
    }
    due.sort((a, b) => a.at - b.at);
    let n = 0;
    for (const d of due.slice(0, this.maxPerTick)) {
      try { await this.liveCheck(d.gid, { force: true }); n++; } catch (e) { this.stats.errors++; this.log.warn?.(`[route-weather] live check failed: ${String(e && e.message).slice(0, 80)}`); }
    }
    return n;
  }

  /** The latest live report of a ride (members only; checked by the route). */
  latest(groupId) {
    const v = this.live.get(groupId);
    return v ? compact(v.report) : null;
  }

  stop() {
    for (const t of this._soon.values()) clearTimeout(t);
    this._soon.clear();
    if (this.convoys && typeof this.convoys.off === 'function') this.convoys.off('event', this._onEvent);
  }
}

/** The wire form of a report (rounded numbers, no internals). */
function compact(report) {
  const r1 = (v) => (fin(v) ? Math.round(v * 10) / 10 : null);
  const r0 = (v) => (fin(v) ? Math.round(v) : null);
  return {
    available: !!report.available,
    departAt: report.departAt,
    generatedAt: report.generatedAt,
    samples: (report.samples || []).map((s) => ({ lat: s.lat, lng: s.lng, km: s.km, name: s.name || '', kind: s.kind, at: s.at, hasData: !!s.hasData, icon: s.icon,
      tempC: r1(s.tempC), feelsC: r1(s.feelsC), rideFeelsC: r1(s.rideFeelsC), cloudPct: r0(s.cloudPct), precipProb: r0(s.precipProb), precipMm: r1(s.precipMm),
      windKmh: r0(s.windKmh), gustKmh: r0(s.gustKmh), visKm: r1(s.visKm), code: r0(s.code) })),
    summary: report.summary ? { ...report.summary, rainWindows: report.summary.rainWindows.map((w) => ({ ...w })) } : null,
    advice: report.advice || [],
    departure: report.departure || null,
    source: report.source || '',
    attribution: report.attribution || '',
  };
}

module.exports = {
  RouteWeather, parseRouteInput, sampleRoute, feelsLike, rideFeels, windChill, heatIndex, iconOf, isWet, summarize, advise, scoreOf, pickDeparture,
  materialChange, bannerFor, badgeSig, hourText, compact, MAX_SAMPLES,
};
