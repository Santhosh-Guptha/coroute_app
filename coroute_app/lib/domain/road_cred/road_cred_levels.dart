// v3.62 Road cred: rider and club level ladders (docs/design/v3.62_redesign/CONTRACT_v3.62.md, "Levels").
//
// Pure Dart. Levels come from verified counters only, never from Road points and never from speed:
//  * rider counters: verified km, finished rides, group rides, rides led or swept, multi-day trips;
//  * club counters: group rides, club km, multi-day trips and the "all home" share;
//  * each level also needs every level below it (the needs here are already merged, highest value per key);
//  * levels never go down: the shown level is max(computed, levelHigh);
//  * SOS and crashes never cost anything: rides with an SOS or a crash are left out of the club's all-home share
//    (top and bottom), and a missing-rider alert does not count against all-home when that rider checked in later.

/// "1,340" (Indian riders read the board numbers with plain thousands commas, as on the design boards).
String fmtThousands(num n) {
  final neg = n < 0;
  final s = n.abs().round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return neg ? '-$b' : b.toString();
}

/// A non-negative whole number from JSON (0 when missing or broken).
int readCount(Object? v) {
  final n = v is num ? v : num.tryParse('${v ?? ''}');
  if (n == null || !n.isFinite || n < 0) return 0;
  return n.toInt();
}

int _int(Object? v) => readCount(v);

/// A rider's verified counters. There is deliberately no speed field: speed never earns anything.
class RiderCounters {
  const RiderCounters({this.km = 0, this.rides = 0, this.groupRides = 0, this.ledOrSwept = 0, this.multiDay = 0});

  /// Verified ride km.
  final int km;

  /// Finished rides (rides with an SOS or a crash still count as finished).
  final int rides;
  final int groupRides;
  final int ledOrSwept;

  /// Multi-day trips finished.
  final int multiDay;

  static const List<String> keys = ['km', 'rides', 'groupRides', 'ledOrSwept', 'multiDay'];

  int valueOf(String key) => switch (key) {
        'km' => km,
        'rides' => rides,
        'groupRides' => groupRides,
        'ledOrSwept' => ledOrSwept,
        'multiDay' => multiDay,
        _ => 0,
      };

  /// Only the five counters are read; anything else (speed, SOS counts...) is ignored.
  static RiderCounters fromJson(Object? j) {
    if (j is! Map) return const RiderCounters();
    return RiderCounters(km: _int(j['km']), rides: _int(j['rides']), groupRides: _int(j['groupRides']), ledOrSwept: _int(j['ledOrSwept']), multiDay: _int(j['multiDay']));
  }

  Map<String, int> toJson() => {for (final k in keys) k: valueOf(k)};
}

/// A club's counters. [allHomeRate] is null when no ride can be counted yet (every ride so far had an SOS or a crash,
/// or there are none): that never holds a club back.
class ClubCounters {
  const ClubCounters({this.groupRides = 0, this.km = 0, this.multiDay = 0, this.allHomeRate});
  final int groupRides;
  final int km;
  final int multiDay;
  final double? allHomeRate;

  static const List<String> keys = ['groupRides', 'km', 'multiDay'];

  int valueOf(String key) => switch (key) {
        'groupRides' => groupRides,
        'km' => km,
        'multiDay' => multiDay,
        _ => 0,
      };

  static ClubCounters fromJson(Object? j) {
    if (j is! Map) return const ClubCounters();
    final r = j['allHomeRate'];
    return ClubCounters(
      groupRides: _int(j['groupRides']),
      km: _int(j['km']),
      multiDay: _int(j['multiDay']),
      allHomeRate: r is num && r.isFinite ? r.toDouble().clamp(0.0, 1.0) : null,
    );
  }
}

/// One club group ride, for the all-home share.
class ClubRideOutcome {
  const ClubRideOutcome({required this.riders, required this.checkedInHome, this.hadSos = false, this.hadCrash = false, this.missingAlerts = 0});
  final int riders;

  /// Riders who checked in "home" in the end (a rider who had a missing-rider alert and checked in later counts).
  final int checkedInHome;
  final bool hadSos;
  final bool hadCrash;

  /// Missing-rider alerts during the ride. Not used: an alert alone never counts against the club.
  final int missingAlerts;

  bool get counted => !hadSos && !hadCrash && riders > 0;
  bool get allHome => checkedInHome >= riders;
}

/// One level of a ladder.
class LevelRung {
  const LevelRung(this.n, this.name, this.needs, [this.note = '']);
  final int n;
  final String name;

  /// Merged needs (this level and every level below): counter key -> minimum.
  final Map<String, int> needs;

  /// Short plain line for the ladder ("500 km and 5 finished rides").
  final String note;
}

/// One need of the next level: "Verified km 1,340 to go".
class LevelNeed {
  const LevelNeed({required this.key, required this.have, required this.need});
  final String key;
  final num have;
  final num need;

  bool get met => have >= need;
  num get gap => met ? 0 : need - have;

  static LevelNeed? fromJson(Object? j) {
    if (j is! Map) return null;
    final key = j['key']?.toString() ?? '';
    final need = j['need'];
    if (key.isEmpty || need is! num) return null;
    final have = j['have'];
    return LevelNeed(key: key, have: have is num ? have : 0, need: need);
  }

  /// Plain words for the gap: "1,340 km", "9 rides", "2 led or swept", "3 multi-day trips", "90% all home".
  String get gapLabel => RoadLevels.amountLabel(key, gap);

  /// The row label: "Verified km", "Rides", "Led or swept"...
  String get label => RoadLevels.needLabel(key);
}

/// The next level and what it still needs.
class NextLevel {
  const NextLevel({required this.n, required this.name, required this.needs});
  final int n;
  final String name;
  final List<LevelNeed> needs;

  List<LevelNeed> get unmet => [for (final x in needs) if (!x.met) x];

  /// "1,340 km to Road captain" (the first unmet need), or "Road captain is next" when all are met.
  String get headline {
    final u = unmet;
    return u.isEmpty ? '$name is next' : '${u.first.gapLabel} to $name';
  }

  /// "Plus 9 rides and 2 led or swept" (the other unmet needs), or '' when there are none.
  String get subline {
    final u = unmet;
    if (u.length < 2) return '';
    final rest = [for (final x in u.skip(1)) x.gapLabel];
    final joined = rest.length == 1 ? rest.first : '${rest.sublist(0, rest.length - 1).join(', ')} and ${rest.last}';
    return 'Plus $joined';
  }

  static NextLevel? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = _int(j['n']);
    if (n <= 0) return null;
    return NextLevel(
      n: n,
      name: j['name']?.toString() ?? '',
      needs: [if (j['needs'] is List) for (final x in j['needs'] as List) ?LevelNeed.fromJson(x)],
    );
  }
}

/// A level as shown: number, name and the next level (null at the top).
class LevelStatus {
  const LevelStatus({required this.n, required this.name, this.next});
  final int n;
  final String name;
  final NextLevel? next;

  bool get isTop => next == null;

  /// "Level 3 · Pack rider".
  String get title => 'Level $n · $name';

  /// GET /me/road-cred `level` ({n, name, next:{n, name, needs:[{key,have,need}]}}).
  static LevelStatus? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = _int(j['n']);
    if (n <= 0) return null;
    return LevelStatus(n: n, name: j['name']?.toString() ?? '', next: NextLevel.fromJson(j['next']));
  }
}

class RoadLevels {
  RoadLevels._();

  /// The share of counted club group rides with everyone home needed for club level 2 and up.
  static const double clubAllHomeMin = 0.90;

  static Map<String, int> _merge(Map<String, int> a, Map<String, int> b) {
    final out = {...a};
    b.forEach((k, v) {
      if ((out[k] ?? 0) < v) out[k] = v;
    });
    return out;
  }

  static List<LevelRung> _build(List<(int, String, Map<String, int>, String)> raw) {
    final out = <LevelRung>[];
    var acc = <String, int>{};
    for (final (n, name, needs, note) in raw) {
      acc = _merge(acc, needs);
      out.add(LevelRung(n, name, Map.unmodifiable(acc), note));
    }
    return List.unmodifiable(out);
  }

  /// The rider ladder (contract table). Each rung's needs include the rungs below.
  static final List<LevelRung> rider = _build([
    (1, 'Rookie', const {}, 'Where every rider starts'),
    (2, 'Road rider', const {'km': 500, 'rides': 5}, '500 km and 5 finished rides'),
    (3, 'Pack rider', const {'km': 2000, 'groupRides': 20}, '2,000 km and 20 group rides'),
    (4, 'Road captain', const {'km': 5000, 'rides': 50, 'ledOrSwept': 5}, '5,000 km, 50 rides, led or swept 5 group rides'),
    (5, 'Tour master', const {'km': 15000, 'multiDay': 3}, '15,000 km and 3 multi-day trips'),
    (6, 'Legend', const {'km': 40000, 'rides': 150, 'ledOrSwept': 25}, '40,000 km, 150 rides, led or swept 25'),
  ]);

  /// The club ladder (contract table). Levels 2 and up also need [clubAllHomeMin] (checked separately).
  static final List<LevelRung> club = _build([
    (1, 'Garage crew', const {}, 'A new club'),
    (2, 'Weekend pack', const {'groupRides': 10}, '10 group rides'),
    (3, 'Highway crew', const {'groupRides': 50, 'km': 10000}, '50 rides and 10,000 club km'),
    (4, 'Touring club', const {'groupRides': 150, 'km': 50000, 'multiDay': 5}, '150 rides, 50,000 km, 5 multi-day trips'),
    (5, 'Iron brigade', const {'groupRides': 400, 'km': 150000}, '400 rides and 150,000 km'),
    (6, 'Legends club', const {'groupRides': 1000, 'km': 500000}, '1,000 rides and 500,000 km'),
  ]);

  static String riderName(int n) => rider[(n.clamp(1, rider.length)) - 1].name;
  static String clubName(int n) => club[(n.clamp(1, club.length)) - 1].name;

  /// The highest rider level the counters reach (walks up and stops at the first unmet level).
  static int computeRider(RiderCounters c) {
    var level = 1;
    for (final r in rider.skip(1)) {
      if (!r.needs.entries.every((e) => c.valueOf(e.key) >= e.value)) break;
      level = r.n;
    }
    return level;
  }

  static bool _clubSafetyOk(ClubCounters c) => c.allHomeRate == null || c.allHomeRate! >= clubAllHomeMin;

  /// The highest club level the counters reach.
  static int computeClub(ClubCounters c) {
    var level = 1;
    for (final r in club.skip(1)) {
      if (!r.needs.entries.every((e) => c.valueOf(e.key) >= e.value) || !_clubSafetyOk(c)) break;
      level = r.n;
    }
    return level;
  }

  /// The rider's level as shown: never lower than [levelHigh] (levels never go down).
  static LevelStatus riderStatus(RiderCounters c, {int levelHigh = 1}) {
    final n = _shown(computeRider(c), levelHigh, rider.length);
    final next = n >= rider.length ? null : rider[n];
    return LevelStatus(
      n: n,
      name: riderName(n),
      next: next == null
          ? null
          : NextLevel(n: next.n, name: next.name, needs: [
              for (final k in RiderCounters.keys)
                if (next.needs.containsKey(k)) LevelNeed(key: k, have: c.valueOf(k), need: next.needs[k]!),
            ]),
    );
  }

  /// The club's level as shown: never lower than [levelHigh].
  static LevelStatus clubStatus(ClubCounters c, {int levelHigh = 1}) {
    final n = _shown(computeClub(c), levelHigh, club.length);
    final next = n >= club.length ? null : club[n];
    return LevelStatus(
      n: n,
      name: clubName(n),
      next: next == null
          ? null
          : NextLevel(n: next.n, name: next.name, needs: [
              for (final k in ClubCounters.keys)
                if (next.needs.containsKey(k)) LevelNeed(key: k, have: c.valueOf(k), need: next.needs[k]!),
              LevelNeed(key: 'allHomeRate', have: c.allHomeRate ?? 1.0, need: clubAllHomeMin),
            ]),
    );
  }

  static int _shown(int computed, int levelHigh, int top) => (computed > levelHigh ? computed : levelHigh).clamp(1, top);

  /// The club's all-home share: counted rides (no SOS, no crash) where every rider checked in home. Null when no ride
  /// can be counted. A missing-rider alert alone never counts against it.
  static double? clubAllHomeRate(Iterable<ClubRideOutcome> rides) {
    var top = 0, bottom = 0;
    for (final r in rides) {
      if (!r.counted) continue;
      bottom++;
      if (r.allHome) top++;
    }
    return bottom == 0 ? null : top / bottom;
  }

  /// Row label of a need.
  static String needLabel(String key) => switch (key) {
        'km' => 'Verified km',
        'rides' => 'Rides',
        'groupRides' => 'Group rides',
        'ledOrSwept' => 'Led or swept',
        'multiDay' => 'Multi-day trips',
        'allHomeRate' => 'All home',
        _ => 'Riding',
      };

  /// An amount in plain words.
  static String amountLabel(String key, num n) {
    final v = fmtThousands(n);
    return switch (key) {
      'km' => '$v km',
      'rides' => n == 1 ? '1 ride' : '$v rides',
      'groupRides' => n == 1 ? '1 group ride' : '$v group rides',
      'ledOrSwept' => '$v led or swept',
      'multiDay' => n == 1 ? '1 multi-day trip' : '$v multi-day trips',
      'allHomeRate' => '${(n * 100).round()}% all home',
      _ => v,
    };
  }
}
