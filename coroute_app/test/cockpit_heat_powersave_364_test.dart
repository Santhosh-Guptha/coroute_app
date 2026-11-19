import 'package:coroute_app/domain/perf/power_save_tip.dart';
import 'package:coroute_app/domain/tracking/heat_policy.dart';
import 'package:coroute_app/presentation/rider/cockpit/layer_memo.dart';
import 'package:flutter_test/flutter_test.dart';

// v3.64 B3 (cockpit layers reused), B10 (battery saver notice), B12 (hot phone).
void main() {
  group('LayerMemo', () {
    test('same inputs hand back the same object; a change rebuilds', () {
      final memo = LayerMemo<Object>();
      final route = [1, 2, 3];
      final a = memo.of('route', [route, false, 0xFF00FF], () => Object());
      final b = memo.of('route', [route, false, 0xFF00FF], () => Object());
      expect(identical(a, b), isTrue);
      final c = memo.of('route', [route, true, 0xFF00FF], () => Object());
      expect(identical(a, c), isFalse);
      expect(memo.hits, 1);
      expect(memo.builds, 2);
    });

    test('lists compare by identity (a new list with equal content rebuilds)', () {
      final memo = LayerMemo<Object>();
      final a = memo.of('stops', [<int>[1, 2]], () => Object());
      final b = memo.of('stops', [<int>[1, 2]], () => Object());
      expect(identical(a, b), isFalse);
    });

    test('records and strings compare by value; slots are separate', () {
      final memo = LayerMemo<Object>();
      final a = memo.of('tiles', [(true, 1), 'x'], () => Object());
      final b = memo.of('tiles', [(true, 1), 'x'], () => Object());
      final other = memo.of('trail', [(true, 1), 'x'], () => Object());
      expect(identical(a, b), isTrue);
      expect(identical(a, other), isFalse);
      expect(LayerMemo.sameInputs([1, null], [1, null]), isTrue);
      expect(LayerMemo.sameInputs([1], [1, 2]), isFalse);
    });

    test('capped number of slots', () {
      final memo = LayerMemo<Object>(maxSlots: 2);
      memo.of('a', [1], () => Object());
      memo.of('b', [1], () => Object());
      memo.of('c', [1], () => Object());
      memo.of('a', [1], () => Object()); // a was evicted: rebuilt
      expect(memo.builds, 4);
    });
  });

  group('HeatPolicy', () {
    test('severe engages, cooling must last 60 s, moderate keeps it on', () {
      final h = HeatPolicy();
      bool u(int t, int ms, {int batt = 80, bool charging = false, bool sos = false}) =>
          h.update(thermalStatus: t, batteryPercent: batt, charging: charging, emergencyOpen: sos, nowMs: ms);
      expect(u(2, 0), isFalse); // moderate alone: no
      expect(u(3, 1000), isTrue); // severe
      expect(u(2, 2000), isTrue); // still warm
      expect(u(1, 3000), isTrue); // cooling starts
      expect(u(1, 30000), isTrue);
      expect(u(2, 40000), isTrue); // warmed again: cooling restarts
      expect(u(0, 50000), isTrue);
      expect(u(0, 110001), isFalse); // 60 s cool
    });

    test('moderate + battery under 15 % (not charging) engages; charging does not', () {
      final h = HeatPolicy();
      expect(h.update(thermalStatus: 2, batteryPercent: 12, charging: true, emergencyOpen: false, nowMs: 0), isFalse);
      expect(h.update(thermalStatus: 2, batteryPercent: 12, charging: false, emergencyOpen: false, nowMs: 1), isTrue);
      expect(HeatPolicy().update(thermalStatus: 2, batteryPercent: -1, charging: false, emergencyOpen: false, nowMs: 0), isFalse);
    });

    test('an open emergency always gets the full-rate phone, and it comes back after', () {
      final h = HeatPolicy();
      expect(h.update(thermalStatus: 4, batteryPercent: 50, charging: false, emergencyOpen: true, nowMs: 0), isFalse);
      expect(h.engaged, isTrue);
      expect(h.update(thermalStatus: 4, batteryPercent: 50, charging: false, emergencyOpen: false, nowMs: 1), isTrue);
    });

    test('unknown thermal (0, below Android 10) never engages', () {
      expect(HeatPolicy().update(thermalStatus: 0, batteryPercent: 5, charging: false, emergencyOpen: false, nowMs: 0), isFalse);
    });
  });

  group('PowerSaveTip', () {
    test('once per ride, hidden (not used up) during an emergency, new ride asks again', () {
      final t = PowerSaveTip();
      expect(t.shouldShow(rideId: 'g1', rideLive: true, osPowerSave: false, emergencyOpen: false), isFalse);
      expect(t.shouldShow(rideId: 'g1', rideLive: true, osPowerSave: true, emergencyOpen: true), isFalse);
      expect(t.shouldShow(rideId: 'g1', rideLive: true, osPowerSave: true, emergencyOpen: false), isTrue);
      t.done();
      expect(t.shouldShow(rideId: 'g1', rideLive: true, osPowerSave: true, emergencyOpen: false), isFalse);
      expect(t.shouldShow(rideId: 'g2', rideLive: true, osPowerSave: true, emergencyOpen: false), isTrue);
      expect(t.shouldShow(rideId: 'g2', rideLive: false, osPowerSave: true, emergencyOpen: false), isFalse);
      expect(t.shouldShow(rideId: null, rideLive: true, osPowerSave: true, emergencyOpen: false), isFalse);
    });
  });
}
