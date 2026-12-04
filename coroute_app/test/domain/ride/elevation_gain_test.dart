// v3.62 climb on share cards: ElevationGain on synthetic GPS heights. The gateway's port (gateway/src/elevation.js)
// is tested on the same tracks, built with the same generator (gateway/test/elevation_362.test.js): the numbers
// expected here and there must stay the same.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/ride/elevation_gain.dart';
import 'package:coroute_app/domain/tracking/track_chunker.dart';
import 'package:coroute_app/domain/tracking/track_cleaner.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';

/// Park-Miller random numbers (the same sequence in Dart and JavaScript): 0 <= u < 1.
class _Rng {
  _Rng(this._s);
  int _s;
  double next() {
    _s = (_s * 16807) % 2147483647;
    return _s / 2147483647;
  }

  /// Uniform noise in [-a, a].
  double noise(double a) => (next() * 2 - 1) * a;
}

const int _t0 = 1764900000000;

TrackPoint _p(int sec, double alt, {double? acc = 8, double kmh = 40}) =>
    TrackPoint(ts: _t0 + sec * 1000, lat: 17.4, lng: 78.4, speedKmh: kmh, accuracyM: 6, altM: alt, altAccM: acc);

/// One hour on a flat road, a fix a second: ±6 m noise plus a slow 1.5 m wander.
List<TrackPoint> flatTrack() {
  final r = _Rng(42);
  return [for (var i = 0; i < 3600; i++) _p(i, 500 + 1.5 * math.sin(2 * math.pi * i / 900) + r.noise(6))];
}

/// A ghat: 10 min flat at 300 m, 40 min climbing steadily to 940 m (640 m), 10 min flat on top. ±6 m noise and five
/// wild spikes (+80 m / -70 m) of one fix each.
List<TrackPoint> ghatTrack() {
  final r = _Rng(7);
  final out = <TrackPoint>[];
  for (var i = 0; i < 3600; i++) {
    final base = i < 600 ? 300.0 : (i < 3000 ? 300 + 640 * (i - 600) / 2400 : 940.0);
    var alt = base + r.noise(6);
    if (i == 400 || i == 1200 || i == 2500) alt += 80;
    if (i == 1800 || i == 3300) alt -= 70;
    out.add(_p(i, alt));
  }
  return out;
}

/// A tunnel: 10 min at 500 m, 4 min without any fix, 10 min at 560 m (the road climbed 60 m inside).
List<TrackPoint> tunnelTrack() {
  final r = _Rng(99);
  return [
    for (var i = 0; i < 600; i++) _p(i, 500 + r.noise(4)),
    for (var i = 840; i < 1440; i++) _p(i, 560 + r.noise(4)),
  ];
}

/// 10 min riding at 620 m, parked for an hour (one fix every 25 s, the recorder's parked rate, ±8 m noise), 10 min
/// riding at 620 m again.
List<TrackPoint> parkedTrack() {
  final r = _Rng(5);
  return [
    for (var i = 0; i < 600; i++) _p(i, 620 + r.noise(6)),
    for (var i = 0; i < 144; i++) _p(600 + i * 25, 620 + r.noise(8), kmh: 0),
    for (var i = 4200; i < 4800; i++) _p(i, 620 + r.noise(6)),
  ];
}

void main() {
  _storageAndUpload();
  group('ElevationGain', () {
    test('a noisy flat road climbs about nothing', () {
      final s = ElevationGain.of(flatTrack())!;
      expect(s.climbM, lessThan(10));
      expect(s.descentM, lessThan(10));
      expect(ElevationRules.shown(s.climbM), 0, reason: 'never shown as a climb');
    });

    test('a ghat climb of 640 m comes out within 5 %, spikes ignored', () {
      final s = ElevationGain.of(ghatTrack())!;
      expect(s.climbM, closeTo(640, 32));
      expect(s.descentM, lessThan(15));
      expect(s.maxAltM, lessThan(960), reason: 'the +80 m spikes never reach the smoothed height');
      expect(s.minAltM, greaterThan(285));
      expect(ElevationRules.shown(s.climbM), s.climbM.roundToDouble());
    });

    test('the height gained inside a tunnel counts; nothing is smoothed across the gap', () {
      final s = ElevationGain.of(tunnelTrack())!;
      expect(s.climbM, closeTo(60, 8));
      expect(s.descentM, lessThan(8));
    });

    test('parked: the sparse noisy fixes of a long stop add no climb', () {
      final s = ElevationGain.of(parkedTrack())!;
      expect(s.climbM, lessThan(10));
      expect(s.fixes, 1200, reason: 'only the moving fixes are used');
    });

    test('fixes without a vertical accuracy, or worse than 20 m, are not used: the climb is unknown (null), not 0', () {
      final ghat = ghatTrack();
      expect(ElevationGain.of([for (final p in ghat) _p((p.ts - _t0) ~/ 1000, p.altM!, acc: null)]), isNull);
      expect(ElevationGain.of([for (final p in ghat) _p((p.ts - _t0) ~/ 1000, p.altM!, acc: 30)]), isNull);
      expect(ElevationGain.of([for (final p in ghat) TrackPoint(ts: p.ts, lat: p.lat, lng: p.lng)]), isNull);
      expect(ElevationGain.of(ghat.take(9)), isNull, reason: 'too few fixes');
      expect(ElevationGain.of(const []), isNull);
    });

    test('a wrong first height re-anchors instead of losing the ride', () {
      final ghat = ghatTrack();
      final s = ElevationGain.of([_p(-1, 3000), ...ghat])!;
      expect(s.climbM, closeTo(640, 32));
    });

    test('order does not matter and impossible heights are dropped', () {
      final ghat = ghatTrack();
      final shuffled = [...ghat.reversed, _p(5000, 99999), _p(5001, double.nan)];
      expect(ElevationGain.of(shuffled)!.climbM, closeTo(ElevationGain.of(ghat)!.climbM, 1e-9));
    });

    test('shown: unknown, tiny or broken climbs are left off', () {
      expect(ElevationRules.shown(null), 0);
      expect(ElevationRules.shown(12), 0);
      expect(ElevationRules.shown(double.nan), 0);
      expect(ElevationRules.shown(640.4), 640);
    });

    test('same numbers as the gateway port (gateway/test/elevation_362.test.js)', () {
      expect(ElevationGain.of(flatTrack())!.climbM.toStringAsFixed(3), _expected['flat']);
      expect(ElevationGain.of(ghatTrack())!.climbM.toStringAsFixed(3), _expected['ghat']);
      expect(ElevationGain.of(tunnelTrack())!.climbM.toStringAsFixed(3), _expected['tunnel']);
    });
  });

  group('TripStats climb', () {
    test('the trip summary carries climb and descent, and clientStats sends them rounded', () {
      final pts = [
        for (final p in ghatTrack())
          TrackPoint(ts: p.ts, lat: 17.4 + (p.ts - _t0) / 1000 * 0.0001, lng: 78.4, speedKmh: 40, accuracyM: 6, altM: p.altM, altAccM: p.altAccM),
      ];
      final s = TripStats.compute(pts);
      expect(s.climbM, closeTo(640, 32));
      expect(s.toJson()['climbM'], s.climbM!.round());
      expect(s.toJson().containsKey('descentM'), isTrue);
    });

    test('a track without heights has no climb keys (older gateways and apps unchanged)', () {
      final pts = [for (var i = 0; i < 100; i++) TrackPoint(ts: _t0 + i * 1000, lat: 17.4 + i * 0.0001, lng: 78.4, speedKmh: 40, accuracyM: 6)];
      final s = TripStats.compute(pts);
      expect(s.climbM, isNull);
      expect(s.toJson().containsKey('climbM'), isFalse);
    });
  });
}

void _storageAndUpload() {
  group('climb storage and upload', () {
    test('TrackPoint json carries the height and its accuracy only when known', () {
      final p = TrackPoint.fromJson(_p(3, 512.5, acc: 6).toJson());
      expect(p.altM, 512.5);
      expect(p.altAccM, 6);
      final q = const TrackPoint(ts: 1, lat: 1, lng: 1).toJson();
      expect(q.containsKey('alt'), isFalse);
      expect(TrackPoint.fromJson(q).altM, isNull);
    });

    test('a chunk sends alt / altAcc in whole metres, null per unknown point, and no arrays without any height', () {
      final pts = [
        QueuedPoint(1, 'G', _p(0, 512.6, acc: 4.2)),
        QueuedPoint(2, 'G', TrackPoint(ts: _t0 + 1000, lat: 17.4, lng: 78.4, altM: 513.1)),
        QueuedPoint(3, 'G', TrackPoint(ts: _t0 + 2000, lat: 17.4, lng: 78.4)),
        QueuedPoint(4, 'G', _p(3, 99999)),
      ];
      final j = TrackChunker.build(pts).single.toJson();
      expect(j['alt'], [513, 513, null, null]);
      expect(j['altAcc'], [5, null, null, null]);
      final plain = TrackChunker.build([QueuedPoint(1, 'G', const TrackPoint(ts: 5, lat: 1, lng: 1))]).single.toJson();
      expect(plain.containsKey('alt'), isFalse, reason: 'an upload without heights is exactly as before');
      expect(plain.containsKey('altAcc'), isFalse);
    });

    TripHistoryModel trip({double climbM = 0, Map<String, num>? cs, String source = 'device'}) => TripHistoryModel(
        tripId: 'TRIP-1-u', tripName: 'Ghat', startTimeEpochMs: 1, endTimeEpochMs: 2, totalDistanceKm: 20, topSpeedKmh: 0, avgSpeedKmh: 0,
        climbM: climbM, clientStats: cs, source: source);

    test('the saved trip keeps climbM; older records fall back to clientStats; unknown stays 0 and is not sent', () {
      expect(TripHistoryModel.fromJson(trip(climbM: 640).toJson()).climbM, 640);
      expect(TripHistoryModel.fromJson(trip(climbM: 640).toStorageJson()).climbM, 640);
      expect(TripHistoryModel.fromJson(trip(cs: {'climbM': 455}).toJson()).climbM, 455);
      expect(trip().toJson().containsKey('climbM'), isFalse);
      expect(TripHistoryModel.fromJson({'tripId': 'x', 'climbM': -4}).climbM, 0);
      expect(trip(climbM: 640).withTrail(const []).climbM, 640);
    });

    test("a server copy without a climb keeps the phone's; the server's own climb wins", () {
      final local = trip(climbM: 640);
      expect(TripStorageService.mergeServerTrip(trip(source: 'server'), local).climbM, 640);
      expect(TripStorageService.mergeServerTrip(trip(climbM: 610, source: 'server'), local).climbM, 610);
      expect(TripStorageService.mergeServerTrip(trip(source: 'server'), trip()).climbM, 0);
    });
  });
}

const Map<String, String> _expected = {
  'flat': '5.061',
  'ghat': '637.361',
  'tunnel': '60.255',
};
