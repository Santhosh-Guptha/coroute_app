import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/ui/text_size.dart';

// v3.62 QA (owner, 6 Dec 2026): the rider's text size inside CoRoute (Settings → Appearance & language → Text size).
// Kept on this phone for everyone who uses it (it also sizes the sign-in screens), never sent anywhere. A shared
// instance read by the MaterialApp builder in main.dart, like AppLayoutStore.shared.
class TextSizeStore extends ChangeNotifier {
  TextSizeStore();

  static final TextSizeStore shared = TextSizeStore();
  static const String key = 'coroute_text_size_v362';

  TextSizeChoice _choice = TextSizeChoice.phone;
  bool _loaded = false;
  int _gen = 0;

  TextSizeChoice get choice => _choice;

  /// Reads the saved choice once (app start). Safe to call again.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final gen = _gen;
    try {
      final p = await SharedPreferences.getInstance();
      final c = TextSizeChoice.parse(p.getString(key));
      if (gen == _gen && c != _choice) {
        _choice = c;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> set(TextSizeChoice c) async {
    _gen++;
    _loaded = true;
    if (c != _choice) {
      _choice = c;
      notifyListeners();
    }
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(key, c.id);
    } catch (_) {}
  }

  /// Tests: back to a clean state.
  @visibleForTesting
  void resetForTest() {
    _choice = TextSizeChoice.phone;
    _loaded = false;
    _gen++;
  }
}
