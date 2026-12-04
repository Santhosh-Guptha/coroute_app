import '../../data/models/timeline_event_model.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/models/trip_report_model.dart';
import '../../domain/journey/journey_insights.dart';
import '../../domain/ride/elevation_gain.dart';
import '../../domain/tracking/replay_math.dart';

/// v3.65 ride journey: one point of the rider's recorded route.
class JourneyPoint {
  final double lat;
  final double lng;
  final int ts;
  const JourneyPoint(this.lat, this.lng, this.ts);
}

/// Everything the journey screens show, built once from the ride's real data (the saved trip, the
/// gateway report, the timeline and the recorded routes). No Flutter imports: unit tested with the
/// pure runner. A value that is not known is null / empty and its element is hidden.
class JourneyData {
  final String title;
  final String kicker;
  final int startMs;
  final int endMs;
  final String startPlace;
  final String finishPlace;
  final DayPhase startPhase;

  final double distanceKm;
  final double? riddenKm;
  final double? pillionKm;
  final int durationMs;
  final double? avgKmh;
  final double? topKmh;
  final bool hasTimes;
  final int movingMs;
  final int restMs;
  final int stopCount;
  final int riders;

  /// v3.62 climb: metres climbed, shown only when known and worth saying (ElevationRules.shown), else 0.
  final double climbM;

  /// My recorded route, cut at signal gaps; empty when nothing was recorded (never the plan).
  final List<List<JourneyPoint>> route;
  final double? lat;
  final double? lng;
  final int? sunriseMs;

  final List<JourneyHighlight> highlights;
  final List<JourneyBadge> badges;
  final List<JourneyStop> stops;
  final SafetyRecap safety;
  final List<CrewCard> crew;

  const JourneyData({
    required this.title,
    required this.kicker,
    required this.startMs,
    required this.endMs,
    required this.startPlace,
    required this.finishPlace,
    required this.startPhase,
    required this.distanceKm,
    this.riddenKm,
    this.pillionKm,
    required this.durationMs,
    required this.avgKmh,
    required this.topKmh,
    required this.hasTimes,
    required this.movingMs,
    required this.restMs,
    required this.stopCount,
    required this.riders,
    this.climbM = 0,
    required this.route,
    required this.lat,
    required this.lng,
    required this.sunriseMs,
    required this.highlights,
    required this.badges,
    required this.stops,
    required this.safety,
    required this.crew,
  });

  bool get hasRoute => route.any((p) => p.length >= 2);

  /// Share of the ride spent riding (0..1), null without times.
  double? get ridingShare => hasTimes && movingMs + restMs > 0 ? movingMs / (movingMs + restMs) : null;

  /// "03:25 start, in the dark" style suffix for the start chip.
  String get startWords => switch (startPhase) {
        DayPhase.night => 'start, in the dark',
        DayPhase.firstLight => 'start, at first light',
        _ => 'start',
      };

  static MemberReport? memberOf(TripReportModel? r, String? userId) {
    if (r == null || userId == null) return null;
    for (final m in r.members) {
      if (m.userId == userId) return m;
    }
    return null;
  }

  /// [history]: the rider's other saved trips (for personal best / first visit; this trip is skipped).
  /// [hm] formats a time of day, [dur] a duration.
  static JourneyData build({
    required TripHistoryModel trip,
    TripReportModel? report,
    List<TimelineEventModel> events = const [],
    List<ReplayTrack>? tracks,
    String? myId,
    List<TripHistoryModel> history = const [],
    required String Function(int ms) hm,
    required String Function(int ms) dur,
  }) {
    final me = memberOf(report, myId);
    final route = _route(trip, tracks, myId);
    final flat = [for (final p in route) ...p];
    final first = flat.isNotEmpty ? flat.first : null;
    final lat = first?.lat, lng = first?.lng;

    var startMs = me != null && me.firstFixAt > 0 ? me.firstFixAt : trip.startTimeEpochMs;
    var endMs = me != null && me.lastFixAt > 0 ? me.lastFixAt : trip.endTimeEpochMs;
    if (startMs <= 0 && flat.isNotEmpty) startMs = flat.first.ts;
    if (endMs <= startMs && flat.isNotEmpty) endMs = flat.last.ts;
    final riders = report?.memberCount ?? trip.riderCount;

    final distanceKm = (me?.distanceM ?? trip.totalDistanceKm * 1000) / 1000;
    final pillionKm = (me?.pillionDistanceM ?? 0) > 0 ? me!.pillionDistanceM! / 1000 : null;
    final riddenKm = pillionKm != null
        ? ((me?.riddenDistanceM ?? ((me?.distanceM ?? trip.totalDistanceKm * 1000) - me!.pillionDistanceM!)) / 1000)
        : null;
    final moving = me?.movingMs ?? trip.movingMs;
    final rest = me?.restMs ?? trip.restMs;
    final hasTimes = me != null || moving > 0 || rest > 0;
    final avg = me?.avgMovingKmh ?? trip.avgSpeedKmh;
    final top = me?.maxKmh ?? trip.topSpeedKmh;
    final durationMs = me != null && me.durationMs > 0 ? me.durationMs : (endMs > startMs ? endMs - startMs : 0);

    final sunrise = JourneyRules.sunriseDuring(startMs: startMs, endMs: endMs, lat: lat, lng: lng);

    // My longest wait (when, where) from the timeline.
    TimelineEventModel? longest;
    for (final e in events) {
      if (e.type != 'STOPPED' || e.userId == null || e.userId != myId) continue;
      if (longest == null || e.durationMs > longest.durationMs) longest = e;
    }
    final longestMs = longest?.durationMs ?? (me != null && me.longestStopMs > 0 ? me.longestStopMs : null);

    // Where the rider was around sunrise: the nearest named timeline entry within 45 min.
    var sunrisePlace = '';
    if (sunrise != null) {
      var best = 45 * 60000;
      for (final e in events) {
        if (e.placeName.isEmpty || (e.userId != null && e.userId!.isNotEmpty && e.userId != myId)) continue;
        final d = (e.startedAt - sunrise).abs();
        if (d < best) {
          best = d;
          sunrisePlace = e.placeName;
        }
      }
    }

    final past = [
      for (final h in history)
        if (!_same(h, trip) && h.startTimeEpochMs > 0 && h.startTimeEpochMs < trip.startTimeEpochMs) h
    ];
    final highlights = JourneyHighlights.build(
      sunriseMs: sunrise,
      sunrisePlace: sunrisePlace,
      longestStopMs: longestMs,
      longestStopStartMs: longest?.startedAt,
      longestStopPlace: longest?.placeName ?? '',
      topSpeedKmh: top,
      distanceKm: distanceKm,
      previousDistancesKm: [for (final h in past) if (h.totalDistanceKm > 0) h.totalDistanceKm],
      destination: trip.destinationName,
      previousDestinations: [for (final h in past) if (h.destinationName.trim().isNotEmpty) h.destinationName],
      hm: hm,
      dur: dur,
    );

    final badges = JourneyBadges.forRide(startMs: startMs, distanceKm: distanceKm, riders: riders, rodeIntoSunrise: sunrise != null);

    final stops = JourneyStops.merge([
      for (final e in events)
        if (e.type == 'STOPPED' && e.hasPlace)
          StopIn(
            userId: e.userId ?? '',
            lat: e.lat!,
            lng: e.lng!,
            startMs: e.startedAt,
            endMs: e.endedAt ?? (e.startedAt + e.durationMs),
            place: e.placeName,
          ),
    ]);

    final safety = SafetyRecap.of([
      if (report != null && report.sosAlerts.isNotEmpty)
        for (final a in report.sosAlerts) SafetyIn(kind: a.kind, auto: a.auto, closedHow: a.closedHow)
      else if (report != null)
        for (var i = 0; i < report.sos; i++) const SafetyIn(kind: 'SOS', closedHow: 'unknown'),
      for (final e in events)
        if (e.type == 'POSSIBLE_INCIDENT' || e.type == 'INCIDENT_CHECK') SafetyIn(kind: e.type),
    ]);

    final crew = report == null
        ? const <CrewCard>[]
        : JourneyCrew.cards([
            for (final m in report.members)
              CrewInput(
                userId: m.userId,
                name: m.name,
                distanceKm: m.distanceM / 1000,
                movingMs: m.movingMs,
                restMs: m.restMs,
                trackAvailable: m.trackAvailable,
                offlineMs: m.offlineMs,
                partlyRecorded: m.partlyRecorded,
              ),
          ]);

    final from = (me?.startPlace.isNotEmpty ?? false) ? me!.startPlace : trip.startLocationName;
    final to = (me?.endPlace.isNotEmpty ?? false) && trip.destinationName.isEmpty ? me!.endPlace : trip.destinationName;
    final title = trip.startLocationName.isNotEmpty && trip.destinationName.isNotEmpty
        ? '${trip.startLocationName} to ${trip.destinationName}'
        : trip.tripName;

    return JourneyData(
      title: title,
      kicker: JourneyRules.kicker(startMs: startMs, endMs: endMs, lat: lat, lng: lng, riders: riders),
      startMs: startMs,
      endMs: endMs,
      startPlace: from,
      finishPlace: to,
      startPhase: JourneyRules.phaseAt(startMs, lat, lng),
      distanceKm: distanceKm,
      riddenKm: riddenKm,
      pillionKm: pillionKm,
      durationMs: durationMs,
      avgKmh: avg > 0 ? avg : null,
      topKmh: top > 0 ? top : null,
      hasTimes: hasTimes,
      movingMs: moving,
      restMs: rest,
      stopCount: me?.stops ?? trip.stopCount,
      riders: riders,
      climbM: ElevationRules.shown(me?.climbM ?? trip.climbM),
      route: route,
      lat: lat,
      lng: lng,
      sunriseMs: sunrise,
      highlights: highlights,
      badges: badges,
      stops: stops,
      safety: safety,
      crew: crew,
    );
  }

  static bool _same(TripHistoryModel a, TripHistoryModel b) =>
      (a.tripId.isNotEmpty && a.tripId == b.tripId) || (a.groupId.isNotEmpty && a.groupId == b.groupId);

  static List<List<JourneyPoint>> _route(TripHistoryModel trip, List<ReplayTrack>? tracks, String? myId) {
    final mine = TripBreadcrumbPoint.pieces(trip.breadcrumbTrail.where((p) => p.lat != 0 || p.lng != 0).toList());
    final out = [
      for (final p in mine)
        if (p.length >= 2) [for (final q in p) JourneyPoint(q.lat, q.lng, q.timestamp)]
    ];
    if (out.isNotEmpty) return out;
    for (final t in tracks ?? const <ReplayTrack>[]) {
      if (t.userId != myId) continue;
      return [
        for (final p in t.split().pieces)
          if (p.length >= 2) [for (final q in p) JourneyPoint(q.lat, q.lng, q.ts)]
      ];
    }
    return const [];
  }
}
