/// v3.57.7 ride kinds (design canvas "CoRoute Ride Types", approved 23 Nov 2026). Pure Dart; mirrors the gateway's
/// src/ride_kind.js so the app and the server agree on which alerts a ride has.
///
///  * together     one start for all; group alerts the whole ride (the default and every older ride).
///  * meetup       phase 1: each rider from their own place to the meeting point (no group alerts); phase 2 from the
///                 meeting point = together. Phase 2 starts on the host's "Everyone's here" or when all are there.
///  * destination  movie, dinner, party: no start point, each rider from wherever they are; no fallen-behind,
///                 separated, regroup or group-stop alerts; the ride ends 15 min after the last rider arrives.
///  * commute      a saved daily trip ridden alone: no group alerts, short summary.
///  * long         a long trip (one day or many): like together.
///
/// SOS, crash detection, emergency texts, Medical ID, battery and check-ins are on in EVERY kind.
enum RideKind { together, meetup, destination, commute, long }

RideKind rideKindOf(Object? v, {bool gathering = false}) => switch ('${v ?? ''}'.trim().toLowerCase()) {
      'together' => RideKind.together,
      'meetup' => RideKind.meetup,
      'destination' => RideKind.destination,
      'commute' => RideKind.commute,
      'long' => RideKind.long,
      _ => gathering ? RideKind.meetup : RideKind.together,
    };

extension RideKindInfo on RideKind {
  String get wire => name;

  String get label => switch (this) {
        RideKind.together => 'Ride together',
        RideKind.meetup => 'Meet up, then ride',
        RideKind.destination => 'Meet at the destination',
        RideKind.commute => 'Daily commute',
        RideKind.long => 'Long trip',
      };

  /// The short chip on the trip page and cards.
  String get chip => switch (this) {
        RideKind.together => 'Group ride',
        RideKind.meetup => 'Meet up',
        RideKind.destination => 'Meet there',
        RideKind.commute => 'Commute',
        RideKind.long => 'Long trip',
      };

  // v3.60.0 review (owner: fewer words, "different types of trips"): one short line each; a solo ride is a
  // "Ride together" with nobody invited.
  String get subtitle => switch (this) {
        RideKind.together => 'One start, ride as a group. Or ride alone',
        RideKind.meetup => 'Meet at one point, then ride together',
        RideKind.destination => 'Movie, dinner, party: everyone goes there',
        RideKind.commute => 'Home or office, one tap to start',
        RideKind.long => 'Highways, fuel and stays, one day or many',
      };

  /// The planner asks for a start point (destination rides and commutes start wherever the rider is).
  bool get asksStart => this != RideKind.destination && this != RideKind.commute;

  /// The start point is the meeting point (riders come to it from their own places).
  bool get gathers => this == RideKind.meetup;

  /// Riders are invited (a commute is ridden alone).
  bool get invitesRiders => this != RideKind.commute;

  /// Stops and round trips make sense.
  bool get hasStops => this != RideKind.destination && this != RideKind.commute;
}

class RideKindPolicy {
  RideKindPolicy._();

  /// The gateway ends a destination ride this long after the last rider arrived (never with an alert open).
  static const Duration destinationAutoEnd = Duration(minutes: 15);

  /// v3.58: a daily commute auto-ends cleanly after the rider parks at their destination.
  static const Duration commuteAutoEnd = Duration(minutes: 3);

  /// v3.58: gentle hydration / fatigue break interval on long trips.
  static const Duration hydrationBreak = Duration(minutes: 90);

  /// A meet-up moves to phase 2 by itself when every rider is this close to the meeting point.
  static const double meetupArrivedM = 150;

  /// v3.58: default separation alert threshold per kind (tight pack for together, wider on highways for long).
  static double defaultSeparationM(RideKind kind) => switch (kind) {
        RideKind.together => 800,
        RideKind.meetup => 1000,
        RideKind.long => 2000,
        RideKind.destination || RideKind.commute => 0,
      };

  /// v3.58: whether Lead/Middle/Sweeper formation roles are shown in the cockpit.
  static bool showsGroupRoles(RideKind kind) => kind != RideKind.commute && kind != RideKind.destination;

  /// v3.58: whether group voice intercom controls appear in the cockpit.
  static bool showsIntercom(RideKind kind) => kind != RideKind.commute;

  /// v3.58: riders can share a "Parked here" spot note on meetup / destination rides.
  static bool supportsParkingPin(RideKind kind) => kind == RideKind.destination || kind == RideKind.meetup;

  /// v3.58: multi-day overnight halt & day counter supported on long tours.
  static bool supportsOvernightHalt(RideKind kind) => kind == RideKind.long;

  /// v3.58: default checklist template key for the trip planner.
  static String defaultChecklistTemplateId(RideKind kind) => kind == RideKind.long ? 'long' : 'day';

  /// True while the group-shape alerts (fallen behind, separated, regroup, group stop, off route, stretch,
  /// missing rider) apply. [gathering] = the ride has a meeting point; [gatheringStarted] = phase 2 began.
  static bool groupAlertsActive(RideKind kind, {bool gathering = false, bool gatheringStarted = false}) {
    switch (kind) {
      case RideKind.destination:
      case RideKind.commute:
        return false;
      case RideKind.meetup:
      case RideKind.together:
      case RideKind.long:
        return !(gathering && !gatheringStarted);
    }
  }

  /// The cockpit shows the "who's on the way" list (each rider's ETA to the target).
  static bool showsArrivalBoard(RideKind kind, {bool gathering = false, bool gatheringStarted = false}) =>
      kind == RideKind.destination || (gathering && !gatheringStarted);

  /// Each rider is routed on their own (to the destination, or to the meeting point while gathering).
  static bool routesEachRider(RideKind kind, {bool gathering = false, bool gatheringStarted = false}) =>
      kind == RideKind.destination || kind == RideKind.commute || (gathering && !gatheringStarted);

  /// One line under the arrival board.
  static String boardNote(RideKind kind) => kind == RideKind.destination
      ? 'No fallen-behind or regroup alerts: everyone rides their own way. The ride ends 15 min after everyone arrives.'
      : 'Group alerts start once you ride together from the meeting point. It starts by itself when everyone is there.';

  /// The kinds the New ride screen offers, in order.
  static const List<RideKind> pickerOrder = [RideKind.together, RideKind.meetup, RideKind.destination, RideKind.commute, RideKind.long];
}
