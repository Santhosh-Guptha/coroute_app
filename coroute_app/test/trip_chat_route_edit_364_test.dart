import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/chat/chat_rules.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';

// v3.64 planned trips round 2: trip chat (badges, access, message actions) and route editing (lib/domain).
void main() {
  test('trip summary reads the chat fields; access and badge', () {
    final s = TripSummary.fromJson({'tripId': 'TRP-ABCD2345', 'name': 'Ride', 'chatId': 'tc_abcd2345', 'chatUnread': 12, 'chatCanSend': true});
    expect(s.chatId, 'tc_abcd2345');
    expect(s.chatAccess, TripChatAccess.write);
    expect(TripPlanRules.chatBadge(s.chatUnread), '9+');
    expect(TripPlanRules.chatBadge(3), '3');
    expect(TripPlanRules.chatBadge(0), '');
    final read = TripSummary.fromJson({'tripId': 'TRP-ABCD2345', 'chatId': 'tc_abcd2345', 'chatCanSend': false});
    expect(read.chatAccess, TripChatAccess.read);
    expect(TripSummary.fromJson({'tripId': 'TRP-ABCD2345', 'chatId': 'evil'}).chatAccess, TripChatAccess.none);
    expect(s.copyWith(chatUnread: 0).chatUnread, 0);
    expect(TripSummary.fromJson(s.toJson()).chatId, 'tc_abcd2345');
    expect(TripPlanRules.chatIdOf('TRP-ABCD2345'), 'tc_abcd2345');
    expect(TripPlanRules.chatIdOf('g1'), '');
  });

  test('chat message actions and closed lines', () {
    expect(ChatRules.actionsFor(mine: true, kind: 'trip'), {ChatMsgAction.copy, ChatMsgAction.delete});
    expect(ChatRules.actionsFor(mine: false, kind: 'trip'), {ChatMsgAction.copy, ChatMsgAction.report});
    expect(ChatRules.actionsFor(mine: false, kind: 'trip', canModerate: true), {ChatMsgAction.copy, ChatMsgAction.delete, ChatMsgAction.report});
    expect(ChatRules.actionsFor(mine: false, kind: 'dm'), {ChatMsgAction.copy});
    expect(ChatRules.actionsFor(mine: false, kind: 'dm', canModerate: true), {ChatMsgAction.copy}, reason: 'moderation is for trip chats only');
    expect(ChatRules.actionsFor(mine: true, kind: 'trip', pending: true), isEmpty);
    expect(ChatRules.isGroup('trip'), isTrue);
    expect(ChatRules.isGroup('dm'), isFalse);
    expect(ChatRules.closedLine(canSend: true, reason: 'NOT_GOING'), isNull);
    expect(ChatRules.closedLine(canSend: false, reason: 'NOT_GOING'), contains('going'));
    expect(ChatRules.closedLine(canSend: false, reason: 'TRIP_OVER'), contains('read only'));
    expect(chatReportReasons.keys, containsAll(['SPAM', 'ABUSE', 'UNSAFE', 'OTHER']));
  });

  test('trip detail places for route editing', () {
    final d = TripDetail.fromJson({
      'tripId': 'TRP-ABCD2345',
      'start': {'lat': 17.44, 'lng': 78.35, 'name': 'Gachibowli'},
      'destination': {'lat': 17.24, 'lng': 77.86, 'name': 'Ananthagiri'},
      'stops': [
        {'lat': 17.3, 'lng': 78.1, 'name': 'Chevella', 'category': 'food'},
        {'name': 'Name only'},
      ],
      'meetingPoint': {'lat': 0, 'lng': 0, 'name': 'Nowhere'},
    });
    expect(d.startPlace!.name, 'Gachibowli');
    expect(d.destinationPlace!.lat, 17.24);
    expect(d.stopPlaces.length, 1, reason: 'a stop without a position is not editable');
    expect(d.stopPlaces.first.category, 'FOOD');
    expect(d.meetingPlace, isNull, reason: '0,0 is no position');
    expect(d.stops, ['Chevella', 'Name only'], reason: 'the names list is unchanged');
  });

  test('route edit checks and patch', () {
    const a = TripPlace(lat: 17.44, lng: 78.35, name: 'A');
    const b = TripPlace(lat: 17.24, lng: 77.86, name: 'B');
    expect(TripPlanRules.routeEditError(start: a, destination: b, roundTrip: false), isNull);
    expect(TripPlanRules.routeEditError(start: a, roundTrip: true), isNull, reason: 'a round trip from the start needs no destination');
    expect(TripPlanRules.routeEditError(start: a, roundTrip: false), contains('destination'));
    expect(TripPlanRules.routeEditError(start: const TripPlace(lat: 99, lng: 0), destination: b, roundTrip: false), contains('start'));
    expect(TripPlanRules.routeEditError(start: a, destination: b, roundTrip: false, stops: List.filled(21, a)), contains('20'));
    final p = TripPlanRules.routeEditPatch(start: a, destination: b, stops: const [TripPlace(lat: 17.3, lng: 78.1, name: 'S', category: 'FOOD')], roundTrip: true, polyline: 'abc~1', durationS: 900, name: ' New name ');
    expect(p['name'], 'New name');
    expect((p['start'] as Map)['name'], 'A');
    expect((p['stops'] as List).single, {'lat': 17.3, 'lng': 78.1, 'name': 'S', 'category': 'FOOD'});
    expect(p['roundTrip'], isTrue);
    expect(p['polyline'], 'abc~1');
    expect(p['durationS'], 900);
    final bad = TripPlanRules.routeEditPatch(start: a, destination: b, roundTrip: false, polyline: 'has space', durationS: 900);
    expect(bad.containsKey('polyline'), isFalse);
    expect(bad.containsKey('durationS'), isFalse);
    expect(bad.containsKey('name'), isFalse);
  });

  test('TRIP_CHAT push opens the trip (no buttons)', () {
    final i = TripPush.parse('TRIP_CHAT', {'tripId': 'TRP-ABCD2345', 'action': 'join'});
    expect(i, isNotNull);
    expect(i!.tripId, 'TRP-ABCD2345');
    expect(i.action, isNull);
  });
}
