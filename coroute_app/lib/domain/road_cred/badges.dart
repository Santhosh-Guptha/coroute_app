// v3.62 Road cred patches (contract "Badges (patches)").
//
// Pure Dart. Tiers: common, rare, epic, legendary. Epic and legendary patches that are not earned yet are a mystery:
// no name, only the hint and the tier ("??? · Epic", "Something waits past 5,000 km"). The phone enforces this too,
// even if a name arrives by mistake. A rider pins at most 3 earned patches to their card.
import 'road_cred_levels.dart' show readCount;

enum BadgeTier {
  common('common', 'Common'),
  rare('rare', 'Rare'),
  epic('epic', 'Epic'),
  legendary('legendary', 'Legendary');

  const BadgeTier(this.wire, this.label);
  final String wire;
  final String label;

  /// Epic and legendary patches stay a surprise until earned, and can never be a club join condition.
  bool get isMysteryTier => this == BadgeTier.epic || this == BadgeTier.legendary;

  static BadgeTier parse(Object? v) {
    final s = '${v ?? ''}'.trim().toLowerCase();
    for (final t in values) {
      if (t.wire == s) return t;
    }
    return BadgeTier.common;
  }
}

enum BadgeState {
  earned('earned'),
  progress('progress'),
  locked('locked');

  const BadgeState(this.wire);
  final String wire;

  static BadgeState parse(Object? v) {
    final s = '${v ?? ''}'.trim().toLowerCase();
    for (final t in values) {
      if (t.wire == s) return t;
    }
    return BadgeState.locked;
  }
}

/// One of a rider's patches.
class RiderBadge {
  const RiderBadge({
    required this.id,
    required this.tier,
    required this.state,
    String? name,
    this.hint = '',
    this.detail = '',
    this.done = 0,
    this.total = 0,
    this.earnedAt = 0,
    this.revealSeen = false,
    this.pinned = false,
  }) : _name = name; // ignore: prefer_initializing_formals (the public parameter is `name`; the getter hides it on mystery patches)

  /// The name shown on mystery patches.
  static const String mysteryName = '???';

  static final RegExp idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$');

  final String id;
  final BadgeTier tier;
  final BadgeState state;
  final String? _name;
  final String hint;

  /// v3.62: what an earned patch was for, sent by the gateway once it is earned (`detail`); '' from older gateways and
  /// for patches not earned yet. Read only through [detailLine], which never shows it on a mystery patch.
  final String detail;
  final int done;
  final int total;
  final int earnedAt;
  final bool revealSeen;
  final bool pinned;

  bool get earned => state == BadgeState.earned;

  /// An unearned epic or legendary patch: no name shown.
  bool get isMystery => !earned && tier.isMysteryTier;

  /// The real name, or null for a mystery patch.
  String? get name => isMystery ? null : _name;

  /// "???" for a mystery patch, else the name (or "???" when the gateway sent none).
  String get displayName {
    final n = name;
    return (n == null || n.trim().isEmpty) ? mysteryName : n;
  }

  /// "??? · Epic" / "Ghats explorer · Rare".
  String get titleWithTier => '$displayName · ${tier.label}';

  /// "2 of 5" for one in progress, '' otherwise.
  String get progressLine => state == BadgeState.progress && total > 0 ? '$done of $total' : '';

  double get progressFraction => total <= 0 ? (earned ? 1 : 0) : (done / total).clamp(0.0, 1.0);

  /// Earned, and the reveal animation not seen yet.
  bool get needsReveal => earned && !revealSeen;

  /// v3.62 QA fix: what an earned Epic / Legendary patch was for. Older gateways send only the teaser `hint`
  /// ("Something waits past 5,000 km") for these, also once earned, so the revealed patch kept its mystery line. The
  /// gateway now sends [detail]; this map is the fallback for older gateways.
  /// Read only through [detailLine], which never uses it while the patch is still a mystery.
  static const Map<String, String> earnedLines = {
    'chai_legend': 'Reviewed 25 food stops',
    'tail_gunner': 'Swept 5 group rides',
    'km5000': 'Rode past 5,000 km',
    'first_multi_day': 'Rode a trip of two days or more',
    'long_hauler': 'Rode past 15,000 km',
    'road_marshal': 'Led 25 rides',
    'founder': 'Started a club',
  };

  /// The neutral line for an earned surprise patch the phone has no line for (a new patch from a newer gateway).
  static const String earnedFallback = 'Earned on the road';

  /// The line under the patch name: the teaser while it is a mystery, what it was for once an Epic / Legendary patch
  /// is earned (the gateway's [detail] first, then [earnedLines]), else the gateway's hint ("Ride 3 ghat roads").
  String get detailLine {
    if (!earned || !tier.isMysteryTier) return hint;
    final server = detail.trim();
    if (server.isNotEmpty && !server.toLowerCase().startsWith('something waits')) return server;
    final known = earnedLines[id];
    if (known != null) return known;
    final h = hint.trim();
    return h.isEmpty || h.toLowerCase().startsWith('something waits') ? earnedFallback : h;
  }

  RiderBadge copyWith({bool? revealSeen, bool? pinned}) => RiderBadge(
        id: id,
        tier: tier,
        state: state,
        name: _name,
        hint: hint,
        detail: detail,
        done: done,
        total: total,
        earnedAt: earnedAt,
        revealSeen: revealSeen ?? this.revealSeen,
        pinned: pinned ?? this.pinned,
      );

  static RiderBadge? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id']?.toString() ?? '';
    if (!idPattern.hasMatch(id)) return null;
    final p = j['progress'] is Map ? j['progress'] as Map : const {};
    final state = BadgeState.parse(j['state']);
    return RiderBadge(
      id: id,
      tier: BadgeTier.parse(j['tier']),
      state: state,
      name: j['name']?.toString(),
      hint: j['hint']?.toString() ?? '',
      // v3.62: only an earned patch keeps the gateway's real line (a mystery patch never shows it).
      detail: state == BadgeState.earned ? (j['detail']?.toString() ?? '') : '',
      done: readCount(p['done']),
      total: readCount(p['total']),
      earnedAt: readCount(j['earnedAt']),
      revealSeen: j['revealSeen'] == true,
      pinned: state == BadgeState.earned && j['pinned'] == true,
    );
  }

  static List<RiderBadge> listFrom(Object? raw) => [if (raw is List) for (final x in raw) ?RiderBadge.fromJson(x)];
}

/// What a pin tap did.
class PinResult {
  const PinResult(this.pins, {this.full = false, this.refused = false});
  final List<String> pins;

  /// Already 3 pinned: unpin one first.
  final bool full;

  /// Not an earned patch.
  final bool refused;
}

class BadgePins {
  BadgePins._();

  static const int maxPins = 3;

  /// Earned patches only, no repeats, at most [maxPins], in the given order.
  static List<String> sanitize(Iterable<String> ids, Iterable<RiderBadge> badges) {
    final earned = {for (final b in badges) if (b.earned) b.id};
    final out = <String>[];
    for (final id in ids) {
      if (out.length >= maxPins) break;
      if (earned.contains(id) && !out.contains(id)) out.add(id);
    }
    return out;
  }

  /// Pins or unpins [id].
  static PinResult toggle(List<String> current, String id, Iterable<RiderBadge> badges) {
    final pins = sanitize(current, badges);
    if (pins.contains(id)) return PinResult([...pins]..remove(id));
    if (!badges.any((b) => b.id == id && b.earned)) return PinResult(pins, refused: true);
    if (pins.length >= maxPins) return PinResult(pins, full: true);
    return PinResult([...pins, id]);
  }

  /// The pinned ids of a badge list.
  static List<String> pinnedOf(Iterable<RiderBadge> badges) => sanitize([for (final b in badges) if (b.pinned) b.id], badges);
}
