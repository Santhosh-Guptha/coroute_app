/// v3.62 part D (item 30): the gentle tip a rider sees after cancelling their own button SOS (pure Dart).
///
/// It only explains how to avoid an accidental SOS; it never limits, delays or changes the next one (there is no
/// cooldown anywhere). Shown at most once per [gap], never for crash detection (the rider did not press anything) and
/// never for "Help reached me" (that was a real SOS). There is no SOS sensitivity setting, so the tip points to the
/// 3 second hold.
class FalseSosTip {
  FalseSosTip._();

  static const String text = 'Tip: SOS is sent only after you hold the button for 3 seconds. Let go before then to stop it.';

  /// SharedPreferences key prefix (per rider: `prefix@riderId`), value = epoch ms of the last tip.
  static const String prefKey = 'false_sos_tip_at';

  static const Duration gap = Duration(hours: 24);

  /// [wasFalseAlarm]: the rider closed it as a false alarm / cancel (not "Help reached me").
  /// [wasButtonSos]: raised by the rider's own press (not crash detection, not a report by another rider).
  static bool shouldShow({required bool wasFalseAlarm, required bool wasButtonSos, required int? lastShownMs, required int nowMs}) {
    if (!wasFalseAlarm || !wasButtonSos) return false;
    if (lastShownMs == null || lastShownMs <= 0) return true;
    if (lastShownMs > nowMs) return true; // clock moved back: never stay silent for ever
    return nowMs - lastShownMs >= gap.inMilliseconds;
  }
}
