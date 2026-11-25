/// v3.57.4 safety audit (S1): the system notification the native push service posts for a group SOS
/// (CoRouteMessagingService.kt: tag "coroute_push", id = Java `("GROUP_SOS|" + alertId).hashCode() & 0x7fffffff`).
///
/// With delivery receipts a rider can get the same SOS twice: the in-app alarm (socket ALERT) and, a few
/// seconds later, the fallback push. While the app is in front and already shows the alarm for that alert,
/// the push's notification is a second copy of the same alarm: it is removed (the in-app alarm keeps ringing).
/// Pure: the id is computed the same way as on the native side.
class SosPushTwin {
  SosPushTwin._();

  static const String tag = 'coroute_push';

  /// Java's String.hashCode (32-bit, wraps).
  static int javaStringHash(String s) {
    var h = 0;
    for (final unit in s.codeUnits) {
      h = (31 * h + unit) & 0xFFFFFFFF;
    }
    return h >= 0x80000000 ? h - 0x100000000 : h;
  }

  /// The notification id of the native GROUP_SOS / GROUP_SOS_RESOLVED notification of an alert.
  static int notificationId({String? alertId, String? groupId}) {
    final ref = (alertId != null && alertId.isNotEmpty) ? alertId : (groupId ?? '');
    return javaStringHash('GROUP_SOS|$ref') & 0x7fffffff;
  }

  /// True when the in-app alarm already covers this push: the app is in front (the push was handed to Dart),
  /// it is a raise (not a close), and the alert is among the open alerts the app is alarming for.
  static bool coveredInApp({required String type, required String? alertId, required Iterable<String> openAlertIds}) {
    if (type != 'GROUP_SOS' || alertId == null || alertId.isEmpty) return false;
    return openAlertIds.contains(alertId);
  }
}
