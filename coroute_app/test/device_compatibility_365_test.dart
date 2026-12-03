import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/accel_source.dart';
import 'package:coroute_app/data/services/device_diagnostic_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/offline_link/ble_long_range_transport.dart';
import 'package:coroute_app/data/services/offline_link/mesh_ble_platform.dart';
import 'package:coroute_app/data/services/safety_native.dart';
import 'package:coroute_app/domain/diagnostics/device_compatibility.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_compat_gate.dart';
import 'package:coroute_app/presentation/diagnostics/pre_ride_phone_check_screen.dart';
import 'package:coroute_app/presentation/onboarding/permissions_screen.dart';
import 'package:coroute_app/presentation/safety/oem_battery_guide.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'helpers/new_screens_off.dart';

class _TestPhoneProbe extends PhoneProbe {
  const _TestPhoneProbe();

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

class _FakeMeshBlePlatform extends MeshBlePlatform {
  bool? lastLegacyPhy;
  bool? lastGattOnly;
  int calls = 0;

  @override
  Future<void> setCompat({bool legacyPhy = false, bool gattOnly = false}) async {
    calls++;
    lastLegacyPhy = legacyPhy;
    lastGattOnly = gattOnly;
  }

  @override
  Future<MeshBleCaps> caps() async => const MeshBleCaps(available: false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SafetyNative.resetTestCache();
    NativeAccelSource.preferWakeUpOverride = true;
    BleLongRangeTransport.quirkDisableCodedPhy = false;
    BleLongRangeTransport.quirkDisableL2cap = false;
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

  group('Canonical OEM & Brand normalization', () {
    test('normalizes manufacturer vs sub-brand mismatches uniformly', () {
      expect(CanonicalOem.resolve(manufacturer: 'Xiaomi', brand: 'POCO'), CanonicalOem.xiaomi);
      expect(CanonicalOem.resolve(manufacturer: 'Xiaomi', brand: 'Redmi'), CanonicalOem.xiaomi);
      expect(CanonicalOem.resolve(manufacturer: 'vivo', brand: 'iQOO'), CanonicalOem.vivo);
      expect(CanonicalOem.resolve(manufacturer: 'OPPO', brand: 'realme'), CanonicalOem.oppo);
      expect(CanonicalOem.resolve(manufacturer: 'HUAWEI', brand: 'HONOR'), CanonicalOem.huawei);
      expect(CanonicalOem.resolve(manufacturer: 'TECNO', brand: 'TECNO'), CanonicalOem.transsion);
      expect(CanonicalOem.resolve(manufacturer: 'INFINIX MOBILITY LIMITED', brand: 'Infinix'), CanonicalOem.transsion);
      expect(CanonicalOem.resolve(manufacturer: 'itel', brand: ''), CanonicalOem.transsion);
      expect(CanonicalOem.resolve(manufacturer: 'motorola', brand: 'motorola'), CanonicalOem.motorola);
      expect(CanonicalOem.resolve(manufacturer: 'Google', brand: 'google'), CanonicalOem.google);

      expect(OemBatteryGuide.brandFor('TECNO', brand: 'TECNO'), OemBrand.transsion);
      expect(OemBatteryGuide.brandFor('UnknownMfg', brand: 'POCO'), OemBrand.xiaomi);
      expect(OemBatteryGuide.rowTitle('Xiaomi', brand: 'POCO'), 'Battery settings for Xiaomi');
      expect(OemBatteryGuide.stepsFor(OemBrand.transsion), isNotEmpty);
    });
  });

  group('Mobile requirements validation & model-specific overrides', () {
    test('separates working model from failing model under the same manufacturer', () {
      final config = DeviceCompatConfig(
        version: 2,
        requirements: const MobileRequirements(minSdk: 24, minAccelHz: 15, recommendedAccelHz: 40),
        rules: [
          const DeviceCompatRule(
            id: 'xiaomi-base',
            action: CompatAction.allow,
            manufacturer: 'Xiaomi',
            quirks: [DeviceQuirk.requireOemBatterySteps],
            message: 'Xiaomi device ready with OEM battery guidance.',
          ),
          const DeviceCompatRule(
            id: 'xiaomi-redmi-9a-quirk',
            action: CompatAction.warn,
            manufacturer: 'Xiaomi',
            model: 'M2006C3LG',
            quirks: [DeviceQuirk.disableWakeUpAccel, DeviceQuirk.disableBleCodedPhy, DeviceQuirk.relaxAccelHzThreshold],
            message: 'Redmi 9A uses standard motion sensor & 1M BLE fallback.',
          ),
        ],
      );

      final workingPhone = const DeviceCompatSnapshot(
        manufacturer: 'Xiaomi',
        brand: 'POCO',
        model: '2201117TI',
        sdkInt: 34,
        cpuAbi: 'arm64-v8a',
        hasAccel: true,
        accelHz: 50,
        hasGyro: true,
      );
      final brokenPhone = const DeviceCompatSnapshot(
        manufacturer: 'Xiaomi',
        brand: 'Redmi',
        model: 'M2006C3LG',
        sdkInt: 30,
        cpuAbi: 'armeabi-v7a',
        hasAccel: true,
        accelHz: 12,
        hasGyro: false,
      );

      final workingEval = DeviceCompatEvaluator.evaluate(workingPhone, config: config);
      expect(workingEval.effectiveAction, CompatAction.allow);
      expect(workingEval.matchedRule?.id, 'xiaomi-base');
      expect(workingEval.hasQuirk(DeviceQuirk.disableWakeUpAccel), isFalse);

      final brokenEval = DeviceCompatEvaluator.evaluate(brokenPhone, config: config);
      expect(brokenEval.effectiveAction, CompatAction.warn);
      expect(brokenEval.matchedRule?.id, 'xiaomi-redmi-9a-quirk');
      expect(brokenEval.hasQuirk(DeviceQuirk.disableWakeUpAccel), isTrue);
      expect(brokenEval.hasQuirk(DeviceQuirk.disableBleCodedPhy), isTrue);
      expect(brokenEval.hasQuirk(DeviceQuirk.relaxAccelHzThreshold), isTrue);
      expect(brokenEval.meetsMobileRequirements, isTrue);
    });

    test('blocks real Android phones failing baseline requirements while ignoring unknown stub specs', () {
      const belowSdk = DeviceCompatSnapshot(
        manufacturer: 'Samsung',
        model: 'SM-J200G',
        sdkInt: 22,
        cpuAbi: 'armeabi-v7a',
        hasAccel: true,
      );
      final evalBelow = DeviceCompatEvaluator.evaluate(belowSdk);
      expect(evalBelow.meetsMobileRequirements, isFalse);
      expect(evalBelow.effectiveAction, CompatAction.block);
      expect(evalBelow.requirementFailures.first, contains('API 24'));

      const noAccel = DeviceCompatSnapshot(
        manufacturer: 'Generic',
        model: 'TabletX',
        sdkInt: 33,
        cpuAbi: 'arm64-v8a',
        hasAccel: false,
      );
      final evalNoAccel = DeviceCompatEvaluator.evaluate(noAccel);
      expect(evalNoAccel.meetsMobileRequirements, isFalse);
      expect(evalNoAccel.effectiveAction, CompatAction.block);

      const unknownStub = DeviceCompatSnapshot();
      final evalStub = DeviceCompatEvaluator.evaluate(unknownStub);
      expect(evalStub.meetsMobileRequirements, isTrue);
      expect(evalStub.effectiveAction, CompatAction.allow);
    });

    test('rule validation rejects malformed or overly broad block rules', () {
      const badBlock = DeviceCompatRule(
        id: 'block-all-xiaomi',
        action: CompatAction.block,
        manufacturer: 'Xiaomi',
      );
      expect(badBlock.validate(), isNotEmpty);

      const validModelBlock = DeviceCompatRule(
        id: 'block-broken-model',
        action: CompatAction.block,
        manufacturer: 'Xiaomi',
        model: 'Broken123',
        message: 'Critical sensor bug on this model.',
      );
      expect(validModelBlock.validate(), isEmpty);

      const invalidSdkRange = DeviceCompatRule(
        id: 'bad-sdk',
        action: CompatAction.warn,
        manufacturer: 'Samsung',
        minSdk: 34,
        maxSdk: 30,
      );
      expect(invalidSdkRange.validate(), isNotEmpty);
    });

    test('local overrides never waive critical safety checks and apply runtime quirks', () async {
      final diag = DeviceDiagnosticService(probe: const _TestPhoneProbe());
      await diag.loadCompatState();

      // Critical check cannot be waived.
      await diag.applyCompatOverride(acknowledgeCheck: 'location_service');
      expect(diag.localOverride.isCheckAcknowledged('location_service'), isFalse);
      expect(diag.localOverride.isCheckAcknowledged('emergency_contact'), isFalse);

      // Safe fallback quirks can be applied and propagated to runtime transports.
      await diag.applyCompatOverride(
        enableQuirk: DeviceQuirk.disableWakeUpAccel,
        quirkEnabled: true,
        acknowledgeCheck: 'model_compatibility',
        allowWarnOverride: true,
      );
      await diag.applyCompatOverride(enableQuirk: DeviceQuirk.disableBleCodedPhy, quirkEnabled: true);

      expect(NativeAccelSource.preferWakeUpOverride, isFalse);
      expect(BleLongRangeTransport.quirkDisableCodedPhy, isTrue);

      final fakeBle = _FakeMeshBlePlatform();
      final transport = BleLongRangeTransport(platform: fakeBle);
      await transport.start(joinCode: 'ABCD');
      expect(fakeBle.calls, 1);
      expect(fakeBle.lastLegacyPhy, isTrue);
      expect(fakeBle.lastGattOnly, isFalse);

      await diag.resetCompatOverrides();
      expect(diag.localOverride.hasAnyOverride, isFalse);
      expect(NativeAccelSource.preferWakeUpOverride, isTrue);
      expect(BleLongRangeTransport.quirkDisableCodedPhy, isFalse);
    });
  });

  group('MetaService deviceCompat parsing & PreRidePhoneCheck override banner', () {
    test('AppMeta parses deviceCompat configuration safely', () {
      final meta = AppMeta.fromJson({
        'minBuild': 10040,
        'latestBuild': 10046,
        'downloadUrl': 'https://example.com',
        'privacyUrl': 'https://example.com/privacy',
        'termsUrl': 'https://example.com/terms',
        'supportEmail': '',
        'googleSignIn': false,
        'deviceCompat': {
          'version': 7,
          'requirements': {'minSdk': 24, 'minAccelHz': 15},
          'rules': [
            {
              'id': 'moto-g54-mesh',
              'action': 'warn',
              'manufacturer': 'motorola',
              'model': 'moto g54 5G',
              'quirks': ['disableBleCodedPhy'],
              'message': 'Uses 1M BLE mesh mode.',
            }
          ],
        },
      });
      expect(meta.deviceCompat.version, 7);
      expect(meta.deviceCompat.rules, hasLength(1));
      expect(meta.deviceCompat.rules.first.quirks, contains(DeviceQuirk.disableBleCodedPhy));
    });

    testWidgets('PreRidePhoneCheckScreen renders compatibility category and local override reset card', (tester) async {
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
          };
        }
        return <String, dynamic>{};
      });
      final diag = DeviceDiagnosticService(probe: const _TestPhoneProbe());
      await diag.applyCompatOverride(enableQuirk: DeviceQuirk.disableWakeUpAccel, quirkEnabled: true);
      final report = await tester.runAsync(() => diag.runFullDiagnostic());
      expect(report?.categories.containsKey('compatibility'), isTrue);

      await tester.pumpWidget(
        ChangeNotifierProvider<DeviceDiagnosticService>.value(
          value: diag,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const PreRidePhoneCheckScreen(autoRun: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('compatibility overrides'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);

      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(diag.localOverride.hasAnyOverride, isFalse);
    });
  });

  group('Pre-ride feature compatibility advisor & enhanced PermissionsScreen', () {
    test('reports features that will not work and missing mandatory permissions/settings', () {
      const samsungBudget = DeviceCompatSnapshot(
        platform: 'android',
        manufacturer: 'samsung',
        brand: 'samsung',
        model: 'SM-A037F',
        sdkInt: 33,
        cpuAbi: 'arm64-v8a',
        hasAccel: true,
        accelHz: 50,
        hasGyro: false,
        hasLocation: true,
        hasTelephony: true,
        hasBle: true,
        bleCodedPhy: false,
      );
      final eval = DeviceCompatEvaluator.evaluate(samsungBudget);
      final report = DeviceCompatFeatureAdvisor.assess(
        device: samsungBudget,
        compatEval: eval,
        locationServiceOn: false,
        locationGranted: true,
        locationAlwaysGranted: false,
        notificationGranted: false,
        microphoneGranted: false,
        bluetoothGranted: false,
        batteryExempt: false,
        bgRestricted: false,
        dataSaverRestricted: true,
        smsCapable: true,
        smsGranted: false,
        fullScreenAllowed: true,
      );

      expect(report.hasAnyIssue, isTrue);
      expect(report.isHardBlocked, isTrue);
      final keys = report.unavailableFeatures.map((f) => f.featureKey).toSet();
      expect(keys, containsAll([
        'live_tracking',
        'background_tracking',
        'alerts_notifications',
        'oem_battery',
        'background_data',
        'crash_tilt',
        'mesh_coded_phy',
        'bluetooth_peripherals',
        'intercom_siren',
        'emergency_sms_auto',
      ]));
      final mandatoryKeys = report.requiredPrompts.where((p) => p.mandatory).map((p) => p.fixKey).toSet();
      expect(mandatoryKeys, containsAll(['locationService', 'locationAlways', 'notification']));
    });

    testWidgets('PermissionsScreen & PreRideCompatGate render cleanly and allow proceeding when clean', (tester) async {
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
        return <String, dynamic>{};
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<DeviceDiagnosticService>(
          create: (_) => DeviceDiagnosticService(probe: const _TestPhoneProbe()),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const PermissionsScreen(gate: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Permissions'), findsOneWidget);

      bool? gateResult;
      await tester.pumpWidget(
        ChangeNotifierProvider<DeviceDiagnosticService>(
          create: (_) => DeviceDiagnosticService(probe: const _TestPhoneProbe()),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async => gateResult = await PreRideCompatGate.ensure(ctx),
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      // Pixel 8 with gyro + coded PHY + clean defaults -> PreRideCompatGate shows no blockers and returns true.
      expect(gateResult, isTrue);
    });

    testWidgets('PreRideCompatGate warns before ride when phone model lacks gyroscope and Coded PHY', (tester) async {
      AppTheme.use(AppPalette.dark);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async {
        if (call.method == 'deviceInfo') {
          return {
            'manufacturer': 'Samsung',
            'brand': 'samsung',
            'model': 'SM-A146B',
            'sdkInt': 34,
            'hasAccel': true,
            'hasGyro': false,
            'hasLocation': true,
            'hasTelephony': true,
            'hasBle': true,
            'bleCodedPhy': false,
          };
        }
        if (call.method == 'quickState') {
          return {'bgRestricted': false, 'dataSaverRestricted': false};
        }
        return null;
      });

      bool? gateResult;
      await tester.pumpWidget(_withNewScreensOff(
        ChangeNotifierProvider<DeviceDiagnosticService>(
          create: (_) => DeviceDiagnosticService(probe: const _TestPhoneProbe()),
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
      expect(find.text('Samsung SM-A146B'), findsOneWidget);
      expect(find.textContaining('Gyroscope tilt confirmation'), findsOneWidget);
      expect(find.textContaining('Long-range BLE Coded PHY mesh'), findsOneWidget);

      await tester.ensureVisible(find.text('Continue anyway'));
      await tester.tap(find.text('Continue anyway'));
      await tester.pumpAndSettle();
      expect(gateResult, isTrue);
    });
  });
}

// v3.62: the new-screen switches are ON by default since 3 Dec 2026 (owner); this test checks the switch-off screens.
FeatureFlagsService _newScreensOffFlags() =>
    FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff}, 'updatedAt': 1}, persist: false);

Widget _withNewScreensOff(Widget child) =>
    ChangeNotifierProvider<FeatureFlagsService>.value(value: _newScreensOffFlags(), child: child);
