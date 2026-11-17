import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/update/update_policy.dart';

void main() {
  const now = 1800000000000;
  UpdateStep d({int cur = 10035, int min = 60, int latest = 10035, bool busy = false, int dismissed = 0}) =>
      UpdatePolicy.decide(currentBuild: cur, minBuild: min, latestBuild: latest, rideBusy: busy, bannerDismissedAtMs: dismissed, nowMs: now);

  group('decide', () {
    test('up to date: nothing', () => expect(d(), UpdateStep.none));
    test('unknown build is never blocked', () => expect(d(cur: 0, min: 99999), UpdateStep.none));
    test('below minimum: force', () => expect(d(min: 10036, latest: 10036), UpdateStep.force));
    test('below minimum during a ride / SOS: only after the ride', () => expect(d(min: 10036, busy: true), UpdateStep.forceAfterRide));
    test('below latest: banner', () => expect(d(latest: 10040), UpdateStep.banner));
    test('banner never during a ride', () => expect(d(latest: 10040, busy: true), UpdateStep.none));
    test('closed banner stays closed a day', () {
      expect(d(latest: 10040, dismissed: now - const Duration(hours: 2).inMilliseconds), UpdateStep.none);
      expect(d(latest: 10040, dismissed: now - const Duration(hours: 25).inMilliseconds), UpdateStep.banner);
    });
    test('force wins over a closed banner', () => expect(d(min: 10036, latest: 10040, dismissed: now - 1000), UpdateStep.force));
    test('equal to minimum is fine', () => expect(d(min: 10035, latest: 10035), UpdateStep.none));
  });

  group('recheck', () {
    test('never asked: ask', () => expect(UpdatePolicy.shouldRecheck(lastCheckMs: 0, nowMs: now), isTrue));
    test('periodic every 6 h', () {
      expect(UpdatePolicy.shouldRecheck(lastCheckMs: now - const Duration(hours: 5).inMilliseconds, nowMs: now), isFalse);
      expect(UpdatePolicy.shouldRecheck(lastCheckMs: now - const Duration(hours: 6).inMilliseconds, nowMs: now), isTrue);
    });
    test('on resume after 10 min', () {
      expect(UpdatePolicy.shouldRecheck(lastCheckMs: now - const Duration(minutes: 3).inMilliseconds, nowMs: now, resumed: true), isFalse);
      expect(UpdatePolicy.shouldRecheck(lastCheckMs: now - const Duration(minutes: 11).inMilliseconds, nowMs: now, resumed: true), isTrue);
    });
    test('clock moved back: ask', () => expect(UpdatePolicy.shouldRecheck(lastCheckMs: now + 5000, nowMs: now), isTrue));
  });

  group('message', () {
    test('admin text wins, trimmed, max 200', () {
      expect(UpdatePolicy.message('  Fix  ', forced: true), 'Fix');
      expect(UpdatePolicy.message('x' * 300, forced: false).length, 200);
    });
    test('defaults', () {
      expect(UpdatePolicy.message('', forced: true), contains('too old'));
      expect(UpdatePolicy.message('', forced: false), contains('new version'));
    });
  });
}
