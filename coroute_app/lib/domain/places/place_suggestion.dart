// v3.64 places other riders liked along my route (GET /api/places/suggest) and my review points
// (GET /api/me/review-points). Pure Dart: wire parsing only.
import 'place_poi.dart';
import 'poi_category.dart';

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.name,
    required this.category,
    required this.lat,
    required this.lng,
    required this.rating,
    required this.riders,
    this.distanceM = 0,
    this.bikeFriendly = false,
    this.topChips = const [],
    this.why = const [],
  });

  final String placeId;
  final String name;

  /// 'food' or 'stay'.
  final String category;
  final double lat, lng;
  final double rating;
  final int riders;
  final int distanceM;
  final bool bikeFriendly;
  final List<String> topChips;
  final List<String> why;

  bool get isStay => category == 'stay';

  /// "4.6★ · 7 riders · 300 m off the route".
  String get subtitle {
    final off = distanceM < 150 ? 'on the route' : (distanceM < 1000 ? '$distanceM m off the route' : '${(distanceM / 1000).toStringAsFixed(1)} km off the route');
    return '${rating.toStringAsFixed(1)}★ · $riders rider${riders == 1 ? '' : 's'} · $off';
  }

  /// As a map place (so stopping there asks "How was (name)?").
  PlacePoi toPoi() => PlacePoi(id: placeId, lat: lat, lng: lng, category: isStay ? PoiCategory.stay : PoiCategory.food, tags: {'name': name});

  static PlaceSuggestion? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['placeId'], name = j['name'], lat = j['lat'], lng = j['lng'];
    if (id is! String || id.isEmpty || name is! String || lat is! num || lng is! num) return null;
    final cat = j['category'] == 'stay' ? 'stay' : 'food';
    List<String> strs(Object? x) => x is List ? [for (final e in x) if (e is String) e] : const [];
    return PlaceSuggestion(
      placeId: id,
      name: name,
      category: cat,
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      rating: (j['rating'] as num?)?.toDouble() ?? 0,
      riders: (j['riders'] as num?)?.toInt() ?? (j['count'] as num?)?.toInt() ?? 0,
      distanceM: (j['distanceM'] as num?)?.toInt() ?? 0,
      bikeFriendly: j['bikeFriendly'] == true,
      topChips: strs(j['topChips']),
      why: strs(j['why']),
    );
  }

  static List<PlaceSuggestion> listFrom(Object? res) {
    if (res is! Map || res['places'] is! List) return const [];
    return [for (final p in res['places'] as List) ?PlaceSuggestion.fromJson(p)];
  }
}

class ReviewPoints {
  const ReviewPoints({required this.total, this.today = 0, this.reviews = 0, this.dayCap = 60, this.entries = const []});

  final int total;
  final int today;
  final int reviews;
  final int dayCap;
  final List<({String kind, int points, int at, String? place})> entries;

  static String labelOf(String kind) => switch (kind) {
        'REVIEW' => 'Review',
        'TAGS' => 'Tags',
        'TEXT' => 'A few words',
        'SUGGESTED' => 'Reviewed a suggested place',
        'STOP_REASON' => 'Said why you stopped',
        'REVERSAL' => 'Review removed',
        _ => 'Points',
      };

  static ReviewPoints? fromJson(Object? j) {
    if (j is! Map || j['total'] is! num) return null;
    final list = <({String kind, int points, int at, String? place})>[];
    if (j['entries'] is List) {
      for (final e in j['entries'] as List) {
        if (e is! Map || e['kind'] is! String || e['points'] is! num) continue;
        list.add((kind: e['kind'] as String, points: (e['points'] as num).toInt(), at: (e['at'] as num?)?.toInt() ?? 0, place: e['place'] as String?));
      }
    }
    return ReviewPoints(
      total: (j['total'] as num).toInt(),
      today: (j['today'] as num?)?.toInt() ?? 0,
      reviews: (j['reviews'] as num?)?.toInt() ?? 0,
      dayCap: (j['dayCap'] as num?)?.toInt() ?? 60,
      entries: list,
    );
  }
}
