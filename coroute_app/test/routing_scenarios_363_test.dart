import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/navigation/off_route_monitor.dart';
import 'package:coroute_app/domain/navigation/reroute_controller.dart';
import 'package:coroute_app/domain/navigation/reroute_rules.dart';
import 'package:coroute_app/domain/route/route_progress.dart';

/// Round 25: real-world routing scenarios on the pure navigation state machines (no Flutter).
NavFix fx(int s, {double v = 40, double? acc = 8, double? h}) => NavFix(tsMs: s * 1000, speedKmh: v, accuracyM: acc, headingDeg: h);

/// Straight line north from (12.9, 77.6), [km] long, a point every 100 m.
List<(double, double)> north(double km) => [for (var i = 0; i <= km * 10; i++) (12.9 + i * 0.0009, 77.6)];

void main() {
  group('off-route timing (owner: 6 s hold, 8 s interval, 10 s timeout)', () {
    test('rules are the agreed values', () {
      expect(RerouteRules.offRouteHold, const Duration(seconds: 6));
      expect(RerouteRules.minRerouteInterval, const Duration(seconds: 8));
      expect(RerouteRules.requestTimeout, const Duration(seconds: 10));
      expect(RerouteRules.offRouteNowM, 120);
    });

    test('a 3 s GPS wobble to 60 m never counts as off route', () {
      final c = RerouteController();
      for (var s = 0; s < 3; s++) {
        expect(c.onFix(fx(s, h: 90), offM: 60, routeBearingDeg: 0, online: true).request, isFalse);
      }
      c.onFix(fx(3), offM: 5, routeBearingDeg: 0, online: true);
      expect(c.isOff, isFalse);
    });

    test('a wrong turn (heading away, distance growing): off after 6 s and one request', () {
      final c = RerouteController();
      RerouteStep? last;
      var requests = 0;
      for (var s = 0; s <= 7; s++) {
        last = c.onFix(fx(s, h: 90), offM: 45.0 + s * 8, routeBearingDeg: 0, online: true);
        if (last.request) {
          requests++;
          c.begin(s * 1000);
        }
      }
      expect(c.isOff, isTrue);
      expect(requests, 1);
      expect(c.status, RerouteStatus.finding);
    });

    test('one clean fix 150 m away is off at once (missed exit at speed)', () {
      final c = RerouteController();
      final step = c.onFix(fx(0), offM: 150, online: true);
      expect(step.event, FollowEvent.wentOff);
      expect(step.request, isTrue);
    });

    test('a GPS jump with poor accuracy (urban canyon, tunnel exit) is ignored', () {
      final c = RerouteController();
      expect(c.onFix(fx(0, acc: 80), offM: 400, online: true).event, FollowEvent.none);
      expect(c.isOff, isFalse);
    });

    test('tunnel: dead reckoning suppress drops a departure in progress', () {
      final m = OffRouteMonitor();
      m.onFix(fx(0, h: 90), offM: 60, routeBearingDeg: 0);
      expect(m.state, FollowState.leaving);
      m.onFix(fx(1), offM: 300, suppress: true);
      expect(m.state, FollowState.onRoute);
    });

    test('stopped at a signal or a pump 60 m off the line: time stopped does not count', () {
      final c = RerouteController();
      c.onFix(fx(0, h: 90), offM: 60, routeBearingDeg: 0, online: true);
      for (var s = 1; s < 120; s++) {
        c.onFix(fx(s, v: 0, h: 90), offM: 60, routeBearingDeg: 0, online: true);
      }
      expect(c.isOff, isFalse);
    });

    test('U-turn back to the route: back on route after the rejoin hold, request dropped', () {
      final c = RerouteController();
      c.onFix(fx(0), offM: 200, online: true);
      final ticket = c.begin(0);
      for (var s = 1; s <= 6; s++) {
        c.onFix(fx(s), offM: 10, online: true);
      }
      expect(c.isOff, isFalse);
      expect(c.finish(ticket, ok: true, nowMs: 7000).current, isFalse, reason: 'late answer after coming back is dropped');
    });

    test('request timeout 10 s, retries spaced out, three failures give up, quiet retry after 5 min', () {
      final c = RerouteController();
      var s = 0;
      c.onFix(fx(s), offM: 300, online: true);
      c.begin(s * 1000);
      var starts = 1;
      for (s = 1; s <= 200; s++) {
        final st = c.onFix(fx(s), offM: 300, online: true);
        if (st.request) {
          c.begin(s * 1000);
          starts++;
        }
      }
      expect(c.scheduler.gaveUp, isTrue);
      expect(starts, 3);
      expect(c.status, RerouteStatus.gaveUp);
      var again = false;
      for (s = 201; s <= 600 && !again; s++) {
        again = c.onFix(fx(s), offM: 300, online: true).request;
      }
      expect(again, isTrue, reason: 'retried after RerouteRules.retryAfterGiveUp');
    });

    test('offline: no request (keeps the last route), asks as soon as the signal is back', () {
      final c = RerouteController();
      final off = c.onFix(fx(0), offM: 300, online: false);
      expect(off.request, isFalse);
      expect(c.status, RerouteStatus.noSignal);
      expect(c.onFix(fx(1), offM: 300, online: true).request, isTrue);
    });

    test('free ride (no destination): state tracked, never a request', () {
      final c = RerouteController();
      expect(c.onFix(fx(0), offM: 300, online: true, canReroute: false).request, isFalse);
      expect(c.isOff, isTrue);
    });

    test('fuel detour / back on the group plan: following a new line starts over', () {
      final c = RerouteController();
      c.onFix(fx(0), offM: 300, online: true);
      c.begin(0);
      c.followNewLine();
      expect(c.isOff, isFalse);
      expect(c.scheduler.inFlight, isFalse);
    });
  });

  group('route matching', () {
    test('out-and-back road: the return pass is matched, not the outbound one', () {
      final out = north(2);
      final line = [...out, ...out.reversed.skip(1)];
      final p = RouteProgress(line);
      for (var i = 0; i < line.length; i++) {
        p.update(line[i].$1 + 0.00002, line[i].$2 + 0.00002, accuracyM: 10);
      }
      expect(p.remainingM, lessThan(150));
    });

    test('a 2 km GPS spike does not move progress; the next good fix continues', () {
      final p = RouteProgress(north(10));
      p.update(12.9 + 0.0009 * 20, 77.6);
      final before = p.matched!.alongM;
      final spike = p.update(12.9 + 0.0009 * 20, 77.62);
      expect(spike!.onLine, isFalse);
      expect(p.matched!.alongM, before);
      p.update(12.9 + 0.0009 * 21, 77.6);
      expect(p.matched!.alongM, greaterThan(before));
    });

    test('very long route (1000 km, 10 000 points): a fix searches a small window', () {
      final p = RouteProgress(north(1000));
      p.update(12.9 + 0.0009 * 5000, 77.6);
      p.update(12.9 + 0.0009 * 5001, 77.6);
      expect(p.lastSearchWasGlobal, isFalse);
      expect(p.lastSearchCount, lessThan(200));
      expect(p.remainingM, closeTo(499900, 400));
    });

    test('remaining distance (used for ETA and the fuel check) shrinks as I ride', () {
      final p = RouteProgress(north(5));
      p.update(12.9, 77.6);
      final a = p.remainingM!;
      p.update(12.9 + 0.0009 * 10, 77.6);
      expect(a - p.remainingM!, closeTo(1000, 30));
    });
  });
}
