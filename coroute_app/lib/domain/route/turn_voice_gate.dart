import 'next_turn.dart';

/// v3.64 spoken turn-by-turn ("Turn right in 400 m"), switched on / off by the rider with the small
/// voice button on the cockpit map. Only turn lines follow that switch: safety alerts never do.
///
/// Each turn is said at most twice: a "prepare" cue (about 25 s ahead at the current speed, 250-800 m)
/// and a "near" cue (about 7 s ahead, 60-200 m). A turn first seen already inside the near distance
/// gets only the near cue; "Continue" (no real turn) is never said. Pure; unit tested in
/// test/turn_voice_gate_364_test.dart.
enum TurnCue { none, prepare, near }

class TurnVoiceGate {
  final Map<String, int> _stage = {};

  static double prepareM(double speedKmh) => (_mps(speedKmh) * 25).clamp(250.0, 800.0);
  static double nearM(double speedKmh) => (_mps(speedKmh) * 7).clamp(60.0, 200.0);
  static double _mps(double kmh) => (kmh.isFinite && kmh > 0 ? kmh : 0) / 3.6;

  /// Identity of a turn on the current line: where it is (10 m buckets) and which way.
  static String keyOf(NextTurn t, double alongM) => '${((alongM + t.distanceM) / 10).round()}:${t.direction.name}';

  /// The cue to say now for [turn] ([alongM]: where I am on the line), or none.
  TurnCue decide(NextTurn? turn, {required double alongM, required double speedKmh}) {
    if (turn == null || turn.direction == TurnDirection.straight || !turn.distanceM.isFinite) return TurnCue.none;
    final d = turn.distanceM;
    if (d < 10) return TurnCue.none; // at the turn: too late to be useful
    final key = keyOf(turn, alongM);
    final stage = _stage[key] ?? 0;
    final near = nearM(speedKmh);
    if (d <= near) {
      if (stage >= 2) return TurnCue.none;
      _mark(key, 2);
      return TurnCue.near;
    }
    if (d <= prepareM(speedKmh) && d > near * 1.3) {
      if (stage >= 1) return TurnCue.none;
      _mark(key, 1);
      return TurnCue.prepare;
    }
    return TurnCue.none;
  }

  /// The words for a cue ("Turn right in 400 m", "Turn left in 100 m onto MG Road").
  static String text(NextTurn t, TurnCue cue) {
    final road = t.road.trim();
    final base = t.line;
    return cue == TurnCue.near && road.isNotEmpty ? '$base onto $road' : base;
  }

  void _mark(String key, int stage) {
    if (_stage.length > 64) _stage.clear(); // bounded: old turns are behind us
    _stage[key] = stage;
  }

  void reset() => _stage.clear();
}
