// v3.62 wave 3 Home (design canvas "CoRoute v3.62 Redesign", boards Home_* and Home_CardMenus). Pure Dart: which
// Home state shows, the rider's card order and hidden cards (saved on the phone only), and the next patch to show.
//
// Emergency and the "Ride now" card are not in [HomeCard]: they can never be moved or hidden (the board: "Emergency
// button: always on top", "Ride now and next steps: always first", "No hide option: this card holds Start ride").
import '../road_cred/badges.dart';

/// The Home cards a rider may reorder or hide (Home_CardMenus "Customise Home").
enum HomeCard {
  nextTrip('Your next trip', ''),
  roadCred('Road cred', 'Road points, streak and next patch'),
  ridesNear('Rides near you', ''),
  crews('From your crews', ''),
  stats('Ride stats', ''),
  bike('Bike status', '');

  const HomeCard(this.label, this.sub);
  final String label;
  final String sub;

  static HomeCard? byName(Object? v) {
    for (final c in values) {
      if (c.name == v) return c;
    }
    return null;
  }
}

/// The order and the hidden cards. Unknown names are dropped, missing cards are added at the end (so a new card in a
/// later version shows up), and duplicates are removed.
class HomeLayout {
  const HomeLayout({this.order = HomeCard.values, this.hidden = const {}});

  final List<HomeCard> order;
  final Set<HomeCard> hidden;

  static const HomeLayout defaults = HomeLayout();

  /// Where the layout lives on the phone (SharedPreferences). Never sent anywhere.
  static const String prefsKey = 'coroute_home_layout_v362';

  factory HomeLayout.fromJson(Object? raw) {
    final m = raw is Map ? raw : const {};
    final seen = <HomeCard>[];
    for (final v in (m['order'] is List ? m['order'] as List : const [])) {
      final c = HomeCard.byName(v);
      if (c != null && !seen.contains(c)) seen.add(c);
    }
    for (final c in HomeCard.values) {
      if (!seen.contains(c)) seen.add(c);
    }
    final hidden = <HomeCard>{};
    for (final v in (m['hidden'] is List ? m['hidden'] as List : const [])) {
      final c = HomeCard.byName(v);
      if (c != null) hidden.add(c);
    }
    return HomeLayout(order: List.unmodifiable(seen), hidden: Set.unmodifiable(hidden));
  }

  Map<String, Object?> toJson() => {
        'order': [for (final c in order) c.name],
        'hidden': [for (final c in HomeCard.values) if (hidden.contains(c)) c.name],
      };

  /// The cards that show, in order.
  List<HomeCard> get visible => [for (final c in order) if (!hidden.contains(c)) c];

  bool shows(HomeCard c) => !hidden.contains(c);

  /// Moves [c] by [delta] places (negative = up), clamped to the list.
  HomeLayout move(HomeCard c, int delta) {
    final list = List<HomeCard>.of(order);
    final i = list.indexOf(c);
    if (i < 0) return this;
    final j = (i + delta).clamp(0, list.length - 1);
    if (i == j) return this;
    list
      ..removeAt(i)
      ..insert(j, c);
    return HomeLayout(order: List.unmodifiable(list), hidden: hidden);
  }

  HomeLayout setShown(HomeCard c, bool show) =>
      HomeLayout(order: order, hidden: Set.unmodifiable(show ? ({...hidden}..remove(c)) : {...hidden, c}));

  bool get isDefault => _sameOrder(order, HomeCard.values) && hidden.isEmpty;

  static bool _sameOrder(List<HomeCard> a, List<HomeCard> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) => other is HomeLayout && _sameOrder(order, other.order) && hidden.length == other.hidden.length && hidden.containsAll(other.hidden);

  @override
  int get hashCode => Object.hash(Object.hashAll(order), Object.hashAllUnordered(hidden));
}

/// Which Home shows (Home_Default, Home_NewRider, Home_RideToday, Home_RideActive).
enum HomeMode { normal, newRider, rideToday, rideActive }

class HomeModes {
  HomeModes._();

  /// [rideActive]: a live ride is on. [nextTripAt]: the next planned trip I am in (ms), if any. [rides]: finished
  /// rides on this phone. [hasTrips]: any planned trip at all. A new rider has neither rides nor trips.
  static HomeMode pick({required bool rideActive, int? nextTripAt, required int rides, required bool hasTrips, required DateTime now}) {
    if (rideActive) return HomeMode.rideActive;
    if (nextTripAt != null) {
      final at = DateTime.fromMillisecondsSinceEpoch(nextTripAt);
      final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
      if (sameDay && at.isAfter(now.subtract(const Duration(hours: 3)))) return HomeMode.rideToday;
    }
    if (rides == 0 && !hasTrips) return HomeMode.newRider;
    return HomeMode.normal;
  }

  /// "T-minus" text for the ride-today card: "2 h 10 m", "45 m", or "Now" once the time has come.
  static String tMinus(int atMs, DateTime now) {
    final d = DateTime.fromMillisecondsSinceEpoch(atMs).difference(now);
    if (d.inMinutes <= 0) return 'Now';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return h > 0 ? '$h h $m m' : '$m m';
  }
}

/// The patch to tease on Home ("Next patch: ??? · Rare"): the unearned patch with the most progress; a tie goes to the
/// rarer tier. Locked patches with no progress only show when nothing is in progress. Null when every patch is earned.
RiderBadge? nextPatch(List<RiderBadge> badges) {
  RiderBadge? best;
  for (final b in badges) {
    if (b.earned) continue;
    if (best == null) {
      best = b;
      continue;
    }
    final fb = b.progressFraction, fa = best.progressFraction;
    if (fb > fa || (fb == fa && b.tier.index > best.tier.index)) best = b;
  }
  return best;
}

/// The text of the next patch line: the name, or "???" for a mystery patch, then the tier.
String nextPatchTitle(RiderBadge b) => 'Next patch: ${b.displayName} · ${b.tier.label}';
