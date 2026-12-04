// v3.62 wave 2 club and community screens (design canvas "CoRoute v3.62 Redesign", boards Club_* and Com_*):
// every screen renders in light and dark and at text scale 1.3 on a small phone without overflow; the eligibility
// checklist shows what is met and what is missing; the condition editor offers the allowed keys only (no Epic or
// Legendary patch, nothing about safety, speed or medical data, and the saved body carries only the allowed keys);
// hidden board rows show a lock; and with the switches off the old screens open, unchanged.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/design_kit.dart' show DsButton;
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/chat_service.dart';
import 'package:coroute_app/data/services/club_join_rules_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/domain/road_cred/club_eligibility.dart';
import 'package:coroute_app/domain/social/club_fields.dart';
import 'package:coroute_app/domain/social/community_hub.dart';
import 'package:coroute_app/presentation/clubs_v362/club_admin_screens.dart';
import 'package:coroute_app/presentation/clubs_v362/club_join_screens.dart';
import 'package:coroute_app/presentation/clubs_v362/club_page_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/club_widgets_v362.dart';
import 'package:coroute_app/presentation/clubs_v362/com_create_crew_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/com_find_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/com_hub_screen.dart';
import 'package:coroute_app/presentation/road_cred/road_cred_widgets.dart' show RcLoading;
import 'package:coroute_app/presentation/social/community_widgets.dart';
import 'package:coroute_app/presentation/social/crew_create_flow.dart';
import 'package:coroute_app/presentation/social/crew_detail_screen.dart';
import 'package:coroute_app/presentation/social/crews_screen.dart' show CrewsScreen;

import 'clubs_fixtures.dart';
import '../../helpers/new_screens_off.dart';

/// A 1x1 transparent PNG (the cover framing screen needs an image).
final List<int> _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

const Map<String, bool> _allOn = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.clubJoinRulesFlag: true,
  FeatureFlagsService.ridingPrivacyFlag: true,
  'crews': true,
  'crewPolls': true,
  'communityRides': true,
  'crewRides': true,
  'communityChat': true,
};

class _Env {
  _Env(this.api, this.ff, this.rc, this.jr, this.crews);
  final FakeClubApi api;
  final FeatureFlagsService ff;
  final RoadCredService rc;
  final ClubJoinRulesService jr;
  final CrewsService crews;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Env> _pump(
  WidgetTester tester,
  Widget Function(_Env env) home, {
  bool dark = false,
  double scale = 1,
  Map<String, bool> flags = _allOn,
  FakeClubApi? api,
  Size size = const Size(360, 780),
  bool chat = false,
}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final a = api ?? FakeClubApi();
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(a, featureOn: ff.isOn);
  final jr = ClubJoinRulesService(a, featureOn: ff.isOn);
  final crews = CrewsService(a, autoStart: false);
  addTearDown(rc.dispose);
  addTearDown(jr.dispose);
  addTearDown(crews.dispose);
  // v3.62 round 2: the club chat service (the admin pin picker reads the latest messages).
  final chatSvc = chat ? ChatService(a, autoStart: false) : null;
  if (chatSvc != null) addTearDown(chatSvc.dispose);
  await rc.refresh();
  await crews.refresh();
  final env = _Env(a, ff, rc, jr, crews);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: a),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<ClubJoinRulesService>.value(value: jr),
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      if (chatSvc != null) ChangeNotifierProvider<ChatService>.value(value: chatSvc),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Builder(builder: (_) => home(env)),
    ),
  ));
  await _settle(tester);
  return env;
}

Widget _sheet(Widget child) => Scaffold(body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: child)));

final EligibilityResult _met = EligibilityResult.fromJson(eligibilityMet());
final EligibilityResult _missing = EligibilityResult.fromJson(eligibilityMissing());

class _Screen {
  const _Screen(this.name, this.build, this.expectKey, {this.v362 = false});
  final String name;
  final Widget Function(_Env env) build;
  final String expectKey;

  /// v3.62 round 2: answer with the club fields (look, house rules, pinned message, Meets N of M, points).
  final bool v362;
}

final ClubHouseRules _rules = CrewDetail.fromJson(crewDetailV362()).houseRules;

final List<_Screen> _screens = [
  _Screen('Club_Page (member, About)', (_) => const ClubPageScreen(crewId: kClub), 'club_level_card'),
  _Screen('Club_Page (not in yet)', (_) => const ClubPageScreen(crewId: kOther), 'club_join'),
  _Screen('Club_RidesTab', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.rides), 'club_start_ride'),
  _Screen('Club_MembersTab', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), 'club_board'),
  _Screen('Club_ChatTab', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.chat), 'club_chat_open'),
  _Screen('Club_Polls', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.polls), 'club_new_poll'),
  _Screen('Club_AboutRules', (_) => ClubAboutRulesScreen(clubName: 'Deccan Riders Club', description: 'Weekend rides.', createdAt: kNowClub, rules: _met.rules), 'club_about_full'),
  _Screen('Club_JoinRules', (_) => ClubJoinRulesScreen(crewId: kClub, clubName: 'Deccan Riders Club', riders: 248, eligibility: _met), 'club_join_checklist'),
  _Screen('Club_NotYet', (_) => ClubNotYetScreen(crewId: kOther, clubName: 'Ghat Hoppers Club', eligibility: _missing), 'club_not_yet_checklist'),
  _Screen('Club_EditClub', (env) => ClubEditScreen(crew: CrewDetail.fromJson(crewDetail()), eligibility: _met), 'club_edit_who'),
  _Screen('Club_Eligibility', (_) => ClubEligibilityScreen(crewId: kClub, clubName: 'Deccan Riders Club', initial: _met.rules), 'elig_safety'),
  _Screen('Club_CreateClub', (_) => const ClubCreateLookScreen(crewId: kClub, name: 'Deccan Riders Club'), 'club_create_who'),
  _Screen('Club_AdjustCover', (_) => ClubAdjustCoverScreen(image: MemoryImage(Uint8List.fromList(_png))), 'cover_another'),
  _Screen('Club_RuleSheet', (_) => _sheet(const ClubRuleSheet(index: 1, initial: 'No overtaking the lead rider.')), 'rule_remove'),
  _Screen('Com_Hub', (_) => const ComHubScreen(), 'com_hub_stamps'),
  _Screen('Com_HubCustomise', (env) => ComHubCustomiseScreen(prefs: const HubPrefs(pinned: [kClub]), crews: env.crews.crews), 'com_custom_section_upcoming'),
  _Screen('Com_Find', (_) => const ComFindScreen(), 'com_find_row_cr_lake0001'),
  _Screen('Com_CreateCrew', (_) => const ComCreateCrewScreen(), 'com_create_next'),
  // v3.62 round 2 states.
  _Screen('Club_Page round 2 (look, points, 3 private)', (_) => const ClubPageScreen(crewId: kClub), 'club_points_hidden', v362: true),
  _Screen('Club_Page round 2 (not in yet, house rules)', (_) => const ClubPageScreen(crewId: kOther), 'club_join', v362: true),
  _Screen('Club_ChatTab round 2 (pinned)', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.chat), 'club_chat_pin', v362: true),
  _Screen('Club_MembersTab round 2 (Meets 4 of 4)', (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), 'club_request_meets_vikram.n', v362: true),
  _Screen('Club_AboutRules round 2 (accepted)',
      (_) => ClubAboutRulesScreen(clubName: 'Deccan Riders Club', crewId: kClub, createdAt: kNowClub, rules: _met.rules, houseRules: _rules, member: true, rulesAccepted: true, rulesAcceptedAt: kNowClub),
      'club_rules_accepted_on', v362: true),
  _Screen('Club_AboutRules round 2 (rules changed)',
      (_) => ClubAboutRulesScreen(clubName: 'Deccan Riders Club', crewId: kClub, houseRules: _rules, member: true, rulesAcceptedAt: kNowClub),
      'club_rules_accept', v362: true),
  _Screen('Club_JoinRules round 2 (tick the rules)', (_) => ClubJoinRulesScreen(crewId: kClub, clubName: 'Deccan Riders Club', riders: 248, eligibility: _met, houseRules: _rules), 'club_rules_tick', v362: true),
  _Screen('Club_EditClub round 2 (look and rules)', (_) => ClubEditScreen(crew: CrewDetail.fromJson(crewDetailV362()), eligibility: _met), 'club_rules_require', v362: true),
  _Screen('Club_CreateClub round 2 (look)', (_) => const ClubCreateLookScreen(crewId: kClub, name: 'Deccan Riders Club'), 'club_look_accent_night', v362: true),
  _Screen('Com_Find round 2 (city and sort)', (_) => const ComFindScreen(), 'com_find_extra_$kOther', v362: true),
  _Screen('Com_Hub round 2 (club points)', (_) => const ComHubScreen(), 'com_hub_points_hidden', v362: true),
];

const int kNowClub = 1764700000000 - 270 * 86400000;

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
          await _pump(tester, s.build, dark: dark, scale: scale, api: s.v362 ? FakeClubApi(extra: v362Answers()) : null, chat: s.v362);
          expect(tester.takeException(), isNull, reason: '${s.name} $label');
          final key = find.byKey(Key(s.expectKey));
          if (key.evaluate().isEmpty) {
            // The outer list (a text field's own scrollable may leave the tree while scrolling).
            final lists = find.byType(ListView);
            final list = lists.evaluate().isEmpty ? find.byType(Scrollable).first : find.descendant(of: lists.first, matching: find.byType(Scrollable)).first;
            // Jump the list (a drag could land on a text field and scroll that instead), laying out every row.
            final pos = tester.state<ScrollableState>(list).position;
            for (var i = 0; i < 40 && key.evaluate().isEmpty && pos.pixels < pos.maxScrollExtent; i++) {
              pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
              await tester.pump();
            }
            await _settle(tester);
            expect(tester.takeException(), isNull, reason: '${s.name} $label (scrolled)');
          }
          expect(key, findsWidgets, reason: s.expectKey);
        });
      }
    }
  });

  group('club page', () {
    testWidgets('header: the stamp, club level, stats, challenge and Sweeper of the month (roadCred on)', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), size: const Size(360, 2400));
      expect(find.byType(ClubStamp), findsWidgets);
      expect(find.text('Club level 3 · Highway crew'), findsOneWidget);
      expect(find.text('86'), findsOneWidget); // group rides
      expect(find.text('31,200'), findsOneWidget); // club km
      expect(find.byKey(const Key('club_challenge_club_all_home_20')), findsOneWidget);
      expect(find.textContaining('Sweeper of the month: arjun_sweeps'), findsOneWidget);
      expect(find.byKey(const Key('club_who_can_join')), findsOneWidget);
      expect(find.byKey(const Key('rc_fair_play')), findsOneWidget);
    });

    testWidgets('roadCred off: no level, points, challenges or board; the stamp, riders and tabs stay', (tester) async {
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), flags: {..._allOn, FeatureFlagsService.roadCredFlag: false}, size: const Size(360, 2400));
      expect(find.byKey(const Key('club_stamp')), findsOneWidget);
      expect(find.byKey(const Key('club_level_pill')), findsNothing);
      expect(find.byKey(const Key('club_level_card')), findsNothing);
      expect(find.byKey(const Key('club_sweeper')), findsNothing);
      expect(find.text('31,200'), findsNothing);
      expect(env.api.calls.where((c) => c.contains('/road-cred') || c.contains('/leaderboard')), isEmpty);
      await tester.tap(find.byKey(const Key('club_tab_members')));
      await _settle(tester);
      expect(find.byKey(const Key('club_member_list')), findsOneWidget);
      expect(find.byKey(const Key('club_board')), findsNothing);
    });

    testWidgets('clubJoinRules off: no "Who can join" and no eligibility call', (tester) async {
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), flags: {..._allOn, FeatureFlagsService.clubJoinRulesFlag: false}, size: const Size(360, 2400));
      expect(find.byKey(const Key('club_who_can_join')), findsNothing);
      expect(find.byKey(const Key('club_join_tag')), findsNothing);
      expect(env.api.calls.where((c) => c.contains('/eligibility')), isEmpty);
    });

    // v3.62 QA: the header showed "50 km" (the first join rule, unlabelled) where the club's city goes.
    testWidgets('header line is the club city; never a join rule', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), api: FakeClubApi(extra: v362Answers()), size: const Size(360, 2400));
      expect(tester.takeException(), isNull);
      expect(tester.widget<Text>(find.byKey(const Key('club_city'))).data, 'Hyderabad');
      expect(find.byKey(const Key('club_join_tag')), findsNothing);
      // The rules still show, labelled, in "Who can join".
      expect(find.byKey(const Key('club_who_can_join')), findsOneWidget);
    });

    testWidgets('no city: no header line at all (the join rules stay in "Who can join")', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), size: const Size(360, 2400));
      expect(find.byKey(const Key('club_city')), findsNothing);
      expect(find.byKey(const Key('club_join_tag')), findsNothing);
      expect(find.byKey(const Key('club_who_can_join')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('club_who_can_join')), matching: find.text('1,000 km')), findsOneWidget);
    });

    testWidgets('members tab: hidden items show a lock, hidden points sit unranked, never a 0', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), size: const Size(360, 2400));
      final sai = find.byKey(const Key('club_board_sai.r'));
      expect(sai, findsOneWidget);
      expect(find.descendant(of: sai, matching: find.text('Hidden by rider')), findsOneWidget);
      expect(find.descendant(of: sai, matching: find.text('–')), findsOneWidget);
      expect(find.descendant(of: sai, matching: find.textContaining('0 RP')), findsNothing);
      final priya = find.byKey(const Key('club_board_priya.on.wheels'));
      expect(find.descendant(of: priya, matching: find.textContaining('patches hidden')), findsOneWidget);
      // Sorting offers Road points and level only, never speed.
      expect(find.byKey(const Key('rc_filter_road_points')), findsOneWidget);
      expect(find.byKey(const Key('rc_filter_level')), findsOneWidget);
      expect(find.byKey(const Key('rc_filter_speed')), findsNothing);
    });

    testWidgets('members tab: admins see join requests and can approve', (tester) async {
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), size: const Size(360, 2400));
      expect(find.byKey(const Key('club_request_vikram.n')), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_approve_vikram.n')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /crews/$kClub/requests/vikram.n/approve'));
    });

    testWidgets('not in yet, conditions missing: Join opens "Almost there"', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kOther), size: const Size(360, 1600));
      expect(find.text('Join the pack'), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_join')));
      await _settle(tester);
      expect(find.byType(ClubNotYetScreen), findsOneWidget);
      expect(find.text('Almost there, 340 km to go'), findsOneWidget);
    });
  });

  group('eligibility', () {
    testWidgets('met: "You qualify", 4 of 4, every tick, the lead level apart; Join sends the join', (tester) async {
      final env = await _pump(tester, (_) => ClubJoinRulesScreen(crewId: kClub, clubName: 'Deccan Riders Club', eligibility: _met), size: const Size(360, 1600));
      expect(find.byKey(const Key('club_join_headline')), findsOneWidget);
      expect(find.text('You qualify'), findsOneWidget);
      expect(find.text('4 of 4 met'), findsOneWidget);
      expect(find.text('Road rider or above'), findsOneWidget);
      expect(find.text('1,000 verified km'), findsOneWidget);
      expect(find.text('10 finished rides'), findsOneWidget);
      expect(find.text('Ghats explorer patch'), findsOneWidget);
      expect(find.byKey(const Key('club_join_lead')), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_join_confirm')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /communities/$kClub/join'));
    });

    testWidgets('missing: the gap with my own numbers, remind me, ask the admin anyway', (tester) async {
      final env = await _pump(tester, (_) => ClubNotYetScreen(crewId: kOther, clubName: 'Ghat Hoppers Club', eligibility: _missing), size: const Size(360, 1600));
      expect(find.text('Almost there, 340 km to go'), findsOneWidget);
      expect(find.text('2 of 3 met'), findsOneWidget);
      expect(find.text('3,660 so far · 340 km to go'), findsOneWidget);
      expect(find.text('Only riding counts here. Safety events never count against a rider.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_not_yet_remind')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /crews/$kOther/eligibility/remind {}'));
      expect(find.byKey(const Key('club_not_yet_ask')), findsOneWidget);
    });

    testWidgets('missing and no approval: no "Ask the admin anyway"', (tester) async {
      final e = EligibilityResult.fromJson(eligibilityMissing(approval: false));
      await _pump(tester, (_) => ClubNotYetScreen(crewId: kOther, clubName: 'Ghat Hoppers Club', eligibility: e), size: const Size(360, 1600));
      expect(find.byKey(const Key('club_not_yet_ask')), findsNothing);
    });
  });

  group('condition editor', () {
    testWidgets('offers the allowed keys only; no Epic or Legendary patch; the saved body has allowed keys only', (tester) async {
      final env = await _pump(tester, (_) => ClubEligibilityScreen(crewId: kClub, clubName: 'Deccan Riders Club', initial: _met.rules), size: const Size(360, 4200));
      final offered = <String>{
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('elig_opt_')).evaluate())
          ((e.widget.key as ValueKey<String>).value).substring('elig_opt_'.length),
      };
      expect(offered, ClubEligibilityScreen.optionKeys.toSet());
      // Only Common and Rare patches.
      expect(find.byKey(const Key('elig_badge_ghats_explorer')), findsOneWidget);
      expect(find.byKey(const Key('elig_badge_sweeper')), findsOneWidget);
      expect(find.byKey(const Key('elig_badge_km5000')), findsNothing);
      expect(find.byKey(const Key('elig_badge_long_hauler')), findsNothing);
      // No option for safety, crashes, speed, medical data or the rider score.
      for (final bad in ['sos', 'crash', 'speed', 'medical', 'score', 'alert']) {
        expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.toLowerCase().contains(bad)), findsNothing, reason: bad);
      }
      expect(find.text("Safety events never count against a rider. Conditions can't use SOS, crashes, alerts, speed or medical info. Only km, rides, level and patches."), findsOneWidget);

      await tester.tap(find.byKey(const Key('elig_rides_plus')));
      await tester.tap(find.byKey(const Key('elig_save')));
      await _settle(tester);
      final put = env.api.calls.firstWhere((c) => c.startsWith('PUT /crews/$kClub/join-rules'));
      final body = put.substring(put.indexOf('{'));
      for (final bad in ['sos', 'crash', 'speed', 'medical', 'blood', 'score']) {
        expect(body.toLowerCase().contains(bad), isFalse, reason: bad);
      }
      expect(body, contains('minRides: 11'));
      expect(find.text('3 of 4 members would qualify today'), findsOneWidget);
    });
  });

  group('community', () {
    testWidgets('hub: pinned stamps come first', (tester) async {
      SharedPreferences.setMockInitialValues({'coroute_hub_prefs_v362': jsonEncode(const HubPrefs(pinned: ['cr_owls0001']).toJson())});
      await _pump(tester, (_) => const ComHubScreen());
      final owls = tester.getTopLeft(find.byKey(const Key('com_hub_stamp_cr_owls0001')));
      final deccan = tester.getTopLeft(find.byKey(const Key('com_hub_stamp_$kClub')));
      expect(owls.dx, lessThan(deccan.dx));
      expect(find.byKey(const Key('com_hub_invite_inv1')), findsOneWidget);
    });

    // v3.62 QA: a club invite from the Notification centre / an invite push opens the People tab at its Invites,
    // even when "Make it yours" hid that section.
    testWidgets('hub: an invites request shows the Invites section (even hidden) and is cleared', (tester) async {
      SharedPreferences.setMockInitialValues({'coroute_hub_prefs_v362': jsonEncode(const HubPrefs(hidden: {HubSection.invites}).toJson())});
      await _pump(tester, (_) => const ComHubScreen());
      expect(find.byKey(const Key('com_hub_invite_inv1')), findsNothing);
      ComHubScreen.invitesRequested.value = true;
      await _settle(tester);
      expect(ComHubScreen.invitesRequested.value, isFalse);
      expect(find.byKey(const Key('com_hub_invite_inv1')), findsOneWidget);
    });

    // v3.62 review: the forced Invites section does not stick for the hub's lifetime: once no invite is waiting
    // (answered elsewhere) a refresh puts the hub back to what "Make it yours" shows; and a crew push asks for the
    // Invites section only when an invite is waiting.
    testWidgets('hub: the forced Invites section goes once no invite is waiting', (tester) async {
      SharedPreferences.setMockInitialValues({'coroute_hub_prefs_v362': jsonEncode(const HubPrefs(hidden: {HubSection.invites}).toJson())});
      final env = await _pump(tester, (_) => const ComHubScreen());
      expect(CrewsScreen.hasInvites(env.crews), isTrue);
      ComHubScreen.invitesRequested.value = true;
      await _settle(tester);
      expect(find.byKey(const Key('com_hub_invite_inv1')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_code'), skipOffstage: false), findsOneWidget);
      env.api.answers['GET /crews'] = {...myCrews(), 'invites': []};
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator).first).show().ignore(); // pull to refresh
      await _settle(tester);
      expect(CrewsScreen.hasInvites(env.crews), isFalse, reason: 'nothing to ask the hub for now');
      expect(find.byKey(const Key('com_hub_invite_inv1')), findsNothing);
      expect(find.byKey(const Key('com_hub_code'), skipOffstage: false), findsNothing, reason: 'the hidden Invites section is hidden again');
      expect(CrewsScreen.hasInvites(null), isFalse);
    });

    testWidgets('find: filters use only what the gateway sends', (tester) async {
      await _pump(tester, (_) => const ComFindScreen());
      expect(find.text('3 communities'), findsOneWidget);
      await tester.tap(find.byKey(const Key('com_find_filters')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('rc_filter_open_to_all')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('com_filter_show')));
      await _settle(tester);
      expect(find.text('1 community'), findsOneWidget);
      expect(find.text('Closest'), findsNothing);
    });
  });

  group('switches off: the old screens, unchanged', () {
    Future<void> tapOpen(WidgetTester tester, Map<String, bool> flags, Future<void> Function(BuildContext) open) async {
      await _pump(
        tester,
        (_) => Scaffold(body: Builder(builder: (ctx) => Center(child: TextButton(key: const Key('go'), onPressed: () => open(ctx), child: const Text('go'))))),
        flags: flags,
      );
      await tester.tap(find.byKey(const Key('go')));
      await _settle(tester);
    }

    final off = {..._allOn, FeatureFlagsService.redesignV362Flag: false};

    testWidgets('crew page: the v3.55 crew page opens with redesignV362 off', (tester) async {
      await tapOpen(tester, off, (ctx) => CrewDetailScreen.open(ctx, kClub));
      expect(find.byType(CrewDetailScreen), findsOneWidget);
      expect(find.byType(ClubPageScreen), findsNothing);
      expect(find.byKey(const Key('crew_invite_friends')), findsOneWidget);
      expect(find.byKey(const Key('club_stamp')), findsNothing);
    });

    testWidgets('crew page: the club page opens with redesignV362 on', (tester) async {
      await tapOpen(tester, _allOn, (ctx) => CrewDetailScreen.open(ctx, kClub));
      expect(find.byType(ClubPageScreen), findsOneWidget);
      expect(find.byType(CrewDetailScreen), findsNothing);
    });

    testWidgets('community preview, find and create: the old screens with redesignV362 off', (tester) async {
      await tapOpen(tester, off, (ctx) => CommunityPreviewScreen.open(ctx, kOther));
      expect(find.byType(CommunityPreviewScreen), findsOneWidget);
      expect(find.byType(ClubPageScreen), findsNothing);
    });

    testWidgets('find: the old Find with redesignV362 off', (tester) async {
      await tapOpen(tester, off, (ctx) => FindCommunitiesScreen.open(ctx));
      expect(find.byType(FindCommunitiesScreen), findsOneWidget);
      expect(find.byType(ComFindScreen), findsNothing);
    });

    testWidgets('create: the old sheet with redesignV362 off, the new flow with it on', (tester) async {
      await tapOpen(tester, off, (ctx) => CreateCrewFlow.open(ctx));
      expect(find.byType(CreateCrewFlow), findsOneWidget);
      expect(find.byType(ComCreateCrewScreen), findsNothing);
    });

    testWidgets('create: the new flow with redesignV362 on', (tester) async {
      await tapOpen(tester, _allOn, (ctx) => CreateCrewFlow.open(ctx));
      expect(find.byType(ComCreateCrewScreen), findsOneWidget);
    });

    testWidgets('the Community tab gate reads redesignV362', (tester) async {
      for (final (flags, expected) in [(off, 'old'), (_allOn, 'hub')]) {
        await _pump(tester, (_) => Builder(builder: (ctx) => Text(clubsV362On(ctx) ? 'hub' : 'old')), flags: flags);
        expect(find.text(expected), findsOneWidget);
      }
    });

    testWidgets('no switch service at all: the gate follows the default, ON since 3 Dec 2026', (tester) async {
      AppTheme.use(AppPalette.light);
      FeatureFlagsService.instance = null;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Text(clubsV362On(ctx) ? 'hub' : 'old'))));
      expect(find.text('hub'), findsOneWidget);
    });
  });

  group('round 2: club look, cover, house rules, pin, requests, discover, points', () {
    FakeClubApi v2() => FakeClubApi(extra: v362Answers());

    testWidgets('club page: the stamp in the club look, Road points total and the private line', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), api: v2(), size: const Size(360, 2400));
      final stamp = tester.widget<ClubStamp>(find.byKey(const Key('club_stamp')));
      expect(stamp.look, const ClubLook(ink: ClubInk.rust, ringText: 'DECCAN · HYDERABAD', accent: ClubAccent.night));
      expect(find.text('12,840'), findsOneWidget);
      expect(find.text('3 riders keep their points private'), findsOneWidget);
    });

    testWidgets('club page: roadCred off shows no points', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), api: v2(), flags: {..._allOn, FeatureFlagsService.roadCredFlag: false}, size: const Size(360, 2400));
      expect(find.byKey(const Key('club_points_total')), findsNothing);
      expect(find.byKey(const Key('club_points_hidden')), findsNothing);
    });

    testWidgets('edit club: the look goes alone in its PATCH', (tester) async {
      final env = await _pump(tester, (_) => ClubEditScreen(crew: CrewDetail.fromJson(crewDetail()), eligibility: _met), api: v2(), size: const Size(360, 3000));
      await tester.tap(find.byKey(const Key('club_look_ink_gold')));
      await tester.enterText(find.byKey(const Key('club_look_ring')), 'deccan riders');
      await tester.tap(find.byKey(const Key('club_look_accent_monsoon')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_edit_save')));
      await _settle(tester);
      final patches = env.api.calls.where((c) => c.startsWith('PATCH /crews/$kClub')).toList();
      expect(patches, ['PATCH /crews/$kClub {look: {stampInk: gold, ringText: DECCAN RIDERS, accent: monsoon}}']);
    });

    testWidgets('edit club: BAD_RULE shows the reason under that rule', (tester) async {
      final api = v2()
        ..refusals['PATCH /crews/$kClub'] = const ApiException(400, 'Bad rule', 'BAD_RULE', 'LANGUAGE', {'error': 'Bad rule', 'code': 'BAD_RULE', 'reason': 'LANGUAGE', 'index': 1});
      final env = await _pump(tester, (_) => ClubEditScreen(crew: CrewDetail.fromJson(crewDetailV362()), eligibility: _met), api: api, size: const Size(360, 3000));
      // Into the middle of the list (the bottom Save bar covers its last rows).
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('club_rule_down_0'))), alignment: 0.5);
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_rule_down_0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_edit_save')));
      await _settle(tester);
      expect(env.api.calls.where((c) => c.startsWith('PATCH /crews/$kClub {houseRules:')), hasLength(1));
      expect(find.byKey(const Key('club_rule_error_1')), findsOneWidget);
      expect(find.text('Rule 2: please change the wording.'), findsWidgets);
    });

    testWidgets('edit club: Who can join reads the saved rules back first', (tester) async {
      final env = await _pump(tester, (_) => ClubEditScreen(crew: CrewDetail.fromJson(crewDetailV362()), eligibility: _met), api: v2(), size: const Size(360, 3000));
      // Into the middle of the list (the bottom Save bar covers its last rows).
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('club_edit_who'))), alignment: 0.5);
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_edit_who')));
      await _settle(tester);
      expect(env.api.calls, contains('GET /crews/$kClub/join-rules'));
      final screen = tester.widget<ClubEligibilityScreen>(find.byType(ClubEligibilityScreen));
      expect(screen.initial.minKm, 2000);
      expect(screen.initial.minLevel, 3);
    });

    testWidgets('join with house rules: the sheet first, Join only once ticked, then {acceptRules: true}', (tester) async {
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kOther), api: v2(), flags: {..._allOn, FeatureFlagsService.clubJoinRulesFlag: false}, size: const Size(360, 1600));
      await tester.tap(find.byKey(const Key('club_join')));
      await _settle(tester);
      expect(find.byKey(const Key('club_rules_accept_sheet')), findsOneWidget);
      expect(find.text('Helmets on, always.'), findsOneWidget);
      expect(tester.widget<DsButton>(find.byKey(const Key('club_rules_accept_join'))).onPressed, isNull);
      expect(env.api.calls.where((c) => c.startsWith('POST /communities/$kOther/join')), isEmpty);
      await tester.tap(find.byKey(const Key('club_rules_tick')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_rules_accept_join')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /communities/$kOther/join {acceptRules: true}'));
    });

    testWidgets('join refused with 409 RULES_NOT_ACCEPTED: the rules from the answer, then once more with the tick', (tester) async {
      final api = FakeClubApi()
        ..refusals['POST /communities/$kOther/join'] = const ApiException(409, 'Accept the rules', 'RULES_NOT_ACCEPTED', null, {
          'error': 'Accept the rules',
          'code': 'RULES_NOT_ACCEPTED',
          'houseRules': {'rules': ['No racing on public roads.'], 'requireAccept': true, 'updatedAt': 1},
        });
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kOther), api: api, flags: {..._allOn, FeatureFlagsService.clubJoinRulesFlag: false}, size: const Size(360, 1600));
      await tester.tap(find.byKey(const Key('club_join')));
      await _settle(tester);
      expect(find.text('No racing on public roads.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_rules_tick')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_rules_accept_join')));
      await _settle(tester);
      final joins = env.api.calls.where((c) => c.startsWith('POST /communities/$kOther/join')).toList();
      expect(joins, ['POST /communities/$kOther/join', 'POST /communities/$kOther/join {acceptRules: true}']);
    });

    testWidgets('join rules screen: Join waits for the tick and sends acceptRules', (tester) async {
      final env = await _pump(tester, (_) => ClubJoinRulesScreen(crewId: kClub, clubName: 'Deccan Riders Club', eligibility: _met, houseRules: _rules), api: v2(), size: const Size(360, 2000));
      expect(tester.widget<DsButton>(find.byKey(const Key('club_join_confirm'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('club_rules_tick')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('club_join_confirm')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /communities/$kClub/join {acceptRules: true}'));
    });

    testWidgets('about and rules: "You accepted these on …", or Accept when the rules changed', (tester) async {
      final env = await _pump(
        tester,
        (_) => ClubAboutRulesScreen(clubName: 'Deccan Riders Club', crewId: kClub, houseRules: _rules, member: true, rulesAcceptedAt: kNowClub),
        api: v2(),
        size: const Size(360, 2000),
      );
      expect(find.text('Helmets and gloves on, every ride.'), findsOneWidget);
      expect(find.byKey(const Key('club_rules_accepted_on')), findsNothing);
      await tester.tap(find.byKey(const Key('club_rules_accept')));
      await _settle(tester);
      expect(env.api.calls, contains('POST /crews/$kClub/rules/accept {}'));
      expect(find.byKey(const Key('club_rules_accepted_on')), findsOneWidget);
      expect(find.textContaining('You accepted these on '), findsOneWidget);
    });

    // v3.62 audit: the club page did not wait for the rules page, so "Accept" showed again on the next visit.
    testWidgets('about and rules: after Accept, the club page reloads and the rules show as accepted', (tester) async {
      final api = FakeClubApi(extra: {...v362Answers(), 'GET /crews/$kClub': crewDetailV362(accepted: false)});
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), api: api, size: const Size(360, 2400));
      Future<void> openRules() async {
        await tester.ensureVisible(find.byKey(const Key('club_about_more')));
        await tester.tap(find.byKey(const Key('club_about_more')));
        await _settle(tester);
      }

      await openRules();
      expect(find.byKey(const Key('club_rules_accept')), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_rules_accept')));
      await _settle(tester);
      expect(api.calls, contains('POST /crews/$kClub/rules/accept {}'));
      api.answers['GET /crews/$kClub'] = crewDetailV362(accepted: true);
      final gets = api.calls.where((c) => c == 'GET /crews/$kClub').length;
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await _settle(tester);
      expect(api.calls.where((c) => c == 'GET /crews/$kClub').length, greaterThan(gets));
      await openRules();
      expect(find.byKey(const Key('club_rules_accept')), findsNothing);
      expect(find.byKey(const Key('club_rules_accepted_on')), findsOneWidget);
    });

    testWidgets('chat tab: the pinned card on top; admins unpin and pin from the latest messages', (tester) async {
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.chat), api: v2(), chat: true, size: const Size(360, 2400));
      expect(find.text('Sunday ride: meet at Gachibowli flyover 5:30 am sharp. Full tank please.'), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const Key('club_chat_pinned'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('club_chat_card'))).dy));
      await tester.tap(find.byKey(const Key('club_chat_unpin')));
      await _settle(tester);
      expect(env.api.calls, contains('DELETE /crews/$kClub/chat/pin'));
      await tester.tap(find.byKey(const Key('club_chat_pin')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('club_pin_pick_msg_2')));
      await _settle(tester);
      expect(env.api.calls, contains('PUT /crews/$kClub/chat/pin {messageId: msg_2}'));
    });

    testWidgets('chat tab: a member sees the pin but no pin or unpin', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.chat),
          api: FakeClubApi(extra: {...v362Answers(), 'GET /crews/$kClub': crewDetailV362(role: 'MEMBER')}), chat: true, size: const Size(360, 2400));
      expect(find.byKey(const Key('club_chat_pinned')), findsOneWidget);
      expect(find.byKey(const Key('club_chat_unpin')), findsNothing);
      expect(find.byKey(const Key('club_chat_pin')), findsNothing);
    });

    testWidgets('members tab: requests show "Meets N of M" and the house-rules tick', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), api: v2(), size: const Size(360, 2400));
      expect(find.text('Meets 4 of 4'), findsOneWidget);
      expect(find.text('Meets 2 of 4'), findsOneWidget);
      expect(find.text('Accepted the house rules'), findsOneWidget);
      expect(find.byKey(const Key('club_request_rules_vikram.n')), findsOneWidget);
    });

    testWidgets('members tab: clubJoinRules off hides "Meets N of M"', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.members), api: v2(), flags: {..._allOn, FeatureFlagsService.clubJoinRulesFlag: false}, size: const Size(360, 2400));
      expect(find.textContaining('Meets '), findsNothing);
      expect(find.text('Accepted the house rules'), findsOneWidget);
    });

    // v3.62 audit: an older search answer that arrives late must not overwrite the newer results.
    testWidgets('find: a late answer to an older search is dropped', (tester) async {
      final api = _SlowFindApi();
      await _pump(tester, (_) => const ComFindScreen(), api: api, size: const Size(360, 1600));
      String count() => tester.widget<Text>(find.byKey(const Key('com_find_count'))).data!;
      final all = count();
      expect(all, isNot('0 communities'));
      api.hold = Completer<Object?>();
      await tester.enterText(find.byKey(const Key('com_find_search')), 'old');
      await _settle(tester); // the debounce fires; the "old" search waits
      final held = api.hold!;
      api.hold = null;
      await tester.enterText(find.byKey(const Key('com_find_search')), 'deccan');
      await _settle(tester); // the newer search answers at once
      expect(count(), all);
      held.complete({'ok': true, 'communities': []});
      await _settle(tester);
      expect(count(), all);
    });

    testWidgets('find: no API client shows an offline message with Try again, not a spinner for good', (tester) async {
      AppTheme.use(AppPalette.light);
      final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ..._allOn}, 'updatedAt': 1}, persist: false);
      await tester.pumpWidget(ChangeNotifierProvider<FeatureFlagsService>.value(
        value: ff,
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.light), home: const ComFindScreen()),
      ));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(RcLoading), findsNothing);
      expect(find.byKey(const Key('rc_error')), findsOneWidget);
      expect(find.text('You are offline. Connect and try again.'), findsOneWidget);
    });

    testWidgets('find: sort and city chips go to the gateway; rows show city, friends and rides', (tester) async {
      final env = await _pump(tester, (_) => const ComFindScreen(), api: v2(), size: const Size(360, 1600));
      expect(find.text('Hyderabad · 3 friends in it · 6 rides in 30 days'), findsOneWidget);
      await tester.tap(find.byKey(const Key('com_find_sort_new')));
      await _settle(tester);
      expect(env.api.calls, contains('GET /communities/discover?sort=new'));
      await tester.tap(find.byKey(const Key('com_find_city')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('com_find_city_field')), 'Hyderabad');
      await tester.tap(find.byKey(const Key('com_find_city_ok')));
      await _settle(tester);
      expect(env.api.calls, contains('GET /communities/discover?city=Hyderabad&sort=new'));
      expect(find.text('Closest'), findsNothing);
    });

    testWidgets('hub: the club Road points total and the private line on the board card', (tester) async {
      await _pump(tester, (_) => const ComHubScreen(), api: v2(), size: const Size(360, 3200));
      expect(find.text('12,840 club Road points'), findsOneWidget);
      expect(find.byKey(const Key('com_hub_points_hidden')), findsOneWidget);
    });

    testWidgets('redesignV362 off: no pin, no sort or city chips, join posts no body', (tester) async {
      final off = {..._allOn, FeatureFlagsService.redesignV362Flag: false};
      final env = await _pump(tester, (_) => const ClubPageScreen(crewId: kClub, initialTab: ClubTab.chat), api: v2(), flags: off, chat: true, size: const Size(360, 2400));
      expect(find.byKey(const Key('club_chat_pinned')), findsNothing);
      expect(find.byKey(const Key('club_chat_pin')), findsNothing);
      await _pump(tester, (_) => const ComFindScreen(), api: v2(), flags: off);
      expect(find.byKey(const Key('com_find_sort')), findsNothing);
      expect(find.byKey(const Key('com_find_city')), findsNothing);
      final join = await _pump(tester, (_) => const ClubPageScreen(crewId: kOther), api: v2(), flags: {...off, FeatureFlagsService.clubJoinRulesFlag: false}, size: const Size(360, 1600));
      await tester.tap(find.byKey(const Key('club_join')));
      await _settle(tester);
      expect(find.byKey(const Key('club_rules_accept_sheet')), findsNothing);
      expect(join.api.calls.where((c) => c.startsWith('POST /communities/$kOther/join')), ['POST /communities/$kOther/join']);
      expect(env.api.calls.where((c) => c.contains('/chat/pin') || c.contains('/rules/accept')), isEmpty);
    });
  });

  // v3.62 polish (audit): the "Pack dares" bar fills the card width, the level pill stays inside 60% of the screen
  // on one line, and club stamp names get two lines on the community hub.
  group('v3.62 polish', () {
    testWidgets('club dare progress bar spans the card', (tester) async {
      await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), size: const Size(360, 2400));
      final bar = find.byKey(const Key('club_challenge_bar_club_all_home_20'));
      expect(bar, findsOneWidget);
      final card = tester.getRect(find.byKey(const Key('club_challenge_club_all_home_20')));
      // DsCard default padding 16 on each side.
      expect(tester.getSize(bar).width, moreOrLessEquals(card.width - 32, epsilon: 1));
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('club level pill: at most 60% of the screen, one line (text x$scale)', (tester) async {
        await _pump(tester, (_) => const ClubPageScreen(crewId: kClub), scale: scale, size: const Size(360, 2400));
        final pill = find.byKey(const Key('club_level_pill'));
        expect(pill, findsOneWidget);
        expect(tester.getSize(pill).width, lessThanOrEqualTo(360 * 0.6 + 0.5));
        final text = tester.widget<Text>(find.descendant(of: pill, matching: find.byType(Text)));
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('hub: club stamp names wrap to two lines', (tester) async {
      await _pump(tester, (_) => const ComHubScreen(), size: const Size(360, 3200));
      final stamp = find.byKey(const Key('com_hub_stamp_$kClub'));
      expect(stamp, findsOneWidget);
      final name = find.descendant(of: stamp, matching: find.text('Deccan Riders Club'));
      expect(tester.widget<Text>(name).maxLines, 2);
      // 88 dp tile: "Deccan Riders Club" needs the second line instead of an ellipsis.
      expect(tester.getSize(name).height, greaterThan(12 * 1.4 + 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('pure rules', () {
    test('hub order: pinned first in pin order, then the rest', () {
      const p = HubPrefs(pinned: ['b', 'x']);
      expect(p.order(['a', 'b', 'c']), ['b', 'a', 'c']);
      expect(p.togglePin('a').order(['a', 'b', 'c']), ['b', 'a', 'c']);
      expect(p.togglePin('a').move('a', -1).pinned, ['b', 'a', 'x']);
      expect(HubPrefs.fromJson(p.withSection(HubSection.board, false).toJson()).shows(HubSection.board), isFalse);
    });

    test('find filters and house rules', () {
      const f = CommunityFilter(access: CommunityAccess.ask, size: PackSize.large);
      expect(f.count, 2);
      expect(f.matches(isPublic: false, memberCount: 240), isTrue);
      expect(f.matches(isPublic: true, memberCount: 240), isFalse);
      expect(f.matches(isPublic: false, memberCount: 18), isFalse);
      expect(HouseRule.problem('No overtaking the lead rider.'), isNull);
      expect(HouseRule.problem('Call 98765 43210 for gear'), isNotNull);
      expect(HouseRule.problem('see www.example.com'), isNotNull);
      expect(stampInitials('Deccan Riders Club'), 'DR');
      expect(stampRingText('Deccan Riders Club · Hyderabad'), 'DECCAN RIDERS CLUB · HYDERAB');
    });
  });
}

/// v3.62 audit: a discover call can be held open (an older search that answers late).
class _SlowFindApi extends FakeClubApi {
  _SlowFindApi() : super(extra: v362Answers());
  Completer<Object?>? hold;

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) {
    final h = hold;
    if (h != null && path.startsWith('/communities/discover')) {
      calls.add('GET $path');
      return h.future;
    }
    return super.get(path, timeout: timeout);
  }
}
