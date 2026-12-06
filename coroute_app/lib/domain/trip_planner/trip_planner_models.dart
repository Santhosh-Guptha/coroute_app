/// v3.62 end-to-end trip planner (owner-approved 6 Dec 2026; canvases docs/design/v3.62_redesign/TripPlanner_*.dc.html).
/// Pure Dart models of the ONE itinerary schema the gateway keeps for personal trips, club / community rides and
/// operator trips (gateway src/itinerary.js, src/trip_planner.js; docs/trip_plans_api_v364.md "Trip planner").
library;

import '../trips/trip_checklist.dart';

/// Whose trip this is. `trip`: a personal planned trip (ownerId = rideId = TRP- id); `club`: a club / community ride
/// (ownerId = crewId, rideId = crd_ id); `operator`: an operator trip (agent D); `crew` is an alias of club.
enum PlannerOwnerKind {
  trip,
  club,
  operator;

  static PlannerOwnerKind parse(String? s) => switch (s) {
        'club' || 'crew' => club,
        'operator' => operator,
        _ => trip,
      };
}

class PlannerOwner {
  const PlannerOwner(this.kind, this.ownerId, this.rideId);
  final PlannerOwnerKind kind;
  final String ownerId;
  final String rideId;

  /// A personal trip: the owner id is the trip id.
  factory PlannerOwner.trip(String tripId) => PlannerOwner(PlannerOwnerKind.trip, tripId, tripId);

  /// '/planner/club/crw_x/crd_y'.
  String get path => '/planner/${kind.name}/${Uri.encodeComponent(kind == PlannerOwnerKind.trip ? rideId : ownerId)}/${Uri.encodeComponent(rideId)}';

  @override
  bool operator ==(Object other) => other is PlannerOwner && other.kind == kind && other.ownerId == ownerId && other.rideId == rideId;
  @override
  int get hashCode => Object.hash(kind, ownerId, rideId);
}

enum StopKind {
  fuel('FUEL', 'Fuel'),
  food('FOOD', 'Food'),
  sight('SIGHT', 'Sightseeing'),
  regroup('REGROUP', 'Regroup'),
  stay('STAY', 'Stay'),
  other('OTHER', 'Other');

  const StopKind(this.wire, this.label);
  final String wire;
  final String label;

  static StopKind parse(Object? s) => StopKind.values.firstWhere((k) => k.wire == '$s'.toUpperCase(), orElse: () => StopKind.other);
}

enum DayKind {
  ride('RIDE'),
  rest('REST');

  const DayKind(this.wire);
  final String wire;
  static DayKind parse(Object? s) => '$s'.toUpperCase() == 'REST' ? rest : ride;
}

class GeoPoint {
  const GeoPoint(this.lat, this.lng);
  final double lat;
  final double lng;

  static GeoPoint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'], lng = raw['lng'];
    if (lat is! num || lng is! num) return null;
    if (lat.abs() > 90 || lng.abs() > 180 || (lat == 0 && lng == 0)) return null;
    return GeoPoint(lat.toDouble(), lng.toDouble());
  }

  Map<String, Object?> toJson() => {'lat': lat, 'lng': lng};
  @override
  bool operator ==(Object other) => other is GeoPoint && other.lat == lat && other.lng == lng;
  @override
  int get hashCode => Object.hash(lat, lng);
}

String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');
int _i(Object? v) => v is num ? v.toInt() : 0;

class PlanStop {
  const PlanStop({required this.id, required this.kind, required this.name, this.point, this.at = '', this.waitMin = 0, this.km = 0, this.note = ''});
  final String id;
  final StopKind kind;
  final String name;
  final GeoPoint? point;

  /// 'HH:MM' (24 h) or '' (no time).
  final String at;
  final int waitMin;
  final int km;
  final String note;

  static PlanStop? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = _s(raw['name']).trim();
    if (name.isEmpty) return null;
    return PlanStop(
      id: _s(raw['id']),
      kind: StopKind.parse(raw['kind']),
      name: name,
      point: GeoPoint.fromJson(raw['point']),
      at: _s(raw['at']),
      waitMin: _i(raw['waitMin']),
      km: _i(raw['km']),
      note: _s(raw['note']),
    );
  }

  Map<String, Object?> toJson() => {
        if (id.isNotEmpty) 'id': id,
        'kind': kind.wire,
        'name': name,
        if (point != null) 'point': point!.toJson(),
        'at': at,
        'waitMin': waitMin,
        'km': km,
        'note': note,
      };

  PlanStop copyWith({StopKind? kind, String? name, GeoPoint? point, bool clearPoint = false, String? at, int? waitMin, int? km, String? note}) => PlanStop(
        id: id,
        kind: kind ?? this.kind,
        name: name ?? this.name,
        point: clearPoint ? null : (point ?? this.point),
        at: at ?? this.at,
        waitMin: waitMin ?? this.waitMin,
        km: km ?? this.km,
        note: note ?? this.note,
      );
}

class PlanStart {
  const PlanStart({this.name = '', this.point, this.at = ''});
  final String name;
  final GeoPoint? point;
  final String at;

  static PlanStart fromJson(Object? raw) => raw is Map ? PlanStart(name: _s(raw['name']), point: GeoPoint.fromJson(raw['point']), at: _s(raw['at'])) : const PlanStart();
  Map<String, Object?> toJson() => {'name': name, if (point != null) 'point': point!.toJson(), 'at': at};
  PlanStart copyWith({String? name, GeoPoint? point, String? at}) => PlanStart(name: name ?? this.name, point: point ?? this.point, at: at ?? this.at);
}

/// The night's stay. [area] is public; [name] and [point] come only to riders who are in (the gateway redacts them,
/// [exactHidden] tells the app there is an exact place it may not show yet). [costEstimate]: a plain per-rider
/// estimate, nothing is collected in CoRoute.
class PlanStay {
  const PlanStay({required this.area, this.name = '', this.point, this.checkIn = '', this.note = '', this.costEstimate = 0, this.exactHidden = false});
  final String area;
  final String name;
  final GeoPoint? point;
  final String checkIn;
  final String note;
  final int costEstimate;
  final bool exactHidden;

  static PlanStay? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final area = _s(raw['area']).trim();
    if (area.isEmpty) return null;
    return PlanStay(
      area: area,
      name: _s(raw['name']),
      point: GeoPoint.fromJson(raw['point']),
      checkIn: _s(raw['checkIn']),
      note: _s(raw['note']),
      costEstimate: _i(raw['costEstimate']),
      exactHidden: raw['exactHidden'] == true,
    );
  }

  Map<String, Object?> toJson() => {
        'area': area,
        'name': name,
        if (point != null) 'point': point!.toJson(),
        'checkIn': checkIn,
        'note': note,
        'costEstimate': costEstimate,
      };

  PlanStay copyWith({String? area, String? name, GeoPoint? point, String? checkIn, String? note, int? costEstimate}) => PlanStay(
        area: area ?? this.area,
        name: name ?? this.name,
        point: point ?? this.point,
        checkIn: checkIn ?? this.checkIn,
        note: note ?? this.note,
        costEstimate: costEstimate ?? this.costEstimate,
      );
}

/// A weather Plan B route for one day: the host or trip lead switches it on ([on]); [decideBy] is the time the night
/// before. The gateway keeps every regroup of the main route in it.
class PlanB {
  const PlanB({this.on = false, this.decideBy = '20:00', this.note = '', this.stops = const [], this.km = 0, this.polyline = ''});
  final bool on;
  final String decideBy;
  final String note;
  final List<PlanStop> stops;
  final int km;
  final String polyline;

  static PlanB? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return PlanB(
      on: raw['on'] == true,
      decideBy: _s(raw['decideBy']).isEmpty ? '20:00' : _s(raw['decideBy']),
      note: _s(raw['note']),
      stops: raw['stops'] is List ? [for (final s in raw['stops'] as List) ?PlanStop.fromJson(s)] : const [],
      km: _i(raw['km']),
      polyline: _s(raw['polyline']),
    );
  }

  Map<String, Object?> toJson() => {'on': on, 'decideBy': decideBy, 'note': note, 'stops': [for (final s in stops) s.toJson()], 'km': km, 'polyline': polyline};
  PlanB copyWith({bool? on, String? decideBy, String? note, List<PlanStop>? stops, int? km}) =>
      PlanB(on: on ?? this.on, decideBy: decideBy ?? this.decideBy, note: note ?? this.note, stops: stops ?? this.stops, km: km ?? this.km, polyline: polyline);
}

class PlanDay {
  const PlanDay({
    required this.n,
    this.kind = DayKind.ride,
    this.title = '',
    this.start = const PlanStart(),
    this.stops = const [],
    this.km = 0,
    this.polyline = '',
    this.durationS = 0,
    this.stay,
    this.planB,
  });
  final int n;
  final DayKind kind;
  final String title;
  final PlanStart start;
  final List<PlanStop> stops;
  final int km;
  final String polyline;
  final int durationS;
  final PlanStay? stay;
  final PlanB? planB;

  bool get isRest => kind == DayKind.rest;

  /// The stops riders follow today (Plan B's when it is on).
  List<PlanStop> get activeStops => planB != null && planB!.on && planB!.stops.isNotEmpty ? planB!.stops : stops;

  static PlanDay fromJson(Object? raw, int n) {
    final m = raw is Map ? raw : const {};
    return PlanDay(
      n: n,
      kind: DayKind.parse(m['kind']),
      title: _s(m['title']),
      start: PlanStart.fromJson(m['start']),
      stops: m['stops'] is List ? [for (final s in m['stops'] as List) ?PlanStop.fromJson(s)] : const [],
      km: _i(m['km']),
      polyline: _s(m['polyline']),
      durationS: _i(m['durationS']),
      stay: PlanStay.fromJson(m['stay']),
      planB: PlanB.fromJson(m['planB']),
    );
  }

  Map<String, Object?> toJson() => {
        'n': n,
        'kind': kind.wire,
        'title': title,
        'start': start.toJson(),
        'stops': [for (final s in stops) s.toJson()],
        'km': km,
        'polyline': polyline,
        'durationS': durationS,
        'stay': stay?.toJson(),
        'planB': planB?.toJson(),
      };

  PlanDay copyWith({
    int? n,
    DayKind? kind,
    String? title,
    PlanStart? start,
    List<PlanStop>? stops,
    int? km,
    PlanStay? stay,
    bool clearStay = false,
    PlanB? planB,
    bool clearPlanB = false,
  }) =>
      PlanDay(
        n: n ?? this.n,
        kind: kind ?? this.kind,
        title: title ?? this.title,
        start: start ?? this.start,
        stops: stops ?? this.stops,
        km: km ?? this.km,
        polyline: polyline,
        durationS: durationS,
        stay: clearStay ? null : (stay ?? this.stay),
        planB: clearPlanB ? null : (planB ?? this.planB),
      );
}

/// The whole itinerary: Day 1's date (`YYYY-MM-DD`, the trip's time zone) and up to 14 days.
class Itinerary {
  const Itinerary({this.startDate = '', this.days = const []});
  final String startDate;
  final List<PlanDay> days;

  static Itinerary? fromJson(Object? raw) {
    if (raw is! Map || raw['days'] is! List) return null;
    final list = raw['days'] as List;
    return Itinerary(startDate: _s(raw['startDate']), days: [for (var i = 0; i < list.length; i++) PlanDay.fromJson(list[i], i + 1)]);
  }

  Map<String, Object?> toJson() => {'startDate': startDate, 'days': [for (final d in days) d.toJson()]};

  Itinerary copyWith({String? startDate, List<PlanDay>? days}) => Itinerary(startDate: startDate ?? this.startDate, days: days ?? this.days);
}

/// A carry-list item: the v3.57.7 checklist item with a category (Required = "please bring"; never blocks Start).
enum CarryCategory {
  gear('gear', 'Riding gear'),
  docs('docs', 'Documents'),
  medical('medical', 'Medical'),
  tools('tools', 'Tools and spares'),
  rain('rain', 'Rain'),
  pillion('pillion', 'Pillion'),
  other('other', 'Other');

  const CarryCategory(this.wire, this.label);
  final String wire;
  final String label;
  static CarryCategory parse(Object? s) => CarryCategory.values.firstWhere((c) => c.wire == '$s', orElse: () => CarryCategory.other);
}

extension CarryItemX on ChecklistItem {
  CarryCategory get carryCategory => CarryCategory.parse(category.isEmpty ? (auto.isNotEmpty ? 'medical' : 'other') : category);
}

enum Backpack {
  none('none', 'No backpack'),
  small('small', 'Small only'),
  any('any', 'Any size');

  const Backpack(this.wire, this.label);
  final String wire;
  final String label;
  static Backpack parse(Object? s) => Backpack.values.firstWhere((b) => b.wire == '$s', orElse: () => Backpack.small);
}

class Luggage {
  const Luggage({this.saddleL = 0, this.tankL = 0, this.backpack = Backpack.small, this.pillionBag = true, this.note = ''});
  final int saddleL;
  final int tankL;
  final Backpack backpack;
  final bool pillionBag;
  final String note;

  static Luggage? fromJson(Object? raw) => raw is Map
      ? Luggage(saddleL: _i(raw['saddleL']), tankL: _i(raw['tankL']), backpack: Backpack.parse(raw['backpack']), pillionBag: raw['pillionBag'] != false, note: _s(raw['note']))
      : null;
  Map<String, Object?> toJson() => {'saddleL': saddleL, 'tankL': tankL, 'backpack': backpack.wire, 'pillionBag': pillionBag, 'note': note};
  Luggage copyWith({int? saddleL, int? tankL, Backpack? backpack, bool? pillionBag, String? note}) => Luggage(
        saddleL: saddleL ?? this.saddleL,
        tankL: tankL ?? this.tankL,
        backpack: backpack ?? this.backpack,
        pillionBag: pillionBag ?? this.pillionBag,
        note: note ?? this.note,
      );
}

/// Join for some days: from / to (1-based) and where the rider joins / leaves ('start' / 'end' or a stop id).
class RiderDays {
  const RiderDays({required this.fromDay, required this.toDay, this.joinStopId = 'start', this.leaveStopId = 'end'});
  final int fromDay;
  final int toDay;
  final String joinStopId;
  final String leaveStopId;

  static RiderDays? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final f = _i(raw['fromDay']), t = _i(raw['toDay']);
    if (f < 1 || t < f) return null;
    return RiderDays(fromDay: f, toDay: t, joinStopId: _s(raw['joinStopId']).isEmpty ? 'start' : _s(raw['joinStopId']), leaveStopId: _s(raw['leaveStopId']).isEmpty ? 'end' : _s(raw['leaveStopId']));
  }

  Map<String, Object?> toJson() => {'fromDay': fromDay, 'toDay': toDay, 'joinStopId': joinStopId, 'leaveStopId': leaveStopId};
  bool rides(int day) => day >= fromDay && day <= toDay;
}

/// Carry-list progress: Required and Suggested counts and the Required items still open (text only, never values).
class CarryReadiness {
  const CarryReadiness({this.requiredDone = 0, this.requiredTotal = 0, this.suggestedDone = 0, this.suggestedTotal = 0, this.requiredOpen = const []});
  final int requiredDone;
  final int requiredTotal;
  final int suggestedDone;
  final int suggestedTotal;
  final List<String> requiredOpen;

  bool get ready => requiredTotal > 0 && requiredDone >= requiredTotal;

  static CarryReadiness? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final open = raw['requiredOpen'];
    return CarryReadiness(
      requiredDone: _i(raw['requiredDone']),
      requiredTotal: _i(raw['requiredTotal']),
      suggestedDone: _i(raw['suggestedDone']),
      suggestedTotal: _i(raw['suggestedTotal']),
      requiredOpen: open is List ? [for (final o in open.take(40)) '$o'] : const [],
    );
  }

  /// "Required 12 of 14 · Suggested 2 of 7".
  String get label => 'Required $requiredDone of $requiredTotal${suggestedTotal > 0 ? ' · Suggested $suggestedDone of $suggestedTotal' : ''}';
}

class PlannerRider {
  const PlannerRider({required this.userId, required this.name, this.days, this.ready});
  final String userId;
  final String name;
  final RiderDays? days;
  final CarryReadiness? ready;

  static PlannerRider? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _s(raw['userId']);
    if (id.isEmpty) return null;
    return PlannerRider(userId: id, name: _s(raw['name']).isEmpty ? 'Rider' : _s(raw['name']), days: RiderDays.fromJson(raw['days']), ready: CarryReadiness.fromJson(raw['ready']));
  }
}

/// One line of a change notice (stop removed / added / moved, time changed, day added / removed, stay changed, Plan B).
class PlanChange {
  const PlanChange({required this.kind, required this.day, required this.text, this.from = '', this.to = ''});
  final String kind;
  final int day;
  final String text;
  final String from;
  final String to;

  static PlanChange? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = _s(raw['text']);
    if (text.isEmpty) return null;
    return PlanChange(kind: _s(raw['kind']), day: _i(raw['day']), text: text, from: _s(raw['from']), to: _s(raw['to']));
  }

  @override
  bool operator ==(Object other) => other is PlanChange && other.kind == kind && other.day == day && other.text == text && other.from == from && other.to == to;
  @override
  int get hashCode => Object.hash(kind, day, text, from, to);
}

enum PlannerRole {
  host,
  lead,
  rider,
  interested,
  none;

  static PlannerRole parse(Object? s) => PlannerRole.values.firstWhere((r) => r.name == '$s', orElse: () => none);
}

/// GET /planner/:kind/:ownerId/:rideId -> {planner}. The host sees the draft; riders the published plan.
class PlannerView {
  const PlannerView({
    required this.owner,
    this.title = '',
    this.tz = 'Asia/Kolkata',
    this.tripId,
    this.startAt = 0,
    this.open = true,
    this.itinerary,
    this.published = false,
    this.rev = 0,
    this.publishedRev = 0,
    this.publishedAt = 0,
    this.changes = const [],
    this.changeNote = '',
    this.pendingChanges = const [],
    this.draftChanged = false,
    this.carry = const [],
    this.luggage,
    this.someDays = false,
    this.role = PlannerRole.none,
    this.inRide = false,
    this.canEdit = false,
    this.canPlanB = false,
    this.myDays,
    this.myChecks = const {},
    this.myReady = const CarryReadiness(),
    this.seenRev = 0,
    this.riders = const [],
    this.perDay = const [],
    this.seats = 0,
    this.joinedCount = 0,
    this.interestedCount = 0,
    this.servedAt = 0,
  });

  final PlannerOwner owner;
  final String title;
  final String tz;
  final String? tripId;
  final int startAt;
  final bool open;
  final Itinerary? itinerary;
  final bool published;
  final int rev;
  final int publishedRev;
  final int publishedAt;
  final List<PlanChange> changes;
  final String changeNote;
  final List<PlanChange> pendingChanges;
  final bool draftChanged;
  final List<ChecklistItem> carry;
  final Luggage? luggage;
  final bool someDays;
  final PlannerRole role;
  final bool inRide;
  final bool canEdit;
  final bool canPlanB;
  final RiderDays? myDays;
  final Map<String, bool> myChecks;
  final CarryReadiness myReady;
  final int seenRev;
  final List<PlannerRider> riders;
  final List<int> perDay;
  final int seats;
  final int joinedCount;
  final int interestedCount;

  /// When the gateway answered (the offline copy keeps the old value: "updated 2 min ago").
  final int servedAt;

  bool get hasDays => itinerary != null && itinerary!.days.isNotEmpty;

  /// A change notice this rider has not read yet.
  bool get unseenChanges => !canEdit && (changes.isNotEmpty || changeNote.isNotEmpty) && publishedRev > seenRev;

  static PlannerView? fromJson(Object? raw, PlannerOwner owner) {
    final m = raw is Map && raw['planner'] is Map ? raw['planner'] as Map : raw;
    if (m is! Map) return null;
    final me = m['me'] is Map ? m['me'] as Map : const {};
    List<PlanChange> changes(Object? v) => v is List ? [for (final c in v.take(40)) ?PlanChange.fromJson(c)] : const [];
    final counts = m['counts'] is Map ? m['counts'] as Map : const {};
    return PlannerView(
      owner: owner,
      title: _s(m['title']),
      tz: _s(m['tz']).isEmpty ? 'Asia/Kolkata' : _s(m['tz']),
      tripId: _s(m['tripId']).isEmpty ? null : _s(m['tripId']),
      startAt: _i(m['startAt']),
      open: m['open'] != false,
      itinerary: Itinerary.fromJson(m['itinerary']),
      published: m['published'] == true,
      rev: _i(m['rev']),
      publishedRev: _i(m['publishedRev']),
      publishedAt: _i(m['publishedAt']),
      changes: changes(m['changes']),
      changeNote: _s(m['changeNote']),
      pendingChanges: changes(m['pendingChanges']),
      draftChanged: m['draftChanged'] == true,
      carry: m['carry'] is List ? [for (final c in (m['carry'] as List).take(TripChecklist.maxItems)) ?ChecklistItem.fromJson(c)] : const [],
      luggage: Luggage.fromJson(m['luggage']),
      someDays: m['someDays'] == true,
      role: PlannerRole.parse(me['role']),
      inRide: me['inRide'] == true,
      canEdit: me['canEdit'] == true,
      canPlanB: me['canPlanB'] == true,
      myDays: RiderDays.fromJson(me['days']),
      myChecks: TripChecklist.checksFrom(me['checks']),
      myReady: CarryReadiness.fromJson(me['ready']) ?? const CarryReadiness(),
      seenRev: _i(me['seenRev']),
      riders: m['riders'] is List ? [for (final r in m['riders'] as List) ?PlannerRider.fromJson(r)] : const [],
      perDay: m['perDay'] is List ? [for (final v in m['perDay'] as List) _i(v)] : const [],
      seats: _i(m['seats']),
      joinedCount: _i(counts['joined']),
      interestedCount: _i(counts['interested']),
      servedAt: _i(m['servedAt']),
    );
  }
}

/// A hosted itinerary in "Duplicate a past trip" (GET /planner/mine).
class PastTrip {
  const PastTrip({required this.owner, required this.title, this.days = 0, this.startDate = '', this.riders = 0});
  final PlannerOwner owner;
  final String title;
  final int days;
  final String startDate;
  final int riders;

  static List<PastTrip> listFrom(Object? raw) {
    final list = raw is Map ? raw['trips'] : raw;
    if (list is! List) return const [];
    return [
      for (final r in list)
        if (r is Map && _s(r['rideId']).isNotEmpty)
          PastTrip(
            owner: PlannerOwner(PlannerOwnerKind.parse(_s(r['ownerKind'])), _s(r['ownerId']), _s(r['rideId'])),
            title: _s(r['title']).isEmpty ? 'Trip' : _s(r['title']),
            days: _i(r['days']),
            startDate: _s(r['startDate']),
            riders: _i(r['riders']),
          ),
    ];
  }
}
