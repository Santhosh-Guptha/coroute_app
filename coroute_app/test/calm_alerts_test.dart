import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/core/constants/safety_constants.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/emergency_roster.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/safety_wire.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/data/services/accel_source.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/ble_remote_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/sms_sender.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/notify/alert_policy.dart';
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/safety/accel_bucket.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/safety/crash_detector.dart';
import 'package:coroute_app/domain/safety/emergency_texts.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/ride/incident_sheet.dart';

class _TestPort extends ChangeNotifier implements SafetyPort, SafetyCalmPort, SafetySourcePort, SafetyLinkPort, SafetyCalmTextPort {
  final StreamController<TrackPoint> fixes = StreamController<TrackPoint>.broadcast();
  final List<String> cancelled = [];
  bool openSos = false;
  bool checkingForMe = false;
  bool linkUpValue = true;
  int checkingRaises = 0;
  int directRaises = 0;
  String? checkerNameValue = 'Vikram';
  ConvoyModel? convoyOverride;
  String? crashClientId;
  String? crashLinkToken;

  void changed() => notifyListeners();

  @override
  Stream<TrackPoint> get myFixes => fixes.stream;
  @override
  ConvoyModel? get activeConvoy =>
      convoyOverride ??
      ConvoyModel(
        groupId: 'G1',
        name: 'Hill Ride',
        joinCode: '123456',
        createdByUserId: 'lead',
        createdByUserName: 'Lead',
        createdAtEpochMs: 0,
      );
  @override
  String? get myUserId => 'me';
  @override
  String get myName => 'Kiran';
  @override
  String? get myPhone => null;
  @override
  bool get rideActive => true;
  @override
  bool get hasOpenSos => openSos;
  @override
  PendingSos? get pendingSos => null;
  @override
  EmergencyRoster? get emergencyRoster => null;
  @override
  RosterContact? get myEmergencyContact => const RosterContact(name: 'Asha', phone: '+919900000001');
  @override
  String? get myBloodGroup => null;
  @override
  bool get linkUp => linkUpValue;

  @override
  SosDelivery raiseSos({
    required String type,
    required double lat,
    required double lng,
    bool auto = false,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
  }) {
    directRaises++;
    return SosDelivery.sent;
  }

  @override
  SosDelivery raiseSosFrom(
    EmergencySource source, {
    required String type,
    required double lat,
    required double lng,
    bool auto = false,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) {
    directRaises++;
    return SosDelivery.sent;
  }

  @override
  bool sendCheckIn(CheckInResult result, {double? awayM}) => true;

  @override
  SosDelivery raiseCheckingCrash({
    required String type,
    required double lat,
    required double lng,
    required int countdownEndsAtMs,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) {
    checkingRaises++;
    return SosDelivery.sent;
  }

  @override
  SosDelivery raiseImmediateHelp({
    required String type,
    required double lat,
    required double lng,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) {
    directRaises++;
    return SosDelivery.sent;
  }

  @override
  void cancelCheckingCrash({ResolveReason reason = ResolveReason.cancelled}) {
    cancelled.add(reason.wire);
  }

  @override
  String? get activeCheckingCheckerName => checkerNameValue;

  @override
  bool get hasActiveCheckingForMe => checkingForMe;

  @override
  String? get activeCrashClientId => crashClientId;

  @override
  String? get activeCrashLinkToken => crashLinkToken;
}

class _FakeAccel implements AccelSource {
  @override
  Stream<AccelBucket> buckets({int samplingUs = 20000, int maxLatencyUs = 100000}) => const Stream<AccelBucket>.empty();
}

class _FakeSms implements SmsSender {
  @override
  Future<SmsCapability> capability() async => const SmsCapability(hasTelephony: true, permission: true, simReady: true);
  @override
  Future<SmsStatus> send(String to, String body) async => SmsStatus.sent;
}

class _FakeQueue implements EmergencyTextQueue {
  final List<EmergencyTextJob> enqueued = [];
  final List<String> cancelledIds = [];
  List<EmergencyTextStatus> mockStatuses = const [];

  @override
  Future<List<String>> enqueue(List<EmergencyTextJob> jobs, {required List<int> retryDelaysMs}) async {
    enqueued.addAll(jobs);
    return [for (final j in jobs) j.id];
  }

  @override
  Future<void> cancel(List<String> jobIds) async {
    cancelledIds.addAll(jobIds);
  }

  @override
  Future<List<EmergencyTextStatus>> statuses() async => mockStatuses;

  @override
  Stream<List<EmergencyTextStatus>> get updates => const Stream<List<EmergencyTextStatus>>.empty();
}

class _FakeRt extends RealtimeService {
  _FakeRt(this.features);
  final Set<String> features;
  bool connected = true;
  final List<Map<String, dynamic>> sent = [];
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  @override
  bool get isConnected => connected;
  @override
  RealtimeState get state => connected ? RealtimeState.connected : RealtimeState.disconnected;
  @override
  Set<String> get serverFeatures => features;
  @override
  bool supports(String feature) => features.contains(feature);
  @override
  bool send(Map<String, dynamic> message) {
    if (!connected) return false;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Calm Alerts rules 1-9 unit tests', () {
    test('rule 1: deliberate/manual/wearable/report sources never hold as CHECKING', () {
      for (final src in [
        EmergencySource.manual,
        EmergencySource.needHelp,
        EmergencySource.wearable,
        EmergencySource.memberReport,
        EmergencySource.nearbyReport,
        EmergencySource.notification,
      ]) {
        expect(CalmAlertPolicy.canStartAsChecking(src), isFalse, reason: '${src.wire} must go immediate red');
      }
      expect(CalmAlertPolicy.canStartAsChecking(EmergencySource.crashAuto), isTrue);
      expect(CalmAlertPolicy.canStartAsChecking(EmergencySource.manual, isLateSos: true), isTrue);
      expect(CalmAlertPolicy.canStartAsChecking(EmergencySource.manual, isLateSos: true, confirmedLate: true), isFalse);
    });

    test('rule 2: selects 1-2 nearest fresh riders within 350 m or BLE mesh', () {
      const now = 1700000000000;
      const baseLat = 12.9716;
      const baseLng = 77.5946;
      final riders = {
        'owner': RiderModel(userId: 'owner', name: 'Kiran', lat: baseLat, lng: baseLng, lastSeenEpochMs: now),
        'near1': RiderModel(userId: 'near1', name: 'A1', lat: baseLat + 0.0005, lng: baseLng, lastSeenEpochMs: now - 4000),
        'near2': RiderModel(userId: 'near2', name: 'A2', lat: baseLat + 0.0015, lng: baseLng, lastSeenEpochMs: now - 10000),
        'near3': RiderModel(userId: 'near3', name: 'A3', lat: baseLat + 0.0022, lng: baseLng, lastSeenEpochMs: now - 2000),
        'stale': RiderModel(userId: 'stale', name: 'Stale', lat: baseLat + 0.0002, lng: baseLng, lastSeenEpochMs: now - 20000),
        'far': RiderModel(userId: 'far', name: 'Far', lat: baseLat + 0.01, lng: baseLng, lastSeenEpochMs: now - 1000),
        'ble': RiderModel(
          userId: 'ble',
          name: 'BlePeer',
          lat: baseLat + 0.01,
          lng: baseLng,
          lastSeenEpochMs: now - 3000,
          isMeshPeer: true,
          lastMeshEpochMs: now - 2000,
        ),
      };
      final chosen = CalmAlertPolicy.selectCheckCandidates(
        ownerUserId: 'owner',
        lat: baseLat,
        lng: baseLng,
        riders: riders,
        nowMs: now,
      );
      expect(chosen, ['near1', 'near2']);

      final bleOnly = CalmAlertPolicy.selectCheckCandidates(
        ownerUserId: 'owner',
        lat: baseLat,
        lng: baseLng,
        riders: {'ble': riders['ble']!, 'far': riders['far']!, 'stale': riders['stale']!},
        nowMs: now,
      );
      expect(bleOnly, ['ble']);
    });

    test('rules 4 & 5: HELP / NOT_IN_SIGHT escalate; 1 OK + >20km/h or 2 OK starts veto; stopped 1 OK -> rollUp', () {
      final help = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.help,
        voterName: 'Vikram',
        existingOkCount: 0,
        ownerMovingSteadyAbove20Kmh: true,
      );
      expect(help.escalateToRed, isTrue);
      expect(help.redStatusWire, 'CONFIRMED_ACCIDENT');

      final nis = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.notInSight,
        voterName: 'Vikram',
        existingOkCount: 0,
        ownerMovingSteadyAbove20Kmh: false,
      );
      expect(nis.escalateToRed, isTrue);
      expect(nis.redStatusWire, 'ASSISTANCE_REQUESTED');

      final stopped1 = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.ok,
        voterName: 'Vikram',
        existingOkCount: 0,
        ownerMovingSteadyAbove20Kmh: false,
      );
      expect(stopped1.startVeto, isFalse);
      expect(stopped1.rollUpRequired, isTrue);

      final moving1 = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.ok,
        voterName: 'Vikram',
        existingOkCount: 0,
        ownerMovingSteadyAbove20Kmh: true,
      );
      expect(moving1.startVeto, isTrue);
      expect(moving1.rollUpRequired, isFalse);

      final twoOk = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.ok,
        voterName: 'Rohan',
        existingOkCount: 1,
        ownerMovingSteadyAbove20Kmh: false,
      );
      expect(twoOk.startVeto, isTrue);

      final lockedRed = CalmAlertPolicy.evaluateVote(
        vote: CalmCheckVoteKind.ok,
        voterName: 'Late',
        existingOkCount: 0,
        ownerMovingSteadyAbove20Kmh: true,
        alreadyRed: true,
      );
      expect(lockedRed.startVeto, isFalse);
      expect(lockedRed.escalateToRed, isFalse);
    });

    test('rule 7: presence close guard requires <= 100 m or WITH_THEM for non-owners', () {
      final alert = SosAlertModel(
        alertId: 'SOS-7',
        userId: 'kiran',
        userName: 'Kiran',
        lat: 12.9716,
        lng: 77.5946,
        alertType: 'CRASH',
        timestamp: 1000,
        responders: const [
          SosResponder(userId: 'helper', name: 'Vikram', kind: SosResponseKind.withThem, at: 1000),
        ],
      );
      final farRider = RiderModel(userId: 'lead', name: 'Lead', lat: 12.9816, lng: 77.5946, lastSeenEpochMs: 1000);
      final nearRider = RiderModel(userId: 'near', name: 'Near', lat: 12.9720, lng: 77.5946, lastSeenEpochMs: 1000);
      final withThemRider = RiderModel(userId: 'helper', name: 'Vikram', lat: 12.9916, lng: 77.5946, lastSeenEpochMs: 1000);

      expect(CalmAlertPolicy.needsPresenceToClose(alert: alert, viewerUserId: 'kiran', viewerRider: farRider), isFalse);
      expect(CalmAlertPolicy.needsPresenceToClose(alert: alert, viewerUserId: 'lead', viewerRider: farRider), isTrue);
      expect(CalmAlertPolicy.needsPresenceToClose(alert: alert, viewerUserId: 'near', viewerRider: nearRider), isFalse);
      expect(CalmAlertPolicy.needsPresenceToClose(alert: alert, viewerUserId: 'helper', viewerRider: withThemRider), isFalse);
      expect(CalmAlertPolicy.withThemRiderName(alert, const {}), 'Vikram');
    });

    test('rule 8: late queued SOS (>30s & >250m) prompts above 20 km/h and sends direct below 5 km/h', () {
      final fastLate = CalmAlertPolicy.evaluateLateSos(queuedForMs: 45000, movedSinceM: 400, speedKmh: 28);
      expect(fastLate.isLate, isTrue);
      expect(fastLate.decision, LateSosDecision.promptChecking);

      final stoppedLate = CalmAlertPolicy.evaluateLateSos(queuedForMs: 45000, movedSinceM: 400, speedKmh: 2);
      expect(stoppedLate.isLate, isTrue);
      expect(stoppedLate.decision, LateSosDecision.sendDirect);

      final freshFast = CalmAlertPolicy.evaluateLateSos(queuedForMs: 15000, movedSinceM: 400, speedKmh: 45);
      expect(freshFast.isLate, isFalse);
      expect(freshFast.decision, LateSosDecision.sendDirect);

      final confirmedLate = CalmAlertPolicy.evaluateLateSos(queuedForMs: 45000, movedSinceM: 400, speedKmh: 45, confirmedLate: true);
      expect(confirmedLate.decision, LateSosDecision.sendDirect);
    });

    test('rule 9: all-clear SMS wording & gating (sent whenever a first text went out, also from CHECKING)', () async {
      final text = CalmAlertCopy.allClearSms(
        name: 'Kiran',
        checkerName: 'Vikram',
        at: DateTime(2026, 11, 30, 8, 5),
      );
      expect(
        text,
        'CoRoute ALL CLEAR: Kiran is safe. It was a false alarm, confirmed by Vikram at 08:05. No action needed. The location link is now off.',
      );
      final riderText = CalmAlertCopy.allClearSms(name: 'Kiran', at: DateTime(2026, 11, 30, 14, 22));
      expect(
        riderText,
        'CoRoute ALL CLEAR: Kiran is safe. It was a false alarm, cancelled by rider at 14:22. No action needed. The location link is now off.',
      );

      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();
      await settings.load();
      final port = _TestPort();
      final q = _FakeQueue();
      const now = 1700000000000;
      final safety = SafetyService.forTest(
        port,
        settings,
        accel: _FakeAccel(),
        sms: _FakeSms(),
        texts: q,
        clock: () => now,
      );

      // Plan an open alert in ledger so _closeTexts has an open incident to examine.
      final ledger = EmergencyTextLedger.empty();
      final planned = ledger.planAlert(
        incident: 'inc-checking-1',
        contacts: const [RosterContact(name: 'Asha', phone: '+919900000001')],
        body: 'SOS!',
        nowMs: now,
      );
      await EmergencyTextStore.save(ledger);
      q.mockStatuses = [
        EmergencyTextStatus(id: planned.first.id, state: EmergencyTextState.sent, last3: '001', updatedAt: now),
      ];

      // v3.58.2 review: the phone's own crash text goes at the countdown end even while the alert is still
      // CHECKING. The first text went out here (status sent), so clearing from CHECKING must send ALL CLEAR.
      safety.noteMySosClosedWith(reason: 'PEER_VERIFIED_SAFE', checkerName: 'Vikram', wasChecking: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(q.enqueued.length, 1);
      expect(q.enqueued.first.body, contains('CoRoute ALL CLEAR: Kiran is safe.'));
      expect(q.enqueued.first.body, contains('confirmed by Vikram'));

      safety.dispose();
      port.dispose();
    });

    test('AlertPolicy suppresses red alarm for CHECKING except gentle ask for asked riders', () {
      const now = 1700000000000;
      final checkingAlert = SosAlertModel(
        alertId: 'SOS-CHK',
        userId: 'kiran',
        userName: 'Kiran',
        lat: 12.97,
        lng: 77.59,
        alertType: 'CRASH',
        timestamp: now,
        status: EmergencyStatus.checking,
        level: 'CHECKING',
        check: const CalmCheckState(asked: ['vikram'], checkerId: 'vikram', checkerName: 'Vikram'),
      );
      final policy = AlertPolicy();
      final packSpecs = policy.standing(const [], const AlertViewer(userId: 'other'), nowMs: now, alerts: [checkingAlert]);
      expect(packSpecs.where((s) => s.channel == AlertChannel.sos), isEmpty);

      // PushRouting & NotificationCategories register Calm Alerts push types calmly.
      expect(PushRouting.knownTypes, containsAll(['SOS_CHECK_ASK', 'SOS_CLEAR']));
      expect(PushRouting.routeFor('SOS_CHECK_ASK', const {}).destination, PushDestination.home);
      expect(PushRouting.routeFor('SOS_CLEAR', const {}).destination, PushDestination.home);
      expect(NotificationCategories.categoryOf('SOS_CHECK_ASK'), 'safety');
      expect(NotificationCategories.categoryOf('SOS_CLEAR'), 'safety');
      expect(NotificationCategories.channelFor('SOS_CHECK_ASK'), 'coroute_alerts');
    });

    test('BleRemoteService CalmRemoteBinding handles Ask, Veto, and Countdown actions', () async {
      final ble = BleRemoteService();
      var askOpen = false, vetoOpen = false, countdownOpen = false;
      var askOk = 0, askHelp = 0, vetoKeep = 0, countdownOk = 0;

      ble.calmBinding = CalmRemoteBinding(
        isAskOpen: () => askOpen,
        onAskOk: () => askOk++,
        onAskHelp: () => askHelp++,
        isVetoOpen: () => vetoOpen,
        onVetoKeep: () => vetoKeep++,
        isCountdownOpen: () => countdownOpen,
        onCountdownOk: () => countdownOk++,
      );

      // Countdown single click -> I'm OK
      countdownOpen = true;
      ble.handleKeyEvent(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration.zero));
      ble.handleKeyEvent(const KeyUpEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(milliseconds: 80)));
      await Future<void>.delayed(const Duration(milliseconds: 520));
      expect(countdownOk, 1);
      countdownOpen = false;

      // Ask open: single click -> OK, 1s hold -> Needs help
      askOpen = true;
      ble.handleKeyEvent(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 1)));
      ble.handleKeyEvent(const KeyUpEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 1, milliseconds: 80)));
      await Future<void>.delayed(const Duration(milliseconds: 520));
      expect(askOk, 1);

      ble.handleKeyEvent(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 2)));
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      ble.handleKeyEvent(const KeyUpEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 3, milliseconds: 200)));
      expect(askHelp, 1);
      askOpen = false;

      // Veto open: 1s hold -> Keep open
      vetoOpen = true;
      ble.handleKeyEvent(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 5)));
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      ble.handleKeyEvent(const KeyUpEvent(physicalKey: PhysicalKeyboardKey.mediaPlayPause, logicalKey: LogicalKeyboardKey.mediaPlayPause, timeStamp: Duration(seconds: 6, milliseconds: 200)));
      expect(vetoKeep, 1);

      ble.dispose();
    });

    test('ConvoyService integration: guarded close 403, askOk, EMERGENCY_UPDATE, PackGreen & LateSos gate', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/charging'),
        (call) async => null,
      );

      var now = 1700000000000;
      const gid = 'GRP-CALM';
      const uidMe = 'usr_me';
      final initialConvoy = ConvoyModel(
        groupId: gid,
        name: 'Calm Pack',
        joinCode: '654321',
        createdByUserId: 'usr_k',
        createdByUserName: 'Kiran',
        createdAtEpochMs: 1,
        riders: {
          uidMe: RiderModel(userId: uidMe, name: 'Vikram', lat: 12.9, lng: 77.5, speedKmh: 35, lastSeenEpochMs: now),
          'usr_k': RiderModel(userId: 'usr_k', name: 'Kiran', lat: 12.95, lng: 77.55, lastSeenEpochMs: now),
        },
        activeAlerts: [
          SosAlertModel(
            alertId: 'SOS-K',
            userId: 'usr_k',
            userName: 'Kiran',
            lat: 12.95,
            lng: 77.55,
            timestamp: now,
            status: EmergencyStatus.confirmedAccident,
          ),
        ],
      );

      final rt = _FakeRt({ProtocolFeatures.safetyNet, ProtocolFeatures.ack, ProtocolFeatures.respond, ProtocolFeatures.calmAlerts});
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/convoys/active')) {
            return http.Response(jsonEncode({'convoy': initialConvoy.toJson()}), 200);
          }
          if (req.url.path.endsWith('/sos/SOS-K/resolve')) {
            return http.Response(jsonEncode({'code': 'CLOSE_NEEDS_PRESENCE', 'message': 'Too far'}), 403);
          }
          return http.Response('{}', 200);
        }),
        storage: const FlutterSecureStorage(),
      );
      await api.setToken('tok');
      final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => now);
      await convoys.startSession(token: 'tok', userId: uidMe);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // Rule 7: non-owner remote close gets 403 CLOSE_NEEDS_PRESENCE, keeps alert open, opens GuardedClosePrompt.
      final outcome = await convoys.closeRemoteSos('SOS-K');
      expect(outcome, CloseSosOutcome.guardedNeedsPresence);
      expect(convoys.guardedClosePrompt?.alertId, 'SOS-K');
      expect(convoys.activeConvoy!.activeAlerts.any((a) => a.alertId == 'SOS-K'), isTrue);

      await convoys.askOk('SOS-K');
      expect(rt.sent.any((m) => m['type'] == 'SOS_ASK_OK' && m['alertId'] == 'SOS-K'), isTrue);
      expect(convoys.guardedClosePrompt, isNull);

      // Rule 7 (WS path): direct WS resolveSosAlert + ERROR CLOSE_NEEDS_PRESENCE restores alert & prompts.
      convoys.resolveSosAlert('SOS-K', reason: ResolveReason.resolved);
      rt.emit({'type': 'ERROR', 'code': 403, 'reason': 'CLOSE_NEEDS_PRESENCE', 'alertId': 'SOS-K', 'withThemName': 'Arjun'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(convoys.guardedClosePrompt?.alertId, 'SOS-K');
      expect(convoys.guardedClosePrompt?.withThemName, 'Arjun');
      expect(convoys.activeConvoy!.activeAlerts.any((a) => a.alertId == 'SOS-K'), isTrue);
      convoys.dismissGuardedClose();

      // EMERGENCY_UPDATE patches check & pendingClose veto.
      rt.emit({
        'type': 'EMERGENCY_UPDATE',
        'alertId': 'SOS-K',
        'status': 'CHECKING',
        'level': 'CHECKING',
        'check': {'asked': ['usr_me'], 'deadlineAt': now + 45000, 'checkerId': 'usr_me', 'checkerName': 'Vikram', 'rollUpRequired': true},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final updated = convoys.activeConvoy!.activeAlerts.firstWhere((a) => a.alertId == 'SOS-K');
      expect(updated.isChecking, isTrue);
      expect(updated.check?.rollUpRequired, isTrue);

      // ALERT_RESOLVED PEER_VERIFIED_SAFE populates 20 s PackGreen notice.
      rt.emit({'type': 'ALERT_RESOLVED', 'alertId': 'SOS-K', 'reason': 'PEER_VERIFIED_SAFE', 'checkerName': 'Vikram', 'by': 'usr_me'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(convoys.activeConvoy!.activeAlerts, isEmpty);
      expect(convoys.calmClears.length, 1);
      expect(convoys.calmClears.first.checkerName, 'Vikram');

      // Rule 8: dead-zone queued SOS (>30s, moved >250m, speed >20 km/h) opens LateSosPrompt on reconnect.
      rt.connected = false;
      convoys.raiseSos(type: 'CRASH', lat: 12.900, lng: 77.500, auto: true);
      convoys.handlePositionForTesting(Position(
        latitude: 12.905,
        longitude: 77.500,
        timestamp: DateTime.fromMillisecondsSinceEpoch(now + 40000),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 10.0, // 36 km/h (> 20 km/h)
        speedAccuracy: 1,
      ));
      now += 40000; // > 30s queued
      rt.connected = true;
      rt.emit({'type': 'SNAPSHOT', 'convoy': initialConvoy.copyWith(activeAlerts: const []).toJson()});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(convoys.lateSosPrompt, isNotNull);

      convoys.dropLateSosSafe();
      expect(convoys.lateSosPrompt, isNull);
      expect(convoys.pendingSos, isNull);

      convoys.dispose();
    });

    // v3.62 QA: "Mark as handled" by a helper who said "I'm with them" did nothing (the gateway had no REST
    // /resolve, the 404 became `failed` and the sheet just closed). Now: accepted close = veto running and the
    // alert stays open on my phone; an old gateway (404) closes over the socket; NOT_MEMBER never opens GuardedClose.
    test('v3.62: closeRemoteSos handles pendingClose, an old gateway 404 and a non-presence 403', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/charging'),
        (call) async => null,
      );
      const now = 1700000000000;
      const gid = 'GRP-HANDLED';
      final convoy = ConvoyModel(
        groupId: gid,
        name: 'Handled Pack',
        joinCode: '778899',
        createdByUserId: 'usr_me',
        createdByUserName: 'Captain',
        createdAtEpochMs: 1,
        riders: {
          'usr_me': RiderModel(userId: 'usr_me', name: 'Captain', lat: 12.9, lng: 77.5, lastSeenEpochMs: now),
          'usr_b': RiderModel(userId: 'usr_b', name: 'Bala Rao', lat: 12.95, lng: 77.55, lastSeenEpochMs: now),
        },
        activeAlerts: [
          SosAlertModel(alertId: 'SOS-B', userId: 'usr_b', userName: 'Bala Rao', lat: 12.95, lng: 77.55, timestamp: now, status: EmergencyStatus.assistanceArrived),
        ],
      );
      late http.Response Function() resolveAnswer;
      final resolveCalls = <Map<String, dynamic>>[];
      final rt = _FakeRt({ProtocolFeatures.safetyNet, ProtocolFeatures.ack, ProtocolFeatures.respond, ProtocolFeatures.calmAlerts});
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
          if (req.url.path.endsWith('/sos/SOS-B/resolve')) {
            resolveCalls.add(jsonDecode(req.body) as Map<String, dynamic>);
            return resolveAnswer();
          }
          return http.Response('{}', 200);
        }),
        storage: const FlutterSecureStorage(),
      );
      await api.setToken('tok');
      final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => now);
      await convoys.startSession(token: 'tok', userId: 'usr_me');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      bool open() => convoys.activeConvoy!.activeAlerts.any((a) => a.alertId == 'SOS-B');

      // Accepted (with them): the rider's 10 s veto runs, so the alert stays open here until ALERT_RESOLVED.
      resolveAnswer = () => http.Response(jsonEncode({'ok': true, 'closed': false, 'pendingClose': {'by': 'usr_me', 'byName': 'Captain', 'vetoUntil': now + 10000}}), 200);
      expect(await convoys.closeRemoteSos('SOS-B'), CloseSosOutcome.vetoStarted);
      expect(resolveCalls.last['reason'], 'RESOLVED');
      expect(open(), isTrue);
      expect(convoys.guardedClosePrompt, isNull);
      // Accepted but nothing closed (during CHECKING a "handled" is only an OK vote): the alert stays on screen.
      resolveAnswer = () => http.Response(jsonEncode({'ok': true, 'closed': false, 'status': 'CHECKING'}), 200);
      expect(await convoys.closeRemoteSos('SOS-B'), CloseSosOutcome.stillOpen);
      expect(open(), isTrue);
      rt.emit({'type': 'ALERT_RESOLVED', 'alertId': 'SOS-B', 'status': 'RESOLVED', 'by': 'usr_me'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(open(), isFalse);

      // A 403 that is not about presence (NOT_MEMBER) is a failure, never the GuardedClose sheet.
      rt.emit({'type': 'SNAPSHOT', 'convoy': convoy.toJson()});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(open(), isTrue);
      resolveAnswer = () => http.Response(jsonEncode({'error': 'Not a member', 'code': 'NOT_MEMBER', 'reason': 'NOT_MEMBER'}), 403);
      expect(await convoys.closeRemoteSos('SOS-B'), CloseSosOutcome.failed);
      expect(convoys.guardedClosePrompt, isNull);
      expect(open(), isTrue);

      // A gateway without the REST route (404): closed over the socket, which carries the same rule-7 guard.
      resolveAnswer = () => http.Response(jsonEncode({'error': 'Not found'}), 404);
      rt.sent.clear();
      expect(await convoys.closeRemoteSos('SOS-B'), CloseSosOutcome.closed);
      expect(rt.sent.any((m) => m['type'] == 'SOS_RESOLVE' && m['alertId'] == 'SOS-B'), isTrue);

      // The incident sheet says what happened instead of closing silently.
      expect(IncidentSheetBody.handledNote(CloseSosOutcome.vetoStarted, 'Bala Rao'), contains('Bala'));
      expect(IncidentSheetBody.handledNote(CloseSosOutcome.failed, 'Bala Rao'), isNotNull);
      expect(IncidentSheetBody.handledNote(CloseSosOutcome.stillOpen, 'Bala Rao'), contains('stays open'));
      expect(IncidentSheetBody.handledNote(CloseSosOutcome.closed, 'Bala Rao'), isNull);

      convoys.dispose();
    });

    // v3.62 audit: "I confirmed it in person" sent the same /resolve the gateway had just refused and closed the sheet.
    // Now: "I'm with them" first (stored by the gateway = presence), the close only after its ACK; a refusal says so
    // and never re-opens the GuardedClose prompt.
    test('v3.62 audit: confirmInPersonAndClose records WITH_THEM, waits for the ACK, then closes', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/charging'),
        (call) async => null,
      );
      const now = 1700000000000;
      const gid = 'GRP-INPERSON';
      final convoy = ConvoyModel(
        groupId: gid,
        name: 'In Person Pack',
        joinCode: '778800',
        createdByUserId: 'usr_lead',
        createdByUserName: 'Lead',
        createdAtEpochMs: 1,
        riders: {
          'usr_me': RiderModel(userId: 'usr_me', name: 'Captain', lat: 12.9, lng: 77.5, lastSeenEpochMs: now),
          'usr_b': RiderModel(userId: 'usr_b', name: 'Bala Rao', lat: 12.95, lng: 77.55, lastSeenEpochMs: now),
        },
        activeAlerts: [
          SosAlertModel(alertId: 'SOS-P', userId: 'usr_b', userName: 'Bala Rao', lat: 12.95, lng: 77.55, timestamp: now, status: EmergencyStatus.confirmedAccident),
        ],
      );
      late http.Response Function() resolveAnswer;
      final order = <String>[];
      final rt = _FakeRt({ProtocolFeatures.safetyNet, ProtocolFeatures.ack, ProtocolFeatures.respond, ProtocolFeatures.calmAlerts});
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
          if (req.url.path.endsWith('/sos/SOS-P/resolve')) {
            order.add('resolve');
            return resolveAnswer();
          }
          return http.Response('{}', 200);
        }),
        storage: const FlutterSecureStorage(),
      );
      await api.setToken('tok');
      final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => now);
      await convoys.startSession(token: 'tok', userId: 'usr_me');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      bool open() => convoys.activeConvoy!.activeAlerts.any((a) => a.alertId == 'SOS-P');
      Map<String, dynamic>? respond() => rt.sent.where((m) => m['type'] == 'SOS_RESPOND' && m['alertId'] == 'SOS-P').lastOrNull;

      // 1. ACKed WITH_THEM, then the close is accepted (veto runs on the rider's phone).
      resolveAnswer = () => http.Response(jsonEncode({'ok': true, 'closed': false, 'pendingClose': {'by': 'usr_me', 'byName': 'Captain', 'vetoUntil': now + 10000}}), 200);
      var done = convoys.confirmInPersonAndClose('SOS-P');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final r1 = respond();
      expect(r1, isNotNull);
      expect(r1!['kind'], SosResponseKind.withThem.wire);
      expect(order, isEmpty, reason: 'no close before the gateway stored "with them"');
      order.add('ack');
      rt.emit({'type': 'ACK', 'clientId': r1['clientId']});
      expect(await done, CloseSosOutcome.vetoStarted);
      expect(order, ['ack', 'resolve']);
      expect(convoys.guardedClosePrompt, isNull);
      expect(open(), isTrue);

      // 2. Presence recorded but the gateway still refuses: guardedNeedsPresence, and no new GuardedClose prompt.
      order.clear();
      rt.sent.clear();
      resolveAnswer = () => http.Response(jsonEncode({'code': 'CLOSE_NEEDS_PRESENCE', 'message': 'Too far'}), 403);
      done = convoys.confirmInPersonAndClose('SOS-P');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      rt.emit({'type': 'ACK', 'clientId': respond()!['clientId']});
      expect(await done, CloseSosOutcome.guardedNeedsPresence);
      expect(convoys.guardedClosePrompt, isNull);
      expect(open(), isTrue);

      // 3. The gateway refuses the answer itself (alert full / closed): never tries the close.
      order.clear();
      rt.sent.clear();
      done = convoys.confirmInPersonAndClose('SOS-P');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      rt.emit({'type': 'ERROR', 'code': 409, 'reason': 'RESPONDERS_FULL', 'message': 'Enough riders', 'clientId': respond()!['clientId']});
      expect(await done, CloseSosOutcome.failed);
      expect(order, isEmpty);

      // 4. No ACK in time (no signal): failed, no close sent.
      rt.sent.clear();
      expect(await convoys.confirmInPersonAndClose('SOS-P', ackTimeout: const Duration(milliseconds: 50)), CloseSosOutcome.failed);
      expect(order, isEmpty);

      // 5. Already "with them" on the server: straight to the close.
      rt.emit({
        'type': 'SNAPSHOT',
        'convoy': convoy.copyWith(activeAlerts: [
          SosAlertModel(
            alertId: 'SOS-P', userId: 'usr_b', userName: 'Bala Rao', lat: 12.95, lng: 77.55, timestamp: now,
            status: EmergencyStatus.assistanceArrived,
            responders: const [SosResponder(userId: 'usr_me', name: 'Captain', kind: SosResponseKind.withThem, at: now)],
          ),
        ]).toJson(),
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      rt.sent.clear();
      resolveAnswer = () => http.Response(jsonEncode({'ok': true, 'closed': true, 'status': 'RESOLVED'}), 200);
      expect(await convoys.confirmInPersonAndClose('SOS-P'), CloseSosOutcome.closed);
      expect(rt.sent.where((m) => m['type'] == 'SOS_RESPOND'), isEmpty);
      expect(order, ['resolve']);

      expect(CalmAlertCopy.guardedCloseInPersonFailed('Arjun'), 'Could not close the SOS. Ask Arjun or wait for them.');
      convoys.dispose();
    });

    testWidgets('real-crash CHECKING sends family SMS at 30 s and starts bystander siren +15 s if link drops', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();
      await settings.load();
      var now = 1700000000000;
      final port = _TestPort();
      final q = _FakeQueue();
      final safety = SafetyService.forTest(
        port,
        settings,
        accel: _FakeAccel(),
        sms: _FakeSms(),
        texts: q,
        clock: () => now,
      );

      // Raise crash alarm first (no open SOS beforehand), then server echoes CHECKING and clears PendingSos.
      safety.debugRaiseCrash(CrashEvent(impactAtMs: now, impactG: 5.5, speedBeforeKmh: 45, lat: 12.97, lng: 77.59));
      expect(port.checkingRaises, 1);
      expect(safety.alarm, isNotNull);
      expect(q.enqueued, isEmpty);

      port.openSos = true;
      port.checkingForMe = true;
      port.crashClientId = 'me-chk-1';
      port.crashLinkToken = 'AbCdEfGhIjKlMnOpQrStUv';
      port.convoyOverride = ConvoyModel(
        groupId: 'G1',
        name: 'Hill Ride',
        joinCode: '123456',
        createdByUserId: 'lead',
        createdByUserName: 'Lead',
        createdAtEpochMs: 0,
        activeAlerts: [
          SosAlertModel(
            alertId: 'SOS-1',
            userId: 'me',
            userName: 'Kiran',
            clientId: 'me-chk-1',
            lat: 12.97,
            lng: 77.59,
            timestamp: now,
            status: EmergencyStatus.checking,
            level: 'CHECKING',
          ),
        ],
      );
      port.changed();
      await tester.pump();

      // Advance clock 1 s per tick up to countdown end (30 s):
      // alarm sent, siren held initially while CHECKING, family SMS queued immediately at 30 s!
      final totalSecs = SafetyConstants.crashCountdown.inSeconds;
      for (var s = 0; s < totalSecs; s++) {
        now += 1000;
        await tester.pump(const Duration(seconds: 1));
      }
      for (var i = 0; i < 30; i++) {
        await tester.pump();
      }
      expect(safety.alarm!.sent, isTrue);
      expect(safety.alarm!.isUnresponsive, isTrue);
      expect(safety.alarm!.isSirenActive, isFalse);
      expect(q.enqueued, hasLength(1));
      expect(q.enqueued.single.kind, EmergencyTextKind.alert);
      expect(q.enqueued.single.body, contains('may have crashed'));

      // Link dropped (still CHECKING locally, no red update): at +15 s the bystander siren fallback starts!
      for (var s = 0; s < CalmAlertPolicy.checkExtraAfterCountdown.inSeconds; s++) {
        now += 1000;
        await tester.pump(const Duration(seconds: 1));
      }
      expect(safety.alarm!.isSirenActive, isTrue);

      safety.closeAlarm();
      safety.dispose();
      port.dispose();
    });

    test('admin feature switches gate Calm Alerts, peerCheck, lateSosPrompt, guardedClose & allClearText when OFF', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/charging'),
        (call) async => null,
      );

      final settings = SettingsService();
      await settings.load();
      const now = 1700000000000;
      final port = _TestPort();
      final q = _FakeQueue();
      final safety = SafetyService.forTest(
        port,
        settings,
        accel: _FakeAccel(),
        sms: _FakeSms(),
        texts: q,
        clock: () => now,
      );

      // 1) calmAlerts OFF -> crash countdown does not raise CHECKING; allClear falls back to safeNow.
      safety.featureOn = (id) => false;
      safety.debugRaiseCrash(CrashEvent(impactAtMs: now, impactG: 5.0, speedBeforeKmh: 40, lat: 12.97, lng: 77.59));
      expect(port.checkingRaises, 0);
      expect(safety.alarm!.checkerName, isNull);
      safety.alarmImOk();

      final ledger = EmergencyTextLedger.empty();
      final planned = ledger.planAlert(
        incident: 'inc-off-1',
        contacts: const [RosterContact(name: 'Asha', phone: '+919900000001')],
        body: 'SOS!',
        nowMs: now,
      );
      await EmergencyTextStore.save(ledger);
      q.mockStatuses = [
        EmergencyTextStatus(id: planned.first.id, state: EmergencyTextState.sent, last3: '001', updatedAt: now),
      ];
      // allClearText OFF (with calmAlerts ON) -> falls back to older safeNow wording.
      safety.featureOn = (id) => id != 'allClearText';
      safety.noteMySosClosedWith(reason: 'PEER_VERIFIED_SAFE', checkerName: 'Vikram', wasChecking: false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(q.enqueued, hasLength(1));
      expect(q.enqueued.first.body, contains('is safe now'));
      expect(q.enqueued.first.body, isNot(contains('CoRoute ALL CLEAR')));

      // peerCheck OFF -> hides checkerName and AlertPolicy emits no ask alert.
      safety.featureOn = (id) => id != 'peerCheck';
      safety.debugRaiseCrash(CrashEvent(impactAtMs: now + 1000, impactG: 5.0, speedBeforeKmh: 40, lat: 12.97, lng: 77.59));
      expect(safety.alarm!.checkerName, isNull);
      safety.alarmImOk();

      final checkingAlert = SosAlertModel(
        alertId: 'SOS-CHK-2',
        userId: 'kiran',
        userName: 'Kiran',
        lat: 12.97,
        lng: 77.59,
        alertType: 'CRASH',
        timestamp: now,
        status: EmergencyStatus.checking,
        level: 'CHECKING',
        check: const CalmCheckState(asked: ['vikram'], checkerId: 'vikram', checkerName: 'Vikram'),
      );
      final sosEv = TimelineEventModel(
        eventId: 'EV-2',
        groupId: 'G1',
        type: 'SOS',
        userId: 'kiran',
        userName: 'Kiran',
        lat: 12.97,
        lng: 77.59,
        data: const {'alertId': 'SOS-CHK-2', 'alertType': 'CRASH'},
        open: true,
        startedAt: now,
      );
      final policy = AlertPolicy();
      expect(
        policy.standing([sosEv], const AlertViewer(userId: 'vikram'), nowMs: now, alerts: [checkingAlert], calmAlertsOn: true, peerCheckOn: false),
        isEmpty,
      );
      // Round 3 item 3: CHECKING never raises red AlertChannel.sos even when calmAlertsOn reads false.
      expect(
        policy.standing([sosEv], const AlertViewer(userId: 'vikram'), nowMs: now, alerts: [checkingAlert], calmAlertsOn: false),
        isEmpty,
      );
      expect(
        policy.standing([sosEv], const AlertViewer(userId: 'other'), nowMs: now, alerts: [checkingAlert], calmAlertsOn: false),
        isEmpty,
      );
      // Round 3 item 2: CHECKING with empty asked never emits pack notification or voice line.
      final emptyAskChecking = checkingAlert.copyWith(check: const CalmCheckState(asked: []));
      expect(
        policy.standing([sosEv], const AlertViewer(userId: 'vikram'), nowMs: now, alerts: [emptyAskChecking], calmAlertsOn: true, peerCheckOn: true),
        isEmpty,
      );

      safety.dispose();
      port.dispose();

      // 2) ConvoyService gates lateSosPrompt & guardedClose & calmClears via FeatureFlagsService.
      var cNow = 1700000000000;
      const gid = 'GRP-FF';
      final convoy = ConvoyModel(
        groupId: gid,
        name: 'Flags Pack',
        joinCode: '112233',
        createdByUserId: 'lead',
        createdByUserName: 'Lead',
        createdAtEpochMs: 1,
        riders: {
          'usr_me': RiderModel(userId: 'usr_me', name: 'Vikram', lat: 12.9, lng: 77.5, speedKmh: 35, lastSeenEpochMs: cNow),
          'usr_k': RiderModel(userId: 'usr_k', name: 'Kiran', lat: 12.95, lng: 77.55, lastSeenEpochMs: cNow),
        },
        activeAlerts: [
          SosAlertModel(alertId: 'SOS-K', userId: 'usr_k', userName: 'Kiran', lat: 12.95, lng: 77.55, timestamp: cNow),
        ],
      );
      final ff = FeatureFlagsService(ApiClient(), autoStart: false);
      ff.applyPayload({
        'flags': {'calmAlerts': true, 'peerCheck': false, 'lateSosPrompt': false, 'guardedClose': false, 'allClearText': false},
        'updatedAt': cNow,
      });
      final rt = _FakeRt({ProtocolFeatures.safetyNet, ProtocolFeatures.ack, ProtocolFeatures.respond, ProtocolFeatures.calmAlerts});
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/convoys/active')) return http.Response(jsonEncode({'convoy': convoy.toJson()}), 200);
          return http.Response('{}', 200);
        }),
        storage: const FlutterSecureStorage(),
      );
      await api.setToken('tok');
      final convoys = ConvoyService(api, rt, TripStorageService(api), clock: () => cNow);
      convoys.featureOn = FeatureFlagsService.on;
      await convoys.startSession(token: 'tok', userId: 'usr_me');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // guardedClose OFF: SOS_ASK_OK and 403 CLOSE_NEEDS_PRESENCE do not surface prompts.
      rt.emit({'type': 'SOS_ASK_OK', 'alertId': 'SOS-K', 'by': 'usr_k', 'byName': 'Kiran'});
      rt.emit({'type': 'ERROR', 'code': 403, 'reason': 'CLOSE_NEEDS_PRESENCE', 'alertId': 'SOS-K'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(convoys.askOkNotice, isNull);
      expect(convoys.guardedClosePrompt, isNull);

      // lateSosPrompt OFF: dead-zone queued SOS sends directly instead of holding on LateSosPrompt.
      rt.connected = false;
      convoys.raiseSos(type: 'CRASH', lat: 12.900, lng: 77.500, auto: true);
      convoys.handlePositionForTesting(Position(
        latitude: 12.905,
        longitude: 77.500,
        timestamp: DateTime.fromMillisecondsSinceEpoch(cNow + 40000),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 10.0,
        speedAccuracy: 1,
      ));
      cNow += 40000;
      rt.connected = true;
      rt.emit({'type': 'SNAPSHOT', 'convoy': convoy.copyWith(activeAlerts: const []).toJson()});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(convoys.lateSosPrompt, isNull);
      expect(rt.sent.any((m) => m['type'] == 'SOS'), isTrue);

      convoys.dispose();
      ff.dispose();
    });
  });
}
