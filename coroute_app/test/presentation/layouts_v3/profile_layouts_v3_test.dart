// v3.62 Bold / Calm layouts: Profile, own and another rider's view (owner-approved 5 Dec 2026; canvases
// docs/design/v3.62_redesign/Profile_{Bold,Calm}*.dc.html):
//  * own: Bold draws the teal hero (same keys: header, avatar, name, stats, Edit / Share, safety banner, tabs,
//    emergency row); Calm is today's photo-grid head;
//  * friend view: "Everyone sees ride totals, level and city. Friends see what <name> allows." over the tabs in both
//    layouts; locks stay ("Friends only" for a stranger, "Hidden by rider" for a friend who turned items off);
//  * with `homeStoriesV3` off: today's screens, no explainer line;
//  * 360 dp, text x1.3 / x2.0, light and dark: no overflow; TalkBack: each stat one label.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/chat_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/chat/chat_thread_screen.dart';
import 'package:coroute_app/presentation/account/account_screen.dart';
import 'package:coroute_app/presentation/layouts_v3/settings_profile/layouts_v3.dart';
import 'package:coroute_app/presentation/layouts_v3/settings_profile/profile_bold_v3.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_insta_v362.dart';
import 'package:coroute_app/presentation/social/rider_profile_screen.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.ridingPrivacyFlag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
};
const Map<String, bool> _layoutsOff = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.ridingPrivacyFlag: true,
};

const String _meera = 'meera.rides';
const String _kiran = 'kiran.private';
const String _ravi = 'ravi.hides';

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
          'city': 'Hyderabad',
          'bio': 'Sunday rides and chai stops.',
          'friendsSee': {'rideStats': true, 'rideList': true, 'garage': true, 'patches': true, 'clubs': true, 'riderScore': true, 'lastRide': true},
          'bioPublic': true,
        },
        'stats': {'trips': 63, 'totalKm': 4820, 'ridingHours': 142, 'longestTripKm': 320, 'largestGroup': 9, 'memberSince': kNow - 400 * 86400000},
      },
      'GET /friends': {'ok': true, 'friends': [], 'incoming': [], 'outgoing': [], 'blocked': []},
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
          'stats': {'trips': 41, 'totalKm': 3660, 'ridingHours': 120, 'score': 82, 'longestTripKm': 410, 'avgTripKm': 89},
          'actions': ['message', 'invite_to_trip', 'remove_friend', 'block', 'report'],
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
        },
      },
      'GET /users/$_meera/rides-together': {'ok': true, 'count': 0, 'rides': []},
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
      'GET /users/$_ravi/rides-together': {'ok': true, 'count': 0, 'rides': []},
      'GET /clubs': {'clubs': [], 'invites': []},
      // v3.62: Message on a rider's profile opens the DM. The chat's own meta carries no display name here, so the
      // title can only come from the profile (the old build showed "Chat", or the username from `title`).
      'POST /chats/dm': {
        'ok': true,
        'chat': {'chatId': 'dm_meera', 'kind': 'dm', 'title': _meera},
      },
      'GET /chats/dm_meera/messages': {
        'ok': true,
        'chat': {'chatId': 'dm_meera', 'kind': 'dm', 'title': _meera, 'username': _meera, 'canSend': true},
        'messages': [],
        'more': false,
      },
    };

class _Env {
  _Env(this.providers, this.dispose);
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags, AppLayout layout) async {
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
  final friends = FriendsService(api, autoStart: false);
  final storage = TripStorageService(api);
  final chat = ChatService(api, autoStart: false);
  await storage.loadSavedTrips();
  await friends.refreshAll();
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  await AppLayoutStore.shared.useRider('rider_1');
  await AppLayoutStore.shared.set(layout);
  return _Env(
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<MetaService>.value(value: MetaService(api)),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
      ChangeNotifierProvider<TripStorageService>.value(value: storage),
      ChangeNotifierProvider<ChatService>.value(value: chat),
    ],
    () {
      chat.dispose();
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

Future<void> _pump(
  WidgetTester tester,
  Widget Function() home, {
  Map<String, bool> flags = _on,
  AppLayout layout = AppLayout.bold,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 6000),
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags, layout));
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
}

Widget _own() => const AccountScreen(embedded: true);
Widget _rider(String u) => RiderProfileScreen(username: u);

void main() {
  setUp(() => AppLayoutStore.shared.resetForTest());
  tearDown(() => AppLayoutStore.shared.resetForTest());

  group('own profile', () {
    testWidgets('Bold: the hero head with the same keys; Edit profile and the safety rows stay', (tester) async {
      await _pump(tester, _own);
      expect(find.byType(ProfileBoldHeroV3), findsOneWidget);
      expect(find.byType(ProfileHeaderV362), findsNothing);
      for (final k in ['pf_header', 'pf_top_bar', 'pf_avatar', 'pf_name', 'pf_about', 'profile_settings', 'pf_edit_profile', 'pf_share_profile', 'pf_tabs', 'profile_emergency', 'pf_stat_rides', 'pf_stat_km']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.text('Hyderabad'), findsOneWidget);
    });

    testWidgets('Calm: today\'s photo-grid head', (tester) async {
      await _pump(tester, _own, layout: AppLayout.calm);
      expect(find.byType(ProfileBoldHeroV3), findsNothing);
      expect(find.byType(ProfileHeaderV362), findsOneWidget);
      expect(find.byKey(const Key('pf_edit_profile')), findsOneWidget);
      expect(find.byKey(const Key('profile_emergency')), findsOneWidget);
    });

    testWidgets('the head follows a layout change at once', (tester) async {
      await _pump(tester, _own, layout: AppLayout.calm);
      expect(find.byType(ProfileHeaderV362), findsOneWidget);
      await tester.runAsync(() => AppLayoutStore.shared.set(AppLayout.bold));
      await _settle(tester);
      expect(find.byType(ProfileBoldHeroV3), findsOneWidget);
    });

    testWidgets('switch off: today\'s head even with Bold saved', (tester) async {
      await _pump(tester, _own, flags: _layoutsOff);
      expect(find.byType(ProfileBoldHeroV3), findsNothing);
      expect(find.byType(ProfileHeaderV362), findsOneWidget);
    });

    testWidgets('TalkBack: each stat is one label', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _own);
      expect(find.bySemanticsLabel(RegExp(r'^\d[\d,]* rides$')), findsOneWidget);
      handle.dispose();
    });
  });

  group('another rider', () {
    for (final layout in AppLayout.values) {
      testWidgets('${layout.name}: the "Everyone sees" line for a friend; Message on top', (tester) async {
        await _pump(tester, () => _rider(_meera), layout: layout);
        expect(find.text(LayoutWordsV3.everyoneSees('Meera')), findsOneWidget);
        expect(find.textContaining('Friends see what Meera allows.'), findsOneWidget);
        expect(find.byKey(const Key('profile_message')), findsOneWidget);
        expect(find.byType(ProfileBoldHeroV3), layout == AppLayout.bold ? findsOneWidget : findsNothing);
        expect(find.text('Bengaluru'), findsOneWidget);
      });

      testWidgets('${layout.name}: a friend who turned items off shows locks, never a 0', (tester) async {
        await _pump(tester, () => _rider(_kiran), layout: layout);
        expect(find.byKey(const Key('pf_public_stats_hidden')), findsOneWidget);
        expect(find.byKey(const Key('pf_public_rides_hidden')), findsOneWidget);
        expect(find.text('Ride stats: Hidden by rider'), findsOneWidget);
      });

      testWidgets('${layout.name}: a stranger sees one "Friends only" lock and Add friend', (tester) async {
        await _pump(tester, () => _rider(_ravi), layout: layout);
        expect(find.byKey(const Key('pf_public_rides_locked')), findsOneWidget);
        expect(find.byKey(const Key('pf_add_friend')), findsOneWidget);
        expect(find.text(LayoutWordsV3.everyoneSees('Ravi')), findsOneWidget);
        // Bold never shows a bike for someone else (the garage is a friends item).
        expect(find.textContaining('Himalayan'), findsNothing);
      });
    }

    // v3.62: a DM opened from a rider profile is titled with the rider's short display name, never "Chat" or the
    // username (the profile passes displayName to ChatThreadScreen.openWithFriend), with layouts on and switch off.
    for (final layoutsOn in [true, false]) {
      testWidgets('Message opens the DM titled with the display name (${layoutsOn ? 'layouts on' : 'switch off'})', (tester) async {
        await _pump(tester, () => _rider(_meera), flags: layoutsOn ? _on : _layoutsOff);
        await tester.ensureVisible(find.byKey(const Key('profile_message')));
        await tester.tap(find.byKey(const Key('profile_message')));
        await _settle(tester);
        expect(find.byType(ChatThreadScreen), findsOneWidget);
        expect(tester.widget<ChatThreadScreen>(find.byType(ChatThreadScreen)).title, 'Meera');
        final bar = find.byType(AppBar);
        expect(find.descendant(of: bar, matching: find.text('Meera')), findsOneWidget);
        expect(find.descendant(of: bar, matching: find.text('Chat')), findsNothing);
        expect(find.descendant(of: bar, matching: find.textContaining(_meera)), findsNothing);
      });
    }

    testWidgets('switch off: no "Everyone sees" line, today\'s head', (tester) async {
      await _pump(tester, () => _rider(_meera), flags: _layoutsOff);
      expect(find.byKey(const Key('pf_public_who_sees')), findsNothing);
      expect(find.byType(ProfileBoldHeroV3), findsNothing);
    });
  });

  for (final layout in AppLayout.values) {
    for (final dark in [false, true]) {
      for (final scale in [1.3, 2.0]) {
        final mode = '${layout.name}, ${dark ? 'dark' : 'light'}, text x$scale, 360 dp';
        testWidgets('own profile ($mode): no overflow', (tester) async {
          await _pump(tester, _own, layout: layout, dark: dark, scale: scale);
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('profile_v362')), findsOneWidget);
        });
        testWidgets('friend profile ($mode): no overflow', (tester) async {
          await _pump(tester, () => _rider(_meera), layout: layout, dark: dark, scale: scale);
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('rider_profile_v362')), findsOneWidget);
        });
      }
    }
  }
}
