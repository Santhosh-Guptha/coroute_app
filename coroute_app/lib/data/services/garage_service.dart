import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/feature_gates.dart';
import '../../core/constants/app_constants.dart';
import '../../domain/garage/bike_details.dart';
import '../../domain/garage/bike_profile.dart';
import '../../domain/safety/fuel_profile.dart';

/// Manages multiple motorcycle profiles, active bike selection, odometer tracking,
/// and scheduled maintenance intervals in the rider's garage.
class GarageService {
  static const String _keyBikes = 'coroute_garage_bikes_v1';
  static const String _keyActiveBike = 'coroute_garage_active_bike_id';

  final ValueNotifier<List<BikeProfile>> bikesNotifier = ValueNotifier<List<BikeProfile>>([]);
  final ValueNotifier<BikeProfile?> activeBikeNotifier = ValueNotifier<BikeProfile?>(null);

  // v3.62 QA (privacy): the garage is kept per rider. On one phone the captain's bike was shown on the rookie's
  // profile after a sign-out / sign-in and was even uploaded to the rookie's account. Each rider's bikes are stored
  // under their own keys ("<key>@<rider id>"); the plain keys are the garage of nobody signed in (and the old,
  // unscoped garage, moved once to the rider signed in when it is first read).
  static String _scoped(String key, String? riderId) => riderId == null || riderId.isEmpty ? key : '$key@$riderId';

  /// v3.62 (part B #21): this rider's stored keys, removed when the account was deleted / blocked / held
  /// (AccountDataPurge). A normal sign-out keeps them (the garage comes back at the next sign-in).
  static List<String> riderKeys(String riderId) => [_scoped(_keyBikes, riderId), _scoped(_keyActiveBike, riderId)];

  static String? _signedInRider(SharedPreferences sp) {
    final id = sp.getString(AppConstants.keyUserId);
    return id == null || id.isEmpty ? null : id;
  }

  /// The rider [useRider] named (null: nobody signed in); unset until the sign-in state is known, then the rider
  /// saved on the phone is used.
  String? _rider;
  bool _riderSet = false;

  /// The rider whose bikes are loaded (null: the garage of nobody signed in). Nothing about one rider's bike may be
  /// sent while another rider is signed in ([GarageBinding] checks it).
  String? get ownerId => _owner;
  String? _owner;

  /// Bumped whenever the rider changes: a read that started for the previous rider is dropped.
  int _gen = 0;

  /// v3.62 QA: switches the garage to [riderId]'s bikes (null: signed out). The lists are emptied at once (nothing
  /// of the previous rider stays on screen or reaches a listener) and the new rider's garage is read.
  Future<void> useRider(String? riderId) {
    final id = riderId == null || riderId.isEmpty ? null : riderId;
    if (_loaded && _owner == id) {
      _riderSet = true;
      _rider = id;
      return Future.value();
    }
    if (_riderSet && _rider == id && _loading != null) return _loading!;
    _riderSet = true;
    _rider = id;
    _gen++;
    _loaded = false;
    _loading = null;
    _owner = id;
    bikesNotifier.value = const [];
    activeBikeNotifier.value = null;
    return load();
  }

  bool _loaded = false;

  /// True once the stored garage has been read (before that the lists are empty, which does not
  /// mean "no bike": 3.56, nothing decides or syncs on them until then).
  bool get isLoaded => _loaded;

  Future<void>? _loading;

  /// The one garage the whole app shares (3.55): the garage screen, the engine-care advice and
  /// the profile summary all see the same bikes. Registered as a provider in main.dart.
  static final GarageService shared = GarageService();

  /// The sample bike earlier versions put in every new garage (3.55: removed). Only an untouched
  /// copy is recognised: a rider who rode it, serviced it or wrote notes keeps it as their own.
  static bool isLegacySeed(BikeProfile b) =>
      b.id == 'bike_default_01' &&
      b.name == 'Royal Enfield Himalayan 450' &&
      b.totalOdometerKm == 0 &&
      b.lastServiceOdometerKm == 0 &&
      b.notes.isEmpty;

  /// Loads stored motorcycle profiles from persistent storage. A new garage starts empty
  /// (3.55: no sample bike); an untouched legacy sample bike is removed.
  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  /// v3.62 review: true until the first read finished. Taken before any await: a [useRider] right after [load] (the
  /// binding at start-up) still counts as the start-up read, so the old garage is moved, never wiped.
  bool _startupPending = true;

  /// The one start-up move of the old garage (shared by the reads that race at start-up).
  Future<void>? _migration;

  /// Set once the start-up move ran: an old garage still on the phone then (nobody was signed in at that start) has
  /// no known owner and is never given to anyone (kept, not deleted; the server copy restores the owner's bike).
  static const String _migratedKey = 'coroute_garage_migrated_v362';

  /// v3.62 review: where an old garage with no known owner is kept (read by nothing).
  static const String _keyUnowned = 'coroute_garage_bikes_v1_unowned';
  static const String _keyUnownedActive = 'coroute_garage_active_bike_id_unowned';

  /// v3.62 review: the old garage (one for the phone) becomes the garage of the rider whose sign-in is saved on the
  /// phone when the app starts after the update (not whoever [useRider] names), once. It is deleted only after it was
  /// copied to that rider.
  static Future<void> _migrate(SharedPreferences sp) async {
    if (sp.getBool(_migratedKey) == true) return;
    final legacy = sp.getStringList(_keyBikes);
    final owner = _signedInRider(sp);
    if (legacy != null && owner != null) {
      final scopedKey = _scoped(_keyBikes, owner);
      final mine = sp.getStringList(scopedKey);
      if (mine == null) {
        await sp.setStringList(scopedKey, legacy);
        final legacyActive = sp.getString(_keyActiveBike);
        if (legacyActive != null && sp.getString(_scoped(_keyActiveBike, owner)) == null) {
          await sp.setString(_scoped(_keyActiveBike, owner), legacyActive);
        }
      } else {
        // Both exist: the rider's own garage wins; old bikes it does not have are added.
        String? idOf(String raw) {
          try {
            return (jsonDecode(raw) as Map)['id']?.toString();
          } catch (_) {
            return null;
          }
        }

        final ids = {for (final b in mine) idOf(b)};
        await sp.setStringList(scopedKey, [...mine, for (final b in legacy) if (!ids.contains(idOf(b))) b]);
      }
      await sp.remove(_keyBikes);
      await sp.remove(_keyActiveBike);
    } else if (legacy != null) {
      // Nobody signed in: the plain keys are also the garage read while signed out, so the old garage (owner
      // unknown) is moved aside to a key nothing reads, never shown or shared, and never given to a later rider.
      await sp.setStringList(_keyUnowned, legacy);
      final legacyActive = sp.getString(_keyActiveBike);
      if (legacyActive != null) await sp.setString(_keyUnownedActive, legacyActive);
      await sp.remove(_keyBikes);
      await sp.remove(_keyActiveBike);
    }
    await sp.setBool(_migratedKey, true);
  }

  Future<void> _load() async {
    final gen = _gen;
    final fromStart = _startupPending;
    final sp = await SharedPreferences.getInstance();
    if (fromStart) {
      try {
        await (_migration ??= _migrate(sp));
      } catch (e) {
        debugPrint('garage move note: $e');
      }
    }
    if (gen != _gen) return;
    final rider = _riderSet ? _rider : _signedInRider(sp);
    _owner = rider;
    // Signed out (told so): no garage at all.
    final signedOut = _riderSet && rider == null;
    final rawList = signedOut ? null : sp.getStringList(_keyBikesNow);
    final activeId = signedOut ? null : sp.getString(_keyActiveNow);

    final loadedBikes = <BikeProfile>[];
    var removedSeed = false;
    if (rawList != null && rawList.isNotEmpty) {
      for (final item in rawList) {
        try {
          final map = jsonDecode(item) as Map<String, dynamic>;
          final bike = BikeProfile.fromJson(map);
          if (isLegacySeed(bike)) {
            removedSeed = true;
            continue;
          }
          loadedBikes.add(bike);
        } catch (_) {}
      }
    }
    if (removedSeed) await _persistBikes(sp, loadedBikes);
    if (gen != _gen) return; // v3.62 QA: another rider signed in meanwhile

    bikesNotifier.value = loadedBikes;

    // Resolve active bike (none in an empty garage).
    final matching = loadedBikes.where((b) => b.id == activeId).toList();
    if (matching.isNotEmpty) {
      activeBikeNotifier.value = matching.first;
    } else if (loadedBikes.isNotEmpty) {
      activeBikeNotifier.value = loadedBikes.first;
      await sp.setString(_keyActiveNow, loadedBikes.first.id);
    } else {
      activeBikeNotifier.value = null;
      if (activeId != null) await sp.remove(_keyActiveNow);
    }
    if (gen != _gen) return;

    _loaded = true;
    _startupPending = false;
  }

  /// The storage keys of the garage now loaded (the owner's).
  String get _keyBikesNow => _scoped(_keyBikes, _owner);
  String get _keyActiveNow => _scoped(_keyActiveBike, _owner);

  /// The active bike as saved on the phone, read only (never seeds a default; skips the
  /// untouched legacy sample bike, so a garage not opened since 3.55 reads as empty).
  /// v3.62 QA: the signed-in rider's garage (the old unscoped one until it was moved to them).
  static Future<BikeProfile?> readActiveBike() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final rider = _signedInRider(sp);
      final scoped = sp.getStringList(_scoped(_keyBikes, rider));
      // v3.62 review: the old garage only until the start-up move ran (after it, an old garage left has no owner).
      final list = scoped ?? (sp.getBool(_migratedKey) == true ? null : sp.getStringList(_keyBikes));
      final activeId = sp.getString(scoped != null ? _scoped(_keyActiveBike, rider) : _keyActiveBike);
      BikeProfile? first;
      for (final item in list ?? const <String>[]) {
        try {
          final b = BikeProfile.fromJson(jsonDecode(item) as Map<String, dynamic>);
          if (isLegacySeed(b)) continue;
          first ??= b;
          if (b.id == activeId) return b;
        } catch (_) {}
      }
      return first;
    } catch (_) {
      return null;
    }
  }

  /// Sets the active motorcycle used for convoy rides and fuel calculations.
  Future<void> setActiveBike(String id) async {
    final bikes = bikesNotifier.value;
    final target = bikes.where((b) => b.id == id).toList();
    if (target.isEmpty) return;

    final gen = _gen, key = _keyActiveNow; // v3.62 QA: this rider's garage, even if another signs in meanwhile
    final sp = await SharedPreferences.getInstance();
    await sp.setString(key, id);
    if (gen == _gen) activeBikeNotifier.value = target.first;
  }

  /// Adds a new bike or updates an existing bike profile in the garage (same id: edit).
  /// False when a new bike is not allowed by the plan.
  Future<bool> saveBike(BikeProfile bike) async {
    // Feature gate check: Free tier allows 1 bike, multiBikeGarage allows unlimited
    final currentBikes = List<BikeProfile>.from(bikesNotifier.value);
    final existingIndex = currentBikes.indexWhere((b) => b.id == bike.id);

    if (existingIndex < 0 &&
        currentBikes.isNotEmpty &&
        !FeatureGates.isUnlocked(Feature.multiBikeGarage)) {
      // Future IAP protection: in community tier, only 1 bike is supported
      return false;
    }

    if (existingIndex >= 0) {
      currentBikes[existingIndex] = bike;
    } else {
      currentBikes.add(bike);
    }

    bikesNotifier.value = currentBikes;
    // 3.56: a complete bike also becomes the ride bike when the active one is incomplete (or
    // none), so adding the bike in the garage ends the "Complete your bike" question.
    final active = activeBikeNotifier.value;
    final replacesIncomplete = active == null || (active.id != bike.id && !BikeDetails.isComplete(active) && BikeDetails.isComplete(bike));
    final makeActive = active?.id == bike.id || currentBikes.length == 1 || replacesIncomplete;
    if (makeActive) activeBikeNotifier.value = bike;
    // v3.62 QA: saved under this rider's keys, taken before any wait (another rider may sign in meanwhile).
    final bikesKey = _keyBikesNow, activeKey = _keyActiveNow;
    final sp = await SharedPreferences.getInstance();
    await _persistBikes(sp, currentBikes, key: bikesKey);
    if (makeActive) await sp.setString(activeKey, bike.id);
    return true;
  }

  /// Deletes a motorcycle profile from the garage.
  Future<void> deleteBike(String id) async {
    final currentBikes = List<BikeProfile>.from(bikesNotifier.value);
    if (currentBikes.length <= 1) {
      // Cannot delete the only remaining bike
      return;
    }

    currentBikes.removeWhere((b) => b.id == id);
    bikesNotifier.value = currentBikes;
    final wasActive = activeBikeNotifier.value?.id == id;
    if (wasActive) activeBikeNotifier.value = currentBikes.first;

    final bikesKey = _keyBikesNow, activeKey = _keyActiveNow; // v3.62 QA: this rider's keys
    final sp = await SharedPreferences.getInstance();
    await _persistBikes(sp, currentBikes, key: bikesKey);
    if (wasActive) await sp.setString(activeKey, currentBikes.first.id);
  }

  /// Records completed maintenance on a bike, updating its last service odometer.
  Future<void> recordServiceCompleted(String id, double odometerAtServiceKm) async {
    final currentBikes = List<BikeProfile>.from(bikesNotifier.value);
    final index = currentBikes.indexWhere((b) => b.id == id);
    if (index < 0) return;

    final updated = currentBikes[index].copyWith(
      lastServiceOdometerKm: odometerAtServiceKm,
      totalOdometerKm: odometerAtServiceKm > currentBikes[index].totalOdometerKm
          ? odometerAtServiceKm
          : currentBikes[index].totalOdometerKm,
    );

    currentBikes[index] = updated;
    bikesNotifier.value = currentBikes;
    if (activeBikeNotifier.value?.id == id) {
      activeBikeNotifier.value = updated;
    }

    final bikesKey = _keyBikesNow; // v3.62 QA: this rider's key
    final sp = await SharedPreferences.getInstance();
    await _persistBikes(sp, currentBikes, key: bikesKey);
  }

  /// Increments the active bike's odometer after a ride completes.
  Future<void> addTripDistance(double distanceKm) async {
    final active = activeBikeNotifier.value;
    if (active == null || distanceKm <= 0) return;

    final updated = active.copyWith(
      totalOdometerKm: active.totalOdometerKm + distanceKm,
    );
    await saveBike(updated);
  }

  /// Exports the active bike's fuel attributes into a [FuelProfile] for live tracking.
  FuelProfile toFuelProfile() {
    final active = activeBikeNotifier.value;
    if (active == null) {
      return const FuelProfile();
    }
    return FuelProfile(
      capacityL: active.tankCapacityL,
      mileageKmL: active.expectedMileageKmL,
      reserveL: active.reserveCapacityL,
      bufferKm: 15.0,
    );
  }

  Future<void> _persistBikes(SharedPreferences sp, List<BikeProfile> bikes, {String? key}) async {
    final list = bikes.map((b) => jsonEncode(b.toJson())).toList();
    await sp.setStringList(key ?? _keyBikesNow, list);
  }
}
