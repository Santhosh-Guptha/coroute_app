import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/domain/intel/long_ride_nudges.dart';
import 'package:coroute_app/domain/safety/advisory_alerts.dart';
import 'package:coroute_app/domain/safety/fatigue_tracker.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/domain/safety/settings_round9.dart';
import 'package:coroute_app/presentation/settings/road_safety_screen.dart';
import 'package:coroute_app/presentation/settings/settings_screen.dart';

/// v3.60.0 review (owner, 2 Dec 2026): rider switches for the advisory road warnings, behind the
/// default-OFF admin switch `advisoryAlertToggles`. Safety alerts never get a switch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final original = SettingsService.advisoryTogglesOn;
  tearDown(() {
    SettingsService.advisoryTogglesOn = original;
    AppTheme.use(AppPalette.dark);
  });

  group('AdvisoryAlerts rules', () {
    test('the admin switch is off by default', () {
      expect(FeatureFlagsService.defaultOffIds, contains(AdvisoryAlerts.flagId));
      expect(FeatureFlagsService.isOnIn(const {}, AdvisoryAlerts.flagId), isFalse);
      expect(FeatureFlagsService.isOnIn(const {AdvisoryAlerts.flagId: true}, AdvisoryAlerts.flagId), isTrue);
    });

    test('a rider "off" counts only while the admin switch is on', () {
      expect(AdvisoryAlerts.effective(riderChoice: false, togglesOn: false), isTrue);
      expect(AdvisoryAlerts.effective(riderChoice: false, togglesOn: true), isFalse);
      expect(AdvisoryAlerts.effective(riderChoice: true, togglesOn: true), isTrue);
    });

    test('the long ride switch never quiets the 2 h break or the group break', () {
      for (final k in [NudgeKind.breakReminder, NudgeKind.groupBreak]) {
        expect(AdvisoryAlerts.nudgeAllowed(k, longRideNudgesOn: false), isTrue, reason: k.name);
      }
      for (final k in [NudgeKind.strongBreak, NudgeKind.nightNotice, NudgeKind.nightBreak]) {
        expect(AdvisoryAlerts.nudgeAllowed(k, longRideNudgesOn: false), isFalse, reason: k.name);
        expect(AdvisoryAlerts.nudgeAllowed(k, longRideNudgesOn: true), isTrue, reason: k.name);
      }
    });

    test('long ride nudges off: the always-on break reminder still plays at 2 h, 3 h and 4 h', () {
      // The 4 h and night nudges are the switchable extras; the break reminder itself comes from the
      // always-on FatigueTracker (SafetyService), which repeats every hour until a real break.
      final f = FatigueTracker();
      final remindedAtMin = <int>[];
      for (var m = 0; m <= 250; m++) {
        if (f.onFix(TrackPoint(ts: m * 60000, lat: 12.9, lng: 77.6, speedKmh: 50))) remindedAtMin.add(m);
      }
      expect(remindedAtMin, [120, 180, 240]);
      expect(AdvisoryAlerts.nudgeAllowed(NudgeKind.strongBreak, longRideNudgesOn: false), isFalse);
    });

    test('new keys only: no old round 9 key is reused or touched', () {
      for (final k in AdvisoryAlerts.keys) {
        expect(SettingsRound9.alwaysOnKeys, isNot(contains(k)));
        expect(SettingsRound9.retiredKeys, isNot(contains(k)));
        expect(k, isNot(SettingsRound9.keyCurveWarnings));
        expect(k, isNot(SettingsRound9.keyLowerMusicWhenSpeeding));
      }
    });
  });

  group('SettingsService', () {
    test('admin switch off: a stored "off" is ignored, warnings stay on', () async {
      SharedPreferences.setMockInitialValues({AdvisoryAlerts.keyBends: false, AdvisoryAlerts.keyLowerMusic: false});
      SettingsService.advisoryTogglesOn = () => false;
      final s = SettingsService();
      await s.load();
      expect(s.curveWarnings, isTrue);
      expect(s.lowerMusicWhenSpeeding, isTrue);
      expect(s.advisoryOn(AdvisoryAlerts.keyRoughRoad), isTrue);
    });

    test('admin switch on: the rider choice is loaded, saved and applied', () async {
      SharedPreferences.setMockInitialValues({AdvisoryAlerts.keyBends: false, AdvisoryAlerts.keyTwisty: 'junk'});
      SettingsService.advisoryTogglesOn = () => true;
      final s = SettingsService();
      await s.load();
      expect(s.curveWarnings, isFalse);
      expect(s.advisoryChoice(AdvisoryAlerts.keyTwisty), isTrue, reason: 'a wrong type is ignored (on)');
      await s.setAdvisory(AdvisoryAlerts.keyLowerMusic, false);
      expect(s.lowerMusicWhenSpeeding, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AdvisoryAlerts.keyLowerMusic), isFalse);
      // The old round 9 no-op setters still change nothing.
      await s.setCurveWarnings(true);
      expect(s.curveWarnings, isFalse);
    });

    test('only advisory keys can be switched off through setAdvisory', () async {
      SharedPreferences.setMockInitialValues({});
      SettingsService.advisoryTogglesOn = () => true;
      final s = SettingsService();
      await s.load();
      final prefs = await SharedPreferences.getInstance();
      final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};
      await s.setAdvisory('siren_alerts_v1', false);
      await s.setAdvisory(SettingsRound9.keyRoadOverspeedWarning, false);
      final after = {for (final k in prefs.getKeys()) k: prefs.get(k)};
      expect(after, before, reason: 'setAdvisory writes nothing for a key that is not advisory');
      expect(s.roadOverspeedWarning, isTrue);
      expect(s.roadLimitDisplay, isTrue);
    });
  });

  group('Settings: always-on list', () {
    test('lists every warning while the admin switch is off', () {
      expect(SettingsScreen.alwaysOnWith(advisoryToggles: false), SettingsScreen.alwaysOn);
    });

    test('drops only the switchable warnings while it is on; safety stays listed', () {
      final labels = SettingsScreen.alwaysOnWith(advisoryToggles: true).map((e) => e.$2).toList();
      expect(labels, isNot(contains('Bend warnings')));
      expect(labels, isNot(contains('Long ride and night nudges')));
      expect(labels, isNot(contains('Music lowered when speeding')));
      expect(labels, contains('Hazard warnings on your route'));
      expect(labels, contains('Road speed limits and overspeed warning'));
      expect(labels, contains('SOS, also on the lock screen'));
      expect(labels, contains('Emergency texts from your phone'));
      expect(labels, contains('Break reminder'));
    });
  });

  for (final p in [AppPalette.dark, AppPalette.light]) {
    for (final scale in [1.0, 1.3]) {
      final label = '${p.isLight ? 'light' : 'dark'} x$scale';
      testWidgets('Road safety switches: five rows, a tap saves ($label)', (tester) async {
        SharedPreferences.setMockInitialValues({});
        SettingsService.advisoryTogglesOn = () => true;
        final s = SettingsService();
        await s.load();
        AppTheme.use(p);
        const size = Size(320, 900);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ChangeNotifierProvider<SettingsService?>.value(
          value: s,
          child: MaterialApp(
            theme: AppTheme.themeFor(p),
            home: MediaQuery(
              data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale), disableAnimations: true),
              child: const Scaffold(body: SingleChildScrollView(child: RoadAdvisorySwitches())),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final (key, title, _) in RoadSafetyScreen.advisoryRows) {
          expect(find.byKey(ValueKey('advisory_$key')), findsOneWidget);
          expect(find.text(title), findsOneWidget);
        }
        final row = find.byKey(const ValueKey('advisory_${AdvisoryAlerts.keyRoughRoad}'));
        await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
        await tester.pump();
        expect(s.advisoryChoice(AdvisoryAlerts.keyRoughRoad), isFalse);
        expect(s.advisoryOn(AdvisoryAlerts.keyRoughRoad), isFalse);
      });
    }
  }
}
