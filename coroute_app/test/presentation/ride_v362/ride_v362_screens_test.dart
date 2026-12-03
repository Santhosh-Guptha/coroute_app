// v3.62 wave 7 live ride re-skin (design canvas "CoRoute v3.62 Redesign", boards Ride_*):
//  * the pure rules (pack alert kinds, initials, moods, role tags);
//  * every re-skinned Ride_* piece renders in light and dark, at text scale 1.0 and 1.3 on a small phone, with the
//    switch off (the old look, no v3.62 widget) and on (the new look), without overflow;
//  * safety words stay word for word (offline SOS line, End ride / Leave ride questions);
//  * the pack alert card keeps the tier colours, the 2 dp border and the alert's own words and taps.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/outbox_item.dart';
import 'package:coroute_app/data/models/road_hazard_telemetry.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/ride/ride_v362.dart';
import 'package:coroute_app/presentation/ride/fuel_sheet.dart';
import 'package:coroute_app/presentation/ride/group_settings_sheet.dart';
import 'package:coroute_app/presentation/ride/messages_sheet.dart';
import 'package:coroute_app/presentation/ride/rider_card_sheet.dart';
import 'package:coroute_app/presentation/ride_v362/ride_alerts_v362.dart';
import 'package:coroute_app/presentation/ride_v362/ride_sheets_v362.dart';
import 'package:coroute_app/presentation/ride_v362/ride_v362_kit.dart';
import 'package:coroute_app/presentation/rider/hud/hud_logic.dart';
import 'package:coroute_app/presentation/rider/hud/hud_sheet_parts.dart';
import 'package:coroute_app/presentation/rider/hud/hud_top.dart';
import 'package:coroute_app/presentation/rider/widgets/road_hazard_hud_pill.dart';
import '../../helpers/new_screens_off.dart';

const int _now = 1800000000000;

ApiClient _api() => ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)), storage: const FlutterSecureStorage());

/// ConvoyService with a fixed convoy (no socket), like test/ride316_ui_test.dart.
class _Convoys extends ConvoyService {
  _Convoys(ApiClient api, this.convoy) : super(api, RealtimeService(), TripStorageService(api));
  final ConvoyModel convoy;
  final bool lead = true;
  @override
  Map<String, ConvoyModel> get allConvoys => {convoy.groupId: convoy};
  @override
  ConvoyModel? get activeConvoy => convoy;
  @override
  String? get activeGroupId => convoy.groupId;
  @override
  String? get myUserId => 'u_me';
  @override
  bool get canEditRoute => lead;
  @override
  bool get canChangeGroupSettings => lead;
  @override
  bool get isOnline => true;
  @override
  bool supports(String feature) => true;
  @override
  List<OutboxItem> get outbox => const [];
}

Map<String, dynamic> _rider(String id, String name, {String role = 'PACK', double lat = 17.40}) => {
      'userId': id,
      'name': name,
      'lat': lat,
      'lng': 78.0,
      'role': role,
      'batteryLevel': 80,
      'lastSeenEpochMs': _now - 10000,
      'speedKmh': 40,
    };

ConvoyModel _convoy() => ConvoyModel.fromJson({
      'groupId': 'G1',
      'name': 'Hill run',
      'joinCode': '123456',
      'createdByUserId': 'u_lead',
      'tripStatus': 'STARTED',
      'riders': {
        'u_me': _rider('u_me', 'Me'),
        'u_lead': _rider('u_lead', 'Kiran Varma', role: 'LEAD', lat: 17.41),
        'u_r': _rider('u_r', 'Ravi Shankar', lat: 17.39),
      },
    });

FeatureFlagsService _flags(bool on) {
  FeatureFlagsService.instance = null;
  return FeatureFlagsService(ApiClient(), autoStart: false)
    ..applyPayload({'flags': on ? {...newScreensOff, FeatureFlagsService.redesignV362Flag: true} : newScreensOff, 'updatedAt': 1}, persist: false);
}

const _palettes = {'light': AppPalette.light, 'dark': AppPalette.dark};

/// Pumps [child] on a 360 x 740 phone with the switch [on], [palette] and [scale]; collects overflow errors.
Future<List<String>> _pump(WidgetTester tester, Widget child,
    {required bool on, required AppPalette palette, required double scale, List<SingleChildWidget> providers = const [], bool scroll = true}) async {
  AppTheme.use(palette);
  tester.view.physicalSize = const Size(360, 740) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final overflows = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final s = d.toString();
    if (s.contains('overflowed')) {
      overflows.add(s);
    } else {
      old?.call(d);
    }
  };
  addTearDown(() => FlutterError.onError = old);
  await tester.pumpWidget(MultiProvider(
    providers: [ChangeNotifierProvider<FeatureFlagsService>.value(value: _flags(on)), ...providers],
    child: MaterialApp(
      theme: AppTheme.themeFor(palette),
      builder: (context, w) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
      home: Scaffold(body: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(12), child: child) : child),
    ),
  ));
  await tester.pump();
  return overflows;
}

/// Runs [body] for light / dark x 1.0 / 1.3 x switch off / on.
void _matrix(String name, Future<void> Function(WidgetTester tester, {required bool on, required AppPalette palette, required double scale}) body) {
  for (final p in _palettes.entries) {
    for (final scale in const [1.0, 1.3]) {
      for (final on in const [false, true]) {
        testWidgets('$name: ${p.key}, x$scale, switch ${on ? 'on' : 'off'}', (tester) async {
          await body(tester, on: on, palette: p.value, scale: scale);
        });
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    AppTheme.use(AppPalette.dark);
    FeatureFlagsService.instance = null;
  });

  group('pure rules', () {
    test('pack alert kinds come only from SEPARATED / STOPPED keys', () {
      expect(packAlertKindOf('SEPARATED:u_r', 'u_me'), PackAlertKind.separated);
      expect(packAlertKindOf('SEPARATED:u_me', 'u_me'), PackAlertKind.separatedMe);
      expect(packAlertKindOf('STOPPED:u_r', 'u_me'), PackAlertKind.stopped);
      expect(packAlertKindOf('STOPPED:u_me', 'u_me'), isNull);
      for (final k in ['SOS:1', 'MY_SOS', 'INCIDENT:u_r', 'OFF_ROUTE:u_r', 'GROUP_STOPPED:u_me', 'SEPARATED:', 'WAIT:1']) {
        expect(packAlertKindOf(k, 'u_me'), isNull, reason: k);
      }
      expect(packAlertSubject('STOPPED:u_r'), 'u_r');
    });

    test('initials, moods and role tags', () {
      expect(riderInitials('Ravi Shankar'), 'RS');
      expect(riderInitials('  kiran  '), 'K');
      expect(riderInitials(''), '?');
      expect(riderInitials('Anil Kumar Reddy'), 'AR');
      expect(rideMoodOf(critical: true, warn: true), RideMood.act);
      expect(rideMoodOf(warn: true), RideMood.look);
      expect(rideMoodOf(fine: true), RideMood.fine);
      expect(rideMoodOf(), RideMood.neutral);
      expect(rideRoleTag(lead: true, sweeper: false), 'LEAD');
      expect(rideRoleTag(lead: false, sweeper: true), 'SWEEPER');
      expect(rideRoleTag(lead: false, sweeper: false), isNull);
    });
  });

  // Ride_Cockpit and Ride_Pills: the top card and the status pills.
  _matrix('Ride_Cockpit top card and Ride_Pills', (tester, {required on, required palette, required scale}) async {
    var taps = 0;
    final overflows = await _pump(
      tester,
      HudCombinedBar(
        model: const HudTurnModel.turn(direction: HudTurnDir.right, distanceM: 400, road: 'Vikarabad road'),
        title: 'Ananthagiri Hills',
        subtitle: '42 km · 10:40',
        onBack: () {},
        onRouteOptions: () {},
        chips: [
          HudStatusChip(key: const Key('cockpit_pill_offline_mode'), icon: Icons.cloud_off_rounded, label: 'Offline mode', warn: true, onTap: () => taps++),
          const HudStatusChip(icon: Icons.radio_button_checked_rounded, label: 'Remote'),
        ],
      ),
      on: on,
      palette: palette,
      scale: scale,
    );
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    for (final k in ['hud_turn_card', 'hud_back_button', 'hud_destination_pill', 'cockpit_pill_offline_mode']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(find.byType(RidePillV362), on ? findsNWidgets(2) : findsNothing);
    expect(find.text('Offline mode'), findsOneWidget);
    expect(find.text('400 m'), findsOneWidget);
    // Same tap, never smaller than the old 36 dp chip.
    expect(tester.getSize(find.byKey(const Key('cockpit_pill_offline_mode'))).height, greaterThanOrEqualTo(36));
    await tester.tap(find.byKey(const Key('cockpit_pill_offline_mode')));
    expect(taps, 1);
  });

  // Ride_Hazard: the road hazard pill.
  _matrix('Ride_Hazard pill', (tester, {required on, required palette, required scale}) async {
    for (final sev in [RoadHazardSeverity.high, RoadHazardSeverity.critical]) {
      final h = RoadHazardObservation(
        eventId: 'h1',
        timestamp: _now,
        lat: 17.4,
        lng: 78.0,
        accuracyM: 5,
        speedKmh: 40,
        heading: 0,
        peakVerticalG: 1,
        peakYawRateDegS: 1,
        confidence: 0.9,
        severity: sev,
        classification: RoadHazardClassification.pothole,
        fromHistory: true,
        reports: 3,
      );
      var fixed = 0;
      final overflows = await _pump(tester, RoadHazardHudPill(hazard: h, distanceM: 220, onFixed: () => fixed++, onDismiss: () {}), on: on, palette: palette, scale: scale);
      expect(overflows, isEmpty, reason: overflows.join('\n'));
      expect(find.byKey(const Key('ride_v362_hazard_distance')), on ? findsOneWidget : findsNothing);
      expect(find.text('Pothole ahead'), on ? findsOneWidget : findsNothing);
      // The pill keeps its 2 dp border in the severity colour (red for critical) and the "Fixed?" tap.
      final box = tester.widget<Container>(find.descendant(of: find.byType(RoadHazardHudPill), matching: find.byType(Container)).first);
      final border = (box.decoration! as BoxDecoration).border! as Border;
      expect(border.top.width, 2);
      expect(border.top.color, sev == RoadHazardSeverity.critical ? AppTheme.sos : AppTheme.warnText);
      await tester.tap(find.byKey(const ValueKey('roadHazardFixed')));
      expect(fixed, 1);
    }
  });

  // Ride_Alerts: SEPARATED / STOPPED card (the switch only decides whether the cockpit uses it; it draws either way).
  for (final p in _palettes.entries) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('Ride_Alerts pack card: ${p.key}, x$scale, same words, tier colours and taps', (tester) async {
        var acted = 0, dismissed = 0;
        final overflows = await _pump(
          tester,
          Column(children: [
            RidePackAlertV362(
              kind: PackAlertKind.separated,
              tier: AlertTier.important,
              title: 'Ravi Shankar is 2.4 km from the group',
              message: 'Separated for 6 min.',
              riderName: 'Ravi Shankar',
              myRoleTag: 'LEAD',
              actionLabel: 'Show on map',
              onAction: () => acted++,
              onDismiss: () => dismissed++,
            ),
            const SizedBox(height: 8),
            const RidePackAlertV362(kind: PackAlertKind.separatedMe, tier: AlertTier.important, title: 'You are 2.4 km from your group', message: 'Slow down or wait for them to catch up.'),
            const SizedBox(height: 8),
            const RidePackAlertV362(kind: PackAlertKind.stopped, tier: AlertTier.normal, title: 'Meena has been stopped for 4 min', message: 'No reason given.', riderName: 'Meena'),
          ]),
          on: true,
          palette: p.value,
          scale: scale,
        );
        expect(overflows, isEmpty, reason: overflows.join('\n'));
        expect(find.text('Ravi Shankar is 2.4 km from the group'), findsOneWidget);
        expect(find.text('Slow down or wait for them to catch up.'), findsOneWidget);
        expect(find.text('SEPARATED · YOU ARE LEAD'), findsOneWidget);
        expect(find.text('SEPARATED · IT IS YOU'), findsOneWidget);
        expect(find.text('STOPPED'), findsOneWidget);
        final card = tester.widget<Material>(find.byKey(const Key('ride_v362_pack_alert')).first);
        expect(card.color, AppTheme.warnTint);
        expect(((card.shape! as RoundedRectangleBorder).side).width, greaterThanOrEqualTo(2));
        await tester.tap(find.text('Show on map'));
        await tester.tap(find.byTooltip('Dismiss').first);
        expect((acted, dismissed), (1, 1));
      });
    }
  }

  // Ride_EndRide: the question sheet keeps the cockpit's words and returns the same answers as confirmAction.
  _matrix('Ride_EndRide sheet', (tester, {required on, required palette, required scale}) async {
    bool? answer;
    final overflows = await _pump(
      tester,
      Builder(
        builder: (ctx) => TextButton(
          onPressed: () async => answer = await showRideConfirmV362(ctx,
              icon: Icons.flag_rounded,
              title: 'End ride?',
              message: 'Live location sharing for the whole group will stop and the ride is saved.',
              confirmLabel: 'End ride',
              confirmKey: const Key('ride_v362_end_confirm')),
          child: const Text('open'),
        ),
      ),
      on: on,
      palette: palette,
      scale: scale,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    expect(find.text('End ride?'), findsOneWidget);
    expect(find.text('Live location sharing for the whole group will stop and the ride is saved.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ride_v362_keep_riding')));
    await tester.pumpAndSettle();
    expect(answer, isFalse);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ride_v362_end_confirm')));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });

  // Ride_Offline: every line word for word, SOS line included.
  _matrix('Ride_Offline sheet', (tester, {required on, required palette, required scale}) async {
    const still = [
      'Speed, tunnel mode and offline maps',
      'Last known spots of your group',
      'Crash alerts and handlebar remote',
      'Messages and stop reasons: sent once when signal returns',
      'SOS: calls and texts work with phone signal',
    ];
    const later = ['Live voice intercom', 'Live spots of other riders', 'New stops for the group (sent when signal returns)', 'Ending the ride for the group (saved on the phone, sent later)'];
    var done = 0;
    final overflows = await _pump(
      tester,
      OfflineExplainerV362(
        title: 'Offline group status',
        sub: 'No internet. Your ride is kept on the phone.',
        stillTitle: 'STILL WORKING',
        still: still,
        laterTitle: 'BACK WHEN SIGNAL RETURNS',
        later: later,
        doneLabel: 'Understood',
        peers: 3,
        onDone: () => done++,
      ),
      on: on,
      palette: palette,
      scale: scale,
      scroll: false,
    );
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    for (final l in [...still, ...later, 'Offline group status']) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    expect(find.text('Nearby link: 3 riders in range'), findsOneWidget);
    // The sheet scrolls; the button sits below the fold on a small phone.
    await tester.ensureVisible(find.text('Understood'));
    await tester.pump();
    await tester.tap(find.text('Understood'));
    expect(done, 1);
  });

  // Ride_Layout: the hand choice writes the existing setting; the preview moves SOS to the other side.
  _matrix('Ride_Layout sheet', (tester, {required on, required palette, required scale}) async {
    final settings = SettingsService();
    final overflows = await _pump(tester, const CockpitLayoutV362(),
        on: on, palette: palette, scale: scale, providers: [ChangeNotifierProvider<SettingsService>.value(value: settings)]);
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    double sosX() => tester.getCenter(find.descendant(of: find.byKey(const Key('ride_v362_layout_preview')), matching: find.text('SOS'))).dx;
    final rightHanded = sosX();
    await tester.tap(find.text('Left'));
    await tester.pump();
    expect(settings.cockpitControlsLeft, isTrue);
    expect(sosX(), greaterThan(rightHanded));
    await tester.tap(find.text('Right'));
    await tester.pump();
    expect(settings.cockpitControlsLeft, isFalse);
  });

  // Ride_Pack: the head and the rows (tags with the switch on, the old chip off).
  _matrix('Ride_Pack head and rows', (tester, {required on, required palette, required scale}) async {
    var taps = 0;
    final overflows = await _pump(
      tester,
      Column(children: [
        if (on) const RidePackHeadV362(riders: 6),
        HudRiderRow(key: const ValueKey('hud_rider_u_lead'), name: 'Kiran Varma', color: AppTheme.primary, role: 'Lead', distanceText: '1.1 km ahead', onTap: () => taps++, onCall: () {}),
        HudRiderRow(name: 'Ravi Shankar', color: AppTheme.primary, distanceText: '1.2 km behind', statusText: 'Falling behind', warn: true, onTap: () {}),
        HudRiderRow(name: 'Divya N', color: AppTheme.primary, role: 'Sweep', distanceText: '1.6 km behind', onTap: () {}),
      ]),
      on: on,
      palette: palette,
      scale: scale,
    );
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    expect(find.text('LEAD'), on ? findsOneWidget : findsNothing);
    expect(find.text('SWEEPER'), on ? findsOneWidget : findsNothing);
    expect(find.text('Lead'), on ? findsNothing : findsOneWidget);
    expect(find.text('Round up the pack'), on ? findsOneWidget : findsNothing);
    expect(find.text('1.2 km behind · Falling behind'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hud_rider_u_lead')));
    expect(taps, 1);
  });

  // Ride_Messages: the head says what the moving gate does; the text field only while stopped.
  _matrix('Ride_Messages view', (tester, {required on, required palette, required scale}) async {
    for (final canType in [false, true]) {
      final c = _Convoys(_api(), _convoy());
      final me = RiderModel(userId: 'u_me', name: 'Me', lat: 17.4, lng: 78.0, lastSeenEpochMs: 0);
      final overflows = await _pump(tester, MessagesView(convoyId: 'G1', me: me, canTypeOverride: canType),
          on: on, palette: palette, scale: scale, scroll: false, providers: [ChangeNotifierProvider<ConvoyService>.value(value: c)]);
      expect(overflows, isEmpty, reason: overflows.join('\n'));
      expect(find.byKey(const Key('ride_v362_chat_head')), on ? findsOneWidget : findsNothing);
      if (on) expect(find.text('Shout to the pack'), findsOneWidget);
      expect(find.byType(TextField), canType ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  // Ride_GroupSettings: the same controls under the "Pack rules" head.
  _matrix('Ride_GroupSettings view', (tester, {required on, required palette, required scale}) async {
    final c = _Convoys(_api(), _convoy());
    final overflows = await _pump(tester, const GroupSettingsView(convoyId: 'G1'),
        on: on, palette: palette, scale: scale, providers: [ChangeNotifierProvider<ConvoyService>.value(value: c)]);
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    expect(find.byKey(const Key('ride_v362_group_head')), on ? findsOneWidget : findsNothing);
    expect(find.text(GroupSettingsView.townLimitTitle), findsOneWidget);
  });

  // Ride_RiderMenu: the rider card with the kicker and the caps lead tag.
  _matrix('Ride_RiderMenu card', (tester, {required on, required palette, required scale}) async {
    final c = _Convoys(_api(), _convoy());
    final overflows = await _pump(tester, RiderCard(convoyId: 'G1', userId: 'u_lead', onShowOnMap: (_) {}),
        on: on, palette: palette, scale: scale, providers: [ChangeNotifierProvider<ConvoyService>.value(value: c)]);
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    expect(find.byKey(const Key('ride_v362_rider_kicker')), on ? findsOneWidget : findsNothing);
    expect(find.text('Kiran Varma'), findsOneWidget);
    expect(find.text('Speed'), findsOneWidget);
  });

  // Ride_Stops: the fuel sheet with the "Pit stop" head.
  _matrix('Ride_Stops fuel sheet', (tester, {required on, required palette, required scale}) async {
    final settings = SettingsService();
    final overflows = await _pump(
      tester,
      Builder(builder: (ctx) => TextButton(onPressed: () => showFuelSheet(ctx), child: const Text('open'))),
      on: on,
      palette: palette,
      scale: scale,
      providers: [ChangeNotifierProvider<SettingsService>.value(value: settings)],
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(overflows, isEmpty, reason: overflows.join('\n'));
    expect(find.byKey(const Key('ride_v362_stops_head')), on ? findsOneWidget : findsNothing);
    expect(find.text('Fuel, chai, repeat'), on ? findsOneWidget : findsNothing);
    expect(find.text('Range and stops on your route'), findsOneWidget);
  });

  test('no Road points, levels or badges words on the live ride strings', () {
    for (final k in [
      'v362.ride.pack.title',
      'v362.ride.alert.separated',
      'v362.ride.chat.title',
      'v362.ride.stops.title',
      'v362.ride.group.title',
      'v362.ride.layout.title',
      'v362.ride.layout.keep',
    ]) {
      final v = rideT(k);
      expect(v, isNot(k), reason: 'missing $k');
      expect(RegExp(r'\b(RP|points?|level|badge|patch|unlock)', caseSensitive: false).hasMatch(v), isFalse, reason: '$k: $v');
    }
  });
}
