/// v3.64 device info sent to the gateway by default for support (POST /me/device-profile). Never shown in the app.
///
/// Only a fixed set of descriptive fields; NO identifiers (no IMEI, serial, Android ID, advertising id, phone
/// number, contacts or app list). The gateway whitelists again on arrival (gateway/src/device_profile.js).
/// Pure (no Flutter) so it is tested without the SDK.
class DeviceProfile {
  static const allowedKeys = {
    'platform', 'manufacturer', 'brand', 'canonicalOem', 'model', 'osVersion', 'sdkInt', 'appVersion', 'appBuild', 'cpuAbi', 'locale',
    'timeZone', 'tzOffsetMin', 'screenWidthDp', 'screenHeightDp', 'pixelRatio', 'textScale',
    'locationPermission', 'notificationPermission', 'backgroundLocation',
    'batteryOptimizationExempt', 'powerSaveMode', 'hasGyro', 'hasAccel', 'fullScreenIntent', 'compatStatus',
  };

  /// Drops unknown keys, nulls and empty strings; rounds doubles. The result is what is sent.
  static Map<String, Object> clean(Map<String, Object?> raw) {
    final out = <String, Object>{};
    raw.forEach((k, v) {
      if (!allowedKeys.contains(k) || v == null) return;
      if (v is String) {
        final s = v.trim();
        if (s.isEmpty) return;
        out[k] = s.length > 60 ? s.substring(0, 60) : s;
      } else if (v is double) {
        if (v.isFinite) out[k] = (v * 100).roundToDouble() / 100;
      } else if (v is int || v is bool) {
        out[k] = v;
      }
    });
    return out;
  }

  /// A stable fingerprint of the profile so it is sent only when something changed (or once a week).
  static String signature(Map<String, Object> p) {
    final keys = p.keys.toList()..sort();
    return keys.map((k) => '$k=${p[k]}').join('|');
  }

  static const resendAfter = Duration(days: 7);

  static bool shouldSend({required String sig, String? lastSig, int lastSentMs = 0, required int nowMs}) =>
      sig != lastSig || nowMs - lastSentMs > resendAfter.inMilliseconds;

  /// permission_handler-style status names mapped to the gateway's levels.
  static String level(String? status) {
    switch (status) {
      case 'granted':
        return 'granted';
      case 'denied':
        return 'denied';
      case 'permanentlyDenied':
        return 'deniedForever';
      case 'restricted':
        return 'restricted';
      case 'limited':
        return 'limited';
      case 'provisional':
        return 'provisional';
      default:
        return 'unknown';
    }
  }
}
