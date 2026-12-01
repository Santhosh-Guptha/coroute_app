import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/l10n/l10n.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/local/track_queue.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/app_lock_service.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/crews_service.dart';
import 'package:coroute_app/data/services/device_diagnostic_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/intercom_service.dart';
import 'package:coroute_app/data/services/membership_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/ride_invites_service.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/saved_places_store.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/share_kit_service.dart';
import 'package:coroute_app/data/services/timeline_service.dart';
import 'package:coroute_app/data/services/track_recorder.dart';
import 'package:coroute_app/data/services/track_uploader.dart';
import 'package:coroute_app/data/services/trip_plans_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/data/services/voice/direct_voice_service.dart';
import 'package:coroute_app/data/services/voice/nearby_channel_service.dart';
import 'package:coroute_app/data/services/voice_command_service.dart';
import 'package:coroute_app/domain/mesh/mesh_voice_gate.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/ride/arrival_board.dart';
import 'package:coroute_app/domain/ride/ride_together.dart';
import 'package:coroute_app/domain/ride/seat_change.dart';
import 'package:coroute_app/domain/route/next_turn.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/domain/voice/channels_policy.dart';
import 'package:coroute_app/domain/voice/road_report_policy.dart';
import 'package:coroute_app/domain/voice/voice_path_picker.dart';
import 'package:coroute_app/presentation/account/account_screen.dart';
import 'package:coroute_app/presentation/account/edit_profile_screen.dart';
import 'package:coroute_app/presentation/admin/admin_device_compatibility_screen.dart';
import 'package:coroute_app/presentation/admin/admin_emergencies_panel.dart';
import 'package:coroute_app/presentation/admin/master_admin_dashboard.dart';
import 'package:coroute_app/presentation/chat/chat_list_screen.dart';
import 'package:coroute_app/presentation/checklist/pre_ride_checklist_screen.dart';
import 'package:coroute_app/presentation/commute/commute_screen.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_phone_check_screen.dart';
import 'package:coroute_app/presentation/expenses/expenses_screen.dart';
import 'package:coroute_app/presentation/explore/explore_screen.dart';
import 'package:coroute_app/presentation/garage/garage_screen.dart';
import 'package:coroute_app/presentation/home/home_screen.dart';
import 'package:coroute_app/presentation/report/replay_screen.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart';
import 'package:coroute_app/presentation/report/trip_report_screen.dart';
import 'package:coroute_app/presentation/ride/incident_sheet.dart';
import 'package:coroute_app/presentation/ride/seat_change_sheets.dart';
import 'package:coroute_app/presentation/rider/hud/hud_sheet_parts.dart';
import 'package:coroute_app/presentation/rider/widgets/calm_alert_cards.dart';
import 'package:coroute_app/presentation/rider/widgets/channel_pills.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_dual_state_banner.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_talk_button.dart';
import 'package:coroute_app/presentation/rider/widgets/minimal_hold_to_talk_bar.dart';
import 'package:coroute_app/presentation/rider/widgets/ride_aod_view.dart';
import 'package:coroute_app/presentation/rider/widgets/ride_together_cards.dart';
import 'package:coroute_app/presentation/rider/widgets/seat_change_cards.dart';
import 'package:coroute_app/presentation/rider/widgets/voice_cards.dart';
import 'package:coroute_app/presentation/safety/crash_alarm_screen.dart';
import 'package:coroute_app/presentation/safety/sos_hold_screen.dart';
import 'package:coroute_app/presentation/score/leaderboard_screen.dart';
import 'package:coroute_app/presentation/settings/diagnostics_screen.dart';
import 'package:coroute_app/presentation/settings/features_guide_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';
import 'package:coroute_app/presentation/settings/voice_settings_screen.dart';
import 'package:coroute_app/presentation/share/share_card_renderers.dart';
import 'package:coroute_app/presentation/share/share_kit_sheet.dart';
import 'package:coroute_app/presentation/share/trip_card_editor_screen.dart';
import 'package:coroute_app/presentation/social/people_screen.dart';
import 'package:coroute_app/presentation/subscription/membership_dashboard_screen.dart';
import 'package:coroute_app/presentation/trips/my_trips_screen.dart';
import 'package:coroute_app/presentation/widgets/intercom_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

RealtimeService _makeRealtime({bool connected = true}) {
  final rt = RealtimeService();
  if (connected) {
    rt.debugOnOpen = () {};
    rt.debugSink = (_) {};
    rt.connect('shot_tok');
    rt.debugReceive(jsonEncode({'type': 'HELLO'}));
    rt.joinRoom('g_shot');
  }
  return rt;
}

class _FakeDirectTransport implements DirectVoiceTransport {
  final _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> start({required String endpointName, required String keyPrefix}) async => true;
  @override
  Future<bool> send(Uint8List data, {List<String>? endpointIds}) async => true;
  @override
  Future<void> stop() async {}
  @override
  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  void dispose() => _ctrl.close();
}

class _FakeMeshGate implements MeshVoiceGate {
  @override
  bool get canTalk => true;
  @override
  String codecFor({required bool opusEncoder}) => opusEncoder ? 'opus1' : 'pcm16';
  @override
  int get opusBitrate => 12000;
  @override
  void send(int kind, Map<String, dynamic> header, Uint8List? payload) {}
}

class _MockMapBgPainter extends CustomPainter {
  const _MockMapBgPainter({required this.roadColor, required this.accentColor});

  final Color roadColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final pRoad = Paint()
      ..color = roadColor
      ..strokeWidth = 10
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(size.width * 0.22, size.height)
      ..cubicTo(
        size.width * 0.30,
        size.height * 0.65,
        size.width * 0.72,
        size.height * 0.55,
        size.width * 0.58,
        0,
      );
    canvas.drawPath(path, pRoad);
    canvas.drawPath(
      path,
      Paint()
        ..color = accentColor
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

Uint8List _voicePkt(int kind, Map<String, dynamic> header) {
  final h = utf8.encode(jsonEncode(header));
  final out = Uint8List(3 + h.length);
  out[0] = kind;
  out[1] = (h.length >> 8) & 0xff;
  out[2] = h.length & 0xff;
  out.setRange(3, out.length, h);
  return out;
}

Future<void> _loadRealFonts() async {
  final manropeFile = File('assets/fonts/Manrope-Variable.ttf');
  if (manropeFile.existsSync()) {
    final bytes = Uint8List.fromList(manropeFile.readAsBytesSync());
    for (final fam in const ['Manrope', 'Roboto']) {
      final loader = FontLoader(fam)..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }

  File? findIconsFont() {
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <Directory>[
      if (envRoot != null && envRoot.isNotEmpty) Directory(envRoot),
      File(Platform.resolvedExecutable).parent.parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent.parent,
      File(Platform.resolvedExecutable).parent.parent,
    ];
    for (final root in candidates) {
      final f = File('${root.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}materialicons-regular.otf');
      if (f.existsSync()) return f;
    }
    return null;
  }

  final iconFile = findIconsFont();
  if (iconFile != null) {
    final bytes = Uint8List.fromList(iconFile.readAsBytesSync());
    final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}

void _setViewport(WidgetTester tester, Size logicalSize, {double dpr = 1.0}) {
  tester.view.physicalSize = Size(logicalSize.width * dpr, logicalSize.height * dpr);
  tester.view.devicePixelRatio = dpr;
}

ThemeData _themeFor(bool dark) {
  AppTheme.use(dark ? AppPalette.dark : AppPalette.light);
  return dark ? AppTheme.darkTheme : AppTheme.lightTheme;
}

Widget _cockpitFrame({
  required bool dark,
  Widget? topBanner,
  Widget? bottomCard,
  Widget? talkSlot,
  List<ChangeNotifierProvider>? providers,
}) {
  final theme = _themeFor(dark);
  final mapBg = AppTheme.map;
  final inner = Scaffold(
    backgroundColor: mapBg,
    body: Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: _MockMapBgPainter(
            roadColor: AppTheme.road,
            accentColor: AppTheme.brand.withValues(alpha: 0.7),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Standard top turn banner (cards/banners below must never overlap this)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.turn_right_rounded, color: AppTheme.brand, size: 26),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '1.2 km · Turn right',
                              style: TextStyle(color: AppTheme.text, fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              'Towards Nandi Hills Rd',
                              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (topBanner != null) ...[
                  const SizedBox(height: 8),
                  topBanner,
                ],
                const Spacer(),
                if (bottomCard != null) ...[
                  bottomCard,
                  const SizedBox(height: 10),
                ],
                if (talkSlot != null) ...[
                  Align(alignment: Alignment.bottomRight, child: talkSlot),
                  const SizedBox(height: 10),
                ],
                // Mock bottom speed bar so clearance is clearly visible
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.card.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '42 km/h',
                        style: TextStyle(color: AppTheme.text, fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '38 min left · 24 km',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.sos,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'SOS',
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  final home = providers == null || providers.isEmpty
      ? inner
      : MultiProvider(providers: providers, child: inner);

  return MaterialApp(
    key: UniqueKey(),
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: home,
  );
}

Future<void> _pumpAppAndMatch(
  WidgetTester tester, {
  required Widget widget,
  required String goldenPath,
  Size logicalSize = const Size(390, 844),
  double dpr = 1.0,
}) async {
  _setViewport(tester, logicalSize, dpr: dpr);
  await tester.pumpWidget(widget);
  await tester.pump();
  await tester.runAsync(() async {
    await precacheImage(const AssetImage('assets/branding/coroute_icon.png'), tester.element(find.byType(MaterialApp)));
  }).catchError((_) {});
  await tester.pump(const Duration(milliseconds: 20));
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('../$goldenPath'));
}

Future<void> _pumpModalAndMatch(
  WidgetTester tester, {
  required bool dark,
  required Future<void> Function(BuildContext ctx) openModal,
  required String goldenPath,
  List<ChangeNotifierProvider> providers = const [],
}) async {
  _setViewport(tester, const Size(390, 844));
  final theme = _themeFor(dark);
  late BuildContext capturedCtx;
  final app = MaterialApp(
    key: UniqueKey(),
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Scaffold(
      backgroundColor: AppTheme.bg,
      body: Builder(
        builder: (ctx) {
          capturedCtx = ctx;
          return const Center(child: Text('Cockpit'));
        },
      ),
    ),
  );
  await tester.pumpWidget(
    providers.isEmpty ? app : MultiProvider(providers: providers, child: app),
  );
  await tester.pump();
  unawaited(openModal(capturedCtx));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.runAsync(() async {
    await precacheImage(const AssetImage('assets/branding/coroute_icon.png'), capturedCtx);
  }).catchError((_) {});
  await tester.pump(const Duration(milliseconds: 20));
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('../$goldenPath'));
}

void main() {
  setUpAll(() async {
    await _loadRealFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    L10n.setLanguage(AppLanguage.en);
  });

  tearDown(() {
    FeatureFlagsService.instance = null;
    AppTheme.use(AppPalette.dark);
  });

  final sampleRoute = <LatLng>[
    const LatLng(13.020, 77.560),
    const LatLng(13.060, 77.590),
    const LatLng(13.110, 77.610),
    const LatLng(13.160, 77.630),
    const LatLng(13.210, 77.645),
    const LatLng(13.260, 77.665),
    const LatLng(13.310, 77.675),
    const LatLng(13.360, 77.680),
  ];

  final sampleRideData = RideShareData(
    tripName: 'Nandi Hills Sunrise',
    date: DateTime(2026, 11, 30, 6, 15),
    distanceM: 124000,
    ridingMs: 9300000,
    riders: 8,
    stops: 2,
    from: 'Bengaluru',
    to: 'Nandi Hills',
    sketch: sampleRoute,
  );

  final sampleConvoy = ConvoyModel(
    groupId: 'g_shot',
    name: 'Nandi Morning Run',
    createdByUserId: 'u_lead',
    createdByUserName: 'Anu',
    createdAtEpochMs: 1700000000000,
    joinCode: 'K7M42Q',
    riders: {
      'u_lead': RiderModel(userId: 'u_lead', name: 'Anu', lat: 13.37, lng: 77.68, role: 'LEAD', lastSeenEpochMs: 1700000000000),
      'u_ravi': RiderModel(userId: 'u_ravi', name: 'Ravi', lat: 13.36, lng: 77.67, role: 'PACK', lastSeenEpochMs: 1700000000000),
    },
  );
  final sampleMe = RiderModel(userId: 'u_ravi', name: 'Ravi', lat: 13.36, lng: 77.67, speedKmh: 0, lastSeenEpochMs: 1700000000000);

  FeatureFlagsService allFlagsOn() {
    final flags = FeatureFlagsService(ApiClient(), autoStart: false);
    flags.applyPayload(const {
      'flags': {
        'intercom': true,
        'calmAlerts': true,
        'peerCheck': true,
        'lateSosPrompt': true,
        'guardedClose': true,
        'voiceCommands': true,
        'wakePhrase': true,
        'spokenReports': true,
        'voiceNotes': true,
        'personalAssistant': true,
        'shareKit': true,
        'dynamicOgImages': true,
        'tripCardCustom': true,
        'brandedEmails': true,
        'threeWayVoice': true,
        'directVoice': true,
        'voiceDataMeter': true,
        'friendsChannel': true,
        'nearbyChannel': true,
        'rideTogether': true,
        'followLead': true,
        'meetPoint': true,
        'groupPace': true,
        'roadAhead': true,
        'groupFuelStop': true,
      },
      'updatedAt': 1700000000000,
    }, persist: false);
    return flags;
  }

  group('S1 · Calm Alerts screenshots', () {
    testWidgets('01 crash countdown full-screen', (tester) async {
      _themeFor(false); // CrashAlarmView has dedicated SOS palette
      await _pumpAppAndMatch(
        tester,
        widget: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: CrashAlarmView(
            secondsLeft: 24,
            lat: 13.3702,
            lng: 77.6835,
            checkerName: 'Vikram',
            onImOk: () {},
            onSendNow: () {},
          ),
        ),
        goldenPath: 'docs/design/app_shots/calm_alerts/01_crash_countdown.png',
      );
    });

    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Calm Alerts cards ($mode)', (tester) async {
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: NearbyAskCard(
              riderName: 'Ravi',
              distanceText: '120 m',
              secondsLeft: 18,
              onVoteOk: () {},
              onVoteHelp: () {},
              onVoteCantSee: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/02_nearby_ask_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            topBanner: const PackCalmBanner(riderName: 'Ravi', checkerName: 'Vikram'),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/03_pack_calm_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: PackRedCard(
              riderName: 'Ravi',
              distanceText: '180 m away',
              isNearestGo: true,
              onNavigate: () {},
              onOpenSheet: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/04_nearest_go_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: PackRedCard(
              riderName: 'Ravi',
              distanceText: '420 m away',
              isNearestGo: false,
              onNavigate: () {},
              onOpenSheet: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/05_pack_red_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => GuardedCloseSheet.show(ctx, alertId: 'a1', riderName: 'Ravi', withThemName: 'Vikram'),
          goldenPath: 'docs/design/app_shots/calm_alerts/06_guarded_close_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: VetoCard(checkerName: 'Vikram', secondsLeft: 8, onKeepOpen: () {}, onConfirmSafe: () {}),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/07_veto_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            topBanner: const PackGreenBanner(riderName: 'Ravi', checkerName: 'Vikram'),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/08_pack_green_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: LateSosCard(queuedSec: 45, autoSendSecondsLeft: 7, onSendNow: () {}, onSafeDrop: () {}),
          ),
          goldenPath: 'docs/design/app_shots/calm_alerts/09_late_sos_$mode.png',
        );
      });
    }
  });

  group('S1 · Voice Commands (all 12 boards)', () {
    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Voice Commands 1-12 ($mode)', (tester) async {
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(dark: dark, bottomCard: const VoiceListeningCard(rmsLevel: 0.72)),
          goldenPath: 'docs/design/app_shots/voice_commands/01_main_listening_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(dark: dark, bottomCard: const VoiceDoneCard(title: 'Speed alert 80')),
          goldenPath: 'docs/design/app_shots/voice_commands/02_done_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(dark: dark, bottomCard: const VoiceSayAgainCard()),
          goldenPath: 'docs/design/app_shots/voice_commands/03_say_again_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: VoiceConfirmCard(title: 'End ride for all?', secondsLeft: 4, onConfirm: () {}, onCancel: () {}),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/04_confirm_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: VoiceSosCountdownCard(secondsLeft: 4, onSendNow: () {}, onCancel: () {}),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/05_voice_sos_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: VoiceReportSentCard(title: 'Speed breaker marked', onUndo: () {}),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/06_report_sent_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: const VoiceReportHeardCard(
              report: ActiveHeardReport(
                hazardId: 'h1',
                type: SpokenRoadReportType.speedBreaker,
                distanceM: 200,
                reporterFirstName: 'Ravi',
                lat: 13.3,
                lng: 77.6,
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/07_report_heard_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: const VoiceNoteCard(
              senderFirstName: 'Ravi',
              transcript: 'Gravel after the next curve',
              ageText: 'sent 2 min ago',
            ),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/08_voice_note_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: VoiceAssistantAnswerCard(
              answer: AssistantAnswerView(
                title: '48 km left',
                detail: 'HP Fuel 6 km ahead · clear weather',
                actionLabel: 'Route fuel',
                onAction: () {},
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/09_ask_assistant_$mode.png',
        );
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(dark: dark, bottomCard: VoiceMapsBubbleCard(onBack: () {})),
          goldenPath: 'docs/design/app_shots/voice_commands/10_open_maps_$mode.png',
        );

        final flags = allFlagsOn();
        final settings = SettingsService()..setVoiceLanguageCode('en-IN');
        final rt = _makeRealtime();
        await tester.pump();
        final ic = IntercomService(rt, settings: settings)..featureOn = flags.isOn;
        ic.dataMeter.addBytes(1468006, isTx: true, path: VoicePath.data);
        final nc = NearbyChannelService(realtime: rt, featureOn: flags.isOn);

        await _pumpAppAndMatch(
          tester,
          widget: MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: _themeFor(dark),
            home: MultiProvider(
              providers: [
                ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                ChangeNotifierProvider<SettingsService>.value(value: settings),
                ChangeNotifierProvider<IntercomService>.value(value: ic),
                ChangeNotifierProvider<NearbyChannelService>.value(value: nc),
              ],
              child: const VoiceSettingsScreen(),
            ),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/11_settings_$mode.png',
        );

        nc.dispose();
        ic.dispose();
        rt.dispose();
        flags.dispose();

        await _pumpAppAndMatch(
          tester,
          widget: MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: _themeFor(dark),
            home: const WhatCanISayScreen(),
          ),
          goldenPath: 'docs/design/app_shots/voice_commands/12_what_can_i_say_$mode.png',
        );
      });
    }
  });

  group('S1 · Share Kit screenshots', () {
    final rideInvite = ShareItemPayload.rideInvite(
      rideName: 'Nandi Hills Sunrise',
      code: 'K7M42Q',
      link: 'https://coroute.in/join/K7M42Q',
      hostName: 'Anu',
      whenText: 'Sun 7 Dec, 5:30 AM',
      riders: 8,
      canEmailInvite: true,
      groupId: 'g_shot',
    );
    final friendInvite = ShareItemPayload.friendInvite(
      hostName: 'Ravi',
      code: 'FR5678',
      link: 'https://coroute.in/join/friend/FR5678',
    );
    final badgePayload = ShareItemPayload.badge(
      badgeTitle: '1,000 km Club',
      metric: '1,024 km across 14 group rides',
      link: 'https://coroute.in/badges',
    );

    testWidgets('Share Kit exported images at real sizes', (tester) async {
      _themeFor(false);

      // PhotoFull Story (1080x1920)
      await _pumpAppAndMatch(
        tester,
        logicalSize: const Size(540, 960),
        dpr: 2.0,
        widget: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: TripCardArtwork(
              data: sampleRideData,
              config: const TripCardConfig(
                layout: TripCardLayout.photoFull,
                theme: TripCardThemeMode.dark,
                size: ShareCardSize.story,
                title: 'Nandi Hills Sunrise',
                caption: 'Dawn twisties with 8 riders',
              ),
            ),
          ),
        ),
        goldenPath: 'docs/design/app_shots/share_kit/02_card_photo_story.png',
      );

      // PhotoStats Story Dark & Light (1080x1920)
      for (final isDark in [true, false]) {
        final mode = isDark ? 'dark' : 'light';
        await _pumpAppAndMatch(
          tester,
          logicalSize: const Size(540, 960),
          dpr: 2.0,
          widget: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _themeFor(isDark),
            home: Scaffold(
              body: TripCardArtwork(
                data: sampleRideData,
                config: TripCardConfig(
                  layout: TripCardLayout.photoStats,
                  theme: isDark ? TripCardThemeMode.dark : TripCardThemeMode.light,
                  size: ShareCardSize.story,
                  title: 'Nandi Hills Sunrise',
                  caption: 'Zero highway, all backroads',
                ),
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/share_kit/03_card_stats_story_$mode.png',
        );
      }

      // RouteSketch Square Dark & Light (1080x1080)
      for (final isDark in [true, false]) {
        final mode = isDark ? 'dark' : 'light';
        await _pumpAppAndMatch(
          tester,
          logicalSize: const Size(540, 540),
          dpr: 2.0,
          widget: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _themeFor(isDark),
            home: Scaffold(
              body: TripCardArtwork(
                data: sampleRideData,
                config: TripCardConfig(
                  layout: TripCardLayout.routeSketch,
                  theme: isDark ? TripCardThemeMode.dark : TripCardThemeMode.light,
                  size: ShareCardSize.square,
                  title: 'Nandi Hills Sunrise',
                  caption: 'Trimmed route privacy-safe',
                ),
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/share_kit/04_card_sketch_square_$mode.png',
        );
      }

      // InviteRide (1080x1080)
      _themeFor(false);
      await _pumpAppAndMatch(
        tester,
        logicalSize: const Size(540, 540),
        dpr: 2.0,
        widget: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(body: InviteRideCardArtwork(payload: rideInvite, size: ShareCardSize.square)),
        ),
        goldenPath: 'docs/design/app_shots/share_kit/05_invite_ride_square.png',
      );

      // InviteFriend (1080x1080)
      await _pumpAppAndMatch(
        tester,
        logicalSize: const Size(540, 540),
        dpr: 2.0,
        widget: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: Scaffold(body: InviteFriendCardArtwork(payload: friendInvite)),
        ),
        goldenPath: 'docs/design/app_shots/share_kit/06_invite_friend_square.png',
      );

      // Badge (1080x1080)
      await _pumpAppAndMatch(
        tester,
        logicalSize: const Size(540, 540),
        dpr: 2.0,
        widget: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(body: BadgeShareCardArtwork(payload: badgePayload)),
        ),
        goldenPath: 'docs/design/app_shots/share_kit/07_badge_square.png',
      );
    });

    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Share Kit editor, share sheet & email dialog ($mode)', (tester) async {
        final svc = ShareKitService(featureOn: (_) => true);
        await _pumpAppAndMatch(
          tester,
          widget: ChangeNotifierProvider<ShareKitService>.value(
            value: svc,
            child: MaterialApp(
              key: UniqueKey(),
              debugShowCheckedModeBanner: false,
              theme: _themeFor(dark),
              home: TripCardEditorScreen(data: sampleRideData, shareLink: 'https://coroute.in/trip/T1'),
            ),
          ),
          goldenPath: 'docs/design/app_shots/share_kit/01_trip_card_editor_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          providers: [ChangeNotifierProvider<ShareKitService>.value(value: svc)],
          openModal: (ctx) => showShareKitSheet(ctx, payload: rideInvite),
          goldenPath: 'docs/design/app_shots/share_kit/08_share_sheet_$mode.png',
        );

        // Open email-invite dialog directly from the sheet button
        await tester.ensureVisible(find.byKey(const Key('share_email_invite_btn')));
        await tester.tap(find.byKey(const Key('share_email_invite_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../docs/design/app_shots/share_kit/09_email_invite_dialog_$mode.png'),
        );
        svc.dispose();
      });
    }
  });

  group('S1 · Three-Way Voice screenshots', () {
    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Three-Way Voice chips & data line ($mode)', (tester) async {
        final flags = allFlagsOn();
        final rtOn = _makeRealtime(connected: true);
        final rtOff = _makeRealtime(connected: false);
        await tester.pump();
        final settings = SettingsService();

        // Close chip IntercomService (advance past 10 s good-switch hysteresis)
        final dvTransport = _FakeDirectTransport();
        final dv = DirectVoiceService(transport: dvTransport, featureOn: flags.isOn);
        var nowClose = 1000;
        final icClose = IntercomService(rtOn, settings: settings)
          ..featureOn = flags.isOn
          ..directVoice = dv;
        icClose.nowMsProvider = () => nowClose;
        icClose.targetListenerIdsProvider = () => const {'u2'};
        final rideKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
        await dv.syncState(rideActive: true, intercomOn: true, rideKey: rideKey, batteryPercent: 80);
        dv.handleRawForTesting(
          'ep_2',
          DirectVoiceCipher.seal(
            rideKey,
            nonce: Uint8List(12)..[11] = 1,
            plaintext: Uint8List.fromList([0x02, ...utf8.encode('{"t":"hello","uid":"u2","name":"Sam"}')]),
          ),
          overrideKey: rideKey,
        );
        icClose.refreshVoicePath();
        nowClose = 12500;
        icClose.refreshVoicePath();

        // Data chip IntercomService
        final icData = IntercomService(rtOn, settings: settings)..featureOn = flags.isOn;
        icData.dataMeter.addBytes(1468006, isTx: true, path: VoicePath.data);
        icData.refreshVoicePath();

        // Msgs chip IntercomService
        var now = 1000;
        final icMsgs = IntercomService(rtOff, settings: settings)
          ..featureOn = flags.isOn
          ..offlineVoice = _FakeMeshGate()
          ..nowMsProvider = () => now;
        icMsgs.refreshVoicePath();
        now = 3500;
        icMsgs.refreshVoicePath();

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.card.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Close path', style: AppText.caption.copyWith(color: AppTheme.textMuted)),
                  const SizedBox(height: 6),
                  MultiProvider(
                    providers: [
                      ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                      ChangeNotifierProvider<SettingsService>.value(value: settings),
                      ChangeNotifierProvider<IntercomService>.value(value: icClose),
                    ],
                    child: MinimalHoldToTalkBar(convoy: sampleConvoy, me: sampleMe),
                  ),
                  const SizedBox(height: 10),
                  Text('Data path (bar & compact button)', style: AppText.caption.copyWith(color: AppTheme.textMuted)),
                  const SizedBox(height: 6),
                  MultiProvider(
                    providers: [
                      ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                      ChangeNotifierProvider<SettingsService>.value(value: settings),
                      ChangeNotifierProvider<IntercomService>.value(value: icData),
                    ],
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        MinimalHoldToTalkBar(convoy: sampleConvoy, me: sampleMe),
                        const SizedBox(height: 6),
                        CockpitTalkButton(convoy: sampleConvoy, me: sampleMe),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('Msgs clip fallback (weak signal / offline)', style: AppText.caption.copyWith(color: AppTheme.textMuted)),
                  const SizedBox(height: 6),
                  MultiProvider(
                    providers: [
                      ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                      ChangeNotifierProvider<SettingsService>.value(value: settings),
                      ChangeNotifierProvider<IntercomService>.value(value: icMsgs),
                    ],
                    child: MinimalHoldToTalkBar(convoy: sampleConvoy, me: sampleMe),
                  ),
                ],
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/three_way_voice/01_chips_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          providers: [
            ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
            ChangeNotifierProvider<SettingsService>.value(value: settings),
            ChangeNotifierProvider<IntercomService>.value(value: icData),
          ],
          openModal: IntercomOptions.show,
          goldenPath: 'docs/design/app_shots/three_way_voice/02_data_line_options_$mode.png',
        );

        final ncSettings = NearbyChannelService(realtime: rtOn, featureOn: flags.isOn);
        _setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: _themeFor(dark),
            home: MultiProvider(
              providers: [
                ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
                ChangeNotifierProvider<SettingsService>.value(value: settings),
                ChangeNotifierProvider<IntercomService>.value(value: icData),
                ChangeNotifierProvider<NearbyChannelService>.value(value: ncSettings),
              ],
              child: const VoiceSettingsScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.drag(find.byType(ListView), const Offset(0, -320));
        await tester.pump(const Duration(milliseconds: 50));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../docs/design/app_shots/three_way_voice/03_settings_data_line_$mode.png'),
        );
        ncSettings.dispose();

        icClose.dispose();
        icData.dispose();
        icMsgs.dispose();
        dv.dispose();
        dvTransport.dispose();
        rtOn.dispose();
        rtOff.dispose();
        flags.dispose();
      });
    }
  });

  group('S1 · Friends & Nearby Channels screenshots', () {
    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Channels pills, Friends/Nearby lines & block/report sheet ($mode)', (tester) async {
        final flags = allFlagsOn();
        final settings = SettingsService();
        final rt = _makeRealtime(connected: true);
        await tester.pump();
        final nc = NearbyChannelService(realtime: rt, featureOn: flags.isOn);
        final ic = IntercomService(rt, settings: settings)
          ..featureOn = flags.isOn
          ..nearbyChannels = nc;

        rt.debugReceive(jsonEncode({'type': 'FRIENDS_VOICE_PREFS_ACK', 'enabled': true}));
        rt.debugReceive(jsonEncode({'type': 'NEARBY_ADULT_CONFIRM_ACK', 'adultConfirmed': true}));
        await tester.pump(const Duration(milliseconds: 20));
        nc.setNearbyEnabled(true);
        nc.noteIncomingNearbySpeaker(
          const NearbySpeakerMeta(userId: 'u_ana', firstName: 'Ananya', distanceLabel: 'under 1 km', bikeType: 'adventure'),
        );
        rt.debugReceive(jsonEncode({
          'type': 'NEARBY_QUICK_CARD',
          'cardId': 'fuel_nearby',
          'from': 'u_ana',
          'firstName': 'Ananya',
          'bikeType': 'adventure',
          'distanceLabel': 'under 1 km',
        }));
        await tester.pump(const Duration(milliseconds: 20));

        ic.setTalkChannel(TalkChannel.nearby, speedKmh: 0);

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            providers: [
              ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
              ChangeNotifierProvider<SettingsService>.value(value: settings),
              ChangeNotifierProvider<NearbyChannelService>.value(value: nc),
              ChangeNotifierProvider<IntercomService>.value(value: ic),
            ],
            bottomCard: CockpitTalkButton(convoy: sampleConvoy, me: sampleMe),
          ),
          goldenPath: 'docs/design/app_shots/channels/01_pills_and_quick_cards_$mode.png',
        );

        // Friends active RX line
        rt.debugReceive(_voicePkt(0x01, {
          'streamId': 'f_rx',
          'from': 'u_pal',
          'fromName': 'Vikram Patel',
          'channel': 'FRIENDS',
          'sampleRate': 16000,
          'codec': 'pcm16',
        }));
        await tester.pump(const Duration(milliseconds: 20));
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            providers: [
              ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
              ChangeNotifierProvider<SettingsService>.value(value: settings),
              ChangeNotifierProvider<NearbyChannelService>.value(value: nc),
              ChangeNotifierProvider<IntercomService>.value(value: ic),
            ],
            bottomCard: MinimalHoldToTalkBar(convoy: sampleConvoy, me: sampleMe),
          ),
          goldenPath: 'docs/design/app_shots/channels/02_friends_line_$mode.png',
        );
        rt.debugReceive(_voicePkt(0x03, {'streamId': 'f_rx', 'from': 'u_pal', 'channel': 'FRIENDS'}));
        await tester.pump(const Duration(milliseconds: 20));

        // Nearby active RX line
        rt.debugReceive(_voicePkt(0x01, {
          'streamId': 'n_rx',
          'from': 'u_ana',
          'fromName': 'Ananya Rao',
          'channel': 'NEARBY',
          'bikeType': 'adventure',
          'distanceLabel': 'under 1 km',
          'sampleRate': 16000,
          'codec': 'pcm16',
        }));
        await tester.pump(const Duration(milliseconds: 20));
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            providers: [
              ChangeNotifierProvider<FeatureFlagsService>.value(value: flags),
              ChangeNotifierProvider<SettingsService>.value(value: settings),
              ChangeNotifierProvider<NearbyChannelService>.value(value: nc),
              ChangeNotifierProvider<IntercomService>.value(value: ic),
            ],
            bottomCard: MinimalHoldToTalkBar(convoy: sampleConvoy, me: sampleMe),
          ),
          goldenPath: 'docs/design/app_shots/channels/03_nearby_line_$mode.png',
        );

        // Block & Report sheet
        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showNearbyBlockReportSheet(
            ctx,
            speaker: const NearbySpeakerMeta(
              userId: 'u_ana',
              firstName: 'Ananya',
              distanceLabel: 'under 1 km',
              bikeType: 'adventure',
            ),
          ),
          goldenPath: 'docs/design/app_shots/channels/04_block_report_sheet_$mode.png',
        );

        nc.dispose();
        ic.dispose();
        rt.dispose();
        flags.dispose();
      });
    }
  });

  group('S1 · Ride Together (all 12 boards)', () {
    const sampleMeet = ActiveMeetPoint(
      meetId: 'm_1',
      lat: 13.32,
      lng: 77.66,
      placeName: 'HP Highway Pump',
      category: 'FUEL',
      fallbackWait: false,
      setByUserId: 'u_lead',
      setByName: 'Anu',
      tsMs: 1700000000000,
    );
    const sampleRows = [
      ArrivalRow(userId: 'u_lead', name: 'Anu (Lead)', state: ArrivalState.arrived, isMe: false),
      ArrivalRow(userId: 'u_2', name: 'Sam', state: ArrivalState.arrived, isMe: false),
      ArrivalRow(userId: 'u_ravi', name: 'Ravi', state: ArrivalState.riding, distanceM: 1200, isMe: true),
      ArrivalRow(userId: 'u_4', name: 'Dev (Sweep)', state: ArrivalState.riding, distanceM: 2100, isMe: false),
    ];
    const sampleSpread = GroupSpreadSummary(
      spreadM: 1200,
      isStretched: true,
      members: [
        SpreadMemberGap(userId: 'u_lead', firstName: 'Anu', isLead: true, gapLabel: 'Lead'),
        SpreadMemberGap(userId: 'u_2', firstName: 'Sam', isLead: false, gapLabel: '180 m behind'),
        SpreadMemberGap(userId: 'u_ravi', firstName: 'Ravi', isLead: false, gapLabel: '1.2 km behind'),
      ],
    );

    Widget wrapCard(bool dark, RideTogetherActiveCard card, {bool isLead = false}) => _cockpitFrame(
          dark: dark,
          bottomCard: RideTogetherBottomCard(
            card: card,
            isLead: isLead,
            myLat: 13.30,
            myLng: 77.65,
            onOwnRoute: () {},
            onRejoinLead: (_) {},
            onOpenMeetBoard: () {},
            onRideOn: () {},
            onSetSplitMeet: () {},
            onRouteGroupFuel: () {},
            onOpenMeetPicker: () {},
            onDismiss: () {},
          ),
        );

    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Ride Together boards 1-12 ($mode)', (tester) async {
        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            topBanner: RideTogetherGroupStrip(
              riderCount: 8,
              spread: const GroupSpreadSummary(spreadM: 640, isStretched: false, members: []),
              activeMeetPoint: sampleMeet,
              onTap: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/01_main_group_strip_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.followTurn(FollowTurnCue(leadFirstName: 'Anu', direction: 'left', distanceM: 180)),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/02_follow_lead_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.missedTurn(
              MissedTurnState(leadFirstName: 'Anu', turnDirection: 'left', rejoinLat: 13.31, rejoinLng: 77.65, offTrailM: 95),
            ),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/03_missed_turn_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showMeetPointSetSheet(
            ctx,
            lat: 13.32,
            lng: 77.66,
            initialCandidate: const MeetPointSnapCandidate(
              lat: 13.32,
              lng: 77.66,
              placeName: 'HP Highway Pump',
              category: 'FUEL',
              fallbackWait: false,
              snappedDistanceM: 120,
            ),
            nearbyPlaces: const [
              PlacePoi(
                id: 'p1',
                lat: 13.3208,
                lng: 77.6605,
                category: PoiCategory.food,
                tags: {'name': 'Indian Coffee House'},
              ),
            ],
          ),
          goldenPath: 'docs/design/app_shots/ride_together/04_meet_set_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(dark, const RideTogetherActiveCard.meetPoint(sampleMeet, sampleRows), isLead: true),
          goldenPath: 'docs/design/app_shots/ride_together/05_meet_card_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showMeetArrivalBoardSheet(
            ctx,
            meetPoint: sampleMeet,
            rows: sampleRows,
            isLead: true,
            onConfirmRideOn: () {},
          ),
          goldenPath: 'docs/design/app_shots/ride_together/06_meet_board_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.leadBehind(LeadBehindNotice(riderUserId: 'u_ravi', riderFirstName: 'Ravi', gapM: 1200)),
            isLead: true,
          ),
          goldenPath: 'docs/design/app_shots/ride_together/07_lead_behind_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.rearCalm(RearCalmNotice(meetPlaceName: 'HP Highway Pump')),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/08_rear_calm_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showGroupSpreadSheet(ctx, summary: sampleSpread),
          goldenPath: 'docs/design/app_shots/ride_together/09_spread_sheet_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.roadAhead(
              RoadAheadSummaryCardData(title: 'Speed breaker · 200 m', subtitle: 'from Anu · then Ghat bends · 1.4 km'),
            ),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/10_road_ahead_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.fuelStop(
              GroupFuelStopCardData(
                isForLead: true,
                title: 'Ravi low fuel (18 km left)',
                subtitle: 'Suggested stop: HP Petrol · 6.4 km',
                stationName: 'HP Petrol',
              ),
            ),
            isLead: true,
          ),
          goldenPath: 'docs/design/app_shots/ride_together/11_fuel_lead_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: wrapCard(
            dark,
            const RideTogetherActiveCard.fuelStop(
              GroupFuelStopCardData(
                isForLead: false,
                title: 'Fuel stop: HP Petrol · 6.4 km',
                subtitle: 'Whole group stops',
                stationName: 'HP Petrol',
              ),
            ),
          ),
          goldenPath: 'docs/design/app_shots/ride_together/12_fuel_all_$mode.png',
        );
      });
    }
  });

  group('seat_changes', () {
    for (final dark in [true, false]) {
      final mode = dark ? 'dark' : 'light';
      testWidgets('Seat and bike changes ($mode)', (tester) async {
        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showModalBottomSheet<void>(
            context: ctx,
            sheetAnimationStyle: AppMotion.sheetStyleOf(ctx),
            isScrollControlled: true,
            backgroundColor: AppTheme.card,
            constraints: const BoxConstraints(maxWidth: 560),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            builder: (_) => SeatChangeAskSheetContent(
              title: 'Swap bikes?',
              subtitle: "Ask Ravi to ride each other's bike for this ride.",
              targetFirstName: 'Ravi',
              kind: SeatChangeKind.swapBikes,
              canSend: true,
              onCancel: () {},
              onSubmit: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/seat_changes/01_ask_swap_sheet_$mode.png',
        );

        await _pumpModalAndMatch(
          tester,
          dark: dark,
          openModal: (ctx) => showModalBottomSheet<void>(
            context: ctx,
            sheetAnimationStyle: AppMotion.sheetStyleOf(ctx),
            isScrollControlled: true,
            backgroundColor: AppTheme.card,
            constraints: const BoxConstraints(maxWidth: 560),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            builder: (_) => SeatChangeAskSheetContent(
              title: 'Ride pillion?',
              subtitle: 'Ask Anu to carry you pillion; choose what happens to your bike.',
              targetFirstName: 'Anu',
              kind: SeatChangeKind.becomePillion,
              handoverOptions: [
                RiderModel(
                  userId: 'u_sam',
                  name: 'Sam',
                  lat: 13.30,
                  lng: 77.65,
                  lastSeenEpochMs: 1700000000000,
                  isCoRiding: true,
                  ridingWithUserId: 'u_me',
                ),
              ],
              canPark: true,
              selectedHandoverId: 'u_sam',
              selectedPark: false,
              canSend: true,
              onSelectHandover: (_) {},
              onSelectPark: () {},
              onCancel: () {},
              onSubmit: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/seat_changes/02_ask_become_pillion_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            bottomCard: SeatChangeApproveCard(
              ask: const SeatChangeAsk(
                requestId: 'sc_1',
                kind: SeatChangeKind.swapBikes,
                fromUserId: 'u_ravi',
                fromName: 'Ravi',
                targetUserId: 'u_me',
                roleForYou: SeatAskRole.swapBikes,
                expiresAtMs: 1700000090000,
              ),
              nowMs: 1700000000000,
              stopped: true,
              onAccept: () {},
              onDecline: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/seat_changes/03_approve_bottom_card_$mode.png',
        );

        await _pumpAppAndMatch(
          tester,
          widget: _cockpitFrame(
            dark: dark,
            topBanner: const RideTogetherGroupStrip(
              riderCount: 4,
              bikeCount: 3,
            ),
            bottomCard: SeatChangeResultLine(
              notice: const SeatChangeNotice(
                title: "Ravi and you swapped bikes",
                mine: true,
              ),
              onDismiss: () {},
            ),
          ),
          goldenPath: 'docs/design/app_shots/seat_changes/04_result_line_and_strip_$mode.png',
        );
      });
    }
  });

  group('U1 · Responsive, scale, locale & screenshot matrix', () {
    const phoneSizes = <String, Size>{
      '360x640': Size(360, 640),
      '393x852': Size(393, 852),
      '412x915': Size(412, 915),
      '600x960': Size(600, 960),
    };
    const landscapeRide = Size(852, 393);

    Future<_U1Env> makeEnv() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/battery'), (_) async => 82);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/charging'), (_) async => 'discharging');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) async => 1);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);

      SharedPreferences.setMockInitialValues({
        AppConstants.keyUserId: 'u_ravi',
        AppConstants.keyUserRole: AppConstants.adminRole,
        AppConstants.keyUserName: 'Ravi Kumar',
        AppConstants.keyUserEmail: 'ravi@coroute.in',
      });
      FlutterSecureStorage.setMockInitialValues({'coroute_jwt': 'u1_mock_jwt'});

      final api = ApiClient(
        httpClient: MockClient((req) async {
          final p = req.url.path;
          if (p.endsWith('/me')) {
            return http.Response(jsonEncode({'userId': 'u_ravi', 'role': AppConstants.adminRole, 'name': 'Ravi Kumar', 'email': 'ravi@coroute.in'}), 200);
          }
          if (p.contains('/membership')) {
            return http.Response(jsonEncode({'tier': 'pro', 'status': 'active', 'expiresAt': '2027-12-31T23:59:59Z'}), 200);
          }
          return http.Response('{}', 200);
        }),
        storage: const FlutterSecureStorage(),
      );
      await api.init();
      final rt = RealtimeService();
      final trips = TripStorageService(api);
      final timeline = TimelineService(api, rt);
      final queue = MemoryTrackQueue();
      final recorder = TrackRecorder(queue, TrackUploader(api, queue));
      final convoy = ConvoyService(api, rt, trips, recorder: recorder, timeline: timeline);
      final auth = AuthService(api);
      final settings = SettingsService();
      final safety = SafetyService(convoy, settings, auth);
      final meta = MetaService(api);
      final membership = MembershipService(api);
      final theme = ThemeController();
      final intercom = IntercomService(rt, settings: settings);
      final diag = DeviceDiagnosticService(apiClient: api);
      final places = SavedPlacesStore();
      final plans = TripPlansService(api, convoy, realtime: rt);
      final crews = CrewsService(api, realtime: rt, autoStart: false);
      final friends = FriendsService(api, realtime: rt, autoStart: false);
      final invites = RideInvitesService(api, realtime: rt, autoStart: false);
      final lock = AppLockService(signedIn: () => false);
      return _U1Env(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<ConvoyService>.value(value: convoy),
          ChangeNotifierProvider<RealtimeService>.value(value: rt),
          ChangeNotifierProvider<TripStorageService>.value(value: trips),
          ChangeNotifierProvider<TimelineService>.value(value: timeline),
          ChangeNotifierProvider<MetaService>.value(value: meta),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
          ChangeNotifierProvider<MembershipService>.value(value: membership),
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<SafetyService>.value(value: safety),
          ChangeNotifierProvider<IntercomService>.value(value: intercom),
          ChangeNotifierProvider<DeviceDiagnosticService>.value(value: diag),
          ChangeNotifierProvider<SavedPlacesStore>.value(value: places),
          ChangeNotifierProvider<TripPlansService>.value(value: plans),
          ChangeNotifierProvider<CrewsService>.value(value: crews),
          ChangeNotifierProvider<FriendsService>.value(value: friends),
          ChangeNotifierProvider<RideInvitesService>.value(value: invites),
          ChangeNotifierProvider<AppLockService>.value(value: lock),
        ],
        onDispose: () {
          plans.dispose();
          crews.dispose();
          friends.dispose();
          invites.dispose();
          lock.dispose();
          convoy.dispose();
          safety.dispose();
          intercom.dispose();
          places.dispose();
        },
      );
    }

    Future<bool> pumpCheck(
      WidgetTester tester, {
      required _U1Env env,
      required Widget screen,
      required Size size,
      required double scale,
      required bool dark,
      required AppLanguage lang,
      required String label,
      List<String>? failures,
      String? captureFile,
    }) async {
      final errors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        final msg = details.exceptionAsString();
        if (msg.contains('MissingPluginException')) return;
        errors.add(msg);
      };
      try {
        L10n.setLanguage(lang);
        _setViewport(tester, size);
        final theme = _themeFor(dark);
        final key = captureFile == null ? null : GlobalKey();
        Widget app = MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: theme,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
            child: child!,
          ),
          home: screen,
        );
        if (key != null) {
          app = RepaintBoundary(key: key, child: app);
        }
        await tester.pumpWidget(MultiProvider(providers: env.providers, child: app));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        final ex = tester.takeException();
        if (ex != null) errors.add('takeException: $ex');
        if (errors.isNotEmpty) {
          final desc = '$label (${size.width.toInt()}x${size.height.toInt()}, scale $scale, ${dark ? "dark" : "light"}, ${lang.code}): ${errors.join(" | ")}';
          if (failures != null) {
            failures.add(desc);
            return false;
          }
          expect(errors, isEmpty, reason: desc);
        }

        if (captureFile != null && key != null) {
          await tester.runAsync(() async {
            final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1.0);
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
            final out = File('docs/quality/u1_shots/$captureFile');
            await out.parent.create(recursive: true);
            await out.writeAsBytes(bytes);
          });
        }
        return errors.isEmpty;
      } finally {
        FlutterError.onError = prevOnError;
      }
    }

    testWidgets('Ride and safety screens pass portrait, landscape, scale 2.0 and locale matrix', (tester) async {
      final env = await makeEnv();
      try {
        final matrix = <({String tag, Widget Function() build, List<Size> sizes, List<AppLanguage> langs, List<double> scales, String? shotTag})>[
          (
            tag: 'CrashAlarmView',
            build: () => CrashAlarmView(
              secondsLeft: 24,
              lat: 13.3702,
              lng: 77.6835,
              checkerName: 'Vikram',
              currentBpm: 94,
              onImOk: () {},
              onSendNow: () {},
            ),
            sizes: [...phoneSizes.values, landscapeRide],
            langs: [AppLanguage.en, AppLanguage.te, AppLanguage.hi],
            scales: [1.0, 1.3, 2.0],
            shotTag: 'crash_alarm',
          ),
          (
            tag: 'SosHoldScreen',
            build: () => SosHoldScreen(onSend: () {}, onCancel: () {}),
            sizes: [...phoneSizes.values, landscapeRide],
            langs: [AppLanguage.en, AppLanguage.te],
            scales: [1.0, 1.3, 2.0],
            shotTag: 'sos_hold',
          ),
          (
            tag: 'RideAodView',
            build: () => RideAodView(
              speedKmh: 78,
              limitKmh: 80,
              turn: const NextTurn(direction: TurnDirection.right, distanceM: 450, road: 'Nandi Hills Rd'),
              leaderDistanceM: 320,
              leaderRelativeBearing: 18,
              groupLine: '4 riders · all moving',
              batteryPercent: 72,
              onWake: () {},
              onHoldSos: () {},
            ),
            sizes: [const Size(360, 640), const Size(393, 852), const Size(600, 960), landscapeRide],
            langs: [AppLanguage.en, AppLanguage.te],
            scales: [1.0, 1.3, 2.0],
            shotTag: 'ride_aod',
          ),
          (
            tag: 'CockpitDualStateBanner',
            build: () => Scaffold(
              backgroundColor: AppTheme.map,
              body: SafeArea(
                child: Center(
                  child: CockpitDualStateBanner(isPackActive: true, peerCount: 4, isOffline: true, onTap: () {}),
                ),
              ),
            ),
            sizes: [...phoneSizes.values, landscapeRide],
            langs: [AppLanguage.en],
            scales: [1.0, 1.3, 2.0],
            shotTag: null,
          ),
          (
            tag: 'HudCollapsedRow',
            build: () => Scaffold(
              backgroundColor: AppTheme.bg,
              body: SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    color: AppTheme.card,
                    padding: const EdgeInsets.all(12),
                    child: HudCollapsedRow(
                      speedKmh: 62,
                      limitKmh: 80,
                      hasFix: true,
                      eta: '18:45',
                      leftValue: '24',
                      leftUnit: 'km',
                      groupValue: '4/4',
                      onHoldEnd: () {},
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
            sizes: [...phoneSizes.values, landscapeRide],
            langs: [AppLanguage.en],
            scales: [1.0, 1.3, 2.0],
            shotTag: 'hud_collapsed',
          ),
        ];

        final failures = <String>[];
        for (final item in matrix) {
          for (final size in item.sizes) {
            for (final dark in [true, false]) {
              for (final scale in item.scales) {
                for (final lang in item.langs) {
                  // Capture focused visual review shots at small portrait + high scale, Telugu, tablet, and landscape.
                  String? shot;
                  final isPortraitSmallMax = size == const Size(360, 640) && scale == 2.0 && dark && lang == AppLanguage.en;
                  final isLandscape = size == landscapeRide && scale == 1.3 && dark && lang == AppLanguage.en;
                  final isTelugu = size == const Size(360, 640) && scale == 2.0 && !dark && lang == AppLanguage.te;
                  final isLightStd = size == const Size(393, 852) && scale == 1.0 && !dark && lang == AppLanguage.en;
                  if (item.shotTag != null) {
                    if (isPortraitSmallMax) shot = '${item.shotTag}_360_s2_dark.png';
                    if (isLandscape) shot = '${item.shotTag}_land_s13_dark.png';
                    if (isTelugu) shot = '${item.shotTag}_360_s2_te_light.png';
                    if (isLightStd) shot = '${item.shotTag}_393_s1_light.png';
                  }
                  await pumpCheck(
                    tester,
                    env: env,
                    screen: item.build(),
                    size: size,
                    scale: scale,
                    dark: dark,
                    lang: lang,
                    label: item.tag,
                    failures: failures,
                    captureFile: shot,
                  );
                }
              }
            }
          }
        }
        expect(failures, isEmpty, reason: failures.join('\n'));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.onDispose();
      }
    });

    testWidgets('App screens pass 360x640, 393x852, 412x915, 600x960, light/dark and text scale 1.0/1.3/2.0 matrix', (tester) async {
      final env = await makeEnv();
      try {
        final sampleTrip = TripHistoryModel(
          tripId: 'trip_u1_01',
          groupId: 'trip_u1_01',
          tripName: 'Bengaluru to Nandi Hills Morning Ride',
          startLocationName: 'Hebbal',
          destinationName: 'Nandi Hills',
          startTimeEpochMs: 1700000000000,
          endTimeEpochMs: 1700010800000,
          totalDistanceKm: 124.4,
          topSpeedKmh: 98.2,
          avgSpeedKmh: 58.6,
          userId: 'u_ravi',
          createdByUserName: 'Ravi Kumar',
        );
        final screens = <({String tag, Widget Function() build, bool shotSmallMax, bool shotTablet})>[
          (tag: 'HomeScreen', build: () => const HomeScreen(), shotSmallMax: true, shotTablet: true),
          (tag: 'ExploreScreen', build: () => const ExploreScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'AccountScreen', build: () => const AccountScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'EditProfileScreen', build: () => const EditProfileScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'SettingsScreen', build: () => const SettingsScreen(), shotSmallMax: true, shotTablet: true),
          (tag: 'FeaturesGuideScreen', build: () => const FeaturesGuideScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'DiagnosticsScreen', build: () => const DiagnosticsScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'GarageScreen', build: () => const GarageScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'PreRideChecklistScreen', build: () => const PreRideChecklistScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'PreRidePhoneCheckScreen', build: () => const PreRidePhoneCheckScreen(autoRun: false), shotSmallMax: true, shotTablet: false),
          (tag: 'ExpensesScreen', build: () => const ExpensesScreen(groupId: 'trip_u1_01', rideName: 'Nandi Run'), shotSmallMax: true, shotTablet: false),
          (tag: 'CommuteScreen', build: () => const CommuteScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'MyTripsScreen', build: () => const MyTripsScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'MembershipDashboardScreen', build: () => const MembershipDashboardScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'PeopleScreen', build: () => const PeopleScreen(), shotSmallMax: true, shotTablet: false),
          (tag: 'ChatListScreen', build: () => const ChatListScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'LeaderboardScreen', build: () => const LeaderboardScreen(), shotSmallMax: false, shotTablet: false),
          (tag: 'TripReportScreen', build: () => TripReportScreen(trip: sampleTrip), shotSmallMax: true, shotTablet: false),
          (tag: 'ReplayScreen', build: () => const ReplayScreen(groupId: 'trip_u1_01', title: 'Nandi Hills Replay'), shotSmallMax: false, shotTablet: false),
          (tag: 'AdminDeviceCompatibilityScreen', build: () => const AdminDeviceCompatibilityScreen(), shotSmallMax: false, shotTablet: false),
          (
            tag: 'MasterAdminDashboard',
            build: () => MasterAdminDashboard(alarm: _U1FakeAdminAlarm(), autoRefresh: const Duration(hours: 1)),
            shotSmallMax: true,
            shotTablet: false,
          ),
        ];

        final failures = <String>[];
        for (final s in screens) {
          for (final entry in phoneSizes.entries) {
            for (final dark in [true, false]) {
              for (final scale in [1.0, 1.3, 2.0]) {
                // Capture light/dark small scale 2.0 & tablet scale 1.3 for visual inspection.
                String? shot;
                if (s.shotSmallMax && entry.key == '360x640' && scale == 2.0 && !dark) {
                  shot = '${s.tag}_360_s2_light.png';
                } else if (s.shotSmallMax && entry.key == '393x852' && scale == 1.0 && dark) {
                  shot = '${s.tag}_393_s1_dark.png';
                } else if (s.shotTablet && entry.key == '600x960' && scale == 1.3 && !dark) {
                  shot = '${s.tag}_600_s13_light.png';
                }
                await pumpCheck(
                  tester,
                  env: env,
                  screen: s.build(),
                  size: entry.value,
                  scale: scale,
                  dark: dark,
                  lang: AppLanguage.en,
                  label: s.tag,
                  failures: failures,
                  captureFile: shot,
                );
              }
            }
          }
        }
        expect(failures, isEmpty, reason: failures.join('\n'));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        env.onDispose();
      }
    });
  });
}

class _U1Env {
  final List<SingleChildWidget> providers;
  final VoidCallback onDispose;
  const _U1Env({required this.providers, required this.onDispose});
}

class _U1FakeAdminAlarm implements AdminAlarm {
  @override
  Future<void> start({required String title, required String body}) async {}
  @override
  Future<void> stop() async {}
}
