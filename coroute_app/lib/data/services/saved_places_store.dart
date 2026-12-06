import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../domain/commute/saved_places.dart';
import 'alarm_notifier.dart';

/// v3.57.7 daily commute: the rider's saved places (on this phone only) and their weekday reminders.
class SavedPlacesStore extends ChangeNotifier {
  SavedPlacesStore() {
    _load();
  }

  static const String _key = 'commute_places_v1';

  /// Notification ids 4820..4883: place slot (0..7) x day (0..7).
  static const int _idBase = 4820;

  List<SavedPlace> _places = const [];
  bool _loaded = false;

  List<SavedPlace> get places => _places;
  bool get loaded => _loaded;

  // v3.62 QA (privacy, sign-out scan after the garage leak): saved places are home / work spots with reminders, kept
  // per rider ("commute_places_v1@<rider id>"). Before, a second rider signing in on the same phone saw the first
  // rider's home and work and got their leave-time reminders. Nobody signed in: no places.
  String? _rider;
  bool _riderSet = false;
  bool _disposed = false;
  int _gen = 0;

  /// The rider whose places are shown (null: nobody signed in).
  String? get riderId => _rider;

  static String _keyFor(String rider) => '$_key@$rider';

  /// v3.62 (part B #21): this rider's stored keys, removed when the account was deleted / blocked / held.
  static List<String> riderKeys(String riderId) => [_keyFor(riderId)];

  /// Shows [riderId]'s places (null: signed out, none). The other rider's places and reminders go at once.
  Future<void> useRider(String? riderId) async {
    final id = riderId == null || riderId.isEmpty ? null : riderId;
    if (_riderSet && id == _rider) return;
    _riderSet = true;
    _rider = id;
    _gen++;
    if (_places.isNotEmpty) {
      _places = const [];
      if (!_disposed) notifyListeners();
    }
    await _load();
  }

  /// v3.62 review: true until the first read finished. Taken before any await: a [useRider] in the same frame as the
  /// constructor (main.dart) still counts as the start-up read, so the old list is moved, never wiped.
  bool _startupPending = true;

  /// The one start-up move of the old list (shared by the reads that race at start-up).
  Future<void>? _migration;

  /// Set once the start-up move ran: an old list still on the phone then (nobody was signed in at that start) has no
  /// known owner and is never given to anyone (kept, not deleted).
  static const String _migratedKey = 'commute_places_v1_migrated';

  /// v3.62 review: the old one-per-phone list belongs to the rider whose sign-in is saved on the phone when the app
  /// starts after the update (not whoever [useRider] names). It is deleted only once it is copied to that rider.
  static Future<void> _migrate(SharedPreferences p) async {
    if (p.getBool(_migratedKey) == true) return;
    final legacy = p.getString(_key);
    final owner = p.getString(AppConstants.keyUserId);
    if (legacy != null && owner != null && owner.isNotEmpty) {
      final scoped = p.getString(_keyFor(owner));
      var copy = legacy;
      if (scoped != null) {
        // Both exist: the rider's own list wins; old places it does not have are added (up to the limit).
        final mine = jsonDecode(scoped);
        final old = jsonDecode(legacy);
        if (mine is List && old is List) {
          final ids = {for (final x in mine) if (x is Map) x['id']};
          copy = jsonEncode([...mine, for (final x in old) if (x is Map && !ids.contains(x['id'])) x].take(SavedPlaces.maxPlaces).toList());
        } else {
          copy = scoped;
        }
      }
      await p.setString(_keyFor(owner), copy);
      await p.remove(_key);
    }
    await p.setBool(_migratedKey, true);
  }

  Future<void> _load() async {
    final gen = _gen;
    final fromStart = _startupPending;
    var places = const <SavedPlace>[];
    try {
      final p = await SharedPreferences.getInstance();
      if (fromStart) {
        try {
          await (_migration ??= _migrate(p));
        } catch (e) {
          debugPrint('saved places move note: $e');
        }
      }
      final id = _riderSet ? _rider : p.getString(AppConstants.keyUserId);
      final rider = id == null || id.isEmpty ? null : id;
      if (!_riderSet) _rider = rider;
      final raw = rider == null ? null : p.getString(_keyFor(rider));
      if (raw != null) {
        final l = jsonDecode(raw);
        if (l is List) places = [for (final x in l.take(SavedPlaces.maxPlaces)) ?SavedPlace.fromJson(x)];
      }
    } catch (_) {
      places = const [];
    }
    if (fromStart) _startupPending = false;
    if (gen != _gen || _disposed) return;
    _places = places;
    _loaded = true;
    notifyListeners();
    unawaited(rescheduleReminders());
  }

  Future<void> _save() async {
    final rider = _rider;
    if (rider == null) {
      if (!_disposed) notifyListeners();
      return; // v3.62 QA: nobody signed in: nothing is kept
    }
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyFor(rider), jsonEncode([for (final x in _places) x.toJson()]));
    if (_disposed) return;
    notifyListeners();
    unawaited(rescheduleReminders());
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Adds or replaces [place]; returns an error message or null.
  Future<String?> put(SavedPlace place) async {
    final err = SavedPlaces.error(place, _places);
    if (err != null) return err;
    final i = _places.indexWhere((x) => x.id == place.id);
    _places = [..._places];
    if (i >= 0) {
      _places[i] = place;
    } else {
      _places.add(place);
    }
    await _save();
    return null;
  }

  Future<void> remove(String id) async {
    _places = [for (final x in _places) if (x.id != id) x];
    await _save();
  }

  /// Weekday reminders for the next 7 days (re-planned on every change and every app start). Never throws.
  /// v3.62 review: every commute reminder id (place slot x day).
  static List<int> get reminderIds => [for (var i = 0; i < SavedPlaces.maxPlaces * 8; i++) _idBase + i];

  /// v3.62 review (privacy): cancels every scheduled commute reminder (the OS keeps them after the app's state is
  /// gone); main.dart runs it after sign-out. Never throws.
  static Future<void> cancelAllReminders() async {
    try {
      await cancelReminders(reminderIds);
    } catch (e) {
      debugPrint('commute reminders note: $e');
    }
  }

  /// Cancels scheduled reminders by id (tests replace it).
  @visibleForTesting
  static Future<void> Function(Iterable<int> ids) cancelReminders = AlarmNotifier.cancelPlanReminders;

  Future<void> rescheduleReminders() async {
    try {
      await cancelReminders(reminderIds);
      final now = DateTime.now();
      for (var slot = 0; slot < _places.length && slot < SavedPlaces.maxPlaces; slot++) {
        final p = _places[slot];
        final times = SavedPlaces.reminderTimes(p, now);
        for (var d = 0; d < times.length && d < 8; d++) {
          await AlarmNotifier.scheduleCommuteReminder(
            id: _idBase + slot * 8 + d,
            at: times[d],
            title: 'Time to leave for ${p.label}',
            body: 'Open CoRoute and tap Start. Crash detection rides with you.',
          );
        }
      }
    } catch (e) {
      debugPrint('commute reminders note: $e');
    }
  }
}
