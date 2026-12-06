// v3.62 negative scenarios, part E (20): upgrade from the pre-v3.62 one-per-phone storage, all stores at once, in the
// start-up order of main.dart (each store's start-up read and its useRider(<saved rider>) in the same frame).
//  * A saved signed-in rider: the old garage, commute places and privacy zones land under that rider, the old keys
//    go, the next rider sees none of it, and the first rider gets it back.
//  * Nobody signed in at the first start after the update: the old garage and places are never given to the next
//    rider (kept aside, not deleted). Privacy zones are different BY DESIGN (private_places_store.dart, AGENT_BOARD
//    2026-12-05: "old shared zones go to the first rider who signs in"; until then they keep protecting): the test
//    pins that documented behaviour. It conflicts with "not given to the next rider" in the scenario list: owner call.
//  * Notification history: there is no pre-v3.62 storage (the centre is new in v3.62 and was per rider from its first
//    commit, key `notif_inbox_v362_<rider>`), so there is nothing to migrate; the per-rider key is checked instead.
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/services/garage_service.dart';
import 'package:coroute_app/data/services/notification_inbox_store.dart';
import 'package:coroute_app/data/services/private_places_store.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _oldBike = '{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}';
const _oldPlaces = '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]';
const _zone = PrivatePlace(label: 'Home', lat: 17.40, lng: 78.40, radiusM: 500);

Map<String, Object> _oldStorage({String? savedRider}) => {
      AppConstants.keyUserId: ?savedRider,
      'coroute_garage_bikes_v1': [_oldBike],
      'coroute_garage_active_bike_id': 'bike_a',
      'commute_places_v1': _oldPlaces,
      PrivatePlacesStore.prefKey: PrivatePlaces.encode([_zone]),
    };

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await pumpEventQueue();
  }
}

/// The first start after the update: every store reads at once, then follows [rider] (null: signed out).
Future<(GarageService, SavedPlacesStore)> _start(String? rider) async {
  final garage = GarageService();
  garage.load().ignore();
  final places = SavedPlacesStore();
  PrivatePlacesStore.shared.load().ignore();
  if (rider != null) {
    garage.useRider(rider).ignore();
    places.useRider(rider).ignore();
    PrivatePlacesStore.shared.useRider(rider).ignore();
  }
  await _settle();
  return (garage, places);
}

Future<void> _signIn(String? rider, GarageService g, SavedPlacesStore p) async {
  await g.useRider(rider);
  await p.useRider(rider);
  await PrivatePlacesStore.shared.useRider(rider);
  await _settle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final zones = PrivatePlacesStore.shared;
  setUp(() {
    zones.resetForTest();
    NotificationInboxStore.shared.resetForTest();
  });
  tearDown(() {
    zones.resetForTest();
    NotificationInboxStore.shared.resetForTest();
  });

  test('saved signed-in rider: old garage, places and zones land under that rider; B sees none; A gets them back', () async {
    SharedPreferences.setMockInitialValues(_oldStorage(savedRider: 'rider_a'));
    final (garage, places) = await _start('rider_a');

    expect(garage.ownerId, 'rider_a');
    expect(garage.bikesNotifier.value.map((b) => b.id), ['bike_a']);
    expect(garage.activeBikeNotifier.value?.id, 'bike_a');
    expect(places.places.map((p) => p.id), ['p1']);
    expect(zones.places.map((z) => z.label), ['Home']);
    expect(zones.isNear(17.40, 78.40), isTrue);

    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1'), isNull, reason: 'old key removed after the copy');
    expect(sp.getString('commute_places_v1'), isNull);
    expect(sp.getString(PrivatePlacesStore.prefKey), isNull);
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_a'), hasLength(1));
    expect(sp.getString('commute_places_v1@rider_a'), isNotNull);

    // Rider B signs in on the same phone.
    await _signIn(null, garage, places);
    await _signIn('rider_b', garage, places);
    expect(garage.bikesNotifier.value, isEmpty);
    expect(places.places, isEmpty);
    expect(zones.places, isEmpty);
    expect(zones.isNear(17.40, 78.40), isFalse);

    // A again: all of it intact.
    await _signIn(null, garage, places);
    await _signIn('rider_a', garage, places);
    expect(garage.bikesNotifier.value.map((b) => b.id), ['bike_a']);
    expect(places.places.map((p) => p.id), ['p1']);
    expect(zones.places.map((z) => z.label), ['Home']);
    places.dispose();
  });

  test('saved rider, app restarted twice after the update: the data moves once and stays with that rider', () async {
    SharedPreferences.setMockInitialValues(_oldStorage(savedRider: 'rider_a'));
    final (g1, p1) = await _start('rider_a');
    p1.dispose();
    zones.resetForTest();
    final (g2, p2) = await _start('rider_a');
    expect(g2.bikesNotifier.value.map((b) => b.id), ['bike_a']);
    expect(p2.places.map((p) => p.id), ['p1'], reason: 'not lost on the second start (migration ran once)');
    expect(zones.places.map((z) => z.label), ['Home']);
    expect(g1.ownerId, 'rider_a');
    p2.dispose();
  });

  test('nobody signed in at the first start: the old garage and places are never given to the next rider', () async {
    SharedPreferences.setMockInitialValues(_oldStorage());
    final (garage, places) = await _start(null);
    await _signIn(null, garage, places);
    expect(garage.bikesNotifier.value, isEmpty, reason: 'signed out: nobody\'s garage shown');
    expect(places.places, isEmpty);

    await _signIn('rider_b', garage, places);
    expect(garage.bikesNotifier.value, isEmpty, reason: 'owner unknown: never given to rider_b');
    expect(garage.activeBikeNotifier.value, isNull);
    expect(places.places, isEmpty, reason: 'owner unknown: never given to rider_b');
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_b'), isNull);
    expect(sp.getString('commute_places_v1@rider_b'), isNull);
    expect(await GarageService.readActiveBike(), isNull, reason: 'the ride / fuel reader does not see it either');

    // The next start with rider_b saved as signed in: still not given.
    places.dispose();
    await sp.setString(AppConstants.keyUserId, 'rider_b');
    final (g2, p2) = await _start('rider_b');
    expect(g2.bikesNotifier.value, isEmpty);
    expect(p2.places, isEmpty);
    p2.dispose();
  });

  test('nobody signed in at the first start: privacy zones keep protecting, then go to the first rider (documented design)', () async {
    SharedPreferences.setMockInitialValues(_oldStorage());
    final (garage, places) = await _start(null);
    expect(zones.isNear(17.40, 78.40), isTrue, reason: 'not known yet: the old zones still hide the rider\'s home');
    await _signIn('rider_b', garage, places);
    // CONFLICT with scenario 20 ("not given to the next rider"): by the v3.62 design the old zones join the first
    // rider who signs in (a zone only hides track points; dropping it could expose the real owner's home).
    expect(zones.places.map((z) => z.label), ['Home']);
    await _signIn('rider_c', garage, places);
    expect(zones.places, isEmpty, reason: 'given once, to one rider only');
    places.dispose();
  });

  test('notification history: no pre-v3.62 storage to move; the per-rider history is never read for another rider', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'rider_a',
      'notif_inbox_v362_rider_a': jsonEncode({
        'log': [
          {'id': 'push:ev1', 'type': 'TRIP_REMINDER', 'title': 'Sunday ride', 'body': 'Starts in 1 hour', 'at': DateTime.now().millisecondsSinceEpoch, 'payload': {'eventId': 'ev1'}},
        ],
        'read': {},
      }),
    });
    final inbox = NotificationInboxStore.shared;
    await inbox.ensureLoaded('rider_b');
    expect(inbox.log, isEmpty);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('notif_inbox_v362_rider_a'), isNotNull, reason: 'A\'s own history is not touched by B');
  });
}
