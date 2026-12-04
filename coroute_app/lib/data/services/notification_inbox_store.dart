import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/inbox/notification_inbox.dart';

/// v3.62 Notifications centre: the read state and the pushes this phone saw, per rider, on this phone only
/// (SharedPreferences). Rules in lib/domain/inbox/notification_inbox.dart. One shared instance (no provider in
/// main.dart): PushRouterHost records pushes and clears it at sign-out; the centre and the Home bell listen.
class NotificationInboxStore extends ChangeNotifier {
  NotificationInboxStore({int Function()? clock}) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static final NotificationInboxStore shared = NotificationInboxStore();

  static const String _prefix = 'notif_inbox_v362_';

  final int Function() _clock;
  String? _uid;

  /// The rider whose history is being read now (null: none).
  String? _loadingUid;

  /// Load generation: a sign-out or a newer load bumps it, so an older load never sets the rider or saves.
  int _gen = 0;
  List<InboxRecord> _log = const [];
  InboxReadState _read = const InboxReadState();

  /// Pushes seen before the rider's id was known, only on the first app start before the first sign-in result
  /// (cold start: a tapped push opens the app before the session is read). Written into that rider's history.
  /// After a sign-out, or once the app knows nobody is signed in, a push with no rider is dropped: it could belong
  /// to the rider who left, and must never show in the next rider's history.
  final List<InboxRecord> _early = [];
  final Set<String> _earlyOpened = {};
  bool _holdEarly = true;

  List<InboxRecord> get log => _log;
  InboxReadState get read => _read;
  String? get userId => _uid;

  /// Loads the rider's state once (again after a different rider signs in). Safe to call from build.
  Future<void> ensureLoaded(String? uid) async {
    if (uid == null || uid.isEmpty || uid == _uid || uid == _loadingUid) return;
    final gen = ++_gen;
    _loadingUid = uid;
    var log = <InboxRecord>[];
    var read = const InboxReadState();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gen != _gen) return; // signed out (or another rider) while reading: this load is void
      final raw = prefs.getString('$_prefix$uid');
      if (raw != null) {
        final j = jsonDecode(raw);
        if (j is Map) {
          final l = j['log'];
          if (l is List) log = [for (final x in l) ?InboxRecord.fromJson(x)];
          read = InboxReadState.fromJson(j['read']);
        }
      }
    } catch (e) {
      debugPrint('notif inbox: load note: $e');
      log = <InboxRecord>[];
      read = const InboxReadState();
    } finally {
      if (gen == _gen) _loadingUid = null;
    }
    if (gen != _gen) return;
    final now = _clock();
    _uid = uid;
    _log = InboxLog.prune(log, nowMs: now);
    _read = read;
    for (final r in _early) {
      _log = InboxLog.add(_log, r, nowMs: now);
      if (_earlyOpened.contains(r.id)) _read = _read.markRead(r.id);
    }
    _early.clear();
    _earlyOpened.clear();
    _holdEarly = false;
    notifyListeners();
    await _save();
  }

  /// The first sign-in result said nobody is signed in: stop holding pushes and drop the held ones.
  void noRiderAtStart() {
    _holdEarly = false;
    _early.clear();
    _earlyOpened.clear();
  }

  /// A push the app saw (in front or tapped). [opened] = the rider tapped it, so it is already read.
  Future<void> recordPush({required String type, required Map<String, String> payload, String title = '', String body = '', bool opened = false}) async {
    final r = InboxLog.recordOf(type: type, payload: payload, title: title, body: body, nowMs: _clock());
    if (r == null) return;
    if (_uid == null) {
      // Held only on the first start before the first sign-in result, or while a signed-in rider's history loads.
      if ((_holdEarly || _loadingUid != null) && _early.length < InboxLog.maxRecords) {
        _early.add(r);
        if (opened) _earlyOpened.add(r.id);
      }
      return;
    }
    _log = InboxLog.add(_log, r, nowMs: _clock());
    if (opened) _read = _read.markRead(r.id);
    notifyListeners();
    await _save();
  }

  Future<void> markRead(String id) async {
    if (_read.readIds.contains(id)) return;
    _read = _read.markRead(id);
    notifyListeners();
    await _save();
  }

  Future<void> markAllRead(Iterable<InboxItem> items) async {
    _read = _read.markAllRead(items, nowMs: _clock());
    notifyListeners();
    await _save();
  }

  /// Sign-out: this rider's notification history leaves the phone.
  Future<void> clearFor(String? uid) async {
    final id = uid ?? _uid ?? _loadingUid;
    _holdEarly = false;
    _early.clear();
    _earlyOpened.clear();
    if (id == null) return;
    if (id == _loadingUid) {
      _gen++; // a load still reading this rider's history is void
      _loadingUid = null;
    }
    if (id == _uid) {
      _gen++; // a save in flight for this rider is void too
      _uid = null;
      _log = const [];
      _read = const InboxReadState();
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_prefix$id');
    } catch (_) {/* no plugin in tests */}
  }

  Future<void> _save() async {
    final uid = _uid;
    final gen = _gen;
    if (uid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gen != _gen || uid != _uid) return; // signed out meanwhile: never write this rider's history back
      await prefs.setString('$_prefix$uid', jsonEncode({'log': [for (final r in _log) r.toJson()], 'read': _read.toJson()}));
    } catch (e) {
      debugPrint('notif inbox: save note: $e');
    }
  }

  @visibleForTesting
  void resetForTest() {
    _uid = null;
    _loadingUid = null;
    _gen++;
    _log = const [];
    _read = const InboxReadState();
    _early.clear();
    _earlyOpened.clear();
    _holdEarly = true;
  }
}
