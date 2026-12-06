import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../domain/net/offline_policy.dart';
import '../local/secure_store.dart';

/// What OfflineSync needs from ApiClient (kept small so it can be faked).
abstract class OfflineTransport {
  /// The signed-in rider's JWT (null = signed out).
  String? get token;

  /// Sends one queued write with its Idempotency-Key, bypassing the offline layer. Returns (status, code, message).
  Future<(int, String?, String)> replay(PendingWrite w);

  /// A cheap reachability check of the gateway (true = it answered).
  Future<bool> ping();
}

/// v3.57.8 offline sync (domain rules: lib/domain/net/offline_policy.dart).
///
/// * Read cache: the last answer of each of the rider's own GETs (sqflite `coroute_offline.db`, personal fields
///   stripped), shown when the gateway cannot be reached. Cleared on sign-out.
/// * Write queue: changes made without internet, in order, encrypted (Android keystore via secure storage), per
///   rider; sent when the internet is back with their Idempotency-Key; folded per [OfflinePolicy.add].
/// * Reachability: any failed call marks offline; then the gateway is pinged (15 s, growing to 60 s) and on app resume;
///   any good answer marks online, flushes the queue, and tells listeners ([reconnected]) to reload.
class OfflineSync extends ChangeNotifier with WidgetsBindingObserver {
  OfflineSync({int Function()? clock}) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const String _queueKey = 'offline_queue_v1';
  final int Function() _clock;
  final Random _rnd = Random.secure();
  OfflineTransport? _transport;
  Database? _db;
  Future<Database?>? _opening;
  List<PendingWrite> _queue = [];
  bool _loaded = false;
  final Completer<void> _ready = Completer<void>();
  bool _online = true;
  bool _flushing = false;
  Timer? _probe;
  Timer? _retry;
  int _probeEvery = 15;
  int _lastOnlineAt = 0;
  int _lastOfflineAt = 0;
  int _lastSyncAt = 0;
  bool _servedFromCache = false;
  final StreamController<void> _reconnected = StreamController<void>.broadcast();

  /// Called once by main.dart with the ApiClient.
  void attach(OfflineTransport t) {
    _transport = t;
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  bool get online => _online;
  int get lastSyncAt => _lastSyncAt;
  int get lastOfflineAt => _lastOfflineAt;

  /// The last screen data came from the phone, not the gateway (cleared by the next good answer).
  bool get servedFromCache => _servedFromCache;

  /// Fires after the internet came back and the queue was sent: reload what is on screen.
  Stream<void> get reconnected => _reconnected.stream;

  String get _user => OfflinePolicy.userKeyOf(_transport?.token);
  List<PendingWrite> get _mine {
    final u = _user;
    return [for (final w in _queue) if (w.userKey == u) w];
  }

  /// My writes waiting to be sent (oldest first) and the ones the gateway refused.
  List<PendingWrite> get waiting => [for (final w in _mine) if (!w.failed) w];
  List<PendingWrite> get failed => [for (final w in _mine) if (w.failed) w];

  /// Waiting writes whose path starts with [prefix] (a screen shows them as "waiting to sync").
  List<PendingWrite> pendingFor(String prefix) => [for (final w in waiting) if (w.path.startsWith(prefix)) w];

  String get statusLine => OfflinePolicy.statusLine(online: _online, waiting: waiting.length, failed: failed.length, showingSaved: _servedFromCache);

  // ------------------------------------------------------------------ storage
  Future<void> _load() async {
    try {
      final raw = await kSecureStorage.read(key: _queueKey);
      if (raw != null && raw.isNotEmpty) {
        final l = jsonDecode(raw);
        if (l is List) _queue = [for (final x in l) ?PendingWrite.fromJson(x)];
      }
    } catch (e) {
      debugPrint('offline queue load note: $e');
    } finally {
      _loaded = true;
      if (!_ready.isCompleted) _ready.complete();
      _expireOld();
      notifyListeners();
      if (waiting.isNotEmpty) unawaited(flush());
    }
  }

  Future<void> _save() async {
    try {
      await kSecureStorage.write(key: _queueKey, value: jsonEncode([for (final w in _queue) w.toJson()]));
    } catch (e) {
      debugPrint('offline queue save note: $e');
    }
  }

  void _expireOld() {
    final now = _clock();
    var changed = false;
    for (var i = 0; i < _queue.length; i++) {
      final w = _queue[i];
      if (!w.failed && now - w.createdAt > OfflinePolicy.maxAge.inMilliseconds) {
        _queue[i] = w.copyWith(state: PendingState.failed, error: 'Not sent for 7 days. Send it again or remove it.');
        changed = true;
      }
    }
    if (changed) unawaited(_save());
  }

  Future<Database?> _openDb() {
    if (_db != null) return Future.value(_db);
    return _opening ??= () async {
      try {
        final dir = await getDatabasesPath();
        _db = await openDatabase(
          p.join(dir, 'coroute_offline.db'),
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE cache (k TEXT PRIMARY KEY, user TEXT NOT NULL, body TEXT NOT NULL, at INTEGER NOT NULL, size INTEGER NOT NULL)');
            await db.execute('CREATE INDEX cache_user_at ON cache (user, at)');
          },
        );
        return _db;
      } catch (e) {
        debugPrint('offline cache open note: $e');
        _opening = null;
        return null;
      }
    }();
  }

  // ------------------------------------------------------------------ reads
  /// Keeps a good GET answer (stripped of personal fields) for offline use. Never throws.
  Future<void> saveRead(String path, Object? body) async {
    final u = _user;
    if (u.isEmpty || !OfflinePolicy.cacheableRead(path)) return;
    try {
      final text = jsonEncode(OfflinePolicy.stripSensitive(body));
      if (text.length > OfflinePolicy.maxCacheBytes) return;
      final db = await _openDb();
      if (db == null) return;
      await db.insert('cache', {'k': OfflinePolicy.cacheKey(u, path), 'user': u, 'body': text, 'at': _clock(), 'size': text.length}, conflictAlgorithm: ConflictAlgorithm.replace);
      if (_rnd.nextInt(25) == 0) unawaited(_trimCache());
    } catch (e) {
      debugPrint('offline cache save note: $e');
    }
  }

  /// The saved answer of a GET (null = none, too old, or another rider's).
  Future<Object?> readCached(String path) async {
    final u = _user;
    if (u.isEmpty || !OfflinePolicy.cacheableRead(path)) return null;
    try {
      final db = await _openDb();
      if (db == null) return null;
      final rows = await db.query('cache', columns: ['body', 'at'], where: 'k = ?', whereArgs: [OfflinePolicy.cacheKey(u, path)], limit: 1);
      if (rows.isEmpty) return null;
      final at = rows.first['at'] as int? ?? 0;
      if (_clock() - at > OfflinePolicy.cacheMaxAge.inMilliseconds) return null;
      if (!_servedFromCache) {
        _servedFromCache = true;
        notifyListeners(); // v3.62 E-17: the pill now says "showing saved data"
      }
      return jsonDecode(rows.first['body'] as String);
    } catch (e) {
      debugPrint('offline cache read note: $e');
      return null;
    }
  }

  Future<void> _trimCache() async {
    final db = await _openDb();
    if (db == null) return;
    await db.delete('cache', where: 'at < ?', whereArgs: [_clock() - OfflinePolicy.cacheMaxAge.inMilliseconds]);
    await db.execute('DELETE FROM cache WHERE k NOT IN (SELECT k FROM cache ORDER BY at DESC LIMIT ${OfflinePolicy.maxCacheEntries})');
  }

  /// Sign-out: the saved answers go (privacy). The rider's queued writes stay encrypted and are sent at the next
  /// sign-in of the same rider (or expire after 7 days).
  Future<void> onSignedOut() async {
    try {
      final db = await _openDb();
      await db?.delete('cache');
    } catch (_) {}
    _servedFromCache = false;
    notifyListeners();
  }

  // ------------------------------------------------------------------ writes
  /// A new Idempotency-Key.
  String newKey() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    return 'q${_clock().toRadixString(36)}${List.generate(16, (_) => chars[_rnd.nextInt(chars.length)]).join()}';
  }

  /// True when this rider has writes waiting (a new write then goes behind them, keeping the order).
  bool get hasWaiting => waiting.isNotEmpty;

  /// Queues a write and returns the answer its caller gets ([OfflinePolicy.queuedAnswer]). Null when it cannot wait
  /// (not signed in, body too big, queue full): the caller then sees the original error.
  Future<Map<String, dynamic>?> enqueue(String method, String path, Object? body, OfflineWriteRule rule, {String? key}) async {
    await _ready.future;
    final u = _user;
    if (u.isEmpty || !OfflinePolicy.bodyFits(body)) return null;
    final w = PendingWrite(
      id: key ?? newKey(),
      userKey: u,
      method: method,
      path: path,
      body: body is Map ? Map<String, dynamic>.from(body) : null,
      createdAt: _clock(),
      label: rule.label,
      coalesceKey: rule.coalesceKey,
      merge: body is Map ? rule.merge : WriteMerge.append,
    );
    final next = OfflinePolicy.add(_queue, w);
    if (next == null) return null;
    _queue = next;
    await _save();
    notifyListeners();
    if (_online) unawaited(flush());
    return OfflinePolicy.queuedAnswer(w);
  }

  /// Sends the waiting writes in order (one at a time). Stops at the first one that has to wait for the internet.
  Future<void> flush() async {
    await _ready.future;
    final t = _transport;
    if (t == null || _flushing || _user.isEmpty) return;
    _flushing = true;
    var sent = 0;
    try {
      while (true) {
        final now = _clock();
        final next = waiting.where((w) => w.nextAt <= now).firstOrNull;
        if (next == null) break;
        final (status, code, message) = await t.replay(next);
        switch (OfflinePolicy.classify(status, code)) {
          case ReplayOutcome.done:
            _queue.removeWhere((w) => w.id == next.id);
            sent++;
            noteOnline();
          case ReplayOutcome.failed:
            _replace(next.copyWith(state: PendingState.failed, error: message.isEmpty ? 'CoRoute could not save this.' : message, attempts: next.attempts + 1));
            noteOnline();
          case ReplayOutcome.retryLater:
            final a = next.attempts + 1;
            _replace(next.copyWith(attempts: a, nextAt: _clock() + OfflinePolicy.backoff(a).inMilliseconds));
            if (status == 0 || status >= 500) noteOffline();
            await _save();
            notifyListeners();
            _scheduleRetry();
            return;
        }
        await _save();
        notifyListeners();
      }
      if (waiting.isNotEmpty) _scheduleRetry();
    } finally {
      _flushing = false;
      if (sent > 0) {
        _lastSyncAt = _clock();
        _reconnected.add(null);
        notifyListeners();
      }
    }
  }

  void _replace(PendingWrite w) {
    final i = _queue.indexWhere((x) => x.id == w.id);
    if (i >= 0) _queue[i] = w;
  }

  void _scheduleRetry() {
    final soon = waiting.map((w) => w.nextAt).fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    if (soon == null) return;
    _retry?.cancel();
    _retry = Timer(Duration(milliseconds: max(1000, soon - _clock())), () => unawaited(flush()));
  }

  /// "Send again" on a failed (or waiting) item: a NEW key (the gateway refused the old one's change).
  Future<void> retry(String id) async {
    final i = _queue.indexWhere((x) => x.id == id);
    if (i < 0) return;
    final w = _queue[i];
    _queue[i] = w.copyWith(id: w.failed ? newKey() : w.id, state: PendingState.waiting, attempts: 0, nextAt: 0, error: '', createdAt: w.failed ? _clock() : w.createdAt);
    await _save();
    notifyListeners();
    unawaited(flush());
  }

  /// "Remove": the change is dropped from the phone.
  Future<void> discard(String id) async {
    _queue.removeWhere((x) => x.id == id);
    await _save();
    notifyListeners();
  }

  // ------------------------------------------------------------------ reachability
  void noteOnline() {
    _servedFromCache = false;
    if (_online) return;
    _online = true;
    _lastOnlineAt = _clock();
    _probe?.cancel();
    _probe = null;
    _probeEvery = 15;
    notifyListeners();
    if (waiting.isNotEmpty) {
      unawaited(flush());
    } else {
      _reconnected.add(null);
    }
  }

  void noteOffline() {
    if (!_online) return;
    _online = false;
    _lastOfflineAt = _clock();
    notifyListeners();
    _scheduleProbe();
  }

  void _scheduleProbe() {
    _probe?.cancel();
    _probe = Timer(Duration(seconds: _probeEvery), () async {
      _probe = null;
      if (_online) return;
      final ok = await (_transport?.ping() ?? Future.value(false));
      if (ok) {
        noteOnline();
      } else {
        _probeEvery = min(60, _probeEvery * 2);
        _scheduleProbe();
      }
    });
  }

  /// Checks now (pull to refresh, app resume).
  Future<void> checkNow() async {
    final ok = await (_transport?.ping() ?? Future.value(false));
    ok ? noteOnline() : noteOffline();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && (!_online || waiting.isNotEmpty)) unawaited(checkNow());
  }

  /// Debug / support line (no bodies, no personal data).
  Map<String, Object> diag() => {'online': _online, 'waiting': waiting.length, 'failed': failed.length, 'lastSyncAt': _lastSyncAt, 'lastOnlineAt': _lastOnlineAt, 'loaded': _loaded};

  @override
  void dispose() {
    _probe?.cancel();
    _retry?.cancel();
    _reconnected.close();
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    super.dispose();
  }
}
