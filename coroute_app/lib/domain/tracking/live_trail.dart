import 'geo_math.dart';

/// v3.64 the line I have ridden, drawn on the cockpit map from MY OWN location fixes as they arrive
/// (field report: "ridden track lags"). It used to depend on the server's echo and the route match only.
///
/// * Each accepted fix is appended at once ([add] returns true when the line changed).
/// * The map redraws it at most once a second ([redrawDue]); the newest point is never dropped.
/// * Jitter is ignored: points closer than [minStepM] to the last one, or with poor accuracy.
/// * The line stays light: past [maxPoints] the older part is simplified (Douglas-Peucker, [simplifyM])
///   and, if still too long, the oldest points go. The newest [keepRecent] points are kept as they are.
///
/// Pure (no Flutter): tests in test/live_trail_364_test.dart.
class LiveTrail {
  LiveTrail({
    this.minStepM = 5,
    this.maxAccuracyM = 50,
    this.maxPoints = 1500,
    this.keepRecent = 300,
    this.simplifyM = 8,
    this.redrawEveryMs = 1000,
    this.maxJumpM = 2000,
  });

  final double minStepM;
  final double maxAccuracyM;
  final int maxPoints;
  final int keepRecent;
  final double simplifyM;
  final int redrawEveryMs;

  /// A single jump farther than this (a wrong fix, or a fresh start far away) starts a new piece
  /// instead of drawing a straight line across the map.
  final double maxJumpM;

  final List<List<(double, double)>> _pieces = [<(double, double)>[]];
  int _lastTs = 0;
  int _version = 0;
  int _drawnVersion = -1;
  int _drawnAtMs = -1 << 40;

  /// Changes whenever the line changes (for caching map points).
  int get version => _version;

  /// The pieces of the line, oldest first (each has at least 2 points to be drawable).
  List<List<(double, double)>> get pieces => [for (final p in _pieces) if (p.length >= 2) List.unmodifiable(p)];

  int get pointCount => _pieces.fold(0, (n, p) => n + p.length);

  /// Appends one fix. False when it was ignored (old, inaccurate, invalid or too close).
  bool add(double lat, double lng, {required int tsMs, double accuracyM = 0}) {
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0) || lat.abs() > 85 || lng.abs() > 180) return false;
    if (!accuracyM.isFinite || accuracyM > maxAccuracyM) return false;
    if (tsMs <= _lastTs) return false; // out of order or repeated
    final cur = _pieces.last;
    if (cur.isNotEmpty) {
      final (pLat, pLng) = cur.last;
      final d = GeoMath.haversine(pLat, pLng, lat, lng);
      if (d < minStepM) return false;
      if (d > maxJumpM) {
        if (cur.length < 2) cur.clear();
        if (cur.isNotEmpty) _pieces.add(<(double, double)>[]);
      }
    }
    _lastTs = tsMs;
    _pieces.last.add((lat, lng));
    _trim();
    _version++;
    return true;
  }

  /// True when the map should redraw now: something changed and the last redraw was at least
  /// [redrawEveryMs] ago. Call [markDrawn] after redrawing.
  bool redrawDue(int nowMs) => _version != _drawnVersion && nowMs - _drawnAtMs >= redrawEveryMs;

  /// Milliseconds until the next redraw may happen (0 when due now, -1 when nothing changed).
  int waitMs(int nowMs) {
    if (_version == _drawnVersion) return -1;
    final w = redrawEveryMs - (nowMs - _drawnAtMs);
    return w < 0 ? 0 : w;
  }

  void markDrawn(int nowMs) {
    _drawnVersion = _version;
    _drawnAtMs = nowMs;
  }

  void clear() {
    _pieces
      ..clear()
      ..add(<(double, double)>[]);
    _lastTs = 0;
    _version++;
  }

  void _trim() {
    if (pointCount <= maxPoints) return;
    // Simplify every piece except the newest [keepRecent] points of the current one.
    for (var i = 0; i < _pieces.length; i++) {
      final p = _pieces[i];
      final isLast = i == _pieces.length - 1;
      if (!isLast) {
        _pieces[i] = GeoMath.simplify(p, toleranceM: simplifyM).toList();
        continue;
      }
      if (p.length <= keepRecent + 2) continue;
      final cut = p.length - keepRecent;
      final old = GeoMath.simplify(p.sublist(0, cut + 1), toleranceM: simplifyM);
      _pieces[i] = [...old.take(old.length - 1), ...p.sublist(cut)];
    }
    // Still too long (a very long ride): drop the oldest points / pieces.
    while (pointCount > maxPoints && _pieces.isNotEmpty) {
      final first = _pieces.first;
      final over = pointCount - maxPoints;
      if (_pieces.length > 1 && first.length <= over) {
        _pieces.removeAt(0);
      } else {
        first.removeRange(0, over < first.length - 1 ? over : first.length - 1);
        break;
      }
    }
  }
}

/// One trail per ride, kept while the app runs, so leaving and reopening the cockpit keeps the line.
class LiveTrails {
  LiveTrails._();
  static final Map<String, LiveTrail> _byRide = {};

  static LiveTrail of(String rideId) {
    final t = _byRide.remove(rideId) ?? LiveTrail();
    _byRide[rideId] = t; // most recent last
    while (_byRide.length > 3) {
      _byRide.remove(_byRide.keys.first);
    }
    return t;
  }

  static void drop(String rideId) => _byRide.remove(rideId);
}
