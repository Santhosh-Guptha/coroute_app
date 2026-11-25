// v3.57.4 ride survivability (docs/safety_audit_survivability_v3574.md): the pure rules.
// Run without Flutter: tool/pure_dart_test/run.sh test/ride_survivability_3574_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/net/outbox_eviction.dart';
import 'package:coroute_app/domain/ride/offline_ride_restore.dart';
import 'package:coroute_app/domain/safety/emergency_contact_check.dart';
import 'package:coroute_app/domain/tracking/tracking_watchdog.dart';

void main() {
  group('TrackingWatchdog (a silent failure is never invisible)', () {
    const t0 = 1000000;

    test('beats arriving: no fault; the first beat has a minute to arrive', () {
      expect(TrackingWatchdog.assess(nowMs: t0 + 30000, serviceStartedMs: t0), TrackingFault.none);
      final beat = TrackingBeat(atMs: t0 + 45000);
      expect(TrackingWatchdog.assess(nowMs: t0 + 59000, serviceStartedMs: t0, lastBeat: beat), TrackingFault.none);
    });

    test('no beat for 60 s (app swiped away / closed by the phone): appStopped', () {
      final beat = TrackingBeat(atMs: t0);
      expect(TrackingWatchdog.assess(nowMs: t0 + 59999, serviceStartedMs: t0 - 5000, lastBeat: beat), TrackingFault.none);
      expect(TrackingWatchdog.assess(nowMs: t0 + 60000, serviceStartedMs: t0 - 5000, lastBeat: beat), TrackingFault.appStopped);
      // The app never sent one at all (the engine died right after the service started).
      expect(TrackingWatchdog.assess(nowMs: t0 + 61000, serviceStartedMs: t0), TrackingFault.appStopped);
    });

    test('not a live ride, or a clock that jumped back: never a fault', () {
      final idle = TrackingBeat(atMs: t0, live: false);
      expect(TrackingWatchdog.assess(nowMs: t0 + 600000, serviceStartedMs: t0, lastBeat: idle), TrackingFault.none);
      final beat = TrackingBeat(atMs: t0);
      expect(TrackingWatchdog.assess(nowMs: t0 - 3600000, serviceStartedMs: t0, lastBeat: beat), TrackingFault.none);
    });

    test('location off / permission lost after 30 s; a silent GPS only after 3 min while moving', () {
      TrackingFault f(int gps, String why) =>
          TrackingWatchdog.assess(nowMs: t0 + 1000, serviceStartedMs: t0 - 100000, lastBeat: TrackingBeat(atMs: t0, gpsSilentS: gps, reason: why));
      expect(f(29, 'off'), TrackingFault.none);
      expect(f(30, 'off'), TrackingFault.locationOff);
      expect(f(45, 'perm'), TrackingFault.permissionLost);
      expect(f(179, ''), TrackingFault.none, reason: 'a tunnel is not a fault');
      expect(f(180, ''), TrackingFault.gpsSilent);
      expect(f(-1, ''), TrackingFault.none, reason: 'parked: no fixes by design');
    });

    test('gpsSilentSeconds: parked is not judged; lost location counts from when it was lost', () {
      expect(TrackingWatchdog.gpsSilentSeconds(nowMs: t0 + 200000, expectFixes: false, locationLost: false, lastFixMs: t0, trackingSinceMs: t0), -1);
      expect(TrackingWatchdog.gpsSilentSeconds(nowMs: t0 + 200000, expectFixes: true, locationLost: false, lastFixMs: t0, trackingSinceMs: t0 - 5000), 200);
      expect(TrackingWatchdog.gpsSilentSeconds(nowMs: t0 + 90000, expectFixes: true, locationLost: false, lastFixMs: 0, trackingSinceMs: t0), 90,
          reason: 'no fix yet this ride: counted from the start of tracking');
      expect(TrackingWatchdog.gpsSilentSeconds(nowMs: t0 + 40000, expectFixes: false, locationLost: true, lastFixMs: t0 - 500000, trackingSinceMs: t0 - 900000, lostSinceMs: t0), 40);
      expect(TrackingWatchdog.gpsSilentSeconds(nowMs: t0 - 1, expectFixes: true, locationLost: false, lastFixMs: t0, trackingSinceMs: t0), -1, reason: 'clock went back');
    });

    test('rings at once for a new fault, again every 10 min, three times in all', () {
      bool ring(TrackingFault f, TrackingFault last, int lastMs, int rings, int now) =>
          TrackingWatchdog.shouldRing(fault: f, lastRungFault: last, lastRungMs: lastMs, rings: rings, nowMs: now);
      expect(ring(TrackingFault.appStopped, TrackingFault.none, 0, 0, t0), isTrue);
      expect(ring(TrackingFault.appStopped, TrackingFault.appStopped, t0, 1, t0 + 5 * 60000), isFalse);
      expect(ring(TrackingFault.appStopped, TrackingFault.appStopped, t0, 1, t0 + 10 * 60000), isTrue);
      expect(ring(TrackingFault.appStopped, TrackingFault.appStopped, t0, 3, t0 + 60 * 60000), isFalse);
      expect(ring(TrackingFault.locationOff, TrackingFault.appStopped, t0, 3, t0 + 1000), isTrue, reason: 'a different fault rings');
      expect(ring(TrackingFault.none, TrackingFault.appStopped, t0, 1, t0 + 99 * 60000), isFalse);
    });

    test('the words are honest: what stopped, never "SOS sent"', () {
      for (final f in TrackingFault.values) {
        final n = TrackingWatchdog.noticeFor(f);
        if (f == TrackingFault.none) {
          expect(n, isNull);
          continue;
        }
        expect(n!.title.isNotEmpty && n.body.isNotEmpty, isTrue);
        expect('${n.title} ${n.body}'.toLowerCase().contains('sos'), isFalse);
      }
      expect(TrackingWatchdog.noticeFor(TrackingFault.appStopped)!.body, contains('crash detection is off'));
    });

    test('beat wire form crosses the isolate port; other data is ignored', () {
      final b = TrackingBeat.fromWire(const TrackingBeat(atMs: 5, live: true, gpsSilentS: 42, reason: 'off').toWire());
      expect(b!.gpsSilentS, 42);
      expect(b.reason, 'off');
      expect(b.live, isTrue);
      expect(TrackingBeat.fromWire('sos'), isNull);
      expect(TrackingBeat.fromWire(const {'k': 'other'}), isNull);
      expect(TrackingBeat.fromWire(const {'k': 'hb', 'why': 'weird', 'gps': 'x'})!.reason, '');
    });
  });

  group('OutboxEviction (long dead zone, full outbox)', () {
    test('chatter goes first, oldest of the least important kind', () {
      expect(OutboxEviction.indexToDrop(['REPORT_DOWN', 'CHAT', 'WAVE', 'CHAT']), 2);
      expect(OutboxEviction.indexToDrop(['CHECK_IN', 'CHAT', 'STATUS', 'CHAT']), 1);
      expect(OutboxEviction.indexToDrop(['ROAD_HAZARD', 'ROLE_SET', 'ROAD_HAZARD']), 0);
    });

    test('a safety message is dropped only when nothing else is left, the least critical first', () {
      expect(OutboxEviction.indexToDrop(['REPORT_DOWN', 'CHECK_IN', 'STOP_VISITED']), 2);
      expect(OutboxEviction.indexToDrop(['REPORT_DOWN', 'CHECK_IN', 'WAIT', 'ASSIST_ANSWER']), 2);
      expect(OutboxEviction.indexToDrop(['REPORT_DOWN', 'REPORT_DOWN']), 0);
      expect(OutboxEviction.indexToDrop(const []), -1);
      expect(OutboxEviction.isSafety('REPORT_DOWN') && OutboxEviction.isSafety('CHECK_IN') && OutboxEviction.isSafety('SOS_RESPOND'), isTrue);
      expect(OutboxEviction.isSafety('CHAT') || OutboxEviction.isSafety('SOMETHING_NEW'), isFalse);
    });

    test('100 chats and one rider-down report: the report survives every eviction', () {
      final box = <String>['REPORT_DOWN', for (var i = 0; i < 100; i++) 'CHAT'];
      while (box.length > 1) {
        box.removeAt(OutboxEviction.indexToDrop(box));
      }
      expect(box, ['REPORT_DOWN']);
    });
  });

  group('EmergencyContactCheck (pre-ride phone check)', () {
    test('missing, too short, own number, ok', () {
      expect(EmergencyContactCheck.assess(contact: null), EmergencyContactState.missing);
      expect(EmergencyContactCheck.assess(contact: '  '), EmergencyContactState.missing);
      expect(EmergencyContactCheck.assess(contact: '98765'), EmergencyContactState.tooShort);
      expect(EmergencyContactCheck.assess(contact: '+91 98765 43210', ownPhone: '09876543210'), EmergencyContactState.ownNumber);
      expect(EmergencyContactCheck.assess(contact: '+91 98765 43210', ownPhone: '+91 90000 00001'), EmergencyContactState.ok);
      expect(EmergencyContactCheck.assess(contact: '9876543210', ownPhone: ''), EmergencyContactState.ok);
    });

    test('every state has plain words; ok names the contact', () {
      for (final s in EmergencyContactState.values) {
        expect(EmergencyContactCheck.detail(s).isNotEmpty, isTrue);
      }
      expect(EmergencyContactCheck.detail(EmergencyContactState.ok, name: 'Amma'), contains('Amma'));
      expect(EmergencyContactCheck.detail(EmergencyContactState.ownNumber), contains('your own number'));
    });
  });

  group('OfflineRideRestore (app restarted with no signal mid-ride)', () {
    const now = 2000000000;
    bool ok({String? saved = 'G1', String? snap = 'G1', String? status = 'STARTED', int at = now - 600000}) =>
        OfflineRideRestore.usable(savedGroupId: saved, snapshotGroupId: snap, tripStatus: status, snapshotAtMs: at, nowMs: now);

    test('the same live ride, saved within a day: resumed', () {
      expect(ok(), isTrue);
      expect(ok(status: 'PAUSED'), isTrue);
      expect(ok(at: now - OfflineRideRestore.maxAgeMs), isTrue);
    });

    test('another ride, a ride not live, a stale or missing copy: not resumed', () {
      expect(ok(snap: 'G2'), isFalse);
      expect(ok(saved: null), isFalse);
      expect(ok(saved: ''), isFalse);
      expect(ok(status: 'PLANNING'), isFalse, reason: 'a plan is never a live ride');
      expect(ok(status: 'ENDED'), isFalse);
      expect(ok(at: now - OfflineRideRestore.maxAgeMs - 1), isFalse);
      expect(ok(at: 0), isFalse);
      expect(ok(at: now + 30000), isTrue, reason: 'a small clock step back is tolerated');
      expect(ok(at: now + 3600000), isFalse);
    });

    test('saved at most every 5 min, and at once when the ride state changes', () {
      expect(OfflineRideRestore.dueToSave(lastSavedMs: 0, nowMs: now), isTrue);
      expect(OfflineRideRestore.dueToSave(lastSavedMs: now - 60000, nowMs: now), isFalse);
      expect(OfflineRideRestore.dueToSave(lastSavedMs: now - 60000, nowMs: now, stateChanged: true), isTrue);
      expect(OfflineRideRestore.dueToSave(lastSavedMs: now - OfflineRideRestore.saveEveryMs, nowMs: now), isTrue);
    });

    test('the copy never carries chat or alerts; the route goes only when it is too large', () {
      final convoy = <String, dynamic>{
        'groupId': 'G1', 'tripStatus': 'STARTED', 'riders': {'u1': {'name': 'A'}},
        'messages': [1, 2], 'activeAlerts': [1], 'waitRequests': [1], 'pendingMembers': [1], 'routeBreadcrumbs': [1],
        'route': {'points': List.filled(10, 1)},
      };
      final small = OfflineRideRestore.trim(convoy, sizeOf: (m) => 1000);
      for (final k in OfflineRideRestore.droppedKeys) {
        expect(small.containsKey(k), isFalse, reason: k);
      }
      expect(small.containsKey('route'), isTrue);
      expect(small['riders'], isNotNull);
      final big = OfflineRideRestore.trim(convoy, sizeOf: (m) => 999999);
      expect(big.containsKey('route'), isFalse);
      expect(convoy.containsKey('messages'), isTrue, reason: 'the live model is not touched');
    });
  });
}
