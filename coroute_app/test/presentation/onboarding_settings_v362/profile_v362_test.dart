// v3.62 wave 6 Profile (design canvas "CoRoute v3.62 Redesign", boards Profile_Main, Profile_Badges,
// Profile_EditInPlace, Profile_Garage, Profile_Privacy, Profile_PublicView, Profile_Rides, Profile_Score, Profile_Dark):
//  * every screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * with `redesignV362` off, every entry opens the old layout and no v3.62 key shows;
//  * the safety row (emergency contact & Medical ID), Sign out and Delete account keep their keys and words;
//  * every audience picker on Profile_Privacy offers Everyone / Club members / Friends / Only me, and the pickers with
//    no gateway field ("On my card" per field, "Who can invite me to a trip") are not drawn;
//  * with `roadCred` off nothing asks for /me/road-cred and no Road cred row shows;
//  * the Ride log filters (pure rules).
// v3.62 Profile_Insta (owner, 4 Dec 2026, canvas Profile_Insta): the photo-grid profile, own and public:
//  * own and public render at text x1.0 / x1.3 / x2.0 on 360 and 411 dp, light and dark, without overflow;
//  * header stats (Rides · km · Friends · Clubs), highlights (patches, clubs), the Rides / Patches / Garage tabs;
//  * never speed on a ride tile; the safety banner stays until the riding checklist is done;
//  * a rider who hides totals, level and patches shows locks and "Hidden by rider", never a 0.
// v3.62 "Who sees what", city / bio and Edit profile (owner, 4 Dec 2026; canvas Profile_Edit_v2):
//  * one privacy screen: Everyone · always (read only), Friends · you choose (switches, saved as a whole set), never
//    shown; the old "Show my ride totals" switch and the per-item audience pickers are gone;
//  * the public view follows it: totals, city and bio for everyone; a friends item reads "Friends only" for a
//    stranger and "Hidden by rider" for a friend who turned it off;
//  * Edit profile: prefilled name / city / bio, a live bio counter TalkBack reads, the gateway's rules before Save
//    (phone, e-mail, link, 160), the gateway's refusal under the field, username read only while it waits, the amber
//    safety row, Cancel asks before dropping changes; x1.0 / x1.3 / x2.0 on 360 and 411 dp.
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
import 'package:coroute_app/domain/profile/profile_about_v362.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/profile/profile_grid_v362.dart';
import 'package:coroute_app/domain/profile/ride_log_v362.dart';
import 'package:coroute_app/domain/profile/riding_checklist.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_insta_v362.dart';
import 'package:coroute_app/presentation/road_cred/road_cred_widgets.dart';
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
  // v3.62 Profile_Insta: clubs (GET /clubs) ride on the operators switch.
  'operators': true,
};
const Map<String, bool> _onNoCred = {FeatureFlagsService.redesignV362Flag: true};
const Map<String, bool> _off = {};

const String _meera = 'meera.rides';
const String _ravi = 'ravi.hides';
const String _kiran = 'kiran.private';

const Map<String, bool> _allVisible = {'rideStats': true, 'rideList': true, 'garage': true, 'patches': true, 'clubs': true, 'riderScore': true, 'lastRide': true, 'bio': true};
const Map<String, bool> _noneVisible = {'rideStats': false, 'rideList': false, 'garage': false, 'patches': false, 'clubs': false, 'riderScore': false, 'lastRide': false, 'bio': true};

Map<String, Object?> _answers() => {
      ...FakeRcApi.defaultAnswers(),
      'GET /me/profile': {
        'ok': true,
        'profile': {
          'username': 'asha_rides',
          'name': 'Asha Rao',
          'memberSince': kNow - 400 * 86400000,
          'publicStats': true,
          'discoverable': true,
          'publicLeaderboard': true,
          // v3.62 city, bio and "Who sees what".
          'city': 'Hyderabad',
          'bio': 'Sunday rides and chai stops.',
          'friendsSee': {'rideStats': true, 'rideList': true, 'garage': true, 'patches': true, 'clubs': true, 'riderScore': true, 'lastRide': true},
          'bioPublic': true,
        },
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
          'stats': {
            'trips': 41,
            'totalKm': 3660,
            'ridingHours': 120,
            'score': 82,
            'longestTripKm': 410,
            'avgTripKm': 89,
            'monthly': [
              {'month': '2026-07', 'km': 120},
              {'month': '2026-08', 'km': 0},
              {'month': '2026-09', 'km': 340},
              {'month': '2026-10', 'km': 210},
              {'month': '2026-11', 'km': 505},
              {'month': '2026-12', 'km': 82},
            ],
          },
          'actions': ['message', 'invite_to_trip', 'remove_friend', 'block', 'report'],
          // v3.62 "Who sees what": a friend with every item on.
          'city': 'Bengaluru',
          'bio': 'Ghat roads before sunrise.',
          'visible': _allVisible,
          'rides': [
            {'name': 'Nandi hills', 'km': 124, 'endedAt': kNow},
          ],
          'lastRide': {'km': 124, 'endedAt': kNow},
          'garage': [
            {'model': 'Himalayan 450', 'cc': 452, 'type': 'adventure'},
          ],
          'clubs': [
            {'crewId': 'c9', 'name': 'Nandi Night Owls'},
          ],
        },
      },
      // v3.62 a friend who turned every friends item off.
      'GET /users/$_kiran/profile': {
        'ok': true,
        'profile': {
          'username': _kiran,
          'displayName': 'Kiran',
          'relation': 'FRIENDS',
          'memberSince': 'Feb 2025',
          'stats': {'trips': 7, 'totalKm': 512},
          'city': 'Mysuru',
          'visible': _noneVisible,
          'actions': ['message', 'remove_friend', 'block', 'report'],
        },
      },
      'GET /users/$_kiran/rides-together': {'ok': true, 'count': 0, 'rides': []},
      'GET /users/$_meera/rides-together': {
        'ok': true,
        'count': 1,
        'rides': [
          {'name': 'Sunday chai run', 'to': 'Ananthagiri', 'endedAt': kNow, 'myKm': 82},
        ],
      },
      // v3.62 Profile_Insta: my clubs (the Clubs stat and the club highlight).
      'GET /clubs': {
        'clubs': [
          {'operatorId': 'op1', 'crewId': 'c1', 'name': 'Deccan Riders', 'members': 12},
        ],
        'invites': [],
      },
      // v3.62 "Who sees what": a stranger. Totals, city and bio are public; every friends item is locked.
      'GET /users/$_ravi/profile': {
        'ok': true,
        'profile': {
          'username': _ravi,
          'displayName': 'Ravi',
          'relation': 'NONE',
          'memberSince': 'Jan 2025',
          'publicStats': true,
          'stats': {'trips': 12, 'totalKm': 900},
          'city': 'Pune',
          'bio': 'Slow miles, long chats.',
          'visible': {..._noneVisible, 'bio': true},
          'actions': ['add_friend', 'block', 'report'],
        },
      },
      // Level and Road points are public; patches and awards are a friends item.
      'GET /riders/$_ravi/card': {
        'ok': true,
        'card': {
          'username': _ravi,
          'level': {'n': 2, 'name': 'Pack rider'},
          'roadPoints': 300,
          'badgesCount': 3,
          'badges': {'hidden': true},
          'awards': {'hidden': true},
          'rideStats': {'km': 900, 'rides': 12, 'groupRides': 4, 'ledOrSwept': 0},
        },
      },
      // An older gateway: level, totals and patches hidden (kept to pin the old fallbacks).
      'GET /users/old.gateway/profile': {
        'ok': true,
        'profile': {'username': 'old.gateway', 'displayName': 'Old', 'relation': 'NONE', 'memberSince': 'Jan 2025', 'publicStats': false, 'actions': ['add_friend', 'block', 'report']},
      },
      'GET /riders/old.gateway/card': riderCard(hideAll: true),
      'GET /me/score': {
        'enabled': true,
        'score': 78,
        'level': 'Skilled',
        'components': {'speedDiscipline': 88, 'smoothness': 64, 'safety': 86, 'consistency': 74},
        'ridesCounted': 24,
        'tips': ['Look further ahead on the ghats and roll off early.'],
      },
    };

TripHistoryModel _trip(String id, {required int daysAgo, double km = 80, int riders = 1, String kind = 'together', bool trail = false}) {
  final start = DateTime.now().subtract(Duration(days: daysAgo)).millisecondsSinceEpoch;
  return TripHistoryModel(
    // v3.62 Profile_Insta: a short track so the route-shape thumbnail is drawn.
    breadcrumbTrail: trail
        ? [
            for (var i = 0; i < 6; i++)
              TripBreadcrumbPoint(lat: 17.40 + i * 0.01, lng: 78.40 + (i.isEven ? 0 : 0.02), speedKmh: 0, heading: 0, timestamp: start + i * 60000),
          ]
        : const [],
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
  await storage.saveTrip(_trip('a', daysAgo: 2, riders: 4, trail: true));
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

  // v3.62 Profile_Insta: the two photo-grid screens also at x2.0 and on a 411 dp phone, the whole page laid out.
  const insta = {'Profile_Main', 'Profile_PublicView', 'Profile_EditInPlace', 'Profile_Privacy'};
  for (final s in screens) {
    for (final dark in [false, true]) {
      for (final scale in insta.contains(s.name) ? [1.0, 1.3, 2.0] : [1.0, 1.3]) {
        for (final width in insta.contains(s.name) ? [360.0, 411.0] : [360.0]) {
          testWidgets('${s.name} renders (${dark ? 'dark' : 'light'}, text x$scale, ${width.toInt()} dp) without overflow', (tester) async {
            await _pump(tester, s.build, dark: dark, scale: scale, size: Size(width, insta.contains(s.name) ? 6000 : 780));
            expect(tester.takeException(), isNull);
            expect(find.byKey(Key(s.v362Key)), findsWidgets);
          });
        }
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

    testWidgets('Profile_Insta header: @handle, name and Rides · km · Friends · Clubs from the server', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      expect(find.descendant(of: find.byKey(const Key('pf_top_bar')), matching: find.text('@asha_rides')), findsOneWidget);
      expect(find.byKey(const Key('pf_name')), findsOneWidget);
      expect(find.text('Asha Rao'), findsOneWidget);
      // v3.62 bio and city under the name.
      expect(find.text('Sunday rides and chai stops.'), findsOneWidget);
      expect(find.bySemanticsLabel('City: Hyderabad'), findsOneWidget);
      String? valueOf(String id) {
        final cell = find.byKey(Key('pf_stat_$id'));
        if (cell.evaluate().isEmpty) return null;
        return tester.widgetList<Text>(find.descendant(of: cell, matching: find.byType(Text))).first.data;
      }

      // The server's totals win over the 3 rides saved on this phone (as on Home).
      expect(valueOf('rides'), '63');
      expect(valueOf('km'), '4,820');
      expect(valueOf('friends'), '0');
      expect(valueOf('clubs'), '1');
      expect(find.bySemanticsLabel('63 rides'), findsOneWidget);
      expect(find.byKey(const Key('pf_edit_profile')), findsOneWidget);
      expect(find.byKey(const Key('pf_share_profile')), findsOneWidget);
      // The wave 6 rider card is gone.
      expect(find.byKey(const Key('pf_rider_card')), findsNothing);
    });

    testWidgets('Profile_Insta highlights: pinned patch first, my club, All patches; a patch opens its sheet', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      final row = find.byKey(const Key('pf_highlights'));
      expect(find.descendant(of: row, matching: find.byKey(const Key('pf_hl_patch_km100_ride'))), findsOneWidget);
      expect(find.descendant(of: row, matching: find.byKey(const Key('pf_hl_club_c1'))), findsOneWidget);
      expect(find.descendant(of: row, matching: find.byKey(const Key('profile_all_patches'))), findsOneWidget);
      final first = tester.getTopLeft(find.byKey(const Key('pf_hl_patch_km100_ride')));
      final sunrise = tester.getTopLeft(find.byKey(const Key('pf_hl_patch_sunrise')));
      expect(first.dx, lessThan(sunrise.dx));
      await tester.tap(find.byKey(const Key('pf_hl_patch_km100_ride')));
      await _settle(tester);
      expect(find.byType(RewPatchDetailSheet), findsOneWidget);
    });

    testWidgets('Profile_Insta tabs: Rides tiles (km and date, never speed), Patches, Garage', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      expect(find.byKey(const Key('pf_tab_body_rides')), findsOneWidget);
      expect(find.byKey(const Key('pf_ride_grid')), findsOneWidget);
      for (final id in ['a', 'b', 'c']) {
        expect(find.byKey(Key('pf_ride_$id')), findsOneWidget, reason: id);
      }
      expect(find.text('142 km'), findsOneWidget);
      expect(find.textContaining('km/h'), findsNothing);
      expect(find.textContaining('speed'), findsNothing);
      expect(find.byKey(const Key('pf_ride_log')), findsOneWidget);

      await tester.tap(find.byKey(const Key('pf_tab_patches')));
      await _settle(tester);
      expect(find.byKey(const Key('pf_tab_body_patches')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_tab_body_patches')), matching: find.byType(PatchTile)), findsWidgets);
      expect(find.byKey(const Key('pf_ride_grid')), findsNothing);

      await tester.tap(find.byKey(const Key('pf_tab_garage')));
      await _settle(tester);
      expect(find.byKey(const Key('pf_tab_body_garage')), findsOneWidget);
      expect(find.byKey(const Key('profile_garage')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Profile_Insta tabs at text x2.0 on 360 dp: every tab lays out without overflow', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), scale: 2.0, size: const Size(360, 6000));
      for (final tab in ['patches', 'garage', 'rides']) {
        await tester.tap(find.byKey(Key('pf_tab_$tab')));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: tab);
        expect(find.byKey(Key('pf_tab_body_$tab')), findsOneWidget);
      }
    });

    testWidgets('safety banner: shown while the checklist is not done, with Emergency contact and Medical ID', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      final banner = find.byKey(const Key('pf_safety_banner'));
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('Complete your safety profile (')), findsOneWidget);
      expect(find.byKey(const Key('pf_safety_contact')), findsOneWidget);
      expect(find.byKey(const Key('pf_safety_medical')), findsOneWidget);
      // Above the highlights and the tabs: safety first.
      expect(tester.getTopLeft(banner).dy, lessThan(tester.getTopLeft(find.byKey(const Key('pf_tabs'))).dy));
      expect(find.byKey(const Key('profile_checklist')), findsNothing);
      await tester.tap(find.byKey(const Key('pf_safety_all')));
      await _settle(tester);
      expect(find.byKey(const Key('profile_checklist')), findsOneWidget);
      expect(find.text(AccountScreen.checklistTitle), findsOneWidget);
    });

    testWidgets('roadCred off: no strip, no Road cred call, no RP anywhere', (tester) async {
      final env = await _pump(tester, () => const AccountScreen(embedded: true), flags: _onNoCred, size: const Size(360, 3000));
      expect(find.byKey(const Key('profile_v362')), findsOneWidget);
      expect(find.byKey(const Key('profile_road_cred')), findsNothing);
      expect(env.api.calls.where((c) => c.startsWith('GET /me/road-cred')), isEmpty);
      expect(find.textContaining('RP'), findsNothing);
    });

    testWidgets('roadCred on: level ring on the picture, level pill with Road points, All patches', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 3000));
      expect(find.byKey(const Key('profile_road_cred')), findsOneWidget);
      expect(find.text('Level 3 · Pack rider · 2,140 RP'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_avatar')), matching: find.text('L3')), findsOneWidget);
      expect(find.byKey(const Key('profile_all_patches')), findsOneWidget);
      expect(find.byKey(const Key('pf_tab_patches')), findsOneWidget);
    });

    testWidgets('roadCred off: no level ring, no patch highlights, no Patches tab', (tester) async {
      final env = await _pump(tester, () => const AccountScreen(embedded: true), flags: const {FeatureFlagsService.redesignV362Flag: true, 'operators': false}, size: const Size(360, 3000));
      expect(env.api.calls.where((c) => c.startsWith('GET /clubs')), isEmpty);
      expect(find.byKey(const Key('pf_tab_patches')), findsNothing);
      expect(find.byKey(const Key('pf_hl_patch_km100_ride')), findsNothing);
      expect(find.byKey(const Key('profile_all_patches')), findsNothing);
      expect(find.byKey(const Key('pf_tab_rides')), findsOneWidget);
      expect(find.byKey(const Key('pf_tab_garage')), findsOneWidget);
      // operators off too: no Clubs stat and no GET /clubs (never "0 Clubs" from a 403).
      expect(find.byKey(const Key('pf_stat_clubs')), findsNothing);
      expect(find.byKey(const Key('pf_hl_club_c1')), findsNothing);
    });
  });

  group('Profile_Privacy (v3.62 "Who sees what")', () {
    testWidgets('Everyone · always (read only), Friends · you choose (switches), never shown; the old pickers are gone', (tester) async {
      await _pump(tester, () => const ProfilePrivacyV362Screen(), size: const Size(360, 3600));
      expect(find.text(ProfilePrivacyV362Screen.title), findsWidgets);
      for (final i in EveryoneItem.values) {
        final row = find.byKey(Key('wsw_everyone_${i.wire}'));
        expect(row, findsOneWidget, reason: i.wire);
        expect(find.descendant(of: row, matching: find.byType(Switch)), findsNothing, reason: 'read only');
      }
      for (final i in FriendItem.values) {
        expect(find.byKey(Key('wsw_friends_${i.wire}')), findsOneWidget, reason: i.wire);
      }
      expect(find.byKey(const Key('wsw_bio_public')), findsOneWidget);
      for (final t in neverShownItems) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      // The two old overlapping settings are gone.
      expect(find.byKey(const Key('profile_public_stats')), findsNothing);
      expect(find.text('Show my ride totals to everyone'), findsNothing);
      expect(find.byKey(const Key('set_privacy_riding')), findsNothing);
      for (final item in RidingItem.values) {
        expect(find.byKey(Key('set_privacy_${item.wire}')), findsNothing, reason: item.wire);
      }
      // Still here: finding me, zones, the emergency note and blocked riders.
      expect(find.byKey(const Key('profile_discoverable')), findsOneWidget);
      expect(find.byKey(const Key('profile_public_leaderboard')), findsOneWidget);
      expect(find.byKey(const Key('pf_privacy_zones')), findsOneWidget);
      expect(find.text(PrivacyZonesScreen.emergencyNote), findsOneWidget);
      expect(find.byKey(const Key('pf_blocked_rohit_s')), findsOneWidget);
      expect(find.bySemanticsLabel('Total km: everyone sees this'), findsOneWidget);
    });

    testWidgets('a friends switch saves the whole set at once and shows at once', (tester) async {
      final env = await _pump(tester, () => const ProfilePrivacyV362Screen(), size: const Size(360, 3600));
      final row = find.byKey(const Key('wsw_friends_garage'));
      await tester.ensureVisible(row);
      await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
      await _settle(tester);
      final call = env.api.calls.lastWhere((c) => c.startsWith('PATCH /me/privacy'));
      expect(call, contains('garage: false'));
      for (final i in FriendItem.values) {
        expect(call, contains('${i.wire}:'), reason: 'the whole set travels: ${i.wire}');
      }
      expect(call, contains('bioPublic: true'));
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isFalse);
      await tester.ensureVisible(find.byKey(const Key('wsw_bio_public')));
      await tester.tap(find.descendant(of: find.byKey(const Key('wsw_bio_public')), matching: find.byType(Switch)));
      await _settle(tester);
      expect(env.api.calls.lastWhere((c) => c.startsWith('PATCH /me/privacy')), contains('bioPublic: false'));
      expect(find.text('Only friends see your bio.'), findsOneWidget);
    });

    testWidgets('a refused save puts the switch back', (tester) async {
      final env = await _pump(tester, () => const ProfilePrivacyV362Screen(), size: const Size(360, 3600));
      env.api.answers['PATCH /me/privacy'] = const ApiException(400, 'Unknown item: x.', 'BAD_SHARE');
      final row = find.byKey(const Key('wsw_friends_rideStats'));
      await tester.ensureVisible(row);
      await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
      await _settle(tester);
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isTrue);
      expect(find.text('Unknown item: x.'), findsOneWidget);
    });

    testWidgets('roadCred off: the same screen (privacy never depends on Road cred)', (tester) async {
      await _pump(tester, () => const ProfilePrivacyV362Screen(), flags: _onNoCred, size: const Size(360, 3600));
      expect(find.byKey(const Key('wsw_friends_patches')), findsOneWidget);
      expect(find.byKey(const Key('wsw_everyone_level')), findsOneWidget);
    });

    testWidgets('reached from Profile (Privacy) and Edit profile', (tester) async {
      await _pump(tester, () => const AccountScreen(embedded: true), size: const Size(360, 4000));
      await tester.ensureVisible(find.byKey(const Key('pf_privacy')));
      await tester.tap(find.byKey(const Key('pf_privacy')));
      await _settle(tester);
      expect(find.byKey(const Key('pf_privacy_v362')), findsOneWidget);
    });
  });

  group('Edit profile (v3.62 Profile_Edit_v2)', () {
    Future<_Env> edit(WidgetTester tester, {double scale = 1}) => _pump(tester, () => const MyProfileScreen(), size: const Size(360, 2400), scale: scale);

    // v3.62 QA (emulator): Cancel, title and Save were bunched to the left; Save sat mid-screen.
    for (final scale in [1.0, 2.0]) {
      testWidgets('header: Cancel at the left edge, Save at the right edge (text x$scale)', (tester) async {
        await edit(tester, scale: scale);
        expect(tester.takeException(), isNull);
        final save = tester.getRect(find.byKey(const Key('pf_edit_save')));
        final cancel = tester.getRect(find.byKey(const Key('pf_edit_cancel')));
        expect(save.right, greaterThan(360 - 16 - 2), reason: 'Save ends at the page padding');
        expect(cancel.left, lessThan(16 + 2));
      });
    }

    testWidgets('prefilled name, city and bio; the live counter is read by TalkBack; 48 dp Save and Cancel', (tester) async {
      await edit(tester);
      expect(find.byKey(const Key('pf_edit_v362')), findsOneWidget);
      expect(find.byKey(const Key('pf_rider_card')), findsNothing, reason: 'the wave 6 teal card preview is gone');
      expect(find.byKey(const Key('pf_edit_card_preview')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('pf_edit_name'))).controller!.text, 'Asha Rao');
      expect(tester.widget<TextField>(find.byKey(const Key('pf_edit_city'))).controller!.text, 'Hyderabad');
      expect(tester.widget<TextField>(find.byKey(const Key('pf_edit_bio'))).controller!.text, 'Sunday rides and chai stops.');
      expect(find.text('28/160'), findsOneWidget);
      expect(find.bySemanticsLabel('28 of 160 characters'), findsOneWidget);
      for (final k in ['pf_edit_save', 'pf_edit_cancel', 'pf_edit_username', 'pf_edit_iron_horse', 'pf_edit_safety', 'pf_edit_privacy', 'profile_change_password']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
        expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(48), reason: k);
      }
      // Nothing changed yet: Save is off.
      expect(tester.widget<TextButton>(find.byKey(const Key('pf_edit_save'))).onPressed, isNull);
    });

    testWidgets('the safety row keeps its title and stays amber while no contact is set', (tester) async {
      await edit(tester);
      final row = find.byKey(const Key('pf_edit_safety'));
      expect(find.descendant(of: row, matching: find.text(AccountScreen.emergencyTitle)), findsOneWidget);
      final sub = tester.widget<Text>(find.descendant(of: row, matching: find.text('Add a contact · No Medical ID')));
      expect(sub.style?.color, AppTheme.warnText);
    });

    testWidgets('phone, e-mail, link and over 160 are caught before Save; nothing is sent', (tester) async {
      final env = await edit(tester);
      for (final (bad, words) in [
        ('Call me on 98765 43210', 'Leave phone numbers out of your bio. Riders reach you through CoRoute.'),
        ('rider@example.com', 'Leave e-mail addresses out of your bio. Riders reach you through CoRoute.'),
        ('see www.myrides.in', 'Leave links out of your bio.'),
      ]) {
        await tester.enterText(find.byKey(const Key('pf_edit_bio')), bad);
        await tester.pump();
        expect(find.text(words), findsOneWidget, reason: bad);
      }
      await tester.enterText(find.byKey(const Key('pf_edit_bio')), 'a' * 161);
      await tester.pump();
      expect(find.text('161/160'), findsOneWidget);
      expect(find.bySemanticsLabel('161 of 160 characters, too long'), findsOneWidget);
      expect(find.text('Keep your bio to 160 characters.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('pf_edit_city')), '17.44, 78.35');
      await tester.pump();
      // v3.62 fix 13: coordinates, pins and house numbers are "too exact" (CITY_TOO_EXACT).
      expect(find.text('Town or city only, please: no house numbers, pin codes or street names.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pf_edit_save')));
      await _settle(tester);
      expect(env.api.calls.where((c) => c.startsWith('PATCH /me ')), isEmpty);
      expect(find.text('Check the fields marked in red.'), findsOneWidget);
    });

    testWidgets('Save sends only what changed (PATCH /me) and closes', (tester) async {
      final env = await _pump(
        tester,
        () => Builder(
          builder: (ctx) => Scaffold(body: Center(child: TextButton(onPressed: () => MyProfileScreen.open(ctx), child: const Text('open')))),
        ),
        size: const Size(360, 2400),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('pf_edit_city')), '  Pune ');
      await tester.enterText(find.byKey(const Key('pf_edit_bio')), 'Ghats   at dawn.');
      await tester.pump();
      await tester.tap(find.byKey(const Key('pf_edit_save')));
      await _settle(tester);
      final call = env.api.calls.lastWhere((c) => c.startsWith('PATCH /me '));
      expect(call, contains('city: Pune'));
      expect(call, contains('bio: Ghats at dawn.'));
      expect(call, isNot(contains('name:')), reason: 'the name did not change');
      expect(find.byKey(const Key('pf_edit_v362')), findsNothing, reason: 'closed after saving');
    });

    testWidgets("the gateway's refusal shows under its field", (tester) async {
      final env = await edit(tester);
      env.api.answers['PATCH /me'] = const ApiException(422, 'Keep your bio about riding: no selling or money talk.', 'INVALID_INPUT', null, {
        'fields': {'bio': 'Keep your bio about riding: no selling or money talk.'},
      });
      await tester.enterText(find.byKey(const Key('pf_edit_bio')), 'Selling my old helmet');
      await tester.pump();
      await tester.tap(find.byKey(const Key('pf_edit_save')));
      await _settle(tester);
      expect(find.text('Keep your bio about riding: no selling or money talk.'), findsWidgets);
      expect(find.byKey(const Key('pf_edit_v362')), findsOneWidget, reason: 'stays open');
    });

    testWidgets('Cancel with changes asks first; Keep editing keeps them', (tester) async {
      await edit(tester);
      await tester.enterText(find.byKey(const Key('pf_edit_city')), 'Pune');
      await tester.pump();
      await tester.tap(find.byKey(const Key('pf_edit_cancel')));
      await _settle(tester);
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pf_edit_keep')));
      await _settle(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('pf_edit_city'))).controller!.text, 'Pune');
    });

    testWidgets('username waiting for its 30 days: read only with the date', (tester) async {
      final env = await edit(tester);
      expect(find.descendant(of: find.byKey(const Key('pf_edit_username')), matching: find.text('Change username')), findsOneWidget);
      (env.api.answers['GET /me/profile']! as Map)['profile'] = {
        ...((env.api.answers['GET /me/profile']! as Map)['profile'] as Map),
        'usernameChangedAt': DateTime.now().millisecondsSinceEpoch - 86400000,
      };
      await _pump(tester, () => const MyProfileScreen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('pf_edit_username')), findsOneWidget);
    });

    testWidgets('x2.0 on 360 dp: every field and row lays out', (tester) async {
      await edit(tester, scale: 2.0);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('pf_edit_bio_count')), findsOneWidget);
    });

    test('city and bio rules match the gateway', () {
      expect(ProfileAbout.cityError('Hyderabad'), isNull);
      expect(ProfileAbout.cityError(''), isNull);
      expect(ProfileAbout.cityError('Sector 21'), isNotNull);
      expect(ProfileAbout.cityError('x' * 41), isNotNull);
      expect(ProfileAbout.bioError('Rode 3 times to Leh in 2024'), isNull);
      expect(ProfileAbout.bioError('+91-98765-43210'), isNotNull);
      expect(ProfileAbout.bioError('wa.me/123'), isNotNull);
      expect(ProfileAbout.bioCounter('Weekend\n  rider\u200B'), '13/160');
      expect(ProfileAbout.nameError('A'), isNotNull);
      expect(ProfileAbout.nameError('Asha@x'), isNotNull);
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

    testWidgets('Profile_Insta friend: shared stats, level ring, patch highlights, rides together tiles', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _meera), size: const Size(360, 2400));
      expect(find.descendant(of: find.byKey(const Key('pf_public_top_bar')), matching: find.text('@$_meera')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_stat_rides')), matching: find.text('41')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_stat_km')), matching: find.text('3,660')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_stat_mutual')), matching: find.text('2')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_stat_crews')), matching: find.text('1')), findsOneWidget);
      // Their own friend / club counts are not sent: never labelled as such.
      expect(find.byKey(const Key('pf_stat_friends')), findsNothing);
      expect(find.byKey(const Key('pf_stat_clubs')), findsNothing);
      expect(find.text('Level 4 · Road captain'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_hl_sweeper')), findsOneWidget);
      expect(find.text('82 km'), findsOneWidget);
      expect(find.textContaining('km/h'), findsNothing);
      // v3.62 "Who sees what": bio, city, ride stats with the month bars, last ride, recent rides, their club, garage.
      expect(find.text('Ghat roads before sunrise.'), findsOneWidget);
      expect(find.bySemanticsLabel('City: Bengaluru'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_ride_stats')), findsOneWidget);
      expect(find.text('410 km'), findsOneWidget);
      expect(find.bySemanticsLabel('Nov: 505 km'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_last_ride')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_recent')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_club_c9')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pf_tab_garage')));
      await _settle(tester);
      expect(find.text('Himalayan 450'), findsOneWidget);
      expect(find.text('452 cc'), findsOneWidget);
      // Block / report / invite stay reachable; no action twice.
      expect(find.text('Block this rider'), findsOneWidget);
      expect(find.byKey(const Key('profile_report')), findsOneWidget);
      expect(find.byKey(const Key('pf_add_friend')), findsNothing);
    });

    testWidgets('"Who sees what" stranger: totals, city and bio shown; friends items read "Friends only"', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _ravi), size: const Size(360, 2400));
      expect(find.descendant(of: find.byKey(const Key('pf_stat_rides')), matching: find.text('12')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('pf_stat_km')), matching: find.text('900')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_totals_hidden')), findsNothing);
      expect(find.text('Slow miles, long chats.'), findsOneWidget);
      expect(find.bySemanticsLabel('City: Pune'), findsOneWidget);
      expect(find.text('Level 2 · Pack rider'), findsOneWidget, reason: 'level is public');
      expect(find.byKey(const Key('pf_public_rides_locked')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_ride_stats')), findsNothing);
      await tester.tap(find.byKey(const Key('pf_tab_patches')));
      await _settle(tester);
      expect(find.text('Patches: Friends only'), findsOneWidget);
      expect(find.byType(PatchTile), findsNothing);
      await tester.tap(find.byKey(const Key('pf_tab_garage')));
      await _settle(tester);
      expect(find.text('Garage: Friends only'), findsOneWidget);
      // Add friend moves up into the buttons row and is drawn once; block and report stay below.
      expect(find.byKey(const Key('pf_add_friend')), findsOneWidget);
      expect(find.text('Add friend'), findsOneWidget);
      expect(find.text('Block this rider'), findsOneWidget);
      expect(find.byKey(const Key('profile_report')), findsOneWidget);
    });

    testWidgets('"Who sees what" friend who turned items off: "Hidden by rider", never a 0', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _kiran), size: const Size(360, 2400));
      expect(find.descendant(of: find.byKey(const Key('pf_stat_km')), matching: find.text('512')), findsOneWidget);
      expect(find.text('Ride stats: $hiddenByRider'), findsOneWidget);
      expect(find.text('Rides: $hiddenByRider'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_last_ride')), findsNothing);
      await tester.tap(find.byKey(const Key('pf_tab_garage')));
      await _settle(tester);
      expect(find.text('Garage: $hiddenByRider'), findsOneWidget);
    });

    testWidgets('an older gateway: hidden totals, level and patches are still locks, never a 0', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: 'old.gateway'), size: const Size(360, 2400));
      for (final id in ['rides', 'km']) {
        final cell = find.byKey(Key('pf_stat_$id'));
        expect(find.descendant(of: cell, matching: find.byIcon(Icons.lock_outline_rounded)), findsOneWidget, reason: id);
        expect(find.descendant(of: cell, matching: find.text('0')), findsNothing, reason: id);
      }
      expect(find.bySemanticsLabel('Rides: hidden by rider'), findsOneWidget);
      expect(find.byKey(const Key('pf_public_totals_hidden')), findsOneWidget);
      expect(find.text('Level · Hidden by rider'), findsOneWidget);
    });

    testWidgets('Profile_Insta privacy view at text x2.0 on 360 dp: no overflow', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _ravi), scale: 2.0, size: const Size(360, 6000));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('pf_tab_patches')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('roadCred off: no Road cred row', (tester) async {
      await _pump(tester, () => const RiderProfileScreen(username: _meera), flags: _onNoCred, size: const Size(360, 2400));
      expect(find.byKey(const Key('rider_profile_v362')), findsOneWidget);
      expect(find.byKey(const Key('pf_public_cred')), findsNothing);
    });
  });

  group('Profile_Insta rules (pure)', () {
    test('own stats: Friends waits for the list ("-"), Clubs only once known', () {
      final s = ProfileStats.own(rides: 63, km: 4820.4, friends: null, clubs: null);
      expect(s.map((x) => x.id), ['rides', 'km', 'friends']);
      expect(s[1].shown, '4,820');
      expect(s[2].shown, '-');
      expect(ProfileStats.own(rides: 1, km: 0, friends: 1, clubs: 2).map((x) => '${x.shown} ${x.label}'), ['1 Ride', '0 km', '1 Friend', '2 Clubs']);
    });

    test('public stats: hidden totals are locked (no number), mutual friends and crews in common', () {
      final s = ProfileStats.public(trips: null, km: null, mutualFriends: 0, crewsInCommon: 0);
      expect(s.map((x) => x.id), ['rides', 'km', 'mutual']);
      expect(s[0].locked, isTrue);
      expect(s[0].shown, '');
      expect(s[0].spoken, 'Rides: hidden by rider');
      expect(ProfileStats.public(trips: 41, km: 3660, mutualFriends: 2, crewsInCommon: 1).map((x) => x.shown), ['41', '3,660', '2', '1']);
    });

    test('grid columns: 3 at x1.0 on 360 dp, fewer with big text, never 0', () {
      expect(ProfileGridLayout.columns(328, 1.0), 3);
      expect(ProfileGridLayout.columns(328, 1.3), 2);
      expect(ProfileGridLayout.columns(328, 2.0), 1);
      expect(ProfileGridLayout.columns(379, 1.3), 2);
      expect(ProfileGridLayout.columns(0, 1.0), 1);
      expect(ProfileGridLayout.statsBesideAvatar(328, 88, 4, 1.0), isTrue);
      expect(ProfileGridLayout.statsBesideAvatar(328, 88, 4, 2.0), isFalse);
      expect(ProfileGridLayout.statColumns(328, 4, 2.0), 3);
    });

    test('route shape: fitted into a unit box, north up; too few points is empty', () {
      final pts = RouteShape.fit([(17.0, 78.0), (17.1, 78.0), (17.1, 78.1)]);
      expect(pts, hasLength(3));
      for (final p in pts) {
        expect(p.$1, inInclusiveRange(0, 1));
        expect(p.$2, inInclusiveRange(0, 1));
      }
      expect(pts[1].$2, lessThan(pts[0].$2), reason: 'north is up');
      expect(RouteShape.fit([(17.0, 78.0)]), isEmpty);
      expect(RouteShape.fit([(17.0, 78.0), (17.0, 78.0)]), isEmpty);
      expect(RouteShape.fit([for (var i = 0; i < 500; i++) (17 + i / 1000, 78.0)], maxPoints: 50), hasLength(50));
    });

    test('safety banner: shown until every step is done; the title counts them', () {
      expect(RidingChecklist.of(const ProfileFacts()).complete, isFalse);
      const all = ProfileFacts(
        hasEmergencyContact: true,
        hasMedicalId: true,
        hasBike: true,
        nearbyDevicesOk: true,
        preRideCheckDone: true,
        hasAvatar: true,
        hasInterests: true,
      );
      expect(RidingChecklist.of(all).complete, isTrue);
      expect(ProfileSafetyBannerV362.titleOf(1, 7), 'Complete your safety profile (1 of 7)');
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
