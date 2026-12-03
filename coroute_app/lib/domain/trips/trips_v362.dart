// v3.62 wave 3 My trips (design canvas "CoRoute v3.62 Redesign", boards Trips_*). Pure Dart: the riding-voice RSVP
// answers and the gateway's RSVP values, and the My trips filter (Trips_List "Sort the garage of plans").
import '../ride/ride_kind.dart';
import 'trip_plan.dart';

/// Trips_RSVP: the three answers in the riding voice, each sent as the gateway's existing value.
enum RsvpChoice {
  countMeIn('Count me in', 'Going. Chat opens, reminders on.', TripRsvp.going),
  weatherPlaysNice('If the weather plays nice', 'Maybe. We ask again the evening before.', TripRsvp.maybe),
  notThisTime('Not this time', "Can't go. You can join again with the code.", TripRsvp.declined);

  const RsvpChoice(this.label, this.sub, this.rsvp);
  final String label;
  final String sub;

  /// What is sent (`POST /trips/:id/rsvp {rsvp}`): going, maybe or declined. Nothing new on the wire.
  final TripRsvp rsvp;

  /// The answer already given, if any (invited / none = no answer yet).
  static RsvpChoice? of(TripRsvp r) => switch (r) {
        TripRsvp.going => RsvpChoice.countMeIn,
        TripRsvp.maybe => RsvpChoice.weatherPlaysNice,
        TripRsvp.declined => RsvpChoice.notThisTime,
        _ => null,
      };
}

/// Trips_List filter: my part in the trip.
enum TripPart { any, host, cohost, going, maybe, invited }

extension TripPartLabel on TripPart {
  String get label => switch (this) {
        TripPart.any => 'Any',
        TripPart.host => 'I host',
        TripPart.cohost => 'Co-host',
        TripPart.going => 'Going',
        TripPart.maybe => 'Maybe',
        TripPart.invited => 'Invited',
      };
}

class TripsFilter {
  const TripsFilter({this.kind, this.part = TripPart.any});

  /// Null = all kinds.
  final RideKind? kind;
  final TripPart part;

  static const TripsFilter none = TripsFilter();

  int get count => (kind == null ? 0 : 1) + (part == TripPart.any ? 0 : 1);

  bool matches(TripSummary t) {
    if (kind != null && t.rideKind != kind) return false;
    return switch (part) {
      TripPart.any => true,
      TripPart.host => t.myRole == TripRole.host,
      TripPart.cohost => t.myRole == TripRole.cohost,
      TripPart.going => !t.isHostish && t.myRsvp == TripRsvp.going,
      TripPart.maybe => t.myRsvp == TripRsvp.maybe,
      TripPart.invited => t.isPendingInvite,
    };
  }

  List<TripSummary> apply(List<TripSummary> trips) => [for (final t in trips) if (matches(t)) t];

  TripsFilter copyWith({RideKind? kind, bool clearKind = false, TripPart? part}) =>
      TripsFilter(kind: clearKind ? null : (kind ?? this.kind), part: part ?? this.part);
}

/// "Tomorrow", "In 3 days", "Today", "Live now" for a trip card (Trips_List, Trips_Page).
String tripWhenTag(TripSummary t, DateTime now) {
  if (t.status == TripStatus.live) return 'Live now';
  final at = t.scheduledAt;
  if (at == null) return 'Draft';
  final d = DateTime.fromMillisecondsSinceEpoch(at);
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days < 0) return 'Earlier';
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  return 'In $days days';
}

/// "T-minus 18 h to wheels up" (Trips_Page): hours under two days, else days. Null once the time has come.
String? tripTMinus(TripSummary t, DateTime now) {
  final at = t.scheduledAt;
  if (at == null || t.status != TripStatus.planned) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(at).difference(now);
  if (d.inMinutes <= 0) return null;
  if (d.inHours < 1) return 'T-minus ${d.inMinutes} min to wheels up';
  if (d.inHours < 48) return 'T-minus ${d.inHours} h to wheels up';
  return 'T-minus ${d.inDays} days to wheels up';
}
