import 'package:coroute_app/domain/places/place_suggestion.dart';
import 'package:coroute_app/domain/places/ride_suggestion_picker.dart';
import 'package:flutter_test/flutter_test.dart';

// A straight route north along lng 78.0 from lat 17.0 to 17.5 (~55 km). 0.009 deg lat ~ 1 km.
final route = [for (var i = 0; i <= 50; i++) (17.0 + i * 0.01, 78.0)];
PlaceSuggestion s(String id, double lat, {double rating = 4.5, int riders = 3, String cat = 'food', double lng = 78.0}) =>
    PlaceSuggestion(placeId: id, name: 'Place $id', category: cat, lat: lat, lng: lng, rating: rating, riders: riders);

void main() {
  final lunch = DateTime(2026, 11, 18, 13, 0);
  const now = 10000000000;
  final start = now - const Duration(minutes: 40).inMilliseconds;
  RideSuggestionPick? run(RideSuggestionPicker p, List<PlaceSuggestion> list,
          {DateTime? at, bool alert = false, int? rideStart, int? lastStop, int nowMs = now, double myLat = 17.1}) =>
      p.pick(suggestions: list, route: route, myLat: myLat, myLng: 78.0, nowLocal: at ?? lunch, nowMs: nowMs,
          rideStartMs: rideStart ?? start, lastStopEndMs: lastStop, alertOpen: alert);

  test('lunch time: a liked place 3 km ahead shows; behind or too far does not', () {
    final p = RideSuggestionPicker();
    final r = run(p, [s('behind', 17.08), s('far', 17.2), s('ahead', 17.127)]);
    expect(r?.suggestion.placeId, 'ahead');
    expect(r!.label, startsWith('Riders liked: Place ahead ★4.5 · 3 km ahead'));
  });

  test('never with an alert open; never off meal time early in the ride', () {
    expect(run(RideSuggestionPicker(), [s('a', 17.127)], alert: true), isNull);
    expect(run(RideSuggestionPicker(), [s('a', 17.127)], at: DateTime(2026, 11, 18, 10, 0)), isNull);
  });

  test('off meal time: food shows after 2 h riding since the last stop', () {
    final at = DateTime(2026, 11, 18, 10, 0);
    final long = now - const Duration(hours: 3).inMilliseconds;
    expect(run(RideSuggestionPicker(), [s('a', 17.127)], at: at, rideStart: long)?.suggestion.placeId, 'a');
    expect(run(RideSuggestionPicker(), [s('a', 17.127)], at: at, rideStart: long, lastStop: now - 600000), isNull);
  });

  test('stays: only from 17:00 on a ride of 3 h or more', () {
    final stay = s('h', 17.127, cat: 'stay');
    final long = now - const Duration(hours: 4).inMilliseconds;
    expect(run(RideSuggestionPicker(), [stay], at: DateTime(2026, 11, 18, 18, 0), rideStart: long)?.suggestion.placeId, 'h');
    expect(run(RideSuggestionPicker(), [stay], at: DateTime(2026, 11, 18, 18, 0)), isNull);
    expect(run(RideSuggestionPicker(), [stay], at: DateTime(2026, 11, 18, 13, 0), rideStart: long), isNull);
  });

  test('once per place, at most one every 20 minutes', () {
    final p = RideSuggestionPicker();
    final first = run(p, [s('a', 17.127), s('b', 17.13, rating: 4.0)]);
    expect(first?.suggestion.placeId, 'a');
    p.markShown('a', now);
    expect(run(p, [s('a', 17.127), s('b', 17.13)], nowMs: now + 600000), isNull, reason: 'within 20 min');
    expect(run(p, [s('a', 17.127), s('b', 17.13)], nowMs: now + 1300000)?.suggestion.placeId, 'b');
  });

  test('best rating wins, then riders; far off the route is skipped', () {
    final r = run(RideSuggestionPicker(), [s('ok', 17.12, rating: 4.1), s('top', 17.13, rating: 4.8), s('off', 17.125, rating: 5, lng: 78.05)]);
    expect(r?.suggestion.placeId, 'top');
  });

  test('round trip: a place on the way back is not "ahead" now', () {
    final loop = [...route.sublist(0, 21), for (var i = 1; i <= 20; i++) (17.2 - i * 0.01, 78.004)];
    final p = RideSuggestionPicker();
    final r = p.pick(suggestions: [s('back', 17.08, lng: 78.004)], route: loop, myLat: 17.05, myLng: 78.0, nowLocal: lunch, nowMs: now,
        rideStartMs: start, alertOpen: false);
    expect(r, isNull);
  });
}
