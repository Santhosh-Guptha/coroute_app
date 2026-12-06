// v3.62 club-hosted rides: the gateway's answers as the app reads them (gateway/src/club_ride_routes.js). Pure Dart.
// Anything odd is dropped or defaulted; host-written text goes through ClubRideText.shown (dropped when it breaks the
// rules), riders are short names from the gateway, and there are never positions or contact details here.
import '../road_cred/road_cred_levels.dart' show readCount;
import 'club_ride_rules.dart';

String _s(Object? v) => v == null ? '' : '$v';
List<String> _texts(Object? v) => v is List ? v.map((e) => ClubRideText.shown(_s(e))).where((e) => e.isNotEmpty).toList() : const [];
DateTime? _ms(Object? v) {
  final n = readCount(v);
  return n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n);
}

/// A rider as other riders see them: short name and picture (no id unless the host needs it to decide).
class ClubRidePerson {
  const ClubRidePerson(this.name, {this.avatarUrl, this.friend = false, this.userId});
  final String name;
  final String? avatarUrl;
  final bool friend;
  final String? userId;

  String get initials {
    final w = name.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    if (w.isEmpty) return '?';
    return (w.length == 1 ? w.first.substring(0, 1) : '${w[0][0]}${w[1][0]}').toUpperCase();
  }

  static ClubRidePerson? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = _s(j['name']).trim();
    if (n.isEmpty) return null;
    final a = _s(j['avatarUrl']);
    return ClubRidePerson(n, avatarUrl: a.isEmpty ? null : a, friend: j['friend'] == true, userId: j['userId'] == null ? null : _s(j['userId']));
  }
}

/// One item of a club's ride list (GET /crews/:crewId/rides with clubRide) or of Explore (GET /explore/club-rides).
class ClubRideCardData {
  const ClubRideCardData({
    required this.rideId,
    required this.crewId,
    required this.title,
    required this.startAt,
    this.endAt,
    this.when = '',
    this.kind = ClubRideKind.together,
    this.audience = ClubRideAudience.members,
    this.clubName = '',
    this.clubPhotoUrl,
    this.coverUrl,
    this.coverArt = 'club',
    this.meetArea = '',
    this.destName = '',
    this.seats = 0,
    this.taken = 0,
    this.budgetTotal = 0,
    this.minLevel = 1,
    this.goingCount = 0,
    this.goingNames = const [],
    this.myStatus,
    this.aboutKm,
    this.review,
    this.cancelled = false,
    this.communityKind = 'club',
    this.pillionSeatsFree,
    this.crewCheck,
  });

  final String rideId;
  final String crewId;
  final String title;
  final DateTime startAt;
  final DateTime? endAt;
  final String when;
  final ClubRideKind kind;
  final ClubRideAudience audience;
  final String clubName;
  final String? clubPhotoUrl;
  final String? coverUrl;
  final String coverArt;
  final String meetArea;
  final String destName;
  final int seats;
  final int taken;
  final int budgetTotal;
  final int minLevel;
  final int goingCount;
  final List<String> goingNames;

  /// ASKED / IN / WAITLIST / HOLD for me, else null.
  final String? myStatus;

  /// Explore: rounded km to the meet area (never the exact point).
  final int? aboutKm;

  /// Host only: the public review state (PENDING = "Checking your first public ride").
  final String? review;
  final bool cancelled;

  /// v3.62 community rides: 'crew' or 'club' (the words on the card), free pillion seats (null = no pillion seats) and,
  /// for the host and crew admins, the crew check of a member's ride (PENDING / CHANGES / OK).
  final String communityKind;
  final int? pillionSeatsFree;
  final String? crewCheck;
  bool get isCrew => communityKind == 'crew';

  /// The audience tag in this community's words ("Crew + friends" on a crew ride).
  String get audienceTag => !isCrew
      ? audience.tag
      : switch (audience) { ClubRideAudience.members => 'Crew only', ClubRideAudience.membersFriends => 'Crew + friends', ClubRideAudience.public => 'Public' };

  /// "2 pillion seats free" on a card ('' when the ride has no pillion seats or none is free).
  String get pillionLine => (pillionSeatsFree ?? 0) <= 0 ? '' : '$pillionSeatsFree pillion ${pillionSeatsFree == 1 ? 'seat' : 'seats'} free';

  int get left => (seats - taken).clamp(0, seats);
  bool get full => seats > 0 && left == 0;
  int get days => endAt == null ? 1 : (endAt!.difference(DateTime(startAt.year, startAt.month, startAt.day)).inHours / 24).ceil().clamp(1, 14);
  bool get joined => myStatus == 'IN';

  /// "Gachibowli area → Srisailam".
  String get route => [meetArea, destName].where((e) => e.isNotEmpty).join(' → ');

  /// "6 of 20 spots left" / "Full · waitlist".
  String get spotsLine => seats <= 0 ? '' : (full ? 'Full · waitlist' : '$left of $seats spots left');

  /// "Meena and 13 more going".
  String get goingLine {
    if (goingCount <= 0) return 'Be the first to go';
    if (goingNames.isEmpty) return '$goingCount going';
    final more = goingCount - 1;
    return more <= 0 ? '${goingNames.first} is going' : '${goingNames.first} and $more more going';
  }

  /// TalkBack for the whole card (one link).
  String semantics({String date = ''}) => [
        title,
        if (clubName.isNotEmpty) '$clubName, ${audience.label.toLowerCase()} ride',
        if (date.isNotEmpty) date,
        if (route.isNotEmpty) route,
        if (spotsLine.isNotEmpty) spotsLine,
        if (budgetTotal > 0) '${ClubRideBudget.perRider(budgetTotal)}, host estimate',
        goingLine,
        'Open the ride',
      ].join('. ');

  static ClubRideCardData? fromJson(Object? j, {String crewId = '', String clubName = ''}) {
    if (j is! Map) return null;
    final id = _s(j['rideId']);
    final start = _ms(j['startAt']);
    if (!RegExp(r'^crd_[a-f0-9]{16}$').hasMatch(id) || start == null) return null;
    final title = ClubRideText.shown(_s(j['title']));
    return ClubRideCardData(
      rideId: id,
      crewId: _s(j['crewId']).isNotEmpty ? _s(j['crewId']) : crewId,
      title: title.isEmpty ? 'Club ride' : title,
      startAt: start,
      endAt: _ms(j['endAt']),
      when: _s(j['when']),
      kind: ClubRideKind.parse(j['kind']),
      audience: j['audience'] == null && j['clubName'] != null ? ClubRideAudience.public : ClubRideAudience.parse(j['audience']),
      clubName: _s(j['clubName']).isNotEmpty ? _s(j['clubName']) : clubName,
      clubPhotoUrl: _s(j['clubPhotoUrl']).isEmpty ? null : _s(j['clubPhotoUrl']),
      coverUrl: _s(j['coverUrl']).isEmpty ? null : _s(j['coverUrl']),
      coverArt: _s(j['coverArt']).isEmpty ? 'club' : _s(j['coverArt']),
      meetArea: ClubRideText.shown(_s(j['meetArea'] ?? j['meetName'])),
      destName: ClubRideText.shown(_s(j['destName'])),
      seats: readCount(j['seats']),
      taken: j['left'] != null ? (readCount(j['seats']) - readCount(j['left'])).clamp(0, readCount(j['seats'])) : readCount(j['taken']),
      budgetTotal: readCount(j['budgetTotal']),
      minLevel: readCount(j['minLevel']).clamp(1, 6),
      goingCount: readCount(j['goingCount']),
      goingNames: j['goingNames'] is List ? (j['goingNames'] as List).map(_s).where((e) => e.isNotEmpty).take(3).toList() : const [],
      myStatus: j['myStatus'] == null ? null : _s(j['myStatus']),
      aboutKm: j['aboutKm'] == null ? null : readCount(j['aboutKm']),
      review: j['review'] == null ? null : _s(j['review']),
      cancelled: _s(j['status']) == 'CANCELLED',
      communityKind: _s(j['communityKind']) == 'crew' ? 'crew' : 'club',
      pillionSeatsFree: j['pillionSeats'] == true ? readCount(j['pillionSeatsFree']) : null,
      crewCheck: j['crewCheck'] is String ? j['crewCheck'] as String : null,
    );
  }

  /// Club rides of a club list answer (`{rides:[...]}`): only v3.62 club rides (clubRide true), upcoming first.
  static List<ClubRideCardData> listOf(Object? res, {String crewId = '', String clubName = '', bool clubOnly = true}) {
    final rides = res is Map && res['rides'] is List ? res['rides'] as List : const [];
    final out = <ClubRideCardData>[];
    for (final r in rides) {
      if (clubOnly && !(r is Map && r['clubRide'] == true)) continue;
      final c = fromJson(r, crewId: crewId, clubName: clubName);
      if (c != null) out.add(c);
    }
    return out;
  }
}

class DayPlanDay {
  const DayPlanDay(this.day, this.items);
  final String day;
  final List<(String, String)> items;
}

class FaqItem {
  const FaqItem(this.q, this.a);
  final String q;
  final String a;
}

class RegroupPoint {
  const RegroupPoint(this.name, this.km);
  final String name;
  final int km;
}

/// The ride page for this viewer (GET /crews/:crewId/rides/:rideId).
class ClubRidePageData {
  const ClubRidePageData({
    required this.card,
    required this.state,
    this.clubCity,
    this.host,
    this.pace = ClubRidePace.steady,
    this.meetPointName,
    this.meetLat,
    this.meetLng,
    this.meetPointHidden = false,
    this.stops = const [],
    this.roundTrip = false,
    this.asking = 0,
    this.waiting = 0,
    this.autoApproval = false,
    this.waitlistOn = true,
    this.budget = const [],
    this.conditions = const ClubRideConditions(),
    this.check = const ConditionCheck([]),
    this.checkKnown = true,
    this.about = '',
    this.included = const [],
    this.notIncluded = const [],
    this.dayPlan = const [],
    this.faq = const [],
    this.weatherNote = '',
    this.lead,
    this.sweeper,
    this.middles = const [],
    this.regroups = const [],
    this.going = const [],
    this.canManage = false,
    this.isHost = false,
    this.canAsk = false,
    this.canAskAnyway = false,
    this.waitPos = 0,
    this.holdUntil,
    this.declineLine = '',
    this.rideDay = false,
    this.tripId,
    this.cancelNote = '',
    this.cancelBy = '',
    this.pillionSeats = false,
    this.peopleMax = 0,
    this.pillionsIn = 0,
    this.seatsLine,
    this.mySeatMode,
    this.mySeatLooking = false,
    this.myPairId,
    this.myPairStatus,
    this.myPairAsPillion = false,
    this.crewCheckState,
    this.crewCheckNote = '',
    this.hostIsManager = true,
  });

  final ClubRideCardData card;
  final ClubRideState state;
  final String? clubCity;
  final ClubRidePerson? host;
  final ClubRidePace pace;

  /// The exact meet point: only for the host, managers and riders who are in (null otherwise).
  final String? meetPointName;
  final double? meetLat;
  final double? meetLng;
  final bool meetPointHidden;
  final List<RegroupPoint> stops;
  final bool roundTrip;
  final int asking;
  final int waiting;
  final bool autoApproval;
  final bool waitlistOn;
  final List<BudgetLine> budget;
  final ClubRideConditions conditions;
  final ConditionCheck check;
  final bool checkKnown;
  final String about;
  final List<String> included;
  final List<String> notIncluded;
  final List<DayPlanDay> dayPlan;
  final List<FaqItem> faq;
  final String weatherNote;
  final ClubRidePerson? lead;
  final ClubRidePerson? sweeper;
  final List<ClubRidePerson> middles;
  final List<RegroupPoint> regroups;
  final List<ClubRidePerson> going;
  final bool canManage;
  final bool isHost;
  final bool canAsk;
  final bool canAskAnyway;
  final int waitPos;
  final DateTime? holdUntil;
  final String declineLine;

  /// Ride day for a rider who is in (or the host): the page shows Emergency.
  final bool rideDay;

  /// The linked trip plan (TRP-) for checklist, chat, calendar and Start (riders who are in, the host).
  final String? tripId;
  final String cancelNote;
  final String cancelBy;

  /// v3.62 pillion seats: on for this ride, the people cap, pillions riding along, the raw counts (SeatCounts.fromJson
  /// in lib/domain/pillion_seats) and my seat (mode, looking, my open pair).
  final bool pillionSeats;
  final int peopleMax;
  final int pillionsIn;
  final Map<dynamic, dynamic>? seatsLine;
  final String? mySeatMode;
  final bool mySeatLooking;
  final String? myPairId;
  final String? myPairStatus;
  final bool myPairAsPillion;

  /// v3.62 community rides: a member's ride waiting for a crew admin (managers only see the state and note).
  final String? crewCheckState;
  final String crewCheckNote;
  final bool hostIsManager;

  int get budgetTotal => ClubRideBudget.total(budget);
  bool get hasExactPoint => meetLat != null && meetLng != null;

  static ClubRidePageData? fromJson(Object? res) {
    final j = res is Map && res['ride'] is Map ? res['ride'] as Map : (res is Map ? res : null);
    if (j == null) return null;
    final club = j['club'] is Map ? j['club'] as Map : const {};
    final me = j['me'] is Map ? j['me'] as Map : const {};
    final going = j['going'] is Map ? j['going'] as Map : const {};
    final safety = j['safety'] is Map ? j['safety'] as Map : const {};
    final names = going['names'] is List ? (going['names'] as List).map(ClubRidePerson.fromJson).whereType<ClubRidePerson>().toList() : <ClubRidePerson>[];
    final community = j['community'] is Map ? j['community'] as Map : const {};
    final seat = j['mySeat'] is Map ? j['mySeat'] as Map : const {};
    final pair = seat['pair'] is Map ? seat['pair'] as Map : const {};
    final cc = j['crewCheck'] is Map ? j['crewCheck'] as Map : const {};
    final card = ClubRideCardData.fromJson({
      ...j,
      'communityKind': community['kind'],
      'crewCheck': cc['state'],
      'clubName': _s(club['name']),
      'clubPhotoUrl': club['photoUrl'],
      'coverUrl': club['coverUrl'],
      'goingCount': going['count'],
      'goingNames': names.map((p) => p.name).toList(),
      'myStatus': me['status'],
    });
    if (card == null) return null;
    final mp = j['meetPoint'] is Map ? j['meetPoint'] as Map : null;
    double? d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    final check = j['check'] is Map ? j['check'] as Map : null;
    final cancel = j['cancel'] is Map ? j['cancel'] as Map : const {};
    List<RegroupPoint> points(Object? v) => v is List
        ? v.whereType<Map>().map((m) => RegroupPoint(ClubRideText.shown(_s(m['name'])), readCount(m['km']))).where((p) => p.name.isNotEmpty).toList()
        : const [];
    return ClubRidePageData(
      card: card,
      state: ClubRideState.parse(me['state']),
      clubCity: club['city'] == null ? null : _s(club['city']),
      host: ClubRidePerson.fromJson(j['host']),
      pace: ClubRidePace.parse(j['pace']),
      meetPointName: mp == null ? null : ClubRideText.shown(_s(mp['name'])),
      meetLat: mp == null ? null : d(mp['lat']),
      meetLng: mp == null ? null : d(mp['lng']),
      meetPointHidden: j['meetPointHidden'] == true,
      stops: points(j['stops']),
      roundTrip: j['roundTrip'] == true,
      asking: readCount(j['asking']),
      waiting: readCount(j['waiting']),
      autoApproval: j['approval'] == 'auto',
      waitlistOn: j['waitlist'] != false,
      budget: j['budget'] is List ? (j['budget'] as List).map(BudgetLine.fromJson).map((l) => BudgetLine(l.kind, l.amount, ClubRideText.shown(l.note))).toList() : const [],
      conditions: ClubRideConditions.fromJson(j['conditions']),
      check: ConditionCheck(check != null && check['rows'] is List ? (check['rows'] as List).map(ConditionRow.fromJson).toList() : const []),
      checkKnown: check == null || check['known'] != false,
      about: ClubRideText.shown(_s(j['about'])),
      included: _texts(j['included']),
      notIncluded: _texts(j['notIncluded']),
      dayPlan: j['dayPlan'] is List
          ? (j['dayPlan'] as List).whereType<Map>().map((m) => DayPlanDay(ClubRideText.shown(_s(m['day'])), m['items'] is List
              ? (m['items'] as List).whereType<Map>().map((x) => (ClubRideText.shown(_s(x['time'])), ClubRideText.shown(_s(x['what'])))).where((x) => x.$2.isNotEmpty).toList()
              : const [])).where((x) => x.items.isNotEmpty).toList()
          : const [],
      faq: j['faq'] is List
          ? (j['faq'] as List).whereType<Map>().map((m) => FaqItem(ClubRideText.shown(_s(m['q'])), ClubRideText.shown(_s(m['a'])))).where((f) => f.q.isNotEmpty && f.a.isNotEmpty).toList()
          : const [],
      weatherNote: ClubRideText.shown(_s(j['weatherNote'])),
      lead: ClubRidePerson.fromJson(safety['lead']),
      sweeper: ClubRidePerson.fromJson(safety['sweeper']),
      middles: safety['middles'] is List ? (safety['middles'] as List).map(ClubRidePerson.fromJson).whereType<ClubRidePerson>().toList() : const [],
      regroups: points(safety['regroups']),
      going: names,
      canManage: me['canManage'] == true,
      isHost: me['isHost'] == true,
      canAsk: me['canAsk'] == true,
      canAskAnyway: me['canAskAnyway'] == true,
      waitPos: readCount(me['waitPos']),
      holdUntil: _ms(me['holdUntil']),
      declineLine: _s(me['line']),
      rideDay: me['rideDay'] == true,
      tripId: RegExp(r'^TRP-[A-Z0-9]{8}$').hasMatch(_s(me['tripId'])) ? _s(me['tripId']) : null,
      cancelNote: ClubRideText.shown(_s(cancel['note'])),
      cancelBy: _s(cancel['byName']),
      pillionSeats: j['pillionSeats'] == true,
      peopleMax: readCount(j['peopleMax']),
      pillionsIn: readCount(j['pillionsIn']),
      seatsLine: j['seatsLine'] is Map ? j['seatsLine'] as Map : null,
      mySeatMode: seat['mode'] is String ? seat['mode'] as String : null,
      mySeatLooking: seat['looking'] == true,
      myPairId: _s(pair['pairId']).isEmpty ? null : _s(pair['pairId']),
      myPairStatus: _s(pair['status']).isEmpty ? null : _s(pair['status']),
      myPairAsPillion: pair['withRider'] == true,
      crewCheckState: _s(cc['state']).isEmpty ? null : _s(cc['state']),
      crewCheckNote: ClubRideText.shown(_s(cc['note'])),
      hostIsManager: community['hostIsManager'] != false,
    );
  }
}

/// One request / waitlist / roster row of the host inbox (GET .../requests). Never phone, e-mail or medical details.
class ClubRideRequest {
  const ClubRideRequest({
    required this.userId,
    required this.name,
    required this.status,
    this.avatarUrl,
    this.note = '',
    this.anyway = false,
    this.level,
    this.levelName,
    this.km,
    this.rides,
    this.tag = '',
    this.check = const ConditionCheck([]),
    this.role,
    this.readyDone,
    this.readyTotal,
    this.holdUntil,
  });

  final String userId;
  final String name;
  final String status;
  final String? avatarUrl;
  final String note;
  final bool anyway;
  final int? level;
  final String? levelName;
  final int? km;
  final int? rides;

  /// "Friend of Meena" / "Member" / "New to the club".
  final String tag;
  final ConditionCheck check;
  final String? role;
  final int? readyDone;
  final int? readyTotal;
  final DateTime? holdUntil;

  static ClubRideRequest? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _s(j['userId']);
    final name = _s(j['name']);
    if (id.isEmpty || name.isEmpty) return null;
    final tag = j['tag'] is Map ? j['tag'] as Map : const {};
    final ready = j['ready'] is Map ? j['ready'] as Map : null;
    return ClubRideRequest(
      userId: id,
      name: name,
      status: _s(j['status']),
      avatarUrl: _s(j['avatarUrl']).isEmpty ? null : _s(j['avatarUrl']),
      note: ClubRideText.shown(_s(j['note'])),
      anyway: j['anyway'] == true,
      level: j['level'] == null ? null : readCount(j['level']),
      levelName: j['levelName'] == null ? null : _s(j['levelName']),
      km: j['km'] == null ? null : readCount(j['km']),
      rides: j['rides'] == null ? null : readCount(j['rides']),
      tag: switch (_s(tag['kind'])) {
        'member' => 'Member',
        'friend_of' => _s(tag['name']).isEmpty ? 'Friend of a member' : 'Friend of ${_s(tag['name'])}',
        _ => 'New to the club',
      },
      check: ConditionCheck(j['check'] is List ? (j['check'] as List).map(ConditionRow.fromJson).toList() : const []),
      role: j['role'] == null ? null : _s(j['role']),
      readyDone: ready == null ? null : readCount(ready['done']),
      readyTotal: ready == null ? null : readCount(ready['total']),
      holdUntil: _ms(j['holdUntil']),
    );
  }
}

class ClubRideInbox {
  const ClubRideInbox({this.seats = 0, this.taken = 0, this.asking = const [], this.waitlist = const [], this.roster = const [], this.declineLines = const {}, this.review = 'NONE'});
  final int seats;
  final int taken;
  final List<ClubRideRequest> asking;
  final List<ClubRideRequest> waitlist;
  final List<ClubRideRequest> roster;

  /// id -> fixed line the host can pick for "Not this time".
  final Map<String, String> declineLines;
  final String review;

  /// "You are hosting · 14 in, 3 asking, 6 seats open".
  String get headline => 'You are hosting · ${roster.length} in, ${asking.length} asking, ${(seats - taken).clamp(0, seats)} seats open';

  static ClubRideInbox fromJson(Object? res) {
    final j = res is Map ? res : const {};
    List<ClubRideRequest> list(Object? v) => v is List ? v.map(ClubRideRequest.fromJson).whereType<ClubRideRequest>().toList() : const [];
    final lines = <String, String>{};
    if (j['declineLines'] is List) {
      for (final l in j['declineLines'] as List) {
        if (l is Map && l['id'] is String && l['text'] is String) lines[l['id'] as String] = l['text'] as String;
      }
    }
    return ClubRideInbox(
      seats: readCount(j['seats']),
      taken: readCount(j['taken']),
      asking: list(j['asking']),
      waitlist: list(j['waitlist']),
      roster: list(j['roster']),
      declineLines: lines,
      review: _s(j['review']).isEmpty ? 'NONE' : _s(j['review']),
    );
  }
}

/// The host's draft in the 8-step flow (kept on Close; sent as one create body).
class ClubRideDraft {
  String title = '';
  ClubRideKind kind = ClubRideKind.together;
  String coverArt = 'club';
  String meetArea = '';
  String meetPointName = '';
  double? meetLat;
  double? meetLng;
  String destName = '';
  List<RegroupPoint> stops = [];
  DateTime? startAt;
  DateTime? endAt;
  bool roundTrip = true;
  ClubRideAudience audience = ClubRideAudience.members;
  int seats = 20;

  /// v3.62 pillion seats: on / off for this ride (null = the crew's default) and the people cap (0 = two per bike).
  bool? pillionSeats;
  int peopleMax = 0;
  bool autoApproval = false;
  bool waitlist = true;
  List<BudgetLine> budget = [];
  ClubRideConditions conditions = const ClubRideConditions();
  ClubRidePace pace = ClubRidePace.steady;
  String about = '';
  List<String> included = [];
  List<String> notIncluded = [];
  List<DayPlanDay> dayPlan = [];
  List<FaqItem> faq = [];
  String weatherNote = '';
  List<RegroupPoint> regroups = [];

  /// What is missing or wrong on a step ('' = ready). Host text is checked with the gateway's rules.
  String problemOf(HostStep s, {DateTime? now}) {
    final t = now ?? DateTime.now();
    String text(String v, int max, String label) {
      if (v.trim().length > max) return '$label has up to $max characters.';
      final p = ClubRideText.problem(v);
      return p.isEmpty ? '' : '$label: $p';
    }

    switch (s) {
      case HostStep.basics:
        if (title.trim().length < 3) return 'Give the ride a name.';
        return text(title, ClubRideLimits.titleMax, 'Ride name');
      case HostStep.where:
        if (startAt == null) return 'Pick the day and meet time.';
        if (startAt!.isBefore(t.add(const Duration(minutes: 15)))) return 'Pick a start at least 15 minutes from now.';
        if (startAt!.isAfter(t.add(const Duration(days: 180)))) return 'Pick a start within 6 months.';
        if (endAt != null && !endAt!.isAfter(startAt!)) return 'The return is after the start.';
        if (kind.hasMeetPoint && meetArea.trim().isEmpty) return 'Add the meet area everyone sees.';
        if (kind == ClubRideKind.meetup && (meetLat == null || meetLng == null)) return 'A meet-up needs the exact meet point.';
        for (final (v, l) in [(meetArea, 'Meet area'), (meetPointName, 'Exact meet point'), (destName, 'Destination')]) {
          final p = text(v, ClubRideLimits.placeMax, l);
          if (p.isNotEmpty) return p;
        }
        return '';
      case HostStep.who:
        if (seats < ClubRideLimits.seatsMin || seats > ClubRideLimits.seatsMax) return 'Seats from 1 to 200.';
        return '';
      case HostStep.budget:
        for (final l in budget) {
          if (l.amount < 0 || l.amount > ClubRideLimits.budgetAmountMax) return 'Amounts up to ${ClubRideBudget.amount(ClubRideLimits.budgetAmountMax)}.';
          final p = text(l.note, ClubRideLimits.budgetNoteMax, 'Budget note');
          if (p.isNotEmpty) return p;
        }
        return '';
      case HostStep.conditions:
        return '';
      case HostStep.about:
        for (final (v, max, l) in [(about, ClubRideLimits.aboutMax, 'Description'), for (final i in included) (i, 60, 'Included'), for (final i in notIncluded) (i, 60, 'Not included')]) {
          final p = text(v, max, l);
          if (p.isNotEmpty) return p;
        }
        for (final f in faq) {
          final p = text('${f.q} ${f.a}', 300, 'Question');
          if (p.isNotEmpty) return p;
        }
        return '';
      case HostStep.safety:
        return text(weatherNote, ClubRideLimits.weatherMax, 'Weather and cancel note');
      case HostStep.review:
        for (final st in HostStep.values.where((x) => x != HostStep.review)) {
          final p = problemOf(st, now: t);
          if (p.isNotEmpty) return p;
        }
        return '';
    }
  }

  /// The create body (POST /crews/:crewId/rides).
  Map<String, Object?> toJson() => {
        'title': title.trim(),
        'meetName': kind.hasMeetPoint ? meetArea.trim() : (destName.trim().isEmpty ? 'At the destination' : destName.trim()),
        if (destName.trim().isNotEmpty) 'destName': destName.trim(),
        'startAt': startAt?.millisecondsSinceEpoch,
        if (endAt != null) 'endAt': endAt!.millisecondsSinceEpoch,
        'rideKind': kind.id,
        'coverArt': coverArt,
        if (kind.hasMeetPoint && meetLat != null && meetLng != null) 'meetPoint': {'lat': meetLat, 'lng': meetLng, 'name': meetPointName.trim()},
        'stops': kind.hasMeetPoint ? stops.map((s) => {'name': s.name, 'km': s.km}).toList() : const [],
        'roundTrip': roundTrip,
        'audience': audience.id,
        'seats': seats,
        'pillionSeats': ?pillionSeats,
        if (pillionSeats == true && peopleMax > 0) 'peopleMax': peopleMax.clamp(seats, seats * 2),
        'approval': autoApproval ? 'auto' : 'ask',
        'waitlist': waitlist,
        'budget': budget.where((l) => l.amount > 0).map((l) => l.toJson()).toList(),
        'conditions': conditions.toJson(),
        'pace': pace.id,
        'about': about.trim(),
        'included': included,
        'notIncluded': notIncluded,
        'dayPlan': kind.hasDayPlan ? dayPlan.map((d) => {'day': d.day, 'items': d.items.map((x) => {'time': x.$1, 'what': x.$2}).toList()}).toList() : const [],
        'faq': faq.map((f) => {'q': f.q, 'a': f.a}).toList(),
        'weatherNote': weatherNote.trim(),
        'safety': {'regroups': regroups.map((r) => {'name': r.name, 'km': r.km}).toList()},
      };
}
