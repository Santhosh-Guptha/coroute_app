// v3.62 wave 7 safety guard for the live cockpit re-skin: with `redesignV362` on, the SOS button is present, on screen,
// hit-testable and exactly its old size in every cockpit state we can reach in a widget test (sheet collapsed, sheet
// fully open, controls hidden, controls on the left, landscape), at text scale 1.0 and 1.3, light and dark. Each case
// is compared with the same case with the switch off. Safety alerts (another rider's SOS) still render with the
// switch on, as they do off.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import 'package:coroute_app/core/constants/ride_thresholds.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/sos_button.dart';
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
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/ride/incident_banner.dart';
import 'package:coroute_app/presentation/ride/ride_sheet.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/coroute_orbit_control.dart';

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

/// The same fake as test/review_v360_cockpit_text_test.dart (no socket, no GPS).
class _FakeConvoyService extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'GRP-V362';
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

RiderModel _rider(String id, String name, double lat, double lng, {String role = 'PACK'}) =>
    RiderModel(userId: id, name: name, lat: lat, lng: lng, speedKmh: 40, lastSeenEpochMs: 0, role: role);

enum _State { collapsed, sheetOpen, controlsHidden, controlsLeft, landscape }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Real Manrope (as the v3.60 cockpit test), so overflow is judged on the real font.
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

  test('the SOS hold is still 3 s', () => expect(RideThresholds.sosHold, const Duration(seconds: 3)));

  /// Pumps the cockpit in [state] and returns the SOS button's rect (after checking it is hit-testable).
  Future<Rect> sosRect(WidgetTester tester,
      {required bool on, required _State state, required double scale, required AppPalette palette, bool otherSos = false}) async {
    AppTheme.use(palette);
    final size = state == _State.landscape ? const Size(740, 360) : const Size(360, 740);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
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
      ..applyPayload({'flags': on ? {FeatureFlagsService.redesignV362Flag: true} : <String, bool>{}, 'updatedAt': 1}, persist: false);
    final settings = SettingsService();
    if (state == _State.controlsLeft) await settings.setCockpitControlsLeft(true);
    final convoys = _FakeConvoyService();
    final convoy = ConvoyModel(
      groupId: 'GRP-V362',
      name: 'Sunday chai run',
      joinCode: '456789',
      tripStatus: 'STARTED',
      createdByUserId: 'rider_me',
      createdByUserName: 'Test Rider',
      createdAtEpochMs: 0,
      riders: {
        'rider_me': _rider('rider_me', 'Test Rider', 17.4330, 78.3782),
        'r_lead': _rider('r_lead', 'Kiran Varma', 17.4390, 78.3820, role: 'LEAD'),
        'r_sweep': _rider('r_sweep', 'Divya N', 17.4280, 78.3700, role: 'SWEEPER'),
      },
      activeAlerts: [
        if (otherSos)
          SosAlertModel(alertId: 'A1', userId: 'r_sweep', userName: 'Divya N', lat: 17.4280, lng: 78.3700, timestamp: DateTime.now().millisecondsSinceEpoch, alertType: 'CRASH'),
      ],
    );
    convoys.allConvoys[convoy.groupId] = convoy;
    convoys.activeConvoy = convoy;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<ApiClient>.value(value: ApiClient()),
        ChangeNotifierProvider<AuthService>.value(value: _FakeAuthService()),
        ChangeNotifierProvider<ConvoyService>.value(value: convoys),
      ],
      child: MaterialApp(
        theme: AppTheme.themeFor(palette),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: const LiveCockpitMapScreen(convoyId: 'GRP-V362'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    if (state == _State.sheetOpen) {
      tester.state<RideSheetState>(find.byType(RideSheet)).toggle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (state == _State.controlsHidden) {
      // One tap on the map hides every control (v3.60); SOS never hides.
      await tester.tapAt(Offset(size.width / 2, size.height * 0.42));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(CorouteOrbitControl), findsNothing, reason: 'the controls should be hidden');
    }
    expect(find.byType(RideSosButton), findsOneWidget);
    expect(find.byType(RideSosButton).hitTestable(), findsOneWidget, reason: 'SOS must take a touch in $state');
    final sos = tester.getRect(find.byType(RideSosButton));
    expect(sos.left >= 0 && sos.top >= 0 && sos.right <= size.width && sos.bottom <= size.height, isTrue, reason: 'SOS fully on screen in $state: $sos');
    // The same button: 68 dp, the same hold and callback path.
    expect(tester.widget<SOSButton>(find.descendant(of: find.byType(RideSosButton), matching: find.byType(SOSButton))).size, 68);
    if (otherSos) expect(find.byType(IncidentBanner), findsWidgets, reason: 'another rider\'s SOS must show');
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    // Unmount so timers and animations stop before the next pump.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
    return sos;
  }

  for (final state in _State.values) {
    for (final scale in const [1.0, 1.3]) {
      for (final p in const {'light': AppPalette.light, 'dark': AppPalette.dark}.entries) {
        testWidgets('SOS with the switch on = SOS with it off: ${state.name}, x$scale, ${p.key}', (tester) async {
          final off = await sosRect(tester, on: false, state: state, scale: scale, palette: p.value);
          final on = await sosRect(tester, on: true, state: state, scale: scale, palette: p.value);
          expect(on.size.width, greaterThanOrEqualTo(off.size.width));
          expect(on.size.height, greaterThanOrEqualTo(off.size.height));
          expect(on, off, reason: 'the re-skin never moves or resizes SOS');
        });
      }
    }
  }

  testWidgets('another rider\'s SOS still shows with the switch on, as with it off', (tester) async {
    for (final on in [false, true]) {
      await sosRect(tester, on: on, state: _State.collapsed, scale: 1.0, palette: AppPalette.dark, otherSos: true);
    }
  });
}
