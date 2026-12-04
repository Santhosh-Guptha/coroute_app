// v3.62 alerts vs notifications (owner, 4 Dec 2026): the Notifications centre (inbox outside the ride), its rules,
// the tidied Notification settings and the renamed search entries. Clocks are pinned to 4 Dec 2026.
import 'dart:convert';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_models.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/timeline_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/notification_inbox_store.dart';
import 'package:coroute_app/domain/finding/find_anything_index.dart';
import 'package:coroute_app/domain/inbox/notification_inbox.dart';
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/presentation/finding/find_anything_catalog.dart';
import 'package:coroute_app/presentation/notifications/notification_center_screen.dart';
import 'package:coroute_app/presentation/settings/notification_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/new_screens_off.dart';

final DateTime _now = DateTime(2026, 12, 4, 18, 30);
int get _nowMs => _now.millisecondsSinceEpoch;
int _ago(Duration d) => _nowMs - d.inMilliseconds;

/// A live ride (only what the ride-alert count reads).
class _FakeConvoys extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'G1';
  @override
  ConvoyModel? activeConvoy;
  @override
  String? myOpenSosAlertId;
  @override
  List<AssistRequest> get assistRequests => const [];
  @override
  List<HazardWarning> get hazards => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => (invocation.isGetter || invocation.isSetter) ? null : super.noSuchMethod(invocation);
}

class _FakeTimeline extends ChangeNotifier implements TimelineService {
  @override
  String? get groupId => null;
  @override
  List<TimelineEventModel> get events => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => (invocation.isGetter || invocation.isSetter) ? null : super.noSuchMethod(invocation);
}

InboxItem _live(String id, InboxKind kind, int at, InboxTarget target) => InboxItem(id: id, kind: kind, title: id, at: at, target: target);

void main() {
  group('rules (pure)', () {
    test('a push lands in the filter of its Notification settings category', () {
      expect(kindOfPush('GROUP_SOS'), InboxKind.safety);
      expect(kindOfPush('SOS_CLEAR'), InboxKind.safety);
      expect(kindOfPush('TRIP_REMINDER'), InboxKind.rides);
      expect(kindOfPush('CHAT_MESSAGE'), InboxKind.messages);
      expect(kindOfPush('POLL_CREATED'), InboxKind.clubs);
      expect(kindOfPush('FRIEND_ACCEPTED'), InboxKind.clubs);
      expect(kindOfPush('SECURITY_NEW_SIGNIN'), InboxKind.system);
      expect(kindOfPush('ANYTHING', cat: 'safety'), InboxKind.safety);
    });

    test('pushes covered by a live item, or without text, are not logged; only routing ids are kept', () {
      for (final t in ['CHAT_MESSAGE', 'FRIEND_REQUEST', 'CREW_INVITE', 'RIDE_INVITE']) {
        expect(InboxLog.recordOf(type: t, payload: const {}, title: 'x', nowMs: _nowMs), isNull, reason: t);
      }
      expect(InboxLog.recordOf(type: 'TRIP_REMINDER', payload: const {}, nowMs: _nowMs), isNull);
      final r = InboxLog.recordOf(
        type: 'GROUP_SOS',
        payload: const {'eventId': 'e1', 'alertId': 'a1', 'lat': '17.4', 'lng': '78.3', 'phone': '+91 90000 00000'},
        title: 'SOS from Ravi',
        body: 'Ravi needs help',
        nowMs: _nowMs,
      )!;
      expect(r.id, 'push:GROUP_SOS:a1', reason: 'keyed by the alert, so the socket SOS and its push make one row');
      expect(r.payload.keys, unorderedEquals(['eventId', 'alertId']), reason: 'never a location or a phone number');
      expect(r.toItem().pinned, isTrue);
      expect(InboxRecord.fromJson(jsonDecode(jsonEncode(r.toJson())))!.payload, r.payload);
    });

    test('the log keeps 14 days and the newest 60, one row per id', () {
      var log = <InboxRecord>[];
      for (var i = 0; i < 70; i++) {
        log = InboxLog.add(log, InboxRecord(id: 'r$i', type: 'TRIP_REMINDER', title: 't', at: _ago(Duration(minutes: i))), nowMs: _nowMs);
      }
      expect(log.length, InboxLog.maxRecords);
      expect(log.first.id, 'r0');
      log = InboxLog.add(log, InboxRecord(id: 'r0', type: 'TRIP_REMINDER', title: 'again', at: _nowMs), nowMs: _nowMs);
      expect(log.where((r) => r.id == 'r0').length, 1);
      final old = InboxLog.prune([InboxRecord(id: 'old', type: 'X', title: 't', at: _ago(const Duration(days: 15)))], nowMs: _nowMs);
      expect(old, isEmpty);
    });

    test('a live item hides the push about the same trip or poll; Today / Earlier split at local midnight', () {
      final live = [_live('trip_inv:T1', InboxKind.rides, _ago(const Duration(hours: 1)), const InboxTarget(InboxTargetKind.tripInvite, id: 'T1'))];
      final log = [
        InboxRecord(id: 'p1', type: 'TRIP_INVITE', title: 'Invite', at: _ago(const Duration(hours: 1)), payload: const {'tripId': 'T1'}),
        InboxRecord(id: 'p2', type: 'TRIP_REMINDER', title: 'Tomorrow', at: _ago(const Duration(hours: 20))),
      ];
      final all = mergeInbox(live: live, log: log);
      expect(all.map((i) => i.id), ['trip_inv:T1', 'p2']);
      final g = groupByDay(all, _now);
      expect(g.today.map((i) => i.id), ['trip_inv:T1']);
      expect(g.earlier.map((i) => i.id), ['p2']);
    });

    test('read state: one item, then Mark all read (a later item is unread again)', () {
      final a = _live('a', InboxKind.rides, _ago(const Duration(minutes: 5)), const InboxTarget(InboxTargetKind.push));
      final b = _live('b', InboxKind.clubs, 0, const InboxTarget(InboxTargetKind.clubPoll, id: 'c'));
      var s = const InboxReadState();
      expect(unreadCount([a, b], s), 2);
      s = s.markRead('a');
      expect(unreadCount([a, b], s), 1);
      s = s.markAllRead([a, b], nowMs: _nowMs);
      expect(unreadCount([a, b], s), 0);
      final later = _live('c', InboxKind.rides, _nowMs + 1000, const InboxTarget(InboxTargetKind.push));
      expect(s.isRead(later), isFalse);
      expect(InboxReadState.fromJson(jsonDecode(jsonEncode(s.toJson()))).isRead(b), isTrue);
    });

    test('times and the bell label are plain words', () {
      expect(inboxAgo(_ago(const Duration(minutes: 5)), _nowMs), '5 min ago');
      expect(inboxAgo(_ago(const Duration(hours: 2)), _nowMs), '2 h ago');
      expect(inboxAgo(_ago(const Duration(days: 1, hours: 2)), _nowMs), 'Yesterday');
      expect(inboxAgo(0, _nowMs), '');
      expect(notificationBellLabel(0, 0), 'Notifications');
      expect(notificationBellLabel(3, 0), 'Notifications, 3 unread');
      expect(notificationBellLabel(2, 1), 'Notifications, 1 ride alert needs attention, 2 unread');
    });

    test('Notification settings groups list every category exactly once, Safety first', () {
      // Mirrors the groups in lib/presentation/settings/notification_settings_v362.dart.
      const groups = [
        ['safety'],
        ['rides', 'messages'],
        ['social', 'community', 'reviews'],
        ['account', 'plan', 'updates'],
      ];
      final ids = [for (final g in groups) ...g];
      expect(ids.toSet().length, ids.length);
      expect(ids.toSet(), NotificationCategories.all.map((c) => c.id).toSet());
      expect(ids.first, 'safety');
    });

    test('Find anything: "alerts" finds Ride alerts, "notifications" finds the centre and its settings', () {
      final idx = FindAnythingIndex(FindAnythingCatalog.build());
      expect(idx.search('ride alerts').first.entry.id, 'action:ride_alerts');
      final notif = idx.search('notifications').map((h) => h.entry.id).toList();
      expect(notif.first, 'action:notification_center');
      expect(notif, contains('setting:notifications'));
      expect(idx.search('notification settings').first.entry.id, 'setting:notifications');
    });
  });

  group('Notifications centre (screen)', () {
    // The screen reads the wall clock (Today / Earlier), so the seeded rows are relative to it.
    int wall(Duration d) => DateTime.now().millisecondsSinceEpoch - d.inMilliseconds;
    Future<void> seed() async {
      SharedPreferences.setMockInitialValues({
        'notif_inbox_v362_u1': jsonEncode({
          'log': [
            InboxRecord(id: 'sos', type: 'GROUP_SOS', title: 'SOS from Ravi Kumar on the Ananthagiri loop', body: 'Ravi needs help. Your group was alerted.', at: wall(const Duration(minutes: 1)), payload: const {'alertId': 'a1'}).toJson(),
            InboxRecord(id: 'trip', type: 'TRIP_REMINDER', title: 'Sunrise run starts tomorrow at 5:15 from Gachibowli flyover parking', body: 'Check your bike and the checklist before you go.', at: wall(const Duration(minutes: 2))).toJson(),
            InboxRecord(id: 'poll', type: 'POLL_CREATED', title: 'New poll in Ghat Road Gang', body: 'Where do we ride on Sunday?', at: wall(const Duration(days: 2))).toJson(),
            InboxRecord(id: 'sec', type: 'SECURITY_NEW_SIGNIN', title: 'New sign-in on a Pixel 8', body: 'Was this you?', at: wall(const Duration(days: 3))).toJson(),
          ],
          'read': {'ids': <String>[], 'all': 0},
        }),
      });
      FlutterSecureStorage.setMockInitialValues({});
      NotificationInboxStore.shared.resetForTest();
      await NotificationInboxStore.shared.ensureLoaded('u1');
    }

    Future<void> pump(WidgetTester tester, {bool dark = false, double scale = 1, Size size = const Size(360, 780), _FakeConvoys? ride}) async {
      final palette = dark ? AppPalette.dark : AppPalette.light;
      AppTheme.use(palette);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(seed);
      FeatureFlagsService.instance = null;
      final ff = FeatureFlagsService(ApiClient(), autoStart: false)
        ..applyPayload({'flags': {...newScreensOff, FeatureFlagsService.redesignV362Flag: true}, 'updatedAt': 1}, persist: false);
      final api = ApiClient();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
          ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
          if (ride != null) ...[
            ChangeNotifierProvider<ConvoyService>.value(value: ride),
            ChangeNotifierProvider<TimelineService>.value(value: _FakeTimeline()),
          ],
        ],
        child: MaterialApp(
          theme: AppTheme.themeFor(palette),
          builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
          home: const NotificationCenterScreen(),
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final size in const [Size(360, 780), Size(411, 860)]) {
      for (final scale in const [1.0, 1.3, 2.0]) {
        for (final dark in const [false, true]) {
          testWidgets('renders ${size.width.toInt()} dp, text x$scale, ${dark ? 'dark' : 'light'}: no overflow', (tester) async {
            await pump(tester, dark: dark, scale: scale, size: size);
            expect(tester.takeException(), isNull);
            expect(find.byKey(const Key('notif_center')), findsOneWidget);
            await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('grouped Today / Earlier with unread dots, and the filters', (tester) async {
      await pump(tester, size: const Size(411, 1400));
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Earlier'), findsOneWidget);
      expect(find.byKey(const Key('notif_unread_dot')), findsNWidgets(4));
      expect(find.text('All · 4'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('notif_filter_safety'))); // the chips scroll sideways
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('notif_filter_safety')));
      await tester.pump();
      expect(find.textContaining('SOS from Ravi'), findsOneWidget);
      expect(find.textContaining('Sunrise run'), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('notif_filter_messages'))); // the chips scroll sideways
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('notif_filter_messages')));
      await tester.pump();
      expect(find.text('Nothing here'), findsOneWidget);
    });

    testWidgets('Mark all read clears every dot; safety rows do not swipe, others do (and stay listed)', (tester) async {
      await pump(tester, size: const Size(411, 1400));
      expect(find.byType(Dismissible), findsNWidgets(3), reason: 'the SOS row is pinned');
      await tester.drag(find.byKey(const ValueKey('notif_swipe_trip')), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sunrise run'), findsOneWidget);
      expect(find.byKey(const Key('notif_unread_dot')), findsNWidgets(3));
      await tester.tap(find.byKey(const Key('notif_mark_all')));
      await tester.pump();
      expect(find.byKey(const Key('notif_unread_dot')), findsNothing);
      expect(find.text('All caught up'), findsOneWidget);
    });

    testWidgets('TalkBack: rows say unread and offer Mark as read; tap targets are 48 dp', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, size: const Size(411, 1400));
      final node = tester.getSemantics(find.byKey(const ValueKey('notif_item_trip')));
      expect(node.label, startsWith('Unread. '));
      expect(node.getSemanticsData().customSemanticsActionIds, isNotEmpty);
      expect(CustomSemanticsAction.getAction(node.getSemanticsData().customSemanticsActionIds!.first)?.label, 'Mark as read');
      for (final f in InboxFilter.values) {
        expect(tester.getSize(find.byKey(ValueKey('notif_filter_${f.name}'))).height, greaterThanOrEqualTo(48));
      }
      expect(tester.getSize(find.byKey(const Key('notif_center_settings'))).height, greaterThanOrEqualTo(48));
      handle.dispose();
    });

    testWidgets('safety never hides behind the bell: during a ride the centre pins Ride alerts, red with a count', (tester) async {
      final ride = _FakeConvoys();
      await pump(tester, size: const Size(411, 1400), ride: ride);
      expect(find.byKey(const Key('notif_ride_alerts')), findsOneWidget);
      expect(find.text('Ride alerts'), findsOneWidget);
      ride.myOpenSosAlertId = 'A1';
      ride.notifyListeners();
      await tester.pump();
      expect(find.text('1 ride alert needs attention'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no ride: no Ride alerts card', (tester) async {
      await pump(tester, size: const Size(411, 1400));
      expect(find.byKey(const Key('notif_ride_alerts')), findsNothing);
    });

    testWidgets('the settings button opens Notification settings (small header, no hero)', (tester) async {
      await pump(tester, size: const Size(411, 900));
      await tester.tap(find.byKey(const Key('notif_center_settings')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(NotificationSettingsScreen), findsOneWidget);
      expect(find.text(NotificationSettingsScreen.headerTitle), findsOneWidget);
      expect(find.text('Pings that matter'), findsNothing);
      expect(find.text('Rides and messages'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    // v3.62 QA: a past "SOS from…" row after the ride used to pop to Home with no word.
    // v3.62 QA (QA5 #11): a tap on it only marks it read (the unread count stayed up for ever); then not a button.
    testWidgets('no ride: a past SOS row says "Ride ended"; a tap marks it read and opens nothing', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, size: const Size(411, 1400));
      final row = find.byKey(const ValueKey('notif_item_sos'));
      expect(find.descendant(of: row, matching: find.textContaining('Ride ended')), findsOneWidget);
      final data = tester.getSemantics(row).getSemanticsData();
      expect(data.label, contains('Ride ended'));
      expect(data.label, contains('Unread'));
      // The other rows still open.
      expect(tester.getSemantics(find.byKey(const ValueKey('notif_item_trip'))).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      await tester.tap(row);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('notif_center')), findsOneWidget, reason: 'nothing opened');
      expect(find.descendant(of: row, matching: find.byKey(const Key('notif_unread_dot'))), findsNothing);
      final after = tester.getSemantics(row).getSemanticsData();
      expect(after.label, isNot(contains('Unread')));
      expect(after.hasAction(SemanticsAction.tap), isFalse);
      handle.dispose();
    });

    testWidgets('during a ride the SOS row still opens the ride (no "Ride ended")', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, size: const Size(411, 1400), ride: _FakeConvoys());
      final row = find.byKey(const ValueKey('notif_item_sos'));
      expect(find.descendant(of: row, matching: find.textContaining('Ride ended')), findsNothing);
      expect(tester.getSemantics(row).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });
  });

  test('inboxRideEnded: only safety pushes, only outside a ride', () {
    final sos = InboxRecord(id: 's', type: 'GROUP_SOS', title: 'SOS from Ravi', at: _nowMs).toItem();
    final trip = InboxRecord(id: 't', type: 'TRIP_REMINDER', title: 'Tomorrow', at: _nowMs).toItem();
    expect(inboxRideEnded(sos, inRide: false), isTrue);
    expect(inboxRideEnded(sos, inRide: true), isFalse);
    expect(inboxRideEnded(trip, inRide: false), isFalse);
  });
}
