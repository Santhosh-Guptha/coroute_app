// v3.62 negative scenarios, part E (8): location and notification permissions denied, the rider grants them later in
// the phone's Settings, comes back to the app: the app recovers on resume without a restart (location tracking starts
// again through the REAL ride service, the notification warning goes), and resuming never opens a system dialog (only
// status checks run; a storm of resumes restarts tracking once). Single-piece tests with a fake ride service:
// permission_revocation_safety_test.dart; microphone: mic_permission_resume_362_test.dart.
import 'dart:async';
import 'dart:convert';

import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/permission_revocation_safety_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/permissions/permission_ask_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Rt extends RealtimeService {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => true;
  @override
  RealtimeState get state => RealtimeState.connected;
  @override
  bool supports(String feature) => true;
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

/// The real ride service; only the GPS plugin calls are counted instead of run.
class _Convoys extends ConvoyService {
  _Convoys(ApiClient api) : super(api, _Rt(), TripStorageService(api));
  int gpsStarts = 0;
  int gpsStops = 0;
  @override
  Future<bool> startRealGpsTracking(String userId) async {
    gpsStarts++;
    return true;
  }

  @override
  void stopRealGpsTracking() => gpsStops++;
}

const _me = 'usr_me';
ConvoyModel _convoy() => ConvoyModel(
      groupId: 'GRP-PERM',
      name: 'Perm run',
      joinCode: '778899',
      createdByUserId: _me,
      createdByUserName: 'Kiran',
      createdAtEpochMs: 1,
      tripStatus: 'STARTED',
      riders: {_me: RiderModel(userId: _me, name: 'Kiran', lat: 12.9, lng: 77.5, lastSeenEpochMs: 1)},
    );

Future<void> _settle([int ms = 30]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Every call that would show a system permission dialog (permission_handler) is recorded.
  final dialogCalls = <String>[];
  setUp(() {
    dialogCalls.clear();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/charging'), (call) async => null);
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions' || call.method == 'openAppSettings') dialogCalls.add(call.method);
      return null;
    });
  });

  Future<_Convoys> liveRide() async {
    final api = ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': _convoy().toJson()}), 200);
        return http.Response('{}', 200);
      }),
      storage: const FlutterSecureStorage(),
    );
    final c = _Convoys(api);
    await c.startSession(token: 't', userId: _me);
    await _settle();
    expect(c.activeConvoy, isNotNull);
    return c;
  }

  test('denied -> granted in Settings -> resume: tracking restarts through the ride service, warnings go, no dialog', () async {
    final convoys = await liveRide();
    var location = false;
    var notifications = false;
    var checks = 0;
    final svc = PermissionRevocationSafetyService(
      convoyService: convoys,
      checkInterval: Duration.zero,
      serviceStatusStream: const Stream.empty(),
      locationServiceChecker: () async => true,
      permissionChecker: (p) async {
        checks++;
        return switch (p) {
          TripPermission.location || TripPermission.locationAlways => location,
          TripPermission.notification => notifications,
          _ => true,
        };
      },
    );
    svc.init();
    await _settle();
    expect(svc.isGranted(TripPermission.location), isFalse);
    expect(svc.hasEssentialRevocation, isTrue);
    expect(svc.revokedPermissions, contains(TripPermission.notification));
    expect(convoys.isLocationRevoked, isTrue, reason: 'the ride service stops relying on location');
    expect(convoys.activeConvoy, isNotNull, reason: 'the ride is never ended by a missing permission');
    final stopsAtDenied = convoys.gpsStops;
    final startsAtDenied = convoys.gpsStarts; // the ride start itself tried once, before the check
    expect(stopsAtDenied, greaterThan(0));

    // The rider opens Settings (the app pauses), grants both, comes back (resume).
    svc.didChangeAppLifecycleState(AppLifecycleState.inactive);
    svc.didChangeAppLifecycleState(AppLifecycleState.paused);
    location = true;
    notifications = true;
    svc.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await _settle();
    expect(svc.isGranted(TripPermission.location), isTrue);
    expect(svc.isGranted(TripPermission.notification), isTrue);
    expect(svc.hasActiveWarning, isFalse, reason: 'no banner left');
    expect(convoys.isLocationRevoked, isFalse);
    expect(convoys.gpsStarts, startsAtDenied + 1, reason: 'tracking restarted without an app restart');
    expect(convoys.trackingBeat().live, isTrue);

    // A storm of resumes (a dialog closing resumes the app): status checks only, no second start, no dialog.
    final checksBefore = checks;
    for (var i = 0; i < 10; i++) {
      svc.didChangeAppLifecycleState(AppLifecycleState.resumed);
    }
    await _settle();
    expect(checks, greaterThan(checksBefore), reason: 'resume re-reads the status');
    expect(convoys.gpsStarts, startsAtDenied + 1, reason: 'nothing changed: tracking is not restarted again');
    expect(convoys.gpsStops, stopsAtDenied);
    // The no-dialog guarantee is structural (the service only reads status; PermissionsService returns before the
    // plugin on a desktop test host), so this channel check is a tripwire for a future request path, not proof.
    expect(dialogCalls, isEmpty, reason: 'resume never asks the system for a permission');
    svc.dispose();
    convoys.dispose();
  });

  test('granted only partly (location yes, GPS switch still off): tracking waits; GPS on later resumes it once', () async {
    final convoys = await liveRide();
    var gpsOn = false;
    final svc = PermissionRevocationSafetyService(
      convoyService: convoys,
      checkInterval: Duration.zero,
      serviceStatusStream: const Stream.empty(),
      locationServiceChecker: () async => gpsOn,
      permissionChecker: (p) async => true,
    );
    svc.init();
    await _settle();
    expect(svc.isGranted(TripPermission.locationService), isFalse);
    expect(convoys.isLocationRevoked, isTrue);
    final base = convoys.gpsStarts;
    svc.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await _settle();
    expect(convoys.gpsStarts, base, reason: 'GPS still off: nothing to restart');
    gpsOn = true;
    svc.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await _settle();
    expect(convoys.gpsStarts, base + 1);
    expect(dialogCalls, isEmpty);
    svc.dispose();
    convoys.dispose();
  });

  test('coming back from Settings ends a pending ask (no "Asking..." left, no second ask)', () async {
    final guard = PermissionAskGuard(noDialogAfter: const Duration(seconds: 3), graceAfterReturn: const Duration(milliseconds: 50), maxWait: const Duration(seconds: 5));
    final never = Completer<Object?>(); // the plugin never answers (dialog suppressed / activity recreated)
    var asks = 0;
    final end = guard.run(() {
      asks++;
      return never.future;
    });
    guard.appLeft(); // Settings / dialog in front
    expect(guard.active, isTrue);
    // A second tap while it runs gets the same ask, not a second dialog.
    final again = guard.run(() {
      asks++;
      return never.future;
    });
    guard.appResumed();
    expect(await end, PermissionAskEnd.cameBack);
    expect(await again, PermissionAskEnd.cameBack);
    expect(asks, 1);
    expect(guard.active, isFalse);
  });
}
