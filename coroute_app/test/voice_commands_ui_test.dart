import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/network_models.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/outbox_item.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/road_hazard_telemetry.dart';
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/ride_mic_hub.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/voice_command_service.dart';
import 'package:coroute_app/domain/safety/calm_alert_policy.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/domain/voice/road_report_policy.dart';
import 'package:coroute_app/domain/voice/voice_grammar.dart';
import 'package:coroute_app/presentation/rider/live_cockpit_map_screen.dart';
import 'package:coroute_app/presentation/rider/widgets/voice_cards.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';
import 'package:coroute_app/presentation/settings/voice_settings_screen.dart';
import 'helpers/new_screens_off.dart';

class _NoopWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

class _FakeRecognizerPort implements SpeechRecognizerPort {
  @override
  void Function(List<SpeechCandidate> candidates, bool isFinal)? onResult;
  @override
  void Function(double rmsDb)? onRmsChanged;
  @override
  void Function(String state, {String? reason})? onStateChanged;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> startListening({
    required String language,
    Duration maxDuration = const Duration(seconds: 4),
  }) async =>
      true;

  @override
  Future<void> stopListening() async {}

  @override
  void dispose() {}
}

class _UiAuth extends ChangeNotifier implements AuthService {
  @override
  String? currentUserId = 'usr_me';
  @override
  String? currentUserName = 'Vikram';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isGetter ? null : super.noSuchMethod(invocation);
}

class _UiConvoys extends ChangeNotifier implements ConvoyService {
  @override
  String? activeGroupId = 'GRP-VC';
  @override
  ConvoyModel? activeConvoy;
  @override
  Map<String, ConvoyModel> allConvoys = {};
  @override
  String? myUserId = 'usr_me';
  @override
  bool get myLocationHidden => false;
  @override
  Stream<TrackPoint> get myFixes => const Stream.empty();
  @override
  Stream<RoadHazardObservation> get incomingRoadHazards => const Stream.empty();
  @override
  Stream<VoiceNoteEvent> get voiceNotes => const Stream.empty();
  @override
  bool canEditRoute = true;
  @override
  bool get canChangeGroupSettings => true;
  @override
  bool get isSettingsOnlyTripHead => false;
  @override
  bool get canEndTrip => true;
  @override
  bool isOnline = true;
  @override
  bool isRealGpsActive = true;
  @override
  double? get myFixAccuracyM => 5.0;
  @override
  bool get serverUnreachable => false;
  @override
  bool get serverBusy => false;
  @override
  bool get lastErrorIsServerBusy => false;
  @override
  bool get conservingBattery => false;
  @override
  bool get heatSaverActive => false;
  @override
  bool get isLowBattery => false;
  @override
  bool get batterySaverActive => false;
  @override
  bool get leaveRequestedFromNotification => false;
  @override
  bool get sosRequestedFromNotification => false;
  @override
  int get p2pMeshPeerCount => 0;
  @override
  bool get pillionNeedsSeat => false;
  @override
  bool get supportsPillionSeat => false;
  @override
  bool get supportsRideRoles => true;
  @override
  bool get supportsCalmAlerts => true;
  @override
  List<CalmClearNotice> calmClears = const [];
  @override
  GuardedClosePrompt? guardedClosePrompt;
  @override
  AskOkNotice? askOkNotice;
  @override
  LateSosPrompt? lateSosPrompt;
  @override
  PendingSos? pendingSos;
  @override
  List<AssistRequest> get assistRequests => const [];
  @override
  List<AssistNotice> get assistNotices => const [];
  @override
  List<Encounter> get encounters => const [];
  @override
  List<HazardWarning> get hazards => const [];
  @override
  List<RoadHazardObservation> get roadHazards => const [];
  @override
  List<OutboxItem> get outbox => const [];
  @override
  bool supports(dynamic feature) => true;
  @override
  bool Function(String id)? featureOn;
  @override
  bool Function()? rideMoving;
  @override
  int unreadChat(String gid) => 0;

  void bump() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isGetter ? null : super.noSuchMethod(invocation);
}

void main() {
  Widget harness(Widget child, AppPalette palette) {
    AppTheme.use(palette);
    return MaterialApp(
      theme: AppTheme.themeFor(palette),
      home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(12), child: child))),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final palette in [AppPalette.light, AppPalette.dark]) {
    final label = palette == AppPalette.light ? 'light' : 'dark';

    testWidgets('Voice compact riding cards render cleanly with >= 64 px targets ($label)', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Listening card
      await tester.pumpWidget(harness(const VoiceListeningCard(rmsLevel: 0.7), palette));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('voice_listening_card')), findsOneWidget);
      expect(find.text('Listening…'), findsOneWidget);

      // 2. Done card
      await tester.pumpWidget(harness(const VoiceDoneCard(title: 'Regroup sent'), palette));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('voice_done_card')), findsOneWidget);
      expect(find.text('Regroup sent'), findsOneWidget);

      // 3. SayAgain card
      await tester.pumpWidget(harness(const VoiceSayAgainCard(), palette));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('voice_say_again_card')), findsOneWidget);
      expect(find.text('Say again?'), findsOneWidget);

      // 4. Confirm card (64 px Yes / Cancel)
      var confirmYes = 0, confirmCancel = 0;
      await tester.pumpWidget(harness(
        VoiceConfirmCard(
          title: 'End ride for everyone?',
          secondsLeft: 5,
          onConfirm: () => confirmYes++,
          onCancel: () => confirmCancel++,
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('voice_confirm_yes_btn'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('voice_confirm_cancel_btn'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('voice_confirm_yes_btn')));
      await tester.tap(find.byKey(const Key('voice_confirm_cancel_btn')));
      expect(confirmYes, 1);
      expect(confirmCancel, 1);

      // 5. VoiceSosCountdownCard (64 px Send now / Cancel)
      var sosSend = 0, sosCancel = 0;
      await tester.pumpWidget(harness(
        VoiceSosCountdownCard(
          secondsLeft: 5,
          onSendNow: () => sosSend++,
          onCancel: () => sosCancel++,
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('voice_sos_send_btn'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('voice_sos_cancel_btn'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('voice_sos_send_btn')));
      await tester.tap(find.byKey(const Key('voice_sos_cancel_btn')));
      expect(sosSend, 1);
      expect(sosCancel, 1);

      // 6. ReportSent card (64 px Undo)
      var undo = 0;
      await tester.pumpWidget(harness(
        VoiceReportSentCard(title: 'Speed breaker marked', onUndo: () => undo++),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('voice_report_undo_btn'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('voice_report_undo_btn')));
      expect(undo, 1);

      // 7. ReportHeard card ("200 m | Speed breaker / from Ravi")
      await tester.pumpWidget(harness(
        const VoiceReportHeardCard(
          report: ActiveHeardReport(
            hazardId: 'h1',
            type: SpokenRoadReportType.speedBreaker,
            distanceM: 200,
            reporterFirstName: 'Ravi',
            lat: 17.4,
            lng: 78.4,
          ),
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('voice_report_heard_card')), findsOneWidget);
      expect(find.text('200 m'), findsOneWidget);
      expect(find.text('Speed breaker'), findsOneWidget);
      expect(find.text('from Ravi'), findsOneWidget);

      // 8. VoiceNote card
      await tester.pumpWidget(harness(
        const VoiceNoteCard(
          senderFirstName: 'Kiran',
          transcript: 'stopping for chai ahead',
          ageText: '12 s',
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('voice_note_card')), findsOneWidget);

      // 9. AssistantAnswer card (64 px Route button)
      var routed = 0;
      await tester.pumpWidget(harness(
        VoiceAssistantAnswerCard(
          answer: AssistantAnswerView(
            title: 'HP Petrol · 1.2 km',
            detail: 'Tap Route to open maps',
            actionLabel: 'Route',
            onAction: () => routed++,
          ),
        ),
        palette,
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('voice_assistant_action_btn'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('voice_assistant_action_btn')));
      expect(routed, 1);

      // 10. OpenMaps bubble card (64 px Back button)
      var back = 0;
      await tester.pumpWidget(harness(VoiceMapsBubbleCard(onBack: () => back++), palette));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('voice_maps_back_btn'))).height, greaterThanOrEqualTo(64));
      await tester.tap(find.byKey(const Key('voice_maps_back_btn')));
      expect(back, 1);

      AppTheme.use(AppPalette.dark);
    });
  }

  testWidgets('VoiceSettingsScreen & SettingsScreen honor feature flags and persist prefs', (tester) async {
    AppTheme.use(AppPalette.dark);
    addTearDown(() => AppTheme.use(AppPalette.dark));

    final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
    final ff = FeatureFlagsService(api, autoStart: false);
    addTearDown(ff.dispose);
    final settings = SettingsService();
    await settings.load();

    // Flag OFF -> Settings hides 'Voice' row.
    ff.applyPayload({
      'flags': {...newScreensOff, 'voiceCommands': false, 'wakePhrase': false, 'spokenReports': false, 'voiceNotes': false},
      'updatedAt': 100,
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ],
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.dark), home: const SettingsScreen()),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('settings_voice')), findsNothing);

    // Flag ON -> Settings shows 'Voice' row.
    ff.applyPayload({
      'flags': {...newScreensOff, 'voiceCommands': true, 'wakePhrase': true, 'spokenReports': true, 'voiceNotes': true},
      'updatedAt': 200,
    });
    await tester.pump();
    expect(find.byKey(const ValueKey('settings_voice')), findsOneWidget);

    // Pump VoiceSettingsScreen directly and exercise toggles + language picker + What can I say?
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
        ],
        child: MaterialApp(theme: AppTheme.themeFor(AppPalette.dark), home: const VoiceSettingsScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Offline only right now'), findsOneWidget);
    expect(find.byKey(const Key('voice_settings_wake_toggle')), findsOneWidget);
    expect(find.byKey(const Key('voice_settings_reports_toggle')), findsOneWidget);
    expect(find.byKey(const Key('voice_settings_notes_toggle')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('voice_settings_wake_toggle')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(settings.wakePhraseEnabled, isTrue);

    await tester.tap(find.byKey(const Key('voice_settings_language_row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voice_lang_te-IN')));
    await tester.pumpAndSettle();
    expect(settings.voiceLanguageCode, 'te-IN');

    // Scroll to "What can I say?" and open Help screen.
    await tester.scrollUntilVisible(find.byKey(const Key('voice_settings_what_can_i_say')), 120);
    await tester.tap(find.byKey(const Key('voice_settings_what_can_i_say')));
    await tester.pumpAndSettle();
    expect(find.text('What can I say?'), findsOneWidget);
    expect(find.text('RIDE'), findsOneWidget);
    expect(find.text('SAFETY'), findsOneWidget);
  });

  testWidgets('Cockpit shows VoiceOverlayCard in bottom slot without overlap and hides it under Calm Alerts', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final wl = _NoopWakelock();
    WakelockPlusPlatformInterface.instance = wl;
    wakelockPlusPlatformInstance = wl;

    final now = DateTime.now().millisecondsSinceEpoch;
    final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
    final ff = FeatureFlagsService(api, autoStart: false);
    addTearDown(ff.dispose);
    ff.applyPayload({
      'flags': {'calmAlerts': true, 'peerCheck': true, 'voiceCommands': true, 'spokenReports': true},
      'updatedAt': now,
    });

    final settings = SettingsService();
    await settings.load();
    final auth = _UiAuth();
    final realConvoy = _UiConvoys();
    final convoy = ConvoyModel(
      groupId: 'GRP-VC',
      name: 'Voice UI Ride',
      joinCode: '554433',
      tripStatus: 'STARTED',
      createdByUserId: 'usr_k',
      createdByUserName: 'Kiran',
      createdAtEpochMs: 1,
      riders: {
        'usr_me': RiderModel(userId: 'usr_me', name: 'Vikram', lat: 17.40, lng: 78.40, speedKmh: 35, lastSeenEpochMs: now),
        'usr_k': RiderModel(userId: 'usr_k', name: 'Kiran', lat: 17.401, lng: 78.40, speedKmh: 0, lastSeenEpochMs: now),
      },
    );
    realConvoy.allConvoys['GRP-VC'] = convoy;
    realConvoy.activeConvoy = convoy;

    final micHub = RideMicHub(observeLifecycle: false);
    final vc = VoiceCommandService(
      convoyService: realConvoy,
      settingsService: settings,
      micHub: micHub,
      recognizer: _FakeRecognizerPort(),
      featureOn: (id) => ff.isOn(id),
    );
    addTearDown(vc.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<ConvoyService>.value(value: realConvoy),
          ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
          ChangeNotifierProvider<VoiceCommandService>.value(value: vc),
        ],
        child: const MaterialApp(home: LiveCockpitMapScreen(convoyId: 'GRP-VC', isVisible: true)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Start listening -> compact card appears in bottom half without overlapping top HUD band.
    await vc.startListening();
    await tester.pump();
    expect(find.byKey(const Key('voice_listening_card')), findsOneWidget);
    final rect = tester.getRect(find.byKey(const Key('voice_listening_card')));
    expect(rect.top, greaterThan(220));
    expect(rect.bottom, lessThanOrEqualTo(844));

    // Rule 2: when a Calm Alert Ask card arrives, Calm Alert wins and hides voice card.
    final askConvoy = convoy.copyWith(
      activeAlerts: [
        SosAlertModel(
          alertId: 'SOS-VOICE-PRIO',
          userId: 'usr_k',
          userName: 'Kiran',
          lat: 17.401,
          lng: 78.40,
          timestamp: now,
          status: EmergencyStatus.checking,
          level: 'CHECKING',
          check: CalmCheckState(asked: const ['usr_me'], deadlineAt: now + 30000, checkerId: 'usr_me', checkerName: 'Vikram'),
        ),
      ],
    );
    realConvoy.allConvoys['GRP-VC'] = askConvoy;
    realConvoy.activeConvoy = askConvoy;
    realConvoy.bump();
    await tester.pump();
    expect(find.byKey(const Key('calm_nearby_ask_SOS-VOICE-PRIO')), findsOneWidget);
    expect(find.byKey(const Key('voice_listening_card')), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump(const Duration(milliseconds: 100));
  });
}
