// v3.63 (owner report: a new rider was shown the sign-in screen right after creating the first ride while the ride
// kept running behind it): the app-wide session watcher never shows the sign-in screen while a ride, an SOS, a crash
// countdown, a convoy or emergency texts run, nor while the phone still holds the session token.
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/domain/auth/session_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SessionWatchStep d({bool auth = false, String? user, String? bound, bool ride = false, bool token = false}) =>
      SessionWatch.decide(authenticated: auth, userId: user, boundUserId: bound, rideBusy: ride, tokenHeld: token);

  test('a new signed-in user is bound once', () {
    expect(d(auth: true, user: 'usr_a', token: true), SessionWatchStep.bind);
    expect(d(auth: true, user: 'usr_a', bound: 'usr_a', token: true), SessionWatchStep.none);
    expect(d(auth: true, user: 'usr_b', bound: 'usr_a', token: true), SessionWatchStep.bind);
  });

  test('a real sign-out with nothing running shows the sign-in screen', () {
    expect(d(bound: 'usr_a'), SessionWatchStep.showSignIn);
  });

  test('never the sign-in screen during a ride / SOS / convoy (looks signed out)', () {
    expect(d(bound: 'usr_a', ride: true), SessionWatchStep.wait);
    expect(d(bound: 'usr_a', ride: true, token: true), SessionWatchStep.wait);
  });

  test('a held token (user id missing for a moment) never signs out', () {
    expect(d(bound: 'usr_a', token: true), SessionWatchStep.wait);
  });

  test('nobody bound and signed out: nothing to do (sign-in screens handle themselves)', () {
    expect(d(), SessionWatchStep.none);
    expect(d(ride: true), SessionWatchStep.none);
  });

  test('the gateway codes that end a session are unchanged; others never sign out', () {
    expect(SessionPolicy.actionFor(401, 'SESSION_INVALID', canRefresh: true), SessionAction.end);
    expect(SessionPolicy.actionFor(401, 'TOKEN_EXPIRED', canRefresh: true), SessionAction.refresh);
    for (final c in ['EMAIL_NOT_VERIFIED', 'MFA_REQUIRED', 'RIDE_ACTIVE_ELSEWHERE', 'PROFILE_INCOMPLETE', 'PLAN_REQUIRED', 'NOT_MEMBER']) {
      expect(SessionPolicy.actionFor(401, c, canRefresh: true), SessionAction.none, reason: c);
      expect(SessionPolicy.actionFor(403, c, canRefresh: true), SessionAction.none, reason: c);
    }
    expect(SessionPolicy.actionFor(401, null, canRefresh: true), SessionAction.none);
  });

  group('admin 2-step prompt asked once (MfaPromptGate)', () {
    test('parallel admin calls share one prompt', () async {
      final gate = MfaPromptGate();
      var shown = 0;
      final c = Completer<bool>();
      Future<bool> prompt() { shown++; return c.future; }
      final a = gate.ask(prompt), b = gate.ask(prompt), d2 = gate.ask(prompt);
      expect(gate.prompting, isTrue);
      c.complete(true);
      expect(await Future.wait([a, b, d2]), [true, true, true]);
      expect(shown, 1);
    });

    test('a call sent before the pass comes back MFA_REQUIRED: repeated, no second prompt', () async {
      var now = DateTime(2026, 11, 17, 10);
      final gate = MfaPromptGate(clock: () => now);
      var shown = 0;
      final sentBefore = now.subtract(const Duration(seconds: 1));
      expect(await gate.ask(() async { shown++; return true; }, sentAt: sentBefore), isTrue);
      now = now.add(const Duration(seconds: 2));
      expect(await gate.ask(() async { shown++; return true; }, sentAt: sentBefore), isTrue);
      expect(shown, 1);
      // A call sent after the pass that is still refused: the gateway really wants the code again.
      await gate.ask(() async { shown++; return true; }, sentAt: now);
      expect(shown, 2);
    });

    test('cancel / wrong code: the next call may ask again; a new session resets', () async {
      final gate = MfaPromptGate();
      var shown = 0;
      expect(await gate.ask(() async { shown++; return false; }), isFalse);
      expect(await gate.ask(() async { shown++; throw StateError('x'); }), isFalse);
      expect(shown, 2);
      expect(await gate.ask(() async { shown++; return true; }), isTrue);
      gate.reset();
      await gate.ask(() async { shown++; return true; });
      expect(shown, 4);
    });

    test('sidOf reads the session id of a token', () {
      String jwt(Map<String, dynamic> p) => 'h.${base64Url.encode(utf8.encode(jsonEncode(p))).replaceAll('=', '')}.s';
      expect(SessionPolicy.sidOf(jwt({'sub': 'u', 'sid': 'abc123'})), 'abc123');
      expect(SessionPolicy.sidOf(jwt({'sub': 'u'})), isNull);
      expect(SessionPolicy.sidOf('garbage'), isNull);
      expect(SessionPolicy.sidOf(null), isNull);
    });
  });
}
