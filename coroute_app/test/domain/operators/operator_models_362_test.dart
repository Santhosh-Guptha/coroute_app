// v3.62 operator trips: pure rules of the app side (parsers, the trip page state machine, push routing, categories).
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/operators/operator_models.dart';

int _in(int days) => DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch;

Map<String, Object?> tripJson({String? status, String window = 'OPEN', String depStatus = 'SCHEDULED', int seatsLeft = 5, String cancelReason = '', int weatherUntil = 0, String? meetPoint}) => {
      'trip': {
        'tripId': 'ot_0123456789abcdef',
        'title': 'Hampi heritage loop',
        'days': 3,
        'meetArea': 'Gachibowli area',
        'planner': {'kind': 'operator', 'ownerId': 'op_abc123', 'rideId': 'ot_0123456789abcdef'},
        'itinerary': [
          {
            'title': 'Day 1',
            'items': [
              {'time': '05:30', 'text': 'Meet and briefing'},
            ],
          },
        ],
        'arranged': ['Stay'],
        'notArranged': ['Fuel'],
        'roadCosts': [
          {'kind': 'fuel', 'label': 'Fuel', 'amount': 2100},
          {'kind': 'food', 'label': 'Lunch', 'amount': 600},
        ],
        'conditions': {'minLevel': 2, 'gear': true, 'papers': true, 'operatorBikes': true},
        'safety': {
          'regroups': [
            {'name': 'Kurnool', 'km': 215},
          ],
          'weatherNote': 'Decided by Thursday.',
        },
        'pillion': true,
      },
      'operator': {'operatorId': 'op_abc123', 'name': 'Ridgeway Moto Trails', 'verified': true, 'typeLabel': 'Tour operator'},
      'public': true,
      'departures': [
        {'rideId': 'or_0000000000000001', 'startsAt': _in(10), 'status': depStatus, 'seats': 15, 'seatsLeft': seatsLeft, 'pillionSeats': 2, 'pillionLeft': 1, 'window': window, 'cancelReason': cancelReason},
        {'rideId': 'or_0000000000000002', 'startsAt': _in(17), 'status': 'SCHEDULED', 'seats': 15, 'seatsLeft': 4, 'window': 'OPEN'},
      ],
      'selected': 'or_0000000000000001',
      'crew': {
        'lead': {'userId': 'u1', 'name': 'Imran', 'levelName': 'Road captain'},
        'backupLead': {'userId': 'u2', 'name': 'Trip lead', 'hidden': true},
      },
      'me': {'rideId': 'or_0000000000000001', 'status': status, 'window': window, 'meetPoint': meetPoint, 'weatherMoveUntil': weatherUntil},
      'going': {
        'count': 3,
        'names': ['Asha', 'Ravi'],
      },
    };

void main() {
  test('parses the trip page; road cost total; planner owner; crew short names', () {
    final p = OperatorTripPageData.fromJson(tripJson())!;
    expect(p.title, 'Hampi heritage loop');
    expect(p.operator.verified, isTrue);
    expect(p.roadCostTotal, 2700);
    expect(OperatorWords.amount(p.roadCostTotal), '2,700');
    expect(p.plannerOwnerId, 'op_abc123');
    expect(p.plannerRideId, 'ot_0123456789abcdef');
    expect(p.crew.lead!.name, 'Imran');
    expect(p.crew.backupLead!.hidden, isTrue);
    expect(p.otherDates.map((d) => d.rideId), ['or_0000000000000002']);
    expect(OperatorWords.arrangementsLine, 'The operator will share any trip arrangements with you directly.');
  });

  test('exact meet point only once IN', () {
    expect(OperatorTripPageData.fromJson(tripJson(status: 'ASKED', meetPoint: 'Gate 2'))!.me.meetPoint, isNull);
    expect(OperatorTripPageData.fromJson(tripJson(status: 'IN', meetPoint: 'Gate 2'))!.me.meetPoint, 'Gate 2');
  });

  test('state machine: open, early, not open, full, requested, confirmed, waitlist, held, declined, weather, cancelled', () {
    OperatorTripState s(Map<String, Object?> j) => OperatorTripRules.stateOf(OperatorTripPageData.fromJson(j)!);
    expect(s(tripJson()), OperatorTripState.open);
    expect(s(tripJson(window: 'EARLY')), OperatorTripState.early);
    expect(s(tripJson(window: 'NOT_OPEN')), OperatorTripState.notOpen);
    expect(s(tripJson(seatsLeft: 0)), OperatorTripState.full);
    expect(s(tripJson(status: 'ASKED')), OperatorTripState.requested);
    expect(s(tripJson(status: 'IN')), OperatorTripState.confirmed);
    expect(s(tripJson(status: 'WAITLIST')), OperatorTripState.waitlist);
    expect(s(tripJson(status: 'HOLD')), OperatorTripState.held);
    expect(s(tripJson(status: 'DECLINED')), OperatorTripState.declined);
    expect(s(tripJson(status: 'CANCELLED', depStatus: 'CANCELLED', cancelReason: 'weather', weatherUntil: _in(1))), OperatorTripState.weatherCancelled);
    expect(s(tripJson(status: 'CANCELLED', depStatus: 'CANCELLED', cancelReason: 'road_closed')), OperatorTripState.cancelled);
    expect(s(tripJson(status: 'IN', depStatus: 'LIVE')), OperatorTripState.live);
    final paused = tripJson()..['public'] = false;
    expect(s(paused), OperatorTripState.paused);
  });

  test('actions: request, waitlist, move, one-tap move after weather', () {
    List<String> a(Map<String, Object?> j) {
      final p = OperatorTripPageData.fromJson(j)!;
      return OperatorTripRules.actions(p, OperatorTripRules.stateOf(p)).map((x) => x.$1).toList();
    }

    expect(a(tripJson()), ['op_ask']);
    expect(a(tripJson(seatsLeft: 0)), ['op_waitlist']);
    expect(a(tripJson(status: 'IN')), ['op_move', 'op_leave']);
    expect(a(tripJson(status: 'HOLD')), ['op_take', 'op_leave']);
    expect(a(tripJson(status: 'CANCELLED', depStatus: 'CANCELLED', cancelReason: 'weather', weatherUntil: _in(1))), ['op_move_now']);
  });

  test('no money words in the fixed lines', () {
    final words = RegExp(r'\b(price|fee|fees|pay|payment|book|buy)\b|₹', caseSensitive: false);
    for (final s in [OperatorWords.arrangementsLine, OperatorWords.nothingCollected, OperatorWords.roadCostFootnote, ...OperatorWords.reportReasons.values]) {
      expect(words.hasMatch(s), isFalse, reason: s);
    }
  });

  test('business page: facts without SOS counts', () {
    final p = OperatorPageData.fromJson({
      'operator': {'operatorId': 'op_abc123', 'name': 'Ridgeway', 'verified': true},
      'facts': {
        'tripsRun': 12,
        'ridersHosted': 140,
        'kudos': 40,
        'followers': 90,
        'tags': [
          {'id': 'clear_briefings', 'label': 'Clear briefings', 'count': 9},
        ],
        'process': [
          {'label': 'Lead and sweeper on every trip', 'source': 'From the riding roles', 'have': 12, 'of': 12},
        ],
      },
      'upcoming': [
        {
          'tripId': 'ot_0123456789abcdef',
          'title': 'Hampi',
          'startsAt': _in(5),
          'lead': {'userId': 'u1', 'name': 'Imran'},
        },
      ],
      'me': {'following': true},
    })!;
    expect(p.tripsRun, 12);
    expect(p.following, isTrue);
    expect(p.upcoming.single.lead!.name, 'Imran');
    expect(OperatorWords.noSosCounts, contains('never show SOS'));
  });

  test('push routing: rider pushes open the trip, staff pushes Operator mode, hand-over the live ride', () {
    final r = PushRouting.routeFor('OPERATOR_SEAT_DECIDED', {'tripId': 'ot_0123456789abcdef', 'rideId': 'or_0000000000000001'});
    expect(r.destination, PushDestination.operator);
    expect(r.tripId, 'ot_0123456789abcdef');
    expect(r.rideId, 'or_0000000000000001');
    final staff = PushRouting.routeFor('OPERATOR_OPS_ALERT', {'operatorId': 'op_abc12345', 'rideId': 'or_0000000000000001', 'alertId': 'a1'});
    expect(staff.destination, PushDestination.operator);
    expect(staff.operatorId, 'op_abc12345');
    expect(staff.tripId, isNull);
    expect(PushRouting.routeFor('OPERATOR_LEAD_HANDOVER', {'rideId': 'or_0000000000000001'}).destination, PushDestination.liveRide);
    expect(PushRouting.routeFor('OPERATOR_TRIP_CHANGED', {'tripId': '../x'}).destination, PushDestination.home);
    // v3.62 pillion consent: the operator ask / answer opens the operator trip page; crew pillion pushes are unchanged.
    for (final t in ['PILLION_ASK', 'PILLION_ANSWER']) {
      final op = PushRouting.routeFor(t, {'tripId': 'ot_0123456789abcdef', 'rideId': 'or_0000000000000001', 'kind': 'operator'});
      expect(op.destination, PushDestination.operator, reason: t);
      expect(op.tripId, 'ot_0123456789abcdef');
      expect(op.rideId, 'or_0000000000000001');
    }
    expect(PushRouting.routeFor('PILLION_ASK', {'crewId': 'crew_1234567890ab', 'rideId': 'crd_0123456789abcdef'}).destination, isNot(PushDestination.operator));
    expect(PushRouting.routeFor('PILLION_ASK', {'tripId': '../x'}).destination, isNot(PushDestination.operator));
    for (final t in PushRouting.operatorTypes) {
      expect(PushRouting.knownTypes.contains(t), isTrue, reason: t);
    }
    expect(NotificationCategories.categoryOf('OPERATOR_OPS_ALERT'), 'rides');
    expect(NotificationCategories.categoryOf('OPERATOR_NEW_TRIP'), 'community');
  });

  test('staff models: roster carries a Medical ID count only; SOS view lists what the gateway sent', () {
    final r = OperatorRoster.fromJson({
      'riders': [
        {'userId': 'u1', 'name': 'Imran', 'role': 'LEAD', 'staff': true, 'checkin': 'here'},
      ],
      'here': 1,
      'notYet': 0,
      'medical': {'have': 3, 'of': 8, 'line': 'Optional.'},
    });
    expect(r.medicalHave, 3);
    expect(r.medicalOf, 8);
    final v = OperatorSosView.fromJson({
      'rider': 'Asha',
      'emergencyContact': {'name': 'Home', 'phone': '+919000000077'},
      'medical': {'bloodGroup': 'B+'},
      'notice': 'Logged.',
    });
    expect(v.contactPhone, '+919000000077');
    expect(v.medical.single.$2, 'B+');
  });
}
