// v3.62 wave 1 Road cred screens (design canvas "CoRoute v3.62 Redesign", boards Rew_*, Set_Rewards, Set_Privacy,
// Profile_Main, Profile_Badges): every screen renders in light and dark and at text scale 1.3 on a small phone
// without overflow; hidden items show "Hidden by rider"; mystery patches show "???"; writes go through the service
// (club challenges carry their crewId, pins and privacy are optimistic); reduce motion shows the reveal at once; and
// with the switches off nothing changes (no strip, no rows, no calls).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/road_cred/badges.dart';
import 'package:coroute_app/presentation/road_cred/profile_road_cred.dart';
import 'package:coroute_app/presentation/road_cred/rew_customise_sheet.dart';
import 'package:coroute_app/presentation/road_cred/rew_history_screen.dart';
import 'package:coroute_app/presentation/road_cred/rew_hub_screen.dart';
import 'package:coroute_app/presentation/road_cred/rew_level_up.dart';
import 'package:coroute_app/presentation/road_cred/rew_levels_screen.dart';
import 'package:coroute_app/presentation/road_cred/rew_patches_screen.dart';
import 'package:coroute_app/presentation/road_cred/rew_social_screens.dart';
import 'package:coroute_app/presentation/road_cred/set_rewards_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';

import 'road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

class _Screen {
  const _Screen(this.name, this.build, this.expectKey, {this.preload = false});
  final String name;
  final Widget Function(RoadCredService rc) build;
  final String expectKey;

  /// Load the summary first (sheets and overlays that do not load it themselves).
  final bool preload;
}

Widget _body(Widget child) => Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(20), child: child)));

final List<_Screen> _screens = [
  _Screen('Rew_Hub', (_) => const RewHubScreen(celebrate: false), 'rew_hub_level_ring'),
  _Screen('Rew_Levels', (_) => const RewLevelsScreen(crewId: 'c1'), 'rew_levels_club'),
  _Screen('Rew_HowItWorks', (_) => const RewHowItWorksScreen(), 'rew_how_safety'),
  _Screen('Rew_Unlocks', (_) => const RewUnlocksScreen(), 'rew_vault_count'),
  _Screen('Rew_Patches', (_) => const RewPatchesScreen(), 'patch_km5000'),
  _Screen('Rew_PatchDetail', (_) => _body(const RewPatchDetailSheet(badgeId: 'km5000')), 'rew_patch_detail', preload: true),
  _Screen('Rew_Reveal', (rc) => RewRevealScreen(badge: rc.summary!.badges.firstWhere((b) => b.id == 'ghats_explorer')), 'rew_reveal_patch', preload: true),
  _Screen('Rew_RiderCard', (_) => const RewRiderCardScreen(username: 'meera.rides'), 'rew_card_ring'),
  _Screen('Rew_Leaderboard', (_) => const RewLeaderboardScreen(crewId: 'c1', crewName: 'Deccan Riders'), 'rew_board_list'),
  _Screen('Rew_Customise', (_) => _body(const RewCustomiseSheet()), 'rew_privacy_preview', preload: true),
  _Screen('Rew_Awards', (_) => const RewAwardsScreen(crewId: 'c1'), 'rew_awards_club'),
  _Screen('Rew_Challenges', (_) => const RewChallengesScreen(), 'rew_challenge_club_all_home_20@c1'),
  _Screen('Rew_History', (_) => const RewHistoryScreen(), 'rew_history_group_GRP-1'),
  _Screen('Rew_LevelUp', (rc) => RewLevelUp(summary: rc.summary!), 'rew_level_up', preload: true),
  _Screen('Set_Rewards', (_) => const SetRewardsScreen(), 'set_rewards_summary'),
  _Screen('Set_Privacy rows', (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(20), children: const [RidingPrivacyRows()])), 'set_privacy_riding', preload: true),
];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<RoadCredService> _pump(
  WidgetTester tester,
  Widget Function(RoadCredService rc) home, {
  bool dark = false,
  double scale = 1,
  FakeRcApi? api,
  bool preload = false,
  bool reduceMotion = false,
  Size size = const Size(360, 780),
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rc = RoadCredService(api ?? FakeRcApi(), featureOn: (_) => true);
  addTearDown(rc.dispose);
  if (preload) await rc.refresh();
  await tester.pumpWidget(ChangeNotifierProvider<RoadCredService>.value(
    value: rc,
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Builder(builder: (_) => home(rc)),
    ),
  ));
  await _settle(tester);
  return rc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    AppTheme.use(AppPalette.dark);
    FeatureFlagsService.instance = null;
  });

  group('every screen renders (light, dark, text x1.3) with no overflow', () {
    for (final s in _screens) {
      for (final (label, dark, scale) in [('light', false, 1.0), ('dark', true, 1.0), ('light x1.3', false, 1.3), ('dark x1.3', true, 1.3)]) {
        testWidgets('${s.name} · $label', (tester) async {
          await _pump(tester, s.build, dark: dark, scale: scale, preload: s.preload);
          expect(tester.takeException(), isNull, reason: '${s.name} $label');
          // A key further down a lazy list is not built until scrolled to; scrolling also lays out (and checks) the rest.
          final key = find.byKey(Key(s.expectKey));
          if (key.evaluate().isEmpty) {
            await tester.scrollUntilVisible(key, 300, scrollable: find.byType(Scrollable).first);
            await _settle(tester);
            expect(tester.takeException(), isNull, reason: '${s.name} $label (scrolled)');
          }
          expect(key, findsWidgets, reason: s.expectKey);
        });
      }
    }
  });

  group('states', () {
    testWidgets('hub: loading then an error with Try again when offline', (tester) async {
      final api = FakeRcApi()..fail = true;
      await _pump(tester, (_) => const RewHubScreen(celebrate: false), api: api);
      expect(find.byKey(const Key('rc_error')), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      api.fail = false;
      await tester.tap(find.text('Try again'));
      await _settle(tester);
      expect(find.byKey(const Key('rew_hub_level_ring')), findsOneWidget);
    });

    testWidgets('hub: a new rider sees the plain empty state', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'GET /me/road-cred': meView(fresh: true), 'GET /me/challenges': {'ok': true, 'challenges': []}});
      await _pump(tester, (_) => const RewHubScreen(celebrate: false), api: api);
      expect(find.byKey(const Key('rc_empty')), findsOneWidget);
    });

    testWidgets('history: empty logbook', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'GET /me/road-cred/history': {'ok': true, 'groups': [], 'next': null}});
      await _pump(tester, (_) => const RewHistoryScreen(), api: api);
      expect(find.byKey(const Key('rc_empty')), findsOneWidget);
    });

    testWidgets('board: no club means a plain empty state', (tester) async {
      await _pump(tester, (_) => const RewLeaderboardScreen());
      expect(find.byKey(const Key('rc_empty')), findsOneWidget);
    });
  });

  group('board rules', () {
    testWidgets('hidden items show "Hidden by rider" (card and board), never a 0', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'GET /riders/meera.rides/card': riderCard(hideAll: true)});
      await _pump(tester, (_) => const RewRiderCardScreen(username: 'meera.rides'), api: api, size: const Size(360, 1600));
      expect(find.text('Hidden by rider'), findsWidgets);
      expect(find.byKey(const Key('rew_card_patches_hidden')), findsOneWidget);
      expect(find.byKey(const Key('rew_card_awards_hidden')), findsOneWidget);
      expect(find.text('0 RP'), findsNothing);
    });

    testWidgets('board: a rider who hides points is unranked with a lock', (tester) async {
      await _pump(tester, (_) => const RewLeaderboardScreen(crewId: 'c1', crewName: 'Deccan Riders'), size: const Size(360, 1600));
      expect(find.text('–'), findsOneWidget);
      expect(find.text('Hidden by rider'), findsWidgets);
      expect(find.textContaining('patches hidden by rider'), findsOneWidget);
      expect(find.byKey(const Key('rew_board_me')), findsOneWidget);
      expect(find.textContaining('Using SOS or having a crash never lowers your score.'), findsOneWidget);
    });

    testWidgets('mystery patches show "???" and never their name', (tester) async {
      await _pump(tester, (_) => const RewPatchesScreen(), size: const Size(360, 1600));
      // Two mystery patches (Epic, Legendary), each with "???" on the disc and as its name.
      expect(find.text(RiderBadge.mysteryName), findsNWidgets(4));
      expect(find.bySemanticsLabel(RegExp(r'^Mystery (Epic|Legendary) patch')), findsNWidgets(2));
      expect(find.text('Long hauler'), findsNothing, reason: 'a locked legendary name never shows, even if sent');
      expect(find.text('Ghats explorer'), findsOneWidget);
    });

    testWidgets('vault: mystery hints, and looks named from the gateway ids', (tester) async {
      await _pump(tester, (_) => const RewUnlocksScreen(), size: const Size(360, 2400));
      expect(find.bySemanticsLabel(RegExp(r'^Mystery (Epic|Legendary) patch')), findsNWidgets(2));
      expect(find.text(RiderBadge.mysteryName), findsNWidgets(4));
      expect(find.text('Rust stamp ink'), findsOneWidget);
      expect(find.text('Unlocks at Level 6'), findsOneWidget);
    });

    testWidgets("a rider card's earned Epic patch shows its name (others see earned patches only)", (tester) async {
      await _pump(tester, (_) => const RewRiderCardScreen(username: 'meera.rides'), size: const Size(360, 1600));
      expect(find.text('Five thousand'), findsOneWidget);
      expect(find.text(RiderBadge.mysteryName), findsNothing);
    });

    testWidgets('the safety line sits on the levels, how-it-works, history and settings screens', (tester) async {
      for (final w in <Widget Function(RoadCredService)>[(_) => const RewLevelsScreen(), (_) => const RewHowItWorksScreen(), (_) => const RewHistoryScreen(), (_) => const SetRewardsScreen()]) {
        await _pump(tester, w, size: const Size(360, 3000));
        expect(find.textContaining('Using SOS or having a crash never lowers your score.'), findsWidgets);
      }
    });

    testWidgets('history: grouped by ride, takeback with its reason, no repeated labels', (tester) async {
      await _pump(tester, (_) => const RewHistoryScreen(), size: const Size(360, 1600));
      expect(find.text('Duplicate check-in · Fair play'), findsOneWidget);
      expect(find.text('−10'), findsOneWidget);
      expect(find.text('Finished ride'), findsOneWidget);
      expect(find.textContaining('Finished ride · Finished ride'), findsNothing);
      expect(find.byKey(const Key('rew_history_more')), findsOneWidget);
    });

    testWidgets('no speed anywhere in the rewards screens', (tester) async {
      for (final s in _screens) {
        await _pump(tester, s.build, preload: s.preload, size: const Size(360, 3000));
        for (final t in tester.widgetList<Text>(find.byType(Text))) {
          final words = (t.data ?? t.textSpan?.toPlainText() ?? '').toLowerCase();
          if (words.contains('speed')) expect(words, contains('never'), reason: '${s.name}: "$words"');
          expect(words.contains('km/h'), isFalse, reason: s.name);
        }
      }
    });
  });

  group('writes', () {
    testWidgets('joining a club challenge sends its crewId', (tester) async {
      final api = FakeRcApi();
      await _pump(tester, (_) => const RewChallengesScreen(), api: api, size: const Size(360, 1600));
      await tester.tap(find.byKey(const Key('rew_challenge_join_club_all_home_20@c1')));
      await _settle(tester);
      expect(api.calls, contains('POST /me/challenges/club_all_home_20/join {crewId: c1}'));
    });

    testWidgets('pin from the patch sheet: earned patches only, sent at once, with Undo', (tester) async {
      final api = FakeRcApi();
      await _pump(tester, (_) => _body(const RewPatchDetailSheet(badgeId: 'sunrise')), api: api, preload: true, size: const Size(360, 1000));
      await tester.tap(find.byKey(const Key('rew_patch_pin')));
      await _settle(tester);
      expect(api.calls.where((c) => c.startsWith('PUT /me/road-cred/pins')).single, contains('km100_ride, sunrise'));
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Unpin from profile'), findsOneWidget);
    });

    testWidgets('who sees my riding: a refused save rolls back', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'PUT /me/road-cred/privacy': {'ok': false}});
      final rc = await _pump(tester, (_) => _body(const RewCustomiseSheet()), api: api, preload: true, size: const Size(360, 1600));
      await tester.tap(find.byKey(const Key('rew_privacy_reset')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('rew_privacy_save')));
      await _settle(tester);
      expect(api.calls.any((c) => c.startsWith('PUT /me/road-cred/privacy')), isTrue);
      expect(rc.summary!.privacy.rideStats.wire, 'me', reason: 'rolled back to the saved setting');
    });

    testWidgets('reveal with reduce motion shows the patch at once and marks it seen', (tester) async {
      final api = FakeRcApi();
      final rc = RoadCredService(api, featureOn: (_) => true);
      addTearDown(rc.dispose);
      await rc.refresh();
      final b = rc.summary!.badges.firstWhere((x) => x.id == 'ghats_explorer');
      AppTheme.use(AppPalette.light);
      await tester.pumpWidget(ChangeNotifierProvider<RoadCredService>.value(
        value: rc,
        child: MaterialApp(
          theme: AppTheme.themeFor(AppPalette.light),
          builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(disableAnimations: true), child: child!),
          home: RewRevealScreen(badge: b),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('rew_reveal_patch')), findsOneWidget);
      expect(find.byKey(const Key('rew_reveal_wrapped')), findsNothing);
      await tester.pump();
      expect(api.calls, contains('POST /me/road-cred/reveal/ghats_explorer {}'));
    });

    // v3.62 QA: a revealed Epic patch still said "Something waits past 5,000 km".
    testWidgets('reveal of an earned surprise patch shows what it was for, not the teaser', (tester) async {
      final api = FakeRcApi();
      final rc = RoadCredService(api, featureOn: (_) => true);
      addTearDown(rc.dispose);
      await rc.refresh();
      const b = RiderBadge(id: 'km5000', tier: BadgeTier.epic, state: BadgeState.earned, name: 'Five thousand', hint: 'Something waits past 5,000 km', done: 5000, total: 5000);
      AppTheme.use(AppPalette.light);
      await tester.pumpWidget(ChangeNotifierProvider<RoadCredService>.value(
        value: rc,
        child: MaterialApp(
          theme: AppTheme.themeFor(AppPalette.light),
          builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(disableAnimations: true), child: child!),
          home: const RewRevealScreen(badge: b),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('rew_reveal_patch')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('rew_reveal_detail_line'))).data, 'Rode past 5,000 km');
      expect(find.textContaining('Something waits'), findsNothing);
      await tester.pump();
    });

    test('detail line: teaser while a mystery, the real line once earned, the hint for Common and Rare', () {
      RiderBadge b(String id, BadgeTier tier, BadgeState state, String hint) => RiderBadge(id: id, tier: tier, state: state, name: 'X', hint: hint);
      expect(b('km5000', BadgeTier.epic, BadgeState.progress, 'Something waits past 5,000 km').detailLine, 'Something waits past 5,000 km');
      expect(b('km5000', BadgeTier.epic, BadgeState.locked, 'Something waits past 5,000 km').detailLine, 'Something waits past 5,000 km');
      expect(b('km5000', BadgeTier.epic, BadgeState.earned, 'Something waits past 5,000 km').detailLine, 'Rode past 5,000 km');
      expect(b('road_marshal', BadgeTier.legendary, BadgeState.earned, 'Something waits after 25 rides led').detailLine, 'Led 25 rides');
      // A surprise patch the phone does not know yet: a neutral line, never the teaser.
      expect(b('new_epic', BadgeTier.epic, BadgeState.earned, 'Something waits at the top').detailLine, RiderBadge.earnedFallback);
      expect(b('ghats_explorer', BadgeTier.rare, BadgeState.earned, 'Ride 3 ghat roads').detailLine, 'Ride 3 ghat roads');
      expect(b('sweeper', BadgeTier.rare, BadgeState.progress, 'Sweep a group ride').detailLine, 'Sweep a group ride');
    });
  });

  group('switches off: the app looks and behaves as today', () {
    Future<FeatureFlagsService> flags(Map<String, bool> on) async {
      final ff = FeatureFlagsService(ApiClient(), autoStart: false);
      ff.applyPayload({'flags': {...newScreensOff, ...on}, 'updatedAt': 1}, persist: false);
      return ff;
    }

    Future<FakeRcApi> pumpStrip(WidgetTester tester, FeatureFlagsService? ff) async {
      final api = FakeRcApi();
      final rc = RoadCredService(api, featureOn: (id) => ff?.isOn(id) ?? false);
      addTearDown(rc.dispose);
      AppTheme.use(AppPalette.light);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<RoadCredService>.value(value: rc),
          if (ff != null) ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ],
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const Scaffold(body: ProfileRoadCredStrip())),
      ));
      await _settle(tester);
      return api;
    }

    testWidgets('profile strip: nothing and no calls without the switches', (tester) async {
      final api = await pumpStrip(tester, null);
      expect(find.byKey(const Key('profile_road_cred')), findsNothing);
      expect(api.calls, isEmpty);
    });

    testWidgets('profile strip: roadCred on but redesignV362 off shows nothing', (tester) async {
      final ff = await flags({FeatureFlagsService.roadCredFlag: true});
      addTearDown(ff.dispose);
      final api = await pumpStrip(tester, ff);
      expect(find.byKey(const Key('profile_road_cred')), findsNothing);
      expect(api.calls, isEmpty);
    });

    testWidgets('profile strip: both on shows the ring, the RP chip and the pinned row', (tester) async {
      final ff = await flags({FeatureFlagsService.roadCredFlag: true, FeatureFlagsService.redesignV362Flag: true});
      addTearDown(ff.dispose);
      await pumpStrip(tester, ff);
      expect(find.byKey(const Key('profile_level_ring')), findsOneWidget);
      expect(find.byKey(const Key('profile_rp_chip')), findsOneWidget);
      expect(find.byKey(const Key('profile_pinned_patches')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<void> pumpSettings(WidgetTester tester, FeatureFlagsService? ff) async {
      final s = SettingsService();
      await s.load();
      AppTheme.use(AppPalette.light);
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsService>.value(value: s),
          if (ff != null) ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ],
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const SettingsScreen()),
      ));
      await tester.pump();
    }

    testWidgets('settings: no Rewards row with roadCred off', (tester) async {
      final ff = await flags(const {});
      addTearDown(ff.dispose);
      await pumpSettings(tester, ff);
      expect(find.byKey(const ValueKey('settings_rewards')), findsNothing);
      expect(find.text(SetRewardsScreen.rowTitle), findsNothing);
    });

    testWidgets('settings: the Rewards row shows with roadCred on', (tester) async {
      final ff = await flags({FeatureFlagsService.roadCredFlag: true});
      addTearDown(ff.dispose);
      await pumpSettings(tester, ff);
      expect(find.byKey(const ValueKey('settings_rewards')), findsOneWidget);
    });

    testWidgets('privacy: no "Who sees my riding" rows with the switches off', (tester) async {
      final api = FakeRcApi();
      final rc = RoadCredService(api, featureOn: (_) => false);
      addTearDown(rc.dispose);
      await tester.pumpWidget(ChangeNotifierProvider<RoadCredService>.value(
        value: rc,
        child: const MaterialApp(home: Scaffold(body: RidingPrivacyRows())),
      ));
      await tester.pump();
      expect(find.byKey(const Key('set_privacy_riding')), findsNothing);
      expect(api.calls, isEmpty);
    });
  });

  // v3.62 round 2: the points per way come from GET /road-cred/values; the built-in table is only the fallback.
  group('points values from the gateway', () {
    Map<String, Object?> values() => {
          'ok': true,
          'values': [
            {'reason': 'ride_finished', 'points': 55, 'label': 'Finished ride', 'ride': true, 'inDailyCap': false},
            {'reason': 'challenge_done', 'points': null, 'variable': true},
            {'reason': 'takeback', 'points': null, 'variable': true},
          ],
          'dailyCap': {'points': 250},
        };

    testWidgets('How it works shows the gateway values and its daily cap', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'GET /road-cred/values': values()});
      await _pump(tester, (_) => const RewHowItWorksScreen(), api: api, size: const Size(360, 2400));
      expect(api.calls.where((c) => c == 'GET /road-cred/values'), hasLength(1));
      expect(find.text('+55'), findsOneWidget);
      expect(find.text('Up to 250 points a day from reviews and kudos'), findsOneWidget);
    });

    testWidgets('no answer: the built-in numbers', (tester) async {
      await _pump(tester, (_) => const RewHowItWorksScreen(), size: const Size(360, 2400));
      expect(find.text('+55'), findsNothing);
      expect(find.text('+50'), findsWidgets);
    });

    testWidgets('Settings, Rewards: the chips read the same values', (tester) async {
      final api = FakeRcApi(answers: {...FakeRcApi.defaultAnswers(), 'GET /road-cred/values': values()});
      await _pump(tester, (_) => const SetRewardsScreen(), api: api, preload: true, size: const Size(360, 3000));
      expect(api.calls, contains('GET /road-cred/values'));
      expect(find.textContaining('+55'), findsWidgets);
    });
  });
}
