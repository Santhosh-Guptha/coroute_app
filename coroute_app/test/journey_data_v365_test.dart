import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/models/trip_report_model.dart';
import 'package:coroute_app/domain/journey/journey_insights.dart';
import 'package:coroute_app/presentation/journey/journey_data.dart';

/// v3.65 ride journey: the summary is built from the ride's real data only. Pure.
void main() {
  int utc(int h, [int m = 0, int d = 21]) => DateTime.utc(2026, 11, d, h, m).millisecondsSinceEpoch;
  String hm(int ms) => '${DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).hour}';
  String dur(int ms) => '${(ms / 60000).round()} min';

  // 03:25 -> 09:15 IST = 21:55 (20th) -> 03:45 UTC, Hyderabad -> Srisailam.
  final start = utc(21, 55, 20), end = utc(3, 45);
  List<TripBreadcrumbPoint> trail() => [
        for (var i = 0; i <= 35; i++)
          TripBreadcrumbPoint(lat: 17.38 - i * 0.03, lng: 78.48 + i * 0.01, speedKmh: 50, heading: 0, timestamp: start + i * 10 * 60000),
      ];
  final trip = TripHistoryModel(
    tripId: 't1',
    groupId: 'g1',
    tripName: 'Srisailam run',
    startLocationName: 'Hyderabad',
    destinationName: 'Srisailam',
    startTimeEpochMs: start,
    endTimeEpochMs: end,
    totalDistanceKm: 205,
    topSpeedKmh: 0,
    avgSpeedKmh: 52,
    riderCount: 5,
    stopCount: 6,
    movingMs: 236 * 60000,
    restMs: 111 * 60000,
    breadcrumbTrail: trail(),
  );

  test('kicker, title, sunrise and badges from a night ride', () {
    final d = JourneyData.build(trip: trip, myId: 'me', hm: hm, dur: dur);
    expect(d.title, 'Hyderabad to Srisailam');
    expect(d.kicker, 'NIGHT RIDE · 5 RIDERS');
    expect(d.sunriseMs, isNotNull);
    expect(d.startPhase, DayPhase.night);
    expect(d.hasRoute, isTrue);
    expect(d.highlights.map((h) => h.kind), [HighlightKind.sunrise]); // no top speed (0), no history
    expect(d.badges.where((b) => b.earned).map((b) => b.id), contains('club_200'));
    expect(d.badges.where((b) => b.earned).map((b) => b.id), contains('sunrise_rider'));
    expect(d.topKmh, isNull);
    expect(d.ridingShare, closeTo(236 / 347, 1e-6));
    expect(d.safety.isEmpty, isTrue);
    expect(d.crew, isEmpty);
  });

  test('no recorded route: no map line, no sunrise guess', () {
    final bare = TripHistoryModel(tripId: 't2', tripName: 'Short', startTimeEpochMs: start, endTimeEpochMs: end, totalDistanceKm: 0, topSpeedKmh: 0, avgSpeedKmh: 0);
    final d = JourneyData.build(trip: bare, hm: hm, dur: dur);
    expect(d.hasRoute, isFalse);
    expect(d.sunriseMs, isNull);
    expect(d.avgKmh, isNull);
    expect(d.hasTimes, isFalse);
    expect(d.ridingShare, isNull);
    expect(d.title, 'Short');
  });

  test('report, events and history feed crew, stops, safety, highlights', () {
    final report = TripReportModel(
      name: 'x', startedAt: start, endedAt: end, durationMs: end - start, memberCount: 3, distanceM: 205000, plannedStops: 0, visitedStops: 0, sos: 2, arrived: 3,
      members: const [
        MemberReport(userId: 'me', name: 'Me', trackAvailable: true, distanceM: 205000, movingMs: 236 * 60000, restMs: 111 * 60000, avgMovingKmh: 52, maxKmh: 98, stops: 6),
        MemberReport(userId: 'b', name: 'B', trackAvailable: true, distanceM: 206000, movingMs: 231 * 60000, restMs: 90 * 60000),
        MemberReport(userId: 'c', name: 'C', trackAvailable: true, distanceM: 151000, movingMs: 161 * 60000, restMs: 60 * 60000),
      ],
      sosAlerts: const [SosRecapItem(firstName: 'B', kind: 'SOS', closedHow: 'false_alarm'), SosRecapItem(firstName: 'C', kind: 'CRASH', auto: true, closedHow: 'resolved')],
    );
    final events = [
      TimelineEventModel(eventId: '1', groupId: 'g1', userId: 'me', type: 'STOPPED', startedAt: utc(23, 29, 20), durationMs: 27 * 60000, lat: 16.9, lng: 78.6, placeName: 'Kadthal'),
      TimelineEventModel(eventId: '2', groupId: 'g1', userId: 'b', type: 'STOPPED', startedAt: utc(23, 30, 20), durationMs: 20 * 60000, lat: 16.9001, lng: 78.6001, placeName: 'Kadthal'),
      TimelineEventModel(eventId: '3', groupId: 'g1', userId: 'me', type: 'STOPPED', startedAt: utc(0, 29), durationMs: 15 * 60000, lat: 16.6, lng: 78.7, placeName: 'Kotra'),
    ];
    final history = [
      TripHistoryModel(tripId: 'old', tripName: 'Old', destinationName: 'Warangal', startTimeEpochMs: start - 86400000 * 30, endTimeEpochMs: start - 86400000 * 30 + 3600000, totalDistanceKm: 150, topSpeedKmh: 0, avgSpeedKmh: 0),
      trip, // this trip itself is ignored
    ];
    final d = JourneyData.build(trip: trip, report: report, events: events, myId: 'me', history: history, hm: hm, dur: dur);
    expect(d.kicker, 'NIGHT RIDE · 3 RIDERS');
    expect(d.stops.length, 2);
    expect(d.stops.first.riders, {'me', 'b'});
    expect(d.highlights.map((h) => h.kind), [HighlightKind.sunrise, HighlightKind.longestStop, HighlightKind.topSpeed, HighlightKind.personalBest, HighlightKind.firstVisit]);
    expect(d.highlights[1].title, '27 min at Kadthal');
    expect(d.highlights[0].subtitle, contains('Kotra'));
    expect(d.safety.sos, 1);
    expect(d.safety.crash, 1);
    expect(d.safety.headline, '1 SOS, 1 crash alert during the ride, all closed');
    expect(d.crew.length, 3);
    expect(d.crew.firstWhere((c) => c.userId == 'c').note, CrewNote.shorter);
    expect(d.topKmh, 98);
  });
}
