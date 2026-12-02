import '../intel/long_ride_nudges.dart';

/// v3.60.0 review (owner, 2 Dec 2026): rider on/off switches for the advisory road warnings only.
///
/// Round 9 made every road warning always on. The owner asked for switches on the gentle,
/// advisory ones, behind an admin switch that is OFF by default ([flagId]). While the admin
/// switch is off, every warning stays on whatever the rider chose (round 9 behaviour).
///
/// Switchable (advisory): rough road ahead, twisty section ahead, sharp bends ahead, the 4 h
/// "long ride" and night nudges, and lowering music while speeding.
///
/// Never switchable (not in this file on purpose): SOS, crash detection, emergency texts,
/// check-ins, accident / hazard on the route, the road's speed limit and overspeed warning, and
/// the regular 2 h break reminder and the lead's group break prompt.
class AdvisoryAlerts {
  AdvisoryAlerts._();

  /// Admin feature switch (gateway `feature_flags.js`, default OFF).
  static const String flagId = 'advisoryAlertToggles';

  // Stored rider choices (SharedPreferences, default on). New keys on purpose: an "off" stored by a
  // build before round 9 under the old keys must never come back when the admin switch is turned on.
  static const String keyRoughRoad = 'advisory_rough_road_v360';
  static const String keyTwisty = 'advisory_twisty_v360';
  static const String keyBends = 'advisory_bends_v360';
  static const String keyLongRideNudges = 'advisory_long_ride_nudges_v360';
  static const String keyLowerMusic = 'advisory_lower_music_v360';

  static const List<String> keys = [keyRoughRoad, keyTwisty, keyBends, keyLongRideNudges, keyLowerMusic];

  /// Whether a warning plays: the rider's choice counts only while the admin switch is on.
  static bool effective({required bool riderChoice, required bool togglesOn}) => !togglesOn || riderChoice;

  /// The nudges the "Long ride and night nudges" switch can quiet. The regular 2 h break reminder and
  /// the group break prompt are not among them (always on).
  static const Set<NudgeKind> switchableNudges = {NudgeKind.strongBreak, NudgeKind.nightNotice, NudgeKind.nightBreak};

  /// Whether nudge [kind] plays given the (effective) long ride switch.
  static bool nudgeAllowed(NudgeKind kind, {required bool longRideNudgesOn}) => longRideNudgesOn || !switchableNudges.contains(kind);
}
