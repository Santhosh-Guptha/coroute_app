// v3.62 Road points: what earns them, in plain words, for "How Road points work" (Rew_HowItWorks) and the
// "What counts" list in Settings (Set_Rewards).
//
// Pure Dart. The values come from the gateway: `GET /road-cred/values` (gateway build notes, round 2), loaded and
// kept by RoadCredService ([RpValueTable]). The numbers below mirror `POINTS` in gateway/src/road_cred.js and are
// only the offline fallback, used until the table has loaded. The design boards showed other values (+40 pack, +80
// host) and "no missing-rider alerts": the gateway's values and meanings win, because a safety check must never
// cost a point.
import 'rp_ledger.dart';

/// One way to earn Road points.
class RpWay {
  const RpWay(this.reason, this.title, this.sub);
  final RpReason reason;
  final String title;
  final String sub;

  int get points => RpValues.of(reason);

  /// "+50".
  String get amount => fmtRp(points);

  /// v3.62 the amount from the gateway's table when loaded, else the fallback.
  String amountIn(RpValueTable? table) => fmtRp(table?.pointsOf(reason) ?? points);
}

/// One row of `GET /road-cred/values`: `{ reason, points, variable, label, perDayMax, inDailyCap, ride }`.
class RpValue {
  const RpValue({required this.reason, required this.points, this.variable = false, this.label = '', this.perDayMax, this.inDailyCap = false, this.ride = false});
  final String reason;

  /// Null for a variable reason (challenge rewards, take-backs): the value comes from the event.
  final int? points;
  final bool variable;
  final String label;
  final int? perDayMax;
  final bool inDailyCap;
  final bool ride;
}

/// v3.62 `GET /road-cred/values`: the gateway's point values, its daily cap and the level tables' names.
class RpValueTable {
  const RpValueTable({this.values = const {}, this.dailyCap = 300, this.note = ''});
  final Map<String, RpValue> values;
  final int dailyCap;
  final String note;

  /// The gateway's value for [r], or null (not in the table, or variable): callers fall back to [RpValues.of].
  int? pointsOf(RpReason r) {
    final v = values[r.wire];
    if (v == null || v.variable) return null;
    return v.points;
  }

  /// Null when the answer is not a table (the phone keeps its fallback). Negative values are dropped: only a takeback
  /// may take points, and it is variable.
  static RpValueTable? fromJson(Object? j) {
    if (j is! Map || j['values'] is! List) return null;
    final out = <String, RpValue>{};
    for (final x in j['values'] as List) {
      if (x is! Map) continue;
      final reason = x['reason']?.toString() ?? '';
      if (reason.isEmpty) continue;
      final p = x['points'];
      final variable = x['variable'] == true || p == null;
      final points = p is num && p.isFinite ? p.toInt() : null;
      if (!variable && (points == null || points < 0)) continue;
      out[reason] = RpValue(
        reason: reason,
        points: variable ? null : points,
        variable: variable,
        label: x['label']?.toString() ?? '',
        perDayMax: x['perDayMax'] is num ? (x['perDayMax'] as num).toInt() : null,
        inDailyCap: x['inDailyCap'] == true,
        ride: x['ride'] == true,
      );
    }
    if (out.isEmpty) return null;
    final cap = j['dailyCap'] is Map && (j['dailyCap'] as Map)['points'] is num ? ((j['dailyCap'] as Map)['points'] as num).toInt() : 300;
    return RpValueTable(values: out, dailyCap: cap, note: j['note']?.toString() ?? '');
  }
}

class RpValues {
  RpValues._();

  /// Mirror of the gateway's `POINTS` (gateway/src/road_cred.js): the offline fallback for [RpValueTable].
  static const Map<RpReason, int> points = {
    RpReason.rideFinished: 50,
    RpReason.packTogether: 20,
    RpReason.checkinsOnTime: 10,
    RpReason.hosted: 40,
    RpReason.fullPack: 25,
    RpReason.checklistDone: 15,
    RpReason.helpedRider: 60,
    RpReason.inviteRode: 70,
    RpReason.clubRide: 20,
    RpReason.review: 10,
    RpReason.reviewPhoto: 5,
    RpReason.reviewHelpful: 1,
    RpReason.kudosReceived: 5,
    RpReason.voteAward: 10,
    RpReason.setupStep: 5,
  };

  static int of(RpReason r) => points[r] ?? 0;

  /// The full list (Rew_HowItWorks "Ways to earn"), in the gateway's meanings. No speed, no time on the clock.
  static const List<RpWay> ways = [
    RpWay(RpReason.rideFinished, 'Finish a ride', 'Ride at least 1 km in the ride'),
    RpWay(RpReason.packTogether, 'Keep the pack together', 'A group ride where you reached the destination'),
    RpWay(RpReason.checkinsOnTime, 'Check in at every stop', 'Reach every stop your captain planned'),
    RpWay(RpReason.hosted, 'Host a ride', 'You hosted a group ride'),
    RpWay(RpReason.fullPack, 'Everyone reached the destination', 'You hosted, and every rider got there'),
    RpWay(RpReason.checklistDone, 'Pre-ride checklist done', 'Every item ticked before the trip'),
    RpWay(RpReason.helpedRider, 'Help a stuck rider', 'They mark you as the helper afterwards'),
    RpWay(RpReason.inviteRode, 'Invite a rider who rides', 'Counts after their first finished ride'),
    RpWay(RpReason.clubRide, 'Club ride bonus', "On top, when the ride is your club's"),
    RpWay(RpReason.review, 'Review a stop you used', 'Up to 300 points a day from reviews and kudos'),
  ];

  /// The short list in Settings (Set_Rewards "What counts").
  static const List<RpWay> settingsList = [
    RpWay(RpReason.rideFinished, 'Finish a ride', ''),
    RpWay(RpReason.checkinsOnTime, 'Check in at every stop', ''),
    RpWay(RpReason.packTogether, 'Keep the pack together', ''),
    RpWay(RpReason.clubRide, 'Club ride bonus', ''),
    RpWay(RpReason.inviteRode, 'Invite a rider who rides', ''),
  ];

  /// "What never counts" (Rew_HowItWorks).
  static const List<String> neverCounts = [
    'Speed. Riding faster never adds a single point.',
    'Repeat check-ins. One check-in per stop. Doubles are taken back.',
  ];
}
