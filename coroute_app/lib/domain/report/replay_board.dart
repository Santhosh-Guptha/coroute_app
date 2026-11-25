import '../journey/sun_times.dart';
import '../tracking/geo_math.dart';
import '../tracking/replay_math.dart';

/// v3.57.5 ride replay: what each rider was doing at a moment of the replay, the live leaderboard by
/// speed, the time-of-day phase and the event toast. Pure (no Flutter): the replay screen calls
/// [ReplayBoard.at] once per frame.
///
/// Root cause of the old "everyone: waiting" legend: a rider counted as waiting whenever a timeline
/// STOPPED entry covered the moment, before the track was looked at. A STOPPED entry that the server
/// never closed while the ride ran (the phone stopped sending, so no "moved away" fix ever arrived) is
/// closed at ride end, so it covered hours in which that rider's track shows riding. Here the track
/// decides first: moving on the track = riding, whatever the timeline says; stop entries only label a
/// standing rider.
enum RiderReplayState { notStarted, riding, stopped, noSignal, left, finished }

/// A stop window for the labels and toasts (from the timeline's STOPPED entries or the report).
class ReplayStop {
  final String userId;
  final int from;
  final int to;
  final String place;
  const ReplayStop({required this.userId, required this.from, required this.to, this.place = ''});
}

/// One rider at one moment.
class RiderNow {
  final String userId;
  final String name;
  final RiderReplayState state;

  /// Shown speed (km/h), 0 when not riding.
  final int kmh;

  /// Distance ridden up to this moment (km, rounded to 0.1).
  final double km;

  /// Position when known (null before the start, across a signal gap, after the end).
  final ReplayPoint? at;

  const RiderNow({required this.userId, required this.name, required this.state, this.kmh = 0, this.km = 0, this.at});

  /// "riding 64 km/h", "stopped", "no signal", "left the ride", "finished", "not started".
  String get label => switch (state) {
        RiderReplayState.riding => 'riding $kmh km/h',
        RiderReplayState.stopped => 'stopped',
        RiderReplayState.noSignal => 'no signal',
        RiderReplayState.left => 'left the ride',
        RiderReplayState.finished => 'finished',
        RiderReplayState.notStarted => 'not started',
      };
}

/// One leaderboard row.
class BoardRow {
  final RiderNow rider;
  final int rank; // 1-based
  final bool leader;

  /// +1 just moved up, -1 just moved down, 0 no recent move.
  final int move;
  const BoardRow({required this.rider, required this.rank, required this.leader, this.move = 0});
}

enum DayPhase { night, sunrise, day, sunset }

/// A toast shown for a stretch of the replay.
class ReplayToast {
  final int from;
  final int to;
  final String title;
  final String subtitle;

  /// 'start', 'stop', 'sunrise', 'sunset', 'left', 'nosignal', 'finish'.
  final String kind;
  const ReplayToast({required this.from, required this.to, required this.title, this.subtitle = '', required this.kind});
}

/// Per-rider cached data (cumulative distance) so a frame costs a binary search per rider.
class _RiderCache {
  final ReplayTrack track;
  final List<double> cumKm;
  _RiderCache(this.track, this.cumKm);
}

class ReplayBoard {
  /// A gap between fixes longer than this with movement in between is "no signal".
  static const noSignalGap = Duration(minutes: 2);

  /// Displacement across such a gap below this is a parked phone sending rarely: "stopped".
  static const parkedMoveM = 300.0;

  /// Below this the rider is standing.
  static const stoppedKmh = 5.0;

  /// A track ending this long before the ride's end: the rider left the ride.
  static const leftBeforeEnd = Duration(minutes: 10);

  /// How long an up / down arrow stays after a move.
  static const moveShowMs = 1800;

  final List<_RiderCache> _riders;
  final int rideStart;
  final int rideEnd;
  final Map<String, int> _prevRank = {};
  final Map<String, (int dir, int until)> _moved = {};

  ReplayBoard._(this._riders, this.rideStart, this.rideEnd);

  factory ReplayBoard(List<ReplayTrack> tracks, {int? rideStart, int? rideEnd}) {
    final caches = <_RiderCache>[];
    for (final t in tracks) {
      final cum = <double>[0];
      for (var i = 1; i < t.points.length; i++) {
        final a = t.points[i - 1], b = t.points[i];
        final d = GeoMath.haversine(a.lat, a.lng, b.lat, b.lng);
        final dt = (b.ts - a.ts) / 1000;
        // An impossible jump (teleport across a GPS glitch) is not ridden distance.
        final implied = dt > 0 ? d / dt * 3.6 : double.infinity;
        cum.add(cum.last + (b.brk || (d > 200 && implied > 250) ? 0 : d / 1000));
      }
      caches.add(_RiderCache(t, cum));
    }
    final from = rideStart ?? (tracks.isEmpty ? 0 : tracks.map((t) => t.firstTs).reduce((a, b) => a < b ? a : b));
    final to = rideEnd ?? (tracks.isEmpty ? 0 : tracks.map((t) => t.lastTs).reduce((a, b) => a > b ? a : b));
    return ReplayBoard._(caches, from, to);
  }

  /// Index of the last point at or before [ts] (points sorted).
  static int _lo(List<ReplayPoint> p, int ts) {
    var lo = 0, hi = p.length - 1;
    if (ts <= p.first.ts) return 0;
    if (ts >= p.last.ts) return p.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (p[mid].ts <= ts) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The rider at [ts].
  RiderNow riderAt(int index, int ts) {
    final c = _riders[index];
    final t = c.track;
    final p = t.points;
    if (p.isEmpty || ts < t.firstTs) return RiderNow(userId: t.userId, name: t.name, state: RiderReplayState.notStarted);
    if (ts > t.lastTs) {
      final left = rideEnd - t.lastTs > leftBeforeEnd.inMilliseconds;
      return RiderNow(userId: t.userId, name: t.name, state: left ? RiderReplayState.left : RiderReplayState.finished, km: _r1(c.cumKm.last), at: p.last);
    }
    final i = _lo(p, ts);
    final a = p[i];
    final b = i + 1 < p.length ? p[i + 1] : a;
    final span = b.ts - a.ts;
    final f = span > 0 ? ((ts - a.ts) / span).clamp(0.0, 1.0) : 0.0;
    final d = GeoMath.haversine(a.lat, a.lng, b.lat, b.lng);
    final km = _r1(c.cumKm[i] + (i + 1 < c.cumKm.length ? (c.cumKm[i + 1] - c.cumKm[i]) * f : 0));
    if (span > noSignalGap.inMilliseconds || b.brk) {
      if (d < parkedMoveM && !b.brk) {
        return RiderNow(userId: t.userId, name: t.name, state: RiderReplayState.stopped, km: km, at: a);
      }
      return RiderNow(userId: t.userId, name: t.name, state: RiderReplayState.noSignal, km: km, at: null);
    }
    final pos = ReplayPoint(ts, a.lat + (b.lat - a.lat) * f, a.lng + (b.lng - a.lng) * f, a.kmh + (b.kmh - a.kmh) * f);
    // The phone's speed, trusted only when the positions roughly agree (same rule as the gateway report).
    final implied = span > 0 ? d / (span / 1000) * 3.6 : 0.0;
    final gps = pos.kmh > 0 ? pos.kmh : implied;
    final kmh = (gps < implied * 1.5 + 15 ? gps : implied * 1.5 + 15).clamp(0.0, 200.0);
    if (kmh < stoppedKmh) return RiderNow(userId: t.userId, name: t.name, state: RiderReplayState.stopped, km: km, at: pos);
    return RiderNow(userId: t.userId, name: t.name, state: RiderReplayState.riding, kmh: kmh.round(), km: km, at: pos);
  }

  /// Everyone at [ts].
  List<RiderNow> at(int ts) => [for (var i = 0; i < _riders.length; i++) riderAt(i, ts)];

  static double _r1(double v) => (v * 10).round() / 10;

  static int _group(RiderReplayState s) => switch (s) {
        RiderReplayState.riding => 0,
        RiderReplayState.stopped => 1,
        RiderReplayState.finished => 1,
        RiderReplayState.noSignal => 2,
        RiderReplayState.notStarted => 3,
        RiderReplayState.left => 4,
      };

  /// Sorting for the leaderboard: riding riders by speed (fastest first), then standing / finished, then no
  /// signal, not started, left; ties (and every non-riding group) by distance ridden.
  static List<RiderNow> order(List<RiderNow> riders) {
    final list = List<RiderNow>.of(riders);
    list.sort((a, b) {
      final g = _group(a.state).compareTo(_group(b.state));
      if (g != 0) return g;
      if (a.state == RiderReplayState.riding && a.kmh != b.kmh) return b.kmh.compareTo(a.kmh);
      final k = b.km.compareTo(a.km);
      if (k != 0) return k;
      return a.userId.compareTo(b.userId);
    });
    return list;
  }

  /// The leaderboard at [ts]; [nowMs] (wall clock) times the up / down arrows. Call once per frame.
  List<BoardRow> board(int ts, {required int nowMs}) {
    final ordered = order(at(ts));
    final rows = <BoardRow>[];
    for (var i = 0; i < ordered.length; i++) {
      final r = ordered[i];
      final prev = _prevRank[r.userId];
      if (prev != null && prev != i) _moved[r.userId] = (i < prev ? 1 : -1, nowMs + moveShowMs);
      _prevRank[r.userId] = i;
      final m = _moved[r.userId];
      rows.add(BoardRow(rider: r, rank: i + 1, leader: i == 0 && r.state == RiderReplayState.riding, move: m != null && m.$2 > nowMs ? m.$1 : 0));
    }
    return rows;
  }

  /// Forget the arrows (after a scrub: a jump in time is not a race).
  void resetMoves() {
    _prevRank.clear();
    _moved.clear();
  }

  /// Night / sunrise / day / sunset at [ts] for a place ([lat], [lng]); ±30 min around sunrise and sunset.
  static DayPhase phaseAt(int ts, double lat, double lng) {
    final t = DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true);
    // The local calendar date at that longitude (solar), so a 03:25 IST start is that morning's sunrise.
    final local = t.add(Duration(minutes: (lng * 4).round()));
    final sun = SunTimes.forDay(DateTime.utc(local.year, local.month, local.day), lat, lng);
    final rise = sun.sunrise, set = sun.sunset;
    if (rise == null || set == null) return DayPhase.day;
    const w = Duration(minutes: 30);
    if (t.isAfter(rise.subtract(w)) && t.isBefore(rise.add(w))) return DayPhase.sunrise;
    if (t.isAfter(set.subtract(w)) && t.isBefore(set.add(w))) return DayPhase.sunset;
    if (t.isAfter(rise) && t.isBefore(set)) return DayPhase.day;
    return DayPhase.night;
  }

  /// The ride's toasts: start, each group stop (merged across riders), sunrise / sunset on the way,
  /// riders who left, signal losses, and the finish. [lat], [lng]: a point of the ride for the sun.
  List<ReplayToast> toasts({List<ReplayStop> stops = const [], double? lat, double? lng, String finishName = ''}) {
    final out = <ReplayToast>[];
    if (rideEnd <= rideStart) return out;
    out.add(ReplayToast(from: rideStart, to: rideStart + 5 * 60000, title: 'Ride started', subtitle: '${_riders.length} riders', kind: 'start'));
    // Stops: merge overlapping windows of different riders into one moment.
    final sorted = List<ReplayStop>.of(stops.where((s) => s.to > s.from))..sort((a, b) => a.from.compareTo(b.from));
    final merged = <(int, int, String, Set<String>)>[];
    for (final s in sorted) {
      if (merged.isNotEmpty && s.from <= merged.last.$2) {
        final m = merged.removeLast();
        merged.add((m.$1, s.to > m.$2 ? s.to : m.$2, m.$3.isEmpty ? s.place : m.$3, {...m.$4, s.userId}));
      } else {
        merged.add((s.from, s.to, s.place, {s.userId}));
      }
    }
    for (final m in merged) {
      final min = ((m.$2 - m.$1) / 60000).round();
      out.add(ReplayToast(
          from: m.$1, to: m.$2, title: m.$3.isEmpty ? 'Stop' : 'Stop at ${m.$3}',
          subtitle: '$min min${m.$4.length > 1 ? ' · ${m.$4.length} riders' : ''}', kind: 'stop'));
    }
    if (lat != null && lng != null) {
      final day = DateTime.fromMillisecondsSinceEpoch(rideStart, isUtc: true).add(Duration(minutes: (lng * 4).round()));
      for (final d in [0, 1]) {
        final sun = SunTimes.forDay(DateTime.utc(day.year, day.month, day.day + d), lat, lng);
        final rise = sun.sunrise?.millisecondsSinceEpoch, set = sun.sunset?.millisecondsSinceEpoch;
        if (rise != null && rise > rideStart && rise < rideEnd) {
          out.add(ReplayToast(from: rise, to: rise + 10 * 60000, title: 'Sunrise on the road', subtitle: 'First light', kind: 'sunrise'));
        }
        if (set != null && set > rideStart && set < rideEnd) {
          out.add(ReplayToast(from: set, to: set + 10 * 60000, title: 'Sunset on the road', subtitle: 'Lights on', kind: 'sunset'));
        }
      }
    }
    for (final c in _riders) {
      final t = c.track;
      if (t.points.isEmpty) continue;
      if (rideEnd - t.lastTs > leftBeforeEnd.inMilliseconds) {
        out.add(ReplayToast(from: t.lastTs, to: t.lastTs + 8 * 60000, title: '${t.name} left the ride', subtitle: '${_r1(c.cumKm.last)} km ridden', kind: 'left'));
      }
      for (var i = 1; i < t.points.length; i++) {
        final a = t.points[i - 1], b = t.points[i];
        if ((b.ts - a.ts > noSignalGap.inMilliseconds || b.brk) && GeoMath.haversine(a.lat, a.lng, b.lat, b.lng) >= parkedMoveM) {
          final min = ((b.ts - a.ts) / 60000).round();
          out.add(ReplayToast(from: a.ts, to: b.ts, title: '${t.name}: no signal', subtitle: '$min min not recorded', kind: 'nosignal'));
        }
      }
    }
    out.add(ReplayToast(from: rideEnd - 5 * 60000, to: rideEnd + 1, title: finishName.isEmpty ? 'Finish' : finishName, subtitle: 'Ride ended', kind: 'finish'));
    out.sort((a, b) => a.from.compareTo(b.from));
    return out;
  }

  /// The toast for [ts]: the latest-starting one that covers it (a sunrise during a stop wins).
  static ReplayToast? toastAt(List<ReplayToast> toasts, int ts) {
    ReplayToast? best;
    for (final t in toasts) {
      if (t.from <= ts && ts < t.to && (best == null || t.from >= best.from)) best = t;
    }
    return best;
  }

  /// Group speed strip for the scrubber: the fastest riding speed in each of [buckets] slices.
  List<int> speedStrip(int buckets) {
    if (rideEnd <= rideStart || buckets <= 0) return const [];
    final out = List<int>.filled(buckets, 0);
    final step = (rideEnd - rideStart) / buckets;
    for (var k = 0; k < buckets; k++) {
      final ts = (rideStart + step * (k + 0.5)).round();
      var top = 0;
      for (var i = 0; i < _riders.length; i++) {
        final r = riderAt(i, ts);
        if (r.state == RiderReplayState.riding && r.kmh > top) top = r.kmh;
      }
      out[k] = top;
    }
    return out;
  }
}
