'use strict';

/**
 * CoRoute Road Hazard Registry (FEAT-02)
 * Manages server-side 100-meter spatial deduplication, multi-rider corroboration,
 * TTL expiry, and downstream route/carriageway recipient matching.
 */

const DEG2RAD = Math.PI / 180;
const EARTH_RADIUS_M = 6371000;
const MIN = 60 * 1000;

const SPOKEN_REPORT_TYPES = Object.freeze([
  'SPEED_BREAKER',
  'POTHOLE',
  'GRAVEL',
  'OIL',
  'WATER',
  'ANIMAL',
  'POLICE',
  'ACCIDENT',
  'ROAD_CLOSED',
  'BROKEN_VEHICLE',
]);
const SPOKEN_REPORT_SET = new Set(SPOKEN_REPORT_TYPES);
const SENSOR_REPORT_TYPES = Object.freeze([
  'POTHOLE',
  'SPEED_BREAKER',
  'ROUGH_ROAD',
  'SEVERE_RIDGE',
  'TRANSVERSE_JOINT',
  'UNCERTAIN_SURFACE_ANOMALY',
]);
const SENSOR_REPORT_SET = new Set(SENSOR_REPORT_TYPES);
const ALLOWED_TYPES = new Set([...SPOKEN_REPORT_TYPES, ...SENSOR_REPORT_TYPES]);
const PERMANENT_VOICE_TYPES = new Set(['SPEED_BREAKER', 'POTHOLE', 'GRAVEL']);
const EXPIRY_MS_BY_TYPE = Object.freeze({
  ANIMAL: 30 * MIN,
  POLICE: 90 * MIN,
  OIL: 120 * MIN,
  WATER: 90 * MIN,
  BROKEN_VEHICLE: 60 * MIN,
  ACCIDENT: 60 * MIN,
  ROAD_CLOSED: null, // stays for the ride until 2 "gone" votes or ride end
});

function isValidClassification(raw, { voice = false } = {}) {
  const c = String(raw || '').trim().toUpperCase();
  if (!c) return false;
  return voice ? SPOKEN_REPORT_SET.has(c) : ALLOWED_TYPES.has(c);
}

function ttlMsFor(classification, defaultTtlMs = 12 * 60 * 60 * 1000) {
  const c = String(classification || '').trim().toUpperCase();
  if (Object.hasOwn(EXPIRY_MS_BY_TYPE, c)) return EXPIRY_MS_BY_TYPE[c]; // null => no timer expiry
  return defaultTtlMs;
}

function shouldPersistPermanent(pin, obs = {}) {
  if (!pin) return false;
  const cls = String(pin.classification || obs.classification || '').toUpperCase();
  const isVoiceObs = String(obs.source || '').toUpperCase() === 'VOICE';
  const voiceBacked = isVoiceObs || pin.hasVoice === true;
  if (!voiceBacked) {
    // Legacy Lead / sensor road report path (unchanged for existing riders/tests).
    return SENSOR_REPORT_SET.has(cls) || PERMANENT_VOICE_TYPES.has(cls);
  }
  if (!PERMANENT_VOICE_TYPES.has(cls)) return false;
  if (pin.voicePlusJolt === true) return true;
  const distinctRiders = pin.contributingRiderIds ? pin.contributingRiderIds.size : (pin.corroborationCount || 1);
  return distinctRiders >= 2;
}

function haversineM(lat1, lon1, lat2, lon2) {
  const dLat = (lat2 - lat1) * DEG2RAD;
  const dLon = (lon2 - lon1) * DEG2RAD;
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(lat1 * DEG2RAD) * Math.cos(lat2 * DEG2RAD) *
    Math.sin(dLon / 2) * Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return EARTH_RADIUS_M * c;
}

function angleDiff(a, b) {
  const d = ((a - b) % 360 + 360) % 360;
  return d > 180 ? 360 - d : d;
}

class RoadHazardRegistry {
  constructor(options = {}) {
    this.deduplicationRadiusM = options.deduplicationRadiusM || 100.0;
    this.directionToleranceDeg = options.directionToleranceDeg || 60.0;
    this.hazardTtlMs = options.hazardTtlMs || 12 * 60 * 60 * 1000; // 12 hours
    this.pins = new Map(); // hazardId -> pin
  }

  /**
   * Ingests a validated hazard observation from a Road Captain.
   * Performs 100m spatial deduplication and returns the active pin record.
   */
  ingestObservation(obs) {
    const now = Number.isFinite(obs.now) ? Number(obs.now) : Date.now();
    this.prune(now);

    const lat = Number(obs.lat);
    const lng = Number(obs.lng);
    const rawHeading = obs.heading;
    const hasHeading = rawHeading !== undefined && rawHeading !== null && Number.isFinite(Number(rawHeading));
    const heading = hasHeading ? ((Number(rawHeading) % 360) + 360) % 360 : 0;
    const severity = obs.severity || 'HIGH';
    const isVoice = String(obs.source || '').toUpperCase() === 'VOICE';
    const rawClass = obs.classification === undefined || obs.classification === null || String(obs.classification).trim() === ''
      ? 'POTHOLE'
      : String(obs.classification).trim().toUpperCase();
    if (!isValidClassification(rawClass, { voice: isVoice })) {
      const err = new Error(`Unsupported road hazard classification: ${rawClass}`);
      err.code = 'INVALID_HAZARD_TYPE';
      throw err;
    }
    const classification = rawClass;
    const isJolt = obs.isJolt === true || (!isVoice && Number(obs.peakVerticalG) > 0);
    const groupId = obs.groupId ? String(obs.groupId) : '';
    const reporterFirstName = obs.reporterFirstName ? String(obs.reporterFirstName).trim().slice(0, 20) : '';
    const confidence = Math.min(1.0, Math.max(0.1, Number(obs.confidence) || 0.85));

    // Check for existing pin within 100m in matching carriageway direction (and same group when scoped)
    let match = null;
    let minD = Infinity;

    for (const pin of this.pins.values()) {
      if (groupId && pin.groupId && pin.groupId !== groupId) continue;
      const d = haversineM(pin.lat, pin.lng, lat, lng);
      if (d <= this.deduplicationRadiusM) {
        const pinHasH = pin.hasHeading ?? (pin.heading > 0);
        if (pinHasH && hasHeading) {
          if (angleDiff(pin.heading, heading) > this.directionToleranceDeg) {
            // Opposite carriageway on divided highway; keep separate
            continue;
          }
        }
        if (d < minD) {
          minD = d;
          match = pin;
        }
      }
    }

    if (match) {
      // Idempotency: duplicate event ID already ingested
      if (obs.hazardId && match.seenEventIds && match.seenEventIds.has(obs.hazardId)) {
        return { pin: match, isNew: false, duplicate: true };
      }
      if (obs.hazardId && match.seenEventIds) {
        match.seenEventIds.add(obs.hazardId);
      }

      match.lastCorroboratedAt = now;
      const pinTtl = ttlMsFor(match.classification, this.hazardTtlMs);
      if (pinTtl !== null) match.expiresAt = now + pinTtl;
      if (severity === 'CRITICAL' || (severity === 'HIGH' && match.severity !== 'CRITICAL')) {
        match.severity = severity;
      }

      if (isVoice) {
        match.hasVoice = true;
        match.voicePos = { lat, lng };
      }
      if (isJolt) {
        match.hasJolt = true;
        match.joltPos = { lat, lng };
      }
      if (match.hasVoice && match.hasJolt) {
        const vp = match.voicePos || { lat: match.lat, lng: match.lng };
        const jp = match.joltPos || { lat, lng };
        if (haversineM(vp.lat, vp.lng, jp.lat, jp.lng) <= 50.0 ||
            haversineM(vp.lat, vp.lng, lat, lng) <= 50.0) {
          match.voicePlusJolt = true;
        }
      }

      // Independent rider check: only increment corroboration if reported by a new distinct rider
      const isNewRider = obs.userId && match.contributingRiderIds && !match.contributingRiderIds.has(obs.userId);
      if (isNewRider) {
        match.contributingRiderIds.add(obs.userId);
        match.corroborationCount = (match.corroborationCount || 1) + 1;
        match.confidence = Math.min(1.0, match.confidence + 0.15);
      } else if (!match.contributingRiderIds) {
        match.contributingRiderIds = new Set(obs.userId ? [obs.userId] : []);
        match.corroborationCount = (match.corroborationCount || 1) + 1;
        match.confidence = Math.min(1.0, match.confidence + 0.15);
      }

      return { pin: match, isNew: false, duplicate: false };
    }

    const hazardId = obs.hazardId || `rh_${now}_${Math.floor(Math.random() * 10000)}`;
    const ttlMs = ttlMsFor(classification, this.hazardTtlMs);
    const newPin = {
      hazardId,
      groupId,
      lat: Number(lat.toFixed(6)),
      lng: Number(lng.toFixed(6)),
      heading: Number(heading.toFixed(1)),
      hasHeading,
      severity,
      classification,
      source: isVoice ? 'VOICE' : (obs.source ? String(obs.source).toUpperCase() : 'SENSOR'),
      reporterFirstName,
      hasVoice: isVoice,
      hasJolt: isJolt,
      voicePlusJolt: false,
      voicePos: isVoice ? { lat, lng } : null,
      joltPos: isJolt ? { lat, lng } : null,
      goneVoterIds: new Set(),
      confidence: Number(confidence.toFixed(2)),
      corroborationCount: 1,
      contributingRiderIds: new Set(obs.userId ? [obs.userId] : []),
      seenEventIds: new Set(obs.hazardId ? [obs.hazardId] : []),
      firstDetectedAt: obs.timestamp || now,
      lastCorroboratedAt: now,
      expiresAt: ttlMs === null ? null : now + ttlMs,
      spokenWarning: 'Caution: severe road hazard 300 meters ahead',
    };

    this.pins.set(hazardId, newPin);
    return { pin: newPin, isNew: true, duplicate: false };
  }

  /**
   * Records a rider's "gone" vote within 150 m of an active report; 2 distinct riders remove it for the ride.
   */
  voteGone({ groupId = '', hazardId = '', lat, lng, heading = 0, userId, maxDistM = 150.0, now = Date.now() }) {
    this.prune(now);
    const gid = groupId ? String(groupId) : '';
    const hasCoords = Number.isFinite(Number(lat)) && Number.isFinite(Number(lng));
    const nLat = hasCoords ? Number(lat) : 0;
    const nLng = hasCoords ? Number(lng) : 0;
    const nHeading = Number(heading) || 0;

    let target = null;
    if (hazardId && this.pins.has(hazardId)) {
      const candidate = this.pins.get(hazardId);
      if (!gid || !candidate.groupId || candidate.groupId === gid) {
        if (!hasCoords || haversineM(nLat, nLng, candidate.lat, candidate.lng) <= maxDistM) {
          target = candidate;
        }
      }
    }
    if (!target && hasCoords) {
      let bestD = Infinity;
      for (const pin of this.pins.values()) {
        if (gid && pin.groupId && pin.groupId !== gid) continue;
        const d = haversineM(nLat, nLng, pin.lat, pin.lng);
        if (d > maxDistM) continue;
        if (pin.heading > 0 && nHeading > 0 && angleDiff(pin.heading, nHeading) > this.directionToleranceDeg) continue;
        if (d < bestD) { bestD = d; target = pin; }
      }
    }
    if (!target) return { found: false, removed: false, votes: 0, hazardId: hazardId || '' };
    if (!target.goneVoterIds) target.goneVoterIds = new Set();
    if (userId) target.goneVoterIds.add(userId);
    const votes = target.goneVoterIds.size;
    if (votes >= 2) {
      this.pins.delete(target.hazardId);
      return { found: true, removed: true, votes, hazardId: target.hazardId, pin: target };
    }
    return { found: true, removed: false, votes, hazardId: target.hazardId, pin: target };
  }

  dropGroup(groupId) {
    if (!groupId) return;
    const gid = String(groupId);
    for (const [id, pin] of this.pins.entries()) {
      if (pin.groupId === gid) this.pins.delete(id);
    }
  }

  /**
   * Filters connected riders in a room to identify who should receive the broadcast.
   * Excludes:
   * 1. Riders who already passed the hazard.
   * 2. Riders on the opposite carriageway.
   * 3. Riders farther than 5 km away.
   */
  filterEligibleRecipients(pin, roomRiders) {
    const eligible = [];
    if (!roomRiders || !Array.isArray(roomRiders)) return eligible;

    for (const rider of roomRiders) {
      if (!rider || !Number.isFinite(rider.lat) || !Number.isFinite(rider.lng)) continue;

      const d = haversineM(rider.lat, rider.lng, pin.lat, pin.lng);

      // Distance filter: must be within 5000m and not right on top (< 20m)
      if (d < 20 || d > 5000) continue;

      // Carriageway direction filter: if rider heading and pin heading are available (including 0 deg = due North),
      // rider must be traveling in roughly the same direction (within 60 degrees)
      const riderHasHeading = rider.heading !== undefined && rider.heading !== null && Number.isFinite(Number(rider.heading));
      const pinHasHeading = pin.hasHeading ?? (pin.heading !== undefined && pin.heading !== null && Number.isFinite(Number(pin.heading)));
      if (riderHasHeading && pinHasHeading) {
        const diff = angleDiff(Number(rider.heading), Number(pin.heading));
        if (diff > this.directionToleranceDeg) {
          // Oncoming opposite carriageway; skip
          continue;
        }
      }

      // Bearing check: verify hazard is in front of the rider, not behind
      const bearingToHazard = (Math.atan2(
        Math.sin((pin.lng - rider.lng) * DEG2RAD) * Math.cos(pin.lat * DEG2RAD),
        Math.cos(rider.lat * DEG2RAD) * Math.sin(pin.lat * DEG2RAD) -
          Math.sin(rider.lat * DEG2RAD) * Math.cos(pin.lat * DEG2RAD) * Math.cos((pin.lng - rider.lng) * DEG2RAD)
      ) * 180 / Math.PI + 360) % 360;

      if (riderHasHeading) {
        const bearingDiff = angleDiff(Number(rider.heading), bearingToHazard);
        if (bearingDiff > 85) {
          // Hazard is behind the rider; rider has already passed!
          continue;
        }
      }

      eligible.push({
        userId: rider.userId,
        distanceM: Math.round(d),
      });
    }

    return eligible;
  }

  prune(now = Date.now()) {
    for (const [id, pin] of this.pins.entries()) {
      if (pin.expiresAt !== null && Number.isFinite(pin.expiresAt) && now > pin.expiresAt) {
        this.pins.delete(id);
      }
    }
  }
}

module.exports = {
  RoadHazardRegistry,
  haversineM,
  angleDiff,
  SPOKEN_REPORT_TYPES,
  SENSOR_REPORT_TYPES,
  EXPIRY_MS_BY_TYPE,
  isValidClassification,
  ttlMsFor,
  shouldPersistPermanent,
};
