import 'package:flutter/foundation.dart';

import '../../domain/social/club_fields.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

String? _avatar(Object? v) {
  final s = v?.toString() ?? '';
  return s.startsWith('/api/avatars/') ? s : null;
}

int _i(Object? v) => v is num ? v.toInt() : 0;

/// A rider card (username, first name, picture).
@immutable
class RiderCard {
  final String username;
  final String displayName;
  final String? avatarUrl;
  const RiderCard({required this.username, this.displayName = '', this.avatarUrl});
  factory RiderCard.fromJson(Map m) => RiderCard(username: m['username']?.toString() ?? '', displayName: m['displayName']?.toString() ?? '', avatarUrl: _avatar(m['avatarUrl']));
}

/// A community as anyone sees it (GET /communities/discover and /communities/:id).
@immutable
class CommunitySummary {
  final String crewId;
  final String name;
  final String description;
  final String visibility;
  final String? photoUrl;
  final int memberCount;
  final bool club;

  /// MEMBER | REQUESTED | NONE
  final String status;

  /// v3.62 (redesignV362; left out by the gateway while off): the stamp look, city and cover, and on discover rows of
  /// public clubs and my own clubs only, friends in it and hosted rides in the last 30 days (null when not sent,
  /// never shown as 0). `houseRules` comes on GET /communities/:id so a rider can read them before joining.
  final ClubLook look;
  final String? city;
  final String? coverUrl;
  final int? friendsHere;
  final int? ridesLast30Days;
  final ClubHouseRules houseRules;
  const CommunitySummary({
    required this.crewId,
    required this.name,
    this.description = '',
    this.visibility = 'private',
    this.photoUrl,
    this.memberCount = 0,
    this.club = false,
    this.status = 'NONE',
    this.look = ClubLook.none,
    this.city,
    this.coverUrl,
    this.friendsHere,
    this.ridesLast30Days,
    this.houseRules = ClubHouseRules.none,
  });
  bool get isPublic => visibility == 'public';
  factory CommunitySummary.fromJson(Map m) => CommunitySummary(
        crewId: m['crewId']?.toString() ?? '',
        name: m['name']?.toString() ?? '',
        description: m['description']?.toString() ?? '',
        visibility: m['visibility']?.toString() == 'public' ? 'public' : 'private',
        photoUrl: _avatar(m['photoUrl']),
        memberCount: _i(m['memberCount']),
        club: m['club'] == true,
        status: m['status']?.toString() ?? 'NONE',
        look: ClubLook.fromJson(m['look']),
        city: m['city'] is String && (m['city'] as String).trim().isNotEmpty ? (m['city'] as String).trim() : null,
        coverUrl: _avatar(m['coverUrl']),
        friendsHere: m['friendsHere'] is num ? (m['friendsHere'] as num).toInt() : null,
        ridesLast30Days: m['ridesLast30Days'] is num ? (m['ridesLast30Days'] as num).toInt() : null,
        houseRules: ClubHouseRules.fromJson(m['houseRules']),
      );
}

/// v3.62 a join request as the admins see it: the rider, when asked, and (switches on) "Meets N of M" and whether the
/// rider accepted the house rules. Counts only, never the rider's numbers.
@immutable
class JoinRequestRow {
  final RiderCard card;
  final int createdAt;
  final RequestEligibility? eligibility;
  final bool? rulesAccepted;
  const JoinRequestRow({required this.card, this.createdAt = 0, this.eligibility, this.rulesAccepted});
  factory JoinRequestRow.fromJson(Map m) => JoinRequestRow(
        card: RiderCard.fromJson(m),
        createdAt: _i(m['createdAt']),
        eligibility: RequestEligibility.fromJson(m['eligibility']),
        rulesAccepted: m['rulesAccepted'] is bool ? m['rulesAccepted'] as bool : null,
      );
}

/// v3.62 the answer of a join: MEMBER | REQUESTED, or a refusal (409 RULES_NOT_ACCEPTED carries the house rules).
@immutable
class JoinOutcome {
  final String? status;
  final ClubFieldError? error;
  const JoinOutcome({this.status, this.error});
  bool get needsRules => error?.code == 'RULES_NOT_ACCEPTED';
}

/// A ride a community admin planned; members answer Interested or Not interested.
@immutable
class CommunityRide {
  final String rideId;
  final String title;
  final String meetName;
  final String destName;
  final String notes;
  final int startAt;
  final String when;
  final String status;
  final bool past;
  final RiderCard? host;
  final int interestedCount;
  final int notInterestedCount;
  final List<RiderCard> interested;
  final String? myAnswer;
  final bool canEdit;

  /// v3.62 club-hosted rides (`clubRidesV2`): a club ride, shown by the club ride cards instead of this list.
  final bool clubRide;
  const CommunityRide({
    required this.rideId,
    required this.title,
    required this.meetName,
    this.destName = '',
    this.notes = '',
    required this.startAt,
    this.when = '',
    this.status = 'PLANNED',
    this.past = false,
    this.host,
    this.interestedCount = 0,
    this.notInterestedCount = 0,
    this.interested = const [],
    this.myAnswer,
    this.canEdit = false,
    this.clubRide = false,
  });
  bool get cancelled => status == 'CANCELLED';
  factory CommunityRide.fromJson(Map m) => CommunityRide(
        rideId: m['rideId']?.toString() ?? '',
        title: m['title']?.toString() ?? '',
        meetName: m['meetName']?.toString() ?? '',
        destName: m['destName']?.toString() ?? '',
        notes: m['notes']?.toString() ?? '',
        startAt: _i(m['startAt']),
        when: m['when']?.toString() ?? '',
        status: m['status']?.toString() ?? 'PLANNED',
        past: m['past'] == true,
        host: m['host'] is Map ? RiderCard.fromJson(m['host'] as Map) : null,
        interestedCount: _i(m['interestedCount']),
        notInterestedCount: _i(m['notInterestedCount']),
        interested: m['interested'] is List ? (m['interested'] as List).whereType<Map>().map(RiderCard.fromJson).toList() : const [],
        myAnswer: m['myAnswer']?.toString(),
        canEdit: m['canEdit'] == true,
        clubRide: m['clubRide'] == true,
      );
}

/// GET /communities/:id: the summary, and for a public community (or a member) members and rides.
@immutable
class CommunityView {
  final CommunitySummary summary;
  final List<(RiderCard, String)> members; // card, role
  final List<CommunityRide> rides;
  final bool open;
  const CommunityView({required this.summary, this.members = const [], this.rides = const [], this.open = false});
}

/// v3.60 communities (gateway/src/community_routes.js): find and join public / private communities, join
/// requests, the community picture and hosted rides with interest answers. Crews_service.dart keeps the member
/// view (members, polls, roles).
class CommunitiesService {
  CommunitiesService(this._api);
  final ApiClient _api;

  static const String ridesFlag = 'communityRides';

  String _c(String id) => Uri.encodeComponent(id);

  Future<String?> _act(Future<dynamic> Function() call) async {
    try {
      await call();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach CoRoute. Try again.';
    }
  }

  /// GET /communities/discover. v3.62: `city` and `sort` are sent only with `redesignV362` on (the gateway ignores them
  /// while off, and answers 400 BAD_SORT for a sort it does not know); the default sort is left out.
  Future<List<CommunitySummary>> discover({String q = '', String city = '', DiscoverSort sort = DiscoverSort.members}) async {
    final v362 = FeatureFlagsService.on(FeatureFlagsService.redesignV362Flag);
    final params = <String>[
      if (q.trim().isNotEmpty) 'q=${Uri.encodeQueryComponent(q.trim())}',
      if (v362 && city.trim().isNotEmpty) 'city=${Uri.encodeQueryComponent(city.trim())}',
      if (v362 && sort != DiscoverSort.members) 'sort=${sort.wire}',
    ];
    final res = await _api.get('/communities/discover${params.isEmpty ? '' : '?${params.join('&')}'}');
    final list = res is Map ? res['communities'] : null;
    return list is List ? list.whereType<Map>().map(CommunitySummary.fromJson).toList() : const [];
  }

  Future<CommunityView> view(String crewId) async {
    final res = await _api.get('/communities/${_c(crewId)}');
    final m = res is Map ? res : const {};
    final members = <(RiderCard, String)>[];
    if (m['members'] is List) {
      for (final x in (m['members'] as List).whereType<Map>()) {
        members.add((RiderCard.fromJson(x), x['role']?.toString() ?? 'MEMBER'));
      }
    }
    return CommunityView(
      summary: CommunitySummary.fromJson(m['community'] is Map ? m['community'] as Map : const {}),
      members: members,
      rides: m['rides'] is List ? (m['rides'] as List).whereType<Map>().map(CommunityRide.fromJson).toList() : const [],
      open: m['members'] is List,
    );
  }

  /// Joins a public community or asks to join a private one. Returns (status MEMBER | REQUESTED, error).
  Future<(String?, String?)> join(String crewId) async {
    try {
      final res = await _api.post('/communities/${_c(crewId)}/join');
      return (res is Map ? res['status']?.toString() : null, null);
    } on ApiException catch (e) {
      return (null, e.message);
    } catch (_) {
      return (null, 'Could not reach CoRoute. Try again.');
    }
  }

  /// v3.62 join with the house rules: `{acceptRules: true}` once the rider ticked "I have read the rules" (sent only
  /// with `redesignV362` on). A 409 RULES_NOT_ACCEPTED comes back with the rules to show ([JoinOutcome.needsRules]).
  Future<JoinOutcome> joinClub(String crewId, {bool acceptRules = false}) async {
    final send = acceptRules && FeatureFlagsService.on(FeatureFlagsService.redesignV362Flag);
    try {
      final res = await (send ? _api.post('/communities/${_c(crewId)}/join', const {'acceptRules': true}) : _api.post('/communities/${_c(crewId)}/join'));
      return JoinOutcome(status: res is Map ? res['status']?.toString() : null);
    } on ApiException catch (e) {
      return JoinOutcome(error: e.statusCode == 0 ? ClubFieldError(e.message) : ClubFieldError.from(status: e.statusCode, code: e.code, reason: e.reason, body: e.body, fallback: e.message));
    } catch (_) {
      return const JoinOutcome(error: ClubFieldError('Could not reach CoRoute. Try again.'));
    }
  }

  Future<String?> cancelRequest(String crewId) => _act(() => _api.delete('/communities/${_c(crewId)}/join'));

  Future<List<(RiderCard, int)>> requests(String crewId) async {
    final res = await _api.get('/crews/${_c(crewId)}/requests');
    final list = res is Map ? res['requests'] : null;
    return list is List ? [for (final m in list.whereType<Map>()) (RiderCard.fromJson(m), _i(m['createdAt']))] : const [];
  }

  /// v3.62 the same list with "Meets N of M" (switch `clubJoinRules`, when the club has join rules) and whether the
  /// rider accepted the house rules (switch `redesignV362`), as the gateway sends them.
  Future<List<JoinRequestRow>> requestRows(String crewId) async {
    final res = await _api.get('/crews/${_c(crewId)}/requests');
    final list = res is Map ? res['requests'] : null;
    return list is List ? [for (final m in list.whereType<Map>()) JoinRequestRow.fromJson(m)] : const [];
  }

  Future<String?> decide(String crewId, String username, bool approve) =>
      _act(() => _api.post('/crews/${_c(crewId)}/requests/${Uri.encodeComponent(username)}/${approve ? 'approve' : 'decline'}'));

  Future<String?> setPhoto(String crewId, Uint8List bytes, String mime) => _act(() => _api.postBytes('/crews/${_c(crewId)}/photo', bytes, mime));
  Future<String?> removePhoto(String crewId) => _act(() => _api.delete('/crews/${_c(crewId)}/photo'));

  Future<(List<CommunityRide>, bool)> rides(String crewId) async {
    final res = await _api.get('/crews/${_c(crewId)}/rides');
    final m = res is Map ? res : const {};
    final list = m['rides'] is List ? (m['rides'] as List).whereType<Map>().map(CommunityRide.fromJson).toList() : <CommunityRide>[];
    return (list, m['canHost'] == true);
  }

  Future<String?> createRide(String crewId, {required String title, required String meetName, String destName = '', String notes = '', required DateTime startAt}) =>
      _act(() => _api.post('/crews/${_c(crewId)}/rides', {
            'title': title.trim(),
            'meetName': meetName.trim(),
            'destName': destName.trim(),
            'notes': notes.trim(),
            'startAt': startAt.millisecondsSinceEpoch,
          }));

  Future<String?> updateRide(String crewId, String rideId, {String? title, String? meetName, String? destName, String? notes, DateTime? startAt}) =>
      _act(() => _api.patch('/crews/${_c(crewId)}/rides/${_c(rideId)}', {
            if (title != null) 'title': title.trim(),
            if (meetName != null) 'meetName': meetName.trim(),
            if (destName != null) 'destName': destName.trim(),
            if (notes != null) 'notes': notes.trim(),
            if (startAt != null) 'startAt': startAt.millisecondsSinceEpoch,
          }));

  Future<String?> cancelRide(String crewId, String rideId) => _act(() => _api.delete('/crews/${_c(crewId)}/rides/${_c(rideId)}'));

  /// Interested (true) or not interested (false).
  Future<String?> answer(String crewId, String rideId, bool interested) =>
      _act(() => _api.post('/crews/${_c(crewId)}/rides/${_c(rideId)}/answer', {'answer': interested ? 'INTERESTED' : 'NOT_INTERESTED'}));
}
