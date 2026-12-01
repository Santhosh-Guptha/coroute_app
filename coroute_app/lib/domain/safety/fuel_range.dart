import 'dart:math' as math;
import '../../core/constants/safety_constants.dart';
import '../tracking/geo_math.dart';
import '../tracking/track_point.dart';
import 'fuel_profile.dart';

/// Progressive alert tiers for motorcycle fuel monitoring.
enum FuelAlertTier {
  none,
  warning, // <= 30 km remaining
  urgent, // <= 20 km remaining
  critical, // <= 10 km remaining
  rangeRisk, // Next station ahead exceeds remaining usable range
}

/// Distance ridden since the last fuel fill, from the fixes the ride already
/// records (no extra GPS work). Warns progressively at 30km, 20km, and 10km
/// remaining range. Pure: no timers, no I/O;
/// [toJson] / [fromJson] let the service keep it across an app restart.
class FuelRangeTracker {
  FuelRangeTracker({this.warnAtFraction = SafetyConstants.fuelWarnFraction});

  final double warnAtFraction;

  double _riddenM = 0;
  double? _lastLat;
  double? _lastLng;
  int _lastTs = 0;
  int _lastFillAt = 0;
  bool _warned = false;
  double? baselineKm;
  String? profileStamp;
  bool uncertain = false;
  int? _pristineMotionStartTs;

  /// v3.64 (A2): rides started after a long break since the last fix, while the count was confirmed. The app
  /// may have missed riding in between (riding without CoRoute), so the estimate widens and the gauge is asked
  /// again (lib/domain/fuel/fuel_level.dart). Cleared by a fill or a gauge answer.
  int gapRides = 0;
  int _boundaryTs = 0;

  FuelAlertTier _lastAlertTier = FuelAlertTier.none;
  final Set<String> _closedStationIds = <String>{};

  FuelAlertTier get lastAlertTier => _lastAlertTier;

  void markStationClosed(String stationId) {
    if (stationId.isNotEmpty) {
      _closedStationIds.add(stationId);
    }
  }

  bool isStationClosed(String stationId) => _closedStationIds.contains(stationId);

  void clearClosedStations() => _closedStationIds.clear();

  /// Evaluates the progressive alert tier for current fuel state.
  /// Deduplicates alerts: returns true from [shouldTriggerAlert] only when
  /// transitioning into a new or higher-severity alert tier.
  FuelAlertTier evaluateAlertTier({
    required double? usableKm,
    double? nextStationDistanceKm,
  }) {
    if (nextStationDistanceKm != null && usableKm != null && nextStationDistanceKm > usableKm) {
      return FuelAlertTier.rangeRisk;
    }
    if (usableKm == null || !usableKm.isFinite) return FuelAlertTier.none;
    if (usableKm <= 10.0) return FuelAlertTier.critical;
    if (usableKm <= 20.0) return FuelAlertTier.urgent;
    if (usableKm <= 30.0) return FuelAlertTier.warning;
    return FuelAlertTier.none;
  }

  /// Returns true only when a new alert tier should be raised to avoid duplicate popups.
  bool shouldTriggerAlert(FuelAlertTier newTier) {
    if (newTier == FuelAlertTier.none) {
      _lastAlertTier = FuelAlertTier.none;
      return false;
    }
    if (newTier != _lastAlertTier) {
      _lastAlertTier = newTier;
      _warned = true;
      return true;
    }
    return false;
  }

  bool _matchesProfile(FuelProfile p) =>
      profileStamp == p.bikeStamp || profileStamp == p.toJson().toString();

  double? usableKm(FuelProfile p) => p.valid && baselineKm != null && _matchesProfile(p)
      ? p.usableKm(baselineKm!, _riddenM) : null;

  /// Explicit rider confirmation only. Partial fills need a known baseline.
  bool refuel(FuelProfile p, int atMs, {bool full = false, double? addedL, double? currentL, double? currentKm, double? effectiveKmPerUnit}) {
    if (!p.valid || atMs <= 0 || atMs < _lastFillAt) return false;
    double? next;
    if (full) { next = p.rangeKm; }
    else if (currentL != null && p.litresMode && currentL.isFinite && currentL >= 0 && currentL <= p.capacityL) {
      next = currentL * p.mileageKmL;
    } else if (currentKm != null && !p.litresMode && currentKm.isFinite && currentKm >= 0 && currentKm <= p.rangeKm) {
      next = currentKm;
    } else if (addedL != null && p.litresMode && addedL.isFinite && addedL > 0 && addedL <= p.capacityL && usableKm(p) != null && !uncertain) {
      final kmpu = (effectiveKmPerUnit != null && effectiveKmPerUnit.isFinite && effectiveKmPerUnit > 0)
          ? effectiveKmPerUnit
          : p.mileageKmL;
      final burnedRatedEquivKm = (_riddenM / 1000) * (p.mileageKmL / kmpu);
      next = ((baselineKm! - burnedRatedEquivKm).clamp(0, p.rangeKm) + addedL * p.mileageKmL).clamp(0, p.rangeKm).toDouble();
    }
    if (next == null) return false;
    filledUp(atMs);
    gapRides = 0;
    baselineKm = next;
    profileStamp = p.bikeStamp;
    uncertain = false;
    _pristineMotionStartTs = null;
    _lastLat = null;
    _lastLng = null;
    _lastTs = atMs;
    return true;
  }

  /// v3.64 (A2): the tracker now lives across rides (it was new for every ride, so the range showed a full
  /// tank again at each ride start). A new ride re-anchors (the way between rides is never counted as a jump
  /// or a GPS gap) and notes a possibly missed ride after a break of [breakMs] (default 2 h).
  void newRide(int atMs, {int breakMs = 2 * 3600000}) {
    final last = math.max(_lastTs, _boundaryTs);
    if (last > 0 && atMs - last > breakMs && _lastFillAt > 0) gapRides++;
    if (atMs > _boundaryTs) _boundaryTs = atMs;
    _lastLat = null;
    _lastLng = null;
    _pristineMotionStartTs = null;
    _warned = false;
    _lastAlertTier = FuelAlertTier.none;
    _closedStationIds.clear();
  }

  /// Adds metres counted elsewhere (fixes counted while the saved count was loading).
  void addRiddenM(double m) {
    if (m.isFinite && m > 0) _riddenM += m;
  }

  /// A fill, a gauge answer or "On reserve" was confirmed and a baseline exists for the current profile.
  bool confirmedFor(FuelProfile p) => _lastFillAt > 0 && usableKm(p) != null;

  /// Metres ridden since the last fill (or since the tracker started).
  double get riddenM => _riddenM;

  /// When fuel was last explicitly confirmed (epoch ms, 0 = never).
  int get lastFillAt => _lastFillAt;

  /// The reminder was already given for this fill.
  bool get warned => _warned;

  /// Adds the distance from the previous fix. A jump over
  /// [SafetyConstants.fuelMaxJumpM] or a gap over [SafetyConstants.fuelMaxGap]
  /// is skipped (GPS teleports, a restart): the new fix only becomes the new start.
  void onFix(TrackPoint p) {
    if (!p.lat.isFinite || !p.lng.isFinite || p.lat.abs() > 90 || p.lng.abs() > 180 || !p.accuracyM.isFinite || p.accuracyM > 100) {
      uncertain = true;
      _pristineMotionStartTs = null;
      return;
    }
    if (p.ts < _lastTs || (p.ts == _lastTs && _lastLat != null)) return;
    final lat = _lastLat, lng = _lastLng;
    double? d;
    int? dt;
    if (lat != null && lng != null && _lastTs > 0 && p.ts >= _lastTs) {
      dt = p.ts - _lastTs;
      d = GeoMath.haversine(lat, lng, p.lat, p.lng);
      // Round 25 drift fix: standing still, every fix wanders a few metres and the sum grew by
      // ~1-2 km per 10 min at a stop. Below the fix's accuracy (5-25 m) and slower than 3 km/h the
      // last counted point stays the anchor; real slow motion is counted once it leaves that circle.
      final jitterM = p.accuracyM.clamp(5.0, 25.0);
      if (p.speedKmh < 3 && d < jitterM && dt <= SafetyConstants.fuelMaxGap.inMilliseconds) {
        _lastTs = p.ts;
        return;
      }
      if (dt <= SafetyConstants.fuelMaxGap.inMilliseconds && d <= SafetyConstants.fuelMaxJumpM) {
        _riddenM += d;
      } else {
        uncertain = true;
        _pristineMotionStartTs = null;
      }
    }

    // Auto-recovery: When GPS accuracy returns to pristine (< 15 meters) for at least
    // 30 consecutive seconds with active motion, reset uncertain = false and re-anchor
    // the fuel consumption baseline.
    final bool isPristine = p.accuracyM < 15;
    final double speedFromDist = (dt != null && dt > 0 && d != null) ? (d / (dt / 1000.0)) * 3.6 : 0.0;
    final bool isMoving = p.speedKmh >= 5.0 || speedFromDist >= 5.0 || (p.speedKmh > 0);

    if (uncertain) {
      if (isPristine && isMoving) {
        _pristineMotionStartTs ??= p.ts;
        if (p.ts - _pristineMotionStartTs! >= 30000) {
          uncertain = false;
          if (baselineKm != null) {
            baselineKm = math.max(0.0, baselineKm! - (_riddenM / 1000.0));
            _riddenM = 0;
          }
          _pristineMotionStartTs = null;
        }
      } else {
        _pristineMotionStartTs = null;
      }
    } else {
      _pristineMotionStartTs = null;
    }

    _lastLat = p.lat;
    _lastLng = p.lng;
    _lastTs = p.ts;
  }

  /// The tank was filled at [atMs]: the count starts again.
  void filledUp(int atMs) {
    _riddenM = 0;
    baselineKm = null;
    profileStamp = null;
    _warned = false;
    _lastAlertTier = FuelAlertTier.none;
    _pristineMotionStartTs = null;
    gapRides = 0;
    if (atMs > _lastFillAt) _lastFillAt = atMs;
  }

  /// True exactly once per fill, as soon as [warnAtFraction] of [rangeKm] was ridden.
  /// [rangeKm] 0 (or less) means the reminder is off.
  bool shouldWarn(int rangeKm) {
    if (rangeKm <= 0 || _warned) return false;
    if (_riddenM < warnAtFraction * rangeKm * 1000) return false;
    _warned = true;
    return true;
  }

  /// Warn from the confirmed amount, including a partly filled tank. Unknown or
  /// uncertain amounts never masquerade as a current estimate.
  bool shouldWarnForProfile(FuelProfile p) {
    final left = usableKm(p);
    if (_warned || uncertain || left == null) return false;
    final threshold = (p.rangeKm - p.marginKm) * (1 - warnAtFraction);
    if (left > threshold) return false;
    _warned = true;
    return true;
  }

  void reset() {
    baselineKm = null;
    profileStamp = null;
    uncertain = false;
    _riddenM = 0;
    _lastLat = null;
    _lastLng = null;
    _lastTs = 0;
    _lastFillAt = 0;
    _warned = false;
    _lastAlertTier = FuelAlertTier.none;
    _closedStationIds.clear();
    _pristineMotionStartTs = null;
    gapRides = 0;
  }

  Map<String, Object?> toJson() => {
        'm': _riddenM.round(),
        'baselineKm': baselineKm,
        'profileStamp': profileStamp,
        'uncertain': uncertain,
        'lat': _lastLat,
        'lng': _lastLng,
        'ts': _lastTs,
        'fill': _lastFillAt,
        'w': _warned,
        'gap': gapRides,
        'b': _boundaryTs,
      };

  /// Null for anything that is not a saved tracker.
  static FuelRangeTracker? fromJson(Map? j, {double warnAtFraction = SafetyConstants.fuelWarnFraction}) {
    if (j == null || j['m'] is! num) return null;
    final t = FuelRangeTracker(warnAtFraction: warnAtFraction);
    t._riddenM = (j['m'] as num).toDouble();
    if (!t._riddenM.isFinite) return null;
    final baseline = j['baselineKm'];
    t.baselineKm = baseline is num && baseline.isFinite && baseline >= 0 ? baseline.toDouble() : null;
    t.profileStamp = j['profileStamp'] is String ? j['profileStamp'] as String : null;
    t.uncertain = j['uncertain'] == true;
    for (final key in ['lat', 'lng', 'ts', 'fill']) {
      if (j[key] != null && (j[key] is! num || !(j[key] as num).isFinite)) return null;
    }
    t._lastLat = (j['lat'] as num?)?.toDouble();
    t._lastLng = (j['lng'] as num?)?.toDouble();
    t._lastTs = (j['ts'] as num?)?.toInt() ?? 0;
    t._lastFillAt = (j['fill'] as num?)?.toInt() ?? 0;
    if ((t._lastLat?.abs() ?? 0) > 90 || (t._lastLng?.abs() ?? 0) > 180 || t._lastTs < 0 || t._lastFillAt < 0) return null;
    t._warned = j['w'] == true;
    t._boundaryTs = j['b'] is num && (j['b'] as num).isFinite && (j['b'] as num) >= 0 ? (j['b'] as num).toInt() : 0;
    t.gapRides = j['gap'] is num && (j['gap'] as num).isFinite ? (j['gap'] as num).toInt().clamp(0, 50) : 0;
    if (t._riddenM < 0) t._riddenM = 0;
    return t;
  }
}
