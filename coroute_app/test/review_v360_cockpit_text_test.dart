import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_action_stack.dart';
import 'package:coroute_app/core/ui/ride_alert.dart';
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
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/hud/hud_controls.dart';
import 'package:coroute_app/presentation/ride/messages_sheet.dart' show RideChatButton;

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

class _FakeConvoyService extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'GRP-COCKPIT-1';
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

  bool approved = false;
  ConvoyModel? joinedConvoy;
  @override
  PendingJoin? pendingJoin = const PendingJoin(groupId: 'grp_1', rideName: 'Weekend Ride');

  @override
  Future<ConvoyModel?> joinConvoyByCode({required String code, required RiderModel rider}) async {
    if (approved) {
      pendingJoin = null;
      return joinedConvoy;
    }
    return null;
  }

  @override
  void clearPendingJoin() {
    pendingJoin = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}




/// v3.60.0 review: the live cockpit, solo and group, at the narrowest supported phone (320 dp) and a common
/// one (412 dp), text x1.0 and x1.3 (the app's cap, main.dart), dark and light: no overflow, SOS always shown.
/// Each case is also saved as a PNG for the visual review (docs/quality/device_qa_v3.60/render/, git-ignored).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Real Manrope and Material Icons, so the PNGs are readable and overflow is judged on the real font.
  setUpAll(_loadRealFonts);
  // flutter_map's tile cache asks path_provider for a folder; tests have no plugin, so give it the temp dir.
  setUpAll(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => Directory.systemTemp.path,
      ));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final mockWakelock = _MockWakelock();
    WakelockPlusPlatformInterface.instance = mockWakelock;
    wakelockPlusPlatformInstance = mockWakelock;
  });
  tearDown(() => AppTheme.use(AppPalette.dark));

  RiderModel rider(String id, String name, double lat, double lng, {String role = 'PACK', double speed = 52, String status = ''}) =>
      RiderModel(userId: id, name: name, lat: lat, lng: lng, speedKmh: speed, statusReason: status, lastSeenEpochMs: 0, role: role);

  final cases = <String, Map<String, RiderModel>>{
    'solo': {'rider_me': rider('rider_me', 'Test Rider', 17.4330, 78.3782)},
    'group': {
      'rider_me': rider('rider_me', 'Test Rider', 17.4330, 78.3782),
      'r_lead': rider('r_lead', 'Venkataramana Subrahmanyam', 17.4390, 78.3820, role: 'LEAD'),
      'r_mid': rider('r_mid', 'Lakshminarasimha Chakravarthy', 17.4310, 78.3760, status: 'FUELING'),
      'r_sweep': rider('r_sweep', 'Ananya Krishnamurthy', 17.4280, 78.3700, role: 'SWEEPER', speed: 0),
    },
  };

  for (final entry in cases.entries) {
    for (final size in const [Size(320, 640), Size(360, 740), Size(412, 915)]) {
      for (final scale in const [1.0, 1.3]) {
        for (final p in [AppPalette.dark, AppPalette.light]) {
          final name = '${entry.key}_${size.width.toInt()}_x${scale}_${p.isLight ? 'light' : 'dark'}';
          testWidgets('cockpit $name: no overflow, SOS on screen', (tester) async {
            AppTheme.use(p);
            tester.view.physicalSize = size * 2;
            tester.view.devicePixelRatio = 2;
            addTearDown(tester.view.reset);
            final overflows = <String>[];
            final old = FlutterError.onError;
            FlutterError.onError = (d) {
              final s = d.toString();
              if (s.contains('overflowed')) {
                overflows.add(s.split('\n').firstWhere((l) => l.contains('overflowed'), orElse: () => s).trim());
              } else {
                old?.call(d);
              }
            };
            addTearDown(() => FlutterError.onError = old);

            final convoys = _FakeConvoyService();
            final convoy = ConvoyModel(groupId: 'GRP-COCKPIT-1', name: 'Hyderabad Riders Club Sunday Breakfast', joinCode: '456789', tripStatus: 'STARTED', createdByUserId: 'rider_me', createdByUserName: 'Test Rider', createdAtEpochMs: 0, riders: entry.value);
            convoys.allConvoys[convoy.groupId] = convoy;
            convoys.activeConvoy = convoy;
            await tester.pumpWidget(MultiProvider(
              providers: [
                ChangeNotifierProvider<ApiClient>.value(value: ApiClient()),
                ChangeNotifierProvider<AuthService>.value(value: _FakeAuthService()),
                ChangeNotifierProvider<ConvoyService>.value(value: convoys),
              ],
              child: MaterialApp(
                theme: AppTheme.themeFor(p),
                builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
                home: const LiveCockpitMapScreen(convoyId: 'GRP-COCKPIT-1'),
              ),
            ));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
            expect(find.byType(RideSosButton), findsOneWidget);
            final sos = tester.getRect(find.byType(RideSosButton));
            expect(sos.left >= 0 && sos.top >= 0 && sos.right <= size.width && sos.bottom <= size.height, isTrue, reason: 'SOS fully on screen: $sos');
            // v3.60.0 review (P1): the Orbit button never covers a top card (it fades out when there is no room).
            await tester.pump(const Duration(milliseconds: 100));
            final fab = find.byKey(const Key('coroute_orbit_fab_button'));
            if (fab.evaluate().isNotEmpty) {
              final op = tester.widgetList<Opacity>(find.ancestor(of: fab, matching: find.byType(Opacity))).fold<double>(1, (a, o) => a * o.opacity);
              if (op > 0.5) {
                final f = tester.getRect(fab);
                for (final t in [find.byType(RideAlert), find.textContaining('Refuelling'), find.byType(CockpitActionStack)]) {
                  for (final e in t.evaluate()) {
                    final r = tester.getRect(find.byWidget(e.widget).first);
                    if (r.height > 0 && r.width > 0 && r.top < size.height * 0.6) {
                      expect(f.overlaps(r.deflate(1)), isFalse, reason: 'Orbit button $f covers a top card $r');
                    }
                  }
                }
              }
            }
            // v3.60.0 review (P2, D-2): the control column and the chat button stay below the top cards and
            // the Fuel / action stack.
            for (final c in [find.byType(HudControlColumn), find.byType(RideChatButton)]) {
              for (final ce in c.evaluate()) {
                final cr = tester.getRect(find.byWidget(ce.widget).first);
                for (final t in [find.byType(RideAlert), find.byType(CockpitActionStack)]) {
                  for (final e in t.evaluate()) {
                    final r = tester.getRect(find.byWidget(e.widget).first);
                    if (r.height > 0 && r.width > 0 && r.top < size.height * 0.6) {
                      expect(cr.overlaps(r.deflate(1)), isFalse, reason: '${ce.widget.runtimeType} $cr covers a top card $r');
                    }
                  }
                }
              }
            }
            // Review renders (evidence, git-ignored): written only with --update-goldens. They are not a
            // pixel regression check (the map and clocks differ slightly from run to run).
            if (autoUpdateGoldenFiles) {
              await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/quality/device_qa_v3.60/render/cockpit_$name.png'));
            }
            expect(overflows, isEmpty, reason: overflows.join('\n'));
          });
        }
      }
    }
  }
}

Future<void> _loadRealFonts() async {
  final manropeFile = File('assets/fonts/Manrope-Variable.ttf');
  if (manropeFile.existsSync()) {
    final bytes = Uint8List.fromList(manropeFile.readAsBytesSync());
    for (final fam in const ['Manrope', 'Roboto']) {
      final loader = FontLoader(fam)..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }

  File? findIconsFont() {
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <Directory>[
      if (envRoot != null && envRoot.isNotEmpty) Directory(envRoot),
      File(Platform.resolvedExecutable).parent.parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent,
    ];
    for (final root in candidates) {
      final f = File('${root.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}materialicons-regular.otf');
      if (f.existsSync()) return f;
    }
    return null;
  }

  final iconFile = findIconsFont();
  if (iconFile != null) {
    final bytes = Uint8List.fromList(iconFile.readAsBytesSync());
    final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}
