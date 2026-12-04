// v3.62 (emulator QA: first ride after a fresh install + sign-in, "Start ride and open cockpit" showed the Welcome
// screen over the live ride, no SOS button): the root gate. Cause: the stack was [Welcome, Home] after a sign-in
// that started on Welcome, and the ride start pops to the first route. lib/domain/auth/start_route_policy.dart,
// lib/presentation/auth/signed_in_entry.dart.
import 'dart:convert';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/session_guard.dart';
import 'package:coroute_app/domain/auth/session_policy.dart';
import 'package:coroute_app/domain/auth/start_route_policy.dart';
import 'package:coroute_app/presentation/auth/signed_in_entry.dart';
import 'package:coroute_app/presentation/splash/deferred_password_change.dart';
import 'package:coroute_app/presentation/account/change_password_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keystore that fails the next [failures] reads (Android keystore busy right after a restart).
class _FlakyStorage extends FlutterSecureStorage {
  _FlakyStorage(this.failures);
  int failures;
  int reads = 0;

  @override
  Future<String?> read({
    required String key,
    dynamic iOptions,
    dynamic aOptions,
    dynamic lOptions,
    dynamic webOptions,
    dynamic mOptions,
    dynamic wOptions,
  }) async {
    reads++;
    if (failures > 0) {
      failures--;
      throw Exception('keystore busy');
    }
    return super.read(key: key);
  }
}

http.Client _okMe() => MockClient((req) async {
      if (req.url.path.endsWith('/me')) {
        return http.Response(jsonEncode({'userId': 'rider_1', 'role': AppConstants.riderRole, 'name': 'Asha Rider'}), 200);
      }
      return http.Response('{}', 200);
    });

Future<void> _savedSession() async {
  FlutterSecureStorage.setMockInitialValues({'coroute_jwt': 'jwt_rider_1', 'coroute_refresh': 'rt_rider_1'});
  SharedPreferences.setMockInitialValues({
    AppConstants.keyUserId: 'rider_1',
    AppConstants.keyUserRole: AppConstants.riderRole,
    AppConstants.keyUserName: 'Asha Rider',
  });
}

void main() {
  StartRoute decide({
    bool loading = false,
    bool auth = false,
    bool admin = false,
    bool unread = false,
    bool retries = true,
    bool ride = false,
    bool onboarded = true,
  }) =>
      StartRoutePolicy.decide(
        authLoading: loading,
        authenticated: auth,
        isAdmin: admin,
        sessionUnread: unread,
        unreadRetriesLeft: retries,
        rideBusy: ride,
        onboarded: onboarded,
      );

  group('StartRoutePolicy.decide', () {
    test('waits while the saved session loads', () {
      expect(decide(loading: true), StartRoute.wait);
      expect(decide(loading: true, ride: true), StartRoute.wait);
    });

    test('signed in: Home or the admin console', () {
      expect(decide(auth: true), StartRoute.home);
      expect(decide(auth: true, ride: true, onboarded: false), StartRoute.home);
      expect(decide(auth: true, admin: true), StartRoute.admin);
    });

    test('a saved session the keystore could not read is never sent to sign-in while it can be read again', () {
      expect(decide(unread: true), StartRoute.wait);
      expect(decide(unread: true, onboarded: false), StartRoute.wait);
      expect(decide(unread: true, retries: false), StartRoute.signIn);
    });

    test('ride live + session still unknown: Home (cockpit, SOS), never Welcome or sign-in', () {
      expect(decide(unread: true, ride: true), StartRoute.home);
      expect(decide(unread: true, ride: true, retries: false, onboarded: false), StartRoute.home);
    });

    test('really signed out: Welcome on first launch, else sign-in', () {
      expect(decide(onboarded: false), StartRoute.welcome);
      expect(decide(), StartRoute.signIn);
    });
  });

  group('StartRoutePolicy.welcomeMustYield', () {
    test('signed in (also while a sign-out waits for the ride): Welcome hands over to Home', () {
      expect(StartRoutePolicy.welcomeMustYield(authenticated: true, mustChangePassword: false, rideBusy: false), isTrue);
      expect(StartRoutePolicy.welcomeMustYield(authenticated: true, mustChangePassword: false, rideBusy: true), isTrue);
      expect(StartRoutePolicy.welcomeMustYield(authenticated: true, mustChangePassword: true, rideBusy: true), isTrue);
    });

    test('signed out, or a forced password change outside a ride: Welcome stays', () {
      expect(StartRoutePolicy.welcomeMustYield(authenticated: false, mustChangePassword: false, rideBusy: true), isFalse);
      expect(StartRoutePolicy.welcomeMustYield(authenticated: true, mustChangePassword: true, rideBusy: false), isFalse);
    });
  });

  // v3.62 audit: on a restart mid-ride the forced (not dismissable) change-password screen covered the cockpit and
  // the SOS button. During a ride: Home first, the change is asked when the ride is over.
  group('forced password change and a ride (StartRoutePolicy.forcedPasswordNow / Later)', () {
    test('never in front of a ride, SOS or crash countdown', () {
      expect(StartRoutePolicy.forcedPasswordNow(authenticated: true, mustChangePassword: true, rideBusy: true), isFalse);
      expect(StartRoutePolicy.forcedPasswordLater(authenticated: true, mustChangePassword: true, rideBusy: true), isTrue);
    });

    test('outside a ride it is asked at once, as before', () {
      expect(StartRoutePolicy.forcedPasswordNow(authenticated: true, mustChangePassword: true, rideBusy: false), isTrue);
      expect(StartRoutePolicy.forcedPasswordLater(authenticated: true, mustChangePassword: true, rideBusy: false), isFalse);
    });

    test('nothing to ask when not needed or signed out', () {
      for (final busy in [true, false]) {
        expect(StartRoutePolicy.forcedPasswordNow(authenticated: true, mustChangePassword: false, rideBusy: busy), isFalse);
        expect(StartRoutePolicy.forcedPasswordLater(authenticated: true, mustChangePassword: false, rideBusy: busy), isFalse);
        expect(StartRoutePolicy.forcedPasswordNow(authenticated: false, mustChangePassword: true, rideBusy: busy), isFalse);
        expect(StartRoutePolicy.forcedPasswordLater(authenticated: false, mustChangePassword: true, rideBusy: busy), isFalse);
      }
    });

    testWidgets('DeferredPasswordChange waits for the ride to end, then shows the change', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      final auth = _PwAuth();
      await tester.pumpWidget(ChangeNotifierProvider<AuthService>.value(
        value: auth,
        child: MaterialApp(navigatorKey: navKey, home: const Scaffold(body: Text('cockpit'))),
      ));
      var busy = true;
      await DeferredPasswordChange.tick(navKey.currentState!, auth, () => busy);
      await tester.pumpAndSettle();
      expect(find.byType(ChangePasswordScreen), findsNothing);
      expect(find.text('cockpit'), findsOneWidget);

      busy = false;
      DeferredPasswordChange.tick(navKey.currentState!, auth, () => busy).ignore();
      await tester.pumpAndSettle();
      expect(find.byType(ChangePasswordScreen), findsOneWidget);
      DeferredPasswordChange.stop();
    });
  });

  group('the navigation stack after a sign-in that started on Welcome', () {
    Future<NavigatorState> pumpWelcomeThenLogin(WidgetTester tester) async {
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: key, home: const Text('WELCOME')));
      key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('LOGIN')));
      await tester.pumpAndSettle();
      return key.currentState!;
    }

    testWidgets('regression proof: replacing only the sign-in screen leaves Welcome as the first route', (tester) async {
      final nav = await pumpWelcomeThenLogin(tester);
      nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => const Text('HOME')));
      await tester.pumpAndSettle();
      // "Start ride and open cockpit" (trip_start_sheet.dart) pops to the first route.
      nav.popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('WELCOME'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);
    });

    testWidgets('SignedInStack.replaceAll: the first route is Home, so the ride start lands on the cockpit', (tester) async {
      final nav = await pumpWelcomeThenLogin(tester);
      SignedInStack.replaceAll<void>(nav, MaterialPageRoute<void>(builder: (_) => const Text('HOME')));
      await tester.pumpAndSettle();
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('TRIP PAGE')));
      await tester.pumpAndSettle();
      nav.popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('WELCOME'), findsNothing);
      expect(nav.canPop(), isFalse);
    });
  });

  group('SignedInRedirect (Welcome)', () {
    tearDown(() => SessionGuard.instance.probe = null);

    Future<AuthService> signedInAuth(WidgetTester tester) async {
      await _savedSession();
      final api = ApiClient(httpClient: _okMe(), storage: const FlutterSecureStorage());
      final auth = AuthService(api);
      for (var i = 0; i < 20 && auth.isLoading; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(auth.isAuthenticated, isTrue);
      return auth;
    }

    Widget app(AuthService auth, GlobalKey<NavigatorState> key) => ChangeNotifierProvider<AuthService>.value(
          value: auth,
          child: MaterialApp(
            navigatorKey: key,
            home: SignedInRedirect(home: (_) => const Text('HOME'), child: const Text('WELCOME')),
          ),
        );

    testWidgets('ride live + signed in + Welcome on top: hands over to Home (cockpit), not Welcome', (tester) async {
      final auth = await signedInAuth(tester);
      SessionGuard.instance.probe = () => const RideSafetyState(inConvoy: true, rideActive: true);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(app(auth, key));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('WELCOME'), findsNothing);
      expect(key.currentState!.canPop(), isFalse);
    });

    testWidgets('a screen above Welcome is popped while signed in: Welcome does not stay on screen', (tester) async {
      final auth = await signedInAuth(tester);
      final key = GlobalKey<NavigatorState>();
      // Welcome is below the sign-in screen while the rider signs in: it must not act then.
      await tester.pumpWidget(ChangeNotifierProvider<AuthService>.value(
        value: auth,
        child: MaterialApp(
          navigatorKey: key,
          home: const Text('BASE'),
        ),
      ));
      key.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => SignedInRedirect(home: (_) => const Text('HOME'), child: const Text('WELCOME'))));
      // Welcome pushed while signed in (e.g. an old sign-out path during a ride): it is the top route, so it yields.
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('WELCOME'), findsNothing);
    });

    testWidgets('signed out: Welcome stays', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final auth = AuthService(ApiClient(httpClient: _okMe(), storage: const FlutterSecureStorage()));
      for (var i = 0; i < 20 && auth.isLoading; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      SessionGuard.instance.probe = () => const RideSafetyState(rideActive: true);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(app(auth, key));
      await tester.pumpAndSettle();
      expect(find.text('WELCOME'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);
    });

    testWidgets('Welcome under another screen does not act while that screen is on top', (tester) async {
      final auth = await signedInAuth(tester);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(ChangeNotifierProvider<AuthService>.value(
        value: auth,
        child: MaterialApp(navigatorKey: key, home: const Text('BASE')),
      ));
      // The sign-in screen is pushed in the same frame as Welcome, so Welcome is never the top route.
      key.currentState!
        ..push(MaterialPageRoute<void>(builder: (_) => SignedInRedirect(home: (_) => const Text('HOME'), child: const Text('WELCOME'))))
        ..push(MaterialPageRoute<void>(builder: (_) => const Text('LOGIN')));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);
      // Back from the sign-in screen while signed in: Welcome becomes the top route and hands over to Home.
      key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('WELCOME'), findsNothing);
    });
  });

  group('keystore read failures are retried, never read as "signed out"', () {
    testWidgets('one failed read: ApiClient.init reads again and keeps the session', (tester) async {
      await _savedSession();
      final storage = _FlakyStorage(1);
      final api = ApiClient(httpClient: _okMe(), storage: storage);
      final done = api.init();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await done;
      expect(api.storageReadFailed, isFalse);
      expect(api.hasToken, isTrue);
      expect(storage.reads, greaterThan(1));
    });

    testWidgets('unreadable for every start-up read: sessionUnread, then retrySavedSession signs back in', (tester) async {
      await _savedSession();
      final storage = _FlakyStorage(1000);
      final auth = AuthService(ApiClient(httpClient: _okMe(), storage: storage));
      for (var i = 0; i < 60 && auth.isLoading; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(auth.isLoading, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.sessionUnread, isTrue, reason: 'a failed read is not "nothing saved"');
      // The splash keeps waiting instead of the sign-in screen (no ride), or goes to Home (ride live).
      expect(
          StartRoutePolicy.decide(
              authLoading: false,
              authenticated: false,
              isAdmin: false,
              sessionUnread: auth.sessionUnread,
              unreadRetriesLeft: true,
              rideBusy: false,
              onboarded: true),
          StartRoute.wait);
      storage.failures = 0; // the keystore is back
      expect(await auth.retrySavedSession(), isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.sessionUnread, isFalse);
    });

    testWidgets('nothing saved is not "unread": a real first launch goes to Welcome', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final auth = AuthService(ApiClient(httpClient: _okMe(), storage: const FlutterSecureStorage()));
      for (var i = 0; i < 20 && auth.isLoading; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(auth.sessionUnread, isFalse);
      expect(auth.isAuthenticated, isFalse);
    });
  });
}

/// v3.62 audit: a signed-in rider with a temporary password (only what DeferredPasswordChange reads).
class _PwAuth extends ChangeNotifier implements AuthService {
  @override
  bool get isAuthenticated => true;
  @override
  bool get mustChangePassword => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.isGetter ? null : super.noSuchMethod(invocation);
}
