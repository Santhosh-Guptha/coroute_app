// v3.64 field fix ("push notifications are coming repeatedly for the same alerts"): a standing alert whose cause flaps
// (a rider's updates stop and start, an entry closes and reopens) used to ring and speak again every time it came back.
// Now the same alert key that comes back within [rearmAfter] of going away is shown again silently (no sound, no speech);
// after that it may ring again. SOS alerts always ring. Pure (no timers): the caller reports when keys go away.
class AlertRepeatGate {
  AlertRepeatGate({this.rearmAfter = const Duration(minutes: 10), this.maxKeys = 500});

  final Duration rearmAfter;
  final int maxKeys;
  final Map<String, int> _endedAt = {};

  /// The alert [key] stopped being shown (its cause ended) at [nowMs].
  void ended(String key, int nowMs) {
    _endedAt[key] = nowMs;
    if (_endedAt.length > maxKeys) {
      final cut = nowMs - rearmAfter.inMilliseconds;
      _endedAt.removeWhere((_, at) => at < cut);
      while (_endedAt.length > maxKeys) {
        _endedAt.remove(_endedAt.keys.first);
      }
    }
  }

  /// True: the alert may ring and be spoken. False: the same alert came back too soon: show it silently.
  bool mayRing(String key, int nowMs, {bool sos = false}) {
    if (sos) return true;
    final at = _endedAt[key];
    if (at == null) return true;
    if (nowMs - at >= rearmAfter.inMilliseconds) {
      _endedAt.remove(key);
      return true;
    }
    return false;
  }

  void clear() => _endedAt.clear();
}
