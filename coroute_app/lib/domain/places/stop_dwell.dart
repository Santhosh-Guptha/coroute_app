// v3.64 stops anywhere (task #52): the rider stopped somewhere for a while, mapped place or not.
//
//   15-60 min  -> probably food (dhaba, restaurant, cafe)  -> "How was your food stop?"
//   >= 120 min -> probably a stay (hotel, homestay)        -> "How was your stay?"
//   60-120 min -> unclear                                  -> "Why did you stop here?"
// Same rule as the gateway (src/stop_intel.js classifyDwell).
//
// Pure Dart. The service (PlaceReviewService) feeds every fix, reports qualified stops to the gateway (proof for
// review points), and shows the question only when stopped or after the ride, never while riding or during an SOS.
//
// Rules:
//  * a stop starts at the first fix under [stoppedKmh]; it holds while fixes stay within [radiusM] of its anchor
//    (the anchor follows the median of the first fixes, so a walk around a dhaba does not end it);
//  * up to [outsideGrace] outside the circle (GPS drift, moving the bike) does not end it;
//  * a stop of [minMinutes] or more "qualifies"; it "ends" when the rider is outside the circle for longer than the
//    grace (the end time is the last fix inside);
//  * a stay is certain at 120 min, so its question may come while still there; food / unclear stops are asked
//    about after the rider left (they may still be eating);
//  * one question per stop, gone after [questionValidFor] unanswered.
import 'dart:math' as math;

import '../tracking/geo_math.dart';

enum StopGuess { food, stay, unclear }

/// "Why did you stop here?" answers. [wire] is the gateway value.
enum StopReason {
  food('food', 'Food'),
  stay('stay', 'Stay'),
  fuel('fuel', 'Fuel'),
  rest('break', 'Break'),
  repair('repair', 'Repair'),
  sightseeing('sightseeing', 'Sightseeing'),
  other('other', 'Other');

  const StopReason(this.wire, this.label);
  final String wire;
  final String label;

  /// Food and stays are reviewed (the others are counted as road intelligence only).
  bool get reviewable => this == StopReason.food || this == StopReason.stay;
}

/// The gateway's rule: null below 15 min.
StopGuess? classifyStopMinutes(int minutes) {
  if (minutes < 15) return null;
  if (minutes <= 60) return StopGuess.food;
  if (minutes < 120) return StopGuess.unclear;
  return StopGuess.stay;
}

class StopDwell {
  const StopDwell({required this.stopId, required this.lat, required this.lng, required this.startMs, required this.lastMs, this.ended = false});

  final String stopId;
  final double lat, lng;
  final int startMs;

  /// The last fix inside the circle.
  final int lastMs;
  final bool ended;

  int get minutes => ((lastMs - startMs) / 60000).floor();
  StopGuess? get guess => classifyStopMinutes(minutes);
  bool get askReason => guess == StopGuess.unclear;

  StopDwell copyWith({double? lat, double? lng, int? lastMs, bool? ended}) =>
      StopDwell(stopId: stopId, lat: lat ?? this.lat, lng: lng ?? this.lng, startMs: startMs, lastMs: lastMs ?? this.lastMs, ended: ended ?? this.ended);

  Map<String, Object?> toJson() => {'id': stopId, 'a': lat, 'o': lng, 's': startMs, 'l': lastMs, 'e': ended};

  static StopDwell? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], a = j['a'], o = j['o'], s = j['s'], l = j['l'];
    if (id is! String || a is! num || o is! num || s is! num || l is! num) return null;
    return StopDwell(stopId: id, lat: a.toDouble(), lng: o.toDouble(), startMs: s.toInt(), lastMs: l.toInt(), ended: j['e'] == true);
  }
}

/// What one fix changed (for the service): a stop that just qualified (report it), one that just ended (report the
/// final time; maybe ask), or a long stay that became certain while still there.
class StopUpdate {
  const StopUpdate({this.qualified, this.ended, this.stayCertain});
  final StopDwell? qualified;
  final StopDwell? ended;
  final StopDwell? stayCertain;
  bool get isEmpty => qualified == null && ended == null && stayCertain == null;
}

class StopDwellDetector {
  StopDwellDetector({math.Random? random}) : _rnd = random ?? math.Random();

  static const double radiusM = 120;
  static const double stoppedKmh = 5;
  static const Duration outsideGrace = Duration(minutes: 3);
  static const int minMinutes = 15;
  static const int stayMinutes = 120;
  static const Duration questionValidFor = Duration(hours: 3);

  final math.Random _rnd;
  StopDwell? _cur;
  int _outsideSince = 0;
  bool _qualified = false;
  bool _stayFired = false;
  final List<(double, double)> _anchorFixes = [];

  StopDwell? get current => _cur;

  String _newId(int t) {
    const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = List.generate(8, (_) => abc[_rnd.nextInt(abc.length)]).join();
    return 'st_${t.toRadixString(36)}$r';
  }

  /// One fix. [speedKmh] may be NaN (unknown: treated as stopped only when inside an open stop).
  StopUpdate onFix({required double lat, required double lng, required int tMs, required double speedKmh}) {
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) return const StopUpdate();
    final cur = _cur;
    if (cur == null) {
      if (speedKmh.isFinite && speedKmh < stoppedKmh) {
        _cur = StopDwell(stopId: _newId(tMs), lat: lat, lng: lng, startMs: tMs, lastMs: tMs);
        _anchorFixes
          ..clear()
          ..add((lat, lng));
        _qualified = false;
        _stayFired = false;
        _outsideSince = 0;
      }
      return const StopUpdate();
    }
    final d = GeoMath.haversine(lat, lng, cur.lat, cur.lng);
    if (d <= radiusM) {
      _outsideSince = 0;
      var next = cur.copyWith(lastMs: tMs);
      // The anchor settles on the median of the first fixes (the first fix may be a few metres off).
      if (_anchorFixes.length < 15) {
        _anchorFixes.add((lat, lng));
        final la = _anchorFixes.map((e) => e.$1).toList()..sort();
        final lo = _anchorFixes.map((e) => e.$2).toList()..sort();
        next = next.copyWith(lat: la[la.length ~/ 2], lng: lo[lo.length ~/ 2]);
      }
      _cur = next;
      StopDwell? q, stay;
      if (!_qualified && next.minutes >= minMinutes) {
        _qualified = true;
        q = next;
      }
      if (!_stayFired && next.minutes >= stayMinutes) {
        _stayFired = true;
        stay = next;
      }
      return StopUpdate(qualified: q, stayCertain: stay);
    }
    // Outside the circle.
    if (_outsideSince == 0) _outsideSince = tMs;
    if (tMs - _outsideSince <= outsideGrace.inMilliseconds) return const StopUpdate();
    final ended = cur.copyWith(ended: true);
    final wasQualified = _qualified;
    _cur = null;
    _qualified = false;
    // A new stop may start right here (stopped again outside the old circle).
    final again = onFix(lat: lat, lng: lng, tMs: tMs, speedKmh: speedKmh);
    return StopUpdate(ended: wasQualified ? ended : null, qualified: again.qualified);
  }

  void reset() {
    _cur = null;
    _qualified = false;
    _stayFired = false;
    _outsideSince = 0;
    _anchorFixes.clear();
  }
}

/// The last stops kept on the phone (48 h, at most 20) so a review sent later (after the ride, from the place card)
/// can say which stop proves the rider was there.
class RecentStops {
  RecentStops([List<StopDwell>? items]) : _items = [...?items];

  static const Duration keepFor = Duration(hours: 48);
  static const int maxItems = 20;
  static const double matchM = 250;
  final List<StopDwell> _items;

  List<StopDwell> get items => List.unmodifiable(_items);

  void put(StopDwell s, {required int nowMs}) {
    _items.removeWhere((x) => x.stopId == s.stopId || nowMs - x.startMs > keepFor.inMilliseconds);
    _items.insert(0, s);
    if (_items.length > maxItems) _items.removeRange(maxItems, _items.length);
  }

  /// The longest recent stop (>= 10 min) within [matchM] of a place, or null.
  StopDwell? near(double lat, double lng, {required int nowMs}) {
    StopDwell? best;
    for (final s in _items) {
      if (nowMs - s.startMs > keepFor.inMilliseconds || s.minutes < 10) continue;
      if (GeoMath.haversine(lat, lng, s.lat, s.lng) > matchM) continue;
      if (best == null || s.minutes > best.minutes) best = s;
    }
    return best;
  }

  List<Map<String, Object?>> toJson() => [for (final s in _items) s.toJson()];

  static RecentStops fromJson(Object? j, {required int nowMs}) {
    final out = RecentStops();
    if (j is List) {
      for (final e in j.reversed) {
        final s = StopDwell.fromJson(e);
        if (s != null && nowMs - s.startMs <= keepFor.inMilliseconds) out.put(s, nowMs: nowMs);
      }
    }
    return out;
  }
}
