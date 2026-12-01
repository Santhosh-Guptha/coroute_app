// Phase 1 Talk, build 2: Three-way voice path picker, hysteresis, talkId dedupe,
// data meter, weak-signal clip fallback, and Close-path frame encryption.
//
// Pure Dart: zero Flutter or platform imports so every rule can be verified with
// deterministic simulated timelines in `test/three_way_voice_test.dart`.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../audio/voice_codec_policy.dart';
import '../mesh/crypto/aes_gcm.dart';

/// Physical transport path chosen for live/clip intercom.
enum VoicePath {
  close,
  data,
  mesh,
}

/// Soft tone played ONLY when voice transitions between live (`close`/`data`) and `mesh` ("Msgs").
/// Never plays on `close <-> data`.
enum VoiceTransitionTone {
  none,
  toMesh,
  toLive,
}

/// Compact 1-word badge shown in the bottom intercom bar (13 px, teal for Close/Data, amber for Msgs; never red).
class VoiceBarChip {
  const VoiceBarChip({
    required this.label,
    required this.path,
    required this.isAmber,
    required this.showClipTimer,
  });

  final String label;
  final VoicePath path;
  final bool isAmber;
  final bool showClipTimer;

  static VoiceBarChip forState({required VoicePath path, required bool weakSignalClip}) {
    if (path == VoicePath.mesh || weakSignalClip) {
      return const VoiceBarChip(label: 'Msgs', path: VoicePath.mesh, isAmber: true, showClipTimer: true);
    }
    if (path == VoicePath.close) {
      return const VoiceBarChip(label: 'Close', path: VoicePath.close, isAmber: false, showClipTimer: false);
    }
    return const VoiceBarChip(label: 'Data', path: VoicePath.data, isAmber: false, showClipTimer: false);
  }
}

/// Inputs evaluated by [VoicePathPicker].
class VoicePathInputs {
  const VoicePathInputs({
    required this.threeWayEnabled,
    required this.directVoiceEnabled,
    required this.voiceDataMeterEnabled,
    required this.directReady,
    required this.reachableClosePeerIds,
    required this.targetListenerIds,
    required this.dataConnected,
    required this.voiceSocketReady,
    required this.meshReady,
    this.packetLoss = 0.0,
    this.rttMs = 0,
    this.lowData = false,
    this.groupSupportsOpus = true,
    this.hasOpusEncoder = true,
    this.groupCodec,
  });

  final bool threeWayEnabled;
  final bool directVoiceEnabled;
  final bool voiceDataMeterEnabled;
  final bool directReady;
  final Set<String> reachableClosePeerIds;
  final Set<String> targetListenerIds;
  final bool dataConnected;
  final bool voiceSocketReady;
  final bool meshReady;
  final double packetLoss;
  final int rttMs;
  final bool lowData;
  final bool groupSupportsOpus;
  final bool hasOpusEncoder;
  final String? groupCodec;
}

/// Path + split-delivery + codec plan for an active or upcoming talk.
class VoicePathDecision {
  const VoicePathDecision({
    required this.primaryPath,
    required this.sendClose,
    required this.sendData,
    required this.sendMesh,
    required this.weakSignalClip,
    required this.closeTargetUserIds,
    required this.dataSkipUserIds,
    required this.codec,
    required this.opusBitrate,
    required this.voxZeroKeepAlive,
    required this.barChip,
    required this.tone,
    this.deferredMidTalk = false,
  });

  final VoicePath primaryPath;
  final bool sendClose;
  final bool sendData;
  final bool sendMesh;
  final bool weakSignalClip;
  final List<String> closeTargetUserIds;
  final List<String> dataSkipUserIds;
  final String codec;
  final int opusBitrate;
  final bool voxZeroKeepAlive;
  final VoiceBarChip barChip;
  final VoiceTransitionTone tone;
  final bool deferredMidTalk;
}

/// Pure-Dart state machine choosing Close / Data / Mesh (with split Close+Data support),
/// 2 s bad / 10 s good hysteresis, frame-boundary deferrals, and weak-signal clip fallback.
class VoicePathPicker {
  VoicePathPicker({VoicePath initialPath = VoicePath.data}) : _activePath = initialPath;

  static const int badSwitchDelayMs = 2000;
  static const int goodSwitchDelayMs = 10000;
  static const double clipFallbackLossThreshold = 0.40;
  static const int clipFallbackBadMs = 5000;
  static const double clipRecoverLossThreshold = 0.15;
  static const int clipRecoverGoodMs = 10000;

  VoicePath _activePath;
  VoicePath? _pendingTarget;
  int? _pendingSinceMs;
  int? _weakSinceMs;
  int? _recoverSinceMs;
  bool _weakClipActive = false;

  VoicePath get activePath => _activePath;
  bool get weakSignalClipActive => _weakClipActive;
  bool get hasPendingSwitch => _pendingTarget != null && _pendingTarget != _activePath;

  void reset({VoicePath initialPath = VoicePath.data}) {
    _activePath = initialPath;
    _pendingTarget = null;
    _pendingSinceMs = null;
    _weakSinceMs = null;
    _recoverSinceMs = null;
    _weakClipActive = false;
  }

  /// Evaluates current path & weak-signal fallback at [nowMs].
  ///
  /// If [transmitting] is true and [atFrameBoundary] is false, hysteresis continues ticking,
  /// and an approved path change is deferred until [atFrameBoundary] == true or talk stops.
  VoicePathDecision evaluate(
    VoicePathInputs input, {
    required int nowMs,
    bool transmitting = false,
    bool atFrameBoundary = false,
  }) {
    // Low-data mode disables VOX keep-alive bytes and chooses lowest supported Opus bitrate.
    final opusAllowed = input.groupSupportsOpus &&
        input.hasOpusEncoder &&
        (input.groupCodec == null || input.groupCodec == VoiceCodecs.opus);
    final codec = opusAllowed ? VoiceCodecs.opus : VoiceCodecs.pcm;
    final opusBitrate = input.lowData ? 12000 : VoiceCodecs.opusBitrate(lowData: false);
    final voxZeroKeepAlive = input.lowData;

    if (!input.threeWayEnabled) {
      // Legacy behavior when admin switch `threeWayVoice` is OFF:
      // `/voice` or `/ws` live when online; `mesh` via OfflineLinkService when offline.
      final path = input.dataConnected ? VoicePath.data : (input.meshReady ? VoicePath.mesh : VoicePath.data);
      _activePath = path;
      _pendingTarget = null;
      _pendingSinceMs = null;
      _weakClipActive = false;
      _weakSinceMs = null;
      _recoverSinceMs = null;
      return VoicePathDecision(
        primaryPath: path,
        sendClose: false,
        sendData: path == VoicePath.data && input.dataConnected,
        sendMesh: path == VoicePath.mesh && input.meshReady,
        weakSignalClip: false,
        closeTargetUserIds: const <String>[],
        dataSkipUserIds: const <String>[],
        codec: opusAllowed ? VoiceCodecs.sendCodec(groupCodec: input.groupCodec ?? VoiceCodecs.opus, opusEncoder: input.hasOpusEncoder) : VoiceCodecs.pcm,
        opusBitrate: input.lowData ? VoiceCodecs.opusBitrate(lowData: true) : opusBitrate,
        voxZeroKeepAlive: false,
        barChip: VoiceBarChip.forState(path: path, weakSignalClip: false),
        tone: VoiceTransitionTone.none,
      );
    }

    final closeEligible = input.directVoiceEnabled &&
        input.directReady &&
        input.reachableClosePeerIds.isNotEmpty &&
        input.targetListenerIds.isNotEmpty;
    final coveredClose = closeEligible
        ? (input.targetListenerIds.where(input.reachableClosePeerIds.contains).toList()..sort())
        : const <String>[];
    final hasAnyClose = coveredClose.isNotEmpty;
    final allCoveredByClose = hasAnyClose && coveredClose.length == input.targetListenerIds.length;

    // Update weak-signal clip hysteresis when data is carrying listeners without full close coverage.
    final prevWeakClip = _weakClipActive;
    final usingDataForWeakCheck = input.voiceDataMeterEnabled && input.dataConnected && !allCoveredByClose;
    if (!input.voiceDataMeterEnabled) {
      _weakClipActive = false;
      _weakSinceMs = null;
      _recoverSinceMs = null;
    } else if (usingDataForWeakCheck) {
      if (!_weakClipActive) {
        if (input.packetLoss > clipFallbackLossThreshold) {
          _weakSinceMs ??= nowMs;
          if (nowMs - _weakSinceMs! >= clipFallbackBadMs) {
            _weakClipActive = true;
            _weakSinceMs = null;
            _recoverSinceMs = null;
          }
        } else {
          _weakSinceMs = null;
        }
      } else {
        if (input.packetLoss < clipRecoverLossThreshold) {
          _recoverSinceMs ??= nowMs;
          if (nowMs - _recoverSinceMs! >= clipRecoverGoodMs) {
            _weakClipActive = false;
            _recoverSinceMs = null;
            _weakSinceMs = null;
          }
        } else {
          _recoverSinceMs = null;
        }
      }
    } else if (allCoveredByClose) {
      _weakClipActive = false;
      _weakSinceMs = null;
      _recoverSinceMs = null;
    }

    // Ideal desired path from current link health & reachability.
    final VoicePath desiredPath;
    if (hasAnyClose && (allCoveredByClose || input.dataConnected || input.meshReady)) {
      desiredPath = VoicePath.close;
    } else if (input.dataConnected) {
      desiredPath = VoicePath.data;
    } else if (input.meshReady) {
      desiredPath = VoicePath.mesh;
    } else {
      desiredPath = VoicePath.data;
    }

    final bool activeUsable = switch (_activePath) {
      VoicePath.close => hasAnyClose,
      VoicePath.data => input.dataConnected,
      VoicePath.mesh => input.meshReady,
    };

    var deferred = false;
    final prevEffectiveLive = !(_activePath == VoicePath.mesh || prevWeakClip);

    if (desiredPath == _activePath) {
      _pendingTarget = null;
      _pendingSinceMs = null;
    } else {
      final isDowngrade = !activeUsable || _rank(desiredPath) < _rank(_activePath);
      final requiredDelay = isDowngrade ? badSwitchDelayMs : goodSwitchDelayMs;
      if (_pendingTarget != desiredPath) {
        _pendingTarget = desiredPath;
        _pendingSinceMs = nowMs;
      }
      final elapsed = nowMs - (_pendingSinceMs ?? nowMs);
      if (elapsed >= requiredDelay) {
        if (transmitting && !atFrameBoundary) {
          deferred = true;
        } else {
          _activePath = desiredPath;
          _pendingTarget = null;
          _pendingSinceMs = null;
        }
      }
    }

    // Determine exact per-path TX plan based on current `_activePath`.
    bool sendClose = false;
    bool sendData = false;
    bool sendMesh = false;
    List<String> closeTargets = const <String>[];
    List<String> dataSkips = const <String>[];

    if (_activePath == VoicePath.close && hasAnyClose) {
      sendClose = true;
      closeTargets = coveredClose;
      if (!allCoveredByClose) {
        if (input.dataConnected) {
          sendData = true;
          dataSkips = coveredClose;
        } else if (input.meshReady) {
          sendMesh = true;
        }
      }
    } else if (_activePath == VoicePath.data && input.dataConnected) {
      sendData = true;
    } else if (_activePath == VoicePath.mesh && input.meshReady) {
      sendMesh = true;
    } else if (input.dataConnected) {
      // Fallback if `_activePath` isn't currently usable while hysteresis counts down.
      sendData = true;
    } else if (input.meshReady) {
      sendMesh = true;
    }

    // Weak-signal clip mode sends data talk as a burst clip rather than live stream; close targets still go live if any.
    final weakSignalClip = _weakClipActive && sendData;
    final nextEffectiveLive = !(_activePath == VoicePath.mesh || weakSignalClip);
    final VoiceTransitionTone tone;
    if (prevEffectiveLive && !nextEffectiveLive) {
      tone = VoiceTransitionTone.toMesh;
    } else if (!prevEffectiveLive && nextEffectiveLive) {
      tone = VoiceTransitionTone.toLive;
    } else {
      tone = VoiceTransitionTone.none;
    }

    final barChip = VoiceBarChip.forState(path: _activePath, weakSignalClip: weakSignalClip);
    return VoicePathDecision(
      primaryPath: _activePath,
      sendClose: sendClose,
      sendData: sendData,
      sendMesh: sendMesh,
      weakSignalClip: weakSignalClip,
      closeTargetUserIds: closeTargets,
      dataSkipUserIds: dataSkips,
      codec: _activePath == VoicePath.close && !sendData
          ? (input.hasOpusEncoder ? VoiceCodecs.opus : VoiceCodecs.pcm)
          : codec,
      opusBitrate: opusBitrate,
      voxZeroKeepAlive: voxZeroKeepAlive,
      barChip: barChip,
      tone: tone,
      deferredMidTalk: deferred,
    );
  }

  static int _rank(VoicePath p) => switch (p) {
        VoicePath.close => 3,
        VoicePath.data => 2,
        VoicePath.mesh => 1,
      };
}

/// Drops duplicate copies of the same `(fromUserId, talkId)` arriving via secondary paths
/// ONLY while that talk is actively playing on the winning stream (sequential segments such as
/// a weak-signal clip burst after live frames or `/voice` -> `/ws` restart are never blocked).
class TalkDeduplicator {
  static const int _activeIdleMs = 4000;
  static const int _maxEntries = 512;

  final Map<String, ({String streamId, int atMs})> _active = <String, ({String streamId, int atMs})>{};

  static int _idCounter = 0;

  static String newTalkId({String prefix = 'tv'}) {
    _idCounter = (_idCounter + 1) & 0x7fffffff;
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return '${prefix}_${ts}_${_idCounter.toRadixString(36)}';
  }

  /// Returns `true` if this packet belongs to the active winning stream for `(fromUserId, talkId)`.
  /// Returns `false` if a different `streamId` is currently playing that same `(fromUserId, talkId)`.
  bool accept({
    required String? fromUserId,
    required String? talkId,
    required String? streamId,
    required int nowMs,
  }) {
    if (talkId == null || talkId.isEmpty || fromUserId == null || fromUserId.isEmpty) {
      return true;
    }
    if (_active.length > _maxEntries) {
      _active.removeWhere((_, v) => nowMs - v.atMs > _activeIdleMs);
    }
    final key = '$fromUserId|$talkId';
    final sid = (streamId != null && streamId.isNotEmpty) ? streamId : '__single__';
    final existing = _active[key];
    if (existing != null && nowMs - existing.atMs <= _activeIdleMs) {
      if (existing.streamId != sid) return false;
      _active[key] = (streamId: sid, atMs: nowMs);
      return true;
    }
    _active[key] = (streamId: sid, atMs: nowMs);
    return true;
  }

  /// Marks an ended stream so a follow-up burst or fallback restart for the same `talkId` plays.
  void markEnded({
    required String? fromUserId,
    required String? talkId,
    String? streamId,
  }) {
    if (talkId == null || talkId.isEmpty || fromUserId == null || fromUserId.isEmpty) return;
    final key = '$fromUserId|$talkId';
    if (streamId == null || streamId.isEmpty) {
      _active.remove(key);
      return;
    }
    final existing = _active[key];
    if (existing != null && existing.streamId == streamId) {
      _active.remove(key);
    }
  }

  void clear() => _active.clear();
}

/// Counts cellular/socket voice bytes sent & received on `/voice` and `/ws`. Close and Mesh always count as 0.
class VoiceDataCounter {
  int _txBytes = 0;
  int _rxBytes = 0;

  int get txBytes => _txBytes;
  int get rxBytes => _rxBytes;
  int get totalBytes => _txBytes + _rxBytes;

  void addBytes(int bytes, {required bool isTx, required VoicePath path}) {
    if (bytes <= 0 || path != VoicePath.data) return;
    if (isTx) {
      _txBytes += bytes;
    } else {
      _rxBytes += bytes;
    }
  }

  void reset() {
    _txBytes = 0;
    _rxBytes = 0;
  }

  /// Rider-facing summary line (`Settings > Intercom`), e.g.:
  /// `"Data used this ride: 14 MB · about 9 MB per hour"`.
  String formatSummary({required int rideElapsedMs}) {
    final totalMb = totalBytes / (1024 * 1024);
    final double perHourMb;
    if (rideElapsedMs <= 0 || totalBytes == 0) {
      perHourMb = 0.0;
    } else {
      final hours = math.max(rideElapsedMs, 1000) / 3600000.0;
      perHourMb = totalMb / hours;
    }
    return 'Data used this ride: ${_fmtMb(totalMb)} MB · about ${_fmtMb(perHourMb)} MB per hour';
  }

  static String _fmtMb(double mb) {
    if (mb < 0.05) return '0';
    if (mb < 10.0) {
      final rounded = (mb * 10).round() / 10.0;
      if ((rounded - rounded.roundToDouble()).abs() < 0.001) return '${rounded.round()}';
      return rounded.toStringAsFixed(1);
    }
    return '${mb.round()}';
  }
}

/// Pre-derived AES-256-GCM keyring for Close-path voice frames.
/// Uses a dedicated key derived from `'CoRouteDirectK01'` / `'CoRouteDirectK02'`
/// (completely separate from mesh frames `MeshKeyring`).
class DirectVoiceKeyring {
  DirectVoiceKeyring(Uint8List rideKey) {
    if (rideKey.length != 32) throw ArgumentError('Ride key must be 32 bytes');
    final aes = AesBlockCipher(rideKey);
    final k1 = aes.encrypt16(Uint8List.fromList(utf8.encode('CoRouteDirectK01')));
    final k2 = aes.encrypt16(Uint8List.fromList(utf8.encode('CoRouteDirectK02')));
    directKey = Uint8List.fromList(<int>[...k1, ...k2]);
    gcm = AesGcm(directKey);
    final tagBytes = aes.encrypt16(Uint8List.fromList(utf8.encode('CoRouteDirectTag')));
    groupTag = (tagBytes[0] << 8) | tagBytes[1];
  }

  late final Uint8List directKey;
  late final AesGcm gcm;
  late final int groupTag;
}

/// Drops replayed Close-path packets whose `(boot, seq)` is not strictly newer
/// than the latest accepted authenticated packet from the same sender.
class DirectVoiceReplayGuard {
  static const int _maxRetiredBoots = 16;

  final Map<String, ({int boot, int lastSeq, Set<int> retired})> _state = {};

  bool accept(String senderId, Uint8List sealedPacket) {
    if (senderId.isEmpty) return false;
    final bs = DirectVoiceCipher.readNonceBootSeq(sealedPacket);
    if (bs == null) return false;
    final cur = _state[senderId];
    if (cur == null) {
      _state[senderId] = (boot: bs.boot, lastSeq: bs.seq, retired: <int>{});
      return true;
    }
    if (bs.boot == cur.boot) {
      if (bs.seq <= cur.lastSeq) return false;
      _state[senderId] = (boot: cur.boot, lastSeq: bs.seq, retired: cur.retired);
      return true;
    }
    if (cur.retired.contains(bs.boot)) return false;
    final nextRetired = Set<int>.from(cur.retired)..add(cur.boot);
    while (nextRetired.length > _maxRetiredBoots) {
      nextRetired.remove(nextRetired.first);
    }
    _state[senderId] = (boot: bs.boot, lastSeq: bs.seq, retired: nextRetired);
    return true;
  }

  void clear() => _state.clear();
}

/// Encrypts and authenticates Close-path packets using a dedicated AES-256-GCM
/// key derived from the group's 32-byte ride key, and produces the privacy-safe
/// Nearby advertisement name (no rider names, phones, or location).
class DirectVoiceCipher {
  DirectVoiceCipher._();

  static const int magic = 0xD1;
  static const int version = 0x01;
  static const int headerBytes = 16; // magic(1) + ver(1) + tag(2) + nonce(12)

  static final Map<String, DirectVoiceKeyring> _keyringCache = <String, DirectVoiceKeyring>{};

  static DirectVoiceKeyring keyringFor(Uint8List rideKey) {
    if (rideKey.length != 32) throw ArgumentError('Ride key must be 32 bytes');
    final cacheKey = base64Encode(rideKey);
    final existing = _keyringCache[cacheKey];
    if (existing != null) return existing;
    if (_keyringCache.length >= 8) {
      _keyringCache.remove(_keyringCache.keys.first);
    }
    final created = DirectVoiceKeyring(rideKey);
    _keyringCache[cacheKey] = created;
    return created;
  }

  /// Returns `(boot, seq)` embedded in the 12-byte GCM nonce of [packet].
  static ({int boot, int seq})? readNonceBootSeq(Uint8List packet) {
    if (packet.length < headerBytes) return null;
    final bd = ByteData.sublistView(packet, 4, headerBytes);
    return (boot: bd.getUint32(0), seq: bd.getUint32(8));
  }

  /// 8-hex-char tag derived solely from the ride key (never user names or locations).
  static String rideTagHex(Uint8List key) {
    if (key.length != 32) throw ArgumentError('Ride key must be 32 bytes');
    final aes = AesBlockCipher(key);
    final b = aes.encrypt16(Uint8List.fromList(utf8.encode('CoRouteDirectTag')));
    final val = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
    return val.toRadixString(16).padLeft(8, '0');
  }

  /// Nearby advertisement endpointName: `cv1_<8-hex-key-hash>_<ephemeral>` (zero PII / location).
  static String deriveAdName(Uint8List key, String ephemeralId) {
    final cleanEph = ephemeralId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final suffix = cleanEph.isEmpty ? '0000' : (cleanEph.length > 12 ? cleanEph.substring(0, 12) : cleanEph);
    return 'cv1_${rideTagHex(key)}_$suffix';
  }

  /// True only if [endpointName] matches this ride's key hash.
  static bool sameRideAd(Uint8List key, String endpointName) {
    if (key.length != 32) return false;
    return endpointName.startsWith('cv1_${rideTagHex(key)}_');
  }

  /// Seals [plaintext] under derived direct-voice [key] with a 12-byte [nonce] using AES-256-GCM.
  static Uint8List seal(Uint8List key, {required Uint8List nonce, required Uint8List plaintext}) {
    if (key.length != 32) throw ArgumentError('Ride key must be 32 bytes');
    if (nonce.length != AesGcm.nonceLength) throw ArgumentError('Nonce must be 12 bytes');
    final keyring = keyringFor(key);
    final tag = keyring.groupTag;
    final header = Uint8List(headerBytes);
    header[0] = magic;
    header[1] = version;
    header[2] = (tag >> 8) & 0xff;
    header[3] = tag & 0xff;
    header.setRange(4, headerBytes, nonce);
    final sealed = keyring.gcm.encrypt(nonce, plaintext, aad: header);
    final out = Uint8List(headerBytes + sealed.length);
    out.setRange(0, headerBytes, header);
    out.setRange(headerBytes, out.length, sealed);
    return out;
  }

  /// Decrypts and authenticates a packet sealed with [seal]; returns null if wrong key or tampered.
  static Uint8List? open(Uint8List key, Uint8List packet) {
    if (key.length != 32 || packet.length < headerBytes + AesGcm.tagLength) return null;
    if (packet[0] != magic || packet[1] != version) return null;
    final keyring = keyringFor(key);
    final pktTag = (packet[2] << 8) | packet[3];
    if (pktTag != keyring.groupTag) return null;
    final aad = Uint8List.sublistView(packet, 0, headerBytes);
    final nonce = Uint8List.sublistView(packet, 4, headerBytes);
    final sealed = Uint8List.sublistView(packet, headerBytes);
    return keyring.gcm.decrypt(nonce, sealed, aad: aad);
  }
}
