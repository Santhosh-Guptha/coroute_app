'use strict';
/**
 * v3.62 Home "Pack stories": GET /me/friends/rides/feed (route in social_routes.js). Pure rules here.
 *
 * Contract (the app codes against it): 200 { items: [{ friendId, displayName, avatarUrl, town, endedAt, km? }] },
 * newest first, at most 20, rides that ended in the last 7 days, by the caller's accepted friends only.
 *
 * Privacy ("Who sees what", owner 4 Dec 2026; src/profile_share.js):
 *  - a friend's rides only when their friends item "rideList" is on; `km` only when "rideStats" is on;
 *  - blocks either way, accounts that are not active, commutes (home and work) and loop rides (the destination is the
 *    start) are left out;
 *  - `town` is a coarse place name taken from the stored destination name: never the first part of the name (the
 *    place itself, which may be "Home" or an office), never coordinates, a start point, a route, a speed or a duration.
 *    A ride whose destination gives no clean town is left out (no reverse geocoding: that is outbound HTTP per read).
 */
const PS = require('./profile_share');

const DAY = 86400000;
const WINDOW_MS = 7 * DAY;
const MAX_ITEMS = 20;

const STATES = new Set([
  'andhra pradesh', 'arunachal pradesh', 'assam', 'bihar', 'chhattisgarh', 'goa', 'gujarat', 'haryana', 'himachal pradesh',
  'jharkhand', 'karnataka', 'kerala', 'madhya pradesh', 'maharashtra', 'manipur', 'meghalaya', 'mizoram', 'nagaland',
  'odisha', 'orissa', 'punjab', 'rajasthan', 'sikkim', 'tamil nadu', 'telangana', 'tripura', 'uttar pradesh',
  'uttarakhand', 'west bengal', 'andaman and nicobar islands', 'chandigarh', 'dadra and nagar haveli and daman and diu',
  'jammu and kashmir', 'ladakh', 'lakshadweep', 'puducherry', 'india', 'bharat',
]);
// Parts that name a private place or an address, never a town.
const NOT_A_TOWN = /\b(home|house|office|work|flat|apartments?|villa|hostel|pg|tower|residency|enclave|colony|layout|block|sector|phase|road|rd|street|st|lane|cross|marg|gali|highway|nh|my)\b|'s\b/i;

/**
 * The town of a stored destination name ("Nandi Hills, Chikkaballapur, Karnataka" -> "Chikkaballapur"), or '' when
 * there is none. The first comma part is the place itself and is never used; a state is used only when nothing finer
 * is left. Every part must pass the profile city rule (letters only: no digits, coordinates or address numbers).
 */
function townOf(destinationName) {
  const parts = String(destinationName || '').replace(/[\u0000-\u001F\u007F-\u009F\u2028\u2029]/g, ' ').split(',')
    .map((p) => p.trim().replace(/\s+/g, ' ')).filter(Boolean);
  if (parts.length < 2) return '';
  const ok = parts.slice(1).map((p) => PS.cleanCity(p)[0]).filter((p) => p && !NOT_A_TOWN.test(p));
  const finer = ok.filter((p) => !STATES.has(p.toLowerCase()));
  return finer.length ? finer[finer.length - 1] : ok.length ? ok[ok.length - 1] : '';
}

const norm = (s) => String(s || '').trim().replace(/\s+/g, ' ').toLowerCase();

/** A loop ride ends where it starts: its destination name is the start, so it would show the start. */
function isLoop(trip) {
  const d = norm(trip.destinationName);
  return d === 'back to start' || (!!d && d === norm(trip.startLocationName));
}

/**
 * Feed items from the friends' stored trips. `friends`: Map userId -> { displayName, avatarUrl, showKm } (already
 * filtered: friends only, no blocks, active, rideList on). One item per friend and group ride (the server-built trip
 * wins), newest first, at most 20.
 */
function feedItems(trips, friends, now = Date.now()) {
  const since = now - WINDOW_MS;
  const best = new Map();
  for (const t of trips || []) {
    if (!t || typeof t !== 'object' || !friends.has(t.userId)) continue;
    const endedAt = Number(t.endTimeEpochMs) || 0;
    if (!endedAt || endedAt < since || endedAt > now + 5 * 60000) continue;
    if (String(t.rideKind || '') === 'commute' || isLoop(t)) continue;
    const key = t.groupId ? `${t.userId}|g|${t.groupId}` : `${t.userId}|t|${t.tripId}`;
    const cur = best.get(key);
    if (!cur || (t.source === 'server' && cur.source !== 'server')) best.set(key, t);
  }
  const out = [];
  for (const t of best.values()) {
    const town = townOf(t.destinationName);
    if (!town) continue;
    const f = friends.get(t.userId);
    const item = { friendId: t.userId, displayName: f.displayName, avatarUrl: f.avatarUrl || null, town, endedAt: Number(t.endTimeEpochMs) };
    if (f.showKm) item.km = Math.round(Math.max(0, Math.min(5000, Number(t.totalDistanceKm) || 0)) * 10) / 10;
    out.push(item);
  }
  return out.sort((a, b) => b.endedAt - a.endedAt).slice(0, MAX_ITEMS);
}

module.exports = { WINDOW_MS, MAX_ITEMS, townOf, isLoop, feedItems };
