import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/services/auth_service.dart';
import '../../data/services/session_guard.dart';
import '../../domain/auth/start_route_policy.dart';
import '../account/change_password_screen.dart';
import '../auth/access_gate_screen.dart';

/// v3.62 audit: the forced password change asked AFTER a ride. On a restart mid-ride the splash used to push the
/// forced (not dismissable) change-password screen over the cockpit and the SOS button. Now the splash goes to Home
/// (cockpit) and starts this watch; every [every] it checks whether the ride, SOS, crash countdown and emergency
/// texts are over (SessionGuard.busy) and only then shows the screen, on the root navigator. Declining it signs out
/// as before (splash flow). The splash State is gone by then, so the watch lives here (static, one at a time).
class DeferredPasswordChange {
  DeferredPasswordChange._();

  static Timer? _timer;
  static bool _open = false;

  /// A password change waits for the ride to end.
  static bool get waiting => _timer != null;

  static void start(
    NavigatorState nav,
    AuthService auth, {
    Duration every = const Duration(seconds: 15),
    bool Function()? rideBusy,
  }) {
    _timer?.cancel();
    final busy = rideBusy ?? () => SessionGuard.instance.busy;
    _timer = Timer.periodic(every, (_) => tick(nav, auth, busy));
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One check (public for tests).
  @visibleForTesting
  static Future<void> tick(NavigatorState nav, AuthService auth, bool Function() rideBusy) async {
    if (_open) return;
    if (!nav.mounted || !auth.isAuthenticated || !auth.mustChangePassword) {
      stop(); // signed out, or the password was changed elsewhere
      return;
    }
    if (!StartRoutePolicy.forcedPasswordNow(authenticated: true, mustChangePassword: true, rideBusy: rideBusy())) return;
    stop();
    _open = true;
    try {
      final changed = await nav.push<bool>(MaterialPageRoute<bool>(builder: (_) => const ChangePasswordScreen(forced: true)));
      if (changed == true) return;
      await auth.logout(recordCause: 'forced_password');
      if (nav.mounted) {
        nav.pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => const AccessGateScreen()), (_) => false);
      }
    } finally {
      _open = false;
    }
  }
}
