import 'dart:io' show Platform;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/diagnostics/device_compatibility.dart';
import '../../domain/diagnostics/device_profile.dart';
import 'api_client.dart';
import 'background_service.dart';
import 'safety_native.dart';

/// v3.64 device info collected by default for support (privacy policy: "App info and performance → Diagnostics").
/// Sent after sign-in / at app start when something changed (or once a week). Never shown in the app, never
/// identifiers. Failures are silent: it is never in the way of the rider.
class DeviceProfileReporter {
  static const _sigKey = 'coroute_device_profile_sig_v364';
  static const _atKey = 'coroute_device_profile_at_v364';
  static bool _running = false;

  static bool _underFlutterTest() {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  static Future<void> report(ApiClient api, {bool forceInTest = false}) async {
    if ((!forceInTest && _underFlutterTest()) || _running || kIsWeb || !api.hasToken) return;
    _running = true;
    try {
      final profile = DeviceProfile.clean(await _collect());
      if (profile.isEmpty) return;
      final sig = DeviceProfile.signature(profile);
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!DeviceProfile.shouldSend(sig: sig, lastSig: prefs.getString(_sigKey), lastSentMs: prefs.getInt(_atKey) ?? 0, nowMs: now)) return;
      await api.post('/me/device-profile', {'profile': profile});
      await prefs.setString(_sigKey, sig);
      await prefs.setInt(_atKey, now);
    } catch (_) {
      // never in the way
    } finally {
      _running = false;
    }
  }

  static Future<T?> _try<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, Object?>> _collect() async {
    final infoF = _try(SafetyNative.deviceInfo);
    final pkgF = _try(PackageInfo.fromPlatform);
    final locF = _try(() => Permission.location.status);
    final alwaysF = _try(() => Permission.locationAlways.status);
    final notifF = _try(() => Permission.notification.status);
    final exemptF = _try(BackgroundService.isIgnoringBatteryOptimizations);
    final saverF = _try(() => Battery().isInBatterySaveMode);
    final fsiF = _try(SafetyNative.canUseFullScreenIntent);
    final info = await infoF;
    final pkg = await pkgF;
    final loc = await locF;
    final always = await alwaysF;
    final notif = await notifF;
    final exempt = await exemptF;
    final saver = await saverF;
    final fsi = await fsiF;
    final view = PlatformDispatcher.instance.views.isEmpty ? null : PlatformDispatcher.instance.views.first;
    final dpr = view?.devicePixelRatio ?? 0;
    final now = DateTime.now();
    String locationLevel() {
      if (always == PermissionStatus.granted) return 'always';
      if (loc == PermissionStatus.granted) return 'whileInUse';
      return DeviceProfile.level(loc?.name);
    }

    return {
      'platform': Platform.isIOS ? 'ios' : 'android',
      'manufacturer': info?.manufacturer,
      'brand': info?.brand,
      'canonicalOem': CanonicalOem.resolve(manufacturer: info?.manufacturer, brand: info?.brand),
      'model': info?.model,
      'osVersion': info?.release.isNotEmpty == true ? info!.release : Platform.operatingSystemVersion.split(' ').first,
      'sdkInt': (info?.sdkInt ?? 0) > 0 ? info!.sdkInt : null,
      'cpuAbi': info?.cpuAbi,
      'hasGyro': info?.hasGyro,
      'hasAccel': info?.hasAccel,
      'appVersion': pkg?.version,
      'appBuild': int.tryParse(pkg?.buildNumber ?? ''),
      'locale': Platform.localeName,
      'timeZone': now.timeZoneName,
      'tzOffsetMin': now.timeZoneOffset.inMinutes,
      'screenWidthDp': dpr > 0 ? view!.physicalSize.width / dpr : null,
      'screenHeightDp': dpr > 0 ? view!.physicalSize.height / dpr : null,
      'pixelRatio': dpr > 0 ? dpr : null,
      'textScale': PlatformDispatcher.instance.textScaleFactor,
      'locationPermission': loc == null ? null : locationLevel(),
      'backgroundLocation': always == null ? null : (always == PermissionStatus.granted ? 'always' : DeviceProfile.level(always.name)),
      'notificationPermission': notif == null ? null : DeviceProfile.level(notif.name),
      'batteryOptimizationExempt': exempt,
      'powerSaveMode': saver,
      'fullScreenIntent': fsi,
    };
  }
}
