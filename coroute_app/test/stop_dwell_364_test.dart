import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/places/stop_dwell.dart';

const _min = 60000;

/// Feeds one fix a minute at (lat, lng) from minute [from] to [to] (inclusive) at [kmh].
List<StopUpdate> feed(StopDwellDetector d, double lat, double lng, int from, int to, {double kmh = 0}) => [
      for (var m = from; m <= to; m++) d.onFix(lat: lat, lng: lng, tMs: m * _min, speedKmh: kmh),
    ];

void main() {
  test('classes match the gateway', () {
    expect(classifyStopMinutes(10), isNull);
    expect(classifyStopMinutes(15), StopGuess.food);
    expect(classifyStopMinutes(60), StopGuess.food);
    expect(classifyStopMinutes(61), StopGuess.unclear);
    expect(classifyStopMinutes(119), StopGuess.unclear);
    expect(classifyStopMinutes(120), StopGuess.stay);
  });

  test('a 30 min food stop: qualifies at 15 min, ends after the grace, guess food', () {
    final d = StopDwellDetector();
    final ups = feed(d, 17.4, 78.4, 0, 30);
    final q = ups.where((u) => u.qualified != null).toList();
    expect(q.length, 1);
    expect(q.first.qualified!.minutes, 15);
    expect(q.first.qualified!.stopId, startsWith('st_'));
    // ride away (2 km north), 3 min grace then ended
    final away = feed(d, 17.42, 78.4, 31, 36, kmh: 40);
    final ended = away.where((u) => u.ended != null).toList();
    expect(ended.length, 1);
    expect(ended.first.ended!.minutes, 30);
    expect(ended.first.ended!.guess, StopGuess.food);
    expect(d.current, isNull);
  });

  test('GPS drift and a short walk out of the circle do not end the stop', () {
    final d = StopDwellDetector();
    feed(d, 17.4, 78.4, 0, 10);
    feed(d, 17.4008, 78.4, 11, 12, kmh: 3); // ~90 m: inside
    feed(d, 17.402, 78.4, 13, 14, kmh: 3); // ~220 m for 2 min: inside the grace
    final back = feed(d, 17.4, 78.4, 15, 20);
    expect(back.any((u) => u.ended != null), isFalse);
    expect(d.current!.minutes, 20);
  });

  test('a short stop (under 15 min) never qualifies or ends with a question', () {
    final d = StopDwellDetector();
    final ups = [...feed(d, 17.4, 78.4, 0, 8), ...feed(d, 17.43, 78.4, 9, 15, kmh: 50)];
    expect(ups.every((u) => u.qualified == null && u.ended == null), isTrue);
  });

  test('riding never starts a stop', () {
    final d = StopDwellDetector();
    feed(d, 17.4, 78.4, 0, 30, kmh: 45);
    expect(d.current, isNull);
  });

  test('a 2 h stay becomes certain while still there; 90 min asks why', () {
    final d = StopDwellDetector();
    final ups = feed(d, 17.4, 78.4, 0, 125);
    final stay = ups.where((u) => u.stayCertain != null).toList();
    expect(stay.length, 1);
    expect(stay.first.stayCertain!.guess, StopGuess.stay);

    final d2 = StopDwellDetector();
    feed(d2, 17.4, 78.4, 0, 90);
    final e = feed(d2, 17.45, 78.4, 91, 95, kmh: 40).firstWhere((u) => u.ended != null).ended!;
    expect(e.askReason, isTrue);
  });

  test('a new stop starts right after leaving the old one', () {
    final d = StopDwellDetector();
    feed(d, 17.4, 78.4, 0, 20);
    final ups = feed(d, 17.41, 78.4, 21, 45); // ~1.1 km away, stopped again
    expect(ups.where((u) => u.ended != null).length, 1);
    expect(ups.where((u) => u.qualified != null).length, 1);
    expect(d.current!.lat, closeTo(17.41, 1e-6));
  });

  test('recent stops: match by distance, 10+ min, 48 h, round trip json', () {
    final r = RecentStops();
    const now = 100 * 3600000;
    r.put(const StopDwell(stopId: 'st_a', lat: 17.4, lng: 78.4, startMs: now - 40 * _min, lastMs: now - 10 * _min), nowMs: now);
    r.put(const StopDwell(stopId: 'st_b', lat: 17.5, lng: 78.5, startMs: now - 5 * _min, lastMs: now - 1 * _min), nowMs: now);
    expect(r.near(17.4005, 78.4, nowMs: now)?.stopId, 'st_a');
    expect(r.near(17.5, 78.5, nowMs: now), isNull, reason: 'only 4 min there');
    expect(r.near(17.45, 78.45, nowMs: now), isNull);
    expect(r.near(17.4, 78.4, nowMs: now + 49 * 3600000), isNull, reason: 'too old');
    final back = RecentStops.fromJson(r.toJson(), nowMs: now);
    expect(back.items.map((s) => s.stopId).toList(), ['st_b', 'st_a']);
  });

  test('reasons: wire values and which are reviewed', () {
    expect(StopReason.rest.wire, 'break');
    expect(StopReason.values.where((r) => r.reviewable).toList(), [StopReason.food, StopReason.stay]);
  });
}
