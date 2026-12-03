import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/device_diagnostic_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/ride_window_native.dart';
import 'package:coroute_app/data/services/safety_native.dart';
import 'package:coroute_app/domain/diagnostics/device_compatibility.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_compat_gate.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'helpers/new_screens_off.dart';

class _MockPhoneProbe extends PhoneProbe {
  const _MockPhoneProbe();

  @override
  bool get isMobile => false;

  @override
  bool get isAndroid => false;

  @override
  Future<bool> locationServiceEnabled() async => true;

  @override
  Future<({int? level, bool charging})> battery() async => (level: 85, charging: false);

  @override
  Future<Map<String, dynamic>> nativeProbe() async => const <String, dynamic>{};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SafetyNative.resetTestCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/package_info'), (call) async {
      return {
        'appName': 'CoRoute',
        'packageName': 'space.devmonks.coroute_app',
        'version': '3.58.0',
        'buildNumber': '10047',
        'buildSignature': '',
      };
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (call) async => true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async => 1);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/package_info'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), null);
  });

  group('DeviceCompatFeatureAdvisor Dual-SIM SMS check', () {
    const pixelOk = DeviceCompatSnapshot(
      platform: 'android',
      manufacturer: 'Google',
      brand: 'google',
      model: 'Pixel 8',
      sdkInt: 34,
      cpuAbi: 'arm64-v8a',
      hasAccel: true,
      accelHz: 50,
      hasGyro: true,
      hasLocation: true,
      hasTelephony: true,
      hasBle: true,
      bleCodedPhy: true,
    );

    test('warns when smsCapable & smsGranted but default SMS SIM is unset', () {
      final eval = DeviceCompatEvaluator.evaluate(pixelOk);
      final report = DeviceCompatFeatureAdvisor.assess(
        device: pixelOk,
        compatEval: eval,
        smsCapable: true,
        smsGranted: true,
        smsDefaultSimSet: false,
      );

      final issue = report.unavailableFeatures.where((f) => f.featureKey == 'emergency_sms_sim').toList();
      expect(issue, hasLength(1));
      expect(issue.single.willNotWork, isTrue);
      expect(issue.single.featureName, 'Default SMS SIM not selected');
    });

    test('does not warn when default SMS SIM is selected or SMS is not granted', () {
      final eval = DeviceCompatEvaluator.evaluate(pixelOk);
      final okReport = DeviceCompatFeatureAdvisor.assess(
        device: pixelOk,
        compatEval: eval,
        smsCapable: true,
        smsGranted: true,
        smsDefaultSimSet: true,
      );
      expect(okReport.unavailableFeatures.where((f) => f.featureKey == 'emergency_sms_sim'), isEmpty);

      final ungrantedReport = DeviceCompatFeatureAdvisor.assess(
        device: pixelOk,
        compatEval: eval,
        smsCapable: true,
        smsGranted: false,
        smsDefaultSimSet: false,
      );
      expect(ungrantedReport.unavailableFeatures.where((f) => f.featureKey == 'emergency_sms_sim'), isEmpty);
    });
  });

  group('RealtimeService.onNetworkChanged & RideWindowNative listener', () {
    test('clears pending backoff timer and reconnects immediately when network changes', () {
      final rt = RealtimeService();
      addTearDown(rt.dispose);

      // No token / no wantConnection -> safe no-op.
      rt.onNetworkChanged();
      expect(rt.debugReconnectScheduled, isFalse);

      // Simulate active desired connection stuck waiting on reconnect backoff.
      rt.connect('test-token');
      rt.debugConnectionLost();
      expect(rt.debugReconnectScheduled, isTrue);

      rt.onNetworkChanged();
      // Immediate retry cancelled pending backoff timer and opened cleanly.
      expect(rt.debugReconnectScheduled, isFalse);
    });

    test('RideWindowNative exposes idempotent add/remove network listeners', () {
      var hits = 0;
      void listener() => hits++;
      RideWindowNative.addNetworkListener(listener);
      RideWindowNative.addNetworkListener(listener);
      RideWindowNative.removeNetworkListener(listener);
      expect(hits, 0);
    });
  });

  group('PreRideCompatGate surfaces Dual-SIM SMS check from native quickState', () {
    testWidgets('shows Default SMS SIM warning when smsDefaultSimSet is false', (tester) async {
      AppTheme.use(AppPalette.dark);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async {
        if (call.method == 'deviceInfo') {
          return {
            'manufacturer': 'Google',
            'brand': 'google',
            'model': 'Pixel 8',
            'sdkInt': 34,
            'hasAccel': true,
            'hasGyro': true,
            'hasLocation': true,
            'hasTelephony': true,
            'hasBle': true,
            'bleCodedPhy': true,
          };
        }
        if (call.method == 'quickState') {
          return {
            'bgRestricted': false,
            'dataSaverRestricted': false,
            'smsDefaultSimSet': false,
          };
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('coroute/safety'), null));

      bool? gateResult;
      await tester.pumpWidget(_withNewScreensOff(
        ChangeNotifierProvider<DeviceDiagnosticService>(
          create: (_) => DeviceDiagnosticService(probe: const _MockPhoneProbe()),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async => gateResult = await PreRideCompatGate.ensure(ctx),
                child: const Text('Start Ride'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('Start Ride'));
      await tester.pumpAndSettle();

      expect(find.text('Before you start'), findsOneWidget);
      expect(find.text('Default SMS SIM not selected'), findsOneWidget);

      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(gateResult, isFalse);
    });
  });
}

// v3.62: the new-screen switches are ON by default since 3 Dec 2026 (owner); this test checks the switch-off screens.
FeatureFlagsService _newScreensOffFlags() =>
    FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff}, 'updatedAt': 1}, persist: false);

Widget _withNewScreensOff(Widget child) =>
    ChangeNotifierProvider<FeatureFlagsService>.value(value: _newScreensOffFlags(), child: child);
