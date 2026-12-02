/// v3.60.0 review (device QA, 2 Dec 2026): after a ride ended, the trip / place rating, then the road-data
/// question, then the store review could open one after the other. Now at most ONE of them opens per ride
/// end; the others wait for a later ride end or app open (each keeps its own "still pending" state).
///
/// Never gates safety: SOS, crash alarms and the "Was this a real crash?" question do not use it.
/// Pure Dart (no Flutter), tested without a device.
class RideEndPromptGate {
  RideEndPromptGate._();

  /// How long one prompt "owns" the ride end.
  static const Duration window = Duration(minutes: 10);

  static DateTime? _claimedAt;
  static String? _claimedBy;

  /// Who showed the prompt in the current window (null when none).
  static String? get claimedBy => _claimedBy;

  /// True when [who] may open its prompt now; it then owns the window. The same [who] may claim again
  /// within its own window (e.g. a second card of the same sheet).
  static bool tryClaim(String who, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final at = _claimedAt;
    if (at != null && _claimedBy != who && t.difference(at).abs() < window) {
      return false;
    }
    _claimedAt = t;
    _claimedBy = who;
    return true;
  }

  /// For tests.
  static void reset() {
    _claimedAt = null;
    _claimedBy = null;
  }
}
