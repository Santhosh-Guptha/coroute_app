// v3.62 wave 6 Profile (design canvas "CoRoute v3.62 Redesign", boards Profile_Main, Profile_Badges,
// Profile_EditInPlace, Profile_Garage, Profile_Privacy, Profile_PublicView, Profile_Rides, Profile_Score, Profile_Dark):
//  * every screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * with `redesignV362` off, every entry opens the old layout and no v3.62 key shows;
//  * the safety row (emergency contact & Medical ID), Sign out and Delete account keep their keys and words;
//  * every audience picker on Profile_Privacy offers Everyone / Club members / Friends / Only me, and the pickers with
//    no gateway field ("On my card" per field, "Who can invite me to a trip") are not drawn;
//  * with `roadCred` off nothing asks for /me/road-cred and no Road cred row shows;
//  * the Ride log filters (pure rules).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/profile/ride_log_v362.dart';
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:coroute_app/presentation/account/account_screen.dart';
import 'package:coroute_app/presentation/garage/garage_screen.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_privacy_v362_screen.dart';
import 'package:coroute_app/presentation/privacy/privacy_zones_screen.dart';
import 'package:coroute_app/presentation/rider/trip_history_screen.dart';
import 'package:coroute_app/presentation/road_cred/rew_patches_screen.dart';
import 'package:coroute_app/presentation/score/rider_score_screen.dart';
import 'package:coroute_app/presentation/social/profile_screen.dart';
import 'package:coroute_app/presentation/social/rider_profile_screen.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.ridingPrivacyFlag: true,
};
const Map<String, bool> _onNoCred = {FeatureFlagsService.redesignV362Flag: true};
const Map<String, bool> _off = {};

const String _meera = 'meera.rides';

Map<String, Object?> _answers() => {
      ...FakeRcApi.defaultAnswers(),
      'GET /me/profile': {
        'ok': true,
        'profile': {'username': 'asha_rides', 'name': 'Asha Rao', 'memberSince': kNow - 400 * 86400000, 'publicStats': true, 'discoverable': true, 'publicLeaderboard': true},
        'stats': {'trips': 63, 'totalKm': 4820, 'ridingHours': 142, 'longestTripKm': 320, 'largestGroup': 9, 'memberSince': kNow - 400 * 86400000},
      },
      'GET /friends': {
        'ok': true,
        'friends': [],
        'incoming': [],
        'outgoing': [],
        'blocked': [
          {'username': 'rohit_s'},
        ],
      },
      'GET /users/$_meera/profile': {
        'ok': true,
        'profile': {
          'username': _meera,
          'displayName': 'Meera',
          'relation': 'FRIENDS',
          'memberSince': 'Mar 2024',
          'mutualFriends': 2,
          'crewsInCommon': {
            'count': 1,
            'crews': [
              {'name': 'Deccan Riders'},
            ],
          },
          'stats': {'trips': 41, 'totalKm': 3660, 'ridingHours': 120, 'score': 82},
          'actions': ['message', 'invite_to_trip', 'remove_friend', 'block', 'report'],
        },
      },
      'GET /users/$_meera/rides-together': {
        'ok': true,
        'count': 1,
        'rides': [
          {'name': 'Sunday chai run', 'to': 'Ananthagiri', 'endedAt': kNow, 'myKm': 82},
        ],
      },
      'GET /me/score': {
        'enabled': true,
        'score': 78,
        'level': 'Skilled',
        'components': {'speedDiscipline': 88, 'smoothness': 64, 'safety': 86, 'consistency': 74},
        'ridesCounted': 24,
        'tips': ['Look further ahead on the ghats and roll off early.'],
      },
    };

TripHistoryModel _trip(String id, {required int daysAgo, double km = 80, int riders = 1, String kind = 'together'}) {
  final start = DateTime.now().subtract(Duration(days: daysAgo)).millisecondsSinceEpoch;
  return TripHistoryModel(
    tripId: id,
    tripName: 'Ride $id',
    startTimeEpochMs: start,
    endTimeEpochMs: start + 2 * 3600000,
    totalDistanceKm: km,
    topSpeedKmh: 0,
    avgSpeedKmh: 0,
    riderCount: riders,
    rideKind: kind,
  );
}

class _Env {
  _Env(this.api, this.providers, this.dispose);
  final FakeRcApi api;
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.keyUserId: 'rider_1',
    AppConstants.keyUserRole: AppConstants.riderRole,
    AppConstants.keyUserName: 'Asha Rao',
  });
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = FakeRcApi(answers: _answers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final auth = AuthService(api);
  final meta = MetaService(api);
  final friends = FriendsService(api, autoStart: false);
  final storage = TripStorageService(api);
  await storage.loadSavedTrips();
  await storage.saveTrip(_trip('a', daysAgo: 2, riders: 4));
  await storage.saveTrip(_trip('b', daysAgo: 5, kind: 'commute', km: 18));
  await storage.saveTrip(_trip('c', daysAgo: 40, km: 142));
  await friends.refreshAll();
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  return _Env(
    api,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<MetaService>.value(value: meta),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
      ChangeNotifierProvider<TripStorageService>.value(value: storage),
    ],
    () {
      friends.dispose();
      rc.dispose();
    },
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Env> _pump(
  WidgetTester tester,
  Widget Function() home, {
  Map<String, bool> flags = _on,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 780),
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags));
  addTearDown(env!.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: Builder(builder: (_) => home()),
    ),
  ));
  await _settle(tester);
  return env;
}

class _Screen {
  const _Screen(this.name, this.build, this.v362Key);
  final String name;
  final Widget Function() build;
  final String v362Key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SwrCache.shared.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
    SwrCache.shared.clear();
  });

  group('Ride log rules (Profile_Rides)', () {
    final now = DateTime(2026, 11, 30, 12);
    int ms(DateTime d) => d.millisecondsSinceEpoch;
    final entries = [
      // v3.62 30 Nov 2026 is a Monday, so the solo ride that morning is the only one in "This week".
      RideLogEntry(id: 'solo', startMs: ms(DateTime(2026, 11, 30, 8)), km: 88, riders: 1, rideKind: 'together'),
      RideLogEntry(id: 'pack', startMs: ms(DateTime(2026, 11, 21)), km: 64, riders: 4, rideKind: 'together'),
      RideLogEntry(id: 'office', startMs: ms(DateTime(2026, 11, 9)), km: 18, riders: 3, rideKind: 'commute'),
      RideLogEntry(id: 'old', startMs: ms(DateTime(2025, 6, 1)), km: 300, riders: 6, rideKind: 'long'),
    ];

    test('kind filters: a commute is never solo or group', () {
      expect(RideLog.filter(entries, kind: RideLogKind.solo, now: now).map((e) => e.id), ['solo']);
      expect(RideLog.filter(entries, kind: RideLogKind.group, now: now).map((e) => e.id), ['pack', 'old']);
      expect(RideLog.filter(entries, kind: RideLogKind.commute, now: now).map((e) => e.id), ['office']);
      expect(RideLog.filter(entries, now: now), hasLength(4));
    });

    // v3.62 QA: a group ride with one rider in it counted as solo.
    test('a group ride with one rider (group: true) is Group, not Solo', () {
      final e = RideLogEntry(id: 'g1', startMs: ms(DateTime(2026, 11, 30, 8)), km: 39, riders: 1, rideKind: 'together', group: true);
      expect(RideLog.keeps(e, RideLogKind.group), isTrue);
      expect(RideLog.keeps(e, RideLogKind.solo), isFalse);
      expect(RideLog.keeps(RideLogEntry(id: 'c', startMs: 0, km: 9, riders: 1, rideKind: 'commute', group: true), RideLogKind.commute), isTrue);
    });

    test('periods: this week starts on Monday, this year on 1 January', () {
      expect(RideLog.filter(entries, period: RideLogPeriod.week, now: now).map((e) => e.id), ['solo']);
      expect(RideLog.filter(entries, period: RideLogPeriod.days30, now: now).map((e) => e.id), ['solo', 'pack', 'office']);
      expect(RideLog.filter(entries, period: RideLogPeriod.year, now: now).map((e) => e.id), ['solo', 'pack', 'office']);
      expect(RideLog.filter(entries, period: RideLogPeriod.all, now: now), hasLength(4));
    });

    test('months group newest first with km and ride counts', () {
      final m = RideLog.months(RideLog.filter(entries, now: now));
      expect(m.map((x) => '${x.year}-${x.month}'), ['2026-11', '2025-6']);
      expect(m.first.rides, 3);
      expect(m.first.km, 170);
    });
  });

  final screens = <_Screen>[
    _Screen('Profile_Main', () => const AccountScreen(embedded: true), 'profile_v362'),
    _Screen('Profile_Badges', () => const RewPatchesScreen(), 'patch_km5000'),
    _Screen('Profile_EditInPlace', () => const MyProfileScreen(), 'pf_edit_v362'),
    _Screen('Profile_Garage', () => const GarageScreen(), 'garage_v362'),
    _Screen('Profile_Privacy', () => const ProfilePrivacyV362Screen(), 'pf_privacy_v362'),
    _Screen('Profile_PublicView', () => const RiderProfileScreen(username: _meera), 'rider_profile_v362'),
    _Screen('Profile_Rides', () => const TripHistoryScreen(), 'ride_log_v362'),
    _Screen('Profile_Score', () => const RiderScoreScreen(), 'score_v362'),
  ];

  for (final s in screens) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('${s.name} renders (${dark ? 'dark' : 'light'}, text x$scale) without overflow', (tester) async {
          await _pump(tester, s.build, dark: dark, scale: scale);
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key(s.v362Key)), findsWidgets);
        });
      }
    }
  }

  group('switch off: the old layouts, unchanged', () {
    testWidgets('Profile: the v3.58 top box, no rider card', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), flags: _off);
      expect(find.byKey(const Key('profile_top_box')), findsOneWidget);
      expect(find.byKey(const Key('profile_v362')), findsNothing);
      expect(find.byKey(const Key('pf_rider_card')), findsNothing);
      expect(find.byKey(const Key('profile_road_cred')), findsNothing);
    });

    testWidgets('My profile: the old privacy switches in place, no edit card', (tester) async {
      await _pump(tester, () => const MyProfileScreen(), flags: _off, size: const Size(360, 3000));
      expect(find.byKey(const Key('pf_edit_v362')), findsNothing);
      expect(find.byKey(const Key('profile_public_leaderboard')), findsOneWidget);
      expect(find.text('My profile'), findsOneWidget);
    });

    testWidgets('Garage: the old app bar', (tester) async {
      await _pump(tester, () => const GarageScreen(), flags: _off);
      expect(find.byKey(const Key('garage_v362')), findsNothing);
      expect(find.byType(AppBar), findsOneWidget);
    });

    testWidgets('Rider, Trips and score: the old screens', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _meera), flags: _off);
      expect(find.byKey(const Key('rider_profile_v362')), findsNothing);
      expect(find.text(_meera), findsWidgets);
      await _pump(tester, () => const TripHistoryScreen(), flags: _off);
      expect(find.byKey(const Key('ride_log_v362')), findsNothing);
      expect(find.text('Trips'), findsOneWidget);
      await _pump(tester, () => const RiderScoreScreen(), flags: _off);
      expect(find.byKey(const Key('score_v362')), findsNothing);
      expect(find.text(RiderScoreScreen.title), findsOneWidget);
    });
  });

  group('Profile_Main keeps safety and account rows', () {
    testWidgets('emergency row: same title and words, amber while no contact is set', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      final row = find.byKey(const Key('profile_emergency'));
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: find.text(AccountScreen.emergencyTitle)), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('Add a contact · No Medical ID')), findsOneWidget);
      final sub = tester.widget<Text>(find.descendant(of: row, matching: find.text('Add a contact · No Medical ID')));
      expect(sub.style?.color, AppTheme.warnText);
      for (final k in [...AccountScreen.accountRowKeys, ...AccountScreen.helpRowKeys]) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.text(AccountScreen.signOutTitle), findsOneWidget);
      expect(find.text(AccountScreen.deleteTitle), findsOneWidget);
    });

    testWidgets('rider card: name, handle and Miles in the bank from /me/profile', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      final card = find.byKey(const Key('pf_rider_card'));
      expect(find.descendant(of: card, matching: find.text('Asha Rao')), findsOneWidget);
      expect(find.byKey(const Key('pf_miles')), findsOneWidget);
      expect(find.text('4,820'), findsOneWidget);
      expect(find.text('142 h'), findsOneWidget);
    });

    testWidgets('roadCred off: no strip, no Road cred call, no RP anywhere', (tester) async {
      final env = await _pump(tester, () => const AccountScreen(embedded: true), flags: _onNoCred, size: const Size(360, 3000));
      expect(find.byKey(const Key('profile_v362')), findsOneWidget);
      expect(find.byKey(const Key('profile_road_cred')), findsNothing);
      expect(env.api.calls.where((c) => c.startsWith('GET /me/road-cred')), isEmpty);
      expect(find.textContaining('RP'), findsNothing);
    });

    testWidgets('roadCred on: the wave 1 strip is reused', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      expect(find.byKey(const Key('profile_road_cred')), findsOneWidget);
      expect(find.byKey(const Key('profile_all_patches')), findsOneWidget);
    });
  });

  group('Profile_Privacy', () {
    testWidgets('every audience picker offers all four choices', (tester) async {
      await _pump(tester, () => const ProfilePrivacyV362Screen(), size: const Size(360, 2400));
      for (final item in RidingItem.values) {
        final row = find.byKey(Key('set_privacy_${item.wire}'));
        expect(row, findsOneWidget, reason: item.wire);
        await tester.ensureVisible(row);
        await tester.tap(row);
        await _settle(tester);
        for (final a in RidingAudience.values) {
          expect(find.byKey(Key('set_privacy_${item.wire}_${a.wire}')), findsOneWidget, reason: '${item.wire} ${a.wire}');
        }
        expect(RidingAudience.values.map((a) => a.label), ['Everyone', 'Club members', 'Friends', 'Only me']);
        await tester.tapAt(const Offset(10, 10));
        await _settle(tester);
      }
    });

    testWidgets('only stored choices: profile switches, zones, blocked riders; no invented pickers', (tester) async {
      await _pump(tester, () => const ProfilePrivacyV362Screen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('profile_public_stats')), findsOneWidget);
      expect(find.byKey(const Key('profile_discoverable')), findsOneWidget);
      expect(find.byKey(const Key('profile_public_leaderboard')), findsOneWidget);
      expect(find.byKey(const Key('pf_privacy_zones')), findsOneWidget);
      expect(find.byKey(const Key('pf_privacy_emergency_note')), findsOneWidget);
      expect(find.text(PrivacyZonesScreen.emergencyNote), findsOneWidget);
      expect(find.byKey(const Key('pf_blocked_rohit_s')), findsOneWidget);
      for (final gone in ['Who can invite me to a trip', 'Home base', 'About you']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
    });

    testWidgets('roadCred / ridingPrivacy off: no riding audience rows', (tester) async {
      await _pump(tester, () => const ProfilePrivacyV362Screen(), flags: _onNoCred, size: const Size(360, 2400));
      expect(find.byKey(const Key('set_privacy_riding')), findsNothing);
      for (final item in RidingItem.values) {
        expect(find.byKey(Key('set_privacy_${item.wire}')), findsNothing, reason: item.wire);
      }
      expect(find.byKey(const Key('profile_public_stats')), findsOneWidget);
    });
  });

  group('Profile_PublicView', () {
    testWidgets('same actions as before; Road cred row only with roadCred', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _meera), size: const Size(360, 2400));
      expect(find.byKey(const Key('pf_public_card')), findsOneWidget);
      expect(find.byKey(const Key('profile_invite_trip')), findsOneWidget);
      expect(find.byKey(const Key('profile_report')), findsOneWidget);
      expect(find.text('Block this rider'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_cred')), findsOneWidget);
      expect(find.byKey(const Key('rides_together')), findsOneWidget);
    });

    testWidgets('roadCred off: no Road cred row', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _meera), flags: _onNoCred, size: const Size(360, 2400));
      expect(find.byKey(const Key('rider_profile_v362')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_cred')), findsNothing);
    });
  });

  group('Profile_Rides', () {
    testWidgets('kind chips filter the saved rides; the period sheet has four choices', (tester) async {
      await _pump(tester, () => const TripHistoryScreen(), size: const Size(360, 2000));
      expect(find.text('Ride a'), findsOneWidget);
      expect(find.text('Ride b'), findsOneWidget);
      await tester.tap(find.byKey(const Key('log_kind_commute')));
      await _settle(tester);
      expect(find.text('Ride a'), findsNothing);
      expect(find.text('Ride b'), findsOneWidget);
      await tester.tap(find.byKey(const Key('log_period')));
      await _settle(tester);
      for (final p in RideLogPeriod.values) {
        expect(find.byKey(Key('log_period_${p.name}')), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('log_period_week')));
      await _settle(tester);
      expect(find.text(RideLogPeriod.week.label), findsOneWidget);
    });
  });

  group('Profile_Score', () {
    testWidgets('the always-on report line and the privacy line stay word for word', (tester) async {
      await _pump(tester, () => const RiderScoreScreen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('score_v362_hero')), findsOneWidget);
      expect(find.text(RiderScoreScreen.useReportLabel), findsOneWidget);
      expect(find.text(RiderScoreScreen.useReportSubtitle), findsOneWidget);
      expect(find.text('${RiderScoreScreen.privacyLine} Speed is never rewarded, and using SOS never lowers your score.'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });
  });
}
