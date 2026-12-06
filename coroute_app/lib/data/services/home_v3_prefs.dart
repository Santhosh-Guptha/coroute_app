import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/home/home_v3_stories.dart';
import 'api_client.dart';

// v3.62 Home v3 (owner, 5 Dec 2026): the rider's layout choice (Bold / Calm, app-wide) and the stories they opened,
// kept on this phone per rider ("<key>@<rider id>", like the saved places and the garage), never sent anywhere. Shared
// instances (like NotificationInboxStore.shared), so nothing changes in main.dart: screens call [useRider] with the
// signed-in rider before reading.

/// The rider's app-wide layout. Bold until they pick Calm in Settings → App → Layout.
class AppLayoutStore extends ChangeNotifier {
  AppLayoutStore();

  static final AppLayoutStore shared = AppLayoutStore();

  static const String _key = 'coroute_app_layout_v362';
  static String keyFor(String rider) => '$_key@$rider';

  /// This rider's stored keys (for a purge of the rider's data on the phone).
  static List<String> riderKeys(String riderId) => [keyFor(riderId)];

  String? _rider;
  bool _riderSet = false;
  int _gen = 0;
  AppLayout _layout = AppLayout.bold;

  AppLayout get layout => _layout;
  String? get riderId => _rider;

  /// Reads [riderId]'s choice (null: signed out, Bold). Calling it again for the same rider does nothing.
  Future<void> useRider(String? riderId) async {
    final id = riderId == null || riderId.isEmpty ? null : riderId;
    if (_riderSet && id == _rider) return;
    _riderSet = true;
    _rider = id;
    final gen = ++_gen;
    var next = AppLayout.bold;
    if (id != null) {
      try {
        final p = await SharedPreferences.getInstance();
        next = AppLayout.parse(p.getString(keyFor(id)));
      } catch (_) {}
    }
    if (gen != _gen) return;
    if (next != _layout) {
      _layout = next;
      notifyListeners();
    }
  }

  Future<void> set(AppLayout l) async {
    _gen++;
    if (l != _layout) {
      _layout = l;
      notifyListeners();
    }
    final id = _rider;
    if (id == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(keyFor(id), l.name);
    } catch (_) {}
  }

  /// Settings "Reset to defaults" (owner, 5 Dec 2026): the layout goes back to Bold for this rider.
  Future<void> resetToDefault() => set(AppLayout.bold);

  /// Tests: back to a clean state.
  @visibleForTesting
  void resetForTest() {
    _rider = null;
    _riderSet = false;
    _gen++;
    _layout = AppLayout.bold;
  }
}

/// The story rings this rider opened, on this phone only. Ids no longer in the row are dropped when saving.
class StoriesSeenStore extends ChangeNotifier {
  StoriesSeenStore();

  static final StoriesSeenStore shared = StoriesSeenStore();

  static const String _key = 'coroute_home_stories_seen_v362';
  static String keyFor(String rider) => '$_key@$rider';
  static List<String> riderKeys(String riderId) => [keyFor(riderId)];

  /// Never more than this many ids are kept.
  static const int maxIds = 200;

  String? _rider;
  bool _riderSet = false;
  int _gen = 0;
  Set<String> _seen = const {};

  Set<String> get seen => _seen;
  bool isSeen(String id) => _seen.contains(id);

  Future<void> useRider(String? riderId) async {
    final id = riderId == null || riderId.isEmpty ? null : riderId;
    if (_riderSet && id == _rider) return;
    _riderSet = true;
    _rider = id;
    final gen = ++_gen;
    _seen = const {};
    var next = <String>{};
    if (id != null) {
      try {
        final p = await SharedPreferences.getInstance();
        next = (p.getStringList(keyFor(id)) ?? const <String>[]).toSet();
      } catch (_) {}
    }
    if (gen != _gen) return;
    _seen = Set.unmodifiable(next);
    notifyListeners();
  }

  /// Marks [id] opened. Nothing is pruned by what the row shows now (a feed that failed once would wipe the friends'
  /// seen state); the oldest ids go once there are more than [maxIds].
  Future<void> markSeen(String id) async {
    if (_seen.contains(id)) return;
    var next = {..._seen, id};
    if (next.length > maxIds) next = next.skip(next.length - maxIds).toSet();
    _seen = Set.unmodifiable(next);
    notifyListeners();
    final rider = _rider;
    if (rider == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(keyFor(rider), _seen.toList());
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest() {
    _rider = null;
    _riderSet = false;
    _gen++;
    _seen = const {};
  }
}

/// GET /me/friends/rides/feed (gateway v3.62, town only). Any failure or a 404 from an older gateway gives no items:
/// Home then shows no friend stories, never an error.
class FriendsRideFeed {
  FriendsRideFeed._();

  static const String path = '/me/friends/rides/feed';

  /// The last answer per rider for this app run (the gateway caches it 60 s per caller anyway).
  static final Map<String, List<FriendRide>> _last = {};

  static List<FriendRide> cached(String? riderId) => riderId == null ? const [] : (_last[riderId] ?? const []);

  static final Map<String, DateTime> _at = {};

  /// The gateway caches the feed 60 s per caller and shares its profile rate limit: Home opening again within a
  /// minute reuses the last answer (a pull to refresh passes [force]).
  static const Duration reuseFor = Duration(seconds: 60);

  static Future<List<FriendRide>> load(ApiClient api, {String? riderId, bool force = false, DateTime? now}) async {
    final t = now ?? DateTime.now();
    final at = riderId == null ? null : _at[riderId];
    if (!force && at != null && t.difference(at) < reuseFor) return _last[riderId] ?? const [];
    try {
      final items = FriendRide.parseFeed(await api.get(path));
      if (riderId != null) {
        _last[riderId] = items;
        _at[riderId] = t;
      }
      return items;
    } catch (_) {
      if (riderId != null) {
        _last.remove(riderId);
        _at.remove(riderId);
      }
      return const [];
    }
  }

  @visibleForTesting
  static void clearForTest() {
    _last.clear();
    _at.clear();
  }
}
