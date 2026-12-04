// v3.62 QA: a resume storm (for example a system dialog that opens and closes again and again) made every service
// re-read the server several times a second until the gateway answered 429. A resume refresh is only about staleness,
// so one per [minGap] per service is enough. Pure Dart.

/// Lets a resume refresh through at most once per [minGap].
class ResumeThrottle {
  ResumeThrottle({this.minGap = const Duration(seconds: 30), int Function()? clock}) : _clock = clock ?? _wallMs;

  final Duration minGap;
  final int Function() _clock;
  int? _lastMs;

  static int _wallMs() => DateTime.now().millisecondsSinceEpoch;

  /// True (and remembered) when a refresh may run now.
  bool allow() {
    final now = _clock();
    final last = _lastMs;
    if (last != null && now - last < minGap.inMilliseconds && now >= last) return false;
    _lastMs = now;
    return true;
  }
}
