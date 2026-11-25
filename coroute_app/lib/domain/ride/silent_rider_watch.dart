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

/// v3.57.4 places where MY phone had no link to the server (pure). The lead or sweep usually rides the same road a
/// few minutes before or after the rider who went quiet: if my own phone lost its link near the rider's last
/// position, that stretch has no network and the rider is most likely just inside it. The watch then waits twice
/// as long and says so, instead of telling the lead to stop the group at every valley without coverage.
/// Bounded ([maxPoints]); points older than [keepFor] are dropped.
class DeadZoneMemory {
  DeadZoneMemory({this.nearM = 2500, this.keepFor = const Duration(minutes: 90), this.maxPoints = 200, this.minGapM = 300});

  final double nearM;
  final Duration keepFor;
  final int maxPoints;
  final double minGapM;
  final List<(int, double, double)> _pts = [];

  int get length => _pts.length;
  void reset() => _pts.clear();

  /// My position while my link has been down (call every tick while offline during a ride).
  void note(double lat, double lng, int nowMs) {
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) return;
    _pts.removeWhere((p) => nowMs - p.$1 > keepFor.inMilliseconds);
    if (_pts.isNotEmpty && SilentRiderWatch.distanceM(_pts.last.$2, _pts.last.$3, lat, lng) < minGapM) {
      _pts[_pts.length - 1] = (nowMs, _pts.last.$2, _pts.last.$3);
      return;
    }
    _pts.add((nowMs, lat, lng));
    if (_pts.length > maxPoints) _pts.removeAt(0);
  }

  /// True when ([lat], [lng]) is within [nearM] of a place where my link was down in the last [keepFor].
  bool near(double lat, double lng, int nowMs) {
    for (final p in _pts) {
      if (nowMs - p.$1 > keepFor.inMilliseconds) continue;
      if (SilentRiderWatch.distanceM(p.$2, p.$3, lat, lng) <= nearM) return true;
    }
    return false;
  }
}

class SilentRiderHit {
  final String userId;
  final String firstName;
  final SilentStep step;
  final int silentForMs;
  final double distanceM; // from me (0 when unknown)

  /// v3.57.4: the rider's last position is on a stretch where my own phone had no network.
  final bool deadZone;
  const SilentRiderHit({required this.userId, required this.firstName, required this.step, required this.silentForMs, required this.distanceM, this.deadZone = false});

  String get title => step == SilentStep.escalate ? 'Still no update from $firstName' : "$firstName's phone has gone quiet";

  String message() {
    final mins = (silentForMs / 60000).round();
    final where = distanceM >= 100 ? ', last seen ${(distanceM / 1000).toStringAsFixed(1)} km away' : '';
    if (deadZone) {
      return step == SilentStep.escalate
          ? 'No update for $mins min$where. That stretch has no network, but it has been long: stop at a safe place and call them.'
          : 'Last update $mins min ago$where. That stretch has no network (your phone lost signal there too).';
    }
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

  /// A rider last seen on a stretch without network ([DeadZoneMemory]) is given this many times the usual
  /// silence before each step (3-6 min becomes 6-12 min, the escalation 4 min becomes 8). Never unlimited: a
  /// crash inside a dead zone must still reach the lead.
  static const int deadZoneFactor = 2;

  final Map<String, int> _quietShownAt = {};
  final Map<String, int> _escalatedAt = {};

  void reset() {
    _quietShownAt.clear();
    _escalatedAt.clear();
  }

  /// One hit at most per call (the most urgent). [others]: everyone but me. [me]: my rider record.
  /// [deadZones]: where my own phone had no link (the rider's silence there waits [deadZoneFactor] times longer).
  SilentRiderHit? update({required int nowMs, required GroupSafetyRider me, required List<GroupSafetyRider> others, bool emergencyOpen = false, DeadZoneMemory? deadZones}) {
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
      final dead = deadZones != null && deadZones.near(r.lat, r.lng, nowMs);
      final k = dead ? deadZoneFactor : 1;
      if (gap < limit.inMilliseconds * k) continue;
      final quietAt = _quietShownAt[r.userId];
      SilentStep step;
      if (quietAt == null) {
        step = SilentStep.quiet;
      } else if (_escalatedAt[r.userId] == null && nowMs - quietAt >= escalateAfter.inMilliseconds * k) {
        step = SilentStep.escalate;
      } else {
        // Already told; again only after repeatAfter.
        final last = _escalatedAt[r.userId] ?? quietAt;
        if (nowMs - last < repeatAfter.inMilliseconds) continue;
        step = SilentStep.escalate;
      }
      final hit = SilentRiderHit(userId: r.userId, firstName: _first(r.name), step: step, silentForMs: gap, distanceM: me.hasPosition ? _dist(me, r) : 0, deadZone: dead);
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

  static double _dist(GroupSafetyRider a, GroupSafetyRider b) => distanceM(a.lat, a.lng, b.lat, b.lng);

  static double distanceM(double aLat, double aLng, double bLat, double bLng) {
    const r = 6371000.0;
    final dLat = (bLat - aLat) * math.pi / 180, dLng = (bLng - aLng) * math.pi / 180;
    final la1 = aLat * math.pi / 180, la2 = bLat * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(h)));
  }
}
