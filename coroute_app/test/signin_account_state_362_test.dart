// v3.62 negative scenarios, part B (sign-in and account state).
//  #19 ride lock: plain words, "Sign in here" asks first then sends the e-mail code, the exact wait when the other
//      phone went silent, the moved-away phone's reason (RIDE_HANDOVER) kept.
//  #21 account deleted / blocked / on hold: the code is kept, the rider's per-rider data is removed after the sign-out
//      (never while an SOS runs), the account screen; a plain expired token still refreshes.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/data/services/account_data_purge.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/session_guard.dart';
import 'package:coroute_app/domain/auth/account_ended.dart';
import 'package:coroute_app/domain/auth/account_flows.dart';
import 'package:coroute_app/domain/auth/session_policy.dart';
import 'package:coroute_app/presentation/auth/access_gate_screen.dart';
import 'package:coroute_app/presentation/auth/account_ended_screen.dart';
import 'package:provider/provider.dart';
import 'package:coroute_app/presentation/auth/ride_lock_dialog.dart';

String jwt(Map<String, dynamic> claims) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part(claims)}.c2ln';
}

Map<String, dynamic> user() => {'userId': 'usr_b362', 'name': 'B Rider', 'email': 'b362@coroute.test', 'role': 'RIDER', 'phone': '+919876543210', 'emergencyContact': '+919000000001', 'emergencyContactName': 'Family'};

const moveMsg = "You're in a ride on another phone. End the ride there, or sign in here to move the ride to this phone.";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('#19 ride lock challenge', () {
    test('reads canMove, the wait and whether the other phone went silent; the wait only when it is real', () {
      final silent = RideLockChallenge.fromResult({
        'code': 'RIDE_ACTIVE_ELSEWHERE', 'error': moveMsg,
        'body': {'device': 'Pixel 7', 'lockToken': 't', 'canMove': true, 'unlocksInSec': 360, 'otherPhoneSilent': true},
      })!;
      expect(silent.title, "You're in a ride on another phone");
      expect(silent.message, moveMsg);
      expect(silent.detail, 'End the ride there, or sign in here to move the ride to this phone.');
      expect(silent.canMove, isTrue);
      final t0 = DateTime(2026, 12, 5, 10);
      expect(silent.waitLeft(t0, t0.add(const Duration(seconds: 60))), 300);
      expect(RideLockChallenge.waitText(300), 'If your other phone stays off, you can sign in here in about 5 min.');
      expect(RideLockChallenge.waitText(301), contains('about 6 min'));
      expect(RideLockChallenge.waitText(30), contains('less than a minute'));
      expect(RideLockChallenge.waitText(0), contains('Try signing in again now'));
      expect(silent.waitLeft(t0, t0.add(const Duration(minutes: 7))), 0);

      final seen = RideLockChallenge.fromResult({
        'code': 'RIDE_ACTIVE_ELSEWHERE', 'error': moveMsg,
        'body': {'device': 'Pixel 7', 'lockToken': 't', 'unlocksInSec': 590, 'otherPhoneSilent': false},
      })!;
      expect(seen.waitLeft(t0, t0), isNull, reason: 'the other phone is still heard: no countdown that keeps resetting');
      expect(RideLockChallenge.waitText(null), isNull);
      // An older gateway (no new fields): moving is offered (the code flow always existed), no wait.
      final old = RideLockChallenge.fromResult({'code': 'RIDE_ACTIVE_ELSEWHERE', 'body': {'lockToken': 't'}})!;
      expect(old.canMove, isTrue);
      expect(old.waitLeft(t0, t0), isNull);
      expect(old.deviceLine, 'The ride is on your other phone.');
    });

    testWidgets('dialog: the wait is shown; "Sign in here" asks first; Cancel sends nothing; Send code sends', (tester) async {
      final c = RideLockChallenge.fromResult({
        'code': 'RIDE_ACTIVE_ELSEWHERE', 'error': moveMsg,
        'body': {'device': 'Pixel 7', 'lockToken': 't', 'canMove': true, 'unlocksInSec': 240, 'otherPhoneSilent': true},
      })!;
      var sent = 0;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) => Scaffold(body: Center(child: TextButton(onPressed: () {
          RideLockDialog.show(ctx, challenge: c, sendCode: () async {
            sent++;
            return (error: null, resendAfterSec: 60, sentTo: 'b***@coroute.test');
          }, verifyCode: (_) async => null);
        }, child: const Text('open'))))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text("You're in a ride on another phone"), findsOneWidget);
      expect(find.text('End the ride there, or sign in here to move the ride to this phone.'), findsOneWidget, reason: 'the title is not repeated');
      expect(find.text('The ride is on Pixel 7.'), findsOneWidget);
      expect(find.byKey(const Key('ride_lock_wait')), findsOneWidget);
      expect(find.textContaining('about 4 min'), findsOneWidget);
      expect(find.byKey(const Key('ride_lock_call_112')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ride_lock_move')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ride_lock_move_confirm')), findsOneWidget);
      expect(find.textContaining('An open SOS stays open'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sent, 0);
      await tester.tap(find.byKey(const Key('ride_lock_move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ride_lock_send')));
      await tester.pumpAndSettle();
      expect(sent, 1);
      expect(find.byKey(const Key('ride_lock_code')), findsOneWidget);
      // Close the dialog so no timer outlives the test.
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });
  });

  group('#21 account deleted / blocked / on hold', () {
    test('only the three account codes are an account end; all of them end the session', () {
      expect(AccountEnded.kindOf('ACCOUNT_GONE'), AccountEndKind.deleted);
      expect(AccountEnded.kindOf('ACCOUNT_BLOCKED'), AccountEndKind.blocked);
      expect(AccountEnded.kindOf('ACCOUNT_ON_HOLD'), AccountEndKind.onHold);
      expect(AccountEnded.kindOf('SESSION_INVALID'), isNull);
      expect(AccountEnded.kindOf('TOKEN_EXPIRED'), isNull);
      expect(AccountEnded.kindOf(null), isNull);
      for (final c in ['ACCOUNT_GONE', 'ACCOUNT_BLOCKED', 'ACCOUNT_ON_HOLD']) {
        expect(SessionPolicy.actionFor(c == 'ACCOUNT_GONE' ? 401 : 403, c, canRefresh: true), SessionAction.end);
      }
      expect(SessionPolicy.actionFor(401, 'TOKEN_EXPIRED', canRefresh: true), SessionAction.refresh);
      expect(AccountEnded.helpMail('help@coroute.test').toString(), startsWith('mailto:help@coroute.test?subject='));
      expect(AccountEnded.helpMail(''), isNull);
    });

    test('purge removes exactly this rider\'s garage, saved places and privacy zones', () async {
      SharedPreferences.setMockInitialValues({
        'coroute_garage_bikes_v1@usr_x': <String>['{"id":"b1"}'],
        'coroute_garage_active_bike_id@usr_x': 'b1',
        'commute_places_v1@usr_x': '[]',
        'private_places_v1@usr_x': '[]',
        'coroute_garage_bikes_v1@usr_other': <String>['{"id":"b2"}'],
        'private_places_v1@usr_other': '[]',
      });
      expect(AccountDataPurge.keysOf('usr_x'), hasLength(4));
      await AccountDataPurge.forgetRider('usr_x');
      final p = await SharedPreferences.getInstance();
      for (final k in AccountDataPurge.keysOf('usr_x')) {
        expect(p.containsKey(k), isFalse, reason: k);
      }
      expect(p.getStringList('coroute_garage_bikes_v1@usr_other'), isNotNull, reason: 'another rider keeps theirs');
      expect(p.getString('private_places_v1@usr_other'), isNotNull);
    });

    Future<(AuthService, ApiClient, List<String>)> signedIn({required SessionGuard guard, required http.Response Function(http.Request) me}) async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(jsonEncode({'token': jwt({'sub': 'usr_b362', 'typ': 'at'}), 'refreshToken': 'rt-login', 'user': user()}), 200);
        }
        if (req.url.path.endsWith('/auth/logout')) return http.Response('{"ok":true}', 200);
        return me(req);
      });
      final api = ApiClient(httpClient: client, storage: const FlutterSecureStorage());
      final auth = AuthService(api, guard: guard);
      await Future.delayed(const Duration(milliseconds: 30));
      final r = await auth.loginRiderWithPassword(identifier: 'b362@coroute.test', password: 'Password#123');
      expect(r['success'], isTrue);
      return (auth, api, calls);
    }

    test('blocked while signed in: signed out with the code and reason, this rider\'s data purged', () async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final (auth, api, _) = await signedIn(
        guard: SessionGuard(),
        me: (_) => http.Response(jsonEncode({'error': 'Your account has been blocked by the administrator.', 'code': 'ACCOUNT_BLOCKED'}), 403),
      );
      await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
      await Future.delayed(const Duration(milliseconds: 20));
      expect(auth.isAuthenticated, isFalse);
      expect(auth.lastSignOutCode, 'ACCOUNT_BLOCKED');
      expect(auth.lastSignOutReason, contains('blocked'));
      expect(purged, ['usr_b362']);
      expect(auth.emergencyContact, isNull);
      auth.clearSignOutReason();
      expect(auth.lastSignOutCode, isNull);
    });

    test('deleted during an SOS: nothing is wiped until the SOS is over, then the sign-out and the purge run', () async {
      var state = const RideSafetyState(sosOrCountdown: true);
      final guard = SessionGuard(probe: () => state, recheck: const Duration(hours: 1));
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final (auth, api, _) = await signedIn(
        guard: guard,
        me: (_) => http.Response(jsonEncode({'error': 'This account no longer exists.', 'code': 'ACCOUNT_GONE'}), 404),
      );
      await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
      await Future.delayed(const Duration(milliseconds: 20));
      expect(auth.isAuthenticated, isTrue, reason: 'never signed out during an SOS');
      expect(auth.emergencyContact, '+919000000001', reason: 'SOS texts still know the contact');
      expect(purged, isEmpty, reason: 'no data removed mid-SOS');
      state = RideSafetyState.idle;
      await guard.check();
      expect(auth.isAuthenticated, isFalse);
      expect(auth.lastSignOutCode, 'ACCOUNT_GONE');
      expect(purged, ['usr_b362']);
      guard.dispose();
    });

    test('a plain refresh (the access token ran out) sends the old token along, works, and nothing is signed out or purged', () async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      String? refreshAuth;
      final (auth, api, _) = await signedIn(guard: SessionGuard(), me: (req) {
        if (req.url.path.endsWith('/auth/refresh')) {
          refreshAuth = req.headers['Authorization'];
          return http.Response(jsonEncode({'token': jwt({'sub': 'usr_b362', 'typ': 'at', 'n': 2}), 'refreshToken': 'rt-2'}), 200);
        }
        return http.Response(jsonEncode(user()), 200);
      });
      expect(await api.refreshSession(), isTrue);
      expect(refreshAuth, startsWith('Bearer '), reason: 'the gateway can tell a deleted account from a plain sign-out');
      expect(api.hasToken, isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(purged, isEmpty);
      expect(auth.lastSignOutCode, isNull);
    });

    test('a refused refresh with ACCOUNT_GONE ends the session as an account end', () async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final (auth, api, _) = await signedIn(guard: SessionGuard(), me: (req) {
        if (req.url.path.endsWith('/auth/refresh')) {
          return http.Response(jsonEncode({'error': 'This account no longer exists.', 'code': 'ACCOUNT_GONE'}), 401);
        }
        return http.Response(jsonEncode(user()), 200);
      });
      expect(await api.refreshSession(), isFalse);
      await Future.delayed(const Duration(milliseconds: 20));
      expect(api.lastSessionEndCode, 'ACCOUNT_GONE');
      expect(auth.isAuthenticated, isFalse);
      expect(auth.lastSignOutCode, 'ACCOUNT_GONE');
      expect(purged, ['usr_b362']);
    });

    test('the ride moved to another phone: a plain session end (not an account end), with its reason kept', () async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      const handover = {'error': 'You signed in on another phone during your ride, so the ride moved there and this phone was signed out.', 'code': 'SESSION_INVALID', 'reason': 'RIDE_HANDOVER'};
      final (auth, api, _) = await signedIn(guard: SessionGuard(), me: (_) => http.Response(jsonEncode(handover), 401));
      await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
      await Future.delayed(const Duration(milliseconds: 20));
      expect(auth.isAuthenticated, isFalse);
      expect(auth.lastSignOutReason, contains('signed in on another phone'));
      expect(api.lastSessionEndReason, 'RIDE_HANDOVER');
      expect(AccountEnded.isAccountEnd(auth.lastSignOutCode), isFalse);
      expect(purged, isEmpty, reason: 'the rider still has an account: their data stays');
    });

    test('the ride moved away during the ride: the waiting notice says so (not a plain "session ended")', () async {
      var state = const RideSafetyState(rideActive: true);
      final guard = SessionGuard(probe: () => state, recheck: const Duration(hours: 1));
      const handover = {'error': 'You signed in on another phone during your ride, so the ride moved there and this phone was signed out.', 'code': 'SESSION_INVALID', 'reason': 'RIDE_HANDOVER'};
      final (auth, api, _) = await signedIn(guard: guard, me: (_) => http.Response(jsonEncode(handover), 401));
      await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
      await Future.delayed(const Duration(milliseconds: 20));
      expect(guard.pending, isTrue);
      expect(auth.isAuthenticated, isTrue, reason: 'safety-only until the ride ends');
      expect(guard.pendingMessage, SignOutPolicy.rideMovedMessage);
      state = RideSafetyState.idle;
      await guard.check();
      expect(auth.isAuthenticated, isFalse);
      expect(guard.endReason, isNull);
      guard.dispose();
    });

    testWidgets('after the sign-out the sign-in screen (where the app lands) opens the account screen once', (tester) async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      late AuthService auth;
      await tester.runAsync(() async {
        final (a, api, _) = await signedIn(
          guard: SessionGuard(),
          me: (_) => http.Response(jsonEncode({'error': 'Your account has been placed on hold by the administrator.', 'code': 'ACCOUNT_ON_HOLD'}), 403),
        );
        auth = a;
        await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
        await Future.delayed(const Duration(milliseconds: 20));
      });
      expect(auth.lastSignOutCode, 'ACCOUNT_ON_HOLD');
      await tester.pumpWidget(ChangeNotifierProvider<AuthService>.value(value: auth, child: const MaterialApp(home: AccessGateScreen())));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account_ended_screen')), findsOneWidget);
      expect(find.text('This account is on hold'), findsOneWidget);
      expect(auth.lastSignOutCode, isNull, reason: 'shown once');
      expect(purged, isEmpty, reason: 'on hold is temporary: the data stays on the phone');
      expect(find.textContaining('stay on this phone for when the account is active again'), findsOneWidget);
    });

    test('purge rule: deleted and blocked remove the data, on hold keeps it', () {
      expect(AccountEnded.purgesData('ACCOUNT_GONE'), isTrue);
      expect(AccountEnded.purgesData('ACCOUNT_BLOCKED'), isTrue);
      expect(AccountEnded.purgesData('ACCOUNT_ON_HOLD'), isFalse);
      expect(AccountEnded.purgesData('SESSION_INVALID'), isFalse);
    });

    test('a purge waiting for an SOS is saved; it is removed once the purge ran', () async {
      var state = const RideSafetyState(sosOrCountdown: true);
      final guard = SessionGuard(probe: () => state, recheck: const Duration(hours: 1));
      AuthService.forgetRiderData = (uid) async {};
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final (_, api, _) = await signedIn(
        guard: guard,
        me: (_) => http.Response(jsonEncode({'error': 'Your account has been blocked by the administrator.', 'code': 'ACCOUNT_BLOCKED'}), 403),
      );
      await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
      await Future.delayed(const Duration(milliseconds: 20));
      final p = await SharedPreferences.getInstance();
      expect(jsonDecode(p.getString(AuthService.pendingPurgeKey)!), {'riderId': 'usr_b362', 'code': 'ACCOUNT_BLOCKED'});
      state = RideSafetyState.idle;
      await guard.check();
      expect(p.getString(AuthService.pendingPurgeKey), isNull);
      guard.dispose();
    });

    test('next start: a saved pending purge waits while a ride / SOS runs, then runs once', () async {
      SharedPreferences.setMockInitialValues({AuthService.pendingPurgeKey: jsonEncode({'riderId': 'usr_gone', 'code': 'ACCOUNT_GONE'})});
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final auth = AuthService(ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage()), guard: SessionGuard());
      await Future.delayed(const Duration(milliseconds: 30));
      var busy = true;
      final run = auth.resumePendingAccountPurge(busy: () => busy, firstWait: const Duration(milliseconds: 10), every: const Duration(milliseconds: 10));
      await Future.delayed(const Duration(milliseconds: 60));
      expect(purged, isEmpty, reason: 'never while a ride / SOS runs');
      busy = false;
      await run;
      expect(purged, ['usr_gone']);
      expect((await SharedPreferences.getInstance()).getString(AuthService.pendingPurgeKey), isNull);
      auth.dispose();
    });

    test('next start: the same rider signed in again (account back): the pending purge is dropped, nothing removed', () async {
      final purged = <String>[];
      AuthService.forgetRiderData = (uid) async => purged.add(uid);
      addTearDown(() => AuthService.forgetRiderData = AccountDataPurge.forgetRider);
      final (auth, _, _) = await signedIn(guard: SessionGuard(), me: (_) => http.Response(jsonEncode(user()), 200));
      final p = await SharedPreferences.getInstance();
      await p.setString(AuthService.pendingPurgeKey, jsonEncode({'riderId': 'usr_b362', 'code': 'ACCOUNT_BLOCKED'}));
      await auth.resumePendingAccountPurge(busy: () => false, firstWait: Duration.zero);
      expect(purged, isEmpty);
      expect(p.getString(AuthService.pendingPurgeKey), isNull);
    });

    testWidgets('account screen: reason, what left the phone, help e-mail, Call 112', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: AccountEndedScreen(
        kind: AccountEndKind.blocked,
        message: 'Your account has been blocked by the administrator.',
        supportEmail: 'help@coroute.test',
        termsUrl: 'https://coroute.example/terms',
      )));
      expect(find.text('This account was blocked'), findsOneWidget);
      expect(find.text('Your account has been blocked by the administrator.'), findsOneWidget);
      expect(find.textContaining('Medical ID stay'), findsOneWidget);
      expect(find.byKey(const Key('account_ended_help')), findsOneWidget);
      expect(find.byKey(const Key('account_ended_terms')), findsOneWidget);
      expect(find.byKey(const Key('account_ended_call_112')), findsOneWidget);
    });
  });
}
