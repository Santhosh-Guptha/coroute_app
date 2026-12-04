// v3.62 QA5 item 1: the Lead closes a rider's SOS (guarded close, ask-ok, veto, ALERT_RESOLVED), then the same rider
// raises a NEW SOS (new alertId). The new alert must be stored at once from its ALERT frame (no snapshot needed).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/safety_wire.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';

class _FakeRt extends RealtimeService {
  _FakeRt(this.features);
  final Set<String> features;
  final List<Map<String, dynamic>> sent = [];
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => true;
  @override
  RealtimeState get state => RealtimeState.connected;
  @override
  Set<String> get serverFeatures => features;
  @override
  bool supports(String feature) => features.contains(feature);
  @override
  bool send(Map<String, dynamic> message) {
    sent.add(message);
    return true;
  }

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

  void emit(Map<String, dynamic> m) => _ctrl.add(m);
}

/// The ALERT frame as the gateway's publicAlert writes it for a manual SOS (calm1 socket).
Map<String, dynamic> _alertFrame(String id, String clientId, int at) => {
      'type': 'ALERT',
      'ts': at,
      'alert': {
        'alertId': id,
        'userId': 'usr_rookie',
        'userName': 'QA Rookie',
        'lat': 13.02,
        'lng': 77.6,
        'alertType': 'EMERGENCY',
        'timestamp': at,
        'resolved': false,
        'clientId': clientId,
        'auto': false,
        'details': <String, dynamic>{},
        'occurredAt': at,
        'responders': <Object>[],
        'status': 'ASSISTANCE_REQUESTED',
        'source': 'MANUAL',
        'severity': 'HIGH',
        'confirmedAt': at,
        'lastUpdateAt': at,
        'reportedBy': '',
        'reportedByName': '',
        'resolveReason': null,
        'level': 'EMERGENCY',
        'ownNearest': {'userId': 'usr_captain', 'name': 'QA Captain', 'etaS': 840},
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a new SOS of the same rider after the Lead closed the first one is stored from its ALERT frame', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/charging'),
      (call) async => null,
    );
    var now = 1796395468385;
    const gid = 'GRP-QA5';
    final convoy = ConvoyModel(
      groupId: gid,
      name: 'Ride, 4 Dec',
      joinCode: 'V6KPMA',
      createdByUserId: 'usr_captain',
      createdByUserName: 'QA Captain',
      createdAtEpochMs: 1,
      riders: {
        'usr_captain': RiderModel(userId: 'usr_captain', name: 'QA Captain', lat: 12.9716, lng: 77.5946, lastSeenEpochMs: now, role: 'LEAD'),
        'usr_rookie': RiderModel(userId: 'usr_rookie', name: 'QA Rookie', lat: 13.02, lng: 77.6, lastSeenEpochMs: now),
      },
    );
    final rt = _FakeRt({ProtocolFeatures.safetyNet, ProtocolFeatures.ack, ProtocolFeatures.respond, ProtocolFeatures.calmAlerts});
    final api = ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
        if (req.url.path.endsWith('/resolve')) {
          return http.Response(jsonEncode({'code': 'CLOSE_NEEDS_PRESENCE', 'message': 'Too far'}), 403);
        }
        return http.Response('{}', 200);
      }),
      storage: const FlutterSecureStorage(),
    );
    await api.setToken('tok');
    final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => now);
    await convoys.startSession(token: 'tok', userId: 'usr_captain');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    var notified = 0;
    convoys.addListener(() => notified++);

    const a = 'SOS-7b6861ea';
    rt.emit(_alertFrame(a, 'qa5-1', now));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(convoys.activeConvoy!.activeAlerts.map((x) => x.alertId), [a]);

    // The Lead, 5 km away, closes it: 403 presence -> guarded prompt -> "Ask them" -> veto -> resolved.
    now += 69000;
    await convoys.closeRemoteSos(a);
    await convoys.askOk(a);
    rt.emit({'type': 'SOS_ASK_OK', 'groupId': gid, 'alertId': a, 'byUserId': 'usr_captain', 'byName': 'QA', 'vetoUntil': now + 10000, 'closing': true});
    now += 10000;
    rt.emit({
      'type': 'ALERT_RESOLVED',
      'alertId': a,
      'by': 'usr_captain',
      'status': 'RESOLVED',
      'level': 'CLEAR',
      'check': {'askedIds': <String>[], 'askedNames': <String, String>{}, 'askedDistances': <String, int>{}, 'votes': <Object>[]},
    });
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(convoys.activeConvoy!.activeAlerts, isEmpty);

    // ~50 s later the same rider raises a new SOS.
    now += 51000;
    final before = notified;
    const b = 'SOS-3852dc6f';
    rt.emit(_alertFrame(b, 'qa5-2', now));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final open = convoys.activeConvoy!.activeAlerts.where((x) => !x.resolved).toList();
    expect(open.map((x) => x.alertId), [b]);
    expect(open.single.isChecking, isFalse);
    expect(notified, greaterThan(before));
    expect(open.single, isA<SosAlertModel>());
    expect(open.single.status, EmergencyStatus.assistanceRequested);
    convoys.dispose();
  });
}
