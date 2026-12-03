// v3.62 wave 2 club and community fixtures, shaped like the gateway's answers (crew_routes.js crewView / memberView,
// community_routes.js summaryOf / requests / rides, the join-rules and eligibility routes, road_cred.js clubView and
// crewLeaderboard). Reuses the wave 1 Road cred fixtures.
import 'package:coroute_app/data/services/api_client.dart';

import '../road_cred/road_cred_fixtures.dart';

const String kClub = 'cr_deccan01';
const String kOther = 'cr_ghats001';

Map<String, Object?> crewDetail({String role = 'ADMIN'}) => {
      'ok': true,
      'crew': {
        'crewId': kClub,
        'name': 'Deccan Riders Club',
        'description': 'Weekend rides around Hyderabad. Easy pace, everyone welcome, beginners too. We stop every hour and ride as one group.',
        'club': null,
        'memberCount': 4,
        'createdAt': kNow - 270 * 86400000,
        'visibility': 'private',
        'photoUrl': null,
        'settings': {'membersCanCreatePolls': true},
        'myRole': role,
        'canInvite': role != 'MEMBER',
        'canCreatePoll': true,
      },
      'members': [
        {'username': 'sai.r', 'displayName': 'Sai', 'avatarUrl': null, 'role': role == 'ADMIN' ? 'MEMBER' : 'ADMIN', 'joinedAt': kNow - 9000},
        {'username': 'arjun_sweeps', 'displayName': 'Arjun', 'avatarUrl': null, 'role': 'CO_ADMIN', 'joinedAt': kNow - 8000},
        {'username': 'karthik.rides', 'displayName': 'Karthik', 'avatarUrl': null, 'role': role, 'joinedAt': kNow - 7000},
        {'username': 'priya.on.wheels', 'displayName': 'Priya', 'avatarUrl': null, 'role': 'MEMBER', 'joinedAt': kNow - 6000},
      ],
      'invites': [],
    };

/// v3.62 round 2: the same crew with the club fields the gateway adds while `redesignV362` is on (look, cover,
/// house rules that must be accepted, my acceptance) and the pinned chat message at the top level.
Map<String, Object?> crewDetailV362({String role = 'ADMIN', bool accepted = true, bool pinned = true}) {
  final base = crewDetail(role: role);
  return {
    ...base,
    'crew': {
      ...(base['crew'] as Map<String, Object?>),
      'look': {'stampInk': 'rust', 'ringText': 'DECCAN · HYDERABAD', 'accent': 'night'},
      'city': 'Hyderabad',
      'houseRules': {
        'rules': ['Helmets and gloves on, every ride.', 'Wait at every turn for the rider behind you.', 'No racing on public roads.'],
        'requireAccept': true,
        'updatedAt': kNow - 86400000,
      },
      'rulesAcceptedAt': accepted ? kNow - 3600000 : 0,
      'rulesAccepted': accepted,
      'canEditClub': role != 'MEMBER',
    },
    if (pinned)
      'pinned': {
        'messageId': 'msg_77',
        'text': 'Sunday ride: meet at Gachibowli flyover 5:30 am sharp. Full tank please.',
        'at': kNow - 7200000,
        'from': {'username': 'sai.r', 'displayName': 'Sai'},
        'pinnedAt': kNow - 3600000,
        'pinnedBy': 'sai.r',
      },
  };
}

/// A club that asks riders to accept its house rules before joining (the preview a rider who is not in sees).
Map<String, Object?> otherCommunityWithRules() {
  final base = otherCommunity();
  return {
    ...base,
    'community': {
      ...(base['community'] as Map<String, Object?>),
      'houseRules': {'rules': ['Helmets on, always.', 'Ride your own pace.'], 'requireAccept': true, 'updatedAt': kNow},
    },
  };
}

/// Join requests with "Meets N of M" and the house-rules tick.
Map<String, Object?> requestsV362() => {
      'ok': true,
      'requests': [
        {'username': 'vikram.n', 'displayName': 'Vikram', 'avatarUrl': null, 'createdAt': kNow, 'eligibility': {'meets': 4, 'of': 4, 'qualifies': true}, 'rulesAccepted': true},
        {'username': 'meghana.k', 'displayName': 'Meghana', 'avatarUrl': null, 'createdAt': kNow, 'eligibility': {'meets': 2, 'of': 4, 'qualifies': false}, 'rulesAccepted': false},
      ],
    };

/// The club's Road points with riders who keep theirs private.
Map<String, Object?> clubCredV362() => {
      ...clubCred(),
      'roadPoints': {'total': 12840, 'month': 2210, 'countedMembers': 9, 'hiddenMembers': 3},
    };

/// Discover rows with the round 2 extras.
Map<String, Object?> discoverV362() => {
      'ok': true,
      'communities': [
        {'crewId': kOther, 'name': 'Ghat Hoppers Club', 'description': '', 'visibility': 'public', 'photoUrl': null, 'memberCount': 86, 'club': false, 'status': 'NONE', 'city': 'Hyderabad', 'friendsHere': 3, 'ridesLast30Days': 6, 'look': {'stampInk': 'gold', 'accent': 'sunrise'}},
        {'crewId': 'cr_lake0001', 'name': 'Lake Loop Riders', 'description': '', 'visibility': 'private', 'photoUrl': null, 'memberCount': 18, 'club': false, 'status': 'REQUESTED', 'city': 'Hyderabad'},
      ],
    };

/// Every round 2 answer at once (club fields, rules, pinned message, requests, points, discover extras).
Map<String, Object?> v362Answers() => {
      'GET /crews/$kClub': crewDetailV362(),
      'GET /crews/$kClub/requests': requestsV362(),
      'GET /crews/$kClub/road-cred': clubCredV362(),
      'GET /communities/discover': discoverV362(),
      'GET /communities/$kOther': otherCommunityWithRules(),
      'GET /crews/$kClub/join-rules': {'ok': true, 'rules': {'minLevel': 3, 'minKm': 2000}, 'canEdit': true},
      'GET /chats/cc_deccan01/messages': {
        'ok': true,
        'chat': {'chatId': 'cc_deccan01', 'kind': 'crew', 'title': 'Deccan Riders Club', 'canSend': true},
        'messages': [
          {'messageId': 'msg_1', 'chatId': 'cc_deccan01', 'text': 'Who is in for Sunday?', 'at': kNow - 9000, 'from': {'username': 'arjun_sweeps', 'displayName': 'Arjun'}},
          {'messageId': 'msg_2', 'chatId': 'cc_deccan01', 'text': 'Fuel stop at Shamshabad.', 'at': kNow - 8000, 'from': {'username': 'sai.r', 'displayName': 'Sai'}},
        ],
      },
    };

Map<String, Object?> clubCred() => {
      ...clubView(),
      'crewId': kClub,
      'challenges': [
        {'id': 'club_all_home_20', 'scope': 'club', 'title': 'Club: 20 group rides with everyone home this month', 'progress': {'done': 13, 'total': 20}, 'endsInDays': 12, 'crewId': kClub, 'crewName': 'Deccan Riders Club', 'joined': false},
      ],
    };

/// The asking rider qualifies (4 of 4).
Map<String, Object?> eligibilityMet() => {
      'ok': true,
      'crewId': kClub,
      'member': false,
      'rules': {'minLevel': 2, 'minKm': 1000, 'minRides': 10, 'badgeIds': ['ghats_explorer'], 'leadMinLevel': 4, 'allowApprovalOverride': true},
      'qualifies': true,
      'met': [
        {'key': 'minLevel', 'ok': true},
        {'key': 'minKm', 'ok': true},
        {'key': 'minRides', 'ok': true},
        {'key': 'badge:ghats_explorer', 'ok': true},
      ],
      'missing': [],
      'canLead': false,
      'allowApprovalOverride': true,
    };

/// One km gap: "Almost there, 340 km to go".
Map<String, Object?> eligibilityMissing({bool approval = true}) => {
      'ok': true,
      'crewId': kOther,
      'member': false,
      'rules': {'minLevel': 3, 'minKm': 4000, 'badgeIds': ['ghats_explorer'], 'allowApprovalOverride': approval},
      'qualifies': false,
      'met': [
        {'key': 'minLevel', 'ok': true},
        {'key': 'minKm', 'ok': false},
        {'key': 'badge:ghats_explorer', 'ok': true},
      ],
      'missing': [
        {'key': 'minKm', 'need': 4000, 'have': 3660},
      ],
      'canLead': true,
      'allowApprovalOverride': approval,
    };

Map<String, Object?> otherCommunity({String status = 'NONE'}) => {
      'ok': true,
      'community': {'crewId': kOther, 'name': 'Ghat Hoppers Club', 'description': 'Long ghat roads, weekends.', 'visibility': 'public', 'photoUrl': null, 'memberCount': 86, 'club': false, 'status': status, 'myRole': null},
      'members': [
        {'username': 'meera.rides', 'displayName': 'Meera', 'avatarUrl': null, 'role': 'ADMIN', 'joinedAt': kNow},
      ],
      'rides': [],
    };

Map<String, Object?> discover() => {
      'ok': true,
      'communities': [
        {'crewId': kOther, 'name': 'Ghat Hoppers Club', 'description': '', 'visibility': 'public', 'photoUrl': null, 'memberCount': 86, 'club': false, 'status': 'NONE'},
        {'crewId': 'cr_souls001', 'name': 'Srisailam Souls', 'description': '', 'visibility': 'private', 'photoUrl': null, 'memberCount': 240, 'club': false, 'status': 'NONE'},
        {'crewId': 'cr_lake0001', 'name': 'Lake Loop Riders', 'description': '', 'visibility': 'private', 'photoUrl': null, 'memberCount': 18, 'club': false, 'status': 'REQUESTED'},
      ],
    };

Map<String, Object?> myCrews() => {
      'ok': true,
      'crews': [
        {'crewId': kClub, 'name': 'Deccan Riders Club', 'description': '', 'memberCount': 4, 'myRole': 'ADMIN', 'openPolls': 1, 'pendingVotes': 1, 'visibility': 'private'},
        {'crewId': 'cr_owls0001', 'name': 'Night Owls', 'description': '', 'memberCount': 7, 'myRole': 'MEMBER', 'openPolls': 0, 'pendingVotes': 0, 'visibility': 'public'},
      ],
      'invites': [
        {'inviteId': 'inv1', 'crewId': 'cr_ghatroad', 'crewName': 'Ghat Road Gang', 'description': '', 'memberCount': 12, 'invitedBy': {'username': 'ravi'}, 'createdAt': kNow, 'expiresAt': kNow + 86400000},
      ],
    };

/// An ApiClient answering from a table like the wave 1 fake, with a 404 ApiException for unknown reads (so a
/// club I am not in falls back to the community view) and PATCH recorded too. v3.62 round 2: [refusals] answer a
/// write ('METHOD /path') with the gateway's error (once each, unless [keepRefusing]), and PATCH answers [patchAnswer].
class FakeClubApi extends FakeRcApi {
  FakeClubApi({Map<String, Object?>? extra, this.patchAnswer}) : super(answers: {...FakeRcApi.defaultAnswers(), ...defaultClubAnswers(), ...?extra});

  final Map<String, ApiException> refusals = {};
  bool keepRefusing = false;
  Object? patchAnswer;

  void _refuse(String method, String path) {
    final key = '$method ${path.split('?').first}';
    final e = keepRefusing ? refusals[key] : refusals.remove(key);
    if (e != null) throw e;
  }

  @override
  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) {
    if (refusals.isNotEmpty) {
      calls.add('POST $path${body == null ? '' : ' $body'}');
      try {
        _refuse('POST', path);
      } catch (e) {
        return Future.error(e);
      }
      calls.removeLast();
    }
    return super.post(path, body, timeout, auth);
  }

  @override
  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) {
    if (refusals.isNotEmpty) {
      calls.add('PUT $path${body == null ? '' : ' $body'}');
      try {
        _refuse('PUT', path);
      } catch (e) {
        return Future.error(e);
      }
      calls.removeLast();
    }
    return super.put(path, body, timeout);
  }

  static Map<String, Object?> defaultClubAnswers() => {
        'GET /crews': myCrews(),
        'GET /crews/$kClub': crewDetail(),
        'GET /crews/$kClub/polls': {'ok': true, 'polls': []},
        'GET /crews/$kClub/leaderboard': leaderboard(),
        'GET /crews/$kClub/road-cred': clubCred(),
        'GET /crews/$kClub/eligibility': {...eligibilityMet(), 'member': true},
        'GET /crews/$kClub/requests': {
          'ok': true,
          'requests': [
            {'username': 'vikram.n', 'displayName': 'Vikram', 'avatarUrl': null, 'createdAt': kNow},
          ],
        },
        'GET /crews/$kClub/rides': {'ok': true, 'rides': [], 'canHost': true},
        'GET /communities/$kOther': otherCommunity(),
        'GET /crews/$kOther/eligibility': eligibilityMissing(),
        'GET /crews/$kOther/rides': {'ok': true, 'rides': [], 'canHost': false},
        'GET /communities/discover': discover(),
        'GET /clubs': {'ok': true, 'clubs': [], 'invites': []},
        'PUT /crews/$kClub/join-rules': {'ok': true, 'rules': {}, 'wouldQualify': {'qualify': 3, 'members': 4}},
      };

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) async {
    final key = 'GET ${path.split('?').first}';
    if (!answers.containsKey(key) && !fail) {
      calls.add(key);
      throw const ApiException(404, 'Not found');
    }
    return super.get(path, timeout: timeout);
  }

  @override
  Future<dynamic> patch(String path, Object? body) async {
    calls.add('PATCH $path $body');
    _refuse('PATCH', path);
    return patchAnswer ?? {'ok': true};
  }
}
