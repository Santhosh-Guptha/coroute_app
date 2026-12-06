// v3.62 negative-scenario fix C (QA: a "Lone wolf" ride's cockpit said "Group · 1 bike"): rides this phone started
// with "Lone wolf, right now". Nothing about it is on the wire (a lone wolf on a group plan still has seats), so the
// cockpit learns it here. In memory only: after an app restart the strip falls back to the gateway's solo ride
// (one seat).
class LoneWolfRides {
  LoneWolfRides._();

  static final Set<String> _ids = <String>{};

  static void add(String groupId) {
    if (groupId.isNotEmpty) _ids.add(groupId);
  }

  static bool contains(String? groupId) => groupId != null && _ids.contains(groupId);

  /// "Solo" in the cockpit's group strip: a one-seat ride, or a lone wolf ride nobody else has joined.
  static bool showSolo({required bool soloRide, required String? groupId, required int bikes}) =>
      bikes <= 1 && (soloRide || contains(groupId));

  static void clearForTest() => _ids.clear();
}
