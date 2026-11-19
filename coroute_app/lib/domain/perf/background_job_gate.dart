/// v3.64 B17: when may a background job (automatic diagnostics upload, map prefetch, big syncs) run? (pure)
///
/// Never during a live ride, an SOS or a crash countdown (the radio and CPU belong to safety then). Otherwise: at once
/// on Wi-Fi or while charging; on mobile data only with enough battery (>= 30 %) and only for small jobs.
class BackgroundJobGate {
  const BackgroundJobGate._();

  static const int minBatteryOnMobile = 30;
  static const Duration retryAfter = Duration(minutes: 15);

  static bool allowed({
    required bool safetyBusy,
    required String network, // 'wifi' | 'mobile' | 'none'
    required int batteryPct, // -1 unknown
    required bool charging,
    bool smallJob = true,
  }) {
    if (safetyBusy) return false;
    if (network == 'none') return false;
    if (network == 'wifi' || charging) return true;
    if (!smallJob) return false;
    return batteryPct < 0 || batteryPct >= minBatteryOnMobile;
  }
}
