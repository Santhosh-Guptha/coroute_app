// v3.64 C1: the rider's answer to "Where is your phone while riding?" (SharedPreferences).
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/safety/phone_placement.dart';

class PhonePlacementStore {
  PhonePlacementStore._();
  static const String key = 'coroute_phone_placement_v364';

  /// The last value read or written (Automatic until loaded).
  static final ValueNotifier<PhonePlacement> current = ValueNotifier<PhonePlacement>(PhonePlacement.auto);

  static Future<PhonePlacement> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final p = PhonePlacement.fromWire(prefs.getString(key));
      current.value = p;
      return p;
    } catch (_) {
      return current.value;
    }
  }

  static Future<void> save(PhonePlacement p) async {
    current.value = p;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, p.wire);
    } catch (_) {}
  }
}
