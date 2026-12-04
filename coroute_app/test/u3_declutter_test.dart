import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/presentation/journey/journey_data.dart';
import 'package:coroute_app/presentation/journey/journey_details_screen.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/device_diagnostic_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/gpx_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/expenses/pre_ride_checklist.dart';
import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/domain/explore/explore_config.dart';
import 'package:coroute_app/presentation/account/account_screen.dart';
import 'package:coroute_app/presentation/admin/feature_analytics_view.dart';
import 'package:coroute_app/presentation/checklist/pre_ride_checklist_screen.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_compat_gate.dart';
import 'package:coroute_app/presentation/explore/explore_screen.dart';
import 'package:coroute_app/presentation/report/replay_screen.dart';
import 'package:coroute_app/presentation/report/trip_report_screen.dart';
import 'package:coroute_app/presentation/ride/group_settings_sheet.dart';
import 'package:coroute_app/presentation/trips/trip_page_screen.dart';
import 'package:coroute_app/core/ui/ui.dart' show SwrCache;
import 'package:coroute_app/data/services/explore_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'helpers/new_screens_off.dart';

class _MockPhoneProbe extends PhoneProbe {
  const _MockPhoneProbe();
  @override
  bool get isMobile => false;
  @override
  bool get isAndroid => false;
  @override
  Future<bool> locationServiceEnabled() async => true;
  @override
  Future<({int? level, bool charging})> battery() async => (level: 85, charging: false);
  @override
  Future<Map<String, dynamic>> nativeProbe() async => const <String, dynamic>{};
}

class _FakeConvoys extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId;
  @override
  ConvoyModel? activeConvoy;
  @override
  Map<String, ConvoyModel> allConvoys = {};
  @override
  bool isOnline = true;
  @override
  bool get canChangeGroupSettings => true;
  @override
  bool get canEditRoute => true;
  @override
  bool get supportsRideRoles => true;
  @override
  bool get supportsPillionSeat => true;
  @override
  bool get isSettingsOnlyTripHead => false;
  @override
  bool supports(String cap) => true;
  @override
  String? lastError;
  @override
  bool get myLocationHidden => false;
  @override
  void Function(String groupId)? onPlanSaved;
  @override
  int get currentBatteryLevel => 85;
  @override
  bool get isCharging => false;
  @override
  bool get isRealGpsActive => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => (invocation.isGetter || invocation.isSetter) ? null : super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final manropeFile = File('assets/fonts/Manrope-Variable.ttf');
    if (manropeFile.existsSync()) {
      final bytes = Uint8List.fromList(manropeFile.readAsBytesSync());
      for (final fam in const ['Manrope', 'Roboto']) {
        final loader = FontLoader(fam)..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
    }
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    for (final root in [
      if (envRoot != null && envRoot.isNotEmpty) Directory(envRoot),
      File(Platform.resolvedExecutable).parent.parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent,
    ]) {
      final f = File('${root.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}materialicons-regular.otf');
      if (f.existsSync()) {
        final bytes = Uint8List.fromList(f.readAsBytesSync());
        final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        break;
      }
    }
  });

  Future<
      ({
        ApiClient api,
        AuthService auth,
        ConvoyService convoy,
        RealtimeService rt,
        TripStorageService trips,
        TripPlansService plans,
        DeviceDiagnosticService diag,
        FeatureFlagsService ff,
        ThemeController theme,
        MetaService meta,
        VoidCallback dispose,
      })> setupEnv({bool declutterMerge = true, bool withEmergencyContact = true}) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) async => 1);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/battery'), (_) async => 82);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/charging'), (_) async => 'discharging');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async {
      if (call.method == 'deviceInfo') {
        return {'manufacturer': 'Google', 'brand': 'google', 'model': 'Pixel 8', 'sdkInt': 34, 'hasAccel': true, 'hasGyro': true};
      }
      if (call.method == 'quickState') {
        return {'bgRestricted': false, 'dataSaverRestricted': false, 'smsDefaultSimSet': false};
      }
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/package_info'), (_) async => {
      'appName': 'CoRoute',
      'packageName': 'space.devmonks.coroute_app',
      'version': '3.60.0',
      'buildNumber': '10055',
      'buildSignature': '',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (_) async => true);

    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'u_ravi',
      AppConstants.keyUserName: 'Ravi Kumar',
      AppConstants.keyEmergencyContact: withEmergencyContact ? '+919900001122' : '',
    });
    FlutterSecureStorage.setMockInitialValues({'coroute_jwt': 'mock_jwt'});

    final api = ApiClient(
      httpClient: MockClient((req) async {
        final p = req.url.path;
        if (p.endsWith('/me')) {
          return http.Response(
            jsonEncode({
              'userId': 'u_ravi',
              'name': 'Ravi Kumar',
              'emergencyContact': withEmergencyContact ? '+919900001122' : '',
              'bloodGroup': withEmergencyContact ? 'O+' : '',
            }),
            200,
          );
        }
        if (p.endsWith('/tracks')) return http.Response(jsonEncode({'ok': true, 'tracks': []}), 200);
        if (p.endsWith('/timeline')) return http.Response(jsonEncode({'ok': true, 'events': []}), 200);
        if (p.contains('/trips/TRP1')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'trip': {
                'tripId': 'TRP1',
                'name': 'Weekend Hills Ride',
                'myRole': 'host',
                'myRsvp': 'going',
                'startName': 'Hebbal',
                'destinationName': 'Nandi Hills',
                'joinCode': '482910',
                'riders': [
                  {'userId': 'u_ravi', 'firstName': 'Ravi', 'rsvp': 'going'}
                ],
                'checklist': [
                  {'id': 'helmet', 'text': 'Helmet', 'required': true},
                  {'id': 'contacts', 'text': 'Emergency contact', 'auto': 'contact'},
                ],
                'myChecks': {},
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
      storage: const FlutterSecureStorage(),
    );
    await api.init();
    final rt = RealtimeService();
    final trips = TripStorageService(api);
    final convoy = _FakeConvoys();
    final auth = AuthService(api);
    await auth.revalidate();
    final plans = TripPlansService(api, convoy, realtime: rt);
    final diag = DeviceDiagnosticService(probe: const _MockPhoneProbe());
    final ff = FeatureFlagsService(api, autoStart: false);
    // The 3.60 screens under test: the v3.62 switches (ON by default since 3 Dec 2026) stay off here.
    ff.applyPayload({'flags': {...newScreensOff, 'declutterMerge': declutterMerge}, 'updatedAt': 100}, persist: false);
    final theme = ThemeController();
    final meta = MetaService(api);

    return (
      api: api,
      auth: auth,
      convoy: convoy,
      rt: rt,
      trips: trips,
      plans: plans,
      diag: diag,
      ff: ff,
      theme: theme,
      meta: meta,
      dispose: () {
        ff.dispose();
        plans.dispose();
        convoy.dispose();
        rt.dispose();
      },
    );
  }

  Future<void> snap(WidgetTester tester, GlobalKey key, String filename) async {
    await tester.runAsync(() async {
      final dir = Directory('docs/quality/u3_shots');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 1.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('${dir.path}/$filename').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('U3 A.1 ReplayScreen unifies telemetry HUD, elevation & GPX share sheet', (tester) async {
    final env = await setupEnv(declutterMerge: true);
    try {
      AppTheme.use(AppPalette.dark);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pts = [
        GpxTrackpoint(latitude: 12.9716, longitude: 77.5946, elevationM: 920, speedKmh: 62, timestamp: DateTime(2026, 11, 20, 6, 0)),
        GpxTrackpoint(latitude: 13.3409, longitude: 77.1010, elevationM: 840, speedKmh: 76, timestamp: DateTime(2026, 11, 20, 7, 0)),
        GpxTrackpoint(latitude: 13.3702, longitude: 77.6835, elevationM: 1478, speedKmh: 44, timestamp: DateTime(2026, 11, 20, 8, 0)),
      ];
      final key = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ApiClient>.value(value: env.api),
            ChangeNotifierProvider<AuthService>.value(value: env.auth),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: AppTheme.themeFor(AppPalette.dark),
              home: ReplayScreen(title: 'Nandi Hills Run', trackpoints: pts),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('62 km/h'), findsOneWidget);
      expect(find.text('920 m'), findsOneWidget);
      expect(find.byKey(const Key('replay_share_gpx')), findsOneWidget);
      await snap(tester, key, 'after_replay_unified.png');

      await tester.tap(find.byKey(const Key('replay_share_gpx')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Nandi Hills Run'), findsWidgets);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      env.dispose();
    }
  });

  testWidgets('U3 A.1 & B TripReportScreen hides duplicate Replay button when declutterMerge ON vs OFF', (tester) async {
    final trip = TripHistoryModel(
      tripId: 'T1',
      groupId: 'GRP1',
      tripName: 'Nandi Hills Run',
      startLocationName: 'Hebbal',
      destinationName: 'Nandi Hills',
      startTimeEpochMs: 1700000000000,
      endTimeEpochMs: 1700010800000,
      totalDistanceKm: 124.4,
      topSpeedKmh: 98.2,
      avgSpeedKmh: 58.6,
      userId: 'u_ravi',
      createdByUserName: 'Ravi Kumar',
    );

    // OFF: legacy AppBar Replay icon stays present.
    final envOff = await setupEnv(declutterMerge: false);
    try {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ApiClient>.value(value: envOff.api),
            ChangeNotifierProvider<AuthService>.value(value: envOff.auth),
            ChangeNotifierProvider<TripStorageService>.value(value: envOff.trips),
            ChangeNotifierProvider<ThemeController>.value(value: envOff.theme),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: envOff.ff),
          ],
          child: MaterialApp(home: TripReportScreen(trip: trip)),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('report_replay_appbar')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      envOff.dispose();
    }

    // ON: single unified Replay button; redundant AppBar Replay removed.
    final envOn = await setupEnv(declutterMerge: true);
    try {
      AppTheme.use(AppPalette.light);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      final key = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ApiClient>.value(value: envOn.api),
            ChangeNotifierProvider<AuthService>.value(value: envOn.auth),
            ChangeNotifierProvider<TripStorageService>.value(value: envOn.trips),
            ChangeNotifierProvider<ThemeController>.value(value: envOn.theme),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: envOn.ff),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: TripReportScreen(trip: trip)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const Key('report_replay_appbar')), findsNothing);
      await snap(tester, key, 'after_trip_report.png');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      envOn.dispose();
    }
  });

  testWidgets('U3 A.2 Unified PreRideChecklistScreen auto-ticks emergency contact & medical ID and shows beforeRide start bar', (tester) async {
    final env = await setupEnv(declutterMerge: true, withEmergencyContact: true);
    try {
      AppTheme.use(AppPalette.light);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Seed legacy default store tick to verify migration into userKey
      final legacy = PreRideChecklist()..toggle('helmet');
      await ChecklistStore.save('', legacy);

      final key = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthService>.value(value: env.auth),
            ChangeNotifierProvider<ConvoyService>.value(value: env.convoy),
            ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: AppTheme.themeFor(AppPalette.light),
              home: const PreRideChecklistScreen(userKey: 'u_migrated', beforeRide: true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('checklist_start_ride')), findsOneWidget);
      final migrated = await ChecklistStore.load('u_migrated');
      expect(migrated.done, contains('helmet'));
      expect(find.text('Do not show for 24 hours'), findsOneWidget);
      await snap(tester, key, 'after_checklist_unified.png');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      env.dispose();
    }
  });

  testWidgets('U3 A.3 & B & C PreRideCompatGate compact sheet, TripPage banner, Explore inline map, Admin & hidden flags', (tester) async {
    final env = await setupEnv(declutterMerge: true, withEmergencyContact: true);
    try {
      AppTheme.use(AppPalette.light);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. PreRideCompatGate compact sheet -> Safety health card + screenshot
      final gateKey = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DeviceDiagnosticService>.value(value: env.diag),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: RepaintBoundary(
            key: gateKey,
            child: MaterialApp(
              theme: AppTheme.themeFor(AppPalette.light),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(onPressed: () => PreRideCompatGate.ensure(ctx), child: const Text('Go')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('compat_compact_status')), findsOneWidget);
      await snap(tester, gateKey, 'after_compat_gate.png');

      // 2. TripPageScreen one-time confirmation banner + screenshot
      await env.plans.loadDetail('TRP1');
      final tripKey = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ApiClient>.value(value: env.api),
            ChangeNotifierProvider<AuthService>.value(value: env.auth),
            ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: RepaintBoundary(
            key: tripKey,
            child: MaterialApp(
              theme: AppTheme.themeFor(AppPalette.light),
              home: const TripPageScreen(tripId: 'TRP1', justPlanned: true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const Key('trip_planned_banner')), findsOneWidget);
      await snap(tester, tripKey, 'after_trip_page_banner.png');

      // 3. AccountScreen deduplicates EditProfile emergency row when declutterMerge ON & contact+medical set
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthService>.value(value: env.auth),
            ChangeNotifierProvider<MetaService>.value(value: env.meta),
            ChangeNotifierProvider<TripStorageService>.value(value: env.trips),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const AccountScreen(embedded: true)),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('profile_account')), findsOneWidget);
      expect(find.byKey(const Key('profile_emergency')), findsNothing);

      // 4. FeatureAnalyticsView removed redundant 'Refresh analytics' body button
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<ApiClient>.value(value: env.api)],
          child: MaterialApp(home: const Scaffold(body: FeatureAnalyticsView())),
        ),
      );
      await tester.pump();
      expect(find.text('Refresh analytics'), findsNothing);

      // 5. Tabbed JourneyDetailsScreen combines Route & stops + Story
      final journeyData = JourneyData.build(
        trip: TripHistoryModel(
          tripId: 'T_J',
          groupId: 'GRP_J',
          tripName: 'Nandi Run',
          startLocationName: 'Hebbal',
          destinationName: 'Nandi Hills',
          startTimeEpochMs: 1700000000000,
          endTimeEpochMs: 1700010800000,
          totalDistanceKm: 90,
          topSpeedKmh: 85,
          avgSpeedKmh: 52,
          userId: 'u_ravi',
          createdByUserName: 'Ravi',
        ),
        report: null,
        events: [
          TimelineEventModel(
            eventId: 'e1',
            groupId: 'GRP_J',
            type: 'STOPPED',
            startedAt: 1700003600000,
            endedAt: 1700004800000,
            durationMs: 1200000,
            placeName: 'Kamath Upachar',
            lat: 13.3,
            lng: 77.6,
          ),
        ],
        tracks: null,
        myId: 'u_ravi',
        history: const [],
        hm: (ms) => '07:00',
        dur: (ms) => '20 min',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.themeFor(AppPalette.light),
          home: JourneyDetailsScreen(title: 'Nandi Run', data: journeyData, events: const []),
        ),
      );
      await tester.pump();
      expect(find.text('Route & stops'), findsOneWidget);
      expect(find.text('Story'), findsOneWidget);

      // 6. ExploreScreen renders cleanly without throwing under declutterMerge
      SwrCache.shared.put(
        ExploreService.dataKey,
        ExploreData(
          ExploreConfig.fallback,
          [Destination.fromJson({'id': 'd1', 'name': 'Nandi Hills', 'lat': 13.37, 'lng': 77.68})!],
          const {},
        ),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ApiClient>.value(value: env.api),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const ExploreScreen()),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('explore_search')), findsOneWidget);
      SwrCache.shared.clear();

      // 6. GroupSettingsView hides disabled admin switch controls instead of disabled UI
      final ffOff = FeatureFlagsService(env.api, autoStart: false);
      ffOff.applyPayload({'flags': {'guardianLink': false, 'rideRoles': false, 'autoRoles': false}, 'updatedAt': 200}, persist: false);
      final fakeConvoySvc = _FakeConvoys();
      final model = ConvoyModel(
        groupId: 'GRP1',
        name: 'Test Ride',
        joinCode: '112233',
        tripStatus: 'STARTED',
        createdByUserId: 'u_ravi',
        createdByUserName: 'Ravi',
        createdAtEpochMs: 1,
        riders: {
          'u_ravi': RiderModel(userId: 'u_ravi', name: 'Ravi', lat: 13.0, lng: 77.5, speedKmh: 0, lastSeenEpochMs: 1),
          'u_2': RiderModel(userId: 'u_2', name: 'Arjun', lat: 13.01, lng: 77.5, speedKmh: 0, lastSeenEpochMs: 1),
        },
      );
      fakeConvoySvc.activeGroupId = 'GRP1';
      fakeConvoySvc.activeConvoy = model;
      fakeConvoySvc.allConvoys['GRP1'] = model;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ConvoyService>.value(value: fakeConvoySvc),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: ffOff),
          ],
          child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: GroupSettingsView(convoyId: 'GRP1')))),
        ),
      );
      await tester.pump();
      expect(find.text('Share with a Ride Guardian'), findsNothing);
      expect(find.textContaining('Turned off for now'), findsNothing);
      fakeConvoySvc.dispose();
      ffOff.dispose();
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      env.dispose();
    }
  });

  // v3.62 QA5 (item 7): "3 phone checks need attention" came up three times in one ride start.
  testWidgets('QA5 item 7: after Continue anyway, later gate calls in the start flow (and calls at the same time) show no sheet', (tester) async {
    final env = await setupEnv(declutterMerge: true, withEmergencyContact: true);
    PreRideCompatGate.resetForTest();
    addTearDown(PreRideCompatGate.resetForTest);
    try {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final answers = <bool>[];
      late BuildContext ctx;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DeviceDiagnosticService>.value(value: env.diag),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
          ],
          child: MaterialApp(
            theme: AppTheme.themeFor(AppPalette.light),
            home: Builder(builder: (c) {
              ctx = c;
              return const Scaffold(body: SizedBox.expand());
            }),
          ),
        ),
      );
      // Two steps ask at once: one sheet, one answer for both.
      PreRideCompatGate.ensure(ctx).then(answers.add);
      PreRideCompatGate.ensure(ctx).then(answers.add);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('compat_compact_status')), findsOneWidget);
      await tester.tap(find.text('Continue anyway'));
      await tester.pumpAndSettle();
      expect(answers, [true, true]);
      // The planner's Start and the cockpit start ask again: no sheet within 2 minutes.
      for (var i = 0; i < 2; i++) {
        PreRideCompatGate.ensure(ctx).then(answers.add);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('compat_compact_status')), findsNothing, reason: 'call ${i + 2} must not show the sheet again');
      }
      await tester.pumpAndSettle();
      expect(answers, [true, true, true, true]);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      env.dispose();
    }
  });
}
