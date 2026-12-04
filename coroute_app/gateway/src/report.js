'use strict';
/**
 * Trip report: per-member and group statistics computed from the uploaded
 * tracks plus the timeline. Stored on the convoy (`report`, kept forever,
 * contains no coordinates) and as one trip document per member in `trips`
 * (so the existing trip-history screen shows real numbers).
 */
const { analyseTrack, segmentedTrail, splitSegments } = require('./tracks');
const { haversine } = require('./geo_math');
const config = require('./config');

/** Intervals [start, end] during which `userId` rode pillion on someone else's bike (timeline CORIDE). */
function pillionIntervals(events, userId, fallbackEndTs = Number.MAX_SAFE_INTEGER) {
  const out = [];
  for (const e of events || []) {
    if (!e || e.type !== 'CORIDE' || e.userId !== userId) continue;
    const s = Number(e.startedAt) || 0;
    const end = e.endedAt ? Number(e.endedAt) : (e.open === false ? s : fallbackEndTs);
    if (s > 0 && end >= s) out.push([s, end]);
  }
  return out;
}

/** Splits `totalDistanceM` into { riddenDistanceM, pillionDistanceM } using `CORIDE` intervals. */
function splitSeatDistance({ points, events, userId, totalDistanceM, fallbackEndTs }) {
  const ivs = pillionIntervals(events, userId, fallbackEndTs);
  if (!ivs.length || !Array.isArray(points) || points.length < 2 || totalDistanceM <= 0) {
    return { riddenDistanceM: totalDistanceM, pillionDistanceM: 0 };
  }
  const isPillionTs = (ts) => ivs.some(([s, e]) => ts >= s && ts <= e);
  let ridden = 0;
  let pillion = 0;
  for (const seg of splitSegments(points)) {
    for (let i = 1; i < seg.length; i++) {
      const d = haversine(seg[i - 1].lat, seg[i - 1].lng, seg[i].lat, seg[i].lng);
      const midTs = (seg[i - 1].ts + seg[i].ts) / 2;
      if (isPillionTs(midTs)) pillion += d;
      else ridden += d;
    }
  }
  const sum = ridden + pillion;
  if (sum <= 0) return { riddenDistanceM: totalDistanceM, pillionDistanceM: 0 };
  const pillionDistanceM = Math.min(totalDistanceM, Math.round((pillion / sum) * totalDistanceM));
  return { riddenDistanceM: Math.max(0, totalDistanceM - pillionDistanceM), pillionDistanceM };
}

/**
 * v3.57.5: did this rider reach the destination, judged from the recorded track (the live check only works
 * while the ride is running and inside a small radius, so a town destination or a ride ended on arrival
 * was missed: "0 of 5 reached" on a ride that rode to Srisailam). Reached when a cleaned point came within
 * `radiusM` of the destination, or the track ended within `endM` of it. Returns { reached, at, via } or null.
 */
function destinationByTrack(points, dest, { radiusM = config.reportDestRadiusM, endM = config.reportDestEndM } = {}) {
  if (!dest || !Number.isFinite(dest.lat) || !Number.isFinite(dest.lng) || (dest.lat === 0 && dest.lng === 0)) return null;
  if (!Array.isArray(points) || points.length === 0) return null;
  for (const p of points) {
    if (haversine(p.lat, p.lng, dest.lat, dest.lng) <= radiusM) return { reached: true, at: p.ts, via: 'track' };
  }
  const last = points[points.length - 1];
  if (haversine(last.lat, last.lng, dest.lat, dest.lng) <= endM) return { reached: true, at: last.ts, via: 'ended_near' };
  return null;
}

/**
 * v3.57.5: how each SOS of the ride was closed, for the report's safety recap ("5 SOS: 4 false alarms,
 * 1 resolved"). From the timeline SOS entries: first name only, no position, no medical data.
 */
function sosClosedHow(e) {
  if (!e.endedAt && e.open !== false) return 'open';
  const st = String(e.data?.status || '').toUpperCase();
  if (st === 'FALSE_ALARM' || st === 'PEER_VERIFIED_SAFE') return 'false_alarm';
  if (st === 'CANCELLED') return 'cancelled';
  if (st === 'EXPIRED') return 'expired';
  if (st) return e.data?.resolvedBy === 'SYSTEM' ? 'system' : 'resolved';
  return 'ride_ended';
}
function sosRecap(events) {
  const list = events.filter((e) => e.type === 'SOS').sort((a, b) => (a.startedAt || 0) - (b.startedAt || 0)).map((e) => ({
    firstName: String(e.userName || '').trim().split(/\s+/)[0] || 'Rider',
    userId: e.userId || null,
    kind: e.data?.alertType || 'SOS',
    auto: !!e.data?.auto,
    raisedAt: e.startedAt || 0,
    closedAt: e.endedAt || 0,
    closedHow: sosClosedHow(e),
  }));
  const counts = { falseAlarm: 0, cancelled: 0, resolved: 0, system: 0, rideEnded: 0, expired: 0, open: 0 };
  const key = { false_alarm: 'falseAlarm', cancelled: 'cancelled', resolved: 'resolved', system: 'system', ride_ended: 'rideEnded', expired: 'expired', open: 'open' };
  for (const a of list) counts[key[a.closedHow]]++;
  return { list, counts };
}

/**
 * v3.57.5: the route was only partly recorded (phone stopped tracking, signal gaps). Then the average speed is
 * not shown as fact: distance across gaps is a straight line and the riding time is too short
 * (e.g. 180 km in 1 h 52 min of recorded riding). True when the straight-line gap distance is over 10 % of
 * the distance (and over 5 km), signal gaps cover over 20 % of the ride (and 15 min), or the average over the
 * recorded riding time is implausible for a long ride (> 85 km/h over 50 km).
 */
function partlyRecorded({ distanceM = 0, gapDistanceM = 0, movingMs = 0, gapMs = 0, durationMs = 0 }) {
  if (gapDistanceM > Math.max(5000, 0.1 * distanceM)) return true;
  if (gapMs > Math.max(15 * 60000, 0.2 * durationMs)) return true;
  // A long group ride averaging over 85 km/h of "riding" means riding time is missing, not a fast rider.
  if (movingMs > 0 && distanceM > 50000 && (distanceM / 1000) / (movingMs / 3600000) > 85) return true;
  return false;
}

/** Numbers a phone computed from its own recorded track (see app TripStats), or null when unusable. */
function deviceStats(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const n = (k, max) => { const v = Number(raw[k]); return Number.isFinite(v) && v >= 0 ? Math.min(v, max) : 0; };
  const out = {
    distanceM: Math.round(n('distanceM', 5e6)), movingMs: n('movingMs', 7 * 864e5), restMs: n('restMs', 7 * 864e5), gapMs: n('gapMs', 7 * 864e5),
    maxKmh: Math.round(n('maxKmh', 300)), avgMovingKmh: +n('avgMovingKmh', 300).toFixed(1), stops: Math.round(n('stops', 1000)),
    longestStopMs: n('longestStopMs', 7 * 864e5), firstFixAt: n('firstFixAt', 1e15), lastFixAt: n('lastFixAt', 1e15), points: Math.round(n('points', 1e7)),
  };
  // v3.62 climb: only when the phone knew it (no key = unknown, never 0 for unknown).
  const climb = Number(raw.climbM);
  if (Number.isFinite(climb) && climb >= 0) out.climbM = Math.round(Math.min(climb, 20000));
  return out.points >= 2 && out.lastFixAt >= out.firstFixAt ? out : null;
}

/**
 * v3.62 climb: metres climbed for a report row / trip record. The server's own number from the uploaded track's
 * heights first (elevation.js), else the phone's (clientStats.climbM), else null (unknown). See elevation.js for why.
 */
function climbOf(analysis, dev, devTripClimb) {
  if (analysis && Number.isFinite(analysis.climbM)) return analysis.climbM;
  if (dev && Number.isFinite(dev.climbM)) return dev.climbM;
  const c = Number(devTripClimb);
  return Number.isFinite(c) && c > 0 ? Math.round(Math.min(c, 20000)) : null;
}

const sumDur = (events, type, userId) => events
  .filter((e) => e.type === type && e.userId === userId)
  .reduce((s, e) => s + (e.durationMs || 0), 0);

/** Times over the group speed limit, total time over it and the top speed while over. */
function overspeed(events, userId) {
  const list = events.filter((e) => e.type === 'OVERSPEED' && e.userId === userId);
  return {
    overspeedCount: list.length,
    overspeedMs: list.reduce((s, e) => s + (e.durationMs || 0), 0),
    overspeedMaxKmh: list.reduce((mx, e) => Math.max(mx, Number(e.data?.maxKmh) || 0), 0),
  };
}

/**
 * `deviceClimbByUser` (optional, v3.62): the climb on each rider's device trip record (`climbM`), used like
 * `deviceStatsByUser` when the server has no track.
 * `deviceStatsByUser` (optional): the numbers each phone computed from its own track, used for a
 * rider whose track never reached the server (older uploads failed, trip closed for uploads).
 * `only` + `previous` (optional, late uploads): only the riders in `only` are analysed again; the
 * others keep their row of the `previous` report (no analysis, no trip document).
 */
function buildTripReport({ meta, tracksByUser, events, deviceStatsByUser = null, deviceClimbByUser = null, only = null, previous = null }) {
  const minStopMs = (meta.stopThresholdSeconds ?? 180) * 1000;
  const members = Object.values(meta.members || {});
  const endedAt = meta.endedAtEpochMs || Date.now();
  const startedAt = meta.createdAtEpochMs || 0;
  const perMember = [];

  const prevRows = new Map((previous?.members || []).map((r) => [r.userId, r]));
  for (const m of members) {
    if (only && !only.has(m.userId) && prevRows.has(m.userId)) {
      perMember.push({ userId: m.userId, name: m.name, analysis: null, stats: prevRows.get(m.userId), tripDoc: null, reused: true });
      continue;
    }
    const points = tracksByUser.get(m.userId) || [];
    const a = analyseTrack(points, { minStopMs });
    const hasTrack = a.points.length >= 2;
    const dev = hasTrack ? null : deviceStats(deviceStatsByUser?.get?.(m.userId));
    const liveStops = events.filter((e) => e.type === 'STOPPED' && e.userId === m.userId);
    const stops = hasTrack
      ? a.stops.map((s) => ({ startTs: s.startTs, endTs: s.endTs, durationMs: s.durationMs }))
      : liveStops.map((e) => ({ startTs: e.startedAt, endTs: e.endedAt || e.startedAt, durationMs: e.durationMs || 0 }));
    const restMs = stops.reduce((s, x) => s + x.durationMs, 0);
    const firstTs = hasTrack ? a.firstTs : (dev ? dev.firstFixAt : (m.joinedAt || startedAt));
    const lastTs = hasTrack ? a.lastTs : (dev ? dev.lastFixAt : (m.leftAt || endedAt));

    const distM = dev ? dev.distanceM : Math.round(a.distanceM);
    const devPillion = dev && Number.isFinite(Number(rawDevPillion(deviceStatsByUser?.get?.(m.userId))))
      ? Math.min(distM, Math.max(0, Math.round(Number(rawDevPillion(deviceStatsByUser?.get?.(m.userId))))))
      : null;
    const seatSplit = hasTrack
      ? splitSeatDistance({ points: a.points, events, userId: m.userId, totalDistanceM: distM, fallbackEndTs: lastTs || endedAt })
      : (devPillion !== null
          ? { riddenDistanceM: Math.max(0, distM - devPillion), pillionDistanceM: devPillion }
          : { riddenDistanceM: distM, pillionDistanceM: 0 });

    const stats = {
      userId: m.userId, name: m.name, role: m.role || 'PACK', vehicleType: m.vehicleType || '', vehicleNo: m.vehicleNo || '',
      joinedAt: m.firstJoinedAt || m.joinedAt || 0, leftAt: m.leftAt || 0,
      trackAvailable: hasTrack || !!dev,
      statsSource: hasTrack ? 'server' : (dev ? 'device' : 'timeline'),
      firstFixAt: firstTs, lastFixAt: lastTs,
      durationMs: Math.max(0, lastTs - firstTs),
      distanceM: distM,
      riddenDistanceM: seatSplit.riddenDistanceM,
      pillionDistanceM: seatSplit.pillionDistanceM,
      // Straight lines across signal gaps (part of distanceM, never drawn as a ridden line).
      gapDistanceM: hasTrack ? Math.round(a.gapDistanceM) : 0,
      movingMs: hasTrack ? a.movingMs : (dev ? dev.movingMs : Math.max(0, lastTs - firstTs - restMs)),
      restMs: dev ? dev.restMs : restMs,
      gapMs: dev ? dev.gapMs : a.gapMs,
      stops: dev ? dev.stops : stops.length,
      longestStopMs: dev ? dev.longestStopMs : stops.reduce((mx, s) => Math.max(mx, s.durationMs), 0),
      avgMovingKmh: dev ? dev.avgMovingKmh : a.avgMovingKmh,
      maxKmh: dev ? dev.maxKmh : a.maxKmh,
      separatedMs: sumDur(events, 'SEPARATED', m.userId),
      offRouteMs: sumDur(events, 'OFF_ROUTE', m.userId),
      offlineMs: sumDur(events, 'OFFLINE', m.userId),
      sos: events.filter((e) => e.type === 'SOS' && e.userId === m.userId).length,
      ...overspeed(events, m.userId),
      reachedDestination: events.some((e) => e.type === 'DESTINATION_REACHED' && e.userId === m.userId),
    };
    // v3.57.5: also from the live arrivals list and the recorded track (old rides rebuilt show correctly too).
    if (!stats.reachedDestination && meta.destinationArrivals?.[m.userId]?.arrivedAt) {
      stats.reachedDestination = true; stats.reachedVia = 'live';
    } else if (stats.reachedDestination) {
      stats.reachedVia = 'timeline';
    } else if (hasTrack) {
      const byTrack = destinationByTrack(a.points, { lat: Number(meta.destinationLat), lng: Number(meta.destinationLng) });
      if (byTrack) { stats.reachedDestination = true; stats.reachedVia = byTrack.via; stats.reachedAt = byTrack.at; }
    }
    stats.partlyRecorded = partlyRecorded(stats);
    // v3.62 climb: additive, only when known (a track without heights, or an older app: no key).
    const climbM = climbOf(hasTrack ? a : null, dev, hasTrack ? null : deviceClimbByUser?.get?.(m.userId));
    if (climbM !== null) stats.climbM = climbM;

    // Only this rider's own cleaned track, cut at signal gaps (the first point after one has gap: true).
    const trail = hasTrack ? segmentedTrail(a.points, { toleranceM: 20, maxPoints: 4000 }) : [];
    const tripDoc = {
      tripId: `TRIP-${String(meta.groupId).replace('GRP-', '')}-${m.userId}`,
      source: 'server',
      groupId: meta.groupId,
      userId: m.userId,
      tripName: meta.name,
      startLocationName: meta.startLocationName || meta.start?.name || '',
      destinationName: meta.destinationName || '',
      startTimeEpochMs: stats.joinedAt || startedAt,
      endTimeEpochMs: stats.leftAt || endedAt,
      totalDistanceKm: +(stats.distanceM / 1000).toFixed(1),
      topSpeedKmh: stats.maxKmh,
      avgSpeedKmh: stats.avgMovingKmh,
      riderCount: members.length,
      // v3.62: the room's seats and whether it was a group ride (a group ride one rider joined is not "solo").
      ...(() => { const s = tripSeatsOf(meta, members.length); return { ...(s.seats > 0 ? { seats: s.seats } : {}), group: s.group }; })(),
      stopCount: stats.stops,
      movingMs: stats.movingMs,
      restMs: stats.restMs,
      createdByUserName: meta.createdByUserName || '',
      rideKind: meta.rideKind || 'together',
      ...(Number(meta.tripDay) > 1 ? { tripDay: Number(meta.tripDay) } : {}),
      ...(climbM !== null && climbM > 0 ? { climbM } : {}),
      breadcrumbTrail: trail.map((p) => ({ lat: +p.lat.toFixed(5), lng: +p.lng.toFixed(5), speedKmh: p.v || 0, heading: 0, timestamp: p.ts, ...(p.gap ? { gap: true } : {}) })),
      savedAt: Date.now(),
    };
    perMember.push({ userId: m.userId, name: m.name, analysis: a, stats, tripDoc });
  }

  const visitedStops = (meta.stopPoints || []).filter((s) => s.isVisited).length;
  const report = {
    version: 2,
    generatedAt: Date.now(),
    group: {
      name: meta.name, startedAt, endedAt, durationMs: Math.max(0, endedAt - startedAt),
      rideKind: meta.rideKind || 'together',
      ...(Number(meta.tripDay) > 1 ? { tripDay: Number(meta.tripDay) } : {}),
      members: members.length,
      distanceM: perMember.reduce((mx, p) => Math.max(mx, p.stats.distanceM), 0),
      plannedStops: (meta.stopPoints || []).length, visitedStops,
      sos: events.filter((e) => e.type === 'SOS').length,
      // v3.57.5: each SOS with who (first name), when and how it was closed, and the counts by outcome.
      sosAlerts: sosRecap(events).list,
      sosCounts: sosRecap(events).counts,
      // v3.63: road hazards logged on this ride (the shared ride card shows it).
      hazards: events.filter((e) => e.type === 'ROAD_HAZARD').length,
      speedLimitKmh: meta.speedLimitKmh || 0,
      overspeedCount: events.filter((e) => e.type === 'OVERSPEED').length,
      arrived: perMember.filter((p) => p.stats.reachedDestination).length,
    },
    members: perMember.map((p) => p.stats),
  };
  return { report, perMember };
}

function rawDevPillion(raw) {
  return raw && typeof raw === 'object' ? raw.pillionDistanceM : undefined;
}

/**
 * v3.62: the seats of a ride room and whether it was a group (pack) ride, for the trip records the app syncs. The
 * ride log said "solo" for a group ride that only one rider joined, because the records carried only riderCount.
 * `seats` is the capacity stored on the convoy (never the server ceiling: rides from before capacities were stored
 * have none, so 0). `group` follows the server's own solo rule (`ConvoysService.isSoloRide`): solo only when payments
 * are on and the stored capacity is one seat; a ride with no stored capacity was a group ride. Pure.
 */
function tripSeatsOf(meta, riderCount = 0, { paymentsEnabled = config.paymentsEnabled } = {}) {
  const cap = Number(meta && meta.capacity);
  const seats = Number.isFinite(cap) && cap >= 1 ? Math.min(1000, Math.floor(cap)) : 0;
  const riders = Number(riderCount) || 0;
  if (!meta) return { seats: 0, group: riders >= 2 };
  const solo = paymentsEnabled !== false && seats === 1;
  return { seats, group: riders >= 2 || !solo };
}

/**
 * v3.62: a stored trip record as the app reads it, with `seats` and `group` (additive: older apps ignore them).
 * `meta` is the ride room's convoy meta when the trip has a groupId and no stored seats (read only, never written
 * back); undefined when not looked up. A record that already carries seats / group keeps them. Pure.
 */
function tripWire(trip, meta, opts) {
  if (!trip || typeof trip !== 'object') return trip;
  const riders = Number(trip.riderCount) || 0;
  let seats = Number.isFinite(Number(trip.seats)) && Number(trip.seats) > 0 ? Math.min(1000, Math.floor(Number(trip.seats))) : 0;
  let group = typeof trip.group === 'boolean' ? trip.group : null;
  if (meta && (seats === 0 || group === null)) {
    const fromMeta = tripSeatsOf(meta, riders, opts);
    if (seats === 0) seats = fromMeta.seats;
    if (group === null) group = fromMeta.group;
  }
  if (group === null) group = riders >= 2 || seats >= 2;
  return { ...trip, ...(seats > 0 ? { seats } : {}), group };
}

/** v3.62: the groupIds of trips that need their convoy meta for `tripWire` (no stored seats or group flag). */
function tripsNeedingMeta(trips) {
  const ids = new Set();
  for (const t of trips || []) {
    if (!t || !t.groupId) continue;
    if (!(Number(t.seats) > 0) || typeof t.group !== 'boolean') ids.add(String(t.groupId));
  }
  return [...ids];
}

module.exports = { buildTripReport, deviceStats, climbOf, destinationByTrack, sosRecap, sosClosedHow, partlyRecorded, pillionIntervals, splitSeatDistance, tripSeatsOf, tripWire, tripsNeedingMeta, REPORT_VERSION: 2 };
