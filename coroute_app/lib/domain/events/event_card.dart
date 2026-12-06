// v3.62 Upcoming trips (owner, 6 Dec 2026; canvases docs/design/v3.62_redesign/CommunityFeed_*.dc.html boards 4-7).
// The shared EventCard of GET /api/events (gateway/src/event_cards.js): community rides and operator trips in ONE list
// with an "Operator trips" tab. Pure Dart, no Flutter. Area only and a rounded distance, never a point; no rider names.

/// Early join on a trip (a head start to ask, never paid; at most 48 h, at most 60 % of the seats).
class EarlyJoinInfo {
  const EarlyJoinInfo({required this.opensAt, required this.everyoneAt, required this.seats, required this.taken, required this.groups, required this.phase, required this.eligible});
  final DateTime opensAt;
  final DateTime everyoneAt;
  final int seats;
  final int taken;
  final List<String> groups;

  /// before | early | everyone
  final String phase;
  final bool eligible;

  bool get open => phase == 'early';
  int get left => (seats - taken).clamp(0, seats);

  static EarlyJoinInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    DateTime at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v is num ? v.toInt() : 0);
    final groups = raw['groups'];
    return EarlyJoinInfo(
      opensAt: at(raw['opensAt']),
      everyoneAt: at(raw['everyoneAt']),
      seats: (raw['seats'] as num?)?.toInt() ?? 0,
      taken: (raw['taken'] as num?)?.toInt() ?? 0,
      groups: groups is List ? [for (final g in groups) g.toString()] : const [],
      phase: const ['before', 'early', 'everyone'].contains(raw['phase']) ? raw['phase'] as String : 'everyone',
      eligible: raw['eligible'] == true,
    );
  }
}

class EventCard {
  const EventCard({
    required this.eventId,
    required this.source,
    required this.title,
    required this.startAt,
    this.endAt,
    this.days = 1,
    this.kind = 'together',
    this.orgId = '',
    this.orgName = '',
    this.orgPhotoUrl,
    this.orgCity,
    this.coverUrl,
    this.meetArea = '',
    this.destName = '',
    this.aboutKm,
    this.seats,
    this.left,
    this.pillionSeatsFree,
    this.interestedCount = 0,
    this.myInterest = false,
    this.myStatus,
    this.opensAt,
    this.earlyJoin,
    this.state = 'open',
    this.open = const {},
  });

  final String eventId;

  /// community | operator
  final String source;
  final String title;
  final DateTime startAt;
  final DateTime? endAt;
  final int days;
  final String kind;
  final String orgId;
  final String orgName;
  final String? orgPhotoUrl;
  final String? orgCity;
  final String? coverUrl;
  final String meetArea;
  final String destName;
  final num? aboutKm;
  final int? seats;
  final int? left;
  final int? pillionSeatsFree;
  final int interestedCount;
  final bool myInterest;
  final String? myStatus;
  final DateTime? opensAt;
  final EarlyJoinInfo? earlyJoin;

  /// open | early | soon | full | cancelled
  final String state;

  /// How the app opens it: {type: clubRide, crewId, rideId} | {type: operatorTrip, ...}.
  final Map<String, Object> open;

  bool get operator => source == 'operator';
  String get openType => (open['type'] ?? '').toString();
  String get crewId => (open['crewId'] ?? orgId).toString();
  String get rideId => (open['rideId'] ?? eventId).toString();

  EventCard copyWith({bool? myInterest, int? interestedCount}) => EventCard(
        eventId: eventId, source: source, title: title, startAt: startAt, endAt: endAt, days: days, kind: kind, orgId: orgId,
        orgName: orgName, orgPhotoUrl: orgPhotoUrl, orgCity: orgCity, coverUrl: coverUrl, meetArea: meetArea, destName: destName,
        aboutKm: aboutKm, seats: seats, left: left, pillionSeatsFree: pillionSeatsFree, interestedCount: interestedCount ?? this.interestedCount,
        myInterest: myInterest ?? this.myInterest, myStatus: myStatus, opensAt: opensAt, earlyJoin: earlyJoin, state: state, open: open,
      );

  static EventCard? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['eventId']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    final start = raw['startAt'];
    if (id.isEmpty || title.isEmpty || start is! num || start <= 0) return null;
    DateTime? at(Object? v) => v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    int? n(Object? v) => v is num ? v.toInt() : null;
    final open = <String, Object>{};
    final o = raw['open'];
    if (o is Map) {
      o.forEach((k, v) {
        if (v is String || v is num) open[k.toString()] = v as Object;
      });
    }
    return EventCard(
      eventId: id,
      source: raw['source'] == 'operator' ? 'operator' : 'community',
      title: title,
      startAt: DateTime.fromMillisecondsSinceEpoch(start.toInt()),
      endAt: at(raw['endAt']),
      days: n(raw['days']) ?? 1,
      kind: raw['kind']?.toString() ?? 'together',
      orgId: raw['orgId']?.toString() ?? '',
      orgName: raw['orgName']?.toString() ?? '',
      orgPhotoUrl: raw['orgPhotoUrl'] as String?,
      orgCity: raw['orgCity'] as String?,
      coverUrl: raw['coverUrl'] as String?,
      meetArea: raw['meetArea']?.toString() ?? '',
      destName: raw['destName']?.toString() ?? '',
      aboutKm: raw['aboutKm'] is num ? raw['aboutKm'] as num : null,
      seats: n(raw['seats']),
      left: n(raw['left']),
      pillionSeatsFree: n(raw['pillionSeatsFree']),
      interestedCount: n(raw['interestedCount']) ?? 0,
      myInterest: raw['myInterest'] == true,
      myStatus: raw['myStatus'] as String?,
      opensAt: at(raw['opensAt']),
      earlyJoin: EarlyJoinInfo.fromJson(raw['earlyJoin']),
      state: const ['open', 'early', 'soon', 'full', 'cancelled'].contains(raw['state']) ? raw['state'] as String : 'open',
      open: open,
    );
  }

  static List<EventCard> listOf(Object? res) {
    final list = res is Map ? res['events'] : null;
    if (list is! List) return const [];
    return [for (final r in list) ?EventCard.fromJson(r)];
  }
}

/// The list filter (canvas board 4): date, distance, kind, community, free pillion seats, and the Operator trips tab.
class EventFilter {
  const EventFilter({this.range = EventRange.any, this.maxKm, this.kind, this.crewId, this.crewName, this.pillion = false, this.source = 'all'});
  final EventRange range;
  final int? maxKm;
  final String? kind;
  final String? crewId;
  final String? crewName;
  final bool pillion;

  /// all | community | operator
  final String source;

  static const List<int> kmChoices = [50, 100, 250, 500];

  EventFilter copyWith({EventRange? range, int? maxKm, bool clearKm = false, String? kind, bool clearKind = false, String? crewId, String? crewName, bool clearCrew = false, bool? pillion, String? source}) => EventFilter(
        range: range ?? this.range,
        maxKm: clearKm ? null : (maxKm ?? this.maxKm),
        kind: clearKind ? null : (kind ?? this.kind),
        crewId: clearCrew ? null : (crewId ?? this.crewId),
        crewName: clearCrew ? null : (crewName ?? this.crewName),
        pillion: pillion ?? this.pillion,
        source: source ?? this.source,
      );

  /// Query string for GET /api/events (lat / lng only when a distance is picked and a fix is known; rounded to ~1 km).
  String query({DateTime? now, double? lat, double? lng}) {
    final t = now ?? DateTime.now();
    final q = <String, String>{};
    final (from, to) = range.window(t);
    if (from != null) q['from'] = '${from.millisecondsSinceEpoch}';
    if (to != null) q['to'] = '${to.millisecondsSinceEpoch}';
    if (kind != null) q['kind'] = kind!;
    if (crewId != null) q['crewId'] = crewId!;
    if (pillion) q['pillion'] = '1';
    if (source != 'all') q['source'] = source;
    if (maxKm != null && lat != null && lng != null) {
      q['lat'] = lat.toStringAsFixed(2);
      q['lng'] = lng.toStringAsFixed(2);
      q['km'] = '$maxKm';
    }
    if (q.isEmpty) return '';
    return '?${q.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
  }
}

enum EventRange {
  any,
  weekend,
  next7,
  month;

  String get label => switch (this) { any => 'Any date', weekend => 'This weekend', next7 => 'Next 7 days', month => 'This month' };

  /// (from, to) in local time; null = no bound.
  (DateTime?, DateTime?) window(DateTime now) {
    final day = DateTime(now.year, now.month, now.day);
    switch (this) {
      case any:
        return (null, null);
      case weekend:
        // Saturday 00:00 to Monday 00:00 of this week (on Sunday: today to Monday).
        final toSat = (DateTime.saturday - day.weekday) % 7;
        final sat = day.weekday == DateTime.sunday ? day.subtract(const Duration(days: 1)) : day.add(Duration(days: toSat));
        final from = sat.isBefore(now) ? now : sat;
        return (from, sat.add(const Duration(days: 2)));
      case next7:
        return (now, day.add(const Duration(days: 8)));
      case month:
        return (now, DateTime(now.year, now.month + 1, 1));
    }
  }
}

/// Calendar helpers (board 5): trips per day of a month.
class EventCalendar {
  EventCalendar._();

  static DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

  /// Trips by local day (a multi-day trip shows on each of its days in the month).
  static Map<DateTime, List<EventCard>> byDay(List<EventCard> cards, {required int year, required int month}) {
    final out = <DateTime, List<EventCard>>{};
    for (final c in cards) {
      final d0 = dayOf(c.startAt);
      for (var i = 0; i < c.days.clamp(1, 14); i++) {
        final d = DateTime(d0.year, d0.month, d0.day + i);
        if (d.year == year && d.month == month) (out[d] ??= []).add(c);
      }
    }
    return out;
  }

  /// Leading blank cells for a Monday-first month grid.
  static int leadingBlanks(int year, int month) => DateTime(year, month, 1).weekday - 1;
  static int daysIn(int year, int month) => DateTime(year, month + 1, 0).day;

  static const List<String> months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

  /// TalkBack words of a day cell: "21 December, 4 trips".
  static String dayLabel(DateTime d, int count) => '${d.day} ${months[d.month - 1]}, ${count == 0 ? 'no trips' : count == 1 ? '1 trip' : '$count trips'}';
}
