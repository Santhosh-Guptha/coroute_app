// v3.62 operator trips (owner decisions 6 Dec 2026, DECISIONS_community_operator_6dec.md; canvases Operator_Page_*,
// Operator_Trip_*, Operator_Mode_App, Operator_Scenarios). Pure Dart parsers of gateway/src/operator_trip_routes.js
// answers and the page state machine. No Flutter.
//
// Rules kept here so the screens cannot get them wrong:
//  * nothing is collected in CoRoute: the only line about arrangements is [OperatorWords.arrangementsLine], shown as
//    plain text (never a link or a button); road costs are the operator's estimate for what it does NOT arrange;
//  * the exact meet point exists only once the operator confirmed the seat (the gateway sends null before);
//  * riders and staff are short names; no SOS or incident counts on the business page.

import '../expenses/expense_split.dart' show formatAmount;

Map<String, dynamic> _map(Object? v) => v is Map ? v.map((k, x) => MapEntry('$k', x)) : const {};
List<Object?> _list(Object? v) => v is List ? v : const [];
String _s(Object? v) => v == null ? '' : '$v';
int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
bool _b(Object? v) => v == true;
DateTime? _at(Object? v) => v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// Fixed words (owner, 6 Dec 2026).
class OperatorWords {
  OperatorWords._();
  static const String arrangementsLine = 'The operator will share any trip arrangements with you directly.';
  static const String nothingCollected = 'Nothing is collected in CoRoute.';
  static const String roadCostFootnote = "The operator's estimate of your own road costs, for what it does not arrange. Nothing is collected in CoRoute.";
  static const String noSosCounts = 'We never show SOS or incident counts. Pressing SOS is always the right call.';

  static const List<String> _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "Sat 14 Dec".
  static String day(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';

  /// "05:30".
  static String time(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// "Sat 14 Dec, 05:30".
  static String when(DateTime t) => '${day(t)}, ${time(t)}';

  /// "2,100" (Indian grouping, as Expenses split shows amounts).
  static String amount(int n) => formatAmount(n * 100);

  /// "in 1 h 40 min" / "in 22 h".
  static String left(Duration d) {
    if (d.isNegative) return 'now';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h >= 10) return 'in $h h';
    if (h > 0) return 'in $h h${m > 0 ? ' $m min' : ''}';
    return 'in ${d.inMinutes.clamp(1, 59)} min';
  }

  static String cancelReason(String r) => switch (r) {
        'weather' => 'Weather',
        'road_closed' => 'Road closed',
        'few_riders' => 'Too few riders',
        _ => 'Cancelled by the operator',
      };

  /// Report reasons (gateway REPORT_REASONS), in this order.
  static const Map<String, String> reportReasons = {
    'FAKE': 'Not a real business',
    'MONEY': 'Asked me for money in chat',
    'UNSAFE': 'Unsafe riding on a trip',
    'POSING': 'A community posing as a business, or the other way',
    'PAID_TOUR': 'This is a paid tour run as a community ride',
    'OTHER': 'Something else',
  };

  /// Feedback tags (gateway TAGS).
  static const Map<String, String> tags = {
    'clear_briefings': 'Clear briefings',
    'well_organised': 'Well organised',
    'steady_pace': 'Steady group pace',
    'good_regroups': 'Good regroups',
    'helpful_support': 'Helpful support crew',
    'good_stays': 'Good stays and food',
  };

  /// Hand-over reasons (gateway handOver).
  static const Map<String, String> handoverReasons = {
    'unwell': 'I am unwell',
    'bike': 'My bike has a problem',
    'staying': 'I stay back with a rider',
    'other': 'Something else',
  };
}

/// The operator as riders see it.
class OperatorBrief {
  const OperatorBrief({required this.operatorId, required this.name, this.initials = '', this.typeLabel = '', this.city = '', this.verified = false});
  final String operatorId;
  final String name;
  final String initials;
  final String typeLabel;
  final String city;
  final bool verified;

  factory OperatorBrief.fromJson(Object? raw) {
    final m = _map(raw);
    final name = _s(m['name']);
    return OperatorBrief(
      operatorId: _s(m['operatorId']),
      name: name,
      initials: _s(m['initials']).isNotEmpty ? _s(m['initials']) : (name.isEmpty ? '?' : name.substring(0, 1).toUpperCase()),
      typeLabel: _s(m['typeLabel']),
      city: _s(m['city']),
      verified: _b(m['verified']),
    );
  }
}

/// A crew member (short name; the operator may show the role instead of the name).
class OperatorCrewName {
  const OperatorCrewName({required this.userId, required this.name, this.levelName = '', this.hidden = false});
  final String userId;
  final String name;
  final String levelName;
  final bool hidden;

  static OperatorCrewName? fromJson(Object? raw) {
    final m = _map(raw);
    if (m.isEmpty || _s(m['name']).isEmpty) return null;
    return OperatorCrewName(userId: _s(m['userId']), name: _s(m['name']), levelName: _s(m['levelName']), hidden: _b(m['hidden']));
  }
}

class OperatorDeparture {
  const OperatorDeparture({
    required this.rideId,
    required this.startsAt,
    required this.status,
    this.seats = 0,
    this.seatsLeft = 0,
    this.pillionSeats = 0,
    this.pillionLeft = 0,
    this.asking = 0,
    this.waiting = 0,
    this.window = 'CLOSED',
    this.opensAt,
    this.earlyAt,
    this.cancelReason = '',
    this.cancelNote = '',
  });
  final String rideId;
  final DateTime startsAt;

  /// SCHEDULED | LIVE | ENDED | CANCELLED
  final String status;
  final int seats;
  final int seatsLeft;
  final int pillionSeats;
  final int pillionLeft;
  final int asking;
  final int waiting;

  /// OPEN | EARLY | NOT_OPEN | CLOSED (for me).
  final String window;
  final DateTime? opensAt;
  final DateTime? earlyAt;
  final String cancelReason;
  final String cancelNote;

  bool get cancelled => status == 'CANCELLED';
  bool get scheduled => status == 'SCHEDULED';
  bool get full => scheduled && seatsLeft <= 0;

  static OperatorDeparture? fromJson(Object? raw) {
    final m = _map(raw);
    final at = _at(m['startsAt']);
    if (_s(m['rideId']).isEmpty || at == null) return null;
    return OperatorDeparture(
      rideId: _s(m['rideId']),
      startsAt: at,
      status: _s(m['status']).isEmpty ? 'SCHEDULED' : _s(m['status']),
      seats: _i(m['seats']),
      seatsLeft: _i(m['seatsLeft']),
      pillionSeats: _i(m['pillionSeats']),
      pillionLeft: _i(m['pillionLeft']),
      asking: _i(m['asking']),
      waiting: _i(m['waiting']),
      window: _s(m['window']).isEmpty ? 'CLOSED' : _s(m['window']),
      opensAt: _at(m['opensAt']),
      earlyAt: _at(m['earlyAt']),
      cancelReason: _s(m['cancelReason']),
      cancelNote: _s(m['cancelNote']),
    );
  }
}

/// My request on the selected departure.
class OperatorMe {
  const OperatorMe({
    this.rideId = '',
    this.status,
    this.early = false,
    this.window = 'CLOSED',
    this.holdUntil,
    this.holdReason = '',
    this.moveTo,
    this.line = '',
    this.withPillion = false,
    this.weatherMoveUntil,
    this.weatherFrom,
    this.meetPoint,
    this.joinCode,
    this.interested = false,
    this.following = false,
    this.canFeedback = false,
    this.pillion,
    this.pillionInvite,
    this.pillionFriends = const [],
  });
  final String rideId;

  /// ASKED | IN | WAITLIST | HOLD | DECLINED | LEFT | MOVED | REMOVED | CANCELLED | null
  final String? status;
  final bool early;
  final String window;
  final DateTime? holdUntil;
  final String holdReason;
  final String? moveTo;
  final String line;
  final bool withPillion;
  final DateTime? weatherMoveUntil;
  final String? weatherFrom;

  /// Exact meet point: only once IN (null before).
  final String? meetPoint;
  final String? joinCode;
  final bool interested;
  final bool following;
  final bool canFeedback;

  /// v3.62 pillion consent: my named pillion (short name, ASKED | YES), the ask where I am the pillion, and the
  /// friends I can name (short names; only before I ask).
  final OperatorPillion? pillion;
  final OperatorPillionInvite? pillionInvite;
  final List<OperatorFriend> pillionFriends;

  factory OperatorMe.fromJson(Object? raw) {
    final m = _map(raw);
    final join = _map(m['join']);
    final st = _s(m['status']);
    final invite = OperatorPillionInvite.fromJson(m['pillionInvite']);
    final pairIn = invite != null && invite.answer == 'YES' && invite.seat == 'IN';
    return OperatorMe(
      rideId: _s(m['rideId']),
      status: st.isEmpty ? null : st,
      early: _b(m['early']),
      window: _s(m['window']).isEmpty ? 'CLOSED' : _s(m['window']),
      holdUntil: _at(m['holdUntil']),
      holdReason: _s(m['holdReason']),
      moveTo: _s(m['moveTo']).isEmpty ? null : _s(m['moveTo']),
      line: _s(m['line']),
      withPillion: _b(m['withPillion']),
      weatherMoveUntil: _at(m['weatherMoveUntil']),
      weatherFrom: _s(m['weatherFrom']).isEmpty ? null : _s(m['weatherFrom']),
      meetPoint: (st == 'IN' || pairIn) && _s(m['meetPoint']).isNotEmpty ? _s(m['meetPoint']) : null,
      joinCode: _s(join['code']).isEmpty ? null : _s(join['code']),
      interested: _b(m['interested']),
      following: _b(m['following']),
      canFeedback: _b(m['canFeedback']),
      pillion: OperatorPillion.fromJson(m['pillion']),
      pillionInvite: invite,
      pillionFriends: [
        for (final f in _list(m['pillionFriends']))
          if (_s(_map(f)['userId']).isNotEmpty) OperatorFriend(_s(_map(f)['userId']), _s(_map(f)['name']).isEmpty ? 'A friend' : _s(_map(f)['name'])),
      ],
    );
  }
}

/// v3.62 pillion consent: a friend I can name as my pillion (short name only).
class OperatorFriend {
  const OperatorFriend(this.userId, this.name);
  final String userId;
  final String name;
}

/// v3.62 pillion consent: my named pillion. [answer] ASKED | YES.
class OperatorPillion {
  const OperatorPillion({required this.name, this.answer = 'ASKED', this.area = '', this.spot = ''});
  final String name;
  final String answer;
  final String area;
  final String spot;
  bool get yes => answer == 'YES';

  static OperatorPillion? fromJson(Object? raw) {
    final m = _map(raw);
    if (m.isEmpty) return null;
    return OperatorPillion(name: _s(m['name']).isEmpty ? 'Your friend' : _s(m['name']), answer: _s(m['answer']) == 'YES' ? 'YES' : 'ASKED', area: _s(m['area']), spot: _s(m['spot']));
  }
}

/// v3.62 pillion consent: a friend asked me to ride pillion. The exact pickup [spot] only after my yes.
class OperatorPillionInvite {
  const OperatorPillionInvite({required this.name, this.answer = 'ASKED', this.seat = 'ASKED', this.area = '', this.spot});
  final String name;
  final String answer;

  /// The rider's request: ASKED | IN | WAITLIST | HOLD.
  final String seat;
  final String area;
  final String? spot;
  bool get yes => answer == 'YES';

  static OperatorPillionInvite? fromJson(Object? raw) {
    final m = _map(raw);
    if (m.isEmpty) return null;
    final yes = _s(m['answer']) == 'YES';
    return OperatorPillionInvite(
      name: _s(m['name']).isEmpty ? 'A friend' : _s(m['name']),
      answer: yes ? 'YES' : 'ASKED',
      seat: _s(m['seat']).isEmpty ? 'ASKED' : _s(m['seat']),
      area: _s(m['area']),
      spot: yes && _s(m['spot']).isNotEmpty ? _s(m['spot']) : null,
    );
  }
}

class OperatorRoadCost {
  const OperatorRoadCost(this.kind, this.label, this.amount);
  final String kind;
  final String label;
  final int amount;
}

class OperatorDayPlan {
  const OperatorDayPlan(this.title, this.items);
  final String title;
  final List<(String, String)> items;
}

/// Who leads, backs up, sweeps and supports the selected departure.
class OperatorTripCrew {
  const OperatorTripCrew({this.lead, this.backupLead, this.sweeper, this.van = false, this.vanCarriesBags = false, this.vanNote = '', this.mechanic, this.leadByDay = const []});
  final OperatorCrewName? lead;
  final OperatorCrewName? backupLead;
  final OperatorCrewName? sweeper;
  final bool van;
  final bool vanCarriesBags;
  final String vanNote;
  final OperatorCrewName? mechanic;
  final List<(int, OperatorCrewName)> leadByDay;

  factory OperatorTripCrew.fromJson(Object? raw) {
    final m = _map(raw);
    final sup = _map(m['support']);
    return OperatorTripCrew(
      lead: OperatorCrewName.fromJson(m['lead']),
      backupLead: OperatorCrewName.fromJson(m['backupLead']),
      sweeper: OperatorCrewName.fromJson(m['sweeper']),
      van: _b(sup['van']),
      vanCarriesBags: _b(sup['carriesBags']),
      vanNote: _s(sup['note']),
      mechanic: OperatorCrewName.fromJson(sup['mechanic']),
      leadByDay: [
        for (final x in _list(m['leadByDay']))
          if (OperatorCrewName.fromJson(x) != null) (_i(_map(x)['day']), OperatorCrewName.fromJson(x)!),
      ],
    );
  }
}

/// GET /operator-trips/:ref
class OperatorTripPageData {
  const OperatorTripPageData({
    required this.tripId,
    required this.title,
    required this.operator,
    this.summary = '',
    this.days = 1,
    this.startArea = '',
    this.destinationName = '',
    this.distanceKm = 0,
    this.meetArea = '',
    this.meetTime = '',
    this.briefingTime = '',
    this.plannerOwnerId,
    this.plannerRideId,
    this.itinerary = const [],
    this.arranged = const [],
    this.notArranged = const [],
    this.roadCosts = const [],
    this.minLevel = 1,
    this.minCc = 0,
    this.gearTick = true,
    this.papersTick = true,
    this.operatorBikes = false,
    this.pace = '',
    this.faq = const [],
    this.regroups = const [],
    this.weatherNote = '',
    this.pillion = false,
    this.isPublic = true,
    this.pausedWhy = '',
    this.departures = const [],
    this.selected,
    this.crew = const OperatorTripCrew(),
    this.me = const OperatorMe(),
    this.goingCount = 0,
    this.goingNames = const [],
    this.privacyLine = '',
  });

  final String tripId;
  final String title;
  final OperatorBrief operator;
  final String summary;
  final int days;
  final String startArea;
  final String destinationName;
  final int distanceKm;
  final String meetArea;
  final String meetTime;
  final String briefingTime;

  /// Agent B's planner owner ('operator', operatorId, tripId); null on an older gateway.
  final String? plannerOwnerId;
  final String? plannerRideId;
  final List<OperatorDayPlan> itinerary;
  final List<String> arranged;
  final List<String> notArranged;
  final List<OperatorRoadCost> roadCosts;
  final int minLevel;
  final int minCc;
  final bool gearTick;
  final bool papersTick;
  final bool operatorBikes;
  final String pace;
  final List<(String, String)> faq;
  final List<(String, int)> regroups;
  final String weatherNote;

  /// The operator turned pillion seats on (per departure: [OperatorDeparture.pillionSeats]).
  final bool pillion;
  final bool isPublic;
  final String pausedWhy;
  final List<OperatorDeparture> departures;
  final String? selected;
  final OperatorTripCrew crew;
  final OperatorMe me;
  final int goingCount;
  final List<String> goingNames;
  final String privacyLine;

  OperatorDeparture? get selectedDeparture {
    for (final d in departures) {
      if (d.rideId == selected) return d;
    }
    return departures.isEmpty ? null : departures.first;
  }

  int get roadCostTotal => roadCosts.fold(0, (s, x) => s + x.amount);

  /// Other dates to move to (scheduled, not this one, room left).
  List<OperatorDeparture> get otherDates => [
        for (final d in departures)
          if (d.scheduled && d.rideId != selectedDeparture?.rideId && d.seatsLeft > 0) d,
      ];

  static OperatorTripPageData? fromJson(Object? raw) {
    final m = _map(raw);
    final t = _map(m['trip']);
    if (_s(t['tripId']).isEmpty) return null;
    final c = _map(t['conditions']);
    final safety = _map(t['safety']);
    final planner = _map(t['planner']);
    final going = _map(m['going']);
    return OperatorTripPageData(
      tripId: _s(t['tripId']),
      title: _s(t['title']),
      operator: OperatorBrief.fromJson(m['operator']),
      summary: _s(t['summary']),
      days: _i(t['days']).clamp(1, 14),
      startArea: _s(t['startArea']),
      destinationName: _s(t['destinationName']),
      distanceKm: _i(t['distanceKm']),
      meetArea: _s(t['meetArea']),
      meetTime: _s(t['meetTime']),
      briefingTime: _s(t['briefingTime']),
      plannerOwnerId: _s(planner['ownerId']).isEmpty ? null : _s(planner['ownerId']),
      plannerRideId: _s(planner['rideId']).isEmpty ? null : _s(planner['rideId']),
      itinerary: [
        for (final d in _list(t['itinerary']))
          OperatorDayPlan(_s(_map(d)['title']), [for (final i in _list(_map(d)['items'])) (_s(_map(i)['time']), _s(_map(i)['text']))]),
      ],
      arranged: [for (final x in _list(t['arranged'])) _s(x)],
      notArranged: [for (final x in _list(t['notArranged'])) _s(x)],
      roadCosts: [
        for (final x in _list(t['roadCosts']))
          if (_i(_map(x)['amount']) > 0) OperatorRoadCost(_s(_map(x)['kind']), _s(_map(x)['label']), _i(_map(x)['amount'])),
      ],
      minLevel: _i(c['minLevel']).clamp(1, 6),
      minCc: _i(c['minCc']),
      gearTick: c['gear'] != false,
      papersTick: c['papers'] != false,
      operatorBikes: _b(c['operatorBikes']),
      pace: _s(c['pace']),
      faq: [for (final x in _list(t['faq'])) (_s(_map(x)['q']), _s(_map(x)['a']))],
      regroups: [for (final x in _list(safety['regroups'])) (_s(_map(x)['name']), _i(_map(x)['km']))],
      weatherNote: _s(safety['weatherNote']),
      pillion: _b(t['pillion']),
      isPublic: m['public'] != false,
      pausedWhy: _s(m['pausedWhy']),
      departures: [for (final d in _list(m['departures'])) ?OperatorDeparture.fromJson(d)],
      selected: _s(m['selected']).isEmpty ? null : _s(m['selected']),
      crew: OperatorTripCrew.fromJson(m['crew']),
      me: OperatorMe.fromJson(m['me']),
      goingCount: _i(going['count']),
      goingNames: [for (final x in _list(going['names'])) _s(x)],
      privacyLine: _s(m['privacyLine']),
    );
  }
}

/// The rider's state on the selected departure (canvas Operator_Trip_States).
enum OperatorTripState {
  open, // Request a seat
  early, // Early join: you can ask before everyone
  notOpen, // Opens on ...
  full, // Join the waitlist
  requested, // Asked, the operator decides
  confirmed, // You're in (exact meet point)
  waitlist, // On the waitlist
  held, // A seat is held for you (take it)
  moveAsked, // Move asked, seat kept
  declined, // Not this time
  weatherCancelled, // Cancelled for weather: one-tap move within 24 h
  cancelled, // Cancelled
  live, // Live now (join)
  ended, // Ended (feedback)
  paused, // Paused by CoRoute (reports)
  closed,
}

class OperatorTripRules {
  OperatorTripRules._();

  static OperatorTripState stateOf(OperatorTripPageData p, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final d = p.selectedDeparture;
    final me = p.me;
    if (d == null) return OperatorTripState.closed;
    if (d.cancelled) {
      final w = me.weatherMoveUntil;
      if (d.cancelReason == 'weather' && w != null && w.isAfter(t)) return OperatorTripState.weatherCancelled;
      return OperatorTripState.cancelled;
    }
    switch (me.status) {
      case 'IN':
        if (d.status == 'LIVE') return OperatorTripState.live;
        if (d.status == 'ENDED') return OperatorTripState.ended;
        return me.moveTo != null ? OperatorTripState.moveAsked : OperatorTripState.confirmed;
      case 'ASKED':
        return OperatorTripState.requested;
      case 'WAITLIST':
        return OperatorTripState.waitlist;
      case 'HOLD':
        return OperatorTripState.held;
      case 'DECLINED':
        return OperatorTripState.declined;
    }
    if (!p.isPublic) return OperatorTripState.paused;
    if (d.status == 'LIVE') return OperatorTripState.closed;
    if (d.status == 'ENDED') return OperatorTripState.ended;
    if (d.full) return OperatorTripState.full;
    return switch (me.window) {
      'OPEN' => OperatorTripState.open,
      'EARLY' => OperatorTripState.early,
      'NOT_OPEN' => OperatorTripState.notOpen,
      _ => OperatorTripState.closed,
    };
  }

  /// Title and line of the state card.
  static (String, String) words(OperatorTripPageData p, OperatorTripState s, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final d = p.selectedDeparture;
    final day = d == null ? '' : OperatorWords.day(d.startsAt);
    return switch (s) {
      OperatorTripState.open => ('Seats open', '${d?.seatsLeft ?? 0} of ${d?.seats ?? 0} seats left on $day. The operator confirms each seat.'),
      OperatorTripState.early => ('Early join', 'You follow ${p.operator.name} or rode with them before, so you can ask 48 h before everyone.'),
      OperatorTripState.notOpen => ('Not open yet', d?.opensAt == null ? 'Requests open closer to the date.' : 'Requests open ${OperatorWords.when(d!.opensAt!)}. Mark yourself interested to hear when.'),
      OperatorTripState.full => ('Full', 'Every seat on $day is taken. Join the waitlist: a freed seat is held for the first rider waiting for 2 hours.'),
      OperatorTripState.requested => ('Seat requested', '${p.operator.name} will confirm or reply soon. You get a notification either way.'),
      OperatorTripState.confirmed => ("You're in", 'Your seat on $day is confirmed.'),
      OperatorTripState.waitlist => ('On the waitlist', 'If a seat frees up, it is held for you for 2 hours.'),
      OperatorTripState.held => (
          'A seat is held for you',
          p.me.holdUntil == null ? 'Take it before it goes to the next rider.' : 'Take it ${OperatorWords.left(p.me.holdUntil!.difference(t))}, or it goes to the next rider.'
        ),
      OperatorTripState.moveAsked => ('Move asked', 'Your seat on $day stays yours until the operator confirms the new date.'),
      OperatorTripState.declined => ('Not this time', p.me.line.isEmpty ? 'The operator did not confirm a seat on this date.' : p.me.line),
      OperatorTripState.weatherCancelled => (
          'Cancelled for weather',
          'Pick another date in one tap ${p.me.weatherMoveUntil == null ? '' : OperatorWords.left(p.me.weatherMoveUntil!.difference(t))}. A seat on the next date with room is already held for you.'
        ),
      OperatorTripState.cancelled => ('Cancelled', [OperatorWords.cancelReason(d?.cancelReason ?? ''), if ((d?.cancelNote ?? '').isNotEmpty) d!.cancelNote].join('. ')),
      OperatorTripState.live => ('Live now', 'Open the live ride with your group.'),
      OperatorTripState.ended => ('Trip ended', p.me.canFeedback ? 'How was it? Give kudos and tags.' : 'Thanks for riding.'),
      OperatorTripState.paused => ('Paused', 'This trip is not taking requests right now. CoRoute is checking reports. Live rides keep running.'),
      OperatorTripState.closed => ('Requests closed', 'This date is not taking requests.'),
    };
  }

  /// Action keys for the bottom bar (first = main).
  static List<(String, String)> actions(OperatorTripPageData p, OperatorTripState s) => switch (s) {
        OperatorTripState.open || OperatorTripState.early => [('op_ask', 'Request a seat')],
        OperatorTripState.notOpen => [(p.me.interested ? 'op_uninterest' : 'op_interest', p.me.interested ? 'Interested' : "I'm interested")],
        OperatorTripState.full => [('op_waitlist', 'Join the waitlist')],
        OperatorTripState.requested => [('op_leave', 'Cancel request')],
        OperatorTripState.confirmed => [if (p.otherDates.isNotEmpty) ('op_move', 'Move to another date'), ('op_leave', 'Leave the trip')],
        OperatorTripState.waitlist => [('op_leave', 'Leave the waitlist')],
        OperatorTripState.held => [('op_take', 'Take the seat'), ('op_leave', 'Let it go')],
        OperatorTripState.moveAsked => [('op_move_keep', 'Keep this date')],
        OperatorTripState.weatherCancelled => [if (p.otherDates.isNotEmpty) ('op_move_now', 'Pick another date')],
        OperatorTripState.live => [if (p.me.joinCode != null) ('op_join', 'Open the live ride')],
        OperatorTripState.ended => [if (p.me.canFeedback) ('op_feedback', 'Give kudos')],
        _ => const [],
      };
}

/// One card of a business page's Upcoming trips (and GET /operator-trips).
class OperatorTripCard {
  const OperatorTripCard({required this.tripId, required this.title, required this.startsAt, this.rideId = '', this.days = 1, this.seats = 0, this.seatsLeft = 0, this.meetArea = '', this.destinationName = '', this.lead, this.departures = 0});
  final String tripId;
  final String title;
  final DateTime startsAt;
  final String rideId;
  final int days;
  final int seats;
  final int seatsLeft;
  final String meetArea;
  final String destinationName;
  final OperatorCrewName? lead;
  final int departures;

  static OperatorTripCard? fromJson(Object? raw) {
    final m = _map(raw);
    final at = _at(m['startsAt']);
    if (_s(m['tripId']).isEmpty || at == null) return null;
    return OperatorTripCard(
      tripId: _s(m['tripId']),
      title: _s(m['title']),
      startsAt: at,
      rideId: _s(m['rideId']),
      days: _i(m['days']).clamp(1, 14),
      seats: _i(m['seats']),
      seatsLeft: _i(m['seatsLeft']),
      meetArea: _s(m['meetArea']),
      destinationName: _s(m['destinationName']),
      lead: OperatorCrewName.fromJson(m['lead']),
      departures: _i(m['departures']),
    );
  }
}

class OperatorFact {
  const OperatorFact(this.label, this.source, this.have, this.of);
  final String label;
  final String source;
  final int have;
  final int of;
}

/// GET /operator-pages/:operatorId
class OperatorPageData {
  const OperatorPageData({
    required this.operator,
    this.about = '',
    this.since,
    this.paused = false,
    this.own = false,
    this.verification = 'NONE',
    this.tripsRun = 0,
    this.ridersHosted = 0,
    this.kudos = 0,
    this.followers = 0,
    this.tags = const [],
    this.process = const [],
    this.upcoming = const [],
    this.leads = const [],
    this.following = false,
  });
  final OperatorBrief operator;
  final String about;
  final DateTime? since;
  final bool paused;
  final bool own;

  /// VERIFIED | IN_PROGRESS | NONE
  final String verification;
  final int tripsRun;
  final int ridersHosted;
  final int kudos;
  final int followers;
  final List<(String, int)> tags;
  final List<OperatorFact> process;
  final List<OperatorTripCard> upcoming;
  final List<(String, String)> leads;
  final bool following;

  static OperatorPageData? fromJson(Object? raw) {
    final m = _map(raw);
    final op = _map(m['operator']);
    if (_s(op['operatorId']).isEmpty) return null;
    final f = _map(m['facts']);
    return OperatorPageData(
      operator: OperatorBrief.fromJson(op),
      about: _s(op['about']),
      since: _at(op['since']),
      paused: _b(op['paused']),
      own: _b(m['own']),
      verification: _s(m['verification']).isEmpty ? 'NONE' : _s(m['verification']),
      tripsRun: _i(f['tripsRun']),
      ridersHosted: _i(f['ridersHosted']),
      kudos: _i(f['kudos']),
      followers: _i(f['followers']),
      tags: [for (final x in _list(f['tags'])) (_s(_map(x)['label']).isEmpty ? (OperatorWords.tags[_s(_map(x)['id'])] ?? '') : _s(_map(x)['label']), _i(_map(x)['count']))],
      process: [for (final x in _list(f['process'])) OperatorFact(_s(_map(x)['label']), _s(_map(x)['source']), _i(_map(x)['have']), _i(_map(x)['of']))],
      upcoming: [for (final x in _list(m['upcoming'])) ?OperatorTripCard.fromJson(x)],
      leads: [for (final x in _list(m['leads'])) (_s(_map(x)['name']), _s(_map(x)['role']))],
      following: _b(_map(m['me'])['following']),
    );
  }
}

// ============================================================================ Operator mode (staff, app)

/// GET /operator/me/mode: one staff seat.
class OperatorStaffSeat {
  const OperatorStaffSeat({required this.operatorId, required this.name, this.typeLabel = '', this.role = '', this.roleLabel = '', this.verified = false, this.status = ''});
  final String operatorId;
  final String name;
  final String typeLabel;

  /// OWNER | MANAGER | TRIP_LEAD | SUPPORT | MECHANIC
  final String role;
  final String roleLabel;
  final bool verified;
  final String status;

  bool get ops => role == 'OWNER' || role == 'MANAGER';

  static List<OperatorStaffSeat> listOf(Object? raw) => [
        for (final x in _list(_map(raw)['operators']))
          if (_s(_map(x)['operatorId']).isNotEmpty)
            OperatorStaffSeat(
              operatorId: _s(_map(x)['operatorId']),
              name: _s(_map(x)['name']),
              typeLabel: _s(_map(x)['typeLabel']),
              role: _s(_map(x)['role']),
              roleLabel: _s(_map(x)['roleLabel']),
              verified: _b(_map(x)['verified']),
              status: _s(_map(x)['status']),
            ),
      ];
}

/// GET /operator/:id/lead: one departure I crew.
class OperatorLeadTrip {
  const OperatorLeadTrip({
    required this.rideId,
    required this.tripId,
    required this.title,
    required this.startsAt,
    this.days = 1,
    this.status = 'SCHEDULED',
    this.myRole = 'LEAD',
    this.riders = 0,
    this.pillions = 0,
    this.here = 0,
    this.lead,
    this.backupLead,
    this.sweeper,
    this.briefingDone = false,
    this.briefingTime = '',
    this.kitTotal = 0,
    this.kitDone = 0,
    this.groupId,
    this.reportSent = false,
  });
  final String rideId;
  final String tripId;
  final String title;
  final DateTime startsAt;
  final int days;
  final String status;

  /// LEAD | BACKUP | LEAD_DAYS | SWEEPER | SUPPORT | MECHANIC
  final String myRole;
  final int riders;
  final int pillions;
  final int here;
  final OperatorCrewName? lead;
  final OperatorCrewName? backupLead;
  final OperatorCrewName? sweeper;
  final bool briefingDone;
  final String briefingTime;
  final int kitTotal;
  final int kitDone;
  final String? groupId;
  final bool reportSent;

  bool get live => status == 'LIVE';
  bool get leads => myRole == 'LEAD' || myRole == 'BACKUP' || myRole == 'LEAD_DAYS';
  String get roleLabel => switch (myRole) {
        'LEAD' => 'Trip lead',
        'BACKUP' => 'Backup lead',
        'LEAD_DAYS' => 'Lead for some days',
        'SWEEPER' => 'Sweeper',
        'SUPPORT' => 'Support',
        _ => 'Mechanic',
      };

  static List<OperatorLeadTrip> listOf(Object? raw) => [
        for (final x in _list(_map(raw)['trips']))
          if (_at(_map(x)['startsAt']) != null)
            OperatorLeadTrip(
              rideId: _s(_map(x)['rideId']),
              tripId: _s(_map(x)['tripId']),
              title: _s(_map(x)['title']),
              startsAt: _at(_map(x)['startsAt'])!,
              days: _i(_map(x)['days']).clamp(1, 14),
              status: _s(_map(x)['status']),
              myRole: _s(_map(x)['myRole']),
              riders: _i(_map(x)['riders']),
              pillions: _i(_map(x)['pillions']),
              here: _i(_map(x)['here']),
              lead: OperatorCrewName.fromJson(_map(x)['lead']),
              backupLead: OperatorCrewName.fromJson(_map(x)['backupLead']),
              sweeper: OperatorCrewName.fromJson(_map(x)['sweeper']),
              briefingDone: _b(_map(x)['briefingDone']),
              briefingTime: _s(_map(x)['briefingTime']),
              kitTotal: _i(_map(_map(x)['kit'])['total']),
              kitDone: _i(_map(_map(x)['kit'])['done']),
              groupId: _s(_map(x)['groupId']).isEmpty ? null : _s(_map(x)['groupId']),
              reportSent: _b(_map(x)['reportSent']),
            ),
      ];
}

class OperatorRosterRow {
  const OperatorRosterRow({required this.userId, required this.name, this.role = '', this.staff = false, this.pillion, this.checkin = ''});
  final String userId;
  final String name;

  /// LEAD | SWEEPER | BACKUP | ''
  final String role;
  final bool staff;
  final String? pillion;

  /// here | noshow | ''
  final String checkin;
}

/// GET .../departures/:rideId/roster: short names, check-in, and a Medical ID COUNT only.
class OperatorRoster {
  const OperatorRoster({this.riders = const [], this.here = 0, this.notYet = 0, this.pillions = 0, this.medicalHave = 0, this.medicalOf = 0, this.medicalLine = ''});
  final List<OperatorRosterRow> riders;
  final int here;
  final int notYet;
  final int pillions;
  final int medicalHave;
  final int medicalOf;
  final String medicalLine;

  factory OperatorRoster.fromJson(Object? raw) {
    final m = _map(raw);
    final med = _map(m['medical']);
    return OperatorRoster(
      riders: [
        for (final x in _list(m['riders']))
          OperatorRosterRow(
            userId: _s(_map(x)['userId']),
            name: _s(_map(x)['name']),
            role: _s(_map(x)['role']),
            staff: _b(_map(x)['staff']),
            pillion: _s(_map(x)['pillion']).isEmpty ? null : _s(_map(x)['pillion']),
            checkin: _s(_map(x)['checkin']),
          ),
      ],
      here: _i(m['here']),
      notYet: _i(m['notYet']),
      pillions: _i(m['pillions']),
      medicalHave: _i(med['have']),
      medicalOf: _i(med['of']),
      medicalLine: _s(med['line']),
    );
  }
}

class OperatorKitItem {
  const OperatorKitItem(this.id, this.label, this.done);
  final String id;
  final String label;
  final bool done;

  static List<OperatorKitItem> listOf(Object? raw) => [for (final x in _list(_map(raw)['items'])) OperatorKitItem(_s(_map(x)['id']), _s(_map(x)['label']), _b(_map(x)['done']))];
}

class OperatorOpsAlert {
  const OperatorOpsAlert({required this.alertId, required this.alertType, required this.sos, this.startedAt, this.rider = ''});
  final String alertId;
  final String alertType;
  final bool sos;
  final DateTime? startedAt;
  final String rider;
}

/// GET /operator/:id/ops: one live trip (groups, roles, check-ins and alerts; never a speed).
class OperatorOpsRide {
  const OperatorOpsRide({required this.rideId, required this.title, this.riders = 0, this.lead, this.backupLead, this.alerts = const [], this.sos = false, this.briefingDone = false, this.checkedIn = 0, this.contactsAvailable = false});
  final String rideId;
  final String title;
  final int riders;
  final OperatorCrewName? lead;
  final OperatorCrewName? backupLead;
  final List<OperatorOpsAlert> alerts;
  final bool sos;
  final bool briefingDone;
  final int checkedIn;
  final bool contactsAvailable;

  static List<OperatorOpsRide> listOf(Object? raw) => [
        for (final x in _list(_map(raw)['rides']))
          OperatorOpsRide(
            rideId: _s(_map(x)['rideId']),
            title: _s(_map(x)['title']),
            riders: _i(_map(x)['riders']),
            lead: OperatorCrewName.fromJson(_map(x)['lead']),
            backupLead: OperatorCrewName.fromJson(_map(x)['backupLead']),
            alerts: [
              for (final a in _list(_map(x)['alerts']))
                OperatorOpsAlert(alertId: _s(_map(a)['alertId']), alertType: _s(_map(a)['alertType']), sos: _b(_map(a)['sos']), startedAt: _at(_map(a)['startedAt']), rider: _s(_map(a)['rider'])),
            ],
            sos: _b(_map(x)['sos']),
            briefingDone: _b(_map(x)['briefingDone']),
            checkedIn: _i(_map(x)['checkedIn']),
            contactsAvailable: _b(_map(x)['contactsAvailable']),
          ),
      ];
}

/// GET .../sos/:alertId: only while that rider's SOS is open (audited on the gateway). Never stored on the phone.
class OperatorSosView {
  const OperatorSosView({required this.rider, this.alertType = '', this.startedAt, this.riderPhone = '', this.contactName = '', this.contactPhone = '', this.medical = const [], this.notice = ''});
  final String rider;
  final String alertType;
  final DateTime? startedAt;
  final String riderPhone;
  final String contactName;
  final String contactPhone;
  final List<(String, String)> medical;
  final String notice;

  factory OperatorSosView.fromJson(Object? raw) {
    final m = _map(raw);
    final c = _map(m['emergencyContact']);
    final med = _map(m['medical']);
    return OperatorSosView(
      rider: _s(m['rider']),
      alertType: _s(m['alertType']),
      startedAt: _at(m['startedAt']),
      riderPhone: _s(m['riderPhone']),
      contactName: _s(c['name']),
      contactPhone: _s(c['phone']),
      medical: [
        if (_s(med['bloodGroup']).isNotEmpty) ('Blood group', _s(med['bloodGroup'])),
        if (_s(med['allergies']).isNotEmpty) ('Allergies', _s(med['allergies'])),
        if (_s(med['notes']).isNotEmpty) ('Notes', _s(med['notes'])),
      ],
      notice: _s(m['notice']),
    );
  }
}

/// GET /operator/:id/dashboard (the parts Operator mode shows).
class OperatorToday {
  const OperatorToday({this.today = const [], this.liveCount = 0, this.sos = false, this.asking = 0, this.moves = 0, this.attention = const [], this.roleLabel = ''});
  final List<(String, String, DateTime, String)> today; // rideId, title, startsAt, lead name or ''
  final int liveCount;
  final bool sos;
  final int asking;
  final int moves;
  final List<(String, String)> attention; // kind, text
  final String roleLabel;

  factory OperatorToday.fromJson(Object? raw) {
    final m = _map(raw);
    final live = _list(m['live']);
    return OperatorToday(
      today: [
        for (final x in _list(m['today']))
          if (_at(_map(x)['startsAt']) != null) (_s(_map(x)['rideId']), _s(_map(x)['title']), _at(_map(x)['startsAt'])!, OperatorCrewName.fromJson(_map(x)['lead'])?.name ?? ''),
      ],
      liveCount: live.length,
      sos: live.any((x) => _b(_map(x)['sos'])),
      asking: _i(_map(m['requests'])['asking']),
      moves: _i(_map(m['requests'])['moves']),
      attention: [for (final x in _list(m['attention'])) (_s(_map(x)['kind']), _s(_map(x)['text']))],
      roleLabel: _s(m['roleLabel']),
    );
  }
}

class OperatorAsk {
  const OperatorAsk({required this.userId, required this.name, this.levelName = '', this.km = 0, this.why = 'new', this.bike = 'own', this.bikeName = '', this.pillion, this.pillionPending = false, this.gear = false, this.papers = false, this.note = '', this.noShows = 0});
  final String userId;
  final String name;
  final String levelName;
  final int km;
  final String why;
  final String bike;
  final String bikeName;
  final String? pillion;

  /// v3.62 pillion consent: a friend is named but has not said yes yet (no name shown, Confirm waits).
  final bool pillionPending;
  final bool gear;
  final bool papers;
  final String note;
  final int noShows;
}

/// GET /operator/:id/requests: one departure with asks.
class OperatorRequestGroup {
  const OperatorRequestGroup({required this.rideId, required this.title, required this.startsAt, this.seats = 0, this.seatsLeft = 0, this.canConfirm = false, this.asking = const [], this.waiting = 0, this.moves = 0});
  final String rideId;
  final String title;
  final DateTime startsAt;
  final int seats;
  final int seatsLeft;
  final bool canConfirm;
  final List<OperatorAsk> asking;
  final int waiting;
  final int moves;

  static List<OperatorRequestGroup> listOf(Object? raw) => [
        for (final x in _list(_map(raw)['departures']))
          if (_at(_map(x)['startsAt']) != null)
            OperatorRequestGroup(
              rideId: _s(_map(x)['rideId']),
              title: _s(_map(x)['title']),
              startsAt: _at(_map(x)['startsAt'])!,
              seats: _i(_map(x)['seats']),
              seatsLeft: _i(_map(x)['seatsLeft']),
              canConfirm: _b(_map(x)['canConfirm']),
              waiting: _list(_map(x)['waitlist']).length,
              moves: _list(_map(x)['moves']).length,
              asking: [
                for (final a in _list(_map(x)['asking']))
                  OperatorAsk(
                    userId: _s(_map(a)['userId']),
                    name: _s(_map(a)['name']),
                    levelName: _s(_map(a)['levelName']),
                    km: _i(_map(a)['km']),
                    why: _s(_map(a)['why']),
                    bike: _s(_map(a)['bike']),
                    bikeName: _s(_map(a)['bikeName']),
                    pillion: _s(_map(a)['pillion']).isEmpty ? null : _s(_map(a)['pillion']),
                    pillionPending: _b(_map(a)['pillionPending']),
                    gear: _b(_map(a)['gear']),
                    papers: _b(_map(a)['papers']),
                    note: _s(_map(a)['note']),
                    noShows: _i(_map(a)['noShows']),
                  ),
              ],
            ),
      ];
}
