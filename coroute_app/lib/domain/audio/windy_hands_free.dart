// v3.64 field fix ("intercom works when stopped, not while riding"), cause 2: hands-free (VOX) opens only on
// voiced speech at least 6 dB over the learned noise floor (VoiceCleanup). At riding speed wind raises that floor
// and clips the mic, so speech is rarely classed as voiced and hands-free stays shut while the rider talks.
// Push-to-talk uses a soft gate and still sends. This detector notices a windy hands-free mic and lets the app
// suggest holding the talk button (or the helmet button) once per session. Pure Dart, tested.

class WindyHandsFreeDetector {
  WindyHandsFreeDetector({this.windowBlocks = 500, this.windShare = 0.35});

  /// Blocks per decision window (20 ms blocks: 500 = 10 s).
  final int windowBlocks;

  /// Share of wind-classed blocks in a window that counts as "too windy for hands-free".
  final double windShare;

  int _blocks = 0;
  int _wind = 0;
  bool _fired = false;

  bool get fired => _fired;

  /// One processed mic block. Returns true exactly once, when hands-free has been windy for a whole window.
  bool add({required bool wind, required bool handsFree}) {
    if (_fired) return false;
    if (!handsFree) {
      _blocks = 0;
      _wind = 0;
      return false;
    }
    _blocks++;
    if (wind) _wind++;
    if (_blocks < windowBlocks) return false;
    final windy = _wind / _blocks >= windShare;
    _blocks = 0;
    _wind = 0;
    if (!windy) return false;
    _fired = true;
    return true;
  }

  /// A new ride / session: the hint may show again.
  void reset() {
    _blocks = 0;
    _wind = 0;
    _fired = false;
  }
}
