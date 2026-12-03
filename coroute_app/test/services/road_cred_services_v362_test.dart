// v3.62 data services: every call is behind its switch (nothing sent while off), optimistic writes roll back when
// refused, pins are capped at 3, join-rule bodies carry only allowed keys, and the review extensions (helpful,
// delete / restore within 10 s, my reviews, report reason, Later list).
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/club_join_rules_service.dart';
import 'package:coroute_app/data/services/place_review_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/domain/places/place_dwell.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/places/review_v2.dart';
import 'package:coroute_app/domain/road_cred/club_eligibility.dart';
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:coroute_app/domain/road_cred/road_cred_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApi extends ApiClient {
  final List<String> calls = [];
  final Map<String, Object?> answers = {};
  Object? failWith;

  bool signedIn = true;

  @override
  bool get hasToken => signedIn;

  void signOut() {
    signedIn = false;
    notifyListeners();
  }

  Future<dynamic> _answer(String method, String path, [Object? body]) async {
    calls.add('$method $path${body == null ? '' : ' $body'}');
    if (failWith != null) throw failWith!;
    return answers['$method ${path.split('?').first}'] ?? {'ok': true};
  }

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) => _answer('GET', path);
  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) => _answer('POST', path, body);
  @override
  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) => _answer('PUT', path, body);
  @override
  Future<dynamic> delete(String path) => _answer('DELETE', path);
}

Map<String, Object?> _summary() => {
      'level': {'n': 3, 'name': 'Pack rider'},
      'roadPoints': 2140,
      'streakWeeks': 5,
      'counters': {'km': 3660, 'rides': 41, 'groupRides': 27, 'ledOrSwept': 3, 'multiDay': 1},
      'badges': [
        for (final id in ['a', 'b', 'c', 'd']) {'id': id, 'tier': 'common', 'state': 'earned', 'name': id.toUpperCase(), 'pinned': id != 'd'},
        {'id': 'm', 'tier': 'epic', 'state': 'progress', 'name': 'Secret', 'hint': 'Something waits past 5,000 km'},
      ],
      'unlocks': [
        {'id': 'rust', 'kind': 'stampInk', 'name': 'Rust stamp ink', 'unlocked': true},
        {'id': 'gold', 'kind': 'cockpitTheme', 'name': 'Captain cockpit', 'unlocked': false},
      ],
      'privacy': {'level': 'everyone'},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('RoadCredService', () {
    test('switch off: nothing is sent', () async {
      final api = _FakeApi();
      final s = RoadCredService(api, featureOn: (_) => false);
      expect(await s.refresh(), isNull);
      expect((await s.history()).groups, isEmpty);
      expect(await s.setPins(['a']), isFalse);
      expect(await s.riderCard('meera'), isNull);
      expect(await s.clubLeaderboard('c1'), isEmpty);
      expect(await s.loadChallenges(), isEmpty);
      expect(api.calls, isEmpty);
    });

    test('loads, keeps mystery names hidden, pins at most 3', () async {
      final api = _FakeApi()..answers['GET /me/road-cred'] = _summary();
      final s = RoadCredService(api, featureOn: (_) => true);
      final sum = (await s.refresh())!;
      expect(sum.level.name, 'Pack rider');
      expect(sum.badges.firstWhere((b) => b.id == 'm').displayName, '???');
      expect(sum.pinnedIds, ['a', 'b', 'c']);
      final r = await s.togglePin('d');
      expect(r.full, isTrue);
      expect(api.calls.where((c) => c.startsWith('PUT')), isEmpty);
      await s.setPins(['d', 'a', 'm', 'b', 'c']);
      expect(api.calls.last, contains('PUT /me/road-cred/pins'));
      expect(api.calls.last, contains('[d, a, b]'));
    });

    test('privacy needs ridingPrivacy too; a refused change rolls back', () async {
      final api = _FakeApi()..answers['GET /me/road-cred'] = _summary();
      final onlyRoadCred = RoadCredService(api, featureOn: (id) => id == 'roadCred');
      await onlyRoadCred.refresh();
      expect(await onlyRoadCred.setPrivacy(RidingPrivacy.all(RidingAudience.me)), isFalse);

      final s = RoadCredService(api, featureOn: (_) => true);
      await s.refresh();
      api.failWith = const ApiException(400, 'No');
      expect(await s.setPrivacy(RidingPrivacy.all(RidingAudience.me)), isFalse);
      expect(s.summary!.privacy.level, RidingAudience.everyone);
      api.failWith = null;
      expect(await s.setPrivacy(RidingPrivacy.all(RidingAudience.me)), isTrue);
      expect(s.summary!.privacy.badges, RidingAudience.me);
    });

    test('sign-out drops the last rider\'s Road cred', () async {
      final api = _FakeApi()
        ..answers['GET /me/road-cred'] = _summary()
        ..answers['GET /crews/c1/eligibility'] = {'qualifies': true};
      final s = RoadCredService(api, featureOn: (_) => true);
      final j = ClubJoinRulesService(api, featureOn: (_) => true);
      await s.refresh();
      await j.eligibility('c1');
      expect(s.summary, isNotNull);
      expect(j.eligibilityOf('c1'), isNotNull);
      api.signOut();
      expect(s.summary, isNull);
      expect(j.eligibilityOf('c1'), isNull);
      s.dispose();
      j.dispose();
    });

    test('equip only unlocked looks', () async {
      final api = _FakeApi()..answers['GET /me/road-cred'] = _summary();
      final s = RoadCredService(api, featureOn: (_) => true);
      await s.refresh();
      expect(await s.equip(UnlockKind.cockpitTheme, 'gold'), isFalse);
      expect(await s.equip(UnlockKind.stampInk, 'rust'), isTrue);
      expect(s.summary!.equipped.stampInk, 'rust');
    });
  });

  group('ClubJoinRulesService', () {
    test('switch off: every club is open and nothing is sent', () async {
      final api = _FakeApi();
      final s = ClubJoinRulesService(api, featureOn: (_) => false);
      expect((await s.eligibility('c1'))!.qualifies, isTrue);
      expect(await s.remindWhenEligible('c1'), isFalse);
      expect(api.calls, isEmpty);
    });

    test('rules body has allowed keys only; eligibility drops unknown keys', () async {
      final api = _FakeApi()
        ..answers['GET /crews/c1/eligibility'] = {
          'qualifies': false,
          'met': [{'key': 'minLevel', 'ok': true}],
          'missing': [{'key': 'minKm', 'need': 4000, 'have': 3660}, {'key': 'noCrashes', 'need': 0}],
        };
      final s = ClubJoinRulesService(api, featureOn: (_) => true);
      expect(await s.saveRules('c1', JoinRules.fromJson({'minKm': 1000, 'noSos': true})), isNull);
      expect(api.calls.single, 'PUT /crews/c1/join-rules {minKm: 1000, allowApprovalOverride: true}');
      final e = (await s.eligibility('c1'))!;
      expect(e.missing.map((m) => m.key), ['minKm']);
      expect(await s.remindWhenEligible('c1'), isTrue);
      expect(s.remindSet('c1'), isTrue);
    });
  });

  group('PlaceReviewService v3.62', () {
    test('switch off: helpful, delete and my reviews send nothing; report has no reason', () async {
      final api = _FakeApi();
      final s = PlaceReviewService(api, loadPrefs: false, featureOn: (_) => false);
      expect(await s.markHelpful('r1'), isFalse);
      expect(await s.deleteReview('r1'), isNull);
      expect(await s.myReviews(), isEmpty);
      expect(api.calls, isEmpty);
      await s.reportReview('r1', reason: ReviewReportReason.rude);
      expect(api.calls.single, 'POST /places/reviews/r1/report {}');
    });

    test('helpful, delete with a 10 s undo, my reviews, report reason', () async {
      var now = 100000;
      final api = _FakeApi()
        ..answers['GET /me/place-reviews'] = {
          'reviews': [{'reviewId': 'r1', 'placeName': 'Krishna homestay', 'rating': 5, 'helpfulCount': 12}],
        };
      final s = PlaceReviewService(api, loadPrefs: false, clock: () => now, featureOn: (_) => true);
      expect(await s.markHelpful('r1'), isTrue);
      final at = (await s.deleteReview('r1'))!;
      now += 11000;
      expect(await s.restoreReview('r1', deletedAtMs: at), isFalse);
      now = at + 9000;
      expect(await s.restoreReview('r1', deletedAtMs: at), isTrue);
      expect((await s.myReviews()).single.helpfulCount, 12);
      await s.reportReview('r2', reason: ReviewReportReason.wrongPlace, note: ' wrong town ');
      expect(api.calls.last, 'POST /places/reviews/r2/report {reason: wrong_place, note: wrong town}');
    });

    test('Later keeps at most 3 places', () async {
      var now = 1000;
      final s = PlaceReviewService(_FakeApi(), loadPrefs: false, clock: () => now, featureOn: (_) => true);
      for (final id in ['a', 'b', 'c', 'd']) {
        now += 1000;
        s.saveForLater(PlaceReviewPrompt(place: PlacePoi(id: id, lat: 17, lng: 78, category: PoiCategory.food), dwellMin: 20, atMs: now));
      }
      expect(s.laterPlaces.map((e) => e.placeId), ['d', 'c', 'b']);
      s.removeLater('c');
      expect(s.laterPlaces.map((e) => e.placeId), ['d', 'b']);
      // One list for "Places waiting for your word"; answering or skipping clears Later too.
      expect(s.waitingForYourWord(enabled: true).map((p) => p.placeId), ['d', 'b']);
      expect(s.waitingForYourWord(enabled: false), isEmpty);
      s.answerAfterRide('d');
      expect(s.laterPlaces.map((e) => e.placeId), ['b']);
      s.skipAfterRide();
      expect(s.laterPlaces, isEmpty);
    });

    test('the waiting list is empty during an SOS', () {
      final s = PlaceReviewService(_FakeApi(), loadPrefs: false, clock: () => 5000, featureOn: (_) => true)..emergencyOpen = () => true;
      s.saveForLater(PlaceReviewPrompt(place: const PlacePoi(id: 'a', lat: 17, lng: 78, category: PoiCategory.food), dwellMin: 20, atMs: 5000));
      expect(s.waitingForYourWord(enabled: true), isEmpty);
    });
  });
}
