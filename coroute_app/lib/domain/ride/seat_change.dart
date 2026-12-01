import '../../data/models/rider_model.dart';
import 'pillion_seat.dart';

/// Unified ask-then-approve seat and bike changes during a group ride (Item 6).
/// Replaces instant pillion seating when `seatChangeApproval` is on while keeping
/// every rule pure and unit-tested.
enum SeatChangeKind {
  swapBikes('SWAP_BIKES'),
  changePlaces('CHANGE_PLACES'),
  sitPillion('SIT_PILLION'),
  handOverBike('HAND_OVER_BIKE'),
  becomePillion('BECOME_PILLION');

  const SeatChangeKind(this.wire);
  final String wire;

  static SeatChangeKind? fromWire(Object? v) {
    final s = v?.toString().trim().toUpperCase();
    for (final k in SeatChangeKind.values) {
      if (k.wire == s) return k;
    }
    return null;
  }
}

enum SeatAskRole {
  swapBikes('SWAP_BIKES'),
  changePlaces('CHANGE_PLACES'),
  hostPillion('HOST_PILLION'),
  takeBike('TAKE_BIKE');

  const SeatAskRole(this.wire);
  final String wire;

  static SeatAskRole fromWire(Object? v, SeatChangeKind kind) {
    final s = v?.toString().trim().toUpperCase();
    for (final r in SeatAskRole.values) {
      if (r.wire == s) return r;
    }
    return switch (kind) {
      SeatChangeKind.swapBikes => SeatAskRole.swapBikes,
      SeatChangeKind.changePlaces => SeatAskRole.changePlaces,
      SeatChangeKind.sitPillion || SeatChangeKind.becomePillion => SeatAskRole.hostPillion,
      SeatChangeKind.handOverBike => SeatAskRole.takeBike,
    };
  }
}

/// Pure rules table: who can ask whom for each seat or bike change.
class SeatChangeRules {
  SeatChangeRules._();

  /// True while [r] is riding an active bike of their own or swapped/handed over
  /// (not sitting pillion, not pillion-only, and bike not parked).
  static bool hasActiveBike(RiderModel r) =>
      !r.isCoRiding &&
      r.vehicleNo.trim().toUpperCase() != 'PILLION' &&
      !r.bikeParked;

  /// True when [r] is riding someone else's bike in this ride.
  static bool isRidingBorrowedBike(RiderModel r) =>
      hasActiveBike(r) &&
      r.bikeOwnerId.trim().isNotEmpty &&
      r.bikeOwnerId.trim() != r.userId;

  /// True when [r] left their own bike parked during this ride.
  static bool hasParkedBike(RiderModel r) => r.bikeParked;

  /// #1 Swap bikes: both riders currently ride active bikes.
  static bool canSwapBikes(RiderModel me, RiderModel other) =>
      me.userId != other.userId && hasActiveBike(me) && hasActiveBike(other);

  /// #2 Rider and pillion change places on the same bike.
  static bool canChangePlaces(RiderModel me, RiderModel other) =>
      me.userId != other.userId &&
      ((me.isCoRiding && me.ridingWithUserId == other.userId) ||
          (other.isCoRiding && other.ridingWithUserId == me.userId));

  /// #3 Sit pillion on [other]'s bike: [me] has no active bike and carries no pillion;
  /// [other] has an active bike and no pillion yet.
  static bool canSitPillion(
    RiderModel me,
    RiderModel other,
    Map<String, RiderModel> riders,
  ) {
    if (me.userId == other.userId) return false;
    if (hasActiveBike(me)) return false;
    if (PillionSeat.pillionOn(riders, me.userId) != null) return false;
    if (!hasActiveBike(other)) return false;
    if (me.isCoRiding && me.ridingWithUserId == other.userId) return false;
    final otherPillion = PillionSeat.pillionOn(riders, other.userId);
    return otherPillion == null || otherPillion.userId == me.userId;
  }

  /// #4 Hand over my bike to [other]: [me] has an active bike, [other] has no active bike,
  /// and if [me] already carries a pillion it must be [other].
  static bool canHandOverBike(
    RiderModel me,
    RiderModel other,
    Map<String, RiderModel> riders,
  ) {
    if (me.userId == other.userId) return false;
    if (!hasActiveBike(me) || hasActiveBike(other)) return false;
    final myPillion = PillionSeat.pillionOn(riders, me.userId);
    return myPillion == null || myPillion.userId == other.userId;
  }

  /// #5 Rider becomes a pillion on [other]'s bike (with hand-over or park).
  static bool canBecomePillion(
    RiderModel me,
    RiderModel other,
    Map<String, RiderModel> riders,
  ) {
    if (me.userId == other.userId) return false;
    if (!hasActiveBike(me) || !hasActiveBike(other)) return false;
    final otherPillion = PillionSeat.pillionOn(riders, other.userId);
    return otherPillion == null;
  }

  /// True when [me] may choose "Leave my bike here" (park) when becoming pillion.
  static bool canParkOwnBike(RiderModel me, Map<String, RiderModel> riders) =>
      hasActiveBike(me) && PillionSeat.pillionOn(riders, me.userId) == null;

  /// Riders in [riders] who can take over [me]'s bike when [me] becomes pillion behind [targetBikeRider].
  static List<RiderModel> handoverCandidates(
    RiderModel me,
    RiderModel targetBikeRider,
    Map<String, RiderModel> riders,
  ) {
    final myPillion = PillionSeat.pillionOn(riders, me.userId);
    if (myPillion != null) {
      if (myPillion.userId == targetBikeRider.userId) return const [];
      return [myPillion];
    }
    final list = <RiderModel>[
      for (final r in riders.values)
        if (r.userId != me.userId &&
            r.userId != targetBikeRider.userId &&
            !hasActiveBike(r))
          r,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }
}

/// Incoming approval ask (`SEAT_CHANGE_ASK`).
class SeatChangeAsk {
  const SeatChangeAsk({
    required this.requestId,
    required this.kind,
    required this.fromUserId,
    required this.fromName,
    required this.targetUserId,
    this.targetName = '',
    this.handoverToUserId = '',
    this.handoverToName = '',
    this.park = false,
    required this.roleForYou,
    this.approvalsRequired = 1,
    required this.expiresAtMs,
  });

  final String requestId;
  final SeatChangeKind kind;
  final String fromUserId;
  final String fromName;
  final String targetUserId;
  final String targetName;
  final String handoverToUserId;
  final String handoverToName;
  final bool park;
  final SeatAskRole roleForYou;
  final int approvalsRequired;
  final int expiresAtMs;

  static const Duration ttl = Duration(minutes: 2);
  static const Duration showFor = Duration(seconds: 118);

  static SeatChangeAsk? fromWire(Map<String, dynamic> e) {
    final id = e['requestId']?.toString() ?? '';
    final from = e['fromUserId']?.toString() ?? '';
    final kind = SeatChangeKind.fromWire(e['kind']);
    if (id.isEmpty || from.isEmpty || kind == null) return null;
    final exp = e['expiresAt'] is num ? (e['expiresAt'] as num).toInt() : 0;
    return SeatChangeAsk(
      requestId: id,
      kind: kind,
      fromUserId: from,
      fromName: e['fromName']?.toString() ?? '',
      targetUserId: e['targetUserId']?.toString() ?? '',
      targetName: e['targetName']?.toString() ?? '',
      handoverToUserId: e['handoverToUserId']?.toString() ?? '',
      handoverToName: e['handoverToName']?.toString() ?? '',
      park: e['park'] == true,
      roleForYou: SeatAskRole.fromWire(e['roleForYou'], kind),
      approvalsRequired:
          e['approvalsRequired'] is num ? (e['approvalsRequired'] as num).toInt() : 1,
      expiresAtMs: exp,
    );
  }

  String get _who {
    final trimmed = fromName.trim();
    if (trimmed.isEmpty) return 'Rider';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  /// Compact prompt line per design rules: `"Ravi asks: swap bikes"`.
  String get title => switch (roleForYou) {
        SeatAskRole.swapBikes => '$_who asks: swap bikes',
        SeatAskRole.changePlaces => '$_who asks: change places',
        SeatAskRole.hostPillion =>
          kind == SeatChangeKind.becomePillion
              ? '$_who asks: ride pillion'
              : '$_who asks: sit pillion',
        SeatAskRole.takeBike => '$_who asks: take their bike',
      };

  String get message => switch (roleForYou) {
        SeatAskRole.swapBikes =>
          'You ride each other\'s bike for this ride. Stop safely first.',
        SeatAskRole.changePlaces =>
          'Swap rider and pillion on this bike. Stop safely first.',
        SeatAskRole.hostPillion =>
          approvalsRequired > 1
              ? '$_who will sit pillion with you after handing over their bike.'
              : (park
                  ? '$_who will park their bike and sit pillion with you.'
                  : '$_who would sit pillion on your bike.'),
        SeatAskRole.takeBike =>
          approvalsRequired > 1
              ? 'Take over $_who\'s bike while they ride pillion with ${handoverToUserId.isEmpty ? 'the group' : (targetName.trim().isEmpty ? 'another rider' : targetName.trim().split(RegExp(r'\\s+')).first)}.'
              : 'You take over $_who\'s bike for this ride.',
      };

  String get speech => '$title. Stop when safe to accept or decline.';
}

/// Short 1-line status/result notice for seat changes (`SEAT_CHANGED`, `SEAT_CHANGE_RESULT`).
class SeatChangeNotice {
  const SeatChangeNotice({
    required this.title,
    this.message = '',
    this.speech,
    this.mine = false,
  });

  final String title;
  final String message;
  final String? speech;
  final bool mine;

  /// Shown as a 1-line result notice for 4 s per prompt §5.
  static const Duration displayDuration = Duration(seconds: 4);

  static SeatChangeNotice? changed(
    Map<String, dynamic> e, {
    required String? myUserId,
    required bool isLead,
  }) {
    final kind = SeatChangeKind.fromWire(e['kind']);
    if (kind == null) return null;
    final fromId = e['fromUserId']?.toString() ?? '';
    final targetId = e['targetUserId']?.toString() ?? '';
    final handoverId = e['handoverToUserId']?.toString() ?? '';
    final mine =
        myUserId != null &&
        myUserId.isNotEmpty &&
        (fromId == myUserId || targetId == myUserId || handoverId == myUserId);
    final leadLine = e['leadInfoLine']?.toString().trim() ?? '';
    final fallback = _fallbackLine(e, kind);
    final line = (leadLine.isNotEmpty && (isLead || !mine))
        ? leadLine
        : (mine ? _myLine(e, kind, myUserId) : (leadLine.isNotEmpty ? leadLine : fallback));
    if (line.isEmpty) return null;
    return SeatChangeNotice(
      title: line,
      speech: mine ? line : null,
      mine: mine,
    );
  }

  static String _first(Object? raw, [String fb = 'Rider']) {
    final s = (raw?.toString() ?? '').trim();
    if (s.isEmpty) return fb;
    return s.split(RegExp(r'\s+')).first;
  }

  static String _myLine(Map<String, dynamic> e, SeatChangeKind kind, String myId) {
    final fromId = e['fromUserId']?.toString() ?? '';
    final targetId = e['targetUserId']?.toString() ?? '';
    final from = _first(e['fromName']);
    final target = _first(e['targetName']);
    final handover = _first(e['handoverToName']);
    return switch (kind) {
      SeatChangeKind.swapBikes =>
        'You now ride ${fromId == myId ? target : from}\'s bike',
      SeatChangeKind.changePlaces =>
        'Places changed with ${fromId == myId ? target : from}',
      SeatChangeKind.sitPillion =>
        fromId == myId
            ? 'You now ride pillion with $target'
            : '$from now rides pillion with you',
      SeatChangeKind.handOverBike =>
        targetId == myId
            ? 'You now ride $from\'s bike'
            : '$target now rides your bike',
      SeatChangeKind.becomePillion =>
        fromId == myId
            ? 'You now ride pillion with $target'
            : (targetId == myId
                ? '$from now rides pillion with you'
                : 'You now ride $from\'s bike ($handover handed off)'),
    };
  }

  static String _fallbackLine(Map<String, dynamic> e, SeatChangeKind kind) {
    final from = _first(e['fromName']);
    final target = _first(e['targetName']);
    return switch (kind) {
      SeatChangeKind.swapBikes => '$from and $target swapped bikes',
      SeatChangeKind.changePlaces => '$from and $target changed places',
      SeatChangeKind.sitPillion => '$from rides pillion with $target',
      SeatChangeKind.handOverBike => '$target now rides $from\'s bike',
      SeatChangeKind.becomePillion => '$from now rides pillion with $target',
    };
  }

  static SeatChangeNotice asked({
    required String targetFirstName,
    required SeatChangeKind kind,
    String? handoverFirstName,
    bool park = false,
  }) {
    final who = targetFirstName.trim().isEmpty ? 'rider' : targetFirstName.trim();
    final line = switch (kind) {
      SeatChangeKind.swapBikes => 'Asked $who to swap bikes',
      SeatChangeKind.changePlaces => 'Asked $who to change places',
      SeatChangeKind.sitPillion => 'Asked $who to sit pillion',
      SeatChangeKind.handOverBike => 'Asked $who to take your bike',
      SeatChangeKind.becomePillion =>
        park
            ? 'Asked $who to ride pillion'
            : 'Asked $who and ${handoverFirstName ?? 'rider'}',
    };
    return SeatChangeNotice(title: line, message: 'Waiting for approval.');
  }

  static SeatChangeNotice progress({
    required String approvedByFirstName,
    required int approvedCount,
    required int requiredCount,
  }) =>
      SeatChangeNotice(
        title: '$approvedByFirstName accepted ($approvedCount of $requiredCount)',
        message: 'Waiting for the other rider.',
      );

  static SeatChangeNotice declined({
    required String byFirstName,
    required SeatChangeKind? kind,
    required bool expired,
  }) {
    final who = byFirstName.trim().isEmpty ? 'Rider' : byFirstName.trim();
    return SeatChangeNotice(
      title: expired ? 'Request timed out' : '$who declined the request',
    );
  }

  static SeatChangeNotice? refused(String? reason, String? message) {
    const reasons = {
      'SOS_ACTIVE',
      'SEAT_CHANGE_PENDING',
      'SEAT_CHANGE_EXPIRED',
      'SEAT_CHANGE_RATE',
      'NEED_BIKE_DISPOSAL',
      'TARGET_HAS_BIKE',
      'HAS_OWN_BIKE',
      'NOT_RIDING_BIKE',
      'BAD_SEAT_CHANGE',
      'NOT_SEAT_TARGET',
      'ALREADY_SEATED',
      'SWAP_PENDING',
      'SWAP_EXPIRED',
      'SWAP_RATE',
      'NOT_PAIRED',
      'PILLION_RIDER',
      'BAD_SWAP',
      'NOT_SWAP_TARGET',
    };
    if (reason == null || !reasons.contains(reason)) return null;
    return SeatChangeNotice(
      title: 'Seat change unavailable',
      message: (message ?? '').trim(),
    );
  }
}
