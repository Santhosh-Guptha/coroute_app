// v3.62 QA (emulator, 4 Dec 2026): with the microphone refused ("Don't allow" twice), every app resume asked again;
// the dialog closing resumed the app, which asked again: 900 requests in 15 minutes and a 429 storm. Resume checks
// only; a talk tap asks once; after a refusal the app does not ask again. Resume refreshes are throttled.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/permission_revocation_safety_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/domain/net/resume_throttle.dart';

class _Rt extends RealtimeService {
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _voice = StreamController<VoicePacket>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => _events.stream;
  @override
  Stream<VoicePacket> get voice => _voice.stream;
  @override
  bool get isConnected => true;
  @override
  String? get groupId => 'convoy_1';
  @override
  RealtimeState get state => RealtimeState.connected;
  @override
  bool supports(String feature) => true;
  @override
  bool send(Map<String, dynamic> message) => true;
  @override
  void dispose() {
    _events.close();
    _voice.close();
    super.dispose();
  }
}

class _NoRoomRt extends _Rt {
  final List<String> sentTypes = [];
  @override
  String? get groupId => null;
  @override
  bool send(Map<String, dynamic> message) {
    sentTypes.add(message['type']?.toString() ?? '');
    return true;
  }
}

class _DeniedRecorder implements AudioRecorder {
  final List<bool> asks = [];
  bool granted = false;
  @override
  Future<bool> hasPermission({bool request = true}) async {
    asks.add(request);
    return granted;
  }

  @override
  Future<bool> isRecording() async => false;
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('resume with the microphone refused only checks (never shows the system dialog)', () async {
    final rt = _Rt();
    final rec = _DeniedRecorder();
    final ic = IntercomService(rt, recorder: rec);
    for (var i = 0; i < 5; i++) {
      ic.didChangeAppLifecycleState(AppLifecycleState.inactive);
      ic.didChangeAppLifecycleState(AppLifecycleState.resumed);
    }
    await pumpEventQueue();
    expect(rec.asks, isNotEmpty);
    expect(rec.asks.every((r) => r == false), isTrue, reason: 'resume never requests');
    expect(ic.micNeedsSettings, isFalse);
    ic.dispose();
    rt.dispose();
  });

  test('a talk tap asks once; refused, later taps do not ask again and point to settings', () async {
    final rt = _Rt();
    final rec = _DeniedRecorder();
    final ic = IntercomService(rt, recorder: rec);
    expect(await ic.toggleMic(), isFalse);
    expect(rec.asks, [true]);
    expect(ic.micNeedsSettings, isTrue);
    rec.asks.clear();
    expect(await ic.toggleMic(), isFalse);
    expect(rec.asks.every((r) => r == false), isTrue);
    // Turned on in the phone settings: the next check clears the note.
    rec.granted = true;
    await ic.verifyPermission();
    expect(ic.micNeedsSettings, isFalse);
    ic.dispose();
    rt.dispose();
  });

  // v3.62 QA5 (item 4): mic never granted: the tap gave no dialog and no note ("Voice mic is not available right now").
  test('a never-granted microphone is not "revoked" on the first ride check (other permissions keep the safe default)', () async {
    final rt = _Rt();
    final rec = _DeniedRecorder();
    final ic = IntercomService(rt, recorder: rec);
    final perms = PermissionRevocationSafetyService(
      intercomService: ic,
      permissionChecker: (p) async => p != TripPermission.microphone,
      locationServiceChecker: () async => true,
      checkInterval: Duration.zero,
    );
    await perms.recheckPermissions();
    expect(ic.isMicrophoneRevoked, isFalse, reason: 'never granted is not revoked');
    // The talk tap now asks the phone (the system dialog), and a refusal points to settings.
    expect(await ic.toggleMic(), isFalse);
    expect(rec.asks.where((r) => r), [true]);
    expect(ic.micNeedsSettings, isTrue);
    perms.dispose();
    ic.dispose();
    rt.dispose();
  });

  test('a microphone marked revoked still asks on the talk tap', () async {
    final rt = _Rt();
    final rec = _DeniedRecorder();
    final ic = IntercomService(rt, recorder: rec);
    await ic.onMicrophoneRevoked();
    expect(ic.isMicrophoneRevoked, isTrue);
    expect(await ic.toggleMic(), isFalse);
    expect(rec.asks, [true], reason: 'the tap asks instead of returning silently');
    expect(ic.micNeedsSettings, isTrue);
    ic.dispose();
    rt.dispose();
  });

  test('MIC_STATE is not sent without a ride room (gateway 409 "Join a convoy first")', () async {
    final rt = _NoRoomRt();
    final ic = IntercomService(rt, recorder: _DeniedRecorder());
    ic.setMicMuted(true);
    await ic.setMicOn(false);
    expect(rt.sentTypes.contains('MIC_STATE'), isFalse);
    ic.dispose();
    rt.dispose();
  });

  test('ResumeThrottle: one resume refresh per 30 s', () {
    var now = 1000000;
    final g = ResumeThrottle(clock: () => now);
    expect(g.allow(), isTrue);
    for (var i = 0; i < 20; i++) {
      now += 1000;
      expect(g.allow(), isFalse);
    }
    now += 11000;
    expect(g.allow(), isTrue);
  });
}
