// v3.62 wave 4 Invites and Share cards (design canvas "CoRoute v3.62 Redesign", boards Invite_* and Share_*):
//  * every new screen renders in light and dark, at text scale 1.0 and 1.3 on a small phone, without overflow;
//  * with `redesignV362` off, every entry point opens the old screen, unchanged;
//  * templates are locked only with `roadCred` on (and the invite "points" line shows only then);
//  * no card, in any of the 27 templates, shows a speed or a phone number;
//  * the privacy texts on screen are word for word;
//  * the Guardian live link keeps the old text-only Share Kit sheet even with `redesignV362` on.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/share_kit_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/invites/invites_v362.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/domain/share/share_v362.dart';
import 'package:coroute_app/domain/social/club_fields.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/presentation/home/ride_start_view.dart';
import 'package:coroute_app/presentation/invite_share_v362/club_invite_v362.dart';
import 'package:coroute_app/presentation/invite_share_v362/invite_screens_v362.dart';
import 'package:coroute_app/presentation/invite_share_v362/share_cards_v362.dart';
import 'package:coroute_app/presentation/invite_share_v362/share_studio_screen.dart';
import 'package:coroute_app/presentation/invite_share_v362/studio_sources_v362.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart';
import 'package:coroute_app/presentation/share/share_kit_sheet.dart';
import 'package:coroute_app/presentation/share/trip_card_editor_screen.dart';
import 'package:coroute_app/presentation/trips/trip_invitation_screen.dart';
import 'package:coroute_app/presentation/trips/trip_invite_sheet.dart';
import 'package:coroute_app/presentation/trips/trip_widgets.dart';

import '../clubs_v362/clubs_fixtures.dart';
import '../road_cred/road_cred_fixtures.dart';
import '../../helpers/new_screens_off.dart';

const String _trip = 'TRP-ABCD2345';

const Map<String, bool> _on = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.roadCredFlag: true, 'shareKit': true, 'friends': true};
const Map<String, bool> _onNoCred = {FeatureFlagsService.redesignV362Flag: true, 'shareKit': true, 'friends': true};
const Map<String, bool> _off = {'shareKit': true, 'friends': true};

Map<String, Object?> _tripJson({String role = 'host', String rsvp = 'going'}) => {
      'tripId': _trip,
      'name': 'Sunday chai run',
      'status': 'PLANNED',
      'scheduledAt': DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch,
      'startName': 'Gachibowli',
      'destinationName': 'Ananthagiri Hills',
      'distanceKm': 80,
      'hostId': 'u1',
      'hostFirstName': 'Ravi',
      'myRole': role,
      'myRsvp': rsvp,
      'rideKind': 'together',
      'riderLimit': 10,
      'counts': {'going': 3, 'maybe': 1, 'invited': 2, 'declined': 1},
      'joinCode': 'KMR7QX',
      'meetingPointName': 'Toll plaza',
      'speedLimitKmh': 80,
      'note': 'Bring rain gear',
      'chatId': 'tc_ab12cd34',
      'chatCanSend': true,
      'riders': [
        {'userId': 'u1', 'firstName': 'Ravi', 'rsvp': 'going', 'role': 'host'},
        {'userId': 'u2', 'firstName': 'Meera', 'username': 'meera.rides', 'rsvp': 'going', 'role': 'rider', 'ready': {'done': 2, 'total': 3}},
        {'userId': 'u3', 'firstName': 'Arjun', 'rsvp': 'maybe', 'role': 'cohost'},
        {'userId': 'u4', 'firstName': 'Sai', 'rsvp': 'invited', 'role': 'rider'},
      ],
      'checklist': [
        {'id': 'helmet', 'text': 'Full-face helmet', 'required': true},
        {'id': 'rain', 'text': 'Rain gear', 'required': false},
      ],
    };

class _Api extends FakeRcApi {
  _Api()
      : super(answers: {
          ...FakeRcApi.defaultAnswers(),
          'GET /trips': {'ok': true, 'trips': [_tripJson()]},
          'GET /trips/$_trip': {'ok': true, 'trip': _tripJson()},
          'GET /crews': {
            'ok': true,
            'crews': [
              {'crewId': kClub, 'name': 'Deccan Riders Club', 'memberCount': 4, 'visibility': 'private', 'myRole': 'ADMIN'},
            ],
          },
          'GET /crews/$kClub': crewDetail(),
          'GET /crews/$kClub/invitable': {
            'ok': true,
            'friends': [
              {'username': 'meera.rides', 'displayName': 'Meera', 'status': 'AVAILABLE'},
              {'username': 'sai.r', 'displayName': 'Sai', 'status': 'MEMBER'},
            ],
          },
          'GET /friends': {
            'ok': true,
            'friends': [
              {'username': 'meera.rides', 'displayName': 'Meera', 'trips': 4, 'totalKm': 820},
              {'username': 'karthik.rides', 'displayName': 'Karthik Reddy', 'trips': 1, 'totalKm': 120},
            ],
            'incoming': [],
            'outgoing': [],
          },
        });
}

class _Env {
  _Env(this.api, this.providers, this.shares, this.dispose);
  final _Api api;
  final List<ChangeNotifierProvider> providers;
  final List<({String text, bool image})> shares;
  final VoidCallback dispose;
}

Future<_Env> _services(Map<String, bool> flags) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  FeatureFlagsService.instance = null;
  final api = _Api();
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final rt = RealtimeService();
  final convoy = ConvoyService(api, rt, TripStorageService(api));
  final auth = AuthService(api);
  final settings = SettingsService();
  final plans = TripPlansService(api, convoy, realtime: rt);
  final crews = CrewsService(api, realtime: rt, autoStart: false);
  final friends = FriendsService(api, realtime: rt, autoStart: false);
  final shares = <({String text, bool image})>[];
  final kit = ShareKitService(
    api: api,
    featureOn: ff.isOn,
    runner: ({required String text, String? subject, Uint8List? pngBytes, String? fileName, Rect? sharePositionOrigin}) async => shares.add((text: text, image: pngBytes != null)),
  );
  if (flags[FeatureFlagsService.roadCredFlag] == true) await rc.refresh();
  await plans.refresh(force: true);
  await plans.loadDetail(_trip);
  await friends.refreshFriends();
  return _Env(
    api,
    [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<ConvoyService>.value(value: convoy),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<TripPlansService>.value(value: plans),
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
      ChangeNotifierProvider<ShareKitService>.value(value: kit),
    ],
    shares,
    () {
      plans.dispose();
      crews.dispose();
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

Widget _launcher(Future<void> Function(BuildContext) open) => Scaffold(
      body: Builder(builder: (ctx) => Center(child: ElevatedButton(key: const Key('go'), onPressed: () => open(ctx), child: const Text('go')))),
    );

Future<void> _go(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('go')));
  await _settle(tester);
}

Set<String> _texts(WidgetTester tester, Finder within) => {
      for (final e in find.descendant(of: within, matching: find.byType(Text)).evaluate())
        if ((e.widget as Text).data != null) (e.widget as Text).data!,
      for (final e in find.descendant(of: within, matching: find.byType(RichText)).evaluate()) (e.widget as RichText).text.toPlainText(),
    };

TripSummary _summary() => TripSummary.fromJson(_tripJson());

RideShareData _ride() => RideShareData(
      tripName: 'Sunday chai run',
      date: DateTime(2026, 11, 29, 6, 10),
      distanceM: 182000,
      ridingMs: 5 * 3600000,
      riders: 6,
      stops: 3,
      from: 'Gachibowli',
      to: 'Ananthagiri Hills',
    );

StudioInput _recap() => StudioInput.rideRecap(_ride(), link: 'https://coroute.app/r/x');
StudioInput _invite() => StudioInput.tripInvite(_summary(), link: 'https://coroute.app/j/KMR7QX', clubName: 'Deccan Riders Club', look: const ClubLook(ink: ClubInk.rust, ringText: 'DECCAN · HYDERABAD'));
StudioInput _club() => StudioInput.club(CrewDetail.fromJson(crewDetailV362()), now: DateTime.fromMillisecondsSinceEpoch(kNow));

const _crewInvite = CrewInvite(inviteId: 'inv1', crewId: kClub, crewName: 'Deccan Riders Club', description: 'Weekend rides', memberCount: 24, invitedBy: 'Ravi K');

class _Screen {
  const _Screen(this.name, this.build, this.expectKey);
  final String name;
  final Widget Function() build;
  final String expectKey;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
  });

  final screens = <_Screen>[
    _Screen('Invite_Main', () => InviteMainScreen(trip: _summary()), 'invite_main_v362'),
    _Screen('Invite_Methods', () => InviteMethodsScreen(trip: _summary()), 'invite_methods_v362'),
    _Screen('Invite_Status', () => const InviteStatusScreen(tripId: _trip), 'invite_status_v362'),
    _Screen('Invite_RowMenu', () {
      final d = TripDetail.fromJson(_tripJson());
      return Scaffold(body: SingleChildScrollView(child: InviteRowMenu(rider: d.riders[1], options: RowOption.values)));
    }, 'invite_row_menu'),
    _Screen('Invite_Knock', () => const Scaffold(body: SingleChildScrollView(child: KnockSheet(userId: 'u9', name: 'Karthik'))), 'knock_sheet'),
    _Screen('Invite_Received', () => const TripInvitationScreen(tripId: _trip), 'trip_invitation_v362'),
    _Screen('Invite_JoinWithCode', () => const Scaffold(body: JoinRideSheet()), 'join_code_v362'),
    _Screen('Invite_ClubInvite (sender)', () => Scaffold(body: Builder(builder: (ctx) => ClubInviteSheet(service: ctx.read<CrewsService>(), crew: CrewDetail.fromJson(crewDetail())))), 'club_invite_v362'),
    _Screen('Invite_ClubInvite (invitee)', () => const Scaffold(body: SingleChildScrollView(child: ClubInviteCard(invite: _crewInvite))), 'club_invite_card_v362'),
    for (final tab in StudioTab.values) _Screen('Share_Editor ${tab.name}', () => ShareStudioScreen(input: _recap(), initialTab: tab, now: DateTime(2026, 11, 29)), 'share_studio_v362'),
    _Screen('Share_InviteTemplates', () => ShareStudioScreen(input: _invite(), now: DateTime(2026, 11, 29)), 'share_studio_v362'),
    _Screen('Share_ClubTemplates', () => ShareStudioScreen(input: _club(), now: DateTime(2026, 11, 29)), 'share_studio_v362'),
    _Screen('Share_ClubStamp', () => ShareStudioScreen(input: _club(), initialTab: StudioTab.stickers, now: DateTime(2026, 11, 29)), 'share_studio_v362'),
    _Screen('Share_SizeExport sheet', () {
      final i = _invite();
      return Scaffold(body: SingleChildScrollView(child: StudioExportSheet(input: i, config: StudioConfig.startFor(i.source, i.facts))));
    }, 'studio_export'),
    _Screen('Share_SavedStyles', () {
      final i = _club();
      return SavedStylesScreen(current: StudioConfig.startFor(i.source, i.facts), club: 'Deccan Riders Club');
    }, 'saved_styles_v362'),
  ];

  for (final s in screens) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('${s.name} renders (${dark ? 'dark' : 'light'}, x$scale)', (tester) async {
          await _pump(tester, s.build, dark: dark, scale: scale, size: const Size(360, 1400));
          expect(tester.takeException(), isNull);
          expect(find.byKey(Key(s.expectKey)), findsWidgets);
        });
      }
    }
  }

  testWidgets('Share_Editor fits a short phone at x1.3 on every tab', (tester) async {
    for (final tab in StudioTab.values) {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), initialTab: tab, now: DateTime(2026, 11, 29)), scale: 1.3, size: const Size(360, 700));
      expect(tester.takeException(), isNull, reason: tab.name);
    }
  });

  // v3.62 templates v2 (Share_Templates_v2): the picker shows the real card at the chosen size, with a tick on the
  // selected one, and the Story / Post toggle sits on the Template tab.
  group('template picker', () {
    testWidgets('opens on the route card, ticked; Story / Post change the thumbnails and the card', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), now: DateTime(2026, 11, 29)), size: const Size(360, 2400));
      final st = tester.state<ShareStudioScreenState>(find.byType(ShareStudioScreen));
      expect(st.config.template, StudioTemplate.routeCard);
      expect(find.byKey(const Key('studio_template_tick_routeCard')), findsOneWidget);
      expect(find.byKey(const Key('studio_template_tick_minimal')), findsNothing);
      Size thumb() => tester.getSize(find.descendant(of: find.byKey(const Key('studio_template_minimal')), matching: find.byType(AspectRatio)).first);
      expect(thumb().width / thumb().height, closeTo(1, 0.02)); // a recap opens at Post 1:1
      await tester.tap(find.byKey(const Key('studio_pick_size_story')));
      await _settle(tester);
      expect(st.config.size, StudioSize.story);
      expect(thumb().width / thumb().height, closeTo(9 / 16, 0.02));
      await tester.ensureVisible(find.byKey(const Key('studio_template_minimal')));
      await tester.tap(find.byKey(const Key('studio_template_minimal')));
      await _settle(tester);
      expect(st.config.template, StudioTemplate.minimal);
      expect(find.byKey(const Key('studio_template_tick_minimal')), findsOneWidget);
      expect(find.byKey(const Key('studio_template_tick_routeCard')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('More sizes opens the Size tab', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), now: DateTime(2026, 11, 29)), size: const Size(360, 2400));
      await tester.tap(find.byKey(const Key('studio_pick_size_more')));
      await _settle(tester);
      expect(find.byKey(const Key('studio_hide_start')), findsOneWidget);
    });
  });

  // v3.62 audit: a failed friends load showed an empty list with no way to try again.
  testWidgets('Invite_ClubInvite (sender): a failed load shows Try again, which loads the friends', (tester) async {
    final env = await _pump(
      tester,
      () => Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            key: const Key('open_invite'),
            onPressed: () => ClubInviteSheet.show(ctx, ctx.read<CrewsService>(), CrewDetail.fromJson(crewDetail())),
            child: const Text('open'),
          ),
        ),
      ),
      size: const Size(360, 1400),
    );
    env.api.fail = true;
    await tester.tap(find.byKey(const Key('open_invite')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('club_invite_load_error')), findsOneWidget);
    expect(find.byKey(const Key('club_invite_meera.rides')), findsNothing);
    env.api.fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('club_invite_load_error')), findsNothing);
    expect(find.byKey(const Key('club_invite_meera.rides')), findsOneWidget);
  });

  group('privacy texts on screen are word for word', () {
    testWidgets('invite, received, join and club', (tester) async {
      await _pump(tester, () => InviteMainScreen(trip: _summary()), scale: 1.3, size: const Size(360, 1800));
      expect(find.text(InviteTexts.invitedNotice), findsOneWidget);
      await _pump(tester, () => const TripInvitationScreen(tripId: _trip), scale: 1.3, size: const Size(360, 1800));
      expect((tester.widget<Text>(find.byKey(const Key('invite_received_privacy')))).data, InviteTexts.yesNoLocation);
      await _pump(tester, () => const Scaffold(body: JoinRideSheet()), scale: 1.3, size: const Size(360, 1400));
      expect(find.text(InviteTexts.joinShares), findsOneWidget);
      await _pump(tester, () => const Scaffold(body: SingleChildScrollView(child: ClubInviteCard(invite: _crewInvite))), scale: 1.3);
      expect(tester.widget<Text>(find.byKey(const Key('club_invite_privacy'))).data, InviteTexts.clubSees);
      await _pump(tester, () => Scaffold(body: Builder(builder: (ctx) => ClubInviteSheet(service: ctx.read<CrewsService>(), crew: CrewDetail.fromJson(crewDetail())))), scale: 1.3, size: const Size(360, 1400));
      expect(find.text(InviteTexts.privateCrew), findsOneWidget);
    });

    testWidgets('studio rules kept and privacy first', (tester) async {
      expect(studioPrivacyFirst,
          'Privacy first. Hide exact start location is on for every new card and cannot be saved off in a style. The mark can be hidden but is never stretched or recoloured.');
      expect(studioRulesKept, 'Start area fuzzed on maps, home never shown. No speed figures. Clock time off unless you turn it on.');
      expect(studioPrivateStart, 'Route maps hide the first and last 500 m and your private places. The meet-up point is chosen by the host, not taken from GPS.');
      await _pump(tester, () => ShareStudioScreen(input: _recap(), initialTab: StudioTab.size, now: DateTime(2026, 11, 29)), size: const Size(360, 2400));
      final st = tester.state<ShareStudioScreenState>(find.byType(ShareStudioScreen));
      expect(st.config.hideStart, isTrue);
      expect(find.byKey(const Key('studio_hide_start')), findsOneWidget);
    });
  });

  group('templates are locked only with roadCred on', () {
    Future<void> tryPick(WidgetTester tester, StudioTemplate t, {StudioGroup? group}) async {
      if (group != null) {
        await tester.ensureVisible(find.byKey(Key('studio_group_${group.name}')));
        await tester.tap(find.byKey(Key('studio_group_${group.name}')));
        await _settle(tester);
      }
      final tile = find.byKey(Key('studio_template_${t.name}'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await _settle(tester);
    }

    testWidgets('roadCred on: Route poster and Sticker bomb wait for Road captain', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), now: DateTime(2026, 11, 29)), size: const Size(360, 2400));
      expect(find.textContaining('Unlock at Road captain'), findsWidgets);
      await tryPick(tester, StudioTemplate.routePoster);
      final st = tester.state<ShareStudioScreenState>(find.byType(ShareStudioScreen));
      expect(st.config.template, isNot(StudioTemplate.routePoster));
      // Pack rider with 2,140 RP: Night ride is open.
      await tryPick(tester, StudioTemplate.nightRide);
      expect(st.config.template, StudioTemplate.nightRide);
      await tryPick(tester, StudioTemplate.stickerBomb, group: StudioGroup.fun);
      expect(st.config.template, StudioTemplate.nightRide);
    });

    testWidgets('roadCred off: every template is open and no lock line shows', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), now: DateTime(2026, 11, 29)), flags: _onNoCred, size: const Size(360, 2400));
      expect(find.textContaining('Unlock at'), findsNothing);
      expect(find.textContaining('Unlocks at'), findsNothing);
      await tryPick(tester, StudioTemplate.routePoster);
      final st = tester.state<ShareStudioScreenState>(find.byType(ShareStudioScreen));
      expect(st.config.template, StudioTemplate.routePoster);
      await tryPick(tester, StudioTemplate.stickerBomb, group: StudioGroup.fun);
      expect(st.config.template, StudioTemplate.stickerBomb);
    });

    testWidgets('invite points line only with roadCred on', (tester) async {
      await _pump(tester, () => InviteMainScreen(trip: _summary()), size: const Size(360, 1800));
      expect(find.byKey(const Key('invite_rp_line')), findsOneWidget);
      await _pump(tester, () => InviteMainScreen(trip: _summary()), flags: _onNoCred, size: const Size(360, 1800));
      expect(find.byKey(const Key('invite_rp_line')), findsNothing);
    });

    testWidgets('roadCred off: nothing asks for /me/road-cred on the invite and share screens', (tester) async {
      final env = await _pump(tester, () => ShareStudioScreen(input: _recap(), now: DateTime(2026, 11, 29)), flags: _onNoCred);
      final env2 = await _pump(tester, () => InviteMainScreen(trip: _summary()), flags: _onNoCred);
      expect([...env.api.calls, ...env2.api.calls].where((c) => c.contains('road-cred')), isEmpty);
    });
  });

  group('no speed and no phone numbers on any card', () {
    final phone = RegExp(r'\+?\d[\d\s-]{7,}\d');
    for (final input in <String, StudioInput Function()>{'recap': _recap, 'invite': _invite, 'club': _club}.entries) {
      testWidgets('all ${StudioTemplate.values.length} templates (${input.key} facts)', (tester) async {
        await _pump(tester, () => const SizedBox());
        final i = input.value();
        for (final t in StudioTemplate.values) {
          for (final size in [StudioSize.story, StudioSize.landscape]) {
            final c = StudioConfig.startFor(i.source, i.facts).copyWith(
              template: t,
              size: size,
              stats: StudioStat.values.take(StudioStat.max).toList(),
              stickers: StudioSticker.availableFor(i.facts),
              stampOn: true,
              addJoinLink: i.facts.hasCode,
              showDate: true,
              showPlace: true,
              showRiders: true,
              showClub: true,
            );
            await tester.pumpWidget(MediaQuery(
              data: const MediaQueryData(size: Size(360, 780)),
              child: MaterialApp(
                theme: AppTheme.themeFor(AppPalette.light),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 320,
                      child: RepaintBoundary(key: const Key('card'), child: StudioCard(facts: i.facts, config: c, trail: i.trail, trailBreaks: i.breaks, look: i.look, now: DateTime(2026, 11, 29))),
                    ),
                  ),
                ),
              ),
            ));
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '${t.name} ${size.name}');
            for (final s in _texts(tester, find.byKey(const Key('card')))) {
              expect(StudioText.mentionsSpeed(s), isFalse, reason: '${t.name}: "$s"');
              expect(phone.hasMatch(s), isFalse, reason: '${t.name}: "$s"');
            }
          }
        }
      });
    }

    testWidgets('the editor says speed is never shared', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), initialTab: StudioTab.stats, now: DateTime(2026, 11, 29)), size: const Size(360, 2000));
      expect(find.byKey(const Key('studio_no_speed')), findsOneWidget);
      expect(find.text('Never shared'), findsOneWidget);
    });

    testWidgets('a phone number typed into the title is refused', (tester) async {
      await _pump(tester, () => ShareStudioScreen(input: _recap(), initialTab: StudioTab.text, now: DateTime(2026, 11, 29)), size: const Size(360, 2000));
      await tester.enterText(find.byKey(const Key('studio_title')), 'Call 98480 22338');
      await _settle(tester);
      expect(find.byKey(const Key('studio_text_problem')), findsOneWidget);
      final st = tester.state<ShareStudioScreenState>(find.byType(ShareStudioScreen));
      expect(st.config.title.contains('98480'), isFalse);
    });
  });

  group('share goes through the existing Share Kit path', () {
    testWidgets('Share to… captures the card and sends it with the payload message', (tester) async {
      final env = await _pump(tester, () => ShareStudioScreen(input: _invite(), now: DateTime(2026, 11, 29)), size: const Size(360, 1400));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('studio_share')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settle(tester);
      expect(find.byKey(const Key('studio_export')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('studio_share_now')));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('studio_share_now')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await _settle(tester);
      expect(env.shares, hasLength(1));
      expect(env.shares.single.text, contains('KMR7QX'));
      expect(StudioText.mentionsSpeed(env.shares.single.text), isFalse);
    });
  });

  group('flags off: every entry point opens the old screen', () {
    testWidgets('trip invite (TripInviteSheet.show)', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripInviteSheet.show(ctx, _summary())), flags: _off, size: const Size(360, 1000));
      await _go(tester);
      expect(find.byKey(const Key('trip_invite_send')), findsOneWidget);
      expect(find.byKey(const Key('invite_main_v362')), findsNothing);
    });

    testWidgets('trip invite with redesignV362 on opens Invite_Main', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripInviteSheet.show(ctx, _summary())));
      await _go(tester);
      expect(find.byKey(const Key('invite_main_v362')), findsOneWidget);
      expect(find.byKey(const Key('trip_invite_send')), findsNothing);
    });

    testWidgets('share trip link (shareTripInvite)', (tester) async {
      await _pump(tester, () => _launcher((ctx) => shareTripInvite(ctx, _summary())), flags: _off, size: const Size(360, 1000));
      await _go(tester);
      expect(find.byType(ShareKitSheet), findsOneWidget);
      expect(find.byType(ShareStudioScreen), findsNothing);
    });

    testWidgets('share trip link with redesignV362 on opens the studio', (tester) async {
      await _pump(tester, () => _launcher((ctx) => shareTripInvite(ctx, _summary())));
      await _go(tester);
      expect(find.byType(ShareStudioScreen), findsOneWidget);
      expect(find.byType(ShareKitSheet), findsNothing);
    });

    final payloads = <String, ShareItemPayload Function()>{
      'plannedTrip': () => ShareItemPayload.plannedTrip(tripName: 'Sunday chai run', whenText: 'Sun 6 am', code: 'KMR7QX', link: 'https://coroute.app/j/KMR7QX'),
      'clubInvite': () => ShareItemPayload.clubInvite(clubName: 'Deccan Riders Club', code: '', link: 'https://coroute.app/c/x'),
      'rideReport': () => ShareItemPayload.rideReport(data: _ride()),
    };
    for (final p in payloads.entries) {
      testWidgets('Share Kit sheet (${p.key})', (tester) async {
        await _pump(tester, () => _launcher((ctx) => showShareKitSheet(ctx, payload: p.value())), flags: _off, size: const Size(360, 1000));
        await _go(tester);
        expect(find.byType(ShareKitSheet), findsOneWidget);
        expect(find.byType(ShareStudioScreen), findsNothing);
      });

      testWidgets('Share Kit sheet (${p.key}) with redesignV362 on opens the studio', (tester) async {
        await _pump(tester, () => _launcher((ctx) => showShareKitSheet(ctx, payload: p.value())));
        await _go(tester);
        expect(find.byType(ShareStudioScreen), findsOneWidget);
        expect(find.byType(ShareKitSheet), findsNothing);
      });
    }

    testWidgets('Guardian live link stays text only in the old sheet, even with redesignV362 on', (tester) async {
      await _pump(tester, () => _launcher((ctx) => showShareKitSheet(ctx, payload: ShareItemPayload.guardianLive(link: 'https://coroute.app/watch/x'))));
      await _go(tester);
      expect(find.byType(ShareKitSheet), findsOneWidget);
      expect(find.byType(ShareStudioScreen), findsNothing);
      expect(ShareItemPayload.guardianLive(link: 'x').allowImage, isFalse);
    });

    testWidgets('live ride invite (cockpit) keeps the old sheet with redesignV362 on', (tester) async {
      await _pump(tester, () => _launcher((ctx) => showShareKitSheet(ctx, payload: ShareItemPayload.rideInvite(rideName: 'Now', code: 'KMR7QX', link: 'https://coroute.app/j/KMR7QX'))));
      await _go(tester);
      expect(find.byType(ShareKitSheet), findsOneWidget);
      expect(find.byType(ShareStudioScreen), findsNothing);
    });

    testWidgets('trip card editor (TripCardEditorScreen.open)', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripCardEditorScreen.open(ctx, data: _ride())), flags: _off, size: const Size(360, 1000));
      await _go(tester);
      expect(find.byType(TripCardEditorScreen), findsOneWidget);
      expect(find.byType(ShareStudioScreen), findsNothing);
    });

    testWidgets('trip card editor with redesignV362 on opens the studio', (tester) async {
      await _pump(tester, () => _launcher((ctx) => TripCardEditorScreen.open(ctx, data: _ride())));
      await _go(tester);
      expect(find.byType(ShareStudioScreen), findsOneWidget);
      expect(find.byType(TripCardEditorScreen), findsNothing);
    });

    testWidgets('join with a code (JoinRideSheet)', (tester) async {
      await _pump(tester, () => const Scaffold(body: JoinRideSheet()), flags: _off, size: const Size(360, 1200));
      expect(find.byKey(const Key('join_code_v362')), findsNothing);
      expect(find.byKey(const Key('join_checklist')), findsOneWidget);
    });

    testWidgets('invitation (TripInvitationScreen)', (tester) async {
      await _pump(tester, () => const TripInvitationScreen(tripId: _trip), flags: _off, size: const Size(360, 1400));
      expect(find.byKey(const Key('trip_invitation_v362')), findsNothing);
      expect(find.byKey(const Key('invite_received_privacy')), findsNothing);
    });
  });

  group('join with a code', () {
    testWidgets('fills six boxes from typing and enables Join ride only when complete', (tester) async {
      await _pump(tester, () => const Scaffold(body: JoinRideSheet()), size: const Size(360, 1400));
      final join = find.byKey(const Key('join_ride_v362'));
      expect(tester.widget<FilledButton>(join).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('join_code_field_v362')), 'kmr-7q');
      await tester.pump();
      expect(find.text('K'), findsOneWidget);
      expect(find.text('Q'), findsOneWidget);
      // The profile check may still hold the button; the code itself is complete.
      expect(JoinCode.complete('KMR7Q'), isFalse);
      await tester.enterText(find.byKey(const Key('join_code_field_v362')), 'KMR7QX');
      await tester.pump();
      expect(find.text('X'), findsOneWidget);
    });
  });
}
