import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/device_diagnostic_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/meta_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_native.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import '../onboarding/permissions_screen.dart';
import '../safety/emergency_texts_disclosure.dart';
import '../safety/oem_battery_guide.dart';
import 'pre_ride_phone_check_screen.dart';

/// Fast pre-ride device compatibility, feature impact, and missing-settings/permissions gate.
///
/// Always ensures mandatory permissions first via [PermissionsScreen.ensure], then inspects
/// hardware/OEM/model rules and OS settings in parallel (<100 ms) so the rider knows BEFORE
/// starting any ride which features will not work and can grant/fix missing settings on the spot.
class PreRideCompatGate {
  PreRideCompatGate._();

  static Future<PreRideFeatureReport> inspect(BuildContext context) async {
    final diag = Provider.of<DeviceDiagnosticService?>(context, listen: false);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    final results = await Future.wait([
      SafetyNative.deviceInfo().catchError((_) => DeviceSafetyInfo.unknown),
      android ? SafetyNative.quickState().catchError((_) => const <String, dynamic>{}) : Future.value(const <String, dynamic>{}),
      PermissionsService.status().catchError((_) => const <PermissionItem>[]),
      !kIsWeb && (Platform.isAndroid || Platform.isIOS)
          ? Geolocator.isLocationServiceEnabled().catchError((_) => true)
          : Future.value(true),
      diag?.loadCompatState() ?? Future.value(),
    ]);

    final info = results[0] as DeviceSafetyInfo;
    final quick = results[1] as Map<String, dynamic>;
    final perms = results[2] as List<PermissionItem>;
    final locSvcOn = results[3] as bool;

    bool perm(String key, {bool def = true}) {
      for (final p in perms) {
        if (p.key == key) return p.granted;
      }
      return def;
    }

    final snapshot = DeviceCompatSnapshot(
      platform: ios ? 'ios' : (android ? 'android' : 'other'),
      manufacturer: info.manufacturer,
      brand: info.brand,
      model: info.model,
      device: info.device,
      hardware: info.hardware,
      sdkInt: info.sdkInt,
      osVersion: info.release,
      cpuAbi: info.cpuAbi,
      appBuild: MetaService.currentBuild,
      hasAccel: info.sdkInt > 0 ? info.hasAccel : true,
      accelWakeUp: info.accelWakeUp,
      hasGyro: info.sdkInt > 0 ? info.hasGyro : true,
      hasLocation: info.hasLocation,
      hasTelephony: info.hasTelephony,
      hasBle: info.hasBle,
      bleCodedPhy: info.bleCodedPhy,
      bleExtendedAdv: info.bleExtendedAdv,
    );
    final eval = DeviceCompatEvaluator.evaluate(
      snapshot,
      config: diag?.serverCompatConfig ?? DeviceCompatConfig.empty,
      localOverride: diag?.localOverride ?? LocalDeviceCompatOverride.empty,
    );
    DeviceDiagnosticService.syncRuntimeQuirks(eval.activeQuirks);

    return DeviceCompatFeatureAdvisor.assess(
      device: snapshot,
      compatEval: eval,
      locationServiceOn: locSvcOn && perm('locationService', def: true),
      locationGranted: perm('location'),
      locationAlwaysGranted: perm('locationAlways'),
      notificationGranted: perm('notification'),
      microphoneGranted: perm('microphone'),
      bluetoothGranted: perm('bluetooth'),
      batteryExempt: perm('battery'),
      bgRestricted: quick['bgRestricted'] == true,
      dataSaverRestricted: quick['dataSaverRestricted'] == true,
      smsCapable: info.hasTelephony,
      smsGranted: perm('sms', def: true),
      smsDefaultSimSet: quick['smsDefaultSimSet'] != false,
      fullScreenAllowed: perm('fullScreen', def: true),
    );
  }

  /// v3.62 QA: when the rider was just shown the phone checks and chose "Continue anyway", the start flow does not
  /// open the full Safety health page as a second gate (same checks, asked twice).
  static DateTime? _acknowledgedAt;
  static DateTime Function() clock = DateTime.now;

  static bool _acknowledged(bool ok) {
    if (ok) _acknowledgedAt = clock();
    return ok;
  }

  /// True for 2 minutes after the rider went on past the checks sheet.
  static bool get acknowledgedRecently {
    final at = _acknowledgedAt;
    return at != null && clock().difference(at) < const Duration(minutes: 2);
  }

  @visibleForTesting
  static void markAcknowledgedForTest(DateTime? at) => _acknowledgedAt = at;

  /// v3.62 fix C: the rider went on past the one "Ready to ride" screen (which listed these checks): a later call of
  /// [ensure] within 2 minutes (the offline solo fallback) asks only when a required check blocks the ride.
  static void markAcknowledged() => _acknowledged(true);

  /// One fix of the checks sheet (also the "Ready to ride" screen's red / amber phone lines). [setRerunOnResume] is
  /// told before the app leaves for a settings page, so the caller re-reads on its return.
  static Future<void> applyFix(
    BuildContext context,
    String fixKey, {
    String manufacturer = '',
    String brand = '',
    void Function(bool rerun)? setRerunOnResume,
  }) async {
    switch (fixKey) {
      case 'oemBattery':
        setRerunOnResume?.call(true);
        await OemBatteryGuide.show(context, manufacturer: manufacturer, brand: brand);
      case 'backgroundUse':
      case 'bgRestricted':
        setRerunOnResume?.call(true);
        await SafetyNative.openAppBatterySettings();
      case 'dataSaver':
        setRerunOnResume?.call(true);
        await SafetyNative.openDataSaverSettings();
      case 'locationService':
        setRerunOnResume?.call(true);
        await PermissionsService.request('locationService');
      case 'sms':
        await EmergencyTextsDisclosure.show(context);
      case 'safeFallback':
        final diag = Provider.of<DeviceDiagnosticService?>(context, listen: false);
        if (diag != null) {
          await diag.applyCompatOverride(enableQuirk: DeviceQuirk.disableWakeUpAccel, quirkEnabled: true);
          await diag.applyCompatOverride(enableQuirk: DeviceQuirk.disableBleCodedPhy, quirkEnabled: true);
          await diag.applyCompatOverride(
            enableQuirk: DeviceQuirk.relaxAccelHzThreshold,
            quirkEnabled: true,
            allowWarnOverride: true,
            acknowledgeCheck: 'model_compatibility',
          );
        }
      default:
        setRerunOnResume?.call(fixKey == 'fullScreen' || fixKey == 'battery');
        await PermissionsService.request(fixKey);
    }
  }

  /// v3.62 review (safety): whether the start flow may skip the full Safety health check after "Continue anyway".
  /// Only for a permissions change (the sheet just showed those) and only when none of the items the sheet does not
  /// cover and no rider can waive (emergency contact, SOS alert channel, crash detection) is failing. The first ride,
  /// a changed phone or app version, and any other reason always get the full check.
  static bool maySkipFullCheck({
    required DiagnosticTriggerReason reason,
    required bool acknowledgedRecently,
    required List<String> unwaivableIssues,
  }) =>
      reason == DiagnosticTriggerReason.permissionsChanged && acknowledgedRecently && unwaivableIssues.isEmpty;

  /// v3.62 QA5 (item 7): the gate that is open now; a second call while it runs (two taps, or two steps of the start
  /// flow asking at once) waits for the same answer instead of opening a second sheet.
  static Future<bool>? _inFlight;

  @visibleForTesting
  static void resetForTest() {
    _inFlight = null;
    _acknowledgedAt = null;
  }

  /// Runs BEFORE starting/joining a ride. Returns `true` to proceed or `false` if cancelled/blocked.
  ///
  /// v3.62 QA5 (item 7: "3 phone checks need attention" three times in one start): after "Continue anyway" every
  /// later call within 2 minutes (the planner's Start, joining, the commute...) goes on without the sheet, unless a
  /// required check now blocks the ride.
  static Future<bool> ensure(BuildContext context) {
    final running = _inFlight;
    if (running != null) return running;
    final f = _ensure(context);
    _inFlight = f;
    void done() {
      if (identical(_inFlight, f)) _inFlight = null;
    }

    f.then((_) => done(), onError: (Object _) => done());
    return f;
  }

  static Future<bool> _ensure(BuildContext context) async {
    if (!await PermissionsScreen.ensure(context)) return false;
    if (!context.mounted) return false;

    final report = await inspect(context);
    if (!context.mounted) return false;
    if (!report.hasAnyIssue) return true;
    if (acknowledgedRecently && !report.isHardBlocked) return true;

    if (FeatureFlagsService.on('declutterMerge')) {
      final count = report.unavailableFeatures.length;
      final blocked = report.isHardBlocked;
      final ok = await showAppSheet<bool>(
        context,
        isScrollControlled: true,
        title: 'Safety health',
        builder: (sheetCtx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DsCard(
              key: const Key('compat_compact_status'),
              warning: true,
              onTap: () async {
                await PreRidePhoneCheckScreen.open(sheetCtx);
                if (!sheetCtx.mounted) return;
                final next = await inspect(sheetCtx);
                if (sheetCtx.mounted && !next.hasAnyIssue) {
                  Navigator.of(sheetCtx).pop(true);
                }
              },
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    blocked ? Icons.gpp_maybe_rounded : Icons.health_and_safety_rounded,
                    color: blocked ? AppTheme.sos : AppTheme.warnText,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          blocked
                              ? 'Required safety check needed ($count)'
                              : '$count phone check${count == 1 ? '' : 's'} need attention',
                          style: AppText.label,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tap to open Safety health and review or fix.',
                          style: AppText.caption.copyWith(color: AppTheme.text2),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.health_and_safety_outlined, size: 18),
                    label: const Text('Safety health'),
                    onPressed: () async {
                      await PreRidePhoneCheckScreen.open(sheetCtx);
                      if (!sheetCtx.mounted) return;
                      final next = await inspect(sheetCtx);
                      if (sheetCtx.mounted && !next.hasAnyIssue) {
                        Navigator.of(sheetCtx).pop(true);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DsButton(
                    label: blocked ? 'Fix required first' : 'Continue anyway',
                    tone: blocked ? DsButtonTone.warn : DsButtonTone.brand,
                    onPressed: blocked ? null : () => Navigator.of(sheetCtx).pop(true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.of(sheetCtx).pop(false),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      return _acknowledged(ok == true);
    }

    final ok = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      title: 'Before you start',
      builder: (_) => _PreRideCompatibilitySheet(initialReport: report),
    );
    return _acknowledged(ok == true);
  }
}

class _PreRideCompatibilitySheet extends StatefulWidget {
  final PreRideFeatureReport initialReport;
  const _PreRideCompatibilitySheet({required this.initialReport});

  @override
  State<_PreRideCompatibilitySheet> createState() => _PreRideCompatibilitySheetState();
}

class _PreRideCompatibilitySheetState extends State<_PreRideCompatibilitySheet> with WidgetsBindingObserver {
  late PreRideFeatureReport _report;
  bool _rechecking = false;
  bool _rerunOnResume = false;

  @override
  void initState() {
    super.initState();
    _report = widget.initialReport;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _rerunOnResume && mounted) {
      _rerunOnResume = false;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_rechecking || !mounted) return;
    setState(() => _rechecking = true);
    try {
      final next = await PreRideCompatGate.inspect(context);
      if (!mounted) return;
      setState(() => _report = next);
      if (!next.hasAnyIssue) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _rechecking = false);
    }
  }

  Future<void> _applyFix(String fixKey) async {
    await PreRideCompatGate.applyFix(
      context,
      fixKey,
      manufacturer: _report.device.manufacturer,
      brand: _report.device.brand,
      setRerunOnResume: (v) => _rerunOnResume = v,
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final phone = '${_report.device.manufacturer} ${_report.device.model}'.trim();
    final blocked = _report.isHardBlocked;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_rechecking) const LinearProgressIndicator(minHeight: 2),
          DsCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  blocked ? Icons.gpp_maybe_rounded : Icons.phonelink_setup_rounded,
                  color: blocked ? AppTheme.sos : AppTheme.warnText,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        phone.isEmpty ? 'Phone compatibility check' : phone,
                        style: AppText.label,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        blocked
                            ? 'Required safety setup or device support is missing before this ride can start.'
                            : 'Based on your phone compatibility and settings, these features will be limited or unavailable:',
                        style: AppText.caption.copyWith(color: AppTheme.text2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final item in _report.unavailableFeatures)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DsCard(
                warning: item.willNotWork,
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      item.willNotWork ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
                      size: 20,
                      color: item.willNotWork ? AppTheme.sos : AppTheme.warnText,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.featureName, style: AppText.label),
                          const SizedBox(height: 2),
                          Text(item.impact, style: AppText.caption.copyWith(color: AppTheme.text2)),
                        ],
                      ),
                    ),
                    if (item.fixKey != null)
                      TextButton(
                        onPressed: _rechecking ? null : () => _applyFix(item.fixKey!),
                        child: Text(item.fixLabel ?? 'Fix'),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.health_and_safety_outlined, size: 18),
                  label: const Text('Safety health'),
                  onPressed: () async {
                    await PreRidePhoneCheckScreen.open(context);
                    if (mounted) await _refresh();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DsButton(
                  label: blocked ? 'Fix required first' : 'Continue anyway',
                  tone: blocked ? DsButtonTone.warn : DsButtonTone.brand,
                  onPressed: blocked ? null : () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
