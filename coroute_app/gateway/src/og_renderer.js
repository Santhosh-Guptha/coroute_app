'use strict';
/**
 * Share Kit: Dynamic Open Graph PNG renderer (`gateway/src/og_renderer.js`).
 *
 * Uses @resvg/resvg-js + bundled Manrope-Variable.ttf (zero Chromium, safe on 1 GB VMs)
 * to generate 1200x630 PNG link previews matching docs/design/share_kit/{OgRide,OgLive}.dc.html:
 *   - Brand palette only: Ink #15181C, Paper #F6F4F0, Teal #2B7A8C / #5FB3C4, Amber #D9822B.
 *   - Red (#E53935 / #FF...) is NEVER used (reserved for emergency SOS).
 *   - Privacy whitelist per kind:
 *       * guardian / friend -> STRICTLY generic (zero rider name, group, location, or route).
 *       * ride / trip / club -> ONLY public metadata (first name host, title, date/time, rider count, destination/city).
 *       * report -> polyline trimmed 500 m off BOTH ends, NO start/end pins, NEVER speed.
 *   - SHA-256 content-hash memory + 7-day disk cache; falls back to static PNGs under public/assets/og/.
 */
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const OG_W = 1200;
const OG_H = 630;
const MAX_PNG_BYTES = 300 * 1024;
const DEFAULT_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const DEFAULT_MAX_DISK_FILES = 2000;
const DEFAULT_SWEEP_EVERY_MS = 60 * 60 * 1000;
const DEFAULT_TRIM_M = 500;

const PALETTE = Object.freeze({
  ink: '#15181C',
  pillDark: '#262B31',
  paper: '#F6F4F0',
  teal: '#2B7A8C',
  tealDark: '#1F5C69',
  visor: '#5FB3C4',
  amber: '#D9822B',
  mutedOnDark: '#C7CFD6',
  bodyOnLight: '#3A3F46',
});

const FONT_FILE = path.join(__dirname, '..', 'assets', 'fonts', 'Manrope-Variable.ttf');
const STATIC_FONT_FILES = ['Regular', 'SemiBold', 'Bold', 'ExtraBold']
  .map((w) => path.join(__dirname, '..', 'assets', 'fonts', `Manrope-${w}.ttf`));
const PUBLIC_OG_DIR = path.join(__dirname, '..', 'public', 'assets', 'og');

let _Resvg = null;
function loadResvg() {
  if (!_Resvg) {
    ({ Resvg: _Resvg } = require('@resvg/resvg-js'));
  }
  return _Resvg;
}

const escXml = (s) => String(s == null ? '' : s)
  .replace(/&/g, '&amp;')
  .replace(/</g, '&lt;')
  .replace(/>/g, '&gt;')
  .replace(/"/g, '&quot;')
  .replace(/'/g, '&#39;');

function cleanText(s, max = 60) {
  const cleaned = String(s == null ? '' : s)
    .replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (!cleaned) return '';
  return cleaned.length > max ? `${cleaned.slice(0, max - 1).trim()}...` : cleaned;
}

function firstName(full) {
  return cleanText(String(full || '').trim().split(/\s+/)[0] || '', 24);
}

/** Word-wraps `text` into at most `maxLines` lines of `lineLen` chars. */
function wrapLines(text, lineLen = 22, maxLines = 2) {
  const words = cleanText(text, lineLen * maxLines + 8).split(' ').filter(Boolean);
  if (!words.length) return [];
  const lines = [];
  let cur = '';
  for (const w of words) {
    const next = cur ? `${cur} ${w}` : w;
    if (next.length <= lineLen) {
      cur = next;
    } else if (lines.length + 1 < maxLines) {
      if (cur) lines.push(cur);
      cur = w.length > lineLen ? `${w.slice(0, lineLen - 1)}...` : w;
    } else {
      cur = `${cur.slice(0, Math.max(4, lineLen - 3)).trim()}...`;
      break;
    }
  }
  if (cur) lines.push(cur);
  return lines.slice(0, maxLines);
}

function haversineM(a, b) {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad;
  const dLng = (b.lng - a.lng) * rad;
  const la1 = a.lat * rad;
  const la2 = b.lat * rad;
  const s1 = Math.sin(dLat / 2);
  const s2 = Math.sin(dLng / 2);
  const h = s1 * s1 + Math.cos(la1) * Math.cos(la2) * s2 * s2;
  return 2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** Trims first and last `trimM` metres from a breadcrumb trail (matches Dart privacy rules). */
function trimRoutePoints(points, trimM = DEFAULT_TRIM_M) {
  if (!Array.isArray(points) || points.length < 4) return [];
  const valid = points.filter((p) => p && Number.isFinite(Number(p.lat)) && Number.isFinite(Number(p.lng)))
    .map((p) => ({ lat: Number(p.lat), lng: Number(p.lng) }));
  if (valid.length < 4) return [];
  const cum = [0];
  for (let i = 1; i < valid.length; i++) {
    cum.push(cum[i - 1] + haversineM(valid[i - 1], valid[i]));
  }
  const total = cum[cum.length - 1];
  if (total <= trimM * 2.2) return [];
  const startCut = trimM;
  const endCut = total - trimM;
  return valid.filter((_, idx) => cum[idx] >= startCut && cum[idx] <= endCut);
}

function polylinePath(points, { x = 760, y = 70, w = 390, h = 490 } = {}) {
  const trimmed = trimRoutePoints(points);
  if (trimmed.length < 2) return null;
  let minLat = Infinity; let maxLat = -Infinity; let minLng = Infinity; let maxLng = -Infinity;
  for (const p of trimmed) {
    if (p.lat < minLat) minLat = p.lat;
    if (p.lat > maxLat) maxLat = p.lat;
    if (p.lng < minLng) minLng = p.lng;
    if (p.lng > maxLng) maxLng = p.lng;
  }
  const latSpan = Math.max(0.002, maxLat - minLat);
  const lngSpan = Math.max(0.002, maxLng - minLng);
  const scale = Math.min(w / lngSpan, h / latSpan);
  const xPad = x + (w - lngSpan * scale) / 2;
  const yPad = y + (h - latSpan * scale) / 2;
  const step = Math.max(1, Math.floor(trimmed.length / 48));
  const coords = [];
  for (let i = 0; i < trimmed.length; i += step) {
    const p = trimmed[i];
    const px = Math.round(xPad + (p.lng - minLng) * scale);
    const py = Math.round(yPad + (maxLat - p.lat) * scale);
    coords.push(`${px} ${py}`);
  }
  const midPt = trimmed[Math.floor(trimmed.length / 2)];
  return {
    d: `M${coords.join(' L')}`,
    midX: Math.round(xPad + (midPt.lng - minLng) * scale),
    midY: Math.round(yPad + (maxLat - midPt.lat) * scale),
  };
}

/**
 * Strips all private fields and produces the canonical public spec for cache hashing & SVG build.
 */
function sanitizeOgSpec(kind, data = {}) {
  const k = String(kind || 'ride').toLowerCase();
  if (k === 'guardian') {
    return {
      kind: 'guardian',
      theme: 'paper',
      eyebrow: 'SHARED WITH YOU',
      title: 'Follow the ride, live',
      subtitle: 'Open to see where they are and when they arrive safely.',
      pills: [],
    };
  }
  if (k === 'friend') {
    return {
      kind: 'friend',
      theme: 'paper',
      eyebrow: 'RIDING FRIEND INVITE',
      title: 'Ride with me on CoRoute',
      subtitle: 'Live group map, group talk and help when it counts.',
      pills: ['Android app'],
    };
  }
  if (k === 'club') {
    const clubName = cleanText(data.clubName || data.name || 'Riding club on CoRoute', 44);
    const city = cleanText(data.city, 26);
    const members = Number(data.members) > 0 ? `${Math.round(Number(data.members))} riders` : '';
    const kindLabel = cleanText(data.typeLabel || 'RIDING CLUB', 28).toUpperCase();
    return {
      kind: 'club',
      theme: 'ink',
      eyebrow: kindLabel,
      title: clubName,
      pills: [city, members].filter(Boolean).slice(0, 3),
    };
  }
  if (k === 'badge') {
    const badgeTitle = cleanText(data.badgeName || data.title || 'CoRoute Milestone', 44);
    const metric = cleanText(data.metric || data.subtitle, 28);
    const earned = cleanText(data.dateText, 24);
    return {
      kind: 'badge',
      theme: 'ink',
      eyebrow: 'COROUTE MILESTONE',
      title: badgeTitle,
      pills: [metric, earned].filter(Boolean).slice(0, 3),
    };
  }
  if (k === 'report') {
    const ride = cleanText(data.rideName || data.ride || 'CoRoute Ride Report', 44);
    const dist = cleanText(data.distanceText, 20);
    const dur = cleanText(data.durationText, 20);
    const date = cleanText(data.dateText, 24);
    const route = polylinePath(data.points);
    return {
      kind: 'report',
      theme: 'ink',
      eyebrow: 'RIDE SUMMARY · COROUTE',
      title: ride,
      pills: [dist, dur, date].filter(Boolean).slice(0, 3),
      route,
    };
  }
  if (k === 'trip') {
    const host = firstName(data.host || data.hostName);
    const ride = cleanText(data.ride || data.name || data.destination || 'Planned group ride', 44);
    const when = cleanText(data.whenText, 28);
    const going = Number(data.riders) > 0 ? `${Math.round(Number(data.riders))} riders going` : '';
    const dest = cleanText(data.destination, 26);
    return {
      kind: 'trip',
      theme: 'ink',
      eyebrow: host ? `PLANNED TRIP · FROM ${host.toUpperCase()}` : 'PLANNED TRIP · COROUTE',
      title: ride,
      pills: [when, going, dest && !ride.toLowerCase().includes(dest.toLowerCase()) ? dest : ''].filter(Boolean).slice(0, 3),
    };
  }
  // Default: 'ride'
  const host = firstName(data.host || data.hostName);
  const title = cleanText(data.ride || data.destination || 'Join a group ride', 44);
  const when = cleanText(data.whenText, 28);
  const riders = Number(data.riders) > 0 ? `${Math.round(Number(data.riders))} ${Number(data.riders) === 1 ? 'rider' : 'riders'} going` : '';
  const dest = cleanText(data.destination, 26);
  return {
    kind: 'ride',
    theme: 'ink',
    eyebrow: host ? `GROUP RIDE · FROM ${host.toUpperCase()}` : 'GROUP RIDE · COROUTE',
    title,
    pills: [when, riders, dest && !title.toLowerCase().includes(dest.toLowerCase()) ? dest : ''].filter(Boolean).slice(0, 3),
  };
}

// Review fix (Claude): the real outlined wordmark (docs/brand/svg/coroute-wordmark-on-dark.svg), never a font
// "coroute" next to a drawn ring (brand guide: use the wordmark). Read once; if the file is missing, fall back to
// plain text so a render never fails because of the logo.
let _wordmarkInner = null;
function wordmarkSvg() {
  if (_wordmarkInner === null) {
    try {
      const raw = fs.readFileSync(path.join(__dirname, '..', 'assets', 'brand', 'coroute-wordmark-on-dark.svg'), 'utf8');
      const vb = /viewBox="0 0 ([\d.]+) ([\d.]+)"/.exec(raw);
      const inner = raw.replace(/^[\s\S]*?<svg[^>]*>/, '').replace(/<\/svg>\s*$/, '');
      _wordmarkInner = vb ? { inner, w: Number(vb[1]), h: Number(vb[2]) } : '';
    } catch { _wordmarkInner = ''; }
  }
  return _wordmarkInner;
}
function svgWordmark({ darkBg = true, x = 68, y = 58 }) {
  const pillFill = darkBg ? PALETTE.pillDark : PALETTE.ink;
  const wm = wordmarkSvg();
  const plate = `<rect x="0" y="0" width="166" height="46" rx="12" fill="${pillFill}"/>`;
  if (!wm) {
    return `<g transform="translate(${x} ${y})">${plate}`
      + `<text x="18" y="31" font-family="Manrope, sans-serif" font-weight="800" font-size="24" fill="${PALETTE.paper}">coroute</text></g>`;
  }
  const h = 26;
  const scale = h / wm.h;
  const w = wm.w * scale;
  return `<g transform="translate(${x} ${y})">${plate}`
    + `<g transform="translate(${((166 - w) / 2).toFixed(1)} 10) scale(${scale.toFixed(5)})">${wm.inner}</g></g>`;
}
function buildOgSvg(spec) {
  if (spec.theme === 'paper') {
    const titleLines = wrapLines(spec.title, 22, 2);
    const subLines = wrapLines(spec.subtitle || '', 36, 2);
    const titleStartY = 264;
    const titleSvg = titleLines.map((ln, idx) =>
      `<text x="68" y="${titleStartY + idx * 72}" font-family="Manrope, sans-serif" font-weight="800" font-size="64" fill="${PALETTE.ink}" letter-spacing="-1">${escXml(ln)}</text>`
    ).join('');
    const subY = titleStartY + titleLines.length * 72 + 12;
    const subSvg = subLines.map((ln, idx) =>
      `<text x="68" y="${subY + idx * 36}" font-family="Manrope, sans-serif" font-weight="600" font-size="27" fill="${PALETTE.bodyOnLight}">${escXml(ln)}</text>`
    ).join('');
    return `<svg xmlns="http://www.w3.org/2000/svg" width="${OG_W}" height="${OG_H}" viewBox="0 0 ${OG_W} ${OG_H}">`
      + `<rect width="${OG_W}" height="${OG_H}" fill="${PALETTE.paper}"/>`
      + `<circle cx="1010" cy="315" r="240" fill="#E3F0F2"/>`
      + `<rect x="850" y="155" width="320" height="320" rx="72" fill="${PALETTE.ink}"/>`
      + `<path d="M920 355 C950 245 1070 245 1100 355" fill="none" stroke="${PALETTE.teal}" stroke-width="26" stroke-linecap="round"/>`
      + `<path d="M936 285 Q1010 235 1084 285" fill="none" stroke="${PALETTE.visor}" stroke-width="14" stroke-linecap="round"/>`
      + `<circle cx="1010" cy="378" r="22" fill="${PALETTE.amber}"/>`
      + svgWordmark({ darkBg: false, x: 68, y: 58 })
      + `<text x="68" y="180" font-family="Manrope, sans-serif" font-weight="800" font-size="24" fill="${PALETTE.tealDark}" letter-spacing="2">${escXml(spec.eyebrow)}</text>`
      + titleSvg
      + subSvg
      + `</svg>`;
  }

  // Ink theme (`ride`, `trip`, `club`, `report`, `badge`) matching OgRide.dc.html
  const routeArt = spec.route
    ? `<path d="${spec.route.d}" stroke="${PALETTE.teal}" stroke-width="22" fill="none" stroke-linecap="round" stroke-linejoin="round"/>`
      + `<path d="${spec.route.d}" stroke="${PALETTE.visor}" stroke-width="4" stroke-dasharray="14 16" fill="none" stroke-linecap="round"/>`
      + `<circle cx="${spec.route.midX}" cy="${spec.route.midY}" r="14" fill="${PALETTE.amber}"/>`
    : `<path d="M760 660 C780 500 940 460 900 340 C864 236 960 160 1120 140" stroke="${PALETTE.teal}" stroke-width="44" fill="none" stroke-linecap="round"/>`
      + `<path d="M760 660 C780 500 940 460 900 340 C864 236 960 160 1120 140" stroke="${PALETTE.visor}" stroke-width="5" stroke-dasharray="18 22" fill="none" stroke-linecap="round"/>`
      + `<circle cx="904" cy="392" r="18" fill="${PALETTE.amber}"/>`
      + `<circle cx="1120" cy="140" r="28" fill="${PALETTE.teal}" stroke="${PALETTE.paper}" stroke-width="8"/>`;

  const titleLines = wrapLines(spec.title, 18, 2);
  const titleSvg = titleLines.map((ln, idx) =>
    `<text x="68" y="${296 + idx * 82}" font-family="Manrope, sans-serif" font-weight="800" font-size="72" fill="${PALETTE.paper}" letter-spacing="-1.2">${escXml(ln)}</text>`
  ).join('');

  let pillX = 68;
  const pillsSvg = (spec.pills || []).slice(0, 3).map((txt) => {
    const label = cleanText(txt, 28);
    const width = Math.max(130, label.length * 14 + 48);
    // Review fix (Claude): keep the pill row clear of the road art on the right (it starts near x 740).
    if (pillX + width > 720) return '';
    const out = `<g transform="translate(${pillX} 496)">`
      + `<rect x="0" y="0" width="${width}" height="58" rx="16" fill="${PALETTE.pillDark}"/>`
      + `<text x="24" y="37" font-family="Manrope, sans-serif" font-weight="700" font-size="24" fill="${PALETTE.paper}">${escXml(label)}</text>`
      + `</g>`;
    pillX += width + 16;
    return out;
  }).join('');

  return `<svg xmlns="http://www.w3.org/2000/svg" width="${OG_W}" height="${OG_H}" viewBox="0 0 ${OG_W} ${OG_H}">`
    + `<rect width="${OG_W}" height="${OG_H}" fill="${PALETTE.ink}"/>`
    + routeArt
    + svgWordmark({ darkBg: true, x: 68, y: 58 })
    + `<text x="68" y="210" font-family="Manrope, sans-serif" font-weight="800" font-size="24" fill="${PALETTE.visor}" letter-spacing="2">${escXml(spec.eyebrow)}</text>`
    + titleSvg
    + pillsSvg
    + `</svg>`;
}

class OgRenderer {
  constructor({
    cacheDir = null,
    diskCache = false,
    ttlMs = DEFAULT_TTL_MS,
    maxMemoryEntries = 200,
    maxDiskFiles = DEFAULT_MAX_DISK_FILES,
    sweepEveryMs = DEFAULT_SWEEP_EVERY_MS,
    fontFiles = null,
    clock = Date.now,
    logger = console,
  } = {}) {
    this.cacheDir = cacheDir || path.join(os.tmpdir(), 'coroute-og-cache');
    this.diskCache = !!diskCache;
    this.ttlMs = ttlMs;
    this.maxMemoryEntries = Math.max(16, maxMemoryEntries);
    this.maxDiskFiles = Math.max(1, Number(maxDiskFiles) || DEFAULT_MAX_DISK_FILES);
    this.sweepEveryMs = Math.max(1000, Number(sweepEveryMs) || DEFAULT_SWEEP_EVERY_MS);
    this._lastSweepAt = 0;
    this.clock = clock;
    this.logger = logger;
    this.mem = new Map();
    // Review fix (Claude): resvg does not pick weights from a variable font (titles came out ExtraLight), so the
    // static weights cut from it (tool: fonttools varLib.instancer) are loaded; the variable file is the last resort.
    const statics = STATIC_FONT_FILES.filter((f) => fs.existsSync(f));
    this.fontFiles = fontFiles || (statics.length ? statics : (fs.existsSync(FONT_FILE) ? [FONT_FILE] : []));
  }

  specHash(spec) {
    return crypto.createHash('sha256').update(JSON.stringify(spec)).digest('hex').slice(0, 24);
  }

  fallbackPng(kind) {
    const file = String(kind || '').toLowerCase() === 'friend' ? 'friend.png' : 'ride.png';
    try {
      return fs.readFileSync(path.join(PUBLIC_OG_DIR, file));
    } catch {
      return null;
    }
  }

  renderSvg(spec) {
    return buildOgSvg(spec);
  }

  async render(kind, data = {}) {
    const spec = sanitizeOgSpec(kind, data);
    const hash = this.specHash(spec);
    const now = this.clock();

    const cached = this.mem.get(hash);
    if (cached && now - cached.at < this.ttlMs) {
      return { png: cached.png, hash, spec, cached: 'memory', renderMs: 0 };
    }

    const diskPath = path.join(this.cacheDir, `${hash}.png`);
    if (this.diskCache) {
      if (this._lastSweepAt === 0 || now - this._lastSweepAt >= this.sweepEveryMs) {
        this.sweepDiskCache(now);
      }
      try {
        const st = fs.statSync(diskPath);
        if (now - st.mtimeMs < this.ttlMs && st.size > 0 && st.size <= MAX_PNG_BYTES) {
          const png = fs.readFileSync(diskPath);
          this._setMem(hash, png, now);
          return { png, hash, spec, cached: 'disk', renderMs: 0 };
        }
      } catch { /* miss */ }
    }

    const t0 = Date.now();
    try {
      const svg = buildOgSvg(spec);
      const Resvg = loadResvg();
      const resvg = new Resvg(svg, {
        fitTo: { mode: 'width', value: OG_W },
        font: {
          fontFiles: this.fontFiles,
          loadSystemFonts: false,
          defaultFontFamily: 'Manrope',
        },
      });
      const png = Buffer.from(resvg.render().asPng());
      const renderMs = Date.now() - t0;
      if (png.length > MAX_PNG_BYTES) {
        this.logger.warn?.(`[og] PNG exceeded 300 KB (${png.length}), serving fallback`);
        const fb = this.fallbackPng(kind);
        if (fb) return { png: fb, hash, spec, cached: 'fallback-size', renderMs };
      }
      this._setMem(hash, png, now);
      if (this.diskCache) {
        try {
          fs.mkdirSync(this.cacheDir, { recursive: true });
          fs.writeFileSync(diskPath, png);
        } catch { /* non-fatal */ }
      }
      return { png, hash, spec, cached: 'miss', renderMs };
    } catch (e) {
      this.logger.warn?.(`[og] render failed: ${e && e.message}`);
      const fb = this.fallbackPng(kind);
      if (!fb) throw e;
      return { png: fb, hash, spec, cached: 'fallback-error', renderMs: Date.now() - t0 };
    }
  }

  /** Deletes cached PNGs older than `ttlMs` and enforces the `maxDiskFiles` cap (oldest first). */
  sweepDiskCache(now = this.clock()) {
    this._lastSweepAt = now;
    if (!this.diskCache || !this.cacheDir) return { expired: 0, evicted: 0 };
    let entries;
    try {
      entries = fs.readdirSync(this.cacheDir);
    } catch {
      return { expired: 0, evicted: 0 };
    }
    const kept = [];
    let expired = 0;
    let evicted = 0;
    for (const name of entries) {
      if (!name.endsWith('.png')) continue;
      const full = path.join(this.cacheDir, name);
      try {
        const st = fs.statSync(full);
        if (!st.isFile()) continue;
        if (now - st.mtimeMs >= this.ttlMs) {
          fs.unlinkSync(full);
          expired++;
        } else {
          kept.push({ full, mtimeMs: st.mtimeMs });
        }
      } catch { /* vanished */ }
    }
    if (kept.length > this.maxDiskFiles) {
      kept.sort((a, b) => a.mtimeMs - b.mtimeMs);
      const excess = kept.length - this.maxDiskFiles;
      for (let i = 0; i < excess; i++) {
        try {
          fs.unlinkSync(kept[i].full);
          evicted++;
        } catch { /* vanished */ }
      }
    }
    return { expired, evicted };
  }

  _setMem(hash, png, now) {
    if (this.mem.has(hash)) this.mem.delete(hash);
    this.mem.set(hash, { png, at: now });
    while (this.mem.size > this.maxMemoryEntries) {
      const oldestKey = this.mem.keys().next().value;
      this.mem.delete(oldestKey);
    }
  }
}

module.exports = {
  OgRenderer,
  OG_W,
  OG_H,
  MAX_PNG_BYTES,
  DEFAULT_TTL_MS,
  DEFAULT_TRIM_M,
  PALETTE,
  trimRoutePoints,
  sanitizeOgSpec,
  buildOgSvg,
};
