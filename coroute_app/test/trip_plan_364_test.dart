import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';

// v3.64 planned trips: labels, actions and windows (lib/domain/trips/trip_plan.dart).
void main() {
  final now = DateTime(2026, 11, 19, 10, 0);
  int at(DateTime d) => d.millisecondsSinceEpoch;
  TripSummary trip({TripRole role = TripRole.host, TripRsvp rsvp = TripRsvp.going, TripStatus status = TripStatus.planned, DateTime? when}) =>
      TripSummary(tripId: 'g1', name: 'Weekend ride', myRole: role, myRsvp: rsvp, status: status, scheduledAt: when == null ? null : at(when));

  test('json round trip and defaults', () {
    final t = TripSummary.fromJson({
      'tripId': 'g1', 'name': 'Weekend', 'status': 'PLANNED', 'scheduledAt': at(DateTime(2026, 11, 22, 6)), 'myRole': 'host',
      'myRsvp': 'going', 'counts': {'going': 3, 'invited': 2}, 'joinCode': '7K2Q',
    });
    expect(t.isHostish, isTrue);
    expect(t.counts.going, 3);
    final back = TripSummary.fromJson(t.toJson());
    expect(back.scheduledAt, t.scheduledAt);
    expect(back.myRsvp, TripRsvp.going);
    expect(TripSummary.fromJson({'tripId': 'x', 'scheduledAt': 0}).isDraft, isTrue);
    expect(tripStatusOf('STARTED'), TripStatus.live);
  });

  test('chips', () {
    expect(TripPlanRules.chip(trip(when: DateTime(2026, 11, 22, 6)), now), 'In 3 days');
    expect(TripPlanRules.chip(trip(when: DateTime(2026, 11, 20, 6)), now), 'Tomorrow');
    expect(TripPlanRules.chip(trip(when: DateTime(2026, 11, 19, 10, 40)), now), 'Starts in 40 min');
    expect(TripPlanRules.chip(trip(when: DateTime(2026, 11, 19, 21)), now), 'Today');
    expect(TripPlanRules.chip(trip(), now), 'Draft');
    expect(TripPlanRules.chip(trip(status: TripStatus.live, when: now), now), 'Live now');
    expect(TripPlanRules.chip(trip(when: DateTime(2026, 11, 19, 6)), now), 'Time passed');
  });

  test('actions by role and status', () {
    final host = TripPlanRules.actionsFor(trip(when: DateTime(2026, 11, 22, 6)), now);
    expect(host.containsAll({TripAction.invite, TripAction.start, TripAction.cancel, TripAction.cohost}), isTrue);
    expect(host.contains(TripAction.heading), isFalse);
    final invited = TripPlanRules.actionsFor(trip(role: TripRole.invited, rsvp: TripRsvp.invited, when: DateTime(2026, 11, 22, 6)), now);
    expect(invited, {TripAction.rsvp});
    final going = TripPlanRules.actionsFor(trip(role: TripRole.rider, when: DateTime(2026, 11, 19, 10, 30)), now);
    expect(going.containsAll({TripAction.leave, TripAction.heading, TripAction.calendar, TripAction.late}), isTrue);
    expect(going.contains(TripAction.start), isFalse);
    final live = TripPlanRules.actionsFor(trip(role: TripRole.rider, status: TripStatus.live, when: now), now);
    expect(live, {TripAction.joinLive, TripAction.late});
    expect(TripPlanRules.actionsFor(trip(status: TripStatus.cancelled, when: now), now), isEmpty);
  });

  test('heading window, start prompt and time passed', () {
    final t = DateTime(2026, 11, 19, 11, 0);
    expect(TripPlanRules.headingAllowed(at(t), now), isTrue); // 60 min before
    expect(TripPlanRules.headingAllowed(at(t), now.subtract(const Duration(minutes: 1))), isFalse);
    expect(TripPlanRules.headingAllowed(null, now), isFalse);
    expect(TripPlanRules.startPromptDue(trip(when: t), now), isTrue);
    expect(TripPlanRules.startPromptDue(trip(role: TripRole.rider, when: t), now), isFalse);
    expect(TripPlanRules.timePassed(trip(when: DateTime(2026, 11, 19, 7)), now), isTrue);
    expect(TripPlanRules.timePassed(trip(when: DateTime(2026, 11, 19, 8)), now), isFalse);
  });

  test('tabs and next trip', () {
    final a = TripSummary(tripId: 'a', scheduledAt: at(DateTime(2026, 11, 25)), myRole: TripRole.host);
    final b = TripSummary(tripId: 'b', scheduledAt: at(DateTime(2026, 11, 21)), myRole: TripRole.rider, myRsvp: TripRsvp.going);
    const d = TripSummary(tripId: 'd', myRole: TripRole.host);
    final x = TripSummary(tripId: 'x', status: TripStatus.cancelled, scheduledAt: at(DateTime(2026, 11, 1)));
    final i = TripSummary(tripId: 'i', scheduledAt: at(DateTime(2026, 11, 20)), myRole: TripRole.invited, myRsvp: TripRsvp.invited);
    final all = [a, b, d, x, i];
    expect(TripPlanRules.upcoming(all).map((t) => t.tripId).toList(), ['i', 'b', 'a']);
    expect(TripPlanRules.drafts(all).single.tripId, 'd');
    expect(TripPlanRules.past(all).single.tripId, 'x');
    expect(TripPlanRules.nextTrip(all)!.tripId, 'b'); // the invitation is not "my" next trip
    expect(i.isPendingInvite, isTrue);
  });

  test('ics has the trip, an alarm and escapes text', () {
    final t = TripSummary(tripId: 'g1', name: 'Ride, with; friends', scheduledAt: at(DateTime.utc(2026, 11, 22, 0, 30)), startName: 'A', destinationName: 'B', distanceKm: 80);
    final s = TripPlanRules.ics(t, meetingPoint: 'Toll plaza', stamp: DateTime.utc(2026, 11, 19));
    expect(s.contains('DTSTART:20261122T003000Z'), isTrue);
    expect(s.contains(r'SUMMARY:Ride\, with\; friends'), isTrue);
    expect(s.contains('TRIGGER:-PT60M'), isTrue);
    expect(TripPlanRules.ics(const TripSummary(tripId: 'd')), '');
  });

  test('push intents: only known types, safe ids and allowed actions', () {
    final i = TripPush.parse('TRIP_STARTED', {'tripId': 'g1', 'action': 'join'});
    expect(i!.action, 'join');
    expect(TripPush.parse('TRIP_STARTED', {'tripId': 'g1', 'action': 'start'})!.action, isNull); // not allowed there
    expect(TripPush.parse('TRIP_INVITE', {'tripId': 'bad id!'}), isNull);
    expect(TripPush.parse('RIDE_INVITE', {'tripId': 'g1'}), isNull);
    expect(TripPush.parse('TRIP_READY', {'tripId': 'g1', 'action': 'later10'})!.action, 'later10');
  });

  test('counts line', () {
    expect(TripPlanRules.countsLine(const TripCounts(going: 3, invited: 2)), '3 going · 2 invited');
    expect(TripPlanRules.countsLine(const TripCounts()), 'Nobody invited yet');
  });

  test('push routing sends trip pushes to the trip page with the tapped action', () {
    final r = PushRouting.routeFor('TRIP_STARTED', {'tripId': 'TRP-ABCD2345', 'action': 'join'});
    expect(r.destination, PushDestination.trip);
    expect(r.tripId, 'TRP-ABCD2345');
    expect(r.action, 'join');
    expect(PushRouting.knownTypes.contains('TRIP_REMINDER_EVE'), isTrue);
    expect(PushRouting.routeFor('TRIP_INVITE', const {}).destination, PushDestination.none);
  });

  test('summary keeps the live ride id and detail reads the gateway preview', () {
    final t = TripSummary.fromJson({'tripId': 'TRP-1', 'groupId': 'G42', 'status': 'LIVE'});
    expect(t.groupId, 'G42');
    expect(TripSummary.fromJson({'tripId': 'TRP-1', 'groupId': 'TRP-1'}).groupId, '');
    final d = TripDetail.fromJson({'tripId': 'TRP-1', 'meetingPointName': 'Toll plaza', 'goingFirstNames': ['Kiran', 'Arjun'], 'full': true, 'headingWindowOpen': true});
    expect(d.meetingPoint, 'Toll plaza');
    expect(d.goingFirstNames.length, 2);
    expect(d.full, isTrue);
    expect(d.headingOpen(DateTime(2026)), isTrue);
    expect(TripDetail.fromJson({'tripId': 'TRP-1'}).headingOpen(DateTime(2026)), isFalse); // a draft without the flag
  });
}
