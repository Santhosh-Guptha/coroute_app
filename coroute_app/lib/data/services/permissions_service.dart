import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import 'background_service.dart';
import 'safety_native.dart';
import 'sms_sender.dart';

/// One place for every runtime permission & mandatory device setting CoRoute needs.
class PermissionItem {
  final String key;
  final String title;
  final String reason;
  final bool required;
  final bool granted;

  /// v3.62 permissions QA fix: Android will not show its dialog again (denied for good, or no dialog appeared), so
  /// the screen offers "Open settings" instead of an Allow that does nothing.
  final bool blocked;
  const PermissionItem({
    required this.key,
    required this.title,
    required this.reason,
    required this.required,
    required this.granted,
    this.blocked = false,
  });

  PermissionItem copyWith({bool? granted, bool? blocked}) => PermissionItem(
        key: key,
        title: title,
        reason: reason,
        required: required,
        granted: granted ?? this.granted,
        blocked: blocked ?? this.blocked,
      );
}

class PermissionsService {
  PermissionsService._();
  static const _doneKey = 'coroute_permissions_intro_done';

  static bool get _mobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // v3.62 permissions QA fix: keys whose last ask came back "denied for good" (Android may report plain "denied" on
  // a later status read). Cleared as soon as the permission is granted.
  static final Set<String> _blockedAfterAsk = <String>{};

  static void _noteAsk(String key, {required bool granted, required bool permanentlyDenied}) {
    if (granted) {
      _blockedAfterAsk.remove(key);
    } else if (permanentlyDenied) {
      _blockedAfterAsk.add(key);
    }
  }

  static bool _blockedNow(String key, bool granted, {bool permanentlyDenied = false}) {
    if (granted) {
      _blockedAfterAsk.remove(key);
      return false;
    }
    return permanentlyDenied || _blockedAfterAsk.contains(key);
  }

  static Future<void> markIntroShown() async => (await SharedPreferences.getInstance()).setBool(_doneKey, true);

  static Future<T> _safe<T>(Future<T> future, T fallback) async {
    try {
      return await future.timeout(const Duration(seconds: 2));
    } catch (_) {
      return fallback;
    }
  }

  /// Reads all permissions and essential OS safety settings in parallel for fast auto-checking.
  static Future<List<PermissionItem>> status() async {
    if (!_mobile) return const [];
    final android = Platform.isAndroid;

    final locF = _safe(Permission.locationWhenInUse.status, PermissionStatus.denied);
    final alwaysF = _safe(Permission.locationAlways.status, PermissionStatus.denied);
    final micF = _safe(Permission.microphone.status, PermissionStatus.denied);
    final notifF = _safe(Permission.notification.status, PermissionStatus.denied);
    final btF = _safe(isBluetoothGranted(), false);
    final batteryF = _safe(BackgroundService.isIgnoringBatteryOptimizations(), false);
    final infoF = _safe(SafetyNative.deviceInfo(), DeviceSafetyInfo.unknown);
    final locSvcF = _safe(Geolocator.isLocationServiceEnabled(), true);
    final quickF = android ? _safe(SafetyNative.quickState(), const <String, dynamic>{}) : Future.value(const <String, dynamic>{});
    final smsF = android ? _safe(isSmsGranted(), false) : Future.value(false);
    final canTextF = android ? _safe(SmsComposer.available(), false) : Future.value(false);

    final results = await Future.wait([
      locF,
      alwaysF,
      micF,
      notifF,
      btF,
      batteryF,
      infoF,
      locSvcF,
      quickF,
      smsF,
      canTextF,
    ]);

    final loc = results[0] as PermissionStatus;
    final always = results[1] as PermissionStatus;
    final mic = results[2] as PermissionStatus;
    final notif = results[3] as PermissionStatus;
    final btGranted = results[4] as bool;
    final battery = results[5] as bool;
    final info = results[6] as DeviceSafetyInfo;
    final locServiceOn = results[7] as bool;
    final quick = results[8] as Map<String, dynamic>;
    final sms = results[9] as bool;
    final canText = results[10] as bool;

    final sdk = android ? info.sdkInt : 0;
    final fullScreen = sdk >= 34 ? await _safe(SafetyNative.canUseFullScreenIntent(), true) : true;
    final bgRestricted = android && quick['bgRestricted'] == true;
    final notifRequired = !android || sdk >= 33;
    final isAggressiveOem = android && CanonicalOem.isAggressiveBackground(manufacturer: info.manufacturer, brand: info.brand);

    return [
      if (!locServiceOn)
        const PermissionItem(
          key: 'locationService',
          title: 'Device Location switch',
          reason: 'Turn on your phone Location setting so your group and SOS can find you.',
          required: true,
          granted: false,
        ),
      PermissionItem(
        key: 'location',
        title: 'Location while using the app',
        reason: 'We need your location so your riding group can see your position during an active ride.',
        required: true,
        granted: loc.isGranted,
        blocked: _blockedNow('location', loc.isGranted, permanentlyDenied: loc.isPermanentlyDenied),
      ),
      // Google Play prominent disclosure: what is collected, that it happens when the app is closed
      // or not in use, and why. Shown on the permissions screen before the system prompt.
      PermissionItem(
        key: 'locationAlways',
        title: 'Location in the background',
        reason:
            'CoRoute collects your location to share your live position with your riding group and to send it with an SOS or crash alert, even when the app is closed or not in use. Only during an active ride. Choose "Allow all the time".',
        required: true,
        granted: always.isGranted,
        blocked: _blockedNow('locationAlways', always.isGranted, permanentlyDenied: always.isPermanentlyDenied),
      ),
      PermissionItem(
        key: 'notification',
        title: 'Notifications',
        reason: 'Required to keep background ride tracking alive and show SOS or crash alerts immediately.',
        required: notifRequired,
        granted: notif.isGranted,
        blocked: _blockedNow('notification', notif.isGranted, permanentlyDenied: notif.isPermanentlyDenied),
      ),
      if (bgRestricted)
        const PermissionItem(
          key: 'bgRestricted',
          title: 'Allow background activity',
          reason: 'Background use is restricted on your phone. Enable background activity so tracking stays alive.',
          required: true,
          granted: false,
        ),
      if (android)
        PermissionItem(
          key: 'battery',
          title: 'Unrestricted battery use',
          reason: isAggressiveOem
              ? '${info.manufacturer.isNotEmpty ? info.manufacturer : 'Your phone'} battery optimization stops background tracking on long rides.'
              : 'Stops the phone from closing CoRoute during long rides.',
          required: false,
          granted: battery,
        ),
      PermissionItem(
        key: 'microphone',
        title: 'Microphone',
        reason: 'Used only when you turn Voice mic on for group talk.',
        required: false,
        granted: mic.isGranted,
        blocked: _blockedNow('microphone', mic.isGranted, permanentlyDenied: mic.isPermanentlyDenied),
      ),
      PermissionItem(
        key: 'bluetooth',
        title: 'Bluetooth',
        reason: 'Connects to handlebar remotes, helmet headsets, airbag vests, and the offline mesh.',
        required: false,
        granted: btGranted,
        blocked: _blockedNow('bluetooth', btGranted),
      ),
      // 3.57 phone-first emergency texts. The reason is the prominent disclosure (the permissions
      // screen also opens the one-screen disclosure before the system prompt).
      if (canText)
        PermissionItem(
          key: 'sms',
          title: 'Emergency texts',
          reason: emergencyTextsDisclosure,
          required: false,
          granted: sms,
          blocked: _blockedNow('sms', sms),
        ),
      if (sdk >= 34)
        PermissionItem(
          key: 'fullScreen',
          title: 'Alarm on the lock screen',
          reason: 'Shows the crash alarm over the lock screen, so you can cancel it without unlocking.',
          required: false,
          granted: fullScreen,
        ),
    ];
  }

  /// Requests one permission or opens the relevant OS setting. Returns current granted state.
  ///
  /// v3.62 permissions QA fix: [openSettingsWhenBlocked] false (the permissions screen) does not jump to the settings
  /// page when Android says "denied for good"; the screen offers "Open settings" on the row instead. Every other
  /// caller keeps the old jump. The screen also wraps this in a PermissionAskGuard, because the plugin future can
  /// stay open for good.
  static Future<bool> request(String key, {bool openSettingsWhenBlocked = true}) async {
    if (!_mobile) return true;
    Future<void> blockedFor(String k, PermissionStatus r) async {
      _noteAsk(k, granted: r.isGranted, permanentlyDenied: r.isPermanentlyDenied);
      if (r.isPermanentlyDenied && openSettingsWhenBlocked) await openSettingsFor(k);
    }
    switch (key) {
      case 'locationService':
        if (Platform.isAndroid && await SafetyNative.openLocationSettings()) {
          return await _safe(Geolocator.isLocationServiceEnabled(), false);
        }
        await _safe(Geolocator.openLocationSettings(), false);
        return await _safe(Geolocator.isLocationServiceEnabled(), false);
      case 'bgRestricted':
        await SafetyNative.openAppBatterySettings();
        final quick = await SafetyNative.quickState();
        return quick['bgRestricted'] != true;
      case 'location':
        final r = await Permission.locationWhenInUse.request();
        _noteAsk(key, granted: r.isGranted, permanentlyDenied: r.isPermanentlyDenied);
        return r.isGranted;
      case 'locationAlways':
        // Android needs "while in use" first; the second request shows the "all the time" option.
        if (!(await Permission.locationWhenInUse.status).isGranted) await Permission.locationWhenInUse.request();
        await blockedFor(key, await Permission.locationAlways.request());
        // Immediately re-check actual status from the OS; never assume granted just because settings was opened
        return (await Permission.locationAlways.status).isGranted;
      case 'microphone':
        await blockedFor(key, await Permission.microphone.request());
        return (await Permission.microphone.status).isGranted;
      case 'notification':
        // Blocked for good: CoRoute's own notification page (Android), not the app settings root ([openSettingsFor]).
        await blockedFor(key, await Permission.notification.request());
        return (await Permission.notification.status).isGranted;
      case 'bluetooth':
        if (Platform.isAndroid) {
          try {
            final statuses = await <Permission>[
              Permission.bluetoothConnect,
              Permission.bluetoothScan,
              Permission.bluetoothAdvertise,
            ].request();
            final ok = await isBluetoothGranted();
            final blocked = statuses.values.any((s) => s.isPermanentlyDenied);
            _noteAsk(key, granted: ok, permanentlyDenied: blocked);
            if (blocked && openSettingsWhenBlocked) await openAppSettings();
            return ok;
          } catch (_) {
            await blockedFor(key, await Permission.bluetooth.request());
            return (await Permission.bluetooth.status).isGranted;
          }
        }
        await blockedFor(key, await Permission.bluetooth.request());
        return (await Permission.bluetooth.status).isGranted;
      case 'battery':
        await BackgroundService.requestIgnoreBatteryOptimizations();
        return BackgroundService.isIgnoringBatteryOptimizations();
      case 'sms':
        // 3.57: SEND_SMS, asked only after the in-app disclosure ([emergencyTextsDisclosure],
        // EmergencyTextsDisclosure). Denied: the SOS text opens in the messages app instead.
        if (!Platform.isAndroid) return false;
        await blockedFor(key, await Permission.sms.request());
        return isSmsGranted();
      case 'fullScreen':
        // A system page: the result is read again when the rider comes back.
        if (await SafetyNative.canUseFullScreenIntent()) return true;
        await SafetyNative.openFullScreenIntentSettings();
        return SafetyNative.canUseFullScreenIntent();
    }
    return false;
  }

  /// v3.62 permissions QA fix: the page where the rider can turn [key] on by hand when Android will not ask again.
  /// Notifications go to CoRoute's own notification page (Android); system-page items reopen their page.
  static Future<void> openSettingsFor(String key) async {
    if (!_mobile) return;
    try {
      switch (key) {
        case 'notification':
          if (Platform.isAndroid && await SafetyNative.openNotificationSettings()) return;
        case 'locationService':
          if (Platform.isAndroid && await SafetyNative.openLocationSettings()) return;
          await Geolocator.openLocationSettings();
          return;
        case 'bgRestricted':
          await SafetyNative.openAppBatterySettings();
          return;
        case 'battery':
          await BackgroundService.requestIgnoreBatteryOptimizations();
          return;
        case 'fullScreen':
          await SafetyNative.openFullScreenIntentSettings();
          return;
      }
      await openAppSettings();
    } catch (_) {
      // Nothing to open on this phone; the screen re-reads the status on return either way.
    }
  }

  /// Immediately walks through every missing mandatory permission in sequence.
  static Future<List<PermissionItem>> requestAllRequired() async {
    if (!_mobile) return const [];
    var items = await status();
    for (final p in items.where((x) => x.required && !x.granted)) {
      // Skip system-settings-only items in the batch loop if runtime prompts haven't been granted yet,
      // or invoke them cleanly in order.
      await request(p.key);
    }
    items = await status();
    return items;
  }

  /// True when everything mandatory for safe riding is granted.
  static Future<bool> coreGranted() async {
    if (!_mobile) return true;
    final items = await status();
    return items.where((p) => p.required).every((p) => p.granted);
  }

  static Future<bool> isLocationGranted() async {
    if (!_mobile) return true;
    return (await Permission.locationWhenInUse.status).isGranted;
  }

  static Future<bool> isLocationAlwaysGranted() async {
    if (!_mobile) return true;
    return (await Permission.locationAlways.status).isGranted;
  }

  static Future<bool> isMicrophoneGranted() async {
    if (!_mobile) return true;
    return (await Permission.microphone.status).isGranted;
  }

  static Future<bool> isBluetoothGranted() async {
    if (!_mobile) return true;
    if (Platform.isAndroid) {
      try {
        final connect = (await Permission.bluetoothConnect.status).isGranted;
        final scan = (await Permission.bluetoothScan.status).isGranted;
        final advertise = (await Permission.bluetoothAdvertise.status).isGranted;
        return connect && scan && advertise;
      } catch (_) {
        return (await Permission.bluetooth.status).isGranted;
      }
    }
    return (await Permission.bluetooth.status).isGranted;
  }

  /// 3.57 prominent disclosure for SEND_SMS (Google Play): what, when, and the carrier charges.
  static const String emergencyTextsDisclosure =
      'CoRoute sends a text from your phone to your emergency contacts when you raise an SOS or after a crash alarm, '
      "even if you can't touch the phone. Normal SMS charges from your carrier apply.";

  /// SEND_SMS is granted (Android only; the manifest declares no other SMS permission, so
  /// permission_handler's SMS group asks for SEND_SMS alone).
  static Future<bool> isSmsGranted() async {
    if (!_mobile || !Platform.isAndroid) return false;
    try {
      return (await Permission.sms.status).isGranted;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isNotificationGranted() async {
    if (!_mobile) return true;
    return (await Permission.notification.status).isGranted;
  }

  /// Immediately checks actual permission state from the OS for a specific key.
  /// Never assumes granted just because settings or a system dialog was opened.
  static Future<bool> isPermissionGranted(String key) async {
    if (!_mobile) return true;
    switch (key) {
      case 'location':
        return isLocationGranted();
      case 'locationAlways':
        return isLocationAlwaysGranted();
      case 'microphone':
        return isMicrophoneGranted();
      case 'bluetooth':
        return isBluetoothGranted();
      case 'notification':
        return isNotificationGranted();
      case 'battery':
        return BackgroundService.isIgnoringBatteryOptimizations();
      case 'sms':
        return isSmsGranted();
      case 'fullScreen':
        return Platform.isAndroid ? await SafetyNative.canUseFullScreenIntent() : true;
      default:
        return false;
    }
  }
}
