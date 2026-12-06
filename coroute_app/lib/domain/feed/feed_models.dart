// v3.62 community feed + rider feed (owner, 6 Dec 2026; canvases CommunityFeed_* / RiderFeed_*). The shapes of
// gateway/src/feed_routes.js answers. Pure Dart. Riders are short names (the gateway's firstNameOf), never usernames.

import '../events/event_card.dart';

class FeedAuthor {
  const FeedAuthor({required this.userId, required this.name, this.avatarUrl});
  final String userId;
  final String name;
  final String? avatarUrl;
  static FeedAuthor? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw['name']?.toString() ?? '').trim();
    return FeedAuthor(userId: raw['userId']?.toString() ?? '', name: name.isEmpty ? 'Rider' : name, avatarUrl: raw['avatarUrl'] as String?);
  }
}

class FeedCrew {
  const FeedCrew({required this.crewId, required this.name, this.photoUrl, this.club = false, this.visibility = 'public'});
  final String crewId;
  final String name;
  final String? photoUrl;
  final bool club;
  final String visibility;
  static FeedCrew? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return FeedCrew(crewId: raw['crewId']?.toString() ?? '', name: raw['name']?.toString() ?? 'Community', photoUrl: raw['photoUrl'] as String?, club: raw['club'] == true, visibility: raw['visibility']?.toString() ?? 'public');
  }
}

class FeedRoute {
  const FeedRoute({required this.points, this.km, this.durationMin, this.title = ''});
  final List<(double, double)> points;
  final num? km;
  final int? durationMin;
  final String title;
  static FeedRoute? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final pts = raw['points'];
    final points = <(double, double)>[];
    if (pts is List) {
      for (final p in pts) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) points.add(((p[0] as num).toDouble(), (p[1] as num).toDouble()));
      }
    }
    return FeedRoute(points: points, km: raw['km'] is num ? raw['km'] as num : null, durationMin: (raw['durationMin'] as num?)?.toInt(), title: raw['title']?.toString() ?? '');
  }
}

/// One item of a feed: a post, or a folded line ("Posted 6 times today · 3 hidden").
class FeedPost {
  const FeedPost({
    required this.postId,
    required this.scope,
    required this.kind,
    this.text = '',
    required this.at,
    this.audience,
    this.photos = const [],
    this.likeCount = 0,
    this.commentCount = 0,
    this.liked = false,
    this.saved = false,
    this.mine = false,
    this.canDelete = false,
    this.author,
    this.crew,
    this.route,
    this.event,
    this.folded = false,
    this.foldedCount = 0,
  });

  final String postId;

  /// crew | rider
  final String scope;

  /// crew: UPDATE | PHOTOS | TRIP; rider: RIDE | PHOTOS | QUESTION
  final String kind;
  final String text;
  final DateTime at;
  final String? audience;
  final List<String> photos;
  final int likeCount;
  final int commentCount;
  final bool liked;
  final bool saved;
  final bool mine;
  final bool canDelete;
  final FeedAuthor? author;
  final FeedCrew? crew;
  final FeedRoute? route;
  final EventCard? event;
  final bool folded;
  final int foldedCount;

  bool get isCrew => scope == 'crew';
  bool get isQuestion => kind == 'QUESTION';
  bool get hasRoute => route != null && route!.points.length >= 2;
  String get who => isCrew ? (crew?.name ?? 'Community') : (author?.name ?? 'Rider');

  FeedPost copyWith({bool? liked, int? likeCount, bool? saved, int? commentCount}) => FeedPost(
        postId: postId, scope: scope, kind: kind, text: text, at: at, audience: audience, photos: photos,
        likeCount: likeCount ?? this.likeCount, commentCount: commentCount ?? this.commentCount, liked: liked ?? this.liked,
        saved: saved ?? this.saved, mine: mine, canDelete: canDelete, author: author, crew: crew, route: route, event: event,
        folded: folded, foldedCount: foldedCount,
      );

  static FeedPost? fromJson(Object? raw) {
    if (raw is! Map) return null;
    DateTime at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v is num ? v.toInt() : 0);
    if (raw['folded'] == true) {
      final crew = FeedCrew.fromJson(raw['crew']);
      return FeedPost(postId: 'fold_${crew?.crewId ?? ''}_${raw['at']}', scope: 'crew', kind: 'FOLD', at: at(raw['at']), crew: crew, folded: true, foldedCount: (raw['count'] as num?)?.toInt() ?? 0);
    }
    final id = raw['postId']?.toString() ?? '';
    if (id.isEmpty) return null;
    final photos = raw['photos'];
    return FeedPost(
      postId: id,
      scope: raw['scope'] == 'crew' ? 'crew' : 'rider',
      kind: raw['kind']?.toString() ?? 'UPDATE',
      text: raw['text']?.toString() ?? '',
      at: at(raw['at']),
      audience: raw['audience'] as String?,
      photos: photos is List ? [for (final p in photos) p.toString()] : const [],
      likeCount: (raw['likeCount'] as num?)?.toInt() ?? 0,
      commentCount: (raw['commentCount'] as num?)?.toInt() ?? 0,
      liked: raw['liked'] == true,
      saved: raw['saved'] == true,
      mine: raw['mine'] == true,
      canDelete: raw['canDelete'] == true,
      author: FeedAuthor.fromJson(raw['author']),
      crew: FeedCrew.fromJson(raw['crew']),
      route: FeedRoute.fromJson(raw['route']),
      event: EventCard.fromJson(raw['event']),
    );
  }

  static List<FeedPost> listOf(Object? res, {String key = 'items'}) {
    final list = res is Map ? res[key] : null;
    if (list is! List) return const [];
    return [for (final r in list) ?FeedPost.fromJson(r)];
  }
}

class FeedComment {
  const FeedComment({required this.commentId, required this.text, required this.at, this.author, this.mine = false, this.canDelete = false, this.hidden = false});
  final String commentId;
  final String text;
  final DateTime at;
  final FeedAuthor? author;
  final bool mine;
  final bool canDelete;
  final bool hidden;
  static FeedComment? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['commentId']?.toString() ?? '';
    if (id.isEmpty) return null;
    return FeedComment(
      commentId: id,
      text: raw['text']?.toString() ?? '',
      at: DateTime.fromMillisecondsSinceEpoch((raw['at'] as num?)?.toInt() ?? 0),
      author: FeedAuthor.fromJson(raw['author']),
      mine: raw['mine'] == true,
      canDelete: raw['canDelete'] == true,
      hidden: raw['state'] == 'HIDDEN',
    );
  }
}

/// Follow state of a public community (GET /crews/:crewId/follow).
class CommunityFollow {
  const CommunityFollow({this.canFollow = false, this.following = false, this.level, this.mutedUntil, this.followers = 0, this.member = false, this.canPost = false, this.notifiedToday = 0, this.notifiedMax = 3});
  final bool canFollow;
  final bool following;

  /// ALL | TRIPS | MUTED
  final String? level;
  final DateTime? mutedUntil;
  final int followers;
  final bool member;
  final bool canPost;
  final int notifiedToday;
  final int notifiedMax;

  static CommunityFollow fromJson(Object? raw) {
    if (raw is! Map) return const CommunityFollow();
    final mu = raw['mutedUntil'];
    return CommunityFollow(
      canFollow: raw['canFollow'] == true,
      following: raw['following'] == true,
      level: raw['level'] as String?,
      mutedUntil: mu is num && mu > 0 ? DateTime.fromMillisecondsSinceEpoch(mu.toInt()) : null,
      followers: (raw['followers'] as num?)?.toInt() ?? 0,
      member: raw['member'] == true,
      canPost: raw['canPost'] == true,
      notifiedToday: (raw['notifiedToday'] as num?)?.toInt() ?? 0,
      notifiedMax: (raw['notifiedMax'] as num?)?.toInt() ?? 3,
    );
  }
}

/// A row of "Community notices" settings (GET /me/follows/communities).
class FollowedCommunity {
  const FollowedCommunity({required this.crew, required this.level, this.mutedUntil});
  final FeedCrew crew;
  final String level;
  final DateTime? mutedUntil;
  static FollowedCommunity? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final crew = FeedCrew.fromJson(raw['crew']);
    if (crew == null) return null;
    final mu = raw['mutedUntil'];
    return FollowedCommunity(crew: crew, level: raw['level']?.toString() ?? 'TRIPS', mutedUntil: mu is num && mu > 0 ? DateTime.fromMillisecondsSinceEpoch(mu.toInt()) : null);
  }
}

class SavedRoute {
  const SavedRoute({required this.postId, required this.title, this.km, this.durationMin, this.byName = '', this.points = const []});
  final String postId;
  final String title;
  final num? km;
  final int? durationMin;
  final String byName;
  final List<(double, double)> points;
  static SavedRoute? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['postId']?.toString() ?? '';
    if (id.isEmpty) return null;
    final r = FeedRoute.fromJson(raw);
    return SavedRoute(postId: id, title: raw['title']?.toString() ?? 'Saved route', km: raw['km'] is num ? raw['km'] as num : null, durationMin: (raw['durationMin'] as num?)?.toInt(), byName: raw['byName']?.toString() ?? '', points: r?.points ?? const []);
  }
}
