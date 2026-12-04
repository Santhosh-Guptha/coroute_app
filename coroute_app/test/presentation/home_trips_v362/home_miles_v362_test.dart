// v3.62 Home "Your miles" fix (emulator QA: 3 km / 1 ride while Road cred showed level 4): the card shows the
// rider's server totals (GET /me/profile `stats`), with no local rides needed, and never a speed.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/home/home_layout_v362.dart';
import 'package:coroute_app/presentation/home_trips_v362/home_v362_screen.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

Map<String, Object?> _profile({required bool withStats, bool small = false}) => {
      'ok': true,
      'profile': {'username': 'meera.rides', 'name': 'Meera'},
      if (withStats && small) 'stats': {'trips': 3, 'totalKm': 3.1, 'ridingHours': 1, 'longestTripKm': 2, 'largestGroup': 2, 'memberSince': 1},
      if (withStats && !small) 'stats': {'trips': 37, 'totalKm': 5574.2, 'ridingHours': 160.5, 'longestTripKm': 410, 'largestGroup': 9, 'memberSince': 1},
    };

Future<FakeRcApi> _pump(WidgetTester tester, {required bool withStats, bool credOn = false}) async {
  AppTheme.use(AppPalette.light);
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late FakeRcApi api;
  late List<ChangeNotifierProvider> providers;
  late VoidCallback dispose;
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    FeatureFlagsService.instance = null;
    api = FakeRcApi(answers: {
      ...FakeRcApi.defaultAnswers(),
      'GET /me/profile': _profile(withStats: withStats, small: credOn),
      'GET /trips': {'ok': true, 'trips': []},
      'GET /crews': {'ok': true, 'crews': []},
    });
    final ff = FeatureFlagsService(ApiClient(), autoStart: false)
      ..applyPayload({'flags': {...newScreensOff, FeatureFlagsService.redesignV362Flag: true, if (credOn) FeatureFlagsService.roadCredFlag: true}, 'updatedAt': 1}, persist: false);
    final rt = RealtimeService();
    final convoy = ConvoyService(api, rt, TripStorageService(api));
    final plans = TripPlansService(api, convoy, realtime: rt);
    final crews = CrewsService(api, realtime: rt, autoStart: false);
    final rc = RoadCredService(api, featureOn: ff.isOn);
    final friends = FriendsService(api, autoStart: false);
    await friends.refreshProfile();
    providers = [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
      ChangeNotifierProvider<ConvoyService>.value(value: convoy),
      ChangeNotifierProvider<SettingsService>.value(value: SettingsService()),
      ChangeNotifierProvider<TripPlansService>.value(value: plans),
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      ChangeNotifierProvider<SavedPlacesStore>.value(value: SavedPlacesStore()),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
    ];
    dispose = () {
      plans.dispose();
      crews.dispose();
      rc.dispose();
      friends.dispose();
    };
  });
  addTearDown(() => dispose());
  await tester.pumpWidget(MultiProvider(
    providers: providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(AppPalette.light),
      home: const HomeV362Screen(modeOverride: HomeMode.normal),
    ),
  ));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  return api;
}

void main() {
  testWidgets('Your miles shows the server totals with no rides saved on this phone; no speed', (tester) async {
    await _pump(tester, withStats: true);
    final card = find.byKey(const Key('home_card_stats'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('home_stats_km')), matching: find.text('5.6k')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('home_stats_rides')), matching: find.text('37')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining(RegExp('km/h|speed|rank', caseSensitive: false))), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // v3.62 QA (QA5 #5): Home said 1 ride / 3 km while the profile header (Road cred counters) said 60 rides: both
  // now show the larger of the profile totals and the Road cred counters.
  testWidgets('Your miles uses the same totals as the profile header (Road cred counters included)', (tester) async {
    await _pump(tester, withStats: true, credOn: true);
    expect(find.descendant(of: find.byKey(const Key('home_stats_km')), matching: find.text('3.7k')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('home_stats_rides')), matching: find.text('41')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no server totals and no rides on this phone: the card stays hidden', (tester) async {
    await _pump(tester, withStats: false);
    expect(find.byKey(const Key('home_card_stats')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
