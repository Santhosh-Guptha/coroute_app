// v3.62 emulator QA round 3 (QA6): short safety names in every SOS / guard / toast text, display names on club lists
// and invites, "How was your ride?" only after a ride that ended on this phone, cockpit stats spacing, the permission
// pill, "Who sees what" subtitle, patch names on two lines, honest friend stats and the calendar asked only on a tap.
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/permission_revocation_safety_service.dart';
import 'package:coroute_app/data/services/rescue_finder_service.dart';
import 'package:coroute_app/data/services/trip_calendar_sync.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/notify/status_text.dart';
import 'package:coroute_app/domain/ride/group_safety_rider.dart';
import 'package:coroute_app/domain/ride/ride_end_guard.dart';
import 'package:coroute_app/domain/road_cred/road_cred_models.dart' show LeaderboardRow;
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_insta_v362.dart';
import 'package:coroute_app/presentation/rider/hud/hud_sheet_parts.dart';
import 'package:coroute_app/presentation/trip/trip_feedback_sheet.dart';
import 'package:coroute_app/presentation/trips/trip_calendar_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AppTheme.use(AppPalette.dark);
  });

  group('1. SOS / guard / toast texts use the short safety name', () {
    test('ride end guard: "QA R.\'s SOS is still open", never "QA\'s"', () {
      final m = RideEndGuard.blockMessage([('QA Rookie', true)])!;
      expect(m, "QA R.'s SOS is still open. Make sure QA R. is safe and close the SOS before ending the ride.");
      expect(RideEndGuard.blockMessage([('K. Srinivas Rao', true)]), contains("Srinivas's SOS"));
      expect(RideEndGuard.blockMessage([('Ravi Kumar', true)]), isNot(contains('Kumar')));
      expect(RideEndGuard.blockMessage([('  ', true)]), startsWith("A rider's SOS"));
      expect(RideEndGuard.blockMessage([('QA Rookie', false)]), isNull);
    });

    test('rescue finder and group safety use the same rule', () {
      expect(const RescueTarget(name: 'QA Rookie', rescueId: 1).firstName, 'QA R.');
      expect(const RescueTarget(name: 'K. Srinivas', rescueId: 1).firstName, 'Srinivas');
      expect(const RescueTarget(name: ' ', rescueId: 1).firstName, 'the rider');
      expect(const GroupSafetyRider(userId: 'u', name: 'QA Rookie', lat: 1, lng: 1, lastSeenMs: 1).firstName, 'QA R.');
      expect(const GroupSafetyRider(userId: 'u', name: '', lat: 1, lng: 1, lastSeenMs: 1).firstName, 'your buddy');
    });

    test('Calm Alerts texts: short name, a fallback for no name, never the surname', () {
      expect(CalmAlertCopy.guardedCloseTitle('QA Rookie'), 'Confirm QA R. is safe');
      expect(CalmAlertCopy.packRedTitle('Ravi Kumar', ''), 'Ravi needs help');
      expect(CalmAlertCopy.packRedTitle('', '2 km'), 'A rider needs help. 2 km');
      expect(CalmAlertCopy.packCalmBanner('QA Rookie', 'Asha'), 'Checking on QA R.. Asha is closest. Hold steady.');
      expect(CalmAlertCopy.packGreenBanner('K. Srinivas Rao'), 'Srinivas is safe. Keep riding.');
      expect(CalmAlertCopy.nearbyAskTitle('QA Rookie'), startsWith('QA R. may have fallen'));
      expect(CalmAlertCopy.voiceClear('QA Rookie'), 'QA R. is safe. Keep riding.');
      expect(CalmAlertCopy.guardedCloseInPersonFailed(''), 'Could not close the SOS. Ask the rider or wait for them.');
      expect(CalmAlertCopy.guardedCloseAskRider('Arjun Subramaniam'), 'Ask Arjun (with them)');
    });

    test('safetyNameOr: the fallback only when there is no name', () {
      expect(StatusText.safetyNameOr('QA Rookie', 'the rider'), 'QA R.');
      expect(StatusText.safetyNameOr(null, 'the rider'), 'the rider');
      expect(StatusText.safetyNameOr(' - ', 'A rider'), 'A rider');
    });
  });

  group('2. club lists and invites show the display name', () {
    test('board row: the display name, the username only when none', () {
      expect(LeaderboardRow.fromJson({'username': 'qa_captain', 'displayName': 'QA C.'})!.label, 'QA C.');
      expect(LeaderboardRow.fromJson({'username': 'qa_captain'})!.label, 'qa_captain');
    });

    test('club invite: inviterLabel reads displayName, falls back to the username', () {
      final named = CrewInvite.fromJson({
        'inviteId': 'ci_1', 'crewId': 'c1', 'crewName': 'Nandi Dawn Riders',
        'invitedBy': {'username': 'qa_captain', 'displayName': 'QA C.'},
      });
      expect(named.inviterLabel, 'QA C.');
      expect(named.invitedBy, 'qa_captain', reason: 'the username is kept for the profile link');
      final old = CrewInvite.fromJson({'inviteId': 'ci_2', 'crewId': 'c1', 'crewName': 'X', 'invitedBy': {'username': 'qa_captain'}});
      expect(old.inviterLabel, 'qa_captain');
    });
  });

  group('3. "How was your ride?" only for a ride that ended on this phone', () {
    final now = DateTime(2026, 12, 5, 10).millisecondsSinceEpoch;
    TripHistoryModel trip(String id, String gid, int endMs) =>
        TripHistoryModel.fromJson({'tripId': id, 'groupId': gid, 'tripName': 'Chai run', 'startTimeEpochMs': endMs - 3600000, 'endTimeEpochMs': endMs});

    test('no marker (fresh sign-in / fresh install, trips synced from the server): nothing is offered', () {
      final synced = [trip('T1', 'G1', now - 40 * 60000)];
      expect(PendingTripReviewCheck.offerFor(synced, null, nowMs: now), isNull);
    });

    test('the marked ride is offered; another ride, a stale marker or an old ride are not', () {
      final trips = [trip('T1', 'G1', now - 60000), trip('T2', 'G2', now - 30000)];
      expect(PendingTripReviewCheck.offerFor(trips, (tripId: 'T1', groupId: 'G1', at: now - 60000), nowMs: now)?.tripId, 'T1');
      expect(PendingTripReviewCheck.offerFor(trips, (tripId: '', groupId: 'G2', at: now - 30000), nowMs: now)?.tripId, 'T2');
      expect(PendingTripReviewCheck.offerFor(trips, (tripId: 'T9', groupId: 'G9', at: now), nowMs: now), isNull);
      expect(PendingTripReviewCheck.offerFor(trips, (tripId: 'T1', groupId: 'G1', at: now - const Duration(hours: 7).inMilliseconds), nowMs: now), isNull);
      final old = [trip('T3', 'G3', now - const Duration(hours: 7).inMilliseconds)];
      expect(PendingTripReviewCheck.offerFor(old, (tripId: 'T3', groupId: 'G3', at: now), nowMs: now), isNull);
    });

    test('saveTrip(endedHere) marks the ride once; a plain save and clearLocal (sign-out) leave none', () async {
      final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage());
      final store = TripStorageService(api);
      await store.saveTrip(trip('T1', 'G1', now));
      expect(await TripStorageService.takeEndedHere(), isNull, reason: 'a save without endedHere is not a ride that ended here');
      await store.saveTrip(trip('T2', 'G2', now), endedHere: true);
      final m = await TripStorageService.takeEndedHere();
      expect(m?.tripId, 'T2');
      expect(m?.groupId, 'G2');
      expect(await TripStorageService.takeEndedHere(), isNull, reason: 'taken once: the next Home open never asks');
      await store.saveTrip(trip('T3', 'G3', now), endedHere: true);
      await store.clearLocal();
      expect(await TripStorageService.takeEndedHere(), isNull, reason: 'a sign-out never carries the offer to the next rider');
    });
  });

  group('5. cockpit collapsed row: values and labels never run together', () {
    for (final scale in [1.3, 2.0]) {
      testWidgets('360 dp, x$scale, with the group metric and the talk button', (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.themeFor(AppPalette.dark),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(360, 740), textScaler: TextScaler.linear(scale)),
            child: const Scaffold(
              body: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: HudCollapsedRow(
                    speedKmh: 0,
                    limitKmh: 0,
                    hasFix: true,
                    dialSize: 64,
                    eta: '0:00',
                    etaLabel: 'Moving',
                    leftValue: '0.0',
                    leftUnit: 'km',
                    leftLabel: 'Ridden',
                    groupValue: '0',
                    talk: SizedBox(width: 128, height: 56),
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final moving = tester.getRect(find.text('0:00', findRichText: true));
        final ridden = tester.getRect(find.text('0.0 km', findRichText: true));
        expect(ridden.left - moving.right, greaterThanOrEqualTo(HudMetric.sideGap * 2), reason: '"0:00" $moving and "0.0 km" $ridden touch');
        final l1 = tester.getRect(find.text('Moving'));
        final l2 = tester.getRect(find.text('Ridden'));
        expect(l2.left - l1.right, greaterThanOrEqualTo(HudMetric.sideGap * 2), reason: 'labels $l1 / $l2 touch');
        final riding = tester.getRect(find.text('Riding'));
        expect(riding.left - l2.right, greaterThanOrEqualTo(HudMetric.sideGap * 2));
      });
    }
  });

  group('6. small text fixes', () {
    test('the permission pill says it in a few words (the full name stays in the card)', () {
      expect(PermissionRevocationSafetyService.pillLabel(TripPermission.microphone), 'Intercom mic off');
      for (final p in TripPermission.values) {
        expect(PermissionRevocationSafetyService.pillLabel(p).length, lessThanOrEqualTo(24), reason: '$p');
        expect(PermissionRevocationSafetyService.affectedFeature(p), isNotEmpty);
      }
    });

    testWidgets('"Who sees what" style header: the subtitle wraps when allowed, one line by default', (tester) async {
      const long = 'Everyone sees your ride summary. You choose what friends see. Each switch saves at once.';
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        home: const MediaQuery(
          data: MediaQueryData(size: Size(360, 740), textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: Column(children: [
              DsScreenHeader(key: Key('wrap'), title: 'Who sees what', subtitle: long, subtitleMaxLines: 4),
              DsScreenHeader(key: Key('one'), title: 'Other', subtitle: long),
            ]),
          ),
        ),
      ));
      final wrap = tester.widget<Text>(find.descendant(of: find.byKey(const Key('wrap')), matching: find.text(long)));
      expect(wrap.maxLines, 4);
      final one = tester.widget<Text>(find.descendant(of: find.byKey(const Key('one')), matching: find.text(long)));
      expect(one.maxLines, 1);
    });

    testWidgets('profile patch names take two lines ("Ghats explorer", not "Ghats ex...")', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        home: const Scaffold(body: ProfileHighlightV362(label: 'Ghats explorer', semanticLabel: 'Ghats explorer patch')),
      ));
      expect(tester.widget<Text>(find.text('Ghats explorer')).maxLines, 2);
    });
  });

  group('7. friend stats from part of the rides', () {
    test('average alone still counts as friend stats; no hours means no "0 h"', () {
      final p = RiderProfile.fromJson({
        'username': 'qa_captain',
        'relation': 'FRIENDS',
        'stats': {'trips': 60, 'totalKm': 6313.4, 'avgTripKm': 105.2},
      });
      expect(p.hasFriendStats, isTrue);
      expect(p.ridingHours, isNull);
      expect(p.longestTripKm, isNull);
      expect(p.avgTripKm, 105.2);
    });
  });

  group('8. calendar: asked only when the rider taps "Add to calendar"', () {
    testWidgets('the Calendar row asks on the first tap (nothing before the tap)', (tester) async {
      final cal = TripCalendarSync();
      final trip = TripSummary.fromJson({
        'tripId': 'TRP-Q6',
        'name': 'Nandi Hills sunrise ride',
        'status': 'PLANNED',
        'scheduledAt': DateTime.now().add(const Duration(days: 4)).millisecondsSinceEpoch,
        'myRole': 'host',
        'myRsvp': 'going',
      });
      await tester.pumpWidget(ChangeNotifierProvider<TripCalendarSync?>.value(
        value: cal,
        child: MaterialApp(
          theme: AppTheme.themeFor(AppPalette.dark),
          home: Scaffold(body: TripCalendarRow(trip: trip, onShareIcs: () {})),
        ),
      ));
      // The calendar service reads its settings and the permission state (a platform call) once.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(trip.scheduledAt, isNotNull);
      expect(cal.shouldAsk(trip), isTrue);
      expect(find.byKey(const Key('calendar_allow')), findsNothing, reason: 'never on its own');
      await tester.tap(find.byKey(const Key('trip_calendar_row')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('calendar_allow')), findsOneWidget, reason: 'asked on the tap');
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(cal.asked, isTrue);
      await tester.tap(find.byKey(const Key('trip_calendar_row')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('calendar_allow')), findsNothing, reason: 'answered: the settings sheet instead');
      expect(find.byKey(const Key('calendar_auto_switch')), findsOneWidget);
    });
  });
}
