import 'package:coroute_app/domain/audio/alert_audio_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AlertAudioPolicy (v3.64: duck for alerts, pause only for emergencies)', () {
    test('only SOS, crash, rider down and a very-near siren pause music', () {
      for (final k in AlertSoundKind.values) {
        final expected = {AlertSoundKind.sos, AlertSoundKind.crash, AlertSoundKind.riderDown, AlertSoundKind.sirenNear}.contains(k)
            ? AlertFocus.pause
            : AlertFocus.duck;
        expect(AlertAudioPolicy.focusForKind(k), expected, reason: k.name);
      }
    });

    test('a pause asked for an ordinary line (P2..P5) becomes a duck', () {
      for (var level = 2; level <= 5; level++) {
        expect(AlertAudioPolicy.focusFor(level: level, emergencyPause: true), AlertFocus.duck);
      }
    });

    test('critical lines without an emergency pause only duck', () {
      expect(AlertAudioPolicy.focusFor(level: 0, emergencyPause: false), AlertFocus.duck);
      expect(AlertAudioPolicy.focusFor(level: 1, emergencyPause: false), AlertFocus.duck);
      expect(AlertAudioPolicy.focusFor(level: 0, emergencyPause: true), AlertFocus.pause);
      expect(AlertAudioPolicy.pausesMusic(level: 1, emergencyPause: true), isTrue);
    });

    test('speed never takes music below the duck level', () {
      expect(AlertAudioPolicy.speedFloor(0.0), AlertAudioPolicy.duckFraction);
      expect(AlertAudioPolicy.speedFloor(0.6), 0.6);
    });
  });
}
