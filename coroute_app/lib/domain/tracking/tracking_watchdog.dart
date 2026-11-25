/// v3.57.4 ride survivability: "a silent failure is never invisible".
///
/// During a live ride the app's main isolate sends a beat to the foreground service's own isolate every
/// [beatEveryMs]. That isolate lives in the ride service, so it keeps running when the rider swipes CoRoute
/// away or the phone closes the app's screen: exactly the cases where GPS, the group link and crash detection
/// stop while the ride notification stays up. When beats stop, or a beat says location is off / revoked / silent,
/// the service isolate changes the ride notification and rings a "Ride safety" notification on this phone.
///
/// Pure (no Flutter, no plugins). Tests: test/ride_survivability_3574_test.dart.
enum TrackingFault {
  none,

  /// No beat from the app: its screen engine was closed (swiped away, "Close all", closed by the phone).
  appStopped,

  /// Location is switched off on the phone.
  locationOff,

  /// CoRoute lost the location permission mid-ride ("Only this time" ran out, or changed in Settings).
  permissionLost,

  /// The app runs but no GPS fix arrives while the rider was moving (not parked).
  gpsSilent,
}

/// One beat from the app (the wire form is a small map so it crosses the isolate port).
class TrackingBeat {
  const TrackingBeat({required this.atMs, this.live = true, this.gpsSilentS = -1, this.reason = ''});

  final int atMs;

  /// A live ride (started or paused). False: nothing is expected, never an alarm.
  final bool live;

  /// Seconds without any GPS fix while fixes are expected (moving profile); -1 = not applicable (parked).
  final int gpsSilentS;

  /// '' | 'off' (location switched off) | 'perm' (permission lost).
  final String reason;

  Map<String, Object> toWire() => {'k': wireKind, 'at': atMs, 'live': live, 'gps': gpsSilentS, 'why': reason};

  static const String wireKind = 'hb';

  /// Null for anything that is not a beat (the port also carries other data).
  static TrackingBeat? fromWire(Object? data) {
    if (data is! Map || data['k'] != wireKind) return null;
    final at = data['at'];
    final gps = data['gps'];
    final why = data['why'];
    return TrackingBeat(
      atMs: at is int ? at : 0,
      live: data['live'] != false,
      gpsSilentS: gps is int ? gps : -1,
      reason: why == 'off' || why == 'perm' ? why as String : '',
    );
  }
}

/// What the service isolate should show for a fault.
class TrackingNotice {
  const TrackingNotice(this.title, this.body);
  final String title;
  final String body;
}

class TrackingWatchdog {
  const TrackingWatchdog._();

  /// The app sends a beat this often while the ride service runs.
  static const int beatEveryMs = 15000;

  /// No beat for this long (4 missed beats) = the app's engine stopped.
  static const int appSilentMs = 60000;

  /// Location off / permission lost is reported after this long (a quick toggle is not a fault).
  static const int locationLostS = 30;

  /// No fix while moving for this long (a tunnel or a ghat cutting is shorter).
  static const int gpsSilentS = 180;

  /// The same fault rings again after this long while it lasts, at most [maxRings] times.
  static const int ringAgainMs = 10 * 60000;
  static const int maxRings = 3;

  /// The current fault. [lastBeat] null = no beat yet since the service started at [serviceStartedMs]
  /// (the app gets [appSilentMs] to send its first one). A clock that jumped backwards never reports a fault.
  static TrackingFault assess({required int nowMs, required int serviceStartedMs, TrackingBeat? lastBeat}) {
    final since = lastBeat?.atMs ?? serviceStartedMs;
    if (since <= 0 || nowMs < since) return TrackingFault.none;
    if (lastBeat != null && !lastBeat.live) return TrackingFault.none;
    if (nowMs - since >= appSilentMs) return TrackingFault.appStopped;
    if (lastBeat == null) return TrackingFault.none;
    if (lastBeat.reason == 'off' && lastBeat.gpsSilentS >= locationLostS) return TrackingFault.locationOff;
    if (lastBeat.reason == 'perm' && lastBeat.gpsSilentS >= locationLostS) return TrackingFault.permissionLost;
    if (lastBeat.reason.isEmpty && lastBeat.gpsSilentS >= gpsSilentS) return TrackingFault.gpsSilent;
    return TrackingFault.none;
  }

  /// Ring now? A new fault rings at once; the same fault again every [ringAgainMs], [maxRings] times in all.
  static bool shouldRing({
    required TrackingFault fault,
    required TrackingFault lastRungFault,
    required int lastRungMs,
    required int rings,
    required int nowMs,
  }) {
    if (fault == TrackingFault.none) return false;
    if (fault != lastRungFault) return true;
    if (rings >= maxRings) return false;
    return nowMs - lastRungMs >= ringAgainMs;
  }

  /// Plain words for the rider's own phone. Honest about what stopped; never says an SOS was sent.
  static TrackingNotice? noticeFor(TrackingFault fault) {
    switch (fault) {
      case TrackingFault.none:
        return null;
      case TrackingFault.appStopped:
        return const TrackingNotice('CoRoute stopped tracking this ride',
            'Tap to open CoRoute. Until then your group cannot see you and crash detection is off.');
      case TrackingFault.locationOff:
        return const TrackingNotice('Location is turned off',
            'Turn location on. Your group cannot see you and crash detection has no position.');
      case TrackingFault.permissionLost:
        return const TrackingNotice('CoRoute lost the location permission',
            'Tap to open CoRoute and allow location. Your group cannot see you.');
      case TrackingFault.gpsSilent:
        return const TrackingNotice('No GPS position for a while',
            'Your group sees your last position. Check that the phone has a view of the sky.');
    }
  }

  /// The beat's GPS part, worked out by the app. [expectFixes]: a live ride with the moving GPS profile
  /// (parked riders get no fixes by design). [lastFixMs] 0 = no fix yet this ride (counted from [trackingSinceMs]).
  static int gpsSilentSeconds({
    required int nowMs,
    required bool expectFixes,
    required bool locationLost,
    required int lastFixMs,
    required int trackingSinceMs,
    int lostSinceMs = 0,
  }) {
    if (locationLost) {
      final from = lostSinceMs > 0 ? lostSinceMs : (lastFixMs > 0 ? lastFixMs : trackingSinceMs);
      return from > 0 && nowMs >= from ? (nowMs - from) ~/ 1000 : 0;
    }
    if (!expectFixes) return -1;
    final from = lastFixMs > 0 ? lastFixMs : trackingSinceMs;
    if (from <= 0 || nowMs < from) return -1;
    return (nowMs - from) ~/ 1000;
  }
}
