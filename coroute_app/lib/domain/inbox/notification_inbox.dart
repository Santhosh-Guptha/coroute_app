/// v3.62 Notifications centre (owner, 4 Dec 2026: "alerts and notifications are different"). Pure Dart.
///
///  * **Alerts** are live safety and ride events during a ride: cockpit cards and the Alerts list of the current
///    ride (lib/presentation/alerts/alerts_screen.dart). They ring and are never in this file.
///  * **Notifications** are everything outside the ride: invites, chats, clubs, trips, account and news. This file
///    turns what the app already knows (friend requests, club invites, ride invites, unread chats, trip
///    invitations, open polls) plus the pushes this phone saw into one list, grouped Today / Earlier, with
///    filters and read state. An SOS from your group appears here as well, after the fact (it still rang).
///
/// There is no server inbox: the gateway push log keeps no titles or bodies on purpose (gateway/src/push_log.js),
/// and a push Android showed while the app was closed and that nobody tapped never reaches Dart. So the logged
/// pushes are a partial history; the live sources (requests, invites, unread chats) are complete.
library;

import '../notify/notification_categories.dart';

/// The filter chips: All · Rides · Messages · Clubs · Safety.
enum InboxFilter { all, rides, messages, clubs, safety }

/// What an item is about (the filter it belongs to; [system] = account, plan, news: only under All).
enum InboxKind { rides, messages, clubs, safety, system }

/// Where tapping an item goes. The screen maps each one to an existing screen.
enum InboxTargetKind { friendRequests, clubInvites, clubPoll, rideInvite, chat, tripInvite, push }

class InboxTarget {
  const InboxTarget(this.kind, {this.id, this.title = '', this.pushType, this.payload = const {}});

  final InboxTargetKind kind;

  /// requestId / inviteId / crewId / chatId / tripId; null for a list screen.
  final String? id;
  final String title;

  /// For [InboxTargetKind.push]: the push type and its data (routed like a tapped notification).
  final String? pushType;
  final Map<String, String> payload;

  /// Same key for a live item and a logged push about the same thing, so a push is not listed twice.
  String get dedupeKey => switch (kind) {
        InboxTargetKind.friendRequests => 'friends',
        InboxTargetKind.clubInvites => 'clubInvites',
        InboxTargetKind.clubPoll => 'poll:$id',
        InboxTargetKind.rideInvite => 'rideInvite:$id',
        InboxTargetKind.chat => 'chat:$id',
        InboxTargetKind.tripInvite => 'trip:$id',
        InboxTargetKind.push => 'push:$pushType:$id',
      };
}

class InboxItem {
  const InboxItem({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
    required this.at,
    required this.target,
    this.needsAnswer = false,
  });

  /// Stable id for read state. A chat's id carries its last message time, so a new message is unread again.
  final String id;
  final InboxKind kind;
  final String title;
  final String body;

  /// Epoch ms (0 = unknown: sorted last, shown under Earlier).
  final int at;
  final InboxTarget target;

  /// A request or invite waiting for Accept / Decline.
  final bool needsAnswer;

  /// Safety items stay in the list (no swipe); they can still be marked read.
  bool get pinned => kind == InboxKind.safety;
}

/// The pushes whose subject is already a live item (friend request, club invite, ride invite, chat): the live
/// item is the one listed, never the push as well.
bool pushCoveredLive(String type) =>
    type == 'CHAT_MESSAGE' || type == 'FRIEND_REQUEST' || type == 'CREW_INVITE' || type == 'RIDE_INVITE';

/// The filter a push belongs to, from the same category map as Notification settings.
InboxKind kindOfPush(String type, {String? cat}) {
  switch (NotificationCategories.categoryOf(type, cat: cat)) {
    case 'safety':
      return InboxKind.safety;
    case 'rides':
      return InboxKind.rides;
    case 'messages':
      return InboxKind.messages;
    case 'social':
    case 'community':
    case 'reviews':
      return InboxKind.clubs;
    default:
      return InboxKind.system;
  }
}

/// v3.62 QA: a past group SOS / crash push ("SOS from…", "Crash alert for…") once no ride is active: its live card
/// went with the ride, so the row says "Ride ended" and opens nothing (during the ride it still opens the ride).
bool inboxRideEnded(InboxItem i, {required bool inRide}) =>
    !inRide && i.kind == InboxKind.safety && i.target.kind == InboxTargetKind.push;

bool inboxMatches(InboxItem i, InboxFilter f) => switch (f) {
      InboxFilter.all => true,
      InboxFilter.rides => i.kind == InboxKind.rides,
      InboxFilter.messages => i.kind == InboxKind.messages,
      InboxFilter.clubs => i.kind == InboxKind.clubs,
      InboxFilter.safety => i.kind == InboxKind.safety,
    };

/// One push this phone saw (in front, or tapped in the shade). Only what the list needs; stored on this phone
/// only, per rider, for [InboxLog.maxAge], and removed at sign-out.
class InboxRecord {
  const InboxRecord({required this.id, required this.type, this.cat, this.title = '', this.body = '', required this.at, this.payload = const {}});

  final String id;
  final String type;
  final String? cat;
  final String title;
  final String body;
  final int at;

  /// The route fields of the push (ids only: the keys [InboxLog.payloadKeys]).
  final Map<String, String> payload;

  Map<String, Object?> toJson() => {'id': id, 'type': type, 'cat': cat, 'title': title, 'body': body, 'at': at, 'p': payload};

  static InboxRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final type = raw['type']?.toString() ?? '';
    final at = raw['at'];
    if (id.isEmpty || type.isEmpty || at is! num) return null;
    final p = raw['p'];
    return InboxRecord(
      id: id,
      type: type,
      cat: raw['cat']?.toString(),
      title: raw['title']?.toString() ?? '',
      body: raw['body']?.toString() ?? '',
      at: at.toInt(),
      payload: p is Map ? {for (final e in p.entries) e.key.toString(): e.value.toString()} : const {},
    );
  }

  InboxItem toItem() => InboxItem(
        id: id,
        kind: kindOfPush(type, cat: cat),
        title: title.isNotEmpty ? title : body,
        body: title.isNotEmpty ? body : '',
        at: at,
        target: InboxTarget(InboxTargetKind.push, id: payload['eventId'] ?? id, title: title, pushType: type, payload: payload),
      );
}

class InboxLog {
  InboxLog._();

  static const Duration maxAge = Duration(days: 14);
  static const int maxRecords = 60;

  /// The push fields kept (routing ids and the event id). Never a location, a phone number or medical data.
  static const List<String> payloadKeys = [
    'eventId', 'type', 'cat', 'kind', 'groupId', 'alertId', 'tripId', 'chatId', 'crewId', 'inviteId', 'requestId', 'pollId', 'screen',
  ];

  /// The record for a push, or null for one that is not listed (no text, or covered by a live item).
  static InboxRecord? recordOf({required String type, required Map<String, String> payload, String title = '', String body = '', required int nowMs}) {
    if (type.isEmpty || pushCoveredLive(type)) return null;
    if (title.trim().isEmpty && body.trim().isEmpty) return null;
    final kept = <String, String>{for (final k in payloadKeys) if ((payload[k] ?? '').isNotEmpty) k: payload[k]!};
    final event = kept['eventId'];
    // A safety push and the same SOS seen on the ride socket (or its push twin) make one row: keyed by the alert.
    final alert = kept['alertId'];
    final safetyKey = alert != null && kindOfPush(type, cat: payload['cat']) == InboxKind.safety ? 'push:$type:$alert' : null;
    final id = safetyKey ?? 'push:${event ?? '$type:${kept['alertId'] ?? kept['tripId'] ?? kept['crewId'] ?? ''}:$nowMs'}';
    return InboxRecord(id: id, type: type, cat: payload['cat'], title: title.trim(), body: body.trim(), at: nowMs, payload: kept);
  }

  /// Adds [r] (a record with the same id replaces the old one), drops old ones and keeps the newest [maxRecords].
  static List<InboxRecord> add(List<InboxRecord> log, InboxRecord r, {required int nowMs}) =>
      prune([r, for (final x in log) if (x.id != r.id) x], nowMs: nowMs);

  static List<InboxRecord> prune(List<InboxRecord> log, {required int nowMs}) {
    final min = nowMs - maxAge.inMilliseconds;
    final kept = [for (final x in log) if (x.at >= min) x]..sort((a, b) => b.at.compareTo(a.at));
    return kept.length > maxRecords ? kept.sublist(0, maxRecords) : kept;
  }
}

/// Read state: ids marked read, and "Mark all read" as a time (everything at or before it is read).
///
/// An item waiting for an answer ([InboxItem.needsAnswer]: a friend, club or trip request) is read by id only: one
/// created before the tap but loaded after it (a request the app had not fetched yet) stays unread.
class InboxReadState {
  const InboxReadState({this.readIds = const {}, this.allReadAt = 0});

  final Set<String> readIds;
  final int allReadAt;

  bool isRead(InboxItem i) => readIds.contains(i.id) || (!i.needsAnswer && i.at > 0 && i.at <= allReadAt);

  InboxReadState markRead(String id) => InboxReadState(readIds: {...readIds, id}, allReadAt: allReadAt);

  /// Every item listed now is read; ids older than the mark are no longer needed, except the ones waiting for an
  /// answer (read by id only).
  InboxReadState markAllRead(Iterable<InboxItem> items, {required int nowMs}) => InboxReadState(
        readIds: {for (final i in items) if (i.needsAnswer || i.at <= 0 || i.at > nowMs) i.id},
        allReadAt: nowMs,
      );

  Map<String, Object?> toJson() => {'ids': readIds.toList(), 'all': allReadAt};

  static InboxReadState fromJson(Object? raw) {
    if (raw is! Map) return const InboxReadState();
    final ids = raw['ids'];
    final all = raw['all'];
    return InboxReadState(
      readIds: ids is List ? {for (final x in ids) x.toString()} : const {},
      allReadAt: all is num ? all.toInt() : 0,
    );
  }
}

/// The list: live items first in time order with the logged pushes they do not cover, newest first.
List<InboxItem> mergeInbox({required List<InboxItem> live, required List<InboxRecord> log}) {
  final covered = {for (final i in live) i.target.dedupeKey};
  final out = <InboxItem>[
    ...live,
    for (final r in log)
      if (!covered.contains(_liveKeyOf(r))) r.toItem(),
  ];
  out.sort((a, b) => b.at.compareTo(a.at));
  return out;
}

String? _liveKeyOf(InboxRecord r) {
  final trip = r.payload['tripId'];
  if (trip != null && r.type == 'TRIP_INVITE') return 'trip:$trip';
  final crew = r.payload['crewId'];
  if (crew != null && r.type == 'POLL_CREATED') return 'poll:$crew';
  return null;
}

/// Today (since local midnight of [now]) and Earlier.
({List<InboxItem> today, List<InboxItem> earlier}) groupByDay(List<InboxItem> items, DateTime now) {
  final midnight = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
  return (
    today: [for (final i in items) if (i.at >= midnight) i],
    earlier: [for (final i in items) if (i.at < midnight) i],
  );
}

int unreadCount(Iterable<InboxItem> items, InboxReadState read) => items.where((i) => !read.isRead(i)).length;

/// "5 min ago", "2 h ago", "Yesterday", "3 days ago", "" for an unknown time.
String inboxAgo(int atMs, int nowMs) {
  if (atMs <= 0) return '';
  final d = Duration(milliseconds: nowMs - atMs);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'Yesterday';
  return '${d.inDays} days ago';
}
