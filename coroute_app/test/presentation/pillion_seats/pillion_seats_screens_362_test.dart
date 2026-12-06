// v3.62 pillion seats and community rides (owner, 6 Dec 2026): the screens in Bold and Calm, light and dark, at 360 dp
// with text x1.3 and x2.0 (no overflow), the rider's yes / no, the ask with the safety ticks, the host's Pillions view,
// and the crew's ride settings.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart' show DsButton;
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/pillion_seats/crew_ride_settings_screen.dart';
import 'package:coroute_app/presentation/pillion_seats/host_pillions_screen.dart';
import 'package:coroute_app/presentation/pillion_seats/pillion_seats_screen.dart';
import 'package:coroute_app/presentation/pillion_seats/pillion_sheets.dart' show AskSeatSheet;

import '../../helpers/new_screens_off.dart';
import '../road_cred/road_cred_fixtures.dart';

const _crew = 'crew_abc123';
const _ride = 'crd_0123456789abcdef';
const _ask = 'pp_0123456789abcdef';
const _yes = 'pp_fedcba9876543210';
String get _p => '/crews/$_crew/rides/$_ride';

Map<String, Object?> _person(String id, String name, {String area = 'Kondapur area', bool spare = true}) => {
      'userId': id,
      'name': name,
      'level': 3,
      'levelName': 'Pack rider',
      'bike': 'Himalayan 411',
      'bikeType': 'adventure',
      'km': 6313,
      'ridesTogether': 4,
      'mutualFriends': 2,
      'pickupArea': area,
      'helmet': spare ? 'spare' : 'own',
      'gear': ['jacket', 'gloves', 'shoes'],
      'note': 'Small backpack only. I ride steady and stop every hour.',
    };

/// The bike rider's view: a pillion asked for my seat.
Map<String, Object?> _riderView() => {
      'ok': true,
      'pillionSeats': true,
      'counts': {'on': true, 'riders': 6, 'seatsFree': 2, 'riding': 1, 'looking': 1, 'peopleMax': 16, 'people': 7, 'bikesMax': 12},
      'me': {
        'userId': 'u_kiran',
        'mode': 'offer',
        'inRide': true,
        'adult': true,
        'offer': {'helmet': 'spare', 'gear': ['jacket'], 'pickupArea': 'Kondapur area', 'who': 'ride'},
        'pairs': [
          {
            'pairId': _ask,
            'status': 'ASKED',
            'from': 'pillion_ask',
            'helmet': 'spare',
            'note': 'First time as a pillion on a ghat road. I will be at the pickup 10 min early.',
            'rider': {'userId': 'u_kiran', 'name': 'Kiran'},
            'pillion': {'userId': 'u_divya', 'name': 'Divya'},
            'ticks': {'adult': true, 'medical': true, 'contact': true, 'gear': true},
            'pickupArea': 'Kondapur area',
          }
        ],
        'buddyAsks': [],
      },
      'free': [],
      'looking': [_person('u_sai', 'Sai', area: 'Miyapur')],
      'buddies': [],
      'kudosTags': [
        {'id': 'steady', 'text': 'Steady rider'}
      ],
    };

/// A pillion's view: no seat yet, free seats to ask for.
Map<String, Object?> _pillionView() => {
      'ok': true,
      'pillionSeats': true,
      'counts': {'on': true, 'riders': 6, 'seatsFree': 2, 'riding': 1, 'looking': 0, 'peopleMax': 16, 'people': 7, 'bikesMax': 12},
      'me': {'userId': 'u_divya', 'mode': 'pillion', 'inRide': false, 'adult': false, 'pairs': [], 'buddyAsks': []},
      'free': [_person('u_kiran', 'Kiran'), _person('u_vikram', 'Vikram', area: 'Lingampally area', spare: false)],
      'looking': [],
      'buddies': [],
      'kudosTags': [],
    };

Map<String, Object?> _hostView() => {
      'ok': true,
      'counts': {'on': true, 'riders': 8, 'seatsFree': 2, 'riding': 1, 'looking': 1, 'peopleMax': 16, 'people': 11, 'bikesMax': 12},
      'pairs': [
        {
          'pairId': _yes,
          'status': 'YES',
          'from': 'pillion_ask',
          'helmet': 'spare',
          'rider': {'userId': 'u_kiran', 'name': 'Kiran'},
          'pillion': {'userId': 'u_divya', 'name': 'Divya'},
          'ticks': {'adult': true, 'medical': true, 'contact': true, 'gear': true},
          'pickupArea': 'Kondapur area',
          'pickupPoint': {'name': 'Kondapur metro, pillar 1102'},
          'pickupTime': '5:00 am',
          'late': {'line': 'late5'},
        }
      ],
      'freeSeats': [
        {'userId': 'u_vikram', 'name': 'Vikram'}
      ],
      'looking': [
        {'userId': 'u_sai', 'name': 'Sai', 'pickupArea': 'Miyapur'}
      ],
      'pillionsNoSeat': [
        {'userId': 'u_sai', 'name': 'Sai'}
      ],
      'buddies': [
        {'status': 'YES', 'beginner': {'name': 'Sai'}, 'buddy': {'name': 'Meena'}}
      ],
      'checkin': {
        'here': ['u_kiran'],
        'people': 11,
        'open': true
      },
    };

Future<FakeRcApi> _pump(WidgetTester tester, Widget Function() screen, {Map<String, Object?> answers = const {}, AppLayout layout = AppLayout.bold, double scale = 1, bool dark = false}) async {
  SharedPreferences.setMockInitialValues({});
  AppTheme.use(dark ? AppPalette.dark : AppPalette.light);
  addTearDown(() => AppTheme.use(AppPalette.light));
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  final api = FakeRcApi(answers: {
    'GET /me/ride-buddy': {'ok': true, 'optIn': false, 'canOffer': true},
    ...answers,
  });
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, 'communityRides': true, FeatureFlagsService.clubRidesV2Flag: true, 'pillionSeatsV2': true, 'communityRidesV2': true}, 'updatedAt': 1}, persist: false);
  FeatureFlagsService.instance = ff;
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(dark ? AppPalette.dark : AppPalette.light),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: screen(),
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return api;
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 40);
  await tester.pump();
}

void main() {
  final layouts = {'Bold': AppLayout.bold, 'Calm': AppLayout.calm};
  for (final l in layouts.entries) {
    for (final scale in [1.3, 2.0]) {
      for (final dark in [false, true]) {
        testWidgets('${l.key} x$scale ${dark ? 'dark' : 'light'}: seats screen, host Pillions and ride settings fit 360 dp', (tester) async {
          await _pump(tester, () => const PillionSeatsScreen(crewId: _crew, rideId: _ride, rideTitle: 'Ananthagiri Hills sunrise loop'), answers: {'GET $_p/seats': _riderView()}, layout: l.value, scale: scale, dark: dark);
          expect(find.byKey(const Key('ps_line')), findsOneWidget);
          expect(find.text('6 riders · 2 pillion seats free'), findsOneWidget);
          await _scrollTo(tester, find.byKey(const Key('ps_yes_$_ask')));
          expect(tester.takeException(), isNull);

          await _pump(tester, () => const HostPillionsScreen(crewId: _crew, rideId: _ride, rideTitle: 'Ananthagiri Hills sunrise loop'), answers: {'GET $_p/pillions': _hostView()}, layout: l.value, scale: scale, dark: dark);
          await _scrollTo(tester, find.byKey(const Key('ps_host_pair_$_yes')));
          await _scrollTo(tester, find.byKey(const Key('ps_host_remove_$_yes')));
          expect(tester.takeException(), isNull);

          await _pump(tester, () => const CrewRideSettingsScreen(crewId: _crew, crewName: 'Ghat Road Gang'), answers: {'GET /crews/$_crew/ride-settings': {'ok': true, 'hostedBy': 'managers', 'pillionSeats': true, 'kind': 'crew'}}, layout: l.value, scale: scale, dark: dark);
          await _scrollTo(tester, find.byKey(const Key('crs_host_members_checked')));
          await _scrollTo(tester, find.byKey(const Key('crs_pillions')));
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('the bike rider says yes: POST decide with the pair id', (tester) async {
    final api = await _pump(tester, () => const PillionSeatsScreen(crewId: _crew, rideId: _ride), answers: {'GET $_p/seats': _riderView()});
    expect(find.text('Divya asks for your pillion seat'), findsOneWidget);
    for (final b in ['18+', 'Medical ID', 'Emergency contact', 'Gear ticked']) {
      expect(find.text(b), findsOneWidget);
    }
    await _scrollTo(tester, find.byKey(const Key('ps_yes_$_ask')));
    await tester.tap(find.byKey(const Key('ps_yes_$_ask')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls.where((c) => c.startsWith('POST $_p/seats/decide')).single, allOf(contains(_ask), contains('yes: true')));
  });

  testWidgets('a rider with a free seat sees riders looking and can offer the seat', (tester) async {
    final api = await _pump(tester, () => const PillionSeatsScreen(crewId: _crew, rideId: _ride), answers: {'GET $_p/seats': _riderView()});
    await _scrollTo(tester, find.byKey(const Key('ps_act_u_sai')));
    await tester.tap(find.byKey(const Key('ps_act_u_sai')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls.any((c) => c.startsWith('POST $_p/seats/offer/u_sai')), isTrue);
  });

  testWidgets('a pillion asks for a free seat: 18+ is required, then POST ask with the ticks', (tester) async {
    final api = await _pump(tester, () => const PillionSeatsScreen(crewId: _crew, rideId: _ride), answers: {'GET $_p/seats': _pillionView()});
    expect(find.text('2 free seats you can ask for. Friends and riders you know first.'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('ps_act_u_kiran')));
    await tester.tap(find.byKey(const Key('ps_act_u_kiran')));
    await tester.pumpAndSettle();
    expect(find.text('Ask Kiran for the seat'), findsOneWidget);
    final send = find.byKey(const Key('ps_ask_send'));
    final sheet = find.descendant(of: find.byType(AskSeatSheet), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(send, 200, scrollable: sheet, maxScrolls: 30);
    expect(tester.widget<DsButton>(send).onPressed, isNull, reason: '18+ not ticked yet');
    await tester.scrollUntilVisible(find.byKey(const Key('ps_ask_adult')), -200, scrollable: sheet, maxScrolls: 30);
    await tester.tap(find.descendant(of: find.byKey(const Key('ps_ask_adult')), matching: find.byType(Switch)));
    await tester.pump();
    await tester.scrollUntilVisible(send, 200, scrollable: sheet, maxScrolls: 30);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('POST $_p/seats/u_kiran/ask')).single, contains('adult: true'));
  });

  testWidgets('host: split a pair asks first, then POST remove', (tester) async {
    final api = await _pump(tester, () => const HostPillionsScreen(crewId: _crew, rideId: _ride), answers: {'GET $_p/pillions': _hostView()});
    expect(find.text('Kiran + Divya'), findsOneWidget);
    expect(find.textContaining('Kondapur metro, pillar 1102'), findsOneWidget);
    expect(find.text('Divya: 5 min late'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('ps_host_remove_$_yes')));
    await tester.tap(find.byKey(const Key('ps_host_remove_$_yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Split the pair').last);
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('POST $_p/seats/remove')).single, contains(_yes));
  });

  testWidgets('ride settings: picking "Any member, an admin checks first" saves it', (tester) async {
    final api = await _pump(tester, () => const CrewRideSettingsScreen(crewId: _crew), answers: {'GET /crews/$_crew/ride-settings': {'ok': true, 'hostedBy': 'managers', 'pillionSeats': true, 'kind': 'crew'}});
    await tester.tap(find.byKey(const Key('crs_host_members_checked')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls.where((c) => c.startsWith('PUT /crews/$_crew/ride-settings')).single, contains('members_checked'));
  });

  testWidgets('TalkBack: the seat line and seat cards have labels; buttons are 48 dp', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, () => const PillionSeatsScreen(crewId: _crew, rideId: _ride), answers: {'GET $_p/seats': _pillionView()});
    expect(find.bySemanticsLabel(RegExp('^6 riders · 2 pillion seats free')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Kiran\\. Pack rider')), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('ps_act_u_kiran')));
    expect(tester.getSize(find.byKey(const Key('ps_act_u_kiran'))).height, greaterThanOrEqualTo(48));
    handle.dispose();
  });
}
