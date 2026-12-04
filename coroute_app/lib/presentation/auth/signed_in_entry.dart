import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/services/auth_service.dart';
import '../../data/services/session_guard.dart';
import '../../domain/auth/start_route_policy.dart';
import '../admin/master_admin_dashboard.dart';
import '../rider/rider_home_screen.dart';

/// v3.62 (QA: Welcome showed during the first live ride after a fresh install): the screen a sign-in lands on
/// replaces the WHOLE navigation stack. Before, the sign-in screen only replaced itself, so the stack stayed
/// [Welcome, Home]; every "back to Home" (`popUntil(isFirst)`: Start ride and open cockpit, Join ride, ride
/// invitations, push actions...) then landed on Welcome, with no cockpit and no SOS button on screen.
class SignedInStack {
  SignedInStack._();

  /// Replaces everything under [nav] with [route] (Back cannot return to Welcome or the sign-in screen).
  static Future<T?> replaceAll<T extends Object?>(NavigatorState nav, Route<T> route) =>
      nav.pushAndRemoveUntil<T>(route, (_) => false);

  /// The signed-in start screen: the admin console or rider Home (Home shows the cockpit while a ride is live).
  static Widget homeFor({required bool isAdmin}) => isAdmin ? const MasterAdminDashboard() : const RiderHomeScreen();
}

/// v3.62: wraps a signed-out screen (Welcome). If that screen is ever the one on top while the rider is signed in
/// (a stack left over from an older build, a pop to the first route), it hands over to Home at once: the sign-in
/// pages never sit over a live ride. Nothing happens while another screen is on top of it (the sign-in screen
/// runs its own flow: forced password change, Ready screen).
class SignedInRedirect extends StatefulWidget {
  const SignedInRedirect({super.key, required this.child, this.home});

  final Widget child;

  /// For tests: the screen to hand over to (default [SignedInStack.homeFor]).
  final WidgetBuilder? home;

  @override
  State<SignedInRedirect> createState() => _SignedInRedirectState();
}

class _SignedInRedirectState extends State<SignedInRedirect> {
  bool _leaving = false;

  @override
  Widget build(BuildContext context) {
    AuthService? auth;
    try {
      auth = context.watch<AuthService>();
    } on ProviderNotFoundException catch (_) {
      // Isolated widget tests without the app's providers.
    }
    final route = ModalRoute.of(context); // also rebuilds this when the route becomes the top one again
    if (!_leaving &&
        auth != null &&
        (route == null || route.isCurrent) &&
        StartRoutePolicy.welcomeMustYield(
          authenticated: auth.isAuthenticated,
          mustChangePassword: auth.mustChangePassword,
          rideBusy: SessionGuard.instance.busy,
        )) {
      _leaving = true;
      final isAdmin = auth.isMasterAdmin;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final nav = Navigator.maybeOf(context);
        if (nav == null) return;
        SignedInStack.replaceAll<void>(
          nav,
          MaterialPageRoute<void>(builder: widget.home ?? (_) => SignedInStack.homeFor(isAdmin: isAdmin)),
        );
      });
    }
    return widget.child;
  }
}
