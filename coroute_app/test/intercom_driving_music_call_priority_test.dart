import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/l10n/l10n.dart';
import 'package:coroute_app/data/services/audio_priority_manager.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/phone_call_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/ride_mic_hub.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/voice_service.dart';
import 'package:coroute_app/domain/audio/dsp_core.dart';
import 'package:coroute_app/domain/audio/voice_cleanup.dart';

class _TestRt extends RealtimeService {
  final List<Map<String, dynamic>> sent = [];
  final StreamController<Map<String, dynamic>> _events = StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<VoicePacket> _voice = StreamController<VoicePacket>.broadcast();
  bool connected = true;
  String? gid = 'convoy_1';

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Stream<VoicePacket> get voice => _voice.stream;

  @override
  bool get isConnected => connected;

  @override
  String? get groupId => gid;

  @override
  RealtimeState get state => connected ? RealtimeState.connected : RealtimeState.disconnected;

  @override
  bool supports(String feature) => true;

  @override
  bool send(Map<String, dynamic> message) {
    if (!connected) return false;
    sent.add(message);
    return true;
  }

  void emitVoice(VoicePacket p) => _voice.add(p);

  @override
  void dispose() {
    _events.close();
    _voice.close();
    super.dispose();
  }
}

class _FakeHubRecorder implements AudioRecorder {
  bool granted = true;
  final List<RecordConfig> startedConfigs = [];
  StreamController<Uint8List>? _ctrl;
  List<InputDevice> devices = const [
    InputDevice(id: '1', label: 'Built-in Mic', type: InputDeviceType.builtIn),
    InputDevice(id: '2', label: 'Cardo Helmet Intercom', type: InputDeviceType.bluetoothSco),
  ];

  @override
  Future<bool> hasPermission({bool request = true}) async => granted;

  @override
  Future<List<InputDevice>> listInputDevices() async => devices;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    startedConfigs.add(config);
    await _ctrl?.close();
    _ctrl = StreamController<Uint8List>();
    return _ctrl!.stream;
  }

  @override
  Future<bool> isRecording() async => _ctrl != null && !_ctrl!.isClosed;

  @override
  Future<String?> stop() async {
    await _ctrl?.close();
    _ctrl = null;
    return null;
  }

  @override
  Future<void> dispose() async {
    await stop();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVoiceEngine implements VoiceEngine {
  final List<({String text, bool isEmergency, bool pauseOthers})> calls = [];

  @override
  Future<bool> init() async => true;

  @override
  Future<bool> speak(String text, {required bool interrupt, required String id, bool isEmergency = false, bool pauseOthers = false}) async {
    calls.add((text: text, isEmergency: isEmergency, pauseOthers: pauseOthers));
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> release() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    L10n.setLanguage(AppLanguage.en);
  });

  group('Driving & Bluetooth helmet SCO routing', () {
    test('Voice Mic ON routes through helmet Bluetooth SCO even when siren detection is ON and manages ownCommunicationMode', () async {
      final rt = _TestRt();
      final rec = _FakeHubRecorder();
      final ownCommCalls = <bool>[];
      var routeReleased = 0;

      final hub = RideMicHub(recorder: rec, observeLifecycle: false)
        ..rideActive = (() => true)
        ..detectionEnabled = (() => true)
        ..onOwnCommunicationMode = ((active) async => ownCommCalls.add(active))
        ..onReleaseAudioRoute = (() async => routeReleased++);
      hub.addAnalysisListener((_, _) {});
      await hub.refreshInputDevices();

      final ic = IntercomService(rt, recorder: rec)..micHub = hub;

      final on = await ic.setMicOn(true);
      expect(on, isTrue);
      // Initial detection-only capture used built-in mic; enabling Voice Mic switched cleanly to Bluetooth SCO headset.
      expect(rec.startedConfigs, hasLength(2));
      expect(rec.startedConfigs.first.device?.type, InputDeviceType.builtIn);
      expect(rec.startedConfigs.last.androidConfig.manageBluetooth, isTrue);
      expect(rec.startedConfigs.last.androidConfig.audioSource, AndroidAudioSource.voiceCommunication);
      expect(ownCommCalls, equals([true]));

      // Turn Voice Mic OFF: must release A2DP music route and clear ownCommunicationMode,
      // then fall back cleanly to built-in siren detection.
      await ic.setMicOn(false);
      await pumpEventQueue();
      expect(routeReleased, 1);
      expect(ownCommCalls, equals([true, false]));

      hub.dispose();
      ic.dispose();
      rt.dispose();
    });

    test('VoiceCleanup opens VOX on Bluetooth SCO / driving speech with externalVad while keeping wind closed', () {
      final cleanup = VoiceCleanup(
        handsFree: true,
        suppressNoise: true,
        agc: false,
        spectralSuppression: false,
        windSuppression: false,
      );

      // 1) Pure low-frequency wind rumble with low neural VAD must NOT open gate.
      final rng = math.Random(7);
      final windBlock = Float64List(320);
      for (var run = 0; run < 10; run++) {
        for (var i = 0; i < 320; i++) {
          final t = (run * 320 + i) / 16000.0;
          windBlock[i] = 0.25 * math.sin(2 * math.pi * 65.0 * t) + 0.05 * (rng.nextDouble() - 0.5);
        }
        cleanup.process(windBlock, externalVad: 0.12);
        expect(cleanup.gateOpen, isFalse);
      }

      // 2) Driving narrowband SCO speech (> 300 Hz harmonics + engine floor) with neural VAD opens gate cleanly.
      final scoSpeech = Float64List(320);
      for (var run = 0; run < 4; run++) {
        for (var i = 0; i < 320; i++) {
          final t = (run * 320 + i) / 16000.0;
          scoSpeech[i] = 0.14 * math.sin(2 * math.pi * 440.0 * t) +
              0.10 * math.sin(2 * math.pi * 880.0 * t) +
              0.04 * math.sin(2 * math.pi * 90.0 * t);
        }
        cleanup.process(scoSpeech, externalVad: 0.72);
      }
      expect(cleanup.gateOpen, isTrue);
    });
  });

  group('Music focus, safety TTS ducking, and emergency priority', () {
    test('AudioPriorityManager P1 safety speech ducks non-emergency intercom and restores on done/stop', () async {
      final rt = _TestRt();
      final settings = SettingsService();
      await settings.load();
      final engine = _FakeVoiceEngine();
      final phone = PhoneCallService(autoStart: false);
      final voice = VoiceService(settings, engine: engine)..attachPhoneCallService(phone);
      final ic = IntercomService(rt, settings: settings);
      voice.priorityManager.onSafetySpeechChanged = ic.setSafetyDucking;

      expect(ic.isSafetyDucked, isFalse);
      await voice.priorityManager.submit(
        text: 'Slow down, limit 80',
        priority: AudioPriority.p1SafetyConfirmation,
        dedupeKey: 'test_overspeed',
      );
      expect(ic.isSafetyDucked, isTrue);

      await voice.priorityManager.stop();
      expect(ic.isSafetyDucked, isFalse);

      voice.dispose();
      phone.dispose();
      ic.dispose();
      rt.dispose();
    });

    test('Intercom playback triggers focus callback for music ducking/pause and honors Emergency > Lead > Casual', () async {
      final rt = _TestRt();
      final focusEvents = <({bool active, bool emergency})>[];
      final ic = IntercomService(rt)
        ..onPlaybackFocusChanged = ({required active, required emergency}) => focusEvents.add((active: active, emergency: emergency));

      // 1) Casual speaker starts -> focus requested non-emergency.
      rt.emitVoice(VoicePacket(VoiceKind.start, {'streamId': 's1', 'from': 'r1', 'fromName': 'Rider 1', 'sampleRate': 16000}, Uint8List(0)));
      await pumpEventQueue();
      expect(focusEvents.last, (active: true, emergency: false));

      // 2) Emergency speaker starts -> preempts casual AND switches focus to emergency (pause music).
      rt.emitVoice(
        VoicePacket(
          VoiceKind.start,
          {'streamId': 's2', 'from': 'r2', 'fromName': 'Rider 2', 'emergency': true, 'sampleRate': 16000},
          Uint8List(0),
        ),
      );
      await pumpEventQueue();
      expect(ic.activeSpeakerName, 'Rider 2');
      expect(ic.activeSpeakerNotifier.value?.isEmergency, isTrue);
      expect(focusEvents.last, (active: true, emergency: true));

      // 3) Road Captain (non-emergency) must NOT preempt active emergency stream.
      rt.emitVoice(
        VoicePacket(
          VoiceKind.start,
          {'streamId': 's3', 'from': 'lead_1', 'fromName': 'Captain', 'role': 'LEAD', 'priority': true, 'sampleRate': 16000},
          Uint8List(0),
        ),
      );
      await pumpEventQueue();
      expect(ic.activeSpeakerName, 'Rider 2');

      // 4) Ending playback releases focus.
      rt.emitVoice(VoicePacket(VoiceKind.end, {'streamId': 's2', 'from': 'r2'}, Uint8List(0)));
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(focusEvents.last, (active: false, emergency: false));

      ic.dispose();
      rt.dispose();
    });
  });

  group('Phone call interruption & auto-resume', () {
    test('Phone call stops active Voice Mic, releases playback focus, and re-arms Voice Mic after call ends', () async {
      final rt = _TestRt();
      final rec = _FakeHubRecorder();
      final focusEvents = <({bool active, bool emergency})>[];
      final ic = IntercomService(rt, recorder: rec)
        ..onPlaybackFocusChanged = ({required active, required emergency}) => focusEvents.add((active: active, emergency: emergency));

      // Voice Mic turned ON and casual stream playing.
      expect(await ic.setMicOn(true), isTrue);
      expect(ic.isVoiceOn, isTrue);
      rt.emitVoice(VoicePacket(VoiceKind.start, {'streamId': 's1', 'from': 'r1', 'fromName': 'Rider 1', 'sampleRate': 16000}, Uint8List(0)));
      await pumpEventQueue();
      expect(focusEvents.last, (active: true, emergency: false));

      // Incoming/active phone call pauses Voice Mic and releases audio focus.
      ic.setPhoneCallActive(true);
      await pumpEventQueue();
      expect(ic.isVoiceOn, isFalse);
      expect(ic.isMicMuted, isTrue);
      expect(ic.isMicOpen, isFalse);
      expect(focusEvents.last, (active: false, emergency: false));

      // Call ends -> after 1.5 s grace timer Voice Mic automatically re-arms via setMicOn(true).
      ic.setPhoneCallActive(false);
      expect(ic.isVoiceOn, isFalse, reason: 'should wait for Android audio mode teardown first');
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      expect(ic.isVoiceOn, isTrue);
      expect(ic.isMicOpen, isTrue);

      ic.dispose();
      rt.dispose();
    });

    test('RX Biquad highPass attenuates 50 Hz rumble while preserving 1 kHz voice band', () {
      final hpf = Biquad.highPass(16000.0, 100.0);
      var rumbleEnergy = 0.0;
      for (var i = 0; i < 640; i++) {
        final s = math.sin(2 * math.pi * 50.0 * i / 16000.0);
        final out = hpf.process(s);
        if (i >= 320) rumbleEnergy += out * out;
      }
      hpf.reset();
      var voiceEnergy = 0.0;
      for (var i = 0; i < 640; i++) {
        final s = math.sin(2 * math.pi * 1000.0 * i / 16000.0);
        final out = hpf.process(s);
        if (i >= 320) voiceEnergy += out * out;
      }
      expect(rumbleEnergy, lessThan(voiceEnergy * 0.08));
    });
  });
}
