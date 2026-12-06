/// v3.62 trip planner rules (pure Dart; gateway twin src/itinerary.js). Editing (add / move / remove stops with time
/// shifts, days, rest days), totals, the daylight check, the change list, readiness, rider days and labels.
library;

import 'dart:math' as math;

import '../trips/trip_checklist.dart';
import 'trip_planner_models.dart';

class PlannerLimits {
  PlannerLimits._();
  static const int days = 14;
  static const int stopsPerDay = 12;
  static const int name = 60;
  static const int stopNote = 60;
  static const int stayNote = 120;
  static const int planBNote = 80;
  static const int changeNote = 140;
  static const int luggageNote = 120;
  static const int carry = TripChecklist.maxItems;
}

class PlannerRules {
  PlannerRules._();

  // ------------------------------------------------------------------ time
  static final RegExp _hhmm = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
  static bool validTime(String at) => _hhmm.hasMatch(at);
  static int? minutesOf(String at) => validTime(at) ? int.parse(at.substring(0, 2)) * 60 + int.parse(at.substring(3)) : null;
  static String timeOf(int minutes) {
    final m = minutes.clamp(0, 23 * 60 + 59);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  /// "8:15 am" from "08:15"; '' for no time.
  static String clock12(String at) {
    final m = minutesOf(at);
    if (m == null) return '';
    final h = m ~/ 60;
    return '${((h + 11) % 12) + 1}:${(m % 60).toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
  }

  /// Shifts a time by [delta] minutes (kept inside the day); '' stays ''.
  static String shift(String at, int delta) {
    final m = minutesOf(at);
    return m == null ? at : timeOf(m + delta);
  }

  /// The date of day n (1-based) from 'YYYY-MM-DD'; null without a start date.
  static DateTime? dateOf(Itinerary it, int n) {
    final d = DateTime.tryParse(it.startDate);
    return d == null ? null : DateTime(d.year, d.month, d.day + n - 1);
  }

  static const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "Sat 10 Jan" ('' without a start date).
  static String dayDate(Itinerary it, int n) {
    final d = dateOf(it, n);
    return d == null ? '' : '${_wd[d.weekday - 1]} ${d.day} ${_mo[d.month - 1]}';
  }

  /// "9 to 13 Jan" / "30 Jan to 2 Feb".
  static String dateRange(Itinerary it) {
    final a = dateOf(it, 1), b = dateOf(it, it.days.length);
    if (a == null || b == null) return '';
    if (a.month == b.month) return a.day == b.day ? '${a.day} ${_mo[a.month - 1]}' : '${a.day} to ${b.day} ${_mo[b.month - 1]}';
    return '${a.day} ${_mo[a.month - 1]} to ${b.day} ${_mo[b.month - 1]}';
  }

  static String isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ------------------------------------------------------------------ ids
  static String newStopId(Iterable<PlanStop> existing, int seed) {
    final used = {for (final s in existing) s.id};
    var n = seed.abs();
    while (true) {
      final id = 's${n.toRadixString(36)}';
      final c = id.length > 12 ? id.substring(0, 12) : id;
      if (!used.contains(c)) return c;
      n++;
    }
  }

  // ------------------------------------------------------------------ editing
  static List<PlanDay> _renumber(List<PlanDay> days) => [for (var i = 0; i < days.length; i++) days[i].copyWith(n: i + 1)];

  static Itinerary _withDay(Itinerary it, int n, PlanDay d) => it.copyWith(days: [for (final x in it.days) x.n == n ? d : x]);

  /// A new day at the end (null when the trip already has 14 days).
  static Itinerary? addDay(Itinerary it, {bool rest = false}) {
    if (it.days.length >= PlannerLimits.days) return null;
    final prev = it.days.isEmpty ? null : it.days.last;
    final startName = prev?.stay?.area ?? '';
    final d = PlanDay(
      n: it.days.length + 1,
      kind: rest ? DayKind.rest : DayKind.ride,
      title: rest ? 'Rest day' : '',
      start: PlanStart(name: startName, at: rest ? '' : '06:00'),
      stay: rest && prev?.stay != null ? PlanStay(area: prev!.stay!.area) : null,
    );
    return it.copyWith(days: [...it.days, d]);
  }

  static Itinerary removeDay(Itinerary it, int n) => it.copyWith(days: _renumber([for (final d in it.days) if (d.n != n) d]));

  /// Ride day <-> rest day (a rest day has no stops, start time or Plan B).
  static Itinerary setRest(Itinerary it, int n, bool rest) {
    final d = it.days[n - 1];
    return _withDay(it, n, rest
        ? d.copyWith(kind: DayKind.rest, stops: const [], start: d.start.copyWith(at: ''), clearPlanB: true, title: d.title.isEmpty ? 'Rest day' : d.title)
        : d.copyWith(kind: DayKind.ride, start: d.start.copyWith(at: d.start.at.isEmpty ? '06:00' : d.start.at), title: d.title == 'Rest day' ? '' : d.title));
  }

  static Itinerary updateDay(Itinerary it, PlanDay day) => _withDay(it, day.n, day);

  /// Adds a stop at [index] (default: before the stay, else at the end). Times of the later stops move by its wait.
  /// Null when the day already has 12 stops.
  static PlanDay? addStop(PlanDay d, PlanStop stop, {int? index}) {
    if (d.stops.length >= PlannerLimits.stopsPerDay) return null;
    final stayAt = d.stops.indexWhere((s) => s.kind == StopKind.stay);
    final at = (index ?? (stop.kind == StopKind.stay || stayAt < 0 ? d.stops.length : stayAt)).clamp(0, d.stops.length);
    final list = [...d.stops];
    final shiftBy = stop.waitMin;
    for (var i = at; i < list.length; i++) {
      list[i] = list[i].copyWith(at: shift(list[i].at, shiftBy));
    }
    list.insert(at, stop);
    return d.copyWith(stops: list, km: math.max(d.km, stop.km));
  }

  /// Where a new stop lands: after the previous stop, how far on, and how much later the rest moves.
  /// ("After Fuel at Gokavaram · 35 km on, 80 km from the start. Times after it move by 40 min.")
  static String addStopHint(PlanDay d, PlanStop stop, {int? index}) {
    final stayAt = d.stops.indexWhere((s) => s.kind == StopKind.stay);
    final at = (index ?? (stop.kind == StopKind.stay || stayAt < 0 ? d.stops.length : stayAt)).clamp(0, d.stops.length);
    final prev = at > 0 ? d.stops[at - 1] : null;
    final where = prev == null ? 'First stop of the day' : 'After ${prev.name}';
    final on = prev == null ? '' : ' · ${math.max(0, stop.km - prev.km)} km on, ${stop.km} km from the start';
    final later = at < d.stops.length && stop.waitMin > 0 ? '. Times after it move by ${stop.waitMin} min; you can change them.' : '.';
    return '$where$on$later';
  }

  static PlanDay removeStop(PlanDay d, String id) {
    final i = d.stops.indexWhere((s) => s.id == id);
    if (i < 0) return d;
    final gone = d.stops[i];
    final list = [...d.stops]..removeAt(i);
    for (var j = i; j < list.length; j++) {
      list[j] = list[j].copyWith(at: shift(list[j].at, -gone.waitMin));
    }
    return d.copyWith(stops: list);
  }

  /// Moves a stop one place up (-1) or down (+1). The times stay with their places (the host can change them).
  static PlanDay moveStop(PlanDay d, String id, int delta) {
    final i = d.stops.indexWhere((s) => s.id == id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= d.stops.length) return d;
    final list = [...d.stops];
    final a = list[i], b = list[j];
    list[i] = b.copyWith(at: a.at);
    list[j] = a.copyWith(at: b.at);
    return d.copyWith(stops: list);
  }

  static PlanDay replaceStop(PlanDay d, PlanStop stop) => d.copyWith(stops: [for (final s in d.stops) s.id == stop.id ? stop : s]);

  // ------------------------------------------------------------------ totals
  static int kmOf(PlanDay d) => d.isRest ? 0 : math.max(d.km, d.stops.fold<int>(0, (m, s) => math.max(m, s.km)));
  static int totalKm(Itinerary it) => it.days.fold(0, (s, d) => s + kmOf(d));
  static int nights(Itinerary it) => it.days.where((d) => d.stay != null).length;
  static int restDays(Itinerary it) => it.days.where((d) => d.isRest).length;

  /// The day's arrival: the stay stop's time, else the last stop's time ('' when none).
  static String arrivalOf(PlanDay d) {
    final stops = d.activeStops;
    final stay = stops.where((s) => s.kind == StopKind.stay && validTime(s.at));
    if (stay.isNotEmpty) return stay.last.at;
    final timed = stops.where((s) => validTime(s.at)).toList();
    return timed.isEmpty ? '' : timed.last.at;
  }

  /// "Hyderabad → Rajahmundry" style title of a day (the host's title wins).
  static String titleOf(PlanDay d) {
    if (d.title.trim().isNotEmpty) return d.title.trim();
    if (d.isRest) return d.stay != null ? 'Rest day at ${d.stay!.area}' : 'Rest day';
    final to = d.stay?.area ?? (d.stops.isEmpty ? '' : d.stops.last.name);
    if (d.start.name.isNotEmpty && to.isNotEmpty) return '${d.start.name} to $to';
    return 'Day ${d.n}';
  }

  /// TalkBack line of a day card: date, title, km, stops and stay.
  static String daySemantics(Itinerary it, PlanDay d) => [
        'Day ${d.n}',
        dayDate(it, d.n),
        titleOf(d),
        if (d.isRest) 'Rest day' else '${kmOf(d)} km',
        '${d.stops.length} ${d.stops.length == 1 ? 'stop' : 'stops'}',
        if (d.stay != null) 'Stay ${d.stay!.area}',
      ].where((x) => x.isNotEmpty).join(', ');

  // ------------------------------------------------------------------ daylight
  /// Sunset in local minutes (NOAA approximation, good to a few minutes) for a date and place; [tzOffsetMin] = +330 for
  /// India. Null near the poles (no sunset).
  static int? sunsetMinutes(DateTime date, double lat, double lng, {int tzOffsetMin = 330}) {
    final n = DateTime.utc(date.year, date.month, date.day).difference(DateTime.utc(date.year, 1, 1)).inDays + 1;
    final g = 2 * math.pi / 365 * (n - 1);
    final eqt = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g) - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g));
    final decl = 0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g) - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g);
    final latR = lat * math.pi / 180;
    final cosH = (math.cos(90.833 * math.pi / 180) / (math.cos(latR) * math.cos(decl))) - math.tan(latR) * math.tan(decl);
    if (cosH < -1 || cosH > 1) return null;
    final ha = math.acos(cosH) * 180 / math.pi;
    final utcMin = 720 - 4 * (lng - ha) - eqt;
    return ((utcMin + tzOffsetMin) % 1440).round();
  }

  /// The daylight line of a ride day and whether it is a warning (arrival less than 30 min before sunset, or after).
  /// Uses the stay / last stop / start point for the place; India's offset unless given.
  static ({String text, bool warn})? daylight(Itinerary it, PlanDay d, {int tzOffsetMin = 330}) {
    if (d.isRest) return null;
    final arrive = minutesOf(arrivalOf(d));
    final date = dateOf(it, d.n);
    final pts = [d.stay?.point, ...d.activeStops.reversed.map((s) => s.point), d.start.point].whereType<GeoPoint>();
    if (arrive == null || date == null || pts.isEmpty) return null;
    final p = pts.first;
    final sunset = sunsetMinutes(date, p.lat, p.lng, tzOffsetMin: tzOffsetMin);
    if (sunset == null) return null;
    final km = kmOf(d);
    final start = minutesOf(d.start.at);
    final hours = start == null ? null : ((arrive - start) / 60).round();
    final tail = '${km > 0 ? ' $km km' : ''}${hours != null && hours > 0 ? ', about $hours h with stops' : ''}${km > 0 || (hours ?? 0) > 0 ? '.' : ''}';
    final warn = arrive > sunset - 30;
    final head = 'Arrive ${clock12(timeOf(arrive))}; sunset ${clock12(timeOf(sunset))}.';
    return (text: warn ? '$head Riding after dark: start earlier or cut a stop.$tail' : '$head Plan keeps the ride in daylight.$tail', warn: warn);
  }

  // ------------------------------------------------------------------ riders and days
  static bool ridesDay(RiderDays? days, int n) => days == null || days.rides(n);

  /// "Day 2 to 3", "Day 4", or '' (the whole trip).
  static String daysLabel(RiderDays? d) => d == null ? '' : (d.fromDay == d.toDay ? 'Day ${d.fromDay}' : 'Day ${d.fromDay} to ${d.toDay}');

  /// TalkBack of a partial-day bar: "Rides Day 2, Day 3".
  static String ridesSemantics(RiderDays? d, int dayCount) =>
      'Rides ${[for (var n = 1; n <= dayCount; n++) if (ridesDay(d, n)) 'Day $n'].join(', ')}';

  static List<int> ridersPerDay(int dayCount, Iterable<RiderDays?> riders) =>
      [for (var n = 1; n <= dayCount; n++) riders.where((r) => ridesDay(r, n)).length];

  /// Where the rider joins / leaves, in words ("Day 2 start · Rajahmundry stay, 6:00 am").
  static String joinWords(Itinerary it, int day, String stopId, {bool leave = false}) {
    if (day < 1 || day > it.days.length) return '';
    final d = it.days[day - 1];
    if (stopId == 'start' || stopId.isEmpty) {
      return leave ? 'Day $day end · ${d.stay?.area ?? titleOf(d)}' : 'Day $day start · ${[d.start.name, clock12(d.start.at)].where((x) => x.isNotEmpty).join(', ')}';
    }
    if (stopId == 'end') return 'Day $day end · ${d.stay?.area ?? titleOf(d)}';
    final s = d.stops.where((x) => x.id == stopId);
    return s.isEmpty ? 'Day $day' : 'Day $day · ${s.first.name}${s.first.at.isNotEmpty ? ', ${clock12(s.first.at)}' : ''}';
  }

  // ------------------------------------------------------------------ carry list
  static CarryReadiness readiness(List<ChecklistItem> carry, Map<String, bool> checks) {
    final req = carry.where((i) => i.required), sug = carry.where((i) => !i.required);
    bool t(ChecklistItem i) => checks[i.id] == true;
    return CarryReadiness(
      requiredDone: req.where(t).length,
      requiredTotal: req.length,
      suggestedDone: sug.where(t).length,
      suggestedTotal: sug.length,
      requiredOpen: [for (final i in req) if (!t(i)) i.text],
    );
  }

  /// The carry list grouped by category, in the canvas order.
  static List<(CarryCategory, List<ChecklistItem>)> byCategory(List<ChecklistItem> carry) => [
        for (final c in CarryCategory.values)
          if (carry.any((i) => i.carryCategory == c)) (c, [for (final i in carry) if (i.carryCategory == c) i]),
      ];

  /// "21 items, 14 Required".
  static String carrySummary(List<ChecklistItem> carry) => '${carry.length} ${carry.length == 1 ? 'item' : 'items'}, ${carry.where((i) => i.required).length} Required';

  // ------------------------------------------------------------------ change list (twin of itinerary.diffItinerary)
  static List<PlanChange> diff(Itinerary? prev, Itinerary? next) {
    final out = <PlanChange>[];
    if (prev == null || next == null) return out;
    if (prev.startDate.isNotEmpty && next.startDate.isNotEmpty && prev.startDate != next.startDate) {
      out.add(PlanChange(kind: 'dates_changed', day: 0, text: 'Trip dates changed', from: prev.startDate, to: next.startDate));
    }
    final n = math.max(prev.days.length, next.days.length);
    String label(PlanStop s) => '${s.name}${s.at.isNotEmpty ? ', ${clock12(s.at)}' : ''}';
    for (var i = 0; i < n; i++) {
      final day = i + 1;
      final a = i < prev.days.length ? prev.days[i] : null;
      final b = i < next.days.length ? next.days[i] : null;
      if (a == null) {
        out.add(PlanChange(kind: 'day_added', day: day, text: 'Day added: Day $day', to: b!.title.isNotEmpty ? b.title : (b.isRest ? 'Rest day' : '')));
        continue;
      }
      if (b == null) {
        out.add(PlanChange(kind: 'day_removed', day: day, text: 'Day $day removed', from: a.title));
        continue;
      }
      if (a.start.at != b.start.at || a.start.name != b.start.name) {
        out.add(PlanChange(kind: 'start_changed', day: day, text: 'Day $day: start changed', from: [a.start.name, clock12(a.start.at)].where((x) => x.isNotEmpty).join(', '), to: [b.start.name, clock12(b.start.at)].where((x) => x.isNotEmpty).join(', ')));
      }
      final aIds = {for (var j = 0; j < a.stops.length; j++) a.stops[j].id: j};
      final bIds = {for (var j = 0; j < b.stops.length; j++) b.stops[j].id: j};
      for (final s in a.stops) {
        if (!bIds.containsKey(s.id)) out.add(PlanChange(kind: 'stop_removed', day: day, text: 'Day $day: ${s.name} removed', from: label(s)));
      }
      for (final s in b.stops) {
        if (!aIds.containsKey(s.id)) out.add(PlanChange(kind: 'stop_added', day: day, text: 'Day $day: ${s.name} added', to: label(s)));
      }
      final keptA = [for (final s in a.stops) if (bIds.containsKey(s.id)) s.id];
      final keptB = [for (final s in b.stops) if (aIds.containsKey(s.id)) s.id];
      for (final s in b.stops) {
        final j = aIds[s.id];
        if (j == null) continue;
        final o = a.stops[j];
        final placeMoved = o.name != s.name || o.km != s.km || o.point != s.point;
        final orderMoved = keptA.indexOf(s.id) != keptB.indexOf(s.id);
        if (placeMoved || orderMoved) {
          out.add(PlanChange(kind: 'stop_moved', day: day, text: 'Day $day: ${o.name} moved', from: '${o.name}, ${o.km} km', to: '${s.name}, ${s.km} km'));
        } else if (o.at != s.at && o.at.isNotEmpty && s.at.isNotEmpty) {
          out.add(PlanChange(kind: 'time_changed', day: day, text: 'Day $day: ${s.name} moved', from: clock12(o.at), to: clock12(s.at)));
        }
      }
      final sa = a.stay, sb = b.stay;
      if (sa?.area != sb?.area || sa?.name != sb?.name || sa?.point != sb?.point) {
        out.add(PlanChange(kind: 'stay_changed', day: day, text: 'Night $day stay changed', from: sa?.area ?? 'No stay', to: sb?.area ?? 'No stay'));
      }
      final pa = a.planB?.on ?? false, pb = b.planB?.on ?? false;
      if (pa != pb) out.add(PlanChange(kind: pb ? 'planb_on' : 'planb_off', day: day, text: pb ? 'Day $day: Plan B route is on' : 'Day $day: back to the main route'));
    }
    return out.take(40).toList();
  }

  // ------------------------------------------------------------------ host checks before publishing
  /// Plain problems that stop a publish (null = fine). Safety: never about the carry list (Required never blocks).
  static String? publishProblem(Itinerary it) {
    if (it.days.isEmpty) return 'Add at least one day.';
    if (it.startDate.isEmpty) return 'Pick the date of Day 1.';
    if (it.days.length > PlannerLimits.days) return 'Trips are up to ${PlannerLimits.days} days.';
    for (final d in it.days) {
      if (d.stops.length > PlannerLimits.stopsPerDay) return 'Day ${d.n}: up to ${PlannerLimits.stopsPerDay} stops.';
      if (d.stops.any((s) => s.name.trim().isEmpty)) return 'Day ${d.n}: every stop needs a name.';
    }
    return null;
  }

  /// "Tell 14 joined and 31 interested".
  static String tellLine(int joined, int interested) {
    final parts = [if (joined > 0) '$joined joined', if (interested > 0) '$interested interested'];
    return parts.isEmpty ? 'Nobody to tell yet' : 'Tell ${parts.join(' and ')}';
  }

  /// Minutes ago in words for the offline copy ("updated 2 min ago").
  static String updatedAgo(int servedAtMs, int nowMs) {
    if (servedAtMs <= 0) return '';
    final m = ((nowMs - servedAtMs) / 60000).floor();
    if (m < 1) return 'updated just now';
    if (m < 60) return 'updated $m min ago';
    final h = m ~/ 60;
    if (h < 48) return 'updated $h h ago';
    return 'updated ${h ~/ 24} days ago';
  }
}
