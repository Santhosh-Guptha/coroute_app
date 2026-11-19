import 'dart:async';

import '../../domain/diag/diag_log.dart';
import '../../domain/perf/perf_stats.dart';

/// v3.64 B18: writes the speed timers (PerfStats) into the diagnostics log, at most every 10 minutes and only when
/// something new was measured, plus right before a diagnostics upload. Numbers only, no personal data.
class PerfDiagFlusher {
  PerfDiagFlusher._();
  static Timer? _timer;

  static void start() {
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => _flush(force: false));
  }

  /// Called before a diagnostics upload so the upload carries the latest numbers.
  static void flushNow() => _flush(force: true);

  static void _flush({required bool force}) {
    try {
      final stats = PerfStats.instance;
      if (!stats.takeFlush(force: force)) return;
      DiagLog.info(DiagCat.diag, 'perf', stats.summary());
    } catch (_) {/* diagnostics must never break the app */}
  }
}
