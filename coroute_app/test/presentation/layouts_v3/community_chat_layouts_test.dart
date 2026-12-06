// v3.62 Community and Chat layouts (owner-approved 5 Dec 2026; canvases docs/design/v3.62_redesign/Community_{Bold,
// Calm}*.dc.html, Chat_{Bold,Calm}*.dc.html): the Community hub, the club page, the chat list and a conversation
// render in Bold and Calm, light and dark, at 360 dp with text x1.3 and x2.0, scrolled to the end, without overflow;
// the layout follows AppLayoutStore live; with `homeStoriesV3` off today's screens stay. Privacy fix (every layout and
// switches off): chat shows short display names, never usernames (sender line, New message picker, DM row and title,
// friends row). TalkBack: hero counts, podium, chat rows and the conversation header read as one label each.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/chat_service.dart';
import 'package:coroute_app/data/services/club_join_rules_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/domain/chat/chat_names.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/presentation/chat/chat_list_screen.dart';
import 'package:coroute_app/presentation/chat/chat_thread_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/club_page_screen.dart';
import 'package:coroute_app/presentation/clubs_v362/com_hub_screen.dart';

import '../../helpers/new_screens_off.dart';
import '../clubs_v362/clubs_fixtures.dart';
import '../road_cred/road_cred_fixtures.dart' show kNow;

const String kDm = 'c_dm_kiran';
const String kCrewChat = 'cc_deccan01';

Map<String, Object?> _answers() => {
      'GET /friends': {
        'ok': true,
        'friends': [
          {'username': 'kiran.sharma99', 'displayName': 'Kiran', 'avatarUrl': null, 'since': kNow, 'trips': 3, 'totalKm': 120},
          {'username': 'ghost.rider7', 'displayName': '', 'avatarUrl': null, 'since': kNow, 'trips': 0, 'totalKm': 0},
        ],
        'incoming': [
          {'requestId': 'fr1', 'username': 'new.rider', 'avatarUrl': null, 'at': kNow},
        ],
        'outgoing': [],
        'blocked': [],
      },
      'GET /chats': {
        'ok': true,
        'unread': 5,
        'chats': [
          {'chatId': kCrewChat, 'kind': 'crew', 'crewId': kClub, 'title': 'Deccan Riders Club', 'subtitle': '12 members', 'lastAt': kNow, 'lastPreview': 'Arjun: Saturday it is', 'unread': 3},
          {'chatId': kDm, 'kind': 'dm', 'title': 'kiran.sharma99', 'subtitle': 'Kiran', 'displayName': 'Kiran', 'lastAt': kNow - 9000, 'lastPreview': 'See you at the fuel stop', 'lastMine': true, 'unread': 2},
          {'chatId': 'tc_trip1', 'kind': 'trip', 'tripId': 'TRP-1', 'title': 'Srisailam weekend', 'subtitle': 'Trip chat', 'lastAt': kNow - 20000, 'lastPreview': 'Tea break?', 'unread': 0},
        ],
      },
      'GET /chats/$kCrewChat/messages': {
        'ok': true,
        'chat': {'chatId': kCrewChat, 'kind': 'crew', 'crewId': kClub, 'title': 'Deccan Riders Club', 'memberCount': 12, 'canSend': true},
        'messages': [
          {'messageId': 'm1', 'chatId': kCrewChat, 'text': 'Saturday sunrise run is on.', 'at': kNow - 9000, 'announcement': true, 'from': {'username': 'arjun_sweeps', 'displayName': 'Arjun Kumar'}},
          {'messageId': 'm2', 'chatId': kCrewChat, 'text': 'I can sweep this time.', 'at': kNow - 8000, 'from': {'username': 'kiran.sharma99', 'displayName': 'QA Rookie'}},
          {'messageId': 'm3', 'chatId': kCrewChat, 'text': 'Count me in.', 'at': kNow - 7000, 'mine': true, 'from': {'username': 'me.rider', 'displayName': 'Me'}},
          {'messageId': 'm4', 'chatId': kCrewChat, 'text': 'Who left?', 'at': kNow - 6000, 'from': {'username': '', 'displayName': 'Former rider'}},
        ],
        'more': false,
      },
      'GET /chats/$kDm/messages': {
        'ok': true,
        'chat': {'chatId': kDm, 'kind': 'dm', 'title': 'kiran.sharma99', 'username': 'kiran.sharma99', 'displayName': 'Kiran', 'canSend': true},
        'messages': [
          {'messageId': 'd1', 'chatId': kDm, 'text': 'See you at the fuel stop', 'at': kNow - 9000, 'from': {'username': 'kiran.sharma99', 'displayName': 'Kiran'}},
        ],
        'more': false,
      },
    };

const Map<String, bool> _on = {
  FeatureFlagsService.redesignV362Flag: true,
  FeatureFlagsService.homeStoriesV3Flag: true,
  FeatureFlagsService.roadCredFlag: true,
  FeatureFlagsService.clubJoinRulesFlag: true,
  'crews': true,
  'crewPolls': true,
  'communityRides': true,
  'crewRides': true,
  'communityChat': true,
  'friendChat': true,
  'friends': true,
};

final Map<String, bool> _layoutOff = {..._on, FeatureFlagsService.homeStoriesV3Flag: false};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  AppLayout? layout = AppLayout.bold,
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
  if (layout != null) await AppLayoutStore.shared.set(layout);
  final api = FakeClubApi(extra: _answers());
  final ff = FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ...flags}, 'updatedAt': 1}, persist: false);
  FeatureFlagsService.instance = ff;
  final rc = RoadCredService(api, featureOn: ff.isOn);
  final jr = ClubJoinRulesService(api, featureOn: ff.isOn);
  final crews = CrewsService(api, autoStart: false);
  final friends = FriendsService(api, autoStart: false);
  final chat = ChatService(api, autoStart: false);
  addTearDown(rc.dispose);
  addTearDown(jr.dispose);
  addTearDown(crews.dispose);
  addTearDown(friends.dispose);
  addTearDown(chat.dispose);
  await rc.refresh();
  await crews.refresh();
  await friends.refreshFriends();
  await chat.refresh();
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<ApiClient>.value(value: api),
      ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
      ChangeNotifierProvider<RoadCredService>.value(value: rc),
      ChangeNotifierProvider<ClubJoinRulesService>.value(value: jr),
      ChangeNotifierProvider<CrewsService>.value(value: crews),
      ChangeNotifierProvider<FriendsService>.value(value: friends),
      ChangeNotifierProvider<ChatService>.value(value: chat),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: home,
    ),
  ));
  await _settle(tester);
}

/// Scrolls the screen's main list to the end, a step at a time, so every row is laid out.
Future<void> _scrollToEnd(WidgetTester tester) async {
  final lists = find.byType(Scrollable);
  if (lists.evaluate().isEmpty) return;
  ScrollableState? main;
  for (final e in lists.evaluate()) {
    final s = (e as StatefulElement).state as ScrollableState;
    if (s.position.axis == Axis.vertical) {
      main = s;
      break;
    }
  }
  if (main == null) return;
  final pos = main.position;
  for (var i = 0; i < 60 && pos.pixels < pos.maxScrollExtent; i++) {
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump();
  }
  await _settle(tester);
}

class _Screen {
  const _Screen(this.name, this.build, this.layoutKey);
  final String name;
  final Widget Function() build;
  final String Function(AppLayout l) layoutKey;
}

final List<_Screen> _screens = [
  _Screen('Community hub', () => const ComHubScreen(), (l) => 'com_hub_${l.name}'),
  _Screen('Club page', () => const ClubPageScreen(crewId: kClub), (l) => 'club_open_chat'),
  _Screen('Chat list', () => const ChatListScreen(), (l) => 'chat_list_${l.name}'),
  _Screen('Conversation (crew)', () => const ChatThreadScreen(chatId: kCrewChat, title: 'Deccan Riders Club'), (l) => 'chat_bar_${l.name}'),
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLayoutStore.shared.resetForTest();
  });
  tearDown(() {
    AppTheme.use(AppPalette.dark);
    FeatureFlagsService.instance = null;
    AppLayoutStore.shared.resetForTest();
  });

  group('Bold and Calm render at 360 dp without overflow', () {
    for (final s in _screens) {
      for (final layout in AppLayout.values) {
        for (final (label, dark, scale) in [('light', false, 1.0), ('dark', true, 1.0), ('light x1.3', false, 1.3), ('dark x1.3', true, 1.3), ('light x2.0', false, 2.0), ('dark x2.0', true, 2.0)]) {
          testWidgets('${s.name} · ${layout.label} · $label', (tester) async {
            await _pump(tester, s.build(), layout: layout, dark: dark, scale: scale);
            expect(tester.takeException(), isNull, reason: '${s.name} ${layout.name} $label');
            expect(find.byKey(Key(s.layoutKey(layout))), findsWidgets);
            await _scrollToEnd(tester);
            expect(tester.takeException(), isNull, reason: '${s.name} ${layout.name} $label (scrolled)');
          });
        }
      }
    }
  });

  group('Community hub', () {
    testWidgets('Bold: gradient hero with counts, requests and the stamps card on its edge', (tester) async {
      await _pump(tester, const ComHubScreen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('com_hub_hero')), findsOneWidget);
      expect(find.byKey(const Key('cc_hero_gradient')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_stamps_card')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_stamps')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_requests')), findsOneWidget);
      expect(find.text('crews and clubs'), findsOneWidget);
      expect(find.text('riding friends'), findsOneWidget);
      expect(find.byKey(const Key('com_hub_customise')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_search')), findsOneWidget);
      // Same safety / fair-play wording ("Never speed." kept as is).
      expect(find.textContaining('Never speed.'), findsWidgets);
    });

    testWidgets('Calm: band labels, no hero', (tester) async {
      await _pump(tester, const ComHubScreen(), layout: AppLayout.calm, size: const Size(360, 2400));
      expect(find.byKey(const Key('com_hub_hero')), findsNothing);
      expect(find.text('YOUR STAMPS'), findsOneWidget);
      expect(find.text('INVITES'), findsOneWidget);
      expect(find.text('FRIENDS'), findsOneWidget);
      expect(find.text('RIDE BETTER TOGETHER'), findsOneWidget);
    });

    testWidgets('flag off: today\'s hub (no hero, no bands)', (tester) async {
      await _pump(tester, const ComHubScreen(), flags: _layoutOff, size: const Size(360, 2400));
      expect(find.byKey(const Key('com_hub_hero')), findsNothing);
      expect(find.byKey(const Key('com_hub_bold')), findsNothing);
      expect(find.byKey(const Key('com_hub_calm')), findsNothing);
      expect(find.text('YOUR STAMPS'), findsNothing);
      expect(find.byKey(const Key('com_hub_stamps')), findsOneWidget);
    });

    testWidgets('layout switch: Bold to Calm and back, live', (tester) async {
      await _pump(tester, const ComHubScreen());
      expect(find.byKey(const Key('com_hub_bold')), findsOneWidget);
      await AppLayoutStore.shared.set(AppLayout.calm);
      await tester.pump();
      expect(find.byKey(const Key('com_hub_calm')), findsOneWidget);
      expect(find.byKey(const Key('com_hub_bold')), findsNothing);
      await AppLayoutStore.shared.set(AppLayout.bold);
      await tester.pump();
      expect(find.byKey(const Key('com_hub_bold')), findsOneWidget);
    });

    for (final flags in [_on, _layoutOff]) {
      testWidgets('friends row: short display name, never the username (${flags == _on ? 'Bold' : 'switch off'})', (tester) async {
        await _pump(tester, const ComHubScreen(), flags: flags, size: const Size(360, 2400));
        expect(find.descendant(of: find.byKey(const Key('com_hub_friends')), matching: find.text('Kiran')), findsOneWidget);
        expect(find.text('kiran.sharma99'), findsNothing);
        expect(find.text('ghost.rider7'), findsNothing);
        expect(find.descendant(of: find.byKey(const Key('com_hub_friends')), matching: find.text('Rider')), findsOneWidget);
      });
    }

    testWidgets('TalkBack: the hero counts read as one line; search and Make it yours are labelled', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const ComHubScreen(), size: const Size(360, 2400));
      expect(find.bySemanticsLabel(RegExp(r'^\d+ crews and clubs, 2 riding friends$')), findsOneWidget);
      expect(find.bySemanticsLabel('Search communities'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Make it yours')), findsOneWidget);
      handle.dispose();
    });
  });

  group('Club page', () {
    testWidgets('Bold: tall cover, 2x2 numbers and the wide club chat button', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub), size: const Size(360, 2400));
      expect(find.byKey(const Key('club_stats')), findsOneWidget);
      expect(find.byKey(const Key('club_open_chat')), findsOneWidget);
      expect(find.text('Open the club chat'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('club_cover_band'))).height, 196);
    });

    testWidgets('Calm: short tinted cover, one stats line', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub), layout: AppLayout.calm, size: const Size(360, 2400));
      expect(tester.getSize(find.byKey(const Key('club_cover_band'))).height, 112);
      expect(find.text('Open the club chat'), findsOneWidget);
    });

    testWidgets('flag off: today\'s page (round chat button, 140 dp cover)', (tester) async {
      await _pump(tester, const ClubPageScreen(crewId: kClub), flags: _layoutOff, size: const Size(360, 2400));
      expect(tester.getSize(find.byKey(const Key('club_cover_band'))).height, 140);
      expect(find.text('Open the club chat'), findsNothing);
      expect(find.byKey(const Key('club_open_chat')), findsOneWidget);
    });
  });

  group('Chat list', () {
    testWidgets('Bold: Radio check hero with the unread total; DM row shows the display name', (tester) async {
      await _pump(tester, const ChatListScreen(), size: const Size(360, 2400));
      expect(find.byKey(const Key('chat_hero')), findsOneWidget);
      expect(find.text('RADIO CHECK'), findsOneWidget);
      expect(find.textContaining('5 unread'), findsOneWidget);
      expect(find.byKey(const Key('chat_new')), findsOneWidget);
      expect(find.byKey(const Key('chat_row_$kDm')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('chat_row_$kDm')), matching: find.text('Kiran')), findsOneWidget);
      expect(find.text('kiran.sharma99'), findsNothing);
    });

    testWidgets('Calm: band labels', (tester) async {
      await _pump(tester, const ChatListScreen(), layout: AppLayout.calm, size: const Size(360, 2400));
      expect(find.byKey(const Key('chat_hero')), findsNothing);
      expect(find.text('CHATS'), findsOneWidget);
    });

    testWidgets('flag off: today\'s list, DM row still shows the display name', (tester) async {
      await _pump(tester, const ChatListScreen(), flags: _layoutOff, size: const Size(360, 2400));
      expect(find.byKey(const Key('chat_hero')), findsNothing);
      expect(find.byKey(const Key('chat_list_bold')), findsNothing);
      expect(find.text('Messages'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('chat_row_$kDm')), matching: find.text('Kiran')), findsOneWidget);
      expect(find.text('kiran.sharma99'), findsNothing);
    });

    for (final flags in [_on, _layoutOff]) {
      testWidgets('New message picker: display names, never usernames (${flags == _on ? 'Bold' : 'switch off'})', (tester) async {
        await _pump(tester, const ChatListScreen(), flags: flags, size: const Size(360, 1600));
        await tester.tap(find.byKey(const Key('chat_new')));
        await _settle(tester);
        expect(find.descendant(of: find.byKey(const Key('chat_pick_kiran.sharma99')), matching: find.text('Kiran')), findsOneWidget);
        expect(find.descendant(of: find.byKey(const Key('chat_pick_ghost.rider7')), matching: find.text('Rider')), findsOneWidget);
        expect(find.text('kiran.sharma99'), findsNothing);
        expect(find.text('ghost.rider7'), findsNothing);
      });
    }

    testWidgets('TalkBack: rows read "title. N unread. preview"; New message is labelled', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const ChatListScreen(), size: const Size(360, 2400));
      expect(find.bySemanticsLabel('Kiran. 2 unread. You: See you at the fuel stop'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Deccan Riders Club\. 3 unread\.')), findsOneWidget);
      expect(find.bySemanticsLabel('New message'), findsOneWidget);
      handle.dispose();
    });
  });

  group('Conversation', () {
    for (final (name, layout, flags) in [('Bold', AppLayout.bold, _on), ('Calm', AppLayout.calm, _on), ('switch off', null, _layoutOff)]) {
      testWidgets('sender lines are short display names, never usernames ($name)', (tester) async {
        await _pump(tester, const ChatThreadScreen(chatId: kCrewChat, title: 'Deccan Riders Club'), layout: layout, flags: flags, size: const Size(360, 1600));
        expect(find.byKey(const Key('chat_sender_m1')), findsOneWidget);
        expect(tester.widget<Text>(find.byKey(const Key('chat_sender_m1'))).data, 'Arjun');
        expect(tester.widget<Text>(find.byKey(const Key('chat_sender_m2'))).data, 'QA R.');
        expect(tester.widget<Text>(find.byKey(const Key('chat_sender_m4'))).data, 'Former rider');
        expect(find.text('arjun_sweeps'), findsNothing);
        expect(find.text('kiran.sharma99'), findsNothing);
        expect(find.textContaining('Kumar'), findsNothing, reason: 'never a surname');
        // The composer is the same in every layout.
        expect(find.byKey(const Key('chat_input')), findsOneWidget);
        expect(find.byKey(const Key('chat_send')), findsOneWidget);
      });

      testWidgets('DM title is the display name, never the username ($name)', (tester) async {
        await _pump(tester, const ChatThreadScreen(chatId: kDm, title: ''), layout: layout, flags: flags, size: const Size(360, 1200));
        expect(find.text('Kiran'), findsWidgets);
        expect(find.text('kiran.sharma99'), findsNothing);
      });
    }

    testWidgets('Bold: gradient bar with "Crew chat · 12 riders"; Calm: plain bar with the same line', (tester) async {
      await _pump(tester, const ChatThreadScreen(chatId: kCrewChat, title: 'Deccan Riders Club'));
      expect(find.byKey(const Key('chat_bar_gradient')), findsOneWidget);
      expect(find.text('Crew chat · 12 riders'), findsOneWidget);
      await AppLayoutStore.shared.set(AppLayout.calm);
      await tester.pump();
      expect(find.byKey(const Key('chat_bar_gradient')), findsNothing);
      expect(find.byKey(const Key('chat_bar_calm')), findsOneWidget);
      expect(find.text('Crew chat · 12 riders'), findsOneWidget);
    });

    testWidgets('flag off: no sub line and no gradient bar', (tester) async {
      await _pump(tester, const ChatThreadScreen(chatId: kCrewChat, title: 'Deccan Riders Club'), flags: _layoutOff);
      expect(find.byKey(const Key('chat_bar_gradient')), findsNothing);
      expect(find.byKey(const Key('chat_bar_sub')), findsNothing);
    });

    testWidgets('TalkBack: the header reads the title and the sub line; Send is labelled', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const ChatThreadScreen(chatId: kCrewChat, title: 'Deccan Riders Club'));
      expect(find.bySemanticsLabel('Deccan Riders Club. Crew chat · 12 riders'), findsOneWidget);
      expect(find.byTooltip('Send'), findsOneWidget);
      handle.dispose();
    });
  });

  group('pure', () {
    test('ChatNames: short name rule, never a username or surname', () {
      expect(ChatNames.person('Kiran Sharma'), 'Kiran');
      expect(ChatNames.person('QA Rookie'), 'QA R.');
      expect(ChatNames.person(''), 'A rider');
      expect(ChatNames.person('', fallback: 'Rider'), 'Rider');
      expect(ChatNames.person('Former rider'), 'Former rider');
      expect(ChatNames.dm(displayName: 'Anu Prakash'), 'Anu');
      expect(ChatNames.dm(subtitle: 'Bala'), 'Bala');
      expect(ChatNames.dm(), 'Rider');
      const dm = ChatSummary(chatId: 'x', kind: 'dm', title: 'anu.p', subtitle: 'Anu');
      expect(dm.label, 'Anu');
      const crew = ChatSummary(chatId: 'y', kind: 'crew', title: 'Deccan Riders Club');
      expect(crew.label, 'Deccan Riders Club');
      final m = ChatMessage.fromJson({'messageId': 'a', 'text': 'hi', 'from': {'username': 'arjun_sweeps', 'displayName': ''}});
      expect(m.senderLabel, 'A rider');
      final meta = ChatMeta.fromJson({'chatId': 'c', 'kind': 'crew', 'memberCount': 12, 'displayName': ''});
      expect(meta.memberCount, 12);
    });
  });
}
