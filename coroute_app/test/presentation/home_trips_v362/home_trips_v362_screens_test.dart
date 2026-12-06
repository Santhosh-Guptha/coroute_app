// v3.62 wave 3 Home, Explore, New ride and My trips (design canvas "CoRoute v3.62 Redesign", boards Home_*, Exp_*,
// Trip_* and Trips_*):
//  * every new screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * Emergency is one tap from the greeting row on every Home state, opens the same Emergency sheet, and has a
//    TalkBack tap action;
//  * with `redesignV362` off, every entry point opens the old screen, unchanged;
//  * "Before you ride" keeps every text word for word, with no points and no patch line;
//  * with `roadCred` off nothing asks for /me/road-cred;
//  * the one-page planner sends the same review (and so the same create call) as the old planner.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:coroute_app/data/services/permissions_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/domain/explore/explore_config.dart';
import 'package:coroute_app/domain/explore/explore_feed_v362.dart';
import 'package:coroute_app/domain/home/home_layout_v362.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/domain/trips/trips_v362.dart';
import 'package:coroute_app/presentation/commute/commute_screen.dart';
import 'package:coroute_app/presentation/onboarding/permissions_screen.dart';
import 'package:coroute_app/presentation/home_trips_v362/explore_v362_screen.dart';
import 'package:coroute_app/presentation/finding/find_anything_catalog.dart';
import 'package:coroute_app/presentation/home_trips_v362/home_v362_screen.dart';
import 'package:coroute_app/presentation/home_trips_v362/ht_widgets_v362.dart' show HtLevelChip;
import 'package:coroute_app/presentation/home_trips_v362/ride_key_sheet.dart';
import 'package:coroute_app/presentation/home_trips_v362/trips_v362_screens.dart';
import 'package:coroute_app/presentation/rides/ride_kind_picker_screen.dart';
import 'package:coroute_app/presentation/shell/quick_actions_sheet.dart';
import 'package:coroute_app/presentation/trip_planner/trip_planner_screen.dart';
import 'package:coroute_app/presentation/trip_planner/trip_review_sheet.dart';
import 'package:coroute_app/presentation/trips/my_trips_screen.dart';
import 'package:coroute_app/presentation/trips/trip_checklist_screens.dart';
import 'package:coroute_app/presentation/trips/trip_invitation_screen.dart';
import 'package:coroute_app/presentation/trips/trip_page_screen.dart';
import 'package:coroute_app/presentation/trips/trip_planned_screen.dart';
import 'package:coroute_app/presentation/widgets/emergency_sos_sheet.dart';
import 'package:coroute_app/presentation/widgets/pre_ride_checklist_sheet.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const String _trip = 'TRP-ABCD2345';

const Map<String, bool> _on = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true};
const Map<String, bool> _onNoCred = {FeatureFlagsService.redesignV362Flag: true};
const Map<String, bool> _off = {};

Map<String, Object?> _tripJson({String role = 'host', String rsvp = 'going', String status = 'PLANNED', int? at}) => {
      'tripId': _trip,
      'name': 'Sunday chai run',
      'status': status,
      'scheduledAt': at ?? DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch,
      'startName': 'Gachibowli',
      'destinationName': 'Ananthagiri Hills',
      'distanceKm': 80,
      'hostId': 'u1',
      'hostFirstName': 'Ravi',
      'myRole': role,
      'myRsvp': rsvp,
      'rideKind': 'together',
      'counts': {'going': 3, 'maybe': 1, 'invited': 2, 'declined': 0},
      'joinCode': 'COR123',
      'meetingPointName': 'Toll plaza',
      'speedLimitKmh': 80,
      'note': 'Bring rain gear',
      'riders': [
        {'userId': 'u1', 'firstName': 'Ravi', 'rsvp': 'going', 'role': 'host'},
        {'userId': 'u2', 'firstName': 'Meera', 'rsvp': 'maybe', 'role': 'rider'},
      ],
      'checklist': [
        {'id': 'helmet', 'text': 'Full-face helmet', 'required': true},
        {'id': 'rain', 'text': 'Rain gear', 'required': false},
        {'id': 'contact', 'text': 'Emergency contact set', 'required': true, 'auto': 'contact'},
      ],
      'myChecks': {'rain': true},
    };

/// The road-cred table plus planned trips, crews and Explore (Explore falls back to its cache when it fails).
class _Api extends FakeRcApi {
  _Api({Map<String, Object?>? trip, bool withTrips = true})
      : super(answers: {
          ...FakeRcApi.defaultAnswers(),
          'GET /trips': {'ok': true, 'trips': withTrips ? [trip ?? _tripJson()] : []},
          'GET /trips/$_trip': {'ok': true, 'trip': trip ?? _tripJson()},
          'GET /crews': {'ok': true, 'crews': []},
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
  Destination(id: 'ds_000000000002', name: 'Ooty', region: 'Tamil Nadu', lat: 11.4102, lng: 76.695, category: DestinationCategory.weekend, tags: [DestinationCategory.ghats]),
  Destination(id: 'ds_000000000003', name: 'Mysuru Palace', region: 'Karnataka', lat: 12.3052, lng: 76.6552, category: DestinationCategory.night),
];

Future<_Env> _services(Map<String, bool> flags, {Map<String, Object?>? trip, bool withTrips = true}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = _Api(trip: trip, withTrips: withTrips);
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final rt = RealtimeService();
  final convoy = ConvoyService(api, rt, TripStorageService(api));
  final auth = AuthService(api);
  final settings = SettingsService();
  final plans = TripPlansService(api, convoy, realtime: rt);
  final crews = CrewsService(api, realtime: rt, autoStart: false);
  final places = SavedPlacesStore();
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  await plans.refresh(force: true);
  await plans.loadDetail(_trip);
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
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      ChangeNotifierProvider<SavedPlacesStore>.value(value: places),
    ],
    () {
      plans.dispose();
      crews.dispose();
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
  Map<String, Object?>? trip,
  bool withTrips = true,
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags, trip: trip, withTrips: withTrips));
  addTearDown(env!.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: Builder(builder: (_) => home()),
    ),
  ));
  await _settle(tester);
  return env;
}

/// A page with one "go" button that runs [open] (for the entry points that push or show something).
Widget _launcher(Future<void> Function(BuildContext) open) => Scaffold(
      body: Builder(builder: (ctx) => Center(child: ElevatedButton(key: const Key('go'), onPressed: () => open(ctx), child: const Text('go')))),
    );

Future<void> _go(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('go')));
  await _settle(tester);
}

List<AutoCheck> _checks() => PreRideChecklist.checksFrom(
      permissions: const [
        PermissionItem(key: 'location', title: 'l', reason: '', required: true, granted: true),
        PermissionItem(key: 'locationAlways', title: 'a', reason: '', required: true, granted: false),
        PermissionItem(key: 'notification', title: 'n', reason: '', required: false, granted: true),
      ],
      batteryLevel: 22,
      hasEmergencyContact: false,
    );

class _Screen {
  const _Screen(this.name, this.build, this.expectKey);
  final String name;
  final Widget Function() build;
  final String expectKey;
}

Set<String> _texts(WidgetTester tester, Finder within) => {
      for (final e in find.descendant(of: within, matching: find.byType(Text)).evaluate())
        if ((e.widget as Text).data != null) (e.widget as Text).data!,
      for (final e in find.descendant(of: within, matching: find.byType(RichText)).evaluate()) (e.widget as RichText).text.toPlainText(),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SwrCache.shared.clear();
    SwrCache.shared.put<ExploreData>(ExploreService.dataKey, const ExploreData(ExploreConfig.fallback, _places, {'ds_000000000002': 3}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
  });

  final askLocation = ExploreV362Screen.askLocation;
  final currentFix = ExploreV362Screen.currentFix;

  tearDown(() {
    ExploreV362Screen.askLocation = askLocation;
    ExploreV362Screen.currentFix = currentFix;
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    SwrCache.shared.clear();
  });

  final screens = <_Screen>[
    _Screen('Home_Default', () => const HomeV362Screen(modeOverride: HomeMode.normal), 'home_v362'),
    _Screen('Home_NewRider', () => const HomeV362Screen(modeOverride: HomeMode.newRider), 'home_road_ready'),
    _Screen('Home_RideToday', () => const HomeV362Screen(modeOverride: HomeMode.rideToday), 'home_v362'),
    _Screen('Home_RideActive', () => const HomeV362Screen(modeOverride: HomeMode.rideActive), 'home_ride_active'),
    _Screen('Home_QuickActions', () => const Scaffold(body: SingleChildScrollView(child: RideKeySheet())), 'qa_emergency'),
    _Screen('Exp_Main', () => const ExploreV362Screen(), 'explore_v362'),
    _Screen('Exp_Filters', () => Scaffold(body: ExploreFilterSheet(initial: const ExploreFilter(rangeKm: 100), kinds: ExploreConfig.fallback.categories, countFor: (_) => 3)), 'exp_filter_show'),
    _Screen('Exp_Customise', () => Scaffold(body: ExploreCustomiseSheet(initial: ExploreFeedPrefs.defaults, moods: ExploreConfig.fallback.categories, config: ExploreConfig.fallback)), 'exp_custom_save'),
    _Screen('Trip_OnePage', () => const TripPlannerScreen(), 'trip_v362'),
    _Screen('Trip_RideAloneNow', () => const TripPlannerScreen(loneWolfNow: true), 'trip_v362_alone'),
    _Screen('Trip_Created', () => TripCreatedScreen(tripId: _trip, initial: TripSummary.fromJson(_tripJson())), 'trip_created_v362'),
    _Screen('Trips_List', () => const MyTripsScreen(), 'my_trips_v362'),
    _Screen('Trips_Page', () => const TripPageScreen(tripId: _trip), 'trip_page_v362'),
    _Screen('Trips_Checklist', () => const TripChecklistScreen(tripId: _trip), 'trip_checklist_v362'),
    _Screen('Trips_Commute', () => const CommuteScreen(), 'commute_v362'),
    _Screen('Trips_StartCheck', () => Scaffold(body: SingleChildScrollView(child: PreRideChecklistSheet(checks: _checks()))), 'start_check_v362'),
  ];

  for (final s in screens) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('${s.name} renders (${dark ? 'dark' : 'light'}, x$scale)', (tester) async {
          await _pump(tester, s.build, dark: dark, scale: scale, size: const Size(360, 1400));
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key(s.expectKey)), findsWidgets);
        });
      }
    }
  }

  testWidgets('Trips_Page as a rider: RSVP words and Cancelled card render', (tester) async {
    await _pump(tester, () => const TripPageScreen(tripId: _trip), trip: _tripJson(role: 'rider', rsvp: 'invited'), scale: 1.3, size: const Size(360, 1600));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('trip_page_v362')), findsOneWidget);
  });

  testWidgets('Trips_Cancelled renders', (tester) async {
    await _pump(tester, () => const TripPageScreen(tripId: _trip), trip: _tripJson(status: 'CANCELLED'), scale: 1.3, size: const Size(360, 1600));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('trip_v362_cancelled')), findsOneWidget);
  });

  // v3.62 audit: "My trips" on a cancelled trip went through pushReplacement and stacked a second My trips.
  testWidgets('Trips_Cancelled "My trips" goes back to the My trips under it, not a second one', (tester) async {
    await _pump(
      tester,
      () => _launcher((ctx) async {
        MyTripsScreen.open(ctx);
        Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const TripPageScreen(tripId: _trip)));
      }),
      trip: _tripJson(status: 'CANCELLED'),
      size: const Size(360, 1600),
    );
    await _go(tester);
    await tester.ensureVisible(find.byKey(const Key('trip_v362_my_trips')));
    await tester.tap(find.byKey(const Key('trip_v362_my_trips')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(MyTripsScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(TripPageScreen, skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('go'), skipOffstage: false), findsOneWidget);
  });

  testWidgets('Trips_Cancelled "My trips" opens My trips on top when none is open', (tester) async {
    await _pump(tester, () => const TripPageScreen(tripId: _trip), trip: _tripJson(status: 'CANCELLED'), size: const Size(360, 1600));
    await tester.ensureVisible(find.byKey(const Key('trip_v362_my_trips')));
    await tester.tap(find.byKey(const Key('trip_v362_my_trips')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(MyTripsScreen), findsOneWidget);
    expect(find.byType(TripPageScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('Trips_RSVP sheet offers the three choices and saves the mapped answer', (tester) async {
    RsvpChoiceResult? got;
    await _pump(tester, () => _launcher((ctx) async => got = RsvpChoiceResult(await TripRsvpSheet.show(ctx, TripSummary.fromJson(_tripJson(role: 'rider', rsvp: 'invited')), prefs: const TripPrefs()))), scale: 1.3);
    await _go(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Count me in'), findsOneWidget);
    expect(find.text('If the weather plays nice'), findsOneWidget);
    expect(find.text('Not this time'), findsOneWidget);
    await tester.tap(find.text('If the weather plays nice'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('rsvp_save')));
    await tester.tap(find.byKey(const Key('rsvp_save')));
    await _settle(tester);
    expect(got?.value?.rsvp, TripRsvp.maybe);
  });

  for (final dark in [false, true]) {
    final tag = dark ? 'dark' : 'light';
    testWidgets('Trip_KindOptions, WhenOptions, WhoOptions and MoreOptions open and fit at x1.3 ($tag)', (tester) async {
      await _pump(tester, () => const TripPlannerScreen(), dark: dark, scale: 1.3, size: const Size(360, 1600));
      for (final k in ['v362_when_later', 'v362_who_pack']) {
        await tester.ensureVisible(find.byKey(Key(k)));
        await tester.tap(find.byKey(Key(k)));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: k);
      }
      await tester.ensureVisible(find.byKey(const Key('v362_more')));
      await tester.tap(find.byKey(const Key('v362_more')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('v362_more_done')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('v362_more_done')));
      await tester.tap(find.byKey(const Key('v362_more_done')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('v362_kind_all'), skipOffstage: false));
      await tester.pump();
      await tester.tap(find.byKey(const Key('v362_kind_all')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(TripKindOptionsScreen), findsOneWidget);
    });

    testWidgets('Trips filter and host tools sheets fit at x1.3 ($tag)', (tester) async {
      await _pump(tester, () => _launcher((ctx) async {
            await TripsFilterSheet.show(ctx, TripsFilter.none, (_) => 2);
            if (ctx.mounted) await TripHostToolsSheet.show(ctx, const [('rename', 'Rename the trip', false), ('cancel', 'Cancel the trip', true)]);
          }), dark: dark, scale: 1.3);
      await _go(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('trips_filter_show')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('trips_filter_show')));
      await tester.tap(find.byKey(const Key('trips_filter_show')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('host_tool_cancel')), findsOneWidget);
    });
  }

  group('Emergency on every Home state', () {
    for (final mode in HomeMode.values) {
      testWidgets('$mode: one tap from the greeting row opens the Emergency sheet', (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, () => HomeV362Screen(modeOverride: mode));
        final btn = find.byKey(const Key('home_emergency'));
        expect(btn, findsOneWidget);
        // In the header, at the top, without scrolling.
        expect(tester.getTopLeft(btn).dy, lessThan(200));
        expect(tester.getSize(btn).height, greaterThanOrEqualTo(48));
        final sem = tester.getSemantics(btn);
        expect(sem.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(sem.label, contains('Emergency'));
        await tester.tap(btn);
        await _settle(tester);
        expect(find.byType(EmergencySosSheet), findsOneWidget);
        // Close it so the next test can open it again (the sheet allows one at a time).
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await _settle(tester);
        expect(find.byType(EmergencySosSheet), findsNothing);
        handle.dispose();
      });
    }

    testWidgets('at text scale 2 Emergency stays reachable at full width', (tester) async {
      await _pump(tester, () => const HomeV362Screen(modeOverride: HomeMode.normal), scale: 2);
      expect(tester.takeException(), isNull);
      final btn = find.byKey(const Key('home_emergency'));
      expect(btn, findsOneWidget);
      expect(tester.getTopLeft(btn).dy, lessThan(400));
    });
  });

  group('Customise Home', () {
    testWidgets('hide a card and move one; saved on the phone and restored', (tester) async {
      HomeLayout? out;
      await _pump(tester, () => _launcher((ctx) async => out = await HomeCustomiseSheet.show(ctx, HomeLayout.defaults)), scale: 1.3, size: const Size(360, 1400));
      await _go(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('home_custom_show_stats')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('home_custom_up_bike')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('home_custom_done')));
      await tester.tap(find.byKey(const Key('home_custom_done')));
      await _settle(tester);
      expect(out, isNotNull);
      expect(out!.shows(HomeCard.stats), isFalse);
      expect(out!.order.indexOf(HomeCard.bike), HomeCard.values.indexOf(HomeCard.bike) - 1);
      await tester.runAsync(() => HomeLayoutStore.save(out!));
      final back = await tester.runAsync(HomeLayoutStore.load);
      expect(back, out);
    });
  });

  group('flags off: every entry point opens the old screen', () {
    testWidgets('Home tab', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => homeTabFor(ctx, legacy: () => const Text('legacy home', key: Key('legacy_home')))), flags: _off);
      expect(find.byKey(const Key('legacy_home')), findsOneWidget);
      expect(find.byKey(const Key('home_v362')), findsNothing);
    });

    testWidgets('Home tab with the switch on', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => homeTabFor(ctx, legacy: () => const Text('legacy home', key: Key('legacy_home')))));
      expect(find.byKey(const Key('legacy_home')), findsNothing);
      expect(find.byKey(const Key('home_v362')), findsOneWidget);
    });

    testWidgets('Explore tab', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => exploreTabFor(ctx, legacy: () => const Text('legacy explore', key: Key('legacy_explore')))), flags: _off);
      expect(find.byKey(const Key('legacy_explore')), findsOneWidget);
      expect(find.byKey(const Key('explore_v362')), findsNothing);
    });

    testWidgets('the "+" sheet', (tester) async {
      await _pump(tester, () => _launcher((ctx) => QuickActionsSheet.show(ctx, onExplore: () {})), flags: _off);
      await _go(tester);
      expect(find.byType(QuickActionsSheet), findsOneWidget);
      expect(find.byType(RideKeySheet), findsNothing);
    });

    testWidgets('the "+" sheet with the switch on is the Ride key, Emergency first', (tester) async {
      await _pump(tester, () => _launcher((ctx) => QuickActionsSheet.show(ctx, onExplore: () {})));
      await _go(tester);
      expect(find.byType(RideKeySheet), findsOneWidget);
      expect(find.byType(QuickActionsSheet), findsNothing);
      final rows = [for (final k in RideKeySheet.rowKeys) tester.getTopLeft(find.byKey(Key(k))).dy];
      expect(rows.first, lessThan(rows[1]));
      expect(find.text('Emergency'), findsOneWidget);
      expect(find.text('Call your contact or 112, share your location, Medical ID'), findsOneWidget);
    });

    testWidgets('Plan a trip (ride kind picker)', (tester) async {
      await _pump(tester, () => _launcher((ctx) => RideKindPickerScreen.open(ctx)), flags: _off);
      await _go(tester);
      expect(find.byType(RideKindPickerScreen), findsOneWidget);
      expect(find.byType(TripPlannerScreen), findsNothing);
    });

    testWidgets('Plan a trip with the switch on opens the one-page planner', (tester) async {
      await _pump(tester, () => _launcher((ctx) => RideKindPickerScreen.open(ctx)));
      await _go(tester);
      expect(find.byType(RideKindPickerScreen), findsNothing);
      expect(find.byKey(const Key('trip_v362')), findsOneWidget);
    });

    final legacy = <(String, Widget Function(), String)>[
      ('My trips', () => const MyTripsScreen(), 'my_trips_v362'),
      ('Trip page', () => const TripPageScreen(tripId: _trip), 'trip_page_v362'),
      ('Trip invitation', () => const TripInvitationScreen(tripId: _trip), 'trip_invitation_v362'),
      ('Trip checklist', () => const TripChecklistScreen(tripId: _trip), 'trip_checklist_v362'),
      ('Commute', () => const CommuteScreen(), 'commute_v362'),
      ('Planner', () => const TripPlannerScreen(), 'trip_v362'),
      ('Before you ride', () => Scaffold(body: SingleChildScrollView(child: PreRideChecklistSheet(checks: _checks()))), 'start_check_v362'),
    ];
    for (final (name, build, newKey) in legacy) {
      testWidgets(name, (tester) async {
        await _pump(tester, build, flags: _off, size: const Size(360, 1400));
        expect(tester.takeException(), isNull);
        expect(find.byKey(Key(newKey)), findsNothing);
      });
      testWidgets('$name with the switch on', (tester) async {
        await _pump(tester, build, size: const Size(360, 1400));
        expect(tester.takeException(), isNull);
        expect(find.byKey(Key(newKey)), findsWidgets);
      });
    }

    testWidgets('Trip planned', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripPlannedScreen.replace(ctx, _trip, initial: TripSummary.fromJson(_tripJson()))), flags: _off);
      await _go(tester);
      expect(find.byKey(const Key('trip_created_v362')), findsNothing);
    });

    testWidgets('Trip planned with the switch on', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripPlannedScreen.replace(ctx, _trip, initial: TripSummary.fromJson(_tripJson()))));
      await _go(tester);
      expect(find.byKey(const Key('trip_created_v362')), findsOneWidget);
    });
  });

  group('Before you ride', () {
    testWidgets('the same texts, word for word, with the switch on and off; no points or patches', (tester) async {
      Future<Set<String>> texts(Map<String, bool> flags) async {
        await _pump(tester, () => Scaffold(body: SingleChildScrollView(child: PreRideChecklistSheet(checks: _checks()))), flags: flags, size: const Size(360, 2000));
        expect(tester.takeException(), isNull);
        return _texts(tester, find.byType(PreRideChecklistSheet));
      }

      final off = await texts(_off);
      final on = await texts(_on);
      expect(on, off);
      expect(off, contains('Before you ride'));
      expect(off, contains(PreRideChecklistSheet.documentsLine));
      expect(off, contains('Start the ride'));
      expect(off, contains('Do not show for 24 hours'));
      expect(off, contains('Fix it'));
      for (final t in on) {
        expect(t.contains(' RP'), isFalse, reason: t);
        expect(t.toLowerCase().contains('patch'), isFalse, reason: t);
      }
    });

    testWidgets('Fix buttons are at least 48 dp', (tester) async {
      await _pump(tester, () => Scaffold(body: SingleChildScrollView(child: PreRideChecklistSheet(checks: _checks()))), size: const Size(360, 2000));
      final fixes = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('start_check_fix_'));
      expect(fixes, findsWidgets);
      for (final e in fixes.evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, greaterThanOrEqualTo(48));
      }
    });
  });

  // v3.62 QA: Find anything "Explore" pushed the old 3.58 Explore screen.
  testWidgets('Find anything Explore opens the v3.62 Explore (no shell: pushed)', (tester) async {
    final entry = FindAnythingCatalog.build().firstWhere((e) => e.id == 'action:explore');
    await _pump(tester, () => _launcher((ctx) => FindAnythingCatalog.openEntry(ctx, entry)));
    await _go(tester);
    expect(find.byType(ExploreV362Screen), findsOneWidget);
    expect(find.byKey(const Key('explore_v362')), findsWidgets);
  });

  group('Road cred off', () {
    testWidgets('Home, Explore and My trips never ask for road points; no level chip, no next patch', (tester) async {
      final env = await _pump(tester, () => const HomeV362Screen(modeOverride: HomeMode.normal), flags: _onNoCred, size: const Size(360, 2400));
      expect(find.byKey(const Key('ht_level_chip')), findsNothing);
      expect(find.byKey(const Key('ht_next_patch')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final env2 = await _pump(tester, () => const ExploreV362Screen(), flags: _onNoCred);
      final env3 = await _pump(tester, () => const MyTripsScreen(), flags: _onNoCred);
      for (final e in [env, env2, env3]) {
        expect(e.api.calls.where((c) => c.contains('road-cred')), isEmpty);
      }
    });

    testWidgets('with Road cred on Home shows the level chip and the next patch', (tester) async {
      await _pump(tester, () => const HomeV362Screen(modeOverride: HomeMode.normal), size: const Size(360, 2400));
      expect(find.byKey(const Key('ht_level_chip')), findsOneWidget);
      expect(find.byKey(const Key('ht_next_patch')), findsOneWidget);
    });

    // v3.62 QA: "Road captain · …" was cut on Home and Explore at text x1.0 on a 411 dp phone.
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final (name, build) in [
        ('Home', () => const HomeV362Screen(modeOverride: HomeMode.normal) as Widget),
        ('Explore', () => const ExploreV362Screen() as Widget),
      ]) {
        testWidgets('level chip on $name fits at text x$scale on a 411 dp phone (never ellipsised)', (tester) async {
          await _pump(tester, build, scale: scale, size: const Size(411, 2400));
          expect(tester.takeException(), isNull);
          final text = find.byKey(const Key('ht_level_chip_text'));
          expect(text, findsOneWidget);
          final p = tester.renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText)));
          expect(p.didExceedMaxLines, isFalse);
          // At text x1.0 the whole line fits: the level and the points.
          if (scale == 1.0) expect(tester.widget<Text>(text).data, 'Pack rider · 2,140 RP');
          // TalkBack still reads the whole line, whatever label fits.
          expect(find.bySemanticsLabel(RegExp(r'^Level 3, Pack rider, 2,140 Road points$')), findsOneWidget);
        });
      }
    }

    test('level chip label: the longest that fits, then the name, then "L3"', () {
      const style = TextStyle(fontSize: 12);
      const labels = ['Pack rider · 2,140 RP', 'Pack rider', 'L3'];
      String pick(double w) => HtLevelChip.pick(labels, w, style, TextScaler.noScaling, TextDirection.ltr);
      expect(pick(double.infinity), labels[0]);
      expect(pick(1000), labels[0]);
      expect(pick(40 + 12 * 10 + 1), 'Pack rider'); // test font: 12 px per glyph
      expect(pick(60), 'L3');
      expect(pick(10), 'L3');
    });
  });

  group('Explore', () {
    testWidgets('search with no match shows the empty state; Show all clears it', (tester) async {
      await _pump(tester, () => const ExploreV362Screen(), size: const Size(360, 1400));
      await tester.enterText(find.byKey(const Key('exp_search')), 'coorg sunrise');
      await _settle(tester);
      expect(find.byKey(const Key('exp_empty')), findsOneWidget);
      expect(find.text('No place matches "coorg sunrise"'), findsOneWidget);
      await tester.tap(find.text('Show all'));
      await _settle(tester);
      expect(find.byKey(const Key('exp_empty')), findsNothing);
    });

    // v3.62 audit: a saved range that hides every place kept the rider's sections away, and "Show all" put the same
    // range back. Now the sections stay, the empty state says why, and "Show all" clears the range.
    testWidgets('a saved range that hides every place: sections stay, Show all clears the range', (tester) async {
      ExploreV362Screen.askLocation = () async => true;
      ExploreV362Screen.currentFix = () async => (28.6139, 77.209); // far from every test place
      final env = await _pump(tester, () {
        SharedPreferences.setMockInitialValues({ExploreFeedPrefs.prefsKey: jsonEncode(ExploreFeedPrefs.defaults.copyWith(rangeKm: 50).toJson())});
        return const ExploreV362Screen();
      }, size: const Size(360, 2400));
      expect(find.byKey(const Key('exp_sec_near')), findsOneWidget);
      // v3.62 club-hosted rides: the club ride strip asks again for the new point (GET /explore/club-rides); the
      // place feed is what must not be fetched again.
      bool feed(String c) => c.contains('explore') && !c.contains('club-rides');
      final exploreGets = env.api.calls.where(feed).length;
      await tester.tap(find.byKey(const Key('exp_use_location')));
      await _settle(tester);
      // The fix re-sorts on the phone; the feed is not fetched again.
      expect(env.api.calls.where(feed).length, exploreGets);
      expect(find.byKey(const Key('exp_use_location')), findsNothing);
      expect(find.byKey(const Key('exp_results')), findsNothing);
      expect(find.byKey(const Key('exp_empty')), findsOneWidget);
      expect(find.text('No place within ~50 km'), findsOneWidget);
      await tester.tap(find.text('Show all'));
      await _settle(tester);
      expect(find.byKey(const Key('exp_empty')), findsNothing);
      expect(find.byKey(const Key('exp_results')), findsNothing);
      expect(find.byKey(const Key('exp_sec_near')), findsOneWidget);
      expect(find.text('Nandi Hills'), findsWidgets);
    });

    testWidgets('Use my location denied: a message with a way to the Permissions screen', (tester) async {
      var asked = 0;
      ExploreV362Screen.askLocation = () async {
        asked++;
        return false;
      };
      ExploreV362Screen.currentFix = () async => fail('no position without permission');
      await _pump(tester, () => const ExploreV362Screen(), size: const Size(360, 2400));
      await tester.tap(find.byKey(const Key('exp_use_location')));
      await _settle(tester);
      expect(asked, 1);
      expect(find.byKey(const Key('exp_location_problem')), findsOneWidget);
      expect(find.byKey(const Key('exp_use_location')), findsOneWidget);
      await tester.tap(find.byKey(const Key('exp_location_permissions')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PermissionsScreen), findsOneWidget);
      // The Permissions screen waits on the platform with timers; let them run out before the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('nothing cached and the server fails: Could not load rides with Try again', (tester) async {
      SwrCache.shared.clear();
      await _pump(tester, () => const ExploreV362Screen());
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('exp_failed')), findsOneWidget);
    });

    testWidgets('a hidden section stays hidden (Make it yours, saved on the phone)', (tester) async {
      await _pump(tester, () => const ExploreV362Screen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('exp_sec_types')), findsOneWidget);
      await tester.tap(find.byKey(const Key('exp_customise')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('exp_custom_show_${ExploreSectionId.categories}')));
      await tester.tap(find.byKey(const Key('exp_custom_show_${ExploreSectionId.categories}')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('exp_custom_save')));
      await tester.tap(find.byKey(const Key('exp_custom_save')));
      await _settle(tester);
      expect(find.byKey(const Key('exp_sec_types')), findsNothing);
      final saved = await tester.runAsync(ExploreFeedStore.load);
      expect(saved!.shows(ExploreSectionId.categories), isFalse);
    });
  });

  group('One-page planner', () {
    testWidgets('sends the same review as the old planner (same name, places, stops, speed and button)', (tester) async {
      Future<TripReviewSheet> review(Map<String, bool> flags) async {
        await _pump(tester, () => const TripPlannerScreen(), flags: flags, size: const Size(800, 1400));
        final field = flags.isEmpty ? find.byType(TextField).first : find.descendant(of: find.byKey(const Key('trip_v362')), matching: find.byType(TextField)).first;
        await tester.enterText(field, 'Sunday chai run');
        await tester.pump();
        final go = flags.isEmpty ? find.text('Review') : find.byKey(const Key('v362_throttle_up'));
        await tester.ensureVisible(go);
        await tester.tap(go);
        await _settle(tester);
        expect(find.byType(TripReviewSheet), findsOneWidget);
        return tester.widget<TripReviewSheet>(find.byType(TripReviewSheet));
      }

      final old = await review(_off);
      await tester.pumpWidget(const SizedBox());
      final now2 = await review(_on);
      expect(now2.name, old.name);
      expect(now2.startName, old.startName);
      expect(now2.destinationName, old.destinationName);
      expect(now2.stops, old.stops);
      expect(now2.speedLimitKmh, old.speedLimitKmh);
      expect(now2.namedStops, old.namedStops);
      expect(now2.confirmLabel, old.confirmLabel);
    });
  });

}

/// Holds a nullable sheet answer (the RSVP sheet returns null when closed).
class RsvpChoiceResult {
  RsvpChoiceResult(this.value);
  final dynamic value;
}
