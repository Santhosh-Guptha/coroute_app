import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/emergency_roster.dart';
import 'package:coroute_app/domain/ride/group_safety_rider.dart';
import 'package:coroute_app/domain/ride/silent_rider_watch.dart';
import 'package:coroute_app/domain/safety/accel_bucket.dart';
import 'package:coroute_app/domain/safety/crash_detector.dart';
import 'package:coroute_app/domain/safety/emergency_texts.dart';
import 'package:coroute_app/domain/safety/mount_classifier.dart';
import 'package:coroute_app/domain/safety/phone_placement.dart';
import 'package:coroute_app/domain/safety/safety_drill.dart';
import 'package:coroute_app/domain/safety/sos_battery_reserve_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';

const int t0 = 1700000000000;
const double lat0 = 12.9716, lng0 = 77.5946;

/// A body-damped fall (phone in a pocket): riding 50 km/h, an impact of [peak] g with tilt, a stop
/// within 4 s and the phone lying still afterwards.
List<Object> dampedFall(double peak, {double tilt = 70}) {
  final out = <Object>[];
  TrackPoint fix(int s, double kmh, double northM) =>
      TrackPoint(ts: t0 + s * 1000, lat: lat0 + northM / 111320.0, lng: lng0, speedKmh: kmh, accuracyM: 5);
  AccelBucket b(int s, {double p = 1.5, double std = 0.3, double t = 0}) =>
      AccelBucket(tMs: t0 + s * 1000, peakG: p, meanG: 1.0, stdG: std, peakDynG: 0, peakGyroRadS: 0, tiltDeg: t, impactDurationMs: 0);
  for (var s = 0; s <= 30; s++) {
    out
      ..add(fix(s, 50, s * 50 / 3.6))
      ..add(b(s));
  }
  out.add(b(30, p: peak, std: 1.2));
  out
    ..add(fix(31, 30, 430))
    ..add(b(31, p: 2.0, std: 0.8, t: tilt))
    ..add(fix(32, 12, 440))
    ..add(b(32, p: 1.6, std: 0.6, t: tilt))
    ..add(fix(33, 3, 444))
    ..add(b(33, p: 1.2, std: 0.3, t: tilt));
  for (var s = 34; s <= 75; s++) {
    if (s.isEven) out.add(fix(s, 0, 445));
    out.add(b(s, p: 1.03, std: 0.02, t: tilt));
  }
  return out;
}

List<CrashEvent> run(CrashDetector d, List<Object> evs) {
  final r = <CrashEvent>[];
  for (final e in evs) {
    final ev = e is TrackPoint ? d.onFix(e) : d.onAccel(e as AccelBucket);
    if (ev != null) r.add(ev);
  }
  return r;
}

GroupSafetyRider rider(String id, {required int seen, double kmh = 50, double north = 0, String reason = ''}) =>
    GroupSafetyRider(userId: id, name: '$id Kumar', lat: lat0 + north / 111320.0, lng: lng0, speedKmh: kmh, lastSeenMs: seen, statusReason: reason);

void main() {
  group('C1 phone placement', () {
    test('choice wins; Automatic follows this ride, then the last ride; unknown is the plain rule', () {
      expect(PhonePlacementPolicy.effective(PhonePlacement.backpack, thisRide: MountKind.mounted), PhonePlacement.backpack);
      expect(PhonePlacementPolicy.effective(PhonePlacement.auto, thisRide: MountKind.pocket, lastRide: MountKind.mounted), PhonePlacement.pocket);
      expect(PhonePlacementPolicy.effective(PhonePlacement.auto, thisRide: MountKind.unknown, lastRide: MountKind.loose), PhonePlacement.tankBag);
      expect(PhonePlacementPolicy.effective(PhonePlacement.auto), PhonePlacement.mount);
    });

    test('the multiplier only ever makes detection more sensitive', () {
      for (final p in PhonePlacement.values) {
        final s = PhonePlacementPolicy.crashScale(p);
        expect(s <= 1.0 && s >= PhonePlacementPolicy.minScale, isTrue, reason: p.name);
      }
      expect(PhonePlacementPolicy.crashScale(PhonePlacement.mount), 1.0);
      expect(PhonePlacementPolicy.crashScale(PhonePlacement.pocket), lessThan(1.0));
      final d = CrashDetector()..setPlacementScale(5);
      expect(d.placementScale, 1.0, reason: 'never above 1.0 (less sensitive)');
      d.setPlacementScale(0.1);
      expect(d.placementScale, 0.8);
      d.setPlacementScale(double.nan);
      expect(d.placementScale, 1.0);
    });

    test('a body-damped 3.6 g frontal fall (bike upright, abrupt stop): missed by the mount rule, caught in a pocket', () {
      final pocket = CrashDetector()..setPlacementScale(PhonePlacementPolicy.crashScale(PhonePlacement.pocket));
      expect(run(pocket, dampedFall(3.6, tilt: 0)), hasLength(1));
      expect(run(CrashDetector(), dampedFall(3.6, tilt: 0)), isEmpty, reason: 'the mount rule (4.0 g) misses the cushioned peak');
    });

    test('pocket setting keeps the false-alarm guards: a 4 g pothole while riding on is not a crash', () {
      final pocket = CrashDetector()..setPlacementScale(PhonePlacementPolicy.crashScale(PhonePlacement.pocket));
      final evs = <Object>[];
      for (var s = 0; s <= 70; s++) {
        evs
          ..add(TrackPoint(ts: t0 + s * 1000, lat: lat0 + (s * 50 / 3.6) / 111320.0, lng: lng0, speedKmh: 50, accuracyM: 5))
          ..add(AccelBucket(tMs: t0 + s * 1000, peakG: s == 30 ? 4.0 : 1.5, meanG: 1.0, stdG: s == 30 ? 1.0 : 0.3, peakDynG: 0, peakGyroRadS: 0, tiltDeg: 0, impactDurationMs: 0));
      }
      expect(run(pocket, evs), isEmpty);
    });

    test('pocket setting keeps the parked-drop guard: an 8 g drop while standing is not a crash', () {
      final pocket = CrashDetector()..setPlacementScale(0.8);
      final evs = <Object>[];
      for (var s = 0; s <= 60; s++) {
        if (s % 5 == 0) evs.add(TrackPoint(ts: t0 + s * 1000, lat: lat0, lng: lng0, speedKmh: 0, accuracyM: 5));
        evs.add(AccelBucket(tMs: t0 + s * 1000, peakG: s == 20 ? 8.0 : 1.02, meanG: 1.0, stdG: s == 20 ? 2.0 : 0.02, peakDynG: 0, peakGyroRadS: 0, tiltDeg: 0, impactDurationMs: 0));
      }
      expect(run(pocket, evs), isEmpty);
    });
  });

  group('C4 texts in a long dead zone', () {
    test('retries cover about 2 hours and stop after the last delay', () {
      final total = EmergencyTextPolicy.retryDelays.fold<Duration>(Duration.zero, (a, b) => a + b);
      expect(total >= const Duration(minutes: 100), isTrue);
      expect(total <= EmergencyTextPolicy.maxIncidentAge, isTrue);
      expect(EmergencyTextPolicy.retryAfter(EmergencyTextPolicy.retryDelays.length + 1, EmergencyTextPolicy.errorNoService), isNull);
      expect(EmergencyTextPolicy.retryAfter(1, EmergencyTextPolicy.errorNoPermission), isNull, reason: 'no permission is never retried');
    });
  });

  group('C9 battery almost empty', () {
    test('once per ride at 5 % or less, never while charging or outside a ride', () {
      final p = SosBatteryReservePolicy();
      expect(p.claimLastWords('g1', percent: 6, charging: false, rideActive: true), isFalse);
      expect(p.claimLastWords('g1', percent: 5, charging: true, rideActive: true), isFalse);
      expect(p.claimLastWords('g1', percent: 4, charging: false, rideActive: false), isFalse);
      expect(p.claimLastWords('g1', percent: 5, charging: false, rideActive: true), isTrue);
      expect(p.claimLastWords('g1', percent: 3, charging: false, rideActive: true), isFalse, reason: 'once per ride');
      expect(p.claimLastWords('g2', percent: 3, charging: false, rideActive: true), isTrue, reason: 'a new ride');
    });

    test('the text is its own incident: it never closes an open SOS and goes out once', () {
      final l = EmergencyTextLedger.empty();
      const c = [RosterContact(name: 'Mom', phone: '+919000000001')];
      final sos = l.planAlert(incident: 'sos-1', contacts: c, body: 'SOS', nowMs: t0);
      expect(sos, hasLength(1));
      final b = l.planBattery(rideKey: 'g1', contacts: c, body: EmergencyTexts.batteryLow(name: 'Ravi', lat: 1, lng: 2, at: DateTime(2026, 11, 19, 18, 5)), nowMs: t0 + 1000);
      expect(b, hasLength(1));
      expect(b.single.kind, EmergencyTextKind.battery);
      expect(b.single.body, contains('This is not an SOS'));
      expect(l.openIncident, 'sos-1', reason: 'the SOS stays open for its "safe now"');
      expect(l.planBattery(rideKey: 'g1', contacts: c, body: 'x', nowMs: t0 + 2000), isEmpty);
    });
  });

  group('C8 silent rider (lead / sweep)', () {
    const now = t0 + 3600000;
    test('a quiet phone in a riding group: card, then escalation, then cleared when heard', () {
      final w = SilentRiderWatch();
      final me = rider('me', seen: now);
      final others = [rider('a', seen: now - 5000), rider('b', seen: now - 4000), rider('ravi', seen: now - 4 * 60000, north: -2100)];
      final h1 = w.update(nowMs: now, me: me, others: others);
      expect(h1?.step, SilentStep.quiet);
      expect(h1!.title, contains('ravi'));
      expect(w.update(nowMs: now + 60000, me: me, others: others), isNull, reason: 'not again at once');
      final t2 = now + 5 * 60000;
      final h2 = w.update(nowMs: t2, me: rider('me', seen: t2), others: [rider('a', seen: t2), rider('b', seen: t2), rider('ravi', seen: now - 4 * 60000, north: -2100)]);
      expect(h2?.step, SilentStep.escalate);
      // Heard again.
      final back = [rider('a', seen: now + 6 * 60000), rider('b', seen: now + 6 * 60000), rider('ravi', seen: now + 6 * 60000)];
      expect(w.update(nowMs: now + 6 * 60000, me: rider('me', seen: now + 6 * 60000), others: back), isNull);
    });

    test('no card when the group is parked, the rider gave a reason, or an emergency is open', () {
      final w = SilentRiderWatch();
      final parked = [rider('a', seen: now, kmh: 0), rider('b', seen: now, kmh: 0), rider('ravi', seen: now - 10 * 60000)];
      expect(w.update(nowMs: now, me: rider('me', seen: now, kmh: 0), others: parked), isNull);
      final reason = [rider('a', seen: now), rider('b', seen: now), rider('ravi', seen: now - 10 * 60000, reason: 'FUELING')];
      expect(w.update(nowMs: now, me: rider('me', seen: now), others: reason), isNull);
      final quiet = [rider('a', seen: now), rider('b', seen: now), rider('ravi', seen: now - 10 * 60000)];
      expect(w.update(nowMs: now, me: rider('me', seen: now), others: quiet, emergencyOpen: true), isNull);
    });

    test('a slow group waits longer (6 min) before calling a phone quiet', () {
      final w = SilentRiderWatch();
      final slow = [rider('a', seen: now, kmh: 20), rider('b', seen: now, kmh: 20), rider('ravi', seen: now - 4 * 60000)];
      expect(w.update(nowMs: now, me: rider('me', seen: now, kmh: 20), others: slow), isNull);
      final later = [rider('a', seen: now, kmh: 20), rider('b', seen: now, kmh: 20), rider('ravi', seen: now - 7 * 60000)];
      expect(w.update(nowMs: now, me: rider('me', seen: now, kmh: 20), others: later)?.step, SilentStep.quiet);
    });
  });

  group('C22 safety drill', () {
    test('issues, what would happen, and the monthly reminder', () {
      const ok = DrillInputs(hasEmergencyContact: true, contactCount: 1, sensorAvailable: true, crashDetectionOn: true, hasMedicalId: true, textsAllowed: true, inGroupRide: true);
      expect(SafetyDrill.issues(ok), isEmpty);
      const bad = DrillInputs(hasEmergencyContact: false, sensorAvailable: false, crashDetectionOn: false, hasMedicalId: false, textsAllowed: false);
      expect(SafetyDrill.issues(bad).first, DrillIssue.noContact);
      expect(SafetyDrill.whatWouldHappen(ok).join(' '), contains('text with your location'));
      expect(SafetyDrill.whatWouldHappen(ok).join(' '), contains('group'));
      expect(SafetyDrill.due(null, t0), isTrue);
      expect(SafetyDrill.due(t0, t0 + 10 * 86400000), isFalse);
      expect(SafetyDrill.due(t0, t0 + 31 * 86400000), isTrue);
      expect(SafetyDrill.lastLine(t0, t0 + 3 * 86400000), 'Last drill: 3 days ago');
    });
  });
}
