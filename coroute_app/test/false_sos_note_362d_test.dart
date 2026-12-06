// v3.62 part D (item 30): repeated false SOS. The gateway sends the Lead (only) an SOS_NOTE "frequent false alarms"
// for a rider with 3+ own cancels in 24 h; the SOS itself is unchanged. The rider gets a gentle "hold to send" tip after
// cancelling a button SOS, at most once a day. Nothing here ever limits or delays an SOS.
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/safety/false_sos_tip.dart';
import 'package:coroute_app/presentation/ride/incident_sheet.dart';
import 'package:coroute_app/presentation/ride/incident_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Rt extends RealtimeService {
  final List<Map<String, dynamic>> sent = [];
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => true;
  @override
  RealtimeState get state => RealtimeState.connected;
  @override
  Set<String> get serverFeatures => const {'ack', 'respond', 'net1'};
  @override
  bool supports(String feature) => serverFeatures.contains(feature);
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

const _gid = 'GRP-1';
const _me = 'usr_me';

ConvoyModel _convoy({List<SosAlertModel> alerts = const []}) => ConvoyModel(
      groupId: _gid,
      name: 'Hill run',
      joinCode: '123456',
      createdByUserId: _me,
      createdByUserName: 'Lead',
      createdAtEpochMs: 1,
      riders: {
        _me: RiderModel(userId: _me, name: 'Me', lat: 12.9, lng: 77.5, lastSeenEpochMs: 1),
        'usr_k': RiderModel(userId: 'usr_k', name: 'Kiran Rao', lat: 12.95, lng: 77.55, lastSeenEpochMs: 1),
      },
      activeAlerts: alerts,
    );

Future<void> _settle([int ms = 30]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<ConvoyService> _start(_Rt rt, ConvoyModel convoy, {int Function()? clock}) async {
  final api = ApiClient(
    httpClient: MockClient((req) async {
      if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
      return http.Response('{}', 200);
    }),
    storage: const FlutterSecureStorage(),
  );
  final c = ConvoyService(api, rt, TripStorageService(api), clock: clock);
  await c.startSession(token: 't', userId: _me);
  await _settle();
  return c;
}

Map<String, dynamic> _alertJson(String id, String uid, {int? note}) => {
      'alertId': id,
      'userId': uid,
      'userName': uid == _me ? 'Me' : 'Kiran Rao',
      'lat': 12.95,
      'lng': 77.55,
      'timestamp': 2,
      'status': 'ASSISTANCE_REQUESTED',
      'source': 'MANUAL',
      'frequentFalseAlarms': ?note,
    };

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

  group('model and texts', () {
    test('frequentFalseAlarms parses, survives copyWith and round-trips; absent = 0', () {
      final a = SosAlertModel.fromJson(_alertJson('SOS-1', 'usr_k', note: 3));
      expect(a.frequentFalseAlarms, 3);
      expect(a.copyWith(userName: 'K').frequentFalseAlarms, 3);
      expect(SosAlertModel.fromJson(a.toJson()).frequentFalseAlarms, 3);
      expect(SosAlertModel.fromJson(_alertJson('SOS-2', 'usr_k')).frequentFalseAlarms, 0);
      expect(SosAlertModel.fromJson(_alertJson('SOS-2', 'usr_k')).toJson().containsKey('frequentFalseAlarms'), isFalse);
    });

    test('the Lead note names the rider, the count, and says to treat the SOS as real', () {
      final s = IncidentSheetBody.falseAlarmNote('Kiran Rao', 3);
      expect(s, contains('Kiran'));
      expect(s, contains('3 SOS'));
      expect(s, contains('Treat this one as real'));
    });

    test('tip: button SOS cancelled as a false alarm, at most once per 24 h; never crash detection or help reached', () {
      const day = 24 * 3600000;
      expect(FalseSosTip.shouldShow(wasFalseAlarm: true, wasButtonSos: true, lastShownMs: null, nowMs: day), isTrue);
      expect(FalseSosTip.shouldShow(wasFalseAlarm: true, wasButtonSos: true, lastShownMs: day, nowMs: day + 1000), isFalse);
      expect(FalseSosTip.shouldShow(wasFalseAlarm: true, wasButtonSos: true, lastShownMs: day, nowMs: 2 * day), isTrue);
      expect(FalseSosTip.shouldShow(wasFalseAlarm: true, wasButtonSos: false, lastShownMs: null, nowMs: day), isFalse);
      expect(FalseSosTip.shouldShow(wasFalseAlarm: false, wasButtonSos: true, lastShownMs: null, nowMs: day), isFalse);
      expect(FalseSosTip.shouldShow(wasFalseAlarm: true, wasButtonSos: true, lastShownMs: 2 * day, nowMs: day), isTrue, reason: 'clock moved back');
      expect(FalseSosTip.text, contains('hold the button for 3 seconds'));
    });
  });

  group('ConvoyService', () {
    test('SOS_NOTE marks the open alert for the Lead; a later room-wide ALERT keeps it; the alert is otherwise unchanged', () async {
      final rt = _Rt();
      final c = await _start(rt, _convoy());
      rt.emit({'type': 'ALERT', 'groupId': _gid, 'alert': _alertJson('SOS-K', 'usr_k')});
      await _settle();
      rt.emit({'type': 'SOS_NOTE', 'groupId': _gid, 'alertId': 'SOS-K', 'userId': 'usr_k', 'frequentFalseAlarms': 3});
      await _settle();
      SosAlertModel alert() => c.allConvoys[_gid]!.activeAlerts.singleWhere((a) => a.alertId == 'SOS-K');
      expect(alert().frequentFalseAlarms, 3);
      expect(alert().resolved, isFalse);
      expect(alert().effectiveStatus, EmergencyStatus.assistanceRequested);
      // e.g. the late Medical ID ALERT: same SOS, no note in it.
      rt.emit({'type': 'ALERT', 'groupId': _gid, 'alert': _alertJson('SOS-K', 'usr_k')});
      await _settle();
      expect(alert().frequentFalseAlarms, 3);
      final views = incidentsFor(c.allConvoys[_gid]!, null, _me, 10);
      expect(views.singleWhere((v) => v.alertId == 'SOS-K').frequentFalseAlarms, 3);
      c.dispose();
    });

    test('a note before its ALERT is applied when the ALERT lands; a bad note is ignored', () async {
      final rt = _Rt();
      final c = await _start(rt, _convoy());
      rt.emit({'type': 'SOS_NOTE', 'groupId': _gid, 'alertId': 'SOS-X', 'frequentFalseAlarms': 0});
      rt.emit({'type': 'SOS_NOTE', 'groupId': _gid, 'alertId': 'SOS-K', 'frequentFalseAlarms': 4});
      await _settle();
      rt.emit({'type': 'ALERT', 'groupId': _gid, 'alert': _alertJson('SOS-K', 'usr_k')});
      await _settle();
      expect(c.allConvoys[_gid]!.activeAlerts.singleWhere((a) => a.alertId == 'SOS-K').frequentFalseAlarms, 4);
      c.dispose();
    });

    test('cancelling my button SOS shows the tip once a day and still sends the close', () async {
      final rt = _Rt();
      var now = 1000000;
      final c = await _start(rt, _convoy(alerts: [SosAlertModel.fromJson(_alertJson('SOS-ME', _me))]), clock: () => now);
      c.cancelMySos(reason: ResolveReason.falseAlarm);
      await _settle();
      expect(rt.sent.where((m) => m['type'] == 'SOS_RESOLVE' && m['alertId'] == 'SOS-ME'), isNotEmpty);
      expect(c.sosOkNotice, FalseSosTip.text);

      rt.emit({'type': 'ALERT', 'groupId': _gid, 'alert': _alertJson('SOS-ME2', _me)});
      await _settle();
      now += 3600000;
      c.cancelMySos(reason: ResolveReason.falseAlarm);
      await _settle();
      expect(rt.sent.where((m) => m['type'] == 'SOS_RESOLVE' && m['alertId'] == 'SOS-ME2'), isNotEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('${FalseSosTip.prefKey}@$_me'), 1000000, reason: 'not shown again within 24 h');
      c.dispose();
    });

    test('a crash-detection alarm I cancel gives no tip', () async {
      final rt = _Rt();
      final crash = {..._alertJson('SOS-C', _me), 'alertType': 'CRASH', 'auto': true, 'source': 'CRASH_AUTO'};
      final c = await _start(rt, _convoy(alerts: [SosAlertModel.fromJson(crash)]));
      c.cancelMySos(reason: ResolveReason.falseAlarm);
      await _settle();
      expect(c.sosOkNotice, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('${FalseSosTip.prefKey}@$_me'), isNull);
      c.dispose();
    });
  });
}
