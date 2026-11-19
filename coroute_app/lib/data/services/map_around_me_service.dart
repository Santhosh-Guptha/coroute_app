import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/map/map_around_me.dart';
import '../../domain/diag/diag_log.dart';
import 'safety_native.dart';
import 'session_guard.dart';
import 'settings_service.dart';
import 'tile_cache_service.dart';

/// v3.64 B15: saves the map around the rider in the background (first sign-in, then monthly or after moving far).
///
/// Checked 20 s after start and on every app resume (at most once an hour); [MapAroundMe.decide] has the rules.
/// Uses only the last known position (no permission prompt; no permission = try later). Stops at once when a ride,
/// an SOS or a crash countdown starts (SessionGuard), when the rider turns the setting off, or on low battery.
class MapAroundMeService with WidgetsBindingObserver {
  MapAroundMeService(this._settings, this._prefetcher, {SharedPreferences? prefs}) : _prefs = prefs { // ignore: prefer_initializing_formals
    WidgetsBinding.instance.addObserver(this);
    SessionGuard.instance.addListener(_onGuard);
    _settings.addListener(_onSettings);
    _startTimer = Timer(const Duration(seconds: 20), () => check().ignore());
  }

  static const String _kLastRun = 'map_around_me_last_run_v1';
  static const String _kLastLat = 'map_around_me_lat_v1';
  static const String _kLastLng = 'map_around_me_lng_v1';

  final SettingsService _settings;
  final TilePrefetcher _prefetcher;
  SharedPreferences? _prefs;
  Timer? _startTimer;
  int _lastCheckMs = 0;
  bool _mine = false; // the prefetcher job running now is ours
  bool _disposed = false;

  Future<SharedPreferences> _p() async => _prefs ??= await SharedPreferences.getInstance();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check().ignore();
  }

  void _onGuard() {
    if (SessionGuard.instance.busy) _stop('safety');
  }

  void _onSettings() {
    if (!_settings.mapAroundMe) _stop('off');
  }

  void _stop(String why) {
    if (_mine && _prefetcher.running) {
      _prefetcher.cancel();
      DiagLog.info(DiagCat.network, 'map_around_me_stop', {'why': why});
    }
  }

  /// Runs the download when it is due and allowed. Safe to call often.
  Future<void> check({bool force = false}) async {
    if (_disposed || _prefetcher.running) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastCheckMs < MapAroundMe.checkEvery.inMilliseconds) return;
    _lastCheckMs = now;
    try {
      final prefs = await _p();
      final perm = await Geolocator.checkPermission();
      Position? pos;
      if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
        pos = await Geolocator.getLastKnownPosition();
      }
      final net = await SafetyNative.networkKind();
      var battery = -1;
      var charging = false;
      try {
        final b = Battery();
        battery = await b.batteryLevel;
        final st = await b.batteryState;
        charging = st == BatteryState.charging || st == BatteryState.full;
      } catch (_) {}
      final d = MapAroundMe.decide(
        enabled: _settings.mapAroundMe,
        nowMs: now,
        lastRunMs: prefs.getInt(_kLastRun) ?? 0,
        lastLat: prefs.getDouble(_kLastLat),
        lastLng: prefs.getDouble(_kLastLng),
        safetyBusy: SessionGuard.instance.busy,
        lat: pos?.latitude,
        lng: pos?.longitude,
        network: net,
        mobileAllowed: _settings.mapAroundMeMobile,
        batteryPct: battery,
        charging: charging,
      );
      if (!d.shouldRun || _disposed || pos == null) return;
      final tiles = MapAroundMe.tiles(pos.latitude, pos.longitude);
      DiagLog.info(DiagCat.network, 'map_around_me_start', {'tiles': tiles.length, 'net': net});
      _mine = true;
      final complete = await _prefetcher.downloadArea(tiles);
      _mine = false;
      if (complete) {
        await prefs.setInt(_kLastRun, DateTime.now().millisecondsSinceEpoch);
        // Coarse (about 1 km) so the stored point is not a home address.
        await prefs.setDouble(_kLastLat, (pos.latitude * 100).roundToDouble() / 100);
        await prefs.setDouble(_kLastLng, (pos.longitude * 100).roundToDouble() / 100);
      }
      DiagLog.info(DiagCat.network, 'map_around_me_end', {'complete': complete, 'saved': _prefetcher.saved});
    } catch (e) {
      _mine = false;
      debugPrint('map around me note: ${e.runtimeType}');
    }
  }

  void dispose() {
    _disposed = true;
    _startTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    SessionGuard.instance.removeListener(_onGuard);
    _settings.removeListener(_onSettings);
    _stop('dispose');
  }
}
