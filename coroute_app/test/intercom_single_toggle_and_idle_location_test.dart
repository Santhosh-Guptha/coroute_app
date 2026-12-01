import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/siren_acoustic_detector.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_talk_button.dart';
import 'package:coroute_app/presentation/rider/widgets/minimal_hold_to_talk_bar.dart';
import 'package:coroute_app/presentation/widgets/intercom_dock.dart';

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

  @override
  void dispose() {
    _events.close();
    _voice.close();
    super.dispose();
  }
}

class _FakeRecorder implements AudioRecorder {
  bool granted = true;
  bool recording = false;
  int startCalls = 0;
  int stopCalls = 0;
  StreamController<Uint8List>? _ctrl;

  @override
  Future<bool> hasPermission({bool request = true}) async => granted;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    startCalls++;
    recording = true;
    await _ctrl?.close();
    _ctrl = StreamController<Uint8List>();
    return _ctrl!.stream;
  }

  @override
  Future<bool> isRecording() async => recording;

  @override
  Future<String?> stop() async {
    stopCalls++;
    recording = false;
    _ctrl?.close().ignore();
    _ctrl = null;
    return null;
  }

  @override
  Future<void> dispose() async {
    recording = false;
    await _ctrl?.close();
    _ctrl = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Voice Mic single ON/OFF & passive mic gating', () {
    test('defaults to OFF, opens hardware recorder only when toggled ON, and closes on OFF/detach', () async {
      final rt = _TestRt();
      final rec = _FakeRecorder();
      final ic = IntercomService(rt, recorder: rec);

      expect(ic.isVoiceOn, isFalse);
      expect(ic.isMicMuted, isTrue);
      expect(ic.isMicOpen, isFalse);
      expect(rec.startCalls, 0);

      // Single toggle ON opens the hardware recorder.
      final on = await ic.toggleMic();
      expect(on, isTrue);
      expect(ic.isVoiceOn, isTrue);
      expect(ic.isMicMuted, isFalse);
      expect(ic.isMicOpen, isTrue);
      expect(rec.startCalls, 1);
      expect(rt.sent.any((m) => m['type'] == 'MIC_STATE' && m['muted'] == false), isTrue);

      // Single toggle OFF stops and releases hardware recorder.
      final afterOff = await ic.toggleMic();
      expect(afterOff, isFalse);
      expect(ic.isVoiceOn, isFalse);
      expect(ic.isMicMuted, isTrue);
      expect(ic.isMicOpen, isFalse);
      expect(rec.stopCalls, 1);
      expect(rt.sent.any((m) => m['type'] == 'MIC_STATE' && m['muted'] == true), isTrue);

      // App detach must force mic OFF if it was left ON.
      await ic.setMicOn(true);
      expect(ic.isVoiceOn, isTrue);
      ic.didChangeAppLifecycleState(AppLifecycleState.detached);
      await pumpEventQueue();
      expect(ic.isVoiceOn, isFalse);
      expect(ic.isMicMuted, isTrue);

      ic.dispose();
      rt.dispose();
    });

    test('passive siren detection stays OFF whenever Voice Mic is OFF during a ride', () async {
      final rt = _TestRt();
      final rec = _FakeRecorder();
      final ic = IntercomService(rt, recorder: rec);
      final detector = SirenAcousticDetector(intercomService: ic)
        ..sirenSettingOn = (() => ic.isVoiceOn)
        ..setRideActive(true);
      ic.addListener(detector.settingsChanged);

      expect(detector.detectionWanted, isFalse, reason: 'mic must stay off whole ride until Voice Mic is turned on');

      await ic.setMicOn(true);
      expect(detector.detectionWanted, isTrue);

      await ic.setMicOn(false);
      expect(detector.detectionWanted, isFalse);

      ic.removeListener(detector.settingsChanged);
      detector.dispose();
      ic.dispose();
      rt.dispose();
    });
  });

  group('Single ON/OFF talk UI widgets', () {
    final me = RiderModel(
      userId: 'u1',
      name: 'Alex',
      lat: 12.9,
      lng: 77.5,
      lastSeenEpochMs: 1000,
    );
    final convoy = ConvoyModel(
      groupId: 'convoy_1',
      name: 'Morning Ride',
      joinCode: 'MR1234',
      createdByUserId: 'u1',
      createdByUserName: 'Alex',
      createdAtEpochMs: 1000,
      tripStatus: 'STARTED',
      riders: {'u1': me},
    );

    testWidgets('MinimalHoldToTalkBar toggles single Voice Mic ON/OFF on tap', (tester) async {
      final rt = _TestRt();
      final rec = _FakeRecorder();
      final ic = IntercomService(rt, recorder: rec);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: ChangeNotifierProvider<IntercomService?>.value(
              value: ic,
              child: MinimalHoldToTalkBar(convoy: convoy, me: me),
            ),
          ),
        ),
      );

      expect(find.text('VOICE MIC OFF - TAP TO TURN ON'), findsOneWidget);
      expect(find.text('HOLD TO TALK'), findsNothing);
      expect(find.text('HANDS-FREE'), findsNothing);

      await tester.tap(find.text('VOICE MIC OFF - TAP TO TURN ON'));
      await tester.pumpAndSettle();
      expect(ic.isVoiceOn, isTrue);
      expect(find.text('VOICE MIC ON - TAP TO TURN OFF'), findsOneWidget);

      await tester.tap(find.text('VOICE MIC ON - TAP TO TURN OFF'));
      await tester.pumpAndSettle();
      expect(ic.isVoiceOn, isFalse);
      expect(find.text('VOICE MIC OFF - TAP TO TURN ON'), findsOneWidget);

      ic.dispose();
      rt.dispose();
    });

    testWidgets('CockpitTalkButton & options sheet expose single Voice Mic ON/OFF control', (tester) async {
      final rt = _TestRt();
      final rec = _FakeRecorder();
      final ic = IntercomService(rt, recorder: rec);
      final settings = SettingsService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<IntercomService?>.value(value: ic),
            ChangeNotifierProvider<SettingsService?>.value(value: settings),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: CockpitTalkButton(convoy: convoy, me: me),
            ),
          ),
        ),
      );

      expect(find.text('Mic off'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cockpit_talk_mic')));
      await tester.pumpAndSettle();
      expect(ic.isVoiceOn, isTrue);
      expect(find.text('Mic on'), findsOneWidget);

      await tester.tap(find.byKey(const Key('cockpit_talk_options')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('talk_mic_toggle')), findsOneWidget);
      expect(find.text('Hold to talk'), findsNothing);
      expect(find.text('Hands-free'), findsNothing);

      await tester.tap(find.byKey(const Key('talk_mic_toggle')));
      await tester.pumpAndSettle();
      expect(ic.isVoiceOn, isFalse);

      ic.dispose();
      settings.dispose();
      rt.dispose();
    });

    testWidgets('IntercomOptions has single Voice mic toggle without mode selector', (tester) async {
      final rt = _TestRt();
      final ic = IntercomService(rt, recorder: _FakeRecorder());
      final settings = SettingsService();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<IntercomService>.value(value: ic),
              ChangeNotifierProvider<SettingsService>.value(value: settings),
            ],
            child: const Scaffold(body: IntercomOptions()),
          ),
        ),
      );

      expect(find.text('Voice mic'), findsOneWidget);
      expect(find.text('Hold to talk'), findsNothing);
      expect(find.text('Hands-free'), findsNothing);

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(ic.isVoiceOn, isTrue);

      ic.dispose();
      settings.dispose();
      rt.dispose();
    });
  });

  group('No location tracking without a joined live trip', () {
    test('ConvoyService refuses startRealGpsTracking when no live trip is joined', () async {
      final rt = _TestRt();
      final api = ApiClient();
      final trips = TripStorageService(api);
      final convoys = ConvoyService(api, rt, trips);
      final plans = TripPlansService(api, convoys, realtime: rt);

      expect(convoys.hasJoinedLiveTrip, isFalse);
      expect(await convoys.startRealGpsTracking('u1'), isFalse);

      // App pause/detach without an active joined trip completes cleanly with no error.
      plans.didChangeAppLifecycleState(AppLifecycleState.paused);
      plans.didChangeAppLifecycleState(AppLifecycleState.detached);
      await pumpEventQueue();

      plans.dispose();
      convoys.dispose();
      trips.dispose();
      rt.dispose();
    });
  });
}
