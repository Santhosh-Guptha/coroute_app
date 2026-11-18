import '../tracking/geo_math.dart';

/// Which route line the cockpit draws (v3.64, field report "planned route slow").
///
/// Setting a destination, the gateway first says DESTINATION and only later ROUTE (the routing
/// service can take many seconds, longer on retries). Until then the map showed nothing, or the OLD
/// route to the old destination. Now:
///  * the real route, when it ends at the destination;
///  * else the last good route of this ride (kept on the phone) when it ends at the destination;
///  * else at once a dashed guide: from the start (or my position) through the planned stops to the
///    destination, replaced as soon as the real route arrives.
/// Recorded breadcrumbs (a ride with no planned route) are drawn as before.
class RouteChoice {
  const RouteChoice(this.points, {this.provisional = false, this.fromCache = false});
  final List<(double, double)> points;

  /// A straight dashed guide: the real route is on its way.
  final bool provisional;

  /// The last good route of this ride (the convoy has none right now).
  final bool fromCache;

  static const RouteChoice none = RouteChoice(<(double, double)>[]);
}

class ProvisionalRoute {
  const ProvisionalRoute._();

  /// A route ending farther than this from the destination belongs to an older destination.
  static const double endsAwayM = 300;

  static bool _valid((double, double)? p) => p != null && p.$1.isFinite && p.$2.isFinite && !(p.$1 == 0 && p.$2 == 0);

  /// True when [line] ends near [dest].
  static bool endsAt(List<(double, double)> line, (double, double) dest) {
    if (line.length < 2) return false;
    final (lat, lng) = line.last;
    return GeoMath.haversine(lat, lng, dest.$1, dest.$2) <= endsAwayM;
  }

  /// Straight guide: [start] (else [me]) -> planned [stops] in order -> [dest]. Empty when there is no
  /// destination or no first point.
  static List<(double, double)> guide({(double, double)? start, (double, double)? me, List<(double, double)> stops = const [], (double, double)? dest}) {
    if (!_valid(dest)) return const [];
    final first = _valid(start) ? start : (_valid(me) ? me : null);
    final pts = <(double, double)>[?first, for (final s in stops) if (_valid(s)) s, dest!];
    // Drop repeats (a stop on top of the start, say).
    final out = <(double, double)>[];
    for (final p in pts) {
      if (out.isEmpty || GeoMath.haversine(out.last.$1, out.last.$2, p.$1, p.$2) > 1) out.add(p);
    }
    return out.length >= 2 ? out : const [];
  }

  /// The line to draw.
  ///
  /// [routeLine]: the convoy's route points when it has a planned route ([hasRoute]), else its breadcrumbs.
  /// [cached]: the last good route of this ride, if any.
  static RouteChoice choose({
    required List<(double, double)> routeLine,
    required bool hasRoute,
    (double, double)? dest,
    (double, double)? start,
    (double, double)? me,
    List<(double, double)> stops = const [],
    List<(double, double)>? cached,
  }) {
    if (!_valid(dest)) return RouteChoice(routeLine);
    if (hasRoute && endsAt(routeLine, dest!)) return RouteChoice(routeLine);
    if (!hasRoute && routeLine.length >= 2) return RouteChoice(routeLine); // breadcrumbs
    if (cached != null && endsAt(cached, dest!)) return RouteChoice(cached, fromCache: true);
    final g = guide(start: start, me: me, stops: stops, dest: dest);
    if (g.length >= 2) return RouteChoice(g, provisional: true);
    return RouteChoice(routeLine);
  }
}

/// The last good (non-approximate) route line per ride, kept while the app runs.
class RouteLineCache {
  RouteLineCache._();
  static final Map<String, List<(double, double)>> _byRide = {};

  static List<(double, double)>? of(String rideId) => _byRide[rideId];

  static void put(String rideId, List<(double, double)> line) {
    if (line.length < 2) return;
    _byRide.remove(rideId);
    _byRide[rideId] = List.unmodifiable(line);
    while (_byRide.length > 4) {
      _byRide.remove(_byRide.keys.first);
    }
  }

  static void drop(String rideId) => _byRide.remove(rideId);
}
