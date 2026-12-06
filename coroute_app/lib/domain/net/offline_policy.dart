import 'dart:convert';

/// v3.57.8 offline sync (owner: "if internet is not available the data is not reflecting; save it on the phone and
/// update when internet comes again"). Pure Dart rules for the offline layer in ApiClient / OfflineSync:
///
///  * READS: answers of the rider's own data (trips, chats, crews, friends, expenses, profile...) are kept on the
///    phone; without internet the last saved answer is shown instead of an error. Personal fields (phone, e-mail,
///    emergency contact, medical) are removed before saving (those live in the encrypted profile store already).
///  * WRITES: changes the rider makes without internet (RSVP, checklist ticks, chat messages, expenses, profile,
///    reviews, votes...) wait in an encrypted queue on the phone, in order, and are sent when the internet is back,
///    each with an Idempotency-Key so the gateway never applies one twice (gateway src/idempotency.js). Repeated
///    changes to the same thing are folded (last answer wins / fields merged).
///  * NEVER queued here: sign-in, payments, admin, starting / joining / ending a ride, SOS, crash and emergency texts
///    (the live ride has its own socket outbox, track queue, pending SOS and native emergency text queue).
enum WriteMerge { append, lastWins, merge }

class OfflineWriteRule {
  /// What the rider sees in "Waiting to sync" ("Chat message", "Expense", ...).
  final String label;
  final WriteMerge merge;

  /// Writes with the same key are folded (lastWins / merge); '' for append.
  final String coalesceKey;
  const OfflineWriteRule(this.label, this.merge, [this.coalesceKey = '']);
}

enum PendingState { waiting, failed }

class PendingWrite {
  /// Also the Idempotency-Key (16-64 of A-Z a-z 0-9 _ -).
  final String id;
  final String userKey;
  final String method;
  final String path;
  final Map<String, dynamic>? body;
  final int createdAt;
  final int attempts;
  final int nextAt;
  final PendingState state;
  final String error;
  final String label;
  final String coalesceKey;
  final WriteMerge merge;

  const PendingWrite({
    required this.id,
    required this.userKey,
    required this.method,
    required this.path,
    this.body,
    required this.createdAt,
    this.attempts = 0,
    this.nextAt = 0,
    this.state = PendingState.waiting,
    this.error = '',
    this.label = 'Change',
    this.coalesceKey = '',
    this.merge = WriteMerge.append,
  });

  bool get failed => state == PendingState.failed;

  PendingWrite copyWith({Map<String, dynamic>? body, int? attempts, int? nextAt, PendingState? state, String? error, String? id, int? createdAt}) => PendingWrite(
        id: id ?? this.id,
        userKey: userKey,
        method: method,
        path: path,
        body: body ?? this.body,
        createdAt: createdAt ?? this.createdAt,
        attempts: attempts ?? this.attempts,
        nextAt: nextAt ?? this.nextAt,
        state: state ?? this.state,
        error: error ?? this.error,
        label: label,
        coalesceKey: coalesceKey,
        merge: merge,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'user': userKey,
        'method': method,
        'path': path,
        'body': ?body,
        'createdAt': createdAt,
        'attempts': attempts,
        'nextAt': nextAt,
        'state': state.name,
        if (error.isNotEmpty) 'error': error,
        'label': label,
        if (coalesceKey.isNotEmpty) 'ck': coalesceKey,
        'merge': merge.name,
      };

  static PendingWrite? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    final method = '${raw['method'] ?? ''}';
    final path = '${raw['path'] ?? ''}';
    if (!OfflinePolicy.keyRe.hasMatch(id) || !const {'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method) || !path.startsWith('/')) return null;
    int n(Object? v) => v is num ? v.toInt() : 0;
    return PendingWrite(
      id: id,
      userKey: '${raw['user'] ?? ''}',
      method: method,
      path: path,
      body: raw['body'] is Map ? Map<String, dynamic>.from(raw['body'] as Map) : null,
      createdAt: n(raw['createdAt']),
      attempts: n(raw['attempts']),
      nextAt: n(raw['nextAt']),
      state: raw['state'] == 'failed' ? PendingState.failed : PendingState.waiting,
      error: '${raw['error'] ?? ''}',
      label: '${raw['label'] ?? 'Change'}',
      coalesceKey: '${raw['ck'] ?? ''}',
      merge: WriteMerge.values.firstWhere((m) => m.name == raw['merge'], orElse: () => WriteMerge.append),
    );
  }
}

/// What to do with the gateway's answer to a replayed write.
enum ReplayOutcome { done, retryLater, failed }

class OfflinePolicy {
  OfflinePolicy._();

  static final RegExp keyRe = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

  /// Queue limits: items, body size, age.
  static const int maxQueue = 200;
  static const int maxBodyBytes = 16 * 1024;
  static const Duration maxAge = Duration(days: 7);

  /// Read cache limits.
  static const int maxCacheEntries = 400;
  static const int maxCacheBytes = 256 * 1024;
  static const Duration cacheMaxAge = Duration(days: 30);

  static final List<(String, RegExp, OfflineWriteRule Function(RegExpMatch))> _writes = [
    ('PATCH', RegExp(r'^/me$'), (_) => const OfflineWriteRule('Profile', WriteMerge.merge, 'me')),
    ('PUT', RegExp(r'^/me/push-prefs$'), (_) => const OfflineWriteRule('Notification settings', WriteMerge.merge, 'push-prefs')),
    ('PUT', RegExp(r'^/me/notification-prefs$'), (_) => const OfflineWriteRule('Notification settings', WriteMerge.merge, 'notification-prefs')),
    ('PATCH', RegExp(r'^/me/privacy$'), (_) => const OfflineWriteRule('Privacy settings', WriteMerge.merge, 'privacy')),
    ('PATCH', RegExp(r'^/me/privacy/public-stats$'), (_) => const OfflineWriteRule('Privacy settings', WriteMerge.lastWins, 'public-stats')),
    ('POST', RegExp(r'^/me/feedback$'), (_) => const OfflineWriteRule('Feedback', WriteMerge.append)),
    ('POST', RegExp(r'^/me/warnings/([^/]+)/ack$'), (m) => OfflineWriteRule('Notice read', WriteMerge.lastWins, 'warn:${m[1]}')),
    // Planned trips
    ('POST', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/rsvp$'), (m) => OfflineWriteRule('Trip answer', WriteMerge.lastWins, 'rsvp:${m[1]}')),
    ('PUT', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/checks$'), (m) => OfflineWriteRule('Checklist ticks', WriteMerge.merge, 'checks:${m[1]}')),
    ('PUT', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/checklist$'), (m) => OfflineWriteRule('Trip checklist', WriteMerge.lastWins, 'checklist:${m[1]}')),
    ('PUT', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/prefs$'), (m) => OfflineWriteRule('Trip reminders', WriteMerge.merge, 'tprefs:${m[1]}')),
    ('PATCH', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})$'), (m) => OfflineWriteRule('Trip changes', WriteMerge.merge, 'trip:${m[1]}')),
    ('POST', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/late$'), (m) => OfflineWriteRule('Running late', WriteMerge.lastWins, 'late:${m[1]}')),
    ('POST', RegExp(r'^/trips/(TRP-[A-Z0-9]{8})/message$'), (_) => const OfflineWriteRule('Message to riders', WriteMerge.append)),
    // v3.62 trip planner: carry-list ticks, the days I ride and "read the change notice" wait offline (the rider's own).
    ('PUT', RegExp(r'^/planner/(trip|club|operator)/([^/]+)/([^/]+)/checks$'), (m) => OfflineWriteRule('Carry list ticks', WriteMerge.lastWins, 'pchecks:${m[1]}:${m[2]}:${m[3]}')),
    ('PUT', RegExp(r'^/planner/(trip|club|operator)/([^/]+)/([^/]+)/days$'), (m) => OfflineWriteRule('Days you ride', WriteMerge.lastWins, 'pdays:${m[1]}:${m[2]}:${m[3]}')),
    ('POST', RegExp(r'^/planner/(trip|club|operator)/([^/]+)/([^/]+)/seen$'), (m) => OfflineWriteRule('Trip change read', WriteMerge.lastWins, 'pseen:${m[1]}:${m[2]}:${m[3]}')),
    // Chats
    ('POST', RegExp(r'^/chats/([^/]+)/messages$'), (_) => const OfflineWriteRule('Chat message', WriteMerge.append)),
    ('POST', RegExp(r'^/chats/([^/]+)/read$'), (m) => OfflineWriteRule('Chat read', WriteMerge.lastWins, 'read:${m[1]}')),
    // Ride expenses
    ('POST', RegExp(r'^/convoys/([^/]+)/expenses$'), (_) => const OfflineWriteRule('Expense', WriteMerge.append)),
    ('PUT', RegExp(r'^/convoys/([^/]+)/expenses/([^/]+)$'), (m) => OfflineWriteRule('Expense change', WriteMerge.lastWins, 'exp:${m[1]}:${m[2]}')),
    ('DELETE', RegExp(r'^/convoys/([^/]+)/expenses/([^/]+)$'), (m) => OfflineWriteRule('Expense deleted', WriteMerge.lastWins, 'exp:${m[1]}:${m[2]}')),
    ('POST', RegExp(r'^/convoys/([^/]+)/expenses/settle$'), (_) => const OfflineWriteRule('Paid back', WriteMerge.append)),
    // Places and roads
    ('POST', RegExp(r'^/places/reviews$'), (_) => const OfflineWriteRule('Place review', WriteMerge.append)),
    ('POST', RegExp(r'^/places/stops$'), (_) => const OfflineWriteRule('Stop', WriteMerge.append)),
    ('POST', RegExp(r'^/places/stops/([^/]+)/reason$'), (m) => OfflineWriteRule('Stop reason', WriteMerge.lastWins, 'stopr:${m[1]}')),
    ('POST', RegExp(r'^/road-risk/brakes$'), (_) => const OfflineWriteRule('Road report', WriteMerge.append)),
    ('POST', RegExp(r'^/road-hazards/([^/]+)/clear$'), (m) => OfflineWriteRule('Hazard cleared', WriteMerge.lastWins, 'hz:${m[1]}')),
    // v3.62 Road cred and reviews: safe settings and votes only (last answer wins). Deleting / restoring a review is
    // never queued (a late replay would break the 10 s undo), nor is a review report.
    ('PUT', RegExp(r'^/me/road-cred/privacy$'), (_) => const OfflineWriteRule('Who sees my riding', WriteMerge.lastWins, 'rc-privacy')),
    ('PUT', RegExp(r'^/me/road-cred/pins$'), (_) => const OfflineWriteRule('Pinned patches', WriteMerge.lastWins, 'rc-pins')),
    ('PUT', RegExp(r'^/me/road-cred/equip$'), (_) => const OfflineWriteRule('Looks', WriteMerge.merge, 'rc-equip')),
    ('POST', RegExp(r'^/places/reviews/([^/]+)/helpful$'), (m) => OfflineWriteRule('Helpful vote', WriteMerge.lastWins, 'helpful:${m[1]}')),
    // Crews and friends
    ('POST', RegExp(r'^/crews/([^/]+)/polls/([^/]+)/vote$'), (m) => OfflineWriteRule('Poll vote', WriteMerge.lastWins, 'vote:${m[1]}:${m[2]}')),
    ('POST', RegExp(r'^/crews/([^/]+)/rides/([^/]+)/answer$'), (m) => OfflineWriteRule('Crew ride answer', WriteMerge.lastWins, 'cra:${m[1]}:${m[2]}')),
    ('POST', RegExp(r'^/friends/requests/([^/]+)/(accept|decline)$'), (m) => OfflineWriteRule('Friend request', WriteMerge.lastWins, 'fr:${m[1]}')),
  ];

  /// The rule for a write, or null when it must not wait offline (it then fails as before).
  static OfflineWriteRule? writeRule(String method, String rawPath) {
    final path = rawPath.split('?').first;
    for (final (m, re, make) in _writes) {
      if (m != method) continue;
      final hit = re.firstMatch(path);
      if (hit != null) return make(hit);
    }
    return null;
  }

  static final List<RegExp> _readAllow = [
    RegExp(r'^/me$'),
    RegExp(r'^/me/(push-prefs|notification-prefs|privacy|ride-invites|warnings|garage|bikes|stats|score|feed|activity|road-cred|challenges|place-reviews)(/.*)?$'),
    RegExp(r'^/trips(/.*)?$'),
    // v3.62 trip planner: the itinerary offline copy (exact stay only for riders who are in; no positions of riders).
    RegExp(r'^/planner/(trip|club|operator)/[^/]+/[^/]+$'),
    RegExp(r'^/trip-templates$'),
    RegExp(r'^/chats(/.*)?$'),
    RegExp(r'^/(friends|crews|communities|clubs|blocks|ride-invites|notifications|leaderboard|leaderboards|score|explore|destinations|places|users)(/.*)?$'),
    RegExp(r'^/convoys/[^/]+/expenses$'),
    RegExp(r'^/convoys/[^/]+/weather$'),
    RegExp(r'^/feature-flags$'),
    RegExp(r'^/meta(/.*)?$'),
  ];
  static final List<RegExp> _readDeny = [
    RegExp(r'^/(admin|auth|health|sos|v1)(/|$)'),
    RegExp(r'medical|emergency|password|mfa|session|token|coupon|payment|order|receipt', caseSensitive: false),
    RegExp(r'^/convoys/active'),
    // v3.62: other riders' Road cred is never kept on the phone (a value they hide later must not show offline).
    RegExp(r'^/crews/[^/]+/(leaderboard|eligibility)$'),
    RegExp(r'^/riders/'),
  ];

  /// True when the answer of this GET may be kept on the phone and shown offline.
  static bool cacheableRead(String rawPath) {
    final path = rawPath.split('?').first;
    if (_readDeny.any((r) => r.hasMatch(path))) return false;
    return _readAllow.any((r) => r.hasMatch(path));
  }

  /// Personal fields never written to the read cache (any depth).
  static const Set<String> sensitiveKeys = {
    'phone', 'email', 'emergencyContact', 'emergencyContactName', 'emergencyContacts', 'bloodGroup', 'allergies',
    'medicalNotes', 'medical', 'medicalId', 'token', 'refreshToken', 'password', 'otp', 'secret',
  };

  /// A copy of [json] without [sensitiveKeys]. Lists and maps are copied; other values kept.
  static Object? stripSensitive(Object? json, [int depth = 0]) {
    if (depth > 24) return null;
    if (json is Map) {
      return <String, dynamic>{
        for (final e in json.entries)
          if (!sensitiveKeys.contains('${e.key}')) '${e.key}': stripSensitive(e.value, depth + 1),
      };
    }
    if (json is List) return [for (final v in json) stripSensitive(v, depth + 1)];
    return json;
  }

  /// The cache key of a GET (per signed-in rider; the query string is part of it).
  static String cacheKey(String userKey, String path) => '$userKey|$path';

  /// Adds [w] to [queue]: folds it into a waiting write with the same coalesce key (last wins / merged fields) or
  /// appends it. A full queue drops the oldest FAILED item first, else refuses (returns null).
  static List<PendingWrite>? add(List<PendingWrite> queue, PendingWrite w) {
    final out = [...queue];
    if (w.coalesceKey.isNotEmpty && w.merge != WriteMerge.append) {
      final i = out.lastIndexWhere((x) => x.userKey == w.userKey && x.coalesceKey == w.coalesceKey && !x.failed && x.attempts == 0);
      if (i >= 0) {
        final old = out[i];
        final sameRequest = old.method == w.method && old.path == w.path;
        if (w.merge == WriteMerge.merge && sameRequest) {
          out[i] = old.copyWith(body: {...?old.body, ...?w.body});
        } else {
          // Last wins: the newer answer replaces the waiting one (an edit then a delete = just the delete).
          out.removeAt(i);
          out.add(w);
        }
        return out;
      }
    }
    if (out.length >= maxQueue) {
      final f = out.indexWhere((x) => x.failed);
      if (f < 0) return null;
      out.removeAt(f);
    }
    out.add(w);
    return out;
  }

  /// Waiting time before attempt n+1: 5 s, 15 s, 45 s, ... up to 10 min.
  static Duration backoff(int attempts) {
    final s = 5 * _pow3(attempts.clamp(0, 6));
    return Duration(seconds: s > 600 ? 600 : s);
  }

  static int _pow3(int n) {
    var v = 1;
    for (var i = 0; i < n; i++) {
      v *= 3;
    }
    return v;
  }

  /// The gateway's answer to a replay: 2xx done; no signal, timeouts, 408 / 425 / 429 / 5xx, a key still running,
  /// or a signed-out phone (401) -> try later; any other 4xx -> failed (shown with the gateway's message).
  static ReplayOutcome classify(int status, [String? code]) {
    if (status >= 200 && status < 300) return ReplayOutcome.done;
    if (status == 0 || status == 401 || status == 408 || status == 425 || status == 429 || status >= 500) return ReplayOutcome.retryLater;
    if (status == 409 && code == 'IDEMPOTENCY_IN_PROGRESS') return ReplayOutcome.retryLater;
    return ReplayOutcome.failed;
  }

  /// True when the body is small enough to queue.
  static bool bodyFits(Object? body) {
    if (body == null) return true;
    try {
      return utf8.encode(jsonEncode(body)).length <= maxBodyBytes;
    } catch (_) {
      return false;
    }
  }

  /// The synthetic answer a queued write returns to its caller (callers treat `queued` as "saved on the phone").
  static Map<String, dynamic> queuedAnswer(PendingWrite w) => {'ok': true, 'queued': true, 'offline': true, 'pendingId': w.id};

  /// True for an answer from [queuedAnswer].
  static bool isQueued(Object? res) => res is Map && res['queued'] == true && res['offline'] == true;

  /// v3.62 QA: the pill only for a signed-in rider (signed out there is no saved data, and Welcome / Sign in have
  /// their buttons where the pill would sit).
  static bool showStatusPill({required bool signedIn, required bool riding, required String line}) => signedIn && !riding && line.isNotEmpty;

  /// "Waiting to sync" line: "3 changes waiting to sync", "1 change could not be saved".
  /// v3.62 negative scenarios E-17: [showingSaved] false (no screen was filled from the phone yet, e.g. the first run)
  /// says only "Offline", never "showing saved data" when there is none.
  static String statusLine({required bool online, required int waiting, required int failed, bool showingSaved = true}) {
    if (failed > 0) return failed == 1 ? '1 change could not be saved' : '$failed changes could not be saved';
    if (!online && waiting > 0) return 'Offline · ${waiting == 1 ? '1 change' : '$waiting changes'} saved on your phone';
    if (!online) return showingSaved ? 'Offline · showing saved data' : 'Offline';
    if (waiting > 0) return 'Syncing ${waiting == 1 ? '1 change' : '$waiting changes'}…';
    return '';
  }

  /// The signed-in rider's id from a JWT (claim `sub`), '' when unreadable. Only used to keep riders' queues apart.
  static String userKeyOf(String? jwt) {
    if (jwt == null) return '';
    final parts = jwt.split('.');
    if (parts.length != 3) return '';
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final sub = payload is Map ? '${payload['sub'] ?? ''}' : '';
      return RegExp(r'^[A-Za-z0-9_.:-]{1,80}$').hasMatch(sub) ? sub : '';
    } catch (_) {
      return '';
    }
  }
}
