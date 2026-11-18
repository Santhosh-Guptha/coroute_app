import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/ride/ride_lifecycle.dart';
import 'package:coroute_app/domain/ride/moving_detector.dart';

void main() {
  group('RideLifecycle', () {
    test('moves match the gateway', () {
      expect(RideLifecycle.canMove('PLANNING', 'STARTED'), isTrue);
      expect(RideLifecycle.canMove('PLANNING', 'PAUSED'), isFalse);
      expect(RideLifecycle.canMove('PLANNING', 'ENDED'), isTrue, reason: 'cancel a planned ride');
      expect(RideLifecycle.canMove('STARTED', 'PAUSED'), isTrue);
      expect(RideLifecycle.canMove('PAUSED', 'STARTED'), isTrue);
      expect(RideLifecycle.canMove('STARTED', 'PLANNING'), isFalse);
      expect(RideLifecycle.canMove('PAUSED', 'PAUSED'), isTrue, reason: 'repeat = no-op');
      expect(RideLifecycle.canMove('ENDED', 'STARTED'), isFalse);
    });
    test('primary action per stage; members get none', () {
      expect(RideLifecycle.primaryAction('PLANNING', isLead: true)!.label, 'Start ride');
      expect(RideLifecycle.primaryAction('STARTED', isLead: true)!.status, 'PAUSED');
      expect(RideLifecycle.primaryAction('PAUSED', isLead: true)!.label, 'Resume');
      expect(RideLifecycle.primaryAction('PLANNING', isLead: false), isNull);
      expect(RideLifecycle.primaryAction('ENDED', isLead: true), isNull);
    });
    test('status line: one rider is just a ride; scheduled start; waiting', () {
      final now = DateTime(2026, 11, 18, 9);
      expect(RideLifecycle.statusLine('STARTED', riders: 1, now: now), contains('group ride when someone joins'));
      expect(RideLifecycle.statusLine('STARTED', riders: 4, now: now), '4 riders');
      final at = DateTime(2026, 11, 19, 7, 30).millisecondsSinceEpoch;
      expect(RideLifecycle.statusLine('PLANNING', riders: 1, scheduledAt: at, now: now), 'Starts tomorrow 7:30 AM');
      expect(RideLifecycle.statusLine('PLANNING', riders: 2, now: now), 'Waiting for the host to start');
      expect(RideLifecycle.statusLine('PLANNING', riders: 2, now: now, isLead: true), startsWith('Not started'));
      final past = DateTime(2026, 11, 18, 8).millisecondsSinceEpoch;
      expect(RideLifecycle.statusLine('PLANNING', riders: 2, scheduledAt: past, now: now), startsWith('Start time passed'));
    });
    test('riding time leaves pauses out', () {
      expect(RideLifecycle.ridingMs(startedAt: 0, pausedTotalMs: 0, nowMs: 100), 0);
      expect(RideLifecycle.ridingMs(startedAt: 1000, pausedTotalMs: 200, nowMs: 2000), 800);
      expect(RideLifecycle.ridingMs(startedAt: 1000, pausedTotalMs: 200, pausedAt: 1900, nowMs: 2000), 700);
    });
    test('schedule window', () {
      final now = DateTime(2026, 11, 18, 9);
      expect(RideLifecycle.cleanSchedule(now.add(const Duration(days: 2)), now), isNotNull);
      expect(RideLifecycle.cleanSchedule(now.add(const Duration(days: 61)), now), isNull);
      expect(RideLifecycle.cleanSchedule(now.subtract(const Duration(hours: 1)), now), isNull);
      expect(RideLifecycle.cleanSchedule(null, now), isNull);
    });
  });

  group('MovingDetector', () {
    // ~0.000139 deg lat ≈ 15.5 m: 5 s fixes at ~11 m/s (40 km/h).
    test('sustained speed for 60 s asks once', () {
      final d = MovingDetector(distanceM: 100000);
      var asked = 0;
      for (var i = 0; i <= 13; i++) {
        if (d.feed(lat: 17.0 + i * 0.0005, lng: 78.0, speedKmh: 40, nowMs: i * 5000)) asked++;
      }
      expect(asked, 1);
      expect(d.asking, isTrue);
    });
    test('short burst or walking never asks', () {
      final d = MovingDetector();
      var asked = false;
      for (var i = 0; i < 6; i++) {
        asked |= d.feed(lat: 17.0 + i * 0.00002, lng: 78.0, speedKmh: 30, nowMs: i * 5000);
      }
      for (var i = 6; i < 40; i++) {
        asked |= d.feed(lat: 17.0 + i * 0.00002, lng: 78.0, speedKmh: 5, nowMs: i * 5000);
      }
      expect(asked, isFalse);
    });
    test('300 m from the start asks, even slowly', () {
      final d = MovingDetector();
      expect(d.feed(lat: 17.0, lng: 78.0, speedKmh: 0, nowMs: 0), isFalse);
      expect(d.feed(lat: 17.0035, lng: 78.0, speedKmh: 10, nowMs: 60000), isTrue);
    });
    test('Not yet snoozes 10 minutes, then asks again', () {
      final d = MovingDetector();
      d.feed(lat: 17.0, lng: 78.0, speedKmh: 0, nowMs: 0);
      expect(d.feed(lat: 17.0035, lng: 78.0, speedKmh: 10, nowMs: 60000), isTrue);
      d.notYet(60000);
      expect(d.feed(lat: 17.008, lng: 78.0, speedKmh: 10, nowMs: 120000), isFalse, reason: 'snoozed');
      expect(d.feed(lat: 17.012, lng: 78.0, speedKmh: 10, nowMs: 60000 + 10 * 60000 + 1000), isTrue);
    });
    test('GPS jumps and poor fixes are ignored', () {
      final d = MovingDetector();
      d.feed(lat: 17.0, lng: 78.0, speedKmh: 0, nowMs: 0);
      expect(d.feed(lat: 18.0, lng: 78.0, speedKmh: 0, nowMs: 5000), isFalse, reason: '111 km in 5 s');
      expect(d.feed(lat: 17.01, lng: 78.0, speedKmh: 0, nowMs: 10000, accuracyM: 200), isFalse);
      expect(d.feed(lat: 0, lng: 0, speedKmh: 50, nowMs: 15000), isFalse);
    });
    test('reset forgets', () {
      final d = MovingDetector();
      d.feed(lat: 17.0, lng: 78.0, speedKmh: 0, nowMs: 0);
      d.feed(lat: 17.0035, lng: 78.0, speedKmh: 10, nowMs: 60000);
      d.reset();
      expect(d.asking, isFalse);
      expect(d.feed(lat: 17.0035, lng: 78.0, speedKmh: 0, nowMs: 70000), isFalse);
    });
  });
}
