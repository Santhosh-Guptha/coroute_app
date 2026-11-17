// v3.64 real-world siren sweep: Indian city / highway situations combined (the 3.55 tests check each sound alone).
// Pure engine (lib/domain/audio/sound_awareness_engine.dart) fed 20 ms frames like the RideMicHub.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/audio/sound_awareness_engine.dart';
import 'package:coroute_app/domain/audio/sound_alert_policy.dart';

import 'support/audio_synth_355.dart';

List<SirenAlert> _alerts(Float64List x, {bool Function(double t)? suppressAt}) {
  final e = SoundAwarenessEngine();
  final out = <SirenAlert>[];
  for (var i = 0; i + 320 <= x.length; i += 320) {
    if (suppressAt != null) e.suppress = suppressAt(i / 16000);
    final u = e.process(Float64List.sublistView(x, i, i + 320));
    if (u.sirenAlert != null) out.add(u.sirenAlert!);
  }
  return out;
}

void main() {
  const sec = 14.0;
  group('v3.64 sirens in real traffic', () {
    test('S1 ambulance in a honking jam (horns all through): still alerted', () {
      for (final seed in [2, 5, 9]) {
        final s = Synth(seed);
        final x = mix([
          s.ride(sec, engineAmp: 0.03, windAmp: 0.02),
          place(s.horn(10, [(0, 0.4), (1.1, 0.3), (2.5, 0.6), (4.2, 0.3), (6, 0.5), (8, 0.4)], amp: 0.08), 1, sec),
          place(s.hiLo(10, amp: 0.03), 2, sec),
        ]);
        expect(_alerts(x), isNotEmpty, reason: 'seed $seed');
      }
    });

    test('S2 police yelp at 60 km/h on the highway (wind + engine): alerted within 4 s', () {
      final s = Synth(4);
      final x = mix([s.ride(sec, engineAmp: 0.05, windAmp: 0.12), place(s.yelp(10, amp: 0.035, rate: 5), 2, sec)]);
      final a = _alerts(x);
      expect(a, isNotEmpty);
      expect(a.first.observation.timeSec, lessThan(2 + 4.0));
    });

    test('S3 a truck passes and masks the siren for a second: one alert, not two', () {
      final s = Synth(6);
      final x = mix([
        s.ride(sec),
        place(s.hiLo(11, amp: 0.03), 1.5, sec),
        place(s.engine(1.0, amp: 0.4, f0: 60), 6, sec), // the truck
      ]);
      expect(_alerts(x).where((a) => a.reason == SirenAlertReason.newEpisode), hasLength(1));
    });

    test('S4 two ambulances 40 s apart: two alerts (cooldown over)', () {
      final s = Synth(8);
      const len = 56.0;
      final x = mix([s.ride(len), place(s.hiLo(9, amp: 0.03), 2, len), place(s.hiLo(9, amp: 0.03), 44, len)]);
      expect(_alerts(x).where((a) => a.reason == SirenAlertReason.newEpisode), hasLength(2));
    });

    test('S5 the same siren for 40 s at a signal: never a stream of alerts', () {
      final s = Synth(3);
      const len = 44.0;
      final x = mix([s.ride(len, engineAmp: 0.02, windAmp: 0.01), place(s.wail(40, amp: 0.03), 2, len)]);
      final a = _alerts(x);
      expect(a, isNotEmpty);
      expect(a.length, lessThanOrEqualTo(2), reason: '$a');
    });

    test('S6 a very loud siren right next to the bike (clipping): still recognised', () {
      final s = Synth(10);
      final x = mix([s.ride(sec), place(s.hiLo(10, amp: 0.9), 2, sec)]);
      expect(_alerts(x), isNotEmpty);
    });

    test('S7 approaching ambulance (getting louder): a "closer" update or a near alert, never "moving away"', () {
      final s = Synth(12);
      final x = mix([s.ride(16), place(s.hiLo(14, amp: 0.004, ampAt: (t) => math.pow(10, 2.2 * t / 20).toDouble()), 1, 16)]);
      final a = _alerts(x);
      expect(a, isNotEmpty);
      expect(a.any((x) => x.observation.trend == SirenTrend.movingAway), isFalse);
    });

    test('S8 a one-second police "whoop" chirp: no alert (too short to be sure)', () {
      final s = Synth(13);
      final x = mix([s.ride(sec), place(s.yelp(1.0, amp: 0.04), 4, sec)]);
      expect(_alerts(x), isEmpty);
    });

    test('S9 phone playing music on its speaker the whole time: the engine stays quiet', () {
      final s = Synth(14);
      final x = mix([s.ride(sec), place(s.hiLo(10, amp: 0.04), 2, sec)]);
      expect(_alerts(x, suppressAt: (_) => true), isEmpty);
    });

    test('S10 rain + temple loudspeaker + a reversing beeper: no false siren', () {
      for (final seed in [1, 4, 8]) {
        final s = Synth(seed);
        final x = mix([s.ride(sec), s.rain(sec, amp: 0.05), s.templeMusic(sec, amp: 0.05), place(s.beeper(8), 3, sec)]);
        expect(_alerts(x), isEmpty, reason: 'seed $seed');
      }
    });

    test('S11 a far siren (quiet) does not shout at the rider: soft style when not isolated', () {
      final st = SoundAlertPolicy.sirenStyle(close: false, isolated: false);
      expect(st.speak, isFalse);
      expect(st.urgent, isFalse);
    });

    test('S12 rider with earbuds and music: a close siren is spoken, urgent and strong', () {
      const listening = ListeningState(headset: HeadsetKind.bluetooth, musicActive: true);
      expect(listening.isolated, isTrue);
      final st = SoundAlertPolicy.sirenStyle(close: true, isolated: listening.isolated);
      expect(st.speak, isTrue);
      expect(st.urgent, isTrue);
      expect(st.strongVibration, isTrue);
    });

    test('S13 a new ride forgets the last siren (reset): the first siren of the new ride alerts', () {
      final s = Synth(15);
      final x = mix([s.ride(sec), place(s.hiLo(10, amp: 0.03), 2, sec)]);
      final e = SoundAwarenessEngine();
      var first = 0, second = 0;
      for (var i = 0; i + 320 <= x.length; i += 320) {
        if (e.process(Float64List.sublistView(x, i, i + 320)).sirenAlert != null) first++;
      }
      e.reset();
      for (var i = 0; i + 320 <= x.length; i += 320) {
        if (e.process(Float64List.sublistView(x, i, i + 320)).sirenAlert != null) second++;
      }
      expect(first, greaterThan(0));
      expect(second, greaterThan(0), reason: 'cooldown of the old ride must not swallow the new ride\'s siren');
    });
  });
}
