import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/ble_remote_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/ride_mic_hub.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/data/services/voice_command_service.dart';
import 'package:coroute_app/domain/voice/road_report_policy.dart';
import 'package:coroute_app/domain/voice/voice_grammar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRecognizerPort implements SpeechRecognizerPort {
  @override
  void Function(List<SpeechCandidate> candidates, bool isFinal)? onResult;
  @override
  void Function(double rmsDb)? onRmsChanged;
  @override
  void Function(String state, {String? reason})? onStateChanged;

  bool available = true;
  int startCount = 0;
  int stopCount = 0;
  String? lastLanguage;
  Duration? lastMaxDuration;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> startListening({required String language, Duration maxDuration = const Duration(seconds: 4)}) async {
    startCount++;
    lastLanguage = language;
    lastMaxDuration = maxDuration;
    return true;
  }

  @override
  Future<void> stopListening() async {
    stopCount++;
  }

  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('VoiceGrammar & VoiceCommandService rules 1-13 tests', () {
    test('rule 3: matches English, Hindi (Devanagari & Roman), and Telugu offline', () {
      expect(VoiceGrammar.match('regroup')?.kind, VoiceIntentKind.regroup);
      expect(VoiceGrammar.match('sab ruko')?.kind, VoiceIntentKind.regroup);
      expect(VoiceGrammar.match('अందరూ ఆగండి'), isNull); // malformed mixed script not guessed
      expect(VoiceGrammar.match('అందరూ ఆగండి')?.kind, VoiceIntentKind.regroup);

      expect(VoiceGrammar.match('speed breaker ahead')?.reportType, SpokenRoadReportType.speedBreaker);
      expect(VoiceGrammar.match('स्पीड ब्रेकर')?.reportType, SpokenRoadReportType.speedBreaker);
      expect(VoiceGrammar.match('స్పీడ్ బ్రేకర్')?.reportType, SpokenRoadReportType.speedBreaker);
      expect(VoiceGrammar.match('pothole ahead')?.reportType, SpokenRoadReportType.pothole);
      expect(VoiceGrammar.match('oil spill')?.reportType, SpokenRoadReportType.oil);
      expect(VoiceGrammar.match('road closed')?.reportType, SpokenRoadReportType.roadClosed);
      expect(VoiceGrammar.match('broken down vehicle')?.reportType, SpokenRoadReportType.brokenVehicle);
    });

    test('rule 4: never guesses on low confidence or close conflicting intents', () {
      final low = VoiceGrammar.evaluate([const SpeechCandidate('regroup', 0.35)]);
      expect(low.status, VoiceParseStatus.lowConfidence);
      expect(low.intent, isNull);

      final ambiguous = VoiceGrammar.evaluate([
        const SpeechCandidate('regroup', 0.80),
        const SpeechCandidate('volume up', 0.76),
      ]);
      expect(ambiguous.status, VoiceParseStatus.ambiguous);
      expect(ambiguous.intent, isNull);
    });

    test('rule 5: every safe action returns concise two-word reply', () {
      expect(VoiceGrammar.match('volume up')?.twoWordReply, 'Volume up');
      expect(VoiceGrammar.match('pothole ahead')?.twoWordReply, 'Pothole marked');
      expect(VoiceGrammar.match('regroup')?.twoWordReply, 'Regroup sent');
      expect(VoiceGrammar.match('open in google maps')?.twoWordReply, 'Maps opened');
      expect(VoiceGrammar.match('mute reports')?.twoWordReply, 'Reports muted');
    });

    test('rule 7 & 10: stopped-only intents flagged; speed alert clamped 20..150 steps of 5', () {
      expect(VoiceGrammar.match('turn off crash detection')?.risk, VoiceRiskClass.stoppedOnly);
      expect(VoiceGrammar.match('switch off sos')?.risk, VoiceRiskClass.stoppedOnly);
      expect(VoiceGrammar.match('remove emergency contact')?.risk, VoiceRiskClass.stoppedOnly);
      expect(VoiceGrammar.match('stop sharing location')?.risk, VoiceRiskClass.stoppedOnly);
      expect(VoiceGrammar.match('delete trip')?.risk, VoiceRiskClass.stoppedOnly);
      expect(VoiceGrammar.match('turn off speed alert')?.risk, VoiceRiskClass.stoppedOnly);

      expect(VoiceGrammar.match('speed alert 80')?.numberValue, 80);
      expect(VoiceGrammar.match('speed alert 10')?.numberValue, 20);
      expect(VoiceGrammar.match('speed alert 220')?.numberValue, 150);
      expect(VoiceGrammar.match('speed alert 83')?.numberValue, 85);
    });

    test('rule 8: "help me" / "emergency" NEVER starts SOS; "help help help" & "CoRoute SOS" enter countdown', () {
      for (final bad in ['help me', 'need help', 'emergency', 'mayday', 'send help', 'distress']) {
        expect(VoiceGrammar.match(bad), isNull, reason: '"$bad" must never match SOS');
      }
      expect(VoiceGrammar.match('help help help')?.kind, VoiceIntentKind.voiceSos);
      expect(VoiceGrammar.match('CoRoute SOS')?.kind, VoiceIntentKind.voiceSos);
    });

    test('rule 1, 2, 6, 7, 8, 9, 11, 13 full service flows', () async {
      final flags = <String, bool>{
        'voiceCommands': false,
        'wakePhrase': false,
        'spokenReports': true,
        'voiceNotes': true,
        'personalAssistant': true,
      };
      final client = MockClient((_) async => http.Response('{}', 200));
      final api = ApiClient(httpClient: client);
      final convoy = ConvoyService(api, RealtimeService(), TripStorageService(api));
      convoy.setMyUserIdForTesting('u1');
      convoy.setActiveConvoyForTesting(ConvoyModel(
        groupId: 'g1',
        name: 'Test Ride',
        joinCode: 'VC1',
        createdByUserId: 'u1',
        createdByUserName: 'Ravi',
        createdAtEpochMs: 1000,
        tripStatus: 'STARTED',
        riders: {
          'u1': RiderModel(userId: 'u1', name: 'Ravi', lat: 17.2, lng: 78.0, speedKmh: 45, lastSeenEpochMs: 1000),
        },
      ));
      final settings = SettingsService();
      final recog = _FakeRecognizerPort();
      final dialed = <String>[];
      var moving = true;
      var safetyOpen = false;
      final micHub = RideMicHub(observeLifecycle: false);
      final safety = SafetyService(convoy, settings, AuthService(api));

      final vc = VoiceCommandService(
        convoyService: convoy,
        safetyService: safety,
        settingsService: settings,
        micHub: micHub,
        recognizer: recog,
        featureOn: (id) => flags[id] ?? false,
        movingProvider: () => moving,
        safetyOpenProvider: () => safetyOpen,
        contactsProvider: () => const [
          VoiceCallableContact(name: 'Amma', phone: '+919000000001', isEmergency: true),
          VoiceCallableContact(name: 'Kiran', phone: '+919000000002', isFavourite: true),
          VoiceCallableContact(name: 'Stranger', phone: '+919000000099'),
        ],
        phoneDialer: (p) async {
          dialed.add(p);
          return true;
        },
      );

      // Rule 13: OFF means no listening
      expect(await vc.startListening(), isFalse);
      expect(recog.startCount, 0);

      // Enable voiceCommands; wakePhrase still OFF
      flags['voiceCommands'] = true;
      expect(await vc.startListening(fromWakePhrase: true), isFalse);
      expect(await vc.startListening(), isTrue);
      expect(recog.lastMaxDuration, const Duration(seconds: 4));

      // Rule 4: say again once on unclear, then give up
      await vc.processCandidates([const SpeechCandidate('regroup', 0.30)]);
      expect(vc.phase, VoiceCommandPhase.sayAgain);
      await vc.processCandidates([const SpeechCandidate('blah blah', 0.90)]);
      expect(vc.phase, VoiceCommandPhase.idle);

      // Rule 7: stopped-only refused while moving (does nothing)
      await vc.processTranscript('turn off crash detection');
      expect(vc.doneTitle, 'When stopped');
      expect(vc.phase, VoiceCommandPhase.done);

      // Rule 10: speed alert bounds
      await vc.processTranscript('speed alert 999');
      expect(settings.speedLimitWarningKmh, 150);

      // Rule 11: calls only to emergency/favourite contacts
      await vc.processTranscript('call Stranger');
      expect(dialed, isEmpty);
      await vc.processTranscript('call Amma');
      expect(dialed, ['+919000000001']);

      // Rule 6: risky endRide waits for spoken "yes"
      await vc.processTranscript('end ride');
      expect(vc.phase, VoiceCommandPhase.confirm);
      await vc.processTranscript('nevermind');
      expect(vc.phase, VoiceCommandPhase.idle);
      await vc.processTranscript('end ride');
      expect(vc.phase, VoiceCommandPhase.confirm);
      await vc.processTranscript('yes');
      expect(vc.phase, VoiceCommandPhase.done);

      // Rule 8: "help me" does nothing; "help help help" enters countdown -> "cancel" stops it -> "send now" raises MANUAL SOS
      await vc.processTranscript('help me');
      expect(vc.phase, isNot(VoiceCommandPhase.sosCountdown));
      await vc.processTranscript('help help help');
      expect(vc.phase, VoiceCommandPhase.sosCountdown);
      await vc.processTranscript('cancel');
      expect(convoy.pendingSos, isNull);

      await vc.processTranscript('help help help');
      vc.sendVoiceSosNow();
      expect(convoy.pendingSos, isNotNull);
      expect(convoy.pendingSos!.type, 'MANUAL');
      expect(convoy.pendingSos!.source, EmergencySource.manual);

      // Rule 9: safety interrupts active listening/confirm
      await vc.startListening();
      expect(vc.phase, VoiceCommandPhase.listening);
      safetyOpen = true;
      vc.interruptForSafety();
      expect(vc.phase, VoiceCommandPhase.idle);

      // Rule 2: BleRemoteService Calm Alerts keep priority over voiceCommandTrigger
      var calmOkClicks = 0;
      var voiceTriggers = 0;
      final remote = BleRemoteService(autoAttachKeyboard: false)
        ..calmBinding = CalmRemoteBinding(
          isAskOpen: () => true,
          onAskOk: () => calmOkClicks++,
          onAskHelp: () {},
          isVetoOpen: () => false,
          onVetoKeep: () {},
          isCountdownOpen: () => false,
          onCountdownOk: () {},
        )
        ..voiceCommandTrigger = () async {
          voiceTriggers++;
          return true;
        };
      remote.handleKeyEvent(const KeyDownEvent(
        logicalKey: LogicalKeyboardKey.headsetHook,
        physicalKey: PhysicalKeyboardKey.mediaPlayPause,
        timeStamp: Duration.zero,
      ));
      remote.handleKeyEvent(const KeyUpEvent(
        logicalKey: LogicalKeyboardKey.headsetHook,
        physicalKey: PhysicalKeyboardKey.mediaPlayPause,
        timeStamp: Duration(milliseconds: 50),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(calmOkClicks, 1);
      expect(voiceTriggers, 0);

      remote.dispose();
      vc.dispose();
      safety.dispose();
      micHub.dispose();
      convoy.dispose();
    });
  });
}
