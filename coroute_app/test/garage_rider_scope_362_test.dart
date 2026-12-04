// v3.62 QA (privacy): the garage is kept per rider. On one phone the captain filled "Complete your bike", signed
// out, the rookie signed in: the rookie's profile showed the captain's Honda and the app uploaded it to the rookie's
// account (GarageBinding shared the summary of the garage still loaded). Now each rider has their own garage, the
// lists empty at once on a switch, and nothing of one rider's bike is sent while another rider is signed in.
import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/garage_binding.dart';
import 'package:coroute_app/data/services/garage_service.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/domain/commute/saved_places.dart';
import 'package:coroute_app/domain/garage/bike_profile.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shine = BikeProfile(
  id: 'bike_a',
  name: 'Honda Shine',
  make: 'Honda',
  model: 'Shine',
  engineCc: 125,
  colour: 'Black',
  tankCapacityL: 10,
  reserveCapacityL: 1,
  expectedMileageKmL: 55,
);

class _FakeAuth extends AuthService {
  _FakeAuth(super.api);

  String? user;
  bool loading = false;
  Map<String, dynamic>? server;
  final List<(String?, Map<String, Object>)> synced = [];

  @override
  String? get currentUserId => user;
  @override
  bool get isLoading => loading;
  @override
  Map<String, dynamic>? get bikeOnServer => server;
  @override
  Future<bool> syncBikeSummary(Map<String, Object> summary) async {
    synced.add((user, summary));
    return true;
  }

  void signIn(String id, Map<String, dynamic> serverBike) {
    user = id;
    server = serverBike;
    notifyListeners();
  }

  void leave() {
    user = null;
    server = null;
    notifyListeners();
  }
}

const _noBike = <String, dynamic>{'bikeModel': '', 'bikeCc': 0, 'bikeColour': ''};

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _FakeAuth newAuth() => _FakeAuth(ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage()));

  test('sign-out A, sign-in B: no A garage and no upload of A\'s bike; A gets their garage back', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = newAuth();
    await _settle(); // the base class read the (empty) saved session
    final g = GarageService();
    final binding = GarageBinding(g, auth: auth);
    auth.signIn('rider_a', _noBike);
    await _settle();
    expect(g.ownerId, 'rider_a');
    expect(await g.saveBike(_shine), isTrue);
    await _settle();
    expect(auth.synced.where((s) => s.$1 == 'rider_a'), isNotEmpty, reason: 'A\'s own bike goes to A');

    auth.leave();
    expect(g.activeBikeNotifier.value, isNull, reason: 'cleared at once, before any read');
    await _settle();
    expect(g.bikesNotifier.value, isEmpty);

    auth.synced.clear();
    auth.signIn('rider_b', _noBike);
    await _settle();
    expect(g.ownerId, 'rider_b');
    expect(g.isLoaded, isTrue);
    expect(g.bikesNotifier.value, isEmpty, reason: 'B never sees A\'s garage');
    expect(g.activeBikeNotifier.value, isNull);
    expect(auth.synced.where((s) => s.$2['bikeModel'] == 'Honda Shine' || '${s.$2['bikeModel']}'.contains('Shine')), isEmpty,
        reason: 'A\'s bike is never uploaded to B');

    auth.leave();
    await _settle();
    auth.signIn('rider_a', {'bikeModel': 'Honda Shine', 'bikeCc': 125, 'bikeColour': 'Black'});
    await _settle();
    expect(g.ownerId, 'rider_a');
    expect(g.activeBikeNotifier.value?.id, 'bike_a', reason: 'A\'s garage (odometer, service, notes) stays on the phone for A');
    binding.dispose();
  });

  test('switching straight from A to B (session ended, other rider) never uploads A\'s bike', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = newAuth();
    await _settle();
    final g = GarageService();
    final binding = GarageBinding(g, auth: auth);
    auth.signIn('rider_a', _noBike);
    await _settle();
    await g.saveBike(_shine);
    await _settle();
    auth.synced.clear();
    auth.signIn('rider_b', _noBike);
    expect(g.activeBikeNotifier.value, isNull);
    await _settle();
    expect(g.bikesNotifier.value, isEmpty);
    expect(auth.synced, isEmpty);
    binding.dispose();
  });

  test('the old one-per-phone garage moves to the rider signed in, once', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'rider_a',
      'coroute_garage_bikes_v1': ['{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}'],
      'coroute_garage_active_bike_id': 'bike_a',
    });
    final g = GarageService();
    await g.load();
    expect(g.ownerId, 'rider_a');
    expect(g.activeBikeNotifier.value?.id, 'bike_a');
    expect((await GarageService.readActiveBike())?.id, 'bike_a');
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1'), isNull);
    await g.useRider('rider_b');
    expect(g.bikesNotifier.value, isEmpty);
    await sp.setString(AppConstants.keyUserId, 'rider_b');
    expect(await GarageService.readActiveBike(), isNull, reason: 'the static reader follows the signed-in rider');
  });


  // v3.62 review: an old garage whose owner is unknown (nobody signed in at the start-up after the update) is never
  // given to anyone, also not after a restart with another rider signed in; it is not deleted either (not copied).
  test('an old garage found while signed out at start is never given to a later rider', () async {
    SharedPreferences.setMockInitialValues({
      'coroute_garage_bikes_v1': ['{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}'],
      'coroute_garage_active_bike_id': 'bike_a',
    });
    final g = GarageService();
    await g.useRider(null);
    expect(g.bikesNotifier.value, isEmpty, reason: 'signed out: no garage');
    await g.useRider('rider_b');
    expect(g.bikesNotifier.value, isEmpty);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_b'), isNull);
    // The next app start, rider_b signed in.
    await sp.setString(AppConstants.keyUserId, 'rider_b');
    final g2 = GarageService();
    g2.load().ignore();
    await g2.useRider('rider_b');
    await _settle();
    expect(g2.bikesNotifier.value, isEmpty);
    expect(await GarageService.readActiveBike(), isNull);
  });

  // v3.62 review: signed out at start, the binding only calls load() (no useRider): the plain keys are then the
  // garage read, so the old garage (owner unknown) must not be shown, used for fuel / the ride, or read back.
  test('signed out at start, load() only: the unowned old garage is moved aside, never loaded', () async {
    SharedPreferences.setMockInitialValues({
      'coroute_garage_bikes_v1': ['{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}'],
      'coroute_garage_active_bike_id': 'bike_a',
    });
    final g = GarageService();
    await g.load();
    expect(g.bikesNotifier.value, isEmpty);
    expect(g.activeBikeNotifier.value, isNull);
    expect(await GarageService.readActiveBike(), isNull);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1'), isNull);
    expect(sp.getStringList('coroute_garage_bikes_v1_unowned'), hasLength(1), reason: 'kept (not deleted), read by nothing');
  });

  // v3.62 review: the exact start-up race (GarageBinding: load() and useRider(<saved rider>) in the same frame). The
  // useRider read used to see "rider set" and delete the old garage without copying it.
  test('load() then useRider(saved rider) at once keeps the old garage (moved to that rider)', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'rider_a',
      'coroute_garage_bikes_v1': ['{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}'],
      'coroute_garage_active_bike_id': 'bike_a',
    });
    final g = GarageService();
    g.load().ignore();
    g.useRider('rider_a').ignore();
    await _settle();
    expect(g.isLoaded, isTrue);
    expect(g.bikesNotifier.value.map((b) => b.id), ['bike_a']);
    expect(g.activeBikeNotifier.value?.id, 'bike_a');
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_a'), hasLength(1));
    expect(sp.getStringList('coroute_garage_bikes_v1'), isNull, reason: 'deleted only after the copy');
  });

  test('at start-up the old garage goes to the saved rider, never to another rider named first', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserId: 'rider_a',
      'coroute_garage_bikes_v1': ['{"id":"bike_a","name":"Honda Shine","make":"Honda","model":"Shine"}'],
    });
    final g = GarageService();
    g.load().ignore();
    g.useRider('rider_b').ignore();
    await _settle();
    expect(g.bikesNotifier.value, isEmpty, reason: 'rider_b never gets rider_a\'s garage');
    final sp = await SharedPreferences.getInstance();
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_a'), hasLength(1), reason: 'kept for rider_a');
    expect(sp.getStringList('coroute_garage_bikes_v1@rider_b'), isNull);
  });

  // v3.62 QA: the sign-out scan found the same leak for saved places (home / work and their reminders).
  test('saved places follow the signed-in rider; another rider never sees them', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserId: 'rider_a', 'commute_places_v1': '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]'});
    final store = SavedPlacesStore();
    await _settle();
    expect(store.places.map((p) => p.id), ['p1'], reason: 'the old list moves to the rider signed in at start');
    await store.useRider('rider_b');
    expect(store.places, isEmpty);
    expect(await store.put(const SavedPlace(id: 'p2', label: 'Office', kind: SavedPlaceKind.office, lat: 17.5, lng: 78.5)), isNull);
    await store.useRider(null);
    expect(store.places, isEmpty, reason: 'signed out: none');
    await store.useRider('rider_a');
    expect(store.places.map((p) => p.id), ['p1']);
    await store.useRider('rider_b');
    expect(store.places.map((p) => p.id), ['p2']);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('commute_places_v1'), isNull);
    store.dispose();
  });

  test('an old list found while signed out at start is never given to a later rider (also after a restart)', () async {
    SharedPreferences.setMockInitialValues({'commute_places_v1': '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]'});
    final store = SavedPlacesStore();
    await _settle();
    expect(store.places, isEmpty);
    await store.useRider('rider_b');
    expect(store.places, isEmpty);
    store.dispose();
    final sp = await SharedPreferences.getInstance();
    await sp.setString(AppConstants.keyUserId, 'rider_b');
    final next = SavedPlacesStore();
    next.useRider('rider_b').ignore();
    await _settle();
    expect(next.places, isEmpty);
    expect(sp.getString('commute_places_v1@rider_b'), isNull);
    next.dispose();
  });

  // v3.62 review: the exact start-up race (main.dart creates the store and calls useRider in the same frame). The
  // useRider read used to see "rider set" and delete the old list without copying it (places wiped on update).
  test('saved places: constructor then useRider(saved rider) at once keeps the old list', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserId: 'rider_a', 'commute_places_v1': '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]'});
    final store = SavedPlacesStore();
    store.useRider('rider_a').ignore();
    await _settle();
    expect(store.places.map((p) => p.id), ['p1']);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('commute_places_v1@rider_a'), contains('"p1"'));
    expect(sp.getString('commute_places_v1'), isNull, reason: 'deleted only after the copy');
    store.dispose();
  });

  test('saved places: at start-up the old list goes to the saved rider, never to another rider named first', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserId: 'rider_a', 'commute_places_v1': '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]'});
    final store = SavedPlacesStore();
    store.useRider('rider_b').ignore();
    await _settle();
    expect(store.places, isEmpty);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('commute_places_v1@rider_a'), contains('"p1"'));
    expect(sp.getString('commute_places_v1@rider_b'), isNull);
    store.dispose();
  });

  // v3.62 review (privacy): commute reminders are OS-scheduled; sign-out cancels the whole id range (4820-4883).
  test('commute reminders: the sign-out cancel covers every reminder id; a signed-out store cancels them too', () async {
    final cancelled = <List<int>>[];
    final real = SavedPlacesStore.cancelReminders;
    SavedPlacesStore.cancelReminders = (ids) async => cancelled.add(ids.toList());
    addTearDown(() => SavedPlacesStore.cancelReminders = real);
    await SavedPlacesStore.cancelAllReminders();
    expect(cancelled.single, [for (var i = 4820; i <= 4883; i++) i]);

    SharedPreferences.setMockInitialValues({AppConstants.keyUserId: 'rider_a', 'commute_places_v1@rider_a': '[{"id":"p1","label":"Home","kind":"home","lat":17.4,"lng":78.4}]'});
    final store = SavedPlacesStore();
    await _settle();
    expect(store.places, hasLength(1));
    cancelled.clear();
    await store.useRider(null);
    await _settle();
    expect(store.places, isEmpty);
    expect(cancelled, isNotEmpty);
    expect(cancelled.last, hasLength(64));
    store.dispose();
  });
}
