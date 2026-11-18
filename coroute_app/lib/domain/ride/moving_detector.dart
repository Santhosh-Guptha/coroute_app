import 'dart:math' as math;

/// v3.64 "Have you started riding?" (pure, no Flutter).
///
/// While a ride is planned but not started, the phone still sends a position every 5 s. When those fixes look like
/// riding (speed above [speedKmh] for [sustain], or more than [distanceM] from where watching began), [feed] returns
/// true ONCE; the app asks "Have you started riding?" (Start / Not yet). "Not yet" snoozes for [snooze]; the next
/// riding spell asks again. Poor fixes (accuracy worse than [maxAccuracyM]) and GPS jumps (> [maxJumpKmh]) are ignored.
class MovingDetector {
  MovingDetector({
    this.speedKmh = 15,
    this.sustain = const Duration(seconds: 60),
    this.distanceM = 300,
    this.snooze = const Duration(minutes: 10),
    this.maxAccuracyM = 50,
    this.maxJumpKmh = 250,
  });

  final double speedKmh;
  final Duration sustain;
  final double distanceM;
  final Duration snooze;
  final double maxAccuracyM;
  final double maxJumpKmh;

  double? _originLat, _originLng, _lastLat, _lastLng;
  int? _lastMs;
  int? _fastSinceMs;
  int _snoozedUntilMs = 0;
  bool _asked = false;

  /// True while a question is waiting for the rider's answer.
  bool get asking => _asked;

  /// Feeds one fix. Returns true when the app should ask now.
  bool feed({required double lat, required double lng, required double speedKmh, required int nowMs, double accuracyM = 10}) {
    if (_asked || accuracyM > maxAccuracyM || (lat == 0 && lng == 0)) return false;
    if (_lastLat != null && _lastMs != null && nowMs > _lastMs!) {
      final hours = (nowMs - _lastMs!) / 3600000.0;
      if (distance(_lastLat!, _lastLng!, lat, lng) / 1000.0 / hours > maxJumpKmh) return false; // a GPS jump
    }
    _lastLat = lat;
    _lastLng = lng;
    _lastMs = nowMs;
    _originLat ??= lat;
    _originLng ??= lng;
    if (nowMs < _snoozedUntilMs) {
      _fastSinceMs = null;
      return false;
    }
    if (speedKmh >= this.speedKmh) {
      _fastSinceMs ??= nowMs;
    } else {
      _fastSinceMs = null;
    }
    final sustained = _fastSinceMs != null && nowMs - _fastSinceMs! >= sustain.inMilliseconds;
    final farAway = distance(_originLat!, _originLng!, lat, lng) > distanceM;
    if (sustained || farAway) {
      _asked = true;
      return true;
    }
    return false;
  }

  /// "Not yet": no question for [snooze]; watching starts again from here.
  void notYet(int nowMs) {
    _asked = false;
    _snoozedUntilMs = nowMs + snooze.inMilliseconds;
    _fastSinceMs = null;
    _originLat = _lastLat;
    _originLng = _lastLng;
  }

  /// The ride started (or ended): forget everything.
  void reset() {
    _originLat = _originLng = _lastLat = _lastLng = null;
    _lastMs = _fastSinceMs = null;
    _snoozedUntilMs = 0;
    _asked = false;
  }

  /// Great-circle distance in metres.
  static double distance(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
    final dp = (lat2 - lat1) * math.pi / 180, dl = (lng2 - lng1) * math.pi / 180;
    final a = math.sin(dp / 2) * math.sin(dp / 2) + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }
}
