/// v3.57.4 ride survivability: resuming a live ride after the app restarted with NO signal.
///
/// Before: a restart in a dead zone (phone rebooted, app closed by the phone in the ghats) left the rider on
/// "Reconnecting to your ride..." with no GPS, no track, and no crash detection until the network came back,
/// because the ride could only be restored from the server. Now the last snapshot of the live ride kept on the
/// phone is used: the ride resumes locally at once (crash detection, SOS by text, track recording, offline
/// link) and is confirmed with the server when the link is back (an ended ride is then closed on the phone).
///
/// Pure. Tests: test/ride_survivability_3574_test.dart.
class OfflineRideRestore {
  const OfflineRideRestore._();

  /// A snapshot older than this is not resumed (the gateway ends a ride with no update after 36 h; a phone that
  /// was off for a day is not "mid-ride" any more).
  static const int maxAgeMs = 24 * 3600 * 1000;

  /// The snapshot is refreshed at most this often while riding (plus on every ride state change).
  static const int saveEveryMs = 5 * 60 * 1000;

  /// May the saved snapshot be resumed for the ride id the phone was on ([savedGroupId])?
  static bool usable({
    required String? savedGroupId,
    required String? snapshotGroupId,
    required String? tripStatus,
    required int snapshotAtMs,
    required int nowMs,
  }) {
    if (savedGroupId == null || savedGroupId.isEmpty || snapshotGroupId != savedGroupId) return false;
    if (tripStatus != 'STARTED' && tripStatus != 'PAUSED') return false;
    if (snapshotAtMs <= 0) return false;
    final age = nowMs - snapshotAtMs;
    return age >= -60000 && age <= maxAgeMs; // a small backwards clock step is tolerated
  }

  static bool dueToSave({required int lastSavedMs, required int nowMs, bool stateChanged = false}) =>
      stateChanged || lastSavedMs <= 0 || nowMs - lastSavedMs >= saveEveryMs || nowMs < lastSavedMs;

  /// Keys of the convoy JSON that are not kept in the snapshot: chat, open alerts and wait requests come back
  /// from the server; an alert restored from an old copy could show an emergency that was closed long ago.
  /// (v3.62: except the rider's own open SOS, see [ownOpenSos]; the server's answer closes it if it was closed.)
  static const List<String> droppedKeys = ['messages', 'activeAlerts', 'waitRequests', 'pendingMembers', 'routeBreadcrumbs'];

  /// v3.62 negative scenarios E-9 (safety): the one exception to "no alerts in the copy". The rider's OWN open SOS
  /// (already received by the server) is kept, so a restart with no signal shows it at once (banner, emergency state)
  /// instead of nothing until the server answers. Only these fields are kept: no medical details, no responders, no
  /// other riders' names (calm check votes, pending close, reporter), no hospital / nearby search / live link. Other
  /// riders' alerts stay out (their medical and contact details never go into the copy). The server's answer wins:
  /// see ConvoyService._mergeServerConvoy.
  static const List<String> ownSosKeys = [
    'alertId', 'userId', 'userName', 'lat', 'lng', 'alertType', 'timestamp', 'occurredAt', 'clientId', 'auto', //
    'status', 'source', 'severity', 'level',
  ];

  /// The rider's own open alerts out of a convoy JSON's `activeAlerts`, with only [ownSosKeys].
  static List<Map<String, dynamic>> ownOpenSos(Object? activeAlerts, String myUserId) {
    if (myUserId.isEmpty || activeAlerts is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final a in activeAlerts) {
      if (a is! Map || a['userId'] != myUserId || a['resolved'] == true) continue;
      final id = a['alertId'];
      if (id is! String || id.isEmpty) continue;
      out.add({
        for (final k in ownSosKeys)
          if (a[k] != null) k: a[k],
        'resolved': false,
      });
    }
    return out;
  }

  /// Trims a convoy JSON for the snapshot. The route is dropped only when the whole thing would be larger than
  /// [maxChars] (the ride still resumes; the route line comes back with the server). With [myUserId], the rider's own
  /// open SOS is kept in `activeAlerts` ([ownOpenSos]); every other alert is dropped.
  static Map<String, dynamic> trim(Map<String, dynamic> convoy,
      {required int Function(Map<String, dynamic>) sizeOf, int maxChars = 300000, String? myUserId}) {
    final out = Map<String, dynamic>.from(convoy);
    for (final k in droppedKeys) {
      out.remove(k);
    }
    final mine = ownOpenSos(convoy['activeAlerts'], myUserId ?? '');
    if (mine.isNotEmpty) out['activeAlerts'] = mine;
    if (sizeOf(out) > maxChars) out.remove('route');
    return out;
  }
}
