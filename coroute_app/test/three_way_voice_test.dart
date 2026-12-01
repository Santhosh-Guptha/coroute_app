import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/voice/direct_voice_service.dart';
import 'package:coroute_app/data/services/voice/voice_link.dart';
import 'package:coroute_app/domain/mesh/mesh_frame.dart';
import 'package:coroute_app/domain/mesh/mesh_voice_gate.dart';
import 'package:coroute_app/domain/voice/voice_path_picker.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_talk_button.dart';
import 'package:coroute_app/presentation/rider/widgets/minimal_hold_to_talk_bar.dart';
import 'package:coroute_app/presentation/settings/voice_settings_screen.dart';
import 'package:coroute_app/presentation/widgets/intercom_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeDirectTransport implements DirectVoiceTransport {
  bool available = true;
  bool started = false;
  String? lastEndpointName;
  String? lastKeyPrefix;
  final List<Uint8List> sent = <Uint8List>[];
  final _ctrl = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> start({required String endpointName, required String keyPrefix}) async {
    started = true;
    lastEndpointName = endpointName;
    lastKeyPrefix = keyPrefix;
    return true;
  }

  @override
  Future<bool> send(Uint8List data, {List<String>? endpointIds}) async {
    sent.add(data);
    return true;
  }

  @override
  Future<void> stop() async {
    started = false;
  }

  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;

  void emit(Map<String, dynamic> event) => _ctrl.add(event);

  void dispose() => _ctrl.close();
}

class _FakeMeshGate implements MeshVoiceGate {
  bool ready = true;
  final List<(int, Map<String, dynamic>, Uint8List?)> sent = [];

  @override
  bool get canTalk => ready;

  @override
  String codecFor({required bool opusEncoder}) => opusEncoder ? 'opus1' : 'pcm16';

  @override
  int get opusBitrate => 12000;

  @override
  void send(int kind, Map<String, dynamic> header, Uint8List? payload) {
    sent.add((kind, header, payload));
  }
}

void main() {
  group('VoicePathPicker matrix, hysteresis & frame boundaries', () {
    test('admin switch OFF restores exact legacy path selection and emits zero transition tones', () {
      final picker = VoicePathPicker(initialPath: VoicePath.close);
      final d = picker.evaluate(
        const VoicePathInputs(
          threeWayEnabled: false,
          directVoiceEnabled: true,
          voiceDataMeterEnabled: true,
          directReady: true,
          reachableClosePeerIds: {'u2'},
          targetListenerIds: {'u2'},
          dataConnected: true,
          voiceSocketReady: true,
          meshReady: true,
        ),
        nowMs: 1000,
      );
      expect(d.primaryPath, VoicePath.data);
      expect(d.sendClose, isFalse);
      expect(d.sendData, isTrue);
      expect(d.tone, VoiceTransitionTone.none);
      expect(d.barChip.label, 'Data');
      expect(d.barChip.isAmber, isFalse);

      final off = picker.evaluate(
        const VoicePathInputs(
          threeWayEnabled: false,
          directVoiceEnabled: true,
          voiceDataMeterEnabled: true,
          directReady: true,
          reachableClosePeerIds: {'u2'},
          targetListenerIds: {'u2'},
          dataConnected: false,
          voiceSocketReady: false,
          meshReady: true,
        ),
        nowMs: 2000,
      );
      expect(off.primaryPath, VoicePath.mesh);
      expect(off.sendMesh, isTrue);
      expect(off.barChip.label, 'Msgs');
      expect(off.barChip.isAmber, isTrue);
      expect(off.tone, VoiceTransitionTone.none);
    });

    test('close path preferred when all target listeners are close, and split close+data when partial', () {
      final picker = VoicePathPicker(initialPath: VoicePath.close);
      final fullClose = picker.evaluate(
        const VoicePathInputs(
          threeWayEnabled: true,
          directVoiceEnabled: true,
          voiceDataMeterEnabled: true,
          directReady: true,
          reachableClosePeerIds: {'r2', 'r3'},
          targetListenerIds: {'r2', 'r3'},
          dataConnected: true,
          voiceSocketReady: true,
          meshReady: true,
        ),
        nowMs: 1000,
      );
      expect(fullClose.primaryPath, VoicePath.close);
      expect(fullClose.sendClose, isTrue);
      expect(fullClose.sendData, isFalse);
      expect(fullClose.closeTargetUserIds, ['r2', 'r3']);
      expect(fullClose.barChip.label, 'Close');
      expect(fullClose.barChip.isAmber, isFalse);

      // r4 is outside close range -> send close to r2,r3 and data skipping r2,r3
      final split = picker.evaluate(
        const VoicePathInputs(
          threeWayEnabled: true,
          directVoiceEnabled: true,
          voiceDataMeterEnabled: true,
          directReady: true,
          reachableClosePeerIds: {'r2', 'r3'},
          targetListenerIds: {'r2', 'r3', 'r4'},
          dataConnected: true,
          voiceSocketReady: true,
          meshReady: true,
        ),
        nowMs: 1500,
      );
      expect(split.primaryPath, VoicePath.close);
      expect(split.sendClose, isTrue);
      expect(split.sendData, isTrue);
      expect(split.closeTargetUserIds, ['r2', 'r3']);
      expect(split.dataSkipUserIds, ['r2', 'r3']);
    });

    test('2 s bad / 10 s good hysteresis and mid-talk frame-boundary deferral', () {
      final picker = VoicePathPicker(initialPath: VoicePath.close);
      const dataOnly = VoicePathInputs(
        threeWayEnabled: true,
        directVoiceEnabled: true,
        voiceDataMeterEnabled: false,
        directReady: false,
        reachableClosePeerIds: <String>{},
        targetListenerIds: {'r2'},
        dataConnected: true,
        voiceSocketReady: true,
        meshReady: true,
      );

      // Bad at t=1000 -> 1999ms later (2999): still Close.
      expect(picker.evaluate(dataOnly, nowMs: 1000).primaryPath, VoicePath.close);
      expect(picker.evaluate(dataOnly, nowMs: 2999).primaryPath, VoicePath.close);

      // Mid-talk at 3100ms (past 2s): deferred while not at frame boundary.
      final deferred = picker.evaluate(dataOnly, nowMs: 3100, transmitting: true, atFrameBoundary: false);
      expect(deferred.primaryPath, VoicePath.close);
      expect(deferred.deferredMidTalk, isTrue);

      // Frame boundary applies the downgrade cleanly with NO close <-> data tone!
      final switched = picker.evaluate(dataOnly, nowMs: 3120, transmitting: true, atFrameBoundary: true);
      expect(switched.primaryPath, VoicePath.data);
      expect(switched.tone, VoiceTransitionTone.none);

      // Recover close link at t=5000: stays on data for < 10 s (until 14999).
      const closeBack = VoicePathInputs(
        threeWayEnabled: true,
        directVoiceEnabled: true,
        voiceDataMeterEnabled: false,
        directReady: true,
        reachableClosePeerIds: {'r2'},
        targetListenerIds: {'r2'},
        dataConnected: true,
        voiceSocketReady: true,
        meshReady: true,
      );
      expect(picker.evaluate(closeBack, nowMs: 5000).primaryPath, VoicePath.data);
      expect(picker.evaluate(closeBack, nowMs: 14999).primaryPath, VoicePath.data);
      final upgraded = picker.evaluate(closeBack, nowMs: 15000);
      expect(upgraded.primaryPath, VoicePath.close);
      expect(upgraded.tone, VoiceTransitionTone.none);

      // Downgrade Data -> Mesh: 2 s bad triggers soft toMesh tone and Msgs amber chip.
      final meshPicker = VoicePathPicker(initialPath: VoicePath.data);
      const offline = VoicePathInputs(
        threeWayEnabled: true,
        directVoiceEnabled: true,
        voiceDataMeterEnabled: false,
        directReady: false,
        reachableClosePeerIds: <String>{},
        targetListenerIds: {'r2'},
        dataConnected: false,
        voiceSocketReady: false,
        meshReady: true,
      );
      expect(meshPicker.evaluate(offline, nowMs: 1000).primaryPath, VoicePath.data);
      final toMesh = meshPicker.evaluate(offline, nowMs: 3000);
      expect(toMesh.primaryPath, VoicePath.mesh);
      expect(toMesh.tone, VoiceTransitionTone.toMesh);
      expect(toMesh.barChip.label, 'Msgs');
      expect(toMesh.barChip.isAmber, isTrue);
      expect(toMesh.barChip.showClipTimer, isTrue);

      // Back from Mesh -> Data: waits 10 s good and emits soft toLive tone.
      expect(meshPicker.evaluate(dataOnly, nowMs: 4000).primaryPath, VoicePath.mesh);
      final backLive = meshPicker.evaluate(dataOnly, nowMs: 14000);
      expect(backLive.primaryPath, VoicePath.data);
      expect(backLive.tone, VoiceTransitionTone.toLive);
      expect(backLive.barChip.label, 'Data');
      expect(backLive.barChip.isAmber, isFalse);
    });

    test('weak-signal fallback activates clip burst after 5s > 40% loss and recovers after 10s < 15% loss', () {
      final picker = VoicePathPicker(initialPath: VoicePath.data);
      VoicePathInputs withLoss(double loss) => VoicePathInputs(
            threeWayEnabled: true,
            directVoiceEnabled: false,
            voiceDataMeterEnabled: true,
            directReady: false,
            reachableClosePeerIds: const <String>{},
            targetListenerIds: const {'r2'},
            dataConnected: true,
            voiceSocketReady: true,
            meshReady: true,
            packetLoss: loss,
            lowData: true,
          );

      final d0 = picker.evaluate(withLoss(0.45), nowMs: 1000);
      expect(d0.weakSignalClip, isFalse);
      expect(d0.voxZeroKeepAlive, isTrue);
      expect(d0.opusBitrate, 12000);

      expect(picker.evaluate(withLoss(0.45), nowMs: 5999).weakSignalClip, isFalse);
      final dClip = picker.evaluate(withLoss(0.45), nowMs: 6000);
      expect(dClip.weakSignalClip, isTrue);
      expect(dClip.barChip.label, 'Msgs');
      expect(dClip.barChip.isAmber, isTrue);
      expect(dClip.tone, VoiceTransitionTone.toMesh);

      expect(picker.evaluate(withLoss(0.10), nowMs: 7000).weakSignalClip, isTrue);
      expect(picker.evaluate(withLoss(0.10), nowMs: 16999).weakSignalClip, isTrue);
      final dRecover = picker.evaluate(withLoss(0.10), nowMs: 17000);
      expect(dRecover.weakSignalClip, isFalse);
      expect(dRecover.barChip.label, 'Data');
      expect(dRecover.tone, VoiceTransitionTone.toLive);
    });
  });

  group('TalkDeduplicator, VoiceDataCounter, and DirectVoiceCipher/Service', () {
    test('TalkDeduplicator drops secondary live path ONLY while playing, allows sequential burst & /voice->/ws restart', () {
      final dedupe = TalkDeduplicator();
      expect(dedupe.accept(fromUserId: 'r1', talkId: 't1', streamId: 'close_r1_t1', nowMs: 1000), isTrue);
      expect(dedupe.accept(fromUserId: 'r1', talkId: 't1', streamId: 'close_r1_t1', nowMs: 1040), isTrue);
      // Same talkId arrives from gateway on different streamId while active -> dropped!
      expect(dedupe.accept(fromUserId: 'r1', talkId: 't1', streamId: 'gw_999', nowMs: 1060), isFalse);
      // Once the active stream ends, a follow-up weak-signal burst or /voice->/ws restart with SAME talkId is accepted!
      dedupe.markEnded(fromUserId: 'r1', talkId: 't1', streamId: 'close_r1_t1');
      expect(dedupe.accept(fromUserId: 'r1', talkId: 't1', streamId: 'ws_burst_2', nowMs: 1120), isTrue);
      // New talkId from same rider -> accepted!
      expect(dedupe.accept(fromUserId: 'r1', talkId: 't2', streamId: 'gw_1000', nowMs: 2000), isTrue);
    });

    test('IntercomService plays sequential clip burst after live END and /voice -> /ws restart with same talkId', () async {
      final rt = RealtimeService()..joinRoom('g1');
      final ic = IntercomService(rt, settings: SettingsService());
      ic.featureOn = (id) => id == 'threeWayVoice' || id == 'intercom';

      const tid = 'tv_seq_42';
      // 1. Live /voice stream starts, delivers 1 frame, then ends on socket drop/release
      rt.debugReceive(VoiceLink.encode(VoiceKind.start, {
        'streamId': 'edge_1',
        'from': 'u_ravi',
        'fromName': 'Ravi',
        'channel': 'ALL',
        'codec': 'pcm16',
        'sampleRate': 16000,
        'talkId': tid,
      }));
      await Future<void>.delayed(Duration.zero);
      expect(ic.activeSpeakerNotifier.value?.speakerId, 'u_ravi');

      rt.debugReceive(VoiceLink.encode(VoiceKind.frame, {
        'streamId': 'edge_1',
        'from': 'u_ravi',
        'seq': 0,
        'codec': 'pcm16',
        'talkId': tid,
      }, Uint8List.fromList(List<int>.filled(320, 1))));
      rt.debugReceive(VoiceLink.encode(VoiceKind.end, {
        'streamId': 'edge_1',
        'from': 'u_ravi',
        'talkId': tid,
      }));
      await Future<void>.delayed(Duration.zero);
      expect(ic.activeSpeakerNotifier.value, isNull);

      // 2. Restart on /ws with SAME talkId and new streamId -> MUST play immediately!
      rt.debugReceive(VoiceLink.encode(VoiceKind.start, {
        'streamId': 'ws_2',
        'from': 'u_ravi',
        'fromName': 'Ravi',
        'channel': 'ALL',
        'codec': 'pcm16',
        'sampleRate': 16000,
        'talkId': tid,
      }));
      await Future<void>.delayed(Duration.zero);
      expect(ic.activeSpeakerNotifier.value?.speakerId, 'u_ravi');

      rt.debugReceive(VoiceLink.encode(VoiceKind.end, {
        'streamId': 'ws_2',
        'from': 'u_ravi',
        'talkId': tid,
      }));
      await Future<void>.delayed(Duration.zero);

      // 3. Subsequent VOICE_BURST segment with SAME talkId -> MUST ALSO play!
      rt.debugReceive(VoiceLink.encode(VoiceKind.start, {
        'streamId': 'burst_3',
        'from': 'u_ravi',
        'fromName': 'Ravi',
        'channel': 'ALL',
        'codec': 'pcm16',
        'sampleRate': 16000,
        'talkId': tid,
      }));
      await Future<void>.delayed(Duration.zero);
      expect(ic.activeSpeakerNotifier.value?.speakerId, 'u_ravi');
      rt.debugReceive(VoiceLink.encode(VoiceKind.frame, {
        'type': 'VOICE_BURST',
        'streamId': 'burst_3',
        'from': 'u_ravi',
        'fromName': 'Ravi',
        'codec': 'pcm16',
        'sampleRate': 16000,
        'compressed': false,
        'talkId': tid,
      }, Uint8List.fromList(List<int>.filled(640, 2))));
      await Future<void>.delayed(Duration.zero);
      expect(ic.activeSpeakerId, 'u_ravi');

      ic.dispose();
      rt.dispose();
    });

    test('VoiceDataCounter counts /voice & /ws bytes, treats Close & Mesh as 0, formats summary line', () {
      final meter = VoiceDataCounter();
      meter.addBytes(10 * 1024 * 1024, isTx: true, path: VoicePath.data);
      meter.addBytes(4 * 1024 * 1024, isTx: false, path: VoicePath.data);
      // Close and Mesh bytes are counted as 0.
      meter.addBytes(50 * 1024 * 1024, isTx: true, path: VoicePath.close);
      meter.addBytes(50 * 1024 * 1024, isTx: false, path: VoicePath.mesh);
      expect(meter.totalBytes, 14 * 1024 * 1024);

      final summary = meter.formatSummary(rideElapsedMs: 5600000); // ~1.55 h -> ~9 MB/h
      expect(summary, 'Data used this ride: 14 MB · about 9 MB per hour');
    });

    test('DirectVoiceCipher derives separate cached key from ride key and DirectVoiceService drops replays', () async {
      final keyA = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final keyB = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
      final ad = DirectVoiceCipher.deriveAdName(keyA, 'eph123');
      expect(ad.startsWith('cv1_'), isTrue);
      expect(DirectVoiceCipher.sameRideAd(keyA, ad), isTrue);
      expect(DirectVoiceCipher.sameRideAd(keyB, ad), isFalse);
      expect(ad, isNot(contains('Ravi')));

      // Separate domain key & cached keyring
      final ring1 = DirectVoiceCipher.keyringFor(keyA);
      final ring2 = DirectVoiceCipher.keyringFor(keyA);
      expect(identical(ring1, ring2), isTrue);
      expect(ring1.directKey, isNot(equals(keyA)));

      // Mesh-key-encrypted packet using the raw ride key must NOT open under DirectVoiceCipher!
      final meshRing = MeshKeyring(keyA);
      final nonce = Uint8List.fromList(List<int>.generate(12, (i) => i + 10));
      final pt = Uint8List.fromList(utf8.encode('voice_frame_secret'));
      final meshHeader = Uint8List.fromList([
        DirectVoiceCipher.magic,
        DirectVoiceCipher.version,
        (ring1.groupTag >> 8) & 0xff,
        ring1.groupTag & 0xff,
        ...nonce,
      ]);
      final rawMeshSealed = meshRing.gcm.encrypt(nonce, pt, aad: meshHeader);
      final spoofedWithMeshKey = Uint8List.fromList([...meshHeader, ...rawMeshSealed]);
      expect(DirectVoiceCipher.open(keyA, spoofedWithMeshKey), isNull);

      final sealed = DirectVoiceCipher.seal(keyA, nonce: nonce, plaintext: pt);
      expect(DirectVoiceCipher.open(keyA, sealed), equals(pt));
      expect(DirectVoiceCipher.open(keyB, sealed), isNull);
      sealed[sealed.length - 1] ^= 0xff;
      expect(DirectVoiceCipher.open(keyA, sealed), isNull);

      // Replay guard drops duplicate/stale (boot, seq) and accepts strictly newer packets
      Uint8List makeNonce(int boot, int seq) {
        final b = Uint8List(12);
        final bd = ByteData.sublistView(b);
        bd.setUint32(0, boot);
        bd.setUint32(4, 123456);
        bd.setUint32(8, seq);
        return b;
      }

      final transport = _FakeDirectTransport();
      final dv = DirectVoiceService(transport: transport, batteryReader: () async => 90);
      final rx = <VoicePacket>[];
      final sub = dv.packets.listen(rx.add);

      final helloPayload = Uint8List.fromList([0x02, ...utf8.encode(jsonEncode({'t': 'hello', 'uid': 'u_peer', 'name': 'Sam'}))]);
      final sealedHello = DirectVoiceCipher.seal(keyA, nonce: makeNonce(100, 1), plaintext: helloPayload);
      dv.handleRawForTesting('ep_1', sealedHello, overrideKey: keyA);
      expect(dv.reachableUserIds, contains('u_peer'));

      final vRaw = VoiceLink.encode(VoiceKind.start, {'sampleRate': 16000, 'codec': 'pcm16', 'talkId': 't_rep'});
      final vFrame = Uint8List.fromList([0x01, ...vRaw]);
      final pktSeq2 = DirectVoiceCipher.seal(keyA, nonce: makeNonce(100, 2), plaintext: vFrame);
      final pktSeq3 = DirectVoiceCipher.seal(keyA, nonce: makeNonce(100, 3), plaintext: vFrame);

      dv.handleRawForTesting('ep_1', pktSeq2, overrideKey: keyA);
      dv.handleRawForTesting('ep_1', pktSeq2, overrideKey: keyA); // replay!
      dv.handleRawForTesting('ep_1', pktSeq3, overrideKey: keyA);
      dv.handleRawForTesting('ep_1', pktSeq2, overrideKey: keyA); // out-of-order stale replay!
      await Future<void>.delayed(Duration.zero);
      expect(rx.length, 2, reason: 'only seq 2 and seq 3 accepted; replays dropped');

      // New boot resets monotonic seq, old retired boot 100 is rejected
      final pktNewBoot = DirectVoiceCipher.seal(keyA, nonce: makeNonce(101, 1), plaintext: vFrame);
      final pktOldBoot = DirectVoiceCipher.seal(keyA, nonce: makeNonce(100, 99), plaintext: vFrame);
      dv.handleRawForTesting('ep_1', pktNewBoot, overrideKey: keyA);
      dv.handleRawForTesting('ep_1', pktOldBoot, overrideKey: keyA);
      await Future<void>.delayed(Duration.zero);
      expect(rx.length, 3, reason: 'new boot accepted; retired boot rejected');

      await sub.cancel();
      transport.dispose();
      dv.dispose();
    });

    test('DirectVoiceService stops scanning below 15% battery and stays off when switch is OFF', () async {
      final transport = _FakeDirectTransport();
      final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 5));
      var directEnabled = false;
      final dv = DirectVoiceService(
        transport: transport,
        featureOn: (id) => id == 'threeWayVoice' || (id == 'directVoice' && directEnabled),
        batteryReader: () async => 80,
      );

      // Flag off -> never advertises or starts
      expect(await dv.syncState(rideActive: true, intercomOn: true, rideKey: key), isFalse);
      expect(transport.started, isFalse);

      // Flag on + battery 80% -> starts with hash-only name
      directEnabled = true;
      expect(await dv.syncState(rideActive: true, intercomOn: true, rideKey: key), isTrue);
      expect(transport.started, isTrue);
      expect(dv.isActive, isTrue);
      expect(transport.lastEndpointName, startsWith('cv1_${DirectVoiceCipher.rideTagHex(key)}_'));

      // Battery drops below 15% -> stops scanning immediately
      expect(await dv.syncState(rideActive: true, intercomOn: true, rideKey: key, batteryPercent: 14), isFalse);
      expect(dv.lowBatteryStopped, isTrue);
      expect(dv.isActive, isFalse);
      expect(transport.started, isFalse);

      transport.dispose();
      dv.dispose();
    });

    test('Low-data VOX sends zero keep-alive bytes during silence and IntercomService counts data meter bytes', () async {
      final rt = RealtimeService();
      final meshGate = _FakeMeshGate();
      final ic = IntercomService(rt, settings: SettingsService()..setLowData(true));
      ic.offlineVoice = meshGate;
      ic.featureOn = (id) => id == 'threeWayVoice' || id == 'voiceDataMeter' || id == 'intercom';
      var t = 1000;
      ic.nowMsProvider = () => t;

      // Simulate gateway /ws voice byte callback: counted under Data, NOT Close/Mesh.
      rt.onVoiceBytes?.call(1024 * 1024, tx: true);
      expect(ic.dataMeter.txBytes, 1024 * 1024);
      expect(ic.dataUsedSummary, contains('Data used this ride: 1 MB'));

      // Silence chunk while in VOX must emit zero packets anywhere.
      ic.setMode(IntercomMode.vox);
      ic.debugHubFrame(Int16List(320));
      expect(meshGate.sent, isEmpty);

      // Offline + threeWayVoice on -> barChip flips to Msgs (amber) after 2s hysteresis with soft tone.
      final tones = <VoiceTransitionTone>[];
      ic.onTransitionTone = (tone) async => tones.add(tone);
      ic.refreshVoicePath(); // initial Data at t=1000
      t = 3100;
      final d = ic.refreshVoicePath();
      expect(d.primaryPath, VoicePath.mesh);
      expect(ic.barChip.label, 'Msgs');
      expect(ic.barChip.isAmber, isTrue);
      expect(tones, [VoiceTransitionTone.toMesh]);

      ic.dispose();
      rt.dispose();
    });
  });

  group('Three-way voice compact UI chip & settings data meter', () {
    testWidgets('MinimalHoldToTalkBar & CockpitTalkButton show Close/Data/Msgs 13px chip only when threeWayVoice is ON',
        (tester) async {
      final rt = RealtimeService();
      final settings = SettingsService();
      final ic = IntercomService(rt, settings: settings);
      final mesh = _FakeMeshGate();
      ic.offlineVoice = mesh;
      var t = 1000;
      ic.nowMsProvider = () => t;
      ic.featureOn = (id) => id == 'threeWayVoice' || id == 'intercom' || id == 'voiceDataMeter';
      ic.refreshVoicePath(); // starts 2 s downgrade timer from initial Data -> Mesh
      t = 3500;
      ic.refreshVoicePath(); // after 2.5 s offline -> flips to Msgs (amber)

      final me = RiderModel(userId: 'u1', name: 'Asha', lat: 17.0, lng: 78.0, lastSeenEpochMs: 1000);
      final convoy = ConvoyModel(
        groupId: 'g1',
        name: 'Sunday Ride',
        createdByUserId: 'u1',
        createdByUserName: 'Asha',
        createdAtEpochMs: 1000,
        joinCode: '123456',
        riders: {'u1': me},
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: MultiProvider(
              providers: [
                ChangeNotifierProvider<SettingsService>.value(value: settings),
                ChangeNotifierProvider<IntercomService>.value(value: ic),
              ],
              child: Column(
                children: [
                  MinimalHoldToTalkBar(convoy: convoy, me: me),
                  CockpitTalkButton(convoy: convoy, me: me),
                  const Expanded(child: VoiceSettingsScreen()),
                  const SizedBox(height: 180, child: IntercomOptions()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('minimal_bar_path_chip')), findsOneWidget);
      expect(find.byKey(const Key('intercom_path_chip')), findsOneWidget);
      expect(find.text('Msgs'), findsWidgets);
      final chipText = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('intercom_path_chip')), matching: find.byType(Text)),
      );
      expect(chipText.style?.fontSize, 13);
      // Never red for intercom chip!
      expect(chipText.style?.color, isNot(equals(AppTheme.sos)));
      expect(find.byKey(const ValueKey('intercom_data_used_line')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('voice_settings_data_used_line')),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('voice_settings_data_used_line')), findsOneWidget);
      expect(find.textContaining('Data used this ride:'), findsWidgets);

      ic.dispose();
      rt.dispose();
    });
  });
}
