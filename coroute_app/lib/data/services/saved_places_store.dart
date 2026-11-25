import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) {
        final l = jsonDecode(raw);
        if (l is List) _places = [for (final x in l.take(SavedPlaces.maxPlaces)) ?SavedPlace.fromJson(x)];
      }
    } catch (_) {
      _places = const [];
    }
    _loaded = true;
    notifyListeners();
    unawaited(rescheduleReminders());
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode([for (final x in _places) x.toJson()]));
    notifyListeners();
    unawaited(rescheduleReminders());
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
  Future<void> rescheduleReminders() async {
    try {
      await AlarmNotifier.cancelPlanReminders([for (var i = 0; i < SavedPlaces.maxPlaces * 8; i++) _idBase + i]);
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
