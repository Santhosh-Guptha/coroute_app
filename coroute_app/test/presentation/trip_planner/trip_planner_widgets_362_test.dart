// v3.62 end-to-end trip planner screens (canvases TripPlanner_{Bold,Calm}{,_Dark}): the rider's itinerary (days,
// stops, exact stay hidden until in, carry list ticks, join for some days), the host's planner (days overview, add a
// day, save, review and publish, carry list, riders, more) and the day editor (add a stop, daylight line), in Bold and
// Calm, light and dark, at 360 dp with text x1.3 and x2.0 (no overflow).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart' show AppLayout;
import 'package:coroute_app/domain/trip_planner/trip_planner_models.dart';
import 'package:coroute_app/presentation/trip_planner/planner/day_editor_screen.dart';
import 'package:coroute_app/presentation/trip_planner/planner/itinerary_view.dart';
import 'package:coroute_app/presentation/trip_planner/planner/multi_day_planner_screen.dart';
import 'package:coroute_app/presentation/trip_planner/planner/planner_widgets.dart';

import '../../helpers/new_screens_off.dart';

const _crew = 'crew_aa11';
const _ride = 'crd_0123456789abcdef';
const _owner = PlannerOwner(PlannerOwnerKind.club, _crew, _ride);
const _path = '/planner/club/$_crew/$_ride';

Map<String, Object?> _itinerary({bool exact = false}) => {
      'startDate': '2027-01-15',
      'days': [
        {
          'n': 1,
          'kind': 'RIDE',
          'title': 'Vizag to Araku',
          'start': {'name': 'Vizag beach road', 'at': '06:00', 'point': {'lat': 17.71, 'lng': 83.31}},
          'stops': [
            {'id': 'a1', 'kind': 'FUEL', 'name': 'Fuel at Tagarapuvalasa', 'at': '06:45', 'waitMin': 10, 'km': 30},
            {'id': 'a2', 'kind': 'FOOD', 'name': 'Breakfast at the ghat foot', 'at': '08:00', 'waitMin': 40, 'km': 70},
            {'id': 'a3', 'kind': 'REGROUP', 'name': 'Regroup at the viewpoint', 'at': '10:00', 'waitMin': 15, 'km': 105},
            {'id': 'a4', 'kind': 'STAY', 'name': 'Araku stay', 'at': '12:30', 'km': 120},
          ],
          'stay': {
            'area': 'Araku town',
            if (exact) 'name': 'Hill view lodge',
            if (exact) 'point': {'lat': 18.33, 'lng': 82.87},
            if (!exact) 'exactHidden': true,
            'checkIn': '13:00',
          },
          'planB': {'on': false, 'decideBy': '20:00', 'note': 'Via Paderu if it rains', 'stops': []},
        },
        {'n': 2, 'kind': 'REST', 'title': 'Rest day', 'stay': {'area': 'Araku town'}},
        {
          'n': 3,
          'kind': 'RIDE',
          'title': 'Back home',
          'start': {'name': 'Araku town', 'at': '07:00'},
          'stops': [
            {'id': 'c1', 'kind': 'SIGHT', 'name': 'Borra caves', 'at': '08:30', 'waitMin': 60, 'km': 35},
          ],
        },
      ],
    };

List<Map<String, Object?>> _carry() => [
      {'id': 'helmet', 'text': 'Full-face helmet (ISI)', 'required': true, 'category': 'gear'},
      {'id': 'licence', 'text': 'Licence', 'required': true, 'category': 'docs'},
      {'id': 'meds', 'text': 'Your own medicines', 'required': true, 'category': 'medical'},
      {'id': 'lube', 'text': 'Chain lube', 'category': 'tools'},
      {'id': 'rainsuit', 'text': 'Rain suit and boot covers', 'required': true, 'category': 'rain'},
    ];

Map<String, Object?> _riderView() => {
      'planner': {
        'ownerKind': 'club',
        'ownerId': _crew,
        'rideId': _ride,
        'title': 'Araku valley, 3 days',
        'itinerary': _itinerary(),
        'published': true,
        'rev': 4,
        'publishedRev': 4,
        'changes': [
          {'kind': 'stop_removed', 'day': 1, 'text': 'Day 1: Old viewpoint removed'},
        ],
        'changeNote': 'Landslide near the old viewpoint',
        'carry': _carry(),
        'luggage': {'saddleL': 40, 'tankL': 10, 'backpack': 'small', 'pillionBag': true, 'note': ''},
        'someDays': true,
        'me': {
          'role': 'rider',
          'inRide': true,
          'canEdit': false,
          'checks': {'helmet': true},
          'ready': {'requiredDone': 1, 'requiredTotal': 4, 'suggestedDone': 0, 'suggestedTotal': 1, 'requiredOpen': ['Licence']},
          'seenRev': 3,
        },
        'servedAt': 1,
      },
    };

Map<String, Object?> _hostView({bool empty = false, bool published = true}) => {
      'planner': {
        'ownerKind': 'club',
        'ownerId': _crew,
        'rideId': _ride,
        'title': 'Araku valley, 3 days',
        'itinerary': empty ? null : _itinerary(exact: true),
        'published': published,
        'rev': 4,
        'publishedRev': published ? 4 : 0,
        'draftChanged': false,
        'pendingChanges': [
          {'kind': 'day_added', 'day': 4, 'text': 'Day added: Day 4'},
        ],
        'carry': empty ? [] : _carry(),
        'luggage': {'saddleL': 40, 'tankL': 10, 'backpack': 'small', 'pillionBag': true, 'note': ''},
        'someDays': false,
        'me': {'role': 'host', 'inRide': true, 'canEdit': true, 'canPlanB': true},
        'riders': [
          {
            'userId': 'u_1',
            'name': 'Meera K.',
            'days': null,
            'daysLabel': '',
            'ready': {'requiredDone': 2, 'requiredTotal': 4, 'suggestedDone': 0, 'suggestedTotal': 1, 'requiredOpen': ['Licence', 'Rain suit and boot covers']},
          },
          {
            'userId': 'u_2',
            'name': 'Arjun R.',
            'days': {'fromDay': 1, 'toDay': 1, 'joinStopId': 'start', 'leaveStopId': 'end'},
            'daysLabel': 'Day 1',
            'ready': {'requiredDone': 4, 'requiredTotal': 4, 'suggestedDone': 1, 'suggestedTotal': 1, 'requiredOpen': []},
          },
        ],
        'perDay': [3, 2, 2],
        'seats': 12,
        'counts': {'joined': 3, 'interested': 5},
        'servedAt': 1,
      },
    };

class _Api extends ApiClient {
  _Api(this.answers);
  final Map<String, Object?> answers;
  final List<String> calls = [];

  @override
  bool get hasToken => true;

  Future<dynamic> _answer(String method, String path, [Object? body]) async {
    calls.add('$method $path${body == null ? '' : ' $body'}');
    final key = '$method ${path.split('?').first}';
    if (answers.containsKey(key)) return answers[key];
    if (method == 'GET') throw const ApiException(404, 'not found', 'NOT_FOUND');
    return {'ok': true};
  }

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) => _answer('GET', path);
  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) => _answer('POST', path, body);
  @override
  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) => _answer('PUT', path, body);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_Api> _pump(
  WidgetTester tester,
  Widget home, {
  required Map<String, Object?> answers,
  AppLayout layout = AppLayout.bold,
  bool dark = false,
  double scale = 1.3,
  Size size = const Size(360, 800),
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  final api = _Api(answers);
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, 'tripPlanner': true}, 'updatedAt': 1}, persist: false);
  FeatureFlagsService.instance = ff;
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
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await _settle(tester);
  return api;
}

/// Scrolls the first vertical list down to the end a step at a time, checking for overflow on the way.
Future<void> _scrollAll(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    final lists = [
      for (final e in find.byType(Scrollable).evaluate())
        if (((e as StatefulElement).state as ScrollableState).position.axis == Axis.vertical) e.state as ScrollableState,
    ];
    if (lists.isEmpty) break;
    final pos = lists.last.position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump();
    _expectNoRowOverflow(tester);
    expect(tester.takeException(), isNull);
  }
}

/// Every laid-out row fits its width (names the row, unlike the bare "RenderFlex overflowed" error).
void _expectNoRowOverflow(WidgetTester tester) {
  final over = <String>[];
  for (final r in tester.allRenderObjects.whereType<RenderFlex>()) {
    if (r.direction != Axis.horizontal || !r.hasSize) continue;
    var sum = 0.0;
    r.visitChildren((c) => sum += c is RenderBox && c.hasSize ? c.size.width : 0);
    if (sum > r.size.width + 0.5) over.add('${(sum - r.size.width).toStringAsFixed(1)} px: ${r.debugCreator}');
  }
  expect(over, isEmpty);
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  if (f.evaluate().isNotEmpty) {
    await tester.ensureVisible(f);
  } else {
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
    await tester.scrollUntilVisible(f, 200, scrollable: vertical.last);
  }
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => FeatureFlagsService.instance = null);

  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    for (final dark in [false, true]) {
      final name = '${layout.name}${dark ? ' dark' : ''}';

      testWidgets('rider itinerary ($name): change notice, days, exact stay hidden until in, carry list ticks', (tester) async {
        final api = await _pump(tester, const ItineraryView(owner: _owner, embedded: false), answers: {'GET $_path': _riderView()}, layout: layout, dark: dark);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('itin_notice')), findsOneWidget);
        expect(find.textContaining('Landslide'), findsWidgets);
        expect(find.text('Saved for offline'), findsOneWidget);
        expect(find.byType(DayCard), findsNWidgets(3));
        await _scrollAll(tester);
        await tester.tap(find.byKey(const Key('itin_carry')));
        await _settle(tester);
        expect(find.byKey(const Key('carry_ready_line')), findsOneWidget);
        expect(find.text('Required 1 of 4 · Suggested 0 of 1'), findsOneWidget);
        await tester.tap(find.byKey(const Key('carry_licence')));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _settle(tester);
        expect(find.text('Required 2 of 4 · Suggested 0 of 1'), findsOneWidget);
        expect(api.calls.where((c) => c.startsWith('PUT $_path/checks')), hasLength(1));
        expect(api.calls.firstWhere((c) => c.startsWith('PUT $_path/checks')), contains('licence: true'));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('rider itinerary (${layout.name}, text x2.0): a day opens its stops; the stay shows the area only', (tester) async {
      await _pump(tester, const ItineraryView(owner: _owner, embedded: false), answers: {'GET $_path': _riderView()}, layout: layout, scale: 2.0);
      await _scrollTo(tester, find.byType(DayCard).first);
      await tester.tap(find.textContaining('Vizag to Araku').first);
      await _settle(tester);
      await _scrollTo(tester, find.textContaining('Breakfast at the ghat foot'));
      expect(find.textContaining('Breakfast at the ghat foot'), findsOneWidget);
      await _scrollTo(tester, find.textContaining('Stay: Araku town'));
      expect(find.textContaining('exact place once you are in'), findsOneWidget);
      expect(find.textContaining('Hill view lodge'), findsNothing);
      await _scrollAll(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('join for some days (${layout.name}): pick Day 2 to 3, sent to the gateway', (tester) async {
      final api = await _pump(tester, const ItineraryView(owner: _owner, embedded: false), answers: {'GET $_path': _riderView()}, layout: layout);
      await _scrollTo(tester, find.byKey(const Key('itin_days')));
      await tester.tap(find.byKey(const Key('itin_days')));
      await _settle(tester);
      expect(find.byKey(const Key('someday_1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('someday_1')));
      await tester.pump();
      await _scrollTo(tester, find.byKey(const Key('someday_save')));
      expect(find.text('Ride Day 2 to 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('someday_save')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      final put = api.calls.firstWhere((c) => c.startsWith('PUT $_path/days'));
      expect(put, contains('fromDay: 2'));
      expect(put, contains('toDay: 3'));
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('host planner (${layout.name}, text x$scale): every tab fits at 360 dp', (tester) async {
        await _pump(tester, const MultiDayPlannerScreen(owner: _owner), answers: {'GET $_path': _hostView()}, layout: layout, scale: scale);
        expect(find.byType(DayCard), findsWidgets);
        await _scrollAll(tester);
        for (final tab in ['planner_tab_carry', 'planner_tab_riders', 'planner_tab_more']) {
          await tester.ensureVisible(find.byKey(Key(tab)));
          await tester.pump();
          await tester.tap(find.byKey(Key(tab)));
          await _settle(tester);
          expect(tester.takeException(), isNull, reason: tab);
          await _scrollAll(tester);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('host planner (${layout.name}): add a day, save, review and publish tells riders', (tester) async {
      final api = await _pump(
        tester,
        const MultiDayPlannerScreen(owner: _owner),
        answers: {
          'GET $_path': _hostView(),
          'PUT $_path': _hostView(),
          'POST $_path/publish': {..._hostView(), 'told': 8},
        },
        layout: layout,
        size: const Size(360, 2000),
      );
      expect(find.byType(DayCard), findsNWidgets(3));
      await _scrollTo(tester, find.byKey(const Key('planner_add_day')));
      await tester.tap(find.byKey(const Key('planner_add_day')));
      await tester.pump();
      expect(find.byType(DayCard), findsNWidgets(4));
      await tester.tap(find.byKey(const Key('planner_publish')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(api.calls.where((c) => c.startsWith('PUT $_path ')), hasLength(1));
      expect(find.text('Day added: Day 4'), findsOneWidget);
      expect(find.text('Tell 3 joined and 5 interested'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('publish_note')), 'One more day in the hills');
      await tester.tap(find.byKey(const Key('publish_go')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(api.calls.where((c) => c.startsWith('POST $_path/publish')).single, contains('One more day in the hills'));
      expect(find.textContaining('8 riders were told'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('trip lead: switches Plan B from the itinerary; the riders of that day are told by the gateway', (tester) async {
    final lead = _riderView();
    final p = lead['planner'] as Map<String, Object?>;
    p['me'] = {...(p['me'] as Map), 'role': 'lead', 'canPlanB': true, 'canEdit': false};
    final api = await _pump(tester, const ItineraryView(owner: _owner, embedded: false), answers: {'GET $_path': lead, 'POST $_path/planb': lead}, scale: 2.0);
    await _scrollTo(tester, find.byKey(const Key('itin_planb_1')));
    await tester.tap(find.descendant(of: find.byKey(const Key('itin_planb_1')), matching: find.byType(Switch)));
    await _settle(tester);
    await tester.tap(find.text('Use Plan B'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _settle(tester);
    final post = api.calls.firstWhere((c) => c.startsWith('POST $_path/planb'));
    expect(post, contains('day: 1'));
    expect(post, contains('on: true'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rider without the lead role has no Plan B switch', (tester) async {
    await _pump(tester, const ItineraryView(owner: _owner, embedded: false), answers: {'GET $_path': _riderView()});
    await _scrollAll(tester);
    expect(find.byKey(const Key('itin_planb_1')), findsNothing);
  });

  testWidgets('host planner: a new plan starts from a template (no days yet)', (tester) async {
    await _pump(tester, const MultiDayPlannerScreen(owner: _owner), answers: {'GET $_path': _hostView(empty: true, published: false), 'GET /planner/mine': {'trips': []}}, scale: 2.0);
    expect(find.text('How do you want to start?'), findsOneWidget);
    expect(find.byKey(const Key('planner_tpl_weekend_ghat')), findsOneWidget);
    await _scrollAll(tester);
    expect(find.byKey(const Key('planner_tpl_himalayan_week')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('host planner: carry list Required toggle and riders nudge', (tester) async {
    final api = await _pump(tester, const MultiDayPlannerScreen(owner: _owner), answers: {'GET $_path': _hostView()}, scale: 1.0);
    await tester.tap(find.byKey(const Key('planner_tab_carry')));
    await _settle(tester);
    expect(find.text('5 items, 4 Required · up to 40'), findsOneWidget);
    await tester.tap(find.byKey(const Key('planner_carry_remove_lube')));
    await tester.pump();
    expect(find.text('4 items, 4 Required · up to 40'), findsOneWidget);
    await tester.tap(find.byKey(const Key('planner_tab_riders')));
    await _settle(tester);
    expect(find.text('Meera K.'), findsOneWidget);
    expect(find.byKey(const Key('planner_perday_2')), findsOneWidget);
    await tester.tap(find.text('Nudge'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _settle(tester);
    expect(api.calls.where((c) => c.startsWith('POST $_path/nudge')).single, contains('u_1'));
  });

  for (final layout in [AppLayout.bold, AppLayout.calm]) {
    testWidgets('day editor (${layout.name}, text x2.0): stops, daylight line, add a stop', (tester) async {
      final it = Itinerary.fromJson(_itinerary(exact: true))!;
      Itinerary? out;
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(key: const Key('open'), onPressed: () async => out = await DayEditorScreen.open(context, it, 1, title: 'Araku valley'), child: const Text('open')),
            ),
          ),
        ),
        answers: const {},
        layout: layout,
        scale: 2.0,
      );
      await tester.tap(find.byKey(const Key('open')));
      await _settle(tester);
      expect(find.byType(StopTile), findsNWidgets(5)); // the start + 4 stops
      await _scrollTo(tester, find.byKey(const Key('dayed_add_stop')));
      await tester.tap(find.byKey(const Key('dayed_add_stop')));
      await _settle(tester);
      _expectNoRowOverflow(tester);
      await tester.tap(find.byKey(const Key('stop_kind_SIGHT')));
      await tester.enterText(find.byKey(const Key('stop_name')), 'Coffee museum');
      await tester.pump();
      await _scrollTo(tester, find.byKey(const Key('stop_save')));
      await tester.tap(find.byKey(const Key('stop_save')));
      await _settle(tester);
      expect(find.byType(StopTile), findsNWidgets(6));
      await _scrollTo(tester, find.byKey(const Key('dayed_daylight')));
      expect(find.byKey(const Key('dayed_daylight')), findsOneWidget);
      await _scrollAll(tester);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await _settle(tester);
      expect(out, isNotNull);
      expect(out!.days.first.stops.map((s) => s.name), contains('Coffee museum'));
      expect(out!.days.first.stops.last.kind, StopKind.stay);
    });
  }
}
