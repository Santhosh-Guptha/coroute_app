import 'dart:convert';
import 'dart:typed_data';

import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/voice/nearby_channel_service.dart';
import 'package:coroute_app/domain/voice/channels_policy.dart';
import 'package:coroute_app/domain/voice/voice_grammar.dart';
import 'package:coroute_app/domain/voice/voice_path_picker.dart';
import 'package:coroute_app/presentation/rider/widgets/channel_pills.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_talk_button.dart';
import 'package:coroute_app/presentation/rider/widgets/minimal_hold_to_talk_bar.dart';
import 'package:coroute_app/presentation/settings/voice_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Uint8List _encodeVoicePkt(int kind, Map<String, dynamic> header, [Uint8List? payload]) {
  final h = utf8.encode(jsonEncode(header));
  final out = Uint8List(3 + h.length + (payload?.length ?? 0));
  out[0] = kind;
  out[1] = (h.length >> 8) & 0xff;
  out[2] = h.length & 0xff;
  out.setRange(3, 3 + h.length, h);
  if (payload != null) out.setRange(3 + h.length, out.length, payload);
  return out;
}

void main() {
  tearDown(() {
    FeatureFlagsService.instance = null;
  });

  group('ChannelsPolicy & VoiceGrammar rules', () {
    test('duration caps, PTT-only, Data-only, stopped-only tap, and visibility matrix', () {
      expect(ChannelsPolicy.maxTxMsForChannel(TalkChannel.friends, rideMaxMs: 55000), 30000);
      expect(ChannelsPolicy.maxTxMsForChannel(TalkChannel.nearby, rideMaxMs: 55000), 20000);
      expect(ChannelsPolicy.maxTxMsForChannel(TalkChannel.ride, rideMaxMs: 55000), 55000);

      expect(ChannelsPolicy.supportsVox(TalkChannel.ride), isTrue);
      expect(ChannelsPolicy.supportsVox(TalkChannel.friends), isFalse);
      expect(ChannelsPolicy.supportsVox(TalkChannel.nearby), isFalse);

      expect(ChannelsPolicy.dataPathOnly(TalkChannel.ride), isFalse);
      expect(ChannelsPolicy.dataPathOnly(TalkChannel.friends), isTrue);
      expect(ChannelsPolicy.dataPathOnly(TalkChannel.nearby), isTrue);

      expect(ChannelsPolicy.canChangeByTap(speedKmh: 0), isTrue);
      expect(ChannelsPolicy.canChangeByTap(speedKmh: 5.0), isTrue);
      expect(ChannelsPolicy.canChangeByTap(speedKmh: 8.5), isFalse);
      expect(ChannelsPolicy.canOpenBlockReportSheet(speedKmh: 4.5), isTrue);
      expect(ChannelsPolicy.canOpenBlockReportSheet(speedKmh: 12.0), isFalse);

      expect(
        ChannelsPolicy.visibleChannels(
          inGroupRide: true,
          friendsFlagOn: false,
          friendsOptIn: true,
          nearbyFlagOn: false,
          nearbyOptIn: true,
        ),
        [TalkChannel.ride],
      );
      expect(
        ChannelsPolicy.visibleChannels(
          inGroupRide: true,
          friendsFlagOn: true,
          friendsOptIn: true,
          nearbyFlagOn: true,
          nearbyOptIn: true,
        ),
        [TalkChannel.ride, TalkChannel.friends, TalkChannel.nearby],
      );
    });

    test('priority arbitration: Emergency > Lead > Ride > Friends > Nearby; safety speech blocks Friends/Nearby', () {
      // Ride wins over active Friends/Nearby
      expect(
        ChannelsPolicy.shouldAcceptIncoming(
          incomingChannel: TalkChannel.ride,
          incomingEmergency: false,
          incomingLead: false,
          rideGroupActive: true,
          activeAudioPlaying: true,
          activeChannel: TalkChannel.friends,
          activeEmergency: false,
          activeLead: false,
          safetyOrTurnSpeaking: false,
        ),
        isTrue,
      );
      // Friends cannot interrupt active Ride chatter
      expect(
        ChannelsPolicy.shouldAcceptIncoming(
          incomingChannel: TalkChannel.friends,
          incomingEmergency: false,
          incomingLead: false,
          rideGroupActive: true,
          activeAudioPlaying: true,
          activeChannel: TalkChannel.ride,
          activeEmergency: false,
          activeLead: false,
          safetyOrTurnSpeaking: false,
        ),
        isFalse,
      );
      // Nearby cannot play while turn prompt / safety alert speaks
      expect(
        ChannelsPolicy.shouldAcceptIncoming(
          incomingChannel: TalkChannel.nearby,
          incomingEmergency: false,
          incomingLead: false,
          rideGroupActive: false,
          activeAudioPlaying: false,
          activeChannel: TalkChannel.ride,
          activeEmergency: false,
          activeLead: false,
          safetyOrTurnSpeaking: true,
        ),
        isFalse,
      );
    });

    test('receiver label helpers format Friends and Nearby with fixed bikeType allowlist and zero free text', () {
      expect(ChannelsPolicy.friendReceiverLine('Vikram Patel'), 'Vikram (friend)');
      expect(ChannelsPolicy.friendReceiverLine('Vikram Patel', bikeType: 'tourer'), 'Vikram · tourer (friend)');
      expect(ChannelsPolicy.friendReceiverLine('Vikram Patel', bikeType: 'Duke 390 custom'), 'Vikram (friend)');
      expect(
        const NearbySpeakerMeta(
          userId: 'u9',
          firstName: 'Ananya',
          distanceLabel: 'under 1 km',
          bikeType: 'adventure',
        ).displayLine,
        'Ananya · adventure · under 1 km',
      );
      expect(
        const NearbySpeakerMeta(
          userId: 'u9b',
          firstName: 'Ananya',
          distanceLabel: 'under 1 km',
          bikeType: 'Himalayan 450',
        ).displayLine,
        'Ananya · under 1 km',
      );
      expect(
        const NearbySpeakerMeta(userId: 'u10', firstName: 'Dev', distanceLabel: 'about 2 km', bikeType: 'ev').displayLine,
        'Dev · EV · about 2 km',
      );
    });

    test('VoiceGrammar parses Friends/Nearby channel commands cleanly', () {
      expect(VoiceGrammar.evaluate([const SpeechCandidate('talk to friends', 1.0)]).intent?.kind, VoiceIntentKind.talkToFriends);
      expect(VoiceGrammar.evaluate([const SpeechCandidate('talk to ride', 1.0)]).intent?.kind, VoiceIntentKind.talkToRide);
      expect(VoiceGrammar.evaluate([const SpeechCandidate('talk to nearby', 1.0)]).intent?.kind, VoiceIntentKind.talkToNearby);
      expect(VoiceGrammar.evaluate([const SpeechCandidate('friends on', 1.0)]).intent?.kind, VoiceIntentKind.friendsChannelOn);
    });

    test('MyProfile parses adultConfirmed, friendsChannelOn, nearbyDisabled defaults false', () {
      final pDefault = MyProfile.fromJson(const {'username': 'rider1'});
      expect(pDefault.adultConfirmed, isFalse);
      expect(pDefault.friendsChannelOn, isFalse);
      expect(pDefault.nearbyDisabled, isFalse);

      final pSet = MyProfile.fromJson(const {
        'username': 'rider1',
        'adultConfirmed': true,
        'friendsChannelOn': true,
        'nearbyDisabled': true,
      });
      expect(pSet.adultConfirmed, isTrue);
      expect(pSet.friendsChannelOn, isTrue);
      expect(pSet.nearbyDisabled, isTrue);
    });
  });

  group('RealtimeService, NearbyChannelService & IntercomService channels wiring', () {
    test('RealtimeService delivers solo FRIENDS/NEARBY voice packets without groupId and drops unflagged group audio',
        () async {
      final rt = RealtimeService();
      final packets = <VoicePacket>[];
      final sub = rt.voice.listen(packets.add);

      // No group joined (_groupId == null): regular group START is dropped
      rt.debugReceive(_encodeVoicePkt(VoiceKind.start, {'streamId': 's1', 'from': 'u2', 'fromName': 'Raj', 'channel': 'ALL'}));
      // Cross-ride FRIENDS & NEARBY START accepted even when solo
      rt.debugReceive(
        _encodeVoicePkt(VoiceKind.start, {'streamId': 's2', 'from': 'u3', 'fromName': 'Vikram', 'channel': 'FRIENDS'}),
      );
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {'streamId': 's3', 'from': 'u4', 'fromName': 'Kiran', 'channel': 'NEARBY', 'distanceLabel': 'under 1 km'},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(packets.length, 2);
      expect(packets[0].header['channel'], 'FRIENDS');
      expect(packets[1].header['channel'], 'NEARBY');

      await sub.cancel();
      rt.dispose();
    });

    test('IntercomService enforces stopped-only tap, voice anytime, PTT/Data-only, safety & Ride priority', () async {
      final rt = RealtimeService();
      final nc = NearbyChannelService(
        realtime: rt,
        featureOn: (_) => true,
      );
      final ic = IntercomService(rt, settings: SettingsService());
      ic.featureOn = (_) => true;
      ic.nearbyChannels = nc;

      // Enable Friends via profile sync event & Nearby via 18+ confirm + opt-in
      rt.debugReceive(jsonEncode({'type': 'FRIENDS_VOICE_PREFS_ACK', 'enabled': true}));
      rt.debugReceive(jsonEncode({'type': 'NEARBY_ADULT_CONFIRM_ACK', 'adultConfirmed': true}));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(nc.setNearbyEnabled(true), isNull);

      // Moving (> 5 km/h): tap channel switch MUST fail
      expect(ic.setTalkChannel(TalkChannel.friends, speedKmh: 22), isFalse);
      expect(ic.talkChannel, TalkChannel.ride);

      // Stopped (<= 5 km/h): tap succeeds; switches VOX off & chip stays Data
      ic.setMode(IntercomMode.vox);
      expect(ic.setTalkChannel(TalkChannel.friends, speedKmh: 0), isTrue);
      expect(ic.talkChannel, TalkChannel.friends);
      expect(ic.mode, IntercomMode.ptt);
      expect(ic.barChip.path, VoicePath.data);

      // Moving: voice command (`byVoice: true`) works anytime!
      expect(ic.setTalkChannel(TalkChannel.nearby, speedKmh: 45, byVoice: true), isTrue);
      expect(ic.talkChannel, TalkChannel.nearby);

      // Incoming Nearby speaker sets formatted label without coords & updates lastNearbySpeaker
      rt.joinRoom('g1');
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {
            'streamId': 'n1',
            'from': 'stranger1',
            'fromName': 'Rohan Sharma',
            'channel': 'NEARBY',
            'distanceLabel': 'under 1 km',
            'bikeType': 'sport',
            'sampleRate': 16000,
            'codec': 'pcm16',
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ic.activeSpeakerName, 'Rohan · sport · under 1 km');
      expect(nc.lastNearbySpeaker?.userId, 'stranger1');

      // Free-text bikeType on Nearby & Friends packets is stripped (none)
      rt.debugReceive(_encodeVoicePkt(VoiceKind.end, {'streamId': 'n1', 'from': 'stranger1', 'channel': 'NEARBY'}));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {
            'streamId': 'n2',
            'from': 'stranger3',
            'fromName': 'Kabir',
            'channel': 'NEARBY',
            'distanceLabel': 'about 2 km',
            'bikeType': 'Duke 390 call me',
            'sampleRate': 16000,
            'codec': 'pcm16',
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ic.activeSpeakerName, 'Kabir · about 2 km');

      rt.debugReceive(_encodeVoicePkt(VoiceKind.end, {'streamId': 'n2', 'from': 'stranger3', 'channel': 'NEARBY'}));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {
            'streamId': 'f0',
            'from': 'pal0',
            'fromName': 'Meera',
            'channel': 'FRIENDS',
            'bikeType': 'Custom Bike 99',
            'sampleRate': 16000,
            'codec': 'pcm16',
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ic.activeSpeakerName, 'Meera (friend)');

      // Outgoing NearbyChannelService strips free-text bikeType too
      final sent = <Map<String, dynamic>>[];
      rt.debugOnOpen = () {};
      rt.debugSink = (j) => sent.add(Map<String, dynamic>.from(jsonDecode(j) as Map));
      rt.connect('tok');
      rt.debugReceive(jsonEncode({'type': 'HELLO'}));
      await Future<void>.delayed(Duration.zero);
      nc.setNearbyEnabled(true, lat: 17.0, lng: 78.0, bikeType: 'Custom Bike 99');
      expect(sent.last['bikeType'], isNull);
      nc.setNearbyEnabled(true, lat: 17.0, lng: 78.0, bikeType: 'ev');
      expect(sent.last['bikeType'], 'EV');

      rt.debugReceive(_encodeVoicePkt(VoiceKind.end, {'streamId': 'f0', 'from': 'pal0', 'channel': 'FRIENDS'}));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Incoming Ride preempts active Nearby stream
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {
            'streamId': 'g1',
            'from': 'mate1',
            'fromName': 'Arjun',
            'channel': 'ALL',
            'sampleRate': 16000,
            'codec': 'pcm16',
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ic.activeSpeakerName, 'Arjun');
      expect(ic.activeRxChannel, TalkChannel.ride);

      // Incoming Friends CANNOT interrupt active Ride chatter
      rt.debugReceive(
        _encodeVoicePkt(
          VoiceKind.start,
          {
            'streamId': 'f1',
            'from': 'pal1',
            'fromName': 'Vikram',
            'channel': 'FRIENDS',
            'sampleRate': 16000,
            'codec': 'pcm16',
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ic.activeSpeakerName, 'Arjun');
      expect(ic.activeRxChannel, TalkChannel.ride);

      // Nearby quick card received -> formatted line
      rt.debugReceive(jsonEncode({
        'type': 'NEARBY_QUICK_CARD',
        'cardId': 'fuel_nearby',
        'from': 'stranger2',
        'firstName': 'Meera',
        'distanceLabel': 'about 2 km',
      }));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(nc.latestQuickCard?.displayLine, 'Meera · about 2 km · Fuel nearby?');

      // SOS / Alert evicts Nearby opt-in immediately and returns Intercom to Ride
      rt.debugReceive(jsonEncode({'type': 'ALERT', 'alert': {'alertId': 'a1', 'userId': 'u1'}}));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(nc.nearbyOptIn, isFalse);
      expect(ic.talkChannel, TalkChannel.ride);

      nc.dispose();
      ic.dispose();
      rt.dispose();
    });
  });

  group('Channels UI pills, quick cards & settings switches', () {
    testWidgets('Channel UI is completely hidden when admin switches are OFF, and shows 64px pills when ON',
        (tester) async {
      final rt = RealtimeService();
      final flags = FeatureFlagsService(ApiClient(), autoStart: false);
      flags.applyPayload(
        {
          'flags': {'intercom': true, 'threeWayVoice': false, 'friendsChannel': false, 'nearbyChannel': false},
          'updatedAt': 1000,
        },
        persist: false,
      );
      final settings = SettingsService();
      final nc = NearbyChannelService(realtime: rt, featureOn: flags.isOn);
      final ic = IntercomService(rt, settings: settings);
      ic.featureOn = flags.isOn;
      ic.nearbyChannels = nc;

      final me = RiderModel(userId: 'u1', name: 'Asha', speedKmh: 0, lat: 17.0, lng: 78.0, lastSeenEpochMs: 1000);
      final convoy = ConvoyModel(
        groupId: 'g1',
        name: 'Channel Ride',
        createdByUserId: 'u1',
        createdByUserName: 'Asha',
        createdAtEpochMs: 1000,
        joinCode: '123456',
        riders: {'u1': me},
      );

      Widget harness(RiderModel rider) => MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: MultiProvider(
                providers: [
                  ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                  ChangeNotifierProvider<SettingsService>.value(value: settings),
                  ChangeNotifierProvider<NearbyChannelService>.value(value: nc),
                  ChangeNotifierProvider<IntercomService>.value(value: ic),
                ],
                child: Column(
                  children: [
                    CockpitTalkButton(convoy: convoy, me: rider),
                    MinimalHoldToTalkBar(convoy: convoy, me: rider),
                    const Expanded(child: VoiceSettingsScreen()),
                  ],
                ),
              ),
            ),
          );

      // Switches OFF -> zero channel pills or Channel settings shown
      await tester.pumpWidget(harness(me));
      await tester.pump();
      expect(find.byType(ChannelPillsRow), findsNothing);
      expect(find.byKey(const Key('voice_settings_channels_card')), findsNothing);

      // Turn admin switches ON and opt into Friends + Nearby
      flags.applyPayload(
        {
          'flags': {'intercom': true, 'threeWayVoice': false, 'friendsChannel': true, 'nearbyChannel': true},
          'updatedAt': 2000,
        },
        persist: false,
      );
      rt.debugReceive(jsonEncode({'type': 'FRIENDS_VOICE_PREFS_ACK', 'enabled': true}));
      rt.debugReceive(jsonEncode({'type': 'NEARBY_ADULT_CONFIRM_ACK', 'adultConfirmed': true}));
      await tester.pump();
      nc.setNearbyEnabled(true);
      await tester.pump();

      expect(find.byType(ChannelPillsRow), findsWidgets);
      expect(find.text('Friends'), findsWidgets);
      expect(find.text('Nearby'), findsWidgets);

      // Tap Nearby when stopped -> switches and reveals quick cards
      await tester.tap(find.text('Nearby').first);
      await tester.pump();
      expect(ic.talkChannel, TalkChannel.nearby);
      expect(find.text('Need help?'), findsWidgets);
      expect(find.text('Fuel nearby?'), findsWidgets);
      expect(find.text('Road ahead OK?'), findsWidgets);
      expect(find.text('Thanks'), findsWidgets);

      // Tap Friends while moving (> 5 km/h) -> blocked, stays Nearby
      await tester.pumpWidget(harness(me.copyWith(speedKmh: 28)));
      await tester.pump();
      await tester.tap(find.text('Friends').first);
      await tester.pump();
      expect(ic.talkChannel, TalkChannel.nearby);

      // Scroll VoiceSettingsScreen to verify Friends & Nearby switches exist without overflow
      await tester.scrollUntilVisible(
        find.byKey(const Key('voice_settings_channels_card')),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('voice_settings_friends_channel_switch')), findsOneWidget);
      expect(find.byKey(const Key('voice_settings_nearby_channel_switch')), findsOneWidget);

      nc.dispose();
      ic.dispose();
      flags.dispose();
      rt.dispose();
    });
  });
}
