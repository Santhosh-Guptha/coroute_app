/// v3.64 B10: Android battery saver (power-save mode) turned on DURING a live ride can pause or slow location in the
/// background. The cockpit shows one quiet notice per ride: "Battery saver is on: location may pause. Turn it off for
/// this ride?" with Open settings. Never while an emergency is open (the SOS / crash flow owns the screen then), never
/// spoken, never again in the same ride after it was dismissed or acted on.
class PowerSaveTip {
  static const String title = 'Battery saver is on';
  static const String message = 'Location may pause while the screen is off. Turn it off for this ride?';
  static const String actionLabel = 'Open settings';

  /// How often the cockpit asks the phone during a live ride.
  static const Duration checkEvery = Duration(seconds: 60);

  String? _rideId;
  bool _done = false;

  /// Whether the notice shows now.
  bool shouldShow({
    required String? rideId,
    required bool rideLive,
    required bool osPowerSave,
    required bool emergencyOpen,
  }) {
    if (rideId != _rideId) {
      _rideId = rideId;
      _done = false; // a new ride may ask once again
    }
    if (rideId == null || !rideLive || _done) return false;
    if (emergencyOpen) return false; // hidden, not used up: it may show after the emergency closes
    return osPowerSave;
  }

  /// Dismissed, or the rider opened the settings: not again in this ride.
  void done() => _done = true;

  bool get usedForThisRide => _done;
}
