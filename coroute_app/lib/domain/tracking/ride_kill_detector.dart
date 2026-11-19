/// v3.64 B9: was CoRoute closed by the phone during a live ride? (pure)
///
/// While a ride is live the app writes a heartbeat time every [beatEvery]. When the ride ends normally the heartbeat
/// is removed. If the app starts again and finds a heartbeat that is older than [minGap] (and not older than
/// [maxAge], so an old leftover after a reinstall or a week off is ignored), the app was not running for that time
/// while the ride was live: the phone's battery manager (Xiaomi, Oppo, Vivo, Samsung...) or the rider closed it.
/// The app then shows a one-time card with the phone brand's battery steps (OemBatteryGuide) and logs the gap.
class RideKillDetector {
  const RideKillDetector._();

  static const Duration beatEvery = Duration(seconds: 30);
  static const Duration minGap = Duration(minutes: 2);
  static const Duration maxAge = Duration(hours: 12);

  /// The gap to report, or null when there is nothing to say.
  static Duration? gapOnStart({required int? lastBeatMs, required int nowMs}) {
    if (lastBeatMs == null || lastBeatMs <= 0) return null;
    final gap = nowMs - lastBeatMs;
    if (gap < minGap.inMilliseconds || gap > maxAge.inMilliseconds) return null;
    return Duration(milliseconds: gap);
  }

  /// Card text for a gap.
  static String message(Duration gap) {
    final m = gap.inMinutes;
    final span = m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min';
    return 'CoRoute was closed for about $span during your ride, so your group could not see you. '
        'Your phone may be closing apps to save battery. Set it to let CoRoute run.';
  }
}
