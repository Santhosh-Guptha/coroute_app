// v3.62 QA: Android's full-screen "Allow CoRoute to find, connect to, and determine the relative position of nearby
// devices?" dialog popped up over an incoming SOS. The offline link asked for it on its first ride tick after a
// second rider joined (a rider who joins and presses SOS at once). It must never open a system dialog by itself:
// it shows "Allow nearby devices" ([OfflineLinkService.needsNearbyAccess]) and asks only on the rider's tap.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/offline_link/ble_long_range_transport.dart';
import 'package:coroute_app/data/services/offline_link/mesh_ble_platform.dart';
import 'package:coroute_app/data/services/offline_link/offline_link_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/mesh/mesh_transport.dart';

/// Bluetooth LE is there and on, the three "Nearby devices" permissions are not granted (Android 13).
class _NoPermBle extends MeshBlePlatform {
  @override
  Stream<Map<dynamic, dynamic>> get events => const Stream.empty();
  @override
  Future<MeshBleCaps> caps() async => const MeshBleCaps(available: true, enabled: true, coded: true, extended: true, sdk: 33);
  @override
  Future<int> start(int groupTag) async => 0;
  @override
  Future<void> setBeacon(Uint8List beacon) async {}
  @override
  Future<void> stop() async {}
}

class _NoUdp implements MeshTransport {
  @override
  Future<void> start({required String joinCode, int port = 42424}) async {}
  @override
  void send(Uint8List data) {}
  @override
  Stream<MeshIncomingPacket> get incoming => const Stream.empty();
  @override
  Future<void> stop() async {}
  @override
  bool get isRunning => false;
}

class _FakeRt extends RealtimeService {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => true;
  @override
  RealtimeState get state => RealtimeState.connected;
  @override
  Set<String> get serverFeatures => const {};
  @override
  bool supports(String feature) => false;
  @override
  bool send(Map<String, dynamic> message) => true;
  @override
  void connect(String token, {bool adminMode = false}) {}
  @override
  void disconnect() {}
  @override
  void joinRoom(String groupId, {String? prevExit, int? prevAliveAt}) {}
  @override
  void leaveRoom({bool leaveConvoy = false}) {}
  @override
  bool sendBye(String reason) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a group ride without "Nearby devices" never opens the system dialog by itself; a tap does', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/charging'), (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('coroute/mesh_ble'), (call) async => null);
    final permCalls = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      permCalls.add(call.method);
      if (call.method == 'checkPermissionStatus') return 0; // denied
      if (call.method == 'requestPermissions') {
        return {for (final p in (call.arguments as List)) p: 0};
      }
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), null);
      messenger.setMockMethodCallHandler(const MethodChannel('coroute/mesh_ble'), null);
    });

    final now = DateTime.now().millisecondsSinceEpoch;
    const gid = 'GRP-NEARBY';
    final convoy = ConvoyModel(
      groupId: gid,
      name: 'Nearby Pack',
      joinCode: '112233',
      createdByUserId: 'usr_me',
      createdByUserName: 'Me',
      createdAtEpochMs: 1,
      riders: {
        'usr_me': RiderModel(userId: 'usr_me', name: 'Me', lat: 12.9, lng: 77.5, lastSeenEpochMs: now),
        // A second rider (the one who joins and presses SOS at once) turns the ride into a group ride.
        'usr_b': RiderModel(userId: 'usr_b', name: 'Bala', lat: 12.91, lng: 77.5, lastSeenEpochMs: now),
      },
    );
    final api = ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
        return http.Response('{}', 200);
      }),
      storage: const FlutterSecureStorage(),
    );
    await api.setToken('tok');
    final rt = _FakeRt();
    final convoys = ConvoyService(api, rt, TripStorageService(api));
    await convoys.startSession(token: 'tok', userId: 'usr_me');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(convoys.activeConvoy?.isSolo, isFalse);

    final previous = MeshBlePlatform.instance;
    final ble = _NoPermBle();
    MeshBlePlatform.instance = ble;
    addTearDown(() => MeshBlePlatform.instance = previous);
    final link = OfflineLinkService(rt, convoys, ble: BleLongRangeTransport(platform: ble), udp: _NoUdp());

    // Two ride ticks (1 s each): the link notices the missing permission but asks nobody.
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(link.needsNearbyAccess, isTrue, reason: 'the "Allow nearby devices" action shows instead');
    expect(permCalls.contains('requestPermissions'), isFalse, reason: 'no system dialog from the ride loop');

    // The rider taps "Allow nearby devices": now (and only now) the system dialog is asked for.
    await link.requestNearbyAccess();
    expect(permCalls.contains('requestPermissions'), isTrue);

    link.dispose();
    convoys.dispose();
  });
}
