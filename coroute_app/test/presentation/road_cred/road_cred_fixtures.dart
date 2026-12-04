// v3.62 Road cred test fixtures, shaped exactly like the gateway's answers (gateway/src/road_cred.js meView, history,
// challengesFor, cardFor, crewLeaderboard, clubView and road_cred_routes.js, with the `ok: true` wrapper).
import 'dart:typed_data';

import 'package:coroute_app/data/services/api_client.dart';

const int kNow = 1764700000000; // 2 Dec 2025, any fixed time

Map<String, Object?> meView({bool fresh = false}) => {
      'ok': true,
      'level': {
        'n': 3,
        'name': 'Pack rider',
        'next': {
          'n': 4,
          'name': 'Road captain',
          'needs': [
            {'key': 'km', 'have': 3660, 'need': 5000},
            {'key': 'rides', 'have': 41, 'need': 50},
            {'key': 'ledOrSwept', 'have': 3, 'need': 5},
          ],
        },
      },
      'roadPoints': fresh ? 0 : 2140,
      'streakWeeks': fresh ? 0 : 5,
      'counters': fresh ? {'km': 0, 'rides': 0, 'groupRides': 0, 'ledOrSwept': 0, 'multiDay': 0} : {'km': 3660, 'rides': 41, 'groupRides': 27, 'ledOrSwept': 3, 'multiDay': 1},
      'badges': fresh
          ? [
              {'id': 'km5000', 'tier': 'epic', 'hint': 'Something waits past 5,000 km', 'state': 'locked', 'progress': {'done': 0, 'total': 5000}, 'earnedAt': null, 'revealSeen': false, 'pinned': false},
            ]
          : [
              {'id': 'km100_ride', 'tier': 'common', 'hint': 'One ride of 100 km, start to finish', 'state': 'earned', 'progress': {'done': 100, 'total': 100}, 'earnedAt': kNow - 86400000, 'revealSeen': true, 'pinned': true, 'name': '100 km club'},
              {'id': 'sunrise', 'tier': 'common', 'hint': 'A ride that starts before 6:30 am', 'state': 'earned', 'progress': {'done': 1, 'total': 1}, 'earnedAt': kNow, 'revealSeen': true, 'pinned': false, 'name': 'Sunrise rider'},
              {'id': 'ghats_explorer', 'tier': 'rare', 'hint': 'Ride 3 ghat roads', 'state': 'earned', 'progress': {'done': 3, 'total': 3}, 'earnedAt': kNow, 'revealSeen': false, 'pinned': false, 'name': 'Ghats explorer'},
              {'id': 'sweeper', 'tier': 'rare', 'hint': 'Sweep a group ride', 'state': 'progress', 'progress': {'done': 0, 'total': 1}, 'earnedAt': null, 'revealSeen': false, 'pinned': false, 'name': 'Sweeper'},
              // Mystery: no name from the gateway (and the phone hides one even if it came).
              {'id': 'km5000', 'tier': 'epic', 'hint': 'Something waits past 5,000 km', 'state': 'progress', 'progress': {'done': 3660, 'total': 5000}, 'earnedAt': null, 'revealSeen': false, 'pinned': false},
              {'id': 'long_hauler', 'tier': 'legendary', 'hint': 'Something waits past 15,000 km', 'state': 'locked', 'progress': {'done': 0, 'total': 15000}, 'earnedAt': null, 'revealSeen': false, 'pinned': false, 'name': 'Long hauler'},
            ],
      'awards': fresh
          ? []
          : [
              {'id': 'sweeper_of_month', 'name': 'Sweeper of the month', 'crewId': 'c1', 'crewName': 'Deccan Riders', 'month': '2025-11', 'line': 'Swept 4 club rides', 'at': kNow},
            ],
      'unlocks': [
        {'slot': 'shareCard', 'id': 'classic', 'unlocked': true, 'hint': 'Everyone'},
        {'slot': 'shareCard', 'id': 'pack', 'unlocked': true, 'hint': 'Level 2'},
        {'slot': 'stampInk', 'id': 'teal', 'unlocked': true, 'hint': 'Everyone'},
        {'slot': 'stampInk', 'id': 'rust', 'unlocked': true, 'hint': 'Level 3'},
        {'slot': 'stampInk', 'id': 'gold', 'unlocked': false, 'hint': 'Level 6'},
        {'slot': 'cockpitTheme', 'id': 'night', 'unlocked': false, 'hint': 'common patch'},
      ],
      'equipped': {'shareCard': 'classic', 'stampInk': 'teal', 'cockpitTheme': 'default', 'profileFrame': 'none'},
      'privacy': {'level': 'everyone', 'roadPoints': 'friends', 'badges': 'club', 'awards': 'club', 'rideStats': 'me'},
    };

Map<String, Object?> historyPage() => {
      'ok': true,
      'groups': [
        {
          'rideId': 'GRP-1',
          'at': kNow,
          'total': 60,
          'entries': [
            {'at': kNow, 'delta': 50, 'reason': 'ride_finished', 'text': 'Finished ride'},
            {'at': kNow - 1, 'delta': 20, 'reason': 'club_ride', 'text': 'Club ride bonus'},
            {'at': kNow - 2, 'delta': -10, 'reason': 'takeback', 'text': 'Duplicate check-in'},
          ],
        },
        {
          'rideId': null,
          'at': kNow - 5000,
          'total': 70,
          'entries': [
            {'at': kNow - 5000, 'delta': 70, 'reason': 'invite_rode', 'text': 'Invite joined and rode', 'ref': 'inv1'},
          ],
        },
      ],
      'next': kNow - 5000,
    };

Map<String, Object?> challenges() => {
      'ok': true,
      'month': '2025-12',
      'challenges': [
        {'id': 'sunrise_3', 'scope': 'me', 'title': 'Ride 3 sunrise routes this month', 'rp': 200, 'joined': true, 'done': false, 'progress': {'done': 1, 'total': 3}, 'endsInDays': 28},
        {'id': 'group_4', 'scope': 'me', 'title': 'Ride 4 group rides this month', 'rp': 120, 'joined': false, 'done': false, 'progress': {'done': 0, 'total': 4}, 'endsInDays': 28},
        {
          'id': 'club_all_home_20',
          'scope': 'club',
          'title': 'Club: 20 group rides with everyone home this month',
          'progress': {'done': 13, 'total': 20},
          'endsInDays': 12,
          'reward': 'Tight pack club patch',
          'crewId': 'c1',
          'crewName': 'Deccan Riders',
          'joined': false,
        },
      ],
      'note': 'No challenge ever asks you to ride faster or farther than is safe.',
    };

Map<String, Object?> riderCard({bool hideAll = false}) => {
      'ok': true,
      'card': {
        'username': 'meera.rides',
        'level': hideAll ? {'hidden': true} : {'n': 4, 'name': 'Road captain'},
        'roadPoints': hideAll ? {'hidden': true} : 640,
        'badges': hideAll
            ? {'hidden': true}
            : [
                {'id': 'sweeper', 'tier': 'rare', 'name': 'Sweeper', 'earnedAt': kNow, 'pinned': true},
                {'id': 'km5000', 'tier': 'epic', 'name': 'Five thousand', 'earnedAt': kNow, 'pinned': false},
              ],
        'awards': {'hidden': true},
        'rideStats': {'hidden': true},
      },
    };

Map<String, Object?> leaderboard() => {
      'ok': true,
      'crewId': 'c1',
      'period': 'week',
      'members': [
        {'username': 'arjun_sweeps', 'level': 5, 'roadPoints': 480, 'badgesCount': 12, 'rank': 1},
        {'username': 'karthik.rides', 'level': 3, 'roadPoints': 330, 'badgesCount': 6, 'rank': 2, 'me': true},
        {'username': 'priya.on.wheels', 'level': 2, 'roadPoints': 240, 'badgesCount': {'hidden': true}, 'rank': 3},
        {'username': 'sai.r', 'level': 5, 'roadPoints': {'hidden': true}, 'badgesCount': 12, 'rank': null},
      ],
      'note': 'Speed never counts. Using SOS or having a crash never lowers anything.',
    };

Map<String, Object?> clubView() => {
      'ok': true,
      'crewId': 'c1',
      'level': {
        'n': 3,
        'name': 'Highway crew',
        'next': {
          'n': 4,
          'name': 'Touring club',
          'needs': [
            {'key': 'groupRides', 'have': 86, 'need': 150},
            {'key': 'km', 'have': 31200, 'need': 50000},
            {'key': 'multiDay', 'have': 2, 'need': 5},
          ],
        },
      },
      'counters': {'groupRides': 86, 'km': 31200, 'multiDay': 2, 'allHomeRate': 0.94},
      'challenges': [],
      'awards': [
        {'id': 'sweeper_of_month', 'name': 'Sweeper of the month', 'month': '2025-12', 'settled': false, 'rider': {'username': 'arjun_sweeps', 'line': 'Swept 4 club rides'}},
        {'id': 'pack_host_of_month', 'name': 'Pack host of the month', 'month': '2025-12', 'settled': false, 'rider': {'hidden': true}},
      ],
    };

/// An ApiClient that answers from a table (method + path without the query), records the calls, and can fail.
class FakeRcApi extends ApiClient {
  FakeRcApi({Map<String, Object?>? answers}) : answers = answers ?? defaultAnswers();
  final List<String> calls = [];
  final Map<String, Object?> answers;
  bool fail = false;

  static Map<String, Object?> defaultAnswers() => {
        'GET /me/road-cred': meView(),
        'GET /me/road-cred/history': historyPage(),
        'GET /me/challenges': challenges(),
        'GET /riders/meera.rides/card': riderCard(),
        'GET /crews/c1/leaderboard': leaderboard(),
        'GET /crews/c1/road-cred': clubView(),
      };

  @override
  bool get hasToken => true;

  Future<dynamic> _answer(String method, String path, [Object? body]) async {
    calls.add('$method $path${body == null ? '' : ' $body'}');
    if (fail) throw Exception('offline');
    final key = '$method ${path.split('?').first}';
    if (answers.containsKey(key)) {
      final a = answers[key];
      // v3.62 a refusal to test (an ApiException answer is thrown, as the real client does).
      if (a is ApiException) throw a;
      return a;
    }
    if (method == 'GET') throw Exception('not found: $key');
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
  // v3.62 Edit profile and "Who sees what" (PATCH /me, PATCH /me/privacy).
  @override
  Future<dynamic> patch(String path, Object? body) => _answer('PATCH', path, body);
  // v3.62 round 2: the club cover upload (the bytes are not recorded, only their length and type).
  @override
  Future<dynamic> postBytes(String path, Uint8List bytes, String contentType, {Duration timeout = const Duration(seconds: 60)}) =>
      _answer('POST', path, '${bytes.length} bytes $contentType');
}
