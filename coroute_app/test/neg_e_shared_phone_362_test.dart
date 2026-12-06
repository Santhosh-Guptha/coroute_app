// v3.62 negative scenarios, part E (11): one phone, two riders, end to end. Rider A fills the garage, saved places
// (with leave-time reminders), privacy zones, notification history and "Who sees what"; signs out; rider B signs in:
// none of A's data is visible to B and nothing of A's is uploaded to B's account; A signs back in: A's garage, places
// and zones are intact. Notification history is deleted at sign-out BY DESIGN (privacy policy: 14 days per rider,
// deleted at sign-out), so for A it is checked as cleared, not as intact.
// The sign-in wiring is mirrored from main.dart (SavedPlacesStore / PrivatePlacesStore follow AuthService) and
// push_router_host.dart (NotificationInboxStore.clearFor(before) + ensureLoaded(uid)); GarageBinding is the real one.
// Single-piece tests: garage_rider_scope_362_test.dart, privacy_zones_rider_scope_362_test.dart.
import 'dart:async';

import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/garage_binding.dart';
import 'package:coroute_app/data/services/garage_service.dart';
import 'package:coroute_app/data/services/notification_inbox_store.dart';
import 'package:coroute_app/data/services/private_places_store.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/domain/commute/saved_places.dart';
import 'package:coroute_app/domain/garage/bike_profile.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bikeA = BikeProfile(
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
const _homeA = SavedPlace(id: 'pa_home', label: 'Home', kind: SavedPlaceKind.home, lat: 17.40, lng: 78.40);
const _zoneA = PrivatePlace(label: 'Home', lat: 17.40, lng: 78.40, radiusM: 500);
const _noBike = <String, dynamic>{'bikeModel': '', 'bikeCc': 0, 'bikeColour': ''};

/// The sign-in state as the stores read it, and every bike summary uploaded with the rider signed in at that moment.
class _Auth extends AuthService {
  _Auth(super.api);
  String? user;
  Map<String, dynamic>? server;
  final List<(String?, Map<String, Object>)> synced = [];

  @override
  String? get currentUserId => user;
  @override
  bool get isLoading => false;
  @override
  Map<String, dynamic>? get bikeOnServer => server;
  @override
  Future<bool> syncBikeSummary(Map<String, Object> summary) async {
    synced.add((user, summary));
    return true;
  }

  void signIn(String id, Map<String, dynamic> bike) {
    user = id;
    server = bike;
    notifyListeners();
  }

  void leave() {
    user = null;
    server = null;
    notifyListeners();
  }
}

/// The gateway as FriendsService sees it: whose token is on the phone, and every PATCH with the rider it went as.
class _SwitchApi extends ApiClient {
  _SwitchApi() : super(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage());

  String? user;
  final List<(String?, String, Map<String, Object?>)> patches = [];
  final List<Completer<void>> patchGates = [];
  bool holdPatches = false;
  Completer<void>? profileGate;

  void switchTo(String? u) {
    user = u;
    notifyListeners();
  }

  @override
  bool get hasToken => user != null;

  @override
  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) async {
    if (path.startsWith('/me/profile')) {
      final asked = user;
      final gate = profileGate;
      if (gate != null) await gate.future;
      return {
        'ok': true,
        'profile': {'username': '${asked}_name', 'name': asked, 'publicLeaderboard': false, 'discoverable': true},
      };
    }
    return {'ok': true, 'friends': [], 'incoming': [], 'outgoing': [], 'blocked': []};
  }

  @override
  Future<dynamic> patch(String path, Object? body) async {
    patches.add((user, path, Map<String, Object?>.from(body as Map)));
    if (holdPatches) {
      final c = Completer<void>();
      patchGates.add(c);
      await c.future;
    }
    return {'ok': true};
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final zones = PrivatePlacesStore.shared;
  final inbox = NotificationInboxStore.shared;
  late Future<void> Function(Iterable<int>) realCancel;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    zones.resetForTest();
    inbox.resetForTest();
    realCancel = SavedPlacesStore.cancelReminders;
  });
  tearDown(() {
    zones.resetForTest();
    inbox.resetForTest();
    SavedPlacesStore.cancelReminders = realCancel;
  });

  test('A fills everything, signs out; B sees none of it and nothing of A is uploaded to B; A comes back intact', () async {
    final cancelled = <List<int>>[];
    SavedPlacesStore.cancelReminders = (ids) async => cancelled.add(ids.toList());

    final auth = _Auth(ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage()));
    await _settle();
    final garage = GarageService();
    final binding = GarageBinding(garage, auth: auth);
    final places = SavedPlacesStore();
    // main.dart wiring: the stores follow the signed-in rider; push_router_host.dart: the inbox follows too.
    String? inboxRider;
    void follow() {
      places.useRider(auth.currentUserId).ignore();
      zones.useRider(auth.currentUserId).ignore();
      final before = inboxRider;
      final uid = auth.currentUserId;
      if (before == uid) return;
      inboxRider = uid;
      if (before != null) inbox.clearFor(before).ignore();
      if (uid != null) inbox.ensureLoaded(uid).ignore();
    }

    auth.addListener(follow);
    follow();

    // ---- Rider A.
    auth.signIn('rider_a', _noBike);
    await _settle();
    expect(await garage.saveBike(_bikeA), isTrue);
    expect(await places.put(_homeA), isNull);
    expect(await zones.add(_zoneA), isTrue);
    await inbox.recordPush(type: 'TRIP_REMINDER', payload: {'eventId': 'ev_a1', 'tripId': 'TRP-A'}, title: 'Sunday ride', body: 'Starts in 1 hour');
    await _settle();
    expect(garage.bikesNotifier.value.map((b) => b.id), ['bike_a']);
    expect(places.places.map((p) => p.id), ['pa_home']);
    expect(zones.isNear(17.40, 78.40), isTrue);
    expect(inbox.log, isNotEmpty);
    expect(auth.synced.where((s) => s.$1 == 'rider_a'), isNotEmpty, reason: 'A\'s bike goes to A\'s account');

    // ---- A signs out (main.dart: afterSignOut runs SavedPlacesStore.cancelAllReminders).
    auth.leave();
    await SavedPlacesStore.cancelAllReminders();
    await _settle();
    expect(garage.bikesNotifier.value, isEmpty);
    expect(places.places, isEmpty);
    expect(zones.places, isEmpty);
    expect(inbox.log, isEmpty);
    expect(cancelled.last.toSet(), SavedPlacesStore.reminderIds.toSet(), reason: 'A\'s leave-time reminders are cancelled at sign-out');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('notif_inbox_v362_')), isEmpty, reason: 'history deleted at sign-out');

    // ---- Rider B signs in on the same phone.
    final syncedBeforeB = auth.synced.length;
    auth.signIn('rider_b', _noBike);
    await _settle();
    expect(garage.ownerId, 'rider_b');
    expect(garage.bikesNotifier.value, isEmpty, reason: 'no A garage');
    expect(garage.activeBikeNotifier.value, isNull);
    expect(places.places, isEmpty, reason: 'no A home / work');
    expect(zones.places, isEmpty, reason: 'no A privacy zones');
    expect(zones.isNear(17.40, 78.40), isFalse);
    expect(inbox.userId, 'rider_b');
    expect(inbox.log, isEmpty, reason: 'no A notifications');
    final uploadsAsB = auth.synced.skip(syncedBeforeB).where((s) => s.$1 == 'rider_b').toList();
    expect(uploadsAsB.where((s) => '${s.$2['bikeModel']}'.contains('Shine') || s.$2['bikeCc'] == 125), isEmpty,
        reason: 'A\'s bike is never uploaded to B\'s account');
    expect(auth.synced.skip(syncedBeforeB).where((s) => s.$1 != 'rider_b'), isEmpty, reason: 'nothing uploaded as anyone else while B is in');
    // B's reminders were re-planned with B's (empty) places: every slot cancelled again, none scheduled for A's home.
    expect(cancelled.last.toSet(), SavedPlacesStore.reminderIds.toSet());

    // B adds their own data; it stays B's.
    expect(await places.put(const SavedPlace(id: 'pb_work', label: 'Office', kind: SavedPlaceKind.office, lat: 17.5, lng: 78.5)), isNull);

    // ---- B out, A back.
    auth.leave();
    await _settle();
    auth.signIn('rider_a', {'bikeModel': 'Honda Shine', 'bikeCc': 125, 'bikeColour': 'Black'});
    await _settle();
    expect(garage.ownerId, 'rider_a');
    expect(garage.bikesNotifier.value.map((b) => b.id), ['bike_a'], reason: 'A\'s garage intact');
    expect(places.places.map((p) => p.id), ['pa_home'], reason: 'A\'s places intact (not B\'s office)');
    expect(zones.places.map((z) => z.label), ['Home'], reason: 'A\'s zones intact');
    expect(zones.isNear(17.40, 78.40), isTrue);
    expect(inbox.userId, 'rider_a');
    expect(inbox.log, isEmpty, reason: 'by design: notification history left the phone at A\'s sign-out');

    auth.removeListener(follow);
    binding.dispose();
    places.dispose();
  });

  test('Notification history: a push for A arriving after A signed out never lands in B\'s history', () async {
    await inbox.ensureLoaded('rider_a');
    await inbox.clearFor('rider_a');
    await inbox.recordPush(type: 'TRIP_REMINDER', payload: {'eventId': 'ev_late', 'tripId': 'TRP-A'}, title: 'Sunday ride', body: 'Starts in 1 hour');
    await inbox.ensureLoaded('rider_b');
    expect(inbox.log, isEmpty);
  });

  test('Who sees what: A\'s switch saves still waiting at sign-out are never sent to B\'s account', () async {
    final api = _SwitchApi()..user = 'rider_a';
    final svc = FriendsService(api);
    await _settle();
    expect(svc.profile?.username, 'rider_a_name');

    // A turns "garage" off and then "patches" off on a slow network: the first PATCH is in flight, the second waits.
    api.holdPatches = true;
    final s1 = svc.setShare(svc.profile!.share.withItem(FriendItem.garage, false));
    final s2 = svc.setShare(svc.profile!.share.withItem(FriendItem.patches, false));
    await _settle();
    expect(api.patches, hasLength(1));
    expect(api.patches.single.$1, 'rider_a');

    // A signs out; B signs in while B's own profile is still loading (slow network).
    api.switchTo(null);
    await _settle();
    api.profileGate = Completer<void>();
    api.switchTo('rider_b');
    await _settle();

    // A's first PATCH answers late; the queued second save must not go out with B's token.
    api.holdPatches = false;
    api.patchGates.single.complete();
    await s1;
    await s2;
    await _settle();
    final asB = api.patches.where((p) => p.$1 == 'rider_b').toList();
    expect(asB, isEmpty, reason: 'A\'s "Who sees what" switches must never be written to B\'s account');

    api.profileGate!.complete();
    await _settle();
    expect(svc.profile?.username, 'rider_b_name');
    expect(svc.profile!.share, ProfileShare.defaults, reason: 'B sees B\'s own switches, not A\'s taps');
    svc.dispose();
  });
  // Fixed (v3.62 E-11, privacy): setShare takes the sign-in epoch at the tap; _sendShare sends nothing when it changed
  // (friends_service.dart).
}
