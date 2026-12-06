// v3.62 negative-scenario fix C: one "Ready to ride" screen instead of up to five gates before a ride.
// Pure rules (order, what blocks, what Start asks about, when no screen opens) and the screen itself: all OK = no
// screen, a blocking item keeps Start off, optional lines are skipped with one tap, safety items are named once
// before going on, the switch off runs the old gates, 2x text at 360 dp.
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/domain/ride/lone_wolf_rides.dart';
import 'package:coroute_app/domain/ride/ride_ready.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_compat_gate.dart';
import 'package:coroute_app/presentation/garage/complete_bike_sheet.dart';
import 'package:coroute_app/presentation/ride_ready/ride_ready_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/ride_together_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/new_screens_off.dart';

const _allSafety = RideReadyFacts(
  needsProfile: true,
  permissionsMissing: true,
  phoneBlocked: true,
  unwaivable: ['notif_sos_channel', 'crash_detection'],
  phoneProblems: [
    ReadyPhoneProblem(key: 'gps', name: 'GPS', detail: 'No fix yet.', serious: true),
    ReadyPhoneProblem(key: 'gyro', name: 'Gyroscope', detail: 'Crash detection uses fewer sensors.', serious: false),
  ],
  bikeIncomplete: true,
  consentDue: true,
  checklistDue: true,
  lowBattery: 18,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RideReadyPlan (pure)', () {
    test('everything fine: no lines, no screen', () {
      final items = RideReadyPlan.items(const RideReadyFacts());
      expect(items, isEmpty);
      expect(RideReadyPlan.needsScreen(items), isFalse);
      expect(RideReadyPlan.canStart(items), isTrue);
    });

    test('the checklist alone never opens the screen', () {
      final items = RideReadyPlan.items(const RideReadyFacts(checklistDue: true));
      expect(items.single.id, ReadyItemId.checklist);
      expect(RideReadyPlan.needsScreen(items), isFalse);
    });

    test('safety first: blocking, then the items Start asks about, then the optional ones', () {
      final items = RideReadyPlan.items(_allSafety);
      final levels = [for (final i in items) i.level];
      final sorted = [...levels]..sort((a, b) => a.index.compareTo(b.index));
      expect(levels, sorted);
      expect(items.first.id, ReadyItemId.profile);
      expect(items.take(3).map((i) => i.id), [ReadyItemId.profile, ReadyItemId.permissions, ReadyItemId.phoneBlocked]);
      expect(items.last.id, ReadyItemId.checklist);
      // Bike details, "Riders helping riders", low battery, a phone warning and the checklist are skippable.
      final optional = {for (final i in items) if (i.level == ReadyLevel.optional) i.id};
      expect(optional, containsAll([ReadyItemId.bike, ReadyItemId.ridersHelping, ReadyItemId.battery, ReadyItemId.checklist, ReadyItemId.phoneProblem]));
    });

    test('missing safety details, permissions or a hard-blocked phone keep Start off (as the old gates did)', () {
      for (final f in const [
        RideReadyFacts(needsProfile: true),
        RideReadyFacts(permissionsMissing: true),
        RideReadyFacts(phoneBlocked: true),
      ]) {
        expect(RideReadyPlan.canStart(RideReadyPlan.items(f)), isFalse);
      }
    });

    test('non-waivable items (contact, SOS channel, crash detection) are never waived silently: Start names them', () {
      final items = RideReadyPlan.items(const RideReadyFacts(unwaivable: ['emergency_contact', 'notif_sos_channel', 'crash_detection']));
      expect(RideReadyPlan.canStart(items), isTrue);
      expect(RideReadyPlan.toAcknowledge(items).map((i) => i.id),
          [ReadyItemId.emergencyContact, ReadyItemId.sosChannel, ReadyItemId.crashDetection]);
      // Unreadable fails closed: it is a line too.
      expect(RideReadyPlan.toAcknowledge(RideReadyPlan.items(const RideReadyFacts(unwaivable: ['unreadable']))).single.id,
          ReadyItemId.safetyUnreadable);
    });

    test('the first-ride phone check runs inside the screen and is named by Start while it runs', () {
      final items = RideReadyPlan.items(const RideReadyFacts(phoneCheckRunning: true));
      expect(RideReadyPlan.needsScreen(items), isTrue);
      expect(RideReadyPlan.toAcknowledge(items).single.id, ReadyItemId.phoneCheckRunning);
    });

    test('checks show once: a phone problem with an unwaivable key is not listed twice', () {
      final items = RideReadyPlan.items(const RideReadyFacts(
        unwaivable: ['crash_detection'],
        phoneProblems: [ReadyPhoneProblem(key: 'crash_detection', name: 'Crash detection', detail: 'Off', serious: true)],
      ));
      expect(items.length, 1);
      expect(items.single.id, ReadyItemId.crashDetection);
    });

    test("the full check's own items for the non-waivable three are not listed twice", () {
      final items = RideReadyPlan.items(const RideReadyFacts(
        unwaivable: ['emergency_contact', 'notif_sos_channel', 'crash_detection'],
        phoneProblems: [
          ReadyPhoneProblem(key: 'sos_contact', name: 'Emergency contact', detail: 'x', serious: true),
          ReadyPhoneProblem(key: 'notif_safety_channels', name: 'Alert channels', detail: 'x', serious: true),
          ReadyPhoneProblem(key: 'crash_setting', name: 'Crash detection', detail: 'x', serious: true),
        ],
      ));
      expect(items.map((i) => i.id), [ReadyItemId.emergencyContact, ReadyItemId.sosChannel, ReadyItemId.crashDetection]);
    });

    test('a required phone setting (old "Fix required first") is a red line with its own name; permission repeats are dropped', () {
      const loc = ReadyPhoneProblem(key: 'live_tracking', name: 'Live GPS & group map', detail: 'Location is off.', serious: true, blocking: true, fixKey: 'locationService');
      var items = RideReadyPlan.items(const RideReadyFacts(phoneProblems: [loc]));
      expect(items.single.title, 'Live GPS & group map');
      expect(items.single.level, ReadyLevel.blocking);
      expect(RideReadyPlan.canStart(items), isFalse);
      items = RideReadyPlan.items(const RideReadyFacts(permissionsMissing: true, phoneProblems: [
        ReadyPhoneProblem(key: 'location_permission', name: 'Location tracking', detail: 'x', serious: true, blocking: true, fixKey: 'location'),
        ReadyPhoneProblem(key: 'notif_permission', name: 'Notifications', detail: 'x', serious: true),
      ]));
      expect(items.map((i) => i.id), [ReadyItemId.permissions]);
      expect(RideReadyPlan.canStart(items), isFalse);
    });

    test('after-dark / weather notes are optional info lines: never block, never ask, never open the screen alone', () {
      final notes = RideReadyPlan.items(const RideReadyFacts(tripNotes: ['Back after dark (sunset 6:02 PM).', 'Rain likely near the end.']));
      expect(notes.map((i) => i.id), [ReadyItemId.tripNote, ReadyItemId.tripNote]);
      expect(notes.every((i) => i.level == ReadyLevel.optional && i.action == null), isTrue);
      expect(RideReadyPlan.needsScreen(notes), isFalse);
      expect(RideReadyPlan.canStart(notes), isTrue);
      expect(RideReadyPlan.toAcknowledge(notes), isEmpty);
      // With another pending line they are listed, after the optional ones.
      final withBike = RideReadyPlan.items(const RideReadyFacts(bikeIncomplete: true, tripNotes: ['Back after dark.']));
      expect(RideReadyPlan.needsScreen(withBike), isTrue);
      expect(withBike.last.id, ReadyItemId.tripNote);
      expect(RideReadyPlan.startNote(const ['A', ' ', 'B']), 'A\nB');
      expect(RideReadyPlan.startNote(const []), isNull);
    });

    test('a missing contact is the profile line only (not twice)', () {
      final items = RideReadyPlan.items(const RideReadyFacts(needsProfile: true, unwaivable: ['emergency_contact']));
      expect(items.map((i) => i.id), [ReadyItemId.profile]);
    });
  });

  group('RideReadyGate', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FeatureFlagsService.instance = null; // redesignV362 on by default
      RideReadyGate.resetForTest();
      PreRideCompatGate.resetForTest();
    });
    tearDown(() {
      RideReadyGate.resetForTest();
      PreRideCompatGate.resetForTest();
      FeatureFlagsService.instance = null;
    });

    Future<Future<BikeGateResult>> open(WidgetTester tester, RideReadyFacts facts,
        {Size size = const Size(390, 844), double scale = 1, Future<List<String>>? notes}) async {
      RideReadyGate.collectOverride = (_) async => facts;
      late BuildContext ctx;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: Builder(builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox());
        }),
      ));
      final f = RideReadyGate.ensure(ctx, notes: notes);
      await tester.pumpAndSettle();
      return f;
    }

    testWidgets('nothing else pending: the ride notes come as one short start note, no screen', (tester) async {
      final f = await open(tester, const RideReadyFacts(), notes: Future.value(const ['Back after dark (sunset 6:02 PM).', 'Rain likely near the end.']));
      expect(await f, BikeGateResult.rider);
      await tester.pump();
      expect(find.byKey(const Key('ride_ready_screen')), findsNothing);
      expect(find.byKey(const Key('ready_start_note')), findsOneWidget);
      expect(find.textContaining('Back after dark'), findsOneWidget);
      expect(find.textContaining('Rain likely'), findsOneWidget);
    });

    testWidgets('no notes apply: no start note either', (tester) async {
      final f = await open(tester, const RideReadyFacts(), notes: Future.value(const <String>[]));
      expect(await f, BikeGateResult.rider);
      await tester.pump();
      expect(find.byKey(const Key('ready_start_note')), findsNothing);
    });

    testWidgets('the screen opens for something else: the notes are info lines on it, shown once (no start note after)', (tester) async {
      final f = await open(tester, const RideReadyFacts(bikeIncomplete: true), notes: Future.value(const ['Back after dark (sunset 6:02 PM).']));
      expect(find.byKey(const Key('ready_tripNote_0')), findsOneWidget);
      expect(find.byKey(const Key('ready_tripNote_0_fix')), findsNothing);
      await tester.tap(find.byKey(const Key('ready_start')));
      await tester.pumpAndSettle();
      expect(find.text(RideReadyScreen.askTitle), findsNothing);
      expect(await f, BikeGateResult.rider);
      await tester.pump();
      expect(find.byKey(const Key('ready_start_note')), findsNothing);
    });

    testWidgets('all OK: no screen at all, the ride goes on', (tester) async {
      final f = await open(tester, const RideReadyFacts(checklistDue: true));
      expect(find.byKey(const Key('ride_ready_screen')), findsNothing);
      expect(await f, BikeGateResult.rider);
      // Nothing was shown, so nothing counts as "gone on past the checks".
      expect(RideReadyGate.acknowledgedRecently, isFalse);
      expect(PreRideCompatGate.acknowledgedRecently, isFalse);
    });

    testWidgets('went on past the screen a minute ago, but crash detection is off now: the screen opens again', (tester) async {
      RideReadyGate.markAcknowledgedForTest(DateTime.now().subtract(const Duration(minutes: 1)));
      final f = await open(tester, const RideReadyFacts(unwaivable: ['crash_detection']));
      expect(find.byKey(const Key('ride_ready_screen')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('ride_ready_screen')))).pop();
      await tester.pumpAndSettle();
      expect(await f, BikeGateResult.cancelled);
    });

    testWidgets('went on a minute ago and only optional lines are left: no screen again', (tester) async {
      RideReadyGate.markAcknowledgedForTest(DateTime.now().subtract(const Duration(minutes: 1)));
      final f = await open(tester, const RideReadyFacts(bikeIncomplete: true));
      expect(find.byKey(const Key('ride_ready_screen')), findsNothing);
      expect(await f, BikeGateResult.rider);
    });

    testWidgets('a blocking item: Start stays off and says why', (tester) async {
      final f = await open(tester, const RideReadyFacts(permissionsMissing: true, bikeIncomplete: true));
      expect(find.byKey(const Key('ride_ready_screen')), findsOneWidget);
      expect(find.text(RideReadyScreen.title), findsOneWidget);
      expect(find.byKey(const Key('ready_blocked_note')), findsOneWidget);
      final start = tester.widget<DsButton>(find.byKey(const Key('ready_start')));
      expect(start.onPressed, isNull);
      await tester.tap(find.byKey(const Key('ready_start')), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ride_ready_screen')), findsOneWidget);
      // Back cancels the start.
      Navigator.of(tester.element(find.byKey(const Key('ride_ready_screen')))).pop();
      await tester.pumpAndSettle();
      expect(await f, BikeGateResult.cancelled);
    });

    testWidgets('optional items only: one tap on Start skips them all, no question', (tester) async {
      final f = await open(tester, const RideReadyFacts(bikeIncomplete: true, consentDue: true, checklistDue: true, lowBattery: 20));
      expect(find.text(RideReadyScreen.optionalNote), findsOneWidget);
      expect(find.byKey(const Key('ready_bike')), findsOneWidget);
      expect(find.byKey(const Key('ready_ridersHelping')), findsOneWidget);
      expect(find.byKey(const Key('ready_checklist')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ready_start')));
      await tester.pumpAndSettle();
      expect(find.text(RideReadyScreen.askTitle), findsNothing);
      expect(await f, BikeGateResult.rider);
      // Went on: a second gate call within 2 minutes does not open the screen again.
      expect(PreRideCompatGate.acknowledgedRecently, isTrue);
      expect(RideReadyGate.acknowledgedRecently, isTrue);
    });

    testWidgets('crash detection off: Start names it once; Go back stays, Ride anyway goes on', (tester) async {
      final f = await open(tester, const RideReadyFacts(unwaivable: ['crash_detection'], bikeIncomplete: true));
      expect(find.byKey(const Key('ready_crashDetection_fix')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ready_start')));
      await tester.pumpAndSettle();
      expect(find.text(RideReadyScreen.askTitle), findsOneWidget);
      expect(find.textContaining('Crash detection is off'), findsWidgets);
      var done = false;
      f.then((_) => done = true).ignore();
      await tester.tap(find.byKey(const Key('ready_ask_back')));
      await tester.pumpAndSettle();
      // Non-waivable: no start without a fix or an explicit "Ride anyway" (as the full check today).
      expect(find.byKey(const Key('ride_ready_screen')), findsOneWidget);
      expect(done, isFalse);
      expect(RideReadyGate.acknowledgedRecently, isFalse);
      await tester.tap(find.byKey(const Key('ready_start')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ready_ask_ride')));
      await tester.pumpAndSettle();
      expect(await f, BikeGateResult.rider);
    });

    testWidgets('switch off: the old gates run, the Ready screen never reads anything', (tester) async {
      FeatureFlagsService(ApiClient(), autoStart: false).applyPayload({'flags': {...newScreensOff}, 'updatedAt': 1}, persist: false);
      expect(RideReadyGate.enabled, isFalse);
      var collected = false;
      RideReadyGate.collectOverride = (_) async {
        collected = true;
        return const RideReadyFacts(permissionsMissing: true);
      };
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      var legacyRan = false;
      final r = await RideReadyGate.run(ctx, legacy: () async {
        legacyRan = true;
        return BikeGateResult.pillion;
      });
      expect(legacyRan, isTrue);
      expect(collected, isFalse);
      expect(r, BikeGateResult.pillion);
    });

    testWidgets('switch on: run() opens the Ready flow, not the old gates', (tester) async {
      expect(RideReadyGate.enabled, isTrue);
      RideReadyGate.collectOverride = (_) async => const RideReadyFacts();
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      var legacyRan = false;
      final r = await RideReadyGate.run(ctx, legacy: () async {
        legacyRan = true;
        return BikeGateResult.cancelled;
      });
      expect(legacyRan, isFalse);
      expect(r, BikeGateResult.rider);
    });

    for (final dark in [false, true]) {
      testWidgets('every kind of line at 2x text on a 360 dp phone: no overflow (${dark ? 'dark' : 'light'})', (tester) async {
        AppTheme.use(dark ? AppPalette.dark : AppPalette.light);
        addTearDown(() => AppTheme.use(AppPalette.dark));
        final f = await open(tester, _allSafety, size: const Size(360, 780), scale: 2.0);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('ride_ready_screen')), findsOneWidget);
        // The Start button stays on screen (pinned under the list).
        expect(tester.getBottomLeft(find.byKey(const Key('ready_start'))).dy, lessThanOrEqualTo(780));
        await tester.scrollUntilVisible(find.byKey(const Key('ready_checklist')), 200, scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        f.ignore();
      });
    }
  });

  group('Solo in the cockpit strip', () {
    tearDown(LoneWolfRides.clearForTest);

    test('a one-seat ride or a lone wolf ride nobody joined is "Solo"; anyone joining makes it a group', () {
      expect(LoneWolfRides.showSolo(soloRide: true, groupId: 'G1', bikes: 1), isTrue);
      expect(LoneWolfRides.showSolo(soloRide: false, groupId: 'G1', bikes: 1), isFalse);
      LoneWolfRides.add('G1');
      expect(LoneWolfRides.showSolo(soloRide: false, groupId: 'G1', bikes: 1), isTrue);
      expect(LoneWolfRides.showSolo(soloRide: false, groupId: 'G1', bikes: 2), isFalse);
    });

    testWidgets('the strip says "Solo", not "Group · 1 bike"', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RideTogetherGroupStrip(riderCount: 1, bikeCount: 1, solo: true))));
      expect(find.text('Solo'), findsOneWidget);
      expect(find.textContaining('Group ·'), findsNothing);
    });
  });
}
