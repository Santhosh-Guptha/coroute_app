// v3.62 Road cred answers from the gateway (contract "Endpoints"). Pure Dart parsing, lenient: anything missing keeps
// a safe default, anything hidden stays hidden ([Visible]). Only the fields listed here are read, so medical data or a
// home location can never come through these models even if a gateway answer carried them.
import '../social/club_fields.dart' show ClubPoints;
import 'badges.dart';
import 'riding_privacy.dart';
import 'road_cred_levels.dart';

String _s(Object? v) => v?.toString() ?? '';

/// The rider who holds a club award, as the viewer may see them (`{username, line}` or `{hidden: true}`).
class AwardRider {
  const AwardRider({required this.username, this.line = '', this.displayName = ''});
  final String username;
  final String line;

  /// v3.62 QA: the rider's display name from a newer gateway ('' from an older one).
  final String displayName;

  /// What the club page shows: the display name, else the username.
  String get shownName => displayName.isNotEmpty ? displayName : username;

  static AwardRider? fromJson(Object? j) {
    if (j is! Map) return null;
    final u = _s(j['username']), d = _s(j['displayName']);
    if (u.isEmpty && d.isEmpty) return null;
    return AwardRider(username: u, line: _s(j['line']), displayName: d);
  }
}

/// An award won ("Sweeper of the month · Nov").
/// v3.62 reconcile (gateway awardsOf / meView / cardFor / clubView): `{id, name, crewId?, crewName?, month, line, at?}`
/// for my own and a rider card's awards; a club's awards add `settled` and `rider: {username, line} | {hidden:true}`.
class RoadAward {
  const RoadAward({
    required this.id,
    required this.title,
    this.period = '',
    this.note = '',
    this.at = 0,
    this.crewId = '',
    this.crewName = '',
    this.settled = true,
    this.rider,
  });
  final String id;
  final String title;

  /// The month: "2026-11" from the gateway (see [monthLabel]).
  final String period;

  /// The plain line ("Swept 4 club rides").
  final String note;
  final int at;
  final String crewId;
  final String crewName;

  /// False while the month is still open (the current leaders).
  final bool settled;

  /// A club award's holder (null on my own awards).
  final Visible<AwardRider>? rider;

  static const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "Nov" for "2026-11"; the raw value otherwise.
  String get monthLabel {
    final m = RegExp(r'^\d{4}-(\d{2})$').firstMatch(period);
    if (m == null) return period;
    final i = int.parse(m.group(1)!);
    return i >= 1 && i <= 12 ? _months[i - 1] : period;
  }

  static RoadAward? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _s(j['id']), title = _s(j['title'] ?? j['name']);
    if (id.isEmpty || title.isEmpty) return null;
    return RoadAward(
      id: id,
      title: title,
      period: _s(j['period'] ?? j['month']),
      note: _s(j['note'] ?? j['line']),
      at: readCount(j['at']),
      crewId: _s(j['crewId']),
      crewName: _s(j['crewName']),
      settled: j['settled'] != false,
      rider: j.containsKey('rider') ? Visible.parse(j['rider'], AwardRider.fromJson) : null,
    );
  }

  static List<RoadAward> listFrom(Object? raw) => [if (raw is List) for (final x in raw) ?RoadAward.fromJson(x)];
}

/// The kinds of looks a rider can unlock and wear (PUT /me/road-cred/equip).
/// v3.62 reconcile: the gateway calls the kind `slot`, and every slot has a default look id (DEFAULT_EQUIP).
enum UnlockKind {
  shareCard('shareCard', 'Share card', 'classic'),
  stampInk('stampInk', 'Stamp ink', 'teal'),
  cockpitTheme('cockpitTheme', 'Cockpit theme', 'default'),
  profileFrame('profileFrame', 'Profile frame', 'none');

  const UnlockKind(this.wire, this.label, this.defaultId);
  final String wire;
  final String label;

  /// The plain look every rider has ("back to the plain look" sends this id: the gateway refuses null).
  final String defaultId;

  static UnlockKind? parse(Object? v) {
    for (final k in values) {
      if (k.wire == '$v') return k;
    }
    return null;
  }
}

/// One look ("Rust stamp ink").
class RoadUnlock {
  const RoadUnlock({required this.id, required this.kind, required this.name, this.unlocked = false, this.hint = ''});
  final String id;
  final UnlockKind kind;
  final String name;
  final bool unlocked;
  final String hint;

  /// "Rust stamp ink" for `{slot: stampInk, id: rust}` (the gateway sends no name).
  static String nameFor(UnlockKind kind, String id) {
    if (id == kind.defaultId) return 'Plain ${kind.label.toLowerCase()}';
    final words = id.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    if (words.isEmpty) return kind.label;
    return '${words[0].toUpperCase()}${words.substring(1)} ${kind.label.toLowerCase()}';
  }

  /// The gateway's hint ("Level 3", "rare patch", "Everyone") in plain words.
  String get needLine {
    if (unlocked) return 'Unlocked';
    final h = hint.trim();
    if (h.isEmpty) return 'Keep riding';
    final m = RegExp(r'^Level (\d)$').firstMatch(h);
    if (m != null) return 'Unlocks at Level ${m.group(1)}';
    if (h.endsWith(' patch')) return 'Unlocks with a ${h.substring(0, h.length - 6)} patch';
    return h;
  }

  bool get isDefault => id == kind.defaultId;

  static RoadUnlock? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _s(j['id']);
    final kind = UnlockKind.parse(j['slot'] ?? j['kind']);
    if (id.isEmpty || kind == null) return null;
    return RoadUnlock(id: id, kind: kind, name: _s(j['name']).isEmpty ? nameFor(kind, id) : _s(j['name']), unlocked: j['unlocked'] == true, hint: _s(j['hint']));
  }

  static List<RoadUnlock> listFrom(Object? raw) => [if (raw is List) for (final x in raw) ?RoadUnlock.fromJson(x)];
}

/// What the rider wears now: unlock id per kind (null = the plain default).
class Equipped {
  const Equipped({this.shareCard, this.stampInk, this.cockpitTheme, this.profileFrame});
  final String? shareCard;
  final String? stampInk;
  final String? cockpitTheme;
  final String? profileFrame;

  static const Equipped none = Equipped();

  /// What is worn for [k]: the equipped id, or the kind's plain default.
  String wornId(UnlockKind k) => of(k) ?? k.defaultId;

  String? of(UnlockKind k) => switch (k) {
        UnlockKind.shareCard => shareCard,
        UnlockKind.stampInk => stampInk,
        UnlockKind.cockpitTheme => cockpitTheme,
        UnlockKind.profileFrame => profileFrame,
      };

  Equipped withItem(UnlockKind k, String? id) => Equipped(
        shareCard: k == UnlockKind.shareCard ? id : shareCard,
        stampInk: k == UnlockKind.stampInk ? id : stampInk,
        cockpitTheme: k == UnlockKind.cockpitTheme ? id : cockpitTheme,
        profileFrame: k == UnlockKind.profileFrame ? id : profileFrame,
      );

  static Equipped fromJson(Object? j) {
    if (j is! Map) return none;
    String? v(String k) => _s(j[k]).isEmpty ? null : _s(j[k]);
    return Equipped(shareCard: v('shareCard'), stampInk: v('stampInk'), cockpitTheme: v('cockpitTheme'), profileFrame: v('profileFrame'));
  }

  /// The PUT body for one change. v3.62 reconcile: null (back to the plain look) sends the kind's default id; the
  /// gateway refuses null.
  static Map<String, String?> body(UnlockKind k, String? id) => {k.wire: id ?? k.defaultId};

  /// True when [id] is an unlocked item of kind [k] (or null / the default id: back to the plain look). Equip only
  /// what is unlocked.
  static bool canEquip(UnlockKind k, String? id, Iterable<RoadUnlock> unlocks) =>
      id == null || id == k.defaultId || unlocks.any((u) => u.id == id && u.kind == k && u.unlocked);
}

enum ChallengeScope { me, club }

/// A personal or club challenge with progress.
class RoadChallenge {
  const RoadChallenge({
    required this.id,
    required this.scope,
    required this.title,
    this.subtitle = '',
    this.done = 0,
    this.total = 0,
    this.endsAt = 0,
    this.joined = false,
    this.rewardRp = 0,
    this.ridersIn = 0,
    this.rewardBadgeName = '',
    this.endsInDays,
    this.crewId = '',
    this.crewName = '',
    this.completed = false,
  });
  final String id;
  final ChallengeScope scope;
  final String title;
  final String subtitle;
  final int done;
  final int total;
  final int endsAt;
  final bool joined;
  final int rewardRp;
  final int ridersIn;
  final String rewardBadgeName;

  /// v3.62 reconcile: the gateway sends the days left in the month (`endsInDays`), not an end time.
  final int? endsInDays;

  /// A club challenge's club (a club join must send it).
  final String crewId;
  final String crewName;

  /// The gateway's `done: true` (joined and finished).
  final bool completed;

  /// Unique per club: the same club challenge id comes once for each of my clubs.
  String get key => crewId.isEmpty ? id : '$id@$crewId';

  String get progressLine => total > 0 ? '$done of $total' : '';
  double get fraction => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
  bool get complete => total > 0 && done >= total;

  /// "Ends in 28 days" / "Ends today" / '' (no end date or already over).
  String endsLine(int nowMs) {
    final left = endsInDays;
    if (left != null) return left <= 0 ? 'Ends today' : (left == 1 ? 'Ends in 1 day' : 'Ends in $left days');
    if (endsAt <= 0 || endsAt <= nowMs) return '';
    final days = ((endsAt - nowMs) / Duration.millisecondsPerDay).floor();
    return days <= 0 ? 'Ends today' : (days == 1 ? 'Ends in 1 day' : 'Ends in $days days');
  }

  RoadChallenge joinedCopy() => RoadChallenge(
      id: id,
      scope: scope,
      title: title,
      subtitle: subtitle,
      done: done,
      total: total,
      endsAt: endsAt,
      joined: true,
      rewardRp: rewardRp,
      ridersIn: ridersIn,
      rewardBadgeName: rewardBadgeName,
      endsInDays: endsInDays,
      crewId: crewId,
      crewName: crewName,
      completed: completed);

  static RoadChallenge? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _s(j['id']), title = _s(j['title']);
    if (id.isEmpty || title.isEmpty) return null;
    final p = j['progress'] is Map ? j['progress'] as Map : j;
    final ends = j['endsInDays'];
    return RoadChallenge(
      id: id,
      scope: _s(j['scope']) == 'club' ? ChallengeScope.club : ChallengeScope.me,
      title: title,
      subtitle: _s(j['subtitle'] ?? j['hint']),
      done: readCount(p['done']),
      total: readCount(p['total']),
      endsAt: readCount(j['endsAt']),
      joined: j['joined'] == true,
      rewardRp: readCount(j['rewardRp'] ?? j['rp']),
      ridersIn: readCount(j['ridersIn']),
      rewardBadgeName: _s(j['rewardBadgeName'] ?? j['reward']),
      endsInDays: ends is num && ends.isFinite ? ends.toInt() : null,
      crewId: _s(j['crewId']),
      crewName: _s(j['crewName']),
      completed: j['done'] == true,
    );
  }

  static List<RoadChallenge> listFrom(Object? raw) {
    final list = raw is Map ? raw['challenges'] : raw;
    return [if (list is List) for (final x in list) ?RoadChallenge.fromJson(x)];
  }
}

/// GET /me/road-cred.
class RoadCredSummary {
  const RoadCredSummary({
    required this.level,
    this.roadPoints = 0,
    this.streakWeeks = 0,
    this.counters = const RiderCounters(),
    this.badges = const [],
    this.awards = const [],
    this.unlocks = const [],
    this.equipped = Equipped.none,
    this.privacy = RidingPrivacy.defaults,
  });

  final LevelStatus level;
  final int roadPoints;
  final int streakWeeks;
  final RiderCounters counters;
  final List<RiderBadge> badges;
  final List<RoadAward> awards;
  final List<RoadUnlock> unlocks;
  final Equipped equipped;
  final RidingPrivacy privacy;

  List<String> get pinnedIds => BadgePins.pinnedOf(badges);
  List<RiderBadge> get earnedBadges => [for (final b in badges) if (b.earned) b];

  /// Earned patches whose reveal was not seen yet (the reveal screen shows them one by one).
  List<RiderBadge> get toReveal => [for (final b in badges) if (b.needsReveal) b];

  RoadCredSummary copyWith({List<RiderBadge>? badges, Equipped? equipped, RidingPrivacy? privacy}) => RoadCredSummary(
        level: level,
        roadPoints: roadPoints,
        streakWeeks: streakWeeks,
        counters: counters,
        badges: badges ?? this.badges,
        awards: awards,
        unlocks: unlocks,
        equipped: equipped ?? this.equipped,
        privacy: privacy ?? this.privacy,
      );

  /// The level: the gateway's, or worked out from the counters when it sent none (levels never go down on the
  /// gateway; the phone does not know `levelHigh`, so it never shows less than the gateway said before).
  static RoadCredSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final counters = RiderCounters.fromJson(j['counters']);
    final level = LevelStatus.fromJson(j['level']) ?? RoadLevels.riderStatus(counters);
    return RoadCredSummary(
      level: level,
      roadPoints: readCount(j['roadPoints']),
      streakWeeks: readCount(j['streakWeeks']),
      counters: counters,
      badges: RiderBadge.listFrom(j['badges']),
      awards: RoadAward.listFrom(j['awards']),
      unlocks: RoadUnlock.listFrom(j['unlocks']),
      equipped: Equipped.fromJson(j['equipped']),
      privacy: RidingPrivacy.fromJson(j['privacy']),
    );
  }
}

/// Ride stats on a rider card (counts only).
class RideStats {
  const RideStats({this.km = 0, this.rides = 0, this.groupRides = 0, this.ledOrSwept = 0});
  final int km;
  final int rides;
  final int groupRides;
  final int ledOrSwept;

  static RideStats? fromJson(Object? j) => j is Map
      ? RideStats(km: readCount(j['km']), rides: readCount(j['rides']), groupRides: readCount(j['groupRides']), ledOrSwept: readCount(j['ledOrSwept']))
      : null;
}

/// GET /riders/:username/card: a rider as the viewer may see them (privacy applied by the gateway).
class RiderCard {
  const RiderCard({
    required this.username,
    this.displayName = '',
    this.avatarUrl,
    this.level = const Visible<LevelStatus>.hidden(),
    this.roadPoints = const Visible<int>.hidden(),
    this.badges = const Visible<List<RiderBadge>>.hidden(),
    this.awards = const Visible<List<RoadAward>>.hidden(),
    this.rideStats = const Visible<RideStats>.hidden(),
    this.isSelf = false,
  });
  final String username;
  final String displayName;
  final String? avatarUrl;
  final Visible<LevelStatus> level;
  final Visible<int> roadPoints;
  final Visible<List<RiderBadge>> badges;
  final Visible<List<RoadAward>> awards;
  final Visible<RideStats> rideStats;
  final bool isSelf;

  /// v3.62 reconcile: the route answers `{ok, card: {...}}`; a bare card is read too. The card's badges carry no
  /// `state` (others see earned patches only), so they are read as earned (never shown as a mystery).
  static RiderCard? fromJson(Object? raw) {
    final j = raw is Map && raw['card'] is Map ? raw['card'] as Map : raw;
    if (j is! Map) return null;
    final u = _s(j['username']);
    if (u.isEmpty) return null;
    final av = _s(j['avatarUrl']);
    return RiderCard(
      username: u,
      displayName: _s(j['displayName'] ?? j['name']),
      avatarUrl: av.startsWith('/api/avatars/') ? av : null,
      level: Visible.parse(j['level'], LevelStatus.fromJson),
      roadPoints: Visible.parse(j['roadPoints'], (v) => v is num ? readCount(v) : null),
      badges: Visible.parse(
          j['badges'],
          (v) => v is List
              ? [
                  for (final b in RiderBadge.listFrom([for (final x in v) x is Map && !x.containsKey('state') ? {...x, 'state': 'earned'} : x]))
                    if (b.earned) b,
                ]
              : null),
      awards: Visible.parse(j['awards'], (v) => v is List ? RoadAward.listFrom(v) : null),
      rideStats: Visible.parse(j['rideStats'], RideStats.fromJson),
      isSelf: j['isSelf'] == true,
    );
  }
}

enum LeaderboardPeriod {
  week('week', 'This week'),
  month('month', 'This month'),
  all('all', 'All time');

  const LeaderboardPeriod(this.wire, this.label);
  final String wire;
  final String label;
}

/// One member on the club board: `{ username, level?, roadPoints?, badgesCount?, rank? }` with `{hidden:true}` where
/// hidden. A rider who hides Road points has `rank: null` for others (unranked).
class LeaderboardRow {
  const LeaderboardRow({
    required this.username,
    this.displayName = '',
    this.level = const Visible<int>.hidden(),
    this.roadPoints = const Visible<int>.hidden(),
    this.badgesCount = const Visible<int>.hidden(),
    this.rank,
    this.isMe = false,
  });
  final String username;
  final String displayName;
  final Visible<int> level;
  final Visible<int> roadPoints;
  final Visible<int> badgesCount;
  final int? rank;
  final bool isMe;

  /// v3.62 QA6: the name shown on club boards: the rider's short display name, the username only when the gateway
  /// sent none (older gateway).
  String get label => displayName.trim().isNotEmpty ? displayName.trim() : username;

  /// "#4", or "–" when unranked.
  String get rankLabel => rank == null ? '–' : '#$rank';

  static Visible<int> _count(Object? raw) => Visible.parse(raw, (v) => v is num ? readCount(v) : (v is Map && v['n'] is num ? readCount(v['n']) : null));

  static LeaderboardRow? fromJson(Object? j) {
    if (j is! Map) return null;
    final u = _s(j['username']);
    if (u.isEmpty) return null;
    final r = j['rank'];
    return LeaderboardRow(
      username: u,
      displayName: _s(j['displayName']),
      level: _count(j['level']),
      roadPoints: _count(j['roadPoints']),
      badgesCount: _count(j['badgesCount']),
      rank: r is num && r >= 1 ? r.toInt() : null,
      isMe: j['isMe'] == true || j['me'] == true,
    );
  }

  static List<LeaderboardRow> listFrom(Object? raw) {
    final list = raw is Map ? (raw['members'] ?? raw['rows'] ?? raw['leaderboard']) : raw;
    return [if (list is List) for (final x in list) ?LeaderboardRow.fromJson(x)];
  }
}

/// GET /crews/:id/road-cred: club level, counters, challenges, awards.
class ClubRoadCred {
  const ClubRoadCred({required this.level, this.counters = const ClubCounters(), this.challenges = const [], this.awards = const [], this.roadPoints});
  final LevelStatus level;
  final ClubCounters counters;
  final List<RoadChallenge> challenges;
  final List<RoadAward> awards;

  /// v3.62 (gateway build notes, round 2) the club Road points total over members who show their points to the club
  /// or everyone; null when the gateway sent none.
  final ClubPoints? roadPoints;

  static ClubRoadCred? fromJson(Object? j) {
    if (j is! Map) return null;
    final c = ClubCounters.fromJson(j['counters']);
    return ClubRoadCred(
      level: LevelStatus.fromJson(j['level']) ?? RoadLevels.clubStatus(c),
      counters: c,
      challenges: RoadChallenge.listFrom(j['challenges']),
      awards: RoadAward.listFrom(j['awards']),
      roadPoints: ClubPoints.fromJson(j['roadPoints']),
    );
  }
}
