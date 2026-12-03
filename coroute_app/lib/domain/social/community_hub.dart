// v3.62 wave 2 (boards Com_Hub, Com_HubCustomise, Com_Find): the Community hub's per-phone choices and the Find
// filters. Pure Dart.
//
// The hub choices (pinned clubs, their order, which sections show) are a preference of this phone, like a theme:
// they are kept in SharedPreferences and never sent to the gateway. The Find filters only use fields the gateway
// really sends for a community (`visibility`, `memberCount`); city, "most active", "closest" and "friends in it" have
// no gateway field yet, so they are not offered.

/// The sections of the hub a rider can hide (Com_HubCustomise "Sections on the hub").
/// "Wheels rolling now" (friends riding) is left out: the gateway does not say which friends are riding.
enum HubSection {
  invites('invites', 'Invites and join with code'),
  board('board', 'Road cred board and awards'),
  find('find', 'Find your tribe'),
  upcoming('upcoming', 'Upcoming rides');

  const HubSection(this.wire, this.label);
  final String wire;
  final String label;

  static HubSection? parse(Object? v) {
    for (final s in values) {
      if (s.wire == v) return s;
    }
    return null;
  }
}

/// The rider's hub choices on this phone.
class HubPrefs {
  const HubPrefs({this.pinned = const [], this.hidden = const {}});

  /// At most this many pinned clubs (the stamp row shows the pinned ones first).
  static const int maxPins = 8;

  /// Pinned crew ids, in the rider's order.
  final List<String> pinned;
  final Set<HubSection> hidden;

  static const HubPrefs none = HubPrefs();

  bool isPinned(String crewId) => pinned.contains(crewId);
  bool shows(HubSection s) => !hidden.contains(s);

  /// [ids] in hub order: pinned first (in pin order, only those still in [ids]), then the rest as they came.
  List<String> order(List<String> ids) {
    final present = ids.toSet();
    final first = [for (final p in pinned) if (present.contains(p)) p];
    final pinnedSet = first.toSet();
    return [...first, for (final id in ids) if (!pinnedSet.contains(id)) id];
  }

  /// Pins (at the end) or unpins one club. Pinning past [maxPins] changes nothing.
  HubPrefs togglePin(String crewId) {
    if (pinned.contains(crewId)) return HubPrefs(pinned: [for (final p in pinned) if (p != crewId) p], hidden: hidden);
    if (pinned.length >= maxPins) return this;
    return HubPrefs(pinned: [...pinned, crewId], hidden: hidden);
  }

  /// Moves a pinned club one place up (-1) or down (+1). Unpinned ids and edges change nothing.
  HubPrefs move(String crewId, int by) {
    final i = pinned.indexOf(crewId);
    final j = i + by;
    if (i < 0 || j < 0 || j >= pinned.length) return this;
    final next = [...pinned];
    next.removeAt(i);
    next.insert(j, crewId);
    return HubPrefs(pinned: next, hidden: hidden);
  }

  HubPrefs withSection(HubSection s, bool show) =>
      HubPrefs(pinned: pinned, hidden: show ? ({...hidden}..remove(s)) : {...hidden, s});

  Map<String, Object?> toJson() => {'pinned': pinned, 'hidden': [for (final s in hidden) s.wire]};

  static HubPrefs fromJson(Object? j) {
    if (j is! Map) return none;
    final p = j['pinned'];
    final h = j['hidden'];
    final ids = <String>[];
    if (p is List) {
      for (final x in p) {
        if (x is String && x.isNotEmpty && !ids.contains(x) && ids.length < maxPins) ids.add(x);
      }
    }
    return HubPrefs(pinned: ids, hidden: {if (h is List) for (final x in h) ?HubSection.parse(x)});
  }
}

/// "How to get in" (Com_Find filters).
enum CommunityAccess {
  any('Both'),
  open('Open to all'),
  ask('Ask to join');

  const CommunityAccess(this.label);
  final String label;
}

/// "Pack size" (Com_Find filters).
enum PackSize {
  any('Any size'),
  small('Small · under 20'),
  medium('20 to 100'),
  large('100+');

  const PackSize(this.label);
  final String label;

  bool fits(int members) => switch (this) {
        PackSize.any => true,
        PackSize.small => members < 20,
        PackSize.medium => members >= 20 && members <= 100,
        PackSize.large => members > 100,
      };
}

/// The Find filters. Only fields the gateway sends: visibility and member count.
class CommunityFilter {
  const CommunityFilter({this.access = CommunityAccess.any, this.size = PackSize.any});
  final CommunityAccess access;
  final PackSize size;

  static const CommunityFilter none = CommunityFilter();

  /// How many filters are set ("Filters · 2").
  int get count => (access == CommunityAccess.any ? 0 : 1) + (size == PackSize.any ? 0 : 1);

  bool matches({required bool isPublic, required int memberCount}) {
    if (access == CommunityAccess.open && !isPublic) return false;
    if (access == CommunityAccess.ask && isPublic) return false;
    return size.fits(memberCount);
  }

  CommunityFilter copyWith({CommunityAccess? access, PackSize? size}) => CommunityFilter(access: access ?? this.access, size: size ?? this.size);
}

/// The club stamp's ring text: the name in capitals, cut to [max] characters (Club_EditClub "Ring text 25 / 28").
String stampRingText(String name, {int max = 28}) {
  final t = name.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
  if (t.length <= max) return t;
  return t.substring(0, max).trimRight();
}

/// The letters in the middle of a stamp without a picture: "Deccan Riders Club" gives "DR".
String stampInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && w.toLowerCase() != 'club').toList();
  if (words.isEmpty) return '?';
  if (words.length == 1) return words.first.characters2.toUpperCase();
  return '${words[0][0]}${words[1][0]}'.toUpperCase();
}

extension on String {
  /// The first two characters (or one).
  String get characters2 => length <= 2 ? this : substring(0, 2);
}

/// A house rule (Club_RuleSheet): short and plain, no phone numbers, e-mail addresses or links.
class HouseRule {
  HouseRule._();
  static const int maxLength = 140;
  static const int maxRules = 10;

  static final RegExp _contact = RegExp(r'(\d[\d\s-]{7,}\d|@[a-z0-9-]+\.[a-z]|https?://|www\.|\.(com|in|org|net)\b)', caseSensitive: false);

  /// Why [text] cannot be a rule, or null when it is fine.
  static String? problem(String text) {
    final t = text.trim();
    if (t.isEmpty) return 'Write the rule first.';
    if (t.length > maxLength) return 'Keep it under $maxLength characters.';
    if (_contact.hasMatch(t)) return 'Phone numbers and links are not allowed.';
    return null;
  }
}
