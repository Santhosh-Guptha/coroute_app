import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/places/place_dwell.dart';
import '../../domain/places/place_poi.dart';
import '../../domain/places/place_suggestion.dart';
import '../../domain/places/poi_category.dart';
import '../../domain/places/stop_dwell.dart';
import '../../domain/places/ride_end_reviews.dart';
import '../../domain/places/review_later.dart';
import '../../domain/places/review_v2.dart';
import '../../domain/net/offline_policy.dart';
import '../../domain/tracking/track_point.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

/// "★ 4.3 · 12 CoRoute riders" for one place.
class PlaceRatingSummary {
  const PlaceRatingSummary({required this.avg, required this.count});
  final double avg;
  final int count;

  static PlaceRatingSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final count = (j['count'] as num?)?.toInt() ?? 0;
    final avg = (j['avg'] as num?)?.toDouble();
    if (count <= 0 || avg == null || !avg.isFinite) return null;
    return PlaceRatingSummary(avg: avg.clamp(1, 5).toDouble(), count: count);
  }
}

/// One CoRoute rider review as the gateway shows it: first name only, never the account.
class PlaceReviewItem {
  const PlaceReviewItem({
    required this.reviewId,
    required this.firstName,
    required this.rating,
    this.text = '',
    this.createdAt = 0,
    this.photos = const [],
    this.photosPending = 0,
    this.status = 'PUBLISHED',
    this.dwellMin = 0,
    this.authorUsername = '',
    this.authorAvatar,
    this.helpfulCount = 0,
    this.chips = const [],
    this.votedHelpful = false,
    this.stay,
  });

  /// v3.62 reviewsV2: "12 helpful", the rider chips, and whether I already said it was helpful.
  final int helpfulCount;
  final List<String> chips;
  final bool votedHelpful;

  /// v3.62 reviewsV2 (gateway build notes, round 2): a stay review's answers, when the gateway sends them.
  final StayFields? stay;

  final String reviewId;
  final String firstName;

  /// v3.64 profiles everywhere: the writer's username + picture (empty when they are not discoverable, blocked, or
  /// an older gateway), so the review can open their profile.
  final String authorUsername;
  final String? authorAvatar;
  final int rating;
  final String text;
  final int createdAt;

  /// Approved photos: gateway paths relative to [AppConfig.apiUrl] (`/places/reviews/<id>/photo/<pid>`).
  final List<String> photos;

  /// Mine only: photos waiting for the quick check.
  final int photosPending;
  final String status;
  final int dwellMin;

  static PlaceReviewItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['reviewId']?.toString() ?? '';
    final rating = (j['rating'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || rating < 1 || rating > 5) return null;
    return PlaceReviewItem(
      reviewId: id,
      firstName: (j['firstName']?.toString() ?? '').trim().isEmpty ? 'Rider' : j['firstName'].toString().trim(),
      rating: rating,
      text: j['text']?.toString() ?? '',
      createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      photos: [
        if (j['photos'] is List)
          for (final p in j['photos'] as List)
            if (p is String && p.isNotEmpty) PlaceReviewService.relativePath(p),
      ],
      photosPending: (j['photosPending'] as num?)?.toInt() ?? 0,
      status: j['status']?.toString() ?? 'PUBLISHED',
      dwellMin: (j['dwellMin'] as num?)?.toInt() ?? 0,
      authorUsername: j['author'] is Map ? ((j['author'] as Map)['username']?.toString() ?? '') : '',
      authorAvatar: j['author'] is Map && ((j['author'] as Map)['avatarUrl']?.toString() ?? '').startsWith('/api/avatars/') ? (j['author'] as Map)['avatarUrl'].toString() : null,
      helpfulCount: (j['helpfulCount'] is num && (j['helpfulCount'] as num) > 0) ? (j['helpfulCount'] as num).toInt() : 0,
      chips: [if (j['chips'] is List) for (final c in j['chips'] as List) if (c is String && c.isNotEmpty) c],
      votedHelpful: j['votedHelpful'] == true,
      stay: StayFields.fromJson(j['stay']),
    );
  }
}

/// What GET /places/reviews?placeId= returns.
class PlaceReviewsPage {
  const PlaceReviewsPage({this.summary, this.reviews = const [], this.mine});
  final PlaceRatingSummary? summary;
  final List<PlaceReviewItem> reviews;
  final PlaceReviewItem? mine;

  static PlaceReviewsPage fromJson(Object? j) {
    if (j is! Map) return const PlaceReviewsPage();
    return PlaceReviewsPage(
      summary: PlaceRatingSummary.fromJson(j['summary']),
      reviews: [
        if (j['reviews'] is List)
          for (final r in j['reviews'] as List) ?PlaceReviewItem.fromJson(r),
      ],
      mine: PlaceReviewItem.fromJson(j['mine']),
    );
  }
}

/// CoRoute rider place reviews (3.55, Shanmuk's idea): after a rider spent a while at a
/// restaurant, a stay or any place, ask politely (once per place per day) for a quick rating that
/// helps the riders coming after; show those ratings and approved photos on the map and in the
/// place card.
///
/// * Fixes come from [attachFixes] (ConvoyService.myFixes, the ride's own GPS: no extra GPS);
///   places near me from [placesSource] (the map places cache the cockpit already has).
/// * The prompt is offered only when stopped (under 5 km/h) or after the ride, never while riding,
///   never while an SOS or crash alarm is open ([emergencyOpen]).
/// * Ratings for the map: [onViewport] fetches the per-place averages of the box on screen,
///   throttled and cached; [reviewsFor] the reviews of one place (cached for 2 minutes).
/// * Errors (offline) are silent for the background fetches; [submit] and [uploadPhoto] throw
///   [ApiException] with the gateway's friendly message.
class PlaceReviewService extends ChangeNotifier {
  PlaceReviewService(this._api, {int Function()? clock, bool loadPrefs = true, bool Function(String id)? featureOn})
      : _clock = clock ?? _wall,
        _featureOn = featureOn ?? FeatureFlagsService.on {
    if (loadPrefs) {
      unawaited(_loadAsked());
      unawaited(_loadRecent());
      unawaited(_loadLater());
      restored = _loadPending();
    } else {
      restored = Future<void>.value();
    }
  }

  /// Done once the stored after-ride questions were read (await before [takeOpenPrompt]).
  late final Future<void> restored;

  static int _wall() => DateTime.now().millisecondsSinceEpoch;
  static const String prefsKey = 'place_review_asked_v1';

  /// The after-ride questions not answered yet (survive an app restart, 7 days, at most 2).
  static const String pendingKey = 'place_review_after_ride_v1';
  static const int maxTextChars = 300;

  /// Places further than this are not looked at for a dwell (cheap box filter first).
  static const double nearbyM = 150;
  static const Duration reviewsTtl = Duration(minutes: 2);
  static const Duration summaryMinGap = Duration(seconds: 20);
  static const Duration summaryTtl = Duration(minutes: 5);
  static const Duration errorBackoff = Duration(seconds: 60);

  final ApiClient _api;
  final int Function() _clock;

  /// v3.62: admin switches (`reviewsV2`); [FeatureFlagsService.on] unless a test injects one.
  final bool Function(String id) _featureOn;
  final PlaceDwellTracker _tracker = PlaceDwellTracker();

  /// The mapped places the phone has (set by the ride map).
  List<PlacePoi> Function()? placesSource;

  /// True while an SOS or a crash alarm is open (set in main.dart from SafetyService).
  bool Function()? emergencyOpen;

  /// True while a ride is on (set in main.dart from ConvoyService).
  bool Function()? rideActive;

  StreamSubscription<TrackPoint>? _fixSub;
  PlaceReviewPrompt? _prompt;

  // ---- v3.64 stops anywhere, review points, suggestions (task #52) ----
  static const String recentStopsKey = 'place_recent_stops_v364';
  final StopDwellDetector _stops = StopDwellDetector();
  RecentStops _recent = RecentStops();

  /// A stop question waiting for a stopped moment (unmapped place; see [PlaceReviewPrompt.isStop]).
  PlaceReviewPrompt? _stopPrompt;

  /// Places CoRoute suggested in the last 24 h (stopping there asks "How was (name)?"; a review earns a bonus).
  final List<(PlaceSuggestion, int)> _suggested = [];

  String? _suggestedFor;

  /// My review points (null until loaded) and the points the last review earned.
  ReviewPoints? points;
  int lastAward = 0;

  /// 3.55 follow-up: places worth asking about after the ride (not answered in the cockpit).
  final RideEndReviews _rideEnd = RideEndReviews();

  /// The same questions kept on the phone with their ride id (restored on start).
  PendingPlaceReviews _pending = PendingPlaceReviews();

  /// The id of the ride on now (ConvoyService.activeConvoy.groupId; set in main.dart).
  String? Function()? rideIdSource;

  /// True once after a start that restored unanswered after-ride questions.
  bool _openPromptDue = false;
  bool _rideWasActive = false;
  double _lastSpeed = double.nan;
  bool _disposed = false;

  // ------------------------------------------------------------------ dwell and prompt

  /// Listens to my fixes (replaces an earlier stream).
  void attachFixes(Stream<TrackPoint> fixes) {
    _fixSub?.cancel();
    _fixSub = fixes.listen(onFix, onError: (_) {});
  }

  /// The polite question to show now ("How was Sri Sai Dhaba?"), or null.
  PlaceReviewPrompt? get prompt {
    final p = _prompt;
    if (p == null || (emergencyOpen?.call() ?? false)) return null;
    return p;
  }

  /// "Not now" (or the question was answered): gone, not asked again for this place today, and
  /// not asked again after the ride.
  void dismissPrompt() {
    final p = _prompt;
    if (p == null) return;
    _rideEnd.answered(p.placeId);
    if (_pending.remove(p.placeId)) unawaited(_savePending());
    _prompt = null;
    notifyListeners();
  }

  // ------------------------------------------------------------------ after the ride

  /// The review question for the ride summary / end screen: places where I stayed long enough
  /// during the ride and did not answer the cockpit question, longest stay first, at most 2.
  /// Empty when [enabled] is false (admin switches `placeReviews` and `reviewPrompt`, checked by
  /// the caller) or while an SOS / crash alarm is open.
  ///
  /// Also the questions kept on the phone from an earlier ride (an app restart, 7 days): with
  /// [rideId] only those of that ride (the trip report of that ride).
  List<PlaceReviewPrompt> afterRidePrompts({required bool enabled, String? rideId}) {
    if (!enabled || (emergencyOpen?.call() ?? false)) return const [];
    final now = _clock();
    // A dwell that qualified but never had a stopped moment is still in the tracker.
    final r = _tracker.pending;
    if (r != null) _noteRideEnd(r);
    final live = rideId == null || rideId == _currentRideId ? _rideEnd.pick(nowMs: now) : const <PlaceReviewPrompt>[];
    final out = <PlaceReviewPrompt>[...live];
    for (final e in _pending.live(nowMs: now, rideId: rideId)) {
      if (out.any((p) => p.placeId == e.placeId)) continue;
      out.add(e.toPrompt());
    }
    if (out.length <= RideEndReviews.maxPlaces) return out;
    return out.take(RideEndReviews.maxPlaces).toList();
  }

  /// One after-ride place was rated (or its question closed): not asked again.
  void answerAfterRide(String placeId) {
    _rideEnd.answered(placeId);
    _tracker.markAsked(placeId, _clock());
    unawaited(_saveAsked());
    if (_pending.remove(placeId)) unawaited(_savePending());
    // v3.62: the same place saved with "Later" is answered too.
    if (_later.remove(placeId)) unawaited(_saveLater());
    notifyListeners();
  }

  /// "Skip" on the after-ride question: nothing more about this ride (with [rideId] only that
  /// ride's stored questions; without, all of them).
  void skipAfterRide({String? rideId}) {
    if (rideId == null || rideId == _currentRideId) _rideEnd.skipAll();
    if (_pending.skip(rideId: rideId)) unawaited(_savePending());
    // v3.62: "Skip all" also clears that ride's "Later" places.
    if (_later.skip(rideId: rideId)) unawaited(_saveLater());
    notifyListeners();
  }

  /// The next app open after a start that restored unanswered after-ride questions: true once
  /// (not during a ride, not during an SOS), then false. The caller then shows
  /// [afterRidePrompts].
  bool takeOpenPrompt({required bool enabled}) {
    if (!_openPromptDue || !enabled) return false;
    if ((rideActive?.call() ?? false) || (emergencyOpen?.call() ?? false)) return false;
    _openPromptDue = false;
    return _pending.live(nowMs: _clock()).isNotEmpty;
  }

  String _lastRideId = '';
  String get _currentRideId {
    final id = rideIdSource?.call();
    if (id != null && id.isNotEmpty) _lastRideId = id;
    return _lastRideId;
  }

  /// One dwell for the after-ride list, kept on the phone too (with the ride id).
  void _noteRideEnd(PlaceReviewPrompt p, {String? rideId}) {
    _rideEnd.note(p);
    // Answered in the cockpit (or skipped already): the live list did not take it.
    if (!_rideEnd.has(p.placeId)) return;
    if (_pending.add(PendingPlaceReview.fromPrompt(p, rideId: rideId ?? _currentRideId), nowMs: _clock())) {
      unawaited(_savePending());
    }
  }

  void onFix(TrackPoint f) {
    if (_disposed) return;
    final now = f.ts > 0 ? f.ts : _clock();
    _lastSpeed = f.speedKmh;
    // A new ride: the after-ride list starts empty.
    final active = rideActive?.call() ?? true;
    if (active && !_rideWasActive) {
      _rideEnd.reset();
      // v3.64: places riders liked along this ride's route; stopping at one asks "How was it?" (no UI here).
      final gid = rideIdSource?.call();
      if (gid != null && gid.isNotEmpty && gid != _suggestedFor) {
        _suggestedFor = gid;
        unawaited(suggest(groupId: gid, kind: 'both'));
      }
    }
    _rideWasActive = active;
    // Riding along: no place can hold me; skip the scan (the tracker still sees the fix).
    final nearby = f.speedKmh > 25 ? const <PlacePoi>[] : _nearby(f.lat, f.lng);
    _tracker.onFix(lat: f.lat, lng: f.lng, tMs: now, nearby: nearby);
    _onStopFix(f, now);
    final pending = _tracker.pending;
    if (pending != null && active) _noteRideEnd(pending);
    _evaluate(now);
  }

  /// The ride ended: a cockpit question still open closes unanswered (the ride summary asks
  /// instead, [afterRidePrompts]).
  ///
  /// [rideId] (the ride's group id) is stored with the questions so the trip report of that ride
  /// can ask too, and the list survives an app restart.
  void onRideEnded({String? rideId}) {
    if (rideId != null && rideId.isNotEmpty) _lastRideId = rideId;
    final r = _tracker.pending;
    if (r != null) _noteRideEnd(r, rideId: rideId);
    for (final p in _rideEnd.pick(nowMs: _clock())) {
      _noteRideEnd(p, rideId: rideId);
    }
    if (_prompt == null) return;
    _prompt = null;
    notifyListeners();
  }

  void _evaluate(int now, {bool rideEnded = false}) {
    final shown = _prompt;
    if (shown != null) {
      // Never while riding: riding off without answering closes it (it counted as asked).
      if (_lastSpeed.isFinite && _lastSpeed >= PlaceDwellTracker.stoppedKmh * 3 && !rideEnded) {
        _prompt = null;
        notifyListeners();
      }
      return;
    }
    final ended = rideEnded || !(rideActive?.call() ?? true);
    var due = _tracker.due(speedKmh: _lastSpeed, rideEnded: ended, emergencyOpen: emergencyOpen?.call() ?? false, nowMs: now);
    due ??= _stopDue(now, ended);
    if (due == null) return;
    _tracker.markAsked(due.placeId, now);
    _prompt = due;
    unawaited(_saveAsked());
    notifyListeners();
  }

  List<PlacePoi> _nearby(double lat, double lng) {
    final src = placesSource;
    List<PlacePoi> all;
    try {
      all = [...?src?.call(), ..._suggestedPois()];
    } catch (_) {
      all = _suggestedPois();
    }
    if (all.isEmpty) return const [];
    const dLat = nearbyM / 111320;
    final dLng = nearbyM / (111320 * math.max(0.2, math.cos(lat * math.pi / 180)));
    return [
      for (final p in all)
        if ((p.lat - lat).abs() <= dLat && (p.lng - lng).abs() <= dLng) p,
    ];
  }

  Future<void> _loadAsked() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      final now = _clock();
      m.forEach((k, v) {
        if (k is String && v is num && now - v < PlaceDwellTracker.askAgainAfter.inMilliseconds) _tracker.markAsked(k, v.toInt());
      });
    } catch (_) {}
  }

  Future<void> _loadPending() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(pendingKey);
      final loaded = PendingPlaceReviews.decode(raw, nowMs: _clock());
      // Anything noted before the read finished stays too.
      for (final e in _pending.items) {
        loaded.add(e, nowMs: _clock());
      }
      _pending = loaded;
      _openPromptDue = !loaded.isEmpty;
      if (!_disposed && !loaded.isEmpty) notifyListeners();
    } catch (_) {}
  }

  Future<void> _savePending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_pending.isEmpty) {
        await prefs.remove(pendingKey);
      } else {
        await prefs.setString(pendingKey, _pending.encode());
      }
    } catch (_) {}
  }

  /// Restores the stored after-ride questions (tests; the constructor does it on start).
  @visibleForTesting
  Future<void> reloadPending() => _loadPending();

  Future<void> _saveAsked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final m = _tracker.asked;
      // Only place ids and times, kept 24 h; at most 200.
      final entries = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      await prefs.setString(prefsKey, jsonEncode({for (final e in entries.take(200)) e.key: e.value}));
    } catch (_) {}
  }

  // ------------------------------------------------------------------ reviews

  final Map<String, (int, PlaceReviewsPage)> _pages = {};
  final Map<String, PlaceRatingSummary> _summaries = {};

  /// The CoRoute rider rating of a place on the map, if any.
  PlaceRatingSummary? summaryFor(String placeId) => _summaries[placeId];

  /// Gateway photo paths are absolute (`/api/places/...`); [AppConfig.apiUrl] already ends in /api.
  static String relativePath(String p) => p.startsWith('/api/') ? p.substring(4) : p;

  /// Full URL of an approved photo, to load with [photoHeaders].
  String photoUrl(String path) => _api.apiUrlOf(relativePath(path));
  Map<String, String> get photoHeaders => _api.authHeaders;

  /// The reviews of one place (cached for [reviewsTtl] unless [force]).
  Future<PlaceReviewsPage> reviewsFor(String placeId, {bool force = false}) async {
    final hit = _pages[placeId];
    final now = _clock();
    if (!force && hit != null && now - hit.$1 < reviewsTtl.inMilliseconds) return hit.$2;
    final res = await _api.get('/places/reviews?placeId=${Uri.encodeQueryComponent(placeId)}');
    final page = PlaceReviewsPage.fromJson(res);
    _pages[placeId] = (now, page);
    if (_pages.length > 100) _pages.remove(_pages.keys.first);
    final s = page.summary;
    final before = _summaries[placeId];
    if (s != null) {
      _summaries[placeId] = s;
    } else {
      _summaries.remove(placeId);
    }
    if (before?.avg != s?.avg || before?.count != s?.count) notifyListeners();
    return page;
  }

  /// Sends (or replaces: one per rider and place) my review. Throws [ApiException].
  Future<PlaceReviewItem?> submit({
    required PlacePoi place,
    required int rating,
    String text = '',
    int dwellMin = 0,
    List<String> chips = const [],
    String? placeName,
    StayFields? stay,
  }) async {
    final now = _clock();
    // v3.64: the stop that proves I was there (review points), and whether CoRoute suggested this place.
    final stop = _recent.near(place.lat, place.lng, nowMs: now);
    final isStop = place.id.startsWith('cell:');
    final typed = (placeName ?? '').trim();
    final res = await _api.post('/places/reviews', {
      'placeId': place.id,
      'placeName': typed.isNotEmpty ? (typed.length > 80 ? typed.substring(0, 80) : typed) : (isStop && !place.hasName ? '' : place.displayName),
      if (stop != null) 'stopId': stop.stopId,
      if (_wasSuggested(place, now)) 'suggested': true,
      'category': place.category.name,
      'lat': place.lat,
      'lng': place.lng,
      'rating': rating.clamp(1, 5),
      'text': text.trim().length > maxTextChars ? text.trim().substring(0, maxTextChars) : text.trim(),
      'dwellMin': dwellMin,
      // 3.55 quick chips of the place's category (engagement config ids).
      if (chips.isNotEmpty) 'chips': chips,
      // v3.62 reviewsV2: the stay fields ("Where did the bikes sleep?"), only on a stay (the gateway answers 400
      // BAD_STAY for `stay` on any other category).
      if (stay != null && !stay.isEmpty && reviewsV2On && place.category == PoiCategory.stay) 'stay': stay.toJson(),
    });
    _pages.remove(place.id);
    if (_later.remove(place.id)) unawaited(_saveLater());
    if (_prompt?.placeId == place.id) _prompt = null;
    final item = res is Map ? PlaceReviewItem.fromJson(res['review']) : null;
    lastAward = 0;
    if (res is Map && res['points'] is Map) {
      final pt = res['points'] as Map;
      lastAward = (pt['points'] as num?)?.toInt() ?? 0;
      final total = (pt['total'] as num?)?.toInt();
      if (total != null) points = ReviewPoints(total: total, today: (points?.today ?? 0) + lastAward, reviews: points?.reviews ?? 0, entries: points?.entries ?? const []);
    }
    // Refresh the place's rating for the map (silently).
    if (!isStop) unawaited(reviewsFor(place.id, force: true).then((_) {}, onError: (_) {}));
    notifyListeners();
    return item;
  }

  /// Adds one photo (JPEG, PNG or WebP bytes, already downscaled) to my review. It is shown to
  /// other riders after a quick check. Throws [ApiException].
  Future<void> uploadPhoto(String reviewId, Uint8List bytes, String mime) async {
    await _api.postBytes('/places/reviews/${Uri.encodeComponent(reviewId)}/photo', bytes, mime);
  }

  // ------------------------------------------------------------------ map ratings

  ({double s, double w, double n, double e})? _fetchedBox;
  int _fetchedAt = 0;
  int _nextFetchAt = 0;
  bool _fetching = false;

  /// The map moved: fetches the ratings of the places around the box on screen when it is not
  /// covered by the last fetch (at most every [summaryMinGap], refreshed after [summaryTtl]).
  void onViewport({required double s, required double w, required double n, required double e, required double zoom}) {
    if (zoom < 12 || _fetching || _disposed) return;
    if (![s, w, n, e].every((x) => x.isFinite) || n <= s || e <= w) return;
    final now = _clock();
    if (now < _nextFetchAt) return;
    final b = _fetchedBox;
    final covered = b != null && s >= b.s && n <= b.n && w >= b.w && e <= b.e && now - _fetchedAt < summaryTtl.inMilliseconds;
    if (covered) return;
    // A bit more than the screen, at most 1.4 degrees (the gateway takes up to 1.5).
    final padLat = ((n - s) * 0.3).clamp(0.005, 0.2), padLng = ((e - w) * 0.3).clamp(0.005, 0.2);
    var bs = s - padLat, bn = n + padLat, bw = w - padLng, be = e + padLng;
    if (bn - bs > 1.4) {
      final c = (bn + bs) / 2;
      bs = c - 0.7;
      bn = c + 0.7;
    }
    if (be - bw > 1.4) {
      final c = (be + bw) / 2;
      bw = c - 0.7;
      be = c + 0.7;
    }
    _nextFetchAt = now + summaryMinGap.inMilliseconds;
    unawaited(_fetchSummaries((s: bs, w: bw, n: bn, e: be), now));
  }

  Future<void> _fetchSummaries(({double s, double w, double n, double e}) box, int now) async {
    _fetching = true;
    try {
      String f(double x) => x.toStringAsFixed(4);
      final res = await _api.get('/places/review-summary?s=${f(box.s)}&w=${f(box.w)}&n=${f(box.n)}&e=${f(box.e)}');
      if (_disposed) return;
      var changed = false;
      if (res is Map && res['places'] is List) {
        for (final p in res['places'] as List) {
          if (p is! Map) continue;
          final id = p['placeId']?.toString();
          final s = PlaceRatingSummary.fromJson(p);
          if (id == null || s == null) continue;
          final before = _summaries[id];
          if (before?.avg != s.avg || before?.count != s.count) changed = true;
          _summaries[id] = s;
        }
      }
      while (_summaries.length > 3000) {
        _summaries.remove(_summaries.keys.first);
      }
      _fetchedBox = box;
      _fetchedAt = now;
      if (changed) notifyListeners();
    } catch (_) {
      // Offline or an older gateway: try again later, quietly.
      _nextFetchAt = _clock() + errorBackoff.inMilliseconds;
    } finally {
      _fetching = false;
    }
  }

  // ------------------------------------------------------------------ v3.64 stops anywhere

  void _onStopFix(TrackPoint f, int now) {
    final up = _stops.onFix(lat: f.lat, lng: f.lng, tMs: now, speedKmh: f.speedKmh);
    if (up.isEmpty) return;
    for (final s in [up.qualified, up.stayCertain, up.ended]) {
      if (s == null) continue;
      _recent.put(s, nowMs: now);
      unawaited(_reportStop(s));
    }
    unawaited(_saveRecent());
    final stay = up.stayCertain;
    final ended = up.ended;
    if (stay != null) {
      _offerStop(stay, now);
    } else if (ended != null && ended.guess != StopGuess.stay) {
      _offerStop(ended, now);
    }
  }

  /// A question about a stop at a place the map does not know (a mapped food place / stay asks by its own name).
  void _offerStop(StopDwell s, int now) {
    final g = s.guess;
    if (g == null) return;
    final mapped = _nearby(s.lat, s.lng).any((p) =>
        (p.category == PoiCategory.food || p.category == PoiCategory.stay) && _dist(p.lat, p.lng, s.lat, s.lng) <= PlaceDwellTracker.radiusM + 40);
    if (mapped) return;
    final id = g == StopGuess.unclear ? 'cell:ask_${s.stopId}' : 'cell:${s.stopId}';
    if (_tracker.wasAskedRecently(id, now)) return;
    final p = PlaceReviewPrompt(
      place: PlacePoi(id: id, lat: s.lat, lng: s.lng, category: g == StopGuess.stay ? PoiCategory.stay : PoiCategory.food),
      dwellMin: s.minutes.clamp(1, 24 * 60).toInt(),
      atMs: now,
    );
    _stopPrompt = p;
    if (rideActive?.call() ?? false) _noteRideEnd(p);
    _evaluate(now);
  }

  PlaceReviewPrompt? _stopDue(int now, bool rideEnded) {
    final p = _stopPrompt;
    if (p == null || (emergencyOpen?.call() ?? false)) return null;
    if (now - p.atMs > StopDwellDetector.questionValidFor.inMilliseconds || _tracker.wasAskedRecently(p.placeId, now)) {
      _stopPrompt = null;
      return null;
    }
    if (!rideEnded && !(_lastSpeed.isFinite && _lastSpeed < PlaceDwellTracker.stoppedKmh)) return null;
    _stopPrompt = null;
    return p;
  }

  static double _dist(double a, double b, double c, double d) {
    const r = 6371000.0;
    final p1 = a * math.pi / 180, p2 = c * math.pi / 180;
    final dp = (c - a) * math.pi / 180, dl = (d - b) * math.pi / 180;
    final h = math.sin(dp / 2) * math.sin(dp / 2) + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(h)));
  }

  Future<void> _reportStop(StopDwell s) async {
    try {
      await _api.post('/places/stops', {
        'stopId': s.stopId,
        'lat': s.lat,
        'lng': s.lng,
        'startedAt': s.startMs,
        'endedAt': s.lastMs,
        if ((rideIdSource?.call() ?? '').isNotEmpty) 'groupId': rideIdSource!.call(),
      });
    } catch (_) {
      // Offline or an older gateway: the review is still welcome, it just earns no points.
    }
  }

  /// "Why did you stop here?" answered. True when the stop should now be reviewed (food or stay).
  Future<bool> answerStopReason(PlaceReviewPrompt p, StopReason reason) async {
    final id = p.stopId;
    _tracker.markAsked(p.placeId, _clock());
    unawaited(_saveAsked());
    if (id == null) return reason.reviewable;
    try {
      final res = await _api.post('/places/stops/${Uri.encodeComponent(id)}/reason', {'reason': reason.wire});
      if (res is Map && res['awarded'] is List) {
        final got = (res['awarded'] as List).fold<int>(0, (a, e) => a + ((e is Map ? e['points'] : 0) as num? ?? 0).toInt());
        if (got > 0) points = ReviewPoints(total: (points?.total ?? 0) + got, today: (points?.today ?? 0) + got, reviews: points?.reviews ?? 0, entries: points?.entries ?? const []);
      }
    } catch (_) {}
    notifyListeners();
    return reason.reviewable;
  }

  /// The prompt's place as the review sheet should rate it after a reason (food / stay, same stop).
  static PlacePoi placeForReason(PlaceReviewPrompt p, StopReason reason) =>
      PlacePoi(id: 'cell:${p.stopId ?? ''}', lat: p.place.lat, lng: p.place.lng, category: reason == StopReason.stay ? PoiCategory.stay : PoiCategory.food);

  Future<void> _loadRecent() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(recentStopsKey);
      if (raw == null) return;
      final loaded = RecentStops.fromJson(jsonDecode(raw), nowMs: _clock());
      for (final s in _recent.items.reversed) {
        loaded.put(s, nowMs: _clock());
      }
      _recent = loaded;
    } catch (_) {}
  }

  Future<void> _saveRecent() async {
    try {
      await (await SharedPreferences.getInstance()).setString(recentStopsKey, jsonEncode(_recent.toJson()));
    } catch (_) {}
  }

  // ------------------------------------------------------------------ v3.64 points and suggestions

  /// My review points (GET /me/review-points). Null when offline / an older gateway.
  Future<ReviewPoints?> loadPoints() async {
    try {
      final p = ReviewPoints.fromJson(await _api.get('/me/review-points'));
      if (p != null) {
        points = p;
        notifyListeners();
      }
      return p;
    } catch (_) {
      return points;
    }
  }

  /// Good food / stays other riders reviewed along a route (from -> to, or a ride's route with [groupId]).
  /// [kind]: 'auto' (by the hour), 'food', 'stay' or 'both'. Empty when offline or nothing is known.
  Future<List<PlaceSuggestion>> suggest({double? lat, double? lng, double? toLat, double? toLng, String? groupId, String kind = 'auto', SuggestFilters filters = const SuggestFilters()}) async {
    final q = <String, String>{
      // v3.62 reviewsV2 route filters (bike parking, toilets, open late, stays).
      if (reviewsV2On) ...filters.toQuery(),
      if (lat != null && lng != null) ...{'lat': lat.toStringAsFixed(5), 'lng': lng.toStringAsFixed(5)},
      if (toLat != null && toLng != null) ...{'toLat': toLat.toStringAsFixed(5), 'toLng': toLng.toStringAsFixed(5)},
      if (groupId != null && groupId.isNotEmpty) 'groupId': groupId,
      'kind': kind,
      'hour': '${DateTime.now().hour}',
    };
    try {
      final res = await _api.get('/places/suggest?${Uri(queryParameters: q).query}');
      final list = PlaceSuggestion.listFrom(res);
      final now = _clock();
      _suggested.removeWhere((e) => now - e.$2 > const Duration(hours: 24).inMilliseconds || list.any((s) => s.placeId == e.$1.placeId));
      _suggested.addAll([for (final s in list) (s, now)]);
      if (_suggested.length > 40) _suggested.removeRange(0, _suggested.length - 40);
      return list;
    } catch (_) {
      return const [];
    }
  }

  List<PlacePoi> _suggestedPois() {
    final now = _clock();
    return [
      for (final e in _suggested)
        if (now - e.$2 <= const Duration(hours: 24).inMilliseconds) e.$1.toPoi(),
    ];
  }

  /// v3.64 (round r31): places suggested for this ride in the last 24 h (the cockpit chip picks from these).
  List<PlaceSuggestion> get rideSuggestions {
    final now = _clock();
    return [for (final e in _suggested) if (now - e.$2 <= const Duration(hours: 24).inMilliseconds) e.$1];
  }

  /// When my last real stop (10 min or more, last 48 h) ended, or null.
  int? get lastStopEndMs {
    int? best;
    for (final s in _recent.items) {
      if (s.minutes < 10) continue;
      if (best == null || s.lastMs > best) best = s.lastMs;
    }
    return best;
  }

  bool _wasSuggested(PlacePoi place, int now) => _suggested.any((e) =>
      now - e.$2 <= const Duration(hours: 24).inMilliseconds && (e.$1.placeId == place.id || _dist(e.$1.lat, e.$1.lng, place.lat, place.lng) <= 150));

  // ------------------------------------------------------------------ v3.62 reviews (switch reviewsV2)

  bool get reviewsV2On => _featureOn(FeatureFlagsService.reviewsV2Flag);

  /// POST /places/reviews/:id/helpful (one per rider per review; may wait offline). True when taken or queued.
  Future<bool> markHelpful(String reviewId) async {
    if (!reviewsV2On || reviewId.isEmpty) return false;
    try {
      await _api.post('/places/reviews/${Uri.encodeComponent(reviewId)}/helpful', const {});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// DELETE /places/reviews/:id (soft delete). Returns when it was deleted (pass to [restoreReview] for the 10 s
  /// undo), or null when refused. Never queued offline.
  Future<int?> deleteReview(String reviewId) async {
    if (!reviewsV2On || reviewId.isEmpty) return null;
    // The undo window starts before the request, so the phone's 10 s never outlasts the gateway's.
    final at = _clock();
    try {
      await _api.delete('/places/reviews/${Uri.encodeComponent(reviewId)}');
      _pages.clear();
      notifyListeners();
      return at;
    } catch (_) {
      return null;
    }
  }

  /// POST /places/reviews/:id/restore, only within [ReviewUndo.window] of [deletedAtMs].
  Future<bool> restoreReview(String reviewId, {required int deletedAtMs}) async {
    if (!reviewsV2On || !ReviewUndo.canRestore(deletedAtMs: deletedAtMs, nowMs: _clock())) return false;
    try {
      await _api.post('/places/reviews/${Uri.encodeComponent(reviewId)}/restore', const {});
      _pages.clear();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// GET /me/place-reviews: my reviews with their helpful counts (empty when off, or offline with nothing saved).
  Future<List<MyPlaceReview>> myReviews() async {
    if (!reviewsV2On) return const [];
    try {
      return MyPlaceReview.listFrom(await _api.get('/me/place-reviews'));
    } catch (_) {
      return const [];
    }
  }

  /// POST /places/reviews/:id/report. The reason (and a short note) is sent with the switch `reviewsV2` on.
  /// Throws [ApiException] with the gateway's friendly message (never queued offline).
  Future<void> reportReview(String reviewId, {ReviewReportReason? reason, String note = ''}) async {
    final n = note.trim();
    await _api.post('/places/reviews/${Uri.encodeComponent(reviewId)}/report', {
      if (reviewsV2On && reason != null) 'reason': reason.wire,
      if (reviewsV2On && n.isNotEmpty) 'note': n.length > maxTextChars ? n.substring(0, maxTextChars) : n,
    });
  }

  /// True for an answer the offline layer queued (callers say "saved on your phone").
  static bool wasQueued(Object? res) => OfflinePolicy.isQueued(res);

  // ------------------------------------------------------------------ v3.62 "Later" (Places waiting for your word)

  static const String laterKey = 'place_review_later_v362';
  LaterPlaces _later = LaterPlaces();

  /// The places saved with "Later" (7 days, at most 3, newest first).
  List<PendingPlaceReview> get laterPlaces => _later.live(nowMs: _clock());

  /// v3.62 "Places waiting for your word": one list for the screens, the after-ride questions ([afterRidePrompts])
  /// first, then the "Later" places, no place twice, at most [LaterPlaces.maxItems]. Empty when [enabled] is false or
  /// while an SOS / crash alarm is open.
  List<PlaceReviewPrompt> waitingForYourWord({required bool enabled, String? rideId}) {
    if (!enabled || (emergencyOpen?.call() ?? false)) return const [];
    final out = <PlaceReviewPrompt>[...afterRidePrompts(enabled: true, rideId: rideId)];
    for (final e in laterPlaces) {
      if (rideId != null && e.rideId != rideId) continue;
      if (out.any((p) => p.placeId == e.placeId)) continue;
      out.add(e.toPrompt());
    }
    return out.length <= LaterPlaces.maxItems ? out : out.sublist(0, LaterPlaces.maxItems);
  }

  /// v3.62 wave 5: the last known speed (NaN before the first fix), read-only, so the stop nudge card can check
  /// [StopNudgeGate.mayShow] again before it draws. The gate rules above are unchanged.
  double get lastSpeedKmh => _lastSpeed;

  /// "Later" on the stop nudge: the question closes and the place waits in the list. Returns the snackbar line.
  String saveForLater(PlaceReviewPrompt p) {
    final now = _clock();
    _later.add(PendingPlaceReview.fromPrompt(p, rideId: _currentRideId), nowMs: now);
    if (_prompt?.placeId == p.placeId) _prompt = null;
    _tracker.markAsked(p.placeId, now);
    unawaited(_saveAsked());
    unawaited(_saveLater());
    notifyListeners();
    return LaterPlaces.savedLine(_later.length);
  }

  /// Undo of "Later", or the place was rated / skipped from the list.
  void removeLater(String placeId) {
    if (!_later.remove(placeId)) return;
    unawaited(_saveLater());
    notifyListeners();
  }

  Future<void> _loadLater() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(laterKey);
      final loaded = LaterPlaces.decode(raw, nowMs: _clock());
      // Anything saved before the read finished stays too (newest first).
      for (final e in _later.items.reversed) {
        loaded.add(e, nowMs: e.atMs);
      }
      _later = loaded;
      if (!_disposed && !loaded.isEmpty) notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveLater() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_later.isEmpty) {
        await prefs.remove(laterKey);
      } else {
        await prefs.setString(laterKey, _later.encode());
      }
    } catch (_) {}
  }

  @visibleForTesting
  StopDwellDetector get stops => _stops;

  @visibleForTesting
  PlaceDwellTracker get tracker => _tracker;

  @override
  void dispose() {
    _disposed = true;
    _fixSub?.cancel();
    super.dispose();
  }
}
