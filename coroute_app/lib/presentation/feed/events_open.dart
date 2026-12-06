import 'package:flutter/material.dart';

import '../../domain/events/event_card.dart';
import '../club_rides/club_ride_page.dart';

// v3.62 Upcoming trips (owner, 6 Dec 2026): how the app opens an EventCard. Community rides open the club ride page;
// other sources (agent D's operator trips: `open.type == 'operatorTrip'`) register their own opener once at start-up:
//   EventOpeners.register('operatorTrip', (context, card) => OperatorTripPage.open(context, ...));
// so nobody edits this file to plug in.

typedef EventOpener = Future<void> Function(BuildContext context, EventCard card);

class EventOpeners {
  EventOpeners._();
  static final Map<String, EventOpener> _byType = {};

  static void register(String type, EventOpener opener) => _byType[type] = opener;
  static void unregister(String type) => _byType.remove(type);
  static bool canOpen(EventCard card) => card.openType == 'clubRide' || _byType.containsKey(card.openType);

  static Future<void> open(BuildContext context, EventCard card) async {
    final custom = _byType[card.openType];
    if (custom != null) return custom(context, card);
    if (card.openType == 'clubRide' && card.crewId.isNotEmpty && card.rideId.isNotEmpty) {
      return ClubRidePage.open(context, card.crewId, card.rideId);
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('This trip opens in a newer version of CoRoute.')));
  }
}
