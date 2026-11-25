// v3.64 field fix ("speed on the map shows 'speed unavailable' and fluctuates continuously").
//
// The map pills showed every rider's raw speed from each update, so 41 / 43 / 40 / 44 km/h flickered, and a single
// low-accuracy fix turned the pill into "Speed unavailable". This keeps a steadier number per rider (pure, no timers):
//  * below [stopKmh] (3 km/h) shows 0 (GPS jitter at a standstill);
//  * a change of [deadbandKmh] (2 km/h) or less keeps the number on screen; a bigger change shows the new value at once
//    (real braking / speeding up is never delayed);
//  * an invalid sample (NaN, negative) does not replace a good value seen within [holdMs] (5 s); after that the caller
//    shows "unavailable".
class RiderSpeedDisplay {
  RiderSpeedDisplay();

  /// One per app (the map markers of the active ride).
  static final RiderSpeedDisplay shared = RiderSpeedDisplay();

  static const double stopKmh = 3;
  static const double deadbandKmh = 2;
  static const int holdMs = 5000;
  static const int maxRiders = 300;

  final Map<String, ({int shown, int atMs})> _byRider = {};

  /// The number to show for [userId] (km/h, whole), or null when nothing usable is known.
  int? kmh(String userId, double raw, {required int nowMs}) {
    final prev = _byRider[userId];
    if (!raw.isFinite || raw < 0) {
      if (prev != null && nowMs - prev.atMs <= holdMs) return prev.shown;
      return null;
    }
    final v = raw < stopKmh ? 0 : raw.round();
    if (prev != null && (v - prev.shown).abs() <= deadbandKmh && !(v == 0 && prev.shown != 0)) {
      _byRider[userId] = (shown: prev.shown, atMs: nowMs);
      return prev.shown;
    }
    if (_byRider.length >= maxRiders && !_byRider.containsKey(userId)) _byRider.remove(_byRider.keys.first);
    _byRider[userId] = (shown: v, atMs: nowMs);
    return v;
  }

  void reset() => _byRider.clear();
}
