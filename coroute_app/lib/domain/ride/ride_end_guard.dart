import '../notify/status_text.dart';

/// v3.64 safety (prod scan S1): a ride is not ended while a rider's SOS / crash alert is still open, on the phone
/// too (offline the end was queued and the alarm vanished for everyone). Pure Dart; tested in
/// test/ride_end_guard_364_test.dart.
class RideEndGuard {
  RideEndGuard._();

  /// The message to show instead of ending, or null when the ride may end. [open] is (firstName or '', isOpen) for
  /// each alert of the ride.
  static String? blockMessage(Iterable<(String, bool)> alerts) {
    for (final (name, isOpen) in alerts) {
      if (!isOpen) continue;
      // v3.62 QA6: "QA's SOS is still open" for "QA Rookie": the short safety name ("QA R.", never a surname).
      final first = StatusText.safetyName(name);
      if (first.isEmpty) return 'A rider\'s SOS is still open. Make sure they are safe and close the SOS before ending the ride.';
      return '$first\'s SOS is still open. Make sure $first is safe and close the SOS before ending the ride.';
    }
    return null;
  }
}
