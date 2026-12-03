// v3.62 wave 5 Reviews and After the ride (design canvas "CoRoute v3.62 Redesign", boards Rev_* and After_*):
//  * every new screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * with the switches off, every entry point shows the old screen, unchanged;
//  * the stop nudge never shows while moving or during an SOS / crash alarm, and "Later" keeps the place;
//  * one prompt per ride end (the wrap-up and the store review share RideEndPromptGate);
//  * the expenses texts and the safety texts are unchanged and where the boards have them;
//  * no points for speed (the replay leaderboard stays a plain readout).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/place_review_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/domain/engagement/engagement_config.dart';
import 'package:coroute_app/domain/engagement/ride_end_prompt_gate.dart';
import 'package:coroute_app/domain/engagement/ride_wrapup_flow.dart';
import 'package:coroute_app/domain/places/place_dwell.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/place_suggestion.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/places/review_v2.dart';
import 'package:coroute_app/domain/places/reviews_after_v362.dart';
import 'package:coroute_app/domain/road_cred/badges.dart';
import 'package:coroute_app/domain/road_cred/rp_ledger.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/engagement/rate_and_feedback.dart';
import 'package:coroute_app/presentation/engagement/ride_wrapup_sheet.dart';
import 'package:coroute_app/presentation/map_places/place_card.dart';
import 'package:coroute_app/presentation/map_places/place_review_prompt_banner.dart';
import 'package:coroute_app/presentation/map_places/place_review_sheet.dart';
import 'package:coroute_app/presentation/map_places/review_points_card.dart';
import 'package:coroute_app/presentation/reviews_after_v362/after_journey_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/after_rewards_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_app_feedback_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_my_reviews_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_on_route_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_place_card_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_quick_review_v362.dart';
import 'package:coroute_app/presentation/reviews_after_v362/rev_stop_nudge_v362.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const _min = 60000;
const _dhaba = PlacePoi(id: 'n101', lat: 17.4000, lng: 78.5000, category: PoiCategory.food, tags: {'name': 'Sri Sai Dhaba', 'amenity': 'restaurant'});
const _stay = PlacePoi(id: 'n202', lat: 16.08, lng: 78.86, category: PoiCategory.stay, tags: {'name': 'Krishna homestay'});

const Map<String, bool> _all = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.reviewsV2Flag: true,
  FeatureFlagsService.roadCredFlag: true,
};
const Map<String, bool> _off = {};

Map<String, Object?> _reviewsPage() => {
      'ok': true,
      'summary': {'avg': 4.4, 'count': 31},
      'reviews': [
        {
          'reviewId': 'r1',
          'firstName': 'Ravi',
          'rating': 5,
          'text': 'Six bikes fit in the shaded yard. Owner waved us in at 6 am.',
          'createdAt': kNow - 3 * 86400000,
          'dwellMin': 40,
          'chips': ['bike_parking', 'rider_friendly', 'good_value'],
          'author': {'username': 'ravi.rides'},
          'photos': ['/api/places/reviews/r1/photo/p1'],
        },
        {'reviewId': 'r2', 'firstName': 'Kavya', 'rating': 4, 'text': 'Toilets were clean.', 'createdAt': kNow - 8 * 86400000, 'chips': ['bike_parking']},
      ],
    };

Map<String, Object?> _myReviews() => {
      'ok': true,
      'reviews': [
        {'reviewId': 'm1', 'placeId': 'n202', 'placeName': 'Krishna homestay, Srisailam', 'rating': 5, 'category': 'stay', 'chips': ['covered_parking', 'gear_drying'], 'helpfulCount': 12, 'createdAt': kNow - 1000},
        {'reviewId': 'm2', 'placeId': 'n101', 'placeName': 'Ananthagiri chai point', 'rating': 4, 'category': 'food', 'chips': ['bike_parking'], 'helpfulCount': 8, 'createdAt': kNow, 'photosPending': 1},
      ],
    };

Map<String, Object?> _meWithTrusted() {
  final m = meView();
  m['badges'] = [
    ...(m['badges'] as List),
    {'id': 'trusted_reviewer', 'tier': 'rare', 'hint': 'Riders marked your reviews helpful 10 times', 'state': 'progress', 'progress': {'done': 4, 'total': 10}, 'name': 'Trusted reviewer'},
  ];
  return m;
}

class _Api extends FakeRcApi {
  _Api()
      : super(answers: {
          ...FakeRcApi.defaultAnswers(),
          'GET /me/road-cred': _meWithTrusted(),
          'GET /places/reviews': _reviewsPage(),
          'GET /me/place-reviews': _myReviews(),
          'POST /places/reviews': {
            'ok': true,
            'review': {'reviewId': 'new1', 'firstName': 'Me', 'rating': 4},
          },
        });
}

class _Env {
  _Env(this.api, this.ff, this.rc, this.places);
  final _Api api;
  final FeatureFlagsService ff;
  final RoadCredService rc;
  final PlaceReviewService places;
  List<ChangeNotifierProvider> get providers => [
        ChangeNotifierProvider<ApiClient>.value(value: api),
        ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ChangeNotifierProvider<RoadCredService>.value(value: rc),
        ChangeNotifierProvider<PlaceReviewService>.value(value: places),
      ];
}

Future<_Env> _services(Map<String, bool> flags) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = _Api();
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final places = PlaceReviewService(api, clock: () => kNow, loadPrefs: false, featureOn: ff.isOn)
    ..rideActive = (() => true)
    ..emergencyOpen = (() => false);
  places.onFix(TrackPoint(ts: kNow, lat: 10, lng: 10, speedKmh: 0));
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  return _Env(api, ff, rc, places);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Env> _pump(WidgetTester tester, Widget Function(_Env) home, {Map<String, bool> flags = _all, bool dark = false, double scale = 1, Size size = const Size(360, 780)}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = (await tester.runAsync(() => _services(flags)))!;
  addTearDown(env.rc.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: Builder(builder: (_) => home(env)),
    ),
  ));
  await _settle(tester);
  return env;
}

Widget _launcher(Future<void> Function(BuildContext) open) => Scaffold(
      body: Builder(builder: (ctx) => Center(child: ElevatedButton(key: const Key('go'), onPressed: () => open(ctx), child: const Text('go')))),
    );

Future<void> _go(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('go')));
  await _settle(tester);
}

PlaceReviewPrompt _prompt(PlacePoi p, {int dwell = 22}) => PlaceReviewPrompt(place: p, dwellMin: dwell, atMs: kNow);

List<WrapUpItem> _wrapItems() => RideWrapUpFlow.build(
      rules: EngagementConfig.defaults.reviews,
      tripId: 'GRP-1',
      tripName: 'Srisailam weekend run',
      canReviewTrip: true,
      tripReviewed: false,
      places: const [WrapUpPlace(placeId: 'n101', name: 'Sri Sai Dhaba', category: 'food', dwellMin: 22, atMs: kNow)],
    );

Widget _wrapSheet(_Env e) => Scaffold(
      body: SingleChildScrollView(
        child: RideWrapUpSheet(items: _wrapItems(), config: EngagementConfig.defaults, api: e.api, places: e.places, prompts: {'n101': _prompt(_dhaba)}),
      ),
    );

const List<PlaceSuggestion> _picks = [
  PlaceSuggestion(placeId: 's1', name: 'Ananthagiri chai point', category: 'food', lat: 17.3, lng: 77.9, rating: 4.6, riders: 28, distanceM: 100, bikeFriendly: true, topChips: ['bike_parking'], why: []),
  PlaceSuggestion(placeId: 's2', name: 'Sri Sai Dhaba', category: 'food', lat: 17.2, lng: 78.0, rating: 4.4, riders: 19, distanceM: 400, bikeFriendly: false, topChips: ['rider_friendly', 'open_late'], why: []),
  PlaceSuggestion(placeId: 's3', name: 'Krishna homestay', category: 'stay', lat: 16.1, lng: 78.9, rating: 4.8, riders: 9, distanceM: 900, bikeFriendly: true, topChips: ['covered_parking'], why: []),
];

class _Screen {
  const _Screen(this.name, this.build, this.expectKey);
  final String name;
  final Widget Function(_Env) build;
  final String expectKey;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(RideEndPromptGate.reset);
  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    RideEndPromptGate.reset();
  });

  group('pure rules', () {
    test('freshness: recent within 14 days, the month after 6 months, else nothing', () {
      const day = 86400000;
      expect(ReviewFreshness.line([kNow - 3 * day], nowMs: kNow), 'Rode here recently');
      expect(ReviewFreshness.line([kNow - 40 * day], nowMs: kNow), '');
      expect(ReviewFreshness.line([kNow - 200 * day], nowMs: kNow), startsWith('Last ridden here: '));
      expect(ReviewFreshness.line(const [], nowMs: kNow), '');
    });

    test('top chips count riders, good_value reads as "Worth the stop"', () {
      final top = TopReviewChips.of([
        ['bike_parking', 'good_value'],
        ['bike_parking', 'worth_stop'],
        ['quick'],
      ]);
      expect(top.first.label, 'Safe bike parking');
      expect(top.first.riders, 2);
      expect(top.any((c) => c.label == 'Worth the stop' && c.riders == 2), isTrue);
      expect(top.any((c) => c.id == 'good_value'), isFalse);
    });

    test('my reviews sort and totals', () {
      final list = MyPlaceReview.listFrom(_myReviews());
      expect(MyReviewsSort.newest.apply(list).first.reviewId, 'm2');
      expect(MyReviewsSort.mostHelpful.apply(list).first.reviewId, 'm1');
      expect(MyReviewsTotals.of(list).line, '2 reviews · 20 helpful votes');
    });

    test('wrap-up counter', () {
      expect(wrapUpCardLabel(1, 3), 'Card 2 of 3');
      expect(reviewedLine(2, 3), '2 of 3 reviewed');
    });

    test('feedback kinds map onto the gateway topics; a safety concern is plain and points to SOS', () {
      const topics = {'general', 'bug', 'idea', 'ride', 'places', 'other'};
      for (final k in FeedbackKindV362.values) {
        expect(topics, contains(k.topic));
      }
      expect(FeedbackKindV362.safetyHelpLine, 'If someone is hurt or in danger now, use Emergency SOS, press and hold.');
      expect(FeedbackKindV362.safetyConcern.replyByDefault, isTrue);
      expect(FeedbackKindV362.problem.replyByDefault, isFalse);
      expect(FeedbackKindV362.safetyConcern.messageFor('Brakes failed'), 'Safety concern: Brakes failed');
      expect(FeedbackKindV362.placeData.messageFor('Gone', place: 'Sri Sai Dhaba', issues: {PlaceDataIssue.closed}), 'Place: Sri Sai Dhaba. Wrong: Closed for good. Gone');
      // The old screen keeps its three kinds while the switch is off.
      expect(FeedbackCategory.values, hasLength(3));
    });

    test('journey prefs round-trip, unknown names dropped, missing sections added', () {
      final p = JourneyPrefsV362.defaults.move(JourneySectionV362.details, -1).toggle(JourneySectionV362.rewards);
      final back = JourneyPrefsV362.decode(p.encode());
      expect(back.order, [JourneySectionV362.details, JourneySectionV362.rewards]);
      expect(back.hidden, {JourneySectionV362.rewards});
      expect(JourneyPrefsV362.decode('bogus,details|nope').order, [JourneySectionV362.details, JourneySectionV362.rewards]);
      expect(JourneyPrefsV362.decode(null).isDefault, isTrue);
    });

    test('route filters narrow the picks', () {
      expect(OnRouteFilter.apply(_picks, {OnRouteFilter.bikeParking}).map((s) => s.placeId), ['s1', 's3']);
      expect(OnRouteFilter.apply(_picks, {OnRouteFilter.openLate}).single.placeId, 's2');
      expect(OnRouteFilter.apply(_picks, {OnRouteFilter.stays, OnRouteFilter.bikeParking}).single.placeId, 's3');
    });

    test('the ride group and the closest patch come from the ledger and the badges', () {
      final page = RpHistoryPage.fromJson(historyPage());
      expect(rideGroupOf(page.groups, 'GRP-1')!.total, 60);
      expect(rideGroupOf(page.groups, 'GRP-x'), isNull);
      final badges = [for (final b in (meView()['badges'] as List)) ?RiderBadge.fromJson(b)];
      expect(closestPatch(badges)!.id, 'km5000');
    });
  });

  group('stop nudge: only when stopped, never during SOS or a crash alarm', () {
    late int now;
    late bool emergency;
    late PlaceReviewService svc;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      now = 10 * _min;
      emergency = false;
      svc = PlaceReviewService(ApiClient(), clock: () => now, loadPrefs: false, featureOn: (_) => true)
        ..placesSource = (() => const [_dhaba])
        ..rideActive = (() => true)
        ..emergencyOpen = (() => emergency);
    });

    void fix(double kmh, {double dLat = 0.0001}) {
      now += _min;
      svc.onFix(TrackPoint(ts: now, lat: _dhaba.lat + dLat, lng: _dhaba.lng, speedKmh: kmh));
    }

    test('the card may draw only under 5 km/h; riding off closes the question', () {
      for (var i = 0; i <= 13; i++) {
        fix(0);
      }
      expect(svc.prompt, isNotNull);
      expect(StopNudgeCardV362.mayShow(svc), isTrue);
      fix(4.9);
      expect(StopNudgeCardV362.mayShow(svc), isTrue);
      fix(8);
      expect(StopNudgeCardV362.mayShow(svc), isFalse, reason: 'rolling at 8 km/h: the card hides even though the question is open');
      fix(double.nan);
      expect(StopNudgeCardV362.mayShow(svc), isFalse, reason: 'unknown speed counts as moving');
      fix(20, dLat: 0.05);
      expect(svc.prompt, isNull, reason: 'riding off closes it');
    });

    test('never during an SOS or crash alarm', () {
      for (var i = 0; i <= 13; i++) {
        fix(0);
      }
      emergency = true;
      expect(svc.prompt, isNull);
      expect(StopNudgeCardV362.mayShow(svc), isFalse);
      emergency = false;
      expect(svc.prompt, isNotNull);
    });

    testWidgets('the card hides itself while moving and during an alarm; "Later" keeps the place', (tester) async {
      final env = await _pump(tester, (e) => Scaffold(body: Center(child: PlaceReviewPromptBanner(prompt: _prompt(_dhaba), service: e.places))));
      expect(find.byKey(const Key('rev_stop_nudge')), findsOneWidget);
      expect(find.text('Spill the chai: how was this stop?'), findsOneWidget);
      // Later
      await tester.tap(find.byKey(const Key('rev_nudge_later')));
      await _settle(tester);
      expect(env.places.laterPlaces.single.placeId, 'n101');
      expect(find.text('Saved for later. 1 place is waiting for your word.'), findsOneWidget);
      // Moving
      env.places.onFix(TrackPoint(ts: kNow + 1000, lat: 10, lng: 10.001, speedKmh: 30));
      await tester.pumpWidget(MultiProvider(
        providers: env.providers,
        child: MaterialApp(home: Scaffold(body: PlaceReviewPromptBanner(key: const Key('again'), prompt: _prompt(_dhaba), service: env.places))),
      ));
      await _settle(tester);
      expect(find.byKey(const Key('rev_stop_nudge')), findsNothing);
      // Stopped, but an alarm is open
      env.places.onFix(TrackPoint(ts: kNow + 2000, lat: 10, lng: 10.001, speedKmh: 0));
      env.places.emergencyOpen = () => true;
      await tester.pumpWidget(MultiProvider(
        providers: env.providers,
        child: MaterialApp(home: Scaffold(body: PlaceReviewPromptBanner(key: const Key('third'), prompt: _prompt(_dhaba), service: env.places))),
      ));
      await _settle(tester);
      expect(find.byKey(const Key('rev_stop_nudge')), findsNothing);
    });

    testWidgets('one face tap then Send rates the place', (tester) async {
      final env = await _pump(tester, (e) => Scaffold(body: Center(child: StopNudgeCardV362(prompt: _prompt(_dhaba), service: e.places))));
      await tester.tap(find.byKey(const ValueKey('rev_face_4')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('rev_nudge_chip_bike_parking')));
      await tester.tap(find.byKey(const ValueKey('rev_nudge_chip_bike_parking')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('rev_nudge_send')));
      await tester.tap(find.byKey(const Key('rev_nudge_send')));
      await _settle(tester);
      final post = env.api.calls.firstWhere((c) => c.startsWith('POST /places/reviews'));
      expect(post, contains('rating: 4'));
      expect(post, contains('bike_parking'));
    });
  });

  group('flags off: every entry point shows the old screen', () {
    testWidgets('stop nudge banner', (tester) async {
      await _pump(tester, (e) => Scaffold(body: Center(child: PlaceReviewPromptBanner(prompt: _prompt(_dhaba), service: e.places))), flags: _off);
      expect(find.byKey(const Key('rev_stop_nudge')), findsNothing);
      expect(find.byKey(const ValueKey('placePromptRate')), findsOneWidget);
    });

    for (final on in [false, true]) {
      testWidgets('quick review sheet (redesign ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, (e) => _launcher((ctx) => showPlaceReviewSheet(ctx, place: _dhaba, service: e.places)), flags: on ? _all : _off);
        await _go(tester);
        expect(find.byType(QuickReviewSheetV362), on ? findsOneWidget : findsNothing);
        expect(find.byType(PlaceReviewSheet), on ? findsNothing : findsOneWidget);
      });

      testWidgets('place card reviews (redesign ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, (e) => Scaffold(body: SingleChildScrollView(child: PlaceRiderReviews(poi: _dhaba, reviews: e.places))), flags: on ? _all : _off);
        expect(find.byKey(const Key('rev_place_card')), on ? findsOneWidget : findsNothing);
        expect(find.textContaining('CoRoute rider reviews'), findsWidgets);
      });

      testWidgets('feedback screen (redesign ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, (e) => _launcher((ctx) => RateAndFeedback.openFeedback(ctx)), flags: on ? _all : _off);
        await _go(tester);
        expect(find.byType(SendFeedbackV362Screen), on ? findsOneWidget : findsNothing);
        expect(find.byType(SendFeedbackScreen), on ? findsNothing : findsOneWidget);
        expect(find.byKey(const ValueKey('feedback_kind:safetyConcern')), on ? findsOneWidget : findsNothing);
      });

      testWidgets('my reviews row (reviewsV2 ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, (e) => Scaffold(body: ReviewPointsCard(service: e.places)), flags: on ? _all : _off);
        expect(find.byKey(const Key('profile_review_points')), findsOneWidget);
        expect(find.byKey(const Key('profile_my_reviews')), on ? findsOneWidget : findsNothing);
      });

      testWidgets('route picks (redesign ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, (e) => const Scaffold(body: SingleChildScrollView(child: PlaceSuggestionsStrip(suggestions: _picks))), flags: on ? _all : _off);
        expect(find.byKey(const Key('rev_on_route')), on ? findsOneWidget : findsNothing);
        expect(find.byKey(const ValueKey('placeSuggestion_s1')), on ? findsNothing : findsOneWidget);
      });

      testWidgets('ride wrap-up (redesign ${on ? 'on' : 'off'})', (tester) async {
        await _pump(tester, _wrapSheet, flags: on ? _all : _off);
        expect(find.byKey(const Key('wrapup_v362_title')), on ? findsOneWidget : findsNothing);
        expect(find.byKey(const Key('wrapup_card_n')), on ? findsOneWidget : findsNothing);
        if (on) expect(find.text('Card 1 of 2'), findsOneWidget);
        expect(find.byKey(const ValueKey('wrapup_skip_all')), findsOneWidget);
      });
    }

    testWidgets('roadCred off: no Road points anywhere, nothing asks for /me/road-cred', (tester) async {
      const noCred = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.reviewsV2Flag: true};
      final env = await _pump(tester, (e) => Scaffold(body: Center(child: StopNudgeCardV362(prompt: _prompt(_dhaba), service: e.places))), flags: noCred);
      expect(find.byKey(const Key('rev_rp_tag')), findsNothing);
      expect(env.api.calls.where((c) => c.contains('/me/road-cred')), isEmpty);
    });
  });

  group('screens render light and dark at 1.0 and 1.3 without overflow', () {
    final screens = <_Screen>[
      _Screen('Rev_StopNudge', (e) => Scaffold(body: Center(child: StopNudgeCardV362(prompt: _prompt(_dhaba), service: e.places))), 'rev_stop_nudge'),
      _Screen('Rev_Dark (stay nudge)', (e) => Scaffold(body: Center(child: StopNudgeCardV362(prompt: _prompt(_stay), service: e.places))), 'rev_stop_nudge'),
      _Screen('Rev_QuickReview', (e) => Scaffold(body: QuickReviewSheetV362(place: _dhaba, service: e.places, dwellMin: 34)), 'rev_quick_review'),
      _Screen('Rev_StayReview', (e) => Scaffold(body: QuickReviewSheetV362(place: _stay, service: e.places)), 'stayBikes'),
      _Screen('Rev_PendingReviews', _wrapSheet, 'wrapup_card_n'),
      _Screen(
          'Rev_PlaceCard',
          (e) => Scaffold(
                body: SingleChildScrollView(
                    child: PlaceReviewsV362(poi: _dhaba, reviews: e.places, page: PlaceReviewsPage.fromJson(_reviewsPage()), loading: false, failed: false, onRate: () {}, nowMs: kNow)),
              ),
          'rev_fresh'),
      _Screen('Rev_OnRoute', (e) => const Scaffold(body: SingleChildScrollView(child: OnRouteStopsV362(suggestions: _picks))), 'rev_route_filter_bikeParking'),
      _Screen('Rev_MyReviews', (e) => MyReviewsScreenV362(service: e.places), 'rev_trusted_patch'),
      _Screen(
          'Rev_Report',
          (e) => Scaffold(body: ReportReviewSheetV362(service: e.places, review: PlaceReviewsPage.fromJson(_reviewsPage()).reviews.first, placeName: 'Sri Sai Dhaba')),
          'rev_report_fake'),
      _Screen('Rev_AppFeedback', (e) => const SendFeedbackV362Screen(initial: FeedbackKindV362.safetyConcern), 'feedback_safety_sos_line'),
      _Screen('After_Rewards', (e) => const AfterRewardsScreenV362(rideId: 'GRP-1', rideName: 'Srisailam weekend run'), 'after_this_ride'),
      _Screen(
          'After_Journey',
          (e) => const Scaffold(body: SingleChildScrollView(child: JourneyExtrasV362(rideId: 'GRP-1', rideName: 'Srisailam', details: Text('details')))),
          'journey_rp_strip'),
      _Screen('After_Customise', (e) => const Scaffold(body: JourneyCustomiseSheetV362(initial: JourneyPrefsV362.defaults)), 'journey_custom_safety'),
    ];

    for (final s in screens) {
      for (final dark in [false, true]) {
        for (final scale in [1.0, 1.3]) {
          testWidgets('${s.name} ${dark ? 'dark' : 'light'} x$scale', (tester) async {
            await _pump(tester, s.build, dark: dark, scale: scale);
            final e = tester.takeException();
            expect(e, isNull, reason: e is FlutterError ? e.diagnostics.take(4).join(' | ') : '$e');
            expect(find.byKey(ValueKey(s.expectKey)), findsWidgets, reason: s.name);
          });
        }
      }
    }
  });

  group('screen behaviour', () {
    testWidgets('my reviews: delete with a 10 s undo restores the review', (tester) async {
      final env = await _pump(tester, (e) => MyReviewsScreenV362(service: e.places));
      expect(find.text('Krishna homestay, Srisailam'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('rev_delete_m1')), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('rev_delete_m1')));
      await _settle(tester);
      expect(env.api.calls, contains('DELETE /places/reviews/m1'));
      expect(find.text('Krishna homestay, Srisailam'), findsNothing);
      expect(find.textContaining('Review deleted.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await _settle(tester);
      expect(env.api.calls.any((c) => c.startsWith('POST /places/reviews/m1/restore')), isTrue);
    });

    testWidgets('report needs a reason and sends it', (tester) async {
      final env = await _pump(tester, (e) => _launcher((ctx) => showReportReviewSheet(ctx, service: e.places, review: PlaceReviewsPage.fromJson(_reviewsPage()).reviews.first)));
      await _go(tester);
      await tester.tap(find.byKey(const ValueKey('rev_report_contact')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('rev_report_send')));
      await tester.tap(find.byKey(const Key('rev_report_send')));
      await _settle(tester);
      expect(env.api.calls.any((c) => c.startsWith('POST /places/reviews/r1/report') && c.contains('reason: contact')), isTrue);
    });

    testWidgets('helpful vote is one tap, then off', (tester) async {
      final env = await _pump(
          tester,
          (e) => Scaffold(
                body: SingleChildScrollView(
                    child: PlaceReviewsV362(poi: _dhaba, reviews: e.places, page: PlaceReviewsPage.fromJson(_reviewsPage()), loading: false, failed: false, onRate: () {}, nowMs: kNow)),
              ));
      await tester.tap(find.byKey(const ValueKey('rev_helpful_r1')));
      await _settle(tester);
      expect(env.api.calls.where((c) => c.startsWith('POST /places/reviews/r1/helpful')), hasLength(1));
      expect(find.text('Helpful · 1'), findsOneWidget);
    });

    testWidgets('the safety line sits right under the ride points', (tester) async {
      await _pump(tester, (e) => const AfterRewardsScreenV362(rideId: 'GRP-1'));
      final card = find.byKey(const Key('after_this_ride'));
      expect(find.descendant(of: card, matching: find.text('Using SOS or having a crash never lowers your score. Speed is never rewarded.')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('+50')), findsOneWidget);
    });
  });

  group('one prompt per ride end', () {
    testWidgets('the wrap-up does not open after another ride-end prompt', (tester) async {
      WrapUpResult? out;
      var done = false;
      await _pump(tester, (e) => _launcher((ctx) async {
            out = await RideWrapUpSheet.show(ctx, api: e.api, tripId: 'GRP-1', tripName: 'Run', canReviewTrip: true, tripReviewed: false, places: e.places, rideId: 'GRP-1');
            done = true;
          }));
      expect(RideEndPromptGate.tryClaim('storeReview'), isTrue);
      await _go(tester);
      expect(done, isTrue);
      expect(out, isNull);
      expect(find.byType(RideWrapUpSheet), findsNothing);
    });

    testWidgets('the wrap-up claims the ride end, so the store review waits', (tester) async {
      await _pump(tester, (e) => _launcher((ctx) => RideWrapUpSheet.show(ctx, api: e.api, tripId: 'GRP-1', tripName: 'Run', canReviewTrip: true, tripReviewed: false, places: e.places, rideId: 'GRP-1')));
      await _go(tester);
      expect(find.byType(RideWrapUpSheet), findsOneWidget);
      expect(RideEndPromptGate.claimedBy, 'wrapup');
      expect(RideEndPromptGate.tryClaim('storeReview'), isFalse);
    });

    test('the new screens open no prompt of their own (no showDialog, no gate claims)', () {
      for (final f in Directory('lib/presentation/reviews_after_v362').listSync().whereType<File>()) {
        final s = f.readAsStringSync();
        expect(s.contains('showDialog'), isFalse, reason: f.path);
        expect(s.contains('tryClaim'), isFalse, reason: f.path);
      }
    });
  });

  group('texts kept word for word', () {
    test('expenses texts are unchanged (the screen is not restyled)', () {
      final s = File('lib/presentation/expenses/expenses_screen.dart').readAsStringSync();
      for (final t in [
        'A record for the group only. CoRoute does not send or collect money.',
        'This ride ended more than 30 days ago: the list can be read, not changed.',
        'Spent on this ride',
        'Your share',
        'You paid',
        'Square up',
        'Everyone',
        'Mark settled',
        'Add an expense',
        'Expense added',
        'Delete this expense?',
        'Paid by \${book.nameOf(e.paidBy)} · shared by \${e.shares.length}',
      ]) {
        expect(s, contains(t), reason: t);
      }
    });

    test('the exact safety line', () {
      final s = File('lib/core/l10n/strings_v362.dart').readAsStringSync();
      expect(s, contains("'v362.rc.fair.safety': 'Using SOS or having a crash never lowers your score.',"));
      final after = File('lib/presentation/reviews_after_v362/after_rewards_v362.dart').readAsStringSync();
      expect(after, contains(r"RevSafetyLine('$rcSafetyLine Speed is never rewarded.'"));
    });

    test('a safety concern never shows points and never offers a reward', () {
      final s = File('lib/presentation/reviews_after_v362/rev_app_feedback_v362.dart').readAsStringSync();
      expect(s.contains('RevRpTag'), isFalse);
      expect(s.contains('reviewPointsOf'), isFalse);
      expect(FeedbackKindV362.safetyNoPoints, 'Safety concerns never earn or lose points.');
    });
  });

  group('no points for speed', () {
    test('no ledger reason is about speed', () {
      for (final r in RpReason.values) {
        expect(r.wire.contains('speed'), isFalse);
        expect(r.label.toLowerCase().contains('speed'), isFalse);
      }
    });

    test('the replay speed leaderboard stays a plain readout (no medals, no points)', () {
      final banned = RegExp(r'medal|trophy|emoji_events|Road points|\bRP\b|RpChip|road_cred|reviews_after_v362');
      for (final f in ['lib/presentation/report/replay_widgets.dart', 'lib/presentation/report/replay_screen.dart']) {
        expect(banned.hasMatch(File(f).readAsStringSync()), isFalse, reason: f);
      }
      expect(File('lib/presentation/report/replay_screen.dart').readAsStringSync(), contains("'LIVE LEADERBOARD · BY SPEED'"));
    });

    test('the wave 5 screens never use speed for anything but the stop gate', () {
      for (final f in Directory('lib/presentation/reviews_after_v362').listSync().whereType<File>()) {
        // Code only: comments may say why speed never counts.
        final s = f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
        final uses = RegExp(r'speed', caseSensitive: false).allMatches(s).length;
        final allowed = RegExp(r'lastSpeedKmh|speedKmh|Speed is never rewarded|never shows while moving', caseSensitive: false).allMatches(s).length;
        expect(uses, allowed, reason: f.path);
      }
    });
  });
}
