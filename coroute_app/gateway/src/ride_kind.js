'use strict';
/**
 * v3.57.7 ride kinds (design canvas "CoRoute Ride Types", approved 23 Nov 2026). One place that says how each kind of
 * ride behaves, shared by convoys.js (create / snapshot), timeline.js (which alerts may open, meet-up phase 2,
 * destination auto end) and trip_plans.js (plans keep their kind until Start).
 *
 *   together     one start for all, group alerts all the ride (the default; also every older build's ride).
 *   meetup       phase 1: each rider rides from their own place to the meeting point (gathering, no group alerts);
 *                phase 2 from the meeting point = together. Phase 2 starts when the host taps "Everyone's here" or
 *                by itself when every rider is within MEETUP_ARRIVED_M of the meeting point.
 *   destination  movie, dinner, office party: no start point; each rider rides from wherever they are to the
 *                destination. No group alerts (fallen behind, separated, group stop, off route, stopped, split).
 *                The ride ends by itself DEST_AUTO_END_MS after the last rider arrived (never while an alert is open).
 *   commute      a saved daily trip, ridden alone: no group alerts.
 *   long         a long trip (one day or many): like together (rest and overnight rules live in the app).
 *
 * NEVER switched off in any kind: SOS, crash / possible incident, incident check, emergency texts, battery, offline,
 * stale updates, overspeed, check-ins. Only the group-shape alerts below are kind dependent.
 */
const KINDS = Object.freeze(['together', 'meetup', 'destination', 'commute', 'long']);

/** Event types that describe the GROUP's shape (only these are muted where a kind has no group to keep together). */
const GROUP_EVENT_TYPES = new Set([
  'SEPARATED', 'BEHIND_SWEEPER', 'GROUP_STOPPED', 'CONVOY_SPLIT', 'CONVOY_SPLIT_RESOLVED', 'STOPPED', 'OFF_ROUTE',
  'SWEEPER_DISTRESS', 'SWEEPER_DISTRESS_RESOLVED',
]);

/** Safety events: never muted by any rule in this file (a guard for future edits; checked by the tests). */
const ALWAYS_ON = new Set(['SOS', 'SOS_RESPONSE', 'POSSIBLE_INCIDENT', 'INCIDENT_CHECK', 'OFFLINE', 'STALE_UPDATE', 'LOW_BATTERY', 'NO_REPLY', 'CHECK_IN', 'OVERSPEED', 'FOLLOW_UP']);

const MEETUP_ARRIVED_M = 150;
const MEETUP_FIX_FRESH_MS = 120000;
const DEST_AUTO_END_MS = 15 * 60000;
const COMMUTE_AUTO_END_MS = 3 * 60000;

/** v3.58: distinct separation & stop defaults per ride kind. */
function defaultThresholds(kind) {
  switch (cleanKind(kind) || 'together') {
    case 'long': return { distanceThresholdMeters: 2000, stopThresholdSeconds: 300 };
    case 'together': return { distanceThresholdMeters: 800, stopThresholdSeconds: 180 };
    default: return { distanceThresholdMeters: 1000, stopThresholdSeconds: 180 };
  }
}

/** A kind from a request body / stored doc; anything unknown = null (the caller decides the default). */
function cleanKind(v) {
  const k = String(v == null ? '' : v).trim().toLowerCase();
  return KINDS.includes(k) ? k : null;
}

/** The kind of a stored ride (meta): older rides have none -> meetup when they gather first, else together. */
function kindOf(meta) {
  const k = meta && cleanKind(meta.rideKind);
  if (k) return k;
  return meta && meta.gathering ? 'meetup' : 'together';
}

/** True while the group-shape alerts apply to this ride. */
function groupAlertsActive(meta) {
  switch (kindOf(meta)) {
    case 'destination':
    case 'commute':
      return false;
    case 'meetup':
      return !(meta && meta.gathering && !meta.gathering.startedAt);
    default:
      // together / long that gather first (v3.60 "meet first" switch) behave like a meet-up until the start.
      return !(meta && meta.gathering && !meta.gathering.startedAt);
  }
}

/** True when an event of [type] may be opened / written for this ride now. */
function eventAllowed(meta, type) {
  if (ALWAYS_ON.has(type)) return true;
  if (!GROUP_EVENT_TYPES.has(type)) return true;
  return groupAlertsActive(meta);
}

const haversineM = (aLat, aLng, bLat, bLng) => {
  const R = 6371000, rad = Math.PI / 180;
  const dLat = (bLat - aLat) * rad, dLng = (bLng - aLng) * rad;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(aLat * rad) * Math.cos(bLat * rad) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(x)));
};

/**
 * Meet-up phase 2 by itself: every rider (2 or more) has a fresh position within MEETUP_ARRIVED_M of the meeting
 * point. riders = iterable of {lat, lng, lastSeenEpochMs}.
 */
function meetupAllHere(meta, riders, t) {
  if (kindOf(meta) !== 'meetup' && !(meta && meta.gathering)) return false;
  const g = meta && meta.gathering;
  if (!g || g.startedAt || !Number.isFinite(Number(g.lat)) || !Number.isFinite(Number(g.lng))) return false;
  if (!meta || meta.tripStatus !== 'STARTED') return false;
  const list = [...riders];
  if (list.length < 2) return false;
  return list.every((r) => Number.isFinite(r.lat) && Number.isFinite(r.lng) && !(r.lat === 0 && r.lng === 0)
    && t - (r.lastSeenEpochMs || 0) <= MEETUP_FIX_FRESH_MS
    && haversineM(r.lat, r.lng, Number(g.lat), Number(g.lng)) <= MEETUP_ARRIVED_M);
}

/**
 * A destination ride whose riders have all arrived ends DEST_AUTO_END_MS after the last arrival. Never while an
 * alert is open (openAlerts > 0): someone may need help at the destination too.
 */
function destinationDone(meta, t, { openAlerts = 0 } = {}) {
  if (kindOf(meta) !== 'destination' || !meta || meta.tripStatus !== 'STARTED' || openAlerts > 0) return false;
  const all = Number(meta.destinationAllReachedAt) || 0;
  return all > 0 && t - all >= DEST_AUTO_END_MS;
}

/** v3.58: a daily commute auto-ends COMMUTE_AUTO_END_MS after arriving at the saved destination. */
function commuteDone(meta, t, { openAlerts = 0 } = {}) {
  if (kindOf(meta) !== 'commute' || !meta || meta.tripStatus !== 'STARTED' || openAlerts > 0) return false;
  const all = Number(meta.destinationAllReachedAt) || 0;
  return all > 0 && t - all >= COMMUTE_AUTO_END_MS;
}

function shouldAutoEnd(meta, t, { openAlerts = 0 } = {}) {
  return destinationDone(meta, t, { openAlerts }) || commuteDone(meta, t, { openAlerts });
}

/** The fields a ride snapshot / plan answer carries about its kind. */
function publicKind(meta) {
  return { rideKind: kindOf(meta), groupAlerts: groupAlertsActive(meta) };
}

module.exports = {
  KINDS, GROUP_EVENT_TYPES, ALWAYS_ON, MEETUP_ARRIVED_M, DEST_AUTO_END_MS, COMMUTE_AUTO_END_MS,
  cleanKind, kindOf, groupAlertsActive, eventAllowed, meetupAllHere, destinationDone, commuteDone, shouldAutoEnd, defaultThresholds, publicKind,
};
