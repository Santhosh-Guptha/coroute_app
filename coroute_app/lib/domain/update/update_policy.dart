/// v3.63 in-app update (docs/features_355/communities_chat_v360.md section 22). Pure, tested
/// (test/app_update_363_test.dart).
///
/// The server (web admin > App update) says the minimum build (must update) and the latest build (asked to update).
/// - Below the minimum: the update screen covers the app, but NEVER while a ride, an SOS, a crash countdown, a convoy
///   or emergency texts run: the rider keeps riding and sees the screen when the ride is over.
/// - Below the latest only: a banner the rider can close; shown again at most once a day.
/// - Unknown build (0) or no answer from the server: nothing is ever blocked.
enum UpdateStep { none, banner, force, forceAfterRide }

class UpdatePolicy {
  UpdatePolicy._();

  /// How often the app asks the server again while open (also on every return to the app).
  static const Duration recheckEvery = Duration(hours: 6);

  /// A closed "new version" banner stays closed this long.
  static const Duration bannerSnooze = Duration(hours: 24);

  /// The longest wait between two checks on resume (a resume sooner than this reuses the last answer).
  static const Duration resumeMinGap = Duration(minutes: 10);

  static UpdateStep decide({
    required int currentBuild,
    required int minBuild,
    required int latestBuild,
    required bool rideBusy,
    int bannerDismissedAtMs = 0,
    required int nowMs,
  }) {
    if (currentBuild <= 0) return UpdateStep.none;
    if (minBuild > currentBuild) return rideBusy ? UpdateStep.forceAfterRide : UpdateStep.force;
    if (latestBuild > currentBuild) {
      if (rideBusy) return UpdateStep.none; // never distract during a ride
      if (bannerDismissedAtMs > 0 && nowMs - bannerDismissedAtMs < bannerSnooze.inMilliseconds) return UpdateStep.none;
      return UpdateStep.banner;
    }
    return UpdateStep.none;
  }

  /// Whether to ask the server again now ([lastCheckMs] 0 = never asked).
  static bool shouldRecheck({required int lastCheckMs, required int nowMs, bool resumed = false}) {
    if (lastCheckMs <= 0) return true;
    final gap = nowMs - lastCheckMs;
    if (gap < 0) return true; // clock moved back
    return resumed ? gap >= resumeMinGap.inMilliseconds : gap >= recheckEvery.inMilliseconds;
  }

  /// The text for the update screen / banner: the admin's message, or a plain default.
  static String message(String serverMessage, {required bool forced}) {
    final m = serverMessage.trim();
    if (m.isNotEmpty) return m.length > 200 ? m.substring(0, 200) : m;
    return forced
        ? 'This version of CoRoute is too old to keep you safe on the road. Install the latest version to keep riding.'
        : 'A new version of CoRoute is ready with fixes and improvements.';
  }
}
