// v3.62 QA fixes (4 Dec 2026): "Who sees what" saves one at a time and a refused save puts back only its own switch;
// the profile pieces (stat, pill, highlight, ride tile) answer a TalkBack double-tap; the privacy screen shows its
// title once and offers Retry when the choices could not be loaded.
import 'dart:async';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/device_diagnostic_service.dart';
import 'package:coroute_app/domain/notify/safety_channel_check.dart';
import 'package:coroute_app/domain/safety/emergency_contact_check.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/domain/net/offline_policy.dart';
import 'package:coroute_app/domain/profile/profile_grid_v362.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_compat_gate.dart';
import 'package:coroute_app/presentation/trip_planner/trip_planner_screen.dart';
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_insta_v362.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_privacy_v362_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/new_screens_off.dart';

/// Answers GET /me/profile at once; each PATCH /me/privacy waits for the test to finish it.
class _SlowApi extends ApiClient {
  final List<Completer<void>> pending = [];
  final List<Map<String, Object?>> bodies = [];
  bool profileFails = false;
  int profileReads = 0;

  @override
  bool get hasToken => true;

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) async {
    if (path.startsWith('/me/profile')) {
      profileReads++;
      if (profileFails) throw Exception('offline');
      return {
        'ok': true,
        'profile': {'username': 'asha_rides', 'name': 'Asha', 'publicLeaderboard': true, 'discoverable': true},
      };
    }
    return {'ok': true, 'friends': [], 'incoming': [], 'outgoing': [], 'blocked': []};
  }

  @override
  Future<dynamic> patch(String path, Object? body) async {
    bodies.add(Map<String, Object?>.from(body as Map));
    final c = Completer<void>();
    pending.add(c);
    await c.future;
    return queued ? {'ok': true, 'queued': true, 'offline': true, 'pendingId': 'p${pending.length}'} : {'ok': true};
  }

  /// Answers PATCHes as the offline queue does (kept for later, not acknowledged).
  bool queued = false;
}

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('FriendsService.setShare', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('a refused save puts back only its own switch, never a later one that saved', () async {
      final api = _SlowApi();
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      expect(svc.profile, isNotNull);

      final base = svc.profile!.share;
      final a = svc.setShare(base.withItem(FriendItem.garage, false));
      final b = svc.setShare(svc.profile!.share.withItem(FriendItem.patches, false));
      // Both show at once.
      expect(svc.profile!.share.on(FriendItem.garage), isFalse);
      expect(svc.profile!.share.on(FriendItem.patches), isFalse);
      await _flush();
      expect(api.pending.length, 1, reason: 'one save at a time');

      // The first save is refused.
      api.pending.first.completeError(const ApiException(400, 'Refused.', 'BAD_SHARE'));
      expect(await a, 'Refused.');
      expect(svc.profile!.share.on(FriendItem.garage), isTrue, reason: 'its own switch goes back');
      expect(svc.profile!.share.on(FriendItem.patches), isFalse, reason: 'the later switch is kept');

      // The second save sends the latest set (garage back on, patches off) and succeeds.
      await _flush();
      expect(api.pending.length, 2);
      final sent = api.bodies.last['friendsSee'] as Map;
      expect(sent['garage'], isTrue);
      expect(sent['patches'], isFalse);
      api.pending.last.complete();
      expect(await b, isNull);
      expect(svc.profile!.share.on(FriendItem.patches), isFalse);
      svc.dispose();
    });

    test('a refused bio switch puts back only the bio', () async {
      final api = _SlowApi();
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      final a = svc.setShare(svc.profile!.share.withBioPublic(false));
      final b = svc.setShare(svc.profile!.share.withItem(FriendItem.clubs, false));
      await _flush();
      api.pending.first.completeError(Exception('offline'));
      expect(await a, 'Could not save. Check your connection.');
      expect(svc.profile!.share.bioPublic, isTrue);
      expect(svc.profile!.share.on(FriendItem.clubs), isFalse);
      await _flush();
      api.pending.last.complete();
      expect(await b, isNull);
      svc.dispose();
    });

    // v3.62 review: a refused save puts its switches back to what the server last acknowledged, not to the values
    // before the tap (a later save may have stored them already).
    test('A: taps A, B, C; save 2 stores C; save 3 refused: C stays as the server has it', () async {
      final api = _SlowApi();
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      final s1 = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, false)); // A
      svc.setShare(svc.profile!.share.withItem(FriendItem.patches, false)).ignore(); // B
      svc.setShare(svc.profile!.share.withItem(FriendItem.clubs, false)).ignore(); // C
      await _flush();
      expect(api.pending.length, 1);
      api.pending[0].complete(); // save 1 (A) stored
      expect(await s1, isNull);
      await _flush();
      expect(api.pending.length, 2);
      expect((api.bodies[1]['friendsSee'] as Map)['clubs'], isFalse, reason: 'save 2 carries C');
      // A later tap (D) after save 2 took its body.
      final s4 = svc.setShare(svc.profile!.share.withItem(FriendItem.riderScore, false));
      api.pending[1].complete(); // save 2 (A, B, C) stored
      await _flush();
      // Save 3 sends D; it is refused.
      expect(api.pending.length, 3);
      expect((api.bodies[2]['friendsSee'] as Map)['riderScore'], isFalse);
      api.pending[2].completeError(const ApiException(400, 'Refused.', 'BAD_SHARE'));
      await _flush();
      expect(svc.profile!.share.on(FriendItem.clubs), isFalse, reason: 'C stays as the server has it (off)');
      expect(svc.profile!.share.on(FriendItem.patches), isFalse);
      expect(svc.profile!.share.on(FriendItem.riderScore), isTrue, reason: 'only the refused change goes back');
      // Save 4 (equal to the server's set after the put-back) changes nothing.
      if (api.pending.length > 3) api.pending[3].complete();
      expect(await s4, isNull);
      expect(svc.profile!.share.on(FriendItem.clubs), isFalse);
      svc.dispose();
    });

    test('A: a save equal to the last body sent is not sent again', () async {
      final api = _SlowApi();
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      final s1 = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, false));
      final s2 = svc.setShare(svc.profile!.share.withItem(FriendItem.patches, false));
      final s3 = svc.setShare(svc.profile!.share.withItem(FriendItem.clubs, false));
      await _flush();
      api.pending[0].complete();
      await _flush();
      api.pending[1].complete(); // carries A, B and C
      expect(await s1, isNull);
      expect(await s2, isNull);
      expect(await s3, isNull);
      expect(api.bodies.length, 2, reason: 'save 3 had nothing new');
      expect(svc.profile!.share.on(FriendItem.clubs), isFalse);
      svc.dispose();
    });

    test('B: a switch toggled twice while offline (saves fail) ends as the server has it', () async {
      final api = _SlowApi();
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      final off = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, false));
      final on = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, true));
      await _flush();
      api.pending[0].completeError(Exception('offline'));
      expect(await off, isNotNull);
      await _flush();
      for (final c in api.pending.skip(1)) {
        c.completeError(Exception('offline'));
      }
      await on;
      expect(svc.profile!.share.on(FriendItem.garage), isTrue, reason: 'the server never changed: on');
      svc.dispose();
    });

    test('B: a switch toggled twice while offline (saves queued) sends the final value last', () async {
      final api = _SlowApi()..queued = true;
      final svc = FriendsService(api, autoStart: false);
      await svc.refreshProfile();
      final off = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, false));
      final on = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, true));
      await _flush();
      api.pending[0].complete();
      expect(await off, isNull);
      await _flush();
      expect(api.pending.length, 2, reason: 'the queued "off" is followed by "on" (never skipped)');
      api.pending[1].complete();
      expect(await on, isNull);
      expect((api.bodies.last['friendsSee'] as Map)['garage'], isTrue);
      expect(svc.profile!.share.on(FriendItem.garage), isTrue);
      svc.dispose();
    });
  });

  group('profile pieces: TalkBack double-tap reaches the tap', () {
    Future<void> pump(WidgetTester tester, Widget child) async {
      AppTheme.use(AppPalette.light);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.themeFor(AppPalette.light),
        home: Scaffold(body: Center(child: child)),
      ));
    }

    void expectTap(WidgetTester tester, Finder f, int Function() taps) {
      final node = tester.getSemantics(f);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      final before = taps();
      tester.binding.pipelineOwner.semanticsOwner!.performAction(node.id, SemanticsAction.tap);
      expect(taps(), before + 1);
    }

    testWidgets('stat, pill, highlight and ride tile', (tester) async {
      final handle = tester.ensureSemantics();
      var n = 0;
      await pump(
        tester,
        SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(children: [
              ProfileHeaderV362(
                avatar: const ProfileAvatarRingV362(label: 'AR'),
                stats: const [ProfileStat('rides', 'Rides', '63')],
                onStat: {'rides': () => n++},
              ),
              ProfilePillV362(key: const Key('t_pill'), text: 'Level 3', onTap: () => n++),
              ProfileHighlightV362(key: const Key('t_hl'), label: 'Patch', semanticLabel: 'Patch highlight', icon: Icons.star, onTap: () => n++),
              SizedBox(width: 120, child: ProfileRideTileV362(key: const Key('t_tile'), title: 'Sunday run', km: 42, date: '1 Dec', onTap: () => n++)),
            ]),
          ),
        ),
      );
      expectTap(tester, find.byKey(const Key('pf_stat_rides')), () => n);
      expectTap(tester, find.byKey(const Key('t_pill')), () => n);
      expectTap(tester, find.byKey(const Key('t_hl')), () => n);
      expectTap(tester, find.byKey(const Key('t_tile')), () => n);
      handle.dispose();
    });
  });

  group('Who sees what screen', () {
    Future<_SlowApi> pump(WidgetTester tester, {required bool profileFails}) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      AppTheme.use(AppPalette.light);
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FeatureFlagsService.instance = null;
      final ff = FeatureFlagsService(ApiClient(), autoStart: false)
        ..applyPayload({'flags': {...newScreensOff, FeatureFlagsService.redesignV362Flag: true}, 'updatedAt': 1}, persist: false);
      final api = _SlowApi()..profileFails = profileFails;
      final friends = FriendsService(api, autoStart: false);
      await tester.runAsync(friends.refreshProfile);
      addTearDown(friends.dispose);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
          ChangeNotifierProvider<FriendsService>.value(value: friends),
        ],
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const ProfilePrivacyV362Screen()),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      return api;
    }

    testWidgets('the title shows once (no hero repeating it); its line is the subtitle', (tester) async {
      await pump(tester, profileFails: false);
      expect(find.text(ProfilePrivacyV362Screen.title), findsOneWidget);
      expect(find.textContaining('Everyone sees your ride summary'), findsOneWidget);
      expect(find.byKey(const Key('wsw_retry')), findsNothing);
      expect(find.text(ProfilePrivacyV362Screen.leaderboardLabel), findsOneWidget);
    });

    testWidgets('"Your choices could not be loaded" offers Retry, which reads the profile again', (tester) async {
      final api = await pump(tester, profileFails: true);
      expect(find.textContaining('could not be loaded'), findsOneWidget);
      final retry = find.byKey(const Key('wsw_retry'));
      expect(retry, findsOneWidget);
      expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
      final before = api.profileReads;
      api.profileFails = false;
      await tester.tap(retry);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.profileReads, before + 1);
      expect(find.byKey(const Key('wsw_friends_garage')), findsOneWidget);
    });
  });

  // ---- on-device QA (emulator, 4 Dec 2026) ----
  group('on-device QA rules', () {
    test('profile header: the larger of the profile totals and the Road cred counters', () {
      expect(ProfileStats.serverTotals(statsKm: 2.7, statsRides: 1, credKm: 6313, credRides: 60), (6313.0, 60));
      expect(ProfileStats.serverTotals(statsKm: 120, statsRides: 9, credKm: 100, credRides: 8), (120.0, 9));
      expect(ProfileStats.serverTotals(credKm: 50, credRides: 2), (50.0, 2));
      expect(ProfileStats.serverTotals(), (null, null));
    });

    test('profile header: clubs = crews and clubs I am in, once each; unknown until a list answered', () {
      expect(ProfileStats.clubCount(), isNull);
      expect(ProfileStats.clubCount(crewIds: const ['cr_a', 'cr_b'], clubCrewIds: const []), 2);
      expect(ProfileStats.clubCount(crewIds: const ['cr_a'], clubCrewIds: const ['cr_a', 'op:9']), 2);
      expect(ProfileStats.clubCount(clubCrewIds: const []), 0);
    });

    test('offline pill: only for a signed-in rider, never during a ride', () {
      const line = 'Offline · showing saved data';
      expect(OfflinePolicy.showStatusPill(signedIn: false, riding: false, line: line), isFalse);
      expect(OfflinePolicy.showStatusPill(signedIn: true, riding: false, line: line), isTrue);
      expect(OfflinePolicy.showStatusPill(signedIn: true, riding: true, line: line), isFalse);
      expect(OfflinePolicy.showStatusPill(signedIn: true, riding: false, line: ''), isFalse);
    });

    test("429 has its own words; the gateway's own message still wins", () {
      expect(ApiClient.errorMessageFor(429, fromGateway: false), 'Too many requests. Try again in a moment.');
      expect(ApiClient.errorMessageFor(429, fromGateway: true, decoded: const {'error': 'Slow down.'}), 'Slow down.');
      expect(ApiClient.errorMessageFor(502, fromGateway: false), startsWith('The server is not reachable'));
      expect(ApiClient.errorMessageFor(404, fromGateway: true, decoded: const {}), 'Request failed (404)');
    });

    test('an unnamed planned ride is named after its day; "start now" after today', () {
      final now = DateTime(2026, 12, 4, 18);
      expect(TripPlannerScreen.defaultNameFor(startNow: false, scheduledAt: DateTime(2026, 12, 6, 6), now: now), 'Ride, 6 Dec');
      expect(TripPlannerScreen.defaultNameFor(startNow: false, now: now), 'Ride, 4 Dec');
      expect(TripPlannerScreen.defaultNameFor(startNow: true, scheduledAt: DateTime(2026, 12, 6), now: now), 'Ride, 4 Dec');
    });

    test('after "Continue anyway" the start flow skips the second Safety health gate for 2 minutes', () {
      var now = DateTime(2026, 12, 4, 18);
      PreRideCompatGate.clock = () => now;
      addTearDown(() {
        PreRideCompatGate.clock = DateTime.now;
        PreRideCompatGate.markAcknowledgedForTest(null);
      });
      PreRideCompatGate.markAcknowledgedForTest(null);
      expect(PreRideCompatGate.acknowledgedRecently, isFalse);
      PreRideCompatGate.markAcknowledgedForTest(now);
      expect(PreRideCompatGate.acknowledgedRecently, isTrue);
      now = now.add(const Duration(minutes: 3));
      expect(PreRideCompatGate.acknowledgedRecently, isFalse);
    });

    // v3.62 review (safety): the quick sheet does not check the emergency contact, the SOS channel or crash detection.
    group('the full Safety health check after "Continue anyway"', () {
      const okIssues = <String>[];
      List<String> issues({
        EmergencyContactState contact = EmergencyContactState.ok,
        SafetyChannelCheck? channels = const SafetyChannelCheck(SafetyChannelState.ok, []),
        bool crashOn = true,
      }) =>
          DeviceDiagnosticService.unwaivableSafetyIssues(contact: contact, channels: channels, crashDetectionOn: crashOn);

      test('first ride after "Continue anyway": the full check still runs', () {
        expect(
          PreRideCompatGate.maySkipFullCheck(
              reason: DiagnosticTriggerReason.firstRide, acknowledgedRecently: true, unwaivableIssues: okIssues),
          isFalse,
        );
      });

      test('a changed phone or app version after "Continue anyway": the full check still runs', () {
        expect(
          PreRideCompatGate.maySkipFullCheck(
              reason: DiagnosticTriggerReason.deviceChanged, acknowledgedRecently: true, unwaivableIssues: okIssues),
          isFalse,
        );
      });

      test('permissions changed + recent "Continue anyway" + every unwaivable item OK: skipped (no double gate)', () {
        expect(issues(), isEmpty);
        expect(
          PreRideCompatGate.maySkipFullCheck(
              reason: DiagnosticTriggerReason.permissionsChanged, acknowledgedRecently: true, unwaivableIssues: issues()),
          isTrue,
        );
        // Without a recent "Continue anyway" it is not skipped.
        expect(
          PreRideCompatGate.maySkipFullCheck(
              reason: DiagnosticTriggerReason.permissionsChanged, acknowledgedRecently: false, unwaivableIssues: issues()),
          isFalse,
        );
      });

      test('permissions changed + recent ack but a missing contact, a muted SOS channel or crash detection off: shown', () {
        for (final failing in [
          issues(contact: EmergencyContactState.missing),
          issues(contact: EmergencyContactState.ownNumber),
          issues(channels: const SafetyChannelCheck(SafetyChannelState.silenced, ['SOS alerts'])),
          issues(channels: const SafetyChannelCheck(SafetyChannelState.blocked, ['SOS alerts'])),
          issues(crashOn: false),
        ]) {
          expect(failing, isNotEmpty);
          expect(
            PreRideCompatGate.maySkipFullCheck(
                reason: DiagnosticTriggerReason.permissionsChanged, acknowledgedRecently: true, unwaivableIssues: failing),
            isFalse,
          );
        }
        expect(issues(contact: EmergencyContactState.missing), contains('emergency_contact'));
        expect(issues(channels: const SafetyChannelCheck(SafetyChannelState.silenced, ['SOS alerts'])),
            contains('notif_sos_channel'));
        // A channel list that cannot be read is no row in the full check either.
        expect(issues(channels: null), isEmpty);
      });
    });
  });
}
