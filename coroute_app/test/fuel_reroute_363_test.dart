import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/fuel/fuel_reroute_advisor.dart';
import 'package:coroute_app/domain/safety/fuel_range.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'dart:math' as math;

FuelCandidate st(String id, double reachKm, {double detour = 0, bool confirmed = true, bool? open, String? brand, bool behind = false}) =>
    FuelCandidate(id: id, name: 'Station $id', lat: 12.9, lng: 77.6, reachKm: reachKm, detourKm: detour,
        confirmed: confirmed, openNow: open, brand: brand, behind: behind);

FuelRerouteDecision decide(double? usable, List<FuelCandidate> c,
        {double margin = 15, double full = 200, double? remaining, Set<String> skip = const {}, String? brand, double coverage = 0}) =>
    decideFuelReroute(usableKm: usable, marginKm: margin, fullRangeKm: full, remainingRouteKm: remaining,
        candidates: c, skipIds: skip, preferredBrand: brand, coverageKm: coverage);

void main() {
  group('need levels', () {
    test('thresholds: critical 10, urgent 20, low 50 or under 1.5 x the next reliable pump (A9), plan when the end is out of range', () {
      expect(fuelNeedFor(usableKm: 0, fullRangeKm: 200), FuelNeed.critical);
      expect(fuelNeedFor(usableKm: 10, fullRangeKm: 200), FuelNeed.critical);
      expect(fuelNeedFor(usableKm: 18, fullRangeKm: 200), FuelNeed.urgent);
      expect(fuelNeedFor(usableKm: 49, fullRangeKm: 200), FuelNeed.low);
      expect(fuelNeedFor(usableKm: 70, fullRangeKm: 400), FuelNeed.none); // v3.64: no "fifth of the tank" line any more
      expect(fuelNeedFor(usableKm: 70, fullRangeKm: 400, nextReliablePumpKm: 50), FuelNeed.low); // 70 < 1.5 x 50
      expect(fuelNeedFor(usableKm: 400, fullRangeKm: 405, nextReliablePumpKm: 1.8), FuelNeed.none); // the reported case
      expect(fuelNeedFor(usableKm: 120, fullRangeKm: 200, remainingRouteKm: 150), FuelNeed.plan);
      expect(fuelNeedFor(usableKm: 120, fullRangeKm: 200, remainingRouteKm: 100), FuelNeed.none);
      expect(fuelNeedFor(usableKm: 120, fullRangeKm: 200), FuelNeed.none);
    });

    test('no estimate (pillion, no bike profile, unknown fuel): never offers', () {
      expect(decide(null, [st('a', 2)]).kind, FuelRerouteKind.none);
      expect(decide(double.nan, [st('a', 2)]).kind, FuelRerouteKind.none);
      expect(decide(double.infinity, [st('a', 2)]).kind, FuelRerouteKind.none);
    });

    test('negative range is treated as on reserve, never a crash', () {
      final d = decide(-5, [st('a', 4)]);
      expect(d.kind, FuelRerouteKind.offer);
      expect(d.need, FuelNeed.critical);
      expect(d.usableKm, 0);
      expect(d.voice, contains('On reserve'));
    });

    test('zero full range and zero margin do not divide by zero', () {
      final d = decide(30, [st('a', 3)], full: 0, margin: 0);
      expect(d.need, FuelNeed.low);
      expect(d.isOffer, isTrue);
    });
  });

  group('station choice', () {
    test('low: prefers a small detour over the nearest one with a big detour', () {
      final d = decide(40, [st('far-off', 2, detour: 4), st('on-route', 8)]);
      expect(d.station!.id, 'on-route');
      expect(d.message, contains('on your route'));
    });

    test('low: keeps the reserve (station past the usable range is not offered)', () {
      final d = decide(40, [st('a', 48)], margin: 15);
      expect(d.kind, FuelRerouteKind.noneReachable);
    });

    test('urgent: a station on the reserve is offered', () {
      final d = decide(15, [st('a', 25)], margin: 15);
      expect(d.kind, FuelRerouteKind.offer);
      expect(d.need, FuelNeed.urgent);
    });

    test('critical: nearest wins even with a longer detour than a farther one', () {
      final d = decide(8, [st('near', 2, detour: 1.5), st('far', 12, detour: 0)]);
      expect(d.station!.id, 'near');
    });

    test('closed, declined and known-shut stations are skipped', () {
      final d = decide(40, [st('closed', 2), st('shut', 3, open: false), st('ok', 9)], skip: {'closed'});
      expect(d.station!.id, 'ok');
    });

    test('confirmed fuel type and preferred brand beat unknown ones', () {
      expect(decide(40, [st('unknown', 3, confirmed: false), st('match', 6)]).station!.id, 'match');
      expect(decide(40, [st('x', 5), st('io', 6, brand: 'Indian Oil')], brand: 'indian oil').station!.id, 'io');
    });

    test('plan tier: only a convenient station is offered; otherwise wait', () {
      expect(decide(120, [st('a', 30)], remaining: 180).kind, FuelRerouteKind.none);
      expect(decide(120, [st('a', 3, detour: 3)], remaining: 180).kind, FuelRerouteKind.none);
      final d = decide(120, [st('a', 4, detour: 1)], remaining: 180);
      expect(d.need, FuelNeed.plan);
      expect(d.station!.id, 'a');
      expect(d.message, contains('Go there?'));
    });

    test('plan tier: the last station in range is offered even with a 4 km detour', () {
      expect(decide(54.5, [st('last', 4.5, detour: 4)], remaining: 300, full: 100).isOffer, isFalse); // not loaded far enough
      final d = decide(54.5, [st('last', 4.5, detour: 4)], remaining: 300, full: 100, coverage: 80);
      expect(d.isOffer, isTrue);
    });

    test('no station in range: names the nearest, even behind', () {
      final d = decide(12, [st('ahead', 60), st('back', 7, behind: true)]);
      expect(d.kind, FuelRerouteKind.noneReachable);
      expect(d.station!.id, 'back');
      expect(d.message, contains('behind you'));
    });

    test('no data at all (offline, empty area): warns without a station', () {
      final d = decide(12, const []);
      expect(d.kind, FuelRerouteKind.noneReachable);
      expect(d.station, isNull);
      expect(d.title, 'Fuel low');
      expect(d.message, contains('No fuel station mapped nearby yet'));
    });

    test('offer text names station, distance and detour', () {
      final d = decide(18, [st('a', 6, detour: 1)]);
      expect(d.voice, 'Fuel low. Station a 6 km ahead, 1 km detour. Go there?');
    });

    test('bad numbers in a station are ignored', () {
      final d = decide(40, [st('nan', double.nan), st('neg', -1), st('ok', 5)]);
      expect(d.station!.id, 'ok');
    });
  });

  group('approval flow', () {
    test('offer, then Go there routes to the offered station only', () {
      final f = FuelRerouteFlow();
      final d = decide(40, [st('a', 5)]);
      expect(f.shouldShow(d, 0), isTrue);
      f.show(d, 0);
      expect(f.offer, isNotNull);
      expect(f.secondsLeft(5000), 15);
      final s = f.accept(6000);
      expect(s!.id, 'a');
      expect(f.state, FuelFlowState.routing);
      expect(f.routingStationId, 'a');
      // Routing: no more offers.
      expect(f.shouldShow(decide(8, [st('b', 3)]), 70000), isFalse);
    });

    test('never reroutes without Yes: accept with no open offer returns null', () {
      expect(FuelRerouteFlow().accept(0), isNull);
    });

    test('20 s without an answer counts as Not now', () {
      final f = FuelRerouteFlow();
      f.show(decide(40, [st('a', 5)]), 0);
      expect(f.tick(19999), isFalse);
      expect(f.tick(20000), isTrue);
      expect(f.state, FuelFlowState.declined);
      expect(f.declinedIds, contains('a'));
    });

    test('after Not now: same level is not asked again; worse level is, with the next station', () {
      final f = FuelRerouteFlow();
      f.show(decide(45, [st('a', 5), st('b', 9)]), 0);
      f.decline(1000);
      final same = decide(40, [st('b', 4)], skip: f.declinedIds);
      expect(f.shouldShow(same, 120000), isFalse);
      final worse = decide(18, [st('a', 1), st('b', 3)], skip: f.declinedIds);
      expect(worse.station!.id, 'b');
      expect(f.shouldShow(worse, 120000), isTrue);
    });

    test('after Not now: range halved at the same level re-asks', () {
      final f = FuelRerouteFlow();
      f.show(decide(48, [st('a', 5)], full: 400), 0);
      f.decline(0);
      expect(f.shouldShow(decide(30, [st('b', 5)], full: 400), 600000), isFalse);
      expect(f.shouldShow(decide(24, [st('b', 5)], full: 400), 600000), isTrue);
    });

    test('a worse level within a minute waits for the gap, except critical', () {
      final f = FuelRerouteFlow();
      f.show(decide(45, [st('a', 5)]), 0);
      f.decline(0);
      expect(f.shouldShow(decide(18, [st('b', 5)]), 30000), isFalse);
      expect(f.shouldShow(decide(9, [st('b', 5)]), 30000), isTrue);
    });

    test('one prompt: an open offer is replaced only by a more urgent one', () {
      final f = FuelRerouteFlow();
      f.show(decide(45, [st('a', 5)]), 0);
      expect(f.shouldShow(decide(44, [st('b', 5)]), 5000), isFalse);
      expect(f.shouldShow(decide(9, [st('b', 5)]), 5000), isTrue);
    });

    test('no offer during an SOS or crash alarm; an open one is withdrawn without a decline', () {
      final f = FuelRerouteFlow();
      final d = decide(9, [st('a', 2)]);
      expect(f.shouldShow(d, 0, emergency: true), isFalse);
      f.show(d, 0);
      f.withdraw();
      expect(f.state, FuelFlowState.idle);
      expect(f.declinedIds, isEmpty);
      expect(f.claimNoneReachable(decide(9, const []), 0, emergency: true), isFalse);
    });

    test('cooldown: after 15 min the declined level can be offered again (declined station still skipped)', () {
      final f = FuelRerouteFlow();
      f.show(decide(45, [st('a', 5)]), 0);
      f.decline(0);
      f.tick(FuelRerouteFlow.declineCooldownMs);
      expect(f.state, FuelFlowState.idle);
      final d = decide(44, [st('a', 2), st('c', 6)], skip: f.declinedIds);
      expect(d.station!.id, 'c');
      expect(f.shouldShow(d, FuelRerouteFlow.declineCooldownMs + 1), isTrue);
    });

    test('closed routed station: flow goes idle so the next one is OFFERED, not auto-routed', () {
      final f = FuelRerouteFlow();
      f.show(decide(18, [st('a', 3), st('b', 8)]), 0);
      f.accept(1000);
      f.stationClosed('a');
      expect(f.state, FuelFlowState.idle);
      final next = decide(17, [st('a', 0.1), st('b', 7)], skip: f.declinedIds);
      expect(next.station!.id, 'b');
      expect(f.shouldShow(next, 2000), isTrue); // offered at once, but only offered
      expect(f.state, FuelFlowState.idle);
    });

    test('a detour that never reports back stops blocking offers after 45 min', () {
      final f = FuelRerouteFlow();
      f.routingTo('group-stop', 0);
      expect(f.shouldShow(decide(9, [st('b', 3)]), 60000), isFalse);
      f.tick(FuelRerouteFlow.routingMaxMs);
      expect(f.state, FuelFlowState.idle);
      expect(f.shouldShow(decide(9, [st('b', 3)]), FuelRerouteFlow.routingMaxMs), isTrue);
    });

    test('refuel resets declines and warnings', () {
      final f = FuelRerouteFlow();
      f.show(decide(45, [st('a', 5)]), 0);
      f.decline(0);
      f.refuelled();
      expect(f.state, FuelFlowState.idle);
      expect(f.declinedIds, isEmpty);
    });

    test('no-station warning: once per level, again only after 15 min', () {
      final f = FuelRerouteFlow();
      final low = decide(40, const []);
      expect(f.claimNoneReachable(low, 0), isTrue);
      expect(f.claimNoneReachable(low, 60000), isFalse);
      expect(f.claimNoneReachable(decide(9, const []), 70000), isTrue);
      expect(f.claimNoneReachable(decide(9, const []), 70000 + FuelRerouteFlow.declineCooldownMs), isTrue);
    });
  });

  group('refuel detection', () {
    const pump = FuelSpot('p1', 'Indian Oil', 12.9716, 77.5946);
    const far = FuelSpot('p2', 'HP', 12.99, 77.62);

    test('stopped within 60 m for 3 min: asks once', () {
      final r = RefuelDetector();
      FuelSpot? hit;
      for (var t = 0; t <= 200000; t += 10000) {
        hit ??= r.onFix(lat: 12.97162, lng: 77.59462, speedMps: 0.2, now: t, spots: [pump, far]);
      }
      expect(hit?.id, 'p1');
      expect(r.onFix(lat: 12.97162, lng: 77.59462, speedMps: 0, now: 400000, spots: [pump]), isNull);
    });

    test('routed station: 2 min is enough', () {
      final r = RefuelDetector();
      FuelSpot? hit;
      for (var t = 0; t <= 120000; t += 10000) {
        hit ??= r.onFix(lat: 12.9716, lng: 77.5946, speedMps: 0, now: t, spots: [pump], routedId: 'p1');
      }
      expect(hit?.id, 'p1');
    });

    test('passing by or stuck in traffic next to the pump while moving: nothing', () {
      final r = RefuelDetector();
      for (var t = 0; t <= 300000; t += 5000) {
        expect(r.onFix(lat: 12.9716, lng: 77.5946, speedMps: 4, now: t, spots: [pump]), isNull);
      }
    });

    test('leaving and coming back arms it again', () {
      final r = RefuelDetector();
      for (var t = 0; t <= 190000; t += 10000) {
        r.onFix(lat: 12.9716, lng: 77.5946, speedMps: 0, now: t, spots: [pump]);
      }
      r.onFix(lat: 12.98, lng: 77.60, speedMps: 10, now: 300000, spots: [pump]);
      FuelSpot? again;
      for (var t = 400000; t <= 600000; t += 10000) {
        again ??= r.onFix(lat: 12.9716, lng: 77.5946, speedMps: 0, now: t, spots: [pump]);
      }
      expect(again?.id, 'p1');
    });

    test('bad coordinates are ignored', () {
      expect(RefuelDetector().onFix(lat: double.nan, lng: 0, speedMps: 0, now: 0, spots: [pump]), isNull);
    });
  });

  group('estimate drift', () {
    test('10 min standing at a signal with GPS wander adds nothing', () {
      final f = FuelRangeTracker();
      final r = math.Random(7);
      for (var i = 0; i < 600; i++) {
        f.onFix(TrackPoint(ts: 1000000 + i * 1000, lat: 12.97 + (r.nextDouble() - 0.5) * 0.00008,
            lng: 77.59 + (r.nextDouble() - 0.5) * 0.00008, speedKmh: 0, accuracyM: 12));
      }
      expect(f.riddenM, lessThan(30));
      expect(f.uncertain, isFalse);
    });

    test('slow walking-pace push is still counted (anchor, not dropped)', () {
      final f = FuelRangeTracker();
      for (var i = 0; i <= 100; i++) {
        // 2 m per fix at 1 Hz (7 km/h reported 2): 200 m in total
        f.onFix(TrackPoint(ts: 1000000 + i * 1000, lat: 12.97 + i * 0.000018, lng: 77.59, speedKmh: 2, accuracyM: 8));
      }
      expect(f.riddenM, closeTo(200, 12));
    });

    test('normal riding unchanged', () {
      final f = FuelRangeTracker();
      for (var i = 0; i <= 100; i++) {
        f.onFix(TrackPoint(ts: 1000000 + i * 1000, lat: 12.97 + i * 0.0001, lng: 77.59, speedKmh: 40, accuracyM: 5));
      }
      expect(f.riddenM, closeTo(1112, 10));
    });
  });
}
