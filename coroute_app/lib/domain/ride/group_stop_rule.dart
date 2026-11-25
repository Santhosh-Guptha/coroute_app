// v3.64 field fix (5-rider ride, 2026-11-21): "if everyone stopped at the same place don't alert that a rider stopped"
// and "when the owner paused / resumed, stop the alerts; after resume only riders still stopped or away get alerts".
//
// The same pure rule as the gateway's src/group_stop.js:
//  * GROUP STOPPED: at least [share] (70 %) of the positioned riders (min 2) are slow (< [slowKmh]) within [radiusM] of
//    the slow fresh riders' median centre for [holdMs] (60 s). A quiet rider (no fix for up to [parkedMaxMs]) whose last
//    fix was slow and inside the circle counts as parked with the group. It ends when fewer than [keepShare] (50 %) stay
//    slow in the circle for [exitHoldMs] (20 s).
//  * members: riders in the circle (no STOPPED / SEPARATED / STALE / silent-rider alerts about them while it lasts).
//  * farMoving: riders outside the circle at [movingKmh] or faster, more than [farM] away ("Your group has stopped").
//  * RideAlertGate: PAUSED = quiet for everyone; RESUMED = [resumeGraceMs] (3 min) grace, then the normal rules apply
//    again to whoever is still stopped or away while the rest ride.
// Pure: no timers (fed with the ride's riders whenever an alert decision is made).
import 'dart:math' as math;

import '../../data/models/convoy_model.dart';

class GroupStopRider {
  final String userId;
  final double lat;
  final double lng;
  final double speedKmh;
  final int lastSeenMs;
  const GroupStopRider({required this.userId, required this.lat, required this.lng, required this.speedKmh, required this.lastSeenMs});

  bool get hasPosition => lat.isFinite && lng.isFinite && !(lat == 0 && lng == 0);
  double get kmh => speedKmh.isFinite && speedKmh >= 0 ? speedKmh : 0;
}

class GroupStopRule {
  static const double radiusM = 300;
  static const double slowKmh = 8;
  static const double movingKmh = 15;
  static const double farM = 1000;
  static const int holdMs = 60000;
  static const int exitHoldMs = 20000;
  static const double share = 0.7;
  static const double keepShare = 0.5;
  static const int freshMs = 120000;
  static const int parkedMaxMs = 15 * 60000;

  bool stopped = false;
  int since = 0;
  (double, double)? centre;
  Set<String> members = <String>{};
  List<String> farMoving = const <String>[];
  int episode = 0;
  int _candSince = 0;
  int _exitSince = 0;

  void reset() {
    stopped = false;
    since = 0;
    centre = null;
    members = <String>{};
    farMoving = const <String>[];
    _candSince = 0;
    _exitSince = 0;
    episode = 0;
  }

  bool isMember(String userId) => stopped && members.contains(userId);

  GroupStopRule update(List<GroupStopRider> riders, int nowMs) {
    final known = riders.where((r) => r.userId.isNotEmpty && r.hasPosition && r.lastSeenMs > 0 && nowMs - r.lastSeenMs <= parkedMaxMs).toList();
    final fresh = known.where((r) => nowMs - r.lastSeenMs <= freshMs).toList();
    final slowFresh = fresh.where((r) => r.kmh < slowKmh).toList();
    final slowAll = known.where((r) => r.kmh < slowKmh).toList();
    final c = slowFresh.length >= 2 ? _median(slowFresh) : null;
    final inCircle = c == null ? <GroupStopRider>[] : slowAll.where((r) => haversine(c.$1, c.$2, r.lat, r.lng) <= radiusM).toList();
    final n = known.length;
    final need = math.max(2, (n * share).ceil());
    final keep = math.max(2, (n * keepShare).ceil());
    final candidate = n >= 2 && inCircle.length >= need;
    if (!stopped) {
      if (candidate) {
        if (_candSince == 0) _candSince = nowMs;
        if (nowMs - _candSince >= holdMs) {
          stopped = true;
          since = _candSince;
          episode += 1;
          _exitSince = 0;
        }
      } else {
        _candSince = 0;
      }
    } else if (inCircle.length >= keep) {
      _exitSince = 0;
    } else {
      if (_exitSince == 0) _exitSince = nowMs;
      if (nowMs - _exitSince >= exitHoldMs) {
        stopped = false;
        since = 0;
        _candSince = 0;
        _exitSince = 0;
      }
    }
    if (stopped && c != null) centre = c;
    if (!stopped) centre = null;
    members = stopped ? inCircle.map((r) => r.userId).toSet() : <String>{};
    final ctr = centre;
    farMoving = stopped && ctr != null
        ? fresh.where((r) => !members.contains(r.userId) && r.kmh >= movingKmh && haversine(ctr.$1, ctr.$2, r.lat, r.lng) > farM).map((r) => r.userId).toList()
        : const <String>[];
    return this;
  }

  static (double, double) _median(List<GroupStopRider> pts) {
    double med(List<double> v) {
      final s = [...v]..sort();
      final m = s.length ~/ 2;
      return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
    }

    return (med(pts.map((p) => p.lat).toList()), med(pts.map((p) => p.lng).toList()));
  }

  static double haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180, dLng = (lng2 - lng1) * math.pi / 180;
    final la1 = lat1 * math.pi / 180, la2 = lat2 * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
  }
}

/// Paused / resume grace / group stop: which stop-type alerts are quiet now. One shared instance for the active ride
/// ([shared]); [observeConvoy] is cheap and idempotent, so every alert decision can call it.
class RideAlertGate {
  RideAlertGate();

  static final RideAlertGate shared = RideAlertGate();
  static const int resumeGraceMs = 3 * 60000;

  final GroupStopRule rule = GroupStopRule();
  String _status = '';
  String _groupId = '';
  int resumedAt = 0;
  int pausedAt = 0;

  void reset() {
    rule.reset();
    _status = '';
    _groupId = '';
    resumedAt = 0;
    pausedAt = 0;
  }

  /// [tripStatus]: 'STARTED', 'PAUSED', ... [riders]: null keeps the last group-stop state.
  RideAlertGate observe(String tripStatus, List<GroupStopRider>? riders, int nowMs) {
    if (tripStatus != _status) {
      if (tripStatus == 'PAUSED') pausedAt = nowMs;
      if (_status == 'PAUSED' && tripStatus == 'STARTED') resumedAt = nowMs;
      _status = tripStatus;
    }
    if (riders != null) rule.update(riders, nowMs);
    return this;
  }

  /// The active ride (a new ride starts with a clean gate).
  RideAlertGate observeConvoy(ConvoyModel? c, int nowMs) {
    if (c == null) return this;
    if (c.groupId != _groupId) {
      reset();
      _groupId = c.groupId;
    }
    return observe(c.tripStatus, [
      for (final r in c.riders.values) GroupStopRider(userId: r.userId, lat: r.lat, lng: r.lng, speedKmh: r.speedKmh, lastSeenMs: r.lastSeenEpochMs),
    ], nowMs);
  }

  bool get paused => _status == 'PAUSED';
  bool inResumeGrace(int nowMs) => resumedAt > 0 && nowMs - resumedAt < resumeGraceMs;
  bool quietAll(int nowMs) => paused || inResumeGrace(nowMs);
  bool quietAbout(String userId, int nowMs) => quietAll(nowMs) || rule.isMember(userId);

  /// The riders the stop-type alerts are quiet about right now (members of a group stop).
  Set<String> quietRiders() => rule.stopped ? {...rule.members} : const <String>{};

  /// I rode on while the group stopped (outside the circle, the group is stopped).
  bool groupStoppedWithoutMe(String userId) => rule.stopped && !rule.members.contains(userId);
}
