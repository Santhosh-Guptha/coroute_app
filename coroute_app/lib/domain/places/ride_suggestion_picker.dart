// v3.64 (#52, round r31) a place other riders liked, shown once as a small chip on the cockpit map while riding.
// Pure Dart (no Flutter): which suggestion, if any, to show right now.
//
// Rules (never spoken; the chip is silent and dismissible):
// - never while an SOS / any alert is open;
// - at most one chip every 20 minutes, and each place at most once per ride;
// - the place must be 300 m to 5 km AHEAD of me along the route, and within 1.5 km of the route line;
// - food: at meal time (12:00-15:00, 19:00-22:00) or after 2 h riding since the last stop (or the ride start);
// - stay: from 17:00 on a ride that has lasted 3 h or more;
// - the best one wins: rating, then more riders, then the nearest.
import 'dart:math' as math;

import 'place_suggestion.dart';

class RideSuggestionPick {
  const RideSuggestionPick(this.suggestion, this.aheadM);
  final PlaceSuggestion suggestion;
  final int aheadM;

  /// "Riders liked: Hill Dhaba ★4.5 · 3 km ahead".
  String get label {
    final d = aheadM < 1000 ? '${(aheadM / 100).round() * 100} m' : '${(aheadM / 1000).toStringAsFixed(aheadM < 10000 ? 1 : 0).replaceAll('.0', '')} km';
    return 'Riders liked: ${suggestion.name} ★${suggestion.rating.toStringAsFixed(1)} · $d ahead';
  }
}

class RideSuggestionPicker {
  RideSuggestionPicker({Set<String>? shown, this.lastShownMs}) : shown = {...?shown};

  static const Duration gap = Duration(minutes: 20);
  static const double minAheadM = 300, maxAheadM = 5000, maxOffRouteM = 1500;
  static const Duration foodAfterRiding = Duration(hours: 2);
  static const Duration stayAfterRiding = Duration(hours: 3);

  /// Places already shown on this ride.
  final Set<String> shown;
  int? lastShownMs;

  static bool mealTime(DateTime local) => (local.hour >= 12 && local.hour < 15) || (local.hour >= 19 && local.hour < 22);

  /// Picks without recording; call [markShown] when the chip is actually displayed.
  RideSuggestionPick? pick({
    required List<PlaceSuggestion> suggestions,
    required List<(double, double)> route,
    required double myLat,
    required double myLng,
    required DateTime nowLocal,
    required int nowMs,
    required int rideStartMs,
    int? lastStopEndMs,
    required bool alertOpen,
  }) {
    if (alertOpen || suggestions.isEmpty || route.length < 2 || rideStartMs <= 0) return null;
    if (lastShownMs != null && nowMs - lastShownMs! < gap.inMilliseconds) return null;
    final sinceStop = nowMs - math.max(rideStartMs, lastStopEndMs ?? 0);
    final riding = nowMs - rideStartMs;
    final foodOk = mealTime(nowLocal) || sinceStop >= foodAfterRiding.inMilliseconds;
    final stayOk = nowLocal.hour >= 17 && riding >= stayAfterRiding.inMilliseconds;
    if (!foodOk && !stayOk) return null;

    final line = _Line(route);
    final me = line.project(myLat, myLng);
    if (me == null || me.offM > maxOffRouteM) return null; // off the route: the line says nothing about "ahead"
    RideSuggestionPick? best;
    for (final s in suggestions) {
      if (shown.contains(s.placeId)) continue;
      if (s.isStay ? !stayOk : !foodOk) continue;
      final p = line.project(s.lat, s.lng, fromAlongM: me.alongM); // round trips: the pass ahead of me, not the way back
      if (p == null || p.offM > maxOffRouteM) continue;
      final ahead = p.alongM - me.alongM;
      if (ahead < minAheadM || ahead > maxAheadM) continue;
      final cand = RideSuggestionPick(s, ahead.round());
      if (best == null || _better(cand, best)) best = cand;
    }
    return best;
  }

  void markShown(String placeId, int nowMs) {
    shown.add(placeId);
    lastShownMs = nowMs;
  }

  static bool _better(RideSuggestionPick a, RideSuggestionPick b) {
    if ((a.suggestion.rating - b.suggestion.rating).abs() >= 0.05) return a.suggestion.rating > b.suggestion.rating;
    if (a.suggestion.riders != b.suggestion.riders) return a.suggestion.riders > b.suggestion.riders;
    return a.aheadM < b.aheadM;
  }
}

class _Proj {
  const _Proj(this.alongM, this.offM);
  final double alongM, offM;
}

/// A polyline in a local flat projection (fine for a few hundred km), with distance along it.
class _Line {
  _Line(List<(double, double)> pts)
      : _lat0 = pts.first.$1,
        _kx = 111320.0 * math.cos(pts.first.$1 * math.pi / 180),
        _pts = pts {
    _cum.add(0);
    for (var i = 1; i < pts.length; i++) {
      final a = _xy(pts[i - 1]), b = _xy(pts[i]);
      _cum.add(_cum.last + math.sqrt(math.pow(b.$1 - a.$1, 2) + math.pow(b.$2 - a.$2, 2)));
    }
  }

  final double _lat0, _kx;
  final List<(double, double)> _pts;
  final List<double> _cum = [];
  static const double _ky = 110540.0;

  (double, double) _xy((double, double) p) => ((p.$2) * _kx, (p.$1 - _lat0) * _ky);

  /// The nearest point of the line (only parts at or after [fromAlongM] when given).
  _Proj? project(double lat, double lng, {double? fromAlongM}) {
    final q = _xy((lat, lng));
    _Proj? best;
    for (var i = 1; i < _pts.length; i++) {
      if (fromAlongM != null && _cum[i] < fromAlongM) continue;
      final a = _xy(_pts[i - 1]), b = _xy(_pts[i]);
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
      final len2 = dx * dx + dy * dy;
      final t = len2 == 0 ? 0.0 : (((q.$1 - a.$1) * dx + (q.$2 - a.$2) * dy) / len2).clamp(0.0, 1.0);
      final px = a.$1 + t * dx, py = a.$2 + t * dy;
      final off = math.sqrt(math.pow(q.$1 - px, 2) + math.pow(q.$2 - py, 2));
      if (best == null || off < best.offM) best = _Proj(_cum[i - 1] + t * math.sqrt(len2), off);
    }
    return best;
  }
}
