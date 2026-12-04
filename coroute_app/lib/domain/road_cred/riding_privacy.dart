// v3.62 "Who sees my riding" (contract "Privacy per item", switch `ridingPrivacy`).
//
// Pure Dart. Each item (level, Road points, badges, awards, ride stats) has its own audience: everyone, club members,
// friends or only me; the default is club members. A viewer who may not see an item gets `{ hidden: true }` from the
// gateway, never a blank and never the value. [Visible] carries that on the phone: a value or "hidden by rider". A
// hidden item is never turned into 0, a blank or a cached value.

/// Who may see one item.
enum RidingAudience {
  everyone('everyone', 'Everyone'),
  club('club', 'Club members'),
  friends('friends', 'Friends'),
  me('me', 'Only me');

  const RidingAudience(this.wire, this.label);
  final String wire;
  final String label;

  static const RidingAudience fallback = RidingAudience.club;

  /// Unknown or missing values fall back to [fallback] (club), the contract default.
  static RidingAudience parse(Object? v) {
    final s = '${v ?? ''}'.trim();
    for (final a in values) {
      if (a.wire == s) return a;
    }
    return fallback;
  }
}

/// The items a rider can show or hide.
enum RidingItem {
  level('level', 'Level'),
  roadPoints('roadPoints', 'Road points'),
  badges('badges', 'Badges'),
  awards('awards', 'Awards'),
  rideStats('rideStats', 'Ride stats');

  const RidingItem(this.wire, this.label);
  final String wire;
  final String label;
}

/// How the viewer relates to the rider. [isSelf] sees everything.
class RidingViewer {
  const RidingViewer({this.isSelf = false, this.sharesClub = false, this.isFriend = false});
  static const RidingViewer self = RidingViewer(isSelf: true);
  static const RidingViewer stranger = RidingViewer();
  final bool isSelf;
  final bool sharesClub;
  final bool isFriend;
}

/// `riding.privacy = { level, roadPoints, badges, awards, rideStats }`.
class RidingPrivacy {
  const RidingPrivacy({
    this.level = RidingAudience.fallback,
    this.roadPoints = RidingAudience.fallback,
    this.badges = RidingAudience.fallback,
    this.awards = RidingAudience.fallback,
    this.rideStats = RidingAudience.fallback,
  });

  /// Everything "Club members" (the contract default).
  static const RidingPrivacy defaults = RidingPrivacy();

  final RidingAudience level;
  final RidingAudience roadPoints;
  final RidingAudience badges;
  final RidingAudience awards;
  final RidingAudience rideStats;

  RidingAudience of(RidingItem item) => switch (item) {
        RidingItem.level => level,
        RidingItem.roadPoints => roadPoints,
        RidingItem.badges => badges,
        RidingItem.awards => awards,
        RidingItem.rideStats => rideStats,
      };

  RidingPrivacy copyWith(RidingItem item, RidingAudience a) => RidingPrivacy(
        level: item == RidingItem.level ? a : level,
        roadPoints: item == RidingItem.roadPoints ? a : roadPoints,
        badges: item == RidingItem.badges ? a : badges,
        awards: item == RidingItem.awards ? a : awards,
        rideStats: item == RidingItem.rideStats ? a : rideStats,
      );

  /// Every item at [a] ("Set all").
  static RidingPrivacy all(RidingAudience a) => RidingPrivacy(level: a, roadPoints: a, badges: a, awards: a, rideStats: a);

  static RidingPrivacy fromJson(Object? j) {
    if (j is! Map) return defaults;
    return RidingPrivacy(
      level: RidingAudience.parse(j['level']),
      roadPoints: RidingAudience.parse(j['roadPoints']),
      badges: RidingAudience.parse(j['badges']),
      awards: RidingAudience.parse(j['awards']),
      rideStats: RidingAudience.parse(j['rideStats']),
    );
  }

  /// The PUT /me/road-cred/privacy body: exactly the five items.
  Map<String, String> toJson() => {for (final i in RidingItem.values) i.wire: of(i).wire};

  /// Whether [viewer] may see an item shown to [audience]. Literal: club items need a shared club, friends items need
  /// a friendship (a friend outside my clubs does not see club items, and a club member who is not a friend does not
  /// see friends items).
  static bool canSee(RidingAudience audience, RidingViewer viewer) {
    if (viewer.isSelf) return true;
    return switch (audience) {
      RidingAudience.everyone => true,
      RidingAudience.club => viewer.sharesClub,
      RidingAudience.friends => viewer.isFriend,
      RidingAudience.me => false,
    };
  }

  /// [value] as [viewer] may see it.
  Visible<T> apply<T>(RidingItem item, T value, RidingViewer viewer) => canSee(of(item), viewer) ? Visible.shown(value) : Visible<T>.hidden();

  @override
  bool operator ==(Object other) =>
      other is RidingPrivacy && other.level == level && other.roadPoints == roadPoints && other.badges == badges && other.awards == awards && other.rideStats == rideStats;

  @override
  int get hashCode => Object.hash(level, roadPoints, badges, awards, rideStats);
}

/// A value another rider chose to show, or "hidden by rider". Hidden is never a blank or a zero.
sealed class Visible<T> {
  const Visible();
  const factory Visible.shown(T value) = Shown<T>;
  const factory Visible.hidden() = Hidden<T>;

  bool get isHidden;

  /// The value, or null when hidden (callers show a lock, never a 0).
  T? get valueOrNull;

  R fold<R>({required R Function(T value) shown, required R Function() hidden});

  /// From a gateway field: `{hidden: true}` (or the field missing, or a value [read] cannot read) is hidden.
  static Visible<T> parse<T>(Object? raw, T? Function(Object? v) read) {
    if (raw == null) return Visible<T>.hidden();
    if (raw is Map && raw['hidden'] == true) return Visible<T>.hidden();
    final v = read(raw);
    return v == null ? Visible<T>.hidden() : Visible.shown(v);
  }

  /// The wire form: the value from [write], or `{hidden: true}`.
  Object? toJson(Object? Function(T v) write) => fold(shown: write, hidden: () => const {'hidden': true});
}

final class Shown<T> extends Visible<T> {
  const Shown(this.value);
  final T value;
  @override
  bool get isHidden => false;
  @override
  T? get valueOrNull => value;
  @override
  R fold<R>({required R Function(T value) shown, required R Function() hidden}) => shown(value);
  @override
  bool operator ==(Object other) => other is Shown<T> && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

final class Hidden<T> extends Visible<T> {
  const Hidden();
  @override
  bool get isHidden => true;
  @override
  T? get valueOrNull => null;
  @override
  R fold<R>({required R Function(T value) shown, required R Function() hidden}) => hidden();
  @override
  bool operator ==(Object other) => other is Hidden<T>;
  @override
  int get hashCode => 0;
}

/// The plain line shown for a hidden item.
const String hiddenByRider = 'Hidden by rider';

// ------------------------------------------------------------------------------------------------------------------
// v3.62 "Who sees what" (owner, 4 Dec 2026; gateway src/profile_share.js). ONE model for what other riders see on a
// profile, replacing "Show my ride totals to everyone" and the per-item audiences above (kept only for the Road cred
// screens of older builds; the gateway translates them):
//  * Everyone, always (not a choice): total km, rides, level and Road points, patch count, riding since, city.
//  * Friends, the rider's choice (each switch defaults ON): ride stats in detail, the ride list, garage, patches in
//    detail, clubs, rider score, last ride. "Show bio to everyone" (default ON; off = friends only).
//  * Never shown to other riders: exact places, home and commute places, speed rankings, phone, e-mail, Medical ID.
// A stranger never gets a friends item, whatever the switch says; the gateway enforces it and sends `visible`.

/// What everyone sees, always (the read-only list on "Who sees what").
enum EveryoneItem {
  totalKm('totalKm', 'Total km'),
  rides('rides', 'Rides'),
  level('level', 'Level and Road points'),
  patchCount('patchCount', 'How many patches'),
  ridingSince('ridingSince', 'Riding since'),
  city('city', 'City');

  const EveryoneItem(this.wire, this.label);
  final String wire;
  final String label;
}

/// What friends see when the rider leaves it on.
enum FriendItem {
  rideStats('rideStats', 'Ride stats', 'Hours, longest and average ride, monthly distance'),
  rideList('rideList', 'Rides on my profile', 'Ride tiles with km and date'),
  garage('garage', 'Garage', 'Your bikes'),
  patches('patches', 'Patches and awards', 'Each patch and award in detail'),
  clubs('clubs', 'Clubs', 'Public clubs you ride with'),
  riderScore('riderScore', 'Rider score', 'Your safe riding score'),
  lastRide('lastRide', 'Last ride', 'When and how far');

  const FriendItem(this.wire, this.label, this.sub);
  final String wire;
  final String label;
  final String sub;
}

/// Never shown to another rider (the plain list on "Who sees what").
const List<String> neverShownItems = ['Exact places and routes', 'Home and commute places', 'Speed rankings', 'Phone and e-mail', 'Medical ID'];

/// Why a friends item is not shown to this viewer.
enum ProfileLock {
  none(''),
  friendsOnly('Friends only'),
  riderHidden(hiddenByRider);

  const ProfileLock(this.label);
  final String label;
}

/// The rider's "Who sees what" switches: `friendsSee` (one bool per [FriendItem]) and `bioPublic`.
class ProfileShare {
  const ProfileShare({this.friends = const {}, this.bioPublic = true});

  /// Every friends item on, bio to everyone.
  static const ProfileShare defaults = ProfileShare();

  /// Only the items that are OFF need to be listed; a missing item is on.
  final Map<FriendItem, bool> friends;
  final bool bioPublic;

  bool on(FriendItem item) => friends[item] ?? true;

  ProfileShare withItem(FriendItem item, bool value) => ProfileShare(friends: {...friends, item: value}, bioPublic: bioPublic);
  ProfileShare withBioPublic(bool value) => ProfileShare(friends: friends, bioPublic: value);

  /// From GET /me/profile (`friendsSee`, `bioPublic`); anything unreadable is the default (on).
  static ProfileShare fromJson(Object? friendsSee, Object? bioPublic) {
    final m = friendsSee is Map ? friendsSee : const {};
    return ProfileShare(
      friends: {for (final i in FriendItem.values) if (m[i.wire] is bool) i: m[i.wire] as bool},
      bioPublic: bioPublic != false,
    );
  }

  /// The PATCH /me/privacy body: always every item (the offline queue merges bodies shallowly).
  Map<String, Object> toJson() => {
        'friendsSee': {for (final i in FriendItem.values) i.wire: on(i)},
        'bioPublic': bioPublic,
      };

  /// What [viewer] may see (the same rule the gateway enforces): self everything, a friend the switches, anyone else
  /// no friends item.
  bool visibleTo(FriendItem item, RidingViewer viewer) => viewer.isSelf || (viewer.isFriend && on(item));
  bool bioVisibleTo(RidingViewer viewer) => viewer.isSelf || viewer.isFriend || bioPublic;

  /// The lock for an item another rider did not get, from the gateway's `visible` map. An older gateway sends no map:
  /// [hasData] (the item's data arrived) decides then.
  static ProfileLock lockOf(FriendItem item, Map<String, bool>? visible, {required bool isFriend, bool isSelf = false, bool hasData = false}) {
    if (isSelf) return ProfileLock.none;
    final shown = visible == null ? hasData : visible[item.wire] == true;
    if (shown) return ProfileLock.none;
    return isFriend ? ProfileLock.riderHidden : ProfileLock.friendsOnly;
  }

  @override
  bool operator ==(Object other) => other is ProfileShare && other.bioPublic == bioPublic && FriendItem.values.every((i) => other.on(i) == on(i));

  @override
  int get hashCode => Object.hash(bioPublic, Object.hashAll([for (final i in FriendItem.values) on(i)]));
}
