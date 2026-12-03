// v3.62 wave 6 Ride log (board Profile_Rides): which saved rides a filter shows, and the month groups with their
// totals. Pure Dart so the rules are tested without Flutter.
//
// The board also has a "Club" filter and "Pick dates"; a saved trip carries no club (TripHistoryModel has no crew
// field), so "Club" is left out rather than guessed, and the date range picker is not built (the four periods cover
// the board's presets).

/// What kind of ride a log filter keeps.
enum RideLogKind {
  all('All'),
  solo('Solo'),
  group('Group'),
  commute('Commute');

  const RideLogKind(this.label);
  final String label;
}

/// How far back the log looks.
enum RideLogPeriod {
  week('This week'),
  days30('Last 30 days'),
  year('This year'),
  all('All time');

  const RideLogPeriod(this.label);
  final String label;

  /// The first moment the period covers (null = no limit). Week starts on Monday.
  DateTime? startFrom(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    return switch (this) {
      RideLogPeriod.week => today.subtract(Duration(days: today.weekday - 1)),
      RideLogPeriod.days30 => today.subtract(const Duration(days: 30)),
      RideLogPeriod.year => DateTime(now.year),
      RideLogPeriod.all => null,
    };
  }
}

/// The few facts of a saved ride the log needs (kept apart from the model so tests need no JSON).
class RideLogEntry {
  const RideLogEntry({required this.id, required this.startMs, required this.km, required this.riders, required this.rideKind, this.group = false});
  final String id;
  final int startMs;
  final double km;
  final int riders;

  /// The ride kind wire string (`together`, `commute`, ...).
  final String rideKind;

  /// v3.62 QA fix: a group ride even with one rider in it (the convoy had 2+ seats; `TripHistoryModel.isGroupRide`).
  final bool group;

  bool get isCommute => rideKind == 'commute';
  bool get isGroup => !isCommute && (group || riders > 1);
  bool get isSolo => !isCommute && !isGroup;
}

/// One month of the log: "November 2026 · 612 km · 9 rides".
class RideLogMonth {
  const RideLogMonth({required this.year, required this.month, required this.ids, required this.km});
  final int year;
  final int month;
  final List<String> ids;
  final double km;
  int get rides => ids.length;
}

class RideLog {
  RideLog._();

  static bool keeps(RideLogEntry e, RideLogKind kind) => switch (kind) {
        RideLogKind.all => true,
        RideLogKind.solo => e.isSolo,
        RideLogKind.group => e.isGroup,
        RideLogKind.commute => e.isCommute,
      };

  /// The entries the filters keep, newest first.
  static List<RideLogEntry> filter(List<RideLogEntry> all, {RideLogKind kind = RideLogKind.all, RideLogPeriod period = RideLogPeriod.all, required DateTime now}) {
    final from = period.startFrom(now)?.millisecondsSinceEpoch;
    final out = [
      for (final e in all)
        if (keeps(e, kind) && (from == null || e.startMs >= from)) e,
    ]..sort((a, b) => b.startMs.compareTo(a.startMs));
    return out;
  }

  /// Month groups in the order of [entries] (newest first when [entries] is).
  static List<RideLogMonth> months(List<RideLogEntry> entries) {
    final order = <String>[];
    final ids = <String, List<String>>{};
    final km = <String, double>{};
    final ym = <String, (int, int)>{};
    for (final e in entries) {
      final d = DateTime.fromMillisecondsSinceEpoch(e.startMs);
      final k = '${d.year}-${d.month}';
      if (!ids.containsKey(k)) {
        order.add(k);
        ids[k] = [];
        km[k] = 0;
        ym[k] = (d.year, d.month);
      }
      ids[k]!.add(e.id);
      km[k] = km[k]! + (e.km > 0 ? e.km : 0);
    }
    return [for (final k in order) RideLogMonth(year: ym[k]!.$1, month: ym[k]!.$2, ids: ids[k]!, km: km[k]!)];
  }
}
