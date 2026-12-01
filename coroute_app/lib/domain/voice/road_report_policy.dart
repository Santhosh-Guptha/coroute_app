import 'dart:math' as math;

import '../tracking/geo_math.dart';

/// The 10 fixed spoken road report classifications (Phase 1 build 1).
enum SpokenRoadReportType {
  speedBreaker('SPEED_BREAKER', 'Speed breaker', isPermanent: true, ttl: null),
  pothole('POTHOLE', 'Pothole', isPermanent: true, ttl: null),
  gravel('GRAVEL', 'Loose gravel', isPermanent: true, ttl: null),
  oil('OIL', 'Oil spill', isPermanent: false, ttl: Duration(minutes: 120)),
  water('WATER', 'Waterlogging', isPermanent: false, ttl: Duration(minutes: 90)),
  animal('ANIMAL', 'Animals ahead', isPermanent: false, ttl: Duration(minutes: 30)),
  police('POLICE', 'Police check', isPermanent: false, ttl: Duration(minutes: 90)),
  accident('ACCIDENT', 'Accident ahead', isPermanent: false, ttl: Duration(minutes: 60)),
  roadClosed('ROAD_CLOSED', 'Road closed', isPermanent: false, ttl: null),
  brokenVehicle('BROKEN_VEHICLE', 'Stalled vehicle', isPermanent: false, ttl: Duration(minutes: 60));

  final String wireName;
  final String label;
  final bool isPermanent;
  final Duration? ttl;

  const SpokenRoadReportType(
    this.wireName,
    this.label, {
    required this.isPermanent,
    required this.ttl,
  });

  String get twoWordMarkedReply => switch (this) {
        SpokenRoadReportType.speedBreaker => 'Speed breaker marked',
        SpokenRoadReportType.roadClosed => 'Road closed',
        SpokenRoadReportType.brokenVehicle => 'Vehicle marked',
        SpokenRoadReportType.accident => 'Accident marked',
        SpokenRoadReportType.pothole => 'Pothole marked',
        SpokenRoadReportType.gravel => 'Gravel marked',
        SpokenRoadReportType.oil => 'Oil marked',
        SpokenRoadReportType.water => 'Water marked',
        SpokenRoadReportType.animal => 'Animal marked',
        SpokenRoadReportType.police => 'Police marked',
      };

  static SpokenRoadReportType? fromWire(String? raw) {
    final upper = raw?.trim().toUpperCase();
    if (upper == null || upper.isEmpty) return null;
    for (final t in values) {
      if (t.wireName == upper) return t;
    }
    return null;
  }
}

/// Pure policy rules for spoken road reports & voice notes (no Flutter, no I/O).
class RoadReportPolicy {
  RoadReportPolicy._();

  static const double pinLeadMeters = 40.0;
  static const double minTriggerMeters = 150.0;
  static const double triggerHorizonSeconds = 8.0;
  static const double maxLiveReachMeters = 5000.0;
  static const double dedupRadiusMeters = 100.0;
  static const double goneVoteRadiusMeters = 150.0;
  static const double joltCorroborateRadiusMeters = 50.0;
  static const double carriagewayToleranceDeg = 60.0;
  static const double passedBearingDeg = 85.0;

  static const Duration reportCooldown = Duration(seconds: 20);
  static const Duration muteDuration = Duration(minutes: 15);
  static const Duration voiceNoteCooldown = Duration(seconds: 30);
  static const int voiceNoteHourlyCap = 10;
  static const int voiceNoteMaxBytes = 24 * 1024;
  static const Duration voiceNoteMaxDuration = Duration(seconds: 8);
  static const Duration offlineVoiceNoteExpiry = Duration(minutes: 10);

  /// Projects a rider's GPS fix forward along [headingDeg] to compensate for speaking time (~40 m).
  static ({double lat, double lng}) projectAhead({
    required double lat,
    required double lng,
    required double? headingDeg,
    double meters = pinLeadMeters,
  }) {
    if (!lat.isFinite || !lng.isFinite) return (lat: 0.0, lng: 0.0);
    if (headingDeg == null || !headingDeg.isFinite || meters <= 0) {
      return (lat: lat, lng: lng);
    }
    final rad = headingDeg * math.pi / 180.0;
    const earthM = 6371000.0;
    final dLat = (meters * math.cos(rad)) / earthM * (180.0 / math.pi);
    final cosLat = math.max(0.2, math.cos(lat * math.pi / 180.0));
    final dLng = (meters * math.sin(rad)) / (earthM * cosLat) * (180.0 / math.pi);
    return (lat: lat + dLat, lng: lng + dLng);
  }

  /// Smallest angular difference in degrees [0, 180].
  static double angleDiffDeg(double a, double b) {
    final d = ((a - b) % 360.0 + 360.0) % 360.0;
    return d > 180.0 ? 360.0 - d : d;
  }

  /// Distance in metres before the spot when a rider hears it: max(150 m, speed * 8 s).
  static double triggerDistanceM(double speedKmh) {
    final safeKmh = speedKmh.isFinite && speedKmh > 0 ? speedKmh : 0.0;
    final speedMs = safeKmh / 3.6;
    return math.max(minTriggerMeters, speedMs * triggerHorizonSeconds);
  }

  /// True if the rider's heading aligns with the hazard's carriageway within [carriagewayToleranceDeg].
  static bool sameCarriageway({
    required double? riderHeadingDeg,
    required double? spotHeadingDeg,
  }) {
    if (riderHeadingDeg == null || spotHeadingDeg == null) return true;
    if (!riderHeadingDeg.isFinite || !spotHeadingDeg.isFinite) return true;
    return angleDiffDeg(riderHeadingDeg, spotHeadingDeg) <= carriagewayToleranceDeg;
  }

  /// True when the rider has already passed the spot along their direction of travel.
  static bool hasPassedSpot({
    required double riderLat,
    required double riderLng,
    required double? riderHeadingDeg,
    required double spotLat,
    required double spotLng,
    double? riderAlongM,
    double? spotAlongM,
  }) {
    if (riderAlongM != null && spotAlongM != null && riderAlongM.isFinite && spotAlongM.isFinite) {
      return riderAlongM > spotAlongM + 10.0;
    }
    if (riderHeadingDeg == null || !riderHeadingDeg.isFinite) return false;
    final distM = GeoMath.haversine(riderLat, riderLng, spotLat, spotLng);
    if (distM < 15.0) return false;
    final dLng = (spotLng - riderLng) * math.pi / 180.0;
    final lat1 = riderLat * math.pi / 180.0;
    final lat2 = spotLat * math.pi / 180.0;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    final bearing = (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
    return angleDiffDeg(riderHeadingDeg, bearing) > passedBearingDeg;
  }

  /// Full receiver-side gate for announcing an incoming or live road report on approach.
  static bool shouldAnnounce({
    required String reportId,
    required Set<String> announcedIds,
    required bool isOwnReport,
    required int nowMs,
    required int? mutedUntilMs,
    required int? expiresAtMs,
    required double riderLat,
    required double riderLng,
    required double riderSpeedKmh,
    required double? riderHeadingDeg,
    required double spotLat,
    required double spotLng,
    double? spotHeadingDeg,
    double? riderAlongM,
    double? spotAlongM,
  }) {
    if (reportId.isEmpty || isOwnReport) return false;
    if (announcedIds.contains(reportId)) return false;
    if (mutedUntilMs != null && nowMs < mutedUntilMs) return false;
    if (expiresAtMs != null && expiresAtMs > 0 && nowMs > expiresAtMs) return false;
    if (!sameCarriageway(riderHeadingDeg: riderHeadingDeg, spotHeadingDeg: spotHeadingDeg)) return false;
    if (hasPassedSpot(
      riderLat: riderLat,
      riderLng: riderLng,
      riderHeadingDeg: riderHeadingDeg,
      spotLat: spotLat,
      spotLng: spotLng,
      riderAlongM: riderAlongM,
      spotAlongM: spotAlongM,
    )) {
      return false;
    }
    final d = GeoMath.haversine(riderLat, riderLng, spotLat, spotLng);
    if (!d.isFinite || d < 10.0) return false;
    return d <= triggerDistanceM(riderSpeedKmh);
  }

  /// Rounds approach distance to clean spoken metres (e.g., 150, 200, 250 m).
  static int roundedMeters(double distanceM) {
    if (!distanceM.isFinite || distanceM <= 0) return 150;
    final step = (distanceM / 50.0).round() * 50;
    return step.clamp(50, 5000);
  }

  /// Spoken alert line: "Speed breaker in 200 metres, from Ravi."
  static String spokenAnnouncement({
    required SpokenRoadReportType type,
    required double distanceM,
    String? reporterFirstName,
  }) {
    final m = roundedMeters(distanceM);
    final who = (reporterFirstName ?? '').trim();
    if (who.isEmpty) return '${type.label} in $m metres.';
    return '${type.label} in $m metres, from $who.';
  }

  /// Compact badge/card texts matching ReportHeard.dc.html.
  static ({String distanceBadge, String title, String subtitle}) compactCardText({
    required SpokenRoadReportType type,
    required double distanceM,
    String? reporterFirstName,
  }) {
    final m = roundedMeters(distanceM);
    final who = (reporterFirstName ?? '').trim();
    return (
      distanceBadge: '$m m',
      title: type.label,
      subtitle: who.isEmpty ? 'Road report' : 'from $who',
    );
  }

  /// True when a report can be permanently stored for future rides.
  static bool canSavePermanent({
    required SpokenRoadReportType type,
    required int distinctRiderCount,
    required bool hasJoltWithin50m,
  }) {
    if (!type.isPermanent) return false;
    return distinctRiderCount >= 2 || hasJoltWithin50m;
  }

  /// True when two riders within 150 m voted "gone".
  static bool isGoneByVotes(int distinctGoneVotes) => distinctGoneVotes >= 2;

  /// Checks whether a voice note may be sent right now (1/30 s, 10/hr). Returns null if allowed, else error reason.
  static String? voiceNoteRateError({
    required List<int> recentSentAtMs,
    required int nowMs,
  }) {
    final hourAgo = nowMs - 3600 * 1000;
    final inHour = recentSentAtMs.where((t) => t >= hourAgo && t <= nowMs).toList()..sort();
    if (inHour.isNotEmpty && nowMs - inHour.last < voiceNoteCooldown.inMilliseconds) {
      return 'Too soon';
    }
    if (inHour.length >= voiceNoteHourlyCap) {
      return 'Hourly limit reached';
    }
    return null;
  }
}
