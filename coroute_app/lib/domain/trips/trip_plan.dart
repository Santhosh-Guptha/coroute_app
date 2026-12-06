import 'package:intl/intl.dart';

import '../ride/ride_kind.dart';
import '../social/person_ref.dart';
import 'trip_checklist.dart';

/// v3.64 planned trips (docs/trip_plans_api_v364.md). Pure Dart: models, labels and rules for My trips, the
/// trip page, the Home section and trip push actions. A planned trip is NOT the live ride: no cockpit, no
/// tracking and no crash detection until the host taps Start ride.

enum TripStatus { planned, live, ended, cancelled, notStarted }

enum TripRsvp { going, maybe, invited, declined, none }

enum TripRole { host, cohost, rider, invited }

/// Everything a screen may offer for a trip (decided by [TripPlanRules.actionsFor]).
enum TripAction { invite, edit, changeTime, cancel, cohost, message, start, joinLive, rsvp, leave, heading, late, reminders, calendar, share }

TripStatus tripStatusOf(Object? v) => switch ('${v ?? ''}'.toUpperCase()) {
      'LIVE' || 'STARTED' || 'PAUSED' => TripStatus.live,
      'ENDED' => TripStatus.ended,
      'CANCELLED' || 'CANCELED' => TripStatus.cancelled,
      'NOT_STARTED' => TripStatus.notStarted,
      _ => TripStatus.planned,
    };

TripRsvp tripRsvpOf(Object? v) => switch ('${v ?? ''}'.toLowerCase()) {
      'going' => TripRsvp.going,
      'maybe' => TripRsvp.maybe,
      'invited' => TripRsvp.invited,
      'declined' => TripRsvp.declined,
      _ => TripRsvp.none,
    };

TripRole tripRoleOf(Object? v) => switch ('${v ?? ''}'.toLowerCase()) {
      'host' => TripRole.host,
      'cohost' => TripRole.cohost,
      'rider' => TripRole.rider,
      _ => TripRole.invited,
    };

String rsvpWire(TripRsvp r) => switch (r) {
      TripRsvp.going => 'going',
      TripRsvp.maybe => 'maybe',
      TripRsvp.declined => 'declined',
      TripRsvp.invited => 'invited',
      TripRsvp.none => '',
    };

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
int? _intOrNull(Object? v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
  return n == null || n <= 0 ? null : n;
}

double _double(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _str(Object? v, [int max = 120]) {
  final s = (v is String ? v : (v == null ? '' : '$v')).trim();
  return s.length > max ? s.substring(0, max) : s;
}

/// v3.64 a place of a planned trip with its position (start, destination, a stop, the meeting point). Route editing
/// prefills the planner from these. [valid] = real coordinates (a place given by name only has none).
class TripPlace {
  final double lat;
  final double lng;
  final String name;
  final String category;
  const TripPlace({required this.lat, required this.lng, this.name = '', this.category = 'REST'});
  bool get valid => lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);
  static TripPlace? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'], lng = raw['lng'];
    if (lat is! num || lng is! num) return null;
    final p = TripPlace(lat: lat.toDouble(), lng: lng.toDouble(), name: _str(raw['name']), category: _str(raw['category'], 16).isEmpty ? 'REST' : _str(raw['category'], 16).toUpperCase());
    return p.valid ? p : null;
  }
  Map<String, Object?> toJson({bool withCategory = false}) => {'lat': lat, 'lng': lng, 'name': name, if (withCategory) 'category': category};
}

/// Who may read / write a trip's chat (the gateway decides; this mirrors it for the screens).
enum TripChatAccess { none, read, write }

class TripCounts {
  final int going;
  final int maybe;
  final int invited;
  final int declined;
  const TripCounts({this.going = 0, this.maybe = 0, this.invited = 0, this.declined = 0});
  factory TripCounts.fromJson(Object? raw) {
    final m = raw is Map ? raw : const {};
    return TripCounts(going: _int(m['going']), maybe: _int(m['maybe']), invited: _int(m['invited']), declined: _int(m['declined']));
  }
  Map<String, int> toJson() => {'going': going, 'maybe': maybe, 'invited': invited, 'declined': declined};
}

/// v3.62 trip planner: a multi-day trip's day state. Each ride day is its own live ride: [nextDay] is the day Start
/// begins (0 while a day is live or the trip is over), [currentDay] the day riding now, [ran] the days already ridden.
class TripDays {
  const TripDays({this.count = 0, this.rideDays = 0, this.currentDay = 0, this.nextDay = 0, this.ran = const []});
  final int count;
  final int rideDays;
  final int currentDay;
  final int nextDay;
  final List<int> ran;

  bool get multi => count > 1;

  static TripDays? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int n(Object? v) => v is num ? v.toInt().clamp(0, 99) : 0;
    final d = TripDays(
      count: n(raw['count']),
      rideDays: n(raw['rideDays']),
      currentDay: n(raw['currentDay']),
      nextDay: n(raw['nextDay']),
      ran: raw['ran'] is List ? [for (final x in raw['ran'] as List) if (x is num) x.toInt()] : const [],
    );
    return d.count > 0 ? d : null;
  }

  Map<String, Object?> toJson() => {'count': count, 'rideDays': rideDays, 'currentDay': currentDay, 'nextDay': nextDay, 'ran': ran};

  /// "Start Day 2" on a multi-day trip; "Start ride" otherwise.
  static String startLabel(TripDays? d) => d != null && d.multi && d.nextDay > 0 ? 'Start Day ${d.nextDay}' : 'Start ride';
}

class TripSummary {
  final String tripId;
  final String name;
  final TripStatus status;
  final int? scheduledAt;
  final String startName;
  final String destinationName;
  final double distanceKm;
  final bool roundTrip;
  final String hostId;
  final String hostFirstName;
  final TripRole myRole;
  final TripRsvp myRsvp;
  final TripCounts counts;
  final int riderLimit;
  final String joinCode;
  final int updatedAt;

  /// The live ride's id while [status] is LIVE (gateway `groupId`), else ''.
  final String groupId;

  /// v3.64 trip chat (gateway `chatId` tc_..., unread count, whether I may write). '' = no chat for me.
  final String chatId;
  final int chatUnread;
  final bool chatCanSend;

  /// v3.57.7 the kind of ride (gateway `rideKind`; older gateways send none = together).
  final RideKind rideKind;

  /// v3.57.7 the meeting point's name (the calendar entry's place); '' when none.
  final String meetingPointName;

  /// v3.62 trip planner: the multi-day state (gateway `days`); null for a one-day trip or an older gateway.
  final TripDays? days;

  const TripSummary({
    required this.tripId,
    this.name = 'Trip',
    this.status = TripStatus.planned,
    this.scheduledAt,
    this.startName = '',
    this.destinationName = '',
    this.distanceKm = 0,
    this.roundTrip = false,
    this.hostId = '',
    this.hostFirstName = '',
    this.myRole = TripRole.invited,
    this.myRsvp = TripRsvp.none,
    this.counts = const TripCounts(),
    this.riderLimit = 0,
    this.joinCode = '',
    this.updatedAt = 0,
    this.groupId = '',
    this.chatId = '',
    this.chatUnread = 0,
    this.chatCanSend = false,
    this.rideKind = RideKind.together,
    this.meetingPointName = '',
    this.days,
  });

  factory TripSummary.fromJson(Map raw) => TripSummary(
        tripId: _str(raw['tripId'] ?? raw['groupId'], 80),
        name: _str(raw['name']).isEmpty ? 'Trip' : _str(raw['name']),
        status: tripStatusOf(raw['status']),
        scheduledAt: _intOrNull(raw['scheduledAt']),
        startName: _str(raw['startName']),
        destinationName: _str(raw['destinationName']),
        distanceKm: _double(raw['distanceKm']),
        roundTrip: raw['roundTrip'] == true,
        hostId: _str(raw['hostId'], 80),
        hostFirstName: _str(raw['hostFirstName'], 40),
        myRole: tripRoleOf(raw['myRole']),
        myRsvp: tripRsvpOf(raw['myRsvp']),
        counts: TripCounts.fromJson(raw['counts']),
        riderLimit: _int(raw['riderLimit']),
        joinCode: _str(raw['joinCode'], 24),
        updatedAt: _int(raw['updatedAt']),
        groupId: raw['groupId'] == null || raw['groupId'] == raw['tripId'] ? '' : _str(raw['groupId'], 80),
        chatId: RegExp(r'^tc_[a-z0-9]{8}$').hasMatch('${raw['chatId'] ?? ''}') ? '${raw['chatId']}' : '',
        chatUnread: _int(raw['chatUnread']).clamp(0, 9999),
        chatCanSend: raw['chatCanSend'] == true,
        rideKind: rideKindOf(raw['rideKind']),
        meetingPointName: _str(raw['meetingPointName']).isNotEmpty
            ? _str(raw['meetingPointName'])
            : (raw['meetingPoint'] is Map ? _str((raw['meetingPoint'] as Map)['name']) : ''),
        days: TripDays.fromJson(raw['days']),
      );

  Map<String, Object?> toJson() => {
        'tripId': tripId,
        'name': name,
        'status': switch (status) {
          TripStatus.planned => 'PLANNED',
          TripStatus.live => 'LIVE',
          TripStatus.ended => 'ENDED',
          TripStatus.cancelled => 'CANCELLED',
          TripStatus.notStarted => 'NOT_STARTED',
        },
        'scheduledAt': scheduledAt,
        'startName': startName,
        'destinationName': destinationName,
        'distanceKm': distanceKm,
        'roundTrip': roundTrip,
        'hostId': hostId,
        'hostFirstName': hostFirstName,
        'myRole': myRole.name,
        'myRsvp': rsvpWire(myRsvp),
        'counts': counts.toJson(),
        'riderLimit': riderLimit,
        'joinCode': joinCode,
        'updatedAt': updatedAt,
        if (groupId.isNotEmpty) 'groupId': groupId,
        if (chatId.isNotEmpty) 'chatId': chatId,
        if (chatId.isNotEmpty) 'chatUnread': chatUnread,
        if (chatId.isNotEmpty) 'chatCanSend': chatCanSend,
        'rideKind': rideKind.wire,
        if (meetingPointName.isNotEmpty) 'meetingPointName': meetingPointName,
        if (days != null) 'days': days!.toJson(),
      };

  bool get isHostish => myRole == TripRole.host || myRole == TripRole.cohost;
  bool get isDraft => status == TripStatus.planned && scheduledAt == null;
  bool get isOpen => status == TripStatus.planned || status == TripStatus.live;

  /// An invitation I have not answered (Home shows it with See invitation / Not this time).
  bool get isPendingInvite => !isHostish && myRsvp == TripRsvp.invited && status == TripStatus.planned;

  /// I am going (or maybe): reminders and Ride started reach me.
  bool get imIn => isHostish || myRsvp == TripRsvp.going || myRsvp == TripRsvp.maybe;

  TripSummary copyWith({TripRsvp? myRsvp, TripStatus? status, int? scheduledAt, bool clearSchedule = false, TripCounts? counts, int? chatUnread}) => TripSummary(
        tripId: tripId,
        name: name,
        status: status ?? this.status,
        scheduledAt: clearSchedule ? null : (scheduledAt ?? this.scheduledAt),
        startName: startName,
        destinationName: destinationName,
        distanceKm: distanceKm,
        roundTrip: roundTrip,
        hostId: hostId,
        hostFirstName: hostFirstName,
        myRole: myRole,
        myRsvp: myRsvp ?? this.myRsvp,
        counts: counts ?? this.counts,
        riderLimit: riderLimit,
        joinCode: joinCode,
        updatedAt: updatedAt,
        groupId: groupId,
        chatId: chatId,
        chatUnread: chatUnread ?? this.chatUnread,
        chatCanSend: chatCanSend,
        rideKind: rideKind,
        meetingPointName: meetingPointName,
        days: days,
      );

  /// v3.64 trip chat access for this trip.
  TripChatAccess get chatAccess => chatId.isEmpty ? TripChatAccess.none : (chatCanSend ? TripChatAccess.write : TripChatAccess.read);
}

class TripRider {
  final String userId;
  final String firstName;
  final TripRsvp rsvp;
  final TripRole role;
  final bool heading;
  final int? lateEtaMin;

  /// v3.64 profiles everywhere: username + picture (blank / null for older gateways or a block either way).
  final String username;
  final String? avatarUrl;
  final bool unavailable;

  /// v3.57.7 checklist progress (the host sees every rider's, a rider only their own; null = not sent).
  final ChecklistReadiness? ready;
  const TripRider({required this.userId, this.firstName = 'Rider', this.rsvp = TripRsvp.invited, this.role = TripRole.rider, this.heading = false, this.lateEtaMin,
      this.username = '', this.avatarUrl, this.unavailable = false, this.ready});
  factory TripRider.fromJson(Map raw) => TripRider(
        userId: _str(raw['userId'], 80),
        firstName: _str(raw['firstName'], 40).isEmpty ? 'Rider' : _str(raw['firstName'], 40),
        rsvp: tripRsvpOf(raw['rsvp']),
        role: tripRoleOf(raw['role']),
        heading: raw['heading'] == true,
        lateEtaMin: _intOrNull(raw['lateEtaMin']),
        username: _str(raw['username'], 20),
        avatarUrl: (raw['avatarUrl']?.toString() ?? '').startsWith('/api/avatars/') ? raw['avatarUrl'].toString() : null,
        unavailable: raw['unavailable'] == true,
        ready: ChecklistReadiness.fromJson(raw['ready']),
      );

  /// The rider as every screen shows people (picture, name, opens the profile).
  PersonRef get person => PersonRef(userId: userId.isEmpty ? null : userId, username: username, displayName: firstName, avatarUrl: avatarUrl, unavailable: unavailable);
}

class TripPrefs {
  final bool muted;
  final bool remindEve;
  final bool remind1h;
  const TripPrefs({this.muted = false, this.remindEve = true, this.remind1h = true});
  factory TripPrefs.fromJson(Object? raw) {
    final m = raw is Map ? raw : const {};
    return TripPrefs(muted: m['muted'] == true, remindEve: m['remindEve'] != false, remind1h: m['remind1h'] != false);
  }
  TripPrefs copyWith({bool? muted, bool? remindEve, bool? remind1h}) =>
      TripPrefs(muted: muted ?? this.muted, remindEve: remindEve ?? this.remindEve, remind1h: remind1h ?? this.remind1h);
  Map<String, bool> toJson() => {'muted': muted, 'remindEve': remindEve, 'remind1h': remind1h};
}

class TripDetail {
  final TripSummary summary;
  final String meetingPoint;
  final List<String> stops;
  final int speedLimitKmh;
  final String note;
  final List<TripRider> riders;
  final TripPrefs prefs;

  /// Encoded route line and duration (weather along the route); empty / 0 when the gateway has none.
  final String polyline;
  final int durationS;

  /// Gateway `headingWindowOpen` (from 60 min before until 3 h after; always for a draft). Null = not sent.
  final bool? headingWindowOpen;

  /// Invitation preview (by code): up to 5 first names of riders going, and whether the trip is full.
  final List<String> goingFirstNames;
  final bool full;

  /// v3.64 profiles everywhere: the host as a person (picture, username), null for older gateways.
  final PersonRef? host;

  /// v3.64 route editing: the places with positions (null / empty when the gateway sent names only).
  final TripPlace? startPlace;
  final TripPlace? destinationPlace;
  final List<TripPlace> stopPlaces;
  final TripPlace? meetingPlace;

  /// v3.57.7 the trip's pre-ride checklist and my ticks.
  final List<ChecklistItem> checklist;
  final Map<String, bool> myChecks;

  const TripDetail({
    required this.summary,
    this.meetingPoint = '',
    this.stops = const [],
    this.speedLimitKmh = 0,
    this.note = '',
    this.riders = const [],
    this.prefs = const TripPrefs(),
    this.polyline = '',
    this.durationS = 0,
    this.headingWindowOpen,
    this.goingFirstNames = const [],
    this.full = false,
    this.host,
    this.startPlace,
    this.destinationPlace,
    this.stopPlaces = const [],
    this.meetingPlace,
    this.checklist = const [],
    this.myChecks = const {},
  });

  factory TripDetail.fromJson(Map raw) {
    String placeName(Object? p) => p is Map ? _str(p['name']) : _str(p);
    final stops = raw['stops'];
    final riders = raw['riders'];
    return TripDetail(
      summary: TripSummary.fromJson(raw),
      meetingPoint: placeName(raw['meetingPoint']).isNotEmpty ? placeName(raw['meetingPoint']) : _str(raw['meetingPointName']),
      stops: stops is List ? [for (final s in stops.take(25)) placeName(s)].where((s) => s.isNotEmpty).toList() : const [],
      speedLimitKmh: _int(raw['speedLimitKmh']),
      note: _str(raw['note'], 200),
      riders: riders is List ? [for (final r in riders.take(60)) if (r is Map) TripRider.fromJson(r)] : const [],
      prefs: TripPrefs.fromJson(raw['prefs']),
      polyline: raw['polyline'] is String && (raw['polyline'] as String).length < 200000 ? raw['polyline'] as String : '',
      durationS: _int(raw['durationS']),
      headingWindowOpen: raw['headingWindowOpen'] is bool ? raw['headingWindowOpen'] as bool : null,
      goingFirstNames: raw['goingFirstNames'] is List ? [for (final n in (raw['goingFirstNames'] as List).take(5)) _str(n, 40)].where((n) => n.isNotEmpty).toList() : const [],
      full: raw['full'] == true,
      host: raw['host'] is Map ? PersonRef.fromJson(raw['host'] as Map) : null,
      startPlace: TripPlace.fromJson(raw['start']),
      destinationPlace: TripPlace.fromJson(raw['destination']),
      stopPlaces: stops is List ? [for (final s in stops.take(25)) TripPlace.fromJson(s)].whereType<TripPlace>().toList() : const [],
      meetingPlace: TripPlace.fromJson(raw['meetingPoint']),
      checklist: TripChecklist.listFrom(raw['checklist']),
      myChecks: TripChecklist.checksFrom(raw['myChecks']),
    );
  }

  /// v3.57.7 a copy with my ticks / the list changed (optimistic UI before the gateway answers).
  TripDetail withChecklist({List<ChecklistItem>? checklist, Map<String, bool>? myChecks}) => TripDetail(
        summary: summary,
        meetingPoint: meetingPoint,
        stops: stops,
        speedLimitKmh: speedLimitKmh,
        note: note,
        riders: riders,
        prefs: prefs,
        polyline: polyline,
        durationS: durationS,
        headingWindowOpen: headingWindowOpen,
        goingFirstNames: goingFirstNames,
        full: full,
        host: host,
        startPlace: startPlace,
        destinationPlace: destinationPlace,
        stopPlaces: stopPlaces,
        meetingPlace: meetingPlace,
        checklist: checklist ?? this.checklist,
        myChecks: myChecks ?? this.myChecks,
      );

  /// My readiness against the trip's checklist.
  ChecklistReadiness get myReadiness => TripChecklist.readinessOf(checklist, myChecks);

  /// Every rider's readiness the gateway sent (host view), by first name; going riders only.
  Map<String, ChecklistReadiness> get readinessByRider => {
        for (final r in riders)
          if (r.rsvp == TripRsvp.going && r.ready != null) r.firstName: r.ready!,
      };

  /// "Heading to the meeting point" may be offered now (the gateway's word wins when it sent one).
  bool headingOpen(DateTime now) => headingWindowOpen ?? TripPlanRules.headingAllowed(summary.scheduledAt, now);

  List<TripRider> ridersWith(TripRsvp r) => [for (final x in riders) if (x.rsvp == r) x];
}

/// Pure rules and labels.
class TripPlanRules {
  TripPlanRules._();

  static const Duration headingBefore = Duration(minutes: 60);
  static const Duration headingAutoOff = Duration(hours: 3);
  static const Duration startPromptWindow = Duration(minutes: 60);
  static const Duration timePassedAfter = Duration(hours: 3);
  static const int maxNote = 140;
  static const int maxMessage = 200;

  /// "Sat 22 Nov · 6:00 AM", or "No date yet" for a draft.
  static String whenLabel(int? scheduledAt) {
    if (scheduledAt == null) return 'No date yet';
    final d = DateTime.fromMillisecondsSinceEpoch(scheduledAt);
    return '${DateFormat('EEE d MMM').format(d)} · ${DateFormat('h:mm a').format(d)}';
  }

  /// v3.62 QA fix: whole calendar days from [now] to [when] by their dates as given (local time on the phone:
  /// 0 = today, 1 = tomorrow, negative = past). The one day count for every trip countdown ("In 4 days", "T-minus
  /// 4 days"), so two labels on one screen never disagree. The dates are compared as UTC midnights, so a
  /// daylight-saving day of 23 h is still a day.
  static int calendarDaysUntil(DateTime when, DateTime now) =>
      DateTime.utc(when.year, when.month, when.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;

  /// The short chip on cards: "Live now", "Starts in 40 min", "Today", "Tomorrow", "In 3 days", "Draft", ...
  static String chip(TripSummary t, DateTime now) {
    switch (t.status) {
      case TripStatus.live:
        return 'Live now';
      case TripStatus.ended:
        return 'Ridden';
      case TripStatus.cancelled:
        return 'Cancelled';
      case TripStatus.notStarted:
        return 'Not started';
      case TripStatus.planned:
        break;
    }
    final at = t.scheduledAt;
    if (at == null) return 'Draft';
    final when = DateTime.fromMillisecondsSinceEpoch(at);
    final diff = when.difference(now);
    if (diff.isNegative) return diff.inMinutes > -60 ? 'Starting now' : 'Time passed';
    if (diff.inMinutes < 60) return 'Starts in ${diff.inMinutes < 1 ? 1 : diff.inMinutes} min';
    final days = calendarDaysUntil(when, now);
    if (days == 0) return diff.inHours < 6 ? 'Starts in ${diff.inHours} h' : 'Today';
    if (days == 1) return 'Tomorrow';
    return 'In $days days';
  }

  /// "3 going · 2 invited" (the parts that are not zero).
  static String countsLine(TripCounts c) {
    final parts = <String>[
      if (c.going > 0) '${c.going} going',
      if (c.maybe > 0) '${c.maybe} maybe',
      if (c.invited > 0) '${c.invited} invited',
    ];
    return parts.isEmpty ? 'Nobody invited yet' : parts.join(' · ');
  }

  /// What a screen may offer for [t] at [now].
  static Set<TripAction> actionsFor(TripSummary t, DateTime now) {
    final out = <TripAction>{};
    if (t.status == TripStatus.live) {
      if (t.imIn) out.addAll({TripAction.joinLive, TripAction.late});
      return out;
    }
    if (t.status != TripStatus.planned) return out;
    if (t.isHostish) {
      out.addAll({TripAction.invite, TripAction.edit, TripAction.changeTime, TripAction.cancel, TripAction.message, TripAction.start, TripAction.share});
      if (t.myRole == TripRole.host) out.add(TripAction.cohost);
    } else {
      out.add(TripAction.rsvp);
      if (t.myRsvp == TripRsvp.going || t.myRsvp == TripRsvp.maybe) {
        out.addAll({TripAction.leave, TripAction.reminders, TripAction.share});
        if (t.myRsvp == TripRsvp.going) out.add(TripAction.late);
      }
    }
    if (t.imIn && t.scheduledAt != null) out.add(TripAction.calendar);
    if (t.imIn && headingAllowed(t.scheduledAt, now)) out.add(TripAction.heading);
    return out;
  }

  /// "Heading to the meeting point" is offered from 60 min before the planned time until 3 h after it.
  static bool headingAllowed(int? scheduledAt, DateTime now) {
    if (scheduledAt == null) return false;
    final at = DateTime.fromMillisecondsSinceEpoch(scheduledAt);
    return !now.isBefore(at.subtract(headingBefore)) && now.isBefore(at.add(timePassedAfter));
  }

  /// The host's "Have you started riding?" / Start ride prompt: a planned trip within ±60 min of its time.
  static bool startPromptDue(TripSummary t, DateTime now) {
    final at = t.scheduledAt;
    if (!t.isHostish || t.status != TripStatus.planned || at == null) return false;
    return (DateTime.fromMillisecondsSinceEpoch(at).difference(now)).abs() <= startPromptWindow;
  }

  /// The host's "planned for 6:00 AM, 3 hours ago" card: Start now / New time / Cancel.
  static bool timePassed(TripSummary t, DateTime now) {
    final at = t.scheduledAt;
    if (!t.isHostish || t.status != TripStatus.planned || at == null) return false;
    return now.difference(DateTime.fromMillisecondsSinceEpoch(at)) >= timePassedAfter;
  }

  /// v3.64 route editing: what blocks saving an edited route (null = fine). Mirrors the gateway's PATCH checks.
  static String? routeEditError({TripPlace? start, TripPlace? destination, required bool roundTrip, List<TripPlace> stops = const []}) {
    if (start != null && !start.valid) return 'Pick a start point.';
    if (destination != null && !destination.valid) return 'Pick a destination.';
    if (destination == null && !(roundTrip && start != null)) return 'Pick a destination, or make it a round trip from the start.';
    if (stops.length > 20) return 'A trip has up to 20 stops.';
    if (stops.any((s) => !s.valid)) return 'One of the stops has no position. Pick it again.';
    return null;
  }

  /// The PATCH body for an edited route (start, destination, stops, round trip, the planner's line and duration).
  /// A line that is not printable ASCII, or too long, is left out (the gateway would clear it anyway).
  static Map<String, Object?> routeEditPatch({
    TripPlace? start,
    TripPlace? destination,
    List<TripPlace> stops = const [],
    required bool roundTrip,
    String polyline = '',
    int durationS = 0,
    String? name,
  }) {
    final okLine = polyline.isNotEmpty && polyline.length <= 20000 && RegExp(r'^[\x21-\x7e]+$').hasMatch(polyline);
    return {
      if (name != null && name.trim().length >= 2) 'name': name.trim(),
      'start': start?.toJson(),
      'destination': destination?.toJson(),
      'stops': [for (final s in stops.take(20)) s.toJson(withCategory: true)],
      'roundTrip': roundTrip,
      if (okLine) 'polyline': polyline,
      if (okLine && durationS > 0) 'durationS': durationS,
    };
  }

  /// The trip chat id of a trip id (TRP-ABCD2345 -> tc_abcd2345), '' for anything else (gateway src/chat.js).
  static String chatIdOf(String tripId) => RegExp(r'^TRP-[A-Z0-9]{8}$').hasMatch(tripId) ? 'tc_${tripId.substring(4).toLowerCase()}' : '';

  /// The small unread badge on a trip card / the Chat button: '' (none), '1'..'9', '9+'.
  static String chatBadge(int unread) => unread <= 0 ? '' : (unread > 9 ? '9+' : '$unread');

  /// My trips tabs.
  static List<TripSummary> upcoming(Iterable<TripSummary> all) {
    final l = [for (final t in all) if ((t.status == TripStatus.planned && t.scheduledAt != null) || t.status == TripStatus.live) if (t.myRsvp != TripRsvp.declined || t.isHostish) t];
    l.sort((a, b) {
      if (a.status == TripStatus.live && b.status != TripStatus.live) return -1;
      if (b.status == TripStatus.live && a.status != TripStatus.live) return 1;
      return (a.scheduledAt ?? 0).compareTo(b.scheduledAt ?? 0);
    });
    return l;
  }

  static List<TripSummary> drafts(Iterable<TripSummary> all) =>
      [for (final t in all) if (t.isDraft && t.isHostish) t]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  static List<TripSummary> past(Iterable<TripSummary> all) =>
      [for (final t in all) if (t.status == TripStatus.ended || t.status == TripStatus.cancelled || t.status == TripStatus.notStarted) t]
        ..sort((a, b) => (b.scheduledAt ?? b.updatedAt).compareTo(a.scheduledAt ?? a.updatedAt));

  /// True when [t] starts within the next 7 days ("This week" group).
  static bool thisWeek(TripSummary t, DateTime now) =>
      t.status == TripStatus.live || (t.scheduledAt != null && DateTime.fromMillisecondsSinceEpoch(t.scheduledAt!).difference(now).inDays < 7);

  /// The trip Home shows first: live ones first, then the next planned one I am in.
  static TripSummary? nextTrip(Iterable<TripSummary> all) {
    final l = [for (final t in upcoming(all)) if (t.imIn) t];
    return l.isEmpty ? null : l.first;
  }

  /// A calendar entry (.ics) for a planned trip (no rider names, no positions).
  static String ics(TripSummary t, {String meetingPoint = '', String link = '', DateTime? stamp}) {
    final at = t.scheduledAt;
    if (at == null) return '';
    String fmt(DateTime d) => '${DateFormat("yyyyMMdd'T'HHmmss").format(d.toUtc())}Z';
    String esc(String s) => s.replaceAll('\\', '\\\\').replaceAll(';', '\\;').replaceAll(',', '\\,').replaceAll('\n', '\\n');
    final start = DateTime.fromMillisecondsSinceEpoch(at);
    final hours = t.distanceKm > 0 ? (t.distanceKm / 40).clamp(1, 14).ceil() : 3;
    final desc = [
      if (t.startName.isNotEmpty || t.destinationName.isNotEmpty) '${t.startName} to ${t.destinationName}${t.roundTrip ? ' and back' : ''}',
      if (link.isNotEmpty) link,
    ].join('\n');
    return [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//CoRoute//Trip plans//EN',
      'BEGIN:VEVENT',
      'UID:${t.tripId}@coroute',
      'DTSTAMP:${fmt(stamp ?? DateTime.now())}',
      'DTSTART:${fmt(start)}',
      'DTEND:${fmt(start.add(Duration(hours: hours)))}',
      'SUMMARY:${esc(t.name)}',
      if (meetingPoint.isNotEmpty) 'LOCATION:${esc(meetingPoint)}',
      if (desc.isNotEmpty) 'DESCRIPTION:${esc(desc)}',
      'BEGIN:VALARM',
      'TRIGGER:-PT60M',
      'ACTION:DISPLAY',
      'DESCRIPTION:${esc(t.name)}',
      'END:VALARM',
      'END:VEVENT',
      'END:VCALENDAR',
    ].join('\r\n');
  }
}

/// Trip push notifications (FCM data `type` TRIP_*; `actions` = comma list; tapped action in payload `action`).
class TripPush {
  TripPush._();

  static const Set<String> types = {
    'TRIP_INVITE', 'TRIP_RSVP', 'TRIP_CHANGED', 'TRIP_CANCELLED', 'TRIP_REMINDER_EVE', 'TRIP_REMINDER_HOUR', 'TRIP_MAYBE_NUDGE',
    'TRIP_READY', 'TRIP_LATE_HOST', 'TRIP_NOT_STARTED', 'TRIP_STARTED', 'TRIP_HEADING', 'TRIP_RUNNING_LATE', 'TRIP_MESSAGE',
    'TRIP_CHAT', // v3.64 a trip chat message (or a digest of several): opens the trip's chat
    'TRIP_CHECKLIST', // v3.57.7 the host asks me to finish the pre-ride checklist
    'TRIP_PLAN_CHANGED', // v3.62 trip planner: the host published a change (stop, day, stay); club rides open the club ride
    'TRIP_PLAN_B', // v3.62 trip planner: the host / trip lead switched a day to the weather Plan B (or back)
  };

  /// v3.62 trip planner pushes. Data: ownerKind (trip / club / operator), ownerId, rideId, tripId? and crewId (club).
  static const Set<String> plannerTypes = {'TRIP_PLAN_CHANGED', 'TRIP_PLAN_B'};

  /// Action ids a notification button may carry, and their labels (the native side shows the same words).
  static const Map<String, String> actionLabels = {
    'going': "I'm going",
    'declined': "Can't go",
    'heading': 'Heading there',
    'cant_come': "Can't come",
    'message': 'Message riders',
    'start': 'Start ride',
    'later10': 'Not yet',
    'new_time': 'New time',
    'cancel': 'Cancel trip',
    'join': 'Join ride',
    'late': 'Running late',
  };

  static bool isTripType(String? type) => type != null && types.contains(type);

  /// What a tap does: the action (null = just open the trip page).
  static TripPushIntent? parse(String? type, Map<String, String> payload) {
    if (!isTripType(type)) return null;
    final id = payload['tripId'] ?? payload['groupId'];
    if (id == null || !RegExp(r'^[A-Za-z0-9_\-:.]{1,80}$').hasMatch(id)) return null;
    final a = payload['action'];
    final action = a != null && actionLabels.containsKey(a) && allowed(type!, a) ? a : null;
    return TripPushIntent(type!, id, action);
  }

  /// Which actions each type may carry (anything else from a push is ignored).
  static bool allowed(String type, String action) => switch (type) {
        'TRIP_INVITE' || 'TRIP_MAYBE_NUDGE' => action == 'going' || action == 'declined',
        'TRIP_REMINDER_HOUR' => action == 'heading' || action == 'cant_come' || action == 'message',
        'TRIP_READY' => action == 'start' || action == 'later10',
        'TRIP_LATE_HOST' => action == 'start' || action == 'new_time' || action == 'cancel',
        'TRIP_STARTED' => action == 'join' || action == 'late',
        _ => false,
      };
}

class TripPushIntent {
  final String type;
  final String tripId;
  final String? action;
  const TripPushIntent(this.type, this.tripId, this.action);
}
