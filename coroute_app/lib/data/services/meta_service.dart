import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import '../../domain/update/update_policy.dart';
import 'api_client.dart';

/// Server-provided app metadata: minimum supported build, links, compatibility rules and support contact.
class AppMeta {
  final int minBuild;
  final int latestBuild;
  final String downloadUrl;
  final String privacyUrl;
  final String termsUrl;
  final String supportEmail;
  final bool googleSignIn;
  final bool guardianPersonal;
  final DeviceCompatConfig deviceCompat;

  /// v3.63: the admin's note for the update screen / banner ('' = the plain default text).
  final String updateMessage;
  const AppMeta({
    required this.minBuild,
    required this.latestBuild,
    required this.downloadUrl,
    required this.privacyUrl,
    required this.termsUrl,
    required this.supportEmail,
    required this.googleSignIn,
    this.guardianPersonal = false,
    this.deviceCompat = DeviceCompatConfig.empty,
    this.updateMessage = '',
  });

  factory AppMeta.fromJson(Map<String, dynamic> j) => AppMeta(
        minBuild: (j['minBuild'] as num?)?.toInt() ?? 0,
        latestBuild: (j['latestBuild'] as num?)?.toInt() ?? 0,
        downloadUrl: j['downloadUrl']?.toString() ?? '',
        privacyUrl: j['privacyUrl']?.toString() ?? '',
        termsUrl: j['termsUrl']?.toString() ?? '',
        supportEmail: j['supportEmail']?.toString() ?? '',
        googleSignIn: j['googleSignIn'] == true,
        guardianPersonal: j['guardianPersonal'] == true,
        deviceCompat: j['deviceCompat'] is Map
            ? DeviceCompatConfig.fromJson(Map<String, dynamic>.from(j['deviceCompat'] as Map))
            : DeviceCompatConfig.empty,
        updateMessage: j['updateMessage']?.toString() ?? '',
      );
}

class MetaService extends ChangeNotifier {
  MetaService(this._api);
  final ApiClient _api;

  /// Version and build number of this binary, read from the installed
  /// package (pubspec `version: x.y.z+N`) by [readPackageInfo] before the
  /// app starts. 0 means unknown, and an unknown build is never blocked.
  static int currentBuild = 0;
  static String currentVersion = '';

  static Future<void> readPackageInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      currentVersion = info.version;
      currentBuild = int.tryParse(info.buildNumber) ?? 0;
      ApiClient.appBuild = currentBuild;
    } catch (_) {
      // Leave unknown.
    }
  }

  AppMeta? _meta;
  bool _loaded = false;

  AppMeta? get meta => _meta;
  bool get loaded => _loaded;
  bool get updateRequired => currentBuild > 0 && _meta != null && _meta!.minBuild > currentBuild;
  bool get updateAvailable => currentBuild > 0 && _meta != null && _meta!.latestBuild > currentBuild;

  int _lastLoadMs = 0;
  int get lastLoadMs => _lastLoadMs;
  bool _loading = false;

  /// Hook invoked whenever `/meta` returns updated device compatibility rules.
  void Function(DeviceCompatConfig)? onCompatConfig;

  /// v3.63: asks the server again when due (on return to the app after 10 min, otherwise every 6 h), so an update
  /// rule the admin sets reaches phones that stay open for days. Never throws, never blocks.
  Future<void> refreshIfDue({bool resumed = false}) async {
    if (_loading) return;
    if (!UpdatePolicy.shouldRecheck(lastCheckMs: _lastLoadMs, nowMs: DateTime.now().millisecondsSinceEpoch, resumed: resumed)) return;
    await load();
  }

  static const String _compatCacheKey = 'coroute_device_compat_cache_v1';

  Future<void> load() async {
    _loading = true;
    _lastLoadMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final res = await _api.get('/meta', timeout: const Duration(seconds: 6));
      if (res is Map) {
        _meta = AppMeta.fromJson(Map<String, dynamic>.from(res));
        if (res['deviceCompat'] is Map) {
          onCompatConfig?.call(_meta!.deviceCompat);
          SharedPreferences.getInstance()
              .then((p) => p.setString(_compatCacheKey, jsonEncode(res['deviceCompat'])))
              .catchError((_) => false);
        }
      }
    } catch (e) {
      debugPrint('meta note: $e'); // offline: never block the app on this
    } finally {
      _loading = false;
      _loaded = true;
      notifyListeners();
    }
  }
}
