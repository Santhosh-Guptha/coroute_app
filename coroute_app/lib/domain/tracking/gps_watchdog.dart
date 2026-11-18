/// v3.64 (field report: "position stops with the screen off"). Some phones stop delivering a location
/// stream with the screen off without any error (vendor battery managers, the provider restarting), so
/// the old error / done restart never ran. The ride's 1 s tick asks this watchdog; when the stream has
/// been silent far longer than its own interval it is opened again (at most every [minGapMs]).
///
/// Not while parked (the idle profile is quiet by design). Pure; tests in test/route_live_364_test.dart.
class GpsWatchdog {
  const GpsWatchdog._();

  /// Never re-open sooner than this after the last fix.
  static const int minSilentMs = 20000;

  /// Several missed fixes in a row count as silent.
  static const int missedFixes = 6;

  /// At most one re-open this often.
  static const int minGapMs = 30000;

  static bool shouldReopen({
    required bool active,
    required bool idleProfile,
    required int intervalMs,
    required int fixAgeMs,
    required int sinceReopenMs,
  }) {
    if (!active || idleProfile) return false;
    final silentAfter = intervalMs * missedFixes > minSilentMs ? intervalMs * missedFixes : minSilentMs;
    return fixAgeMs > silentAfter && sinceReopenMs >= minGapMs;
  }
}
