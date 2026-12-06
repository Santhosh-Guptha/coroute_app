// v3.62 club-hosted rides (owner-approved 5 Dec 2026; canvases docs/design/v3.62_redesign/ClubRide_*.dc.html).
// Pure Dart (no Flutter): the condition matcher, budget totals and words, the rider state machine, the host-text
// guard and the 8 host steps. The gateway (gateway/src/club_rides.js) is the judge; these rules let the app say what
// is wrong before a request and show the same words the server would.
//
// Owner answers: amounts are plain numbers like Expenses split ("About 2,850 per rider"), never a currency sign;
// nothing is collected in CoRoute. Speed, the rider score, SOS / crash history and medical details are never
// conditions. Riders are short names; no positions anywhere.
import '../expenses/expense_split.dart' show formatAmount;
import '../road_cred/road_cred_levels.dart';

/// Who can see and ask: club members, members and their friends (friends of any member), or anyone (public).
enum ClubRideAudience {
  members('members', 'Club members', 'Only members of the club'),
  membersFriends('members_friends', 'Members and their friends', 'Members, and riders who are friends with any member'),
  public('public', 'Public', 'Anyone on CoRoute can find it in Explore after a quick check');

  const ClubRideAudience(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;

  /// Short tag on a card ("CLUB + FRIENDS").
  String get tag => switch (this) { members => 'Club', membersFriends => 'Club + friends', public => 'Public' };

  static ClubRideAudience parse(Object? v) => values.firstWhere((a) => a.id == v, orElse: () => members);
}

/// Kind of ride (ride_kind rules; never commute here). Destination hides the meet point and stops; the day plan is for
/// long rides only.
enum ClubRideKind {
  together('together', 'Ride together', 'Everyone meets and rides as one group'),
  meetup('meetup', 'Meet-up', 'Meet at one place, ride together after'),
  destination('destination', 'Meet at the destination', 'Each rider comes on their own'),
  long('long', 'Long ride', 'One day or more, with a day plan');

  const ClubRideKind(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;

  bool get hasMeetPoint => this != destination;
  bool get hasDayPlan => this == long;

  static ClubRideKind parse(Object? v) => values.firstWhere((k) => k.id == v, orElse: () => together);
}

/// Pace from a fixed list (no speed number anywhere).
enum ClubRidePace {
  easy('easy', 'Easy, many stops'),
  steady('steady', 'Steady group pace'),
  long('long', 'Long days, fewer stops');

  const ClubRidePace(this.id, this.label);
  final String id;
  final String label;
  static ClubRidePace parse(Object? v) => values.firstWhere((p) => p.id == v, orElse: () => steady);
}

/// Budget line kinds (the host's estimate of road costs per rider).
enum BudgetKind {
  fuel('fuel', 'Fuel'),
  stay('stay', 'Stay'),
  food('food', 'Food'),
  entry('entry', 'Forest or park entry'),
  tolls('tolls', 'Tolls'),
  other('other', 'Other');

  const BudgetKind(this.id, this.label);
  final String id;
  final String label;
  static BudgetKind parse(Object? v) => values.firstWhere((k) => k.id == v, orElse: () => other);
}

/// Bike types a ride can ask for: the gateway's Garage ids (validate.js BIKE_TYPES), nothing else.
const Map<String, String> clubRideBikeTypes = {
  'adventure': 'Adventure',
  'cruiser': 'Cruiser',
  'sport': 'Sport',
  'retro': 'Retro',
  'offroad': 'Off-road',
  'commuter': 'Commuter',
  'scooter': 'Scooter',
  'electric': 'Electric',
};

/// Limits the gateway enforces (gateway/src/validate.js CLUB_RIDE_LIMITS).
class ClubRideLimits {
  ClubRideLimits._();
  static const int titleMax = 60;
  static const int placeMax = 80;
  static const int aboutMax = 1200;
  static const int weatherMax = 140;
  static const int cancelNoteMax = 140;
  static const int askNoteMax = 140;
  static const int messageMax = 200;
  static const int stopsMax = 10;
  static const int budgetLinesMax = 8;
  static const int budgetNoteMax = 60;
  static const int budgetAmountMax = 200000;
  static const int listItemMax = 60;
  static const int includedMax = 8;
  static const int faqMax = 5;
  static const int seatsMin = 1;
  static const int seatsMax = 200;
  static const int holdHours = 2;
}

// ------------------------------------------------------------------ budget
class BudgetLine {
  const BudgetLine(this.kind, this.amount, [this.note = '']);
  final BudgetKind kind;

  /// Whole number per rider (no currency sign anywhere).
  final int amount;
  final String note;

  Map<String, Object?> toJson() => {'kind': kind.id, 'amount': amount, if (note.isNotEmpty) 'note': note};
  static BudgetLine fromJson(Object? j) {
    final m = j is Map ? j : const {};
    return BudgetLine(BudgetKind.parse(m['kind']), readCount(m['amount']), '${m['note'] ?? ''}');
  }
}

class ClubRideBudget {
  ClubRideBudget._();

  static int total(Iterable<BudgetLine> lines) => lines.fold(0, (s, l) => s + (l.amount < 0 ? 0 : l.amount));

  /// "2,850" (Indian grouping, as Expenses split shows amounts).
  static String amount(int n) => formatAmount(n * 100);

  /// "About 2,850 per rider" ('' when there is no estimate).
  static String perRider(int total) => total <= 0 ? '' : 'About ${amount(total)} per rider';

  /// Card line: "about 2,850 per rider (estimate)".
  static String cardLine(int total) => total <= 0 ? '' : 'About ${amount(total)} per rider (estimate)';

  /// The footnote under every budget (owner, 5 Dec 2026).
  static const String footnote = "The host's estimate of road costs. Nothing is collected in CoRoute; settle up later with an Expenses split.";

  /// Whole number from what the host typed ("1,300" -> 1300); null when not a number or out of range.
  static int? parse(String raw) {
    final s = raw.replaceAll(',', '').replaceAll(' ', '').trim();
    if (s.isEmpty) return 0;
    if (!RegExp(r'^\d{1,6}$').hasMatch(s)) return null;
    final n = int.parse(s);
    return n > ClubRideLimits.budgetAmountMax ? null : n;
  }
}

// ------------------------------------------------------------------ conditions
class ClubRideConditions {
  const ClubRideConditions({
    this.minLevel = 1,
    this.minKm = 0,
    this.minRides = 0,
    this.badgeIds = const [],
    this.bikeTypes = const [],
    this.minCc = 0,
    this.gearTick = false,
    this.papersTick = false,
    this.rainTick = false,
    this.allowAskAnyway = true,
  });

  final int minLevel;
  final int minKm;
  final int minRides;
  final List<String> badgeIds;
  final List<String> bikeTypes;
  final int minCc;
  final bool gearTick;
  final bool papersTick;
  final bool rainTick;
  final bool allowAskAnyway;

  bool get isEmpty => minLevel <= 1 && minKm <= 0 && minRides <= 0 && badgeIds.isEmpty && bikeTypes.isEmpty && minCc <= 0 && !gearTick && !papersTick && !rainTick;

  ClubRideConditions copyWith({int? minLevel, int? minKm, int? minRides, List<String>? bikeTypes, int? minCc, bool? gearTick, bool? papersTick, bool? rainTick, bool? allowAskAnyway}) =>
      ClubRideConditions(
        minLevel: minLevel ?? this.minLevel,
        minKm: minKm ?? this.minKm,
        minRides: minRides ?? this.minRides,
        badgeIds: badgeIds,
        bikeTypes: bikeTypes ?? this.bikeTypes,
        minCc: minCc ?? this.minCc,
        gearTick: gearTick ?? this.gearTick,
        papersTick: papersTick ?? this.papersTick,
        rainTick: rainTick ?? this.rainTick,
        allowAskAnyway: allowAskAnyway ?? this.allowAskAnyway,
      );

  Map<String, Object?> toJson() => {
        if (minLevel > 1) 'minLevel': minLevel,
        if (minKm > 0) 'minKm': minKm,
        if (minRides > 0) 'minRides': minRides,
        if (badgeIds.isNotEmpty) 'badgeIds': badgeIds,
        if (bikeTypes.isNotEmpty) 'bikeTypes': bikeTypes,
        if (minCc > 0) 'minCc': minCc,
        if (gearTick) 'gearTick': true,
        if (papersTick) 'papersTick': true,
        if (rainTick) 'rainTick': true,
        'allowAskAnyway': allowAskAnyway,
      };

  static ClubRideConditions fromJson(Object? j) {
    final m = j is Map ? j : const {};
    List<String> list(Object? v) => v is List ? v.map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [];
    return ClubRideConditions(
      minLevel: readCount(m['minLevel']).clamp(1, 6),
      minKm: readCount(m['minKm']),
      minRides: readCount(m['minRides']),
      badgeIds: list(m['badgeIds']),
      bikeTypes: list(m['bikeTypes']).where(clubRideBikeTypes.containsKey).toList(),
      minCc: readCount(m['minCc']),
      gearTick: m['gearTick'] == true,
      papersTick: m['papersTick'] == true,
      rainTick: m['rainTick'] == true,
      allowAskAnyway: m['allowAskAnyway'] != false,
    );
  }

  /// One plain line for a review row or a card ("Road rider and up, 1,000 km, 5 rides, 200 cc and up, gear, papers").
  String summary() {
    final parts = <String>[
      if (minLevel > 1) '${levelName(minLevel)} and up',
      if (minKm > 0) '${fmtThousands(minKm)} km',
      if (minRides > 0) '$minRides rides',
      if (bikeTypes.isNotEmpty) bikeTypes.map((b) => clubRideBikeTypes[b] ?? b).join(' or '),
      if (minCc > 0) '$minCc cc and up',
      if (gearTick) 'gear',
      if (papersTick) 'papers',
    ];
    return parts.isEmpty ? 'Open to every rider' : parts.join(', ');
  }

  static String levelName(int n) {
    final ladder = RoadLevels.rider;
    return n >= 1 && n <= ladder.length ? ladder[n - 1].name : 'Level $n';
  }
}

/// A rider's verified facts (Road cred counters + the Garage bike). Never speed, score, SOS or medical.
class RiderFacts {
  const RiderFacts({this.level = 1, this.km = 0, this.rides = 0, this.badges = const {}, this.bikeType = '', this.bikeCc = 0});
  final int level;
  final int km;
  final int rides;
  final Set<String> badges;
  final String bikeType;
  final int bikeCc;
}

/// What a condition row is: checked by CoRoute (verified riding / the Garage bike) or ticked by the rider.
enum ConditionKind { verified, bike, tick }

class ConditionRow {
  const ConditionRow(this.key, this.kind, this.ok, {this.need, this.have});
  final String key;
  final ConditionKind kind;
  final bool ok;
  final Object? need;
  final Object? have;

  static ConditionRow fromJson(Object? j) {
    final m = j is Map ? j : const {};
    final k = '${m['kind'] ?? ''}';
    return ConditionRow('${m['key'] ?? ''}', k == 'tick' ? ConditionKind.tick : (k == 'bike' ? ConditionKind.bike : ConditionKind.verified), m['ok'] == true,
        need: m['need'], have: m['have']);
  }

  /// The row title ("1,000 verified km").
  String get title => switch (key) {
        'minLevel' => '${ClubRideConditions.levelName(readCount(need))} or higher',
        'minKm' => '${fmtThousands(readCount(need))} verified km',
        'minRides' => '${readCount(need)} finished rides',
        'bikeTypes' => 'Bike: ${(need is List ? (need as List) : const []).map((b) => clubRideBikeTypes['$b'] ?? '$b').join(' or ')}',
        'minCc' => 'Bike ${readCount(need)} cc and up',
        'gearTick' => 'Full riding gear',
        'papersTick' => 'Licence, RC, insurance, PUC',
        'rainTick' => 'Rain gear',
        _ => key.startsWith('badge:') ? 'Patch: ${key.substring(6)}' : key,
      };

  /// What the rider sees next to it. Verified rows say "You meet this" / "Needs: you have 640 km"; a ticked row only
  /// ever says "You confirm" (never a green tick from CoRoute).
  String get verdict {
    if (kind == ConditionKind.tick) return 'You confirm';
    if (ok) return 'You meet this';
    if (have == null) return 'Not checked yet';
    return switch (key) {
      'minLevel' => 'Needs: you are ${ClubRideConditions.levelName(readCount(have))}',
      'minKm' => 'Needs: you have ${fmtThousands(readCount(have))} km',
      'minRides' => 'Needs: you have ${readCount(have)} rides',
      'minCc' => readCount(have) == 0 ? 'Needs: add your bike in Garage' : 'Needs: your bike is ${readCount(have)} cc',
      'bikeTypes' => '$have'.isEmpty ? 'Needs: add your bike in Garage' : 'Needs: your bike is ${clubRideBikeTypes['$have'] ?? have}',
      _ => 'Needs this',
    };
  }

  /// TalkBack: "1,000 verified km. Needs: you have 640 km".
  String get semantics => '$title. $verdict';
}

/// The condition matcher (same rules as gateway checkConditions). [facts] null = not known: verified rows fail.
class ConditionCheck {
  const ConditionCheck(this.rows);
  final List<ConditionRow> rows;

  bool get verifiedOk => rows.where((r) => r.kind != ConditionKind.tick).every((r) => r.ok);
  bool get ticksOk => rows.where((r) => r.kind == ConditionKind.tick).every((r) => r.ok);
  bool get met => verifiedOk && ticksOk;
  List<ConditionRow> get missing => rows.where((r) => !r.ok && r.kind != ConditionKind.tick).toList();

  static ConditionCheck of(ClubRideConditions c, RiderFacts? f, {bool gear = false, bool papers = false, bool rain = false}) {
    final rows = <ConditionRow>[];
    if (c.minLevel > 1) rows.add(ConditionRow('minLevel', ConditionKind.verified, f != null && f.level >= c.minLevel, need: c.minLevel, have: f?.level));
    if (c.minKm > 0) rows.add(ConditionRow('minKm', ConditionKind.verified, f != null && f.km >= c.minKm, need: c.minKm, have: f?.km));
    if (c.minRides > 0) rows.add(ConditionRow('minRides', ConditionKind.verified, f != null && f.rides >= c.minRides, need: c.minRides, have: f?.rides));
    for (final b in c.badgeIds) {
      rows.add(ConditionRow('badge:$b', ConditionKind.verified, f != null && f.badges.contains(b), need: 1, have: f == null ? null : (f.badges.contains(b) ? 1 : 0)));
    }
    if (c.bikeTypes.isNotEmpty) rows.add(ConditionRow('bikeTypes', ConditionKind.bike, f != null && c.bikeTypes.contains(f.bikeType), need: c.bikeTypes, have: f?.bikeType));
    if (c.minCc > 0) rows.add(ConditionRow('minCc', ConditionKind.bike, f != null && f.bikeCc >= c.minCc, need: c.minCc, have: f?.bikeCc));
    if (c.gearTick) rows.add(ConditionRow('gearTick', ConditionKind.tick, gear, need: true, have: gear));
    if (c.papersTick) rows.add(ConditionRow('papersTick', ConditionKind.tick, papers, need: true, have: papers));
    if (c.rainTick) rows.add(ConditionRow('rainTick', ConditionKind.tick, rain, need: true, have: rain));
    return ConditionCheck(rows);
  }

  /// "You have 640 km, about two more weekend rides." for the first missing km row ('' when none).
  String howFar() {
    for (final r in missing) {
      if (r.key == 'minKm' && r.have != null) {
        final gap = readCount(r.need) - readCount(r.have);
        final rides = (gap / 200).ceil();
        return 'You have ${fmtThousands(readCount(r.have))} km, about ${rides <= 1 ? 'one more weekend ride' : '${_words(rides)} more weekend rides'}.';
      }
      if (r.key == 'minRides' && r.have != null) {
        final gap = readCount(r.need) - readCount(r.have);
        return 'You have ${readCount(r.have)} finished rides, $gap to go.';
      }
    }
    return '';
  }

  static String _words(int n) => const ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten'].elementAtOrNull(n) ?? '$n';
}

// ------------------------------------------------------------------ the rider's state on a ride
/// What a viewer sees in the action bar (gateway viewerState).
enum ClubRideState {
  open, full, waitlist, hold, asked, joined, notMet, declined, cancelled, over, host;

  static ClubRideState parse(Object? v) => switch ('$v') {
        'full' => full,
        'waitlist' => waitlist,
        'hold' => hold,
        'asked' => asked,
        'in' => joined,
        'not_met' => notMet,
        'declined' => declined,
        'cancelled' => cancelled,
        'over' => over,
        'host' => host,
        _ => open,
      };
}

/// The main and second action for a state (labels the action bar shows; keys are stable for widget tests).
class ClubRideAction {
  const ClubRideAction(this.key, this.label, {this.danger = false});
  final String key;
  final String label;
  final bool danger;
}

class ClubRideStateMachine {
  ClubRideStateMachine._();

  /// What "ask" turns into before the request (same as gateway askOutcome). Returns the next status
  /// (IN / ASKED / WAITLIST) or an error code.
  static String askOutcome({
    required ConditionCheck check,
    required bool autoApproval,
    required bool allowAskAnyway,
    required bool waitlistOn,
    required int seats,
    required int taken,
    bool askAnyway = false,
  }) {
    if (!check.ticksOk) return 'TICKS_NEEDED';
    final anyway = !check.verifiedOk;
    if (anyway && (!askAnyway || !allowAskAnyway)) return 'CONDITIONS_NOT_MET';
    if (taken >= seats) return waitlistOn ? 'WAITLIST' : 'RIDE_FULL';
    if (autoApproval && !anyway) return 'IN';
    return 'ASKED';
  }

  /// The headline of the state card.
  static String headline(ClubRideState s, {int waitPos = 0, String host = 'The host'}) => switch (s) {
        ClubRideState.open => 'Seats open',
        ClubRideState.full => 'Full · waitlist',
        ClubRideState.waitlist => waitPos > 0 ? 'You are ${_ordinal(waitPos)} on the waitlist' : 'On the waitlist',
        ClubRideState.hold => 'A seat is held for you',
        ClubRideState.asked => 'Asked, waiting for the host',
        ClubRideState.joined => 'You are in',
        ClubRideState.notMet => 'Not yet: a condition is missing',
        ClubRideState.declined => 'Not this time',
        ClubRideState.cancelled => 'This ride is cancelled',
        ClubRideState.over => 'This ride is over',
        ClubRideState.host => 'You are hosting',
      };

  /// Buttons for a state. [askAnyway] = the host allows asking when a condition is missing; [waitlistOn] = the ride
  /// keeps a waitlist; [auto] = join at once.
  static List<ClubRideAction> actions(ClubRideState s, {bool askAnyway = true, bool waitlistOn = true, bool auto = false}) => switch (s) {
        ClubRideState.open => [ClubRideAction('cr_ask', auto ? 'Join this ride' : 'Ask to join')],
        ClubRideState.full => [if (waitlistOn) const ClubRideAction('cr_waitlist', 'Join the waitlist')],
        ClubRideState.waitlist => const [ClubRideAction('cr_leave', 'Leave the waitlist')],
        ClubRideState.hold => const [ClubRideAction('cr_take', 'Take the seat'), ClubRideAction('cr_leave', 'Let it go')],
        ClubRideState.asked => const [ClubRideAction('cr_leave', 'Cancel request')],
        ClubRideState.joined => const [ClubRideAction('cr_chat', 'Open the ride chat'), ClubRideAction('cr_leave', 'Leave the ride', danger: true)],
        ClubRideState.notMet => [if (askAnyway) const ClubRideAction('cr_ask_anyway', 'Ask anyway')],
        ClubRideState.declined => const [ClubRideAction('cr_other', 'See other club rides')],
        ClubRideState.cancelled => const [ClubRideAction('cr_other', 'See other club rides')],
        ClubRideState.over => const [],
        ClubRideState.host => const [ClubRideAction('cr_manage', 'Requests and roster'), ClubRideAction('cr_edit', 'Edit or cancel')],
      };

  /// What the gateway's error codes mean for the rider.
  static String errorText(String? code) => switch (code) {
        'TICKS_NEEDED' => 'Confirm the gear and papers the ride asks for.',
        'CONDITIONS_NOT_MET' => 'You do not meet every condition of this ride yet.',
        'RIDE_FULL' => 'This ride is full.',
        'WAITLIST_FULL' => 'The waitlist is full.',
        'ASKING_FULL' => 'This ride has too many requests waiting. Try again later.',
        'NOT_THIS_TIME' => 'The host did not let you in on this ride.',
        'NO_HOLD' => 'The seat is no longer held for you.',
        'RIDE_CLOSED' => 'This ride is closed.',
        'PUBLIC_NOT_ALLOWED' => 'Public rides are for clubs at level 2 and up, and approved operators.',
        _ => 'Could not do that. Try again.',
      };

  static String _ordinal(int n) {
    if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
    return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
  }

  /// "6 of 20 spots left. 3 riders asking" (TalkBack line of the seat dots).
  static String seatsLabel({required int seats, required int taken, int asking = 0, int waiting = 0}) {
    final left = (seats - taken).clamp(0, seats);
    final head = left > 0 ? '$left of $seats spots left' : 'Full, $waiting ${waiting == 1 ? 'rider' : 'riders'} waiting';
    return asking > 0 ? '$head. $asking ${asking == 1 ? 'rider' : 'riders'} asking' : head;
  }
}

// ------------------------------------------------------------------ host text guard
/// The app-side copy of the gateway's host-text rules (gateway text_guard.hasMoneyAsk + phone / link / handle rules):
/// host-written text is server text the Play policy scan never sees, so the app checks it before sending and drops it
/// when shown. The word list is built from parts so no banned word is a literal here.
class ClubRideText {
  ClubRideText._();

  static final RegExp _upi = RegExp(r'[\p{L}\p{N}._-]{2,}@[a-z][a-z0-9]{1,}', caseSensitive: false, unicode: true);
  static final RegExp _money = RegExp(
    '(^|[^\\p{L}])(advances?|deposits?|prepa(y|id)|pa(y|ys|ying|id)|pay(ment|ments|able)|upi|gpay|googlepay|phonepe|paytm|bhim|neft|imps|rtgs|ifsc|a/c)(?![\\p{L}])',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _moneyPhrase = RegExp(
    r'(google\s+pay|phone\s+pe|bank\s+(account|details|transfer)|account\s+(no|number)|send\s+(money|cash|the\s+amount)|transfer\s+(money|cash|the\s+amount)|money\s+transfer|booking\s+(amount|money)|token\s+(amount|money)|collect(ing)?\s+(money|cash)|cash\s+to\s+(me|us|the\s+host))',
    caseSensitive: false,
  );
  static final RegExp _link = RegExp(r'(https?://|www\.|\.(com|in|net|org|io|me|ly)\b|[^\s@]+@[^\s@]+\.[a-z]{2,})', caseSensitive: false);
  static final RegExp _handle = RegExp(r'(^|\s)@\S');
  // 7 or more digits joined by spaces / dots / dashes (a phone number); plain amounts with commas ("1,20,000") pass.
  static final RegExp _phone = RegExp(r'(?<![\d,])\d(?:[\s.\-()]*\d){6,}(?![\d,])');

  static bool asksForMoney(String s) => _upi.hasMatch(s) || _money.hasMatch(s) || _moneyPhrase.hasMatch(s);

  /// What is wrong with a host's text ('' = fine). Same order as the gateway: links, money, numbers, handles.
  static String problem(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (_link.hasMatch(s)) return 'No links or e-mail addresses.';
    if (asksForMoney(s)) return 'No asking for money: the budget is an estimate only. Nothing is collected in CoRoute.';
    if (_phone.hasMatch(s.replaceAll(RegExp(r'\d{1,2}:\d{2}'), ''))) return 'No phone numbers.';
    if (_handle.hasMatch(s)) return 'No contact handles.';
    return '';
  }

  /// Host text from the server shown on a phone: anything that fails the rules is dropped (never shown).
  static String shown(String? raw) {
    final s = (raw ?? '').trim();
    return problem(s).isEmpty ? s : '';
  }

  /// The gateway's `reason` of a refused text, in the host's words.
  static String reasonText(String? reason) => switch (reason) {
        'MONEY' => 'No asking for money: the budget is an estimate only. Nothing is collected in CoRoute.',
        'NUMBER' => 'No phone numbers.',
        'LINK' => 'No links or e-mail addresses.',
        'CONTACT' => 'No contact handles.',
        'LANGUAGE' => 'Please change the wording.',
        'TOO_LONG' => 'This text is too long.',
        _ => 'Please change this text.',
      };
}

// ------------------------------------------------------------------ host flow
/// The 8 host steps (canvas ClubRide_Host_*).
enum HostStep {
  basics('The basics'),
  where('Where and when'),
  who('Who can come'),
  budget('Budget (estimate)'),
  conditions('Conditions'),
  about('Tell riders about it'),
  safety('Safety plan'),
  review('Review and publish');

  const HostStep(this.title);
  final String title;

  /// TalkBack: "Step 4 of 8, Budget (estimate)".
  String get progressLabel => 'Step ${index + 1} of ${values.length}, $title';
}
