// v3.64 real-world intercom sweep: talking to the group over a patchy mobile network (pure jitter buffer).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/audio/voice_jitter.dart';

Int16List f(int v) => Int16List(640)..fillRange(0, 640, v);

/// Plays a talk spurt of [n] frames through the buffer; [arrive] gives each frame's arrival time (null = lost).
({List<JitterPull> out, VoiceJitterBuffer jb}) talk(int n, int? Function(int seq) arrive, {int frameMs = 40}) {
  final jb = VoiceJitterBuffer(frameMs: frameMs);
  final events = <(int, int)>[for (var s = 0; s < n; s++) if (arrive(s) != null) (arrive(s)!, s)]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <JitterPull>[];
  var i = 0;
  final end = (events.isEmpty ? 0 : events.last.$1) + 2000;
  for (var t = 0; t <= end; t += frameMs) {
    while (i < events.length && events[i].$1 <= t) {
      jb.push(events[i].$2, f(events[i].$2 + 1), events[i].$1);
      i++;
    }
    if (i == events.length) jb.markEnded();
    final p = jb.pull(t);
    if (p.kind != JitterPullKind.wait) out.add(p);
  }
  return (out: out, jb: jb);
}

void main() {
  group('v3.64 intercom on real roads', () {
    test('V1 good 4G: every frame plays in order, delay at the minimum', () {
      final r = talk(50, (s) => s * 40 + 30);
      final seqs = [for (final p in r.out) if (p.kind == JitterPullKind.frame) p.seq];
      expect(seqs, List.generate(50, (i) => i));
      expect(r.jb.targetDelayMs, 40);
    });
    test('V2 one lost packet: concealed once, the rest plays', () {
      final r = talk(30, (s) => s == 10 ? null : s * 40 + 20);
      expect(r.jb.concealed, 1);
      expect(r.jb.played, 29);
    });
    test('V3 a burst of 3 lost packets (tower hand-over): concealed, no stall', () {
      final r = talk(40, (s) => (s >= 15 && s < 18) ? null : s * 40 + 20);
      expect(r.jb.played, 37);
      expect(r.jb.concealed, greaterThanOrEqualTo(1));
    });
    test('V4 a long gap (2 s, tunnel) is skipped, not added to the delay', () {
      final r = talk(100, (s) => (s >= 30 && s < 80) ? null : s * 40 + 20);
      expect(r.jb.played, 50);
      expect(r.jb.concealed, lessThan(10), reason: 'one concealed frame then skip');
    });
    test('V5 reordered packets play in the right order', () {
      final r = talk(20, (s) => s * 40 + (s.isOdd ? 0 : 35));
      final seqs = [for (final p in r.out) if (p.kind == JitterPullKind.frame) p.seq];
      for (var i = 1; i < seqs.length; i++) {
        expect(seqs[i], greaterThan(seqs[i - 1]));
      }
    });
    test('V6 jittery 3G (+-60 ms): the buffer grows its target but stays within 120 ms', () {
      final rnd = math.Random(3);
      final r = talk(150, (s) => s * 40 + 20 + rnd.nextInt(120));
      expect(r.jb.targetDelayMs, inInclusiveRange(40, 120));
      expect(r.jb.played, greaterThan(140));
    });
    test('V7 duplicate packets (resend) are played once', () {
      final jb = VoiceJitterBuffer();
      for (var s = 0; s < 10; s++) {
        jb.push(s, f(s), s * 40);
        jb.push(s, f(s), s * 40 + 5);
      }
      jb.markEnded();
      final played = <int>[];
      for (var t = 0; t < 1000; t += 40) {
        final p = jb.pull(t);
        if (p.kind == JitterPullKind.frame) played.add(p.seq);
      }
      expect(played, List.generate(10, (i) => i));
    });
    test('V8 a very late packet (after its turn) is dropped, not played out of order', () {
      final jb = VoiceJitterBuffer();
      for (var s = 0; s < 6; s++) {
        if (s != 2) jb.push(s, f(s), s * 40);
      }
      final first = <int>[];
      for (var t = 0; t < 400; t += 40) {
        final p = jb.pull(t);
        if (p.kind != JitterPullKind.wait) first.add(p.seq);
      }
      jb.push(2, f(2), 600);
      final p = jb.pull(640);
      expect(p.seq == 2 && p.kind == JitterPullKind.frame, isFalse);
    });
    test('V9 the queue never grows beyond 600 ms (no ever-growing delay on a long talk)', () {
      final jb = VoiceJitterBuffer();
      for (var s = 0; s < 60; s++) {
        jb.push(s, f(s), 0); // everything arrives at once (a stalled network flushes)
      }
      expect(jb.bufferedMs, lessThanOrEqualTo(jb.maxQueueMs));
    });
    test('V10 a new talk spurt after reset starts clean at the minimum delay', () {
      final jb = VoiceJitterBuffer();
      final rnd = math.Random(5);
      for (var s = 0; s < 80; s++) {
        jb.push(s, f(s), s * 40 + rnd.nextInt(150));
        jb.pull(s * 40);
      }
      jb.reset();
      expect(jb.targetDelayMs, jb.minDelayMs);
      expect(jb.bufferedFrames, 0);
    });
  });
}
