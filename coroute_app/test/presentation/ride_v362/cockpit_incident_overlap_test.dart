// v3.62 QA (S2, s2_after_dialog.png and sos_landscape.png): when ANOTHER rider sends SOS, the red incident banner
// ("EMERGENCY · QA needs help", Navigate / Call / View Emergency) must never be covered by the cockpit's right-hand
// control column (chat bubble, orientation, layers, night map, riders, zoom), the Orbit button or a map pill, it is
// fully on screen, and it sorts above lower-priority cards such as the permission warning. Nothing may cover the
// cockpit SOS button either (the Orbit button sat on it after turning the phone to landscape). Checked on a 1080x2400
// phone (411x914 dp at dpr 2.625) in portrait, in landscape and after turning portrait -> landscape, and on a 360x740
// phone, at text scale 1.0 and 1.3, with the v3.62 ride switch off and on. The SOS button's rect is pinned to its
// place before this fix.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
import 'package:coroute_app/data/services/permission_revocation_safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/ride/incident_banner.dart';
import 'package:coroute_app/presentation/ride/messages_sheet.dart';
import 'package:coroute_app/presentation/rider/hud/hud_controls.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_action_stack.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_permission_warning_banner.dart';

import '../../helpers/new_screens_off.dart';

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
  String? get systemBroadcastMessage => null;
  @override
  bool supports(dynamic feature) => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}

RiderModel _rider(String id, String name, double lat, double lng, {String role = 'PACK', String phone = ''}) =>
    RiderModel(userId: id, name: name, lat: lat, lng: lng, speedKmh: 40, lastSeenEpochMs: 0, role: role, phone: phone);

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
  ConvoyModel buildConvoy({required bool otherSos, bool secondSos = false}) => ConvoyModel(
        groupId: 'GRP-QA',
        name: 'QA group ride',
        joinCode: '456789',
        tripStatus: 'STARTED',
        createdByUserId: 'rider_me',
        createdByUserName: 'Test Rider',
        createdAtEpochMs: 0,
        riders: {
          'rider_me': _rider('rider_me', 'Test Rider', 17.4330, 78.3782),
          'r_lead': _rider('r_lead', 'Kiran Varma', 17.4390, 78.3820, role: 'LEAD'),
          'r_qa': _rider('r_qa', 'QA Rookie', 17.4280, 78.3700, phone: '+919800000000'),
        },
        activeAlerts: [
          if (otherSos)
            SosAlertModel(alertId: 'A1', userId: 'r_qa', userName: 'QA Rookie', lat: 17.4280, lng: 78.3700, timestamp: DateTime.now().millisecondsSinceEpoch),
          if (secondSos)
            SosAlertModel(alertId: 'A2', userId: 'r_lead', userName: 'Kiran Varma', lat: 17.4390, lng: 78.3820, timestamp: DateTime.now().millisecondsSinceEpoch),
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
    final c = buildConvoy(otherSos: false);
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
      double dpr = bigDpr}) async {
    AppTheme.use(AppPalette.dark);
    setView(tester, physical, dpr);
    addTearDown(tester.view.reset);
    final overflows = <String>[];
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      final s = d.toString();
      if (s.contains('overflowed')) {
        overflows.add(s.split('\n').first);
      } else {
        old?.call(d);
      }
    };
    addTearDown(() => FlutterError.onError = old);

    FeatureFlagsService.instance = null;
    final flags = FeatureFlagsService(ApiClient(), autoStart: false)
      ..applyPayload({
        'flags': on ? {FeatureFlagsService.redesignV362Flag: true} : newScreensOff,
        'updatedAt': 1,
      }, persist: false);
    final convoys = _FakeConvoyService();
    lastConvoys = convoys;
    final convoy = buildConvoy(otherSos: otherSos, secondSos: secondSos);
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
      ],
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: const LiveCockpitMapScreen(convoyId: 'GRP-QA'),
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
      'Navigate to QA': find.descendant(of: banner, matching: find.text('Navigate to QA')),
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
}
