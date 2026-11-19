import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/net/slow_link.dart';
import 'package:coroute_app/domain/perf/background_job_gate.dart';
import 'package:coroute_app/domain/perf/perf_stats.dart';
import 'package:coroute_app/domain/tracking/ride_kill_detector.dart';

void main() {
  test('rolling stat keeps a bounded window and gives nearest-rank percentiles', () {
    final r = RollingStat(capacity: 5);
    for (final v in [100, 200, 300, 400, 500, 600]) {
      r.add(v);
    }
    expect(r.count, 5); // 100 dropped
    expect(r.total, 6);
    expect(r.percentile(50), 400);
    expect(r.percentile(95), 600);
    expect(r.max, 600);
    r.add(-5); // garbage ignored
    expect(r.total, 6);
  });

  test('perf summary flags slow metrics and flushes at most every 10 min, only when new', () {
    var now = 0;
    final p = PerfStats(clock: () => now);
    expect(p.takeFlush(), isFalse); // nothing measured
    p.add('cold_start', 2400);
    p.add('link_rtt', 300);
    now = 11 * 60 * 1000;
    expect(p.takeFlush(), isTrue);
    final s = p.summary();
    expect((s['cold_start'] as Map)['slow'], isTrue); // target 1500 ms
    expect((s['link_rtt'] as Map)['slow'], isFalse);
    expect(p.takeFlush(force: true), isFalse); // nothing new since
    p.add('reconnect', 4000);
    expect(p.takeFlush(), isFalse); // too soon
    expect(p.takeFlush(force: true), isTrue); // diagnostics upload
  });

  test('slow link: enters above 1.2 s smoothed after 3 samples, leaves below 0.6 s, no flapping', () {
    final d = SlowLinkDetector();
    expect(d.addRtt(3000), isFalse); // one sample is not enough
    expect(d.addRtt(3000), isFalse);
    expect(d.addRtt(3000), isTrue);
    expect(d.slow, isTrue);
    d.addRtt(900); // between exit and enter: stays slow
    expect(d.slow, isTrue);
    for (var i = 0; i < 10 && d.slow; i++) {
      d.addRtt(150);
    }
    expect(d.slow, isFalse);
    d.addRtt(1300); // one spike on a good link does not switch
    expect(d.slow, isFalse);
    d.reset();
    expect(d.smoothedMs, isNull);
  });

  test('closed during a ride: only gaps between 2 min and 12 h count', () {
    const t = 1000000000;
    expect(RideKillDetector.gapOnStart(lastBeatMs: null, nowMs: t), isNull);
    expect(RideKillDetector.gapOnStart(lastBeatMs: t - 60 * 1000, nowMs: t), isNull); // quick restart
    expect(RideKillDetector.gapOnStart(lastBeatMs: t - 14 * 60 * 1000, nowMs: t)!.inMinutes, 14);
    expect(RideKillDetector.gapOnStart(lastBeatMs: t - 13 * 3600 * 1000, nowMs: t), isNull); // old leftover
    expect(RideKillDetector.message(const Duration(minutes: 75)), contains('1 h 15 min'));
  });

  test('background jobs: never during safety, Wi-Fi or charging always, mobile only small and >= 30 %', () {
    expect(BackgroundJobGate.allowed(safetyBusy: true, network: 'wifi', batteryPct: 90, charging: true), isFalse);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'none', batteryPct: 90, charging: true), isFalse);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'wifi', batteryPct: 5, charging: false), isTrue);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'mobile', batteryPct: 20, charging: false), isFalse);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'mobile', batteryPct: 50, charging: false), isTrue);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'mobile', batteryPct: 50, charging: false, smallJob: false), isFalse);
    expect(BackgroundJobGate.allowed(safetyBusy: false, network: 'mobile', batteryPct: 10, charging: true), isTrue);
  });
}
