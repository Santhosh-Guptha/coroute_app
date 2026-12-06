import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../domain/privacy/private_places.dart';

/// 3.56 (round 6) / v3.63 privacy zones: the rider's private places, kept only on this phone (app-private storage; never
/// sent to the gateway, not part of any backup the app makes). One shared instance: the track
/// recorder and the road-data queue ask it on every fix, so reads are from memory.
class PrivatePlacesStore extends ChangeNotifier {
  PrivatePlacesStore._();
  static final PrivatePlacesStore shared = PrivatePlacesStore._();

  static const String prefKey = 'private_places_v1';

  List<PrivatePlace> _places = const [];
  bool _loaded = false;

  // v3.62 QA (privacy): the zones are kept per rider ("private_places_v1@<rider id>"); before, every rider signed in
  // on the phone saw (and used) the first rider's zones, which show where that rider lives. Everything that hides
  // the start / end of a track or a share card reads [places] / [isNear] of this one instance, so it always uses the
  // signed-in rider's zones. The old one-per-phone list is never dropped (fewer zones would weaken a protection): it
  // goes to the rider signed in when it is first read, or else to the first rider who signs in.
  String? _rider;
  bool _riderSet = false;
  int _gen = 0;

  static String _keyFor(String rider) => '$prefKey@$rider';

  /// v3.62 (part B #21): this rider's stored keys, removed when the account was deleted / blocked / held.
  static List<String> riderKeys(String riderId) => [_keyFor(riderId)];

  /// The rider whose zones are in use (null: nobody signed in, or not known yet).
  String? get riderId => _rider;

  /// Switches to [riderId]'s zones (null: signed out: none in use, nothing deleted).
  Future<void> useRider(String? riderId) async {
    final id = riderId == null || riderId.isEmpty ? null : riderId;
    if (_riderSet && _rider == id && _loaded) return;
    _riderSet = true;
    _rider = id;
    _gen++;
    _loaded = false;
    await load();
  }

  List<PrivatePlace> get places => _places;
  bool get isFull => _places.length >= PrivatePlaces.maxPlaces;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final gen = _gen;
    var places = const <PrivatePlace>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_riderSet) {
        final id = prefs.getString(AppConstants.keyUserId);
        _rider = id == null || id.isEmpty ? null : id;
      }
      final rider = _rider;
      final legacy = prefs.getString(prefKey);
      if (rider == null) {
        // Not signed in: the old list stays stored (and in use until anyone is known to be signed out).
        places = _riderSet ? const [] : PrivatePlaces.decode(legacy);
      } else {
        var raw = prefs.getString(_keyFor(rider));
        if (legacy != null) {
          // v3.62 QA: the old list joins this rider's (never fewer zones), once.
          final merged = [...PrivatePlaces.decode(raw)];
          for (final p in PrivatePlaces.decode(legacy)) {
            if (merged.any((x) => x.lat == p.lat && x.lng == p.lng)) continue;
            if (merged.length >= PrivatePlaces.maxPlaces) break;
            merged.add(p);
          }
          raw = PrivatePlaces.encode(merged);
          await prefs.setString(_keyFor(rider), raw);
          await prefs.remove(prefKey);
        }
        places = PrivatePlaces.decode(raw);
      }
    } catch (_) {
      places = const [];
    }
    if (gen != _gen) return;
    _places = List.unmodifiable(places);
    notifyListeners();
  }

  /// Memory only: is this point near a private place? False until [load] finished.
  bool isNear(double lat, double lng) => _places.isNotEmpty && PrivatePlaces.isNear(_places, lat, lng);

  /// The places as (lat, lng) pairs for the road-data queue's privacy zones.
  List<(double, double)> get zones => [for (final p in _places) (p.lat, p.lng)];

  Future<bool> add(PrivatePlace place) async {
    final next = PrivatePlaces.add(_places, place);
    if (next == null) return false;
    await _save(next);
    return true;
  }

  /// v3.63: change one place's hidden radius (one of PrivatePlaces.radiusChoices).
  Future<void> setRadius(int index, double radiusM) async {
    if (index < 0 || index >= _places.length || !PrivatePlaces.radiusChoices.contains(radiusM)) return;
    final p = _places[index];
    await _save([..._places]..[index] = PrivatePlace(label: p.label, lat: p.lat, lng: p.lng, radiusM: radiusM));
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= _places.length) return;
    await _save([..._places]..removeAt(index));
  }

  /// Sign-out / account removal on this phone.
  Future<void> clear() => _save(const []);

  Future<void> _save(List<PrivatePlace> next) async {
    _places = List.unmodifiable(next);
    notifyListeners();
    // v3.62 QA: under the rider's own key (the old shared key only while nobody is known).
    final rider = _rider;
    final key = rider == null ? prefKey : _keyFor(rider);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (next.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, PrivatePlaces.encode(next));
      }
    } catch (_) {}
  }

  @visibleForTesting
  void setForTest(List<PrivatePlace> places) {
    _places = List.unmodifiable(places);
    _loaded = true;
  }

  /// A fresh state for a test (nothing loaded, rider not known).
  @visibleForTesting
  void resetForTest() {
    _places = const [];
    _loaded = false;
    _rider = null;
    _riderSet = false;
    _gen++;
  }
}
