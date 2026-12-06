// v3.62 Home v3 (owner, 5 Dec 2026: Home = "B2 · Bold hero", riders choose Bold / Calm; canvases
// docs/design/v3.62_redesign/Home_v3_B2*, Home_v3_B*, Home_v3_B1*):
//  * Bold and Calm render light and dark at 360 dp, text x1.0 / x1.3 / x2.0, with no overflow;
//  * Emergency and the safety line (word for word) are on every state; Emergency stays on screen (pinned) after the
//    hero scrolls away, and the safety line is there again when the rider scrolls back;
//  * no speed or racing words anywhere on Home;
//  * stories: friend rides from the feed (town only), none when the feed fails; the viewer swipes / steps and marks
//    stories seen on the phone;
//  * `homeStoriesV3` off = the v3.62 Home; the rider's layout choice switches Bold / Calm;
//  * the empty state shows the starter rings.
import 'dart:convert';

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
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/explore_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/domain/explore/explore_config.dart';
import 'package:coroute_app/domain/home/home_layout_v362.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/club_rides/club_ride_page.dart';
import 'package:coroute_app/presentation/home_trips_v362/home_v362_screen.dart';
import 'package:coroute_app/presentation/home_trips_v362/ht_widgets_v362.dart' show HtEmergencyButton;
import 'package:coroute_app/presentation/home_v3/app_layout_sheet.dart';
import 'package:coroute_app/presentation/home_v3/home_v3_screen.dart';
import 'package:coroute_app/presentation/widgets/emergency_sos_sheet.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const String _trip = 'TRP-ABCD2345';

const Map<String, bool> _on = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true, FeatureFlagsService.homeStoriesV3Flag: true};

final int _endedAt = DateTime.now().subtract(const Duration(hours: 3)).millisecondsSinceEpoch;

Map<String, Object?> _tripJson() => {
      'tripId': _trip,
      'name': 'Sunday chai run',
      'status': 'PLANNED',
      'scheduledAt': DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch,
      'startName': 'Gachibowli',
      'destinationName': 'Ananthagiri Hills',
      'distanceKm': 80,
      'hostId': 'u1',
      'hostFirstName': 'Ravi',
      'myRole': 'host',
      'myRsvp': 'going',
      'rideKind': 'together',
      'counts': {'going': 3, 'maybe': 1, 'invited': 2, 'declined': 0},
      'joinCode': 'COR123',
      'meetingPointName': 'Toll plaza',
      'riders': [
        {'userId': 'u1', 'firstName': 'Ravi', 'rsvp': 'going', 'role': 'host'},
      ],
    };

Map<String, Object?> _feed() => {
      'ok': true,
      'items': [
        {'friendId': 'usr_ravi', 'displayName': 'Ravi', 'avatarUrl': null, 'town': 'Srisailam', 'endedAt': _endedAt, 'km': 212},
      ],
    };

// v3.62 club-hosted rides: one ride of crew c1 the rider is in (story ring `clubride:<rideId>`).
const String _clubRideId = 'crd_0123456789abcdef';

Map<String, Object?> _clubRides() => {
      'ok': true,
      'canHost': false,
      'rides': [
        {
          'rideId': _clubRideId,
          'clubRide': true,
          'title': 'Sunrise to Srisailam',
          'startAt': DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch,
          'audience': 'members',
          'seats': 12,
          'taken': 5,
          'myStatus': 'IN',
          'meetArea': 'Gachibowli area',
        },
      ],
    };

class _Api extends FakeRcApi {
  _Api({bool withTrips = true, bool feed = true, bool crews = true, bool clubRides = false})
      : super(answers: {
          ...FakeRcApi.defaultAnswers(),
          'GET /trips': {'ok': true, 'trips': withTrips ? [_tripJson()] : []},
          'GET /trips/$_trip': {'ok': true, 'trip': _tripJson()},
          'GET /crews': {
            'ok': true,
            'crews': crews
                ? [
                    {'crewId': 'c1', 'name': 'Ghat Gang', 'openPolls': 1, 'pendingVotes': 1, 'nextPollClosesAt': DateTime.now().add(const Duration(hours: 5)).millisecondsSinceEpoch},
                  ]
                : [],
          },
          // No answer = the fake throws (as a 404 / offline would).
          if (feed) 'GET ${FriendsRideFeed.path}': _feed(),
          if (clubRides) 'GET /crews/c1/rides': _clubRides(),
        });
}

class _Env {
  _Env(this.api, this.providers, this.dispose);
  final _Api api;
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

const _places = [
  Destination(id: 'ds_000000000001', name: 'Nandi Hills', region: 'Karnataka', lat: 13.3702, lng: 77.6835, category: DestinationCategory.breakfast),
  Destination(id: 'ds_000000000002', name: 'Ooty', region: 'Tamil Nadu', lat: 11.4102, lng: 76.695, category: DestinationCategory.weekend),
];

Future<_Env> _services(Map<String, bool> flags, {bool withTrips = true, bool feed = true, bool crews = true, bool cred = true, bool clubRides = false, Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = _Api(withTrips: withTrips, feed: feed, crews: crews, clubRides: clubRides);
  if (!cred) api.answers.remove('GET /me/road-cred');
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  // v3.62 club-hosted rides read the static switches (FeatureFlagsService.on): a test that sets clubRidesV2 uses ff.
  if (flags.containsKey(FeatureFlagsService.clubRidesV2Flag)) FeatureFlagsService.instance = ff;
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final rt = RealtimeService();
  final convoy = ConvoyService(api, rt, TripStorageService(api));
  final auth = AuthService(api);
  final settings = SettingsService();
  final plans = TripPlansService(api, convoy, realtime: rt);
  final crewsSvc = CrewsService(api, realtime: rt, autoStart: false);
  if (cred && flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  await plans.refresh(force: true);
  await crewsSvc.refresh();
  return _Env(
    api,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<ConvoyService>.value(value: convoy),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<TripPlansService>.value(value: plans),
      ChangeNotifierProvider<CrewsService>.value(value: crewsSvc),
    ],
    () {
      plans.dispose();
      crewsSvc.dispose();
      rc.dispose();
    },
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Env> _pump(
  WidgetTester tester,
  Widget Function() home, {
  Map<String, bool> flags = _on,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 780),
  bool withTrips = true,
  bool feed = true,
  bool crews = true,
  bool cred = true,
  bool clubRides = false,
  Map<String, Object> prefs = const {},
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags, withTrips: withTrips, feed: feed, crews: crews, cred: cred, clubRides: clubRides, prefs: prefs));
  addTearDown(env!.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: Builder(builder: (_) => home()),
    ),
  ));
  // The friends feed and Explore load after the first frame (real async in the fake).
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await _settle(tester);
  return env;
}

Set<String> _texts(WidgetTester tester) => {
      for (final e in find.byType(Text).evaluate())
        if ((e.widget as Text).data != null) (e.widget as Text).data! else if ((e.widget as Text).textSpan != null) (e.widget as Text).textSpan!.toPlainText(),
      for (final e in find.byType(RichText).evaluate()) (e.widget as RichText).text.toPlainText(),
    };

// No SafetyService in these tests, so the line has no "SOS works without data" part (as on the v3.62 Home).
const String _safety = 'Crash detection on · No emergency contact';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SwrCache.shared.clear();
    SwrCache.shared.put<ExploreData>(ExploreService.dataKey, const ExploreData(ExploreConfig.fallback, _places, {}));
    SwrCache.shared.put<List<Destination>>(ExploreService.cacheKey, _places);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
    // Battery state is read by the Next steps / phone facts (no plugin in widget tests).
    for (final ch in ['dev.fluttercommunity.plus/charging', 'dev.fluttercommunity.plus/battery']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    AppLayoutStore.shared.resetForTest();
    StoriesSeenStore.shared.resetForTest();
    FriendsRideFeed.clearForTest();
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    SwrCache.shared.clear();
    AppLayoutStore.shared.resetForTest();
    StoriesSeenStore.shared.resetForTest();
  });

  for (final layout in AppLayout.values) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('${layout.label} renders at 360 dp (${dark ? 'dark' : 'light'}, x$scale): Emergency, safety line, no speed words', (tester) async {
          await AppLayoutStore.shared.useRider(null);
          await AppLayoutStore.shared.set(layout);
          await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), dark: dark, scale: scale, size: const Size(360, 780));
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key(layout == AppLayout.bold ? 'home_v3_bold' : 'home_v3_calm')), findsOneWidget);
          expect(find.byKey(const Key('home_emergency')), findsOneWidget);
          expect(find.bySemanticsLabel(HtEmergencyButton.semanticLabel), findsOneWidget);
          expect(find.text(_safety), findsOneWidget, reason: 'the safety line, word for word');
          final all = _texts(tester).join(' ').toLowerCase();
          for (final w in ['km/h', 'kmph', 'speed', 'fastest', 'racing', ' race']) {
            expect(all.contains(w), isFalse, reason: 'no "$w" on Home');
          }
          // Every card further down builds without overflow too (the list is lazy); Emergency stays on screen.
          for (var i = 0; i < 8; i++) {
            await tester.drag(find.byKey(const Key('home_v3_scroll')), const Offset(0, -900));
            await _settle(tester);
            expect(tester.takeException(), isNull);
            expect(find.byKey(const Key('home_emergency')), findsOneWidget);
          }
        });
      }
    }
  }

  testWidgets('Bold: Emergency stays pinned on screen after the hero scrolls away; the safety line is back on scroll up', (tester) async {
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), size: const Size(360, 700));
    final scroll = find.byKey(const Key('home_v3_scroll'));
    await tester.drag(scroll, const Offset(0, -1600));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    final em = find.byKey(const Key('home_emergency'));
    expect(em, findsOneWidget);
    final r = tester.getRect(em);
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.bottom, lessThanOrEqualTo(700));
    expect(find.text('The road is calling'), findsNothing, reason: 'the hero did scroll away');
    await tester.tap(em);
    await _settle(tester);
    expect(find.byType(EmergencySosSheet), findsOneWidget, reason: 'the Emergency sheet opens from the pinned row');
    Navigator.of(tester.element(find.byType(EmergencySosSheet))).pop();
    await _settle(tester);
    await tester.drag(scroll, const Offset(0, 3000));
    await _settle(tester);
    expect(find.text(_safety), findsOneWidget);
  });

  testWidgets('stories: invites / polls / friend rides in order; the friend story says the town only', (tester) async {
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), size: const Size(360, 1600));
    final friendId = 'friend:usr_ravi:$_endedAt';
    expect(find.byKey(const Key('home_stories_row')), findsOneWidget);
    expect(find.byKey(Key('home_story_$friendId')), findsOneWidget);
    expect(find.bySemanticsLabel('Ravi: near Srisailam, not opened yet'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Ghat Gang: vote open')), findsOneWidget);
    // Order: the poll ring comes before the friend ring.
    expect(tester.getTopLeft(find.bySemanticsLabel(RegExp(r'^Ghat Gang'))).dx, lessThan(tester.getTopLeft(find.bySemanticsLabel(RegExp(r'^Ravi'))).dx));
  });

  testWidgets('the friends feed fails (404 / offline): no friend stories, no error', (tester) async {
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), size: const Size(360, 1600), feed: false);
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(RegExp(r'^Ravi')), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'^Ghat Gang: vote open')), findsOneWidget);
  });

  testWidgets('story viewer: opens on the tapped story, Next / Previous step through, each card shown is marked seen', (tester) async {
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), size: const Size(360, 1600));
    final friendId = 'friend:usr_ravi:$_endedAt';
    expect(StoriesSeenStore.shared.isSeen(friendId), isFalse);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Ghat Gang')));
    await _settle(tester);
    expect(find.byKey(const Key('story_viewer')), findsOneWidget);
    expect(find.byKey(const Key('home_emergency')), findsOneWidget, reason: 'Emergency on the viewer too');
    expect(find.text('Open the crew'), findsOneWidget);
    expect(StoriesSeenStore.shared.seen.any((id) => id.startsWith('poll:c1')), isTrue);
    await tester.tap(find.byKey(const Key('story_next')));
    await _settle(tester);
    expect(find.text('See their profile'), findsOneWidget);
    expect(StoriesSeenStore.shared.isSeen(friendId), isTrue);
    await tester.tap(find.byKey(const Key('story_prev')));
    await _settle(tester);
    expect(find.text('Open the crew'), findsOneWidget);
    // Swipe works too.
    await tester.drag(find.byKey(const Key('story_pages')), const Offset(-300, 0));
    await _settle(tester);
    expect(find.text('See their profile'), findsOneWidget);
    await tester.tap(find.byKey(const Key('story_close')));
    await _settle(tester);
    expect(find.byKey(const Key('story_viewer')), findsNothing);
    expect(find.bySemanticsLabel('Ravi: near Srisailam'), findsOneWidget, reason: 'seen now: no "not opened yet"');
  });

  testWidgets('homeStoriesV3 off: the Ride tab shows the v3.62 Home; on: Home v3', (tester) async {
    Widget tab() => Builder(builder: (ctx) => homeTabFor(ctx, legacy: () => const Text('legacy')));
    await _pump(tester, tab, flags: {..._on, FeatureFlagsService.homeStoriesV3Flag: false}, size: const Size(360, 1400));
    expect(find.byKey(const Key('home_v362')), findsOneWidget);
    expect(find.byKey(const Key('home_v3')), findsNothing);
  });

  testWidgets('homeStoriesV3 on: the Ride tab shows Home v3', (tester) async {
    Widget tab() => Builder(builder: (ctx) => homeTabFor(ctx, legacy: () => const Text('legacy')));
    await _pump(tester, tab, size: const Size(360, 1400));
    expect(find.byKey(const Key('home_v3')), findsOneWidget);
    expect(find.byKey(const Key('home_v362')), findsNothing);
  });

  testWidgets('the layout choice switches Home between Bold and Calm (Settings sheet)', (tester) async {
    await _pump(
      tester,
      () => Scaffold(
        body: Stack(children: [
          const Positioned.fill(child: HomeV3Screen(modeOverride: HomeMode.normal)),
          Positioned(left: 0, bottom: 0, child: Builder(builder: (ctx) => ElevatedButton(key: const Key('go'), onPressed: () => AppLayoutSheet.show(ctx), child: const Text('go')))),
        ]),
      ),
      size: const Size(360, 1400),
    );
    expect(find.byKey(const Key('home_v3_bold')), findsOneWidget);
    await tester.tap(find.byKey(const Key('go')));
    await _settle(tester);
    expect(find.textContaining(AppLayout.calm.preview), findsOneWidget);
    await tester.tap(find.byKey(const Key('app_layout_calm')));
    await _settle(tester);
    expect(AppLayoutStore.shared.layout, AppLayout.calm);
    expect(find.byKey(const Key('home_v3_calm')), findsOneWidget);
    expect(find.text('COMING UP'), findsOneWidget);
    expect(find.text(_safety), findsOneWidget);
    await AppLayoutStore.shared.set(AppLayout.bold);
    await _settle(tester);
    expect(find.byKey(const Key('home_v3_bold')), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('empty state: new rider, no trips, no crews, no friends (${dark ? 'dark' : 'light'}, x1.3)', (tester) async {
      await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.newRider), withTrips: false, crews: false, feed: false, cred: false, dark: dark, scale: 1.3, size: const Size(360, 2000));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('home_road_ready')), findsOneWidget);
      expect(find.byKey(const Key('home_stories_empty')), findsOneWidget);
      expect(find.bySemanticsLabel('Find a crew: near you'), findsOneWidget);
      expect(find.bySemanticsLabel('Join a ride: with a code'), findsOneWidget);
      expect(find.byKey(const Key('home_emergency')), findsOneWidget);
      expect(find.text(_safety), findsOneWidget);
    });
  }

  testWidgets('ride today: the T-minus card with the late chips keeps the safety line', (tester) async {
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.rideToday), size: const Size(360, 1600), scale: 1.3);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('home_ride_today')), findsOneWidget);
    expect(find.byKey(const Key('home_today_start')), findsOneWidget, reason: 'the host gets Start ride');
    expect(find.text(_safety), findsOneWidget);
    expect(find.byKey(const Key('home_emergency')), findsOneWidget);
  });

  testWidgets('hiding "From your crews" in Customise Home hides the stories row', (tester) async {
    final hidden = jsonEncode(HomeLayout.defaults.setShown(HomeCard.crews, false).toJson());
    await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), size: const Size(360, 1600), prefs: {HomeLayout.prefsKey: hidden});
    expect(find.byKey(const Key('home_stories_row')), findsNothing);
    expect(find.byKey(const Key('home_emergency')), findsOneWidget);
  });

  // v3.62 club-hosted rides wired into the stories row: a ring for my club ride (loaded from my crews' rides), its
  // Open goes to the ride page; with clubRidesV2 off there is no ring and nothing is asked.
  group('club ride stories', () {
    const flagsOn = {..._on, 'communityRides': true, FeatureFlagsService.clubRidesV2Flag: true};
    const ring = Key('home_story_clubride:$_clubRideId');

    testWidgets('switches on: the ring shows, Open goes to the club ride page', (tester) async {
      final env = await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal), flags: flagsOn, clubRides: true, size: const Size(360, 1600));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(env.api.calls, contains('GET /crews/c1/rides'));
      expect(find.byKey(ring), findsOneWidget);
      await tester.tap(find.byKey(ring));
      await _settle(tester);
      expect(find.byKey(const Key('story_viewer')), findsOneWidget);
      expect(find.byKey(const Key('story_detail_clubride:$_clubRideId')), findsOneWidget);
      await tester.tap(find.byKey(const Key('story_open')));
      await _settle(tester);
      expect(find.byType(ClubRidePage), findsOneWidget);
    });

    testWidgets('clubRidesV2 off: no club ride ring and no club ride request', (tester) async {
      final env = await _pump(tester, () => const HomeV3Screen(modeOverride: HomeMode.normal),
          flags: {...flagsOn, FeatureFlagsService.clubRidesV2Flag: false}, clubRides: true, size: const Size(360, 1600));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(find.byKey(ring), findsNothing);
      expect(env.api.calls, isNot(contains('GET /crews/c1/rides')));
      expect(find.byKey(const Key('home_stories_row')), findsOneWidget, reason: 'the other rings stay');
    });
  });
}
