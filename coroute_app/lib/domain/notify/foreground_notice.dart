import '../trips/trip_plan.dart';

/// v3.64 a push that arrives while CoRoute is open (pure; lib/presentation/widgets/push_router_host.dart shows it).
///
/// Decision (why not a system notification): the rider is already looking at the app, so a heads-up system
/// notification on top of it is noise and steals the screen. Instead an in-app banner shows the SAME buttons as the
/// notification (I'm going / Can't go, Accept / Not now, Join ride / Running late ...) and runs the same action
/// handlers as a tap in the notification shade. Invitations that need an answer (trip invite, maybe nudge, friend
/// request, community invite) are ALSO kept in the shade, silently (CoRouteMessagingService.kt KEEP_IN_SHADE, quiet
/// channel), so an ignored banner is not lost.
///
/// Rules: nothing while an SOS / alert is open (the emergency screen stays alone); during a live ride only ride items
/// (Ride started, regroup, new leader, ride weather, join request) and without buttons that would start a second ride;
/// a push from the rider's quiet hours shows without vibration; at most two buttons (plus a tap that opens it).
class ForegroundNotice {
  ForegroundNotice._();

  /// Ride items that may show during a live ride (everything else waits for the shade / the inbox).
  static const Set<String> allowedDuringRide = {
    'TRIP_STARTED',
    'RIDE_REGROUP',
    'RIDE_LEAD_CHANGED',
    'RIDE_WEATHER',
    'RIDE_JOIN_REQUEST',
  };

  /// Invitations kept in the shade as well (must match CoRouteMessagingService.kt KEEP_IN_SHADE).
  static const Set<String> keepInShade = {'TRIP_INVITE', 'TRIP_MAYBE_NUDGE', 'FRIEND_REQUEST', 'CREW_INVITE'};

  static const Map<String, String> _socialLabels = {'accept': 'Accept', 'decline': 'Not now'};
  static const Set<String> _socialTypes = {'FRIEND_REQUEST', 'CREW_INVITE'};

  static ForegroundDecision decide({
    required String type,
    String actionsCsv = '',
    bool sosOpen = false,
    bool inLiveRide = false,
    bool quiet = false,
  }) {
    if (type == 'GROUP_SOS' || type == 'GROUP_SOS_RESOLVED') return ForegroundDecision.none; // the SOS flow owns it
    if (sosOpen) return ForegroundDecision.none;
    if (inLiveRide && !allowedDuringRide.contains(type)) return ForegroundDecision.none;
    final buttons = <ForegroundButton>[];
    final asked = actionsCsv.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (TripPush.isTripType(type)) {
      final wanted = asked.isNotEmpty ? asked : _defaultTripActions(type);
      for (final a in wanted) {
        if (!TripPush.allowed(type, a)) continue;
        // In a live ride, "Join ride" would start a second ride: the banner just tells (tap opens the trip).
        if (inLiveRide && a == 'join') continue;
        buttons.add(ForegroundButton(a, TripPush.actionLabels[a] ?? a));
      }
    } else if (_socialTypes.contains(type)) {
      final wanted = asked.isNotEmpty ? asked : const ['accept', 'decline'];
      for (final a in wanted) {
        final label = _socialLabels[a];
        if (label != null) buttons.add(ForegroundButton(a, label));
      }
    }
    final unique = <String>{};
    final two = [for (final b in buttons) if (unique.add(b.id)) b].take(2).toList();
    return ForegroundDecision(
      show: two.isEmpty ? ForegroundShow.snack : ForegroundShow.banner,
      buttons: two,
      vibrate: !quiet && two.isNotEmpty,
    );
  }

  static List<String> _defaultTripActions(String type) => switch (type) {
        'TRIP_INVITE' || 'TRIP_MAYBE_NUDGE' => const ['going', 'declined'],
        'TRIP_REMINDER_HOUR' => const ['heading', 'cant_come'],
        'TRIP_READY' => const ['start', 'later10'],
        'TRIP_LATE_HOST' => const ['start', 'new_time'],
        'TRIP_STARTED' => const ['join', 'late'],
        _ => const [],
      };
}

enum ForegroundShow { none, snack, banner }

class ForegroundButton {
  final String id;
  final String label;
  const ForegroundButton(this.id, this.label);
}

class ForegroundDecision {
  final ForegroundShow show;
  final List<ForegroundButton> buttons;
  final bool vibrate;
  const ForegroundDecision({required this.show, this.buttons = const [], this.vibrate = false});
  static const ForegroundDecision none = ForegroundDecision(show: ForegroundShow.none);
}
