/// v3.64 one ride type, started by the rider (pure, no Flutter).
///
/// PLANNING (planned or scheduled) -> STARTED <-> PAUSED -> ENDED. Same rules as the gateway
/// (convoys.js TRIP_MOVES): a repeat is a no-op, ENDED is allowed from any state (a planned ride can be cancelled),
/// going back to planning or pausing before the start is refused. The host (or a Lead the host picked) starts,
/// pauses and resumes; only the host ends. A ride of one rider and a group ride are the same ride.
library;

enum RideStage { planned, live, paused, ended }

class RideLifecycle {
  RideLifecycle._();

  static RideStage stageOf(String tripStatus) => switch (tripStatus) {
        'PLANNING' => RideStage.planned,
        'PAUSED' => RideStage.paused,
        'ENDED' => RideStage.ended,
        _ => RideStage.live,
      };

  static const Map<String, List<String>> _moves = {
    'PLANNING': ['STARTED'],
    'STARTED': ['PAUSED'],
    'PAUSED': ['STARTED'],
  };

  /// True when the gateway accepts [to] from [from] (a repeat counts: it is a no-op there).
  static bool canMove(String from, String to) {
    if (from == 'ENDED') return to == 'ENDED';
    if (to == 'ENDED' || to == from) return true;
    return _moves[from]?.contains(to) ?? false;
  }

  /// The main action of the ride controls for this rider, or null (members only follow).
  static RideAction? primaryAction(String tripStatus, {required bool isLead}) {
    if (!isLead) return null;
    return switch (stageOf(tripStatus)) {
      RideStage.planned => const RideAction('STARTED', 'Start ride'),
      RideStage.live => const RideAction('PAUSED', 'Pause'),
      RideStage.paused => const RideAction('STARTED', 'Resume'),
      RideStage.ended => null,
    };
  }

  /// One line for the ride header: "Starts Sun 7:30 AM", "Not started", "Paused", "One rider" / "4 riders".
  static String statusLine(String tripStatus, {required int riders, int scheduledAt = 0, DateTime? now, bool isLead = false}) {
    final n = now ?? DateTime.now();
    switch (stageOf(tripStatus)) {
      case RideStage.planned:
        if (scheduledAt > 0) {
          final at = DateTime.fromMillisecondsSinceEpoch(scheduledAt);
          final late = n.isAfter(at);
          return late ? 'Start time passed. ${isLead ? 'Tap Start ride when ready' : 'Waiting for the host'}' : 'Starts ${whenLabel(at, n)}';
        }
        return isLead ? 'Not started. Tap Start ride when you set off' : 'Waiting for the host to start';
      case RideStage.paused:
        return 'Paused';
      case RideStage.ended:
        return 'Ended';
      case RideStage.live:
        return riders <= 1 ? 'Riding. Share the code: it becomes a group ride when someone joins' : '$riders riders';
    }
  }

  /// "today 7:30 AM", "tomorrow 6:00 AM", "Sun 12 Jan 7:30 AM".
  static String whenLabel(DateTime at, DateTime now) {
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final time = '$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
    final d0 = DateTime(now.year, now.month, now.day);
    final d1 = DateTime(at.year, at.month, at.day);
    final days = d1.difference(d0).inDays;
    if (days == 0) return 'today $time';
    if (days == 1) return 'tomorrow $time';
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${wd[at.weekday - 1]} ${at.day} ${mo[at.month - 1]} $time';
  }

  /// Riding time without pauses (ms) for the stats: now - start - paused time (and the running pause).
  static int ridingMs({required int startedAt, required int pausedTotalMs, int pausedAt = 0, required int nowMs}) {
    if (startedAt <= 0) return 0;
    final running = pausedAt > 0 ? (nowMs - pausedAt).clamp(0, 1 << 62) : 0;
    return (nowMs - startedAt - pausedTotalMs - running).clamp(0, 1 << 62).toInt();
  }

  /// A planned start sent to the gateway: within 60 days, not in the past (5 min slack); else null.
  static int? cleanSchedule(DateTime? at, DateTime now) {
    if (at == null) return null;
    final ms = at.millisecondsSinceEpoch;
    final n = now.millisecondsSinceEpoch;
    if (ms < n - 5 * 60000 || ms > n + 60 * 24 * 3600 * 1000) return null;
    return ms;
  }
}

class RideAction {
  final String status;
  final String label;
  const RideAction(this.status, this.label);
}
