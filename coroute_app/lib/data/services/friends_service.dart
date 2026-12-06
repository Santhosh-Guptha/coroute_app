import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/media/avatar_crop.dart';
import '../../domain/road_cred/riding_privacy.dart' show FriendItem, ProfileShare;
import '../../domain/notify/notice_dedupe.dart';
import '../../domain/social/friends_models.dart';
import '../../domain/social/people_models.dart';
import '../../domain/social/person_ref.dart';
import '../../domain/social/username_rules.dart';
import '../../domain/diag/diag_log.dart'; // 3.55 diagnostics log (no personal data)
import 'alarm_notifier.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';
import 'realtime_service.dart';
import '../../domain/net/resume_throttle.dart';
import '../../domain/net/offline_policy.dart' show OfflinePolicy;

export '../../domain/social/friends_models.dart';
export '../../domain/social/people_models.dart';

/// Ride totals shown on a profile (GET /me/stats, friends' profiles).
@immutable
class RideTotals {
  final int trips;
  final double totalKm;
  final double ridingHours;
  final double longestTripKm;
  final int largestGroup;
  final int memberSince;
  const RideTotals({
    this.trips = 0,
    this.totalKm = 0,
    this.ridingHours = 0,
    this.longestTripKm = 0,
    this.largestGroup = 0,
    this.memberSince = 0,
  });

  static double _d(Object? v) => v is num ? v.toDouble() : 0;
  static int _i(Object? v) => v is num ? v.toInt() : 0;

  factory RideTotals.fromJson(Object? raw) {
    if (raw is! Map) return const RideTotals();
    return RideTotals(
      trips: _i(raw['trips']),
      totalKm: _d(raw['totalKm']),
      ridingHours: _d(raw['ridingHours']),
      longestTripKm: _d(raw['longestTripKm']),
      largestGroup: _i(raw['largestGroup']),
      memberSince: _i(raw['memberSince']),
    );
  }
}

/// The signed-in rider's public identity and settings (GET /me/profile).
@immutable
class MyProfile {
  final String username;
  final String name;
  final String? avatarUrl;

  /// 3.56 "Adjust picture": the gateway keeps the original, so the crop can be changed later.
  final bool avatarAdjustable;

  /// How the kept original is cropped now (null when there is none).
  final AvatarCrop? avatarCrop;

  /// Changes when another original is stored (the cached copy on this phone is then dropped).
  final String? avatarOriginalTag;

  /// v3.58 profile cover photo: `/api/covers/<id>` or null; [coverAdjustable] when its original is kept.
  final String? coverUrl;
  final bool coverAdjustable;
  final bool publicLeaderboard;

  /// "Let riders find me": found by username prefix and suggested to riders I rode with (default on).
  final bool discoverable;

  /// v3.64: trips and km on my public profile for every rider (friends always see them). v3.62 "Who sees what": the
  /// totals are always public; only older screens read this.
  final bool publicStats;

  /// v3.62 profile city (a town name) and bio (160 characters at most); '' when not set.
  final String city;
  final String bio;

  /// v3.62 "Who sees what": what friends see and whether the bio is shown to everyone.
  final ProfileShare share;
  final bool adultConfirmed;
  final bool friendsChannelOn;
  final bool nearbyDisabled;
  final int usernameChangedAt;
  final int memberSince;
  final String? inviteCode;
  final String? inviteLink;
  final String? shareText;
  const MyProfile({
    required this.username,
    this.name = '',
    this.avatarUrl,
    this.avatarAdjustable = false,
    this.avatarCrop,
    this.avatarOriginalTag,
    this.coverUrl,
    this.coverAdjustable = false,
    this.publicLeaderboard = true,
    this.discoverable = true,
    this.publicStats = true,
    this.city = '',
    this.bio = '',
    this.share = ProfileShare.defaults,
    this.adultConfirmed = false,
    this.friendsChannelOn = false,
    this.nearbyDisabled = false,
    this.usernameChangedAt = 0,
    this.memberSince = 0,
    this.inviteCode,
    this.inviteLink,
    this.shareText,
  });

  factory MyProfile.fromJson(Map raw) => MyProfile(
        username: raw['username']?.toString() ?? '',
        name: raw['name']?.toString() ?? '',
        avatarUrl: _url(raw['avatarUrl']),
        avatarAdjustable: raw['avatarAdjustable'] == true,
        avatarCrop: AvatarCrop.fromJson(raw['avatarCrop']),
        avatarOriginalTag: raw['avatarOriginalTag']?.toString(),
        coverUrl: coverPathOf(raw['coverUrl']),
        coverAdjustable: raw['coverAdjustable'] == true,
        publicLeaderboard: raw['publicLeaderboard'] != false,
        discoverable: raw['discoverable'] != false,
        publicStats: raw['publicStats'] != false,
        city: raw['city'] is String ? raw['city'] as String : '',
        bio: raw['bio'] is String ? raw['bio'] as String : '',
        share: ProfileShare.fromJson(raw['friendsSee'], raw['bioPublic']),
        adultConfirmed: raw['adultConfirmed'] == true,
        friendsChannelOn: raw['friendsChannelOn'] == true,
        nearbyDisabled: raw['nearbyDisabled'] == true,
        usernameChangedAt: raw['usernameChangedAt'] is num ? (raw['usernameChangedAt'] as num).toInt() : 0,
        memberSince: raw['memberSince'] is num ? (raw['memberSince'] as num).toInt() : 0,
        inviteCode: raw['inviteCode']?.toString(),
        inviteLink: raw['inviteLink']?.toString(),
        shareText: raw['shareText']?.toString(),
      );

  /// When a new username may be chosen (null = now).
  DateTime? get nextUsernameChange => UsernameRules.nextChangeAt(usernameChangedAt);

  /// v3.62: the same profile with new switches (shown at once while they save).
  MyProfile withShare(ProfileShare next) => MyProfile(
        username: username,
        name: name,
        avatarUrl: avatarUrl,
        avatarAdjustable: avatarAdjustable,
        avatarCrop: avatarCrop,
        avatarOriginalTag: avatarOriginalTag,
        coverUrl: coverUrl,
        coverAdjustable: coverAdjustable,
        publicLeaderboard: publicLeaderboard,
        discoverable: discoverable,
        publicStats: publicStats,
        city: city,
        bio: bio,
        share: next,
        adultConfirmed: adultConfirmed,
        friendsChannelOn: friendsChannelOn,
        nearbyDisabled: nearbyDisabled,
        usernameChangedAt: usernameChangedAt,
        memberSince: memberSince,
        inviteCode: inviteCode,
        inviteLink: inviteLink,
        shareText: shareText,
      );
}

/// v3.62 one ride another rider shows to friends (name, km, date: never a place, a track or a speed).
@immutable
class ProfileRide {
  const ProfileRide({required this.name, required this.km, required this.endedAt});
  final String name;
  final double km;
  final int endedAt;

  static ProfileRide? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return ProfileRide(
      name: raw['name'] is String ? raw['name'] as String : '',
      km: raw['km'] is num ? (raw['km'] as num).toDouble() : 0,
      endedAt: raw['endedAt'] is num ? (raw['endedAt'] as num).toInt() : 0,
    );
  }
}

/// v3.62 km in one month ("2026-11") for the friends' ride stats chart.
@immutable
class MonthKm {
  const MonthKm(this.month, this.km);
  final String month;
  final double km;
}

String? _url(Object? v) => avatarPathOf(v);

/// Another rider's profile as the gateway allows me to see it.
@immutable
class RiderProfile {
  final String username;
  final String? avatarUrl;

  /// SELF, FRIENDS, PENDING_OUT, PENDING_IN, BLOCKED or NONE.
  final String relation;
  final String? displayName;
  final int? trips;
  final double? totalKm;
  final double? ridingHours;
  final int? score;
  final String? level;

  /// v3.64 profiles everywhere: cover photo, member since ("Nov 2025"), crews in common, mutual friends and the
  /// actions the gateway allows. Older gateways send none of these (empty / null).
  final String? coverUrl;
  final String memberSince;
  final int crewsInCommonCount;
  final List<String> crewsInCommon;
  final int mutualFriends;
  final List<String> actions;
  final bool publicStats;

  /// v3.62 "Who sees what": city (public), bio (null when not shown), which friends items this viewer gets (null from
  /// an older gateway) and the friends items themselves (null when not sent).
  final String city;
  final String? bio;
  final Map<String, bool>? visible;
  final double? longestTripKm;
  final double? avgTripKm;
  final List<MonthKm>? monthly;
  final List<ProfileRide>? rides;
  final ProfileRide? lastRide;
  final List<({String model, int cc})>? garage;
  final List<({String crewId, String name})>? clubs;
  const RiderProfile({
    required this.username,
    this.avatarUrl,
    this.relation = 'NONE',
    this.displayName,
    this.trips,
    this.totalKm,
    this.ridingHours,
    this.score,
    this.level,
    this.coverUrl,
    this.memberSince = '',
    this.crewsInCommonCount = 0,
    this.crewsInCommon = const [],
    this.mutualFriends = 0,
    this.actions = const [],
    this.publicStats = true,
    this.city = '',
    this.bio,
    this.visible,
    this.longestTripKm,
    this.avgTripKm,
    this.monthly,
    this.rides,
    this.lastRide,
    this.garage,
    this.clubs,
  });
  factory RiderProfile.fromJson(Map raw) {
    final s = raw['stats'] is Map ? raw['stats'] as Map : null;
    final vis = raw['visible'] is Map ? raw['visible'] as Map : null;
    double? d(Object? v) => v is num ? v.toDouble() : null;
    return RiderProfile(
      username: raw['username']?.toString() ?? '',
      avatarUrl: _url(raw['avatarUrl']),
      relation: raw['relation']?.toString() ?? 'NONE',
      displayName: raw['displayName']?.toString(),
      trips: s?['trips'] is num ? (s!['trips'] as num).toInt() : null,
      totalKm: s?['totalKm'] is num ? (s!['totalKm'] as num).toDouble() : null,
      ridingHours: s?['ridingHours'] is num ? (s!['ridingHours'] as num).toDouble() : null,
      score: s?['score'] is num ? (s!['score'] as num).round() : null,
      level: s?['level']?.toString(),
      coverUrl: coverImageOf(raw['coverUrl']),
      memberSince: raw['memberSince']?.toString() ?? '',
      crewsInCommonCount: raw['crewsInCommon'] is Map && (raw['crewsInCommon'] as Map)['count'] is num ? ((raw['crewsInCommon'] as Map)['count'] as num).toInt() : 0,
      crewsInCommon: raw['crewsInCommon'] is Map && (raw['crewsInCommon'] as Map)['crews'] is List
          ? [for (final c in (raw['crewsInCommon'] as Map)['crews'] as List) if (c is Map && (c['name']?.toString() ?? '').isNotEmpty) c['name'].toString()]
          : const [],
      mutualFriends: raw['mutualFriends'] is num ? (raw['mutualFriends'] as num).toInt() : 0,
      actions: profileActionsOf(raw['actions']),
      publicStats: raw['publicStats'] != false,
      city: raw['city'] is String ? raw['city'] as String : '',
      bio: raw['bio'] is String && (raw['bio'] as String).isNotEmpty ? raw['bio'] as String : null,
      visible: vis == null ? null : {for (final e in vis.entries) '${e.key}': e.value == true},
      longestTripKm: d(s?['longestTripKm']),
      avgTripKm: d(s?['avgTripKm']),
      monthly: s?['monthly'] is List
          ? [for (final m in s!['monthly'] as List) if (m is Map && m['month'] is String) MonthKm(m['month'] as String, d(m['km']) ?? 0)]
          : null,
      rides: raw['rides'] is List ? [for (final r in raw['rides'] as List) ?ProfileRide.fromJson(r)] : null,
      lastRide: ProfileRide.fromJson(raw['lastRide']),
      garage: raw['garage'] is List
          ? [for (final g in raw['garage'] as List) if (g is Map && g['model'] is String) (model: g['model'] as String, cc: g['cc'] is num ? (g['cc'] as num).toInt() : 0)]
          : null,
      clubs: raw['clubs'] is List
          ? [for (final c in raw['clubs'] as List) if (c is Map && c['name'] is String) (crewId: '${c['crewId'] ?? ''}', name: c['name'] as String)]
          : null,
    );
  }

  /// v3.62 "Who sees what": is [item] shown to me? An older gateway sends no `visible`: the data decides.
  bool shows(FriendItem item, {bool hasData = false}) => relation == 'SELF' || (visible == null ? hasData : visible![item.wire] == true);
  bool get hasStats => trips != null;

  /// Riding hours and score are friends-only (non-friends may see trips and km).
  /// v3.62 QA6: the gateway leaves out hours / longest ride when its stored trips are only part of the rider's rides,
  /// so the average alone also counts.
  bool get hasFriendStats => ridingHours != null || avgTripKm != null || longestTripKm != null;
}

/// 3.55 profile, usernames, friends and profile pictures (docs/features_355/usernames_friends_profiles.md).
///
/// Sources: GET /me/profile, /me/stats, /me/score (scoring module; absent until enough rides),
/// /friends; socket pushes FRIEND_REQUEST / FRIEND_ACCEPTED refresh the list (and the badge on
/// the Profile tab). Admin switches `friends` and `profilePhotos`.
class FriendsService extends ChangeNotifier {
  FriendsService(this._api, {RealtimeService? realtime, bool autoStart = true}) : _rt = realtime {
    if (autoStart) start();
  }

  static const String friendsFlag = 'friends';
  static const String photosFlag = 'profilePhotos';
  static const String _pendingInviteKey = 'coroute_pending_friend_invite';

  final ApiClient _api;
  final RealtimeService? _rt;
  StreamSubscription<Map<String, dynamic>>? _sub;
  AppLifecycleListener? _lifecycle;
  final ResumeThrottle _resumeGate = ResumeThrottle(); // v3.62 QA
  bool _started = false;
  bool _disposed = false;
  bool _hadToken = false;

  MyProfile? _profile;
  RideTotals _stats = const RideTotals();
  Map<String, dynamic>? _score;
  List<FriendEntry> _friends = const [];
  List<FriendRequestEntry> _incoming = const [];
  List<FriendRequestEntry> _outgoing = const [];
  List<String> _blocked = const [];
  bool _loading = false;
  bool _listsLoaded = false;
  List<PersonCard> _suggestions = const [];
  String? _lastNotice;
  final Map<String, Map<String, ({String username, String? avatarUrl})>> _groupNames = {};

  MyProfile? get profile => _profile;
  RideTotals get stats => _stats;

  /// v3.62 Home "Your miles": [stats] came from the server since sign-in (false while loading, offline, signed out).
  bool get statsLoaded => _statsLoaded;
  bool _statsLoaded = false;

  /// GET /me/score body ({score, level, components, ridesCounted, updatedAt}) or null while absent.
  Map<String, dynamic>? get score => _score;
  int? get scoreValue => _score?['score'] is num ? (_score!['score'] as num).round() : null;
  String? get scoreLevel => _score?['level']?.toString();
  List<FriendEntry> get friends => _friends;
  List<FriendRequestEntry> get incoming => _incoming;
  List<FriendRequestEntry> get outgoing => _outgoing;
  List<String> get blocked => _blocked;
  bool get loading => _loading;

  /// GET /friends answered at least once since sign-in (search chips then follow the lists).
  bool get listsLoaded => _listsLoaded;

  /// "People you rode with" (GET /friends/suggestions), friends and requests filtered out live.
  List<PersonCard> get suggestions => [
        for (final p in _suggestions)
          if (relationOf(p.username, p.relation) case final r when r != PeopleRelation.friends && r != PeopleRelation.pendingIn) p.withRelation(r),
      ];

  /// The chip state for [username] now (search rows, suggestions, profiles).
  String relationOf(String username, String serverRelation) => liveRelation(
        username,
        serverRelation,
        friends: _friends.map((f) => f.username),
        incoming: _incoming.map((r) => r.username),
        outgoing: _outgoing.map((r) => r.username),
        listsLoaded: _listsLoaded,
      );

  /// Number shown on the Profile tab, the "My profile & friends" row and the Friends row
  /// (incoming requests waiting for an answer).
  int get badgeCount => FeatureFlagsService.on(friendsFlag) ? _incoming.length : 0;

  /// 3.55: the system notification for a friend push while the app is in the background
  /// (replaceable in tests).
  @visibleForTesting
  static Future<void> Function(String title, String body) systemNotice = AlarmNotifier.showSocialNotice;

  static bool _inForeground() {
    try {
      final s = WidgetsBinding.instance.lifecycleState;
      return s == null || s == AppLifecycleState.resumed;
    } catch (_) {
      return true; // no binding (pure unit tests)
    }
  }

  /// The last push worth a one-line notice ("X wants to be friends"); cleared by [takeNotice].
  String? takeNotice() {
    final n = _lastNotice;
    _lastNotice = null;
    return n;
  }

  ApiClient get api => _api;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start() {
    if (_started) return;
    _started = true;
    _hadToken = _api.hasToken;
    _sub = _rt?.events.listen(onPush);
    _api.addListener(_onApiChanged);
    // A request sent while the socket was down is never re-sent: read the list again whenever the
    // socket (re)connects.
    _rtWasConnected = _rt?.isConnected ?? false;
    _rt?.addListener(_onRealtimeChanged);
    try {
      // v3.62 QA: at most one resume refresh per 30 s (a dialog loop made a 429 storm).
      _lifecycle = AppLifecycleListener(onResume: () {
        if (_resumeGate.allow()) refreshFriends().ignore();
      });
    } catch (_) {
      // No binding (pure unit tests).
    }
    if (_api.hasToken) refreshAll();
  }

  bool _rtWasConnected = false;
  void _onRealtimeChanged() {
    final now = _rt?.isConnected ?? false;
    if (now && !_rtWasConnected) refreshFriends();
    _rtWasConnected = now;
  }

  /// A socket message: FRIEND_REQUEST / FRIEND_ACCEPTED (anything else is ignored).
  @visibleForTesting
  void onPush(Map<String, dynamic> msg) {
    final push = FriendPush.parse(msg);
    // Ids only (never the username): did the socket event reach the phone, and was it shown?
    DiagLog.info(DiagCat.social, 'friend_event', {'kind': msg['type'], 'requestId': push?.requestId, 'eventId': push?.eventId, 'parsed': push != null, 'switchOn': FeatureFlagsService.on(friendsFlag), 'foreground': _inForeground()});
    if (push == null || !FeatureFlagsService.on(friendsFlag)) return;
    // The request shows at once (badge, Requests card), before GET /friends answers.
    final row = push.asIncoming;
    if (row != null) _incoming = withRequest(_incoming, row);
    // 3.55 follow-up: the same event already shown (its push arrived first): no second notice.
    if (NoticeDedupe.shared.firstTime(push.eventId)) {
      // In the background a system notification; in the foreground FriendNoticeHost shows the
      // line as a snackbar (via takeNotice).
      if (!_inForeground()) {
        _lastNotice = null;
        systemNotice(push.isRequest ? 'Friend request' : 'New friend', push.line).ignore();
      } else {
        _lastNotice = push.line;
      }
    }
    _notify();
    refreshFriends();
  }

  void _onApiChanged() {
    final has = _api.hasToken;
    if (has && !_hadToken) {
      refreshAll();
      consumePendingInvite();
    }
    if (!has && _hadToken) _clear();
    _hadToken = has;
  }

  void _clear() {
    _profile = null;
    _ackedShare = null;
    _lastSentShare = null;
    _shareEpoch++;
    _originalBytes = null;
    _originalTag = null;
    _stats = const RideTotals();
    _statsLoaded = false;
    _score = null;
    _friends = const [];
    _incoming = const [];
    _outgoing = const [];
    _blocked = const [];
    _listsLoaded = false;
    _suggestions = const [];
    _groupNames.clear();
    _notify();
  }

  Future<void> refreshAll() async {
    // The own rider score is shown by RiderScoreCard (its own GET /me/score); not fetched twice here.
    await Future.wait([refreshProfile(), refreshFriends()]);
  }

  /// GET /me/profile (username, picture, invite code, totals).
  Future<void> refreshProfile() async {
    if (_disposed || !_api.hasToken) return;
    _loading = true;
    _notify();
    try {
      final res = await _api.get('/me/profile');
      if (res is Map && res['profile'] is Map) {
        _profile = MyProfile.fromJson(res['profile'] as Map);
        // v3.62 review: the server's switches (only when no save is in flight: a read racing a save may be older).
        if (_shareTail == null) _ackedShare = _lastSentShare = _profile!.share;
        _stats = RideTotals.fromJson(res['stats']);
        // v3.62 Home "Your miles": the zero default is not "the server says 0".
        _statsLoaded = res['stats'] is Map;
      }
    } catch (e) {
      debugPrint('Profile not refreshed: $e');
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// GET /me/score: absent (404 or score null) until enough rides; never an error on screen.
  Future<void> refreshScore() async {
    if (_disposed || !_api.hasToken) return;
    try {
      final res = await _api.get('/me/score');
      _score = res is Map && res['score'] is num ? Map<String, dynamic>.from(res) : null;
    } catch (_) {
      _score = null;
    }
    _notify();
  }

  Future<void> refreshFriends() async {
    if (_disposed || !_api.hasToken || !FeatureFlagsService.on(friendsFlag)) {
      DiagLog.debug(DiagCat.social, 'friends_refresh_skipped', {'signedIn': _api.hasToken, 'switchOn': FeatureFlagsService.on(friendsFlag)});
      return;
    }
    try {
      final snap = FriendsSnapshot.parse(await _api.get('/friends'));
      if (snap == null) {
        DiagLog.warn(DiagCat.social, 'friends_unparsed');
        return;
      }
      DiagLog.info(DiagCat.social, 'friends_loaded', {'friends': snap.friends.length, 'incoming': snap.incoming.length, 'outgoing': snap.outgoing.length});
      _friends = snap.friends;
      _incoming = snap.incoming;
      _outgoing = snap.outgoing;
      _blocked = snap.blocked;
      _listsLoaded = true;
      _notify();
    } catch (e) {
      debugPrint('Friends not refreshed: $e');
      DiagLog.warn(DiagCat.social, 'friends_refresh_failed', {'type': e.runtimeType.toString(), 'status': e is ApiException ? e.statusCode : null});
    }
  }

  /// Live availability while typing: null = available, else the reason.
  Future<String?> checkAvailable(String username) async {
    final local = UsernameRules.check(username);
    if (!local.ok) return local.message;
    try {
      final res = await _api.get('/users/username-available?u=${Uri.encodeQueryComponent(username.trim())}');
      if (res is Map && res['available'] == true) return null;
      return res is Map ? (res['message']?.toString() ?? 'That username is taken.') : 'Could not check right now.';
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// PATCH /me/username. Returns null on success, else the message to show.
  Future<String?> changeUsername(String username) async {
    final local = UsernameRules.check(username);
    if (!local.ok) return local.message;
    try {
      await _api.patch('/me/username', {'username': username.trim()});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// GET /users/search?q= (username prefix, 2+ characters, max 10). Throws on a network error so
  /// the search box can say so; [PeopleSearch] calls it after the debounce.
  Future<List<PersonCard>> searchUsers(String key) async {
    final res = await _api.get('/users/search?q=${Uri.encodeQueryComponent(key)}');
    return PersonCard.parseSearch(res);
  }

  /// GET /friends/suggestions ("People you rode with"). Keeps the last list on any error.
  Future<void> refreshSuggestions() async {
    if (_disposed || !_api.hasToken || !FeatureFlagsService.on(friendsFlag)) return;
    try {
      _suggestions = PersonCard.parseSuggestions(await _api.get('/friends/suggestions'));
      _notify();
    } catch (e) {
      debugPrint('Suggestions not refreshed: $e');
    }
  }

  /// "Let riders find me" (PATCH /me/privacy {discoverable}).
  Future<String?> setDiscoverable(bool on) async {
    try {
      await _api.patch('/me/privacy', {'discoverable': on});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// v3.62 "Who sees what": saves every friends switch and the bio switch (PATCH /me/privacy, the whole set each
  /// time). Shown at once; put back when refused. Null on success, else the message.
  /// v3.62 QA: saves go one at a time (each sends the latest set), and a refused save puts back only the switches it
  /// changed, never a later switch that saved.
  /// v3.62 review: a refused save puts its switches back to what the server last acknowledged ([_ackedShare]), not
  /// to the values before the tap (a later save may already have stored them), and a save equal to the last body
  /// handed to the API is not sent again.
  Future<String?> setShare(ProfileShare next) {
    final base = _profile?.share ?? ProfileShare.defaults;
    _ackedShare ??= base;
    _lastSentShare ??= _ackedShare;
    final p = _profile;
    if (p != null) {
      _profile = p.withShare(next);
      _notify();
    }
    // Nothing in flight: send now (no hop through an old future's zone); else after the save before it.
    // v3.62 negative scenarios E-11 (privacy): the save belongs to the rider who tapped it. Take the sign-in epoch now
    // (every sign-out bumps it in _clear, so another rider always means another epoch); a queued save that runs
    // after a sign-out sends nothing. (Not the username: a rider may rename themself while a save waits.)
    final epoch = _shareEpoch;
    final prev = _shareTail;
    final run = prev == null ? _sendShare(next, epoch) : prev.then((_) => _sendShare(next, epoch));
    final tail = run.then<void>((_) {}, onError: (Object _) {});
    _shareTail = tail;
    tail.whenComplete(() {
      if (identical(_shareTail, tail)) _shareTail = null;
    });
    return run;
  }

  /// The last "Who sees what" save still in flight (null when none).
  Future<void>? _shareTail;

  /// v3.62 review: the switches as the server last acknowledged them (GET /me/profile or the body of the last
  /// PATCH /me/privacy that succeeded); null before the profile is read.
  ProfileShare? _ackedShare;

  /// v3.62 review: the last body handed to the API (sent or queued offline); null after a failed save (it may or may
  /// not have reached the server, so the next save is always sent).
  ProfileShare? _lastSentShare;

  Future<String?> _sendShare(ProfileShare fallback, int epoch) async {
    // v3.62 E-11: tapped by a rider who has signed out since: never write those switches with the token on the phone
    // now (it may be another rider's).
    if (epoch != _shareEpoch) return null;
    final body = _profile?.share ?? fallback;
    // Same as the last body handed over: nothing to send (an offline-queued body is merged, not acknowledged yet).
    if (body == _lastSentShare) return null;
    try {
      final res = await _api.patch('/me/privacy', body.toJson());
      if (epoch != _shareEpoch) return null; // signed out meanwhile
      _lastSentShare = body;
      if (!OfflinePolicy.isQueued(res)) _ackedShare = body;
      return null;
    } on ApiException catch (e) {
      _undoShare(body, epoch);
      return e.message;
    } catch (_) {
      _undoShare(body, epoch);
      return 'Could not save. Check your connection.';
    }
  }

  /// Bumped when the profile is cleared (sign-out): a save that ends afterwards changes nothing.
  int _shareEpoch = 0;

  /// Puts back the switches [sent] changed (against the acknowledged set) that still show the sent value; a switch
  /// tapped again since keeps the newer tap (its own save follows).
  void _undoShare(ProfileShare sent, int epoch) {
    if (epoch != _shareEpoch) return;
    _lastSentShare = null;
    final p = _profile;
    final acked = _ackedShare;
    if (p == null || _disposed || acked == null) return;
    var s = p.share;
    for (final i in FriendItem.values) {
      if (sent.on(i) != acked.on(i) && s.on(i) == sent.on(i)) s = s.withItem(i, acked.on(i));
    }
    if (sent.bioPublic != acked.bioPublic && s.bioPublic == sent.bioPublic) s = s.withBioPublic(acked.bioPublic);
    _profile = p.withShare(s);
    _notify();
  }

  Future<String?> setPublicLeaderboard(bool on) async {
    try {
      await _api.patch('/me/privacy', {'publicLeaderboard': on});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// POST /me/avatar with already downsized bytes (JPEG/PNG/WebP).
  Future<String?> uploadAvatar(Uint8List bytes, String mime) async {
    if (bytes.length > 2 * 1024 * 1024) return 'This picture is too large (up to 2 MB).';
    _originalBytes = null;
    _originalTag = null;
    try {
      await _api.postBytes('/me/avatar', bytes, mime);
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  // ---- 3.56 "Adjust picture" (docs/features_355/profile_photo_adjust.md) ----
  Uint8List? _originalBytes;
  String? _originalTag;

  /// The picture to adjust: the kept original (from this phone's memory, else downloaded), or, for
  /// a picture uploaded before originals were kept, the current picture ([fromOriginal] false).
  /// Null when there is no picture or it could not be loaded.
  Future<({Uint8List bytes, AvatarCrop? crop, bool fromOriginal})?> adjustSource() async {
    final p = _profile;
    final url = p?.avatarUrl;
    if (p == null || url == null) return null;
    try {
      if (p.avatarAdjustable) {
        final cached = _originalBytes;
        if (cached != null && _originalTag != null && _originalTag == p.avatarOriginalTag) {
          return (bytes: cached, crop: p.avatarCrop, fromOriginal: true);
        }
        final bytes = await _api.getBytes('/me/avatar/original', timeout: const Duration(seconds: 30));
        _originalBytes = bytes;
        _originalTag = p.avatarOriginalTag;
        return (bytes: bytes, crop: p.avatarCrop, fromOriginal: true);
      }
      final bytes = await _api.getBytes(url.substring(4), timeout: const Duration(seconds: 30));
      return (bytes: bytes, crop: null, fromOriginal: false);
    } on ApiException catch (e) {
      debugPrint('Picture to adjust not loaded: ${e.statusCode}');
      return null;
    }
  }

  /// Saves an adjusted picture: [cropped] is the public square. With [original] (a new picture, or
  /// the first adjust of an older one) the original is stored first and then cropped; without it
  /// the kept original stays and only the crop changes. Returns null on success, else the message.
  Future<String?> saveAdjustedAvatar({
    required Uint8List cropped,
    required String croppedMime,
    required AvatarCrop crop,
    Uint8List? original,
    String? originalMime,
  }) async {
    if (cropped.length > 2 * 1024 * 1024) return 'This picture is too large (up to 2 MB).';
    try {
      var query = crop.toQuery();
      if (original != null) {
        if (original.length > 2 * 1024 * 1024) return 'This picture is too large (up to 2 MB).';
        final res = await _api.postBytes('/me/avatar/original', original, originalMime ?? 'image/jpeg');
        final id = res is Map ? res['originalId']?.toString() : null;
        if (id == null || id.isEmpty) return 'The picture could not be saved. Please try again.';
        query = '$query&original=${Uri.encodeQueryComponent(id)}';
      }
      await _api.postBytes('/me/avatar/crop?$query', cropped, croppedMime);
      await refreshProfile();
      if (original != null) {
        _originalBytes = original;
        _originalTag = _profile?.avatarOriginalTag;
      }
      return null;
    } on ApiException catch (e) {
      // A gateway from before 3.56 has no adjust routes: save the cropped picture the old way.
      if (e.statusCode == 404 && original != null) return uploadAvatar(cropped, croppedMime);
      return e.message;
    }
  }

  // ---- v3.58 cover photo (gateway src/covers.js: private original + public wide cover) ----

  /// Saves a new cover: [cover] is the wide public picture. With [original] the full picture is kept privately
  /// first (owner only), so the framing can be changed later. Returns null on success, else the message.
  Future<String?> saveCover({required Uint8List cover, required String coverMime, Uint8List? original, String? originalMime}) async {
    if (cover.length > 2 * 1024 * 1024) return 'This picture is too large (up to 2 MB).';
    try {
      var path = '/me/cover';
      if (original != null && original.length <= 2 * 1024 * 1024) {
        final res = await _api.postBytes('/me/cover/original', original, originalMime ?? 'image/jpeg');
        final id = res is Map ? res['originalId']?.toString() : null;
        if (id != null && id.isNotEmpty) path = '/me/cover?original=${Uri.encodeQueryComponent(id)}&cx=0.5&cy=0.5&zoom=1&rot=0';
      }
      await _api.postBytes(path, cover, coverMime);
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return 'Cover photos need the latest CoRoute server. Try again later.';
      return e.message;
    }
  }

  Future<String?> removeCover() async {
    try {
      await _api.delete('/me/cover');
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  Future<String?> removeAvatar() async {
    _originalBytes = null;
    _originalTag = null;
    try {
      await _api.delete('/me/avatar');
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// Add a friend by username or invite code. [byCode] null = guess from [input] (an 8-character
  /// all-capitals code is a code, anything else a username). A leading "@" is ignored.
  Future<FriendRequestResult> sendRequest(String input, {bool? byCode}) async {
    final text = usernameInput(input);
    if (text.isEmpty) return const FriendRequestResult(error: 'Enter a username or an invite code.');
    final code = InviteCodes.normalise(text);
    final asCode = byCode ?? (code != null && (text == text.toUpperCase() || !UsernameRules.pattern.hasMatch(text)));
    if (asCode && code == null) return const FriendRequestResult(error: 'An invite code has 8 letters and numbers.');
    final body = asCode ? {'inviteCode': code} : {'username': text};
    try {
      final out = FriendRequestResult.fromJson(await _api.post('/friends/requests', body));
      // Under "Sent" at once (GET /friends below confirms it).
      final sent = out.request;
      if (sent != null) {
        _outgoing = withRequest(_outgoing, sent);
        _notify();
      }
      await refreshFriends();
      return out;
    } on ApiException catch (e) {
      return FriendRequestResult(error: e.message);
    }
  }

  Future<String?> respond(String requestId, bool accept) =>
      _act(() => _api.post('/friends/requests/${Uri.encodeComponent(requestId)}/${accept ? 'accept' : 'decline'}'));
  Future<String?> cancelRequest(String requestId) => _act(() => _api.delete('/friends/requests/${Uri.encodeComponent(requestId)}'));
  Future<String?> removeFriend(String username) => _act(() => _api.delete('/friends/${Uri.encodeComponent(username)}'));
  Future<String?> block(String username) => _act(() => _api.post('/blocks', {'username': username}));
  Future<String?> unblock(String username) => _act(() => _api.delete('/blocks/${Uri.encodeComponent(username)}'));

  Future<String?> _act(Future<dynamic> Function() call) async {
    try {
      await call();
      await refreshFriends();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// v3.64: a profile from its gateway path (PersonRef.profilePath: by username, or by id with a shared ride /
  /// trip / crew). Null when not found (unknown, blocked, or no shared context: same answer).
  Future<RiderProfile?> profileAt(String path) async {
    try {
      final res = await _api.get(path);
      return res is Map && res['profile'] is Map ? RiderProfile.fromJson(res['profile'] as Map) : null;
    } catch (_) {
      return null;
    }
  }

  /// v3.64: report a rider (reason from kReportReasons). Null on success, else the message to show.
  Future<String?> reportRider(String username, String reason, {String note = ''}) async {
    try {
      await _api.post('/users/${Uri.encodeComponent(username)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()});
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not send the report. Check your connection.';
    }
  }

  /// v3.64: "Show my ride totals to everyone" (friends always see them). Null on success, else the message.
  Future<String?> setPublicStats(bool on) async {
    try {
      await _api.patch('/me/privacy/public-stats', {'publicStats': on});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not save. Check your connection.';
    }
  }

  /// Phase 1 Talk build 3: persists 18+ confirmation for Opt-in Nearby Riders channel.
  Future<String?> confirmNearbyAdult18Plus() async {
    try {
      await _api.post('/me/nearby/adult', {'confirmed': true});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not save confirmation. Check your connection.';
    }
  }

  /// Phase 1 Talk build 3: persists Friends channel opt-in (off by default).
  Future<String?> setFriendsChannelOn(bool enabled) async {
    try {
      await _api.put('/me/friends-channel', {'enabled': enabled});
      await refreshProfile();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not update Friends channel. Check your connection.';
    }
  }

  /// Phase 1 Talk build 3: reports and optionally blocks a Nearby speaker (zero audio stored).
  Future<String?> reportNearbyRider({
    required String targetUserId,
    String reason = 'nearby_voice',
    String note = '',
    bool blockAlso = true,
  }) async {
    try {
      await _api.post('/nearby/report', {
        'targetUserId': targetUserId,
        'reason': reason,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        'block': blockAlso,
      });
      if (blockAlso) await refreshFriends();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not send report. Check your connection.';
    }
  }

  /// Another rider's profile, or null when not found (unknown, or they blocked me: same answer).
  Future<RiderProfile?> profileOf(String username) async {
    try {
      final res = await _api.get('/users/${Uri.encodeComponent(username)}/profile');
      return res is Map && res['profile'] is Map ? RiderProfile.fromJson(res['profile'] as Map) : null;
    } catch (_) {
      return null;
    }
  }

  /// Username + picture of the riders of [groupId] by userId (cached per ride; members only).
  Future<Map<String, ({String username, String? avatarUrl})>> usernamesOfGroup(String groupId) async {
    final cached = _groupNames[groupId];
    if (cached != null) return cached;
    try {
      final res = await _api.get('/convoys/${Uri.encodeComponent(groupId)}/usernames');
      final out = <String, ({String username, String? avatarUrl})>{};
      final riders = res is Map ? res['riders'] : null;
      if (riders is Map) {
        riders.forEach((k, v) {
          if (v is Map && (v['username']?.toString() ?? '').isNotEmpty) {
            out[k.toString()] = (username: v['username'].toString(), avatarUrl: _url(v['avatarUrl']));
          }
        });
      }
      _groupNames[groupId] = out;
      if (_groupNames.length > 20) _groupNames.remove(_groupNames.keys.first);
      return out;
    } catch (_) {
      return const {};
    }
  }

  // ---- invite links (https://<site>/join/friend/<CODE>) ----

  /// Remembers an invite opened from a link. Signed in: the request is sent now; otherwise it is
  /// sent with the registration (AuthService.registerRider reads it) or after the next sign-in.
  Future<void> handleInviteCode(String code) async {
    final c = InviteCodes.normalise(code);
    if (c == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pendingInviteKey, c);
    } catch (_) {}
    if (_api.hasToken) await consumePendingInvite();
  }

  /// The invite code waiting for registration, if any (read by AuthService.registerRider).
  static Future<String?> pendingInviteCode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_pendingInviteKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearPendingInvite() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingInviteKey);
    } catch (_) {}
  }

  /// Sends the request for a remembered invite (signed in only), then forgets it.
  Future<void> consumePendingInvite() async {
    if (!_api.hasToken || !FeatureFlagsService.on(friendsFlag)) return;
    final code = await pendingInviteCode();
    if (code == null) return;
    await clearPendingInvite();
    final r = await sendRequest(code, byCode: true);
    if (r.ok) {
      _lastNotice = r.confirmation;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _rt?.removeListener(_onRealtimeChanged);
    _lifecycle?.dispose();
    _api.removeListener(_onApiChanged);
    super.dispose();
  }
}
