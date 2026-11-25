import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/net/offline_policy.dart';

// v3.57.8 offline sync: which reads are saved, which writes may wait, folding, backoff, replay outcomes.
PendingWrite w(String id, String method, String path, {Map<String, dynamic>? body, String user = 'u1', int at = 1000}) {
  final rule = OfflinePolicy.writeRule(method, path)!;
  return PendingWrite(id: id.padRight(16, 'x'), userKey: user, method: method, path: path, body: body, createdAt: at, label: rule.label, coalesceKey: rule.coalesceKey, merge: rule.merge);
}

void main() {
  group('which writes may wait offline', () {
    test('rider changes queue; rides, SOS, auth, payments, admin never do', () {
      for (final (m, p) in [
        ('PATCH', '/me'),
        ('POST', '/trips/TRP-ABCD2345/rsvp'),
        ('PUT', '/trips/TRP-ABCD2345/checks'),
        ('POST', '/chats/tc_abcd2345/messages'),
        ('POST', '/convoys/GRP-AB12/expenses'),
        ('PUT', '/convoys/GRP-AB12/expenses/e1'),
        ('DELETE', '/convoys/GRP-AB12/expenses/e1'),
        ('POST', '/convoys/GRP-AB12/expenses/settle'),
        ('POST', '/places/reviews'),
        ('POST', '/crews/c1/polls/p1/vote'),
        ('PUT', '/me/push-prefs'),
      ]) {
        expect(OfflinePolicy.writeRule(m, p), isNotNull, reason: '$m $p');
      }
      for (final (m, p) in [
        ('POST', '/convoys'),
        ('POST', '/convoys/join'),
        ('POST', '/convoys/GRP-AB12/status'),
        ('POST', '/convoys/GRP-AB12/sos'),
        ('POST', '/convoys/GRP-AB12/leave'),
        ('POST', '/auth/login'),
        ('POST', '/me/password'),
        ('POST', '/trips/TRP-ABCD2345/start'),
        ('POST', '/trips/TRP-ABCD2345/join-live'),
        ('POST', '/membership/members/invite'),
        ('PUT', '/admin/explore/config'),
        ('DELETE', '/me'),
        ('GET', '/me'),
      ]) {
        expect(OfflinePolicy.writeRule(m, p), isNull, reason: '$m $p');
      }
    });
    test('query strings are ignored for matching', () {
      expect(OfflinePolicy.writeRule('POST', '/places/reviews?x=1'), isNotNull);
    });
  });

  group('which reads are saved', () {
    test('own data yes; admin, auth, medical, live ride no', () {
      for (final p in ['/me', '/trips?scope=upcoming', '/trips/TRP-ABCD2345', '/chats', '/chats/tc_x/messages', '/friends', '/crews/c1', '/convoys/G1/expenses', '/leaderboard?scope=week']) {
        expect(OfflinePolicy.cacheableRead(p), isTrue, reason: p);
      }
      for (final p in ['/admin/stats', '/auth/sessions', '/convoys/active', '/convoys/G1', '/convoys/G1/emergency-roster', '/me/medical', '/health/live', '/me/coupons', '/geo/route']) {
        expect(OfflinePolicy.cacheableRead(p), isFalse, reason: p);
      }
    });
    test('personal fields are stripped at any depth', () {
      final out = OfflinePolicy.stripSensitive({
        'userId': 'u1', 'name': 'Haswanth', 'phone': '9876543210', 'email': 'a@b.c',
        'riders': [
          {'firstName': 'Kiran', 'emergencyContact': '1234567890', 'medical': {'bloodGroup': 'O+'}},
        ],
        'nested': {'token': 'abc', 'ok': true},
      });
      final text = jsonEncode(out);
      expect(text, isNot(contains('9876543210')));
      expect(text, isNot(contains('a@b.c')));
      expect(text, isNot(contains('1234567890')));
      expect(text, isNot(contains('O+')));
      expect(text, isNot(contains('abc')));
      expect((out as Map)['name'], 'Haswanth');
      expect(((out['riders'] as List).first as Map)['firstName'], 'Kiran');
    });
    test('cache keys are per rider', () {
      expect(OfflinePolicy.cacheKey('u1', '/me'), isNot(OfflinePolicy.cacheKey('u2', '/me')));
    });
  });

  group('folding the queue', () {
    test('append keeps every chat message in order', () {
      var q = <PendingWrite>[];
      q = OfflinePolicy.add(q, w('a', 'POST', '/chats/c/messages', body: {'text': '1'}))!;
      q = OfflinePolicy.add(q, w('b', 'POST', '/chats/c/messages', body: {'text': '2'}))!;
      expect(q.map((x) => x.body!['text']).toList(), ['1', '2']);
    });
    test('last answer wins (RSVP going then declined)', () {
      var q = <PendingWrite>[];
      q = OfflinePolicy.add(q, w('a', 'POST', '/trips/TRP-ABCD2345/rsvp', body: {'rsvp': 'going'}))!;
      q = OfflinePolicy.add(q, w('b', 'POST', '/trips/TRP-ABCD2345/rsvp', body: {'rsvp': 'declined'}))!;
      expect(q.length, 1);
      expect(q.single.body!['rsvp'], 'declined');
    });
    test('fields merge (checklist ticks, profile)', () {
      var q = <PendingWrite>[];
      q = OfflinePolicy.add(q, w('a', 'PUT', '/trips/TRP-ABCD2345/checks', body: {'checks': {'gear': true}}))!;
      q = OfflinePolicy.add(q, w('b', 'PATCH', '/me', body: {'name': 'A'}))!;
      q = OfflinePolicy.add(q, w('c', 'PATCH', '/me', body: {'vehicleNo': 'TS09'}))!;
      expect(q.length, 2);
      expect(q.last.body, {'name': 'A', 'vehicleNo': 'TS09'});
    });
    test('an expense edited then deleted offline = only the delete', () {
      var q = <PendingWrite>[];
      q = OfflinePolicy.add(q, w('a', 'PUT', '/convoys/G/expenses/e1', body: {'amount': 100}))!;
      q = OfflinePolicy.add(q, w('b', 'DELETE', '/convoys/G/expenses/e1'))!;
      expect(q.single.method, 'DELETE');
    });
    test('a write already tried, a failed one, or another rider are never folded', () {
      var q = <PendingWrite>[w('a', 'PATCH', '/me', body: {'name': 'A'}).copyWith(attempts: 1)];
      q = OfflinePolicy.add(q, w('b', 'PATCH', '/me', body: {'name': 'B'}))!;
      expect(q.length, 2, reason: 'the first may already be on the gateway: its key keeps it safe, the second follows');
      q = OfflinePolicy.add(q, w('c', 'PATCH', '/me', body: {'name': 'C'}, user: 'u2'))!;
      expect(q.length, 3);
    });
    test('a full queue drops the oldest failed item, else refuses', () {
      final full = [for (var i = 0; i < OfflinePolicy.maxQueue; i++) w('k$i', 'POST', '/chats/c/messages', body: {'text': '$i'})];
      expect(OfflinePolicy.add(full, w('new', 'POST', '/chats/c/messages')), isNull);
      final withFailed = [...full]..[3] = full[3].copyWith(state: PendingState.failed);
      final next = OfflinePolicy.add(withFailed, w('new', 'POST', '/chats/c/messages'))!;
      expect(next.length, OfflinePolicy.maxQueue);
      expect(next.any((x) => x.failed), isFalse);
    });
  });

  group('replays', () {
    test('outcomes', () {
      expect(OfflinePolicy.classify(200), ReplayOutcome.done);
      expect(OfflinePolicy.classify(201), ReplayOutcome.done);
      for (final s in [0, 401, 408, 425, 429, 500, 502, 503, 504]) {
        expect(OfflinePolicy.classify(s), ReplayOutcome.retryLater, reason: '$s');
      }
      expect(OfflinePolicy.classify(409, 'IDEMPOTENCY_IN_PROGRESS'), ReplayOutcome.retryLater);
      for (final s in [400, 403, 404, 409, 422]) {
        expect(OfflinePolicy.classify(s), ReplayOutcome.failed, reason: '$s');
      }
    });
    test('backoff grows to 10 minutes', () {
      expect(OfflinePolicy.backoff(0), const Duration(seconds: 5));
      expect(OfflinePolicy.backoff(1), const Duration(seconds: 15));
      expect(OfflinePolicy.backoff(3), const Duration(seconds: 135));
      expect(OfflinePolicy.backoff(20), const Duration(minutes: 10));
    });
    test('stored items survive a restart; bad ones are dropped', () {
      final x = w('abcdefghijklmnop', 'PUT', '/trips/TRP-ABCD2345/checks', body: {'checks': {'gear': true}});
      final back = PendingWrite.fromJson(jsonDecode(jsonEncode(x.toJson())))!;
      expect(back.id, x.id);
      expect(back.merge, WriteMerge.merge);
      expect(back.coalesceKey, 'checks:TRP-ABCD2345');
      expect(PendingWrite.fromJson({'id': 'short', 'method': 'POST', 'path': '/x'}), isNull);
      expect(PendingWrite.fromJson({'id': 'abcdefghijklmnopq', 'method': 'GET', 'path': '/x'}), isNull);
    });
    test('queued answers, body limit, status line, user key', () {
      final x = w('abcdefghijklmnop', 'PATCH', '/me', body: {'name': 'A'});
      expect(OfflinePolicy.isQueued(OfflinePolicy.queuedAnswer(x)), isTrue);
      expect(OfflinePolicy.isQueued({'ok': true}), isFalse);
      expect(OfflinePolicy.bodyFits({'t': 'x' * 100}), isTrue);
      expect(OfflinePolicy.bodyFits({'t': 'x' * 20000}), isFalse);
      expect(OfflinePolicy.statusLine(online: false, waiting: 0, failed: 0), 'Offline · showing saved data');
      expect(OfflinePolicy.statusLine(online: false, waiting: 2, failed: 0), 'Offline · 2 changes saved on your phone');
      expect(OfflinePolicy.statusLine(online: true, waiting: 1, failed: 0), 'Syncing 1 change…');
      expect(OfflinePolicy.statusLine(online: true, waiting: 0, failed: 1), '1 change could not be saved');
      expect(OfflinePolicy.statusLine(online: true, waiting: 0, failed: 0), '');
      String b64(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
      expect(OfflinePolicy.userKeyOf('${b64({'alg': 'HS256'})}.${b64({'sub': 'usr_abc'})}.sig'), 'usr_abc');
      expect(OfflinePolicy.userKeyOf('garbage'), '');
      expect(OfflinePolicy.userKeyOf(null), '');
    });
  });
}
