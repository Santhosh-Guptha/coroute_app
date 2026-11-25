// v3.57.4 detection audit: "is the accelerometer still delivering?" (pure, no timers).
//
// Crash detection needs the 1 s sensor buckets. Some phones stop delivering sensor events with the screen off
// even though the app holds a wake lock and the stream reports no error: detection is then dead without anyone
// knowing. SafetyService asks this watch on every GPS fix while the sensor is wanted; a stream that has been
// silent for [stallAfter] is restarted (at most once per [retryEvery]) and the stall is written to diagnostics
// (crash/accel_stalled), so the ride summary can show it.
class SensorStallWatch {
  SensorStallWatch({this.stallAfter = const Duration(seconds: 15), this.retryEvery = const Duration(seconds: 60)});

  /// A healthy stream delivers a bucket batch every 1-2 s (native flush); 15 s of silence is never normal.
  final Duration stallAfter;

  /// Restarting re-registers the sensor listener: not more often than once a minute (battery, and a phone
  /// without a working sensor must not loop).
  final Duration retryEvery;

  int _subscribedAt = 0;
  int _lastBucketAt = 0;
  int _lastRestartAt = 0;
  int stalls = 0;

  void onSubscribed(int nowMs) {
    _subscribedAt = nowMs;
    _lastBucketAt = 0;
  }

  void onBucket(int nowMs) => _lastBucketAt = nowMs;

  /// How long the stream has been silent at [nowMs] (0 when it is not subscribed).
  int silentMs(int nowMs) {
    if (_subscribedAt == 0) return 0;
    final last = _lastBucketAt > _subscribedAt ? _lastBucketAt : _subscribedAt;
    return nowMs - last;
  }

  /// True when the caller should restart the stream now (and counts the stall).
  bool shouldRestart(int nowMs, {required bool subscribed}) {
    if (!subscribed || _subscribedAt == 0) return false;
    if (silentMs(nowMs) < stallAfter.inMilliseconds) return false;
    if (_lastRestartAt != 0 && nowMs - _lastRestartAt < retryEvery.inMilliseconds) return false;
    _lastRestartAt = nowMs;
    stalls++;
    return true;
  }

  void reset() {
    _subscribedAt = 0;
    _lastBucketAt = 0;
    _lastRestartAt = 0;
    stalls = 0;
  }
}
