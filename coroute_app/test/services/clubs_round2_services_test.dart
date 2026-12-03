// v3.62 round 2 club services over fake HTTP (gateway build notes, round 2): every new call sends the shape the
// gateway takes, reads the shape it answers, turns its 4xx codes into plain words (with `index` / `key` /
// `houseRules` from the error body), and sends nothing while `redesignV362` is off.
import 'dart:convert';
import 'dart:typed_data';

import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/club_join_rules_service.dart';
import 'package:coroute_app/data/services/communities_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/place_review_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/places/review_v2.dart';
import 'package:coroute_app/domain/road_cred/road_cred_models.dart';
import 'package:coroute_app/domain/road_cred/rp_ledger.dart';
import 'package:coroute_app/domain/road_cred/rp_values.dart';
import 'package:coroute_app/domain/social/club_fields.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _crew = 'cr_deccan01';

/// One request the fake gateway saw.
class _Seen {
  _Seen(this.method, this.url, this.body, this.contentType);
  final String method;
  final Uri url;
  final String body;
  final String? contentType;
  Object? get json => body.isEmpty ? null : jsonDecode(body);
}

/// A fake gateway: `'METHOD /api/path'` (no query) → (status, body).
class _Gateway {
  final Map<String, (int, Object?)> routes = {};
  final List<_Seen> seen = [];

  ApiClient client() => ApiClient(
        httpClient: MockClient((req) async {
          seen.add(_Seen(req.method, req.url, req.body, req.headers['Content-Type'] ?? req.headers['content-type']));
          final r = routes['${req.method} ${req.url.path}'];
          if (r == null) return http.Response(jsonEncode({'error': 'Not found', 'code': 'NOT_FOUND'}), 404, headers: {'content-type': 'application/json'});
          return http.Response(jsonEncode(r.$2), r.$1, headers: {'content-type': 'application/json'});
        }),
        storage: const FlutterSecureStorage(),
      );

  void on(String method, String path, int status, Object? body) => routes['$method /api$path'] = (status, body);
  void refuse(String method, String path, int status, String code, {String? reason, Map<String, Object?> extra = const {}}) =>
      on(method, path, status, {'error': 'Refused', 'code': code, 'reason': ?reason, ...extra});

  _Seen last(String method) => seen.lastWhere((s) => s.method == method);
}

/// A rider who is signed in (some services only call with a token).
class _SignedIn extends ApiClient {
  _SignedIn(this.inner) : super();
  final ApiClient inner;
  @override
  bool get hasToken => true;
  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) => inner.get(path, timeout: timeout);
  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) => inner.post(path, body, timeout, auth);
}

FeatureFlagsService _flags(Map<String, bool> on) =>
    FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': on, 'updatedAt': 1}, persist: false);

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.clubJoinRulesFlag: true,
  FeatureFlagsService.reviewsV2Flag: true,
};

Map<String, Object?> _crewAnswer({Map<String, Object?> extra = const {}}) => {
      'ok': true,
      'crew': {
        'crewId': _crew,
        'name': 'Deccan Riders Club',
        'myRole': 'ADMIN',
        'visibility': 'private',
        'look': {'stampInk': 'rust', 'ringText': 'DECCAN · HYD', 'accent': 'night'},
        'cover': {'url': '/api/avatars/cover_deccan.jpg', 'crop': {'zoom': 2, 'x': 0.4, 'y': 0.5}, 'updatedAt': 5},
        'houseRules': {'rules': ['Helmets on, always.', 'Wait at every turn.'], 'requireAccept': true, 'updatedAt': 7},
        'rulesAcceptedAt': 1764000000000,
        'rulesAccepted': true,
        'canEditClub': true,
        ...extra,
      },
      'members': [],
      'invites': [],
      'pinned': {
        'messageId': 'm9',
        'text': 'Sunday ride starts 5:30 sharp.',
        'at': 100,
        'from': {'username': 'sai.r', 'displayName': 'Sai'},
        'pinnedAt': 200,
        'pinnedBy': 'sai.r',
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Gateway gw;
  late ApiClient api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    gw = _Gateway();
    api = gw.client();
    _flags(_on);
  });
  tearDown(() => FeatureFlagsService.instance = null);

  group('crew detail reads the club fields', () {
    test('look, cover with framing, house rules, my acceptance and the pinned message', () {
      final c = CrewDetail.fromJson(_crewAnswer());
      expect(c.look, const ClubLook(ink: ClubInk.rust, ringText: 'DECCAN · HYD', accent: ClubAccent.night));
      expect(c.cover!.url, '/api/avatars/cover_deccan.jpg');
      expect(c.cover!.crop.zoom, 2);
      expect(c.houseRules.rules, hasLength(2));
      expect(c.houseRules.mustAccept, isTrue);
      expect(c.rulesAccepted, isTrue);
      expect(c.pinned!.messageId, 'm9');
      expect(c.pinned!.fromLabel, 'Sai');
    });

    test('the old answer (switch off at the gateway) gives the defaults', () {
      final c = CrewDetail.fromJson({'crew': {'crewId': _crew, 'name': 'X'}});
      expect(c.look.isDefault, isTrue);
      expect(c.cover, isNull);
      expect(c.houseRules.isEmpty, isTrue);
      expect(c.pinned, isNull);
    });

    test('a cover URL outside /api/avatars/ is ignored', () {
      expect(ClubCover.fromJson({'url': 'https://evil.example/x.jpg'}), isNull);
    });
  });

  group('PATCH /crews/:id (look and house rules)', () {
    test('sends the look alone and reads the crew back', () async {
      gw.on('PATCH', '/crews/$_crew', 200, _crewAnswer());
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      final (crew, err) = await s.updateClub(_crew, look: const ClubLook(ink: ClubInk.rust, ringText: 'DECCAN · HYD', accent: ClubAccent.night));
      expect(err, isNull);
      expect(crew!.look.ink, ClubInk.rust);
      expect(gw.last('PATCH').json, {
        'look': {'stampInk': 'rust', 'ringText': 'DECCAN · HYD', 'accent': 'night'},
      });
    });

    test('house rules and the accept switch, trimmed; never mixed with name or about', () async {
      gw.on('PATCH', '/crews/$_crew', 200, _crewAnswer());
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      await s.updateClub(_crew, houseRules: ['  Helmets on.  ', 'Wait at turns.'], requireRulesAccept: true);
      final body = gw.last('PATCH').json as Map;
      expect(body, {'houseRules': ['Helmets on.', 'Wait at turns.'], 'requireRulesAccept': true});
      expect(body.containsKey('name'), isFalse);
      expect(body.containsKey('description'), isFalse);
    });

    test('reset sends look: null', () async {
      gw.on('PATCH', '/crews/$_crew', 200, _crewAnswer());
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      await s.updateClub(_crew, resetLook: true);
      expect(gw.last('PATCH').json, {'look': null});
    });

    test('a queued answer (offline) is not an error and not a crew', () async {
      gw.on('PATCH', '/crews/$_crew', 200, {'ok': true, 'queued': true, 'offline': true});
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      final (crew, err) = await s.updateClub(_crew, look: const ClubLook(ink: ClubInk.gold));
      expect(crew, isNull);
      expect(err, isNull);
    });

    for (final (code, reason, extra, expected) in <(String, String?, Map<String, Object?>, String)>[
      ('BAD_LOOK', null, {'key': 'stampInk'}, 'Pick one of the listed stamp inks.'),
      ('BAD_LOOK', null, {'key': 'accent'}, 'Pick one of the listed accents.'),
      ('RING_TEXT', 'TOO_LONG', {'key': 'ringText'}, 'Ring text can be up to 28 characters.'),
      ('RING_TEXT', 'LINK', {'key': 'ringText'}, "Ring text can't have links, e-mail addresses or @handles."),
      ('RING_TEXT', 'NUMBER', {'key': 'ringText'}, "Ring text can't have phone numbers."),
      ('BAD_RULE', 'LINK', {'index': 2}, "Rule 3 can't have links, e-mail addresses or @handles."),
      ('BAD_RULE', 'TOO_LONG', {'index': 0}, 'Rule 1 can be up to 140 characters.'),
      ('TOO_MANY_RULES', null, const <String, Object?>{}, 'A club can have up to 10 house rules.'),
      ('NOT_CREW_ADMIN', null, const <String, Object?>{}, 'Only the club admin and co-admins can change this.'),
    ]) {
      test('400 $code${reason == null ? '' : ' $reason'} → "$expected"', () async {
        gw.refuse('PATCH', '/crews/$_crew', code == 'NOT_CREW_ADMIN' ? 403 : 400, code, reason: reason, extra: extra);
        final s = CrewsService(api, autoStart: false);
        addTearDown(s.dispose);
        final (crew, err) = await s.updateClub(_crew, houseRules: const ['x'], look: const ClubLook(ink: ClubInk.teal));
        expect(crew, isNull);
        expect(err!.message, expected);
        expect(err.code, code);
        if (extra['index'] != null) expect(err.index, extra['index']);
      });
    }

    test('switch off: FEATURE_OFF and nothing sent', () async {
      _flags({..._on, FeatureFlagsService.redesignV362Flag: false});
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      final (_, err) = await s.updateClub(_crew, look: const ClubLook(ink: ClubInk.rust));
      expect(err!.code, 'FEATURE_OFF');
      expect(err.message, FeatureFlagsService.offNote);
      expect(await s.deleteCover(_crew), isNotNull);
      expect((await s.acceptRules(_crew)).$2!.code, 'FEATURE_OFF');
      expect((await s.pinMessage(_crew, 'm1')).$2!.code, 'FEATURE_OFF');
      expect(await s.unpinMessage(_crew), isNotNull);
      expect(gw.seen, isEmpty);
    });
  });

  group('cover', () {
    final bytes = Uint8List.fromList(List<int>.filled(16, 7));

    test('upload sends the bytes with the framing in the query', () async {
      gw.on('POST', '/crews/$_crew/cover', 200, {'ok': true, 'cover': {'url': '/api/avatars/c.jpg', 'crop': {'zoom': 1.5, 'x': 0.5, 'y': 0.5}}});
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      final (cover, err) = await s.uploadCover(_crew, bytes, 'image/jpeg', crop: CoverCrop.clamped(1.5, 0.5, 0.5));
      expect(err, isNull);
      expect(cover!.crop.zoom, 1.5);
      final req = gw.last('POST');
      expect(req.url.queryParameters, {'zoom': '1.5', 'x': '0.5', 'y': '0.5'});
      expect(req.contentType, 'image/jpeg');
    });

    test('413 PHOTO_TOO_LARGE and 415 UNSUPPORTED_PHOTO in plain words', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.refuse('POST', '/crews/$_crew/cover', 413, 'PHOTO_TOO_LARGE');
      expect((await s.uploadCover(_crew, bytes, 'image/jpeg')).$2!.message, 'This picture is too large (up to 2 MB). Pick a smaller one.');
      gw.refuse('POST', '/crews/$_crew/cover', 415, 'UNSUPPORTED_PHOTO');
      expect((await s.uploadCover(_crew, bytes, 'image/gif')).$2!.message, 'Use a JPEG, PNG or WebP picture.');
    });

    test('PUT the framing; BAD_CROP and NO_COVER', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.on('PUT', '/crews/$_crew/cover/crop', 200, {'ok': true, 'cover': {'url': '/api/avatars/c.jpg', 'crop': {'zoom': 2, 'x': 0.3, 'y': 0.6}}});
      final (cover, err) = await s.setCoverCrop(_crew, CoverCrop.clamped(2, 0.3, 0.6));
      expect(err, isNull);
      expect(cover!.crop.x, 0.3);
      expect(gw.last('PUT').json, {'zoom': 2.0, 'x': 0.3, 'y': 0.6});
      gw.refuse('PUT', '/crews/$_crew/cover/crop', 400, 'BAD_CROP');
      expect((await s.setCoverCrop(_crew, CoverCrop.centre)).$2!.message, "That framing didn't work. Reset it and try again.");
      gw.refuse('PUT', '/crews/$_crew/cover/crop', 409, 'NO_COVER');
      expect((await s.setCoverCrop(_crew, CoverCrop.centre)).$2!.message, 'Add a cover photo first.');
    });

    test('delete', () async {
      gw.on('DELETE', '/crews/$_crew/cover', 200, {'ok': true});
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      expect(await s.deleteCover(_crew), isNull);
      expect(gw.last('DELETE').url.path, '/api/crews/$_crew/cover');
    });
  });

  group('house rules accept and the join', () {
    test('POST rules/accept returns when; 409 NO_RULES', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.on('POST', '/crews/$_crew/rules/accept', 200, {'ok': true, 'rulesAcceptedAt': 1764000000000});
      final (at, err) = await s.acceptRules(_crew);
      expect(err, isNull);
      expect(at, 1764000000000);
      gw.refuse('POST', '/crews/$_crew/rules/accept', 409, 'NO_RULES');
      expect((await s.acceptRules(_crew)).$2!.message, 'This club has no house rules yet.');
    });

    test('join with acceptRules sends {acceptRules: true}; without, no body field', () async {
      gw.on('POST', '/communities/$_crew/join', 200, {'ok': true, 'status': 'MEMBER'});
      final c = CommunitiesService(api);
      expect((await c.joinClub(_crew, acceptRules: true)).status, 'MEMBER');
      expect(gw.last('POST').json, {'acceptRules': true});
      await c.joinClub(_crew);
      expect(gw.last('POST').json, isEmpty);
    });

    test('409 RULES_NOT_ACCEPTED carries the rules to show', () async {
      gw.refuse('POST', '/communities/$_crew/join', 409, 'RULES_NOT_ACCEPTED', extra: {
        'houseRules': {'rules': ['Helmets on.'], 'requireAccept': true, 'updatedAt': 3},
      });
      final out = await CommunitiesService(api).joinClub(_crew);
      expect(out.needsRules, isTrue);
      expect(out.error!.message, 'Read the house rules and tick the box to join.');
      expect(out.error!.houseRules!.rules, ['Helmets on.']);
    });

    test('switch off: acceptRules is not sent', () async {
      _flags({..._on, FeatureFlagsService.redesignV362Flag: false});
      gw.on('POST', '/communities/$_crew/join', 200, {'ok': true, 'status': 'REQUESTED'});
      await CommunitiesService(api).joinClub(_crew, acceptRules: true);
      expect(gw.last('POST').json, isEmpty);
    });
  });

  group('pinned chat message', () {
    test('PUT the message id, read the pin; unpin with DELETE', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.on('PUT', '/crews/$_crew/chat/pin', 200, {'ok': true, 'pinned': (_crewAnswer())['pinned']});
      final (pin, err) = await s.pinMessage(_crew, 'm9');
      expect(err, isNull);
      expect(pin!.text, 'Sunday ride starts 5:30 sharp.');
      expect(gw.last('PUT').json, {'messageId': 'm9'});
      gw.on('DELETE', '/crews/$_crew/chat/pin', 200, {'ok': true});
      expect(await s.unpinMessage(_crew), isNull);
    });

    test('404 when the message is gone', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.refuse('PUT', '/crews/$_crew/chat/pin', 404, 'NOT_FOUND');
      final (_, err) = await s.pinMessage(_crew, 'gone');
      expect(err!.message, 'That message is gone. Pick another one.');
    });

    test('a member is refused (403 NOT_CREW_ADMIN)', () async {
      final s = CrewsService(api, autoStart: false);
      addTearDown(s.dispose);
      gw.refuse('PUT', '/crews/$_crew/chat/pin', 403, 'NOT_CREW_ADMIN');
      expect((await s.pinMessage(_crew, 'm1')).$2!.message, 'Only the club admin and co-admins can change this.');
    });
  });

  group('join rules read-back, requests, discover', () {
    test('GET /crews/:id/join-rules', () async {
      gw.on('GET', '/crews/$_crew/join-rules', 200, {'ok': true, 'rules': {'minLevel': 2, 'minKm': 500}, 'canEdit': true});
      final jr = ClubJoinRulesService(api, featureOn: (id) => _on[id] ?? false);
      addTearDown(jr.dispose);
      final r = await jr.loadRules(_crew);
      expect(r!.canEdit, isTrue);
      expect(r.rules.minKm, 500);
      expect(r.rules.minLevel, 2);
    });

    test('join-rules: switch off sends nothing; an error gives null', () async {
      final off = ClubJoinRulesService(api, featureOn: (_) => false);
      addTearDown(off.dispose);
      expect(await off.loadRules(_crew), isNull);
      expect(gw.seen, isEmpty);
      final on = ClubJoinRulesService(api, featureOn: (_) => true);
      addTearDown(on.dispose);
      expect(await on.loadRules('cr_missing1'), isNull);
    });

    test('requests carry "Meets N of M" and the house-rules tick', () async {
      gw.on('GET', '/crews/$_crew/requests', 200, {
        'ok': true,
        'requests': [
          {'username': 'vikram.n', 'createdAt': 5, 'eligibility': {'meets': 4, 'of': 4, 'qualifies': true}, 'rulesAccepted': true},
          {'username': 'old.rider', 'createdAt': 6},
        ],
      });
      final rows = await CommunitiesService(api).requestRows(_crew);
      expect(rows.first.eligibility!.line, 'Meets 4 of 4');
      expect(rows.first.rulesAccepted, isTrue);
      expect(rows.last.eligibility, isNull);
      expect(rows.last.rulesAccepted, isNull);
    });

    test('discover sends city and sort (not the default sort); off sends neither', () async {
      gw.on('GET', '/communities/discover', 200, {
        'ok': true,
        'communities': [
          {'crewId': 'cr_a', 'name': 'A', 'city': 'Hyderabad', 'friendsHere': 2, 'ridesLast30Days': 0, 'look': {'stampInk': 'gold'}},
        ],
      });
      final list = await CommunitiesService(api).discover(q: 'dec', city: 'Hyderabad', sort: DiscoverSort.newest);
      expect(gw.last('GET').url.queryParameters, {'q': 'dec', 'city': 'Hyderabad', 'sort': 'new'});
      expect(list.single.city, 'Hyderabad');
      expect(list.single.friendsHere, 2);
      expect(list.single.ridesLast30Days, 0);
      expect(list.single.look.ink, ClubInk.gold);
      await CommunitiesService(api).discover(city: 'Pune');
      expect(gw.last('GET').url.queryParameters, {'city': 'Pune'});
      _flags({..._on, FeatureFlagsService.redesignV362Flag: false});
      await CommunitiesService(api).discover(q: 'x', city: 'Pune', sort: DiscoverSort.active);
      expect(gw.last('GET').url.queryParameters, {'q': 'x'});
    });

    test('400 BAD_SORT reads as plain words', () async {
      gw.refuse('GET', '/communities/discover', 400, 'BAD_SORT');
      try {
        await CommunitiesService(api).discover(sort: DiscoverSort.friends);
        fail('expected a refusal');
      } on ApiException catch (e) {
        expect(ClubFieldError.from(status: e.statusCode, code: e.code, reason: e.reason, body: e.body, fallback: e.message).message, "This isn't available right now.");
      }
    });
  });

  group('Road points', () {
    test('GET /road-cred/values is loaded once and cached; screens read the gateway values', () async {
      gw.on('GET', '/road-cred/values', 200, {
        'ok': true,
        'values': [
          {'reason': 'ride_finished', 'points': 55, 'label': 'Finished ride', 'ride': true, 'inDailyCap': true},
          {'reason': 'challenge_done', 'points': null, 'variable': true},
          {'reason': 'takeback', 'points': null, 'variable': true},
        ],
        'dailyCap': {'points': 250},
      });
      final rc = RoadCredService(_SignedIn(api), featureOn: (id) => _on[id] ?? false);
      addTearDown(rc.dispose);
      final t = await rc.loadValues();
      expect(t!.dailyCap, 250);
      expect(rc.pointsFor(RpReason.rideFinished), 55);
      // Not in the table: the offline fallback.
      expect(rc.pointsFor(RpReason.hosted), RpValues.of(RpReason.hosted));
      await rc.loadValues();
      expect(gw.seen.where((s) => s.url.path == '/api/road-cred/values'), hasLength(1));
    });

    test('switch off: no call, the fallback numbers', () async {
      final rc = RoadCredService(_SignedIn(api), featureOn: (_) => false);
      addTearDown(rc.dispose);
      expect(await rc.loadValues(), isNull);
      expect(rc.pointsFor(RpReason.rideFinished), RpValues.of(RpReason.rideFinished));
      expect(gw.seen, isEmpty);
    });

    test('a failed load keeps the fallback', () async {
      gw.on('GET', '/road-cred/values', 500, {'error': 'boom'});
      final rc = RoadCredService(_SignedIn(api), featureOn: (_) => true);
      addTearDown(rc.dispose);
      expect(await rc.loadValues(), isNull);
      expect(rc.pointsFor(RpReason.rideFinished), RpValues.of(RpReason.rideFinished));
    });

    test('club road points with riders who keep theirs private', () async {
      gw.on('GET', '/crews/$_crew/road-cred', 200, {
        'ok': true,
        'crewId': _crew,
        'level': {'n': 2, 'name': 'Road crew'},
        'counters': {'groupRides': 3, 'km': 400},
        'roadPoints': {'total': 12840, 'month': 900, 'countedMembers': 9, 'hiddenMembers': 3},
      });
      final rc = RoadCredService(_SignedIn(api), featureOn: (_) => true);
      addTearDown(rc.dispose);
      final ClubRoadCred? c = await rc.clubRoadCred(_crew);
      expect(c!.roadPoints!.total, 12840);
      expect(c.roadPoints!.hiddenLine, '3 riders keep their points private');
    });
  });

  group('stay review fields', () {
    const stay = StayFields(room: StayRoom.plenty, parking: StayParking.coveredGate, again: StayAgain.yes);

    Future<Object?> submit(PoiCategory category, {bool v2 = true}) async {
      gw.on('POST', '/places/reviews', 200, {'ok': true, 'review': {'reviewId': 'r1', 'rating': 5}});
      final s = PlaceReviewService(_SignedIn(api), loadPrefs: false, featureOn: (id) => v2 && id == FeatureFlagsService.reviewsV2Flag);
      addTearDown(s.dispose);
      await s.submit(place: PlacePoi(id: 'p1', lat: 17, lng: 78, category: category), rating: 5, stay: stay);
      return (gw.last('POST').json as Map)['stay'];
    }

    test('a stay sends the gateway names and values', () async {
      expect(await submit(PoiCategory.stay), {'roomForRiders': 'plenty', 'bikesSlept': 'inside_covered', 'stayAgain': 'yes'});
    });

    test('not a stay, or reviewsV2 off: no stay field', () async {
      expect(await submit(PoiCategory.food), isNull);
      expect(await submit(PoiCategory.stay, v2: false), isNull);
    });

    test('read back, unknown values dropped', () {
      final f = StayFields.fromJson({'roomForRiders': 'tight', 'bikesSlept': 'garage', 'stayAgain': 'no'})!;
      expect(f.room, StayRoom.tight);
      expect(f.parking, isNull);
      expect(f.again, StayAgain.no);
      expect(StayFields.fromJson({'bikesSlept': 'garage'}), isNull);
    });
  });

  group('pure club fields', () {
    test('cover framing: view → crop → view round trip, clamped to the picture', () {
      const w = 390.0, h = 150.0;
      for (final c in [CoverCrop.centre, CoverCrop.clamped(2, 0.3, 0.7), CoverCrop.clamped(3, 0.8, 0.2)]) {
        final v = c.toView(w, h);
        final back = CoverCrop.fromView(scale: v.scale, tx: v.tx, ty: v.ty, w: w, h: h);
        expect(back.zoom, closeTo(c.zoom, 1e-3));
        expect(back.x, closeTo(c.x, 1e-3));
        expect(back.y, closeTo(c.y, 1e-3));
      }
      final edge = CoverCrop.clamped(2, 0, 1);
      expect(edge.x, 0.25);
      expect(edge.y, 0.75);
      expect(CoverCrop.clamped(20, 0.5, 0.5).zoom, CoverCrop.maxZoom);
      expect(CoverCrop.clamped(0.2, 0.9, 0.5).x, 0.5);
    });

    test('ring text and look JSON', () {
      expect(ClubLook.ringProblem('A' * 29), isNotNull);
      expect(ClubLook.ringProblem('DECCAN RIDERS'), isNull);
      expect(ClubLook.fromJson({'stampInk': 'purple', 'accent': 'night'}).ink, isNull);
      expect(ClubLook.fromJson({'stampInk': 'purple', 'accent': 'night'}).accent, ClubAccent.night);
      expect(ClubLook.none.isDefault, isTrue);
    });

    test('house rules draft: add, move, remove, cap of 10', () {
      var d = HouseRulesDraft(const ['a', 'b', 'c']);
      d = d.move(2, -1);
      expect(d.rules, ['a', 'c', 'b']);
      d = d.removeAt(0);
      expect(d.rules, ['c', 'b']);
      for (var i = 0; i < 20; i++) {
        d = d.add('r$i');
      }
      expect(d.rules, hasLength(ClubHouseRules.maxRules));
      expect(d.full, isTrue);
    });

    test('values table: variable reasons and negative points fall back', () {
      final t = RpValueTable.fromJson({
        'values': [
          {'reason': 'takeback', 'points': null, 'variable': true},
          {'reason': 'hosted', 'points': -5},
          {'reason': 'review', 'points': 12},
        ],
      })!;
      expect(t.pointsOf(RpReason.review), 12);
      expect(t.pointsOf(RpReason.hosted), isNull);
      expect(RpValueTable.fromJson({'values': 'x'}), isNull);
    });
  });
}
