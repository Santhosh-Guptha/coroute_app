// v3.62 community-hosted rides and pillion seats before the ride (owner-approved 6 Dec 2026; canvases
// docs/design/v3.62_redesign/CommunityRide_*.dc.html, Pillion_Seats_*.dc.html, Pillion_Scenarios*.dc.html; decisions
// DECISIONS_community_operator_6dec.md). The gateway's answers (gateway/src/crew_ride_pillions.js,
// crew_ride_hosting.js) as the app reads them, plus the pure rules the screens use. Pure Dart (no Flutter).
//
// Privacy: riders are short names from the gateway; the pickup AREA only until a yes, the exact spot only for the pair
// and the host; no phone numbers or links in any note (ClubRideText.problem); no positions before the ride. Comfort
// choices only change who sees a seat: safety alerts (SOS, crash, check-ins) reach everyone on the ride, always.
// Non-commercial: shared-cost estimates only; fuel share is an Expenses split suggestion after the ride.
import '../club_rides/club_ride_rules.dart';
import '../road_cred/road_cred_levels.dart' show readCount;

String _s(Object? v) => v == null ? '' : '$v';
List<Map> _maps(Object? v) => v is List ? v.whereType<Map>().toList() : const [];

// ------------------------------------------------------------------ community wording
/// Crew or club: the same ride flow with different words (canvas "Community-hosted rides").
enum CommunityKind {
  crew('crew', 'Crew ride', 'CREW RIDE'),
  club('club', 'Club ride', 'CLUB RIDE');

  const CommunityKind(this.id, this.label, this.kicker);
  final String id;
  final String label;
  final String kicker;

  static CommunityKind parse(Object? v) => v == 'crew' ? crew : club;

  /// Audience label in this community's words (crew rides: "Crew only", "Crew + friends of members", "Public").
  String audienceLabel(ClubRideAudience a) => this == club
      ? a.label
      : switch (a) { ClubRideAudience.members => 'Crew only', ClubRideAudience.membersFriends => 'Crew + friends of members', ClubRideAudience.public => 'Public: anyone can ask' };

  /// Short tag on a card ("CREW + FRIENDS").
  String audienceTag(ClubRideAudience a) => this == club ? a.tag : switch (a) { ClubRideAudience.members => 'Crew only', ClubRideAudience.membersFriends => 'Crew + friends', ClubRideAudience.public => 'Public' };

  String audienceHint(ClubRideAudience a, {int members = 0}) => this == club
      ? a.hint
      : switch (a) {
          ClubRideAudience.members => members > 0 ? '$members crew members can see and join' : 'Only members of the crew',
          ClubRideAudience.membersFriends => 'Members, and riders who are friends with a member',
          ClubRideAudience.public => 'Shows in Explore. Area only until you let a rider in. The first public ride is checked first.',
        };
}

/// Who can host a ride in this community (crew setting `ridesHostedBy`).
enum HostedBy {
  managers('managers', 'Admins and co-admins', "Today's rule. Members see rides and join them."),
  membersChecked('members_checked', 'Any member, an admin checks first', "A member's ride shows to the crew once an admin says yes"),
  members('members', 'Any member', 'Rides go up straight away. Good for small friend crews.');

  const HostedBy(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;

  static HostedBy parse(Object? v) => values.firstWhere((h) => h.id == v, orElse: () => managers);
}

/// GET /crews/:crewId/ride-settings.
class CommunityRideSettings {
  const CommunityRideSettings({this.hostedBy = HostedBy.managers, this.pillionSeats = true, this.canHost = false, this.needsCheck = false, this.canPublic = false, this.kind = CommunityKind.crew});
  final HostedBy hostedBy;
  final bool pillionSeats;
  final bool canHost;
  final bool needsCheck;
  final bool canPublic;
  final CommunityKind kind;

  static CommunityRideSettings fromJson(Object? j) {
    if (j is! Map) return const CommunityRideSettings();
    return CommunityRideSettings(
      hostedBy: HostedBy.parse(j['hostedBy']),
      pillionSeats: j['pillionSeats'] != false,
      canHost: j['canHost'] == true,
      needsCheck: j['needsCheck'] == true,
      canPublic: j['canPublic'] == true,
      kind: CommunityKind.parse(j['kind']),
    );
  }
}

/// The crew check of a member's ride (host and admins only).
enum CrewCheck {
  none, pending, changes, ok;

  static CrewCheck parse(Object? v) => switch (v) { 'PENDING' => pending, 'CHANGES' => changes, 'OK' => ok, _ => none };
  bool get waiting => this == pending || this == changes;
}

// ------------------------------------------------------------------ pillion seats
/// "How are you coming?"
enum ComingMode {
  solo('solo', 'On my bike', 'One seat on the ride: you'),
  offer('offer', 'On my bike, pillion seat free', 'A rider without a bike can ask to ride with you. You say yes or no.'),
  ownPillion('own_pillion', 'With my own pillion', 'Someone already rides with you. They need a CoRoute account (18+).'),
  pillion('pillion', 'As a pillion', 'No bike this time. Ask a rider for their free seat.');

  const ComingMode(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;

  bool get withBike => this != pillion;
  static ComingMode? parse(Object? v) => values.where((m) => m.id == v).firstOrNull;
}

/// Who can ask for my seat (women-only comes later, after a privacy-policy line and the owner's OK).
enum SeatWho {
  ride('ride', 'Anyone on this ride', 'Riders who can join this ride'),
  friendsCrews('friends_crews', 'Friends and crew mates', 'Only friends, and members of this crew'),
  riddenWith('ridden_with', 'Riders I have ridden with', 'From your past group rides, and friends');

  const SeatWho(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;
  static SeatWho parse(Object? v) => values.firstWhere((w) => w.id == v, orElse: () => ride);
}

enum PillionGear {
  jacket('jacket', 'Riding jacket'),
  gloves('gloves', 'Gloves'),
  shoes('shoes', 'Closed shoes'),
  rain('rain', 'Rain gear');

  const PillionGear(this.id, this.label);
  final String id;
  final String label;
  static List<PillionGear> listOf(Object? v) => v is List ? values.where((g) => v.contains(g.id)).toList() : const [];
}

/// Limits the gateway uses (club_rides.rideText refuses the rest).
class PillionLimits {
  static const noteMax = 120;
  static const areaMax = 60;
  static const placeMax = 80;
  static const kudosPerDay = 3;
  static const buddyMinLevel = 4; // Road captain
  static const beginnerMaxLevel = 2;
}

/// "6 riders · 2 pillion seats free" and the line under it.
class SeatCounts {
  const SeatCounts({this.on = false, this.riders = 0, this.seatsFree = 0, this.riding = 0, this.looking = 0, this.peopleMax = 0, this.people = 0, this.bikesMax = 0, this.bikesIn = -1});
  final bool on;
  final int riders;
  final int seatsFree;
  final int riding;
  final int looking;
  final int peopleMax;
  final int people;
  /// v3.62: bike seats taken, host not counted; -1 from an older gateway (then [riders] is shown).
  final int bikesIn;
  final int bikesMax;

  static SeatCounts fromJson(Object? j) {
    if (j is! Map) return const SeatCounts();
    return SeatCounts(
      on: j['on'] == true,
      riders: readCount(j['riders']),
      seatsFree: readCount(j['seatsFree']),
      riding: readCount(j['riding']),
      looking: readCount(j['looking']),
      peopleMax: readCount(j['peopleMax']),
      people: readCount(j['people']),
      bikesIn: j['bikesIn'] == null ? -1 : readCount(j['bikesIn']),
      bikesMax: readCount(j['bikesMax']),
    );
  }

  static String _n(int n, String one, String many) => '$n ${n == 1 ? one : many}';

  /// "6 riders · 2 pillion seats free".
  String get line => [_n(riders, 'rider', 'riders'), if (on) '${_n(seatsFree, 'pillion seat', 'pillion seats')} free'].join(' · ');

  /// "2 pillion riding along · 1 rider looking for a seat".
  String get subLine => !on ? '' : ['$riding pillion riding along', '${_n(looking, 'rider', 'riders')} looking for a seat'].join(' · ');

  bool get peopleFull => on && peopleMax > 0 && people >= peopleMax;
  bool get bikesFull => bikesMax > 0 && riders - 1 >= bikesMax; // the host's own bike is in `riders`
}

/// My seat offer (PUT .../seats/mine).
class SeatOffer {
  const SeatOffer({this.spareHelmet = false, this.gear = const [], this.pickupArea = '', this.pickupSpot = '', this.pickupTime = '', this.who = SeatWho.ride, this.note = ''});
  final bool spareHelmet;
  final List<PillionGear> gear;
  final String pickupArea;
  final String pickupSpot;
  final String pickupTime;
  final SeatWho who;
  final String note;

  /// The first problem with the texts ('' = fine): no links, numbers, contact handles or money asks.
  String problem() {
    for (final (text, max, label) in [(pickupArea, PillionLimits.areaMax, 'Pickup area'), (pickupSpot, PillionLimits.placeMax, 'Exact pickup spot'), (pickupTime, 20, 'Pickup time'), (note, PillionLimits.noteMax, 'Note')]) {
      if (text.runes.length > max) return '$label: up to $max characters.';
      final p = ClubRideText.problem(text);
      if (p.isNotEmpty) return '$label: $p';
    }
    return '';
  }

  Map<String, Object?> toJson() => {
        'helmet': spareHelmet ? 'spare' : 'own',
        'gear': gear.map((g) => g.id).toList(),
        'pickupArea': pickupArea.trim(),
        if (pickupSpot.trim().isNotEmpty) 'pickupPoint': {'name': pickupSpot.trim()},
        if (pickupTime.trim().isNotEmpty) 'pickupTime': pickupTime.trim(),
        'who': who.id,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      };

  static SeatOffer? fromJson(Object? j) {
    if (j is! Map) return null;
    final pp = j['pickupPoint'] is Map ? j['pickupPoint'] as Map : const {};
    return SeatOffer(
      spareHelmet: j['helmet'] == 'spare',
      gear: PillionGear.listOf(j['gear']),
      pickupArea: ClubRideText.shown(_s(j['pickupArea'])),
      pickupSpot: ClubRideText.shown(_s(pp['name'])),
      pickupTime: ClubRideText.shown(_s(j['pickupTime'])),
      who: SeatWho.parse(j['who']),
      note: ClubRideText.shown(_s(j['note'])),
    );
  }
}

/// A rider card on the seat list (a free seat, someone looking, a ride buddy). Counts only, never contacts.
class SeatPerson {
  const SeatPerson({required this.userId, required this.name, this.avatarUrl, this.level, this.levelName, this.bikeType = '', this.bike = '', this.km, this.ridesTogether = 0, this.mutualFriends = 0, this.friend = false, this.spareHelmet = false, this.gear = const [], this.pickupArea = '', this.note = '', this.myAsk, this.pairId});
  final String userId;
  final String name;
  final String? avatarUrl;
  final int? level;
  final String? levelName;
  final String bikeType;
  final String bike;
  final int? km;
  final int ridesTogether;
  final int mutualFriends;
  final bool friend;
  final bool spareHelmet;
  final List<PillionGear> gear;
  final String pickupArea;
  final String note;
  final String? myAsk;
  final String? pairId;

  static SeatPerson? fromJson(Object? j) {
    if (j is! Map || _s(j['userId']).isEmpty || _s(j['name']).isEmpty) return null;
    return SeatPerson(
      userId: _s(j['userId']),
      name: _s(j['name']),
      avatarUrl: _s(j['avatarUrl']).isEmpty ? null : _s(j['avatarUrl']),
      level: j['level'] == null ? null : readCount(j['level']),
      levelName: j['levelName'] == null ? null : _s(j['levelName']),
      bikeType: _s(j['bikeType']),
      bike: _s(j['bike']),
      km: j['km'] == null ? null : readCount(j['km']),
      ridesTogether: readCount(j['ridesTogether']),
      mutualFriends: readCount(j['mutualFriends']),
      friend: j['friend'] == true,
      spareHelmet: j['helmet'] == 'spare',
      gear: PillionGear.listOf(j['gear']),
      pickupArea: ClubRideText.shown(_s(j['pickupArea'])),
      note: ClubRideText.shown(_s(j['note'])),
      myAsk: j['myAsk'] == null ? null : _s(j['myAsk']),
      pairId: j['pairId'] == null ? null : _s(j['pairId']),
    );
  }

  static String _thousands(int n) {
    final s = '$n';
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  String get bikeLine => [if (bike.isNotEmpty) bike, if (bikeType.isNotEmpty) '${bikeType[0].toUpperCase()}${bikeType.substring(1)}'].join(' · ');
  String get kmLine => km == null ? '' : '${_thousands(km!)} verified km';

  /// "4 rides together · 2 mutual friends".
  String get knownLine => [
        if (friend) 'Friend',
        if (ridesTogether > 0) '$ridesTogether ${ridesTogether == 1 ? 'ride' : 'rides'} together',
        if (mutualFriends > 0) '$mutualFriends mutual ${mutualFriends == 1 ? 'friend' : 'friends'}',
      ].join(' · ');

  String get helmetLine => spareHelmet ? 'Spare full-face helmet' : 'Bring your own helmet';

  /// TalkBack: one label for the whole seat card.
  String semantics({String action = 'Ask for this seat'}) => [
        name,
        ?levelName,
        if (bikeLine.isNotEmpty) bikeLine,
        if (kmLine.isNotEmpty) kmLine,
        if (knownLine.isNotEmpty) knownLine,
        if (pickupArea.isNotEmpty) 'Pickup on the way: $pickupArea',
        helmetLine,
        action,
      ].join('. ');
}

/// A rider + pillion pair.
class SeatPair {
  const SeatPair({required this.pairId, required this.status, this.fromPillion = true, this.riderId = '', this.riderName = '', this.pillionId = '', this.pillionName = '', this.spareHelmet = false, this.note = '', this.pickupSpot = '', this.pickupTime = '', this.pickupArea = '', this.ticks = const {}, this.lateLine});
  final String pairId;
  final String status; // ASKED | YES | NO | CANCELLED | REMOVED | NO_SHOW
  final bool fromPillion;
  final String riderId;
  final String riderName;
  final String pillionId;
  final String pillionName;
  final bool spareHelmet;
  final String note;
  final String pickupSpot;
  final String pickupTime;
  final String pickupArea;
  final Map<String, bool> ticks;
  final String? lateLine;

  bool get open => status == 'ASKED' || status == 'YES';
  bool get yes => status == 'YES';

  /// Who decides an ASKED pair: the bike's rider for a request, the pillion for an offer.
  String get deciderId => fromPillion ? riderId : pillionId;

  static SeatPair? fromJson(Object? j) {
    if (j is! Map || !RegExp(r'^pp_[a-f0-9]{16}$').hasMatch(_s(j['pairId']))) return null;
    final r = j['rider'] is Map ? j['rider'] as Map : const {};
    final p = j['pillion'] is Map ? j['pillion'] as Map : const {};
    final pp = j['pickupPoint'] is Map ? j['pickupPoint'] as Map : const {};
    final t = j['ticks'] is Map ? j['ticks'] as Map : const {};
    final late = j['late'] is Map ? _s((j['late'] as Map)['line']) : '';
    return SeatPair(
      pairId: _s(j['pairId']),
      status: _s(j['status']),
      fromPillion: j['from'] != 'rider_offer',
      riderId: _s(r['userId']),
      riderName: _s(r['name']),
      pillionId: _s(p['userId']),
      pillionName: _s(p['name']),
      spareHelmet: j['helmet'] == 'spare',
      note: ClubRideText.shown(_s(j['note'])),
      pickupSpot: ClubRideText.shown(_s(pp['name'])),
      pickupTime: ClubRideText.shown(_s(j['pickupTime'])),
      pickupArea: ClubRideText.shown(_s(j['pickupArea'])),
      ticks: {for (final k in ['adult', 'medical', 'contact', 'gear']) k: t[k] == true},
      lateLine: late.isEmpty ? null : late,
    );
  }

  /// The badges on a request card ("18+", "Medical ID", "Emergency contact", "Gear ticked").
  List<String> get tickBadges => [
        if (ticks['adult'] == true) '18+',
        if (ticks['medical'] == true) 'Medical ID',
        if (ticks['contact'] == true) 'Emergency contact',
        if (ticks['gear'] == true) 'Gear ticked',
        if (spareHelmet) 'Uses your spare helmet',
      ];
}

/// GET .../seats for me.
class SeatsView {
  const SeatsView({this.meId = '', this.rideDay = false, this.afterStart = false, this.on = false, this.counts = const SeatCounts(), this.mode, this.inRide = false, this.isHost = false, this.adult = false, this.offer, this.lookingOn = false, this.lookingArea = '', this.pairs = const [], this.free = const [], this.looking = const [], this.buddies = const [], this.kudosTags = const {}, this.buddyAsks = const []});
  /// My own user id (the gateway sends it, so the screens need no auth service).
  final String meId;

  /// Ride day (late lines, check-in, did not come) and after the start (thanks), as the gateway allows them.
  final bool rideDay;
  final bool afterStart;
  final bool on;
  final SeatCounts counts;
  final ComingMode? mode;
  final bool inRide;
  final bool isHost;
  final bool adult;
  final SeatOffer? offer;
  final bool lookingOn;
  final String lookingArea;
  final List<SeatPair> pairs;
  final List<SeatPerson> free;
  final List<SeatPerson> looking;
  final List<SeatPerson> buddies;
  final Map<String, String> kudosTags;

  /// New riders who asked ME to ride near them (I answer yes / no).
  final List<SeatPerson> buddyAsks;

  static SeatsView fromJson(Object? j) {
    if (j is! Map) return const SeatsView();
    final me = j['me'] is Map ? j['me'] as Map : const {};
    final lk = me['looking'] is Map ? me['looking'] as Map : null;
    return SeatsView(
      meId: _s(me['userId']),
      rideDay: me['rideDay'] == true,
      afterStart: me['afterStart'] == true,
      on: j['pillionSeats'] == true,
      counts: SeatCounts.fromJson(j['counts']),
      mode: ComingMode.parse(me['mode']),
      inRide: me['inRide'] == true,
      isHost: me['isHost'] == true,
      adult: me['adult'] == true,
      offer: SeatOffer.fromJson(me['offer']),
      lookingOn: lk != null && lk['on'] == true,
      lookingArea: lk == null ? '' : ClubRideText.shown(_s(lk['area'])),
      pairs: _maps(me['pairs']).map(SeatPair.fromJson).whereType<SeatPair>().toList(),
      free: _maps(j['free']).map(SeatPerson.fromJson).whereType<SeatPerson>().toList(),
      looking: _maps(j['looking']).map(SeatPerson.fromJson).whereType<SeatPerson>().toList(),
      buddies: _maps(j['buddies']).map(SeatPerson.fromJson).whereType<SeatPerson>().toList(),
      kudosTags: {for (final t in _maps(j['kudosTags'])) _s(t['id']): _s(t['text'])},
      buddyAsks: _maps(me['buddyAsks']).map(SeatPerson.fromJson).whereType<SeatPerson>().toList(),
    );
  }

  /// My seated / asked pair as a pillion.
  SeatPair? myPillionPair(String me) => pairs.where((p) => p.open && p.pillionId == me).firstOrNull;

  /// Requests / offers waiting for MY answer.
  List<SeatPair> waitingForMe(String me) => pairs.where((p) => p.status == 'ASKED' && p.deciderId == me).toList();

  /// The pillion on my bike (YES).
  SeatPair? myBikePair(String me) => pairs.where((p) => p.yes && p.riderId == me).firstOrNull;

  bool get offersSeat => mode == ComingMode.offer || mode == ComingMode.ownPillion;
}

/// GET .../pillions (host).
class HostPillions {
  const HostPillions({this.counts = const SeatCounts(), this.pairs = const [], this.freeSeats = const [], this.looking = const [], this.noSeat = const [], this.buddies = const [], this.here = const {}, this.people = 0, this.checkinOpen = false});
  final SeatCounts counts;
  final List<SeatPair> pairs;
  final List<(String, String)> freeSeats; // (userId, name)
  final List<(String, String, String)> looking; // (userId, name, area)
  final List<(String, String)> noSeat;
  final List<(String, String, String)> buddies; // (status, beginner, buddy)
  final Set<String> here;
  final int people;

  /// Check-in opens on ride day.
  final bool checkinOpen;

  static (String, String)? _card(Object? j) => j is Map && _s(j['userId']).isNotEmpty ? (_s(j['userId']), _s(j['name'])) : null;

  static HostPillions fromJson(Object? j) {
    if (j is! Map) return const HostPillions();
    final ch = j['checkin'] is Map ? j['checkin'] as Map : const {};
    return HostPillions(
      counts: SeatCounts.fromJson(j['counts']),
      pairs: _maps(j['pairs']).map(SeatPair.fromJson).whereType<SeatPair>().toList(),
      freeSeats: _maps(j['freeSeats']).map(_card).whereType<(String, String)>().toList(),
      looking: _maps(j['looking']).where((m) => _s(m['userId']).isNotEmpty).map((m) => (_s(m['userId']), _s(m['name']), ClubRideText.shown(_s(m['pickupArea'])))).toList(),
      noSeat: _maps(j['pillionsNoSeat']).map(_card).whereType<(String, String)>().toList(),
      buddies: _maps(j['buddies']).map((m) => (_s(m['status']), _s((m['beginner'] as Map?)?['name']), _s((m['buddy'] as Map?)?['name']))).toList(),
      here: ch['here'] is List ? (ch['here'] as List).map(_s).toSet() : const {},
      people: readCount(ch['people']),
      checkinOpen: ch['open'] == true,
    );
  }

  /// "10 of 11 people here".
  String get checkinLine => '${here.length} of $people ${people == 1 ? 'person' : 'people'} here';

  /// A bike is "here" only when both its rider and its pillion ticked.
  bool pairHere(SeatPair p) => here.contains(p.riderId) && here.contains(p.pillionId);
}

/// Safety ticks before asking for a seat. Only 18+ is required (owner: a missing Medical ID never blocks the ride).
class PillionAskChecks {
  const PillionAskChecks({this.adult = false, this.medical = false, this.contact = false, this.gear = false});
  final bool adult;
  final bool medical;
  final bool contact;
  final bool gear;

  bool get canSend => adult;
  List<String> get reminders => [
        if (!medical) 'Fill in your Medical ID: it shows on the lock screen if something happens.',
        if (!contact) 'Set an emergency contact: your own SOS goes from your phone.',
      ];
  Map<String, bool> toJson() => {'adult': adult, 'medical': medical, 'contact': contact, 'gear': gear};
}

/// Quick lines a pillion can send on ride day (no free text).
enum LateLine {
  late5('late5', '5 min late'),
  late10('late10', '10 min late'),
  cant('cant', "Can't come");

  const LateLine(this.id, this.label);
  final String id;
  final String label;
}

/// Fuel share after the ride: a suggestion for the Expenses split, never a bill (no price words).
class FuelSplitSuggestion {
  const FuelSplitSuggestion(this.total, this.riderShare, this.pillionShare);
  final int total;
  final int riderShare;
  final int pillionShare;

  /// Equal halves of what the bike's rider spent on fuel; the rider keeps any odd unit.
  static FuelSplitSuggestion equal(int total) {
    final t = total < 0 ? 0 : total;
    final p = t ~/ 2;
    return FuelSplitSuggestion(t, t - p, p);
  }

  static const note = 'A suggestion, not a bill. Riders often share fuel with their pillion. Add it only if you both agree.';
  static const footer = 'Estimates and records only. CoRoute never collects or moves money. Settle between yourselves.';
}

class PillionRules {
  /// Kudos I may still send today (max 3 a day).
  static int kudosLeft(Iterable<DateTime> sent, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final n = sent.where((x) => t.difference(x) < const Duration(hours: 24)).length;
    return (PillionLimits.kudosPerDay - n).clamp(0, PillionLimits.kudosPerDay);
  }

  /// A ride buddy: Road captain and up who opted in; shown to riders at level 2 or below.
  static bool canBeBuddy(int? level, bool optIn) => optIn && (level ?? 0) >= PillionLimits.buddyMinLevel;
  static bool isBeginner(int? level) => (level ?? 1) <= PillionLimits.beginnerMaxLevel;

  /// Free seats sorted: friends and riders you know first, then the nearest pickup (as the gateway does).
  static List<SeatPerson> sorted(List<SeatPerson> list) => [...list]..sort((a, b) {
      final f = (b.friend ? 1 : 0) - (a.friend ? 1 : 0);
      if (f != 0) return f;
      final r = b.ridesTogether - a.ridesTogether;
      return r != 0 ? r : b.mutualFriends - a.mutualFriends;
    });

  /// Words for a gateway error code.
  static String errorText(String? code) => switch (code) {
        'ADULT_NEEDED' => 'Pillions and riders who take one must be 18 or older.',
        'ASK_OPEN' => 'You already have a seat request open on this ride. Cancel it first.',
        'SEAT_TAKEN' => 'This seat is not free any more.',
        'HAS_SEAT' => 'This pillion already has a seat.',
        'HAS_BIKE_SEAT' => 'You are on this ride with your bike. Leave it first to ride pillion.',
        'NO_BIKE_SEAT' => 'Ask to join with your bike first.',
        'PEOPLE_FULL' => 'This ride is full for people.',
        'PILLIONS_OFF' => 'This ride has no pillion seats.',
        'NOT_LOOKING' => 'This rider is not looking for a seat.',
        'RIDE_CLOSED' => 'This ride is closed.',
        'NOT_RIDE_DAY' => 'Only on ride day.',
        'KUDOS_LIMIT' => 'Up to 3 thank-yous a day.',
        'RATE_LIMITED' => 'Too many tries. Wait a little.',
        'PUBLIC_ADMINS_ONLY' => 'Only the crew admins can make a ride public.',
        'NO_CHECK' => 'No ride is waiting for a check.',
        _ => 'Something went wrong. Try again.',
      };
}
