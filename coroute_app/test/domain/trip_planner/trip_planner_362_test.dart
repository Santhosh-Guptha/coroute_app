// v3.62 end-to-end trip planner: the pure rules (editing, daylight, readiness, days, diff, publish checks), the parsers
// of the gateway's planner view (gateway/src/trip_planner.js), the templates kept equal to
// gateway/src/trip_templates.json, the offline copy (OfflinePolicy) and the push routing of TRIP_PLAN_*.
import 'dart:convert';
import 'dart:io';

import 'package:coroute_app/domain/net/offline_policy.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/trip_planner/trip_planner_models.dart';
import 'package:coroute_app/domain/trip_planner/trip_planner_rules.dart';
import 'package:coroute_app/domain/trip_planner/trip_templates.dart';
import 'package:coroute_app/domain/trips/trip_checklist.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:flutter_test/flutter_test.dart';

PlanStop _s(String id, StopKind k, String name, String at, {int wait = 0, int km = 0}) => PlanStop(id: id, kind: k, name: name, at: at, waitMin: wait, km: km);

PlanDay _day1() => PlanDay(
      n: 1,
      title: 'Out',
      start: const PlanStart(name: 'Home', at: '06:00'),
      stops: [_s('a', StopKind.fuel, 'Fuel', '07:00', wait: 10, km: 60), _s('b', StopKind.food, 'Breakfast', '08:00', wait: 30, km: 110), _s('c', StopKind.stay, 'Stay', '15:00', km: 300)],
      stay: const PlanStay(area: 'Araku town', name: 'Hill view lodge', point: GeoPoint(18.33, 82.87)),
    );

Itinerary _it() => Itinerary(startDate: '2026-12-19', days: [_day1(), const PlanDay(n: 2, kind: DayKind.rest, title: 'Rest day'), PlanDay(n: 3, start: const PlanStart(name: 'Araku town', at: '07:00'), stops: [_s('d', StopKind.regroup, 'Regroup', '09:00', km: 80)])]);

void main() {
  group('editing a day', () {
    test('add a stop before the stay, later times move by its wait; 12 stops a day at most', () {
      final d = PlannerRules.addStop(_day1(), _s('x', StopKind.sight, 'Viewpoint', '10:00', wait: 20, km: 180))!;
      expect(d.stops.map((s) => s.id), ['a', 'b', 'x', 'c']);
      expect(d.stops.last.at, '15:20');
      var full = PlanDay(n: 1, stops: [for (var i = 0; i < PlannerLimits.stopsPerDay; i++) _s('s$i', StopKind.other, 'S$i', '')]);
      expect(PlannerRules.addStop(full, _s('y', StopKind.fuel, 'Y', '')), isNull);
      full = PlannerRules.removeStop(full, 's0');
      expect(full.stops.length, PlannerLimits.stopsPerDay - 1);
    });

    test('remove gives the time back; move swaps places but keeps the time slots', () {
      final d = PlannerRules.removeStop(_day1(), 'b');
      expect(d.stops.map((s) => s.id), ['a', 'c']);
      expect(d.stops.last.at, '14:30');
      final m = PlannerRules.moveStop(_day1(), 'b', -1);
      expect(m.stops.map((s) => s.id), ['b', 'a', 'c']);
      expect(m.stops.first.at, '07:00');
      expect(PlannerRules.moveStop(_day1(), 'a', -1).stops.map((s) => s.id), ['a', 'b', 'c']);
    });

    test('days: add starts at the last stay, rest days have no riding, up to 14 days', () {
      var it = PlannerRules.addDay(Itinerary(startDate: '2026-12-19', days: [_day1()]))!;
      expect(it.days.last.start.name, 'Araku town');
      it = PlannerRules.setRest(it, 2, true);
      expect(it.days[1].isRest, isTrue);
      expect(it.days[1].stops, isEmpty);
      expect(PlannerRules.restDays(it), 1);
      var big = const Itinerary(startDate: '2026-12-19');
      for (var i = 0; i < PlannerLimits.days; i++) {
        big = PlannerRules.addDay(big)!;
      }
      expect(PlannerRules.addDay(big), isNull);
      final cut = PlannerRules.removeDay(_it(), 2);
      expect(cut.days.map((d) => d.n), [1, 2]);
      expect(cut.days[1].start.name, 'Araku town');
    });

    test('totals and words', () {
      final it = _it();
      expect(PlannerRules.kmOf(it.days[0]), 300);
      expect(PlannerRules.kmOf(it.days[1]), 0);
      expect(PlannerRules.totalKm(it), 380);
      expect(PlannerRules.nights(it), 1);
      expect(PlannerRules.clock12('15:20'), contains('3:20'));
      expect(PlannerRules.dayDate(it, 3), contains('21'));
    });
  });

  group('daylight check', () {
    test('a late arrival warns, an early one does not', () {
      final it = _it();
      final ok = PlannerRules.daylight(it, it.days[0]);
      expect(ok, isNotNull);
      expect(ok!.warn, isFalse);
      final late = it.days[0].copyWith(stops: [...it.days[0].stops.take(2), _s('c', StopKind.stay, 'Stay', '19:30', km: 300)]);
      final w = PlannerRules.daylight(it, late)!;
      expect(w.warn, isTrue);
      expect(w.text, contains('after dark'));
    });
  });

  group('riders, days and the carry list', () {
    test('join for some days', () {
      const d = RiderDays(fromDay: 2, toDay: 3);
      expect(PlannerRules.daysLabel(d), 'Day 2 to 3');
      expect(PlannerRules.daysLabel(null), '');
      expect(PlannerRules.ridesDay(d, 1), isFalse);
      expect(PlannerRules.ridesDay(null, 1), isTrue);
      expect(PlannerRules.ridersPerDay(3, [null, d, const RiderDays(fromDay: 1, toDay: 1)]), [2, 2, 2]);
      expect(PlannerRules.joinWords(_it(), 1, 'b'), contains('Breakfast'));
    });

    test('readiness: Required and Suggested; Required never blocks publishing', () {
      final carry = [
        const ChecklistItem(id: 'helmet', text: 'Helmet', required: true, category: 'gear'),
        const ChecklistItem(id: 'licence', text: 'Licence', required: true, category: 'docs'),
        const ChecklistItem(id: 'lube', text: 'Chain lube', category: 'tools'),
      ];
      final r = PlannerRules.readiness(carry, {'helmet': true, 'lube': true});
      expect(r.label, 'Required 1 of 2 · Suggested 1 of 1');
      expect(r.requiredOpen, ['Licence']);
      expect(PlannerRules.byCategory(carry).map((e) => e.$1), [CarryCategory.gear, CarryCategory.docs, CarryCategory.tools]);
      expect(PlannerRules.carrySummary(carry), '3 items, 2 Required');
      expect(PlannerRules.publishProblem(_it()), isNull);
      expect(PlannerRules.publishProblem(const Itinerary()), isNotNull);
      expect(PlannerRules.publishProblem(Itinerary(days: [_day1()])), 'Pick the date of Day 1.');
      expect(TripChecklist.maxItems, 40);
    });

    test('tell line', () {
      expect(PlannerRules.tellLine(14, 31), 'Tell 14 joined and 31 interested');
      expect(PlannerRules.tellLine(0, 0), 'Nobody to tell yet');
    });
  });

  group('change list (twin of the gateway diff)', () {
    test('stop removed, moved, day added, stay changed, Plan B on', () {
      final a = _it();
      final d1 = PlannerRules.moveStop(PlannerRules.removeStop(a.days[0], 'a'), 'c', -1).copyWith(stay: const PlanStay(area: 'Paderu'));
      final d3 = a.days[2].copyWith(planB: const PlanB(on: true, note: 'Via Paderu'));
      final b = PlannerRules.addDay(a.copyWith(days: [d1, a.days[1], d3]))!;
      final kinds = PlannerRules.diff(a, b).map((c) => c.kind).toList();
      expect(kinds, containsAll(['stop_removed', 'stop_moved', 'stay_changed', 'planb_on', 'day_added']));
      expect(PlannerRules.diff(a, a), isEmpty);
    });
  });

  group('gateway answers', () {
    test('the planner view parses; redacted stays keep the area only', () {
      final raw = {
        'planner': {
          'ownerKind': 'club',
          'ownerId': 'crew1',
          'rideId': 'crd_0123456789abcdef',
          'title': 'Araku 3 days',
          'itinerary': {
            'startDate': '2026-12-19',
            'days': [
              {
                'n': 1,
                'kind': 'RIDE',
                'start': {'name': 'Vizag', 'at': '06:00'},
                'stops': [
                  {'id': 'a', 'kind': 'FUEL', 'name': 'Fuel', 'at': '07:00', 'waitMin': 10, 'km': 40},
                ],
                'stay': {'area': 'Araku town', 'exactHidden': true},
              },
              {'n': 2, 'kind': 'REST'},
            ],
          },
          'published': true,
          'rev': 3,
          'publishedRev': 3,
          'changes': [
            {'kind': 'stop_removed', 'day': 1, 'text': 'Day 1: Viewpoint removed'},
          ],
          'carry': [
            {'id': 'helmet', 'text': 'Helmet', 'required': true, 'category': 'gear'},
          ],
          'luggage': {'saddleL': 40, 'tankL': 10, 'backpack': 'small', 'pillionBag': true},
          'someDays': true,
          'me': {
            'role': 'rider',
            'inRide': false,
            'days': {'fromDay': 1, 'toDay': 1, 'joinStopId': 'start', 'leaveStopId': 'end'},
            'checks': {'helmet': true},
            'seenRev': 2,
          },
          'servedAt': 1,
        },
      };
      final owner = PlannerOwner(PlannerOwnerKind.club, 'crew1', 'crd_0123456789abcdef');
      final v = PlannerView.fromJson(jsonDecode(jsonEncode(raw)), owner)!;
      expect(v.itinerary!.days.length, 2);
      expect(v.itinerary!.days[0].stay!.area, 'Araku town');
      expect(v.itinerary!.days[0].stay!.name, '');
      expect(v.itinerary!.days[0].stay!.exactHidden, isTrue);
      expect(v.itinerary!.days[1].isRest, isTrue);
      expect(v.role, PlannerRole.rider);
      expect(v.canEdit, isFalse);
      expect(v.myDays!.toDay, 1);
      expect(v.myChecks['helmet'], isTrue);
      expect(v.unseenChanges, isTrue);
      expect(v.luggage!.saddleL, 40);
      expect(v.carry.single.carryCategory, CarryCategory.gear);
      expect(PlannerOwnerKind.parse('crew'), PlannerOwnerKind.club);
      expect(PlannerOwner.trip('TRP-1').path, '/planner/trip/TRP-1/TRP-1');
    });

    test('a trip view carries the day state; Start Day N', () {
      final s = TripSummary.fromJson({
        'tripId': 'TRP-1',
        'status': 'PLANNED',
        'days': {'count': 3, 'rideDays': 2, 'currentDay': 0, 'nextDay': 3, 'ran': [1]},
      });
      expect(s.days!.nextDay, 3);
      expect(TripDays.startLabel(s.days), 'Start Day 3');
      expect(TripDays.startLabel(TripSummary.fromJson({'tripId': 'TRP-2'}).days), 'Start ride');
      expect(TripSummary.fromJson(s.toJson()).days!.ran, [1]);
    });
  });

  group('templates match the gateway', () {
    test('trip_templates.json and TripTemplates list the same templates and carry items', () {
      final f = File('gateway/src/trip_templates.json');
      final j = jsonDecode(f.readAsStringSync()) as Map;
      final carry = j['carry'] as Map;
      expect(carry.keys.toSet(), TripTemplates.carryItems.keys.toSet());
      for (final e in carry.entries) {
        final c = TripTemplates.carryItems[e.key]!;
        final m = e.value as Map;
        expect(c.text, m['text'], reason: e.key);
        expect(c.required, m['required'] == true, reason: e.key);
        expect(c.category, m['category'], reason: e.key);
      }
      final ts = (j['templates'] as List).cast<Map>();
      expect(ts.map((t) => t['id']), TripTemplates.all.map((t) => t.id));
      for (final t in ts) {
        final d = TripTemplates.byId(t['id'] as String)!;
        expect(d.name, t['name']);
        expect(d.carry, (t['carry'] as List).cast<String>());
        final days = (t['days'] as List).cast<Map>();
        expect(d.days.length, days.length, reason: d.id);
        for (var i = 0; i < days.length; i++) {
          expect(d.days[i].kind.wire, days[i]['kind'], reason: '${d.id} day ${i + 1}');
          expect(d.days[i].startAt, days[i]['startAt'], reason: '${d.id} day ${i + 1}');
          expect(d.days[i].stops.map((s) => s.name), (days[i]['stops'] as List).map((s) => (s as Map)['name']), reason: '${d.id} day ${i + 1}');
        }
        expect(d.carryList().length, d.carry.length);
        expect(d.carryList().length, lessThanOrEqualTo(TripChecklist.maxItems));
      }
      final it = TripTemplates.byId('himalayan_week')!.itinerary(startDate: '2027-06-01');
      expect(it.days.length, lessThanOrEqualTo(PlannerLimits.days));
      expect(it.days.skip(1).first.start.name, isNotEmpty);
    });
  });

  group('offline copy', () {
    test('the itinerary and templates are read offline; ticks, days and seen wait in the queue', () {
      expect(OfflinePolicy.cacheableRead('/planner/trip/TRP-1/TRP-1'), isTrue);
      expect(OfflinePolicy.cacheableRead('/planner/club/crew1/crd_0123456789abcdef'), isTrue);
      expect(OfflinePolicy.cacheableRead('/planner/operator/op1/ot1'), isTrue);
      expect(OfflinePolicy.cacheableRead('/trip-templates'), isTrue);
      expect(OfflinePolicy.cacheableRead('/planner/mine'), isFalse);
      expect(OfflinePolicy.writeRule('PUT', '/planner/club/crew1/crd_0123456789abcdef/checks')!.merge, WriteMerge.lastWins);
      expect(OfflinePolicy.writeRule('PUT', '/planner/trip/TRP-1/TRP-1/days')!.coalesceKey, 'pdays:trip:TRP-1:TRP-1');
      expect(OfflinePolicy.writeRule('POST', '/planner/trip/TRP-1/TRP-1/seen'), isNotNull);
      // Host edits and publishing need the network (a change notice must not go out late).
      expect(OfflinePolicy.writeRule('PUT', '/planner/trip/TRP-1/TRP-1'), isNull);
      expect(OfflinePolicy.writeRule('POST', '/planner/trip/TRP-1/TRP-1/publish'), isNull);
      expect(OfflinePolicy.writeRule('POST', '/planner/trip/TRP-1/TRP-1/planb'), isNull);
    });

    test('the cached copy keeps the itinerary, carry list and my ticks (no carry id is a stripped key)', () {
      for (final id in TripTemplates.carryItems.keys) {
        expect(OfflinePolicy.sensitiveKeys, isNot(contains(id)), reason: id);
      }
      final raw = {
        'planner': {
          'title': 'Araku',
          'itinerary': {
            'startDate': '2026-12-19',
            'days': [
              {'n': 1, 'kind': 'RIDE', 'start': {'name': 'Vizag', 'at': '06:00'}, 'stops': [{'id': 'a', 'kind': 'FUEL', 'name': 'Fuel', 'at': '07:00'}], 'stay': {'area': 'Araku town'}},
            ],
          },
          'carry': [
            {'id': 'helmet', 'text': 'Helmet', 'required': true, 'category': 'gear'},
            {'id': 'medid', 'text': 'Medical ID filled in', 'auto': 'medical', 'category': 'medical'},
          ],
          'me': {'role': 'rider', 'inRide': true, 'checks': {'helmet': true, 'medid': true}},
        },
      };
      final cached = jsonDecode(jsonEncode(OfflinePolicy.stripSensitive(raw)));
      final v = PlannerView.fromJson(cached, PlannerOwner.trip('TRP-1'))!;
      expect(v.itinerary!.days.single.stops.single.name, 'Fuel');
      expect(v.carry.map((c) => c.id), ['helmet', 'medid']);
      expect(v.myChecks, {'helmet': true, 'medid': true});
    });
  });

  group('push routing', () {
    test('TRIP_PLAN_* are trip pushes; a club one opens the club ride, a trip one the trip page', () {
      expect(TripPush.types, containsAll(TripPush.plannerTypes));
      expect(PushRouting.knownTypes, containsAll(['TRIP_PLAN_CHANGED', 'TRIP_PLAN_B']));
      final club = PushRouting.routeFor('TRIP_PLAN_CHANGED', {'ownerKind': 'club', 'ownerId': 'crew1', 'crewId': 'crew1', 'rideId': 'crd_0123456789abcdef'});
      expect(club.destination, PushDestination.crewPoll);
      expect(club.rideId, 'crd_0123456789abcdef');
      final trip = PushRouting.routeFor('TRIP_PLAN_B', {'ownerKind': 'trip', 'ownerId': 'TRP-1', 'rideId': 'TRP-1', 'tripId': 'TRP-1'});
      expect(trip.destination, PushDestination.trip);
      expect(trip.tripId, 'TRP-1');
    });
  });
}
