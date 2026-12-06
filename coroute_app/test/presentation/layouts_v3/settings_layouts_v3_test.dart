// v3.62 Bold / Calm layouts: Settings home and the Layout page (owner-approved 5 Dec 2026; canvases
// docs/design/v3.62_redesign/Settings_{Bold,Calm}*.dc.html, Layout_Picker*.dc.html):
//  * Bold and Calm: search is first, the Safety card is the first card, the Always-on row shows once with its key;
//  * Settings → App → "Layout" (id `layout`, rowKey `settings_layout`) opens the Layout page; search finds "Layout";
//  * a tap on a tile applies at once with an Undo snackbar; Undo puts the old layout back; the chosen tile does nothing;
//  * "Reset to defaults" (Account & privacy) puts the layout back to Bold; safety settings are untouched;
//  * with `homeStoriesV3` off: today's Settings v2, no Layout row;
//  * 360 dp, text x1.3 / x2.0, light and dark: no overflow; TalkBack labels (radio tiles, jump strip, always on).
import 'package:flutter/material.dart';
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
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/push_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/layouts_v3/settings_profile/layout_picker_page.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
};
const Map<String, bool> _layoutsOff = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true};

class _AvailablePush extends PushService {
  _AvailablePush(super.api) : super(android: false);
  @override
  bool get available => true;
}

class _Env {
  _Env(this.settings, this.providers, this.dispose);
  final SettingsService settings;
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags, AppLayout layout) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.keyUserId: 'rider_1',
    AppConstants.keyUserRole: AppConstants.riderRole,
    AppConstants.keyUserName: 'Ravi Kumar',
  });
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = FakeRcApi(answers: FakeRcApi.defaultAnswers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final auth = AuthService(api);
  final settings = SettingsService();
  await settings.load();
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  // The signed-in rider's layout (main.dart binds it the same way).
  await AppLayoutStore.shared.useRider('rider_1');
  await AppLayoutStore.shared.set(layout);
  return _Env(
    settings,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<ThemeController>.value(value: ThemeController()),
      ChangeNotifierProvider<AppLockService>.value(value: AppLockService()),
      ChangeNotifierProvider<MetaService>.value(value: MetaService(api)),
      ChangeNotifierProvider<PushService>.value(value: _AvailablePush(api)),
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
  AppLayout layout = AppLayout.bold,
  bool dark = false,
  double scale = 1,
  Size size = const Size(360, 3600),
  Widget home = const SettingsScreen(),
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
      home: home,
    ),
  ));
  await _settle(tester);
  return env;
}

double _top(WidgetTester tester, String key) => tester.getTopLeft(find.byKey(Key(key)).first).dy;

Future<void> _tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await _settle(tester);
}

void main() {
  setUp(() => AppLayoutStore.shared.resetForTest());
  tearDown(() => AppLayoutStore.shared.resetForTest());

  group('Settings home', () {
    testWidgets('Bold: search first, then the hero and the Safety card first; jump strip; one Always-on row', (tester) async {
      await _pump(tester);
      expect(find.byKey(const Key('settings_bold_hero')), findsOneWidget);
      expect(find.byKey(const Key('settings_v2_home_bold')), findsOneWidget);
      expect(find.byKey(const Key('settings_v2_home')), findsNothing);
      expect(_top(tester, 'settings_search_input'), lessThan(_top(tester, 'settings_bold_hero')));
      expect(_top(tester, 'settings_v2_card_safety'), lessThan(_top(tester, 'settings_v2_card_riding')));
      expect(find.byKey(const ValueKey('settings_always_on')), findsOneWidget);
      expect(find.byKey(const Key('settings_jump_strip')), findsOneWidget);
      expect(find.byKey(const Key('settings_v2_safety_note')), findsOneWidget);
      expect(find.text('Tune the machine'), findsOneWidget);
      // The Layout row in the App card, value "Bold".
      expect(find.byKey(const ValueKey('settings_layout')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_app_layout')), findsNothing);
    });

    testWidgets('Calm: bands, the teal Always-on card first, no hero and no jump strip', (tester) async {
      await _pump(tester, layout: AppLayout.calm);
      expect(find.byKey(const Key('settings_v2_home_calm')), findsOneWidget);
      expect(find.byKey(const Key('settings_bold_hero')), findsNothing);
      expect(find.byKey(const Key('settings_jump_strip')), findsNothing);
      expect(_top(tester, 'settings_search_input'), lessThan(_top(tester, 'settings_v2_card_safety')));
      expect(_top(tester, 'settings_v2_card_safety'), lessThan(_top(tester, 'settings_v2_card_riding')));
      expect(_top(tester, 'settings_always_on'), lessThan(_top(tester, 'settings_emergency_contact')));
      expect(find.byKey(const ValueKey('settings_always_on')), findsOneWidget);
    });

    testWidgets('the jump strip scrolls to a card', (tester) async {
      await _pump(tester, size: const Size(360, 780));
      await tester.scrollUntilVisible(find.byKey(const Key('settings_jump_strip')), 200,
          scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('settings_jump_app')));
      await _settle(tester);
      final before = _top(tester, 'settings_v2_card_app');
      await tester.tap(find.byKey(const Key('settings_jump_app')));
      await _settle(tester);
      expect(_top(tester, 'settings_v2_card_app'), lessThan(before));
    });

    testWidgets('the layout follows a change at once (Calm → Bold while open)', (tester) async {
      await _pump(tester, layout: AppLayout.calm);
      expect(find.byKey(const Key('settings_v2_home_calm')), findsOneWidget);
      await tester.runAsync(() => AppLayoutStore.shared.set(AppLayout.bold));
      await _settle(tester);
      expect(find.byKey(const Key('settings_v2_home_bold')), findsOneWidget);
    });
  });

  group('Layout page', () {
    testWidgets('search finds "Layout" and the row opens the page', (tester) async {
      await _pump(tester);
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'layout');
      await _settle(tester);
      expect(find.byKey(const ValueKey('settings_layout')), findsOneWidget);
      await _tapKey(tester, 'settings_layout');
      expect(find.byKey(const Key('layout_picker_page')), findsOneWidget);
      expect(find.text(LayoutPickerPage.heading), findsOneWidget);
      expect(find.byKey(const Key('layout_same_in_both')), findsOneWidget);
    });

    testWidgets('a tap applies at once; Undo puts it back; the chosen tile does nothing', (tester) async {
      await _pump(tester, home: const LayoutPickerPage(), size: const Size(360, 1400));
      expect(AppLayoutStore.shared.layout, AppLayout.bold);
      await tester.tap(find.byKey(const Key('layout_tile_calm')));
      await _settle(tester);
      expect(AppLayoutStore.shared.layout, AppLayout.calm);
      expect(find.text('Layout set to Calm'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await _settle(tester);
      expect(AppLayoutStore.shared.layout, AppLayout.bold);
      // The chosen tile again: no change, no snackbar.
      await tester.pump(const Duration(seconds: 6));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('layout_tile_bold')));
      await _settle(tester);
      expect(AppLayoutStore.shared.layout, AppLayout.bold);
      expect(find.text('Layout set to Bold'), findsNothing);
    });

    testWidgets('the preview switch changes the preview; TalkBack reads the radio tiles', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, home: const LayoutPickerPage(), size: const Size(360, 1400));
      expect(find.bySemanticsLabel(RegExp(r'^Bold\. Big teal hero, big numbers\. Made for a quick glance\. Selected, 1 of 2$')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Calm\. Clean bands, tighter rows, quieter colour\. 2 of 2$')), findsOneWidget);
      expect(find.bySemanticsLabel('Preview Profile, 2 of 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('layout_preview_profile')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  });

  group('Reset to defaults', () {
    testWidgets('the Account & privacy reset puts the layout back to Bold; safety untouched', (tester) async {
      final env = await _pump(tester, layout: AppLayout.calm);
      final crash = env.settings.crashDetection;
      await _tapKey(tester, 'settings_group_reset');
      expect(find.textContaining('back to Bold'), findsOneWidget);
      await _tapKey(tester, 'settings_reset_account_privacy');
      await tester.tap(find.byKey(const Key('settings_reset_ok')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(AppLayoutStore.shared.layout, AppLayout.bold);
      expect(env.settings.crashDetection, crash);
      expect(find.byKey(const ValueKey('settings_reset_safety')), findsNothing);
    });
  });

  group('switch off', () {
    testWidgets('homeStoriesV3 off: today\'s Settings v2, no Layout row, search finds no Layout', (tester) async {
      await _pump(tester, flags: _layoutsOff, layout: AppLayout.calm);
      expect(find.byKey(const Key('settings_v2_home')), findsOneWidget);
      expect(find.byKey(const Key('settings_bold_hero')), findsNothing);
      expect(find.byKey(const Key('settings_v2_home_calm')), findsNothing);
      expect(find.byKey(const ValueKey('settings_layout')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'layout');
      await _settle(tester);
      expect(find.byKey(const ValueKey('settings_layout')), findsNothing);
    });
  });

  group('TalkBack', () {
    testWidgets('jump strip and Always-on labels', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      expect(find.bySemanticsLabel(RegExp(r'^Jump to Riding, 1 of \d$')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'always on, no switch$')), findsOneWidget);
      handle.dispose();
    });
  });

  group('Find anything highlight keys reach their row', () {
    for (final layout in AppLayout.values) {
      for (final (key, scale) in [
        ('settings_layout', 1.0),
        ('settings_always_on', 1.0),
        ('settings_app_lock', 1.0),
        ('settings_appearance', 1.0),
        ('settings_notifications', 1.0),
        ('settings_layout', 2.0),
        ('settings_app_lock', 2.0),
      ]) {
        testWidgets('${layout.name}: $key (text x$scale)', (tester) async {
          await _pump(tester, layout: layout, scale: scale, size: const Size(360, 780), home: SettingsScreen(initialHighlightKey: key));
          await _settle(tester);
          final row = find.byKey(ValueKey(key));
          expect(row, findsOneWidget);
          final r = tester.getRect(row);
          expect(r.top, greaterThanOrEqualTo(0));
          expect(r.top, lessThan(780));
        });
      }
      testWidgets('${layout.name}: a row one level down opens its group page', (tester) async {
        await _pump(tester, layout: layout, size: const Size(360, 780), home: const SettingsScreen(initialHighlightKey: 'settings_offline_map'));
        await _settle(tester);
        expect(find.byKey(const Key('settings_group_page_maps_offline')), findsOneWidget);
      });
    }
  });

  for (final layout in AppLayout.values) {
    for (final dark in [false, true]) {
      for (final scale in [1.3, 2.0]) {
        testWidgets('Settings ${layout.name} (${dark ? 'dark' : 'light'}, text x$scale, 360 dp): no overflow', (tester) async {
          await _pump(tester, layout: layout, dark: dark, scale: scale, size: const Size(360, 7000));
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key('settings_v2_home_${layout.name}')), findsOneWidget);
        });
      }
    }
  }
  for (final dark in [false, true]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('Layout page (${dark ? 'dark' : 'light'}, text x$scale, 360 dp): no overflow', (tester) async {
        await _pump(tester, home: const LayoutPickerPage(), dark: dark, scale: scale, size: const Size(360, 3000));
        expect(tester.takeException(), isNull);
        for (final t in LayoutPreviewTarget.values) {
          await tester.tap(find.byKey(Key('layout_preview_${t.name}')));
          await _settle(tester);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }
}
