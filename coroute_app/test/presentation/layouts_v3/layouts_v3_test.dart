// v3.62 Explore and Ride hub, Bold and Calm (owner-approved 5 Dec 2026; canvases Explore_{Bold,Calm}[_Dark],
// Ride_{Bold,Calm}[_Dark]):
//  * Explore Bold / Calm render with the real services (fake API) in light and dark at 360 dp x1.3 / x2.0, scrolled
//    to the end without overflow, with TalkBack labels on the tickets and chips;
//  * the Ride hub: Emergency first and visible (the sheet's words, the same Emergency sheet), the safety line word for
//    word, Kick-start / Join / Plan / My trips / Suggest run the sheet's own flows, the live card's Join, the
//    T-minus card's late chips, the Ready to ride strip read with RideReadyPlan;
//  * switches: `homeStoriesV3` off = today's Ride key sheet and today's Explore; the layout switch re-renders.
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
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/domain/ride/ride_ready.dart';
import 'package:coroute_app/presentation/home_trips_v362/explore_v362_screen.dart';
import 'package:coroute_app/presentation/home_trips_v362/ride_key_sheet.dart';
import 'package:coroute_app/presentation/layouts_v3/explore_v3_screen.dart';
import 'package:coroute_app/presentation/layouts_v3/ride_hub_screen.dart';
import 'package:coroute_app/presentation/ride_ready/ride_ready_screen.dart';
import 'package:coroute_app/presentation/shell/quick_actions_sheet.dart';
import 'package:coroute_app/presentation/widgets/emergency_sos_sheet.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const String _trip = 'TRP-ABCD2345';

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
  FeatureFlagsService.roadCredFlag: true,
};
const Map<String, bool> _noV3 = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true};

/// A fixed clock: 6:12 am; the ride-today trip meets at 8:22 am ("2 h 10 m").
final DateTime _now = DateTime(2026, 12, 7, 6, 12);

Map<String, Object?> _tripJson({String role = 'rider', String rsvp = 'going', String status = 'PLANNED', int? at}) => {
      'tripId': _trip,
      'name': 'Ananthagiri sunrise run',
      'status': status,
      'scheduledAt': at ?? _now.add(const Duration(hours: 2, minutes: 10)).millisecondsSinceEpoch,
      'startName': 'Gachibowli',
      'destinationName': 'Ananthagiri Hills',
      'distanceKm': 80,
      'hostId': 'u1',
      'hostFirstName': 'Meena',
      'myRole': role,
      'myRsvp': rsvp,
      'rideKind': 'together',
      'counts': {'going': 14, 'maybe': 3, 'invited': 2, 'declined': 0},
      'joinCode': 'COR123',
      'meetingPointName': 'Gachibowli',
      'riders': [
        {'userId': 'u1', 'firstName': 'Meena', 'rsvp': 'going', 'role': 'host'},
      ],
    };

class _Api extends FakeRcApi {
  _Api(Map<String, Object?>? trip)
      : super(answers: {
          ...FakeRcApi.defaultAnswers(),
          'GET /trips': {'ok': true, 'trips': trip == null ? [] : [trip]},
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
  Destination(id: 'ds_000000000001', name: 'Ananthagiri Hills', region: 'Vikarabad', lat: 17.31, lng: 77.86, category: DestinationCategory.breakfast),
  Destination(id: 'ds_000000000002', name: 'Bhongir fort', region: 'Telangana', lat: 17.51, lng: 78.88, category: DestinationCategory.oneDay),
  Destination(id: 'ds_000000000003', name: 'Srisailam ghat', region: 'Andhra Pradesh', lat: 16.07, lng: 78.86, category: DestinationCategory.weekend, tags: [DestinationCategory.ghats]),
  Destination(id: 'ds_000000000004', name: 'Gandipet lake loop', region: 'Hyderabad', lat: 17.38, lng: 78.30, category: DestinationCategory.night),
];

const _counts = {'ds_000000000001': 14, 'ds_000000000003': 9, 'ds_000000000004': 6};

Future<_Env> _services(Map<String, bool> flags, {Map<String, Object?>? trip}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = _Api(trip);
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final rt = RealtimeService();
  final storage = TripStorageService(api);
  final convoy = ConvoyService(api, rt, storage);
  final auth = AuthService(api);
  final settings = SettingsService();
  final plans = TripPlansService(api, convoy, realtime: rt);
  final crews = CrewsService(api, realtime: rt, autoStart: false);
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  await plans.refresh(force: true);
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
      ChangeNotifierProvider<TripStorageService>.value(value: storage),
    ],
    () {
      plans.dispose();
      crews.dispose();
      rc.dispose();
    },
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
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
  AppLayout layout = AppLayout.bold,
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags, trip: trip));
  addTearDown(env!.dispose);
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: Builder(builder: (_) => home()),
    ),
  ));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await _settle(tester);
  return env;
}

/// A page with one "go" button that runs [open].
Widget _launcher(Future<void> Function(BuildContext) open) => Scaffold(
      body: Builder(builder: (ctx) => Center(child: ElevatedButton(key: const Key('go'), onPressed: () => open(ctx), child: const Text('go')))),
    );

Future<void> _go(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('go')));
  await _settle(tester);
}

Set<String> _texts(WidgetTester tester) => {
      for (final e in find.byType(Text).evaluate())
        if ((e.widget as Text).data != null) (e.widget as Text).data! else if ((e.widget as Text).textSpan != null) (e.widget as Text).textSpan!.toPlainText(),
      for (final e in find.byType(RichText).evaluate()) (e.widget as RichText).text.toPlainText(),
    };

/// Scrolls [list] to the end, checking for overflow on the way.
Future<void> _scrollAll(WidgetTester tester, Finder list) async {
  for (var i = 0; i < 8; i++) {
    await tester.drag(list, const Offset(0, -700));
    await _settle(tester);
    expect(tester.takeException(), isNull);
  }
}

// No SafetyService here, so no "SOS works without data" part (as on Home).
const String _safety = 'Crash detection on · No emergency contact';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SwrCache.shared.clear();
    SwrCache.shared.put<ExploreData>(ExploreService.dataKey, const ExploreData(ExploreConfig.fallback, _places, _counts));
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
    for (final ch in ['dev.fluttercommunity.plus/charging', 'dev.fluttercommunity.plus/battery']) {
      m.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    AppLayoutStore.shared.resetForTest();
    RideReadyGate.resetForTest();
    RideReadyGate.collectOverride = (_) async => const RideReadyFacts(bikeIncomplete: true, checklistDue: true);
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    SwrCache.shared.clear();
    AppLayoutStore.shared.resetForTest();
    RideReadyGate.resetForTest();
  });

  // ------------------------------------------------------------------------------------------------ Explore

  group('Explore', () {
    for (final layout in AppLayout.values) {
      for (final dark in [false, true]) {
        for (final scale in [1.3, 2.0]) {
          testWidgets('${layout.label} at 360 dp (${dark ? 'dark' : 'light'}, x$scale): real data, no overflow, no Emergency pill', (tester) async {
            await _pump(tester, () => const ExploreV3Screen(), layout: layout, dark: dark, scale: scale);
            expect(tester.takeException(), isNull);
            expect(find.byKey(Key(layout == AppLayout.bold ? 'explore_v3_bold' : 'explore_v3_calm')), findsOneWidget);
            expect(find.byKey(const Key('exp_headline')), findsOneWidget);
            expect(find.byKey(const Key('exp_search')), findsOneWidget);
            expect(find.byKey(const Key('exp_filters')), findsOneWidget);
            expect(find.byKey(const Key('exp_add')), findsOneWidget);
            // Bold: the Picked for you postcard sits on the hero edge (Calm: further down, checked on a tall phone).
            if (layout == AppLayout.bold) expect(find.byKey(const Key('exp_hero')), findsOneWidget, reason: 'Picked for you');
            expect(find.byKey(const Key('home_emergency')), findsNothing, reason: 'Emergency is the Ride key, not an Explore pill');
            await _scrollAll(tester, find.byKey(const Key('explore_v3_list')));
            expect(find.byKey(const Key('exp_suggest')), findsOneWidget);
            final all = _texts(tester).join(' ').toLowerCase();
            for (final w in ['km/h', 'speed', 'fastest', 'race', '₹', 'price']) {
              expect(all.contains(w), isFalse, reason: 'no "$w" on Explore');
            }
          });
        }
      }
    }

    testWidgets('Bold: rider-route bars, picture tiles and TalkBack labels (chips say selected / not selected)', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await _pump(tester, () => const ExploreV3Screen(), size: const Size(411, 2600));
        expect(find.bySemanticsLabel('All, selected'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'^Breakfast rides, not selected$')), findsOneWidget);
        expect(find.byKey(const Key('exp_sec_ridden')), findsOneWidget);
        expect(find.text('14 rider routes'), findsWidgets);
        expect(find.byKey(const Key('exp_ridden_ds_000000000001')), findsOneWidget);
        expect(find.bySemanticsLabel('Ananthagiri Hills. 14 rider routes'), findsOneWidget);
        expect(find.byKey(Key('exp_type_${ExploreConfig.fallback.categories.first.id}')), findsWidgets);
        expect(find.byKey(const Key('exp_map')), findsOneWidget);
        // A mood chip filters (as on the v3.62 Explore).
        await tester.tap(find.byKey(const Key('exp_mood_breakfast')));
        await _settle(tester);
        expect(find.byKey(const Key('exp_results')), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('Calm: plain bands, tickets with the route count, type chips', (tester) async {
      await _pump(tester, () => const ExploreV3Screen(), layout: AppLayout.calm, size: const Size(411, 2600));
      expect(find.byKey(const Key('exp_hero')), findsOneWidget, reason: 'the shorter Picked for you card');
      expect(find.text('RIDDEN BY COROUTE RIDERS'), findsOneWidget, reason: 'band titles are overlines');
      expect(find.byKey(const Key('exp_sec_near')), findsOneWidget);
      expect(find.byKey(const Key('exp_sec_types')), findsOneWidget);
      expect(find.byType(ActionChip), findsWidgets);
      expect(find.byKey(const Key('exp_use_location')), findsOneWidget, reason: 'no fix: Use my location');
    });

    testWidgets('the layout switch re-renders Explore', (tester) async {
      await _pump(tester, () => const ExploreV3Screen());
      expect(find.byKey(const Key('explore_v3_bold')), findsOneWidget);
      await AppLayoutStore.shared.set(AppLayout.calm);
      await _settle(tester);
      expect(find.byKey(const Key('explore_v3_calm')), findsOneWidget);
      expect(find.byKey(const Key('explore_v3_bold')), findsNothing);
    });

    testWidgets('switches: homeStoriesV3 off = the v3.62 Explore; on = Bold / Calm; redesign off = legacy', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => exploreTabFor(ctx, legacy: () => const Text('legacy', key: Key('legacy_explore')))), flags: _noV3);
      expect(find.byType(ExploreV362Screen), findsOneWidget);
      expect(find.byType(ExploreV3Screen), findsNothing);
    });

    testWidgets('switches on: the Explore tab is the Bold / Calm Explore', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => exploreTabFor(ctx, legacy: () => const Text('legacy', key: Key('legacy_explore')))));
      expect(find.byType(ExploreV3Screen), findsOneWidget);
    });

    testWidgets('switches off: the old Explore', (tester) async {
      await _pump(tester, () => Builder(builder: (ctx) => exploreTabFor(ctx, legacy: () => const Text('legacy', key: Key('legacy_explore')))), flags: const {});
      expect(find.byKey(const Key('legacy_explore')), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------------------------------------ Ride hub

  group('Ride hub', () {
    for (final layout in AppLayout.values) {
      for (final dark in [false, true]) {
        for (final scale in [1.3, 2.0]) {
          testWidgets('${layout.label} at 360 dp (${dark ? 'dark' : 'light'}, x$scale): Emergency first and visible, safety line, no overflow', (tester) async {
            await _pump(tester, () => RideHubScreen(now: _now), layout: layout, dark: dark, scale: scale, trip: _tripJson(status: 'LIVE'));
            expect(tester.takeException(), isNull);
            expect(find.byKey(Key(layout == AppLayout.bold ? 'ride_hub_bold' : 'ride_hub_calm')), findsOneWidget);
            final em = find.byKey(const Key('hub_emergency'));
            expect(em, findsOneWidget);
            final r = tester.getRect(em);
            expect(r.bottom, lessThan(780 - 68), reason: 'Emergency is above the fold, over the bottom bar');
            for (final k in ['hub_kick', 'hub_join', 'hub_plan']) {
              final f = find.byKey(Key(k));
              if (f.evaluate().isNotEmpty) expect(tester.getRect(f).top, greaterThan(r.top), reason: '$k comes after Emergency');
            }
            expect(find.text(_safety), findsOneWidget, reason: 'the safety line, word for word');
            await _scrollAll(tester, find.byKey(const Key('ride_hub_list')));
            final all = _texts(tester).join(' ').toLowerCase();
            for (final w in ['km/h', 'speed', 'fastest', 'race', '₹', 'price']) {
              expect(all.contains(w), isFalse, reason: 'no "$w" on the Ride hub');
            }
          });
        }
      }
    }

    testWidgets('Emergency: the sheet\'s words as one TalkBack node, opens the same Emergency sheet', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await _pump(tester, () => RideHubScreen(now: _now), trip: null);
        expect(find.bySemanticsLabel('Emergency. Call your contact or 112, share your location, Medical ID'), findsOneWidget);
        expect(find.text('Call your contact or 112, share your location, Medical ID'), findsOneWidget);
        await tester.tap(find.byKey(const Key('hub_emergency')));
        await _settle(tester);
        expect(find.byType(EmergencySosSheet), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

    for (final layout in AppLayout.values) {
      testWidgets('${layout.label}: TalkBack reaches Emergency before the title, bell and profile (x1.0)', (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await _pump(tester, () => RideHubScreen(now: _now), layout: layout, trip: null);
          final order = [for (final n in tester.semantics.simulatedAccessibilityTraversal()) n.label];
          final em = order.indexWhere((l) => l.startsWith('Emergency. Call your contact'));
          final title = order.indexWhere((l) => l == 'Where to, rider?');
          expect(em, isNonNegative);
          expect(title, isNonNegative);
          expect(em, lessThan(title), reason: 'Emergency is read first: $order');
          expect(order.indexWhere((l) => l == 'Profile and settings'), greaterThan(em));
        } finally {
          handle.dispose();
        }
      });
    }

    testWidgets('each control closes the hub with the sheet\'s action (same flows)', (tester) async {
      final got = <String?>[];
      Future<void> openAndTap(String key) async {
        await tester.tap(find.byKey(const Key('go')));
        await _settle(tester);
        final f = find.byKey(Key(key));
        await tester.ensureVisible(f);
        await _settle(tester);
        await tester.tap(f);
        await _settle(tester);
      }

      await _pump(
        tester,
        () => _launcher((ctx) async => got.add(await Navigator.of(ctx).push<String>(MaterialPageRoute(builder: (_) => RideHubScreen(now: _now))))),
        trip: null,
        size: const Size(411, 900),
      );
      for (final k in ['hub_kick', 'hub_join', 'hub_plan', 'hub_kick_alone', 'hub_kick_pack', 'hub_kick_offline', 'hub_trips_all', 'hub_suggest', 'hub_ready']) {
        await openAndTap(k);
      }
      expect(got, ['kick', 'join', 'plan', 'kick:alone', 'kick:pack', 'kick:offline', 'trips', 'suggest', 'ready']);
    });

    testWidgets('Kick-start and Join open the same sheets as the Ride key sheet', (tester) async {
      await _pump(tester, () => _launcher((ctx) => RideHubScreen.open(ctx, now: _now)), trip: null);
      await _go(tester);
      await tester.tap(find.byKey(const Key('hub_kick')));
      await _settle(tester);
      expect(find.byType(RideHubScreen), findsNothing, reason: 'the hub closes first, as the sheet did');
      for (final k in ['rk_alone', 'rk_pack', 'rk_offline']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: 'the sheet\'s Kick-start choices');
      }
      Navigator.of(tester.element(find.byKey(const Key('rk_alone')))).pop();
      await _settle(tester);
      await _go(tester);
      await tester.tap(find.byKey(const Key('hub_join')));
      await _settle(tester);
      expect(find.text('Join a ride'), findsOneWidget);
      // The sheet's Join row opens the same sheet.
      Navigator.of(tester.element(find.text('Join a ride'))).pop();
      await _settle(tester);
      await tester.tap(find.byKey(const Key('go')));
      await _settle(tester);
    });

    testWidgets('live card: Join ride joins the live trip (POST join-live), Running late and Can\'t come are there', (tester) async {
      final env = await _pump(tester, () => _launcher((ctx) => RideHubScreen.open(ctx, now: _now)), trip: _tripJson(status: 'LIVE'));
      await _go(tester);
      expect(find.byKey(const Key('hub_live_$_trip')), findsOneWidget);
      expect(find.text('Meena started Ananthagiri sunrise run'), findsOneWidget);
      expect(find.byKey(const Key('hub_live_late_$_trip')), findsOneWidget);
      expect(find.byKey(const Key('hub_live_cant_$_trip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hub_live_join_$_trip')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(env.api.calls.any((c) => c.startsWith('POST /trips/$_trip/join-live')), isTrue);
    });

    testWidgets('T-minus card: "2 h 10 m" and the late chips tell the pack (POST late 10)', (tester) async {
      final env = await _pump(tester, () => RideHubScreen(now: _now), trip: _tripJson(), size: const Size(411, 1600));
      expect(find.byKey(const Key('hub_today')), findsOneWidget);
      expect(find.text('2 h 10 m'), findsOneWidget);
      expect(find.text('Pack check: 14 in, 3 maybe'), findsOneWidget);
      for (final k in ['hub_late_10', 'hub_late_30', 'hub_cant_make_it']) {
        expect(find.byKey(Key(k)), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('hub_late_10')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(env.api.calls.any((c) => c.startsWith('POST /trips/$_trip/late') && c.contains('10')), isTrue);
    });

    testWidgets('T-minus card for the host: Start ride and Open trip, no late chips', (tester) async {
      await _pump(tester, () => RideHubScreen(now: _now), trip: _tripJson(role: 'host'), size: const Size(411, 1600));
      expect(find.byKey(const Key('hub_today_start')), findsOneWidget);
      expect(find.byKey(const Key('hub_late_10')), findsNothing);
    });

    testWidgets('Ready to ride strip: RideReadyPlan lines, safety first', (tester) async {
      await _pump(tester, () => RideHubScreen(now: _now), trip: null, size: const Size(411, 1600));
      expect(find.byKey(const Key('hub_ready')), findsOneWidget);
      expect(find.text('All safety checks are fine.'), findsOneWidget);
      expect(find.text('2 optional: Complete your bike · Pre-ride checklist'), findsOneWidget);
    });

    test('Ready line: a safety item is never called fine; a running phone check is pending', () {
      final pending = RideReadyPlan.items(const RideReadyFacts(unwaivable: ['crash_detection'], bikeIncomplete: true));
      final l = RideHubScreen.readyLine(pending);
      expect(l.fine, isFalse);
      expect(l.status, '1 safety item to check');
      expect(l.detail, contains('Crash detection is off'));
      expect(RideHubScreen.readyLine(RideReadyPlan.items(const RideReadyFacts(phoneCheckRunning: true))).fine, isFalse);
      expect(RideHubScreen.readyLine(RideReadyPlan.items(const RideReadyFacts(permissionsMissing: true))).fine, isFalse);
      expect(RideHubScreen.readyLine(const []).status, 'All safety checks are fine.');
    });

    testWidgets('the layout switch re-renders the hub', (tester) async {
      await _pump(tester, () => RideHubScreen(now: _now), trip: null);
      expect(find.byKey(const Key('ride_hub_bold')), findsOneWidget);
      await AppLayoutStore.shared.set(AppLayout.calm);
      await _settle(tester);
      expect(find.byKey(const Key('ride_hub_calm')), findsOneWidget);
    });

    testWidgets('the Ride key: both switches on = the hub', (tester) async {
      await _pump(tester, () => _launcher((ctx) => QuickActionsSheet.show(ctx, onExplore: () {})), trip: null);
      await _go(tester);
      expect(find.byType(RideHubScreen), findsOneWidget);
      expect(find.byType(RideKeySheet), findsNothing);
    });

    testWidgets('the Ride key: homeStoriesV3 off = today\'s "Where to, rider?" sheet', (tester) async {
      await _pump(tester, () => _launcher((ctx) => QuickActionsSheet.show(ctx, onExplore: () {})), flags: _noV3, trip: null);
      await _go(tester);
      expect(find.byType(RideKeySheet), findsOneWidget);
      expect(find.byType(RideHubScreen), findsNothing);
    });

    testWidgets('the Ride key: every switch off = the v3.58 sheet', (tester) async {
      await _pump(tester, () => _launcher((ctx) => QuickActionsSheet.show(ctx, onExplore: () {})), flags: const {}, trip: null);
      await _go(tester);
      expect(find.byType(QuickActionsSheet), findsOneWidget);
      expect(find.byType(RideHubScreen), findsNothing);
    });
  });
}
