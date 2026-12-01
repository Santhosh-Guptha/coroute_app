'use strict';
/**
 * v3.64 device info, collected by default for support (never shown in the app).
 *
 * The app sends a small description of the phone at app start / sign-in: maker, model, OS version, app build,
 * language, time zone, screen size, and the safety-relevant settings (location / notification permission level,
 * battery-optimisation exemption, power saving). It helps explain "positions stop with the screen off" style issues.
 *
 * Whitelist only. NO identifiers: no IMEI, serial, Android ID, advertising id, phone number, contacts, app list,
 * account names, IP or location. Unknown keys are dropped, strings are cut short and stripped of anything that is
 * not a plain label, numbers are clamped. Stored on the session (per install) and as `lastDeviceProfile` on the user
 * (admin rider detail and the support dossier only; selfUser / publicUser never include it).
 */
const STR = {
  platform: 24, manufacturer: 40, brand: 40, canonicalOem: 24, model: 60, osVersion: 24, appVersion: 24, cpuAbi: 24, locale: 16, timeZone: 40,
  locationPermission: 16, notificationPermission: 16, backgroundLocation: 16, compatStatus: 24,
};
const NUM = { sdkInt: [0, 100], appBuild: [0, 10000000], screenWidthDp: [0, 10000], screenHeightDp: [0, 10000], pixelRatio: [0, 10], tzOffsetMin: [-900, 900], textScale: [0, 5] };
const BOOL = ['batteryOptimizationExempt', 'powerSaveMode', 'hasGyro', 'hasAccel', 'exactAlarms', 'fullScreenIntent'];
const LEVELS = new Set(['always', 'whileInUse', 'denied', 'deniedForever', 'granted', 'restricted', 'limited', 'unknown', 'provisional']);
const SAFE = /[^A-Za-z0-9 ._\-+/()]/g;
// Anything that looks like an identifier is refused outright even inside an allowed field.
const LOOKS_LIKE_ID = /(\d{12,})|([0-9a-f]{16,})|@/i;

function cleanStr(v, max) {
  if (typeof v !== 'string' && typeof v !== 'number') return '';
  const rawS = String(v).slice(0, 400);
  if (LOOKS_LIKE_ID.test(rawS)) return '';
  return rawS.replace(SAFE, '').replace(/\s+/g, ' ').trim().slice(0, max);
}

function cleanDeviceProfile(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const out = {};
  for (const [k, max] of Object.entries(STR)) {
    const s = cleanStr(raw[k], max);
    if (s) out[k] = s;
  }
  for (const k of ['locationPermission', 'notificationPermission', 'backgroundLocation']) {
    if (out[k] && !LEVELS.has(out[k])) delete out[k];
  }
  if (out.platform && !['android', 'ios'].includes(out.platform.toLowerCase())) delete out.platform;
  else if (out.platform) out.platform = out.platform.toLowerCase();
  for (const [k, [lo, hi]] of Object.entries(NUM)) {
    const n = Number(raw[k]);
    if (Number.isFinite(n) && n >= lo && n <= hi) out[k] = Math.round(n * 100) / 100;
  }
  for (const k of BOOL) if (typeof raw[k] === 'boolean') out[k] = raw[k];
  return Object.keys(out).length ? out : null;
}

/** True when two profiles differ (ignoring order); used to skip writes when nothing changed. */
function sameProfile(a, b) {
  if (!a || !b) return false;
  const ka = Object.keys(a).sort(); const kb = Object.keys(b).sort();
  return ka.length === kb.length && ka.every((k, i) => k === kb[i] && a[k] === b[k]);
}

module.exports = { cleanDeviceProfile, sameProfile };
