import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/share/share_v362.dart';

/// v3.62 wave 4 (board Share_SavedStyles): the rider's saved card styles and "Open new cards in my last style", on
/// the phone only. A style never holds a photo, words or the start-location switch (always on), see [StudioStyle].
/// Club styles set by a club admin need a gateway field that does not exist yet, so nothing club-wide is stored here.
class ShareStylesStore {
  ShareStylesStore._();

  static const String _key = 'coroute_share_styles_v362';
  static const String _lastKey = 'coroute_share_last_style_v362';
  static const String _useLastKey = 'coroute_share_use_last_v362';

  static Future<List<StudioStyle>> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null) return const [];
      final list = jsonDecode(raw);
      return [if (list is List) for (final j in list) ?StudioStyle.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  /// Adds (or replaces by name) [style]; keeps at most [StudioStyle.maxStyles], newest first.
  static Future<List<StudioStyle>> save(StudioStyle style) async {
    final now = [style, for (final s in await load()) if (s.name.toLowerCase() != style.name.toLowerCase()) s].take(StudioStyle.maxStyles).toList();
    await _write(now);
    return now;
  }

  static Future<List<StudioStyle>> remove(String name) async {
    final now = [for (final s in await load()) if (s.name != name) s];
    await _write(now);
    return now;
  }

  static Future<void> _write(List<StudioStyle> list) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, jsonEncode([for (final s in list) s.toJson()]));
    } catch (_) {}
  }

  static Future<bool> useLast() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_useLastKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setUseLast(bool on) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_useLastKey, on);
    } catch (_) {}
  }

  static Future<StudioStyle?> last() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_lastKey);
      return raw == null ? null : StudioStyle.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> setLast(StudioStyle s) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_lastKey, jsonEncode(s.toJson()));
    } catch (_) {}
  }
}
