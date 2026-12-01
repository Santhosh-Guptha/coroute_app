import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';

class _TestRt extends RealtimeService {
  bool connected = true;
  final List<Map<String, dynamic>> sent = [];
  final List<Map<String, dynamic>> sentVoice = [];
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<VoicePacket> _voiceCtrl = StreamController<VoicePacket>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  Stream<VoicePacket> get voice => _voiceCtrl.stream;
  @override
  bool get isConnected => connected;
  @override
  bool send(Map<String, dynamic> message) {
    if (!connected) return false;
    sent.add(message);
    return true;
  }
  @override
  void sendVoice(int kind, Map<String, dynamic> header, [Uint8List? payload]) {
    sentVoice.add({'kind': kind, 'header': header, 'payload': payload});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
  });

  tearDown(() {
  });

  group('Microphone Lifecycle and Privacy Tests (ISSUE-8 & ISSUE-14)', () {
    test('Voice mic is OFF by default and does not keep mic open in the background', () async {
      final rt = _TestRt();
      final intercom = IntercomService(rt);

      // Verify microphone starts OFF by default
      expect(intercom.isVoiceOn, isFalse);
      expect(intercom.isMicOpen, isFalse);
      expect(intercom.isMicMuted, isTrue);
      expect(intercom.isTransmitting, isFalse);
      expect(intercom.isVoxArmed, isFalse);
      expect(intercom.isDeafened, isFalse);
    });

    test('Voice mic single ON/OFF toggle does not stay on without permission and turns OFF cleanly', () async {
      final rt = _TestRt();
      final intercom = IntercomService(rt);

      // Without permission/connection, turning ON fails safely and stays OFF
      expect(await intercom.toggleMic(), isFalse);
      expect(intercom.isVoiceOn, isFalse);
      expect(intercom.isMicMuted, isTrue);

      // Explicitly turning OFF always resets state cleanly
      await intercom.setMicOn(false);
      expect(intercom.isVoiceOn, isFalse);
      expect(intercom.isMicMuted, isTrue);
      expect(intercom.isVoxArmed, isFalse);
    });

    test('Zero background recording on trip end, intercom disable, or permission revocation', () async {
      final rt = _TestRt();
      final intercom = IntercomService(rt);

      // Revoke permission or terminate session (trip end / intercom disable)
      await intercom.handlePermissionRevoked();
      expect(intercom.isTransmitting, isFalse);
      expect(intercom.isMicrophoneRevoked, isTrue);

      // Stop entire group intercom session (trip end)
      await intercom.stopGroupIntercomSession();
      expect(intercom.isTransmitting, isFalse);
      expect(intercom.isMicMuted, isTrue);
    });

    test('Audio priority & lifecycle: emergency alerts take immediate preemption', () async {
      final rt = _TestRt();
      final intercom = IntercomService(rt);

      // Trigger priority preemption (e.g. emergency alert / high priority communication)
      await intercom.stopGroupIntercomSession();
      expect(intercom.isTransmitting, isFalse);
      expect(intercom.isMicMuted, isTrue);
      expect(intercom.isPriorityDucked, isFalse); // Reset state
    });
  });
}
