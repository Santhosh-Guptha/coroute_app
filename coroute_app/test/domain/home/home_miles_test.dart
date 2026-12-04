// v3.62 Home "Your miles" fix: the rider's server totals, the phone's own rides while loading or offline, never
// lower than the phone's count, no speed. Pure Dart.
import 'dart:io';

import 'package:coroute_app/domain/home/home_miles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server totals win over the rides saved on this phone (the 3 km / 1 ride bug)', () {
    final m = HomeMiles.pick(localKm: 3, localRides: 1, serverKm: 5574.2, serverRides: 37);
    expect(m.fromServer, isTrue);
    expect(m.km, 5574.2);
    expect(m.rides, 37);
    expect(HomeMiles.kmLabel(m.km), '5.6k');
  });

  test('while loading or offline: the phone\'s own rides', () {
    final m = HomeMiles.pick(localKm: 3.4, localRides: 1);
    expect(m.fromServer, isFalse);
    expect(m.km, 3.4);
    expect(m.rides, 1);
    expect(HomeMiles.kmLabel(m.km), '3');
    expect(HomeMiles.pick(localKm: 3, localRides: 1, serverKm: 10).fromServer, isFalse, reason: 'half an answer is no answer');
  });

  test('a ride that has not reached the server yet: the numbers never drop when the server answers', () {
    final m = HomeMiles.pick(localKm: 120, localRides: 4, serverKm: 80, serverRides: 3);
    expect(m.km, 120);
    expect(m.rides, 4);
  });

  test('nothing anywhere: the card hides; bad numbers are zero', () {
    expect(HomeMiles.pick(localKm: 0, localRides: 0).hasAny, isFalse);
    expect(HomeMiles.pick(localKm: 0, localRides: 0, serverKm: 0, serverRides: 0).hasAny, isFalse);
    expect(HomeMiles.pick(localKm: double.nan, localRides: -1).km, 0);
    expect(HomeMiles.pick(localKm: 0, localRides: 0, serverKm: 12, serverRides: 1).hasAny, isTrue);
  });

  test('distance and rides only: no speed in the card', () {
    final src = File('lib/domain/home/home_miles.dart').readAsStringSync();
    expect(RegExp(r'speed|kmh|km/h', caseSensitive: false).allMatches(src.replaceAll('never speed', '')).length, 0);
  });
}
