import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/notify/notification_categories.dart';
import 'api_client.dart';

/// v3.64 notification preferences by category and quiet hours (GET / PUT /api/me/notification-prefs,
/// gateway src/notification_prefs.js). The gateway applies them to every push; the phone keeps a copy so the
/// screen opens at once and works offline (changes are sent when the connection is back).
class NotificationPrefsService extends ChangeNotifier {
  NotificationPrefsService(this._api);

  final ApiClient _api;
  static const String _cacheKey = 'coroute_notification_prefs_v364';
  static const String _pendingKey = 'coroute_notification_prefs_pending_v364';

  NotificationPrefsModel _prefs = const NotificationPrefsModel();
  bool _loaded = false;
  bool _saving = false;
  String? _error;

  NotificationPrefsModel get prefs => _prefs;
  bool get loaded => _loaded;
  bool get saving => _saving;
  String? get error => _error;

  /// Cached copy first, then the gateway (and any change made offline is sent).
  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final cached = sp.getString(_cacheKey);
      if (cached != null && !_loaded) {
        _prefs = NotificationPrefsModel.fromJson(jsonDecode(cached));
        _loaded = true;
        notifyListeners();
      }
      if (sp.getBool(_pendingKey) == true) {
        await _send(_prefs);
        return;
      }
    } catch (_) {/* cache is a convenience */}
    try {
      final j = await _api.get('/me/notification-prefs');
      _prefs = NotificationPrefsModel.fromJson(j);
      _loaded = true;
      _error = null;
      await _cache(_prefs, pending: false);
    } catch (e) {
      _error = _loaded ? null : 'Could not load your notification settings. Check your connection.';
    }
    notifyListeners();
  }

  Future<void> setCategory(String id, bool on) => _apply(_prefs.withCategory(id, on));

  Future<void> setQuiet(QuietHours q) => _apply(_prefs.withQuiet(q));

  Future<void> _apply(NotificationPrefsModel next) async {
    _prefs = next;
    notifyListeners();
    await _send(next);
  }

  Future<void> _send(NotificationPrefsModel next) async {
    _saving = true;
    notifyListeners();
    try {
      final j = await _api.put('/me/notification-prefs', next.toJson());
      _prefs = NotificationPrefsModel.fromJson(j);
      _error = null;
      await _cache(_prefs, pending: false);
    } catch (e) {
      // Kept on the phone and sent on the next load (the gateway keeps sending with the old settings until then).
      _error = 'Saved on this phone. It will sync when you are online.';
      await _cache(next, pending: true);
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> _cache(NotificationPrefsModel p, {required bool pending}) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_cacheKey, jsonEncode(p.toJson()));
      await sp.setBool(_pendingKey, pending);
    } catch (_) {}
  }
}
