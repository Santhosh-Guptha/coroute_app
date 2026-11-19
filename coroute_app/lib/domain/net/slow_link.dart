/// v3.64 B6: slow-link mode (pure).
///
/// On a slow mobile link (2G/EDGE, a weak 3G cell in the ghats) sending a position every second only queues frames
/// that arrive late. The app measures the live socket's round trip (PING -> PONG) and treats the link as slow when a
/// smoothed RTT stays above [enterMs]; it leaves the mode below [exitMs] (hysteresis, no flapping). While slow, the
/// position rate uses its data-saver profile (fewer, still complete positions). Safety is never slowed: the position
/// rate ignores data saving while the group has an alert or this rider's SOS is open (adaptive_position_rate.dart),
/// and SOS / alerts / acks are separate frames that are never held back.
class SlowLinkDetector {
  SlowLinkDetector({this.enterMs = 1200, this.exitMs = 600, this.alpha = 0.3, this.minSamples = 3});

  final int enterMs;
  final int exitMs;
  final double alpha;
  final int minSamples;

  double? _ewma;
  int _samples = 0;
  bool _slow = false;

  bool get slow => _slow;
  int? get smoothedMs => _ewma?.round();

  /// Adds one round trip; returns true when the slow/fast state changed.
  bool addRtt(int ms) {
    if (ms < 0 || ms > 120000) return false;
    _ewma = _ewma == null ? ms.toDouble() : alpha * ms + (1 - alpha) * _ewma!;
    _samples++;
    final was = _slow;
    if (!_slow && _samples >= minSamples && _ewma! > enterMs) _slow = true;
    if (_slow && _ewma! < exitMs) _slow = false;
    return was != _slow;
  }

  /// A PING with no PONG for [ms] counts as that long a round trip (a stalled link is a slow link).
  bool addTimeout(int ms) => addRtt(ms);

  /// After a reconnect the old link's history no longer applies.
  void reset() {
    _ewma = null;
    _samples = 0;
    _slow = false;
  }
}
