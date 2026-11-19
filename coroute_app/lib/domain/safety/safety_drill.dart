// v3.64 C22 monthly safety drill (pure, no Flutter, no I/O).
//
// A practice run of the crash alarm and the SOS flow on the rider's own phone. It never raises an
// SOS, never texts, calls or notifies anyone, and never touches the server: the drill screen only
// shows what WOULD happen. It checks the things a real emergency depends on, lets the rider feel
// the countdown (big Cancel, voice, vibration) and saves when the last drill was done, so the
// app can remind once a month.

enum DrillIssue { noContact, sensorMissing, crashDetectionOff, noMedicalId, textsNotAllowed }

class DrillInputs {
  final bool hasEmergencyContact;
  final int contactCount;
  final bool sensorAvailable;
  final bool crashDetectionOn;
  final bool hasMedicalId;
  final bool textsAllowed; // SIM texts permitted (else the messages app opens)
  final bool inGroupRide;

  const DrillInputs({
    required this.hasEmergencyContact,
    this.contactCount = 0,
    required this.sensorAvailable,
    required this.crashDetectionOn,
    required this.hasMedicalId,
    required this.textsAllowed,
    this.inGroupRide = false,
  });
}

class SafetyDrill {
  SafetyDrill._();

  /// Countdown of the practice alarm (the real alarm's length is SafetyConstants.crashCountdown).
  static const Duration countdown = Duration(seconds: 15);

  /// A drill is due again after this long.
  static const Duration every = Duration(days: 30);

  /// Problems that would weaken a real emergency, most serious first.
  static List<DrillIssue> issues(DrillInputs i) => [
        if (!i.hasEmergencyContact) DrillIssue.noContact,
        if (!i.sensorAvailable) DrillIssue.sensorMissing,
        if (!i.crashDetectionOn) DrillIssue.crashDetectionOff,
        if (i.hasEmergencyContact && !i.textsAllowed) DrillIssue.textsNotAllowed,
        if (!i.hasMedicalId) DrillIssue.noMedicalId,
      ];

  static String issueText(DrillIssue d) => switch (d) {
        DrillIssue.noContact => 'Add an emergency contact. Without one, nobody is texted after a crash.',
        DrillIssue.sensorMissing => 'This phone has no working motion sensor, so crash detection cannot run. SOS still works.',
        DrillIssue.crashDetectionOff => 'Crash detection is off. Turn it on before you ride.',
        DrillIssue.textsNotAllowed => 'CoRoute may not send texts. After a crash the messages app opens instead and needs a tap.',
        DrillIssue.noMedicalId => 'Add your Medical ID (blood group, allergies) for first responders.',
      };

  /// What a real alarm that runs out would do now (shown at the end of the drill).
  static List<String> whatWouldHappen(DrillInputs i) => [
        if (i.inGroupRide) 'Your group sees your SOS and where you are.',
        if (i.hasEmergencyContact)
          (i.textsAllowed
              ? '${i.contactCount <= 1 ? 'Your emergency contact gets' : 'Your ${i.contactCount} emergency contacts get'} a text with your location from this phone, retried until it goes.'
              : 'The messages app opens with a text and your location for your emergency contact.'),
        'A loud alarm plays so people nearby notice.',
        'The screen shows Call 112, your Medical ID and the nearest hospital.',
      ];

  /// True when the last drill is older than [every] (or there was none).
  static bool due(int? lastDrillAtMs, int nowMs) => lastDrillAtMs == null || lastDrillAtMs <= 0 || nowMs - lastDrillAtMs >= every.inMilliseconds;

  /// "Last drill: today / 3 days ago / never".
  static String lastLine(int? lastDrillAtMs, int nowMs) {
    if (lastDrillAtMs == null || lastDrillAtMs <= 0) return 'Never practised';
    final days = ((nowMs - lastDrillAtMs) / Duration.millisecondsPerDay).floor();
    if (days <= 0) return 'Last drill: today';
    if (days == 1) return 'Last drill: yesterday';
    return 'Last drill: $days days ago';
  }
}
