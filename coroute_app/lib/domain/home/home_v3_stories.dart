// v3.62 Home v3 (owner, 5 Dec 2026: Home = "B2 · Bold hero"; canvases docs/design/v3.62_redesign/Home_v3_B2*.dc.html,
// Home_v3_B*.dc.html for the story row and viewer, Home_v3_B1*.dc.html for the "Calm" layout). Pure Dart (no Flutter):
//  * [AppLayout]: the rider's app-wide layout choice (Bold / Calm), kept per rider on the phone;
//  * [HomeStory] / [HomeStories]: the "Pack stories" ring row: what goes in, in which order, the TalkBack words and
//    the seen state kept on the phone;
//  * [FriendRide]: one item of GET /me/friends/rides/feed (town only; anything odd is dropped);
//  * [LevelDial]: the rings of the level dial, one ring per real rule of the next level (road_cred_levels.dart).
//
// Never any speed, racing or ranking words here: stories say who, what and the town, never how fast.
import '../road_cred/road_cred_levels.dart';

/// The rider's layout for the whole app. Bold (B2 style) is the default; Calm (B1 style). Other tabs follow later.
enum AppLayout {
  bold('Bold', 'A big coloured top with your ride buttons, stories on its edge and a level dial.'),
  calm('Calm', 'A plain top, stories in their own row and labelled sections: Coming up, Your road, Go somewhere.');

  const AppLayout(this.label, this.preview);

  /// "Bold" / "Calm" (the Settings row and the sheet).
  final String label;

  /// One short line describing what the layout looks like.
  final String preview;

  /// Anything unknown or missing is Bold (the default the owner picked).
  static AppLayout parse(Object? raw) {
    for (final l in values) {
      if (l.name == raw) return l;
    }
    return AppLayout.bold;
  }
}

/// What a story ring is about. The order here is not the row order (see [HomeStories.build]).
enum StoryKind { liveRide, tripInvite, rideInvite, clubRide, crewPoll, award, friendRide, patch, starter }

/// One ring of the "Pack stories" row and one card of the story viewer.
class HomeStory {
  const HomeStory({
    required this.id,
    required this.kind,
    required this.title,
    required this.caption,
    this.detail = '',
    this.targetId = '',
    this.atMs = 0,
    this.avatarUrl,
    this.isNew = false,
  });

  /// Stable id for the seen state (`invite:<id>`, `club:<operator>:<startsAt>`, `friend:<userId>:<endedAt>`...).
  final String id;
  final StoryKind kind;

  /// The name under the ring ("Meena", "Deccan Riders", "Next patch").
  final String title;

  /// The short line under the name ("invited you", "Sun ride", "vote open", "near Srisailam").
  final String caption;

  /// The longer line of the viewer card.
  final String detail;

  /// What the tap opens (invite id, club operator id, crew id, trip id, friend user id, badge id).
  final String targetId;
  final int atMs;

  /// Friends only: `/api/avatars/...` from our gateway, never a third-party URL.
  final String? avatarUrl;

  /// A friend's ride that came in since the rider last looked ("new" tag).
  final bool isNew;

  /// Live-to-join and trip invitations: they wait on the rider (red ring, first in the row).
  bool get urgent => kind == StoryKind.liveRide || kind == StoryKind.tripInvite;

  /// Starter rings of a new rider (Find a crew, Join a ride, First patch) have no seen state.
  bool get hasSeenState => kind != StoryKind.starter;
}

/// The inputs of the story row, already read from the services (kept plain so the rules are unit tested).
class StoryTrip {
  const StoryTrip({required this.tripId, required this.name, this.hostFirstName = '', this.atMs = 0});
  final String tripId;
  final String name;
  final String hostFirstName;
  final int atMs;
}

class StoryRideInvite {
  const StoryRideInvite({required this.inviteId, required this.hostName, this.rideName = '', this.crewName = '', this.expiresAt = 0});
  final String inviteId;
  final String hostName;
  final String rideName;
  final String crewName;
  final int expiresAt;
}

class StoryClubRide {
  const StoryClubRide({required this.operatorId, required this.clubName, required this.title, this.meetName = '', this.startsAt = 0});
  final String operatorId;
  final String clubName;
  final String title;
  final String meetName;
  final int startsAt;
}

class StoryPoll {
  const StoryPoll({required this.crewId, required this.crewName, this.openPolls = 1, this.pendingVotes = 0, this.closesAt = 0});
  final String crewId;
  final String crewName;
  final int openPolls;
  final int pendingVotes;
  final int closesAt;
}

class StoryAward {
  const StoryAward({required this.id, required this.title, this.crewName = '', this.note = '', this.at = 0});
  final String id;
  final String title;
  final String crewName;
  final String note;
  final int at;
}

class StoryPatch {
  const StoryPatch({required this.badgeId, required this.title, this.progress = ''});
  final String badgeId;

  /// "Next patch: Ghat climber · Rare" (or the mystery wording).
  final String title;
  final String progress;
}

class HomeStories {
  HomeStories._();

  /// The most rings the row shows (the viewer swipes through the same list).
  static const int max = 12;

  /// Club rides, invites and polls more than 6 h in the past are dropped (as [UpcomingFeed.merge]).
  static const int pastGraceMs = 6 * 3600000;

  /// An award older than this is no longer news.
  static const int awardWindowMs = 30 * 86400000;

  static const List<String> _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// "Sun ride" for a club ride on a Sunday; "Club ride" when the time is unknown.
  static String dayRide(int atMs) => atMs <= 0 ? 'Club ride' : '${_wd[DateTime.fromMillisecondsSinceEpoch(atMs).weekday - 1]} ride';

  /// "2 h ago", "3 d ago", "just now".
  static String ago(int atMs, int nowMs) {
    final m = ((nowMs - atMs) / 60000).floor();
    if (m < 60) return m <= 1 ? 'just now' : '$m min ago';
    final h = m ~/ 60;
    if (h < 24) return '$h h ago';
    return '${h ~/ 24} d ago';
  }

  /// The row, in this order (Home_v3_B notes "KEPT FROM TODAY"):
  ///  1. live-to-join rides and trip invitations (red ring, they wait on the rider);
  ///  2. ride invites, then club rides (operator club rides and v3.62 club-hosted rides [clubRideStories]) and crew
  ///     polls by time (the Crews card's UpcomingFeed order);
  ///  3. the rider's latest award (30 days), friends' rides (newest first), then the next patch.
  /// Friends' rides come only from the feed and say the town only.
  static List<HomeStory> build({
    List<StoryTrip> liveToJoin = const [],
    List<StoryTrip> tripInvites = const [],
    List<StoryRideInvite> rideInvites = const [],
    List<StoryClubRide> clubRides = const [],
    List<HomeStory> clubRideStories = const [],
    List<StoryPoll> polls = const [],
    StoryAward? award,
    List<FriendRide> friends = const [],
    StoryPatch? patch,
    Set<String> seen = const {},
    required int nowMs,
  }) {
    final out = <HomeStory>[];
    final ids = <String>{};
    void add(HomeStory s) {
      if (ids.add(s.id)) out.add(s);
    }

    for (final t in liveToJoin) {
      add(HomeStory(
        id: 'live:${t.tripId}',
        kind: StoryKind.liveRide,
        title: t.hostFirstName.isNotEmpty ? t.hostFirstName : t.name,
        caption: 'ride started',
        detail: '${t.name} has started. Join the group.',
        targetId: t.tripId,
        atMs: t.atMs,
      ));
    }
    for (final t in tripInvites) {
      add(HomeStory(
        id: 'trip:${t.tripId}',
        kind: StoryKind.tripInvite,
        title: t.hostFirstName.isNotEmpty ? t.hostFirstName : t.name,
        caption: 'trip invite',
        detail: '${t.hostFirstName.isNotEmpty ? '${t.hostFirstName} invited you to' : 'You are invited to'} ${t.name}.',
        targetId: t.tripId,
        atMs: t.atMs,
      ));
    }

    // Ride invites first (they expire), then club rides and polls by time; past ones dropped; unknown times last.
    final timed = <HomeStory>[];
    for (final i in rideInvites) {
      if (i.expiresAt > 0 && i.expiresAt < nowMs - pastGraceMs) continue;
      final ride = i.rideName.isNotEmpty ? i.rideName : (i.crewName.isNotEmpty ? 'a ride with ${i.crewName}' : 'a ride');
      add(HomeStory(
        id: 'invite:${i.inviteId}',
        kind: StoryKind.rideInvite,
        title: i.hostName.isNotEmpty ? i.hostName : 'Ride invite',
        caption: 'invited you',
        detail: '${i.hostName.isNotEmpty ? i.hostName : 'A rider'} invited you to $ride.',
        targetId: i.inviteId,
        atMs: i.expiresAt,
      ));
    }
    for (final r in clubRides) {
      if (r.startsAt > 0 && r.startsAt < nowMs - pastGraceMs) continue;
      final id = 'club:${r.operatorId}:${r.startsAt}';
      if (ids.contains(id)) continue;
      ids.add(id);
      timed.add(HomeStory(
        id: id,
        kind: StoryKind.clubRide,
        title: r.clubName,
        caption: dayRide(r.startsAt),
        detail: [r.title, if (r.meetName.isNotEmpty) 'Meet at ${r.meetName}'].join('. '),
        targetId: r.operatorId,
        atMs: r.startsAt,
      ));
    }
    // v3.62 club-hosted rides (ClubRideWords.stories, id `clubride:<rideId>`): sorted in by time with the club rings.
    for (final s in clubRideStories) {
      if (s.kind != StoryKind.clubRide || !s.id.startsWith('clubride:')) continue;
      if (s.atMs > 0 && s.atMs < nowMs - pastGraceMs) continue;
      if (!ids.add(s.id)) continue;
      timed.add(s);
    }
    for (final p in polls) {
      if (p.openPolls <= 0) continue;
      if (p.closesAt > 0 && p.closesAt < nowMs - pastGraceMs) continue;
      final id = 'poll:${p.crewId}:${p.closesAt}';
      if (ids.contains(id)) continue;
      ids.add(id);
      timed.add(HomeStory(
        id: id,
        kind: StoryKind.crewPoll,
        title: p.crewName,
        caption: 'vote open',
        detail: '${p.openPolls == 1 ? 'A poll is open' : '${p.openPolls} polls are open'}. ${p.pendingVotes > 0 ? 'Your vote is waiting.' : 'Plan the next ride together.'}',
        targetId: p.crewId,
        atMs: p.closesAt,
      ));
    }
    timed.sort((a, b) {
      if (a.atMs == 0 && b.atMs == 0) return 0;
      if (a.atMs == 0) return 1;
      if (b.atMs == 0) return -1;
      return a.atMs.compareTo(b.atMs);
    });
    out.addAll(timed);

    final a = award;
    if (a != null && (a.at <= 0 || a.at >= nowMs - awardWindowMs)) {
      add(HomeStory(
        id: 'award:${a.id}',
        kind: StoryKind.award,
        title: a.crewName.isNotEmpty ? a.crewName : 'Your award',
        caption: a.title,
        detail: [a.title, if (a.note.isNotEmpty) a.note].join('. '),
        targetId: a.id,
        atMs: a.at,
      ));
    }

    final fr = [...friends]..sort((x, y) => y.endedAt.compareTo(x.endedAt));
    for (final f in fr) {
      final id = 'friend:${f.friendId}:${f.endedAt}';
      add(HomeStory(
        id: id,
        kind: StoryKind.friendRide,
        title: f.displayName,
        caption: 'near ${f.town}',
        detail: '${f.displayName} rode near ${f.town}${f.km != null && f.km! > 0 ? ', ${fmtThousands(f.km!)} km' : ''}. ${ago(f.endedAt, nowMs)}.',
        targetId: f.friendId,
        atMs: f.endedAt,
        avatarUrl: f.avatarUrl,
        isNew: !seen.contains(id),
      ));
    }

    final p = patch;
    if (p != null) {
      add(HomeStory(
        id: 'patch:${p.badgeId}',
        kind: StoryKind.patch,
        title: 'Next patch',
        caption: p.progress.isNotEmpty ? p.progress : 'keep riding',
        detail: [p.title, if (p.progress.isNotEmpty) p.progress].join('. '),
        targetId: p.badgeId,
      ));
    }
    return out.take(max).toList();
  }

  /// The starter rings of a rider with nothing in the row yet (Home_v3_B_Empty).
  static List<HomeStory> starters({required bool patches}) => [
        const HomeStory(id: 'starter:crew', kind: StoryKind.starter, title: 'Find a crew', caption: 'near you', detail: 'Crews and clubs near you plan rides together.', targetId: 'crew'),
        const HomeStory(id: 'starter:join', kind: StoryKind.starter, title: 'Join a ride', caption: 'with a code', detail: 'Got a code from your group? Join their ride.', targetId: 'join'),
        if (patches) const HomeStory(id: 'starter:patch', kind: StoryKind.starter, title: 'First patch', caption: '0 of 1 ride', detail: 'Finish your first ride to earn your first patch.', targetId: 'patch'),
      ];

  /// The one TalkBack line of a ring: "Meena: invited you, not opened yet".
  static String semanticsOf(HomeStory s, {required bool seen}) =>
      '${s.title}: ${s.caption}${s.hasSeenState && !seen ? ', not opened yet' : ''}';

  /// The seen ids worth keeping: those still in the row (old ones are dropped so the list never grows).
  static Set<String> prune(Set<String> seen, Iterable<HomeStory> current) {
    final live = {for (final s in current) s.id};
    return {for (final id in seen) if (live.contains(id)) id};
  }

  /// Where an unseen story sits: the first one not opened yet, else 0 (the viewer opens there from "All").
  static int firstUnseen(List<HomeStory> stories, Set<String> seen) {
    for (var i = 0; i < stories.length; i++) {
      if (stories[i].hasSeenState && !seen.contains(stories[i].id)) return i;
    }
    return 0;
  }
}

/// One friend's ride from GET /me/friends/rides/feed. Town only: no start, route, coordinates, time on the road or
/// speed is ever read, even if a newer gateway sent one.
class FriendRide {
  const FriendRide({required this.friendId, required this.displayName, required this.town, required this.endedAt, this.avatarUrl, this.km});
  final String friendId;
  final String displayName;
  final String town;
  final int endedAt;
  final String? avatarUrl;
  final int? km;

  static final RegExp _userId = RegExp(r'^usr_[a-z0-9_]{1,64}$');

  /// The items of the answer, or none: anything but `{ok: true, items: [...]}` (an error, a 404 from an older
  /// gateway, a broken body) gives an empty list, so Home shows no friend stories rather than an error.
  static List<FriendRide> parseFeed(Object? body) {
    if (body is! Map || body['ok'] != true || body['items'] is! List) return const [];
    final out = <FriendRide>[];
    for (final raw in body['items'] as List) {
      final f = fromJson(raw);
      if (f != null) out.add(f);
      if (out.length >= 20) break;
    }
    return out;
  }

  static FriendRide? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['friendId'] ?? raw['userId'] ?? '').toString();
    if (!_userId.hasMatch(id)) return null;
    final town = (raw['town'] ?? '').toString().trim();
    if (town.isEmpty || town.length > 40 || RegExp(r'\d').hasMatch(town)) return null;
    final ended = raw['endedAt'];
    if (ended is! num || ended <= 0) return null;
    var name = (raw['displayName'] ?? '').toString().trim();
    if (name.isEmpty) name = 'A friend';
    if (name.length > 20) name = name.substring(0, 20);
    final av = raw['avatarUrl']?.toString() ?? '';
    final km = raw['km'];
    return FriendRide(
      friendId: id,
      displayName: name,
      town: town,
      endedAt: ended.toInt(),
      avatarUrl: av.startsWith('/api/avatars/') ? av : null,
      km: km is num && km.isFinite && km > 0 ? km.round() : null,
    );
  }
}

/// One ring of the level dial: one real rule of the next level.
class DialRing {
  const DialRing({required this.key, required this.have, required this.need});
  final String key;
  final num have;
  final num need;

  double get fraction => need <= 0 ? 1 : (have / need).clamp(0, 1).toDouble();
  String get label => RoadLevels.needLabel(key);

  /// "6,313 of 15,000".
  String get value => '${fmtThousands(have)} of ${fmtThousands(need)}';
}

/// The level dial: verified km on the outer ring, then the other rules of the next level (most at two more rings).
class LevelDial {
  const LevelDial({required this.n, required this.name, this.nextName, this.rings = const []});
  final int n;
  final String name;

  /// Null at the top level (every ring full).
  final String? nextName;
  final List<DialRing> rings;

  bool get isTop => nextName == null;

  static const int maxRings = 3;

  /// From the level status the gateway sent (needs of the next level, already merged with the levels below).
  /// Needs already met that the next level only carries over from a lower level are left out first, so the rings show
  /// what is new; km is always the outer ring when it is a rule.
  static LevelDial from(LevelStatus s) {
    final next = s.next;
    if (next == null) return LevelDial(n: s.n, name: s.name);
    final needs = [...next.needs];
    needs.sort((a, b) {
      if (a.key == 'km') return -1;
      if (b.key == 'km') return 1;
      if (a.met != b.met) return a.met ? 1 : -1;
      return 0;
    });
    return LevelDial(
      n: s.n,
      name: s.name,
      nextName: next.name,
      rings: [for (final x in needs.take(maxRings)) DialRing(key: x.key, have: x.have, need: x.need)],
    );
  }

  /// "Level 4, Road captain. To reach Tour master: 6,313 of 15,000 verified km, 1 of 3 multi-day trips".
  String get semantics {
    if (isTop) return 'Level $n, $name. The top level';
    final parts = [for (final r in rings) '${r.value} ${r.label.toLowerCase()}'];
    return 'Level $n, $name. To reach $nextName: ${parts.join(', ')}';
  }
}
