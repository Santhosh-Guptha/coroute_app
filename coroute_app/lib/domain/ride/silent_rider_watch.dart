// v3.64 C8 "Ravi's phone has gone quiet" for the lead and the sweep (pure, no timers).
//
// The missing-rider check runs on the rider's OWN phone, which cannot help when that phone died,
// was crushed or lost signal. This watch runs on the lead's / sweep's phone over every rider:
//  * a rider counts as silent after no update for [silentAfter] scaled by the group's pace
//    (fast group: 3 min; slow or stopped group: 6 min, since riders then move little and send less);
//  * only while the group is riding: at least [movingShare] of the fresh riders move at
//    [movingKmh] or more (a group parked at lunch never alarms);
//  * never about a rider whose own phone said why (stop reason, battery shut-down note, an open SOS:
//    those have their own cards);
//  * step 1 after silence: one card "Ravi's phone has gone quiet (last seen 4 min ago, 2.1 km back)";
//    step 2 after [escalateAfter] more: one stronger card "Still no update from Ravi. Stop and call";
//  * at most one card per rider per [repeatAfter]; cleared as soon as the rider is heard again.
import 'dart:math' as math;

import 'group_safety_rider.dart';

enum SilentStep { none, quiet, escalate }

class SilentRiderHit {
  final String userId;
  final String firstName;
  final SilentStep step;
  final int silentForMs;
  final double distanceM; // from me (0 when unknown)
  const SilentRiderHit({required this.userId, required this.firstName, required this.step, required this.silentForMs, required this.distanceM});

  String get title => step == SilentStep.escalate ? 'Still no update from $firstName' : "$firstName's phone has gone quiet";

  String message() {
    final mins = (silentForMs / 60000).round();
    final where = distanceM >= 100 ? ', last seen ${(distanceM / 1000).toStringAsFixed(1)} km away' : '';
    return step == SilentStep.escalate
        ? 'No update for $mins min$where. Stop the group and call them.'
        : 'Last update $mins min ago$where. Their phone may be off or out of signal.';
  }

  String get speech => step == SilentStep.escalate ? 'Still no update from $firstName. Stop and call.' : 'No update from $firstName for a while.';
}

class SilentRiderWatch {
  SilentRiderWatch({
    this.silentFast = const Duration(minutes: 3),
    this.silentSlow = const Duration(minutes: 6),
    this.fastKmh = 30,
    this.movingKmh = 15,
    this.movingShare = 0.5,
    this.escalateAfter = const Duration(minutes: 4),
    this.repeatAfter = const Duration(minutes: 30),
  });

  final Duration silentFast;
  final Duration silentSlow;
  final double fastKmh;
  final double movingKmh;
  final double movingShare;
  final Duration escalateAfter;
  final Duration repeatAfter;

  final Map<String, int> _quietShownAt = {};
  final Map<String, int> _escalatedAt = {};

  void reset() {
    _quietShownAt.clear();
    _escalatedAt.clear();
  }

  /// One hit at most per call (the most urgent). [others]: everyone but me. [me]: my rider record.
  SilentRiderHit? update({required int nowMs, required GroupSafetyRider me, required List<GroupSafetyRider> others, bool emergencyOpen = false}) {
    if (emergencyOpen) return null;
    // Clear riders heard again.
    for (final r in others) {
      if (r.isFresh(nowMs) && nowMs - r.lastSeenMs < silentFast.inMilliseconds) {
        _quietShownAt.remove(r.userId);
        _escalatedAt.remove(r.userId);
      }
    }
    final fresh = [me, ...others].where((r) => r.isFresh(nowMs)).toList();
    if (fresh.length < 2) return null;
    final moving = fresh.where((r) => r.speedKmh >= movingKmh).toList();
    if (moving.length < (fresh.length * movingShare).ceil() || moving.isEmpty) return null;
    final speeds = moving.map((r) => r.speedKmh).toList()..sort();
    final median = speeds[speeds.length ~/ 2];
    final limit = median >= fastKmh ? silentFast : silentSlow;

    SilentRiderHit? best;
    for (final r in others) {
      if (!r.hasPosition || r.lastSeenMs <= 0) continue;
      // The rider's phone said why (fuel, flat tyre, battery shut-down note...): that has its own card.
      if (r.statusReason.trim().isNotEmpty) continue;
      final gap = nowMs - r.lastSeenMs;
      if (gap < limit.inMilliseconds) continue;
      final quietAt = _quietShownAt[r.userId];
      SilentStep step;
      if (quietAt == null) {
        step = SilentStep.quiet;
      } else if (_escalatedAt[r.userId] == null && nowMs - quietAt >= escalateAfter.inMilliseconds) {
        step = SilentStep.escalate;
      } else {
        // Already told; again only after repeatAfter.
        final last = _escalatedAt[r.userId] ?? quietAt;
        if (nowMs - last < repeatAfter.inMilliseconds) continue;
        step = SilentStep.escalate;
      }
      final hit = SilentRiderHit(userId: r.userId, firstName: _first(r.name), step: step, silentForMs: gap, distanceM: me.hasPosition ? _dist(me, r) : 0);
      if (best == null || (hit.step == SilentStep.escalate && best.step != SilentStep.escalate) || (hit.step == best.step && hit.silentForMs > best.silentForMs)) best = hit;
    }
    if (best == null) return null;
    if (best.step == SilentStep.quiet) {
      _quietShownAt[best.userId] = nowMs;
    } else {
      _escalatedAt[best.userId] = nowMs;
    }
    return best;
  }

  static String _first(String name) {
    final f = name.trim().split(RegExp(r'\s+')).first;
    return f.isEmpty ? 'A rider' : f;
  }

  static double _dist(GroupSafetyRider a, GroupSafetyRider b) {
    const r = 6371000.0;
    final dLat = (b.lat - a.lat) * math.pi / 180, dLng = (b.lng - a.lng) * math.pi / 180;
    final la1 = a.lat * math.pi / 180, la2 = b.lat * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(h)));
  }
}
