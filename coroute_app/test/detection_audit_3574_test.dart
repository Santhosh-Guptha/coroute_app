// v3.57.4 detection audit (docs/safety_audit_detection_v3574.md): scenarios riders really face, as synthetic
// sensor traces. Pure Dart (tool/pure_dart_test/run.sh).
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/safety/accel_bucket.dart';
import 'package:coroute_app/domain/safety/crash_detector.dart';
import 'package:coroute_app/domain/ride/group_safety_rider.dart';
import 'package:coroute_app/domain/ride/silent_rider_watch.dart';
import 'package:coroute_app/domain/safety/crash_incident.dart';
import 'package:coroute_app/domain/safety/sensor_stall_watch.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';

const int t0 = 1700000000000;
const double lat0 = 17.4, lng0 = 78.4;
int sec(num s) => t0 + (s * 1000).round();

class Tr {
  final List<(int, Object)> ev = [];
  void fix(num s, double kmh, {double northM = 0, double acc = 5}) =>
      ev.add((sec(s), TrackPoint(ts: sec(s), lat: lat0 + northM / 111320.0, lng: lng0, speedKmh: kmh, accuracyM: acc)));
  void b(num s, {double peak = 1.3, double std = 0.3, double dyn = 0, double gyro = 0, double tilt = 0, double dur = 0}) =>
      ev.add((sec(s), AccelBucket(tMs: sec(s), peakG: peak, meanG: 1.0, stdG: std, peakDynG: dyn, peakGyroRadS: gyro, tiltDeg: tilt, impactDurationMs: dur)));
  void ride(int from, int to, double kmh, {double startNorthM = 0, double tilt = 0}) {
    for (var s = from; s <= to; s++) {
      fix(s, kmh, northM: startNorthM + (s - from) * kmh / 3.6);
      b(s, peak: 1.5, std: 0.3, dyn: 0.4, tilt: tilt);
    }
  }

  List<(int, CrashEvent)> run(CrashDetector d) {
    final o = List.of(ev)..sort((a, c) => a.$1.compareTo(c.$1));
    final out = <(int, CrashEvent)>[];
    for (final (t, e) in o) {
      final r = e is TrackPoint ? d.onFix(e) : d.onAccel(e as AccelBucket);
      if (r != null) out.add((t, r));
    }
    return out;
  }
}

void main() {
  group('GPS lost at the crash while the app keeps estimating the position (dead reckoning)', () {
    // ConvoyService feeds projected "coasting" fixes (accuracy 80 m, the old speed) into the same stream when the
    // GPS goes quiet: exactly what happens when the phone ends up under the rider or the bike.
    test('estimated fixes after the impact are not proof of riding on: the still phone alarms', () {
      final t = Tr()..ride(0, 30, 60);
      t.b(30, peak: 7.5, std: 2.0, dyn: 6.5, gyro: 3.0, tilt: 70, dur: 80);
      for (var s = 31; s <= 39; s++) {
        t.fix(s, 60, northM: 500 + (s - 30) * 16.0, acc: 80); // projected along the route, not measured
        t.b(s, peak: 2.0, std: 0.7, tilt: 80);
      }
      for (var s = 40; s <= 75; s++) {
        t.fix(s, 60, northM: 660 + (s - 40) * 16.0, acc: 80);
        t.b(s, peak: 1.02, std: 0.02, tilt: 85);
      }
      final events = t.run(CrashDetector());
      expect(events, hasLength(1), reason: 'a real crash with the GPS lost must not be dropped as "no stop"');
      expect(events.single.$2.speedBeforeKmh, 60);
    });

    test('estimated fixes while the bike really rides on (vibration): still no alarm', () {
      final t = Tr()..ride(0, 30, 60);
      t.b(30, peak: 6.0, std: 1.5, dyn: 4.5, dur: 60);
      for (var s = 31; s <= 80; s++) {
        t.fix(s, 60, northM: 500 + (s - 30) * 16.0, acc: 80);
        t.b(s, peak: 1.6, std: 0.3);
      }
      final d = CrashDetector();
      expect(t.run(d), isEmpty);
      expect(d.evaluating, isFalse);
    });

    test('an estimated fix far away after a measured stop does not cancel the alarm', () {
      final t = Tr()..ride(0, 30, 55);
      t.b(30, peak: 8.0, std: 2.0, dyn: 6.5, dur: 90, tilt: 60, gyro: 3);
      t.fix(32, 0, northM: 470);
      for (var s = 31; s <= 60; s++) {
        t.b(s, peak: 1.02, std: 0.02, tilt: 80);
      }
      t.fix(40, 50, northM: 700, acc: 80); // a projected fix 230 m on
      expect(t.run(CrashDetector()), hasLength(1));
    });
  });

  group('hit from behind while stopped (signal, junction, toll queue)', () {
    Tr stoppedAtSignal() {
      final t = Tr()..ride(0, 30, 40);
      for (var s = 31; s <= 34; s++) {
        t.fix(s, 40.0 - (s - 30) * 10, northM: 330 + (s - 30) * 6.0);
        t.b(s, peak: 1.4, std: 0.3, dyn: 0.5);
      }
      for (var s = 35; s <= 60; s++) {
        t.fix(s, 0, northM: 355);
        t.b(s, peak: 1.05, std: 0.04, dyn: 0.1, tilt: 2);
      }
      return t;
    }

    test('severe, long impact while stopped, the bike goes down and stays down: alarm', () {
      final t = stoppedAtSignal();
      t.b(61, peak: 8.5, std: 2.5, dyn: 7.0, gyro: 3.2, tilt: 75, dur: 90);
      t.fix(62, 9, northM: 360);
      t.fix(63, 0, northM: 362);
      for (var s = 62; s <= 100; s++) {
        t.b(s, peak: 1.03, std: 0.02, tilt: 82);
      }
      final events = t.run(CrashDetector());
      expect(events, hasLength(1));
      expect(events.single.$2.scenario, CrashScenario.impactWithStillness);
    });

    test('severe, long impact while stopped, the bike is shoved forward but stays upright: alarm', () {
      final t = stoppedAtSignal();
      t.b(61, peak: 8.0, std: 2.2, dyn: 6.5, gyro: 0.6, tilt: 5, dur: 110);
      t.fix(62, 14, northM: 360);
      t.fix(63, 6, northM: 364);
      t.fix(64, 0, northM: 365);
      for (var s = 62; s <= 100; s++) {
        t.b(s, peak: 1.03, std: 0.03, tilt: 4);
      }
      expect(t.run(CrashDetector()), hasLength(1));
    });

    test('phone dropped on the road while stopped (8 g, 12 ms, lies flat and still): no alarm', () {
      final t = stoppedAtSignal();
      t.b(61, peak: 8.0, std: 2.0, dyn: 7.0, gyro: 4.0, tilt: 85, dur: 12);
      for (var s = 62; s <= 100; s++) {
        t.fix(s, 0, northM: 355);
        t.b(s, peak: 1.02, std: 0.02, tilt: 88);
      }
      expect(t.run(CrashDetector()), isEmpty);
    });

    test('severe knock while stopped with nothing after it (bike upright, not moved): no alarm', () {
      final t = stoppedAtSignal();
      t.b(61, peak: 7.5, std: 2.0, dyn: 6.2, gyro: 0.4, tilt: 3, dur: 70);
      for (var s = 62; s <= 100; s++) {
        t.fix(s, 0, northM: 355);
        t.b(s, peak: 1.05, std: 0.04, tilt: 3);
      }
      expect(t.run(CrashDetector()), isEmpty);
    });

    test('hit while stopped, then the rider rides off: no alarm', () {
      final t = stoppedAtSignal();
      t.b(61, peak: 8.0, std: 2.2, dyn: 6.5, gyro: 0.6, tilt: 5, dur: 110);
      t.fix(62, 14, northM: 360);
      t.ride(63, 90, 35, startNorthM: 365);
      expect(t.run(CrashDetector()), isEmpty);
    });
  });

  group('cooldown after an alarm', () {
    Tr fall(int at) {
      final t = Tr()..ride(at - 30, at, 55);
      t.b(at, peak: 8.0, std: 2.0, dyn: 6.5, gyro: 3, tilt: 70, dur: 90);
      t.fix(at + 2, 0, northM: 470);
      for (var s = at + 1; s <= at + 40; s++) {
        t.b(s, peak: 1.02, std: 0.02, tilt: 80);
      }
      return t;
    }

    test('a second crash after riding off again is caught inside the 2 minutes', () {
      final d = CrashDetector();
      expect(fall(30).run(d), hasLength(1));
      d.cooldown(sec(75)); // "I'm OK"
      expect(fall(140).run(d), hasLength(1), reason: 'rode at 55 km/h again: a new impact is a new crash');
    });

    test('the same phone knocked about without riding off stays quiet for the 2 minutes', () {
      final d = CrashDetector();
      expect(fall(30).run(d), hasLength(1));
      d.cooldown(sec(75));
      final t = Tr();
      t.b(90, peak: 8.0, std: 2.0, dyn: 6.5, gyro: 3, tilt: 70, dur: 90); // picked up, dropped again
      for (var s = 91; s <= 130; s++) {
        t.b(s, peak: 1.02, std: 0.02, tilt: 80);
      }
      expect(t.run(d), isEmpty);
    });
  });

  group('silent rider on a stretch without network', () {
    GroupSafetyRider r(String id, double northKm, double kmh, int lastSeen) =>
        GroupSafetyRider(userId: id, name: id, lat: lat0 + northKm / 111.32, lng: lng0, speedKmh: kmh, lastSeenMs: lastSeen);

    test('normal road: quiet card after 3 min, "stop and call" 4 min later', () {
      final w = SilentRiderWatch();
      final now = sec(600);
      final me = r('lead', 10, 50, now), b = r('b', 9.5, 50, now), c = r('ravi', 6, 45, now - 200000);
      final h = w.update(nowMs: now, me: me, others: [b, c]);
      expect(h?.step, SilentStep.quiet);
      expect(h?.deadZone, isFalse);
      final later = now + 245000;
      final h2 = w.update(nowMs: later, me: r('lead', 13, 50, later), others: [r('b', 12.5, 50, later), c]);
      expect(h2?.step, SilentStep.escalate);
      expect(h2?.message(), contains('Stop the group'));
    });

    test('my own phone had no link there: twice the wait, honest text, still escalates', () {
      final w = SilentRiderWatch();
      final dz = DeadZoneMemory()..note(lat0 + 6.4 / 111.32, lng0, sec(300));
      final now = sec(600);
      final c = r('ravi', 6, 45, now - 200000);
      SilentRiderHit? at(int t) => w.update(nowMs: t, me: r('lead', 10, 50, t), others: [r('b', 9.5, 50, t), c], deadZones: dz);
      expect(at(now), isNull, reason: '3 min 20 s of silence inside a known dead zone: not yet');
      final h = at(now + 170000); // 6 min 10 s
      expect(h?.step, SilentStep.quiet);
      expect(h?.deadZone, isTrue);
      expect(h?.message(), contains('no network'));
      expect(at(now + 170000 + 250000), isNull, reason: 'escalation waits 8 min in a dead zone');
      final e = at(now + 170000 + 490000);
      expect(e?.step, SilentStep.escalate, reason: 'a crash inside a dead zone must still reach the lead');
    });

    test('dead-zone memory: bounded, forgets after 90 min, only near', () {
      final dz = DeadZoneMemory();
      for (var i = 0; i < 500; i++) {
        dz.note(lat0 + i * 0.01, lng0, sec(i));
      }
      expect(dz.length, lessThanOrEqualTo(200));
      expect(dz.near(lat0 + 4.99, lng0, sec(500)), isTrue);
      expect(dz.near(lat0 + 4.99, lng0 + 0.1, sec(500)), isFalse);
      expect(dz.near(lat0 + 4.99, lng0, sec(500 + 91 * 60)), isFalse);
    });
  });

  test('sensor stream that goes silent is restarted, at most once a minute', () {
    final w = SensorStallWatch();
    expect(w.shouldRestart(sec(0), subscribed: false), isFalse);
    w.onSubscribed(sec(0));
    for (var s = 1; s <= 30; s++) {
      w.onBucket(sec(s));
      expect(w.shouldRestart(sec(s), subscribed: true), isFalse);
    }
    expect(w.shouldRestart(sec(44), subscribed: true), isFalse, reason: '14 s silent: not yet');
    expect(w.shouldRestart(sec(46), subscribed: true), isTrue);
    w.onSubscribed(sec(46));
    expect(w.shouldRestart(sec(70), subscribed: true), isFalse, reason: 'restarted 24 s ago: wait a minute');
    expect(w.shouldRestart(sec(107), subscribed: true), isTrue, reason: 'still silent a minute later');
    expect(w.stalls, 2);
    w.onSubscribed(sec(107));
    w.onBucket(sec(108));
    expect(w.shouldRestart(sec(110), subscribed: true), isFalse);
  });
}
