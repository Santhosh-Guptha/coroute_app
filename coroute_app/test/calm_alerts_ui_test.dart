import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_models.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/outbox_item.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/road_hazard_telemetry.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/ride/incident_sheet.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/calm_alert_cards.dart';
import 'package:coroute_app/presentation/safety/crash_alarm_screen.dart';

class _NoopWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

class _UiAuth extends ChangeNotifier implements AuthService {
  @override
  String? currentUserId = 'usr_me';
  @override
  String? currentUserName = 'Vikram';

  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}

class _UiConvoys extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'GRP-UI';
  @override
  ConvoyModel? activeConvoy;
  @override
  Map<String, ConvoyModel> allConvoys = {};
  @override
  String? myUserId = 'usr_me';
  @override
  bool get myLocationHidden => false;
  @override
  Stream<TrackPoint> get myFixes => const Stream.empty();
  @override
  bool canEditRoute = true;
  @override
  bool get canChangeGroupSettings => true;
  @override
  bool get isSettingsOnlyTripHead => false;
  @override
  bool get canEndTrip => true;
  @override
  bool isOnline = true;
  @override
  bool isRealGpsActive = true;
  @override
  double? get myFixAccuracyM => 5.0;
  @override
  bool get serverUnreachable => false;
  @override
  bool get serverBusy => false;
  @override
  bool get lastErrorIsServerBusy => false;
  @override
  bool get conservingBattery => false;
  @override
  bool get heatSaverActive => false;
  @override
  bool get isLowBattery => false;
  @override
  bool get batterySaverActive => false;
  @override
  bool get leaveRequestedFromNotification => false;
  @override
  bool get sosRequestedFromNotification => false;
  @override
  int get p2pMeshPeerCount => 0;
  @override
  bool get pillionNeedsSeat => false;
  @override
  bool get supportsPillionSeat => false;
  @override
  bool get supportsRideRoles => true;
  @override
  bool get supportsCalmAlerts => true;
  @override
  List<CalmClearNotice> calmClears = const [];
  @override
  GuardedClosePrompt? guardedClosePrompt;
  @override
  AskOkNotice? askOkNotice;
  @override
  LateSosPrompt? lateSosPrompt;
  @override
  PendingSos? pendingSos;
  @override
  List<AssistRequest> get assistRequests => const [];
  @override
  List<AssistNotice> get assistNotices => const [];
  @override
  List<Encounter> get encounters => const [];
  @override
  List<HazardWarning> get hazards => const [];
  @override
  List<RoadHazardObservation> get roadHazards => const [];
  @override
  List<OutboxItem> get outbox => const [];
  @override
  bool supports(dynamic feature) => true;
  @override
  bool Function(String id)? featureOn;
  @override
  bool Function()? rideMoving;
  @override
  int unreadChat(String gid) => 0;

  // v3.62 audit: "I confirmed it in person".
  CloseSosOutcome inPersonOutcome = CloseSosOutcome.guardedNeedsPresence;
  int inPersonCalls = 0;
  int dismissCalls = 0;
  @override
  void dismissGuardedClose() => dismissCalls++;
  @override
  Future<CloseSosOutcome> confirmInPersonAndClose(String alertId, {Duration ackTimeout = const Duration(seconds: 10)}) async {
    inPersonCalls++;
    return inPersonOutcome;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}

void main() {
  Widget harness(Widget child, AppPalette palette) {
    AppTheme.use(palette);
    return MaterialApp(
      theme: AppTheme.themeFor(palette),
      home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(12), child: child))),
    );
  }

  for (final palette in [AppPalette.light, AppPalette.dark]) {
    final label = palette == AppPalette.light ? 'light' : 'dark';

    testWidgets('Calm Alerts cards & buttons render >= 64px cleanly ($label)', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. NearbyAskCard
      var ok = 0, help = 0, cantSee = 0;
      await tester.pumpWidget(harness(
        NearbyAskCard(
          riderName: 'Kiran',
          distanceText: '120 m',
          secondsLeft: 12,
          rollUpRequired: true,
          onVoteOk: () => ok++,
          onVoteHelp: () => help++,
          onVoteCantSee: () => cantSee++,
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Kiran may have fallen. Close to you'), findsOneWidget);
      expect(find.text(CalmAlertCopy.rollUpHint), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('calm_ask_ok'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('calm_ask_help'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('calm_ask_cant_see'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('calm_ask_ok')));
      await tester.tap(find.byKey(const Key('calm_ask_help')));
      await tester.tap(find.byKey(const Key('calm_ask_cant_see')));
      expect(ok, 1);
      expect(help, 1);
      expect(cantSee, 1);

      // 2. VetoCard
      var keep = 0, safe = 0;
      await tester.pumpWidget(harness(
        VetoCard(
          checkerName: 'Vikram',
          secondsLeft: 8,
          onKeepOpen: () => keep++,
          onConfirmSafe: () => safe++,
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Vikram says you are safe. Closing in 8s.'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('calm_veto_keep'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('calm_veto_ok'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('calm_veto_keep')));
      await tester.tap(find.byKey(const Key('calm_veto_ok')));
      expect(keep, 1);
      expect(safe, 1);

      // 3. LateSosCard
      var sendNow = 0, dropSafe = 0;
      await tester.pumpWidget(harness(
        LateSosCard(
          queuedSec: 45,
          autoSendSecondsLeft: 9,
          onSendNow: () => sendNow++,
          onSafeDrop: () => dropSafe++,
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Queued alert from 45s ago. Send now?'), findsOneWidget);
      expect(find.text('Need help'), findsOneWidget);
      expect(find.text("I'm safe"), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('calm_late_send'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('calm_late_safe'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('calm_late_send')));
      await tester.tap(find.byKey(const Key('calm_late_safe')));
      expect(sendNow, 1);
      expect(dropSafe, 1);

      // 4. PackCalmBanner, PackGreenBanner & PackRedCard (NearestGo)
      var navCount = 0, openCount = 0;
      await tester.pumpWidget(harness(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const PackCalmBanner(riderName: 'Kiran', checkerName: 'Vikram'),
            const SizedBox(height: 8),
            const PackGreenBanner(riderName: 'Kiran', checkerName: 'Vikram'),
            const SizedBox(height: 8),
            PackRedCard(
              riderName: 'Kiran',
              distanceText: '180 m away',
              isNearestGo: true,
              onNavigate: () => navCount++,
              onOpenSheet: () => openCount++,
            ),
          ],
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Checking on Kiran. Vikram is closest. Hold steady.'), findsOneWidget);
      expect(find.text('Kiran is safe, confirmed by Vikram. Keep riding.'), findsOneWidget);
      expect(find.text(CalmAlertCopy.nearestGoTitle), findsOneWidget);
      await tester.tap(find.text('Navigate to Kiran'));
      await tester.tap(find.text('Open'));
      expect(navCount, 1);
      expect(openCount, 1);

      // 5. GuardedCloseSheet & CrashAlarmView checker pill
      await tester.pumpWidget(harness(
        const GuardedCloseSheet(alertId: 'SOS-7', riderName: 'Kiran', withThemName: 'Arjun'),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('calm_close_ask_rider')), findsOneWidget);
      expect(find.text('Ask Arjun (with them)'), findsOneWidget);
      expect(find.text('I confirmed it in person'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('calm_close_ask_rider'))).height, greaterThanOrEqualTo(64));

      await tester.pumpWidget(harness(
        CrashAlarmView(
          secondsLeft: 25,
          checkerName: 'Vikram',
          onImOk: () {},
          onSendNow: () {},
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Possible fall. Are you OK?'), findsOneWidget);
      expect(find.text('Vikram is checking on you'), findsOneWidget);
      expect(find.text("I'm OK, cancel"), findsOneWidget);
      expect(find.text('Get help now'), findsOneWidget);

      AppTheme.use(AppPalette.dark);
    });
  }

  testWidgets('Cockpit hides Calm cards & banners when feature flags switch OFF', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final wl = _NoopWakelock();
    WakelockPlusPlatformInterface.instance = wl;
    wakelockPlusPlatformInstance = wl;

    final now = DateTime.now().millisecondsSinceEpoch;
    final ff = FeatureFlagsService(ApiClient(), autoStart: false);
    addTearDown(ff.dispose);
    ff.applyPayload({
      'flags': {'calmAlerts': true, 'peerCheck': true, 'lateSosPrompt': true, 'guardedClose': true, 'allClearText': true},
      'updatedAt': now,
    });

    final auth = _UiAuth();
    final convoys = _UiConvoys();
    final convoy = ConvoyModel(
      groupId: 'GRP-UI',
      name: 'Calm UI Ride',
      joinCode: '998877',
      tripStatus: 'STARTED',
      createdByUserId: 'usr_k',
      createdByUserName: 'Kiran',
      createdAtEpochMs: 1,
      riders: {
        'usr_me': RiderModel(userId: 'usr_me', name: 'Vikram', lat: 17.40, lng: 78.40, speedKmh: 35, lastSeenEpochMs: now),
        'usr_k': RiderModel(userId: 'usr_k', name: 'Kiran', lat: 17.401, lng: 78.40, speedKmh: 0, lastSeenEpochMs: now),
      },
      activeAlerts: [
        SosAlertModel(
          alertId: 'SOS-ASK',
          userId: 'usr_k',
          userName: 'Kiran',
          lat: 17.401,
          lng: 78.40,
          timestamp: now,
          status: EmergencyStatus.checking,
          level: 'CHECKING',
          check: CalmCheckState(asked: const ['usr_me'], deadlineAt: now + 30000, checkerId: 'usr_me', checkerName: 'Vikram'),
        ),
      ],
    );
    convoys.allConvoys['GRP-UI'] = convoy;
    convoys.activeConvoy = convoy;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: ApiClient()),
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<ConvoyService>.value(value: convoys),
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ],
        child: const MaterialApp(home: LiveCockpitMapScreen(convoyId: 'GRP-UI', isVisible: true)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('calm_nearby_ask_SOS-ASK')), findsOneWidget);

    // Flip peerCheck OFF -> NearbyAskCard hides immediately.
    ff.applyPayload({
      'flags': {'calmAlerts': true, 'peerCheck': false, 'lateSosPrompt': true, 'guardedClose': true, 'allClearText': true},
      'updatedAt': now + 10,
    });
    await tester.pump();
    expect(find.byKey(const Key('calm_nearby_ask_SOS-ASK')), findsNothing);

    // Round 3 item 2 & 3: CHECKING with check.asked empty hides amber PackCalmBanner and red IncidentBanner,
    // both with switches ON and when calmAlerts is OFF.
    final nobodyAskedConvoy = convoy.copyWith(
      activeAlerts: [
        SosAlertModel(
          alertId: 'SOS-NO-ASK',
          userId: 'usr_k',
          userName: 'Kiran',
          lat: 17.401,
          lng: 78.40,
          timestamp: now,
          status: EmergencyStatus.checking,
          level: 'CHECKING',
          check: CalmCheckState(asked: const [], deadlineAt: now + 30000),
        ),
      ],
    );
    convoys.allConvoys['GRP-UI'] = nobodyAskedConvoy;
    convoys.activeConvoy = nobodyAskedConvoy;
    ff.applyPayload({
      'flags': {'calmAlerts': true, 'peerCheck': true, 'lateSosPrompt': true, 'guardedClose': true, 'allClearText': true},
      'updatedAt': now + 20,
    });
    await tester.pump();
    expect(find.byKey(const Key('calm_pack_banner_SOS-NO-ASK')), findsNothing);
    expect(find.byKey(const Key('calm_nearby_ask_SOS-NO-ASK')), findsNothing);
    expect(find.textContaining('Checking on Kiran'), findsNothing);
    expect(find.textContaining('Kiran needs help'), findsNothing);

    // Even when calmAlerts flag reads false, CHECKING never shows red IncidentBanner on pack phones.
    ff.applyPayload({
      'flags': {'calmAlerts': false, 'peerCheck': false, 'lateSosPrompt': false, 'guardedClose': false, 'allClearText': false},
      'updatedAt': now + 30,
    });
    await tester.pump();
    expect(find.textContaining('Checking on Kiran'), findsNothing);
    expect(find.textContaining('Kiran needs help'), findsNothing);

    // Clear widget tree cleanly before timers leak
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump(const Duration(milliseconds: 100));
  });

  // v3.62 audit (items 2 + 13): the GuardedClose buttons wrap to two lines at text x2.0 on a 360 dp phone (the
  // "Ask <name>" label was cut), and "I confirmed it in person" that the gateway still refuses says so in the sheet
  // instead of closing it with nothing done.
  testWidgets('GuardedCloseSheet: two-line labels at x2.0 on 360 dp, in-person refusal is shown', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AppTheme.use(AppPalette.light);
    addTearDown(() => AppTheme.use(AppPalette.dark));
    final convoys = _UiConvoys();
    await tester.pumpWidget(ChangeNotifierProvider<ConvoyService>.value(
      value: convoys,
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.light),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: const GuardedCloseSheet(alertId: 'SOS-7', riderName: 'Kiranmayi Venkataraman', withThemName: 'Arjun Subramaniam'),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    RenderParagraph label(String k) =>
        tester.renderObject<RenderParagraph>(find
            .descendant(of: find.byKey(Key(k)), matching: find.descendant(of: find.byType(Text), matching: find.byType(RichText)))
            .first); // the label, not the icon glyph (an Icon has no Text)
    for (final k in const ['calm_close_ask_rider', 'calm_close_in_person', 'calm_close_keep_open']) {
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(64), reason: k);
      // Wraps instead of being cut on one line; the button grows with it.
      expect(label(k).size.height, greaterThan(label(k).text.style!.fontSize! * 2.0 * 1.5), reason: '$k wraps');
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThan(label(k).size.height), reason: '$k grows');
    }

    // Not cut: the test font draws every glyph 1 em wide (about twice Roboto's width), so x1.0 here is about the
    // width of x2.0 on a phone.
    await tester.pumpWidget(ChangeNotifierProvider<ConvoyService>.value(
      value: convoys,
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.light),
        home: const Scaffold(body: GuardedCloseSheet(alertId: 'SOS-7', riderName: 'Kiranmayi', withThemName: 'Arjun Subramaniam')),
      ),
    ));
    for (final k in const ['calm_close_ask_rider', 'calm_close_in_person', 'calm_close_keep_open']) {
      expect(label(k).didExceedMaxLines, isFalse, reason: '$k label is cut');
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(64), reason: k);
    }
    expect(tester.takeException(), isNull);

    // Refused again (presence not accepted): the sheet stays with a clear line, nothing closes silently.
    await tester.ensureVisible(find.byKey(const Key('calm_close_in_person')));
    await tester.tap(find.byKey(const Key('calm_close_in_person')));
    await tester.pump();
    await tester.pump();
    expect(convoys.inPersonCalls, 1);
    expect(find.byKey(const Key('calm_close_in_person_error')), findsOneWidget);
    expect(find.text(CalmAlertCopy.guardedCloseInPersonFailed('Arjun Subramaniam')), findsOneWidget);
    expect(find.byType(GuardedCloseSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GuardedCloseSheet.show opens at most one sheet', (tester) async {
    final convoys = _UiConvoys();
    late BuildContext ctx;
    await tester.pumpWidget(ChangeNotifierProvider<ConvoyService>.value(
      value: convoys,
      child: MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const Scaffold(body: SizedBox.shrink());
      })),
    ));
    final first = GuardedCloseSheet.show(ctx, alertId: 'SOS-7', riderName: 'Kiran');
    expect(GuardedCloseSheet.isShowing, isTrue);
    final second = GuardedCloseSheet.show(ctx, alertId: 'SOS-7', riderName: 'Kiran');
    await tester.pumpAndSettle();
    await second; // the second call is a no-op and completes at once
    expect(find.byType(GuardedCloseSheet), findsOneWidget);
    await tester.tap(find.byKey(const Key('calm_close_keep_open')));
    await tester.pumpAndSettle();
    var firstDone = false;
    first.then((_) => firstDone = true).ignore();
    await tester.pump();
    expect(firstDone, isTrue);
    expect(convoys.dismissCalls, 1);
    expect(find.byType(GuardedCloseSheet), findsNothing);
    expect(GuardedCloseSheet.isShowing, isFalse);
  });
}
