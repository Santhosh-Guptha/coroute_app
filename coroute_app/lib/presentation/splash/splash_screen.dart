import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/services/session_guard.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../core/widgets/devmonks_branding.dart';
import '../../data/services/auth_service.dart';
import '../../domain/auth/start_route_policy.dart';
import '../account/change_password_screen.dart';
import 'deferred_password_change.dart';
import '../admin/master_admin_dashboard.dart';
import '../auth/access_gate_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../onboarding/welcome_screen.dart';
import '../rider/rider_home_screen.dart';
import '../../data/services/app_version_service.dart';
import '../update/force_update_screen.dart';
import 'package:coroute_app/core/ui/coroute_logo.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart' show osV362On;
import '../onboarding_settings_v362/start_v362_screens.dart';

/// Round 7: the next screen cross-fades in (no slide from a splash).
/// A static logo while the saved session loads. No animation, no polling,
/// no minimum display time: it moves on as soon as the account is known.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _navigateToNext();
  }

  /// Completes when [auth] has finished loading the saved session.
  static Future<void> _authReady(AuthService auth) {
    if (!auth.isLoading) return Future<void>.value();
    final done = Completer<void>();
    void listener() {
      if (auth.isLoading || done.isCompleted) return;
      auth.removeListener(listener);
      done.complete();
    }

    auth.addListener(listener);
    return done.future;
  }

  bool _checkMandatoryUpdate() {
    final versionService = context.read<AppVersionService?>();
    // v3.63: never in front of a ride, an SOS or a crash alarm that is being restored (main.dart _UpdateGate shows it
    // when the ride is over).
    if (versionService != null && versionService.isMandatoryUpdateRequired && !SessionGuard.instance.busy) {
      _navigated = true;
      Navigator.pushReplacement(context, appFadeRoute((_) => const ForceUpdateScreen()));
      return true;
    }
    return false;
  }

  Future<void> _navigateToNext() async {
    if (_navigated) return;
    final auth = context.read<AuthService>();
    await _authReady(auth);
    if (!mounted || _navigated) return;
    // v3.62: a saved session the keystore could not read yet (AuthService already tried for ~10 s) is read again
    // here, on the neutral splash, before anything shows the sign-in screen. A live ride / SOS never waits for it
    // (StartRoutePolicy sends it to Home at once).
    for (var i = 0; i < _unreadRetries; i++) {
      final step = _decide(auth, onboarded: true, retriesLeft: true);
      if (step != StartRoute.wait) break;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || _navigated) return;
      await auth.retrySavedSession();
      if (!mounted || _navigated) return;
    }

    if (_checkMandatoryUpdate()) return;

    // v3.62 audit: never the forced change-password screen in front of a ride / SOS being restored: Home (cockpit)
    // first, the change is asked once the ride is over (DeferredPasswordChange).
    if (StartRoutePolicy.forcedPasswordLater(
      authenticated: auth.isAuthenticated,
      mustChangePassword: auth.mustChangePassword,
      rideBusy: SessionGuard.instance.busy,
    )) {
      DeferredPasswordChange.start(Navigator.of(context, rootNavigator: true), auth);
    } else if (auth.isAuthenticated && auth.mustChangePassword) {
      final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const ChangePasswordScreen(forced: true)));
      if (!mounted || _navigated) return;

      if (_checkMandatoryUpdate()) return;
      if (changed != true) {
        await auth.logout(recordCause: 'forced_password');
        if (!mounted || _navigated) return;

        if (_checkMandatoryUpdate()) return;
        _navigated = true;
        Navigator.pushReplacement(context, appFadeRoute((_) => const AccessGateScreen()));
        return;
      }
    }

    if (auth.isAuthenticated && auth.isMasterAdmin) {
      _navigated = true;
      // One admin console for phones and tablets (it adapts its layout).
      Navigator.pushReplacement(context, appFadeRoute((_) => const MasterAdminDashboard()));
    } else if (auth.isAuthenticated) {
      _navigated = true;
      Navigator.pushReplacement(context, appFadeRoute((_) => const RiderHomeScreen()));
    } else {
      final onboarded = await OnboardingScreen.isDone();
      if (!mounted || _navigated) return;

      if (_checkMandatoryUpdate()) return;
      // v3.62: decided by StartRoutePolicy (pure, tested): a saved session that is still unreadable with a live ride
      // goes to Home (cockpit, SOS), never to Welcome or the sign-in screen.
      final step = _decide(auth, onboarded: onboarded, retriesLeft: false);
      _navigated = true;
      Navigator.pushReplacement(
        context,
        // v3.58: first launch opens the Welcome screen (Get started / I already have an account).
        appFadeRoute((_) => switch (step) {
              StartRoute.home => const RiderHomeScreen(),
              StartRoute.admin => const MasterAdminDashboard(),
              StartRoute.welcome => const WelcomeScreen(),
              StartRoute.signIn || StartRoute.wait => const AccessGateScreen(),
            }),
      );
    }
  }

  /// v3.62: extra keystore reads on the splash (2 s apart) after AuthService's own retries.
  static const int _unreadRetries = 8;

  StartRoute _decide(AuthService auth, {required bool onboarded, required bool retriesLeft}) => StartRoutePolicy.decide(
        authLoading: auth.isLoading,
        authenticated: auth.isAuthenticated,
        isAdmin: auth.isMasterAdmin,
        sessionUnread: auth.sessionUnread,
        unreadRetriesLeft: retriesLeft,
        rideBusy: SessionGuard.instance.busy,
        onboarded: onboarded,
      );

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 6 (board Start_Splash): the new look while redesignV362 is on (from the saved switches); the routing
    // above is the same either way.
    if (osV362On(context)) return const StartSplashV362();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(Space.s24),
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Calm: the logo mark, the name, one line. No frame, no shadow.
                        const CoRouteAppIcon(size: 72, semanticLabel: null),
                        const SizedBox(height: Space.s24),
                        // v3.58 logo: the helmet is the "o" of CoRoute.
                        const CoRouteWordmark(fontSize: 32),
                        const SizedBox(height: Space.s4),
                        Text(
                          AppConstants.appTagline,
                          textAlign: TextAlign.center,
                          style: AppText.body.copyWith(color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: Space.s24),
              child: DevMonksBadge(),
            ),
          ],
        ),
      ),
    );
  }
}
