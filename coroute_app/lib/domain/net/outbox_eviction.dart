/// v3.57.4 ride survivability: which waiting message to drop when the offline outbox is full.
///
/// Before: the first CHAT, else simply the OLDEST message, which after a long dead zone could be a rider-down
/// report, an "I'm OK" check-in or an answer to a call for help. Now the least important kind goes first and a
/// safety message is only ever dropped when nothing else is left (then the oldest of the least critical kind).
///
/// Pure. Tests: test/ride_survivability_3574_test.dart.
class OutboxEviction {
  const OutboxEviction._();

  /// Lower = dropped first. Kinds not listed count as [_normal].
  static const Map<String, int> _rank = {
    'WAVE': 0,
    'CHAT': 1,
    'ROAD_HAZARD': 2,
    'STOP_VISITED': 3,
    'STATUS': 3,
    'PILLION_SEAT': 4,
    'PILLION_UNSEAT': 4,
    'ROLE_AUTO': 4,
    'ROLE_SET': 4,
    'ROLE_SWAP': 4,
    'SWAP_REQUEST': 4,
    'SWAP_ANSWER': 4,
    'SEAT_CHANGE_ASK': 4,
    'SEAT_CHANGE_ANSWER': 4,
    // Safety: kept as long as anything else can go.
    'TRIP_STATUS': 8,
    'NET_REPORT_FALSE': 8,
    'WAIT': 9,
    'SOS_RESPOND': 10,
    'ASSIST_ANSWER': 10,
    'CHECK_IN': 11,
    'REPORT_DOWN': 12,
  };
  static const int _normal = 5;

  static int rankOf(String type) => _rank[type] ?? _normal;

  /// True for the kinds that are never dropped while a non-safety message is waiting.
  static bool isSafety(String type) => rankOf(type) >= 8;

  /// Index of the message to drop from [types] (oldest first), or -1 when the list is empty.
  static int indexToDrop(List<String> types) {
    var best = -1;
    var bestRank = 1 << 30;
    for (var i = 0; i < types.length; i++) {
      final r = rankOf(types[i]);
      if (r < bestRank) {
        bestRank = r;
        best = i; // the first (oldest) of the lowest rank
      }
    }
    return best;
  }
}
