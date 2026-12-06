// v3.62 negative scenarios, part E (6): SOS with no signal, end to end through the real ride service.
// Gateway unreachable (socket down) -> the SOS is queued on the phone (memory + disk), the emergency contact is texted
// from the phone's own SIM through the native text queue (existing emergency text logic, one text per incident), the
// SOS goes to the gateway when the connection returns (same clientId), and after the gateway confirms it nothing is
// sent again: not on a second drop / reconnect, not by the 20 s resend, and the contact is never texted twice.
// Existing single-piece tests: failover_resend_test.dart (resend), emergency_texts_safety_357_test.dart (one text).
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/safety_wire.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/safety/emergency_texts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'emergency_texts_safety_357_test.dart' show FakeTextQueue;
import 'safety_service_test.dart' show FakeAccel, FakeSms;

class _Rt extends RealtimeService {
  _Rt() : _up = false;
  bool _up;
  final List<Map<String, dynamic>> sent = [];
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
  void joinRoom(String groupId, {String? prevExit, int? prevAliveAt}) {}
  @override
  void leaveRoom({bool leaveConvoy = false}) {}
  @override
  bool sendBye(String reason) => false;

  void emit(Map<String, dynamic> m) => _ctrl.add(m);
  void setUp(bool v) {
    _up = v;
    notifyListeners();
  }

  List<Map<String, dynamic>> sentOf(String type) => sent.where((m) => m['type'] == type).toList();
}

/// The signed-in rider as the safety service reads it (name and emergency contact).
class _Auth extends AuthService {
  _Auth(super.api);
  @override
  String? get currentUserName => 'Kiran';
  @override
  String? get phone => '+91 90000 99999';
  @override
  String? get emergencyContact => '+91 91234 56780';
  @override
  String? get emergencyContactName => 'Brother';
}

const _gid = 'GRP-NS';
const _me = 'usr_me';

ConvoyModel _convoy({List<SosAlertModel> alerts = const []}) => ConvoyModel(
      groupId: _gid,
      name: 'Ghat run',
      joinCode: '112233',
      createdByUserId: 'usr_lead',
      createdByUserName: 'Lead',
      createdAtEpochMs: 1,
      tripStatus: 'STARTED',
      riders: {
        _me: RiderModel(userId: _me, name: 'Kiran', lat: 12.9, lng: 77.5, lastSeenEpochMs: 1),
        'usr_lead': RiderModel(userId: 'usr_lead', name: 'Lead', lat: 12.95, lng: 77.55, lastSeenEpochMs: 1),
      },
      activeAlerts: alerts,
    );

Future<void> _settle([int ms = 40]) => Future<void>.delayed(Duration(milliseconds: ms));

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

  test('no signal: queued + texted once; delivered on reconnect; no duplicate SOS or text after reconnects', () async {
    var now = DateTime.now().millisecondsSinceEpoch;
    final rt = _Rt();
    // The gateway's REST is reachable only for the ride restore; everything else fails like no signal.
    final api = ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': _convoy().toJson()}), 200);
        throw http.ClientException('no route to host');
      }),
      storage: const FlutterSecureStorage(),
    );
    final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => now);
    await convoys.startSession(token: 't', userId: _me);
    await _settle();
    expect(convoys.activeConvoy?.groupId, _gid);

    final settings = SettingsService();
    await settings.load();
    final auth = _Auth(api);
    final queue = FakeTextQueue();
    final sms = FakeSms();
    final safety = SafetyService.forTest(ConvoySafetyPort(convoys, auth), settings,
        accel: FakeAccel(), sms: sms, clock: () => now, texts: queue);
    await _settle();

    // 1. The rider holds SOS in a dead zone.
    await safety.triggerManualSos();
    await _settle();
    final pending = convoys.pendingSos;
    expect(pending, isNotNull, reason: 'queued on the phone');
    expect(rt.sentOf('SOS'), isEmpty, reason: 'nothing can go out: no socket');
    final onDisk = PendingSos.decode((await SharedPreferences.getInstance()).getString(AppConstants.keyPendingSos));
    expect(onDisk?.clientId, pending!.clientId, reason: 'kept on disk: survives an app kill in the dead zone');

    // 2. The phone-first text to the emergency contact (native queue: sends after the press grace, retries itself).
    expect(queue.jobs, hasLength(1));
    expect(queue.jobs.single.kind, EmergencyTextKind.alert);
    expect(queue.jobs.single.to, '+919123456780');
    expect(EmergencyTextPolicy.retryDelaysMs, isNotEmpty, reason: 'the native queue retries a failed text');

    // A second press and the 20 s resend while still offline: still one SOS waiting, still one text.
    await safety.triggerManualSos();
    now += 25000;
    convoys.debugResendUnconfirmed();
    await _settle();
    expect(convoys.pendingSos?.clientId, pending.clientId, reason: 'the same SOS, not a second one');
    expect(rt.sentOf('SOS'), isEmpty);
    expect(queue.jobs, hasLength(1), reason: 'never a second text for the same incident');

    // The "Text the group now" round finds the contact already texted: no second text to them by SMS either.
    await safety.sendSmsNow();
    await _settle();
    expect(sms.sent.where((s) => s.$1.replaceAll(' ', '').endsWith('9123456780')), isEmpty,
        reason: 'the contact is not texted again by the fallback round');

    // 3. The connection returns: re-JOIN -> SNAPSHOT -> the queued SOS goes, with the same clientId.
    rt.setUp(true);
    rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy().toJson()});
    await _settle();
    final sosSends = rt.sentOf('SOS');
    expect(sosSends, hasLength(1));
    expect(sosSends.single['clientId'], pending.clientId);

    // The gateway confirms it (its ALERT echo carries the clientId): no longer pending, also on disk.
    final alert = SosAlertModel(alertId: 'SOS-1', userId: _me, userName: 'Kiran', lat: 12.9, lng: 77.5, timestamp: now, clientId: pending.clientId);
    rt.emit({'type': 'ALERT', 'alert': alert.toJson()});
    await _settle();
    expect(convoys.pendingSos, isNull);
    expect((await SharedPreferences.getInstance()).getString(AppConstants.keyPendingSos), isNull);
    expect(convoys.activeConvoy?.activeAlerts.where((a) => a.userId == _me && !a.resolved), isNotEmpty,
        reason: 'the open SOS stays visible after delivery');

    // 4. Signal drops and returns again: the delivered SOS is never sent a second time.
    rt.sent.clear();
    rt.setUp(false);
    await _settle();
    rt.setUp(true);
    rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy(alerts: [alert]).toJson()});
    await _settle();
    now += 60000;
    convoys.debugResendUnconfirmed();
    await _settle();
    expect(rt.sentOf('SOS'), isEmpty, reason: 'no duplicate SOS after reconnect');
    expect(queue.jobs.where((j) => j.kind == EmergencyTextKind.alert), hasLength(1), reason: 'no duplicate text after reconnect');
    expect(queue.cancelled, isEmpty, reason: 'delivery to the group never cancels the text to the family');

    safety.dispose();
    convoys.dispose();
  });

  test('app killed in the dead zone: the stored SOS is loaded on restart and goes once the link is back', () async {
    final stored = PendingSos(clientId: 'sos-before-kill', groupId: _gid, lat: 12.9, lng: 77.5, type: 'EMERGENCY', createdAt: DateTime.now().millisecondsSinceEpoch - 5000);
    SharedPreferences.setMockInitialValues({AppConstants.keyPendingSos: stored.encode()});
    final rt = _Rt();
    final api = ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': _convoy().toJson()}), 200);
        return http.Response('{}', 200);
      }),
      storage: const FlutterSecureStorage(),
    );
    final convoys = ConvoyService(api, rt, TripStorageService(api));
    await convoys.startSession(token: 't', userId: _me);
    await _settle();
    expect(convoys.pendingSos?.clientId, 'sos-before-kill');
    rt.setUp(true);
    rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy().toJson()});
    await _settle();
    expect(rt.sentOf('SOS').map((m) => m['clientId']), ['sos-before-kill']);
    // Two more SNAPSHOTs (socket flaps) before the echo: the server dedupes by clientId, the phone sends the same id.
    rt.emit({'type': 'SNAPSHOT', 'convoy': _convoy().toJson()});
    await _settle();
    expect(rt.sentOf('SOS').map((m) => m['clientId']).toSet(), {'sos-before-kill'}, reason: 'only ever the same clientId');
    convoys.dispose();
  });
}
