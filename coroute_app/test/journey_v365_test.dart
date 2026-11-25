import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/journey/sun_times.dart';
import 'package:coroute_app/domain/journey/journey_insights.dart';
import 'package:coroute_app/domain/journey/journey_colors.dart';

/// v3.65 ride journey: sunrise maths, chapters, badges, highlights, crew honours, tracking gaps,
/// stop numbering and marker de-overlap. Pure (runs with tool/pure_dart_test/run.sh).
void main() {
  int utc(int y, int mo, int d, int h, [int mi = 0]) => DateTime.utc(y, mo, d, h, mi).millisecondsSinceEpoch;
  int min(int m) => m * 60000;
  String hm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  String dur(int ms) => '${(ms / 60000).round()} min';
  const hydLat = 17.385, hydLng = 78.4867;

  group('sun times (NOAA)', () {
    test('Hyderabad, 21 Nov 2026: sunrise ~06:22 IST, sunset ~17:41 IST', () {
      final s = SunTimes.forDay(DateTime(2026, 11, 21), hydLat, hydLng);
      // IST = UTC+5:30 -> 06:22 IST = 00:52 UTC, 17:41 IST = 12:11 UTC.
      expect(s.sunrise!.difference(DateTime.utc(2026, 11, 21, 0, 52)).inMinutes.abs(), lessThanOrEqualTo(10));
      expect(s.sunset!.difference(DateTime.utc(2026, 11, 21, 12, 11)).inMinutes.abs(), lessThanOrEqualTo(10));
    });

    test('London, 21 Jun: sunrise ~03:43 UTC, sunset ~20:21 UTC', () {
      final s = SunTimes.forDay(DateTime(2026, 6, 21), 51.5074, -0.1278);
      expect(s.sunrise!.difference(DateTime.utc(2026, 6, 21, 3, 43)).inMinutes.abs(), lessThanOrEqualTo(5));
      expect(s.sunset!.difference(DateTime.utc(2026, 6, 21, 20, 21)).inMinutes.abs(), lessThanOrEqualTo(5));
    });

    test('polar night in Tromso: no sunrise', () {
      final s = SunTimes.forDay(DateTime(2026, 12, 21), 69.65, 18.96);
      expect(s.sunrise, isNull);
      expect(s.sunset, isNull);
    });
  });

  group('time of day', () {
    test('phases around a Hyderabad sunrise', () {
      expect(JourneyRules.phaseAt(utc(2026, 11, 21, 22, 0), hydLat, hydLng), DayPhase.night); // 03:30 IST
      expect(JourneyRules.phaseAt(utc(2026, 11, 21, 0, 50), hydLat, hydLng), DayPhase.firstLight); // ~06:20 IST
      expect(JourneyRules.phaseAt(utc(2026, 11, 21, 5, 0), hydLat, hydLng), DayPhase.day); // 10:30 IST
      expect(JourneyRules.phaseAt(utc(2026, 11, 21, 12, 0), hydLat, hydLng), DayPhase.evening); // 17:30 IST
    });

    test('without a position the clock decides', () {
      expect(JourneyRules.phaseAt(DateTime(2026, 11, 21, 3).millisecondsSinceEpoch, null, null), DayPhase.night);
      expect(JourneyRules.phaseAt(DateTime(2026, 11, 21, 6).millisecondsSinceEpoch, null, null), DayPhase.firstLight);
      expect(JourneyRules.phaseAt(DateTime(2026, 11, 21, 12).millisecondsSinceEpoch, null, null), DayPhase.day);
    });

    test('sunrise during the ride is found, not otherwise', () {
      final start = utc(2026, 11, 20, 22, 0), end = utc(2026, 11, 21, 4, 0); // 03:30 -> 09:30 IST
      final r = JourneyRules.sunriseDuring(startMs: start, endMs: end, lat: hydLat, lng: hydLng);
      expect(r, isNotNull);
      expect((r! - utc(2026, 11, 21, 0, 52)).abs(), lessThan(min(10)));
      expect(JourneyRules.sunriseDuring(startMs: utc(2026, 11, 21, 4), endMs: utc(2026, 11, 21, 8), lat: hydLat, lng: hydLng), isNull);
      expect(JourneyRules.sunriseDuring(startMs: start, endMs: end), isNull);
    });

    test('kicker: night ride before 05:00, rider count, solo', () {
      final s = DateTime(2026, 11, 21, 3, 30).millisecondsSinceEpoch;
      expect(JourneyRules.kicker(startMs: s, endMs: s + min(300), riders: 5), 'NIGHT RIDE · 5 RIDERS');
      final m = DateTime(2026, 11, 21, 9).millisecondsSinceEpoch;
      expect(JourneyRules.kicker(startMs: m, endMs: m + min(60), riders: 1), 'MORNING RIDE · SOLO');
    });

    test('share card tagline', () {
      expect(JourneyRules.tagline(startPhase: DayPhase.night, sunrise: true, sunset: false, riders: 5), 'Into the sunrise,\nfive of us.');
      expect(JourneyRules.tagline(startPhase: DayPhase.night, sunrise: false, sunset: false, riders: 1), 'Under the stars,\njust me.');
      expect(JourneyRules.tagline(startPhase: DayPhase.day, sunrise: false, sunset: false, riders: 20), 'On the open road,\n20 of us.');
    });

    test('route colour stops follow the phases in order', () {
      final ts = [for (var i = 0; i <= 12; i++) utc(2026, 11, 20, 22, 0) + i * min(30)]; // 03:30 -> 09:30 IST
      final stops = JourneyRules.phaseStops(ts, hydLat, hydLng);
      expect(stops.map((s) => s.$2).toList(), [DayPhase.night, DayPhase.firstLight, DayPhase.day]);
      expect(stops.first.$1, 0.0);
      expect(stops[1].$1, greaterThan(0.0));
      expect(stops[2].$1, lessThan(1.0));
    });
  });

  group('story chapters and filters', () {
    test('a new chapter when the phase changes', () {
      final items = [utc(2026, 11, 21, 4, 0), utc(2026, 11, 20, 22, 0), utc(2026, 11, 20, 23, 0), utc(2026, 11, 21, 0, 55)];
      final ch = JourneyStory.chapters<int>(items, (t) => t, lat: hydLat, lng: hydLng);
      expect(ch.map((c) => c.phase).toList(), [DayPhase.night, DayPhase.firstLight, DayPhase.day]);
      expect(ch.first.items.length, 2);
      expect(ch.map((c) => c.number).toList(), [1, 2, 3]);
      expect(ch.first.title, 'Under the stars');
    });

    test('event kinds and filters', () {
      expect(JourneyStory.kindOf('SOS'), StoryKind.safety);
      expect(JourneyStory.kindOf('STOPPED'), StoryKind.stop);
      expect(JourneyStory.kindOf('JOINED'), StoryKind.crew);
      expect(JourneyStory.shows(StoryFilter.safety, StoryKind.stop), isFalse);
      expect(JourneyStory.shows(StoryFilter.stops, StoryKind.milestone), isTrue);
      expect(JourneyStory.shows(StoryFilter.all, StoryKind.other), isTrue);
    });
  });

  group('highlights', () {
    test('only what the data shows', () {
      final h = JourneyHighlights.build(hm: hm, dur: dur);
      expect(h, isEmpty);
    });

    test('sunrise, longest stop, top speed, personal best, first visit', () {
      final h = JourneyHighlights.build(
        sunriseMs: utc(2026, 11, 21, 0, 52),
        longestStopMs: min(27),
        longestStopStartMs: utc(2026, 11, 21, 1, 0),
        longestStopPlace: 'Dhaba',
        topSpeedKmh: 96.4,
        distanceKm: 312,
        previousDistancesKm: [120, 250],
        destination: 'Srisailam',
        previousDestinations: ['Warangal'],
        hm: hm,
        dur: dur,
      );
      expect(h.map((x) => x.kind).toList(),
          [HighlightKind.sunrise, HighlightKind.longestStop, HighlightKind.topSpeed, HighlightKind.personalBest, HighlightKind.firstVisit]);
      expect(h[1].title, '27 min at Dhaba');
      expect(h[2].title, 'Top speed 96 km/h');
      expect(h[3].subtitle, contains('62 km more'));
    });

    test('no personal best or first visit without beating history', () {
      final h = JourneyHighlights.build(distanceKm: 100, previousDistancesKm: [150], destination: 'Warangal', previousDestinations: ['warangal '], hm: hm, dur: dur);
      expect(h, isEmpty);
    });

    test('short stops and no history are left out', () {
      final h = JourneyHighlights.build(longestStopMs: min(2), distanceKm: 50, destination: 'X', hm: hm, dur: dur);
      expect(h, isEmpty);
    });
  });

  group('badges', () {
    test('night owl, 300 km club, sunrise rider, crew, next goal', () {
      final b = JourneyBadges.forRide(startMs: DateTime(2026, 11, 21, 3, 30).millisecondsSinceEpoch, distanceKm: 312, riders: 5, rodeIntoSunrise: true);
      final ids = b.where((x) => x.earned).map((x) => x.id).toList();
      expect(ids, ['night_owl', 'club_300', 'sunrise_rider', 'crew_5']);
      final goal = b.firstWhere((x) => !x.earned);
      expect(goal.id, 'club_500');
      expect(goal.subtitle, '188 km to go');
      expect(goal.progress, closeTo(0.624, 1e-3));
    });

    test('nothing invented for a short daytime solo ride', () {
      final b = JourneyBadges.forRide(startMs: DateTime(2026, 11, 21, 10).millisecondsSinceEpoch, distanceKm: 42, riders: 1, rodeIntoSunrise: false);
      expect(b.where((x) => x.earned), isEmpty);
      expect(b.single.id, 'club_100');
      expect(b.single.earned, isFalse);
    });

    test('new badges are those not already stored', () {
      final b = JourneyBadges.forRide(startMs: DateTime(2026, 11, 21, 3).millisecondsSinceEpoch, distanceKm: 120, riders: 2, rodeIntoSunrise: false);
      expect(JourneyBadges.newOnes(b, {'night_owl'}), {'club_100'});
    });
  });

  group('crew', () {
    const h = 3600000;
    final riders = [
      const CrewInput(userId: 'a', name: 'A', distanceKm: 312, movingMs: 5 * h, restMs: 40 * 60000),
      const CrewInput(userId: 'b', name: 'B', distanceKm: 310, movingMs: 5 * h, restMs: 25 * 60000),
      const CrewInput(userId: 'c', name: 'C', distanceKm: 300, movingMs: 3 * h, restMs: 30 * 60000), // 100 km/h
      const CrewInput(userId: 'd', name: 'D', distanceKm: 180, movingMs: 3 * h, restMs: 10 * 60000),
      const CrewInput(userId: 'e', name: 'E', distanceKm: 0, movingMs: 0, restMs: 0, trackAvailable: false),
      const CrewInput(userId: 'f', name: 'F', distanceKm: 305, movingMs: 5 * h, restMs: 30 * 60000, offlineMs: 15 * 60000),
    ];

    test('honours go to riders who rode (nearly) the whole route', () {
      final c = {for (final x in JourneyCrew.cards(riders)) x.userId: x};
      expect(c['a']!.honours, contains('Longest ride'));
      expect(c['b']!.honours, contains('Least time stopped'));
      expect(c['d']!.honours, isNot(contains('Least time stopped'))); // shorter ride, not compared
      expect(c['c']!.honours, isNot(contains('Fastest average'))); // implausible
      expect(c['a']!.honours.contains('Fastest average') || c['b']!.honours.contains('Fastest average') || c['f']!.honours.contains('Fastest average'), isTrue);
    });

    test('tracking gaps are named honestly', () {
      final c = {for (final x in JourneyCrew.cards(riders)) x.userId: x};
      expect(c['c']!.note, CrewNote.notRecorded);
      expect(c['c']!.avgKmh, isNull);
      expect(c['c']!.noteText, contains('Part of this route was not recorded'));
      expect(c['d']!.note, CrewNote.shorter);
      expect(c['d']!.noteText, startsWith('132 km fewer'));
      expect(c['e']!.note, CrewNote.noRoute);
      expect(c['f']!.note, CrewNote.noSignal);
      expect(c['a']!.note, CrewNote.none);
      expect(c['a']!.avgKmh, closeTo(62.4, 0.1));
    });

    test('the gateway flag for a partly recorded route is honoured', () {
      final c = JourneyCrew.cards(const [
        CrewInput(userId: 'a', name: 'A', distanceKm: 200, movingMs: 4 * h, restMs: 0),
        CrewInput(userId: 'b', name: 'B', distanceKm: 199, movingMs: 4 * h, restMs: 0, partlyRecorded: true),
      ]);
      expect(c.firstWhere((x) => x.userId == 'b').note, CrewNote.notRecorded);
    });

    test('sorted by distance with bar fractions', () {
      final c = JourneyCrew.cards(riders);
      expect(c.first.userId, 'a');
      expect(c.first.fraction, 1.0);
      expect(c.last.userId, 'e');
      expect(c.last.fraction, 0.0);
      expect(JourneyCrew.cards(const []), isEmpty);
    });
  });

  group('safety recap', () {
    test('counts by alert type and how each closed', () {
      final r = SafetyRecap.of(const [
        SafetyIn(kind: 'SOS', closedHow: 'false_alarm'),
        SafetyIn(kind: 'SOS', closedHow: 'resolved'),
        SafetyIn(kind: 'CRASH', auto: true, closedHow: 'cancelled'),
        SafetyIn(kind: 'RIDER_DOWN', closedHow: 'open'),
        SafetyIn(kind: 'SOS', closedHow: 'ride_ended'),
        SafetyIn(kind: 'POSSIBLE_INCIDENT'),
      ]);
      expect(r.sos, 3);
      expect(r.crash, 1);
      expect(r.riderDown, 1);
      expect(r.incidents, 1);
      expect(r.saidOk, 2);
      expect(r.closedByOthers, 1);
      expect(r.autoClosed, 1);
      expect(r.open, 1);
      expect(r.headline, '3 SOS, 1 crash alert, 1 rider down during the ride, 1 still open');
      expect(r.closures, '2 closed by the rider (I am OK), 1 closed by others, 1 closed by CoRoute');
    });

    test('all closed and empty headlines', () {
      expect(SafetyRecap.of(const [SafetyIn(kind: 'SOS', closedHow: 'false_alarm')]).headline, '1 SOS alert during the ride, all closed');
      expect(SafetyRecap.of(const []).headline, 'No SOS on this ride');
      expect(SafetyRecap.of(const [SafetyIn(kind: 'SOS', closedHow: 'unknown'), SafetyIn(kind: 'SOS', closedHow: 'unknown')]).headline, '2 SOS alerts during the ride');
      expect(SafetyRecap.of(const []).isEmpty, isTrue);
    });
  });

  group('stops and markers', () {
    test('overlapping waits nearby merge; numbered by time; short ones dropped', () {
      final t0 = utc(2026, 11, 21, 0);
      final s = JourneyStops.merge([
        StopIn(userId: 'b', lat: 17.0001, lng: 78.0001, startMs: t0 + min(2), endMs: t0 + min(20), place: 'Dhaba'),
        StopIn(userId: 'a', lat: 17.0, lng: 78.0, startMs: t0, endMs: t0 + min(15)),
        StopIn(userId: 'a', lat: 17.5, lng: 78.5, startMs: t0 + min(90), endMs: t0 + min(100)),
        StopIn(userId: 'c', lat: 17.0, lng: 78.0, startMs: t0 + min(200), endMs: t0 + min(201)), // 1 min
        StopIn(userId: 'c', lat: 17.0, lng: 78.0, startMs: t0 + min(300), endMs: t0 + min(310)), // same place, later
      ]);
      expect(s.length, 3);
      expect(s.map((x) => x.number).toList(), [1, 2, 3]);
      expect(s.first.riders, {'a', 'b'});
      expect(s.first.place, 'Dhaba');
      expect(s.first.durationMs, min(20));
      expect(s[2].riders, {'c'});
    });

    test('screen-space clustering keeps markers at least minDist apart', () {
      final cl = MarkerClusters.of([(0, 0), (10, 0), (100, 100), (20, 5), (300, 0)], 36);
      expect(cl.length, 3);
      expect(cl.first.members, [0, 1, 3]);
      expect(cl[1].members, [2]);
      for (var i = 0; i < cl.length; i++) {
        for (var j = i + 1; j < cl.length; j++) {
          final dx = cl[i].x - cl[j].x, dy = cl[i].y - cl[j].y;
          expect(dx * dx + dy * dy, greaterThanOrEqualTo(36 * 36));
        }
      }
    });

    test('cluster labels', () {
      expect(MarkerClusters.label([3]), '3');
      expect(MarkerClusters.label([5, 3, 4]), '3-5');
      expect(MarkerClusters.label([2, 6]), '2, 6');
    });
  });

  test('share image palette: text and accents are readable (WCAG 4.5:1) on its night backgrounds', () {
    // v3.57.6: the screens follow the app theme (test/journey_theme_3576_test.dart); only the exported share
    // image keeps this night palette.
    const fg = [JourneyColors.text, JourneyColors.muted, JourneyColors.night, JourneyColors.amber, JourneyColors.gold];
    for (final bg in [JourneyColors.bg, JourneyColors.bgDeep, JourneyColors.card2]) {
      for (final c in fg) {
        expect(JourneyColors.contrast(c, bg), greaterThanOrEqualTo(4.5), reason: '${c.toRadixString(16)} on ${bg.toRadixString(16)}');
      }
    }
    expect(JourneyColors.contrast(JourneyColors.onAccent, JourneyColors.gold), greaterThanOrEqualTo(4.5));
    expect(JourneyColors.contrast(JourneyColors.onAccent, JourneyColors.amber), greaterThanOrEqualTo(4.5));
  });
}
