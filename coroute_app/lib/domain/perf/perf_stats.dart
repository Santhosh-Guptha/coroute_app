/// v3.64 B18: in-app speed timers (pure; no personal data).
///
/// What is measured, in milliseconds:
///  - `cold_start`: main() entered -> first frame drawn.
///  - `cockpit_open`: cockpit screen created -> its first frame.
///  - `link_rtt`: app PING -> server PONG on the live socket (a proxy for position delay to the group).
///  - `reconnect`: socket lost -> HELLO again (time the group could not see this rider).
/// Each metric keeps its last [RollingStat.capacity] samples; [PerfStats.summary] gives count, p50, p95 and max,
/// which the app writes into the diagnostics log every 10 minutes when something new was measured (and so into a
/// diagnostics upload). Targets are in [PerfTargets].
library;

/// Bounded sample window with percentiles.
class RollingStat {
  RollingStat({this.capacity = 50});
  final int capacity;
  final List<int> _samples = [];
  int total = 0;

  void add(int ms) {
    if (ms < 0 || ms > 24 * 3600 * 1000) return; // clock jumps and garbage
    _samples.add(ms);
    if (_samples.length > capacity) _samples.removeAt(0);
    total++;
  }

  int get count => _samples.length;
  bool get isEmpty => _samples.isEmpty;
  int? get last => _samples.isEmpty ? null : _samples.last;

  /// Nearest-rank percentile (0..100) of the kept samples.
  int? percentile(double p) {
    if (_samples.isEmpty) return null;
    final sorted = List<int>.of(_samples)..sort();
    final rank = ((p.clamp(0, 100) / 100) * sorted.length).ceil();
    return sorted[(rank - 1).clamp(0, sorted.length - 1)];
  }

  int? get max => _samples.isEmpty ? null : _samples.reduce((a, b) => a > b ? a : b);

  Map<String, Object?> toMap() => {'n': total, 'p50': percentile(50), 'p95': percentile(95), 'max': max};
}

/// Target values used in the docs and in the diagnostics summary (`slow` flags).
class PerfTargets {
  static const int coldStartMs = 1500;
  static const int cockpitOpenMs = 1000;
  static const int linkRttMs = 800;
  static const int reconnectMs = 10000;

  static int? of(String metric) => switch (metric) {
        'cold_start' => coldStartMs,
        'cockpit_open' => cockpitOpenMs,
        'link_rtt' => linkRttMs,
        'reconnect' => reconnectMs,
        _ => null,
      };
}

class PerfStats {
  PerfStats({int Function()? clock}) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);
  static final PerfStats instance = PerfStats();

  final int Function() _clock;
  final Map<String, RollingStat> _stats = {};
  int _lastFlushAt = 0;
  int _lastFlushTotal = 0;
  static const int flushEveryMs = 10 * 60 * 1000;

  /// Records one sample. Metric names are a fixed small set (see library doc); unknown names are kept too.
  void add(String metric, int ms) => (_stats[metric] ??= RollingStat()).add(ms);

  RollingStat? operator [](String metric) => _stats[metric];

  int get _total => _stats.values.fold(0, (s, r) => s + r.total);

  /// `{metric: {n, p50, p95, max, slow}}` for the metrics that have samples.
  Map<String, Object?> summary() => {
        for (final e in _stats.entries)
          if (!e.value.isEmpty)
            e.key: {
              ...e.value.toMap(),
              if (PerfTargets.of(e.key) != null) 'slow': (e.value.percentile(50) ?? 0) > PerfTargets.of(e.key)!,
            },
      };

  /// True (and the window restarts) when a summary should be written now: something new since the last one and
  /// at least [flushEveryMs] passed, or [force] (diagnostics upload).
  bool takeFlush({bool force = false}) {
    final now = _clock();
    final total = _total;
    if (total == _lastFlushTotal) return false;
    if (!force && now - _lastFlushAt < flushEveryMs) return false;
    _lastFlushAt = now;
    _lastFlushTotal = total;
    return true;
  }
}
