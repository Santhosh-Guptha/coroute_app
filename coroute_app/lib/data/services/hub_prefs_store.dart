import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/social/community_hub.dart';

/// v3.62 wave 2: the Community hub's choices on this phone (pinned clubs, their order, hidden sections). A phone
/// preference only: never sent to the gateway, and a rider on a new phone starts from the plain hub.
class HubPrefsStore {
  HubPrefsStore._();
  static const String key = 'coroute_hub_prefs_v362';

  static Future<HubPrefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(key);
      if (raw == null || raw.isEmpty) return HubPrefs.none;
      return HubPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return HubPrefs.none;
    }
  }

  static Future<void> save(HubPrefs prefs) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(key, jsonEncode(prefs.toJson()));
    } catch (_) {}
  }
}
