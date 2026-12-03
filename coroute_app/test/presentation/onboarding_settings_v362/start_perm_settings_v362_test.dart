// v3.62 wave 6 sign-in, onboarding, permissions and Settings (design canvas "CoRoute v3.62 Redesign", boards Start_*,
// Perm_* and Set_*):
//  * every screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * with `redesignV362` off, the entry screens keep their old layout and no v3.62 key shows;
//  * the permission step shows the service's reason word for word and Allow / Not now; the gate list keeps
//    "Allow all needed" and Continue; Done blocks Continue while a needed item is off;
//  * create account pages through the same fields and only the last step submits (the same checks, the same texts);
//  * sign out keeps "Keep emergency info on this phone" on by default and the same keys;
//  * the safety settings (crash detection, solo check-in timer, advisory choices, app lock) are the same before and
//    after every v3.62 screen, and the always-on list on Set_RideSafety is the Settings list word for word;
//  * Start_Points shows only with `roadCred` on and never the board's "Smooth, steady riding".
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/app_lock_service.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/permissions_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/safety/advisory_alerts.dart';
import 'package:coroute_app/presentation/account/sign_out_flow.dart';
import 'package:coroute_app/presentation/auth/check_inbox_screen.dart';
import 'package:coroute_app/presentation/auth/complete_profile_screen.dart';
import 'package:coroute_app/presentation/auth/login_screen.dart';
import 'package:coroute_app/presentation/onboarding/permissions_screen.dart';
import 'package:coroute_app/presentation/onboarding/welcome_screen.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/settings_v362_screens.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/start_v362_screens.dart';
import 'package:coroute_app/presentation/settings/notification_settings_screen.dart';
import 'package:coroute_app/presentation/settings/road_safety_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';

import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const Map<String, bool> _on = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true};
const Map<String, bool> _onNoCred = {FeatureFlagsService.redesignV362Flag: true};
const Map<String, bool> _off = {};

class _Env {
  _Env(this.api, this.settings, this.lock, this.providers, this.dispose);
  final FakeRcApi api;
  final SettingsService settings;
  final AppLockService lock;
  final List<ChangeNotifierProvider> providers;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = FakeRcApi(answers: FakeRcApi.defaultAnswers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final auth = AuthService(api);
  final settings = SettingsService();
  final theme = ThemeController();
  final lock = AppLockService();
  final meta = MetaService(api);
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  return _Env(
    api,
    settings,
    lock,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
      ChangeNotifierProvider<AppLockService>.value(value: lock),
      ChangeNotifierProvider<MetaService>.value(value: meta),
    ],
    () => rc.dispose(),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Env> _pump(WidgetTester tester, Widget Function() home, {Map<String, bool> flags = _on, bool dark = false, double scale = 1, Size size = const Size(360, 780)}) async {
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

const _items = [
  PermissionItem(key: 'location', title: 'Location while using the app', reason: 'We need your location so your riding group can see your position during an active ride.', required: true, granted: true),
  PermissionItem(
    key: 'locationAlways',
    title: 'Location in the background',
    reason: 'CoRoute collects your location to share your live position with your riding group and to send it with an SOS or crash alert, even when the app is closed or not in use.',
    required: true,
    granted: false,
  ),
  PermissionItem(key: 'notification', title: 'Notifications', reason: 'Required to keep background ride tracking alive and show SOS or crash alerts immediately.', required: true, granted: true),
  PermissionItem(key: 'sms', title: 'Emergency texts', reason: 'CoRoute sends a text from your phone to your emergency contacts.', required: false, granted: false),
  PermissionItem(key: 'microphone', title: 'Microphone', reason: 'Used only when you turn Voice mic on for group talk.', required: false, granted: true),
];

Widget _scroll(Widget child) => Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(20), child: child));

class _Screen {
  const _Screen(this.name, this.build, this.key);
  final String name;
  final Widget Function() build;
  final String key;
}

/// What must never change: the safety values of the services, read before and after a screen.
Map<String, Object> _safety(_Env e) => {
      'crash': e.settings.crashDetection,
      'solo': e.settings.soloTimerCheckInMin,
      for (final r in RoadSafetyScreen.advisoryRows) 'adv_${r.$1}': e.settings.advisoryChoice(r.$1),
      'lock': e.lock.enabled,
      'lockDelay': e.lock.delayMinutes,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
  });

  final screens = <_Screen>[
    _Screen('Start_Splash', () => const StartSplashV362(), 'start_splash_v362'),
    _Screen('Start_Welcome', () => const WelcomeScreen(), 'start_welcome_v362'),
    _Screen('Start_SignIn', () => const LoginScreen(), 'signin_v362'),
    _Screen('Start_SignUp', () => const LoginScreen(startInRegister: true), 'signup_v362'),
    _Screen('Start_Verify', () => CheckInboxScreen(email: 'rider@example.com', resend: () async => null, resendAfterSec: 30), 'check_inbox_v362'),
    _Screen('Start_Emergency', () => const CompleteProfileScreen(forced: true, isGoogleUser: true), 'complete_profile_v362'),
    _Screen('Start_Theme', () => const StartThemeScreen(), 'start_theme_v362'),
    _Screen('Start_Ready', () => const StartReadyScreen(name: 'Ravi Kumar'), 'start_ready_v362'),
    _Screen('Perm_Welcome', () => _scroll(PermWelcomeV362(items: _items, onStart: () {}, onLater: () {})), 'perm_v362_welcome'),
    _Screen('Perm_BackgroundLocation', () => _scroll(PermStepV362(item: _items[1], step: 2, total: 5, onAllow: () {}, onNotNow: () {})), 'perm_v362_step_locationAlways'),
    _Screen('Perm_EmergencyTexts', () => _scroll(PermStepV362(item: _items[3], step: 4, total: 5, onAllow: () {}, onNotNow: () {})), 'perm_v362_step_sms'),
    _Screen('Perm_Denied', () => _scroll(PermOutcomeV362(item: _items[1], onOpenSettings: () {}, onNext: () {})), 'perm_v362_denied'),
    _Screen('Perm_Done', () => _scroll(PermDoneV362(items: _items, onFix: (_) {}, onContinue: () {})), 'perm_v362_done'),
    _Screen('Perm_ListLater', () => _scroll(const PermListHeroV362(ready: 3, total: 5, missingRequired: 1, checking: false)), 'perm_v362_list'),
    _Screen('Set_Home', () => const SettingsScreen(), 'settings_search_input'),
    _Screen('Set_AppLock', () => const SetAppLockV362Screen(), 'set_app_lock_v362'),
    _Screen('Set_LanguageUnits', () => const SetLanguageV362Screen(), 'set_language_v362'),
    _Screen('Set_Notifications', () => const NotificationSettingsScreen(), 'notif_v362'),
    _Screen('Set_OfflineMaps', () => const SetOfflineMapsV362Screen(), 'set_offline_v362'),
    _Screen('Set_RideSafety', () => const RoadSafetyScreen(), 'road_safety_v362'),
  ];

  for (final s in screens) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('${s.name} renders (${dark ? 'dark' : 'light'}, text x$scale) without overflow', (tester) async {
          final env = await _pump(tester, s.build, dark: dark, scale: scale);
          final before = _safety(env);
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key(s.key)), findsWidgets);
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
          await _settle(tester);
          expect(tester.takeException(), isNull);
          expect(_safety(env), before, reason: 'a v3.62 screen must never change a safety setting');
        });
      }
    }
  }

  group('switch off: the old layouts, unchanged', () {
    final old = <_Screen>[
      _Screen('Welcome', () => const WelcomeScreen(), 'start_welcome_v362'),
      _Screen('Sign in', () => const LoginScreen(), 'signin_v362'),
      _Screen('Create account', () => const LoginScreen(startInRegister: true), 'signup_v362'),
      _Screen('Check inbox', () => CheckInboxScreen(email: 'rider@example.com', resend: () async => null), 'check_inbox_v362'),
      _Screen('Safety details', () => const CompleteProfileScreen(forced: true), 'complete_profile_v362'),
      _Screen('Settings', () => const SettingsScreen(), 'settings_v362_top'),
      _Screen('Notifications', () => const NotificationSettingsScreen(), 'notif_v362'),
      _Screen('Road safety', () => const RoadSafetyScreen(), 'road_safety_v362'),
    ];
    for (final s in old) {
      testWidgets('${s.name}: no v3.62 layout', (tester) async {
        await _pump(tester, s.build, flags: _off);
        expect(find.byKey(Key(s.key)), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Settings keeps the v3.61 minimal list (Advanced toggle) with both switches off', (tester) async {
      await _pump(tester, () => const SettingsScreen(), flags: _off);
      expect(find.byKey(const ValueKey('settings_more')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_search_input')), findsNothing);
    });

    testWidgets('Welcome keeps the v3.58 headline and buttons', (tester) async {
      await _pump(tester, () => const WelcomeScreen(), flags: _off);
      expect(find.byKey(const Key('welcome_get_started')), findsOneWidget);
      expect(find.text(WelcomeScreen.valueLine), findsOneWidget);
    });
  });

  group('Start_*', () {
    testWidgets('Start_Points is the fourth slide only with roadCred, with the gateway values and no speed reason', (tester) async {
      await _pump(tester, () => const WelcomeScreen());
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('welcome_get_started')));
        await _settle(tester);
      }
      expect(find.byKey(const Key('start_points_v362')), findsOneWidget);
      expect(find.text('+50 RP'), findsOneWidget);
      expect(find.textContaining('Smooth'), findsNothing);
      expect(find.text(WelcomeScreen.getStarted), findsOneWidget);
    });

    testWidgets('without roadCred there are three slides and no points', (tester) async {
      await _pump(tester, () => const WelcomeScreen(), flags: _onNoCred);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('welcome_get_started')));
        await _settle(tester);
      }
      expect(find.text(WelcomeScreen.getStarted), findsOneWidget);
      expect(find.byKey(const Key('start_points_v362')), findsNothing);
      expect(find.textContaining('RP'), findsNothing);
    });

    testWidgets('create account: Continue never sends; the last step runs the same checks and opens the step of the error', (tester) async {
      final env = await _pump(tester, () => const LoginScreen(startInRegister: true));
      await tester.enterText(find.byType(TextField).at(0), 'rider@example.com');
      for (var i = 0; i < 3; i++) {
        await tester.ensureVisible(find.byKey(const Key('signup_v362_continue')));
        await tester.tap(find.byKey(const Key('signup_v362_continue')));
        await _settle(tester);
      }
      expect(env.api.calls.where((c) => c.startsWith('POST')), isEmpty);
      expect(find.text(ProfileFormNote.note), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('signup_v362_create')));
      await tester.tap(find.byKey(const Key('signup_v362_create')));
      await _settle(tester);
      // The v3.58 first check (name) fails; its step (Who's riding?) opens with the same words.
      expect(find.text('Please enter your callsign or full name.'), findsOneWidget);
      expect(find.text('Name or callsign'), findsOneWidget);
      expect(env.api.calls.where((c) => c.startsWith('POST')), isEmpty);
    });

    testWidgets('Ready opens the permissions and the look picker, with no Road points', (tester) async {
      await _pump(tester, () => const StartReadyScreen(name: 'Ravi Kumar'));
      expect(find.text('Ready to roll, Ravi'), findsOneWidget);
      expect(find.byKey(const Key('start_ready_gear')), findsOneWidget);
      expect(find.textContaining('RP'), findsNothing);
    });
  });

  group('Perm_*', () {
    testWidgets('a step shows the reason word for word, Allow and Not now', (tester) async {
      var allowed = 0;
      var later = 0;
      await _pump(tester, () => _scroll(PermStepV362(item: _items[1], step: 2, total: 5, onAllow: () => allowed++, onNotNow: () => later++)));
      expect(find.text(_items[1].reason), findsOneWidget);
      expect(find.text('Needed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('permission_action_locationAlways')));
      await tester.ensureVisible(find.byKey(const Key('perm_v362_not_now')));
      await tester.tap(find.byKey(const Key('perm_v362_not_now')));
      expect((allowed, later), (1, 1));
    });

    testWidgets('Done blocks Continue while a needed item is off', (tester) async {
      var cont = 0;
      await _pump(tester, () => _scroll(PermDoneV362(items: _items, onFix: (_) {}, onContinue: () => cont++)));
      expect(find.text(PermissionsScreen.continueBlockedLabel), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('perm_v362_continue')));
      await tester.tap(find.byKey(const Key('perm_v362_continue')));
      expect(cont, 0);
      expect(find.byKey(const ValueKey('perm_v362_missing_locationAlways')), findsOneWidget);
    });

    testWidgets('Done with every needed item on lets the rider continue', (tester) async {
      var cont = 0;
      final ok = [for (final p in _items) PermissionItem(key: p.key, title: p.title, reason: p.reason, required: p.required, granted: p.required || p.granted)];
      await _pump(tester, () => _scroll(PermDoneV362(items: ok, onFix: (_) {}, onContinue: () => cont++)));
      await tester.ensureVisible(find.byKey(const Key('perm_v362_continue')));
      await tester.tap(find.byKey(const Key('perm_v362_continue')));
      expect(cont, 1);
    });

    test('the stage label ends on "Last one"', () {
      expect(permStageLabel(8, 8), 'Last one');
      expect(permStageLabel(7, 8), 'One more after this');
    });
  });

  group('Set_*', () {
    testWidgets('Set_Search: nothing found says SOS and crash detection have no switch', (tester) async {
      await _pump(tester, () => const SettingsScreen());
      await tester.enterText(find.byKey(const ValueKey('settings_search_input')), 'zzqx kettle');
      await _settle(tester);
      expect(find.byKey(const Key('settings_v362_no_switch')), findsOneWidget);
      expect(find.text('Clear search'), findsOneWidget);
    });

    testWidgets('Set_Account: sign out keeps emergency info on by default, with the same keys', (tester) async {
      SignOutChoice? got;
      await _pump(
        tester,
        () => Scaffold(body: Builder(builder: (ctx) => Center(child: ElevatedButton(key: const Key('go'), onPressed: () async => got = await SignOutFlow.ask(ctx), child: const Text('go'))))),
      );
      await tester.tap(find.byKey(const Key('go')));
      await _settle(tester);
      expect(find.byKey(const Key('signout_v362')), findsOneWidget);
      expect(find.text(SignOutFlow.keepHint), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('signout_keep_emergency'))).value, isTrue);
      expect(find.byKey(const Key('signout_everywhere')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('signout_this_phone')));
      await tester.tap(find.byKey(const Key('signout_this_phone')));
      await _settle(tester);
      expect(got?.keepEmergencyInfo, isTrue);
      expect(got?.everywhere, isFalse);
    });

    testWidgets('Set_RideSafety: the always-on list is the Settings list, word for word', (tester) async {
      await _pump(tester, () => const RoadSafetyScreen());
      for (final (_, label) in SettingsScreen.alwaysOnWith(advisoryToggles: false)) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text(SettingsScreen.quickControlsNote), findsOneWidget);
    });

    testWidgets('Set_RideSafety with advisory switches on lists the shorter always-on list', (tester) async {
      await _pump(tester, () => const RoadSafetyScreen(), flags: {..._on, AdvisoryAlerts.flagId: true});
      expect(find.text('Hazard warnings on your route'), findsOneWidget);
      expect(find.text('Bend warnings'), findsNothing);
    });

    testWidgets('Set_AppLock: the subtitle word for word; SOS, Call 112 and Medical ID work while locked', (tester) async {
      await _pump(tester, () => const SetAppLockV362Screen());
      expect(find.text(SettingsScreen.appLockSubtitle), findsOneWidget);
      expect(find.byKey(const Key('app_lock_works_locked')), findsOneWidget);
      expect(find.text('Medical ID'), findsOneWidget);
    });

    testWidgets('Set_Notifications: Safety alerts cannot be turned off', (tester) async {
      await _pump(tester, () => const NotificationSettingsScreen());
      final safety = tester.widget<SwitchListTile>(find.byKey(const ValueKey('notif_cat_safety')));
      expect(safety.onChanged, isNull);
      expect(safety.value, isTrue);
    });
  });
}

/// The emergency contact note on the last create-account step comes from the profile form, word for word.
class ProfileFormNote {
  static const String note =
      'We text this person from your phone in an emergency (SOS or a crash alarm you do not answer). '
      'SOS also lets you call them in one tap.';
}
