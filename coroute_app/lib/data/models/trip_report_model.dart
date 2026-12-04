/// The trip report built by the gateway when a trip ends (convoys.report).
/// Holds statistics only, no coordinates.
class TripReportModel {
  final String name;
  final int startedAt;
  final int endedAt;
  final int durationMs;
  final int memberCount;
  final double distanceM;
  final int plannedStops;
  final int visitedStops;
  final int sos;
  final int arrived;
  final int speedLimitKmh;
  final int overspeedCount;

  /// v3.63: road hazards logged on the ride; null for a report made before the gateway counted them.
  final int? hazards;
  final List<MemberReport> members;

  /// v3.57.5: every SOS of the ride with who (first name), when and how it was closed (report version 2).
  final List<SosRecapItem> sosAlerts;

  /// v3.57.5: report version (1: before the destination-from-track, SOS recap and partly-recorded flags).
  final int version;
  final String rideKind;
  final int tripDay;

  const TripReportModel({
    required this.name,
    required this.startedAt,
    required this.endedAt,
    required this.durationMs,
    required this.memberCount,
    required this.distanceM,
    required this.plannedStops,
    required this.visitedStops,
    required this.sos,
    required this.arrived,
    this.speedLimitKmh = 0,
    this.overspeedCount = 0,
    this.hazards,
    required this.members,
    this.sosAlerts = const [],
    this.version = 1,
    this.rideKind = 'together',
    this.tripDay = 1,
  });

  /// "5 SOS alerts: 4 false alarms, 1 resolved" (empty when there was none).
  String get sosRecapLine => SosRecapItem.recapLine(sosAlerts, total: sos);

  static int _i(dynamic v) => v is num ? v.toInt() : 0;
  static double _d(dynamic v) => v is num ? v.toDouble() : 0;

  factory TripReportModel.fromJson(Map<String, dynamic> j) {
    final g = j['group'] is Map ? Map<String, dynamic>.from(j['group'] as Map) : const <String, dynamic>{};
    final ms = (j['members'] as List? ?? const []).whereType<Map>().map((m) => MemberReport.fromJson(Map<String, dynamic>.from(m))).toList();
    return TripReportModel(
      name: g['name']?.toString() ?? '',
      startedAt: _i(g['startedAt']),
      endedAt: _i(g['endedAt']),
      durationMs: _i(g['durationMs']),
      memberCount: _i(g['members']),
      distanceM: _d(g['distanceM']),
      plannedStops: _i(g['plannedStops']),
      visitedStops: _i(g['visitedStops']),
      sos: _i(g['sos']),
      arrived: _i(g['arrived']),
      speedLimitKmh: _i(g['speedLimitKmh']),
      overspeedCount: _i(g['overspeedCount']),
      hazards: g['hazards'] is num ? (g['hazards'] as num).toInt() : null,
      members: ms,
      sosAlerts: (g['sosAlerts'] as List? ?? const []).whereType<Map>().map((m) => SosRecapItem.fromJson(Map<String, dynamic>.from(m))).toList(),
      version: j['version'] is num ? (j['version'] as num).toInt() : 1,
      rideKind: g['rideKind']?.toString() ?? 'together',
      tripDay: _i(g['tripDay']) > 0 ? _i(g['tripDay']) : 1,
    );
  }
}

class MemberReport {
  final String userId;
  final String name;
  final String role;
  final String vehicleType;
  final bool trackAvailable;
  final int durationMs;
  final double distanceM;
  final double? riddenDistanceM;
  final double? pillionDistanceM;
  final int movingMs;
  final int restMs;
  final int stops;
  final int longestStopMs;
  final double avgMovingKmh;
  final double maxKmh;
  final int separatedMs;
  final int offRouteMs;
  final int offlineMs;
  final int sos;
  final int overspeedCount;
  final int overspeedMs;
  final double overspeedMaxKmh;
  final bool reachedDestination;

  /// v3.57.5: how arrival was known: 'timeline' (live), 'live' (arrivals list), 'track', 'ended_near'; '' none.
  final String reachedVia;

  /// v3.57.5: part of this rider's route was not recorded (signal gaps / phone stopped tracking): the average
  /// speed is not a fact then. From the gateway (report version 2), or worked out here for older reports.
  final bool partlyRecorded;

  /// When this rider's recorded route begins and ends, and the place names there.
  final int firstFixAt;
  final int lastFixAt;
  final String startPlace;
  final String endPlace;

  /// When the rider joined, for riders without an uploaded route.
  final int joinedAt;

  /// v3.62 climb: metres this rider climbed (from the uploaded track's GPS heights, or the phone's own number), null
  /// when not known.
  final double? climbM;

  const MemberReport({
    required this.userId,
    required this.name,
    this.role = 'PACK',
    this.vehicleType = '',
    this.trackAvailable = false,
    this.durationMs = 0,
    this.distanceM = 0,
    this.riddenDistanceM,
    this.pillionDistanceM,
    this.movingMs = 0,
    this.restMs = 0,
    this.stops = 0,
    this.longestStopMs = 0,
    this.avgMovingKmh = 0,
    this.maxKmh = 0,
    this.separatedMs = 0,
    this.offRouteMs = 0,
    this.offlineMs = 0,
    this.sos = 0,
    this.overspeedCount = 0,
    this.overspeedMs = 0,
    this.overspeedMaxKmh = 0,
    this.reachedDestination = false,
    this.reachedVia = '',
    this.partlyRecorded = false,
    this.firstFixAt = 0,
    this.lastFixAt = 0,
    this.startPlace = '',
    this.endPlace = '',
    this.joinedAt = 0,
    this.climbM,
  });

  factory MemberReport.fromJson(Map<String, dynamic> j) {
    int i(String k) => j[k] is num ? (j[k] as num).toInt() : 0;
    double d(String k) => j[k] is num ? (j[k] as num).toDouble() : 0;
    return MemberReport(
      userId: j['userId']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      role: j['role']?.toString() ?? 'PACK',
      vehicleType: j['vehicleType']?.toString() ?? '',
      trackAvailable: j['trackAvailable'] == true,
      durationMs: i('durationMs'),
      distanceM: d('distanceM'),
      riddenDistanceM: j['riddenDistanceM'] is num ? (j['riddenDistanceM'] as num).toDouble() : null,
      pillionDistanceM: j['pillionDistanceM'] is num ? (j['pillionDistanceM'] as num).toDouble() : null,
      movingMs: i('movingMs'),
      restMs: i('restMs'),
      stops: i('stops'),
      longestStopMs: i('longestStopMs'),
      avgMovingKmh: d('avgMovingKmh'),
      maxKmh: d('maxKmh'),
      separatedMs: i('separatedMs'),
      offRouteMs: i('offRouteMs'),
      offlineMs: i('offlineMs'),
      sos: i('sos'),
      overspeedCount: i('overspeedCount'),
      overspeedMs: i('overspeedMs'),
      overspeedMaxKmh: d('overspeedMaxKmh'),
      reachedDestination: j['reachedDestination'] == true,
      reachedVia: j['reachedVia']?.toString() ?? '',
      partlyRecorded: j['partlyRecorded'] == true ||
          (j['partlyRecorded'] == null &&
              RouteRecording.partly(distanceM: d('distanceM'), gapDistanceM: d('gapDistanceM'), movingMs: i('movingMs'), gapMs: i('gapMs'), durationMs: i('durationMs'))),
      firstFixAt: i('firstFixAt'),
      lastFixAt: i('lastFixAt'),
      startPlace: j['startPlace']?.toString() ?? '',
      endPlace: j['endPlace']?.toString() ?? '',
      joinedAt: i('joinedAt'),
      climbM: j['climbM'] is num && (j['climbM'] as num) >= 0 ? (j['climbM'] as num).toDouble() : null,
    );
  }
}


/// v3.57.5: one SOS of the ride for the safety recap. First name only; no position or medical data.
class SosRecapItem {
  final String firstName;
  final String userId;
  final String kind;
  final bool auto;
  final int raisedAt;
  final int closedAt;

  /// 'false_alarm', 'cancelled', 'resolved', 'system', 'ride_ended', 'expired' or 'open'.
  final String closedHow;

  const SosRecapItem({required this.firstName, this.userId = '', this.kind = 'SOS', this.auto = false, this.raisedAt = 0, this.closedAt = 0, this.closedHow = 'resolved'});

  factory SosRecapItem.fromJson(Map<String, dynamic> j) => SosRecapItem(
        firstName: j['firstName']?.toString() ?? 'Rider',
        userId: j['userId']?.toString() ?? '',
        kind: j['kind']?.toString() ?? 'SOS',
        auto: j['auto'] == true,
        raisedAt: j['raisedAt'] is num ? (j['raisedAt'] as num).toInt() : 0,
        closedAt: j['closedAt'] is num ? (j['closedAt'] as num).toInt() : 0,
        closedHow: j['closedHow']?.toString() ?? 'resolved',
      );

  /// Plain words for one outcome.
  String get outcome => switch (closedHow) {
        'false_alarm' => 'false alarm',
        'cancelled' => 'cancelled',
        'system' => 'closed by CoRoute',
        'ride_ended' => 'closed when the ride ended',
        'expired' => 'expired',
        'open' => 'still open',
        _ => 'resolved',
      };

  /// "5 SOS alerts: 4 false alarms, 1 resolved". Falls back to "5 SOS alerts" for a report without details.
  static String recapLine(List<SosRecapItem> items, {int total = 0}) {
    final n = items.isNotEmpty ? items.length : total;
    if (n <= 0) return '';
    final head = n == 1 ? '1 SOS alert' : '$n SOS alerts';
    if (items.isEmpty) return head;
    const order = ['false_alarm', 'cancelled', 'resolved', 'system', 'ride_ended', 'expired', 'open'];
    const one = {'false_alarm': 'false alarm', 'cancelled': 'cancelled', 'resolved': 'resolved', 'system': 'closed by CoRoute', 'ride_ended': 'closed at ride end', 'expired': 'expired', 'open': 'still open'};
    const many = {'false_alarm': 'false alarms', 'cancelled': 'cancelled', 'resolved': 'resolved', 'system': 'closed by CoRoute', 'ride_ended': 'closed at ride end', 'expired': 'expired', 'open': 'still open'};
    final parts = <String>[];
    for (final k in order) {
      final c = items.where((i) => i.closedHow == k).length;
      if (c > 0) parts.add('$c ${c == 1 ? one[k] : many[k]}');
    }
    return parts.isEmpty ? head : '$head: ${parts.join(', ')}';
  }
}

/// v3.57.5: the same "route partly not recorded" rule as the gateway (src/report.js partlyRecorded), for
/// reports made before the gateway sent the flag.
class RouteRecording {
  static bool partly({double distanceM = 0, double gapDistanceM = 0, int movingMs = 0, int gapMs = 0, int durationMs = 0}) {
    if (gapDistanceM > (distanceM * 0.1 > 5000 ? distanceM * 0.1 : 5000)) return true;
    final gapLimit = durationMs * 0.2 > 15 * 60000 ? durationMs * 0.2 : 15 * 60000;
    if (gapMs > gapLimit) return true;
    if (movingMs > 0 && distanceM > 50000 && (distanceM / 1000) / (movingMs / 3600000) > 85) return true;
    return false;
  }
}
