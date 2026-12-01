// Phase 1 Talk, build 2: Phone-to-phone Close-path intercom over Google Nearby Connections
// (`coroute/direct_voice` + `coroute/direct_voice_events`).
//
// Security & power rules:
// - Android only (returns unavailable cleanly without Play Services).
// - Only rides sharing the same 32-byte ride key can discover, connect or decrypt packets.
// - Advertisement name contains only the ride-key tag hash + ephemeral id (never name, phone or location).
// - Every payload is AES-256-GCM encrypted using DirectVoiceCipher with the ride key.
// - Only advertises/discovers while a ride is active and intercom is on; stops below 15% battery.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../domain/voice/voice_path_picker.dart';
import '../offline_link/offline_link_service.dart';
import 'voice_link.dart';
import '../convoy_service.dart';
import '../realtime_service.dart' show VoicePacket;

abstract class DirectVoiceTransport {
  Future<bool> isAvailable();
  Future<bool> start({required String endpointName, required String keyPrefix});
  Future<bool> send(Uint8List data, {List<String>? endpointIds});
  Future<void> stop();
  Stream<Map<String, dynamic>> get events;
}

class MethodChannelDirectVoiceTransport implements DirectVoiceTransport {
  MethodChannelDirectVoiceTransport({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _ch = methodChannel ?? const MethodChannel('coroute/direct_voice'),
        _ev = eventChannel ?? const EventChannel('coroute/direct_voice_events');

  final MethodChannel _ch;
  final EventChannel _ev;
  Stream<Map<String, dynamic>>? _events;

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> isAvailable() async {
    if (!_android) return false;
    try {
      final res = await _ch.invokeMapMethod<String, dynamic>('isAvailable');
      return res?['available'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> start({required String endpointName, required String keyPrefix}) async {
    if (!_android) return false;
    try {
      return await _ch.invokeMethod<bool>('start', {
            'endpointName': endpointName,
            'keyPrefix': keyPrefix,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> send(Uint8List data, {List<String>? endpointIds}) async {
    if (!_android) return false;
    try {
      return await _ch.invokeMethod<bool>('send', {
            'data': data,
            'endpointIds': ?endpointIds,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod<void>('stop');
    } catch (_) {}
  }

  @override
  Stream<Map<String, dynamic>> get events {
    if (!_android) return const Stream<Map<String, dynamic>>.empty();
    return _events ??= _ev
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .asBroadcastStream();
  }
}

class DirectVoicePeer {
  DirectVoicePeer({
    required this.endpointId,
    required this.userId,
    required this.name,
  });

  final String endpointId;
  final String userId;
  final String name;
}

/// Manages Nearby Connections close-path peers and encrypted voice framing.
class DirectVoiceService extends ChangeNotifier {
  DirectVoiceService({
    DirectVoiceTransport? transport,
    this.convoy,
    this.offlineLink,
    this.featureOn,
    Future<int> Function()? batteryReader,
  })  : _transport = transport ?? MethodChannelDirectVoiceTransport(),
        _batteryReader = batteryReader ?? _defaultBatteryReader {
    _sub = _transport.events.listen(_onEvent);
  }

  static const int minBatteryPercent = 15;

  final DirectVoiceTransport _transport;
  final ConvoyService? convoy;
  final OfflineLinkService? offlineLink;
  bool Function(String id)? featureOn;
  final Future<int> Function() _batteryReader;

  Stream<VoicePacket> get packets => _packets.stream;
  bool get isActive => _active;
  int get batteryPercent => _batteryPercent;
  bool get lowBatteryStopped => _batteryPercent < minBatteryPercent;

  Set<String> get reachableUserIds => {
        for (final p in _peersByEndpoint.values) p.userId,
      };

  final _packets = StreamController<VoicePacket>.broadcast();
  StreamSubscription<Map<String, dynamic>>? _sub;

  final Map<String, DirectVoicePeer> _peersByEndpoint = <String, DirectVoicePeer>{};
  final int _boot = math.Random.secure().nextInt(0x7fffffff);
  int _nonceSeq = 1;
  final DirectVoiceReplayGuard _replayGuard = DirectVoiceReplayGuard();
  bool _active = false;
  bool _disposed = false;
  int _batteryPercent = 100;
  String? _myEndpointName;
  String? _myKeyPrefix;

  static Future<int> _defaultBatteryReader() async {
    try {
      return await Battery().batteryLevel;
    } catch (_) {
      return 100;
    }
  }

  bool get _flagsEnabled =>
      (featureOn?.call('directVoice') ?? false) &&
      (featureOn?.call('threeWayVoice') ?? false);

  /// Updates Nearby advertising/discovery based on active ride, intercom state, flags, and battery (< 15%).
  Future<bool> syncState({
    required bool rideActive,
    required bool intercomOn,
    Uint8List? rideKey,
    int? batteryPercent,
  }) async {
    if (_disposed) return false;
    _batteryPercent = batteryPercent ?? await _batteryReader();
    final key = rideKey ?? offlineLink?.currentRideKey;
    final canRun = _flagsEnabled &&
        rideActive &&
        intercomOn &&
        key != null &&
        key.length == 32 &&
        _batteryPercent >= minBatteryPercent;

    if (!canRun) {
      await stop();
      return false;
    }

    final avail = await _transport.isAvailable();
    if (!avail) {
      await stop();
      return false;
    }

    final eph = _boot.toRadixString(36);
    final endpointName = DirectVoiceCipher.deriveAdName(key, eph);
    final keyPrefix = 'cv1_${DirectVoiceCipher.rideTagHex(key)}_';
    if (_active && _myEndpointName == endpointName && _myKeyPrefix == keyPrefix) {
      return true;
    }
    final ok = await _transport.start(endpointName: endpointName, keyPrefix: keyPrefix);
    _active = ok;
    if (ok) {
      _myEndpointName = endpointName;
      _myKeyPrefix = keyPrefix;
    } else {
      _myEndpointName = null;
      _myKeyPrefix = null;
    }
    notifyListeners();
    return ok;
  }

  Future<void> stop() async {
    final changed = _active || _peersByEndpoint.isNotEmpty;
    _active = false;
    _myEndpointName = null;
    _myKeyPrefix = null;
    _peersByEndpoint.clear();
    await _transport.stop();
    if (changed && !_disposed) notifyListeners();
  }

  /// Encrypts and sends a voice packet over Nearby Connections to [targetUserIds] (or all close peers).
  bool sendVoice(
    int kind,
    Map<String, dynamic> header, [
    Uint8List? payload,
    List<String>? targetUserIds,
    Uint8List? overrideKey,
  ]) {
    if (!_active || _disposed || _peersByEndpoint.isEmpty) return false;
    final key = overrideKey ?? offlineLink?.currentRideKey;
    if (key == null || key.length != 32) return false;

    final List<String> targets;
    if (targetUserIds != null && targetUserIds.isNotEmpty) {
      final wanted = targetUserIds.toSet();
      targets = [
        for (final p in _peersByEndpoint.values)
          if (wanted.contains(p.userId)) p.endpointId,
      ];
    } else {
      targets = _peersByEndpoint.keys.toList();
    }
    if (targets.isEmpty) return false;

    final rawVoice = VoiceLink.encode(kind, header, payload);
    // Prefix 0x01 distinguishes encrypted voice frames from 0x02 control/hello JSON.
    final frame = Uint8List(1 + rawVoice.length);
    frame[0] = 0x01;
    frame.setRange(1, frame.length, rawVoice);
    final sealed = DirectVoiceCipher.seal(key, nonce: _nextNonce(), plaintext: frame);
    unawaited(_transport.send(sealed, endpointIds: targets));
    return true;
  }

  void _onEvent(Map<String, dynamic> ev) {
    if (_disposed) return;
    final type = ev['type']?.toString();
    final endpointId = ev['endpointId']?.toString();
    if (type == 'peer' && endpointId != null) {
      final state = ev['state']?.toString();
      if (state == 'connected') {
        _sendHello(endpointId);
      } else if (state == 'disconnected' || state == 'lost') {
        if (_peersByEndpoint.remove(endpointId) != null) {
          notifyListeners();
        }
      }
      return;
    }
    if (type == 'data' && endpointId != null) {
      final raw = ev['data'];
      final bytes = raw is Uint8List ? raw : (raw is List<int> ? Uint8List.fromList(raw) : null);
      if (bytes == null || bytes.isEmpty) return;
      _handleEncryptedData(endpointId, bytes);
    }
  }

  void _sendHello(String endpointId) {
    final key = offlineLink?.currentRideKey;
    final uid = convoy?.myUserId;
    if (key == null || key.length != 32 || uid == null || uid.isEmpty) return;
    final myRider = convoy?.activeConvoy?.riders[uid];
    final helloJson = utf8.encode(jsonEncode({
      't': 'hello',
      'uid': uid,
      'name': myRider?.name ?? 'Rider',
    }));
    final frame = Uint8List(1 + helloJson.length);
    frame[0] = 0x02;
    frame.setRange(1, frame.length, helloJson);
    final sealed = DirectVoiceCipher.seal(key, nonce: _nextNonce(), plaintext: frame);
    unawaited(_transport.send(sealed, endpointIds: [endpointId]));
  }

  void _handleEncryptedData(String endpointId, Uint8List sealedBytes) {
    final key = offlineLink?.currentRideKey;
    if (key == null || key.length != 32) return;
    final plain = DirectVoiceCipher.open(key, sealedBytes);
    if (plain == null || plain.isEmpty) return; // wrong ride key or tampered
    _handleOpened(endpointId, sealedBytes, plain, replyHello: true);
  }

  /// For tests to feed incoming raw sealed frames.
  @visibleForTesting
  void handleRawForTesting(String endpointId, Uint8List sealedBytes, {Uint8List? overrideKey}) {
    final key = overrideKey ?? offlineLink?.currentRideKey;
    if (key == null || key.length != 32) return;
    final plain = DirectVoiceCipher.open(key, sealedBytes);
    if (plain == null || plain.isEmpty) return;
    _handleOpened(endpointId, sealedBytes, plain, replyHello: false);
  }

  void _handleOpened(
    String endpointId,
    Uint8List sealedBytes,
    Uint8List plain, {
    required bool replyHello,
  }) {
    final tag = plain[0];
    final body = Uint8List.sublistView(plain, 1);
    if (tag == 0x02) {
      try {
        final msg = jsonDecode(utf8.decode(body));
        if (msg is Map && msg['t'] == 'hello') {
          final uid = msg['uid']?.toString() ?? '';
          final name = msg['name']?.toString() ?? 'Rider';
          if (uid.isEmpty || uid == convoy?.myUserId) return;
          if (!_replayGuard.accept(uid, sealedBytes)) return;
          final hadPeer = _peersByEndpoint.containsKey(endpointId);
          _peersByEndpoint[endpointId] = DirectVoicePeer(endpointId: endpointId, userId: uid, name: name);
          if (replyHello && !hadPeer) _sendHello(endpointId);
          notifyListeners();
        }
      } catch (_) {}
      return;
    }
    if (tag == 0x01) {
      final peer = _peersByEndpoint[endpointId];
      if (peer == null) return; // must complete ride-key authenticated hello first
      if (!_replayGuard.accept(peer.userId, sealedBytes)) return; // drop replayed (boot, seq)
      final pkt = VoiceLink.decode(body);
      if (pkt == null) return;
      // Enforce authenticated peer identity so no endpoint can spoof another rider.
      final header = Map<String, dynamic>.from(pkt.header);
      header['from'] = peer.userId;
      header['fromName'] = peer.name;
      header['via'] = 'close';
      final streamId = header['streamId']?.toString();
      if (streamId == null || streamId.isEmpty) {
        final tid = header['talkId']?.toString() ?? 'd';
        header['streamId'] = 'close_${peer.userId}_$tid';
      }
      if (!_packets.isClosed) {
        _packets.add(VoicePacket(pkt.kind, header, pkt.payload));
      }
    }
  }

  Uint8List _nextNonce() {
    final n = Uint8List(12);
    final bd = ByteData.sublistView(n);
    bd.setUint32(0, _boot);
    bd.setUint32(4, DateTime.now().millisecondsSinceEpoch & 0xffffffff);
    bd.setUint32(8, _nonceSeq++);
    return n;
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    unawaited(_transport.stop());
    _packets.close();
    super.dispose();
  }
}
