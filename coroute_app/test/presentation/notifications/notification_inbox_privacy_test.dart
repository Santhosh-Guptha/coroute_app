// v3.62 Notifications centre audit fixes: pushes with no rider never reach the next rider's history, a cleared or
// stale load never sets the rider or saves, SOS rows from the ride socket (no CHECKING, first name, neutral line),
// and "Mark all read" never hides a request still waiting for an answer. Clocks are pinned to 4 Dec 2026.
import 'dart:convert';

import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/notification_inbox_store.dart';
import 'package:coroute_app/domain/inbox/notification_inbox.dart';
import 'package:coroute_app/presentation/widgets/push_router_host.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final int _now = DateTime(2026, 12, 4, 18, 30).millisecondsSinceEpoch;

Future<void> _push(NotificationInboxStore s, String id, {bool opened = false}) =>
    s.recordPush(type: 'TRIP_REMINDER', payload: {'eventId': id}, title: 'Trip $id', body: 'Starts soon', opened: opened);

Future<Map<String, Object?>?> _saved(String uid) async {
  final raw = (await SharedPreferences.getInstance()).getString('notif_inbox_v362_$uid');
  return raw == null ? null : jsonDecode(raw) as Map<String, Object?>;
}

SosAlertModel _sos({String name = 'Ravi Kumar', String type = 'EMERGENCY', String? level, bool resolved = false, String user = 'u2'}) =>
    SosAlertModel(alertId: 'a1', userId: user, userName: name, lat: 0, lng: 0, alertType: type, timestamp: _now, resolved: resolved, level: level);

InboxItem _item(String id, int at, {bool needsAnswer = false}) => InboxItem(
      id: id,
      kind: InboxKind.clubs,
      title: id,
      at: at,
      needsAnswer: needsAnswer,
      target: const InboxTarget(InboxTargetKind.friendRequests),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Inbox store: pushes with no rider', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('first app start: a push before the first sign-in result is written into that rider\'s history', () async {
      final s = NotificationInboxStore(clock: () => _now);
      await _push(s, 'e1', opened: true);
      await s.ensureLoaded('A');
      expect(s.userId, 'A');
      expect(s.log.map((r) => r.id), ['push:e1']);
      expect(s.read.readIds, contains('push:e1'));
      expect(((await _saved('A'))!['log'] as List).length, 1);
    });

    test('first start with nobody signed in: held pushes are dropped, later ones are not held', () async {
      final s = NotificationInboxStore(clock: () => _now);
      await _push(s, 'e1');
      s.noRiderAtStart();
      await _push(s, 'e2');
      await s.ensureLoaded('B');
      expect(s.log, isEmpty);
    });

    test('after a sign-out a push is dropped: rider A\'s notification never shows for rider B', () async {
      final s = NotificationInboxStore(clock: () => _now);
      await s.ensureLoaded('A');
      await _push(s, 'a1');
      expect(s.log, hasLength(1));
      await s.clearFor('A');
      await _push(s, 'a2'); // for rider A, arriving after A left
      await s.ensureLoaded('B');
      expect(s.userId, 'B');
      expect(s.log, isEmpty);
      expect(await _saved('A'), isNull);
      expect((await _saved('B'))!['log'], isEmpty);
    });

    test('sign-out during the load: the load never sets the rider or saves', () async {
      final s = NotificationInboxStore(clock: () => _now);
      final load = s.ensureLoaded('A');
      await s.clearFor('A');
      await load;
      expect(s.userId, isNull);
      expect(await _saved('A'), isNull);
      await _push(s, 'x');
      expect(s.log, isEmpty);
    });

    test('a stale load (another rider signed in meanwhile) never wins', () async {
      final s = NotificationInboxStore(clock: () => _now);
      final loadA = s.ensureLoaded('A');
      await s.clearFor('A');
      final loadB = s.ensureLoaded('B');
      await Future.wait([loadA, loadB]);
      expect(s.userId, 'B');
      expect(await _saved('A'), isNull);
      expect(await _saved('B'), isNotNull);
    });
  });

  group('Inbox: SOS from the ride socket', () {
    test('first name only and a neutral line', () {
      final t = PushRouterHost.groupSosInboxText(_sos(), myUserId: 'me')!;
      expect(t.title, 'SOS from Ravi');
      expect(t.body, 'SOS from Ravi during the ride');
      expect('${t.title} ${t.body}', isNot(contains('Kumar')));
      expect(t.body, isNot(contains('rang')));
      final c = PushRouterHost.groupSosInboxText(_sos(type: 'CRASH'), myUserId: 'me')!;
      expect(c.title, 'Crash alert for Ravi');
      expect(PushRouterHost.groupSosInboxText(_sos(name: '  '), myUserId: 'me')!.title, 'SOS from a rider');
    });

    test('CHECKING (not confirmed), resolved and own alerts are not listed', () {
      expect(PushRouterHost.groupSosInboxText(_sos(level: 'CHECKING'), myUserId: 'me'), isNull);
      expect(PushRouterHost.groupSosInboxText(_sos(resolved: true), myUserId: 'me'), isNull);
      expect(PushRouterHost.groupSosInboxText(_sos(user: 'me'), myUserId: 'me'), isNull);
      expect(PushRouterHost.groupSosInboxText(_sos(level: 'SOS'), myUserId: 'me'), isNotNull);
    });
  });

  group('Inbox: Mark all read', () {
    test('a request waiting for an answer, created before the tap but loaded after it, stays unread', () {
      final listed = [_item('news', _now - 60000), _item('req1', _now - 60000, needsAnswer: true)];
      final read = const InboxReadState().markAllRead(listed, nowMs: _now);
      expect(read.isRead(listed[0]), isTrue);
      expect(read.isRead(listed[1]), isTrue, reason: 'it was on screen at the tap');
      final late = _item('req2', _now - 120000, needsAnswer: true);
      expect(read.isRead(late), isFalse);
      expect(read.isRead(_item('news2', _now - 120000)), isTrue);
      expect(InboxReadState.fromJson(read.toJson()).isRead(listed[1]), isTrue);
    });
  });
}
