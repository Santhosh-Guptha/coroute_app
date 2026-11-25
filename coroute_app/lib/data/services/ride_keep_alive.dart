import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// v3.57.4 "keep the ride alive when CoRoute is swiped away" (docs/patches/keep_ride_alive/).
///
/// The native side (RideKeepAlive.kt in the patch) keeps the app's Flutter engine when the screen is closed
/// during a live ride, so GPS, the group link and crash detection go on without the screen. This class only
/// tells it when a ride is live. Without the native patch the channel does not exist: [engineKept] stays
/// false and the app behaves exactly as before (the ride service's tracking watchdog then warns the rider).
class RideKeepAlive {
  RideKeepAlive._();

  static const MethodChannel _channel = MethodChannel('coroute/ride_keepalive');
  static bool _kept = false;
  static bool _unsupported = false; // this build has no native side: asked once, never again
  static bool? _lastAsked;

  /// The native side confirmed it keeps the engine for the live ride.
  static bool get engineKept => _kept;

  @visibleForTesting
  static set debugKept(bool v) => _kept = v;

  /// [on]: a ride is live (true) or over (false). Never throws.
  static Future<void> set(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _kept = false;
      return;
    }
    if (_unsupported || _lastAsked == on) return;
    _lastAsked = on;
    try {
      final ok = await _channel.invokeMethod<bool>('set', <String, bool>{'on': on});
      _kept = on && ok == true;
    } on MissingPluginException {
      _kept = false;
      _unsupported = true; // no native support in this build
    } catch (_) {
      _kept = false;
      _lastAsked = null; // asked again next time
    }
  }
}
