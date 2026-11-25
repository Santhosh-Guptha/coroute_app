import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/audio/jitter_profile.dart';
import 'package:coroute_app/domain/audio/windy_hands_free.dart';
import 'package:coroute_app/domain/expenses/expense_split.dart';
import 'package:coroute_app/domain/net/http_retry_policy.dart';

/// v3.64 field fixes from the 21 Nov ride: read retries (4G / proxy flaps), intercom while moving (jitter depth,
/// windy hands-free) and the expenses screen maths.
void main() {
  group('HttpRetryPolicy', () {
    test('a read is repeated once on temporary failures, with a 600-1500 ms pause', () {
      for (final st in [502, 503, 504]) {
        final d = HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, status: st, jitter01: 0);
        expect(d, const Duration(milliseconds: 600));
      }
      expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, timeout: true, jitter01: 1), const Duration(milliseconds: 1500));
      expect(HttpRetryPolicy.delayFor(method: 'get', attempt: 0, network: true), isNotNull);
      expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 1, status: 502), isNull, reason: 'only one repeat');
    });

    test('writes are never repeated; real errors are not repeated', () {
      for (final m in ['POST', 'PUT', 'PATCH', 'DELETE']) {
        expect(HttpRetryPolicy.delayFor(method: m, attempt: 0, status: 502), isNull);
        expect(HttpRetryPolicy.delayFor(method: m, attempt: 0, timeout: true), isNull);
      }
      for (final st in [400, 401, 403, 404, 409, 500]) {
        expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, status: st), isNull);
      }
    });

    test('429 honours a short Retry-After only', () {
      expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, status: 429, retryAfterS: 2, jitter01: 0), const Duration(seconds: 2));
      expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, status: 429, retryAfterS: 30), isNull);
      expect(HttpRetryPolicy.delayFor(method: 'GET', attempt: 0, status: 429), isNotNull);
    });
  });

  group('JitterProfile', () {
    test('a clean link keeps the short buffer', () {
      final p = JitterProfile();
      p.record(200, 2);
      expect(p.bounds.maxDelayMs, 120);
    });

    test('a lossy link (riding on 4G) deepens the next buffer, then recovers slowly', () {
      final p = JitterProfile();
      p.record(80, 20); // 20 % lost
      expect(p.bounds.maxDelayMs, 400);
      expect(p.bounds.minDelayMs, 120);
      p.record(100, 0);
      expect(p.bounds.maxDelayMs, greaterThanOrEqualTo(240), reason: 'one good stream does not undo a bad stretch');
      for (var i = 0; i < 10; i++) {
        p.record(100, 0);
      }
      expect(p.bounds.maxDelayMs, 120);
    });

    test('tiny streams say nothing', () {
      final p = JitterProfile();
      p.record(1, 3);
      expect(p.streams, 0);
      expect(p.bounds.maxDelayMs, 120);
    });
  });

  group('WindyHandsFreeDetector', () {
    test('fires once after a windy hands-free window', () {
      final d = WindyHandsFreeDetector(windowBlocks: 10, windShare: 0.35);
      var fired = 0;
      for (var i = 0; i < 30; i++) {
        if (d.add(wind: i % 2 == 0, handsFree: true)) fired++;
      }
      expect(fired, 1);
      expect(d.fired, isTrue);
      d.reset();
      expect(d.fired, isFalse);
    });

    test('calm air or push-to-talk never fires', () {
      final d = WindyHandsFreeDetector(windowBlocks: 10);
      for (var i = 0; i < 100; i++) {
        expect(d.add(wind: i % 10 == 0, handsFree: true), isFalse); // 10 % wind
      }
      final ptt = WindyHandsFreeDetector(windowBlocks: 10);
      for (var i = 0; i < 100; i++) {
        expect(ptt.add(wind: true, handsFree: false), isFalse);
      }
    });
  });

  group('expenses', () {
    test('weighted shares give out every paisa, ties to the lower id', () {
      final s = weightedShares(1000, {'b': 1, 'a': 2, 'c': 1});
      expect(s, {'a': 500, 'b': 250, 'c': 250});
      final t = weightedShares(100, {'x': 1, 'y': 1, 'z': 1});
      expect(t.values.fold<int>(0, (a, b) => a + b), 100);
      expect(t['x'], 34);
      expect(weightedShares(100, {'x': 0}), isEmpty);
      expect(weightedShares(0, {'x': 1}), isEmpty);
      expect(weightedShares(100, {'x': 1, 'y': 0}), {'x': 100});
    });

    test('kind from the text', () {
      expect(expenseKind('Petrol at HP'), 'fuel');
      expect(expenseKind('Dhaba lunch'), 'food');
      expect(expenseKind('ORR toll'), 'toll');
      expect(expenseKind('Homestay'), 'stay');
      expect(expenseKind('Puncture'), 'repair');
      expect(expenseKind('Gift'), 'other');
    });

    test('headline and my totals', () {
      expect(balanceHeadline(8000), ('You get back', 8000));
      expect(balanceHeadline(-125000), ('You owe', 125000));
      expect(balanceHeadline(0), ('All square', 0));
      const e1 = ExpenseItem(id: '1', what: 'Fuel', amount: 3000, paidBy: 'me', paidByName: 'Me', mine: true, shares: {'me': 1500, 'b': 1500}, createdAt: 0);
      const e2 = ExpenseItem(id: '2', what: 'Food', amount: 900, paidBy: 'b', paidByName: 'B', mine: false, shares: {'me': 300, 'b': 300, 'c': 300}, createdAt: 0);
      expect(myShareOf([e1, e2], 'me'), 1800);
      expect(iPaidOf([e1, e2], 'me'), 3000);
    });
  });
}
