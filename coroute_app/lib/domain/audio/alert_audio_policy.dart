/// v3.64 rider feedback: "music stops frequently during alerts; it should only get quieter, and stop
/// only for emergency and critical alerts".
///
/// One rule for every spoken line, alert tone and speed step that touches other apps' audio:
///  * PAUSE other apps (exclusive transient audio focus) ONLY for a real emergency: SOS, crash,
///    rider down (incl. the bystander siren) and an emergency-vehicle siren very near.
///  * Everything else (hazards, turn-by-turn, regroup, group lines, voice notes, speed warnings even
///    far over the limit, fatigue check-ins, confirmations) DUCKS other apps to about 30 % and the
///    volume comes back when the line ends.
///
/// Critical lines that only duck are still loud: the native side keeps the alarm usage on the
/// speaker / raised media volume on a headset for them (TtsChannel.kt). Nothing safety-related is
/// muted or made quieter by this; only the music is no longer stopped.
library;

enum AlertFocus { duck, pause }

/// What a line is about, as far as other apps' music is concerned.
enum AlertSoundKind {
  sos,
  crash,
  riderDown,
  sirenNear,
  sirenFar,
  safetyCheck,
  overspeed,
  hazard,
  navigation,
  group,
  voiceNote,
  info;

  /// True for the kinds allowed to pause music.
  bool get isEmergency => this == sos || this == crash || this == riderDown || this == sirenNear;
}

class AlertAudioPolicy {
  const AlertAudioPolicy._();

  /// Other apps are lowered to about this fraction of their volume while a ducking line plays.
  static const double duckFraction = 0.3;

  /// Highest audio priority level (0 = P0 emergency, 1 = P1 safety) that may pause music.
  static const int maxPauseLevel = 1;

  static AlertFocus focusForKind(AlertSoundKind kind) => kind.isEmergency ? AlertFocus.pause : AlertFocus.duck;

  /// The audio stack's rule ([level] 0..5 as in AudioPriority): a caller asks for a pause only for an
  /// emergency (SOS, crash, rider down, very-near siren). Even then only P0 / P1 lines may pause;
  /// a pause asked for an ordinary line (P2..P5) is turned into a duck.
  static AlertFocus focusFor({required int level, required bool emergencyPause}) =>
      emergencyPause && level <= maxPauseLevel ? AlertFocus.pause : AlertFocus.duck;

  static bool pausesMusic({required int level, required bool emergencyPause}) =>
      focusFor(level: level, emergencyPause: emergencyPause) == AlertFocus.pause;

  /// "Lower music when speeding": never pause for speed, at most the duck level.
  static double speedFloor(double fraction) => fraction < duckFraction ? duckFraction : fraction;
}
