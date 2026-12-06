// v3.62 QA (S2, s2_after_dialog.png and sos_landscape.png): when ANOTHER rider sends SOS, the red incident banner
// ("EMERGENCY · QA needs help", Navigate / Call / View Emergency) must never be covered by the cockpit's right-hand
// control column (chat bubble, orientation, layers, night map, riders, zoom), the Orbit button or a map pill, it is
// fully on screen, and it sorts above lower-priority cards such as the permission warning. Nothing may cover the
// cockpit SOS button either (the Orbit button sat on it after turning the phone to landscape). Checked on a 1080x2400
// phone (411x914 dp at dpr 2.625) in portrait, in landscape and after turning portrait -> landscape, and on a 360x740
// phone, at text scale 1.0 and 1.3, with the v3.62 ride switch off and on. The SOS button's rect is pinned to its
// place before this fix.
//
// v3.62 QA round 2 (fix_portrait2.png, s2_after_dialog.png, sos_landscape.png), the group at the end: the permission
// card folds to a one-line pill during a critical alert (the control column stays up) and after its first minute; the
// column never covers the "SOS: name · Tap to locate" map pill; in landscape the column (chat bubble on top) ends
// below the top bar; the fuel gauge question is an inline card that waits for an SOS / crash to end and never covers
// the SOS button; "Offline mode" only when the app is offline (not for weather off). Plus the safety audit fixes:
// another rider's SOS / crash outranks the overspeed card, the fuel de-dup never removes a safety card, and the stop
// review card shows no points on the cockpit.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_models.dart';
import 'package:coroute_app/data/models/outbox_item.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/road_hazard_telemetry.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/place_review_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/weather_service.dart';
import 'package:coroute_app/core/constants/safety_constants.dart';
import 'package:coroute_app/domain/notify/alert_priority.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_stop_nudge_v362.dart';
import 'package:coroute_app/presentation/ride/fuel_level_sheets.dart';
import 'package:coroute_app/presentation/rider/hud/hud_top.dart';
import 'package:coroute_app/core/ui/ride_alert.dart' show AlertTier;
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/data/services/permission_revocation_safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/ride/incident_banner.dart';
import 'package:coroute_app/presentation/ride/messages_sheet.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:coroute_app/presentation/ride/ride_sheet.dart';
import 'package:coroute_app/presentation/rider/hud/hud_controls.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_action_stack.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_permission_warning_banner.dart';

import '../../helpers/new_screens_off.dart';
import '../road_cred/road_cred_fixtures.dart';

class _MockWakelock extends WakelockPlusPlatformInterface {
  bool isEnabled = false;
  @override
  Future<void> toggle({required bool enable}) async => isEnabled = enable;
  @override
  Future<bool> get enabled async => isEnabled;
}

class _FakeAuthService extends ChangeNotifier implements AuthService {
  @override
  String? currentUserId = 'rider_me';
  @override
  String? currentUserName = 'Test Rider';
  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}

/// The same fake as ride_v362_cockpit_sos_test.dart (no socket, no GPS).
class _FakeConvoyService extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'GRP-QA';
  @override
  bool get myLocationHidden => false;
  @override
  Stream<TrackPoint> get myFixes => const Stream.empty();
  @override
  ConvoyModel? activeConvoy;
  @override
  Map<String, ConvoyModel> allConvoys = {};
  @override
  String? myUserId = 'rider_me';
  @override
  bool canEditRoute = true;
  @override
  bool get canChangeGroupSettings => canEditRoute;
  @override
  bool get isSettingsOnlyTripHead => false;
  @override
  bool get canEndTrip => canEditRoute;
  @override
  bool isOnline = true;
  @override
  bool isRealGpsActive = true;
  @override
  String? lastError;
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
  bool Function()? rideMoving;
  @override
  int unreadChat(String gid) => 0;
  @override
  bool get supportsRideRoles => true;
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
  List<CalmClearNotice> get calmClears => const [];
  @override
  GuardedClosePrompt? get guardedClosePrompt => null;
  @override
  AskOkNotice? get askOkNotice => null;
  @override
  LateSosPrompt? get lateSosPrompt => null;
  @override
  AssistRequest? get activeAssist => null;
  @override
  PendingSos? get pendingSos => null;
  @override
  String? get sosOkNotice => null;
  @override
  String? systemBroadcastMessage;
  @override
  bool supports(dynamic feature) => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}

RiderModel _rider(String id, String name, double lat, double lng, {String role = 'PACK', String phone = '', double speedKmh = 40}) =>
    RiderModel(userId: id, name: name, lat: lat, lng: lng, speedKmh: speedKmh, lastSeenEpochMs: 0, role: role, phone: phone);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Real Manrope, so widths and wrapping are judged on the real font.
    final f = File('assets/fonts/Manrope-Variable.ttf');
    if (f.existsSync()) {
      final bytes = Uint8List.fromList(f.readAsBytesSync());
      for (final fam in const ['Manrope', 'Roboto']) {
        await (FontLoader(fam)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    }
  });
  setUpAll(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => Directory.systemTemp.path,
      ));
  setUp(() {
    CockpitPermissionWarningBanner.resetShownForTest();
    SharedPreferences.setMockInitialValues({});
    final w = _MockWakelock();
    WakelockPlusPlatformInterface.instance = w;
    wakelockPlusPlatformInstance = w;
  });
  tearDown(() {
    AppTheme.use(AppPalette.dark);
    FeatureFlagsService.instance = null;
  });

  /// 1080 x 2400 px at dpr 2.625 = 411.4 x 914.3 dp.
  const big = Size(1080, 2400);
  const bigLandscape = Size(2400, 1080);
  const bigDpr = 2.625;

  /// The group ride: QA Rookie (and, with [secondSos], Kiran) in SOS.
  ConvoyModel buildConvoy({required bool otherSos, bool secondSos = false, String sosName = 'QA Rookie', bool mySos = false, double mySpeed = 40, bool sameRiderTwice = false}) => ConvoyModel(
        groupId: 'GRP-QA',
        name: 'QA group ride',
        joinCode: '456789',
        tripStatus: 'STARTED',
        createdByUserId: 'rider_me',
        createdByUserName: 'Test Rider',
        createdAtEpochMs: 0,
        riders: {
          'rider_me': _rider('rider_me', 'Test Rider', 17.4330, 78.3782, speedKmh: mySpeed),
          'r_lead': _rider('r_lead', 'Kiran Varma', 17.4390, 78.3820, role: 'LEAD'),
          'r_qa': _rider('r_qa', sosName, 17.4280, 78.3700, phone: '+919800000000'),
        },
        activeAlerts: [
          if (otherSos)
            SosAlertModel(alertId: 'A1', userId: 'r_qa', userName: sosName, lat: 17.4280, lng: 78.3700, timestamp: DateTime.now().millisecondsSinceEpoch),
          if (sameRiderTwice)
            SosAlertModel(alertId: 'A0', userId: 'r_qa', userName: sosName, lat: 17.4280, lng: 78.3700, timestamp: DateTime.now().millisecondsSinceEpoch - 600000),
          if (mySos)
            SosAlertModel(alertId: 'A9', userId: 'rider_me', userName: 'Test Rider', lat: 17.4330, lng: 78.3782, timestamp: DateTime.now().millisecondsSinceEpoch),
          if (secondSos)
            SosAlertModel(alertId: 'A2', userId: 'r_lead', userName: 'Kiran Varma', lat: 17.4390, lng: 78.3820, timestamp: DateTime.now().millisecondsSinceEpoch - 60000), // older, so QA's banner leads (no same-ms tie)
        ],
      );
  late _FakeConvoyService lastConvoys;

  void setView(WidgetTester tester, Size physical, double dpr) {
    tester.view.physicalSize = physical;
    tester.view.devicePixelRatio = dpr;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // The edge reporters post after a frame; let the floating controls follow.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The SOS ends: the convoy has no alerts any more.
  Future<void> clearAlerts(WidgetTester tester) async {
    final c = buildConvoy(otherSos: false, mySpeed: lastConvoys.activeConvoy?.riders['rider_me']?.speedKmh ?? 40);
    lastConvoys.allConvoys[c.groupId] = c;
    lastConvoys.activeConvoy = c;
    lastConvoys.notifyListeners();
    await settle(tester);
  }

  Future<List<String>> pumpCockpit(WidgetTester tester,
      {required bool on,
      required double scale,
      bool permissionCard = true,
      bool otherSos = true,
      bool secondSos = false,
      Size physical = big,
      double dpr = bigDpr,
      bool online = true,
      bool weatherOff = false,
      bool mySos = false,
      double mySpeed = 40,
      bool sameRiderTwice = false,
      String sosName = 'QA Rookie',
      String? broadcast,
      Future<bool> Function()? fuelNeeded,
      List<SafetyPrompt>? prompts,
      Map<String, bool>? flagsOverride,
      List<SingleChildWidget> extraProviders = const []}) async {
    AppTheme.use(AppPalette.dark);
    setView(tester, physical, dpr);
    addTearDown(tester.view.reset);
    final overflows = <String>[];
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      final s = d.toString();
      if (s.contains('overflowed')) {
        // v3.62 owner QA: the overflow line and the widget that overflowed (the first line is only the banner).
        overflows.add(s.split('\n').where((l) => l.contains('overflowed') || l.contains('file:///')).take(2).join(' '));
      } else {
        old?.call(d);
      }
    };
    addTearDown(() => FlutterError.onError = old);

    FeatureFlagsService.instance = null;
    final flags = FeatureFlagsService(ApiClient(), autoStart: false)
      ..applyPayload({
        'flags': flagsOverride ?? (on ? {FeatureFlagsService.redesignV362Flag: true} : newScreensOff),
        'updatedAt': 1,
      }, persist: false);
    final convoys = _FakeConvoyService()
      ..isOnline = online
      ..systemBroadcastMessage = broadcast;
    lastConvoys = convoys;
    final convoy = buildConvoy(otherSos: otherSos, secondSos: secondSos, sosName: sosName, mySos: mySos, mySpeed: mySpeed, sameRiderTwice: sameRiderTwice);
    convoys.allConvoys[convoy.groupId] = convoy;
    convoys.activeConvoy = convoy;
    // "Handlebar Remote & Smart Airbag · Some features off": an optional permission card, as on the QA phone.
    final permissions = PermissionRevocationSafetyService(checkInterval: Duration.zero);
    if (permissionCard) permissions.setPermissionStateForTest(TripPermission.bluetooth, false);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
        ChangeNotifierProvider<SettingsService>.value(value: SettingsService()),
        ChangeNotifierProvider<ApiClient>.value(value: ApiClient()),
        ChangeNotifierProvider<AuthService>.value(value: _FakeAuthService()),
        ChangeNotifierProvider<ConvoyService>.value(value: convoys),
        ChangeNotifierProvider<PermissionRevocationSafetyService?>.value(value: permissions),
        // v3.62 QA: gateway weather off (503 WEATHER_OFF) while the app is online.
        if (weatherOff) ChangeNotifierProvider<WeatherService?>.value(value: WeatherService(ApiClient(), SettingsService())..setUnavailable(true)),
        ...extraProviders,
      ],
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: LiveCockpitMapScreen(convoyId: 'GRP-QA', debugFuelGaugeNeeded: fuelNeeded, debugSafetyPrompts: prompts),
      ),
    ));
    await settle(tester);
    return overflows;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Floating controls that are really shown (they take a touch at their centre; a faded Orbit button does not):
  /// the control column's buttons, the chat bubble, the map pills and the Orbit button.
  List<(String, Rect)> floatingRects(WidgetTester tester) {
    final out = <(String, Rect)>[];
    void add(String name, Finder f) {
      for (final e in f.evaluate()) {
        final one = find.byWidget(e.widget);
        final r = tester.getRect(one);
        if (r.isEmpty || one.hitTestable().evaluate().isEmpty) continue;
        out.add((name, r));
      }
    }

    for (final e in find.byType(HudControlButton).evaluate()) {
      add('control ${e.widget.key ?? e.widget.runtimeType}', find.byWidget(e.widget));
    }
    add('chat bubble', find.byType(RideChatButton));
    add('map pill', find.byType(CockpitActionStack));
    add('Orbit button', find.byKey(const Key('coroute_orbit_fab_button')));
    return out;
  }

  Rect sosRect(WidgetTester tester) {
    expect(find.byType(RideSosButton).hitTestable(), findsOneWidget, reason: 'SOS must take a touch');
    return tester.getRect(find.byType(RideSosButton));
  }

  /// Nothing floating covers the SOS button.
  void expectSosClear(WidgetTester tester, String where) {
    final sos = sosRect(tester);
    for (final f in floatingRects(tester)) {
      expect(f.$2.overlaps(sos), isFalse, reason: '$where: ${f.$1} ${f.$2} covers the SOS button $sos');
    }
  }

  /// The incident banner and its three actions are fully on screen, take a touch and nothing floating covers them.
  void expectBannerClear(WidgetTester tester, String where, {required bool permissionCard}) {
    final banner = find.byType(IncidentBanner);
    expect(banner, findsOneWidget, reason: '$where: another rider\'s SOS must show');
    final bannerRect = tester.getRect(banner);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(bannerRect.top >= 0 && bannerRect.bottom <= screen.height - 8, isTrue,
        reason: '$where: the SOS banner $bannerRect must be fully on screen ($screen)');
    final actions = <String, Finder>{
      // v3.62 privacy review: "QA Rookie" is "QA R." (never the surname).
      'Navigate to QA R.': find.descendant(of: banner, matching: find.text('Navigate to QA R.')),
      'Call QA': find.descendant(of: banner, matching: find.textContaining('Call')),
      'View Emergency': find.descendant(of: banner, matching: find.textContaining('View')),
    };
    final buttons = <String, Rect>{};
    final more = find.textContaining(RegExp(r'^\+\d+ more$'));
    if (more.evaluate().isNotEmpty) {
      final btn = find.ancestor(of: more, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first;
      buttons['+N more'] = tester.getRect(btn);
      expect(find.byWidget(tester.widget(btn)).hitTestable(), findsOneWidget, reason: '$where: "+N more" must take a touch');
    }
    for (final a in actions.entries) {
      expect(a.value, findsOneWidget, reason: '$where: ${a.key} must show');
      final btn = find.ancestor(of: a.value, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first;
      buttons[a.key] = tester.getRect(btn);
      expect(find.byWidget(tester.widget(btn)).hitTestable(), findsOneWidget, reason: '$where: ${a.key} ${buttons[a.key]} must take a touch');
      // Not cut short: the label fits (no ellipsis) in the banner's width.
      final para = tester.renderObject<RenderParagraph>(a.value);
      expect(para.didExceedMaxLines, isFalse, reason: '$where: the label "${a.key}" is cut short');
    }
    for (final f in floatingRects(tester)) {
      expect(f.$2.overlaps(bannerRect), isFalse, reason: '$where: ${f.$1} ${f.$2} covers the SOS banner $bannerRect');
      for (final b in buttons.entries) {
        expect(f.$2.overlaps(b.value), isFalse, reason: '$where: ${f.$1} ${f.$2} covers ${b.key} ${b.value}');
      }
    }
    // The critical alert sorts above lower-priority cards such as the permission warning.
    if (permissionCard) {
      final permCard = find.byType(CockpitPermissionWarningBanner);
      expect(permCard, findsOneWidget);
      final p = tester.getRect(permCard);
      expect(bannerRect.bottom, lessThanOrEqualTo(p.top), reason: '$where: SOS banner $bannerRect must sit above the permission card $p');
    }
  }

  /// SOS rects measured before this fix (switch off = on, with or without another rider's SOS), to 0.1 dp.
  const pinnedSos = <String, Rect>{
    'portrait': Rect.fromLTRB(12.0, 716.3, 94.0, 798.3),
    'landscape': Rect.fromLTRB(423.4, 317.4, 505.4, 399.4),
    'small': Rect.fromLTRB(12.0, 542.0, 94.0, 624.0),
  };
  void expectPinned(WidgetTester tester, String phone) {
    final r = sosRect(tester);
    final p = pinnedSos[phone]!;
    final same = (r.left - p.left).abs() < 0.1 && (r.top - p.top).abs() < 0.1 && (r.right - p.right).abs() < 0.1 && (r.bottom - p.bottom).abs() < 0.1;
    expect(same, isTrue, reason: 'the SOS button never moves or resizes ($phone): $r, pinned $p');
  }

  for (final on in [false, true]) {
    final sw = on ? 'on' : 'off';
    for (final scale in const [1.0, 1.3]) {
      for (final perm in [true, false]) {
        testWidgets('portrait 411x914: another rider\'s SOS banner is not covered, switch $sw, x$scale, permission card $perm', (tester) async {
          final overflows = await pumpCockpit(tester, on: on, scale: scale, permissionCard: perm);
        expectPinned(tester, 'portrait');
          expectBannerClear(tester, 'portrait', permissionCard: perm);
          expectSosClear(tester, 'portrait');
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          await unmount(tester);
        });

        testWidgets('landscape 914x411: SOS banner fully visible and not covered, switch $sw, x$scale, permission card $perm', (tester) async {
          final overflows = await pumpCockpit(tester, on: on, scale: scale, permissionCard: perm, physical: bigLandscape);
        expectPinned(tester, 'landscape');
          expectBannerClear(tester, 'landscape', permissionCard: perm);
          expectSosClear(tester, 'landscape');
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          await unmount(tester);
        });
      }

      testWidgets('portrait -> landscape: nothing covers SOS or the banner after turning the phone, switch $sw, x$scale', (tester) async {
        await pumpCockpit(tester, on: on, scale: scale);
        expectSosClear(tester, 'portrait');
        setView(tester, bigLandscape, bigDpr);
        await settle(tester);
        expectPinned(tester, 'landscape');
        expectSosClear(tester, 'turned to landscape');
        expectBannerClear(tester, 'turned to landscape', permissionCard: true);
        await unmount(tester);
      });

      testWidgets('portrait -> landscape without an emergency: the Orbit button stays off the SOS button, switch $sw, x$scale', (tester) async {
        await pumpCockpit(tester, on: on, scale: scale, otherSos: false, permissionCard: false);
        setView(tester, bigLandscape, bigDpr);
        await settle(tester);
        expectPinned(tester, 'landscape');
        expectSosClear(tester, 'turned to landscape, no emergency');
        expect(find.byKey(const Key('coroute_orbit_fab_button')).hitTestable(), findsOneWidget, reason: 'with room, the Orbit button still shows');
        await unmount(tester);
      });

      testWidgets('360x740 phone: SOS banner not covered, switch $sw, x$scale', (tester) async {
        final overflows = await pumpCockpit(tester, on: on, scale: scale, physical: const Size(720, 1480), dpr: 2);
        expectPinned(tester, 'small');
        expectBannerClear(tester, 'small phone', permissionCard: true);
        expectSosClear(tester, 'small phone');
        expect(overflows, isEmpty, reason: overflows.join('\n'));
        await unmount(tester);
      });
    }

    // Largest text on the small phone: the banner grows past the column's smallest fit, so the column steps aside
    // (faded, no touches) instead of covering it; with the alert gone it comes back.
    testWidgets('360x740 phone, x1.6: the control column steps aside for the SOS banner and comes back, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.6, physical: const Size(720, 1480), dpr: 2);
      expect(find.byKey(const ValueKey('cockpit_column_yields_to_alert')), findsOneWidget, reason: 'the guard should run in this case');
      expect(find.byType(IncidentBanner), findsOneWidget);
      final bannerRect = tester.getRect(find.byType(IncidentBanner));
      for (final f in floatingRects(tester)) {
        expect(f.$2.overlaps(bannerRect), isFalse, reason: '${f.$1} ${f.$2} covers the SOS banner $bannerRect');
      }
      expectSosClear(tester, 'small phone x1.6');
      await clearAlerts(tester);
      expect(find.byType(IncidentBanner), findsNothing);
      expect(find.byKey(const ValueKey('cockpit_column_yields_to_alert')), findsNothing, reason: 'the column comes back');
      expect(find.byKey(const Key('hud_orientation')).hitTestable(), findsOneWidget, reason: 'the column takes touches again');
      await unmount(tester);
    });

    testWidgets('two riders in SOS: the banner and "+1 more" are not covered, switch $sw', (tester) async {
      for (final (name, physical, dpr, scale) in [
        ('portrait', big, bigDpr, 1.0),
        ('landscape', bigLandscape, bigDpr, 1.0),
        ('small phone x1.3', const Size(720, 1480), 2.0, 1.3),
      ]) {
        await pumpCockpit(tester, on: on, scale: scale, secondSos: true, physical: physical, dpr: dpr);
        expect(find.text('+1 more'), findsOneWidget, reason: '$name: the second SOS is one tap away');
        expectBannerClear(tester, name, permissionCard: true);
        expectSosClear(tester, name);
        await unmount(tester);
      }
    });

    testWidgets('landscape: the Orbit button comes back when the SOS ends, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, physical: bigLandscape);
      expectBannerClear(tester, 'landscape', permissionCard: true);
      await clearAlerts(tester);
      expect(find.byKey(const Key('coroute_orbit_fab_button')).hitTestable(), findsOneWidget, reason: 'the Orbit button shows again');
      expectSosClear(tester, 'landscape after the SOS');
      expectPinned(tester, 'landscape');
      await unmount(tester);
    });
  }

  testWidgets('360x740 phone, x1.6 with another rider\'s SOS: the SOS button is the same with the switch on and off', (tester) async {
    final rects = <Rect>[];
    for (final on in [false, true]) {
      await pumpCockpit(tester, on: on, scale: 1.6, physical: const Size(720, 1480), dpr: 2);
      rects.add(sosRect(tester));
      await unmount(tester);
    }
    expect(rects.last, rects.first, reason: 'the SOS button never moves or resizes');
    expect(rects.first.size, const Size(82, 82), reason: 'the 68 dp button in its 14 dp ring');
  });

  // ---------------------------------------------------------------------------------------------------------------
  // v3.62 QA round 2.

  /// Every control of the right-hand column (and the chat bubble) shows and takes a touch.
  void expectColumnUp(WidgetTester tester, String where, {bool zoom = true}) {
    expect(find.byKey(const ValueKey('cockpit_column_yields_to_alert')), findsNothing, reason: '$where: the column must not step aside');
    for (final k in ['hud_orientation', 'hud_layers', 'hud_night', 'hud_fit_group', 'cockpit_chat_button', if (zoom) 'cockpit_zoom_in_button', if (zoom) 'cockpit_zoom_out_button']) {
      expect(find.byKey(Key(k)).hitTestable(), findsOneWidget, reason: '$where: $k must show and take a touch');
    }
  }

  /// The column's controls and the chat bubble (only those that take a touch).
  List<(String, Rect)> columnRects(WidgetTester tester) =>
      floatingRects(tester).where((f) => f.$1.startsWith('control') || f.$1 == 'chat bubble').toList();

  for (final on in [false, true]) {
    final sw = on ? 'on' : 'off';
    for (final scale in const [1.0, 1.3]) {
      // Item 1 (fix_portrait2.png): another rider's SOS + "Handlebar Remote & Smart Airbag · Some features off" card
      // (+ gateway weather off, which showed "Offline mode" on the QA phone): the card is a one-line pill and the
      // column stays up.
      testWidgets('item 1: SOS + permission card, portrait: card is a pill, the column stays up, switch $sw, x$scale', (tester) async {
        final overflows = await pumpCockpit(tester, on: on, scale: scale, weatherOff: true);
        expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget, reason: 'a pill while the SOS shows');
        expect(find.text('RECHECK'), findsNothing);
        expect(find.byKey(const Key('cockpit_permission_settings_button')).hitTestable(), findsOneWidget, reason: '"Fix it" stays one tap away');
        expectColumnUp(tester, 'portrait x$scale');
        final pill = tester.getRect(find.byKey(const Key('cockpit_permission_compact')));
        for (final c in columnRects(tester)) {
          expect(c.$2.overlaps(pill), isFalse, reason: '${c.$1} ${c.$2} covers the permission pill $pill (Fix it, X)');
        }
        expectPinned(tester, 'portrait');
        expectBannerClear(tester, 'portrait', permissionCard: true);
        expectSosClear(tester, 'portrait');
        expect(overflows, isEmpty, reason: overflows.join('\n'));
        await unmount(tester);
      });

      // Item 3 + owner QA: one emergency, one surface. While the banner shows QA's SOS, the map pill "SOS: QA · Tap to
      // locate" (and the rest of the action stack, Fuel chip included) waits, the permission warning is the one-line
      // pill, and nothing floating covers the banner, the pill or the SOS button. Big and small phone, both
      // orientations.
      for (final (name, physical, dpr, pinned) in [
        ('portrait', big, bigDpr, 'portrait'),
        ('landscape', bigLandscape, bigDpr, 'landscape'),
        ('small phone', const Size(720, 1480), 2.0, 'small'),
        ('small phone landscape', const Size(1480, 720), 2.0, null),
      ]) {
        testWidgets('owner QA: one SOS = one banner, no map pill, no "+1 more", pill warning, nothing covered, $name, switch $sw, x$scale', (tester) async {
          final overflows = await pumpCockpit(tester, on: on, scale: scale, physical: physical, dpr: dpr);
          expect(find.byType(IncidentBanner), findsOneWidget);
          expect(find.text('SOS: QA R.'), findsNothing, reason: '$name: the banner already says it; no second surface');
          expect(find.byType(CockpitActionStack), findsNothing, reason: '$name: the action stack (Fuel chip) waits');
          expect(find.textContaining(RegExp(r'^\+\d+ more$')), findsNothing, reason: '$name: one SOS is not "+1 more"');
          expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget, reason: '$name: the warning is a pill');
          expect(find.text('RECHECK'), findsNothing);
          if (pinned != null) expectPinned(tester, pinned);
          final banner = tester.getRect(find.byType(IncidentBanner));
          final pill = tester.getRect(find.byKey(const Key('cockpit_permission_compact')));
          expect(banner.bottom, lessThanOrEqualTo(pill.top), reason: '$name: the banner sits above the pill');
          for (final f in floatingRects(tester)) {
            expect(f.$2.overlaps(pill), isFalse, reason: '$name: ${f.$1} ${f.$2} covers the permission pill $pill');
            expect(f.$2.overlaps(banner), isFalse, reason: '$name: ${f.$1} ${f.$2} covers the banner $banner');
          }
          expectSosClear(tester, name);
          final sos = sosRect(tester);
          expect(sos.overlaps(pill), isFalse, reason: '$name: the permission pill $pill runs under the SOS button $sos');
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          // The SOS ends: the map pills and the Fuel chip come back.
          await clearAlerts(tester);
          expect(find.byType(CockpitActionStack), findsOneWidget, reason: '$name: the action stack is back');
          await unmount(tester);
        });
      }

      // Item 4 (sos_landscape.png): the chat bubble sat ~3 dp over the top bar.
      for (final sos in [true, false]) {
        testWidgets('item 4: landscape, the chat bubble and the column end below the top bar, SOS $sos, switch $sw, x$scale', (tester) async {
          final overflows = await pumpCockpit(tester, on: on, scale: scale, physical: bigLandscape, otherSos: sos, permissionCard: sos);
          final bar = tester.getRect(find.byType(HudCombinedBar));
          expect(find.byKey(const Key('cockpit_chat_button')).hitTestable(), findsOneWidget, reason: 'the chat bubble shows');
          final rects = columnRects(tester);
          expect(rects, isNotEmpty);
          for (final c in rects) {
            expect(c.$2.top, greaterThanOrEqualTo(bar.bottom - 0.5), reason: '${c.$1} ${c.$2} sits over the top bar $bar');
          }
          expectPinned(tester, 'landscape');
          expectSosClear(tester, 'landscape');
          if (sos) expectBannerClear(tester, 'landscape', permissionCard: true);
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          await unmount(tester);
        });
      }
    }

    // Item 6: weather off is not "Offline mode".
    testWidgets('item 6: weather off while online shows no "Offline mode"; really offline does, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, otherSos: false, permissionCard: false, weatherOff: true);
      expect(find.byKey(const Key('cockpit_pill_offline_mode')), findsNothing, reason: 'online, only weather is unavailable');
      expect(find.text('Offline mode'), findsNothing);
      await unmount(tester);
      await pumpCockpit(tester, on: on, scale: 1.0, otherSos: false, permissionCard: false, online: false);
      expect(find.byKey(const Key('cockpit_pill_offline_mode')), findsOneWidget, reason: 'no network: Offline mode');
      await unmount(tester);
    });

    // Item 5: the fuel question never covers SOS and waits for an SOS / crash to end.
    for (final mine in [false, true]) {
      testWidgets('item 5: the fuel question waits while ${mine ? 'my' : 'another rider\'s'} SOS is open, then shows inline, switch $sw', (tester) async {
        var asked = 0;
        await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, otherSos: !mine, mySos: mine, fuelNeeded: () async {
          asked++;
          return true;
        });
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 300));
        expect(asked, 1, reason: 'the cockpit asked whether the level is unknown');
        expect(find.byType(FuelGaugeCard), findsNothing, reason: 'never while an SOS is open');
        expect(find.byType(BottomSheet), findsNothing, reason: 'never a modal sheet');
        expect(find.text('How much fuel is in the tank?'), findsNothing);
        sosRect(tester);
        await clearAlerts(tester);
        expect(find.byType(FuelGaugeCard), findsOneWidget, reason: 'the question shows once the SOS ends');
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('How much fuel is in the tank?'), findsOneWidget);
        final card = tester.getRect(find.byType(FuelGaugeCard));
        final sos = sosRect(tester);
        expect(card.overlaps(sos), isFalse, reason: 'the card $card covers the SOS button $sos');
        expectPinned(tester, 'portrait');
        for (final c in columnRects(tester)) {
          expect(c.$2.overlaps(card), isFalse, reason: '${c.$1} ${c.$2} covers the fuel card $card');
        }
        await tester.tap(find.byKey(const ValueKey('gauge-half')));
        await tester.pump();
        expect(find.byType(FuelGaugeCard), findsNothing, reason: 'one tap answers it');
        await unmount(tester);
      });
    }

    testWidgets('item 5: landscape, the fuel question leaves SOS visible and tappable, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.3, permissionCard: false, otherSos: false, physical: bigLandscape, fuelNeeded: () async => true);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(FuelGaugeCard), findsOneWidget);
      final card = tester.getRect(find.byType(FuelGaugeCard));
      final sos = sosRect(tester);
      expect(card.overlaps(sos), isFalse, reason: 'the card $card covers the SOS button $sos');
      expectPinned(tester, 'landscape');
      for (final c in columnRects(tester)) {
        expect(c.$2.overlaps(card), isFalse, reason: '${c.$1} ${c.$2} covers the fuel card $card');
      }
      await tester.tap(find.byKey(const ValueKey('gauge-skip')));
      await tester.pump();
      expect(find.byType(FuelGaugeCard), findsNothing, reason: '"Not now" closes it and never pops the cockpit');
      expect(find.byType(LiveCockpitMapScreen), findsOneWidget);
      await unmount(tester);
    });

    // Safety audit (3): the overspeed card never hides another rider's SOS.
    testWidgets('audit 3: over the limit + another rider\'s SOS: the SOS banner is drawn first, switch $sw', (tester) async {
      const slowDown = SafetyPrompt(
          key: SafetyConstants.promptOverspeed, kind: SafetyPromptKind.overspeed, title: 'SLOW DOWN', message: 'You are over the limit.', primaryLabel: 'OK');
      await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, prompts: const [slowDown]);
      expect(find.byType(IncidentBanner), findsOneWidget, reason: 'another rider\'s SOS is the card drawn');
      expect(find.text('SLOW DOWN'), findsNothing, reason: 'overspeed waits behind the SOS');
      expect(find.text('+1 more'), findsNothing, reason: '"+N more" counts other emergencies only');
      await clearAlerts(tester);
      expect(find.text('SLOW DOWN'), findsOneWidget, reason: 'with the SOS over, overspeed shows');
      await unmount(tester);
    });

    // Owner QA: "+1 more" with a single SOS. Two open alerts of the same rider (an older SOS still open and a crash)
    // are one emergency: one banner, no "+1 more".
    testWidgets('owner QA: two alerts of the same rider = one banner, no "+1 more", switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, sameRiderTwice: true);
      expect(find.byType(IncidentBanner), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\+\d+ more$')), findsNothing);
      await unmount(tester);
    });

    // Owner QA: the permission warning, a fuel question and another rider's SOS: only the banner and the pill.
    testWidgets('owner QA: permission warning + fuel question + SOS = only the banner and the one-line pill, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, fuelNeeded: () async => true);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(IncidentBanner), findsOneWidget);
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget);
      expect(find.byType(FuelGaugeCard), findsNothing);
      expect(find.byType(CockpitActionStack), findsNothing);
      expect(find.textContaining(RegExp(r'^\+\d+ more$')), findsNothing);
      // No alert: the permission warning is still the pill (never the big card on the map); the fuel question shows.
      await clearAlerts(tester);
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget);
      expect(find.text('RECHECK'), findsNothing);
      expect(find.byType(FuelGaugeCard), findsOneWidget);
      await unmount(tester);
    });

    // Safety audit (4): the fuel de-dup never removes a safety card.
    testWidgets('audit 4: a safety broadcast about a petrol bunk and an SOS from "Kiran Fuelwala" both show, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, otherSos: false, broadcast: 'Ravi last seen near HP Petrol Bunk');
      expect(find.textContaining('HP Petrol Bunk'), findsOneWidget, reason: 'a critical broadcast is never a fuel duplicate');
      await unmount(tester);
      await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, sosName: 'Kiran Fuelwala');
      expect(find.byType(IncidentBanner), findsOneWidget, reason: 'an SOS whose rider name says "fuel" still shows');
      await unmount(tester);
    });
  }

  // Item 2: the permission card on its own.
  group('item 2: permission card folds to a pill', () {
    Future<PermissionRevocationSafetyService> pumpCard(WidgetTester tester, {bool compact = false, TripPermission perm = TripPermission.bluetooth, Key? key}) async {
      AppTheme.use(AppPalette.dark);
      final s = PermissionRevocationSafetyService(checkInterval: Duration.zero)..setPermissionStateForTest(perm, false);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        home: Scaffold(body: CockpitPermissionWarningBanner(key: key, service: s, compact: compact, autoCollapse: true)),
      ));
      return s;
    }

    testWidgets('full card once, a pill after a minute and on the next showing; X and Fix it on the pill', (tester) async {
      await pumpCard(tester);
      expect(find.text('RECHECK'), findsOneWidget, reason: 'first showing: the full card');
      expect(find.byKey(const Key('cockpit_permission_compact')), findsNothing);
      await tester.pump(const Duration(seconds: 61));
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget, reason: 'after a minute: the pill');
      expect(find.text('RECHECK'), findsNothing);
      // v3.62 QA6: a short line that fits ("Remote & airbag off"), not the long feature name.
      expect(find.text(PermissionRevocationSafetyService.pillLabel(TripPermission.bluetooth)), findsOneWidget);
      final fix = find.byKey(const Key('cockpit_permission_settings_button'));
      expect(fix.hitTestable(), findsOneWidget, reason: 'Fix it on the pill');
      expect(tester.getSize(fix).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byKey(const Key('cockpit_permission_compact'))).height, lessThan(72), reason: 'one line');
      // Tap the pill: the full card, and the fold button brings the pill back.
      await tester.tap(find.byKey(const Key('cockpit_permission_expand')));
      await tester.pump();
      expect(find.text('RECHECK'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cockpit_permission_fold_button')));
      await tester.pump();
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget);
      // A new cockpit (same app run): the pill at once.
      await tester.pumpWidget(const SizedBox());
      final s = await pumpCard(tester, key: const Key('again'));
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget, reason: 'shown once already');
      // X dismisses from the pill.
      await tester.tap(find.byKey(const Key('cockpit_permission_dismiss_button')));
      await tester.pump();
      expect(s.hasActiveWarning, isFalse);
      expect(find.byKey(const Key('cockpit_permission_compact')), findsNothing);
    });

    testWidgets('during a critical alert: a pill from the first showing, essential ones too', (tester) async {
      await pumpCard(tester, compact: true);
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpCard(tester, compact: true, perm: TripPermission.location, key: const Key('loc'));
      expect(find.byKey(const Key('cockpit_permission_compact')), findsOneWidget);
      expect(find.byKey(const Key('cockpit_permission_dismiss_button')), findsNothing, reason: 'an essential warning cannot be dismissed');
      expect(find.byKey(const Key('cockpit_permission_settings_button')).hitTestable(), findsOneWidget);
    });

    testWidgets('an essential warning keeps the full card after a minute when no alert needs the room', (tester) async {
      await pumpCard(tester, perm: TripPermission.location);
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('RECHECK'), findsOneWidget);
      expect(find.byKey(const Key('cockpit_permission_compact')), findsNothing);
    });
  });

  group('safety audit, pure rules', () {
    test('audit 3: emergencies (another rider\'s SOS / crash, assistance) sort above the overspeed card', () {
      // (key, priority, order): overspeed is SOS priority with order 960; a crash can be group-safety priority.
      final slots = [
        ('LOCAL:OVERSPEED', AlertPriority.sos, 960),
        ('HAZARD:1', AlertPriority.hazard, 200),
        ('INCIDENT:crash:r_qa', AlertPriority.groupSafety, 900),
        ('ASSIST:9', AlertPriority.assistRequest, 900),
        ('SOS:r_lead', AlertPriority.sos, 900),
      ];
      const emergency = {'INCIDENT:crash:r_qa', 'ASSIST:9', 'SOS:r_lead'};
      final out = arrangeCockpitSlots(slots, priority: (s) => s.$2, order: (s) => s.$3, emergency: (s) => emergency.contains(s.$1));
      expect(out.map((s) => s.$1).toList(), ['SOS:r_lead', 'ASSIST:9', 'INCIDENT:crash:r_qa', 'LOCAL:OVERSPEED', 'HAZARD:1']);
    });

    test('audit 4: only the known fuel prompts and plain route / social fuel lines are de-duplicated', () {
      bool drop(String key, AlertTier tier, AlertPriority p, String title, {String? message, bool emergency = false, bool offer = true, bool refuel = true}) =>
          cockpitDropsAsFuelDuplicate(key: key, tier: tier, priority: p, title: title, message: message, emergency: emergency, fuelOfferCard: offer, refuelCard: refuel);
      expect(drop(SafetyConstants.promptFuel, AlertTier.important, AlertPriority.groupSafety, 'Fuel'), isTrue);
      expect(drop(SafetyConstants.promptFuel, AlertTier.important, AlertPriority.groupSafety, 'Fuel', offer: false), isFalse);
      expect(drop(SafetyConstants.promptRefuelCheck, AlertTier.important, AlertPriority.groupSafety, 'Filled up?'), isTrue);
      expect(drop('OFFLINE:r_qa', AlertTier.important, AlertPriority.groupSafety, 'Ravi is offline', message: 'Last seen near HP Petrol Bunk'), isFalse);
      expect(drop('BROADCAST', AlertTier.critical, AlertPriority.groupSafety, 'Safety message', message: 'Fuel spill on NH44'), isFalse);
      expect(drop('INCIDENT:sos:r_qa', AlertTier.critical, AlertPriority.sos, 'Kiran Fuelwala needs help', emergency: true), isFalse);
      expect(drop('ASSIST:1', AlertTier.important, AlertPriority.assistRequest, 'Fuel help needed', emergency: true), isFalse);
      expect(drop('GS:missing', AlertTier.important, AlertPriority.groupSafety, 'Fuel stop: Ravi missing'), isFalse);
      expect(drop('ROUTE:fuel_tip', AlertTier.normal, AlertPriority.routeInfo, 'Fuel stop ahead'), isTrue, reason: 'plain route info duplicate');
    });
  });

  // Safety audit (5): no points on the cockpit.
  testWidgets('audit 5: the stop review card in the cockpit shows no "+N RP" (it does outside the cockpit)', (tester) async {
    const dhaba = PlacePoi(id: 'n101', lat: 17.4330, lng: 78.3782, category: PoiCategory.food, tags: {'name': 'Sri Sai Dhaba', 'amenity': 'restaurant'});
    const flags = {
      FeatureFlagsService.redesignV362Flag: true,
      FeatureFlagsService.reviewsV2Flag: true,
      FeatureFlagsService.roadCredFlag: true,
    };
    final api = FakeRcApi(answers: FakeRcApi.defaultAnswers());
    FeatureFlagsService.instance = null;
    final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
    final rc = RoadCredService(api, featureOn: ff.isOn);
    addTearDown(rc.dispose);
    await tester.runAsync(rc.refresh);
    var now = kNow;
    final places = PlaceReviewService(api, clock: () => now, loadPrefs: false, featureOn: (_) => true)
      ..placesSource = (() => const [dhaba])
      ..rideActive = (() => true)
      ..emergencyOpen = (() => false);
    for (var i = 0; i <= 13; i++) {
      now += 60000;
      places.onFix(TrackPoint(ts: now, lat: dhaba.lat + 0.0001, lng: dhaba.lng, speedKmh: 0));
    }
    expect(places.prompt, isNotNull);
    // Outside the cockpit the card carries the points tag (so the check below means something).
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ],
      child: MaterialApp(home: Scaffold(body: StopNudgeCardV362(prompt: places.prompt!, service: places))),
    ));
    await tester.pump();
    expect(find.byKey(const Key('rev_rp_tag')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // Stopped at the dhaba (the card only shows when the bike is still).
    await pumpCockpit(tester, on: true, scale: 1.0, permissionCard: false, otherSos: false, mySpeed: 0, flagsOverride: flags, extraProviders: [
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<PlaceReviewService?>.value(value: places),
    ]);
    expect(find.byKey(const Key('rev_stop_nudge')), findsOneWidget, reason: 'the stop card shows in the cockpit');
    expect(find.byKey(const Key('rev_rp_tag')), findsNothing, reason: 'no points on the cockpit');
    expect(find.textContaining(RegExp(r'\bRP\b')), findsNothing);
    await unmount(tester);
  });

  // ---------------------------------------------------------------------------------------------------------------
  // v3.62 QA5 (B31-B36): the ride sheet was open when the same rider raised a second SOS (new alert id) after the Lead
  // closed the first one; the top card kept "QA Rookie is 5.4 km from the group" and, once the banner showed, the
  // SOS button sat on "Navigate to QA" and "Call QA" / "View Emergency" were under the sheet.

  /// Sets the open alerts of the fake ride (another rider's SOS ids) and tells the cockpit.
  Future<void> setAlerts(WidgetTester tester, List<SosAlertModel> alerts, {bool pumpOnce = false}) async {
    final c = buildConvoy(otherSos: false).copyWith(activeAlerts: alerts);
    lastConvoys.allConvoys[c.groupId] = c;
    lastConvoys.activeConvoy = c;
    lastConvoys.notifyListeners();
    if (pumpOnce) {
      await tester.pump();
    } else {
      await settle(tester);
    }
  }

  SosAlertModel qaSos(String id) =>
      SosAlertModel(alertId: id, userId: 'r_qa', userName: 'QA Rookie', lat: 17.4280, lng: 78.3700, timestamp: DateTime.now().millisecondsSinceEpoch);

  Future<void> expandSheet(WidgetTester tester) async {
    final sheet = tester.state<RideSheetState>(find.byType(RideSheet));
    sheet.toggle();
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 800));
  }

  for (final on in [false, true]) {
    final sw = on ? 'on' : 'off';
    testWidgets('QA5 item 1: SOS A closed, then a new SOS B of the same rider with the ride sheet open shows at once, switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, otherSos: false);
      await setAlerts(tester, [qaSos('SOS-A')]);
      expect(find.byType(IncidentBanner), findsOneWidget);
      await setAlerts(tester, const []); // the Lead closed A
      expect(find.byType(IncidentBanner), findsNothing);
      await expandSheet(tester);
      expect(tester.state<RideSheetState>(find.byType(RideSheet)).isExpanded, isTrue, reason: 'the sheet is open before SOS B');
      await setAlerts(tester, [qaSos('SOS-B')], pumpOnce: true);
      final banner = find.byType(IncidentBanner);
      expect(banner, findsOneWidget, reason: 'SOS B shows on the next frame');
      expect(tester.widget<IncidentBanner>(banner).incident.alertId, 'SOS-B');
      await settle(tester);
      expect(tester.state<RideSheetState>(find.byType(RideSheet)).isExpanded, isFalse, reason: 'the open sheet gives way to the SOS banner');
      expectBannerClear(tester, 'sheet was open', permissionCard: false);
      expectSosClear(tester, 'sheet was open');
      await unmount(tester);
    });

    for (final (name, physical, dpr, scale) in [
      ('portrait', big, bigDpr, 1.0),
      ('portrait x1.3', big, bigDpr, 1.3),
      ('small phone', const Size(720, 1480), 2.0, 1.0),
    ]) {
      testWidgets('QA5 item 3: SOS while the ride sheet is open: banner, its actions and the SOS button do not overlap, $name, switch $sw', (tester) async {
        await pumpCockpit(tester, on: on, scale: scale, permissionCard: false, otherSos: false, physical: physical, dpr: dpr);
        await expandSheet(tester);
        await setAlerts(tester, [qaSos('SOS-X')]);
        expectBannerClear(tester, name, permissionCard: false);
        expectSosClear(tester, name);
        final banner = tester.getRect(find.byType(IncidentBanner));
        expect(sosRect(tester).overlaps(banner), isFalse, reason: '$name: the SOS button ${sosRect(tester)} sits on the SOS banner $banner');
        // Trying to open the sheet during the SOS keeps the banner clear too.
        await expandSheet(tester);
        expectBannerClear(tester, '$name, sheet opened again', permissionCard: false);
        expect(sosRect(tester).overlaps(tester.getRect(find.byType(IncidentBanner))), isFalse);
        await unmount(tester);
      });
    }
  }

  testWidgets('QA5 item 10: Android Back with the ride sheet open closes the sheet first', (tester) async {
    await pumpCockpit(tester, on: true, scale: 1.0, permissionCard: false, otherSos: false);
    expect(LiveCockpitMapScreen.handleBack(), isFalse, reason: 'a closed sheet leaves Back to the shell');
    await expandSheet(tester);
    expect(LiveCockpitMapScreen.handleBack(), isTrue, reason: 'Back is used up closing the sheet');
    await settle(tester);
    expect(tester.state<RideSheetState>(find.byType(RideSheet)).isExpanded, isFalse);
    expect(LiveCockpitMapScreen.handleBack(), isFalse);
    await unmount(tester);
    expect(LiveCockpitMapScreen.handleBack(), isFalse, reason: 'no cockpit, no handler');
  });
  // ---------------------------------------------------------------------------------------------------------------
  // v3.62 QA6 SAFETY (r77_sos2_closed.png): one tap on the map during an SOS hid everything but the SOS button, the
  // red emergency banner included, until the next tap. The banner never hides; only non-critical chrome does.

  Future<void> tapMap(WidgetTester tester) async {
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    map.options.onTap!(const TapPosition(Offset(200, 300), Offset(200, 300)), const LatLng(17.43, 78.37));
    await settle(tester);
  }

  Offset sheetSlide(WidgetTester tester) =>
      tester.widget<AnimatedSlide>(find.ancestor(of: find.byType(RideSheet), matching: find.byType(AnimatedSlide)).first).offset;

  double hudOpacity(WidgetTester tester) =>
      tester.widget<AnimatedOpacity>(find.descendant(of: find.byKey(const Key('cockpit_hud_column')), matching: find.byType(AnimatedOpacity)).first).opacity;

  test('QA6 SAFETY: the top column hides on a map tap only without a critical alert', () {
    expect(LiveCockpitMapScreen.hudHidden(chromeHidden: true, criticalTop: false), isTrue);
    expect(LiveCockpitMapScreen.hudHidden(chromeHidden: true, criticalTop: true), isFalse);
    expect(LiveCockpitMapScreen.hudHidden(chromeHidden: false, criticalTop: true), isFalse);
    expect(LiveCockpitMapScreen.hudHidden(chromeHidden: false, criticalTop: false), isFalse);
  });

  for (final on in [false, true]) {
    final sw = on ? 'on' : 'off';
    for (final mine in [false, true]) {
      final who = mine ? 'my SOS' : "another rider's SOS";
      testWidgets('QA6 SAFETY: a map tap during $who hides the sheet, never the emergency banner; a second tap restores, switch $sw', (tester) async {
        await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, otherSos: false, mySos: mine);
        if (!mine) await setAlerts(tester, [qaSos('SOS-T')]);
        final banner = mine ? find.byKey(const Key('cockpit_hud_column')) : find.byType(IncidentBanner);
        expect(banner, findsOneWidget);
        expect(sheetSlide(tester), Offset.zero);
        await tapMap(tester);
        expect(sheetSlide(tester), isNot(Offset.zero), reason: 'the tap landed: the ride sheet slid away');
        expect(hudOpacity(tester), 1.0, reason: 'the emergency banner stays on screen');
        if (!mine) {
          expect(find.byType(IncidentBanner).hitTestable(), findsOneWidget, reason: 'and its buttons still answer');
          expect(find.text('Navigate to QA R.').hitTestable(), findsOneWidget);
        }
        expectSosClear(tester, 'map-only view during $who');
        await tapMap(tester);
        expect(sheetSlide(tester), Offset.zero, reason: 'a second tap brings the sheet back');
        expect(hudOpacity(tester), 1.0);
        await unmount(tester);
      });
    }

    testWidgets('QA6 control: without an emergency a map tap still hides the top column (map-only view), switch $sw', (tester) async {
      await pumpCockpit(tester, on: on, scale: 1.0, permissionCard: false, otherSos: false);
      expect(find.byType(IncidentBanner), findsNothing);
      await tapMap(tester);
      expect(hudOpacity(tester), 0.0);
      await tapMap(tester);
      expect(hudOpacity(tester), 1.0);
      await unmount(tester);
    });
  }
}
