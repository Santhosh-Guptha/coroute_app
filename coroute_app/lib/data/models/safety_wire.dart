// Wire names for the 3.14 rider safety messages (shared by the app and the gateway).

/// SOS alert types the app raises.
class SosTypes {
  SosTypes._();
  static const String emergency = 'EMERGENCY', crashOrEmergency = 'CRASH_OR_EMERGENCY', crash = 'CRASH';

  /// "Rider down here" reported by another rider (3.15).
  static const String riderDown = 'RIDER_DOWN';
}

/// Timeline entry types added in 3.14.
class SafetyEventTypes {
  SafetyEventTypes._();
  static const String possibleIncident = 'POSSIBLE_INCIDENT', noReply = 'NO_REPLY', sosResponse = 'SOS_RESPONSE', checkIn = 'CHECK_IN';

  /// 3.16: a rider's updates stopped (interval), low battery (interval), behind the
  /// sweeper (interval), sweeper assigned or removed (instant), post-crash follow-up (instant).
  static const String staleUpdate = 'STALE_UPDATE', lowBattery = 'LOW_BATTERY', behindSweeper = 'BEHIND_SWEEPER', roleChanged = 'ROLE_CHANGED', followUp = 'FOLLOW_UP';
}

/// Rider roles in a convoy (3.16: the lead assigns one SWEEPER with ROLE_SET).
class RiderRoles {
  RiderRoles._();
  static const String lead = 'LEAD', sweeper = 'SWEEPER', pack = 'PACK';
}

/// Why a CHECK_IN is sent: post-crash follow-up or prolonged riding fatigue escalation.
enum CheckInContext {
  followUp,
  fatigue,

  /// 3.55 missing-rider check: stopped while the group rode on, and no answer.
  missingRider;

  /// Wire name: FOLLOW_UP, FATIGUE, MISSING_RIDER.
  String get wire => switch (this) {
        CheckInContext.followUp => 'FOLLOW_UP',
        CheckInContext.fatigue => 'FATIGUE',
        CheckInContext.missingRider => 'MISSING_RIDER',
      };

  static CheckInContext? fromWire(String? s) => switch (s?.toUpperCase()) {
        'FOLLOW_UP' => CheckInContext.followUp,
        'FATIGUE' => CheckInContext.fatigue,
        'MISSING_RIDER' => CheckInContext.missingRider,
        _ => null,
      };
}

/// A rider's answer to someone else's SOS.
enum SosResponseKind {
  going,
  withThem,
  cancel;

  /// Wire name: GOING, WITH_THEM, CANCEL.
  String get wire => switch (this) {
        SosResponseKind.going => 'GOING',
        SosResponseKind.withThem => 'WITH_THEM',
        SosResponseKind.cancel => 'CANCEL',
      };

  static SosResponseKind? fromWire(String? s) => switch (s?.toUpperCase()) {
        'GOING' => SosResponseKind.going,
        'WITH_THEM' => SosResponseKind.withThem,
        'CANCEL' => SosResponseKind.cancel,
        _ => null,
      };
}

/// Answer to the solo "Are you OK?" check.
enum CheckInResult {
  ok,
  noReply;

  /// Wire name: OK, NO_REPLY.
  String get wire => switch (this) {
        CheckInResult.ok => 'OK',
        CheckInResult.noReply => 'NO_REPLY',
      };

  static CheckInResult? fromWire(String? s) => switch (s?.toUpperCase()) {
        'OK' => CheckInResult.ok,
        'NO_REPLY' => CheckInResult.noReply,
        _ => null,
      };
}

/// Why a rider is or is not live, as the server knows it.
enum RiderPresence {
  unknown,
  online,
  noSignal,
  appClosed;

  /// Wire name: '' (unknown, old gateway), ONLINE, NO_SIGNAL, APP_CLOSED.
  String get wire => switch (this) {
        RiderPresence.unknown => '',
        RiderPresence.online => 'ONLINE',
        RiderPresence.noSignal => 'NO_SIGNAL',
        RiderPresence.appClosed => 'APP_CLOSED',
      };

  static RiderPresence fromWire(String? s) => switch (s?.toUpperCase()) {
        'ONLINE' => RiderPresence.online,
        'NO_SIGNAL' => RiderPresence.noSignal,
        'APP_CLOSED' => RiderPresence.appClosed,
        _ => RiderPresence.unknown,
      };
}

/// One rider who answered an SOS ("I'm going" / "I'm with them").
class SosResponder {
  final String userId;
  final String name;
  final SosResponseKind kind;
  final int at;

  const SosResponder({required this.userId, required this.name, required this.kind, required this.at});

  factory SosResponder.fromJson(Map<String, dynamic> j) => SosResponder(
        userId: j['userId']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        kind: SosResponseKind.fromWire(j['kind']?.toString()) ?? SosResponseKind.going,
        at: (j['at'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'userId': userId, 'name': name, 'kind': kind.wire, 'at': at};

  /// Responders from the wire (an array) or the database form (a map by userId).
  /// Entries without a user, or with CANCEL, are left out.
  static List<SosResponder> listFrom(Object? raw) {
    final Iterable<Object?> items = raw is List ? raw : (raw is Map ? raw.values : const <Object?>[]);
    final out = <SosResponder>[];
    for (final it in items) {
      if (it is! Map) continue;
      final r = SosResponder.fromJson(Map<String, dynamic>.from(it));
      if (r.userId.isEmpty || r.kind == SosResponseKind.cancel) continue;
      out.add(r);
    }
    return out;
  }
}

/// Features the gateway announces in HELLO. The app only uses a feature the gateway names,
/// so a 3.14 app on an older gateway behaves like 3.13.
class ProtocolFeatures {
  ProtocolFeatures._();
  static const String ack = 'ack', sos2 = 'sos2', respond = 'respond', presence = 'presence', checkIn = 'checkin', roster = 'roster';

  /// 3.15: Rider Safety Network (assistance requests, hazards, emergency status).
  static const String safetyNet = 'net1';

  /// 3.15: Rider Discovery Network (public groups nearby, wave).
  static const String discovery = 'discovery1';

  /// 3.16: sweeper role, town speed limit, follow-up check-in, live links, nearest hospital.
  static const String ride316 = 'ride316';
  static const String featurePolicy = 'featurePolicy1';

  /// 3.55: riding roles (lead / middle / sweeper, ROLE_SWAP, automatic roles), ROLE_CHANGE.
  static const String ride355 = 'ride355';

  /// 3.55: RIDER_VEHICLE (the rider's garage bike colour / model changed mid-ride).
  static const String vehicle1 = 'vehicle1';

  /// v3.57.4: SOS delivery receipts (SOS_SEEN from a phone that raised the alarm, SOS_SEEN_BY to the room).
  static const String sosSeen = 'seen1';

  /// v3.58.2: Calm Alerts (CHECKING stage, peer confirm, 10s veto, guarded close, all-clear).
  static const String calmAlerts = 'calm1';
}
