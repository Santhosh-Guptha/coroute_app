import 'package:coroute_app/domain/route/next_turn.dart';
import 'package:coroute_app/domain/route/turn_voice_gate.dart';
import 'package:flutter_test/flutter_test.dart';

NextTurn t(double d, {TurnDirection dir = TurnDirection.right, String road = ''}) => NextTurn(direction: dir, distanceM: d, road: road);

void main() {
  group('TurnVoiceGate (v3.64 spoken turn-by-turn)', () {
    test('prepare once, then near once, for one turn while riding towards it', () {
      final g = TurnVoiceGate();
      // 54 km/h = 15 m/s: prepare at 375 m, near at 105 m.
      expect(g.decide(t(900), alongM: 0, speedKmh: 54), TurnCue.none, reason: 'too far');
      expect(g.decide(t(370), alongM: 530, speedKmh: 54), TurnCue.prepare);
      expect(g.decide(t(300), alongM: 600, speedKmh: 54), TurnCue.none, reason: 'prepare said already');
      expect(g.decide(t(100), alongM: 800, speedKmh: 54), TurnCue.near);
      expect(g.decide(t(60), alongM: 840, speedKmh: 54), TurnCue.none);
    });

    test('a turn first seen close gets only the near cue; continue is never said; at the turn nothing', () {
      final g = TurnVoiceGate();
      expect(g.decide(t(50), alongM: 0, speedKmh: 20), TurnCue.near);
      expect(g.decide(t(300, dir: TurnDirection.straight), alongM: 0, speedKmh: 50), TurnCue.none);
      expect(g.decide(t(5), alongM: 400, speedKmh: 50), TurnCue.none);
      expect(g.decide(null, alongM: 0, speedKmh: 50), TurnCue.none);
    });

    test('a different turn (after a re-route) is said again', () {
      final g = TurnVoiceGate();
      expect(g.decide(t(50), alongM: 1000, speedKmh: 30), TurnCue.near);
      expect(g.decide(t(50, dir: TurnDirection.left), alongM: 1000, speedKmh: 30), TurnCue.near);
    });

    test('distances follow the speed within limits', () {
      expect(TurnVoiceGate.prepareM(0), 250);
      expect(TurnVoiceGate.prepareM(200), 800);
      expect(TurnVoiceGate.nearM(0), 60);
      expect(TurnVoiceGate.nearM(150), 200);
    });

    test('text names the road on the near cue', () {
      expect(TurnVoiceGate.text(t(400), TurnCue.prepare), startsWith('Turn right in'));
      expect(TurnVoiceGate.text(t(100, road: 'MG Road'), TurnCue.near), endsWith('onto MG Road'));
    });
  });
}
