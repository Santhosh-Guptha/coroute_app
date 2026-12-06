// v3.62 negative scenarios, part E (9): the app is swiped away / the process is killed mid-ride with an SOS open.
// On reopen the ride state comes back (from the gateway, or from the phone's own copy when the gateway is unreachable
// or failing), the open SOS is still there, and the start screen is Home (cockpit), never Welcome or sign-in.
// The start route is fed from the real ride service state (the same probe main.dart wires into SessionGuard), not a
// hand-set flag. The cockpit widget itself is not pumped here (RiderHomeScreen needs the whole provider tree); the
// cockpit / SOS layout has its own tests (test/presentation/ride_v362/ride_v362_cockpit_sos_test.dart).
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/safety_wire.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/session_guard.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/auth/session_policy.dart';
import 'package:coroute_app/domain/auth/start_route_policy.dart';
import 'package:coroute_app/domain/ride/offline_ride_restore.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Rt extends RealtimeService {
  _Rt({bool up = false}) : _up = up; // ignore: prefer_initializing_formals
  bool _up;
  set up(bool v) => _up = v;
  final List<Map<String, dynamic>> sent = [];
  final List<String> joins = [];
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => _up;
  @override
  RealtimeState get state => _up ? RealtimeState.connected : RealtimeState.disconnected;
  @override
  Set<String> get serverFeatures => const {ProtocolFeatures.ack};
  @override
  bool supports(String feature) => feature == ProtocolFeatures.ack;
  @override
  bool send(Map<String, dynamic> message) {
    if (!_up) return false;
    sent.add(message);
    return true;
  }

  @override
  void connect(String token, {bool adminMode = false}) {}
  @override
  void disconnect() {}
  @override
  void joinRoom(String groupId, {String? prevExit, int? prevAliveAt}) => joins.add(groupId);
  @override
  void leaveRoom({bool leaveConvoy = false}) {}
  @override
  bool sendBye(String reason) => false;

  void emit(Map<String, dynamic> m) => _ctrl.add(m);
}

const _gid = 'GRP-KILL';
const _me = 'usr_me';

SosAlertModel _mySos() => SosAlertModel(alertId: 'SOS-OPEN', userId: _me, userName: 'Kiran', lat: 12.9, lng: 77.5, timestamp: 1, clientId: 'sos-c1');

ConvoyModel _convoy({List<SosAlertModel>? alerts}) => ConvoyModel(
      groupId: _gid,
      name: 'Coorg loop',
      joinCode: '445566',
      createdByUserId: 'usr_lead',
      createdByUserName: 'Lead',
      createdAtEpochMs: 1,
      tripStatus: 'STARTED',
      riders: {
        _me: RiderModel(userId: _me, name: 'Kiran', lat: 12.9, lng: 77.5, lastSeenEpochMs: 1),
        'usr_lead': RiderModel(userId: 'usr_lead', name: 'Lead', lat: 12.95, lng: 77.55, lastSeenEpochMs: 1),
      },
      activeAlerts: alerts ?? [_mySos()],
    );

Future<void> _settle([int ms = 40]) => Future<void>.delayed(Duration(milliseconds: ms));

ApiClient _api(Future<http.Response> Function(http.Request req) active) => ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return active(req);
        return http.Response('{}', 200);
      }),
      storage: const FlutterSecureStorage(),
    );

/// The same probe main.dart wires into SessionGuard (without the safety service, which is not started here).
RideSafetyState _probe(ConvoyService c) => RideSafetyState(
      inConvoy: c.activeConvoy != null,
      rideActive: c.activeConvoy != null && c.activeConvoy!.tripStatus == 'STARTED',
      sosOrCountdown: c.pendingSos != null || c.myOpenSosAlertId != null,
    );

/// Before the kill: a live ride on this phone, my SOS open on the server and a second one still waiting to go.
Future<void> _rideBeforeKill() async {
  final rt = _Rt(up: true);
  final api = _api((_) async => http.Response(jsonEncode({'convoy': _convoy().toJson()}), 200));
  final c = ConvoyService(api, rt, TripStorageService(api));
  await c.startSession(token: 't', userId: _me);
  await _settle();
  rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy().toJson()});
  await _settle();
  expect(c.activeConvoy?.groupId, _gid);
  expect(c.myOpenSosAlertId, 'SOS-OPEN');
  final prefs = await SharedPreferences.getInstance();
  expect(prefs.getString(AppConstants.keyActiveGroupId), _gid, reason: 'the ride id is on disk before the kill');
  // The process dies here: no dispose, no leave, no sign-out.
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/charging'),
      (call) async => null,
    );
  });
  tearDown(() => SessionGuard.instance.probe = null);

  StartRoute startRoute(ConvoyService c, {required bool authenticated, bool sessionUnread = false, bool onboarded = true}) {
    SessionGuard.instance.probe = () => _probe(c);
    return StartRoutePolicy.decide(
      authLoading: false,
      authenticated: authenticated,
      isAdmin: false,
      sessionUnread: sessionUnread,
      unreadRetriesLeft: false,
      rideBusy: SessionGuard.instance.busy,
      onboarded: onboarded,
    );
  }

  test('reopen, gateway up: ride and open SOS restored; start route is Home (cockpit)', () async {
    await _rideBeforeKill();
    final rt = _Rt();
    final api = _api((_) async => http.Response(jsonEncode({'convoy': _convoy().toJson()}), 200));
    final c = ConvoyService(api, rt, TripStorageService(api));
    await c.startSession(token: 't', userId: _me);
    await _settle();
    expect(c.activeConvoy?.groupId, _gid);
    expect(c.activeConvoy!.tripStatus, 'STARTED');
    expect(c.myOpenSosAlertId, 'SOS-OPEN', reason: 'the open SOS is still visible');
    expect(c.activeConvoy!.activeAlerts.where((a) => !a.resolved).map((a) => a.alertId), ['SOS-OPEN']);
    expect(SessionGuard(probe: () => _probe(c)).busy, isTrue);
    expect(startRoute(c, authenticated: true), StartRoute.home);
    // Even if the keystore could not read the session yet (a restart right after a kill), never Welcome / sign-in.
    expect(startRoute(c, authenticated: false, sessionUnread: true, onboarded: false), StartRoute.home);
    c.dispose();
  });

  for (final failure in ['no network', 'HTTP 500', 'HTTP 503']) {
    test('reopen, gateway unreachable ($failure): ride resumed from the phone\'s copy, SOS still open, Home', () async {
      await _rideBeforeKill();
      // An SOS raised just before the kill that the server never confirmed.
      final waiting = PendingSos(clientId: 'sos-c2', groupId: _gid, lat: 12.91, lng: 77.51, type: 'EMERGENCY', createdAt: DateTime.now().millisecondsSinceEpoch - 3000);
      await PendingSosStore.save(waiting);

      final rt = _Rt();
      final api = _api((_) async {
        if (failure == 'no network') throw http.ClientException('Failed host lookup');
        return http.Response(jsonEncode({'error': 'down'}), failure == 'HTTP 500' ? 500 : 503);
      });
      final c = ConvoyService(api, rt, TripStorageService(api));
      await c.startSession(token: 't', userId: _me);
      await _settle(80);
      expect(c.activeConvoy?.groupId, _gid, reason: 'not "no ride": the gateway did not answer');
      expect(c.rideIsProvisional, isTrue, reason: 'marked as not confirmed by the server yet');
      expect(c.pendingSos?.clientId, 'sos-c2', reason: 'the waiting SOS survives the kill');
      expect(SessionGuard(probe: () => _probe(c)).busy, isTrue, reason: 'a sign-out still waits for this ride');
      expect(startRoute(c, authenticated: true), StartRoute.home);
      expect(startRoute(c, authenticated: false, sessionUnread: true, onboarded: false), StartRoute.home);
      c.dispose();
    });
  }

  // v3.62 negative scenarios E-9 (fixed): the phone's copy keeps the rider's OWN open SOS (minimal fields), so after a
  // restart with the gateway unreachable it is shown at once; the server's first answer keeps or removes it.
  test('reopen offline: my own delivered, still-open SOS is shown before the server answers', () async {
    await _rideBeforeKill();
    final rt = _Rt();
    final api = _api((_) async => throw http.ClientException('Failed host lookup'));
    final c = ConvoyService(api, rt, TripStorageService(api));
    await c.startSession(token: 't', userId: _me);
    await _settle(80);
    expect(c.activeConvoy?.groupId, _gid);
    expect(c.myOpenSosAlertId, 'SOS-OPEN');
    expect(SessionGuard(probe: () => _probe(c)).busy, isTrue);
    expect(rt.sent.where((m) => '${m['type']}'.startsWith('SOS')), isEmpty, reason: 'shown only: no SOS sent again');
    c.dispose();
  });

  test('reopen offline, then the socket comes back with my SOS still open: shown once, nothing raised again', () async {
    await _rideBeforeKill();
    final rt = _Rt();
    final api = _api((_) async => throw http.ClientException('Failed host lookup'));
    final c = ConvoyService(api, rt, TripStorageService(api));
    await c.startSession(token: 't', userId: _me);
    await _settle(80);
    expect(c.myOpenSosAlertId, 'SOS-OPEN');
    expect(c.pendingSos, isNull, reason: 'a restored SOS is not a waiting one');
    rt.up = true;
    rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy().toJson()});
    await _settle();
    expect(c.myOpenSosAlertId, 'SOS-OPEN');
    expect(c.activeConvoy!.activeAlerts.where((a) => a.alertId == 'SOS-OPEN'), hasLength(1));
    expect(rt.sent.where((m) => '${m['type']}'.startsWith('SOS')), isEmpty, reason: 'no SOS raised or resolved again');
    expect(await PendingSosStore.load(), isNull);
    c.dispose();
  });

  test('the phone\'s copy holds only my own open SOS, without medical details; other riders\' alerts stay out', () async {
    final other = SosAlertModel(alertId: 'SOS-OTHER', userId: 'usr_lead', userName: 'Lead', lat: 12.95, lng: 77.55, timestamp: 2);
    final alerts = [_mySos().toJson()..['medical'] = {'bloodGroup': 'O+'}..['responders'] = [{'userId': 'usr_lead', 'name': 'Lead'}], other.toJson()];
    final trimmed = OfflineRideRestore.trim({..._convoy().toJson(), 'activeAlerts': alerts}, sizeOf: (m) => 10, myUserId: _me);
    final kept = trimmed['activeAlerts'] as List;
    expect(kept.map((a) => (a as Map)['alertId']), ['SOS-OPEN']);
    expect((kept.single as Map).containsKey('medical'), isFalse);
    expect((kept.single as Map).containsKey('responders'), isFalse);
    expect(OfflineRideRestore.trim({..._convoy().toJson(), 'activeAlerts': alerts}, sizeOf: (m) => 10).containsKey('activeAlerts'), isFalse,
        reason: 'no rider id: no alerts at all');
  });

  for (final stillOpen in [true, false]) {
    test('reopen offline, then the server answers: my restored SOS is ${stillOpen ? 'kept (still open)' : 'cleared (closed meanwhile)'}', () async {
      await _rideBeforeKill();
      final rt = _Rt();
      var up = false;
      final api = _api((_) async {
        if (!up) throw http.ClientException('Failed host lookup');
        return http.Response(jsonEncode({'convoy': _convoy(alerts: stillOpen ? [_mySos()] : []).toJson()}), 200);
      });
      final c = ConvoyService(api, rt, TripStorageService(api));
      await c.startSession(token: 't', userId: _me);
      await _settle(80);
      expect(c.myOpenSosAlertId, 'SOS-OPEN');
      up = true;
      await c.restoreServerState();
      await _settle();
      expect(c.rideIsProvisional, isFalse);
      expect(c.myOpenSosAlertId, stillOpen ? 'SOS-OPEN' : isNull);
      expect(c.activeConvoy!.activeAlerts.where((a) => a.alertId == 'SOS-OPEN'), hasLength(stillOpen ? 1 : 0), reason: 'no duplicate');
      c.dispose();
    });
  }

  test('reopen, gateway says the ride ended while closed: no ride, nothing forces the cockpit', () async {
    await _rideBeforeKill();
    final rt = _Rt();
    final api = _api((_) async => http.Response(jsonEncode({'convoy': null}), 200));
    final c = ConvoyService(api, rt, TripStorageService(api));
    await c.startSession(token: 't', userId: _me);
    await _settle(80);
    expect(c.activeConvoy, isNull);
    expect(c.pendingSos, isNull);
    expect(startRoute(c, authenticated: false, onboarded: false), StartRoute.welcome);
    c.dispose();
  });

  test('another rider signed in after the kill never gets the first rider\'s ride from the phone\'s copy', () async {
    await _rideBeforeKill();
    final rt = _Rt();
    final api = _api((_) async => throw http.ClientException('Failed host lookup'));
    final c = ConvoyService(api, rt, TripStorageService(api));
    await c.startSession(token: 't2', userId: 'usr_other');
    await _settle(80);
    expect(c.activeConvoy, isNull, reason: 'the snapshot belongs to usr_me');
    c.dispose();
  });
}
