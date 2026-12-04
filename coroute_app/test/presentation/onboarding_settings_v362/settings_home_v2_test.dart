// v3.62 Settings v2 (board Set_Home_v2, owner 4 Dec 2026: "so many settings, the layout was not looking good"):
//  * with `redesignV362` on, the home has no hero, the rider row, and at most six cards with Safety first;
//  * the less-used rows live one level down (Ride defaults, Maps & offline, Help & about, Reset to defaults), keep
//    their keys and work there; Safety is never reset;
//  * search still finds every setting, including the ones one level down;
//  * every Find anything highlight key still reaches its row (the group page opens for rows one level down);
//  * 360 and 411 dp wide, text x1.0 / x1.3 / x2.0, light and dark: no overflow; rows are at least 48 dp; card titles
//    are TalkBack headings;
//  * with the switch off, the old layouts (the minimal list, or the U2 grouped list) are unchanged;
//  * no group page changes a safety setting.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/app_lock_service.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/push_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/presentation/account/account_screen.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/os_widgets_v362.dart';
import 'package:coroute_app/presentation/road_cred/set_rewards_screen.dart';
import 'package:coroute_app/presentation/settings/notification_settings_screen.dart';
import 'package:coroute_app/presentation/settings/road_safety_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';
import 'package:coroute_app/presentation/settings/settings_search_body.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const Map<String, bool> _on = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true};

/// Push is only "available" with the Firebase build values; the Notifications row needs it.
class _AvailablePush extends PushService {
  _AvailablePush(super.api, {this.on = true}) : super(android: false);
  final bool on;
  @override
  bool get available => on;
}

class _Env {
  _Env(this.settings, this.lock, this.providers, this.dispose);
  final SettingsService settings;
  final AppLockService lock;
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags, {bool pushAvailable = true, bool lockOn = false}) async {
  SharedPreferences.setMockInitialValues({AppConstants.keyUserName: 'Ravi Kumar', if (lockOn) AppLockService.keyEnabled: true});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = FakeRcApi(answers: FakeRcApi.defaultAnswers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final auth = AuthService(api);
  final settings = SettingsService();
  await settings.load();
  final lock = AppLockService();
  if (lockOn) await lock.start();
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  final push = _AvailablePush(api, on: pushAvailable);
  return _Env(
    settings,
    lock,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<ThemeController>.value(value: ThemeController()),
      ChangeNotifierProvider<AppLockService>.value(value: lock),
      ChangeNotifierProvider<MetaService>.value(value: MetaService(api)),
      ChangeNotifierProvider<PushService>.value(value: push),
    ],
    () => rc.dispose(),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<_Env> _pump(
  WidgetTester tester, {
  Map<String, bool> flags = _on,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 3200),
  String? highlightKey,
  bool pushAvailable = true,
  bool lockOn = false,
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = await tester.runAsync(() => _services(flags, pushAvailable: pushAvailable, lockOn: lockOn));
  addTearDown(env!.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: env.providers,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
      home: SettingsScreen(initialHighlightKey: highlightKey),
    ),
  ));
  await _settle(tester);
  return env;
}

/// The Settings list (not the search field's own scrollable).
final Finder _list = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;

/// Back from a group page (the round back button of the design kit).
Future<void> _back(WidgetTester tester, String groupId) async {
  Navigator.of(tester.element(find.byKey(Key('settings_group_page_$groupId')))).pop();
  await _settle(tester);
}

Map<String, Object> _safety(_Env e) => {
      'crash': e.settings.crashDetection,
      'solo': e.settings.soloTimerCheckInMin,
      for (final r in RoadSafetyScreen.advisoryRows) 'adv_${r.$1}': e.settings.advisoryChoice(r.$1),
      'lock': e.lock.enabled,
      'lockDelay': e.lock.delayMinutes,
    };

/// Rows on the v2 home (with the services of this test: no FriendsService, so no leaderboard row).
const _homeKeys = [
  'settings_always_on',
  'settings_emergency_contact',
  'settings_safety_health',
  'settings_permissions',
  'settings_road_safety',
  'settings_group_ride_defaults',
  'settings_fuel',
  'settings_voice',
  'settings_group_maps_offline',
  'settings_notifications',
  'settings_rewards',
  'settings_privacy_terms',
  'settings_your_plan',
  'settings_ptt',
  'settings_appearance',
  'settings_app_lock',
  'settings_group_help_about',
  'settings_group_reset',
];

/// Rows one level down, with their group page.
const _downKeys = {
  'settings_garage': 'ride_defaults',
  'settings_cockpit_left': 'ride_defaults',
  'settings_chat_quick_replies': 'ride_defaults',
  'settings_offline_map': 'maps_offline',
  'settings_data_saver': 'maps_offline',
  'settings_nav_app': 'maps_offline',
  'settings_features_guide': 'help_about',
  'settings_send_feedback': 'help_about',
  'settings_diagnostics': 'help_about',
};

/// Every entry title and the row it must find.
final _everyEntry = <String, String>{
  'Always-on safety': 'settings_always_on',
  'Safety health': 'settings_safety_health',
  'Emergency & Medical ID': 'settings_emergency_contact',
  'Road safety': 'settings_road_safety',
  'App permissions': 'settings_permissions',
  'Fuel range': 'settings_fuel',
  'My garage': 'settings_garage',
  'Navigation app': 'settings_nav_app',
  'Left-hand cockpit': 'settings_cockpit_left',
  'Quick actions order': 'settings_chat_quick_replies',
  SettingsSearchBody.v2VoiceTitle: 'settings_voice',
  'Headset PTT': 'settings_ptt',
  'Offline maps': 'settings_offline_map',
  'Data saver': 'settings_data_saver',
  NotificationSettingsScreen.headerTitle: 'settings_notifications',
  'quiet hours': 'settings_notifications_alias',
  'App lock': 'settings_app_lock',
  'Appearance': 'settings_appearance',
  'App language': 'language',
  SetRewardsScreen.rowTitle: 'settings_rewards',
  'Privacy & terms': 'settings_privacy_terms',
  'Diagnostics': 'settings_diagnostics',
  AccountScreen.signOutTitle: 'settings_sign_out',
  'Your plan': 'settings_your_plan',
  'Features guide': 'settings_features_guide',
  'Send feedback': 'settings_send_feedback',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
  });

  group('Settings v2 home', () {
    testWidgets('no hero; the rider row; at most six cards, Safety first, in the board order', (tester) async {
      await _pump(tester);
      expect(find.byKey(const Key('settings_v2_home')), findsOneWidget);
      expect(find.byKey(const Key('settings_v362_top')), findsOneWidget);
      expect(find.byType(OsHero), findsNothing);
      expect(find.text('Tune the machine'), findsNothing);
      expect(find.byKey(const ValueKey('settings_search_input')), findsOneWidget);
      expect(find.byKey(const Key('settings_v362_rider')), findsOneWidget);
      expect(find.text(SettingsSearchBody.v2ViewProfile), findsOneWidget);

      expect(SettingsSearchBody.v2Cards.length, lessThanOrEqualTo(6));
      expect(SettingsSearchBody.v2Cards.first.title, 'Safety');
      final ids = ['safety', 'riding', 'notifications', 'privacy_account', 'devices', 'app'];
      double lastY = -1;
      for (final id in ids) {
        final f = find.byKey(Key('settings_v2_card_$id'));
        expect(f, findsOneWidget, reason: id);
        final y = tester.getTopLeft(f).dy;
        expect(y, greaterThan(lastY), reason: '$id is in the board order');
        lastY = y;
      }
      // Safety never gets a Reset link on the home; the "no switch" line sits under it.
      expect(find.text('Reset this section'), findsNothing);
      expect(find.byKey(const Key('settings_v2_safety_note')), findsOneWidget);
    });

    testWidgets('the home rows, and the rows one level down are not on the home', (tester) async {
      await _pump(tester);
      for (final k in _homeKeys) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      for (final k in [..._downKeys.keys, 'language', 'settings_sign_out']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
      // One row for the look and the language (they opened the same screen).
      expect(find.text(SettingsSearchBody.v2AppearanceLanguageTitle), findsOneWidget);
      expect(find.text(SettingsSearchBody.v2AlwaysOnBadge), findsOneWidget);
      expect(find.text('Talk & voice'), findsNothing);
      expect(find.text('Plan'), findsNothing);
    });

    testWidgets('every group page opens with its rows and the same keys', (tester) async {
      await _pump(tester);
      for (final g in SettingsSearchBody.v2Groups) {
        await tester.tap(find.byKey(ValueKey(g.rowKey)));
        await _settle(tester);
        expect(find.byKey(Key('settings_group_page_${g.id}')), findsOneWidget, reason: g.id);
        for (final e in _downKeys.entries.where((e) => e.value == g.id)) {
          expect(find.byKey(ValueKey(e.key)), findsOneWidget, reason: '${g.id} > ${e.key}');
        }
        await _back(tester, g.id);
      }
    });

    testWidgets('a switch one level down works and updates there (Data saver)', (tester) async {
      final env = await _pump(tester);
      expect(env.settings.lowData, isFalse);
      await tester.tap(find.byKey(const ValueKey('settings_group_maps_offline')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('settings_data_saver')));
      await _settle(tester);
      expect(env.settings.lowData, isTrue);
      expect(find.byKey(const Key('settings_changed_data_saver')), findsOneWidget);
      expect(tester.widget<Switch>(find.descendant(of: find.byKey(const ValueKey('settings_data_saver')), matching: find.byType(Switch))).value, isTrue);
    });

    testWidgets('Reset to defaults: the section resets, never Safety', (tester) async {
      final env = await _pump(tester);
      await env.settings.setLowData(true);
      final before = _safety(env);
      await tester.tap(find.byKey(const ValueKey('settings_group_reset')));
      await _settle(tester);
      expect(find.byKey(const Key('settings_v2_reset_note')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_reset_safety')), findsNothing);
      for (final id in ['riding', 'voice', 'offline', 'account_privacy']) {
        expect(find.byKey(ValueKey('settings_reset_$id')), findsOneWidget, reason: id);
      }
      // v3.62 audit: a reset asks first, naming what changes; Cancel changes nothing.
      await tester.tap(find.byKey(const ValueKey('settings_reset_offline')));
      await _settle(tester);
      expect(find.byKey(const Key('settings_reset_confirm')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('settings_reset_confirm')), matching: find.textContaining('Offline maps, data saver')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_reset_cancel')));
      await _settle(tester);
      expect(env.settings.lowData, isTrue);
      await tester.tap(find.byKey(const ValueKey('settings_reset_offline')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('settings_reset_ok')));
      await _settle(tester);
      expect(env.settings.lowData, isFalse);
      expect(_safety(env), before);
    });

    testWidgets('Reset account & privacy never turns App lock off (it says so)', (tester) async {
      final env = await _pump(tester, lockOn: true);
      expect(env.lock.enabled, isTrue);
      await tester.tap(find.byKey(const ValueKey('settings_group_reset')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('settings_reset_account_privacy')));
      await _settle(tester);
      expect(find.descendant(of: find.byKey(const Key('settings_reset_confirm')), matching: find.textContaining('app lock and leaderboard stay as they are')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_reset_ok')));
      await _settle(tester);
      expect(env.lock.enabled, isTrue);
    });

    testWidgets('no push on this phone (no Play services): the Notifications card stays and says so', (tester) async {
      await _pump(tester, pushAvailable: false);
      expect(find.byKey(const Key('settings_v2_card_notifications')), findsOneWidget);
      expect(find.text(SettingsSearchBody.notificationsUnavailable), findsOneWidget);
    });

    testWidgets('search finds every setting, also the ones one level down', (tester) async {
      await _pump(tester, size: const Size(360, 8000));
      for (final e in _everyEntry.entries) {
        await tester.enterText(find.byKey(const ValueKey('settings_search_input')), e.key);
        await tester.pump();
        expect(find.byKey(ValueKey(e.value.replaceAll('_alias', ''))), findsOneWidget, reason: '"${e.key}" finds ${e.value}');
      }
      // Synonyms still work; the results show under the v2 card names.
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'no signal');
      await tester.pump();
      expect(find.byKey(const ValueKey('settings_offline_map')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_data_saver')), findsOneWidget);
      expect(find.text('Riding'), findsWidgets);
      // Nothing found still says SOS and crash detection have no switch.
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'zzqx kettle');
      await tester.pump();
      expect(find.byKey(const Key('settings_v362_no_switch')), findsOneWidget);
      // Clearing the search brings the calm home back.
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), '');
      await tester.pump();
      expect(find.byKey(const Key('settings_v2_home')), findsOneWidget);
    });

    // v3.62 QA (emulator): "reset" and "defaults" found nothing; the Reset page repeated its title, showed chevrons on
    // rows that open a dialog and gave no confirmation; Settings had a search field and a Find button.
    testWidgets('search finds the pages one level down by name; one search entry on Settings', (tester) async {
      await _pump(tester, size: const Size(360, 3000));
      expect(find.byKey(const Key('settings_find_anything')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'reset');
      await tester.pump();
      expect(find.byKey(const ValueKey('settings_group_reset')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'defaults');
      await tester.pump();
      expect(find.byKey(const ValueKey('settings_group_reset')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_group_ride_defaults')), findsOneWidget);
      expect(find.text('No setting matches this search.'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings_group_reset')));
      await _settle(tester);
      expect(find.byKey(const Key('settings_group_page_reset')), findsOneWidget);
    });

    testWidgets('Reset page: title once, no chevrons on dialog rows, a confirmation after Reset', (tester) async {
      final env = await _pump(tester);
      await env.settings.setLowData(true);
      await tester.tap(find.byKey(const ValueKey('settings_group_reset')));
      await _settle(tester);
      expect(find.text('Reset to defaults'), findsOneWidget);
      final row = find.byKey(const ValueKey('settings_reset_offline'));
      expect(find.descendant(of: row, matching: find.byIcon(Icons.chevron_right_rounded)), findsNothing);
      await tester.tap(row);
      await _settle(tester);
      await tester.tap(find.byKey(const Key('settings_reset_ok')));
      await _settle(tester);
      expect(find.descendant(of: find.byKey(const Key('settings_group_page_reset')), matching: find.textContaining('reset to defaults')), findsOneWidget);
    });

    test('every entry has exactly one place in the v2 layout', () {
      final placed = [for (final c in SettingsSearchBody.v2Cards) ...SettingsSearchBody.v2EntryIds(c)];
      expect(placed.toSet().length, placed.length, reason: 'no entry in two places');
      for (final g in SettingsSearchBody.v2Groups) {
        expect(SettingsSearchBody.v2Cards.any((c) => c.items.contains('group:${g.id}')), isTrue, reason: g.id);
      }
    });
  });

  group('Find anything highlight keys', () {
    // The keys find_anything_catalog.dart opens Settings with (leaderboard needs FriendsService, not here).
    const keys = [
      'settings_always_on',
      'settings_emergency_contact',
      'settings_safety_health',
      'settings_road_safety',
      'settings_voice',
      'settings_offline_map',
      'settings_data_saver',
      'settings_notifications',
      'language',
      'settings_appearance',
      'settings_app_lock',
    ];
    for (final k in keys) {
      testWidgets('$k reaches its row', (tester) async {
        await _pump(tester, highlightKey: k, size: const Size(360, 780));
        final shown = k == 'language' ? 'settings_appearance' : k;
        expect(find.byKey(ValueKey(shown)), findsOneWidget, reason: k);
        final group = _downKeys[k];
        if (group != null) expect(find.byKey(Key('settings_group_page_$group')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('sizes, text scale, themes', () {
    for (final width in [360.0, 411.0]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        for (final dark in [false, true]) {
          testWidgets('${width.toInt()} dp, text x$scale, ${dark ? 'dark' : 'light'}: home and group pages without overflow', (tester) async {
            final env = await _pump(tester, dark: dark, scale: scale, size: Size(width, 780));
            final before = _safety(env);
            expect(tester.takeException(), isNull);
            for (var i = 0; i < 12; i++) {
              await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
              await tester.pump();
              expect(tester.takeException(), isNull);
            }
            // The group pages at the same width and text size (a tall view, so every group row is on screen).
            tester.view.physicalSize = Size(width, 6000);
            tester.state<ScrollableState>(_list).position.jumpTo(0);
            await _settle(tester);
            for (final g in SettingsSearchBody.v2Groups) {
              await tester.tap(find.byKey(ValueKey(g.rowKey)));
              await _settle(tester);
              expect(find.byKey(Key('settings_group_page_${g.id}')), findsOneWidget);
              expect(tester.takeException(), isNull, reason: g.id);
              await _back(tester, g.id);
            }
            expect(_safety(env), before, reason: 'Settings v2 never changes a safety setting');
          });
        }
      }
    }
  });

  group('TalkBack and touch targets', () {
    testWidgets('card titles are headings; every row is at least 48 dp; one node per row', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, scale: 1.3);
      for (final c in SettingsSearchBody.v2Cards) {
        final node = tester.getSemantics(find.bySemanticsLabel(c.title).first);
        expect(node.getSemanticsData().hasFlag(SemanticsFlag.isHeader), isTrue, reason: c.title);
      }
      for (final k in _homeKeys) {
        expect(tester.getSize(find.byKey(ValueKey(k))).height, greaterThanOrEqualTo(48), reason: k);
      }
      expect(tester.getSize(find.byKey(const Key('settings_v362_rider'))).height, greaterThanOrEqualTo(48));
      // A switch row reads as one toggle with its title.
      final ptt = tester.getSemantics(find.ancestor(of: find.byKey(const ValueKey('settings_ptt')), matching: find.byType(MergeSemantics)).first);
      expect(ptt.getSemanticsData().hasFlag(SemanticsFlag.hasToggledState), isTrue);
      expect(ptt.label, contains('Headset PTT'));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });
  });

  group('switch off: the old layouts, unchanged', () {
    testWidgets('both switches off: the v3.61 minimal list', (tester) async {
      await _pump(tester, flags: const {});
      expect(find.byKey(const ValueKey('settings_more')), findsOneWidget);
      expect(find.byKey(const Key('settings_v2_home')), findsNothing);
      expect(find.byKey(const ValueKey('settings_group_reset')), findsNothing);
    });

    testWidgets('settingsSearch only: the U2 grouped list with its section resets and old titles', (tester) async {
      await _pump(tester, flags: const {'settingsSearch': true});
      expect(find.byKey(const Key('settings_v2_home')), findsNothing);
      expect(find.byKey(const Key('settings_v362_top')), findsNothing);
      expect(find.text('Talk & voice'), findsWidgets);
      expect(find.byKey(const ValueKey('settings_reset_offline')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_data_saver')), findsOneWidget);
      expect(find.byKey(const ValueKey('language')), findsOneWidget);
      expect(find.text('Voice & alerts'), findsOneWidget);
    });
  });
}
