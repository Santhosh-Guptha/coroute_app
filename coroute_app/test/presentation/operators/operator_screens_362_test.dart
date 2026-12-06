// v3.62 operator trips: the rider trip page, the business page and Operator mode / the trip lead view, in Bold and
// Calm, light and dark, 360 dp at text x1.3 and x2.0. Checks: the arrangements line is plain text (nothing tappable
// above it), no exact meet point before the seat is confirmed, the emergency contact is offered only for an open SOS.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart' show AppLayout;
import 'package:coroute_app/domain/operators/operator_models.dart';
import 'package:coroute_app/presentation/operators/operator_lead_screen.dart';
import 'package:coroute_app/presentation/operators/operator_mode_screen.dart';
import 'package:coroute_app/presentation/operators/operator_page_screen.dart';
import 'package:coroute_app/presentation/operators/operator_trip_page.dart';

import '../../helpers/new_screens_off.dart';

const _trip = 'ot_0123456789abcdef';
const _op = 'op_abc12345';
const _dep = 'or_0000000000000001';
int _in(int days) => DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch;

class _FakeApi extends ApiClient {
  _FakeApi(this.answers);
  final Map<String, Object?> answers;
  final List<String> calls = [];
  final Map<String, Object?> bodies = {};
  @override
  bool get hasToken => true;
  Future<dynamic> _a(String m, String path, [Object? body]) async {
    calls.add('$m $path');
    bodies['$m $path'] = body;
    final key = '$m ${path.split('?').first}';
    if (answers.containsKey(key)) {
      final a = answers[key];
      if (a is ApiException) throw a;
      return a;
    }
    if (m == 'GET') throw const ApiException(404, 'Not found');
    return {'ok': true};
  }

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) => _a('GET', path);
  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) => _a('POST', path, body);
  @override
  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) => _a('PUT', path, body);
  @override
  Future<dynamic> delete(String path) => _a('DELETE', path);
  @override
  Future<dynamic> patch(String path, Object? body) => _a('PATCH', path, body);
}

Map<String, Object?> _tripPage({String? status, String? meetPoint, Map<String, Object?> me = const {}}) => {
      'trip': {
        'tripId': _trip,
        'title': 'Hampi heritage loop',
        'summary': 'Three days to Hampi and back with regroups.',
        'days': 3,
        'startArea': 'Hyderabad',
        'destinationName': 'Hampi',
        'meetArea': 'Gachibowli area',
        'meetTime': '05:30',
        'itinerary': [
          {
            'title': 'Day 1',
            'items': [
              {'time': '05:30', 'text': 'Meet and briefing'},
              {'time': '14:00', 'text': 'Reach Hampi'},
            ],
          },
        ],
        'arranged': ['Trip lead, backup lead and sweeper', '2 nights stay, twin sharing'],
        'notArranged': ['Fuel for your bike'],
        'roadCosts': [
          {'kind': 'fuel', 'label': 'Fuel for your bike', 'amount': 2100},
        ],
        'conditions': {'minLevel': 2, 'minCc': 350, 'gear': true, 'papers': true, 'operatorBikes': true},
        'faq': [
          {'q': 'Can I bring a pillion?', 'a': 'Yes when pillion seats are on.'},
        ],
        'safety': {
          'regroups': [
            {'name': 'Kurnool', 'km': 215},
          ],
          'weatherNote': 'If heavy rain is forecast we decide by Thursday 8 pm.',
        },
        'supportVan': {'on': true},
        'pillion': true,
      },
      'operator': {'operatorId': _op, 'name': 'Ridgeway Moto Trails', 'initials': 'RM', 'typeLabel': 'Tour operator', 'city': 'Hyderabad', 'verified': true},
      'public': true,
      'departures': [
        {'rideId': _dep, 'startsAt': _in(10), 'status': 'SCHEDULED', 'seats': 15, 'seatsLeft': 6, 'pillionSeats': 2, 'pillionLeft': 2, 'window': 'OPEN'},
        {'rideId': 'or_0000000000000002', 'startsAt': _in(17), 'status': 'SCHEDULED', 'seats': 15, 'seatsLeft': 9, 'window': 'OPEN'},
      ],
      'selected': _dep,
      'crew': {
        'lead': {'userId': 'u1', 'name': 'Imran', 'levelName': 'Road captain'},
        'backupLead': {'userId': 'u2', 'name': 'Meera', 'levelName': 'Tour master'},
        'sweeper': {'userId': 'u3', 'name': 'Sweeper', 'hidden': true},
        'support': {'van': true, 'carriesBags': true, 'note': '', 'mechanic': null},
      },
      'me': {'rideId': _dep, 'status': status, 'window': 'OPEN', 'meetPoint': meetPoint, ...me},
      'going': {
        'count': 3,
        'names': ['Asha', 'Ravi', 'Kiran'],
      },
      'privacyLine': 'Staff see your short name, level, verified km, bike and these ticks.',
    };

Map<String, Object?> _business() => {
      'operator': {'operatorId': _op, 'name': 'Ridgeway Moto Trails', 'initials': 'RM', 'typeLabel': 'Tour operator', 'city': 'Hyderabad', 'verified': true, 'about': 'Small-group tours.'},
      'own': false,
      'verification': 'VERIFIED',
      'facts': {
        'tripsRun': 12,
        'ridersHosted': 140,
        'kudos': 40,
        'followers': 90,
        'tags': [
          {'id': 'clear_briefings', 'label': 'Clear briefings', 'count': 9},
        ],
        'process': [
          {'key': 'leadSweeper', 'label': 'Lead and sweeper on every trip', 'source': 'From the riding roles in each live ride', 'have': 12, 'of': 12},
          {'key': 'briefing', 'label': 'Briefing done before roll-out', 'source': 'The lead marks it in the app', 'have': 11, 'of': 12},
        ],
      },
      'upcoming': [
        {
          'tripId': _trip,
          'rideId': _dep,
          'title': 'Hampi heritage loop',
          'startsAt': _in(10),
          'days': 3,
          'seats': 15,
          'seatsLeft': 6,
          'lead': {'userId': 'u1', 'name': 'Imran'},
        },
      ],
      'leads': [
        {'name': 'Imran', 'role': 'Trip lead'},
      ],
      'me': {'following': false},
    };

Map<String, Object?> _ops({bool sos = true}) => {
      'rides': [
        {
          'rideId': _dep,
          'title': 'Hampi heritage loop',
          'riders': 12,
          'lead': {'userId': 'u1', 'name': 'Imran'},
          'backupLead': {'userId': 'u2', 'name': 'Meera'},
          'alerts': [
            if (sos) {'alertId': 'al_1', 'alertType': 'SOS', 'sos': true, 'startedAt': _in(0), 'rider': 'Asha'},
          ],
          'sos': sos,
          'marks': [
            {'role': 'LEAD'},
          ],
          'briefingDone': true,
          'checkedIn': 11,
          'contactsAvailable': true,
        },
      ],
      'sos': sos,
    };

const Map<String, bool> _flags = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
  'operators': true,
  FeatureFlagsService.operatorsV2Flag: true,
  'tripPlanner': false,
};

Future<_FakeApi> _pump(WidgetTester tester, Widget home, Map<String, Object?> answers, {AppLayout layout = AppLayout.bold, double scale = 1, bool dark = false}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => AppTheme.use(AppPalette.light));
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  final api = _FakeApi(answers);
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ..._flags}, 'updatedAt': 1}, persist: false);
  FeatureFlagsService.instance = ff;
  addTearDown(() => FeatureFlagsService.instance = null);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: home,
    ),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return api;
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
    final s = find.byType(Scrollable).evaluate().map((e) => (e as StatefulElement).state as ScrollableState).where((s) => s.position.axis == Axis.vertical).toList();
    if (s.isEmpty) break;
    final pos = s.first.position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }
}

/// No tappable widget (InkWell, GestureDetector, button) above [f].
void _notTappable(WidgetTester tester, Finder f) {
  for (final type in [InkWell, GestureDetector, TextButton, ElevatedButton, OutlinedButton]) {
    expect(find.ancestor(of: f, matching: find.byType(type)), findsNothing, reason: '$type above the arrangements line');
  }
}

void main() {
  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    for (final scale in [1.3, 2.0]) {
      for (final dark in [false, true]) {
        testWidgets('trip page ${layout.name} x$scale ${dark ? 'dark' : 'light'}: states, plain arrangements line, no meet point before IN', (tester) async {
          await _pump(tester, const OperatorTripPage(tripId: _trip), {'GET /operator-trips/$_trip': _tripPage()}, layout: layout, scale: scale, dark: dark);
          expect(tester.takeException(), isNull);
          expect(find.text('Hampi heritage loop'), findsWidgets);
          expect(find.byKey(const Key('op_state_open')), findsOneWidget);
          expect(find.byKey(const Key('op_ask')), findsOneWidget);
          expect(find.byKey(const Key('op_meet_point')), findsNothing);
          expect(find.textContaining('Gachibowli area'), findsWidgets);
          final line = find.byKey(const Key('op_arrangements_line'));
          await _scrollTo(tester, line);
          expect(line, findsOneWidget);
          expect(find.text(OperatorWords.arrangementsLine), findsOneWidget);
          _notTappable(tester, line);
          await _scrollTo(tester, find.byKey(const Key('op_report')));
          expect(find.byKey(const Key('op_report')), findsOneWidget);
          expect(find.textContaining('Imran'), findsWidgets);
          expect(find.textContaining(RegExp(r'\b(price|fee|pay|payment|book now)\b', caseSensitive: false)), findsNothing);
        });
      }
    }
  }

  testWidgets('trip page: a confirmed seat shows the exact meet point and Move / Leave', (tester) async {
    await _pump(tester, const OperatorTripPage(tripId: _trip), {'GET /operator-trips/$_trip': _tripPage(status: 'IN', meetPoint: 'Fuel station gate, Gachibowli')});
    expect(find.byKey(const Key('op_state_confirmed')), findsOneWidget);
    expect(find.byKey(const Key('op_meet_point')), findsOneWidget);
    expect(find.text('Fuel station gate, Gachibowli'), findsOneWidget);
    expect(find.byKey(const Key('op_move')), findsOneWidget);
    expect(find.byKey(const Key('op_leave')), findsOneWidget);
  });

  testWidgets('trip page: Request a seat sheet sends the ticks, pillion only with pillion seats', (tester) async {
    final api = await _pump(tester, const OperatorTripPage(tripId: _trip), {'GET /operator-trips/$_trip': _tripPage(), 'POST /operator-trips/$_trip/departures/$_dep/ask': {'status': 'ASKED'}});
    await tester.tap(find.byKey(const Key('op_ask')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('op_ask_pillion')), findsOneWidget);
    expect(find.byKey(const Key('op_ask_operator_bike')), findsOneWidget);
    final send = find.byKey(const Key('op_ask_send'));
    Finder sw(String k) => find.descendant(of: find.byKey(Key(k)), matching: find.byType(Switch));
    await tester.ensureVisible(sw('op_ask_gear'));
    await tester.tap(sw('op_ask_gear'));
    await tester.pump();
    await tester.ensureVisible(sw('op_ask_papers'));
    await tester.tap(sw('op_ask_papers'));
    await tester.pump();
    await tester.ensureVisible(send);
    await tester.tap(send);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(api.calls, contains('POST /operator-trips/$_trip/departures/$_dep/ask'));
  });

  // v3.62 pillion consent: pick a friend (never a typed username); the friend says yes before the operator confirms.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openAskWithPillion(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('op_ask')));
    await settle(tester);
    final sw = find.descendant(of: find.byKey(const Key('op_ask_pillion')), matching: find.byType(Switch));
    await tester.ensureVisible(sw);
    await tester.tap(sw);
    await tester.pump();
  }

  testWidgets('pillion consent: the sheet picks a friend (no username field), sends their id, then waits for their yes', (tester) async {
    final api = await _pump(tester, const OperatorTripPage(tripId: _trip), {
      'GET /operator-trips/$_trip': _tripPage(me: {
        'pillionFriends': [
          {'userId': 'u_bala_000001', 'name': 'Bala'},
          {'userId': 'u_chitra_0001', 'name': 'Chitra'},
        ],
      }),
      'POST /operator-trips/$_trip/departures/$_dep/ask': {'status': 'ASKED'},
    });
    await openAskWithPillion(tester);
    expect(find.byKey(const Key('op_ask_pillion_name')), findsNothing, reason: 'no username field any more');
    Finder sw(String k) => find.descendant(of: find.byKey(Key(k)), matching: find.byType(Switch));
    for (final k in ['op_ask_gear', 'op_ask_papers']) {
      await tester.ensureVisible(sw(k));
      await tester.tap(sw(k));
      await tester.pump();
    }
    final send = find.byKey(const Key('op_ask_send'));
    await tester.ensureVisible(send);
    // The send button stays off until a friend is picked.
    await tester.tap(send);
    await settle(tester);
    expect(api.calls, isNot(contains('POST /operator-trips/$_trip/departures/$_dep/ask')), reason: 'no friend picked yet');
    final chip = find.byKey(const Key('op_ask_friend_u_bala_000001'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pump();
    expect(find.textContaining('Bala gets an ask'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('op_ask_pillion_area')), 'Yelahanka');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await settle(tester);
    expect(api.calls, contains('POST /operator-trips/$_trip/departures/$_dep/ask'));
    final body = api.bodies['POST /operator-trips/$_trip/departures/$_dep/ask'] as Map;
    expect(body['pillionUserId'], 'u_bala_000001');
    expect(body['pillionArea'], 'Yelahanka');
    expect(body.containsKey('pillionUsername'), isFalse);
  });

  testWidgets('pillion consent: no friends -> a plain line, nothing to type', (tester) async {
    await _pump(tester, const OperatorTripPage(tripId: _trip), {'GET /operator-trips/$_trip': _tripPage()});
    await openAskWithPillion(tester);
    expect(find.byKey(const Key('op_ask_pillion_none')), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('op_ask_friend_')), findsNothing);
  });

  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    for (final scale in [1.3, 2.0]) {
      testWidgets('pillion consent ${layout.name} x$scale: rider sees "Waiting for Bala to say yes"; the friend sees the ask card', (tester) async {
        await _pump(tester, const OperatorTripPage(tripId: _trip), {
          'GET /operator-trips/$_trip': _tripPage(status: 'ASKED', me: {
            'pillion': {'name': 'Bala', 'answer': 'ASKED', 'area': 'Yelahanka', 'spot': ''},
          }),
        }, layout: layout, scale: scale, dark: scale == 2.0);
        expect(tester.takeException(), isNull);
        expect(find.text('Waiting for Bala to say yes'), findsOneWidget);
        expect(find.byKey(const Key('op_meet_point')), findsNothing);
        await _pump(tester, OperatorTripPage(key: UniqueKey(), tripId: _trip), {
          'GET /operator-trips/$_trip': _tripPage(meetPoint: 'Fuel station gate, Gachibowli', me: {
            'pillionInvite': {'name': 'Asha', 'answer': 'ASKED', 'seat': 'ASKED', 'area': 'Yelahanka', 'spot': 'Yelahanka bus stand gate'},
          }),
        }, layout: layout, scale: scale);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('op_pillion_invite')), findsOneWidget);
        expect(find.text('Asha asks you to ride pillion'), findsOneWidget);
        expect(find.textContaining('Pickup area: Yelahanka'), findsOneWidget);
        expect(find.text('Yelahanka bus stand gate'), findsNothing, reason: 'exact spot only after yes');
        expect(find.text('Fuel station gate, Gachibowli'), findsNothing, reason: 'meet point only after yes and a confirmed seat');
        expect(find.byKey(const Key('op_pillion_yes')), findsOneWidget);
        expect(find.byKey(const Key('op_pillion_no')), findsOneWidget);
        expect(tester.getSize(find.byKey(const Key('op_pillion_yes'))).height, greaterThanOrEqualTo(48));
        expect(find.bySemanticsLabel(RegExp('Asha asks you to ride pillion')), findsWidgets);
      });
    }
  }

  testWidgets('pillion consent: Say yes posts yes; Not this time asks first and posts no', (tester) async {
    final page = _tripPage(me: {
      'pillionInvite': {'name': 'Asha', 'answer': 'ASKED', 'seat': 'ASKED', 'area': 'Yelahanka'},
    });
    final api = await _pump(tester, const OperatorTripPage(tripId: _trip), {
      'GET /operator-trips/$_trip': page,
      'POST /operator-trips/$_trip/departures/$_dep/pillion': {'answer': 'YES', 'status': 'ASKED'},
    });
    await tester.ensureVisible(find.byKey(const Key('op_pillion_yes')));
    await tester.tap(find.byKey(const Key('op_pillion_yes')));
    await settle(tester);
    expect(api.bodies['POST /operator-trips/$_trip/departures/$_dep/pillion'], {'yes': true});
    api.bodies.clear();
    await tester.ensureVisible(find.byKey(const Key('op_pillion_no')));
    await tester.tap(find.byKey(const Key('op_pillion_no')));
    await settle(tester);
    expect(api.bodies, isEmpty, reason: 'asks before saying no');
    await tester.tap(find.widgetWithText(FilledButton, 'Not this time'));
    await settle(tester);
    expect(api.bodies['POST /operator-trips/$_trip/departures/$_dep/pillion'], {'yes': false});
  });

  testWidgets('pillion consent: after yes and a confirmed seat the pair sees the pickup spot and the meet point; no own seat ask', (tester) async {
    await _pump(tester, const OperatorTripPage(tripId: _trip), {
      'GET /operator-trips/$_trip': _tripPage(meetPoint: 'Fuel station gate, Gachibowli', me: {
        'pillionInvite': {'name': 'Asha', 'answer': 'YES', 'seat': 'IN', 'area': 'Yelahanka', 'spot': 'Yelahanka bus stand gate'},
      }),
    });
    expect(find.text('You ride pillion with Asha'), findsOneWidget);
    expect(find.byKey(const Key('op_pillion_spot')), findsOneWidget);
    expect(find.byKey(const Key('op_meet_point')), findsOneWidget);
    expect(find.byKey(const Key('op_ask')), findsNothing);
    expect(find.byKey(const Key('op_pillion_withdraw')), findsOneWidget);
  });

  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    testWidgets('business page ${layout.name}: badge, follow, facts without SOS counts, upcoming with the lead', (tester) async {
      final api = await _pump(tester, const OperatorPageScreen(operatorId: _op), {'GET /operator-pages/$_op': _business()}, layout: layout, scale: 1.3);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('op_follow')), findsOneWidget);
      expect(find.byKey(const Key('op_page_counts')), findsOneWidget);
      await _scrollTo(tester, find.text('Lead and sweeper on every trip'));
      expect(find.text('Lead and sweeper on every trip'), findsOneWidget);
      expect(find.textContaining(OperatorWords.noSosCounts), findsOneWidget);
      await _scrollTo(tester, find.byKey(const Key('op_upcoming_$_trip')));
      expect(find.textContaining('Lead: Imran'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d+ SOS|incidents? \d', caseSensitive: false)), findsNothing);
      await _scrollTo(tester, find.byKey(const Key('op_page_report')));
      await tester.tap(find.byKey(const Key('op_page_report')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('op_report_FAKE')), findsOneWidget);
      expect(find.byKey(const Key('op_report_POSING')), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('POST')), isEmpty);
    });
  }

  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    testWidgets('Operator mode ${layout.name}: today, live SOS (contacts only for an open SOS), my trips', (tester) async {
      await _pump(
        tester,
        const OperatorModeScreen(),
        {
          'GET /operator/me/mode': {
            'operators': [
              {'operatorId': _op, 'name': 'Ridgeway Moto Trails', 'role': 'TRIP_LEAD', 'roleLabel': 'Trip lead', 'verified': true, 'status': 'APPROVED'},
            ],
          },
          'GET /operator/$_op/dashboard': {
            'today': [],
            'live': [
              {'rideId': _dep, 'title': 'Hampi heritage loop', 'sos': true},
            ],
            'requests': {'asking': 2, 'moves': 0},
            'attention': [
              {'kind': 'SOS', 'text': 'SOS on Hampi heritage loop'},
            ],
            'roleLabel': 'Trip lead',
          },
          'GET /operator/$_op/requests': {'departures': []},
          'GET /operator/$_op/ops': _ops(),
          'GET /operator/$_op/lead': {
            'trips': [
              {'rideId': _dep, 'tripId': _trip, 'title': 'Hampi heritage loop', 'startsAt': _in(0), 'status': 'LIVE', 'myRole': 'LEAD', 'riders': 12, 'backupLead': {'userId': 'u2', 'name': 'Meera'}},
            ],
          },
        },
        layout: layout,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('opm_sos_banner')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('opm_tab_live')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('opm_tab_live')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('opm_alert_al_1')), findsOneWidget);
      expect(find.byKey(const Key('opm_sos_view_al_1')), findsOneWidget);
      expect(find.textContaining(RegExp(r'km/?h|speed', caseSensitive: false)), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('opm_tab_mine')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('opm_tab_mine')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('opm_trip_$_dep')), findsOneWidget);
    });
  }

  testWidgets('trip lead view: Medical ID count only, check-in, hand-over, no emergency contact without an open SOS', (tester) async {
    final trip = OperatorLeadTrip.listOf({
      'trips': [
        {'rideId': _dep, 'tripId': _trip, 'title': 'Hampi heritage loop', 'startsAt': _in(0), 'status': 'LIVE', 'myRole': 'LEAD', 'riders': 2, 'backupLead': {'userId': 'u2', 'name': 'Meera'}},
      ],
    }).single;
    await _pump(
      tester,
      OperatorLeadScreen(operatorId: _op, trip: trip),
      {
        'GET /operator/$_op/lead': {
          'trips': [
            {'rideId': _dep, 'tripId': _trip, 'title': 'Hampi heritage loop', 'startsAt': _in(0), 'status': 'LIVE', 'myRole': 'LEAD', 'riders': 2, 'backupLead': {'userId': 'u2', 'name': 'Meera'}},
          ],
        },
        'GET /operator/$_op/departures/$_dep/roster': {
          'riders': [
            {'userId': 'u1', 'name': 'Imran', 'role': 'LEAD', 'staff': true, 'checkin': 'here'},
            {'userId': 'u9', 'name': 'Asha', 'role': '', 'staff': false, 'checkin': ''},
          ],
          'here': 1,
          'notYet': 1,
          'pillions': 0,
          'medical': {'have': 1, 'of': 2, 'line': 'Optional. You see the count; what is in it only during an open SOS (logged).'},
        },
        'GET /operator/$_op/departures/$_dep/kit': {
          'items': [
            {'id': '0', 'label': 'First aid kit', 'done': false},
          ],
        },
        'GET /operator/$_op/ops': _ops(sos: false),
      },
      layout: AppLayout.calm,
      scale: 2.0,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('opl_checkin_counts')), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('opl_medical_count')));
    expect(find.text('1 of 2 riders have a Medical ID'), findsOneWidget);
    expect(find.byKey(const Key('opl_sos')), findsNothing);
    expect(find.byKey(const Key('opl_sos_view_al_1')), findsNothing);
    await _scrollTo(tester, find.byKey(const Key('opl_handover')));
    expect(find.byKey(const Key('opl_handover')), findsOneWidget);
  });
}
