import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/route/next_turn.dart';
import '../../domain/route/turn_voice_gate.dart';
import '../../domain/tracking/track_point.dart';
import 'convoy_service.dart';
import 'ride_essentials_coordinator.dart';
import 'voice_service.dart';

/// v3.64 the rider's turn-by-turn voice switch (cockpit map button). Default on. Persisted.
/// It controls ONLY spoken turn lines: SOS, crash, hazard and every other safety alert ignore it.
class TurnVoicePrefs extends ChangeNotifier {
  TurnVoicePrefs._();
  static final TurnVoicePrefs instance = TurnVoicePrefs._();

  static const String prefKey = 'coroute_turn_voice_v364';
  bool _on = true;
  bool _loaded = false;
  bool get on => _on;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getBool(prefKey);
      if (v != null && v != _on) {
        _on = v;
        notifyListeners();
      }
    } catch (_) {/* default on */}
  }

  Future<void> set(bool on) async {
    if (on == _on) return;
    _on = on;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(prefKey, on);
    } catch (_) {}
  }

  Future<void> toggle() => set(!_on);
}

/// Says the next turn ([TurnVoiceGate]) from my GPS fixes, also with the screen off (fixes keep coming
/// from the ride's location service). Navigation priority (P3): music only ducks, never pauses; the
/// voice service applies "Speak warnings" and the group's voice switch, and holds lines during a call.
class TurnVoiceService {
  TurnVoiceService(this._convoys, this._essentials, this._voice, {TurnVoicePrefs? prefs})
      : _prefs = prefs ?? TurnVoicePrefs.instance {
    _prefs.load().ignore();
    _sub = _convoys.myFixes.listen(_onFix, onError: (Object _) {});
    _prefs.addListener(_onPrefs);
  }

  final ConvoyService _convoys;
  final RideEssentialsCoordinator _essentials;
  final VoiceService _voice;
  final TurnVoicePrefs _prefs;
  final TurnVoiceGate _gate = TurnVoiceGate();
  StreamSubscription<TrackPoint>? _sub;
  String? _groupId;

  void _onPrefs() {
    if (!_prefs.on) _gate.reset(); // turned back on later: the next turn is said fresh
  }

  void _onFix(TrackPoint fix) {
    try {
      final gid = _convoys.activeConvoy?.groupId;
      if (gid != _groupId) {
        _groupId = gid;
        _gate.reset();
      }
      if (!_prefs.on || gid == null) return;
      final guide = _essentials.guide;
      final line = guide.active;
      final along = line?.matched?.alongM;
      if (line == null || along == null) return;
      final turn = NextTurn.compute(steps: guide.activeRoute?.steps ?? const [], line: line, alongM: along);
      final cue = _gate.decide(turn, alongM: along, speedKmh: fix.speedKmh);
      if (cue == TurnCue.none || turn == null) return;
      _voice
          .speakNavigation(TurnVoiceGate.text(turn, cue),
              dedupeKey: 'TURN:${TurnVoiceGate.keyOf(turn, along)}:${cue.name}', ttl: const Duration(seconds: 8))
          .ignore();
    } catch (_) {/* never in the way of the ride */}
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _prefs.removeListener(_onPrefs);
  }
}
