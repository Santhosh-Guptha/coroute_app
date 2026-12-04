// v3.62 QA (privacy): privacy zones were one list for the phone, so a second rider saw (and used) the first rider's
// zones, which show where that rider lives. They are now kept per rider; the one store everything reads (track
// recorder, road data, share cards, ride map) always holds the signed-in rider's zones; the old list is never dropped.
import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/services/private_places_store.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _home = PrivatePlace(label: 'Home', lat: 17.40, lng: 78.40, radiusM: 500);
const _work = PrivatePlace(label: 'Work', lat: 17.50, lng: 78.50, radiusM: 300);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = PrivatePlacesStore.shared;
  setUp(store.resetForTest);
  tearDown(store.resetForTest);

  test('each rider has their own zones; isNear and places follow the signed-in rider', () async {
    SharedPreferences.setMockInitialValues({});
    await store.useRider('rider_a');
    expect(await store.add(_home), isTrue);
    expect(store.isNear(17.40, 78.40), isTrue);

    await store.useRider(null);
    expect(store.places, isEmpty, reason: 'signed out: nobody\'s zones are shown');

    await store.useRider('rider_b');
    expect(store.places, isEmpty, reason: 'B never sees A\'s home');
    expect(store.isNear(17.40, 78.40), isFalse);
    expect(await store.add(_work), isTrue);

    await store.useRider('rider_a');
    expect(store.places.map((p) => p.label), ['Home'], reason: 'A keeps every zone (never fewer)');
    expect(store.isNear(17.40, 78.40), isTrue);
    expect(store.zones, [(17.40, 78.40)]);
    await store.useRider('rider_b');
    expect(store.places.map((p) => p.label), ['Work']);
  });

  test('the old one-per-phone list goes to the rider signed in at start', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserId: 'rider_a', PrivatePlacesStore.prefKey: PrivatePlaces.encode([_home])});
    await store.load();
    expect(store.places.map((p) => p.label), ['Home']);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString(PrivatePlacesStore.prefKey), isNull);
    await store.useRider('rider_b');
    expect(store.places, isEmpty);
  });

  test('signed out at start: the old list stays protecting, then goes to the first rider who signs in (never dropped)', () async {
    SharedPreferences.setMockInitialValues({PrivatePlacesStore.prefKey: PrivatePlaces.encode([_home])});
    await store.load();
    expect(store.isNear(17.40, 78.40), isTrue, reason: 'not known yet: the old zones still apply');
    await store.useRider('rider_b');
    expect(store.places.map((p) => p.label), ['Home']);
    await store.useRider('rider_c');
    expect(store.places, isEmpty, reason: 'given once, to one rider');
  });

  test('the old list joins a rider\'s own zones (never fewer)', () async {
    SharedPreferences.setMockInitialValues({
      '${PrivatePlacesStore.prefKey}@rider_a': PrivatePlaces.encode([_work]),
      PrivatePlacesStore.prefKey: PrivatePlaces.encode([_home]),
    });
    await store.useRider('rider_a');
    expect(store.places.map((p) => p.label).toSet(), {'Home', 'Work'});
  });
}
