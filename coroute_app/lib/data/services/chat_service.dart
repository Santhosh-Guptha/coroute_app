import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../domain/chat/chat_names.dart';
import '../../domain/chat/chat_rules.dart';
import '../../domain/notify/notice_dedupe.dart';
import 'api_client.dart';
import '../../domain/net/offline_policy.dart'; // v3.57.8 offline sync
import 'feature_flags_service.dart';
import 'realtime_service.dart';
import '../../domain/net/resume_throttle.dart';

String? _avatar(Object? v) {
  final s = v?.toString() ?? '';
  return s.startsWith('/api/avatars/') ? s : null;
}

int _i(Object? v) => v is num ? v.toInt() : 0;

/// One chat in the list (GET /chats): a friend, a community or (v3.64) a planned trip.
@immutable
class ChatSummary {
  final String chatId;
  final String kind; // 'dm' | 'crew' | 'trip'
  final String title;
  final String subtitle;
  final String? avatarUrl;
  final int lastAt;
  final String lastPreview;
  final bool lastMine;
  final int unread;
  final String? crewId;

  /// v3.64 the planned trip of a trip chat (kind 'trip').
  final String? tripId;

  /// v3.62 a direct chat's short display name (gateway `displayName`; '' from older gateways).
  final String displayName;
  const ChatSummary({
    required this.chatId,
    required this.kind,
    required this.title,
    this.subtitle = '',
    this.displayName = '',
    this.avatarUrl,
    this.lastAt = 0,
    this.lastPreview = '',
    this.lastMine = false,
    this.unread = 0,
    this.crewId,
    this.tripId,
  });
  bool get isCommunity => kind == 'crew';
  bool get isTrip => kind == 'trip';

  /// v3.62 privacy fix: the row's main label. Direct chats show the friend's short display name, never the
  /// username in [title]; crew and trip chats their name.
  String get label => kind == 'dm' ? ChatNames.dm(displayName: displayName, subtitle: subtitle) : title;
  factory ChatSummary.fromJson(Map m) => ChatSummary(
        chatId: m['chatId']?.toString() ?? '',
        kind: m['kind']?.toString() ?? 'dm',
        title: m['title']?.toString() ?? '',
        subtitle: m['subtitle']?.toString() ?? '',
        displayName: m['displayName']?.toString() ?? '',
        avatarUrl: _avatar(m['avatarUrl']),
        lastAt: _i(m['lastAt']),
        lastPreview: m['lastPreview']?.toString() ?? '',
        lastMine: m['lastMine'] == true,
        unread: _i(m['unread']),
        crewId: m['crewId']?.toString(),
        tripId: m['tripId']?.toString(),
      );
}

/// One text message. [pending] = sent from this phone and not confirmed yet.
@immutable
class ChatMessage {
  final String messageId;
  final String chatId;
  final String text;
  final int at;
  final bool mine;
  final String fromUsername;
  final String fromName;
  final String? fromAvatar;
  final String? clientId;
  final bool pending;
  final bool failed;

  /// v3.64 the trip host's "Message riders" announcement, kept in the trip chat.
  final bool announcement;
  const ChatMessage({
    required this.messageId,
    required this.chatId,
    required this.text,
    required this.at,
    required this.mine,
    this.fromUsername = '',
    this.fromName = '',
    this.fromAvatar,
    this.clientId,
    this.pending = false,
    this.failed = false,
    this.announcement = false,
  });
  factory ChatMessage.fromJson(Map m) {
    final from = m['from'] is Map ? m['from'] as Map : const {};
    return ChatMessage(
      messageId: m['messageId']?.toString() ?? '',
      chatId: m['chatId']?.toString() ?? '',
      text: m['text']?.toString() ?? '',
      at: _i(m['at']),
      mine: m['mine'] == true,
      fromUsername: from['username']?.toString() ?? '',
      fromName: from['displayName']?.toString() ?? '',
      fromAvatar: _avatar(from['avatarUrl']),
      clientId: m['clientId']?.toString(),
      announcement: m['announcement'] == true,
    );
  }
  ChatMessage copyWith({String? messageId, int? at, bool? pending, bool? failed}) => ChatMessage(
        messageId: messageId ?? this.messageId,
        chatId: chatId,
        text: text,
        at: at ?? this.at,
        mine: mine,
        fromUsername: fromUsername,
        fromName: fromName,
        fromAvatar: fromAvatar,
        clientId: clientId,
        pending: pending ?? this.pending,
        failed: failed ?? this.failed,
        announcement: announcement,
      );

  /// v3.62 privacy fix: the writer line in group chats, the short display name, never [fromUsername].
  String get senderLabel => ChatNames.person(fromName);
}

/// The header facts of an open chat (GET /chats/:id/messages `chat`).
@immutable
class ChatMeta {
  final String chatId;
  final String kind;
  final String title;
  final bool canSend;
  final String? closedReason;
  final int? chatMembersMax;
  final String? crewId;
  final String? username;

  /// v3.64 trip chat: the planned trip, and whether I am its host / co-host (may delete any message).
  final String? tripId;
  final bool canModerate;

  /// v3.62 a direct chat's short display name (gateway `displayName`), and the riders of a crew / trip chat
  /// (gateway `memberCount`; null when not sent) for the "Crew chat · N riders" line.
  final String displayName;
  final int? memberCount;
  const ChatMeta({required this.chatId, required this.kind, required this.title, this.canSend = true, this.closedReason, this.chatMembersMax, this.crewId, this.username,
      this.tripId, this.canModerate = false, this.displayName = '', this.memberCount});
  factory ChatMeta.fromJson(Map m) => ChatMeta(
        chatId: m['chatId']?.toString() ?? '',
        kind: m['kind']?.toString() ?? 'dm',
        title: m['title']?.toString() ?? '',
        canSend: m['canSend'] != false,
        closedReason: m['closedReason']?.toString(),
        chatMembersMax: m['chatMembersMax'] is num ? (m['chatMembersMax'] as num).toInt() : null,
        crewId: m['crewId']?.toString(),
        username: m['username']?.toString(),
        tripId: m['tripId']?.toString(),
        canModerate: m['canModerate'] == true,
        displayName: m['displayName']?.toString() ?? '',
        memberCount: m['memberCount'] is num ? (m['memberCount'] as num).toInt() : null,
      );

  /// Why I cannot write here, in plain words (null when I can).
  String? get closedLine => ChatRules.closedLine(canSend: canSend, reason: closedReason, membersMax: chatMembersMax);
}

/// v3.60 chat with friends and communities (gateway/src/chat.js): text only, kept 90 days.
///
/// The Messages badge counts unread chat messages only; ride alerts never count here (they have their own
/// Alerts badge). While I am on a ride the gateway sends no chat push and this service shows no notice; the
/// messages are waiting when the ride ends.
class ChatService extends ChangeNotifier {
  ChatService(this._api, {RealtimeService? realtime, bool autoStart = true, this.isRiding}) : _rt = realtime {
    if (autoStart) start();
  }

  static const String friendFlag = 'friendChat';
  static const String communityFlag = 'communityChat';
  static const int keepDays = 90;
  static const int textMax = 1000;

  final ApiClient _api;
  final RealtimeService? _rt;

  /// True while this rider is on a ride (no chat notices then). Set by the app shell.
  bool Function()? isRiding;
  StreamSubscription<Map<String, dynamic>>? _sub;
  AppLifecycleListener? _lifecycle;
  final ResumeThrottle _resumeGate = ResumeThrottle(); // v3.62 QA
  final StreamController<ChatMessage> _incoming = StreamController<ChatMessage>.broadcast();
  final StreamController<(String, String)> _deleted = StreamController<(String, String)>.broadcast();
  bool _started = false;
  bool _disposed = false;
  bool _hadToken = false;
  final _rand = Random();

  List<ChatSummary> _chats = const [];
  int _unread = 0;
  bool _loaded = false;
  String? _openChatId;
  String? _lastNotice;

  List<ChatSummary> get chats => _chats;

  /// The chat open on screen (null: none). A push for it shows nothing.
  String? get openChatId => _openChatId;

  /// True while riding: chat notices stay quiet.
  bool get quiet => isRiding?.call() ?? false;
  bool get loaded => _loaded;

  /// Unread chat messages (friends + communities). Not ride alerts.
  int get unread => (FeatureFlagsService.on(friendFlag) || FeatureFlagsService.on(communityFlag)) ? _unread : 0;

  /// New messages for the open chat screen.
  Stream<ChatMessage> get incoming => _incoming.stream;
  Stream<(String chatId, String messageId)> get deleted => _deleted.stream;

  /// "Anu: see you at 6" for a toast when a message arrives on another screen (cleared on read).
  String? takeNotice() {
    final n = _lastNotice;
    _lastNotice = null;
    return n;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start() {
    if (_started) return;
    _started = true;
    _hadToken = _api.hasToken;
    _sub = _rt?.events.listen(_onEvent);
    _api.addListener(_onApiChanged);
    // v3.57.8 offline sync: queued messages were sent: reload the lists.
    _offlineSub = _api.offline?.reconnected.listen((_) => refresh());
    try {
      // v3.62 QA: at most one resume refresh per 30 s (a dialog loop made a 429 storm).
      _lifecycle = AppLifecycleListener(onResume: () {
        if (_resumeGate.allow()) refresh().ignore();
      });
    } catch (_) {}
    if (_api.hasToken) refresh();
  }

  void _onApiChanged() {
    final has = _api.hasToken;
    if (has && !_hadToken) refresh();
    if (!has && _hadToken) {
      _chats = const [];
      _unread = 0;
      _loaded = false;
      _notify();
    }
    _hadToken = has;
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type']?.toString();
    if (type == 'CHAT_DELETED') {
      final c = e['chatId']?.toString() ?? '';
      final m = e['messageId']?.toString() ?? '';
      if (!_deleted.isClosed) _deleted.add((c, m));
      return;
    }
    if (type != 'CHAT_MESSAGE' || e['message'] is! Map) return;
    final msg = ChatMessage.fromJson(e['message'] as Map);
    final fresh = NoticeDedupe.shared.firstTime(e['eventId']);
    if (!_incoming.isClosed) _incoming.add(msg);
    if (msg.chatId == _openChatId) {
      markRead(msg.chatId);
      return;
    }
    // Riding: count it, never announce it.
    if (fresh && !(isRiding?.call() ?? false)) {
      // v3.62 privacy fix (owner, 5 Dec 2026): the writer's short display name, never the username.
      final who = msg.senderLabel;
      final crew = e['crewName']?.toString();
      _lastNotice = crew == null ? '$who: ${e['preview'] ?? ''}' : '$who in $crew: ${e['preview'] ?? ''}';
    }
    _unread++;
    _notify();
    refresh();
  }

  /// The chat screen of [chatId] is open (null: closed): its messages count as read.
  void setOpen(String? chatId) {
    _openChatId = chatId;
    if (chatId != null) markRead(chatId);
  }

  Future<void> refresh() async {
    if (_disposed || !_api.hasToken) return;
    if (!FeatureFlagsService.on(friendFlag) && !FeatureFlagsService.on(communityFlag)) return;
    try {
      final res = await _api.get('/chats');
      if (res is! Map) return;
      _chats = res['chats'] is List ? (res['chats'] as List).whereType<Map>().map(ChatSummary.fromJson).toList() : const [];
      _unread = _i(res['unread']);
      _loaded = true;
      _notify();
    } catch (e) {
      debugPrint('Chats not refreshed: $e');
    }
  }

  /// Opens (or finds) the chat with a friend. Returns (chatId, error).
  Future<(String?, String?)> openWith(String username) async {
    try {
      final res = await _api.post('/chats/dm', {'username': username});
      final c = res is Map && res['chat'] is Map ? res['chat'] as Map : const {};
      return (c['chatId']?.toString(), null);
    } on ApiException catch (e) {
      return (null, e.message);
    } catch (_) {
      return (null, 'Could not reach CoRoute. Try again.');
    }
  }

  /// A page of messages, oldest first. [before] = load older than this time.
  Future<(ChatMeta, List<ChatMessage>, bool)> messages(String chatId, {int before = 0}) async {
    final res = await _api.get('/chats/${Uri.encodeComponent(chatId)}/messages${before > 0 ? '?before=$before' : ''}');
    final m = res is Map ? res : const {};
    final meta = ChatMeta.fromJson(m['chat'] is Map ? m['chat'] as Map : {'chatId': chatId});
    final list = m['messages'] is List ? (m['messages'] as List).whereType<Map>().map(ChatMessage.fromJson).toList() : <ChatMessage>[];
    // v3.57.8 offline sync: my messages still waiting on the phone are shown at the end, marked as pending.
    if (before == 0) {
      final have = {for (final x in list) if (x.clientId != null) x.clientId};
      for (final w in _api.offline?.pendingFor('/chats/${Uri.encodeComponent(chatId)}/messages') ?? const []) {
        final b = w.body ?? const {};
        final cid = '${b['clientId'] ?? ''}';
        if (cid.isNotEmpty && have.contains(cid)) continue;
        list.add(ChatMessage(messageId: 'local_$cid', chatId: chatId, text: '${b['text'] ?? ''}', at: w.createdAt, mine: true, clientId: cid.isEmpty ? null : cid, pending: true));
      }
    }
    return (meta, list, m['more'] == true);
  }

  String newClientId() => 'c${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36)}';

  /// Sends a text. Returns the confirmed message, or throws ApiException.
  Future<ChatMessage> send(String chatId, String text, {required String clientId}) async {
    final res = await _api.post('/chats/${Uri.encodeComponent(chatId)}/messages', {'text': text, 'clientId': clientId});
    // v3.57.8 offline sync: no internet: the message waits on the phone (shown as pending) and is sent later.
    if (OfflinePolicy.isQueued(res)) {
      return ChatMessage(messageId: 'local_$clientId', chatId: chatId, text: text, at: DateTime.now().millisecondsSinceEpoch, mine: true, clientId: clientId, pending: true);
    }
    final m = res is Map && res['message'] is Map ? res['message'] as Map : const {};
    refresh();
    return ChatMessage.fromJson(m);
  }

  Future<void> markRead(String chatId) async {
    final i = _chats.indexWhere((c) => c.chatId == chatId);
    if (i >= 0 && _chats[i].unread > 0) {
      _unread = max(0, _unread - _chats[i].unread);
      final c = _chats[i];
      _chats = [..._chats]..[i] = ChatSummary(chatId: c.chatId, kind: c.kind, title: c.title, subtitle: c.subtitle, avatarUrl: c.avatarUrl, lastAt: c.lastAt, lastPreview: c.lastPreview, lastMine: c.lastMine, crewId: c.crewId, tripId: c.tripId);
      _notify();
    }
    try {
      await _api.post('/chats/${Uri.encodeComponent(chatId)}/read', {'at': DateTime.now().millisecondsSinceEpoch});
    } catch (_) {}
  }

  Future<String?> deleteMessage(String chatId, String messageId) async {
    try {
      await _api.delete('/chats/${Uri.encodeComponent(chatId)}/messages/${Uri.encodeComponent(messageId)}');
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach CoRoute. Try again.';
    }
  }

  /// v3.64 reports someone else's message (reason: a [chatReportReasons] id). Null = sent, else the error text.
  Future<String?> reportMessage(String chatId, String messageId, String reason) async {
    try {
      await _api.post('/chats/${Uri.encodeComponent(chatId)}/messages/${Uri.encodeComponent(messageId)}/report', {'reason': reason});
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach CoRoute. Try again.';
    }
  }

  StreamSubscription<void>? _offlineSub;

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _offlineSub?.cancel();
    _lifecycle?.dispose();
    _incoming.close();
    _deleted.close();
    _api.removeListener(_onApiChanged);
    super.dispose();
  }
}
