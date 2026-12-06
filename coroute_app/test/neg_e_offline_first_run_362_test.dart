// v3.62 negative scenarios, part E (17): the first run with a bad network. For each start step (splash, Welcome,
// sign-in, Home) the gateway is unreachable, answers 500, or never answers (timeout): nothing spins for ever, the
// rider gets a plain message they can act on (retry), and nothing says "showing saved data" / "showing saved trips"
// when nothing is saved yet. Service level (the decisions the screens show); sign-in is checked through AuthService
// only (another agent is editing the sign-in screens).
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/offline_sync.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/auth/start_route_policy.dart';
import 'package:coroute_app/domain/net/offline_policy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum _Net { offline, http500, timeout }

/// The gateway as each failure looks to the app.
http.Client _bad(_Net net, {List<String>? seen}) => MockClient((req) {
      seen?.add(req.url.path);
      switch (net) {
        case _Net.offline:
          throw http.ClientException('Failed host lookup: gateway');
        case _Net.http500:
          return Future.value(http.Response(jsonEncode({'error': 'Internal error'}), 500));
        case _Net.timeout:
          return Completer<http.Response>().future; // never answers
      }
    });

Future<void> _savedSession() async {
  FlutterSecureStorage.setMockInitialValues({'coroute_jwt': 'jwt_rider_1', 'coroute_refresh': 'rt_rider_1'});
  SharedPreferences.setMockInitialValues({
    AppConstants.keyUserId: 'rider_1',
    AppConstants.keyUserRole: AppConstants.riderRole,
    AppConstants.keyUserName: 'Asha Rider',
  });
}

StartRoute _route(AuthService a, {required bool onboarded}) => StartRoutePolicy.decide(
      authLoading: a.isLoading,
      authenticated: a.isAuthenticated,
      isAdmin: a.isMasterAdmin,
      sessionUnread: a.sessionUnread,
      unreadRetriesLeft: false,
      rideBusy: false,
      onboarded: onboarded,
    );

class _Rt extends RealtimeService {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => false;
  @override
  RealtimeState get state => RealtimeState.disconnected;
  @override
  bool send(Map<String, dynamic> message) => false;
  @override
  void connect(String token, {bool adminMode = false}) {}
  @override
  void disconnect() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/charging'),
      (call) async => null,
    );
  });

  for (final net in _Net.values) {
    group('network: ${net.name}', () {
      testWidgets('splash: a saved session goes to Home without waiting for the gateway; the rider stays signed in', (tester) async {
        await _savedSession();
        final auth = AuthService(ApiClient(httpClient: _bad(net), storage: const FlutterSecureStorage()));
        for (var i = 0; i < 20 && auth.isLoading; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(auth.isLoading, isFalse, reason: 'the splash never waits on the network');
        expect(_route(auth, onboarded: true), StartRoute.home);
        // The background /me check fails (or never answers): still signed in.
        await tester.pump(const Duration(seconds: 40));
        expect(auth.isAuthenticated, isTrue, reason: 'no network is not "signed out"');
      });

      testWidgets('first launch, nothing saved: Welcome, decided without the network', (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        SharedPreferences.setMockInitialValues({});
        final seen = <String>[];
        final auth = AuthService(ApiClient(httpClient: _bad(net, seen: seen), storage: const FlutterSecureStorage()));
        for (var i = 0; i < 20 && auth.isLoading; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(auth.isLoading, isFalse);
        expect(_route(auth, onboarded: false), StartRoute.welcome);
        expect(_route(auth, onboarded: true), StartRoute.signIn);
        expect(seen, isEmpty, reason: 'nothing is asked of the gateway before Welcome');
      });

      testWidgets('sign-in: the attempt ends with a plain message (no endless spinner) and can be tried again', (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        SharedPreferences.setMockInitialValues({});
        final auth = AuthService(ApiClient(httpClient: _bad(net), storage: const FlutterSecureStorage()));
        for (var i = 0; i < 20 && auth.isLoading; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        Map<String, dynamic>? result;
        auth.loginRiderWithPassword(identifier: 'asha@example.com', password: 'Password#123').then((r) => result = r);
        for (var i = 0; i < 60 && result == null; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(result, isNotNull, reason: 'the attempt ends (timeout ${net == _Net.timeout ? 'hit' : 'not needed'})');
        expect(result!['success'], isFalse);
        final msg = '${result!['error']}';
        expect(msg.trim(), isNotEmpty);
        expect(auth.isAuthenticated, isFalse);
        expect(auth.isLoading, isFalse);
        // A second try runs again (nothing stuck "in progress").
        result = null;
        auth.loginRiderWithPassword(identifier: 'asha@example.com', password: 'Password#123').then((r) => result = r);
        for (var i = 0; i < 60 && result == null; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(result?['success'], isFalse);
      });

      // v3.62 E-17 (fixed): with no network the rider used to read "Network error: ClientException"
      // (api_client.dart); now ApiException.networkMessage gives plain words.
      testWidgets('sign-in error is in plain words (no exception type names)', (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        SharedPreferences.setMockInitialValues({});
        final auth = AuthService(ApiClient(httpClient: _bad(net), storage: const FlutterSecureStorage()));
        for (var i = 0; i < 20 && auth.isLoading; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        Map<String, dynamic>? result;
        auth.loginRiderWithPassword(identifier: 'asha@example.com', password: 'Password#123').then((r) => result = r);
        for (var i = 0; i < 60 && result == null; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect('${result?['error']}', isNot(matches(RegExp(r'Exception|Error:|runtimeType'))));
        if (net == _Net.offline) expect(result?['error'], ApiException.noInternetMessage);
      });

      testWidgets('Home trips: loading ends, a message shows, and it never claims saved trips when there are none', (tester) async {
        await _savedSession();
        final api = ApiClient(httpClient: _bad(net), storage: const FlutterSecureStorage());
        await api.init();
        final convoys = ConvoyService(api, _Rt(), TripStorageService(api));
        final plans = TripPlansService(api, convoys);
        for (var i = 0; i < 60 && (plans.loading || !plans.loadedOnce && plans.error == null); i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(plans.loading, isFalse, reason: 'no endless spinner');
        expect(plans.all, isEmpty);
        expect(plans.error, isNotNull, reason: 'something to read instead of a blank list');
        expect(plans.error!.toLowerCase(), isNot(contains('saved')), reason: 'nothing is saved on this phone yet');
        // Retry (pull to refresh) runs again and ends again.
        plans.refresh(force: true).ignore();
        await tester.pump();
        for (var i = 0; i < 60 && plans.loading; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(plans.loading, isFalse);
        plans.dispose();
        convoys.dispose();
      });
    });
  }

  testWidgets('Home trips offline WITH trips saved earlier: says so, and shows them', (tester) async {
    await _savedSession();
    final sp = await SharedPreferences.getInstance();
    await sp.setString('trip_plans_cache_v364', jsonEncode([
      {'tripId': 'TRP-1', 'name': 'Sunday ride', 'scheduledAt': DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch},
    ]));
    final api = ApiClient(httpClient: _bad(_Net.offline), storage: const FlutterSecureStorage());
    await api.init();
    final convoys = ConvoyService(api, _Rt(), TripStorageService(api));
    final plans = TripPlansService(api, convoys);
    for (var i = 0; i < 60 && (plans.loading || plans.error == null); i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(plans.all.map((t) => t.tripId), ['TRP-1']);
    expect(plans.error, 'No connection. Showing saved trips.');
    plans.dispose();
    convoys.dispose();
  });

  test('network failures map to plain words; a TLS failure says to check the date and time', () {
    expect(ApiException.networkMessage(const SocketException('Failed host lookup')), ApiException.noInternetMessage);
    expect(ApiException.networkMessage(http.ClientException('Connection refused')), ApiException.noInternetMessage);
    expect(ApiException.networkMessage(const HandshakeException('CERTIFICATE_VERIFY_FAILED')), ApiException.secureConnectionMessage);
    expect(ApiException.networkMessage(http.ClientException('HandshakeException: Handshake error in client')), ApiException.secureConnectionMessage);
    for (final m in [ApiException.noInternetMessage, ApiException.secureConnectionMessage]) {
      expect(m, isNot(contains('Exception')));
    }
  });

  group('offline pill (signed in, first run)', () {
    test('offline, nothing served from the phone yet: the pill never says "showing saved data"', () {
      final sync = OfflineSync();
      sync.noteOffline();
      expect(sync.online, isFalse);
      final line = sync.statusLine;
      expect(line, isNotEmpty, reason: 'the rider still learns they are offline');
      expect(line.toLowerCase(), isNot(contains('saved data')), reason: 'nothing saved on this phone yet');
      expect(OfflinePolicy.showStatusPill(signedIn: true, riding: false, line: line), isTrue);
      sync.dispose();
    });

    test('signed out (Welcome / sign-in): no pill at all', () {
      final sync = OfflineSync()..noteOffline();
      expect(OfflinePolicy.showStatusPill(signedIn: false, riding: false, line: sync.statusLine), isFalse);
      sync.dispose();
    });
  });
}
