// Phase 2 Ride Together (`docs/NEXT_AGENT_PROMPT_ride_together.md` + `docs/design/ride_together/`).
// Pure Dart: composes GroupSpread, StretchMonitor, FallingBehindPredictor, RegroupPointPicker,
// ArrivalBoard, OffRouteGroupMonitor, GroupFuelConsensus & GeoMath without duplicating logic.
library;

import 'dart:collection';
import 'dart:math' as math;

import '../../data/models/convoy_model.dart';
import '../fuel/group_fuel_consensus.dart';
import '../intel/falling_behind.dart';
import '../places/place_poi.dart';
import '../places/poi_category.dart';
import '../tracking/geo_math.dart';
import 'arrival_board.dart';
import 'bike_markers.dart';
import 'group_safety_rider.dart';
import 'group_stretch.dart';
import 'regroup_point.dart';

class TrailFix {
  const TrailFix(this.lat, this.lng, this.tsMs);
  final double lat;
  final double lng;
  final int tsMs;
}

class FollowTurnCue {
  const FollowTurnCue({
    required this.leadFirstName,
    required this.direction,
    required this.distanceM,
  });

  final String leadFirstName;
  final String direction; // 'left' | 'right'

  final double distanceM;

  String get title => '$leadFirstName turned $direction';
  String get detail => 'In ${distanceM.round()} m';
}

/// Simplifies and keeps the Lead's last 5 km trail (>= 30 m point spacing).
/// Computes turn cues 300 m ahead and detects missed turns (> 60 m for 10 s).
class LeadTrailTracker {
  static const double maxTrailLengthM = 5000.0;
  static const double minStepM = 30.0;
  static const double turnLookAheadM = 300.0;
  static const double turnMinAngleDeg = 40.0;
  static const double offTrailThresholdM = 60.0;
  static const int missedTurnHoldMs = 10000;

  final ListQueue<TrailFix> _fixes = ListQueue<TrailFix>();
  int? _offTrailSinceMs;

  List<(double, double)> get line => [for (final f in _fixes) (f.lat, f.lng)];
  int get pointCount => _fixes.length;

  void clear() {
    _fixes.clear();
    _offTrailSinceMs = null;
  }

  /// Clears only the off-trail hold timer (e.g., when switching to/from own route).
  void resetMissedTurnHold() {
    _offTrailSinceMs = null;
  }

  void addLeadFix(double lat, double lng, int tsMs) {
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) return;
    if (_fixes.isNotEmpty) {
      final last = _fixes.last;
      if (GeoMath.haversine(last.lat, last.lng, lat, lng) < minStepM) return;
    }
    _fixes.addLast(TrailFix(lat, lng, tsMs));
    _trimToMaxLength();
  }

  void seedFromPolylinePoints(List<(double, double)> points, int tsMs) {
    for (final p in points) {
      addLeadFix(p.$1, p.$2, tsMs);
    }
  }

  void _trimToMaxLength() {
    while (_fixes.length > 2) {
      double total = 0;
      TrailFix? prev;
      for (final f in _fixes) {
        if (prev != null) total += GeoMath.haversine(prev.lat, prev.lng, f.lat, f.lng);
        prev = f;
      }
      if (total <= maxTrailLengthM) break;
      _fixes.removeFirst();
    }
  }

  /// Next significant Lead bend within 300 m ahead of follower position.
  FollowTurnCue? nextTurnCue({
    required double myLat,
    required double myLng,
    required String leadName,
  }) {
    final pts = line;
    if (pts.length < 3) return null;
    final me = GeoMath.alongRoute(myLat, myLng, pts);
    if (me == null) return null;

    var acc = 0.0;
    for (var i = 1; i < pts.length - 1; i++) {
      final segLen = GeoMath.haversine(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
      acc += segLen;
      final ahead = acc - me.along;
      if (ahead < 20 || ahead > turnLookAheadM) continue;
      final bIn = GeoMath.bearing(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
      final bOut = GeoMath.bearing(pts[i].$1, pts[i].$2, pts[i + 1].$1, pts[i + 1].$2);
      var signed = bOut - bIn;
      while (signed > 180) {
        signed -= 360;
      }
      while (signed < -180) {
        signed += 360;
      }
      if (signed.abs() >= turnMinAngleDeg) {
        final first = _firstName(leadName);
        return FollowTurnCue(
          leadFirstName: first,
          direction: signed < 0 ? 'left' : 'right',
          distanceM: ahead,
        );
      }
    }
    return null;
  }

  /// Evaluates whether the follower drifted > 60 m off the Lead's trail for >= 10 s.
  MissedTurnState? checkMissedTurn({
    required double myLat,
    required double myLng,
    required double myHeadingDeg,
    required String leadName,
    required int nowMs,
  }) {
    final pts = line;
    if (pts.length < 2) return null;
    final proj = GeoMath.alongRoute(myLat, myLng, pts);
    if (proj == null) return null;
    if (proj.offRoute <= offTrailThresholdM) {
      _offTrailSinceMs = null;
      return null;
    }
    final since = _offTrailSinceMs ??= nowMs;
    if (nowMs - since < missedTurnHoldMs) return null;

    // Find nearest point on Lead trail slightly ahead (or closest point)
    var bestIdx = 0;
    var bestDist = double.infinity;
    var acc = 0.0;
    for (var i = 0; i < pts.length; i++) {
      if (i > 0) acc += GeoMath.haversine(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
      if (acc + 40 < proj.along) continue;
      final d = GeoMath.haversine(myLat, myLng, pts[i].$1, pts[i].$2);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    final target = pts[bestIdx];
    final targetBearing = GeoMath.bearing(myLat, myLng, target.$1, target.$2);
    var rel = targetBearing - myHeadingDeg;
    while (rel > 180) {
      rel -= 360;
    }
    while (rel < -180) {
      rel += 360;
    }
    return MissedTurnState(
      leadFirstName: _firstName(leadName),
      turnDirection: rel < 0 ? 'left' : 'right',
      rejoinLat: target.$1,
      rejoinLng: target.$2,
      offTrailM: proj.offRoute,
    );
  }
}

class MissedTurnState {
  const MissedTurnState({
    required this.leadFirstName,
    required this.turnDirection,
    required this.rejoinLat,
    required this.rejoinLng,
    required this.offTrailM,
  });

  final String leadFirstName;
  final String turnDirection;
  final double rejoinLat;
  final double rejoinLng;
  final double offTrailM;

  String get title => '$leadFirstName went $turnDirection';
  String get subtitle => 'Return to Lead trail · ${ArrivalBoard.distanceLabel(offTrailM)}';
}

class ActiveMeetPoint {
  const ActiveMeetPoint({
    required this.meetId,
    required this.lat,
    required this.lng,
    required this.placeName,
    required this.category,
    required this.fallbackWait,
    required this.setByUserId,
    required this.setByName,
    required this.tsMs,
  });

  final String meetId;
  final double lat;
  final double lng;
  final String placeName;
  final String category; // FUEL, FOOD, REST, PARKING, JUNCTION, LAYBY, LEAD_WAIT
  final bool fallbackWait;
  final String setByUserId;
  final String setByName;
  final int tsMs;

  factory ActiveMeetPoint.fromJson(Map<String, dynamic> j) => ActiveMeetPoint(
        meetId: j['meetId']?.toString() ?? '',
        lat: (j['lat'] as num?)?.toDouble() ?? 0.0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0.0,
        placeName: j['placeName']?.toString() ?? 'Lead will wait ahead',
        category: j['category']?.toString() ?? 'PARKING',
        fallbackWait: j['fallbackWait'] == true,
        setByUserId: j['setBy']?.toString() ?? '',
        setByName: j['setByName']?.toString() ?? 'Lead',
        tsMs: (j['ts'] as num?)?.toInt() ?? 0,
      );
}

class MeetPointSnapCandidate {
  const MeetPointSnapCandidate({
    required this.lat,
    required this.lng,
    required this.placeName,
    required this.category,
    required this.fallbackWait,
    required this.snappedDistanceM,
  });

  final double lat;
  final double lng;
  final String placeName;
  final String category;
  final bool fallbackWait;
  final double snappedDistanceM;
}

/// Snaps a pinned coordinate within 300 m to the safest nearby Fuel / Food / Rest place.
/// When none exists within 300 m, falls back cleanly to `"Lead will wait ahead"`.
class MeetPointSnapper {
  MeetPointSnapper._();

  static const double snapRadiusM = 300.0;

  static int? _categoryPriority(PoiCategory c) => switch (c) {
        PoiCategory.fuel || PoiCategory.ev => 0,
        PoiCategory.food => 1,
        PoiCategory.toilet || PoiCategory.stay || PoiCategory.viewpoint => 2,
        _ => null,
      };

  static String _wireCategory(PoiCategory c) => switch (c) {
        PoiCategory.fuel || PoiCategory.ev => 'FUEL',
        PoiCategory.food => 'FOOD',
        PoiCategory.stay => 'REST',
        PoiCategory.toilet || PoiCategory.viewpoint => 'PARKING',
        _ => 'PARKING',
      };

  static MeetPointSnapCandidate snap({
    required double lat,
    required double lng,
    required Iterable<PlacePoi> nearbyPlaces,
  }) {
    PlacePoi? best;
    int bestRank = 99;
    double bestDist = double.infinity;

    for (final p in nearbyPlaces) {
      final rank = _categoryPriority(p.category);
      if (rank == null) continue;
      final d = GeoMath.haversine(lat, lng, p.lat, p.lng);
      if (d > snapRadiusM) continue;
      if (rank < bestRank || (rank == bestRank && d < bestDist)) {
        best = p;
        bestRank = rank;
        bestDist = d;
      }
    }

    if (best != null) {
      return MeetPointSnapCandidate(
        lat: best.lat,
        lng: best.lng,
        placeName: best.displayName,
        category: _wireCategory(best.category),
        fallbackWait: false,
        snappedDistanceM: bestDist,
      );
    }

    return MeetPointSnapCandidate(
      lat: lat,
      lng: lng,
      placeName: fallbackLabel,
      category: 'LEAD_WAIT',
      fallbackWait: true,
      snappedDistanceM: 0,
    );
  }

  static const String fallbackLabel = 'Lead will wait ahead';

  /// True if any rider other than self is still on the way (`ArrivalState.riding`).
  static bool hasEnRouteRiders(List<ArrivalRow> rows) => rows.any((r) => !r.isMe && r.state == ArrivalState.riding);
}

class SplitMeetSuggestion {
  const SplitMeetSuggestion({
    required this.lat,
    required this.lng,
    required this.placeName,
    required this.category,
  });

  final double lat;
  final double lng;
  final String placeName;
  final String category;
}

/// Detects when the convoy splits into separate off-route branches (> 400 m apart off plan)
/// and picks one shared reachable meeting stop ahead.
class GroupSplitDetector {
  GroupSplitDetector._();

  static const double branchSeparationM = 400.0;

  static SplitMeetSuggestion? detect({
    required List<GroupSafetyRider> riders,
    required List<(double, double)> route,
    required Iterable<PlacePoi> places,
    required int nowMs,
  }) {
    if (route.length < 2 || riders.length < 3) return null;
    final offPlan = <GroupSafetyRider>[];
    final onPlanAlong = <double>[];

    for (final r in riders) {
      if (!r.isFresh(nowMs) || !r.hasPosition) continue;
      final a = GeoMath.alongRoute(r.lat, r.lng, route);
      if (a == null) continue;
      if (a.offRoute > branchSeparationM) {
        offPlan.add(r);
      } else {
        onPlanAlong.add(a.along);
      }
    }
    if (offPlan.isEmpty || onPlanAlong.isEmpty) return null;

    final maxAlong = onPlanAlong.reduce(math.max);
    final minAlong = onPlanAlong.reduce(math.min);
    final picked = RegroupPointPicker.pick(
      route: route,
      places: places,
      lastAlongM: minAlong,
      leadAlongM: maxAlong,
    );
    if (picked != null) {
      return SplitMeetSuggestion(
        lat: picked.lat,
        lng: picked.lng,
        placeName: picked.name,
        category: picked.category.name.toUpperCase(),
      );
    }
    return null;
  }
}

class SpreadMemberGap {
  const SpreadMemberGap({
    required this.userId,
    required this.firstName,
    required this.isLead,
    required this.gapLabel,
  });

  final String userId;
  final String firstName;
  final bool isLead;
  final String gapLabel; // zero speeds ever! Only distances e.g. 'Lead', '420 m behind'
}

class GroupSpreadSummary {
  const GroupSpreadSummary({
    required this.spreadM,
    required this.isStretched,
    required this.members,
  });

  final double spreadM;
  final bool isStretched;
  final List<SpreadMemberGap> members;

  String get spreadLabel => ArrivalBoard.distanceLabel(spreadM);
}

class LeadBehindNotice {
  const LeadBehindNotice({
    required this.riderUserId,
    required this.riderFirstName,
    required this.gapM,
  });

  final String riderUserId;
  final String riderFirstName;
  final double gapM;

  String get title => '$riderFirstName falling behind';
  String get subtitle => 'Gap ${ArrivalBoard.distanceLabel(gapM)} · set a meet ahead?';
}

class RearCalmNotice {
  const RearCalmNotice({this.meetPlaceName});

  final String? meetPlaceName;

  String get title => 'No rush';
  String get subtitle => meetPlaceName != null && meetPlaceName!.trim().isNotEmpty
      ? 'Next meet: ${meetPlaceName!.trim()}'
      : 'Group knows where you are';
}

/// Evaluates group spread & calm pace without ever showing speeds or hurry prompts.
class CalmPaceAdvisor {
  static GroupSpreadSummary? summarizeSpread({
    required ConvoyModel convoy,
    required List<(double, double)> route,
    required double stretchThresholdM,
    required int nowMs,
  }) {
    final safetyRiders = [
      for (final r in BikeMarkerPlan.countedOncePerBike(convoy.riders))
        GroupSafetyRider(
          userId: r.userId,
          name: r.name,
          lat: r.lat,
          lng: r.lng,
          speedKmh: r.speedKmh,
          lastSeenMs: r.lastSeenEpochMs,
          statusReason: r.statusReason,
        ),
    ];
    final spread = GroupSpread.compute(safetyRiders, route, nowMs);
    if (spread == null || spread.alongM.length < 2) return null;

    final leadId = convoy.ridingLeadId ?? convoy.createdByUserId;
    final entries = spread.alongM.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final frontAlong = entries.first.value;

    final gaps = <SpreadMemberGap>[
      for (final e in entries)
        SpreadMemberGap(
          userId: e.key,
          firstName: _firstName(convoy.riders[e.key]?.name ?? 'Rider'),
          isLead: e.key == leadId || convoy.riders[e.key]?.role == 'LEAD',
          gapLabel: e.key == entries.first.key
              ? 'Lead'
              : '${ArrivalBoard.distanceLabel(math.max(0.0, frontAlong - e.value))} behind',
        ),
    ];

    return GroupSpreadSummary(
      spreadM: spread.spreadM,
      isStretched: spread.spreadM > stretchThresholdM,
      members: gaps,
    );
  }

  static ({LeadBehindNotice? forLead, RearCalmNotice? forRear}) evaluatePace({
    required ConvoyModel convoy,
    required List<(double, double)> route,
    required FallingBehindPredictor predictor,
    required String myUserId,
    required bool isLead,
    required double mySpeedKmh,
    required int? roadSpeedLimitKmh,
    required int nowMs,
    String? activeMeetPlaceName,
  }) {
    // Hard safety rule: NEVER show pace cards when rider is already at/above the speed limit.
    if (roadSpeedLimitKmh != null && roadSpeedLimitKmh > 0 && mySpeedKmh > roadSpeedLimitKmh) {
      return (forLead: null, forRear: null);
    }

    final along = <String, double>{};
    final speeds = <String, double>{};
    final names = <String, String>{};
    for (final r in convoy.riders.values) {
      final hasPos = r.lat.isFinite && r.lng.isFinite && (r.lat != 0 || r.lng != 0);
      if (route.length >= 2 && hasPos) {
        final a = GeoMath.alongRoute(r.lat, r.lng, route);
        if (a != null && a.offRoute <= GroupSpread.onRouteM) {
          along[r.userId] = a.along;
          speeds[r.userId] = r.speedKmh;
          names[r.userId] = r.name;
        }
      }
    }
    if (along.length < 2) return (forLead: null, forRear: null);

    final fb = predictor.update(
      nowMs: nowMs,
      along: along,
      speedKmh: speeds,
      names: names,
      selfId: isLead ? myUserId : null,
    );
    if (fb == null) return (forLead: null, forRear: null);

    if (isLead) {
      return (
        forLead: LeadBehindNotice(
          riderUserId: fb.userId,
          riderFirstName: _firstName(fb.name),
          gapM: fb.gapM,
        ),
        forRear: null,
      );
    }
    if (fb.userId == myUserId) {
      return (
        forLead: null,
        forRear: RearCalmNotice(meetPlaceName: activeMeetPlaceName),
      );
    }
    return (forLead: null, forRear: null);
  }
}

class RoadAheadIssue {
  const RoadAheadIssue({
    required this.headline,
    required this.distanceM,
    this.secondaryLine,
  });

  final String headline;
  final double distanceM;
  final String? secondaryLine;
}

class RoadAheadSummaryCardData {
  const RoadAheadSummaryCardData({
    required this.title,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
}

/// Picks a single concise Road Ahead summary (nearest issue + optional `"then ..."`).
class RoadAheadPicker {
  RoadAheadPicker._();

  static RoadAheadSummaryCardData? summarize(List<RoadAheadIssue> issues) {
    if (issues.isEmpty) return null;
    final sorted = [...issues]..sort((a, b) => a.distanceM.compareTo(b.distanceM));
    final first = sorted.first;
    final second = sorted.length > 1 ? sorted[1] : null;
    return RoadAheadSummaryCardData(
      title: '${first.headline} · ${ArrivalBoard.distanceLabel(first.distanceM)}',
      subtitle: second != null
          ? 'then ${second.headline} · ${ArrivalBoard.distanceLabel(second.distanceM)}'
          : first.secondaryLine,
    );
  }
}

/// Fuel stop card preserving strict privacy:
/// - Lead sees who is low and their remaining km.
/// - All other riders see ONLY the recommended group stop and "Whole group stops" — NEVER who is low.
class GroupFuelStopCardData {
  const GroupFuelStopCardData({
    required this.isForLead,
    required this.title,
    required this.subtitle,
    required this.stationName,
    this.stationLat,
    this.stationLng,
    this.distanceKm,
  });

  final bool isForLead;
  final String title;
  final String subtitle;
  final String stationName;
  final double? stationLat;
  final double? stationLng;
  final double? distanceKm;

  static GroupFuelStopCardData? fromConsensus({
    required GroupFuelConsensus? consensus,
    required bool isLead,
  }) {
    if (consensus == null || !consensus.alertLead || consensus.recommendedStation == null) return null;
    final st = consensus.recommendedStation!;
    final distKm = consensus.distanceToStationKm;
    final distLabel = distKm != null ? ' · ${distKm.toStringAsFixed(1)} km' : '';
    if (isLead) {
      final first = _firstName(consensus.bottleneckRiderName);
      return GroupFuelStopCardData(
        isForLead: true,
        title: '$first has ${consensus.lowestRangeKm.round()} km left',
        subtitle: 'Stop at ${st.name}$distLabel',
        stationName: st.name,
        stationLat: st.lat,
        stationLng: st.lng,
        distanceKm: distKm,
      );
    }
    return GroupFuelStopCardData(
      isForLead: false,
      title: 'Fuel stop: ${st.name}$distLabel',
      subtitle: 'Whole group stops',
      stationName: st.name,
      stationLat: st.lat,
      stationLng: st.lng,
      distanceKm: distKm,
    );
  }
}

enum RideTogetherCardKind {
  missedTurn,
  meetPoint,
  split,
  fuelStop,
  leadBehind,
  rearCalm,
  followTurn,
  roadAhead,
}

class RideTogetherActiveCard {
  const RideTogetherActiveCard._({
    required this.kind,
    this.missedTurn,
    this.meetPoint,
    this.split,
    this.fuelStop,
    this.leadBehind,
    this.rearCalm,
    this.followTurn,
    this.roadAhead,
    this.arrivalRows = const [],
  });

  final RideTogetherCardKind kind;
  final MissedTurnState? missedTurn;
  final ActiveMeetPoint? meetPoint;
  final SplitMeetSuggestion? split;
  final GroupFuelStopCardData? fuelStop;
  final LeadBehindNotice? leadBehind;
  final RearCalmNotice? rearCalm;
  final FollowTurnCue? followTurn;
  final RoadAheadSummaryCardData? roadAhead;
  final List<ArrivalRow> arrivalRows;

  const RideTogetherActiveCard.missedTurn(MissedTurnState s)
      : this._(kind: RideTogetherCardKind.missedTurn, missedTurn: s);

  const RideTogetherActiveCard.meetPoint(ActiveMeetPoint m, List<ArrivalRow> rows)
      : this._(kind: RideTogetherCardKind.meetPoint, meetPoint: m, arrivalRows: rows);

  const RideTogetherActiveCard.split(SplitMeetSuggestion s)
      : this._(kind: RideTogetherCardKind.split, split: s);

  const RideTogetherActiveCard.fuelStop(GroupFuelStopCardData f)
      : this._(kind: RideTogetherCardKind.fuelStop, fuelStop: f);

  const RideTogetherActiveCard.leadBehind(LeadBehindNotice n)
      : this._(kind: RideTogetherCardKind.leadBehind, leadBehind: n);

  const RideTogetherActiveCard.rearCalm(RearCalmNotice n)
      : this._(kind: RideTogetherCardKind.rearCalm, rearCalm: n);

  const RideTogetherActiveCard.followTurn(FollowTurnCue c)
      : this._(kind: RideTogetherCardKind.followTurn, followTurn: c);

  const RideTogetherActiveCard.roadAhead(RoadAheadSummaryCardData r)
      : this._(kind: RideTogetherCardKind.roadAhead, roadAhead: r);
}

/// Arbitrates strict screen discipline:
/// Emergency / Calm Alerts / Safety > Voice Command Card > Ride Together (1 card at a time).
class RideTogetherArbitrator {
  RideTogetherArbitrator._();

  static RideTogetherActiveCard? pickOne({
    required bool emergencyOrCalmOpen,
    required bool voiceCardOpen,
    MissedTurnState? missedTurn,
    ActiveMeetPoint? meetPoint,
    List<ArrivalRow> arrivalRows = const [],
    SplitMeetSuggestion? split,
    GroupFuelStopCardData? fuelStop,
    LeadBehindNotice? leadBehind,
    RearCalmNotice? rearCalm,
    FollowTurnCue? followTurn,
    RoadAheadSummaryCardData? roadAhead,
  }) {
    if (emergencyOrCalmOpen || voiceCardOpen) return null;
    if (missedTurn != null) return RideTogetherActiveCard.missedTurn(missedTurn);
    if (meetPoint != null) return RideTogetherActiveCard.meetPoint(meetPoint, arrivalRows);
    if (split != null) return RideTogetherActiveCard.split(split);
    if (fuelStop != null) return RideTogetherActiveCard.fuelStop(fuelStop);
    if (leadBehind != null) return RideTogetherActiveCard.leadBehind(leadBehind);
    if (rearCalm != null) return RideTogetherActiveCard.rearCalm(rearCalm);
    if (followTurn != null) return RideTogetherActiveCard.followTurn(followTurn);
    if (roadAhead != null) return RideTogetherActiveCard.roadAhead(roadAhead);
    return null;
  }
}

String _firstName(String name) {
  final t = name.trim();
  if (t.isEmpty) return 'Rider';
  return t.split(RegExp(r'\s+')).first;
}
