// v3.62 safety (calm-alerts / repeat-gate / voice audit): the red SOS after a "check on Ravi" ask is a fresh full
// alarm; INCIDENT / NO_REPLY / NO_SIGNAL repeats ring again; voice "I'm OK" never claims a close it did not make.
import 'package:coroute_app/core/ui/ride_alert.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_models.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/data/services/alert_service.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/timeline_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/data/services/voice_command_service.dart';
import 'package:coroute_app/data/services/voice_service.dart';
import 'package:coroute_app/domain/notify/alert_policy.dart';
import 'package:coroute_app/domain/notify/alert_priority.dart';
import 'package:coroute_app/domain/notify/alert_repeat_gate.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/voice/voice_grammar.dart';
import 'package:coroute_app/presentation/alerts/alert_tiers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine implements VoiceEngine, VoiceEngineLanguage {
  final List<String> lines = [];
  @override
  String language = 'en';
  @override
  Future<bool> init() async => true;
  @override
  Future<bool> speak(String text, {required bool interrupt, required String id, bool isEmergency = false, bool pauseOthers = false}) async {
    lines.add(text);
    return true;
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> release() async {}
}

class _Shown {
  final int id;
  final String? title;
  final AndroidNotificationDetails? android;
  _Shown(this.id, this.title, this.android);
}

class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final List<_Shown> shows = [];
  final List<int> cancels = [];

  @override
  Future<bool?> initialize(InitializationSettings initializationSettings,
          {DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
          DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse}) async =>
      true;

  @override
  T? resolvePlatformSpecificImplementation<T extends FlutterLocalNotificationsPlatform>() => null;

  @override
  Future<void> show(int id, String? title, String? body, NotificationDetails? notificationDetails, {String? payload}) async {
    shows.add(_Shown(id, title, notificationDetails?.android));
  }

  @override
  Future<void> cancel(int id, {String? tag}) async => cancels.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeConvoys extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId;
  @override
  ConvoyModel? activeConvoy;
  @override
  String? myUserId;
  @override
  int networkRevision = 0;
  @override
  List<AssistRequest> assistRequests = const [];
  @override
  List<AssistNotice> assistNotices = const [];
  @override
  List<HazardWarning> hazards = const [];
  @override
  List<Encounter> encounters = const [];

  void bump() {
    networkRevision++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTimeline extends ChangeNotifier implements TimelineService {
  @override
  String? groupId;
  @override
  List<TimelineEventModel> events = const [];
  void bump() => notifyListeners();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VoteConvoy extends ConvoyService {
  _VoteConvoy(ApiClient api) : super(api, RealtimeService(), TripStorageService(api));
  final List<(String, CalmCheckVoteKind)> votes = [];
  @override
  Future<void> voteCheck(String alertId, CalmCheckVoteKind vote) async => votes.add((alertId, vote));
}

const gid = 'GRP-362';
const me = 'u_me';
const ravi = 'u_ravi';

ConvoyModel _convoy({required String leadId, List<SosAlertModel> alerts = const []}) => ConvoyModel(
      groupId: gid,
      name: 'Ride',
      joinCode: '362362',
      tripStatus: 'STARTED',
      createdByUserId: leadId,
      createdByUserName: 'Lead',
      createdAtEpochMs: 1000,
      activeAlerts: alerts,
      riders: {
        me: RiderModel(userId: me, name: 'Me', role: leadId == me ? 'LEAD' : 'PACK', lat: 12.90, lng: 77.50, lastSeenEpochMs: 1000),
        ravi: RiderModel(userId: ravi, name: 'Ravi', role: 'PACK', lat: 12.905, lng: 77.505, lastSeenEpochMs: 1000),
      },
    );

SosAlertModel _checking(int now) => SosAlertModel(
      alertId: 'A1',
      userId: ravi,
      userName: 'Ravi',
      lat: 12.905,
      lng: 77.505,
      alertType: 'CRASH',
      timestamp: now,
      status: EmergencyStatus.checking,
      level: 'CHECKING',
      check: const CalmCheckState(asked: [me], checkerId: me, checkerName: 'Me'),
    );

TimelineEventModel _sosEvent(int now) => TimelineEventModel(
      eventId: 'EV-SOS-1',
      groupId: gid,
      userId: ravi,
      userName: 'Ravi',
      type: 'SOS',
      startedAt: now,
      open: true,
      data: const {'alertId': 'A1', 'alertType': 'CRASH'},
    );

TimelineEventModel _incident(int startedAt, {String id = 'EV-INC-1'}) => TimelineEventModel(
      eventId: id,
      groupId: gid,
      userId: ravi,
      userName: 'Ravi',
      type: 'POSSIBLE_INCIDENT',
      startedAt: startedAt,
      open: true,
      data: const {'fromKmh': 52},
    );

TimelineEventModel _stopped(int startedAt, {String id = 'EV-STOP-1'}) => TimelineEventModel(
      eventId: id,
      groupId: gid,
      userId: ravi,
      userName: 'Ravi',
      type: 'STOPPED',
      startedAt: startedAt,
      open: true,
    );

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 60));

int _idOf(String key) => AlertSpec(key, AlertChannel.alerts, '', '').id;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => AlertService.urgentPoster = null);

  group('v3.62 safety: calm-alerts ask vs red SOS (finding 1)', () {
    test('the ask has its own key under SOS: (cockpit, tier and priority unchanged), never the red SOS key', () {
      const now = 1700000000000;
      final policy = AlertPolicy();
      final ask = policy.standing([_sosEvent(now)], const AlertViewer(userId: me), nowMs: now, alerts: [_checking(now)]);
      expect(ask.map((a) => a.key), ['${AlertPolicy.checkPrefix}A1']);
      expect(ask.single.key, 'SOS:CHECK:A1');
      expect(ask.single.channel, AlertChannel.alerts);
      expect(ask.single.key.startsWith(AlertPolicy.sosPrefix), isTrue, reason: 'the cockpit skips SOS: keys (drawn by its ask card)');
      expect(priorityForKey(ask.single.key, channel: ask.single.channel), AlertPriority.sos);
      expect(tierFor(ask.single), AlertTier.critical);

      final red = policy.standing([_sosEvent(now)], const AlertViewer(userId: me), nowMs: now,
          alerts: [_checking(now).copyWith(status: EmergencyStatus.confirmedAccident, level: 'EMERGENCY')]);
      expect(red.single.key, 'SOS:A1');
      expect(red.single.channel, AlertChannel.sos);
      expect(red.single.id, isNot(ask.single.id));
    });

    test('ask -> red SOS: the red SOS is a fresh full alarm (full-screen, sound, spoken) and the ask is removed', () async {
      var now = DateTime.now().millisecondsSinceEpoch;
      final engine = _Engine();
      final voice = VoiceService(SettingsService(), engine: engine, clock: () => now);
      final plugin = _FakePlugin();
      final urgent = <int>[];
      AlertService.urgentPoster = (id, channelId, title, body) async {
        urgent.add(id);
        return true;
      };
      final convoys = _FakeConvoys()
        ..activeGroupId = gid
        ..myUserId = me
        ..activeConvoy = _convoy(leadId: 'u_lead', alerts: [_checking(now)]);
      final timeline = _FakeTimeline()
        ..groupId = gid
        ..events = [_sosEvent(now)];
      final svc = AlertService(convoys, timeline, plugin: plugin, voice: voice, clock: () => now);
      svc.didChangeAppLifecycleState(AppLifecycleState.paused); // phone in the pocket
      convoys.bump();
      await _settle();
      timeline.bump();
      await _settle();

      final askId = _idOf('SOS:CHECK:A1');
      final sosId = _idOf('SOS:A1');
      expect(plugin.shows.map((s) => s.id), contains(askId));
      expect(urgent, isEmpty, reason: 'the gentle ask is never the red alarm');
      expect(engine.lines.where((l) => l == CalmAlertCopy.voiceAsk('Ravi')), hasLength(1));

      // The server turns it red (countdown ended / help vote).
      now += 30000;
      convoys.activeConvoy = _convoy(leadId: 'u_lead', alerts: [_checking(now).copyWith(status: EmergencyStatus.confirmedAccident, level: 'EMERGENCY')]);
      convoys.bump();
      await _settle();

      expect(urgent, [sosId], reason: 'posted as a new alarm (full-screen lock alert), not as an update of the ask');
      expect(plugin.cancels, contains(askId), reason: 'the ask notification goes away when it turns red');
      expect(engine.lines.length, greaterThanOrEqualTo(2));
      expect(engine.lines.last, contains('Ravi'), reason: 'the red SOS is spoken although the ask was spoken before');

      svc.dispose();
    });

    test('red SOS without a native poster: posted with sound and onlyAlertOnce false', () async {
      var now = DateTime.now().millisecondsSinceEpoch;
      final plugin = _FakePlugin();
      final convoys = _FakeConvoys()
        ..activeGroupId = gid
        ..myUserId = me
        ..activeConvoy = _convoy(leadId: 'u_lead', alerts: [_checking(now)]);
      final timeline = _FakeTimeline()
        ..groupId = gid
        ..events = [_sosEvent(now)];
      final svc = AlertService(convoys, timeline, plugin: plugin, clock: () => now);
      svc.didChangeAppLifecycleState(AppLifecycleState.paused);
      convoys.bump();
      await _settle();
      timeline.bump();
      await _settle();
      now += 30000;
      convoys.activeConvoy = _convoy(leadId: 'u_lead', alerts: [_checking(now).copyWith(status: EmergencyStatus.confirmedAccident, level: 'EMERGENCY')]);
      convoys.bump();
      await _settle();
      final red = plugin.shows.where((s) => s.id == _idOf('SOS:A1')).toList();
      expect(red, hasLength(1));
      expect(red.single.android!.onlyAlertOnce, isFalse);
      expect(red.single.android!.silent, isFalse);
      expect(red.single.android!.playSound, isTrue);
      expect(red.single.android!.enableVibration, isTrue);
      svc.dispose();
    });
  });

  group('v3.62 safety: calm-alerts all clear (finding 1)', () {
    Future<(AlertService, _FakePlugin, _FakeConvoys, _FakeTimeline, List<int>)> asked(int Function() clock) async {
      final plugin = _FakePlugin();
      final urgent = <int>[];
      AlertService.urgentPoster = (id, channelId, title, body) async {
        urgent.add(id);
        return true;
      };
      final convoys = _FakeConvoys()
        ..activeGroupId = gid
        ..myUserId = me
        ..activeConvoy = _convoy(leadId: 'u_lead', alerts: [_checking(clock())]);
      final timeline = _FakeTimeline()
        ..groupId = gid
        ..events = [_sosEvent(clock())];
      final svc = AlertService(convoys, timeline, plugin: plugin, clock: clock);
      svc.didChangeAppLifecycleState(AppLifecycleState.paused);
      convoys.bump();
      await _settle();
      timeline.bump();
      await _settle();
      expect(plugin.shows.map((s) => s.id), contains(_idOf('SOS:CHECK:A1')));
      return (svc, plugin, convoys, timeline, urgent);
    }

    test('alert cleared while its timeline SOS entry is still open: no red alarm, the ask is removed', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final (svc, plugin, convoys, timeline, urgent) = await asked(() => now);
      // ALERT_RESOLVED removes the live alert first; the timeline entry closes a moment later.
      convoys.activeConvoy = _convoy(leadId: 'u_lead');
      convoys.bump();
      await _settle();
      expect(urgent, isEmpty, reason: 'an all clear must never ring as a red SOS');
      expect(plugin.shows.where((s) => s.id == _idOf('SOS:A1')), isEmpty);
      expect(plugin.cancels, contains(_idOf('SOS:CHECK:A1')));
      timeline.events = [];
      timeline.bump();
      await _settle();
      expect(urgent, isEmpty);
      svc.dispose();
    });

    test('timeline entry closed first, then the alert cleared: the ask is removed, nothing red', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final (svc, plugin, convoys, timeline, urgent) = await asked(() => now);
      timeline.events = [];
      timeline.bump();
      await _settle();
      expect(plugin.cancels, contains(_idOf('SOS:CHECK:A1')));
      convoys.activeConvoy = _convoy(leadId: 'u_lead');
      convoys.bump();
      await _settle();
      expect(urgent, isEmpty);
      expect(plugin.shows.where((s) => s.id == _idOf('SOS:A1')), isEmpty);
      svc.dispose();
    });
  });

  group('v3.62 safety: repeat gate (finding 2)', () {
    test('INCIDENT / NO_REPLY / NO_SIGNAL always ring again; OFFLINE / STALE / STOPPED stay gated', () {
      const t0 = 1700000000000;
      final g = AlertRepeatGate();
      for (final k in ['INCIDENT:u1', 'NO_REPLY:u1', 'NO_SIGNAL:u1']) {
        g.ended(k, t0);
        expect(g.mayRing(k, t0 + 60000), isTrue, reason: k);
        expect(g.isRecentRepeat(k, t0 + 60000), isTrue, reason: k);
        expect(AlertRepeatGate.alwaysRings(k), isTrue);
      }
      for (final k in ['OFFLINE:u1', 'STALE:u1', 'STOPPED:u1']) {
        g.ended(k, t0);
        expect(g.mayRing(k, t0 + 60000), isFalse, reason: k);
        expect(AlertRepeatGate.alwaysRings(k), isFalse);
      }
      expect(AlertRepeatGate.alwaysRingPrefixes, [AlertPolicy.incidentPrefix, AlertPolicy.noReplyPrefix, AlertPolicy.noSignalPrefix]);
    });

    test('a repeat possible incident rings (notification not silent) and is spoken again; a repeat STOPPED does not', () async {
      var now = DateTime.now().millisecondsSinceEpoch;
      final engine = _Engine();
      final voice = VoiceService(SettingsService(), engine: engine, clock: () => now);
      final plugin = _FakePlugin();
      final convoys = _FakeConvoys()
        ..activeGroupId = gid
        ..myUserId = me
        ..activeConvoy = _convoy(leadId: me);
      final timeline = _FakeTimeline()
        ..groupId = gid
        ..events = [_incident(now), _stopped(now - const Duration(minutes: 25).inMilliseconds)];
      final svc = AlertService(convoys, timeline, plugin: plugin, voice: voice, clock: () => now);
      svc.didChangeAppLifecycleState(AppLifecycleState.paused);
      convoys.bump();
      await _settle();
      timeline.bump();
      await _settle();
      final incId = _idOf('INCIDENT:$ravi');
      final stopId = _idOf('STOPPED:$ravi');
      expect(plugin.shows.where((s) => s.id == incId), hasLength(1));
      expect(plugin.shows.where((s) => s.id == stopId), hasLength(1));
      final spokenBefore = engine.lines.length;
      expect(spokenBefore, 2);

      // Both go away (rider answered / moved) ...
      now += 60000;
      timeline.events = [];
      timeline.bump();
      await _settle();
      // ... and come back 2 min later (a second sudden stop, a second long stop).
      now += 120000;
      timeline.events = [_incident(now, id: 'EV-INC-2'), _stopped(now - const Duration(minutes: 25).inMilliseconds, id: 'EV-STOP-2')];
      timeline.bump();
      await _settle();

      final inc = plugin.shows.where((s) => s.id == incId).toList();
      expect(inc, hasLength(2));
      expect(inc.last.android!.silent, isFalse, reason: 'the repeat possible incident must sound');
      final stop = plugin.shows.where((s) => s.id == stopId).toList();
      expect(stop, hasLength(2));
      expect(stop.last.android!.silent, isTrue, reason: 'STOPPED repeats stay quiet (v3.64 flap fix)');
      expect(engine.lines.length, spokenBefore + 1, reason: 'only the possible incident is spoken again');
      expect(engine.lines.last, contains('Ravi'));
      svc.dispose();
    });
  });

  group('v3.62 safety: voice calm answers (finding 6)', () {
    late _VoteConvoy convoy;
    late _Engine engine;
    late VoiceCommandService vc;

    SosAlertModel alert(String id, String user, {bool checking = false, List<String> asked = const []}) => SosAlertModel(
          alertId: id,
          userId: user,
          userName: user,
          lat: 12.9,
          lng: 77.5,
          timestamp: 1000,
          status: checking ? EmergencyStatus.checking : EmergencyStatus.confirmedAccident,
          level: checking ? 'CHECKING' : 'EMERGENCY',
          check: checking ? CalmCheckState(asked: asked) : null,
        );

    void setAlerts(List<SosAlertModel> alerts) {
      convoy.setActiveConvoyForTesting(ConvoyModel(
        groupId: 'g1',
        name: 'Ride',
        joinCode: 'VC1',
        createdByUserId: 'u_lead',
        createdByUserName: 'Lead',
        createdAtEpochMs: 1000,
        tripStatus: 'STARTED',
        activeAlerts: alerts,
        riders: {me: RiderModel(userId: me, name: 'Me', lat: 12.9, lng: 77.5, lastSeenEpochMs: 1000)},
      ));
    }

    setUp(() {
      final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
      convoy = _VoteConvoy(api)..setMyUserIdForTesting(me);
      engine = _Engine();
      vc = VoiceCommandService(
        convoyService: convoy,
        voiceService: VoiceService(SettingsService(), engine: engine),
        featureOn: (id) => const {'voiceCommands': true, 'calmAlerts': true, 'peerCheck': true}[id] ?? false,
      );
    });

    test('"I\'m OK" with my own SOS open: never "Marked safe", the SOS stays on, nothing is voted', () async {
      setAlerts([alert('MINE', me)]);
      expect(VoiceGrammar.match("i'm ok")?.kind ?? VoiceGrammar.match('im ok')?.kind, VoiceIntentKind.calmOk);
      await vc.processTranscript('im ok');
      await _settle();
      expect(vc.doneTitle, 'SOS still on');
      expect(engine.lines, contains(VoiceCalmCopy.ownSosStillOn));
      expect(VoiceCalmCopy.ownSosStillOn, 'Your SOS is still on. Open the app to close it.');
      expect(engine.lines, isNot(contains('Marked safe.')));
      expect(convoy.votes, isEmpty);
      expect(convoy.activeConvoy!.activeAlerts.single.resolved, isFalse);
    });

    test('"He\'s OK" votes only on the alert I was asked about, then says "Sent."', () async {
      setAlerts([
        alert('RED', 'u_x'), // another rider's red SOS: not an ask
        alert('OTHER_ASK', 'u_y', checking: true, asked: ['u_z']), // a check asked of someone else
        alert('MY_ASK', ravi, checking: true, asked: [me]),
      ]);
      await vc.processTranscript('hes ok');
      await _settle();
      expect(convoy.votes, [('MY_ASK', CalmCheckVoteKind.ok)]);
      expect(engine.lines, contains(VoiceCalmCopy.sent));
      expect(engine.lines, isNot(contains('Marked safe.')));
    });

    test('no ask for me: no vote on another rider\'s open alert, no false confirmation', () async {
      setAlerts([alert('RED', 'u_x')]);
      await vc.processTranscript('hes ok');
      await _settle();
      await vc.processTranscript('he needs help');
      await _settle();
      expect(convoy.votes, isEmpty);
      expect(engine.lines, isNot(contains('Marked safe.')));
      expect(engine.lines, isNot(contains('Help sent.')));
      expect(engine.lines, contains(VoiceCalmCopy.noCheck));
      expect(engine.lines, contains(VoiceCalmCopy.noCheckSayHelp));
    });
  });
}
