// v3.62 wave 3 Explore (boards Exp_Filters and Exp_Customise): the rider's feed choices (moods, range, section order
// and hidden sections, saved on this phone) and the filter sheet's choices. Pure Dart. Moods are the admin's Explore
// categories and sections follow the admin's list: a rider can hide or reorder, never add.

import 'destinations.dart';
import 'explore_config.dart';

/// The sections a rider can show, hide and reorder ("Suggest" stays last and always on).
const List<String> exploreFeedSections = [ExploreSectionId.featured, ExploreSectionId.nearYou, ExploreSectionId.riderRoutes, ExploreSectionId.categories];

/// "How far from you" steps, in km; null is "Any".
const List<int?> exploreRangeSteps = [25, 50, 100, 150, 200, 300, null];

String exploreRangeLabel(int? km) => km == null ? 'Any' : '~$km km';

class ExploreFeedPrefs {
  static const String prefsKey = 'coroute_explore_feed_v362';
  static const int maxMoods = 5;

  /// Category ids the rider picked as moods (shown first as chips). Empty: the admin's order.
  final List<String> moods;

  /// My range in km; null is any distance.
  final int? rangeKm;

  /// Section ids in the rider's order (always every id of [exploreFeedSections]).
  final List<String> order;
  final Set<String> hidden;

  const ExploreFeedPrefs({this.moods = const [], this.rangeKm, this.order = exploreFeedSections, this.hidden = const {}});

  static const ExploreFeedPrefs defaults = ExploreFeedPrefs();

  /// Reads saved prefs; drops unknown or duplicate sections, appends missing ones, keeps at most [maxMoods] moods.
  factory ExploreFeedPrefs.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final m = raw['moods'], o = raw['order'], h = raw['hidden'], r = raw['rangeKm'];
    final moods = <String>[];
    if (m is List) {
      for (final x in m) {
        if (x is String && x.isNotEmpty && !moods.contains(x) && moods.length < maxMoods) moods.add(x);
      }
    }
    final order = <String>[];
    if (o is List) {
      for (final x in o) {
        if (x is String && exploreFeedSections.contains(x) && !order.contains(x)) order.add(x);
      }
    }
    for (final s in exploreFeedSections) {
      if (!order.contains(s)) order.add(s);
    }
    final hidden = <String>{if (h is List) for (final x in h) if (x is String && exploreFeedSections.contains(x)) x};
    final range = r is num && exploreRangeSteps.contains(r.toInt()) ? r.toInt() : null;
    return ExploreFeedPrefs(moods: moods, rangeKm: range, order: order, hidden: hidden);
  }

  Map<String, Object?> toJson() => {'moods': moods, 'rangeKm': rangeKm, 'order': order, 'hidden': hidden.toList()..sort()};

  List<String> get visible => [for (final s in order) if (!hidden.contains(s)) s];
  bool shows(String section) => !hidden.contains(section);
  bool get isDefault => moods.isEmpty && rangeKm == null && hidden.isEmpty && _sameList(order, exploreFeedSections);

  ExploreFeedPrefs copyWith({List<String>? moods, int? rangeKm, bool anyRange = false, List<String>? order, Set<String>? hidden}) =>
      ExploreFeedPrefs(moods: moods ?? this.moods, rangeKm: anyRange ? null : (rangeKm ?? this.rangeKm), order: order ?? this.order, hidden: hidden ?? this.hidden);

  /// Adds or removes a mood; adding past [maxMoods] does nothing.
  ExploreFeedPrefs toggleMood(String id) {
    if (moods.contains(id)) return copyWith(moods: [for (final x in moods) if (x != id) x]);
    if (moods.length >= maxMoods) return this;
    return copyWith(moods: [...moods, id]);
  }

  ExploreFeedPrefs move(String section, int delta) {
    final i = order.indexOf(section);
    if (i < 0) return this;
    final j = (i + delta).clamp(0, order.length - 1);
    if (i == j) return this;
    final next = List.of(order)..removeAt(i);
    next.insert(j, section);
    return copyWith(order: next);
  }

  ExploreFeedPrefs setShown(String section, bool shown) => copyWith(hidden: shown ? ({...hidden}..remove(section)) : {...hidden, section});

  /// The mood chips to show: the rider's moods first (those the admin still offers), then the rest, in the admin's order.
  List<ExploreCategory> chips(List<ExploreCategory> available) {
    final byId = {for (final c in available) c.id: c};
    return [for (final id in moods) if (byId[id] != null) byId[id]!, for (final c in available) if (!moods.contains(c.id)) c];
  }

  @override
  bool operator ==(Object other) =>
      other is ExploreFeedPrefs && other.rangeKm == rangeKm && _sameList(other.moods, moods) && _sameList(other.order, order) && other.hidden.length == hidden.length && other.hidden.containsAll(hidden);

  @override
  int get hashCode => Object.hash(rangeKm, Object.hashAll(moods), Object.hashAll(order), Object.hashAll(hidden.toList()..sort()));
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

enum ExploreSort {
  nearest('Nearest first'),
  mostRoutes('Most rider routes');

  const ExploreSort(this.label);
  final String label;
}

/// The "Dial in your ride" filter sheet: how far, which ride kinds, and the order. Places only: open rides, road type
/// and how hard need gateway fields (listed as gaps).
class ExploreFilter {
  final int? rangeKm;
  final Set<String> kinds;
  final ExploreSort sort;
  const ExploreFilter({this.rangeKm, this.kinds = const {}, this.sort = ExploreSort.nearest});

  static const ExploreFilter none = ExploreFilter();

  /// How many filters are set (the badge on the filter button).
  int get count => (rangeKm != null ? 1 : 0) + (kinds.isNotEmpty ? 1 : 0) + (sort != ExploreSort.nearest ? 1 : 0);

  ExploreFilter copyWith({int? rangeKm, bool anyRange = false, Set<String>? kinds, ExploreSort? sort}) =>
      ExploreFilter(rangeKm: anyRange ? null : (rangeKm ?? this.rangeKm), kinds: kinds ?? this.kinds, sort: sort ?? this.sort);

  /// Places that fit. A place with no known distance (no location) is kept: the range cannot rule it out.
  List<RankedDestination> apply(List<RankedDestination> ranked, Map<String, int> routeCounts) {
    final out = [
      for (final r in ranked)
        if ((rangeKm == null || r.roadKm == null || r.roadKm! <= rangeKm!) && (kinds.isEmpty || kinds.any(r.destination.fitsKey))) r,
    ];
    if (sort == ExploreSort.mostRoutes) {
      final idx = {for (var i = 0; i < out.length; i++) out[i].destination.id: i};
      out.sort((a, b) {
        final c = (routeCounts[b.destination.id] ?? 0).compareTo(routeCounts[a.destination.id] ?? 0);
        return c != 0 ? c : idx[a.destination.id]!.compareTo(idx[b.destination.id]!);
      });
    }
    return out;
  }

  @override
  bool operator ==(Object other) => other is ExploreFilter && other.rangeKm == rangeKm && other.sort == sort && other.kinds.length == kinds.length && other.kinds.containsAll(kinds);

  @override
  int get hashCode => Object.hash(rangeKm, sort, Object.hashAll(kinds.toList()..sort()));
}
