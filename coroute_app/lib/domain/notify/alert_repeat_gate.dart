// v3.64 field fix ("push notifications are coming repeatedly for the same alerts"): a standing alert whose cause flaps
// (a rider's updates stop and start, an entry closes and reopens) used to ring and speak again every time it came back.
// Now the same alert key that comes back within [rearmAfter] of going away is shown again silently (no sound, no speech);
// after that it may ring again. SOS alerts always ring. Pure (no timers): the caller reports when keys go away.
//
// v3.62 safety (rule 2, ALWAYS_ON in gateway/src/ride_kind.js): a possible incident (`INCIDENT:`), a rider who did not
// answer Are you OK (`NO_REPLY:`) and a fast rider gone silent away from any stop (`NO_SIGNAL:`) always ring again
// too: a second sudden stop of the same rider minutes after the first is not a flap to hide. Only the noisy
// group alerts (stopped, separated, no update, plain offline ...) stay gated.
import 'alert_policy.dart';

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

  /// v3.62 safety: key prefixes that always ring again (besides the SOS channel), never shown silently.
  static const List<String> alwaysRingPrefixes = [AlertPolicy.incidentPrefix, AlertPolicy.noReplyPrefix, AlertPolicy.noSignalPrefix];

  /// v3.62 safety: true for the safety keys that are never silenced on a repeat.
  static bool alwaysRings(String key) => alwaysRingPrefixes.any(key.startsWith);

  /// v3.62 safety: [key] went away less than [rearmAfter] ago (a repeat). The caller uses it to make an always-ring
  /// repeat sound as a notification: the voice keeps its own 10 min per-key dedupe and may not say it again.
  bool isRecentRepeat(String key, int nowMs) {
    final at = _endedAt[key];
    return at != null && nowMs - at < rearmAfter.inMilliseconds;
  }

  /// True: the alert may ring and be spoken. False: the same alert came back too soon: show it silently.
  bool mayRing(String key, int nowMs, {bool sos = false}) {
    if (sos || alwaysRings(key)) return true;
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
