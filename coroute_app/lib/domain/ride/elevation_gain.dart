import '../tracking/track_point.dart';

/// v3.62 climb on share cards: the numbers of [ElevationGain]. The gateway uses the same numbers and the same steps
/// (gateway/src/elevation.js): keep them in step, the two must give the same climb for the same track.
class ElevationRules {
  ElevationRules._();

  /// A fix whose vertical accuracy is worse than this, or not reported at all, is not used. Phones without a vertical
  /// accuracy (Android before 8, most emulators) then give no climb: no number beats a wrong one.
  static const double maxVerticalAccuracyM = 20;

  /// Fixes slower than this are not used: a parked or crawling bike climbs nothing, and the height of a parked phone
  /// wanders (one fix every 25 s, too sparse to smooth). The height before and after a stop still joins up.
  static const double minMovingKmh = 3;

  /// GPS heights outside this range are not a road in India (or anywhere a bike goes): a broken fix.
  static const double minAltM = -500;
  static const double maxAltM = 9000;

  /// Spike rule: a fix further than [spikeM] + [maxClimbMps] x seconds from the last kept height is a spike. A bike on a
  /// steep ghat climbs about 1 to 2 m/s; 4 m/s leaves room for that, and the time term lets a real height change across
  /// a tunnel or a signal gap through.
  static const double spikeM = 25;
  static const double maxClimbMps = 4;

  /// This many rejected fixes in a row that agree with each other: the kept height was the bad one (a wrong first fix),
  /// start again from them.
  static const int reanchorAfter = 3;

  /// No height for longer than this: smoothing never spans it (same as the track's signal gap, TrackRules.segmentGapMs).
  static const int gapMs = 2 * 60 * 1000;

  /// Median over the fixes within this many ms either side (at least two fixes each side), then a moving average over
  /// [averageHalfMs] either side. By time, not by count: fixes come every second while riding and every 25 s parked.
  static const int medianHalfMs = 10 * 1000;
  static const int medianMinSide = 2;
  static const int averageHalfMs = 15 * 1000;
  static const int averageMinSide = 2;

  /// Hysteresis: the smoothed height has to move this far from the last turning point before it counts as climb or
  /// descent (GPS height wanders a few metres on a flat road).
  static const double hysteresisM = 5;

  /// Fewer usable fixes than this: the climb is not known (null), never 0.
  static const int minFixes = 10;

  /// A stretch with fewer fixes than this between gaps is dropped (stray fixes).
  static const int minSegmentFixes = 3;

  /// Climbs below this are not shown (a flat city ride never says "7 m climbed"). Stored as computed.
  static const double minShownClimbM = 30;

  /// The climb to show, or 0 to leave it off (unknown, or too small to be worth saying).
  static double shown(double? climbM) => climbM != null && climbM.isFinite && climbM >= minShownClimbM ? climbM.roundToDouble() : 0;
}

/// The climb of one ride. Heights are GPS heights (above the WGS84 ellipsoid, tens of metres off sea level in India),
/// so [maxAltM] / [minAltM] are for checks only and never shown as "altitude".
class ElevationSummary {
  const ElevationSummary({required this.climbM, required this.descentM, required this.maxAltM, required this.minAltM, required this.fixes});

  /// Metres climbed (total ascent) and descended, after smoothing.
  final double climbM;
  final double descentM;
  final double maxAltM;
  final double minAltM;

  /// Usable fixes the numbers came from.
  final int fixes;
}

/// v3.62 climb on share cards: total climb and descent of a recorded track, from the GPS height each fix already
/// carries (no extra GPS work). Pure Dart, no Flutter.
///
/// 1. Only moving fixes (3 km/h or more) with a height and a vertical accuracy of at most 20 m.
/// 2. Spikes out: a height that moved faster than 4 m/s (+ 25 m) from the last kept one (re-anchors after 3 in a row).
/// 3. Cut at gaps of more than 2 minutes (tunnels, dead zones); stretches of fewer than 3 fixes are dropped.
/// 4. In each stretch: median (±10 s, at least 2 fixes a side), then moving average (±15 s, at least 2 fixes a side).
/// 5. Hysteresis of 5 m over the whole ride. Across a gap the height change counts (the rider did ride it).
class ElevationGain {
  ElevationGain._();

  static bool _usable(TrackPoint p) {
    final alt = p.altM, acc = p.altAccM;
    if (!(p.speedKmh >= ElevationRules.minMovingKmh)) return false;
    if (alt == null || !alt.isFinite || alt < ElevationRules.minAltM || alt > ElevationRules.maxAltM) return false;
    return acc != null && acc.isFinite && acc > 0 && acc <= ElevationRules.maxVerticalAccuracyM;
  }

  /// The climb of [points] (any order; best the cleaned track, never a simplified trail), or null when the track has
  /// too few fixes with a usable height.
  static ElevationSummary? of(Iterable<TrackPoint> points) {
    final fixes = [
      for (final p in points)
        if (_usable(p)) (ts: p.ts, alt: p.altM!),
    ]..sort((a, b) => a.ts.compareTo(b.ts));
    if (fixes.length < ElevationRules.minFixes) return null;

    // 2. Spikes.
    final kept = <({int ts, double alt})>[];
    final rejected = <({int ts, double alt})>[];
    bool far(({int ts, double alt}) a, ({int ts, double alt}) b) =>
        (b.alt - a.alt).abs() > ElevationRules.spikeM + ElevationRules.maxClimbMps * ((b.ts - a.ts).abs() / 1000);
    for (final f in fixes) {
      if (kept.isNotEmpty && f.ts == kept.last.ts) continue;
      if (kept.isEmpty || !far(kept.last, f)) {
        kept.add(f);
        rejected.clear();
        continue;
      }
      if (rejected.isNotEmpty && far(rejected.last, f)) rejected.clear();
      rejected.add(f);
      if (rejected.length >= ElevationRules.reanchorAfter) {
        kept.addAll(rejected);
        rejected.clear();
      }
    }

    // 3. Stretches between gaps.
    final segs = <List<({int ts, double alt})>>[];
    var cur = <({int ts, double alt})>[];
    for (final f in kept) {
      if (cur.isNotEmpty && f.ts - cur.last.ts > ElevationRules.gapMs) {
        segs.add(cur);
        cur = [];
      }
      cur.add(f);
    }
    if (cur.isNotEmpty) segs.add(cur);

    // 4. Smoothing per stretch.
    final smooth = <double>[];
    var used = 0;
    for (final seg in segs) {
      if (seg.length < ElevationRules.minSegmentFixes) continue;
      used += seg.length;
      smooth.addAll(_smooth(seg));
    }
    if (used < ElevationRules.minFixes || smooth.isEmpty) return null;

    // 5. Hysteresis.
    var climb = 0.0, descent = 0.0;
    var ref = smooth.first;
    var hi = smooth.first, lo = smooth.first;
    for (final v in smooth) {
      if (v > hi) hi = v;
      if (v < lo) lo = v;
      if (v - ref >= ElevationRules.hysteresisM) {
        climb += v - ref;
        ref = v;
      } else if (ref - v >= ElevationRules.hysteresisM) {
        descent += ref - v;
        ref = v;
      }
    }
    return ElevationSummary(climbM: climb, descentM: descent, maxAltM: hi, minAltM: lo, fixes: used);
  }

  static List<double> _smooth(List<({int ts, double alt})> seg) {
    final n = seg.length;
    final med = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      var a = i, b = i;
      while (a > 0 && (seg[i].ts - seg[a - 1].ts <= ElevationRules.medianHalfMs || i - a < ElevationRules.medianMinSide)) {
        a--;
      }
      while (b < n - 1 && (seg[b + 1].ts - seg[i].ts <= ElevationRules.medianHalfMs || b - i < ElevationRules.medianMinSide)) {
        b++;
      }
      final w = [for (var k = a; k <= b; k++) seg[k].alt]..sort();
      final m = w.length >> 1;
      med[i] = w.length.isOdd ? w[m] : (w[m - 1] + w[m]) / 2;
    }
    final out = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      var a = i, b = i;
      while (a > 0 && (seg[i].ts - seg[a - 1].ts <= ElevationRules.averageHalfMs || i - a < ElevationRules.averageMinSide)) {
        a--;
      }
      while (b < n - 1 && (seg[b + 1].ts - seg[i].ts <= ElevationRules.averageHalfMs || b - i < ElevationRules.averageMinSide)) {
        b++;
      }
      var sum = 0.0;
      for (var k = a; k <= b; k++) {
        sum += med[k];
      }
      out[i] = sum / (b - a + 1);
    }
    return out;
  }
}
