import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/domain/commute/saved_places.dart';
import 'package:coroute_app/domain/ride/arrival_board.dart';
import 'package:coroute_app/domain/ride/ride_kind.dart';
import 'package:coroute_app/domain/trips/calendar_sync.dart';
import 'package:coroute_app/domain/trips/trip_checklist.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';

// v3.57.7 ride kinds, pre-ride checklist, trips in the calendar, daily commute, "who's on the way".
const now = 1795400000000; // Mon 23 Nov 2026 (IST morning)
const day = 86400000;

TripSummary trip(String id, {TripRole role = TripRole.rider, TripRsvp rsvp = TripRsvp.going, TripStatus status = TripStatus.planned, int? at = now + 3 * day, String name = 'Weekend', RideKind kind = RideKind.together, String meet = ''}) =>
    TripSummary(tripId: id, name: name, myRole: role, myRsvp: rsvp, status: status, scheduledAt: at, startName: 'Gachibowli', destinationName: 'Srisailam', distanceKm: 212, rideKind: kind, meetingPointName: meet);

void main() {
  group('ride kinds', () {
    test('wire names and older rides', () {
      expect(rideKindOf('destination'), RideKind.destination);
      expect(rideKindOf(null), RideKind.together);
      expect(rideKindOf('', gathering: true), RideKind.meetup);
      expect(rideKindOf('movie'), RideKind.together);
      for (final k in RideKind.values) {
        expect(rideKindOf(k.wire), k);
      }
    });
    test('group alerts per kind mirror the gateway', () {
      expect(RideKindPolicy.groupAlertsActive(RideKind.together), isTrue);
      expect(RideKindPolicy.groupAlertsActive(RideKind.long), isTrue);
      expect(RideKindPolicy.groupAlertsActive(RideKind.destination), isFalse);
      expect(RideKindPolicy.groupAlertsActive(RideKind.commute), isFalse);
      expect(RideKindPolicy.groupAlertsActive(RideKind.meetup, gathering: true), isFalse);
      expect(RideKindPolicy.groupAlertsActive(RideKind.meetup, gathering: true, gatheringStarted: true), isTrue);
      expect(RideKindPolicy.groupAlertsActive(RideKind.together, gathering: true), isFalse, reason: 'meet-first switch: phase 1');
    });
    test('planner and cockpit rules', () {
      expect(RideKind.destination.asksStart, isFalse);
      expect(RideKind.commute.asksStart, isFalse);
      expect(RideKind.meetup.asksStart, isTrue);
      expect(RideKind.meetup.gathers, isTrue);
      expect(RideKind.commute.invitesRiders, isFalse);
      expect(RideKindPolicy.showsArrivalBoard(RideKind.destination), isTrue);
      expect(RideKindPolicy.showsArrivalBoard(RideKind.meetup, gathering: true), isTrue);
      expect(RideKindPolicy.showsArrivalBoard(RideKind.meetup, gathering: true, gatheringStarted: true), isFalse);
      expect(RideKindPolicy.routesEachRider(RideKind.destination), isTrue);
      expect(RideKindPolicy.pickerOrder.length, 5);
      expect(RideKindPolicy.destinationAutoEnd, const Duration(minutes: 15));
    });
  });

  group('checklist', () {
    test('templates: unique ids, required items, no more than the limit', () {
      for (final t in TripChecklist.templates) {
        expect(t.items.map((i) => i.id).toSet().length, t.items.length, reason: t.name);
        expect(t.items.length, lessThanOrEqualTo(TripChecklist.maxItems));
        expect(t.items.any((i) => i.required), isTrue, reason: t.name);
        for (final i in t.items) {
          expect(TripChecklist.textError(i.text), isNull, reason: i.text);
        }
      }
    });
    test('text rules match the gateway', () {
      expect(TripChecklist.textError('x'), isNotNull);
      expect(TripChecklist.textError('Call 9876543210'), isNotNull);
      expect(TripChecklist.textError('see www.example.com'), isNotNull);
      expect(TripChecklist.textError('Power bank'), isNull);
      const a = ChecklistItem(id: 'a', text: 'Power bank');
      expect(TripChecklist.textError('power bank', existing: [a]), isNotNull);
      expect(TripChecklist.textError('power bank', existing: [a], exceptId: 'a'), isNull, reason: 'renaming the same item');
      final id = TripChecklist.newId([a, const ChecklistItem(id: 'u1', text: 'B')], 1);
      expect(id, isNot('u1'));
      expect(RegExp(r'^[a-z0-9]{1,12}$').hasMatch(id), isTrue);
    });
    test('readiness, auto ticks and the start hint never block', () {
      const items = [
        ChecklistItem(id: 'gear', text: 'Helmet and riding gear', required: true),
        ChecklistItem(id: 'contact', text: 'Emergency contact', required: true, auto: 'contact'),
        ChecklistItem(id: 'tyres', text: 'Tyres'),
      ];
      final r = TripChecklist.readinessOf(items, {'tyres': true});
      expect(r.done, 1);
      expect(r.requiredOpen, ['Helmet and riding gear', 'Emergency contact']);
      expect(r.label, '1/3, 2 required missing');
      expect(TripChecklist.autoTicks(items, hasContact: true, hasMedical: false), {'contact'});
      expect(TripChecklist.autoTicks(items, hasContact: false, hasMedical: true), isEmpty);
      expect(TripChecklist.startHint({'Kiran': r}), 'Kiran is missing a required item. You can still start; they get a reminder.');
      expect(TripChecklist.startHint({'Kiran': const ChecklistReadiness(done: 3, total: 3)}), isNull);
      expect(TripChecklist.startHint({'A': r, 'B': r}), startsWith('2 riders are missing'));
    });
    test('parses the gateway answer', () {
      final d = TripDetail.fromJson({
        'tripId': 'TRP-ABCD2345', 'name': 'Trip', 'rideKind': 'meetup', 'meetingPoint': {'lat': 17.2, 'lng': 78.4, 'name': 'Toll plaza'},
        'checklist': [{'id': 'gear', 'text': 'Helmet', 'required': true}, {'id': 'BAD ID', 'text': 'x'}],
        'myChecks': {'gear': true, 'zzz': false},
        'riders': [{'userId': 'u1', 'firstName': 'Kiran', 'rsvp': 'going', 'ready': {'done': 1, 'total': 2, 'requiredOpen': ['Helmet']}}],
      });
      expect(d.summary.rideKind, RideKind.meetup);
      expect(d.summary.meetingPointName, 'Toll plaza');
      expect(d.checklist.length, 1);
      expect(d.myChecks, {'gear': true});
      expect(d.myReadiness.ready, isTrue);
      expect(d.readinessByRider['Kiran']!.requiredMissing, isTrue);
      expect(d.withChecklist(myChecks: const {}).myReadiness.done, 0);
      expect(TripSummary.fromJson(d.summary.toJson()).rideKind, RideKind.meetup, reason: 'cache round trip');
    });
  });

  group('calendar', () {
    test('going / host with a date -> add; maybe, invited, declined, draft, cancelled -> nothing', () {
      final ops = CalendarSyncPlanner.plan(trips: [
        trip('A'),
        trip('B', role: TripRole.host, rsvp: TripRsvp.going),
        trip('C', rsvp: TripRsvp.maybe),
        trip('D', rsvp: TripRsvp.invited),
        trip('E', rsvp: TripRsvp.declined),
        trip('F', at: null),
        trip('G', status: TripStatus.cancelled),
      ], stored: const {}, enabled: true, nowMs: now);
      expect(ops.map((o) => '${o.kind.name}:${o.tripId}').toList(), ['add:A', 'add:B']);
    });
    test('changed time or place -> update; same -> nothing; switch off -> nothing', () {
      final spec = CalendarSyncPlanner.specFor(trip('A'))!;
      final stored = {'A': StoredCalendarEvent(eventId: '42', signature: spec.signature, startMs: spec.startMs)};
      expect(CalendarSyncPlanner.plan(trips: [trip('A')], stored: stored, enabled: true, nowMs: now), isEmpty);
      final moved = CalendarSyncPlanner.plan(trips: [trip('A', at: now + 4 * day)], stored: stored, enabled: true, nowMs: now);
      expect(moved.single.kind, CalendarOpKind.update);
      expect(moved.single.eventId, '42');
      expect(CalendarSyncPlanner.plan(trips: [trip('A', at: now + 4 * day)], stored: stored, enabled: false, nowMs: now), isEmpty);
    });
    test('cancel, leave, draft -> remove; a ride that happened keeps its event; missing future trip removed', () {
      final st = {'A': const StoredCalendarEvent(eventId: '1', signature: 'x', startMs: now + day)};
      CalendarOpKind? k(TripSummary t) {
        final ops = CalendarSyncPlanner.plan(trips: [t], stored: st, enabled: true, nowMs: now);
        return ops.isEmpty ? null : ops.single.kind;
      }
      expect(k(trip('A', status: TripStatus.cancelled)), CalendarOpKind.remove);
      expect(k(trip('A', rsvp: TripRsvp.declined)), CalendarOpKind.remove);
      expect(k(trip('A', at: null)), CalendarOpKind.remove);
      expect(k(trip('A', status: TripStatus.ended)), CalendarOpKind.update, reason: 'ended: the event is kept and refreshed');
      expect(k(trip('A', status: TripStatus.ended, rsvp: TripRsvp.declined)), isNull, reason: 'it happened');
      expect(CalendarSyncPlanner.plan(trips: const [], stored: st, enabled: true, nowMs: now).single.kind, CalendarOpKind.remove);
      expect(CalendarSyncPlanner.plan(trips: const [], stored: st, enabled: true, nowMs: now, complete: false), isEmpty, reason: 'offline list');
      final past = {'P': const StoredCalendarEvent(eventId: '2', signature: 'x', startMs: now - day)};
      expect(CalendarSyncPlanner.plan(trips: const [], stored: past, enabled: true, nowMs: now), isEmpty, reason: 'history stays');
    });
    test('the event: place by kind, no names or positions', () {
      final meet = CalendarSyncPlanner.specFor(trip('M', kind: RideKind.meetup, meet: 'Toll plaza'))!;
      expect(meet.location, 'Toll plaza');
      final dest = CalendarSyncPlanner.specFor(trip('D', kind: RideKind.destination))!;
      expect(dest.location, 'Srisailam');
      expect(dest.description, contains('from wherever they are'));
      expect(meet.endMs - meet.startMs, const Duration(hours: 6).inMilliseconds);
      expect(meet.toChannel(eventId: '7')['eventId'], '7');
      expect(StoredCalendarEvent.fromJson({'id': 'abc'}), isNull);
      expect(StoredCalendarEvent.fromJson({'id': '123', 'sig': 's', 'at': 5})!.toJson(), {'id': '123', 'sig': 's', 'at': 5});
    });
  });

  group('daily commute', () {
    const office = SavedPlace(id: 'o', label: 'Office', kind: SavedPlaceKind.office, lat: 17.4474, lng: 78.3762, usualMinute: 9 * 60 + 10, remind: true);
    const home = SavedPlace(id: 'h', label: 'Home', kind: SavedPlaceKind.home, lat: 17.4948, lng: 78.3996, usualMinute: 18 * 60 + 30);
    test('suggests the place I am going to, never the one I am at', () {
      expect(SavedPlaces.suggest([office, home], DateTime(2026, 11, 23, 8, 40), lat: home.lat, lng: home.lng)!.id, 'o');
      expect(SavedPlaces.suggest([office, home], DateTime(2026, 11, 23, 18, 0), lat: office.lat, lng: office.lng)!.id, 'h');
      expect(SavedPlaces.suggest([office, home], DateTime(2026, 11, 23, 8, 40), lat: office.lat, lng: office.lng)!.id, 'h', reason: 'already at the office');
      expect(SavedPlaces.suggest(const [], DateTime(2026)), isNull);
    });
    test('saving rules and order', () {
      expect(SavedPlaces.error(office, const []), isNull);
      expect(SavedPlaces.error(office.copyWith(label: 'x'), const []), isNotNull);
      expect(SavedPlaces.error(office.copyWith(lat: 0, lng: 0), const []), isNotNull);
      expect(SavedPlaces.error(const SavedPlace(id: 'z', label: 'office', kind: SavedPlaceKind.other, lat: 1, lng: 1), [office]), isNotNull);
      expect(SavedPlaces.ordered([office, home]).first.id, 'h');
      expect(SavedPlaces.ordered([office, home], first: office).first.id, 'o');
      expect(SavedPlace.fromJson(office.toJson())!.usualMinute, office.usualMinute);
    });
    test('weekday reminders 10 min early, none at weekends', () {
      final times = SavedPlaces.reminderTimes(office, DateTime(2026, 11, 23, 12)); // Monday noon
      expect(times.every((t) => t.weekday <= 5), isTrue);
      expect(times.first, DateTime(2026, 11, 24, 9, 0));
      expect(times.length, 5);
      expect(SavedPlaces.reminderTimes(home, DateTime(2026, 11, 23)), isEmpty, reason: 'reminder off');
      expect(SavedPlaces.timeLabel(9 * 60 + 10), '9:10 AM');
      expect(SavedPlaces.timeLabel(0), '12:00 AM');
    });
  });

  group("who's on the way", () {
    test('arrived first, then by ETA, then not started; my row', () {
      final rows = ArrivalBoard.rows([
        const ArrivalInput(userId: 'k', name: 'Kiran'),
        const ArrivalInput(userId: 'me', name: 'Haswanth', lat: 17.40, lng: 78.38, speedKmh: 30, lastSeenMs: now),
        const ArrivalInput(userId: 's', name: 'Shanmuk', lat: 17.425, lng: 78.38, speedKmh: 30, lastSeenMs: now),
        const ArrivalInput(userId: 'p', name: 'Prudhvi', lat: 17.4436, lng: 78.3773, arrivedAtMs: now - 60000, lastSeenMs: now),
      ], targetLat: 17.4435, targetLng: 78.3772, myId: 'me', nowMs: now);
      expect(rows.map((r) => r.userId).toList(), ['p', 's', 'me', 'k']);
      expect(rows[2].name, 'You');
      expect(rows[2].isMe, isTrue);
      expect(rows[0].state, ArrivalState.arrived);
      expect(rows[3].state, ArrivalState.notStarted);
      expect(rows[1].etaMin! < rows[2].etaMin!, isTrue);
      expect(ArrivalBoard.summary(rows), '1 arrived · 2 riding · 1 not started');
      expect(rows[3].detail((_) => ''), "Hasn't started yet");
      expect(rows[0].detail((_) => '6:41 PM'), 'Arrived 6:41 PM');
    });
    test('ETA uses the speed when moving, town speed when stopped', () {
      expect(ArrivalBoard.etaMinutes(10000, 60), 13);
      expect(ArrivalBoard.etaMinutes(10000, 0), 31);
      expect(ArrivalBoard.etaMinutes(10, 0), 1);
      expect(ArrivalBoard.distanceLabel(4120), '4.1 km');
    });
    test('arrival row appends parking note when present', () {
      final rows = ArrivalBoard.rows([
        const ArrivalInput(
          userId: 'p',
          name: 'Prudhvi',
          lat: 17.4436,
          lng: 78.3773,
          arrivedAtMs: now - 30000,
          lastSeenMs: now,
          parkingNote: 'Basement B1',
        ),
      ], targetLat: 17.4435, targetLng: 78.3772, myId: 'me', nowMs: now);
      expect(rows.single.detail((_) => '6:41 PM'), 'Arrived 6:41 PM · Parked: Basement B1');
    });
  });

  group('v3.58 5 ride-kind UI & spacing policies', () {
    test('thresholds, roles, intercom, parking pin, overnight halt, and checklist template defaults', () {
      expect(RideKindPolicy.defaultSeparationM(RideKind.together), 800);
      expect(RideKindPolicy.defaultSeparationM(RideKind.meetup), 1000);
      expect(RideKindPolicy.defaultSeparationM(RideKind.long), 2000);
      expect(RideKindPolicy.defaultSeparationM(RideKind.destination), 0);
      expect(RideKindPolicy.defaultSeparationM(RideKind.commute), 0);

      expect(RideKindPolicy.showsGroupRoles(RideKind.together), isTrue);
      expect(RideKindPolicy.showsGroupRoles(RideKind.meetup), isTrue);
      expect(RideKindPolicy.showsGroupRoles(RideKind.long), isTrue);
      expect(RideKindPolicy.showsGroupRoles(RideKind.destination), isFalse);
      expect(RideKindPolicy.showsGroupRoles(RideKind.commute), isFalse);

      expect(RideKindPolicy.showsIntercom(RideKind.commute), isFalse);
      expect(RideKindPolicy.showsIntercom(RideKind.together), isTrue);

      expect(RideKindPolicy.supportsParkingPin(RideKind.destination), isTrue);
      expect(RideKindPolicy.supportsParkingPin(RideKind.meetup), isTrue);
      expect(RideKindPolicy.supportsParkingPin(RideKind.commute), isFalse);

      expect(RideKindPolicy.supportsOvernightHalt(RideKind.long), isTrue);
      expect(RideKindPolicy.supportsOvernightHalt(RideKind.together), isFalse);

      expect(RideKindPolicy.defaultChecklistTemplateId(RideKind.long), 'long');
      expect(RideKindPolicy.defaultChecklistTemplateId(RideKind.together), 'day');
      expect(RideKindPolicy.commuteAutoEnd, const Duration(minutes: 3));
      expect(RideKindPolicy.hydrationBreak, const Duration(minutes: 90));
    });

    test('TripHistoryModel preserves rideKind and tripDay across JSON and withTrail', () {
      final t = TripHistoryModel(
        tripId: 'TRIP-LONG-1',
        tripName: 'Coastal Tour',
        startTimeEpochMs: now - 3600000,
        endTimeEpochMs: now,
        totalDistanceKm: 180,
        topSpeedKmh: 95,
        avgSpeedKmh: 62,
        rideKind: 'long',
        tripDay: 3,
      );
      final roundTrip = TripHistoryModel.fromJson(t.toJson()).withTrail(const []);
      expect(roundTrip.rideKind, 'long');
      expect(roundTrip.tripDay, 3);
    });
  });
}
