// v3.64 C1 placement-aware crash sensitivity (pure, no Flutter).
//
// Where the phone rides changes how much of an impact reaches its sensor: a handlebar mount feels
// the bike undamped; a trouser or jacket pocket and a backpack are cushioned by the rider's body,
// so the same crash shows a smaller peak. The rule here only ever makes crash detection MORE
// sensitive (a multiplier <= 1.0 on the high-impact and slide thresholds). The post-impact
// evidence checks (stop, no riding on, tilt / stillness, repetitive-shock guard) stay exactly as
// they are, so false alarms from bumps and potholes keep their existing protection.
//
// The rider may choose once ("Where is your phone while riding?"); "Automatic" uses the mount
// check of this ride (MountClassifier) and, until it decides, the result of the last ride.
import 'mount_classifier.dart';

enum PhonePlacement {
  auto,
  mount,
  pocket,
  tankBag,
  backpack;

  String get wire => name;
  static PhonePlacement fromWire(String? s) => PhonePlacement.values.firstWhere((p) => p.name == s, orElse: () => PhonePlacement.auto);

  String get label => switch (this) {
        PhonePlacement.auto => 'Automatic',
        PhonePlacement.mount => 'Handlebar mount',
        PhonePlacement.pocket => 'Pocket (jacket or trousers)',
        PhonePlacement.tankBag => 'Tank bag or tail bag',
        PhonePlacement.backpack => 'Backpack',
      };
}

class PhonePlacementPolicy {
  PhonePlacementPolicy._();

  /// Lowest multiplier ever applied (20 % more sensitive at most).
  static const double minScale = 0.8;

  /// The placement in use: the rider's choice, else this ride's mount check, else the last ride's.
  static PhonePlacement effective(PhonePlacement chosen, {MountKind? thisRide, MountKind? lastRide}) {
    if (chosen != PhonePlacement.auto) return chosen;
    final k = (thisRide != null && thisRide != MountKind.unknown) ? thisRide : lastRide;
    return switch (k) {
      MountKind.mounted => PhonePlacement.mount,
      MountKind.pocket => PhonePlacement.pocket,
      MountKind.loose => PhonePlacement.tankBag,
      _ => PhonePlacement.mount, // unknown: the plain rule
    };
  }

  /// Multiplier for the high-impact and slide thresholds (never above 1.0).
  ///  * mount: 1.0, the rule as tuned;
  ///  * pocket: 0.85 (the body cushions the peak);
  ///  * backpack: 0.8 (more cushioning, further from the bike);
  ///  * tank bag / tail bag: 1.0 (the phone sits on the bike; a loose phone already needs the strong
  ///    post-impact evidence of the repetitive-shock guard, which is not changed).
  static double crashScale(PhonePlacement p) {
    final s = switch (p) {
      PhonePlacement.mount || PhonePlacement.auto || PhonePlacement.tankBag => 1.0,
      PhonePlacement.pocket => 0.85,
      PhonePlacement.backpack => 0.8,
    };
    return s.clamp(minScale, 1.0).toDouble();
  }
}
