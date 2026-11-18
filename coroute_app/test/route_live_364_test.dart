import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/net/link_keepalive.dart';
import 'package:coroute_app/domain/route/provisional_route.dart';
import 'package:coroute_app/domain/tracking/gps_watchdog.dart';
import 'package:coroute_app/domain/tracking/live_trail.dart';
import 'package:coroute_app/domain/tracking/location_cadence.dart';

// v3.64 field report: planned route slow, reroute not redrawn, ridden track lags, positions stop with the
// screen off. Pure rules behind the fixes.
void main() {
  group('provisional route', () {
    const start = (17.0, 78.0), stop = (17.1, 78.0), dest = (17.3, 78.0);
    final real = [start, (17.05, 78.01), stop, (17.2, 78.01), dest];

    test('no route yet: a dashed guide start -> stops -> destination at once', () {
      final c = ProvisionalRoute.choose(routeLine: const [], hasRoute: false, dest: dest, start: start, stops: [stop]);
      expect(c.provisional, isTrue);
      expect(c.points, [start, stop, dest]);
    });

    test('no start: the guide starts at my position', () {
      final c = ProvisionalRoute.choose(routeLine: const [], hasRoute: false, dest: dest, me: (16.9, 78.0));
      expect(c.points.first, (16.9, 78.0));
      expect(c.provisional, isTrue);
    });

    test('the real route to this destination wins', () {
      final c = ProvisionalRoute.choose(routeLine: real, hasRoute: true, dest: dest, start: start);
      expect(c.provisional, isFalse);
      expect(c.points, real);
    });

    test('the destination changed: the old route is not shown, the guide is (until the new route comes)', () {
      const newDest = (17.6, 78.4);
      final c = ProvisionalRoute.choose(routeLine: real, hasRoute: true, dest: newDest, start: start, stops: [stop]);
      expect(c.provisional, isTrue);
      expect(c.points.last, newDest);
    });

    test('the cached route of this ride is used while the convoy has none', () {
      final c = ProvisionalRoute.choose(routeLine: const [], hasRoute: false, dest: dest, start: start, cached: real);
      expect(c.fromCache, isTrue);
      expect(c.points, real);
    });

    test('breadcrumbs (no planned route) are drawn as before; no destination: nothing invented', () {
      final crumbs = [(1.0, 1.0), (1.001, 1.0)];
      expect(ProvisionalRoute.choose(routeLine: crumbs, hasRoute: false, dest: dest).points, crumbs);
      expect(ProvisionalRoute.choose(routeLine: const [], hasRoute: false).points, isEmpty);
      expect(ProvisionalRoute.guide(dest: dest), isEmpty, reason: 'no first point');
    });

    test('cache keeps the newest rides only', () {
      for (var i = 0; i < 6; i++) {
        RouteLineCache.put('r$i', real);
      }
      expect(RouteLineCache.of('r0'), isNull);
      expect(RouteLineCache.of('r5'), real);
    });
  });

  group('live trail (ridden track)', () {
    test('each good fix is appended at once; jitter and bad fixes are ignored', () {
      final t = LiveTrail();
      expect(t.add(17.0, 78.0, tsMs: 1000, accuracyM: 5), isTrue);
      expect(t.add(17.00001, 78.0, tsMs: 2000, accuracyM: 5), isFalse, reason: '1 m: jitter');
      expect(t.add(17.0002, 78.0, tsMs: 3000, accuracyM: 80), isFalse, reason: 'inaccurate');
      expect(t.add(17.0002, 78.0, tsMs: 2500, accuracyM: 5), isTrue);
      expect(t.add(17.0004, 78.0, tsMs: 2400, accuracyM: 5), isFalse, reason: 'out of order');
      expect(t.add(0, 0, tsMs: 9000), isFalse);
      expect(t.pieces.single.length, 2);
    });

    test('redraw at most once a second, never losing the newest point', () {
      final t = LiveTrail();
      t.add(17.0, 78.0, tsMs: 1, accuracyM: 5);
      expect(t.redrawDue(1000), isTrue);
      t.markDrawn(1000);
      t.add(17.0002, 78.0, tsMs: 2, accuracyM: 5);
      expect(t.redrawDue(1500), isFalse);
      expect(t.waitMs(1500), 500);
      expect(t.redrawDue(2000), isTrue);
      t.markDrawn(2000);
      expect(t.waitMs(2100), -1, reason: 'nothing new');
    });

    test('a long ride stays under the point cap; the newest points are kept as they are', () {
      final t = LiveTrail(maxPoints: 400, keepRecent: 100);
      for (var i = 0; i < 3000; i++) {
        t.add(17.0 + i * 0.0001, 78.0, tsMs: i + 1, accuracyM: 5); // a straight road: simplifies well
      }
      expect(t.pointCount, lessThanOrEqualTo(400));
      expect(t.pieces.last.last, (17.0 + 2999 * 0.0001, 78.0));
    });

    test('a wild jump starts a new piece (no straight line across the map)', () {
      final t = LiveTrail();
      t.add(17.0, 78.0, tsMs: 1, accuracyM: 5);
      t.add(17.0002, 78.0, tsMs: 2, accuracyM: 5);
      t.add(18.0, 79.0, tsMs: 3, accuracyM: 5);
      t.add(18.0002, 79.0, tsMs: 4, accuracyM: 5);
      expect(t.pieces.length, 2);
    });

    test('one trail per ride survives leaving the cockpit', () {
      final a = LiveTrails.of('ride-a');
      a.add(17.0, 78.0, tsMs: 1, accuracyM: 5);
      expect(identical(LiveTrails.of('ride-a'), a), isTrue);
      LiveTrails.drop('ride-a');
      expect(identical(LiveTrails.of('ride-a'), a), isFalse);
    });
  });

  group('5 s positions before the start', () {
    test('not started / paused, standing: 5 s cadence', () {
      expect(LocationCadence.usePreStart(tripStatus: 'PLANNED', emergencyOpen: false), isTrue);
      expect(LocationCadence.usePreStart(tripStatus: 'PAUSED', emergencyOpen: false), isTrue);
      expect(LocationCadence.plan(SpeedBand.stopped, idle: false, preStart: true).intervalMs, 5000);
    });

    test('started, riding speed or an alert: full riding cadence (safety checks never on 5 s fixes)', () {
      expect(LocationCadence.usePreStart(tripStatus: 'STARTED', emergencyOpen: false), isFalse);
      expect(LocationCadence.usePreStart(tripStatus: 'PLANNED', emergencyOpen: true), isFalse);
      expect(LocationCadence.usePreStart(tripStatus: 'PLANNED', emergencyOpen: false, band: SpeedBand.city), isFalse);
      expect(LocationCadence.usePreStart(tripStatus: 'PLANNED', emergencyOpen: true, forced: true), isFalse);
      expect(LocationCadence.plan(SpeedBand.city, idle: false).intervalMs, 1000);
    });

    test('parked idle profile still wins over pre-start', () {
      expect(LocationCadence.plan(SpeedBand.stopped, idle: true, preStart: true), LocationCadence.idle);
    });
  });

  group('live link keep-alive', () {
    test('quiet ride: PING after 20 s, at most every 15 s; dead after 50 s', () {
      expect(LinkKeepAlive.decide(connected: true, inRide: true, silentMs: 10000, sinceLastPingMs: 99999), KeepAliveStep.none);
      expect(LinkKeepAlive.decide(connected: true, inRide: true, silentMs: 21000, sinceLastPingMs: 99999), KeepAliveStep.ping);
      expect(LinkKeepAlive.decide(connected: true, inRide: true, silentMs: 30000, sinceLastPingMs: 9000), KeepAliveStep.none);
      expect(LinkKeepAlive.decide(connected: true, inRide: true, silentMs: 51000, sinceLastPingMs: 1000), KeepAliveStep.reconnect);
    });

    test('outside a ride: gentler; offline: nothing', () {
      expect(LinkKeepAlive.decide(connected: true, inRide: false, silentMs: 30000, sinceLastPingMs: 99999), KeepAliveStep.none);
      expect(LinkKeepAlive.decide(connected: true, inRide: false, silentMs: 60000, sinceLastPingMs: 99999), KeepAliveStep.ping);
      expect(LinkKeepAlive.decide(connected: true, inRide: false, silentMs: 101000, sinceLastPingMs: 0), KeepAliveStep.reconnect);
      expect(LinkKeepAlive.decide(connected: false, inRide: true, silentMs: 999999, sinceLastPingMs: 0), KeepAliveStep.none);
    });
  });

  group('GPS watchdog (screen off)', () {
    test('a riding stream silent for 20 s is opened again, at most every 30 s', () {
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: false, intervalMs: 1000, fixAgeMs: 15000, sinceReopenMs: 99999), isFalse);
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: false, intervalMs: 1000, fixAgeMs: 21000, sinceReopenMs: 99999), isTrue);
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: false, intervalMs: 1000, fixAgeMs: 60000, sinceReopenMs: 10000), isFalse);
    });

    test('pre-start (5 s) waits for 6 missed fixes; parked or not riding: never', () {
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: false, intervalMs: 5000, fixAgeMs: 25000, sinceReopenMs: 99999), isFalse);
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: false, intervalMs: 5000, fixAgeMs: 31000, sinceReopenMs: 99999), isTrue);
      expect(GpsWatchdog.shouldReopen(active: true, idleProfile: true, intervalMs: 20000, fixAgeMs: 999999, sinceReopenMs: 99999), isFalse);
      expect(GpsWatchdog.shouldReopen(active: false, idleProfile: false, intervalMs: 1000, fixAgeMs: 999999, sinceReopenMs: 99999), isFalse);
    });
  });
}
