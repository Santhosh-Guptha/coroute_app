/// v3.64 B12: a hot phone during a ride (PowerManager thermal status, android RideWindowChannel.kt "thermalStatus" /
/// "onThermalChanged"; 0 = unknown or below Android 10).
///
/// When the phone runs hot, the app asks less of it so Android does not throttle or kill the ride:
///  * one step gentler GPS for the position stream (the existing low-battery cadence, which keeps every safety check),
///  * no background map tile downloads.
/// It NEVER touches SOS, crash detection, rider down, emergency texts, the mesh or alert rates, and it switches off
/// at once while an emergency is open (the full cadence comes back for the SOS / crash flow).
///
/// Enter: thermal status SEVERE (3) or worse, or MODERATE (2) with the battery under 15 % and not charging.
/// Leave: thermal status LIGHT (1) or cooler, kept for [coolFor] (no flapping on a hot afternoon).
class HeatPolicy {
  HeatPolicy({this.coolFor = const Duration(seconds: 60)});

  static const int thermalLight = 1;
  static const int thermalModerate = 2;
  static const int thermalSevere = 3;
  static const int lowBatteryPercent = 15;

  final Duration coolFor;

  bool _hot = false;
  int _coolSinceMs = 0;

  /// True while the hot-phone levers are engaged (before the emergency check of [update]).
  bool get engaged => _hot;

  /// Returns whether the gentler levers apply now.
  /// [batteryPercent] < 0 = unknown. [emergencyOpen]: my SOS (waiting or on the server) or an open SOS / crash alert.
  bool update({
    required int thermalStatus,
    required int batteryPercent,
    required bool charging,
    required bool emergencyOpen,
    required int nowMs,
  }) {
    final lowBattery = !charging && batteryPercent >= 0 && batteryPercent < lowBatteryPercent;
    final enter = thermalStatus >= thermalSevere || (thermalStatus >= thermalModerate && lowBattery);
    if (enter) {
      _hot = true;
      _coolSinceMs = 0;
    } else if (_hot) {
      if (thermalStatus <= thermalLight) {
        if (_coolSinceMs == 0) _coolSinceMs = nowMs;
        if (nowMs - _coolSinceMs >= coolFor.inMilliseconds) {
          _hot = false;
          _coolSinceMs = 0;
        }
      } else {
        _coolSinceMs = 0; // still warm (moderate): stay gentle until it really cools
      }
    }
    // Safety first: an open emergency always gets the full-rate phone.
    return _hot && !emergencyOpen;
  }

  void reset() {
    _hot = false;
    _coolSinceMs = 0;
  }
}
