// v3.62 community feed, rider feed, Upcoming trips, notices and early join screens (owner, 6 Dec 2026; canvases
// CommunityFeed_* and RiderFeed_*): Bold and Calm, light and dark, 360 dp at x1.3 and x2.0 without overflow, TalkBack
// taps, the main actions against a fake gateway, and every entry point hidden with its switch off.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/domain/events/event_card.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/feed/community_notices_screen.dart';
import 'package:coroute_app/presentation/feed/early_join_sheet.dart';
import 'package:coroute_app/presentation/feed/events_open.dart';
import 'package:coroute_app/presentation/feed/feed_composer.dart';
import 'package:coroute_app/presentation/feed/feed_entry.dart';
import 'package:coroute_app/presentation/feed/feed_screen.dart';

import '../../helpers/new_screens_off.dart';

const _crew = 'cr_deccan01';
const _ride = 'crd_0123456789abcdef';
const _crewPost = 'fp_00000000000000c1';
const _ridePost = 'fp_00000000000000r1';
const _otherPost = 'fp_00000000000000r2';

int _inDays(int d) => DateTime.now().add(Duration(days: d)).millisecondsSinceEpoch;

Map<String, Object?> _event({String id = _ride, String source = 'community', bool interested = false, int count = 42}) => {
      'eventId': id,
      'source': source,
      'title': source == 'operator' ? 'Spiti valley tour with a long title that wraps at large text' : 'Srisailam weekend: ghats and the dam',
      'startAt': _inDays(5),
      'days': 2,
      'kind': 'long',
      'orgId': _crew,
      'orgName': source == 'operator' ? 'Hill Roads Tours' : 'Deccan Riders Club',
      'meetArea': 'Gachibowli',
      'destName': 'Srisailam',
      'seats': 20,
      'left': 6,
      'pillionSeatsFree': 2,
      'interestedCount': count,
      'myInterest': interested,
      'earlyJoin': {'opensAt': _inDays(-1), 'everyoneAt': _inDays(1), 'seats': 6, 'taken': 1, 'groups': ['followers'], 'phase': 'early', 'eligible': true},
      'state': 'early',
      'open': source == 'operator' ? {'type': 'operatorTrip', 'tripId': 'ot_1'} : {'type': 'clubRide', 'crewId': _crew, 'rideId': id},
    };

Map<String, Object?> _crewPostJson() => {
      'postId': _crewPost,
      'scope': 'crew',
      'kind': 'TRIP',
      'text': 'Two days on the Nallamala ghats. Followers can join early from Wednesday.',
      'at': _inDays(0) - 7200000,
      'audience': 'crew',
      'likeCount': 4,
      'crew': {'crewId': _crew, 'name': 'Deccan Riders Club', 'visibility': 'public', 'club': true},
      'event': _event(),
    };

Map<String, Object?> _ridePostJson({String id = _ridePost, bool mine = true, String audience = 'followers', String kind = 'RIDE'}) => {
      'postId': id,
      'scope': 'rider',
      'kind': kind,
      'text': kind == 'QUESTION' ? 'How is the Srisailam ghat after the rain?' : 'Sunrise loop to Ananthagiri. Smooth tarmac after Chevella.',
      'at': _inDays(0) - 3600000,
      'audience': audience,
      'likeCount': 24,
      'commentCount': 6,
      'mine': mine,
      'canDelete': mine,
      'author': {'userId': mine ? 'u_me' : 'u_ravi', 'name': mine ? 'Meena' : 'Ravi'},
      if (kind == 'RIDE')
        'route': {
          'km': 142,
          'durationMin': 250,
          'title': 'Ananthagiri loop',
          'points': [for (var i = 0; i < 30; i++) [17.3 + i * 0.01, 77.9 + (i % 5) * 0.01]],
        },
    };

class _FeedApi extends ApiClient {
  _FeedApi(this.answers);
  final Map<String, Object?> answers;
  final List<String> calls = [];
  final Map<String, Object?> bodies = {};

  @override
  bool get hasToken => true;

  Future<dynamic> _answer(String method, String path, [Object? body]) async {
    final key = '$method ${path.split('?').first}';
    calls.add('$method $path');
    bodies[key] = body;
    final a = answers[key];
    if (a is ApiException) throw a;
    if (a != null) return a;
    if (method == 'GET') throw const ApiException(404, 'Not found.');
    return {'ok': true};
  }

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) => _answer('GET', path);
  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) => _answer('POST', path, body);
  @override
  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) => _answer('PUT', path, body);
  @override
  Future<dynamic> delete(String path) => _answer('DELETE', path);
  @override
  Future<dynamic> postBytes(String path, Uint8List bytes, String contentType, {Duration timeout = const Duration(seconds: 60)}) => _answer('POST', path, {'bytes': bytes.length});
}

Map<String, Object?> _answers() => {
      'GET /feed/communities': {'ok': true, 'items': [_crewPostJson()], 'communities': 1, 'next': null},
      'GET /feed/riders': {
        'ok': true,
        'items': [_ridePostJson(), _ridePostJson(id: _otherPost, mine: false), _ridePostJson(id: 'fp_00000000000000q1', mine: false, audience: 'public', kind: 'QUESTION')],
        'following': 2,
      },
      'GET /events': {'ok': true, 'events': [_event(), _event(id: 'op_spiti', source: 'operator', count: 1)]},
      'POST /events/$_crew/$_ride/interest': {'ok': true, 'interested': true, 'interestedCount': 43},
      'GET /me/follows/communities': {
        'ok': true,
        'follows': [
          {'crew': {'crewId': _crew, 'name': 'Deccan Riders Club', 'visibility': 'public'}, 'level': 'TRIPS', 'mutedUntil': 0},
        ],
        'notices': {'dailyCap': 3},
      },
      'PUT /me/community-notices': {'ok': true, 'dailyCap': 1},
      'GET /crews/$_crew/follow': {'ok': true, 'canFollow': true, 'following': false, 'followers': 128, 'member': false, 'canPost': true, 'notifiedToday': 1, 'notifiedMax': 3},
      'GET /crews/$_crew/posts': {'ok': true, 'items': [_crewPostJson()]},
      'POST /feed/posts/$_ridePost/like': {'ok': true, 'liked': false, 'likeCount': 23},
      'GET /crews/$_crew/rides/$_ride/early-join': {'ok': true, 'earlyJoin': {'on': false}, 'maxSeats': 12, 'seats': 20, 'taken': 0, 'phase': 'none'},
    };

Future<_FeedApi> _pump(
  WidgetTester tester,
  Widget home, {
  AppLayout layout = AppLayout.bold,
  bool dark = false,
  double scale = 1.3,
  Map<String, bool> flags = const {},
  Map<String, Object?>? answers,
  Size size = const Size(360, 780),
}) async {
  SharedPreferences.setMockInitialValues({});
  AppTheme.use(dark ? AppPalette.dark : AppPalette.light);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await AppLayoutStore.shared.useRider(null);
  await AppLayoutStore.shared.set(layout);
  final api = _FeedApi(answers ?? _answers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)
    ..applyPayload({
      'flags': {
        ...newScreensOff,
        FeatureFlagsService.redesignV362Flag: true,
        FeatureFlagsService.homeStoriesV3Flag: true,
        'crews': true,
        FeatureFlagsService.communityFeedFlag: true,
        FeatureFlagsService.riderFeedFlag: true,
        ...flags,
      },
      'updatedAt': 1,
    }, persist: false);
  FeatureFlagsService.instance = ff;
  addTearDown(() => FeatureFlagsService.instance = null);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(dark ? AppPalette.dark : AppPalette.light),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: home,
    ),
  ));
  await _settle(tester);
  return api;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.ensureVisible(find.byKey(Key('feed_tab_$name')));
  await tester.pump();
  await tester.tap(find.byKey(Key('feed_tab_$name')));
  await _settle(tester);
}

/// Scrolls the visible vertical list a step at a time until [target] is built, then into view (no overflow on the way).
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
      final st = (e as StatefulElement).state as ScrollableState;
      if (st.position.axis == Axis.vertical) st.position.jumpTo(0);
    }
    await tester.pump();
  }
  for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
    final lists = [
      for (final e in find.byType(Scrollable).hitTestable().evaluate())
        if (((e as StatefulElement).state as ScrollableState).position.axis == Axis.vertical) e.state as ScrollableState,
    ];
    if (lists.isEmpty) break;
    final pos = lists.last.position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump();
    _noOverflow(tester);
  }
  if (target.evaluate().isNotEmpty) await tester.ensureVisible(target.first);
  await _settle(tester);
}

void _noOverflow(WidgetTester tester) {
  final e = tester.takeException();
  if (e is FlutterError) fail(e.toStringDeep());
  expect(e, isNull);
}

/// A first page that opens [screen] on top (screens that pop with a result need a page under them).
class _Host extends StatefulWidget {
  const _Host(this.screen);
  final Widget screen;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => widget.screen)));
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('host'));
}

void main() {
  for (final layout in AppLayout.values) {
    for (final dark in [false, true]) {
      for (final scale in [1.3, 2.0]) {
        testWidgets('Feed ${layout.name} ${dark ? 'dark' : 'light'} x$scale: every tab draws at 360 dp without overflow', (tester) async {
          await _pump(tester, const FeedScreen(), layout: layout, dark: dark, scale: scale);
          expect(find.byKey(Key('feed_screen_${layout.name}')), findsOneWidget);
          expect(find.byKey(const Key('feed_emergency')), findsOneWidget);
          expect(find.byKey(const Key('feed_post_$_crewPost')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await _tab(tester, 'riders');
          expect(find.byKey(const Key('feed_post_$_ridePost')), findsOneWidget);
          await _scrollTo(tester, find.byKey(const Key('feed_post_fp_00000000000000q1')));
          await _tab(tester, 'trips');
          await _scrollTo(tester, find.byKey(const Key('event_$_ride')));
          expect(find.byKey(const Key('event_$_ride')), findsOneWidget);
          await _scrollTo(tester, find.byKey(const Key('events_view_toggle')));
          await tester.tap(find.byKey(const Key('events_view_toggle')));
          await _settle(tester);
          expect(tester.takeException(), isNull);
          await _tab(tester, 'communities');
          await _scrollTo(tester, find.byKey(const Key('followed_$_crew')));
          expect(find.byKey(const Key('followed_$_crew')), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('Upcoming trips: Interested toggles with the count, Operator trips tab asks the gateway, opener registry', (tester) async {
    final api = await _pump(tester, const FeedScreen(initial: FeedTab.trips));
    final h = tester.ensureSemantics();
    await _scrollTo(tester, find.byKey(const Key('event_interest')));
    expect(find.text('42 interested'), findsWidgets);
    await tester.tap(find.byKey(const Key('event_interest')).first);
    await _settle(tester);
    expect(api.calls, contains('POST /events/$_crew/$_ride/interest'));
    expect((api.bodies['POST /events/$_crew/$_ride/interest'] as Map)['on'], true);
    expect(find.text('43 interested'), findsWidgets);
    await tester.drag(find.byKey(const Key('events_list')), const Offset(0, 3000));
    await _settle(tester);
    await tester.tap(find.text('Operator trips'));
    await _settle(tester);
    expect(api.calls.last, contains('source=operator'));
    h.dispose();
    final card = EventCard.fromJson(_event(id: 'op_x', source: 'operator'))!;
    expect(EventOpeners.canOpen(card), isFalse);
    EventOpeners.register('operatorTrip', (_, _) async {});
    expect(EventOpeners.canOpen(card), isTrue);
    EventOpeners.unregister('operatorTrip');
  });

  testWidgets('Calendar at x2.0: day cells fit; a day lists its trips; TalkBack reads "N trips"', (tester) async {
    await _pump(tester, const FeedScreen(initial: FeedTab.trips), scale: 2.0);
    final h = tester.ensureSemantics();
    await _scrollTo(tester, find.byKey(const Key('events_view_toggle')));
    await tester.tap(find.byKey(const Key('events_view_toggle')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(RegExp(r'^\d+ \w+, 2 trips$')), findsWidgets);
    h.dispose();
  });

  testWidgets('Post card: like answers at once, share outside only for open posts, report a post with the minor reason', (tester) async {
    final api = await _pump(tester, const FeedScreen(initial: FeedTab.riders), scale: 1.0, size: const Size(400, 2400));
    final mine = find.byKey(const Key('feed_post_$_ridePost'));
    await tester.tap(find.descendant(of: mine, matching: find.byKey(const Key('feed_post_like'))));
    await _settle(tester);
    expect(api.calls, contains('POST /feed/posts/$_ridePost/like'));
    // Someone else's followers-only post: no "Share outside CoRoute", but Report.
    await tester.tap(find.descendant(of: find.byKey(const Key('feed_post_$_otherPost')), matching: find.byKey(const Key('feed_post_more'))));
    await _settle(tester);
    expect(find.byKey(const Key('feed_post_share')), findsNothing);
    await tester.tap(find.byKey(const Key('feed_post_report')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('report_reason_MINOR')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('report_send')));
    await _settle(tester);
    expect((api.bodies['POST /feed/posts/$_otherPost/report'] as Map)['reason'], 'MINOR');
    // My own post can be shared outside.
    await tester.tap(find.descendant(of: mine, matching: find.byKey(const Key('feed_post_more'))));
    await _settle(tester);
    expect(find.byKey(const Key('feed_post_share')), findsOneWidget);
    expect(find.byKey(const Key('feed_post_delete')), findsOneWidget);
  });

  testWidgets('Community post: comments open too (v3.62 clean-up, same gateway filters)', (tester) async {
    final api = await _pump(tester, const FeedScreen(), scale: 1.0, size: const Size(400, 2400));
    final post = find.byKey(const Key('feed_post_$_crewPost'));
    expect(post, findsOneWidget);
    final btn = find.descendant(of: post, matching: find.byKey(const Key('feed_post_comments')));
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    await _settle(tester);
    expect(api.calls, contains('GET /feed/posts/$_crewPost/comments'));
  });

  testWidgets('TalkBack: Like and the Emergency pill expose a working tap; labels read the counts', (tester) async {
    await _pump(tester, const FeedScreen(), scale: 1.0, size: const Size(400, 2000));
    final h = tester.ensureSemantics();
    for (final k in ['feed_emergency', 'feed_post_like']) {
      final f = find.byKey(Key(k)).first;
      expect(f, findsOneWidget, reason: k);
    }
    final like = tester.getSemantics(find.byKey(const Key('feed_post_like')).first);
    expect(like.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(find.bySemanticsLabel(RegExp('^Emergency: call your contact or 112')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Like, 4 likes')), findsOneWidget);
    h.dispose();
  });

  testWidgets('Community composer: notice count shown; a duplicate asks, then posts quietly with force', (tester) async {
    final answers = _answers()
      ..['POST /crews/$_crew/posts'] = const ApiException(409, 'This looks like a post from 2 hours ago. Edit that post instead, or post anyway without a notice.', 'DUPLICATE_POST');
    final api = await _pump(tester, const _Host(CommunityPostComposer(crewId: _crew, crewName: 'Deccan Riders Club', notifiedToday: 1)), answers: answers, scale: 2.0, size: const Size(360, 1800));
    expect(find.textContaining('Post 2 of 3 today'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byKey(const Key('composer_text')), 'Fuel stop moved to Kalwakurthy.');
    await _scrollTo(tester, find.byKey(const Key('composer_post')));
    await tester.tap(find.byKey(const Key('composer_post')));
    await _settle(tester);
    expect(find.text('Post this again?'), findsOneWidget);
    answers['POST /crews/$_crew/posts'] = {'ok': true, 'post': null, 'notified': false, 'notifiedToday': 1, 'notifiedMax': 3};
    await tester.tap(find.text('Post quietly'));
    await _settle(tester);
    expect((api.bodies['POST /crews/$_crew/posts'] as Map)['force'], true);
  });

  testWidgets('Community composer refuses a phone number on the phone (nothing sent)', (tester) async {
    final api = await _pump(tester, const _Host(CommunityPostComposer(crewId: _crew, crewName: 'Deccan Riders Club')), size: const Size(360, 1400));
    await tester.enterText(find.byKey(const Key('composer_text')), 'Call me on 98765 43210 for the plan');
    await _scrollTo(tester, find.byKey(const Key('composer_post')));
    await tester.tap(find.byKey(const Key('composer_post')));
    await _settle(tester);
    expect(find.text('Please leave out phone numbers.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('POST')), isEmpty);
  });

  testWidgets('Rider composer from the ride report: ends hidden before posting; audience Public is sent', (tester) async {
    final track = [for (var i = 0; i < 300; i++) (17.0 + i * 0.001, 78.0)]; // ~33 km north
    final answers = _answers()..['POST /feed/rider-posts'] = {'ok': true, 'post': _ridePostJson()};
    final api = await _pump(tester, _Host(RiderPostComposer(ride: RidePostInput(track: track, title: 'Ananthagiri loop', durationMin: 95), kind: 'RIDE')), answers: answers, scale: 2.0, size: const Size(360, 1400));
    expect(find.text('Start and end hidden (1 km and your private places)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _scrollTo(tester, find.byKey(const Key('composer_audience_public')));
    await tester.tap(find.byKey(const Key('composer_audience_public')));
    await tester.pump();
    await _scrollTo(tester, find.byKey(const Key('composer_post')));
    await tester.tap(find.byKey(const Key('composer_post')));
    await _settle(tester);
    final body = api.bodies['POST /feed/rider-posts'] as Map;
    expect(body['audience'], 'public');
    expect(body['kind'], 'RIDE');
    final pts = ((body['route'] as Map)['points'] as List).cast<List>();
    expect((pts.first[0] as num).toDouble(), greaterThan(17.0089));
    expect((pts.last[0] as num).toDouble(), lessThan(17.299 - 0.0089));
    expect((body['route'] as Map)['durationMin'], 95);
  });

  testWidgets('Community notices: safety card, cap 0-3, per-community level', (tester) async {
    final api = await _pump(tester, const CommunityNoticesScreen(), scale: 2.0, size: const Size(360, 2600));
    expect(find.byKey(const Key('notices_safety')), findsOneWidget);
    expect(find.textContaining('Safety alerts are never muted'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('1'));
    await _settle(tester);
    expect((api.bodies['PUT /me/community-notices'] as Map)['dailyCap'], 1);
    expect(find.byKey(const Key('notices_$_crew')), findsOneWidget);
  });

  testWidgets('Early join sheet: at most 60 % of the seats; the plus stops at the max', (tester) async {
    await _pump(
      tester,
      Builder(builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => EarlyJoinSheet.show(c, crewId: _crew, rideId: _ride, startAt: DateTime.now().add(const Duration(days: 9))), child: const Text('open'))))),
      scale: 1.3,
      size: const Size(360, 1600),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    expect(find.textContaining('up to 12 of 20 seats'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const Key('early_on')), matching: find.byType(Switch)));
    await _settle(tester);
    expect(find.text('6 of 12'), findsOneWidget);
    for (var i = 0; i < 8; i++) {
      final plus = tester.widget<IconButton>(find.byKey(const Key('early_seats_plus')));
      if (plus.onPressed == null) break;
      await tester.tap(find.byKey(const Key('early_seats_plus')));
      await tester.pump();
    }
    expect(find.text('12 of 12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Entry points show with the switches on (no network on build)', (tester) async {
    final api = await _pump(
      tester,
      const Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            FeedHubCard(),
            FeedExploreTripsRow(),
            PostThisRideCard(track: [(17.0, 78.0), (17.2, 78.1)]),
            CommunityPostsRow(crewId: _crew, crewName: 'Deccan Riders Club'),
            CommunityNoticesRow(),
          ]),
        ),
      ),
      scale: 2.0,
      size: const Size(360, 2400),
    );
    for (final k in ['feed_hub_card', 'feed_explore_trips', 'post_this_ride', 'community_posts_row', 'settings_community_notices']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(api.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Switches off: every entry point is hidden (today\'s screens)', (tester) async {
    await _pump(
      tester,
      const Scaffold(
        body: Column(children: [
          FeedHubCard(),
          FeedExploreTripsRow(),
          PostThisRideCard(track: [(17.0, 78.0), (17.2, 78.1)]),
          CommunityPostsRow(crewId: _crew, crewName: 'Deccan Riders Club'),
          CommunityNoticesRow(),
          EarlyJoinManageRow(crewId: _crew, rideId: _ride),
        ]),
      ),
      flags: {FeatureFlagsService.communityFeedFlag: false, FeatureFlagsService.riderFeedFlag: false},
    );
    for (final k in ['feed_hub_card', 'feed_explore_trips', 'post_this_ride', 'community_posts_row', 'settings_community_notices', 'early_join_row']) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }
  });

  testWidgets('Communities off: community parts hide even with communityFeed on (gateway needs both)', (tester) async {
    await _pump(tester, const Scaffold(body: Column(children: [FeedExploreTripsRow(), CommunityNoticesRow()])), flags: {'crews': false});
    expect(find.byKey(const Key('feed_explore_trips')), findsNothing);
    expect(find.byKey(const Key('settings_community_notices')), findsNothing);
  });
}
