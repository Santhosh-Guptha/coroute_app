// v3.62 "Later" on the stop review nudge (boards Rev_StopNudge, Rev_PendingReviews).
//
// Pure Dart. The nudge card keeps the existing rules: it may show only when the bike is still (under 5 km/h, the
// same limit as PlaceDwellTracker) or after the ride, and never while an SOS or a crash alarm is open. "Later" keeps
// the place in "Places waiting for your word" for 7 days, at most 3 places (the newest kept). The after-ride list
// (PendingPlaceReviews, at most 2) is separate and unchanged.
import 'dart:convert';

import 'place_dwell.dart';
import 'ride_end_reviews.dart';

/// When the stop review nudge may open.
class StopNudgeGate {
  StopNudgeGate._();

  /// Walking pace: the same limit as the dwell tracker.
  static const double stoppedKmh = PlaceDwellTracker.stoppedKmh;

  /// Only when stopped (a known speed under [stoppedKmh]) or after the ride; never during an SOS or crash alarm.
  /// An unknown speed (NaN) counts as moving.
  static bool mayShow({required double speedKmh, required bool rideEnded, required bool emergencyOpen}) {
    if (emergencyOpen) return false;
    if (rideEnded) return true;
    return speedKmh.isFinite && speedKmh >= 0 && speedKmh < stoppedKmh;
  }
}

/// The places saved with "Later": 7 days, at most 3, newest first.
class LaterPlaces {
  LaterPlaces([Iterable<PendingPlaceReview> items = const []]) : _items = [...items];

  static const int maxItems = 3;
  static const Duration keepFor = Duration(days: 7);

  final List<PendingPlaceReview> _items;

  List<PendingPlaceReview> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  int get length => _items.length;

  bool _expired(PendingPlaceReview e, int nowMs) => nowMs - e.atMs >= keepFor.inMilliseconds;

  /// Saves [p] ("Later"), saved now. A place already there moves to the front. Returns the place pushed out (the
  /// oldest, when there were already [maxItems]), or null.
  PendingPlaceReview? add(PendingPlaceReview p, {required int nowMs}) {
    _items.removeWhere((e) => e.placeId == p.placeId || _expired(e, nowMs));
    final saved = PendingPlaceReview(
      rideId: p.rideId,
      placeId: p.placeId,
      name: p.name,
      category: p.category,
      lat: p.lat,
      lng: p.lng,
      dwellMin: p.dwellMin,
      atMs: nowMs,
      expiresAtMs: nowMs + keepFor.inMilliseconds,
    );
    _items.insert(0, saved);
    if (_items.length <= maxItems) return null;
    return _items.removeLast();
  }

  /// Rated, skipped or undone: gone. True when it was there.
  bool remove(String placeId) {
    final n = _items.length;
    _items.removeWhere((e) => e.placeId == placeId);
    return n != _items.length;
  }

  /// "Skip all": every place of [rideId] (all when null) is gone. True when the list changed.
  bool skip({String? rideId}) {
    final n = _items.length;
    _items.removeWhere((e) => rideId == null || e.rideId == rideId);
    return n != _items.length;
  }

  /// Not expired, newest first.
  List<PendingPlaceReview> live({required int nowMs}) {
    _items.removeWhere((e) => _expired(e, nowMs));
    return List.unmodifiable(_items);
  }

  /// "Saved for later. 1 place is waiting for your word."
  static String savedLine(int count) => count == 1 ? 'Saved for later. 1 place is waiting for your word.' : 'Saved for later. $count places are waiting for your word.';

  String encode() => jsonEncode([for (final e in _items) e.toJson()]);

  static LaterPlaces decode(String? raw, {required int nowMs}) {
    if (raw == null || raw.isEmpty) return LaterPlaces();
    try {
      final j = jsonDecode(raw);
      if (j is! List) return LaterPlaces();
      final list = [for (final e in j) ?PendingPlaceReview.fromJson(e)]..sort((a, b) => b.atMs.compareTo(a.atMs));
      final out = LaterPlaces();
      for (final e in list.reversed) {
        if (nowMs - e.atMs < keepFor.inMilliseconds) {
          out._items.removeWhere((x) => x.placeId == e.placeId);
          out._items.insert(0, e);
        }
      }
      if (out._items.length > maxItems) out._items.removeRange(maxItems, out._items.length);
      return out;
    } catch (_) {
      return LaterPlaces();
    }
  }
}
