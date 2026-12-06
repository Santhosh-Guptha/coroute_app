import '../feed/events_open.dart';
import 'operator_trip_page.dart';

/// v3.62: agent C's Events list opens operator trips (`open.type == 'operatorTrip'`, card from the gateway's
/// event source 'operator': tripId, rideId, operatorId) with [OperatorTripPage]. Called once from main().
void registerOperatorOpeners() {
  EventOpeners.register('operatorTrip', (context, card) {
    final tripId = (card.open['tripId'] ?? '').toString();
    final rideId = (card.open['rideId'] ?? '').toString();
    if (!RegExp(r'^ot_[a-f0-9]{8,32}$').hasMatch(tripId)) return Future<void>.value();
    return OperatorTripPage.open(context, tripId, rideId: rideId.isEmpty ? null : rideId);
  });
}
