/// v3.62 (emulator QA, first ride after a fresh install: the Welcome screen showed during the live ride, no SOS
/// button on screen): pure rules for which screen the app root may show. Kept free of Flutter so they are tested
/// directly (test/start_route_gate_v362_test.dart).
///
/// The cause that was found: after a first-launch sign-in the stack was [Welcome, Home] (Welcome PUSHED the sign-in
/// screen, which then REPLACED itself with Home), and "Start ride and open cockpit" pops to the first route
/// (`popUntil(isFirst)`, about a dozen callers expect Home there), so Welcome came back on top of the live ride.
/// Fixes: the signed-in screen now replaces the WHOLE stack ([SignedInStack]), and Welcome never stays on screen
/// while the rider is signed in ([welcomeMustYield]). The start-up choice also never shows the sign-in screen while
/// a saved session exists that the keystore could not read yet ([decideStart]).
library;

/// Where the app goes from the splash screen.
enum StartRoute {
  /// Keep the neutral splash (the saved session is still being read).
  wait,

  /// Rider home (it shows the cockpit while a ride is live).
  home,

  /// Admin console.
  admin,

  /// The sign-in screen.
  signIn,

  /// First launch: Welcome (Get started / I already have an account).
  welcome,
}

class StartRoutePolicy {
  StartRoutePolicy._();

  /// [sessionUnread]: a rider is saved on this phone but the keystore read of the token failed (not "nothing
  /// saved"); [unreadRetriesLeft]: the splash may still read it again. [rideBusy]: a ride, SOS, crash countdown,
  /// convoy or pending emergency texts (SessionGuard).
  static StartRoute decide({
    required bool authLoading,
    required bool authenticated,
    required bool isAdmin,
    required bool sessionUnread,
    required bool unreadRetriesLeft,
    required bool rideBusy,
    required bool onboarded,
  }) {
    if (authLoading) return StartRoute.wait;
    if (authenticated) return isAdmin ? StartRoute.admin : StartRoute.home;
    if (sessionUnread) {
      // A live ride / SOS is never held behind the splash: Home (cockpit, SOS) at once. The session stays unread
      // until the next start (SessionWatch never shows the sign-in screen while the ride runs).
      if (rideBusy) return StartRoute.home;
      // Never the sign-in screen for a session that is probably still there: read again first.
      if (unreadRetriesLeft) return StartRoute.wait;
      return StartRoute.signIn;
    }
    return onboarded ? StartRoute.signIn : StartRoute.welcome;
  }

  /// True when a Welcome screen that is on top must hand over to Home: the rider is signed in (also true while a
  /// sign-out waits for the ride to end). A forced password change is left to its own flow, except during a ride.
  static bool welcomeMustYield({
    required bool authenticated,
    required bool mustChangePassword,
    required bool rideBusy,
  }) =>
      authenticated && (!mustChangePassword || rideBusy);

  /// v3.62 audit: the forced password change (an admin issued a temporary password) is a full screen that cannot be
  /// dismissed. On a restart mid-ride it covered the cockpit and the SOS button. It shows now only when nothing
  /// safety related runs; during a ride the app goes to Home first and asks once the ride is over
  /// ([forcedPasswordLater]).
  static bool forcedPasswordNow({
    required bool authenticated,
    required bool mustChangePassword,
    required bool rideBusy,
  }) =>
      authenticated && mustChangePassword && !rideBusy;

  /// True when the forced password change must wait for the ride to end (Home / cockpit first).
  static bool forcedPasswordLater({
    required bool authenticated,
    required bool mustChangePassword,
    required bool rideBusy,
  }) =>
      authenticated && mustChangePassword && rideBusy;
}
