/// v3.64 live-link keep-alive (field report: "position stops with the screen off").
///
/// The gateway's 30 s heartbeat is a WebSocket protocol ping: the phone's socket answers it by itself and the
/// app never sees it. So during a quiet ride (a solo rider, nobody else moving) no frame reached the app for
/// minutes, and a socket the network had silently dropped (screen off, radio asleep, NAT timeout, a switch
/// between Wi-Fi and mobile data) was noticed only after 100 s of silence. Every position "sent" in that time
/// went into a dead socket.
///
/// Now the phone sends its own small PING when the link has been quiet (the gateway answers PONG, which counts
/// as traffic) and gives the link up much sooner during a ride. Pure: the caller owns the timer and the clock.
enum KeepAliveStep { none, ping, reconnect }

class LinkKeepAlive {
  const LinkKeepAlive._();

  /// How often the caller should check.
  static const Duration checkEvery = Duration(seconds: 10);

  /// Quiet this long: ask the gateway for a PONG.
  static const int pingAfterRideMs = 20000;
  static const int pingAfterIdleMs = 45000;

  /// At most one PING this often.
  static const int minPingGapMs = 15000;

  /// Silent this long (two PONGs missed during a ride): the link is dead, reconnect.
  static const int deadAfterRideMs = 50000;
  static const int deadAfterIdleMs = 100000;

  static KeepAliveStep decide({
    required bool connected,
    required bool inRide,
    required int silentMs,
    required int sinceLastPingMs,
  }) {
    if (!connected) return KeepAliveStep.none;
    final dead = inRide ? deadAfterRideMs : deadAfterIdleMs;
    if (silentMs > dead) return KeepAliveStep.reconnect;
    final pingAfter = inRide ? pingAfterRideMs : pingAfterIdleMs;
    if (silentMs >= pingAfter && sinceLastPingMs >= minPingGapMs) return KeepAliveStep.ping;
    return KeepAliveStep.none;
  }
}
