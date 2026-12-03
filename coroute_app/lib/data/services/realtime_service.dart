import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, SocketException, TlsException, WebSocketException;
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/net_constants.dart';
import '../../core/constants/network_constants.dart';
import '../models/safety_wire.dart';
import '../../domain/net/inbound_frame_sequencer.dart';
import '../../domain/net/link_keepalive.dart'; // v3.64 app-level PING keep-alive
import '../../domain/net/slow_link.dart'; // v3.64 B6 slow-link mode
import '../../domain/perf/perf_stats.dart'; // v3.64 B18 speed timers
import '../../domain/sync/reconnect_policy.dart';
import '../../domain/diag/diag_log.dart'; // 3.55 diagnostics log (no personal data)
import 'pos2_codec.dart'; // round 8 compact position frames ('pos2')

/// Binary voice packet kinds (must match gateway/src/ws.js).
class VoiceKind {
  static const int start = 0x01;
  static const int frame = 0x02;
  static const int end = 0x03;
}

/// A decoded voice packet received from the gateway.
class VoicePacket {
  final int kind;
  final Map<String, dynamic> header;
  final Uint8List payload;
  const VoicePacket(this.kind, this.header, this.payload);

  String get streamId => header['streamId']?.toString() ?? '';
  String get from => header['from']?.toString() ?? '';
  String get fromName => header['fromName']?.toString() ?? 'Rider';
  String? get to => header['to']?.toString();
  bool get isPrivate => to != null && to!.isNotEmpty;
  String get channel => header['channel']?.toString() ?? 'ALL';
  bool get isLeadOnly => channel == 'LEAD_ONLY';
  String? get role => header['role']?.toString();
  bool get isPriority => header['priority'] == true;
  bool get isLead => role?.toUpperCase() == 'LEAD' || isLeadOnly || isPriority;

  /// The sender's sample rate: 16 kHz, or 8 kHz from a phone in data saver mode. Anything
  /// else is treated as 16 kHz (the player is never set up at an arbitrary rate).
  int get sampleRate {
    final r = (header['sampleRate'] as num?)?.toInt();
    return (r == AppConfig.audioSampleRate || r == AppConfig.audioSampleRateLowData) ? r! : AppConfig.audioSampleRate;
  }
}

enum RealtimeState { disconnected, connecting, connected }

/// Why the socket is not connected, as far as the phone can tell:
/// [noNetwork] (no signal, DNS fails, timeouts) or [serverUnreachable]
/// (the internet works but the CoRoute server does not answer properly).
/// [none] while connected or when nothing is known yet.
enum LinkProblem { none, noNetwork, serverUnreachable }

/// The one and only WebSocket to the gateway.
///
/// Design goals: a single socket per app (battery), automatic reconnect (a quick
/// first retry, then capped backoff with jitter: [ReconnectPolicy]), a move asked by
/// the server (RECONNECT) without any error, automatic re-JOIN of the active convoy
/// after a reconnect, and a
/// hard guarantee that no event or audio frame from a previous group is ever
/// delivered after [leaveRoom]: the gateway enforces membership, and this
/// class additionally drops anything that is not for the current room.
class RealtimeService extends ChangeNotifier {
  RealtimeService({ReconnectPolicy? policy}) : _policy = policy ?? ReconnectPolicy();

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _reconnectTimer;
  Timer? _staleTimer;
  bool _wantConnection = false;

  /// When to try again after a drop: quick first retry, then backoff with full jitter up to ~10 s.
  final ReconnectPolicy _policy;

  /// True while waiting out a move the server asked for (RECONNECT): not a failure, no error.
  bool _serverMovePending = false;
  DateTime _lastNudgeAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _lastReconnectDelay;
  bool _adminMode = false;
  String? _token;
  String? _groupId;
  RealtimeState _state = RealtimeState.disconnected;
  DateTime _lastMessageAt = DateTime.now();
  DateTime _lastKeepAlivePingAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// v3.64 B6/B18: round trip of the live socket (PING -> PONG), the slow-link state it drives, and outage time.
  final SlowLinkDetector slowLink = SlowLinkDetector();
  bool get slowLinkActive => slowLink.slow;
  int _pingSentAt = 0;
  int _lostAt = 0;
  DateTime _lastRttProbeAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _rttProbeEvery = Duration(seconds: 60);

  void _sendPing() {
    _pingSentAt = DateTime.now().millisecondsSinceEpoch;
    _send({'type': 'PING'});
  }

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _voice = StreamController<VoicePacket>.broadcast();
  void Function(int bytes, {required bool tx})? onVoiceBytes;

  Stream<Map<String, dynamic>> get events => _events.stream;
  Stream<VoicePacket> get voice => _voice.stream;
  RealtimeState get state => _state;
  bool get isConnected => _state == RealtimeState.connected;
  String? get groupId => _groupId;

  // ------------------------------------------------- features and link state
  Set<String> _features = const <String>{};
  LinkProblem _linkProblem = LinkProblem.none;
  int _unreachableFailures = 0;
  Map<String, dynamic>? _joinExtras;
  bool _helloOnChannel = false;
  bool _readyOnChannel = false;
  bool _failureNoted = false;
  int _channelSeq = 0;

  /// Features the gateway announced in its last HELLO; empty before that and on older gateways.
  Set<String> get serverFeatures => _features;

  /// True when the connected gateway supports [feature] (see ProtocolFeatures).
  bool supports(String feature) => _features.contains(feature);

  /// Round 8 'pos2': the gateway takes compact P2 position frames and sends RU2 batches to this phone.
  bool get pos2Active => supports(Pos2Codec.feature);

  /// Round 8: encoder of this phone's P2 frames (sequence number per app run).
  final Pos2Codec pos2 = Pos2Codec();

  /// Round 8: the current room's riders as full maps (RU2 entries carry telemetry only and are merged into these).
  final RiderCache _riderCache = RiderCache();

  /// Why the link is down (notifies on change).
  LinkProblem get linkProblem => _linkProblem;

  /// The internet works but the CoRoute server did not answer (after
  /// [NetConstants.serverUnreachableAfter] such failures in a row).
  bool get serverUnreachable => _linkProblem == LinkProblem.serverUnreachable;

  /// Sorts a failed connect into "no network" or "server not reachable".
  @visibleForTesting
  static LinkProblem classify(Object error) {
    Object e = error;
    if (e is WebSocketChannelException && e.inner != null) e = e.inner!;
    if (e is TimeoutException) return LinkProblem.noNetwork;
    // An HTTP answer that is not a WebSocket upgrade (for example the proxy's 502/503).
    if (e is WebSocketException || e is HttpException) return LinkProblem.serverUnreachable;
    if (e is SocketException) {
      final code = e.osError?.errorCode;
      final text = '${e.message} ${e.osError?.message ?? ''}'.toLowerCase();
      // ECONNREFUSED: Linux/Android 111, macOS/iOS 61, Windows 10061.
      if (text.contains('refused') || code == 111 || code == 61 || code == 10061) return LinkProblem.serverUnreachable;
      return LinkProblem.noNetwork; // host lookup failed, ENETUNREACH, timed out, reset
    }
    if (e is TlsException) return LinkProblem.noNetwork; // captive portal, wrong clock
    final text = e.toString().toLowerCase();
    if (text.contains('not upgraded') || text.contains('connection refused')) return LinkProblem.serverUnreachable;
    return LinkProblem.noNetwork;
  }

  void _noteConnectFailure(LinkProblem p) {
    DiagLog.info(DiagCat.realtime, 'connect_failed', {'problem': p, 'ms': _openedAt == 0 ? -1 : DateTime.now().millisecondsSinceEpoch - _openedAt});
    if (p == LinkProblem.serverUnreachable) {
      _unreachableFailures++;
      if (_unreachableFailures >= NetConstants.serverUnreachableAfter) _setLink(LinkProblem.serverUnreachable);
    } else {
      _unreachableFailures = 0;
      _setLink(LinkProblem.noNetwork);
    }
  }

  void _setLink(LinkProblem p) {
    if (_linkProblem == p) return;
    _linkProblem = p;
    notifyListeners();
  }

  /// Test hooks: a fake socket sink and incoming frames (no network in unit tests).
  @visibleForTesting
  void Function(String json)? debugSink;

  @visibleForTesting
  void debugReceive(Object data) => _onData(data);

  @visibleForTesting
  void debugConnectFailed(Object error) => _noteConnectFailure(classify(error));

  /// Test hook: replaces opening a real socket (counts the attempts in unit tests).
  @visibleForTesting
  VoidCallback? debugOnOpen;

  /// Test hook: the socket closed unexpectedly (as the socket's onDone or onError would).
  @visibleForTesting
  void debugConnectionLost() => _scheduleReconnect();

  /// The wait chosen for the last scheduled reconnect (null before any).
  @visibleForTesting
  Duration? get debugLastReconnectDelay => _lastReconnectDelay;

  /// Unexpected closes or failed connects since the server last took this phone back.
  @visibleForTesting
  int get debugFailures => _policy.failures;

  /// True while a reconnect is waiting (backoff or a server move).
  @visibleForTesting
  bool get debugReconnectScheduled => _reconnectTimer?.isActive == true;

  // ------------------------------------------------------------ lifecycle
  /// Called when the gateway refused the socket's account (close code 4401: signed out or
  /// deleted, 4403: on hold or blocked). The app then asks the server whether the session
  /// is really over.
  VoidCallback? onAuthRejected;

  /// Close codes the gateway uses for a refused account.
  static const int closeSignedOut = 4401;
  static const int closeAccountRefused = 4403;

  /// True after a 4403 close: no reconnect until a new token is set (retrying would only
  /// be refused again and cost battery).
  bool _refused = false;
  bool get isRefused => _refused;

  /// Round 4: true when the gateway did not understand first-message auth (a gateway from before round 4), so the
  /// next attempt puts the token in the URL. Cleared again after a connection with the URL token.
  bool _authInUrl = false;

  /// The socket URL: without the token (first-message auth), or with ?token= for a gateway from before round 4.
  static String wsAuthInUrl(String base, String? token) =>
      token == null ? base : '$base?token=${Uri.encodeQueryComponent(token)}';

  /// The first message of a round 4 socket.
  static Map<String, Object> wsAuthMessage(String token) => {'type': 'AUTH', 'token': token};

  /// An older gateway answers a socket without ?token= with 4401 "Unauthorized" before HELLO; a round 4 gateway
  /// that refuses the token itself uses its own reason (SESSION_INVALID, TOKEN_EXPIRED, SIGNED_OUT, AUTH_TIMEOUT).
  static bool shouldRetryAuthInUrl(int? closeCode, String? closeReason) =>
      closeCode == closeSignedOut && (closeReason == null || closeReason.isEmpty || closeReason == 'Unauthorized');

  /// Decides what a socket close means: whether to tell the app, and whether to reconnect.
  @visibleForTesting
  static ({bool authRejected, bool reconnect}) closeOutcome(int? closeCode) {
    if (closeCode == closeAccountRefused) return (authRejected: true, reconnect: false);
    if (closeCode == closeSignedOut) return (authRejected: true, reconnect: true);
    return (authRejected: false, reconnect: true);
  }

  /// Use a refreshed token for the next (re)connect; the open socket stays as it is.
  void updateToken(String? token) {
    if (token == null || token.isEmpty || token == _token) return;
    _token = token;
    if (_refused) {
      _refused = false;
      _policy.reset();
      _scheduleReconnect();
    }
  }

  void connect(String token, {bool adminMode = false}) {
    _token = token;
    _adminMode = adminMode;
    _wantConnection = true;
    _refused = false;
    _serverMovePending = false;
    _policy.reset();
    _open();
  }

  void disconnect() {
    _wantConnection = false;
    _serverMovePending = false;
    _groupId = null;
    _joinExtras = null;
    _unreachableFailures = 0;
    _linkProblem = LinkProblem.none;
    _reconnectTimer?.cancel();
    _staleTimer?.cancel();
    _closeChannel();
    _setState(RealtimeState.disconnected);
  }

  /// Binds this socket to a convoy. Any previous room is left first.
  /// [prevExit] / [prevAliveAt] ("the app was killed last time") go with the next JOIN only,
  /// and only to a gateway that supports presence.
  void joinRoom(String groupId, {String? prevExit, int? prevAliveAt}) {
    if (_groupId != groupId) _riderCache.clear();
    if (_groupId != null && _groupId != groupId) _send({'type': 'LEAVE'});
    _groupId = groupId;
    if (prevExit != null) _joinExtras = {'prevExit': prevExit, 'prevAliveAt': ?prevAliveAt};
    if (isConnected) _sendJoin();
  }

  void _sendJoin() {
    final gid = _groupId;
    if (gid == null) return;
    final msg = <String, dynamic>{'type': 'JOIN', 'groupId': gid};
    final extras = _joinExtras;
    if (extras != null && supports(ProtocolFeatures.presence)) msg.addAll(extras);
    // 3.15: say what this app understands, on every JOIN, only to a gateway that has the safety network.
    if (supports(ProtocolFeatures.safetyNet)) msg['caps'] = List<String>.of(NetworkConstants.clientCaps);
    // Round 8: RU2 position batches only from a gateway that offers 'pos2' (older gateways never see the cap).
    if (pos2Active) msg['caps'] = <String>[...((msg['caps'] as List<String>?) ?? const <String>[]), Pos2Codec.feature];
    // v3.57.4: this app confirms a group SOS it received (SOS_SEEN) and understands SOS_SEEN_BY.
    if (supports(ProtocolFeatures.sosSeen)) msg['caps'] = <String>[...((msg['caps'] as List<String>?) ?? const <String>[]), ProtocolFeatures.sosSeen];
    // v3.58.2: Calm Alerts capability ('calm1').
    if (supports(ProtocolFeatures.calmAlerts)) msg['caps'] = <String>[...((msg['caps'] as List<String>?) ?? const <String>[]), ProtocolFeatures.calmAlerts];
    // v3.62: this app always asks before a seat change while seatChangeApproval is on ('seat2'); without it the gateway
    // treats a PILLION_SEAT as coming from an older app and keeps the 3.55 instant seat. 7 caps at most (the gateway keeps 8).
    if (supports(ProtocolFeatures.safetyNet)) msg['caps'] = <String>[...((msg['caps'] as List<String>?) ?? const <String>[]), 'seat2'];
    if (_send(msg)) _joinExtras = null;
  }

  void leaveRoom({bool leaveConvoy = false}) {
    _joinExtras = null;
    _riderCache.clear();
    if (_groupId == null) return;
    _send({'type': 'LEAVE', 'leaveConvoy': leaveConvoy});
    _groupId = null;
  }

  /// Tells the gateway this close is on purpose (APP_CLOSED, SIGN_OUT or LEFT), so the
  /// group sees "App closed" instead of "No signal". Only to a gateway that supports it.
  bool sendBye(String reason) {
    if (!supports(ProtocolFeatures.presence)) return false;
    return _send({'type': 'BYE', 'reason': reason});
  }

  // ------------------------------------------------------------- sending
  /// Sends a JSON command for the current room. Silently dropped when offline.
  bool send(Map<String, dynamic> message) => _send(message);

  /// Sends a voice packet (binary). Group streams drop outside a room; FRIENDS/NEARBY allow cross-ride solo TX.
  void sendVoice(int kind, Map<String, dynamic> header, [Uint8List? payload]) {
    final ch = header['channel']?.toString().toUpperCase();
    final isCross = ch == 'FRIENDS' || ch == 'NEARBY';
    if (!isConnected || (_groupId == null && !isCross)) return;
    final h = utf8.encode(jsonEncode(header));
    final out = Uint8List(3 + h.length + (payload?.length ?? 0));
    out[0] = kind;
    out[1] = (h.length >> 8) & 0xff;
    out[2] = h.length & 0xff;
    out.setRange(3, 3 + h.length, h);
    if (payload != null) out.setRange(3 + h.length, out.length, payload);
    try {
      _channel?.sink.add(out);
      onVoiceBytes?.call(out.length, tx: true);
    } catch (e) {
      debugPrint('ws sendVoice note: $e');
    }
  }

  bool _send(Map<String, dynamic> message) {
    if (!isConnected) return false;
    final sink = debugSink;
    if (sink != null) {
      sink(jsonEncode(message));
      return true;
    }
    try {
      _channel?.sink.add(jsonEncode(message));
      return true;
    } catch (e) {
      debugPrint('ws send note: $e');
      return false;
    }
  }

  /// Sends a compact 24-byte binary telemetry frame (REQ-06) if connected.
  bool sendBinaryTelemetry({
    required int timestampMs,
    required double lat,
    required double lng,
    required double speedKmh,
    required double heading,
    required int batteryLevel,
    required bool isCharging,
    required int usableFuelKm,
    required bool stopped,
    required bool offRoute,
    required bool sos,
    required bool tunnel,
    int sequence = 0,
  }) {
    if (!isConnected || _groupId == null) return false;
    final data = ByteData(24);
    data.setUint8(0, 0x10); // Frame type TELEMETRY_V2
    data.setUint32(1, timestampMs & 0xFFFFFFFF, Endian.big);
    data.setInt32(5, (lat * 1e6).round(), Endian.big);
    data.setInt32(9, (lng * 1e6).round(), Endian.big);
    data.setUint16(13, (speedKmh * 10).round().clamp(0, 65535), Endian.big);
    data.setUint16(15, (heading * 10).round().clamp(0, 3600), Endian.big);
    final bat = (batteryLevel.clamp(0, 100)) | (isCharging ? 0x80 : 0);
    data.setUint8(17, bat);
    data.setUint8(18, (usableFuelKm ~/ 2).clamp(0, 255));
    var flags = 0;
    if (stopped) flags |= 0x01;
    if (offRoute) flags |= 0x02;
    if (sos) flags |= 0x04;
    if (tunnel) flags |= 0x08;
    data.setUint8(19, flags);
    data.setUint32(20, sequence & 0xFFFFFFFF, Endian.big);

    final bytes = data.buffer.asUint8List();
    final sink = debugSink;
    if (sink != null) {
      sink(jsonEncode({'type': 'BINARY_TELEMETRY', 'bytes': bytes.length}));
      return true;
    }
    try {
      _channel?.sink.add(bytes);
      return true;
    } catch (e) {
      debugPrint('ws sendBinaryTelemetry note: $e');
      return false;
    }
  }

  // ------------------------------------------------------------ internals
  /// 3.55 diagnostics: when the current connect started and when the socket was last connected.
  int _openedAt = 0;
  int _connectedAt = 0;

  void _open() {
    if (!_wantConnection || _token == null || _refused) return;
    _closeChannel();
    _setState(RealtimeState.connecting);
    _openedAt = DateTime.now().millisecondsSinceEpoch;
    DiagLog.debug(DiagCat.realtime, 'connect_start', {'inRide': _groupId != null});
    final hook = debugOnOpen;
    if (hook != null) {
      hook();
      return;
    }
    try {
      // Round 4: the token is the first message (never in the URL, so no proxy or access log sees it). A gateway
      // from before round 4 refuses a socket without ?token=; then this phone uses the URL once more (see onDone).
      final inUrl = _authInUrl;
      final uri = Uri.parse(wsAuthInUrl(AppConfig.wsUrl, inUrl ? _token : null));
      final ch = WebSocketChannel.connect(uri);
      _channel = ch;
      if (!inUrl) {
        try {
          ch.sink.add(jsonEncode(wsAuthMessage(_token!)));
        } catch (_) {/* the close handler reconnects */}
      }
      final seq = ++_channelSeq;
      _helloOnChannel = false;
      _readyOnChannel = false;
      _failureNoted = false;
      ch.ready.then((_) {
        if (seq == _channelSeq) _readyOnChannel = true;
      }, onError: (Object e) {
        if (seq != _channelSeq || _failureNoted) return;
        _failureNoted = true;
        _noteConnectFailure(classify(e));
      });
      _sub = ch.stream.listen(_onData, onError: (Object e) {
        DiagLog.info(DiagCat.realtime, 'socket_error', {'type': e.runtimeType.toString()});
        _scheduleReconnect();
      }, onDone: () {
        if (seq == _channelSeq) {
          DiagLog.info(DiagCat.realtime, 'closed', {
            'code': ch.closeCode, 'beforeHello': !_helloOnChannel, 'inRide': _groupId != null,
            'upMs': _connectedAt == 0 || !_helloOnChannel ? 0 : DateTime.now().millisecondsSinceEpoch - _connectedAt,
          });
        }
        // Connected at the TCP/TLS level, then closed before HELLO: the server is not answering properly.
        if (seq == _channelSeq && _readyOnChannel && !_helloOnChannel && !_failureNoted && ch.closeCode != closeSignedOut && ch.closeCode != closeAccountRefused) {
          _failureNoted = true;
          _noteConnectFailure(LinkProblem.serverUnreachable);
        }
        // Round 4 fallback: an older gateway closed a first-message socket before HELLO ("Unauthorized"): retry with
        // the token in the URL (old protocol) instead of treating it as a sign-out.
        if (seq == _channelSeq && !inUrl && !_helloOnChannel && shouldRetryAuthInUrl(ch.closeCode, ch.closeReason)) {
          _authInUrl = true;
          _scheduleReconnect();
          return;
        }
        if (seq == _channelSeq && _helloOnChannel && inUrl) _authInUrl = false;
        final outcome = closeOutcome(ch.closeCode);
        if (!outcome.reconnect) {
          _refused = true;
          _reconnectTimer?.cancel();
          _staleTimer?.cancel();
          _closeChannel();
          _setState(RealtimeState.disconnected);
        }
        if (outcome.authRejected) onAuthRejected?.call();
        if (outcome.reconnect) _scheduleReconnect();
      }, cancelOnError: true);
      _lastMessageAt = DateTime.now();
      _staleTimer?.cancel();
      _lastKeepAlivePingAt = DateTime.fromMillisecondsSinceEpoch(0);
      _staleTimer = Timer.periodic(LinkKeepAlive.checkEvery, (_) {
        // v3.64 (lib/domain/net/link_keepalive.dart): the gateway's heartbeat is a protocol ping the app never
        // sees, so a quiet link is asked for a PONG; a silent one is given up after 50 s in a ride (was 100 s).
        final now = DateTime.now();
        // v3.64 B6: a PING unanswered for 20 s counts as a 20 s round trip and frees the next probe.
        if (_pingSentAt > 0 && now.millisecondsSinceEpoch - _pingSentAt > 20000) {
          slowLink.addTimeout(now.millisecondsSinceEpoch - _pingSentAt);
          _pingSentAt = 0;
        }
        final silentMs = now.difference(_lastMessageAt).inMilliseconds;
        final step = LinkKeepAlive.decide(
          connected: isConnected,
          inRide: _groupId != null,
          silentMs: silentMs,
          sinceLastPingMs: now.difference(_lastKeepAlivePingAt).inMilliseconds,
        );
        if (step == KeepAliveStep.ping) {
          _lastKeepAlivePingAt = now;
          _sendPing();
        } else if (step == KeepAliveStep.none && isConnected && _groupId != null && _pingSentAt == 0 &&
            now.difference(_lastRttProbeAt) >= _rttProbeEvery) {
          // v3.64 B6: one tiny PING a minute in a ride measures the round trip (about 60 bytes a minute).
          _lastRttProbeAt = now;
          _sendPing();
        } else if (step == KeepAliveStep.reconnect) {
          if (_pingSentAt > 0) slowLink.addTimeout(now.millisecondsSinceEpoch - _pingSentAt);
          DiagLog.warn(DiagCat.realtime, 'stale_link', {'silentS': silentMs ~/ 1000, 'inRide': _groupId != null});
          _scheduleReconnect();
        }
      });
    } catch (e) {
      debugPrint('ws connect note: $e');
      DiagLog.warn(DiagCat.realtime, 'connect_error', {'type': e.runtimeType.toString()});
      _scheduleReconnect();
    }
  }

  // Round 7 (faster safety response): text frames pass through one sequencer. A small frame with
  // nothing waiting is decoded and handled at once, exactly as before. A big frame (96 KB or
  // more: the snapshot or position batch of a very large group; smaller ones decode in a
  // millisecond or two) is decoded off the UI thread, and while frames wait, alert frames are
  // handled before waiting position frames, never ahead of a snapshot or any other ordered frame.
  static const Set<String> _alertFrames = {
    'ALERT', 'ALERT_RESOLVED', 'EMERGENCY_UPDATE', 'SOS_RESPONSE', 'WAIT_REQUESTS', 'ASSIST_REQUEST', 'ASSIST_UPDATE', 'ASSIST_CLOSED', 'HAZARD', 'HAZARD_CLEAR',
  };
  static const Set<String> _positionFrames = {'RIDER_UPDATE', 'RIDER_UPDATES', 'RU2'};

  static Map<String, dynamic>? _decodeFrame(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  late final InboundFrameSequencer<Map<String, dynamic>> _frames = InboundFrameSequencer<Map<String, dynamic>>(
    laneOfType: (t) => _alertFrames.contains(t) ? FrameLane.alert : (_positionFrames.contains(t) ? FrameLane.position : FrameLane.ordered),
    decodeSmall: _decodeFrame,
    decodeBig: (raw) => compute(_decodeFrame, raw),
    deliver: _onJson,
    bigBytes: 96 * 1024,
  );

  void _onData(dynamic data) {
    _lastMessageAt = DateTime.now();
    if (data is String) {
      _frames.add(data);
      return;
    }
    _onBinary(data);
  }

  void _onJson(Map<String, dynamic> msg) {
    {
      final type = msg['type']?.toString();
      if (type == 'HELLO') {
        // Not in a ride: the server has this phone back. In a ride that is the SNAPSHOT (below).
        if (_groupId == null) _policy.reset();
        _helloOnChannel = true;
        _connectedAt = DateTime.now().millisecondsSinceEpoch;
        // v3.64 B18: how long the group could not see this phone; a new link starts a new RTT history.
        if (_lostAt > 0) PerfStats.instance.add('reconnect', _connectedAt - _lostAt);
        _lostAt = 0;
        _pingSentAt = 0;
        slowLink.reset();
        DiagLog.info(DiagCat.realtime, 'connected', {'ms': _openedAt == 0 ? -1 : _connectedAt - _openedAt, 'inRide': _groupId != null});
        final f = msg['features'];
        _features = f is List ? <String>{for (final x in f) x.toString()} : const <String>{};
        _unreachableFailures = 0;
        final linkChanged = _linkProblem != LinkProblem.none;
        final wasConnected = isConnected;
        _linkProblem = LinkProblem.none;
        _setState(RealtimeState.connected);
        if (linkChanged && wasConnected) notifyListeners();
        if (_groupId != null) _sendJoin();
        if (_adminMode) _send({'type': 'ADMIN_SUBSCRIBE'});
        return;
      }
      if (type == 'PONG') {
        if (_pingSentAt > 0) {
          final rtt = DateTime.now().millisecondsSinceEpoch - _pingSentAt;
          _pingSentAt = 0;
          PerfStats.instance.add('link_rtt', rtt);
          if (slowLink.addRtt(rtt)) DiagLog.info(DiagCat.realtime, 'slow_link', {'on': slowLink.slow, 'rttMs': slowLink.smoothedMs});
        }
        return;
      }
      if (type == 'RECONNECT') {
        final d = msg['delayMs'];
        _onServerMove(d is num ? d.toInt() : int.tryParse('${d ?? ''}'));
        return;
      }
      // v3.56: several riders' positions in one frame (the gateway sends it only
      // because JOIN announced 'posbatch1'). Handed on as ordinary RIDER_UPDATE
      // events, so every listener stays as it was.
      if (type == 'RIDER_UPDATES') {
        if (_groupId == null) return;
        final list = msg['riders'];
        if (list is! List) return;
        for (final r in list) {
          if (r is Map) {
            _riderCache.put(r);
            _events.add(<String, dynamic>{'type': 'RIDER_UPDATE', 'rider': Map<String, dynamic>.from(r), 'ts': msg['ts']});
          }
        }
        return;
      }
      // Round 8 'pos2': compact telemetry for riders this phone already knows, merged into full rider maps and handed
      // on as ordinary RIDER_UPDATE events (every listener stays as it was). Unknown riders wait for the next SNAPSHOT.
      if (type == 'RU2') {
        if (_groupId == null) return;
        for (final r in _riderCache.applyRu2(msg)) {
          _events.add(<String, dynamic>{'type': 'RIDER_UPDATE', 'rider': r, 'ts': msg['ts']});
        }
        return;
      }
      // Room-scoped events carry no groupId by design (the socket is bound to a
      // room server-side). Drop them if we have since left the room.
      const roomScoped = {
        'SNAPSHOT', 'RIDER_UPDATE', 'RIDER_LEFT', 'MESSAGE', 'ALERT', 'ALERT_RESOLVED', 'STOPS',
        'WAIT_REQUESTS', 'CONFIG', 'TRIP_STATUS', 'TRIP_SCHEDULE', 'DISSOLVED', 'VOICE_BUSY',
        'TIMELINE', 'TIMELINE_UPDATE', 'TIMELINE_BATCH', 'REPORT_READY',
        'WEATHER_UPDATE', // v3.64 route weather (#53)
        'SOS_RESPONSE', 'PRESENCE', 'ROSTER_CHANGED',
        'MIC_STATUS',
        // 3.15 safety and discovery networks.
        'EMERGENCY_UPDATE', 'ASSIST_REQUEST', 'ASSIST_UPDATE', 'ASSIST_CLOSED', 'HAZARD', 'HAZARD_CLEAR', 'DISCOVERY', 'WAVED',
      };
      if (roomScoped.contains(type) && _groupId == null) return;
      if (type == 'SNAPSHOT' && msg['convoy'] is Map && msg['convoy']['groupId'] != _groupId) return;
      // Back in the ride (JOIN answered): the next drop starts with the quick retry again.
      if (type == 'SNAPSHOT') _policy.reset();
      // Round 8: keep the full riders for RU2 merges.
      if (type == 'SNAPSHOT' && msg['convoy'] is Map) _riderCache.putSnapshot((msg['convoy'] as Map)['riders']);
      if (type == 'RIDER_UPDATE' && msg['rider'] is Map) _riderCache.put(msg['rider'] as Map);
      if (type == 'RIDER_LEFT' && msg['userId'] != null) _riderCache.remove(msg['userId'].toString());
      if (_events.isClosed) return;
      _events.add(msg);
      return;
    }
  }

  void _onBinary(dynamic data) {
    if (data is List<int>) {
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      if (bytes.isNotEmpty && bytes[0] == 0x10) {
        if (_groupId == null) return;
        final telemetryMsg = _decodeBinaryTelemetry(bytes);
        if (telemetryMsg != null) _events.add(telemetryMsg);
        return;
      }
      final pkt = _decodeVoice(bytes);
      if (pkt != null) {
        final ch = pkt.header['channel']?.toString().toUpperCase();
        final isCross = ch == 'FRIENDS' || ch == 'NEARBY';
        if (_groupId == null && !isCross) return;
        onVoiceBytes?.call(bytes.length, tx: false);
        _voice.add(pkt);
      }
    }
  }

  Map<String, dynamic>? _decodeBinaryTelemetry(Uint8List buf) {
    if (buf.length < 24) return null;
    final view = ByteData.sublistView(buf);
    final lat = view.getInt32(5, Endian.big) / 1e6;
    final lng = view.getInt32(9, Endian.big) / 1e6;
    final speedKmh = view.getUint16(13, Endian.big) / 10.0;
    final heading = view.getUint16(15, Endian.big) / 10.0;
    final batByte = view.getUint8(17);
    final batteryLevel = batByte & 0x7F;
    final isCharging = (batByte & 0x80) != 0;
    final fuelKm = view.getUint8(18) * 2;
    final flags = view.getUint8(19);
    final stopped = (flags & 0x01) != 0;
    final offRoute = (flags & 0x02) != 0;
    final sos = (flags & 0x04) != 0;
    final tunnel = (flags & 0x08) != 0;

    return {
      'type': 'RIDER_UPDATE',
      'rider': {
        'lat': lat,
        'lng': lng,
        'speedKmh': speedKmh,
        'heading': heading,
        'batteryLevel': batteryLevel,
        'isCharging': isCharging,
        'fuelKm': fuelKm,
        'stoppedSince': stopped ? DateTime.now().millisecondsSinceEpoch : 0,
        'statusReason': sos ? 'SOS' : (offRoute ? 'OFF_ROUTE' : null),
        'trackingConfidence': tunnel ? 'tunnelCoasting' : 'gpsFix',
      },
    };
  }

  VoicePacket? _decodeVoice(Uint8List buf) {
    if (buf.length < 3) return null;
    final kind = buf[0];
    final hl = (buf[1] << 8) | buf[2];
    if (hl > 2048 || buf.length < 3 + hl) return null;
    try {
      final header = Map<String, dynamic>.from(jsonDecode(utf8.decode(buf.sublist(3, 3 + hl))) as Map);
      return VoicePacket(kind, header, Uint8List.sublistView(buf, 3 + hl));
    } catch (_) {
      return null;
    }
  }

  /// An unexpected close or a failed connect: one reconnect is scheduled (never two sockets).
  /// The first retry is quick (300-1000 ms: a failed gateway's riders reach the backup at
  /// once), then backoff with full jitter capped at 10 s (see [ReconnectPolicy]).
  void _scheduleReconnect() {
    if (!_wantConnection || _refused) return;
    if (_reconnectTimer?.isActive == true) return;
    if (_lostAt == 0 && _helloOnChannel && _groupId != null) _lostAt = DateTime.now().millisecondsSinceEpoch; // v3.64 B18
    _closeChannel();
    _setState(RealtimeState.disconnected);
    final wait = _policy.nextAfterFailure();
    _lastReconnectDelay = wait;
    DiagLog.debug(DiagCat.realtime, 'reconnect_wait', {'ms': wait.inMilliseconds});
    _reconnectTimer = Timer(wait, _open);
  }

  /// The gateway asked this phone to move (RECONNECT: handback to the primary after a
  /// failover, or a planned shutdown): close now and come back to the same address after its
  /// delay plus a little jitter. No error, no "Offline", and not a failure for the backoff.
  /// The room and the JOIN extras are kept, so the re-JOIN follows the next HELLO as usual;
  /// the ride, the outbox and the screen stay as they are.
  void _onServerMove(int? delayMs) {
    if (!_wantConnection || _refused) return;
    _reconnectTimer?.cancel();
    _closeChannel();
    _serverMovePending = true;
    DiagLog.info(DiagCat.realtime, 'server_move', {'delayMs': delayMs});
    // At most the subtle "Reconnecting" state, never "Offline" or an error.
    _setState(RealtimeState.connecting);
    final wait = _policy.afterServerRequest(delayMs);
    _lastReconnectDelay = wait;
    _reconnectTimer = Timer(wait, () {
      _serverMovePending = false;
      _open();
    });
  }

  /// A sign that the network is back (the gateway answered an HTTP request, the app came back
  /// to the front): a socket waiting out its backoff is opened now. A no-op while connecting
  /// or connected (never a second socket) and during a move the server asked for; at most
  /// once every 2 s.
  /// v3.64 (4G / Wi-Fi handover): a sign the network changed or broke (an HTTP call failed) while this socket
  /// still looks connected. One PING now; no frame back within 8 s means a dead connection: reconnect at once
  /// instead of waiting for the 50 s keep-alive. At most one probe at a time; only in a ride.
  Timer? _probeTimer;
  void probeLinkNow() {
    if (!isConnected || _groupId == null || _probeTimer != null) return;
    final at = DateTime.now();
    _lastKeepAlivePingAt = at;
    _sendPing();
    _probeTimer = Timer(const Duration(seconds: 8), () {
      _probeTimer = null;
      if (!isConnected) return;
      if (!_lastMessageAt.isAfter(at)) {
        DiagLog.warn(DiagCat.realtime, 'probe_dead_link');
        _scheduleReconnect();
      }
    });
  }

  void retryNow() {
    if (!_wantConnection || _refused || _token == null || _serverMovePending) return;
    if (_state != RealtimeState.disconnected) return;
    final now = DateTime.now();
    if (now.difference(_lastNudgeAt) < const Duration(seconds: 2)) return;
    _lastNudgeAt = now;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _open();
  }

  /// Called on OS connectivity / transport handoff (e.g. Wi-Fi <-> 4G/5G or dead-zone recovery).
  /// Clears backoff delay to reconnect immediately if disconnected, or probes an active ride socket.
  void onNetworkChanged() {
    if (!_wantConnection || _refused || _token == null) return;
    if (_state == RealtimeState.disconnected) {
      if (!_serverMovePending) {
        _policy.reset();
        _lastNudgeAt = DateTime.fromMillisecondsSinceEpoch(0);
        retryNow();
      }
      return;
    }
    if (isConnected) {
      if (_groupId != null) {
        probeLinkNow();
      } else {
        _sendPing();
      }
    }
  }

  void _closeChannel() {
    // A late `ready` error of a closed channel must not touch the link state (or a disposed service).
    _channelSeq++;
    _sub?.cancel();
    _sub = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _setState(RealtimeState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _probeTimer = null;
    disconnect();
    _events.close();
    _voice.close();
    super.dispose();
  }
}
