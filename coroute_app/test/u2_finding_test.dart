import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/l10n/l10n.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/app_lock_service.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/finding/find_anything_index.dart';
import 'package:coroute_app/presentation/finding/find_anything_catalog.dart';
import 'package:coroute_app/presentation/finding/find_anything_screen.dart';
import 'package:coroute_app/presentation/finding/highlight_pulse.dart';
import 'package:coroute_app/presentation/home/home_next_steps_card.dart';
import 'package:coroute_app/presentation/home/home_screen.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_privacy_v362_screen.dart';
import 'package:coroute_app/presentation/rider/trip_history_screen.dart';
import 'package:coroute_app/presentation/score/leaderboard_screen.dart';
import 'package:coroute_app/presentation/settings/feature_catalog.dart';
import 'package:coroute_app/presentation/settings/features_guide_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';
import 'package:coroute_app/presentation/shell/coroute_nav_bar.dart';
import 'package:coroute_app/presentation/trips/my_trips_screen.dart';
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
  bool get hasUnconfirmedRide => false;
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

  Future<void> snap(WidgetTester tester, GlobalKey key, String filename) async {
    await tester.runAsync(() async {
      final dir = Directory('docs/quality/u2_shots');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 1.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('${dir.path}/$filename').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<
      ({
        ApiClient api,
        AuthService auth,
        ConvoyService convoy,
        CrewsService crews,
        FriendsService friends,
        AppLockService appLock,
        RealtimeService rt,
        SettingsService settings,
        TripStorageService trips,
        TripPlansService plans,
        FeatureFlagsService ff,
        ThemeController theme,
        MetaService meta,
        VoidCallback dispose,
      })> setupEnv({
    bool findAnything = true,
    bool homeNextSteps = true,
    bool settingsSearch = true,
    bool withEmergency = true,
    bool leaderboardEmpty = true,
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) async => 1);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async {
      if (call.method == 'quickState') return {'bgRestricted': false, 'dataSaverRestricted': false};
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (_) async => true);

    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'u_ravi',
      AppConstants.keyUserName: 'Ravi Kumar',
      AppConstants.keyEmergencyContact: withEmergency ? '+919900001122' : '',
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
              'emergencyContact': withEmergency ? '+919900001122' : '',
              'bloodGroup': withEmergency ? 'O+' : '',
            }),
            200,
          );
        }
        if (p.startsWith('/trips') && req.url.queryParameters['scope'] != null) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'trips': [
                {
                  'tripId': 'TRP_U2',
                  'name': 'Coorg Mist Run',
                  'status': 'planned',
                  'scheduledAt': DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch,
                  'startName': 'Bengaluru',
                  'destinationName': 'Madikeri',
                  'joinCode': '552211',
                },
              ],
            }),
            200,
          );
        }
        if (p.endsWith('/leaderboard')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'topScore': leaderboardEmpty ? [] : [{'username': 'ravi', 'value': 98}],
              'topDistanceKm': [],
              'topHours': [],
              'topRides': [],
              'longestRideKm': [],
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
    final settings = SettingsService();
    await settings.load();
    final trips = TripStorageService(api);
    final convoy = _FakeConvoys();
    final auth = AuthService(api);
    await auth.revalidate();
    final plans = TripPlansService(api, convoy, realtime: rt);
    final crews = CrewsService(api, autoStart: false);
    final friends = FriendsService(api, autoStart: false);
    final appLock = AppLockService(lockAvailable: () async => true);
    final ff = FeatureFlagsService(api, autoStart: false);
    ff.applyPayload({
      'flags': {
        ...newScreensOff,
        'findAnything': findAnything,
        'homeNextSteps': homeNextSteps,
        'settingsSearch': settingsSearch,
      },
      'updatedAt': 500,
    }, persist: false);
    final theme = ThemeController();
    final meta = MetaService(api);

    return (
      api: api,
      auth: auth,
      convoy: convoy,
      crews: crews,
      friends: friends,
      appLock: appLock,
      rt: rt,
      settings: settings,
      trips: trips,
      plans: plans,
      ff: ff,
      theme: theme,
      meta: meta,
      dispose: () {
        ff.dispose();
        plans.dispose();
        crews.dispose();
        friends.dispose();
        appLock.dispose();
        convoy.dispose();
        rt.dispose();
      },
    );
  }

  group('U2 Pure Search Engine & Catalog', () {
    test('synonym mapping finds Medical ID, Guardian, Talk, Offline, Fuel, Crash, Helmet', () {
      final entries = FindAnythingCatalog.build();
      final idx = FindAnythingIndex(entries);

      expect(idx.search('blood').first.entry.id, contains('emergency_contact'));
      expect(idx.search('allergy').map((r) => r.entry.id), contains('setting:emergency_contact'));
      expect(idx.search('family').map((r) => r.entry.id), contains('setting:emergency_contact'));
      expect(idx.search('parents').map((r) => r.entry.id), anyElement(contains('guardian')));
      expect(idx.search('intercom').map((r) => r.entry.id), contains('setting:voice'));
      expect(idx.search('walkie').map((r) => r.entry.id), contains('setting:voice'));
      expect(idx.search('no signal').map((r) => r.entry.id), contains('setting:offline_map'));
      expect(idx.search('offline').map((r) => r.entry.id), contains('setting:offline_map'));
      expect(idx.search('petrol').map((r) => r.entry.id), contains('setting:fuel'));
      expect(idx.search('fall').map((r) => r.entry.id), contains('setting:crash_detection'));
      expect(idx.search('helmet').map((r) => r.entry.id), contains('setting:voice'));
      expect(idx.search('earbuds').map((r) => r.entry.id), contains('setting:voice'));
    });

    // v3.62 QA: "sign out" / "log out" found nothing.
    test('sign out / log out find the Sign out entry (it opens My profile)', () {
      final idx = FindAnythingIndex(FindAnythingCatalog.build());
      for (final q in ['sign out', 'Sign out', 'log out', 'logout', 'signout']) {
        expect(idx.search(q).first.entry.id, 'setting:sign_out', reason: q);
      }
      expect(idx.search('sign out').first.entry.target.screenId, 'my_profile');
    });

    // v3.62 QA: Crash detection, Data saver, Offline maps, Language, Send feedback were listed twice.
    test('no title is listed twice (a feature named like a setting folds into the setting)', () {
      final entries = FindAnythingCatalog.build();
      final titles = [for (final e in entries) e.title.trim().toLowerCase()];
      expect(titles.toSet().length, titles.length, reason: 'duplicates: ${[for (final t in titles.toSet()) if (titles.where((x) => x == t).length > 1) t]}');
      for (final t in ['crash detection', 'data saver', 'offline maps', 'language', 'send feedback']) {
        final hits = [for (final e in entries) if (e.title.toLowerCase() == t) e];
        if (hits.isEmpty) continue;
        expect(hits.single.source, isNot(FindSourceKind.feature), reason: t);
      }
      // The folded feature's words still find the setting.
      final crash = featureCatalog.firstWhere((f) => f.name.toLowerCase() == 'crash detection', orElse: () => featureCatalog.first);
      if (crash.name.toLowerCase() == 'crash detection') {
        expect(entries.firstWhere((e) => e.id == 'setting:crash_detection').keywords, contains(crash.id));
      }
    });

    // v3.62 QA: one leaderboard switch with one name; "who sees what" replaces "who sees my riding".
    test('leaderboard entry uses the Who sees what label; "who sees what" finds the privacy screen', () {
      final entries = FindAnythingCatalog.build();
      expect(entries.firstWhere((e) => e.id == 'setting:public_leaderboard').title, ProfilePrivacyV362Screen.leaderboardLabel);
      expect(entries.where((e) => e.title == 'Leaderboard visibility'), isEmpty);
      expect(FindAnythingIndex(entries).search('who sees what').first.entry.id, 'setting:who_sees_what');
      expect(entries.expand((e) => e.keywords).where((k) => k.toLowerCase().contains('who sees my riding')), isEmpty);
    });

    test('ranking prioritizes exact/prefix titles, recent caps at 5, popular is 6 safety-first', () {
      final entries = FindAnythingCatalog.build();
      final idx = FindAnythingIndex(entries);

      final hits = idx.search('offline maps');
      expect(hits.first.entry.id, 'setting:offline_map');

      var recent = <String>[];
      for (final id in ['setting:fuel', 'setting:voice', 'action:sos', 'setting:offline_map', 'setting:data_saver', 'setting:language', 'setting:fuel']) {
        recent = pushRecentFindId(recent, id);
      }
      expect(recent.length, 5);
      expect(recent.first, 'setting:fuel');
      expect(idx.recentItems(recent).length, 5);

      final pop = idx.popularItems();
      expect(pop.length, 6);
      expect(pop.first.id, 'action:sos');
    });

    test('every featureCatalog item resolves to an entry and search runs under 50 ms', () {
      final base = FindAnythingCatalog.build();
      for (final f in featureCatalog) {
        // v3.62 QA: a feature named like a setting / action is found through that one entry.
        final named = base.any((e) => e.title.toLowerCase() == f.name.toLowerCase());
        expect(base.any((e) => e.id == 'feature:${f.id}') || named, isTrue, reason: '${f.id} indexed');
      }

      // Benchmark with +50 extra local items
      final large = [
        ...base,
        for (var i = 0; i < 40; i++)
          FindEntry(
            id: 'trip_hist:T$i',
            title: 'Ride to Hills $i',
            subtitle: 'Hebbal to Nandi $i',
            breadcrumb: 'Trips > History',
            source: FindSourceKind.trip,
            target: FindTargetRoute('trip_report', itemId: 'T$i'),
            keywords: ['hills', 'weekend', 'route $i'],
          ),
      ];
      final sw = Stopwatch()..start();
      final idx = FindAnythingIndex(large);
      for (final q in ['blood', 'no signal', 'helmet', 'petrol', 'hills 35', 'dark mode', 'xyz_missing']) {
        idx.search(q);
      }
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(50));
    });
  });

  group('U2 Find anything UI, Analytics & Screenshots', () {
    testWidgets('empty state shows popular, query filters with synonyms, no-result opens pre-filled feedback, analytics logs no query text', (tester) async {
      final env = await setupEnv(findAnything: true);
      final recordedEvents = <String>[];
      FindAnythingTracker.onEvent = recordedEvents.add;
      addTearDown(() => FindAnythingTracker.onEvent = null);

      try {
        await env.trips.saveTrip(
          TripHistoryModel(
            tripId: 'T_OFFLINE',
            groupId: 'G1',
            tripName: 'Sakleshpur Mist Offline',
            startLocationName: 'Bengaluru',
            destinationName: 'Sakleshpur',
            startTimeEpochMs: 1700000000000,
            endTimeEpochMs: 1700007200000,
            totalDistanceKm: 220,
            topSpeedKmh: 90,
            avgSpeedKmh: 55,
            userId: 'u_ravi',
          ),
          userId: 'u_ravi',
        );

        AppTheme.use(AppPalette.light);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final key = GlobalKey();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ApiClient>.value(value: env.api),
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
              ChangeNotifierProvider<TripStorageService>.value(value: env.trips),
              ChangeNotifierProvider<CrewsService>.value(value: env.crews),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<ThemeController>.value(value: env.theme),
              ChangeNotifierProvider<MetaService>.value(value: env.meta),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const FindAnythingScreen()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.text('Popular & safety'), findsOneWidget);
        expect(find.text('Emergency SOS'), findsOneWidget);
        await snap(tester, key, 'find_anything_popular_light.png');

        // Type secret/synonym query and verify offline trip + synonym + analytics privacy
        await tester.enterText(find.byKey(const Key('find_anything_input')), 'blood');
        await tester.pump();
        expect(find.text('Emergency contact & Medical ID'), findsWidgets);
        expect(find.text('Settings > Safety'), findsWidgets);

        await tester.enterText(find.byKey(const Key('find_anything_input')), 'Sakleshpur Mist');
        await tester.pump();
        expect(find.text('Sakleshpur Mist Offline'), findsOneWidget);

        // Verify analytics recorded ONLY 'searchUsed' and NO query text anywhere in Find prefs
        expect(recordedEvents, [FindAnythingIndex.searchUsedAnalyticsEvent]);
        final sp = await SharedPreferences.getInstance();
        expect(sp.getInt(FindAnythingTracker.prefsSearchUsedCountKey), 1);
        for (final prefKey in sp.getKeys()) {
          if (!prefKey.startsWith('coroute_find')) continue;
          final v = sp.get(prefKey)?.toString() ?? '';
          expect(v.toLowerCase(), isNot(contains('blood')));
          expect(v.toLowerCase(), isNot(contains('sakleshpur')));
        }

        // Empty query fallback -> pre-filled Send feedback
        await tester.enterText(find.byKey(const Key('find_anything_input')), 'nonexistent_gizmo');
        await tester.pump();
        expect(find.text('Nothing for "nonexistent_gizmo"'), findsOneWidget);
        expect(find.byKey(const Key('find_empty_features_guide')), findsOneWidget);
        await snap(tester, key, 'find_anything_empty_light.png');

        await tester.tap(find.byKey(const Key('find_empty_feedback')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const ValueKey('feedback_text')), findsOneWidget);
        expect(find.text('Could not find: "nonexistent_gizmo"'), findsOneWidget);

        // Clean Back returns to FindAnythingScreen
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('find_anything_input')), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });

    testWidgets('dark results + HighlightPulse honors reduced motion', (tester) async {
      final env = await setupEnv();
      try {
        AppTheme.use(AppPalette.dark);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final key = GlobalKey();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
              ChangeNotifierProvider<TripStorageService>.value(value: env.trips),
              ChangeNotifierProvider<CrewsService>.value(value: env.crews),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(theme: AppTheme.themeFor(AppPalette.dark), home: const FindAnythingScreen()),
            ),
          ),
        );
        await tester.pump();
        await tester.enterText(find.byKey(const Key('find_anything_input')), 'blood');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await snap(tester, key, 'find_anything_results_dark.png');

        // HighlightPulse with reduced motion active renders static key without overflow
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.themeFor(AppPalette.light),
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(
                body: HighlightPulse(
                  active: true,
                  child: const Padding(padding: EdgeInsets.all(12), child: Text('Pulsed setting')),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('highlight_pulse_active')), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(find.byKey(const ValueKey('highlight_pulse_active')), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });
  });

  group('U2 Home Next Steps, Settings Search & Always-On Fixes', () {
    testWidgets('HomeNextStepsCard caps at 3 items, hides persistently, and hides when riding or flag off', (tester) async {
      final env = await setupEnv(homeNextSteps: true);
      try {
        AppTheme.use(AppPalette.light);
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final shotKey = GlobalKey();
        Widget wrap(Widget child) => MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthService>.value(value: env.auth),
                ChangeNotifierProvider<ConvoyService>.value(value: env.convoy),
                ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
                ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
              ],
              child: RepaintBoundary(
                key: shotKey,
                child: MediaQuery(
                  data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(2.0)),
                  child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: Scaffold(body: SingleChildScrollView(child: child))),
                ),
              ),
            );

        await tester.pumpWidget(
          wrap(
            const HomeNextStepsCard(
              emergencyContactSetOverride: false,
              medicalIdSetOverride: false,
              permissionsOkOverride: false,
              garageBikeAddedOverride: false,
              fuelSetOverride: false,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.byKey(const Key('home_next_steps_card')), findsOneWidget);
        expect(find.text('3 left'), findsOneWidget);
        await snap(tester, shotKey, 'home_next_steps_s2.png');

        // Hide first item -> persists in SharedPreferences and brings next item into <=3 window
        await tester.tap(find.byKey(const ValueKey('next_step_hide_emergency_contact')));
        await tester.pump();
        expect(find.byKey(const ValueKey('next_step_emergency_contact')), findsNothing);
        expect(find.byKey(const ValueKey('next_step_garage_bike')), findsOneWidget);

        // Active ride hides Next steps
        (env.convoy as _FakeConvoys).activeGroupId = 'LIVE_1';
        (env.convoy as _FakeConvoys).notifyListeners();
        await tester.pump();
        expect(find.byKey(const Key('home_next_steps_card')), findsNothing);
        (env.convoy as _FakeConvoys).activeGroupId = null;

        // Flag off hides Next steps
        env.ff.applyPayload({'flags': {...newScreensOff, 'homeNextSteps': false}, 'updatedAt': 999}, persist: false);
        await tester.pump();
        expect(find.byKey(const Key('home_next_steps_card')), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });

    // v3.62 QA: Settings search did not find Sign out (it lives on My profile).
    testWidgets('Settings search: "sign out" and "log out" find a Sign out row; it is not in the plain list', (tester) async {
      final env = await setupEnv(settingsSearch: true);
      try {
        AppTheme.use(AppPalette.light);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<ThemeController>.value(value: env.theme),
              ChangeNotifierProvider<FriendsService>.value(value: env.friends),
              ChangeNotifierProvider<AppLockService>.value(value: env.appLock),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
              ChangeNotifierProvider<MetaService>.value(value: env.meta),
            ],
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const SettingsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byKey(const ValueKey('settings_sign_out')), findsNothing);
        for (final q in ['sign out', 'log out', 'logout']) {
          await tester.enterText(find.byKey(const ValueKey('settings_search_input')), q);
          await tester.pump();
          expect(find.byKey(const ValueKey('settings_sign_out')), findsOneWidget, reason: q);
          expect(find.text('On My profile'), findsOneWidget);
        }
        // Only a direct match: a synonym of the account group ("pin") does not list it.
        await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'pin');
        await tester.pump();
        expect(find.byKey(const ValueKey('settings_sign_out')), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });

    testWidgets('SettingsScreen with settingsSearch shows sticky order, Changed by you, synonym filter, safe Reset, and textScale 2.0 clean layout', (tester) async {
      final env = await setupEnv(settingsSearch: true);
      try {
        await env.settings.setLowData(true);
        await env.theme.setPreference(ThemePreference.dark);
        await env.settings.setLanguage(AppLanguage.hi);

        AppTheme.use(AppPalette.light);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final key = GlobalKey();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<ThemeController>.value(value: env.theme),
              ChangeNotifierProvider<FriendsService>.value(value: env.friends),
              ChangeNotifierProvider<AppLockService>.value(value: env.appLock),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
              ChangeNotifierProvider<MetaService>.value(value: env.meta),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                theme: AppTheme.themeFor(AppPalette.light),
                home: const SettingsScreen(initialHighlightKey: 'settings_data_saver'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.text('Maps & offline'), findsWidgets);
        expect(find.text('Account & privacy'), findsWidgets);
        expect(find.byKey(const Key('settings_reset_safety')), findsNothing);
        expect(find.byKey(const Key('settings_changed_data_saver')), findsOneWidget);
        expect(find.byKey(const Key('settings_changed_appearance')), findsOneWidget);
        expect(find.byKey(const Key('settings_changed_language')), findsOneWidget);
        await snap(tester, key, 'settings_search_grouped_light.png');

        // Scroll back to top and confirm Safety header is visible without a Reset button
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
        await tester.pump();
        expect(find.text('Safety'), findsWidgets);
        expect(find.byKey(const Key('settings_reset_safety')), findsNothing);

        // Scroll back to Maps & offline and Reset resets lowData back to false
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -450));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('settings_reset_offline')));
        await tester.pump();
        expect(env.settings.lowData, isFalse);

        // Search synonym 'no signal' -> shows Offline maps & Data saver
        await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'no signal');
        await tester.pump();
        expect(find.text('Offline maps'), findsOneWidget);
        expect(find.text('Data saver'), findsOneWidget);
        await tester.enterText(find.byKey(const ValueKey('settings_search_input')), '');
        await tester.pump();

        // Dark 360x640 textScale 2.0 matrix check
        AppTheme.use(AppPalette.dark);
        tester.view.physicalSize = const Size(360, 640);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<ThemeController>.value(value: env.theme),
              ChangeNotifierProvider<FriendsService>.value(value: env.friends),
              ChangeNotifierProvider<AppLockService>.value(value: env.appLock),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
              ChangeNotifierProvider<MetaService>.value(value: env.meta),
            ],
            child: RepaintBoundary(
              key: key,
              child: MediaQuery(
                data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(2.0)),
                child: MaterialApp(theme: AppTheme.themeFor(AppPalette.dark), home: const SettingsScreen()),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await snap(tester, key, 'settings_search_s2_dark.png');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });

    testWidgets('HomeScreen gates findAnything & homeNextSteps cleanly; CoRouteNavBar long-press & long-list sticky headers / empty CTAs work', (tester) async {
      final env = await setupEnv(findAnything: true, homeNextSteps: true, settingsSearch: true);
      try {
        AppTheme.use(AppPalette.light);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. HomeScreen ON vs OFF
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<ConvoyService>.value(value: env.convoy),
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<TripStorageService>.value(value: env.trips),
              ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
            ],
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const HomeScreen()),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('home_find_anything_bar')), findsOneWidget);

        env.ff.applyPayload({'flags': {...newScreensOff, 'findAnything': false, 'homeNextSteps': false}, 'updatedAt': 1000}, persist: false);
        await tester.pump();
        expect(find.byKey(const Key('home_find_anything_bar')), findsNothing);
        expect(find.byKey(const Key('home_next_steps_card')), findsNothing);

        // 2. CoRouteNavBar long-press on nav_plus invokes QuickActions callback
        var longPressed = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.themeFor(AppPalette.light),
            home: Scaffold(
              bottomNavigationBar: CoRouteNavBar(
                selected: NavSlot.home,
                onSelect: (_) {},
                onPlus: () {},
                onPlusLongPress: () => longPressed++,
              ),
            ),
          ),
        );
        await tester.longPress(find.byKey(const Key('nav_plus')));
        await tester.pump();
        expect(longPressed, 1);

        // 3. FeaturesGuideScreen quick index & Clear search CTA
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const FeaturesGuideScreen()),
        );
        await tester.pump();
        expect(find.byKey(const Key('features_guide_section_index')), findsOneWidget);
        await tester.enterText(find.byKey(FeaturesGuideScreen.searchKey), 'zzz_none');
        await tester.pump();
        expect(find.text('Clear search'), findsOneWidget);

        // 4. MyTripsScreen empty CTA + TripHistoryScreen sticky month header
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<TripPlansService>.value(value: env.plans),
              ChangeNotifierProvider<ConvoyService>.value(value: env.convoy),
            ],
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const MyTripsScreen()),
          ),
        );
        await tester.pump();
        expect(find.text('Plan a trip'), findsWidgets);

        await env.trips.saveTrip(
          TripHistoryModel(
            tripId: 'T_MON',
            groupId: 'G_MON',
            tripName: 'Morning Dash',
            startLocationName: 'A',
            destinationName: 'B',
            startTimeEpochMs: DateTime(2026, 11, 15, 7, 0).millisecondsSinceEpoch,
            endTimeEpochMs: DateTime(2026, 11, 15, 8, 30).millisecondsSinceEpoch,
            totalDistanceKm: 45,
            topSpeedKmh: 75,
            avgSpeedKmh: 45,
            userId: 'u_ravi',
          ),
          userId: 'u_ravi',
        );
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ApiClient>.value(value: env.api),
              ChangeNotifierProvider<AuthService>.value(value: env.auth),
              ChangeNotifierProvider<TripStorageService>.value(value: env.trips),
              ChangeNotifierProvider<SettingsService>.value(value: env.settings),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
            ],
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const TripHistoryScreen()),
          ),
        );
        await tester.pump();
        expect(find.text('November 2026'), findsOneWidget);

        // 5. LeaderboardScreen empty-state CTA
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ApiClient>.value(value: env.api),
              ChangeNotifierProvider<FeatureFlagsService>.value(value: env.ff),
            ],
            child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const LeaderboardScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Start a ride'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.dispose();
      }
    });
  });
}
