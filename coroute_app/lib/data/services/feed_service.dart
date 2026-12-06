import 'package:flutter/foundation.dart';

import '../../domain/events/event_card.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

// v3.62 community feed, rider feed, follows, Upcoming trips, interest and early join (owner, 6 Dec 2026): REST calls of
// gateway/src/feed_routes.js. One instance per ApiClient ([FeedService.of]) so nothing changes in main.dart. Post text,
// comments and photos never go into logs.

/// Result of a write: ok, or the words to show (with the gateway's code / field / reason when it sent them).
class FeedResult<T> {
  const FeedResult({this.value, this.error, this.code, this.field, this.reason, this.body});
  final T? value;
  final String? error;
  final String? code;
  final String? field;
  final String? reason;
  final Map<String, dynamic>? body;
  bool get ok => error == null;

  static FeedResult<T> fail<T>(Object e) {
    if (e is ApiException) {
      final words = e.isOffline ? 'No internet. Try again when you are online.' : (e.message.isNotEmpty ? e.message : FeedWords.reasonText(e.reason));
      return FeedResult<T>(error: words, code: e.code, field: e.body?['field']?.toString(), reason: e.reason, body: e.body);
    }
    return FeedResult<T>(error: 'Something went wrong. Please try again.');
  }
}

/// Early join setup of one ride (GET /crews/:crewId/rides/:rideId/early-join).
class EarlyJoinSetup {
  const EarlyJoinSetup({required this.on, this.opensAt, this.everyoneAt, this.seats = 0, this.groups = const [], this.maxSeats = 0, this.rideSeats = 0, this.taken = 0, this.phase = 'none'});
  final bool on;
  final DateTime? opensAt;
  final DateTime? everyoneAt;
  final int seats;
  final List<String> groups;
  final int maxSeats;
  final int rideSeats;
  final int taken;
  final String phase;

  static EarlyJoinSetup fromJson(Object? raw) {
    if (raw is! Map) return const EarlyJoinSetup(on: false);
    final ej = raw['earlyJoin'] is Map ? raw['earlyJoin'] as Map : const {};
    DateTime? at(Object? v) => v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    final g = ej['groups'];
    return EarlyJoinSetup(
      on: ej['on'] == true,
      opensAt: at(ej['opensAt']),
      everyoneAt: at(ej['everyoneAt']),
      seats: (ej['seats'] as num?)?.toInt() ?? 0,
      groups: g is List ? [for (final x in g) x.toString()] : const [],
      maxSeats: (raw['maxSeats'] as num?)?.toInt() ?? 0,
      rideSeats: (raw['seats'] as num?)?.toInt() ?? 0,
      taken: (raw['taken'] as num?)?.toInt() ?? 0,
      phase: raw['phase']?.toString() ?? 'none',
    );
  }
}

/// A page of a feed.
class FeedPage {
  const FeedPage({this.items = const [], this.next, this.count = 0, this.failed = false});
  final List<FeedPost> items;

  /// `before` of the next page (null = no more).
  final int? next;

  /// communities followed (community feed) or riders followed (rider feed).
  final int count;
  final bool failed;
}

class FeedService extends ChangeNotifier {
  FeedService(this._api);
  final ApiClient _api;

  static final Expando<FeedService> _byApi = Expando('feed');

  /// The shared service of this ApiClient.
  static FeedService of(ApiClient api) => _byApi[api] ??= FeedService(api);

  /// Community feed, follows, Upcoming trips (needs Communities too, like the gateway).
  static bool get communityOn => FeatureFlagsService.on('crews') && FeatureFlagsService.on(FeatureFlagsService.communityFeedFlag);

  /// Rider feed: rider posts, rider follows, comments, saved routes.
  static bool get riderOn => FeatureFlagsService.on(FeatureFlagsService.riderFeedFlag);

  static bool get anyOn => communityOn || riderOn;

  static String _e(String s) => Uri.encodeComponent(s);
  static String _q(int? before) => before == null || before <= 0 ? '' : '?before=$before';

  // ---------------------------------------------------------------- feeds
  Future<FeedPage> communityFeed({int? before}) async {
    if (!communityOn) return const FeedPage();
    try {
      final res = await _api.get('/feed/communities${_q(before)}');
      return FeedPage(items: FeedPost.listOf(res), next: (res is Map ? res['next'] as num? : null)?.toInt(), count: (res is Map ? res['communities'] as num? : null)?.toInt() ?? 0);
    } catch (_) {
      return const FeedPage(failed: true);
    }
  }

  Future<FeedPage> riderFeed({int? before}) async {
    if (!riderOn) return const FeedPage();
    try {
      final res = await _api.get('/feed/riders${_q(before)}');
      return FeedPage(items: FeedPost.listOf(res), next: (res is Map ? res['next'] as num? : null)?.toInt(), count: (res is Map ? res['following'] as num? : null)?.toInt() ?? 0);
    } catch (_) {
      return const FeedPage(failed: true);
    }
  }

  Future<FeedPage> crewPosts(String crewId, {int? before}) async {
    if (!communityOn) return const FeedPage();
    try {
      final res = await _api.get('/crews/${_e(crewId)}/posts${_q(before)}');
      return FeedPage(items: FeedPost.listOf(res), next: (res is Map ? res['next'] as num? : null)?.toInt());
    } catch (_) {
      return const FeedPage(failed: true);
    }
  }

  Future<FeedPage> riderPosts(String userId, {int? before}) async {
    if (!riderOn) return const FeedPage();
    try {
      final res = await _api.get('/riders/id/${_e(userId)}/posts${_q(before)}');
      return FeedPage(items: FeedPost.listOf(res));
    } catch (_) {
      return const FeedPage(failed: true);
    }
  }

  Future<FeedPost?> post(String postId) async {
    try {
      final res = await _api.get('/feed/posts/${_e(postId)}');
      return FeedPost.fromJson(res is Map ? res['post'] : null);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- community follow
  Future<CommunityFollow?> followOf(String crewId) async {
    if (!communityOn) return null;
    try {
      return CommunityFollow.fromJson(await _api.get('/crews/${_e(crewId)}/follow'));
    } catch (_) {
      return null;
    }
  }

  /// level: ALL | TRIPS | MUTED (null keeps the current level, TRIPS for a new follow).
  Future<FeedResult<String>> follow(String crewId, {String? level}) async {
    try {
      final res = await _api.put('/crews/${_e(crewId)}/follow', {'level': ?level});
      notifyListeners();
      return FeedResult(value: res is Map ? res['level']?.toString() : level);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> unfollow(String crewId) async {
    try {
      await _api.delete('/crews/${_e(crewId)}/follow');
      notifyListeners();
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<(List<FollowedCommunity>, int)?> followedCommunities() async {
    if (!communityOn) return null;
    try {
      final res = await _api.get('/me/follows/communities');
      if (res is! Map) return null;
      final list = res['follows'];
      final cap = res['notices'] is Map ? ((res['notices'] as Map)['dailyCap'] as num?)?.toInt() : null;
      return ([if (list is List) for (final r in list) ?FollowedCommunity.fromJson(r)], cap ?? FeedLimits.noticeCapDefault);
    } catch (_) {
      return null;
    }
  }

  Future<FeedResult<int>> setDailyCap(int cap) async {
    try {
      final res = await _api.put('/me/community-notices', {'dailyCap': cap.clamp(0, FeedLimits.noticeCapMax)});
      return FeedResult(value: (res is Map ? res['dailyCap'] as num? : null)?.toInt() ?? cap);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> reportCommunity(String crewId, String reason, {String note = '', bool unfollow = false}) async {
    try {
      await _api.post('/crews/${_e(crewId)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim(), 'unfollow': unfollow});
      if (unfollow) notifyListeners();
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  // ---------------------------------------------------------------- posting
  /// A community post by an admin / co-admin. [force] posts a near-duplicate quietly (no notice).
  /// The value is (post, notified, notifiedToday, notifiedMax).
  Future<FeedResult<(FeedPost?, bool, int, int)>> postToCommunity(String crewId, {required String kind, String text = '', List<String> photoIds = const [], bool notify = true, bool force = false, String? rideId}) async {
    try {
      final res = await _api.post('/crews/${_e(crewId)}/posts', {
        'kind': kind,
        'text': text.trim(),
        'photoIds': photoIds,
        'notify': notify,
        if (force) 'force': true,
        'rideId': ?rideId,
      });
      final m = res is Map ? res : const {};
      notifyListeners();
      return FeedResult(value: (FeedPost.fromJson(m['post']), m['notified'] == true, (m['notifiedToday'] as num?)?.toInt() ?? 0, (m['notifiedMax'] as num?)?.toInt() ?? FeedLimits.crewNotifiedPerDay));
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> deleteCommunityPost(String crewId, String postId) async {
    try {
      await _api.delete('/crews/${_e(crewId)}/posts/${_e(postId)}');
      notifyListeners();
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  /// A rider post. [route] is already prepared on the phone ([FeedRoutePrep.prepare]).
  Future<FeedResult<FeedPost?>> postAsRider({required String kind, String text = '', List<String> photoIds = const [], String audience = 'followers', List<(double, double)>? route, String routeTitle = '', int? durationMin}) async {
    try {
      final res = await _api.post('/feed/rider-posts', {
        'kind': kind,
        'text': text.trim(),
        'photoIds': photoIds,
        'audience': audience,
        if (route != null)
          'route': {
            'points': FeedRoutePrep.payload(route),
            if (routeTitle.trim().isNotEmpty) 'title': routeTitle.trim(),
            'durationMin': ?durationMin,
          },
      });
      notifyListeners();
      return FeedResult(value: FeedPost.fromJson(res is Map ? res['post'] : null));
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> deleteRiderPost(String postId) async {
    try {
      await _api.delete('/feed/rider-posts/${_e(postId)}');
      notifyListeners();
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  /// Uploads one photo (already blurred where the rider chose). Value = photoId.
  Future<FeedResult<String>> uploadPhoto(Uint8List bytes, {String mime = 'image/jpeg'}) async {
    try {
      final res = await _api.postBytes('/feed/photos', bytes, mime);
      final id = res is Map ? res['photoId']?.toString() : null;
      if (id == null || id.isEmpty) return const FeedResult(error: 'The photo did not upload. Please try again.');
      return FeedResult(value: id);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  // ---------------------------------------------------------------- likes, comments, reports, saves
  Future<FeedResult<(bool, int)>> like(String postId, bool on) async {
    try {
      final res = await _api.post('/feed/posts/${_e(postId)}/like', {'on': on});
      final m = res is Map ? res : const {};
      return FeedResult(value: (m['liked'] == true, (m['likeCount'] as num?)?.toInt() ?? 0));
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<List<FeedComment>?> comments(String postId) async {
    try {
      final res = await _api.get('/feed/posts/${_e(postId)}/comments');
      final list = res is Map ? res['comments'] : null;
      return [if (list is List) for (final r in list) ?FeedComment.fromJson(r)];
    } catch (_) {
      return null;
    }
  }

  Future<FeedResult<FeedComment?>> addComment(String postId, String text) async {
    try {
      final res = await _api.post('/feed/posts/${_e(postId)}/comments', {'text': text.trim()});
      return FeedResult(value: FeedComment.fromJson(res is Map ? res['comment'] : null));
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> deleteComment(String postId, String commentId) async {
    try {
      await _api.delete('/feed/posts/${_e(postId)}/comments/${_e(commentId)}');
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> reportComment(String postId, String commentId, String reason) async {
    try {
      await _api.post('/feed/posts/${_e(postId)}/comments/${_e(commentId)}/report', {'reason': reason});
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<void>> reportPost(String postId, String reason, {String note = ''}) async {
    try {
      await _api.post('/feed/posts/${_e(postId)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()});
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<FeedResult<bool>> saveRoute(String postId, bool on) async {
    try {
      if (on) {
        await _api.post('/feed/posts/${_e(postId)}/save', const {});
      } else {
        await _api.delete('/feed/posts/${_e(postId)}/save');
      }
      notifyListeners();
      return FeedResult(value: on);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<List<SavedRoute>?> savedRoutes() async {
    if (!riderOn) return const [];
    try {
      final res = await _api.get('/me/saved-routes');
      final list = res is Map ? res['routes'] : null;
      return [if (list is List) for (final r in list) ?SavedRoute.fromJson(r)];
    } catch (_) {
      return null;
    }
  }

  /// The full (trimmed) route of a post, for "Ride this route".
  Future<FeedRoute?> routeOf(String postId) async {
    try {
      final res = await _api.get('/feed/posts/${_e(postId)}/route');
      return FeedRoute.fromJson(res is Map ? res['route'] : null);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- rider follow
  /// (self, following, followers) or null.
  Future<(bool, bool, int)?> riderFollowOf(String userId) async {
    if (!riderOn) return null;
    try {
      final res = await _api.get('/riders/id/${_e(userId)}/follow');
      if (res is! Map) return null;
      return (res['self'] == true, res['following'] == true, (res['followers'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return null;
    }
  }

  Future<FeedResult<bool>> followRider(String userId, bool on) async {
    try {
      if (on) {
        await _api.put('/riders/id/${_e(userId)}/follow', const {});
      } else {
        await _api.delete('/riders/id/${_e(userId)}/follow');
      }
      notifyListeners();
      return FeedResult(value: on);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  // ---------------------------------------------------------------- events
  List<EventCard> _events = const [];
  DateTime? _eventsAt;
  String _eventsQuery = '';
  List<EventCard> get events => _events;

  /// GET /api/events with the filter. Cached 60 s per query; keeps the last answer on failure (null = never loaded).
  Future<List<EventCard>?> loadEvents(EventFilter filter, {double? lat, double? lng, bool force = false}) async {
    if (!communityOn) return const [];
    final q = filter.query(lat: lat, lng: lng);
    final now = DateTime.now();
    if (!force && q == _eventsQuery && _eventsAt != null && now.difference(_eventsAt!) < const Duration(seconds: 60)) return _events;
    try {
      final res = await _api.get('/events$q');
      _events = EventCard.listOf(res);
      _eventsQuery = q;
      _eventsAt = now;
      notifyListeners();
      return _events;
    } catch (_) {
      return _eventsAt == null ? null : _events;
    }
  }

  /// Interested on / off. Value = (interested, interestedCount).
  Future<FeedResult<(bool, int)>> setInterest(EventCard card, bool on) async {
    try {
      final res = await _api.post('/events/${_e(card.crewId)}/${_e(card.rideId)}/interest', {'on': on});
      final m = res is Map ? res : const {};
      final value = (m['interested'] == true, (m['interestedCount'] as num?)?.toInt() ?? card.interestedCount);
      _events = [for (final c in _events) c.eventId == card.eventId ? c.copyWith(myInterest: value.$1, interestedCount: value.$2) : c];
      notifyListeners();
      return FeedResult(value: value);
    } catch (e) {
      return FeedResult.fail(e);
    }
  }

  Future<EarlyJoinSetup?> earlyJoinOf(String crewId, String rideId) async {
    try {
      return EarlyJoinSetup.fromJson(await _api.get('/crews/${_e(crewId)}/rides/${_e(rideId)}/early-join'));
    } catch (_) {
      return null;
    }
  }

  Future<FeedResult<void>> setEarlyJoin(String crewId, String rideId, {required bool on, DateTime? opensAt, DateTime? everyoneAt, int seats = 0, Set<String> groups = const {}, bool notify = true}) async {
    try {
      await _api.put('/crews/${_e(crewId)}/rides/${_e(rideId)}/early-join', on
          ? {'on': true, 'opensAt': opensAt?.millisecondsSinceEpoch, 'everyoneAt': everyoneAt?.millisecondsSinceEpoch, 'seats': seats, 'groups': groups.toList(), 'notify': notify}
          : {'on': false});
      _eventsAt = null;
      return const FeedResult();
    } catch (e) {
      return FeedResult.fail(e);
    }
  }
}
