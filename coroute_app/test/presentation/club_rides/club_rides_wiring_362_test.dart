// v3.62 club-hosted rides wired into the screens (AGENT_BOARD 5 Dec 2026 "Wiring left for the screen owners"):
//  * club page Rides tab (Bold, Calm, switches-off page): ClubRidesSection with "Host a club ride" for admins and
//    co-admins only; the club ride is not listed again by the v3.60 rides list (no Interested / Not interested);
//  * Community hub "Coming up" (switches off, Calm, Bold): my club rides, loaded from my crews' rides;
//  * Explore (v3 Bold / Calm and the v3.62 Explore): public club rides near the fix the screen already has; the
//    strip never asks for location itself, and asks again for the new point after "Use my location";
//  * push: CLUB_RIDE_* (PushDestination.crewPoll with rideId) opens the club ride page;
//  * every wiring point shows nothing with `clubRidesV2` off.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/club_join_rules_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/explore_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/domain/explore/explore_config.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/club_rides/club_ride_page.dart';
import 'package:coroute_app/presentation/clubs_v362/club_page_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/com_hub_screen.dart';
import 'package:coroute_app/presentation/home_trips_v362/explore_v362_screen.dart';
import 'package:coroute_app/presentation/layouts_v3/explore_v3_screen.dart';
import 'package:coroute_app/presentation/social/community_widgets.dart';
import 'package:coroute_app/presentation/social/crew_detail_screen.dart';
import 'package:coroute_app/presentation/widgets/push_router_host.dart';

import '../../helpers/new_screens_off.dart';
import '../clubs_v362/clubs_fixtures.dart';

const String _rideId = 'crd_0123456789abcdef';
const String _title = 'Sunrise to Srisailam';
const Key _card = Key('club_ride_card_$_rideId');

int _inDays(int d) => DateTime.now().add(Duration(days: d)).millisecondsSinceEpoch;

/// The club's GET /crews/:crewId/rides: one v3.62 club ride I am in (and its v3.60 fields).
Map<String, Object?> _clubRides() => {
      'ok': true,
      'canHost': true,
      'rides': [
        {
          'rideId': _rideId,
          'clubRide': true,
          'title': _title,
          'meetName': 'Gachibowli area',
          'meetArea': 'Gachibowli area',
          'startAt': _inDays(3),
          'status': 'PLANNED',
          'past': false,
          'audience': 'members',
          'seats': 12,
          'taken': 5,
          'myStatus': 'IN',
          'canEdit': true,
        },
      ],
    };

/// GET /explore/club-rides: a public ride of another club (area only).
Map<String, Object?> _explore() => {
      'ok': true,
      'rides': [
        {
          'rideId': 'crd_fedcba9876543210',
          'crewId': kOther,
          'clubName': 'Ghat Hoppers Club',
          'title': 'Ghat road breakfast run',
          'startAt': _inDays(4),
          'audience': 'public',
          'meetArea': 'Kokapet area',
          'seats': 20,
          'taken': 8,
          'aboutKm': 12,
        },
      ],
    };

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.clubJoinRulesFlag: true,
  FeatureFlagsService.clubRidesV2Flag: true,
  'crews': true,
  'crewPolls': true,
  'communityRides': true,
  'crewRides': true,
  'friends': true,
};

Map<String, bool> _with(Map<String, bool> extra) => {..._on, ...extra};

final Map<String, bool> _off = _with({FeatureFlagsService.clubRidesV2Flag: false});

const _places = [
  Destination(id: 'ds_000000000001', name: 'Ananthagiri Hills', region: 'Vikarabad', lat: 17.31, lng: 77.86, category: DestinationCategory.breakfast),
  Destination(id: 'ds_000000000002', name: 'Srisailam ghat', region: 'Andhra Pradesh', lat: 16.07, lng: 78.86, category: DestinationCategory.weekend),
];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Pumps [home] with the club fixtures' API (plus the club ride answers) and the switches [flags].
Future<FakeClubApi> _pump(
  WidgetTester tester,
  Widget home, {
  Map<String, bool> flags = _on,
  AppLayout layout = AppLayout.bold,
  String role = 'ADMIN',
  double scale = 1,
  Size size = const Size(360, 1800),
  GlobalKey<NavigatorState>? navigatorKey,
}) async {
  AppTheme.use(AppPalette.light);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  final api = FakeClubApi(extra: {
    'GET /crews/$kClub': crewDetail(role: role),
    'GET /crews/$kClub/rides': {..._clubRides(), 'canHost': role != 'MEMBER'}, // v3.62: the gateway answers canHost per rider
    'GET /explore/club-rides': _explore(),
  });
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  FeatureFlagsService.instance = ff;
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final jr = ClubJoinRulesService(api, featureOn: ff.isOn);
  final crews = CrewsService(api, autoStart: false);
  final friends = FriendsService(api, autoStart: false);
  final auth = AuthService(api);
  addTearDown(rc.dispose);
  addTearDown(jr.dispose);
  addTearDown(crews.dispose);
  addTearDown(friends.dispose);
  await tester.runAsync(() async {
    await rc.refresh();
    await crews.refresh();
  });
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<ClubJoinRulesService>.value(value: jr),
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<SettingsService>.value(value: SettingsService()),
    ],
    child: MaterialApp(
      navigatorKey: navigatorKey,
      theme: AppTheme.themeFor(AppPalette.light),
      builder: (ctx, child) {
        final c = MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!);
        return navigatorKey == null ? c : PushRouterHost(navigatorKey: navigatorKey, child: c);
      },
      home: home,
    ),
  ));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await _settle(tester);
  return api;
}

/// Scrolls the screen's main (vertical) list a step at a time until [target] is built, checking for overflow.
Future<void> _scrollUntil(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
    final lists = [
      for (final e in find.byType(Scrollable).evaluate())
        if (((e as StatefulElement).state as ScrollableState).position.axis == Axis.vertical) e.state as ScrollableState,
    ];
    if (lists.isEmpty) break;
    final pos = lists.first.position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }
  await _settle(tester);
}

Future<void> _openRidesTab(WidgetTester tester) async {
  final tab = find.byKey(const Key('club_tab_rides'));
  await _scrollUntil(tester, tab);
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await _settle(tester);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await _settle(tester);
}

Finder _inV360List(Finder f) => find.descendant(of: find.byKey(const Key('community_rides')), matching: f);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final askLocation = ExploreV362Screen.askLocation;
  final currentFix = ExploreV362Screen.currentFix;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AppLayoutStore.shared.resetForTest();
    SwrCache.shared.clear();
    SwrCache.shared.put<ExploreData>(ExploreService.dataKey, const ExploreData(ExploreConfig.fallback, _places, {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    AppLayoutStore.shared.resetForTest();
    SwrCache.shared.clear();
    ExploreV362Screen.askLocation = askLocation;
    ExploreV362Screen.currentFix = currentFix;
  });

  // -------------------------------------------------------------------------------------------- club page

  group('club page Rides tab', () {
    final paths = <String, (Map<String, bool>, AppLayout)>{
      'Bold': (_on, AppLayout.bold),
      'Calm': (_on, AppLayout.calm),
      'switches-off page': (_with({FeatureFlagsService.homeStoriesV3Flag: false}), AppLayout.bold),
    };
    for (final p in paths.entries) {
      testWidgets('${p.key}: the club ride card and Host for an admin; not listed again by the v3.60 list', (tester) async {
        await _pump(tester, const ClubPageScreen(crewId: kClub), flags: p.value.$1, layout: p.value.$2);
        await _openRidesTab(tester);
        expect(find.byKey(const Key('club_rides_v2')), findsOneWidget);
        await _scrollUntil(tester, find.byKey(_card));
        expect(find.byKey(_card), findsOneWidget);
        expect(find.byKey(const Key('cr_host_open')), findsOneWidget);
        expect(_inV360List(find.text(_title)), findsNothing, reason: 'club rides are not shown with Interested / Not interested');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a member sees the ride but no Host button', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub), role: 'MEMBER');
      await _openRidesTab(tester);
      await _scrollUntil(tester, find.byKey(_card));
      expect(find.byKey(_card), findsOneWidget);
      expect(find.byKey(const Key('cr_host_open')), findsNothing);
    });

    testWidgets('tapping the card opens the club ride page', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub));
      await _openRidesTab(tester);
      await _scrollUntil(tester, find.byKey(_card));
      await tester.ensureVisible(find.byKey(_card));
      await tester.tap(find.byKey(_card));
      await _settle(tester);
      expect(find.byType(ClubRidePage), findsOneWidget);
    });

    testWidgets('pages without ClubRidesSection (the old crew page) keep the club ride in the v3.60 list', (tester) async {
      await _pump(tester, const Scaffold(body: SingleChildScrollView(child: CommunityRidesSection(crewId: kClub))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(_inV360List(find.text(_title)), findsOneWidget);
    });

    testWidgets('clubRidesV2 off: no club ride section; the v3.60 list shows the ride as before', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub), flags: _off);
      await _openRidesTab(tester);
      expect(find.byKey(const Key('club_rides_v2')), findsNothing);
      expect(find.byKey(const Key('cr_club_section')), findsNothing);
      expect(find.byKey(_card), findsNothing);
      await _scrollUntil(tester, _inV360List(find.text(_title)));
      expect(_inV360List(find.text(_title)), findsOneWidget);
    });
  });

  // -------------------------------------------------------------------------------------------- hub

  group('Community hub "Coming up"', () {
    final paths = <String, (Map<String, bool>, AppLayout)>{
      'Bold': (_on, AppLayout.bold),
      'Calm': (_on, AppLayout.calm),
      'switches-off hub': (_with({FeatureFlagsService.homeStoriesV3Flag: false}), AppLayout.bold),
    };
    for (final p in paths.entries) {
      testWidgets('${p.key}: my club ride shows, loaded from my crews\' rides', (tester) async {
        final api = await _pump(tester, const ComHubScreen(), flags: p.value.$1, layout: p.value.$2);
        expect(api.calls, contains('GET /crews/$kClub/rides'));
        await _scrollUntil(tester, find.byKey(_card));
        expect(find.byKey(const Key('cr_coming_up')), findsOneWidget);
        expect(find.byKey(_card), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('clubRidesV2 off: no club ride cards', (tester) async {
      await _pump(tester, const ComHubScreen(), flags: _off);
      await _scrollUntil(tester, find.byKey(_card));
      expect(find.byKey(const Key('cr_coming_up')), findsNothing);
      expect(find.byKey(_card), findsNothing);
    });
  });

  // -------------------------------------------------------------------------------------------- Explore

  group('Explore', () {
    const strip = Key('cr_explore_strip');
    final screens = <String, (Widget, Map<String, bool>, AppLayout)>{
      'v3 Bold': (const ExploreV3Screen(), _on, AppLayout.bold),
      'v3 Calm': (const ExploreV3Screen(), _on, AppLayout.calm),
      'v3.62 Explore': (const ExploreV362Screen(), _with({FeatureFlagsService.homeStoriesV3Flag: false}), AppLayout.bold),
    };
    for (final s in screens.entries) {
      testWidgets('${s.key}: public club rides near you; no location asked for them', (tester) async {
        var asked = 0;
        ExploreV362Screen.askLocation = () async {
          asked++;
          return false;
        };
        final api = await _pump(tester, s.value.$1, flags: s.value.$2, layout: s.value.$3);
        expect(api.calls.where((c) => c.startsWith('GET /explore/club-rides')), isNotEmpty);
        await _scrollUntil(tester, find.byKey(strip));
        expect(find.byKey(strip), findsOneWidget);
        expect(find.byKey(const Key('club_ride_card_crd_fedcba9876543210')), findsOneWidget);
        expect(asked, 0, reason: 'the strip never asks for location');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('after "Use my location" the strip asks again for the new point', (tester) async {
      ExploreV362Screen.askLocation = () async => true;
      ExploreV362Screen.currentFix = () async => (17.385, 78.4867);
      final api = await _pump(tester, const ExploreV3Screen(), layout: AppLayout.calm);
      expect(api.calls.where((c) => c.startsWith('GET /explore/club-rides') && c.contains('lat=')), isEmpty);
      final use = find.byKey(const Key('exp_use_location'));
      await _scrollUntil(tester, use);
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(api.calls, contains('GET /explore/club-rides?lat=17.39&lng=78.49'));
    });

    testWidgets('Bold at 360 dp, text x2.0: the rides stack full width, no overflow', (tester) async {
      await _pump(tester, const ExploreV3Screen(), scale: 2.0, size: const Size(360, 780));
      const card = Key('club_ride_card_crd_fedcba9876543210');
      await _scrollUntil(tester, find.byKey(card));
      expect(find.byKey(card), findsOneWidget);
      expect(find.byKey(strip), findsNothing, reason: 'no fixed-height row at large text');
      expect(tester.takeException(), isNull);
    });

    for (final s in screens.entries) {
      testWidgets('${s.key}, clubRidesV2 off: no strip and no request', (tester) async {
        final api = await _pump(tester, s.value.$1, flags: {...s.value.$2, FeatureFlagsService.clubRidesV2Flag: false}, layout: s.value.$3);
        await _scrollUntil(tester, find.byKey(strip));
        expect(find.byKey(strip), findsNothing);
        expect(api.calls.where((c) => c.startsWith('GET /explore/club-rides')), isEmpty);
      });
    }
  });

  // -------------------------------------------------------------------------------------------- push

  group('push', () {
    final payload = {'crewId': kClub, 'rideId': _rideId};

    testWidgets('CLUB_RIDE_DECIDED opens the club ride page', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await _pump(tester, const Scaffold(body: SizedBox()), navigatorKey: nav);
      PushRouterHost.openPush!('CLUB_RIDE_DECIDED', payload, 'You are in').ignore();
      await _settle(tester);
      expect(find.byType(ClubRidePage), findsOneWidget);
      expect(find.byType(ClubPageScreen), findsNothing);
    });

    testWidgets('clubRidesV2 off: the club page as before', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await _pump(tester, const Scaffold(body: SizedBox()), flags: _off, navigatorKey: nav);
      PushRouterHost.openPush!('CLUB_RIDE_DECIDED', payload, 'You are in').ignore();
      await _settle(tester);
      expect(find.byType(ClubRidePage), findsNothing);
      expect(find.byType(ClubPageScreen).evaluate().isNotEmpty || find.byType(CrewDetailScreen).evaluate().isNotEmpty, isTrue);
    });

    testWidgets('a crew poll push (no rideId) still opens the club page', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await _pump(tester, const Scaffold(body: SizedBox()), navigatorKey: nav);
      PushRouterHost.openPush!('POLL_CREATED', {'crewId': kClub, 'pollId': 'pl_1'}, 'New poll').ignore();
      await _settle(tester);
      expect(find.byType(ClubRidePage), findsNothing);
      expect(find.byType(ClubPageScreen).evaluate().isNotEmpty || find.byType(CrewDetailScreen).evaluate().isNotEmpty, isTrue);
    });
  });
}
