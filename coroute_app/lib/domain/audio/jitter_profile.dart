// v3.64 field fix ("intercom works when everyone has stopped, but not while riding"): each incoming voice stream
// got a fresh jitter buffer capped at 120 ms. On 4G at riding speed (cell handovers, radio sleep, bursts) arrival
// gaps of 200-400 ms are normal, so frames came after their play time and were concealed or dropped: choppy or
// silent voice while moving, fine when parked. The profile remembers how lossy the last streams were and gives
// the next stream a deeper buffer (a little more delay, far fewer gaps). It recovers slowly as the link improves.
// Pure Dart, tested in test/rider_field_fixes_364_test.dart.

class JitterBounds {
  final int minDelayMs;
  final int maxDelayMs;
  final int maxQueueMs;
  const JitterBounds(this.minDelayMs, this.maxDelayMs, this.maxQueueMs);
}

class JitterProfile {
  /// Smoothed share of frames lost or late in recent streams (0..1).
  double lossEwma = 0;
  int streams = 0;

  /// One finished incoming stream: [good] frames played, [lost] concealed (lost or late).
  void record(int good, int lost) {
    final total = good + lost;
    if (total < 5) return; // a blip says nothing about the link
    final ratio = lost / total;
    // Rises fast (a bad link hurts at once), falls slower (one good stream does not undo a bad stretch).
    final w = ratio > lossEwma ? 0.6 : 0.25;
    lossEwma = lossEwma + (ratio - lossEwma) * w;
    streams++;
  }

  /// Buffer limits for the next stream.
  JitterBounds get bounds {
    if (lossEwma >= 0.10) return const JitterBounds(120, 400, 1000);
    if (lossEwma >= 0.03) return const JitterBounds(80, 240, 800);
    return const JitterBounds(40, 120, 600);
  }
}
