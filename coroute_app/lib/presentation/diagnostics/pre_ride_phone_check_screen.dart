import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/permissions/nearby_permission.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/device_diagnostic_report.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/device_diagnostic_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_service.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import '../../domain/safety/emergency_texts.dart';
import '../../data/services/safety_native.dart';
import '../../data/services/settings_service.dart';
import '../account/edit_profile_screen.dart';
import '../safety/oem_battery_guide.dart';
import '../safety/emergency_texts_disclosure.dart';
import '../safety/mount_check_line.dart';
import '../safety/phone_placement_tile.dart';
import '../safety/safety_drill_screen.dart';

/// Pre-ride phone check: a short checklist (pass / warn / fail) with a one-tap fix for each
/// problem and one plain verdict ("Ready to ride"). Nothing is ever blocked: before a ride
/// "Skip" and "Start the ride" are one tap; a failed safety item asks once to ride anyway.
/// Pops `true` to go on to the ride, `false` (or null) to stay.
class PreRidePhoneCheckScreen extends StatefulWidget {
  final bool autoRun;
  final String? triggerReason;

  /// Opened on the way into a ride (shows Skip / Start the ride). Also true with a [triggerReason].
  final bool beforeRide;

  const PreRidePhoneCheckScreen({
    super.key,
    this.autoRun = true,
    this.triggerReason,
    this.beforeRide = false,
  });

  /// "Safety health": the cockpit tile and the Settings row open this screen (never Settings).
  /// Runs a fresh check at once (the microphone test is skipped during a ride).
  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PreRidePhoneCheckScreen()));

  /// Precise-location purpose key in Info.plist (NSLocationTemporaryUsageDescriptionDictionary).
  static const String precisePurposeKey = 'PreciseRiding';

  @override
  State<PreRidePhoneCheckScreen> createState() => _PreRidePhoneCheckScreenState();
}

class _PreRidePhoneCheckScreenState extends State<PreRidePhoneCheckScreen> with WidgetsBindingObserver {
  DeviceDiagnosticReport? _report;
  bool _isLoading = false;
  bool _isSubmitting = false;
  String? _submissionMessage;
  bool _consentGiven = false;
  String? _fixing;
  bool _rerunOnResume = false;
  bool _showPassed = false;

  bool get _beforeRide => widget.beforeRide || widget.triggerReason != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initAndRun();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from a system settings page: read everything again.
    if (state == AppLifecycleState.resumed && _rerunOnResume && mounted) {
      _rerunOnResume = false;
      _runDiagnostics();
    }
  }

  Future<void> _initAndRun() async {
    final service = context.read<DeviceDiagnosticService>();
    final cached = await service.loadCachedReport();
    if (!mounted) return;
    if (cached != null) setState(() => _report = cached);
    if (widget.autoRun || cached == null) await _runDiagnostics();
  }

  Future<void> _runDiagnostics() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _submissionMessage = null;
    });
    try {
      final auth = context.read<AuthService?>();
      final service = context.read<DeviceDiagnosticService>();
      // Never take the microphone from the intercom while a ride is open.
      final inRide = context.read<ConvoyService?>()?.activeConvoy != null;
      final report = await service.runFullDiagnostic(
        riderId: auth?.currentUserId,
        riderEmail: auth?.currentUserEmail,
        micTest: !inRide,
        // v3.57.4: someone outside the ride must be reachable by the SOS / crash text.
        checkEmergencyContact: auth != null,
        emergencyContact: auth?.emergencyContact,
        emergencyContactName: auth?.emergencyContactName,
        ownPhone: auth?.phone,
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('The check could not finish. Try again. ($e)'), backgroundColor: AppTheme.sos),
      );
    }
  }

  // ---------------------------------------------------------------- fixes

  static String _fixLabel(String fix) {
    switch (fix) {
      case PhoneCheckFix.locationService:
        return 'Turn on';
      case PhoneCheckFix.crashDetection:
        return 'Turn on';
      case PhoneCheckFix.retry:
        return 'Check again';
      case PhoneCheckFix.oemBattery:
        return 'Show steps';
      case PhoneCheckFix.sound:
        return 'Sound settings';
      case PhoneCheckFix.backgroundUse:
        return 'Battery settings';
      case PhoneCheckFix.dataSaver:
        return 'Allow data';
      case PhoneCheckFix.appSettings:
      case PhoneCheckFix.fullScreen:
      case PhoneCheckFix.notificationChannels:
        return 'Open settings';
      case PhoneCheckFix.emergencyContact:
        return 'Set contact';
      case PhoneCheckFix.safeFallback:
        return 'Safe mode';
      case PhoneCheckFix.compatOverride:
        return 'Override';
      default:
        return 'Allow';
    }
  }

  Future<void> _applyFix(DiagnosticCheckItem item) async {
    final fix = item.fix;
    if (fix == null || _fixing != null || _isLoading) return;
    setState(() => _fixing = item.key);
    var rerunNow = true;
    try {
      switch (fix) {
        case PhoneCheckFix.retry:
          break;
        case PhoneCheckFix.locationService:
          rerunNow = false;
          _rerunOnResume = true;
          await Geolocator.openLocationSettings();
        case PhoneCheckFix.appSettings:
          rerunNow = false;
          _rerunOnResume = true;
          await Geolocator.openAppSettings();
        case PhoneCheckFix.sound:
          rerunNow = false;
          _rerunOnResume = true;
          await SafetyNative.openSoundSettings();
        case PhoneCheckFix.notificationChannels:
          // v3.57.4: "SOS alerts" / "Group alerts" muted in Android settings: the app's notification page.
          rerunNow = false;
          _rerunOnResume = true;
          if (!await SafetyNative.openNotificationSettings()) await Geolocator.openAppSettings();
        case PhoneCheckFix.backgroundUse:
          // The app's battery page ("Allow background usage"), not the app settings root.
          rerunNow = false;
          _rerunOnResume = true;
          if (!await SafetyNative.openAppBatterySettings()) await Geolocator.openAppSettings();
        case PhoneCheckFix.dataSaver:
          rerunNow = false;
          _rerunOnResume = true;
          if (!await SafetyNative.openDataSaverSettings()) await Geolocator.openAppSettings();
        case PhoneCheckFix.locationAlways:
          final go = await _backgroundLocationDisclosure();
          if (!mounted) return;
          if (go) {
            await PermissionsService.request('locationAlways');
          } else {
            rerunNow = false;
          }
        case PhoneCheckFix.preciseLocation:
          await _askPrecise();
        case PhoneCheckFix.oemBattery:
          await OemBatteryGuide.show(context);
        case PhoneCheckFix.emergencyContact:
          // v3.57.4: the profile form holds the emergency contact; the check runs again on return.
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EditProfileScreen()));
        case PhoneCheckFix.crashDetection:
          await Provider.of<SettingsService?>(context, listen: false)?.setCrashDetection(true);
        case PhoneCheckFix.sms:
          // 3.57: the one-screen disclosure, then the system prompt.
          await EmergencyTextsDisclosure.show(context);
        case PhoneCheckFix.nearbyDevices:
          // Shared with the offline mesh and the rescue finder (asked once). Blocked for good: app settings.
          final sdk = (await SafetyNative.deviceInfo()).sdkInt;
          final after = await NearbyPermission.request(sdk: sdk);
          // App settings were opened: read it again when the rider comes back.
          if (after == NearbyAccess.permanentlyDenied) _rerunOnResume = true;
        case PhoneCheckFix.safeFallback:
          rerunNow = await _handleCompatFix(item, safeFallback: true);
        case PhoneCheckFix.compatOverride:
          rerunNow = await _handleCompatFix(item, safeFallback: false);
        default:
          // location, notification, microphone, bluetooth, battery, fullScreen
          await PermissionsService.request(fix);
      }
    } catch (_) {
      // A settings page that does not exist on this phone: the check below shows the state.
    }
    if (!mounted) return;
    setState(() => _fixing = null);
    if (rerunNow) await _runDiagnostics();
  }

  Future<void> _askPrecise() async {
    if (!kIsWeb && Platform.isIOS) {
      await Geolocator.requestTemporaryFullAccuracy(purposeKey: PreRidePhoneCheckScreen.precisePurposeKey);
      return;
    }
    // Android 12+: asking again offers "Precise"; if the rider declined before, open settings.
    await Geolocator.requestPermission();
    if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) {
      _rerunOnResume = true;
      await Geolocator.openAppSettings();
    }
  }

  Future<bool> _handleCompatFix(DiagnosticCheckItem item, {required bool safeFallback}) async {
    final service = context.read<DeviceDiagnosticService>();
    if (!service.localOverride.isCheckOverridable(item.key)) return false;

    final ok = await showAppDialog<bool>(
      context,
      builder: (ctx) => AlertDialog(
        title: Text(safeFallback ? 'Switch to standard safe mode?' : 'Override compatibility check?'),
        content: Text(
          safeFallback
              ? 'CoRoute will use standard motion sensor and Bluetooth modes instead of manufacturer-specific hardware paths, then test again.'
              : 'You are confirming "${item.name}" works on this phone (${item.detail}). Critical permissions and SOS safety checks stay enforced.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(safeFallback ? 'Enable safe mode' : 'Override'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;

    if (safeFallback) {
      await service.applyCompatOverride(
        enableQuirk: DeviceQuirk.disableWakeUpAccel,
        quirkEnabled: true,
        allowWarnOverride: item.key == 'model_compatibility',
        acknowledgeCheck: item.key == 'model_compatibility' ? 'model_compatibility' : null,
      );
      await service.applyCompatOverride(enableQuirk: DeviceQuirk.disableBleCodedPhy, quirkEnabled: true);
      await service.applyCompatOverride(enableQuirk: DeviceQuirk.relaxAccelHzThreshold, quirkEnabled: true);
    } else {
      await service.applyCompatOverride(
        acknowledgeCheck: item.key,
        allowWarnOverride: item.key == 'model_compatibility' ? true : null,
      );
    }
    return true;
  }

  /// Prominent disclosure (Google Play) before asking for "Allow all the time".
  Future<bool> _backgroundLocationDisclosure() async {
    final ok = await showAppDialog<bool>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (ctx) => AlertDialog(
        title: const Text('Location with the screen off'),
        content: const Text(
          'CoRoute collects your location to share your live position with your riding group and to '
          'send it with an SOS or crash alert, even when the app is closed or not in use. '
          'This happens only during an active ride and stops when the ride ends.\n\n'
          'On the next screen, choose "Allow all the time".',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No thanks')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
        ],
      ),
    );
    return ok ?? false;
  }

  // ---------------------------------------------------------------- leaving

  Future<void> _rideAnyway(DeviceDiagnosticReport report) async {
    final fails = report.problems.where((c) => c.verdict == CheckVerdict.fail).toList();
    if (fails.isEmpty) {
      Navigator.pop(context, true);
      return;
    }
    final ok = await showAppDialog<bool>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (ctx) => AlertDialog(
        title: const Text('Ride without these?'),
        content: Text(
          '${fails.map((c) => '- ${c.name}: ${c.detail}').join('\n')}\n\nSome safety features will not work on this ride.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Go back')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ride anyway')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.pop(context, true);
  }

  // ---------------------------------------------------------------- UI

  static Color _verdictColor(CheckVerdict v) {
    switch (v) {
      case CheckVerdict.pass:
        return AppTheme.emeraldSafe;
      case CheckVerdict.warn:
        return AppTheme.warnText;
      case CheckVerdict.fail:
        return AppTheme.sos;
    }
  }

  static IconData _verdictIcon(CheckVerdict v) {
    switch (v) {
      case CheckVerdict.pass:
        return Icons.check_circle_rounded;
      case CheckVerdict.warn:
        return Icons.error_outline_rounded;
      case CheckVerdict.fail:
        return Icons.cancel_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        title: const Text('Safety health', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
        actions: [
          IconButton(
            tooltip: 'Check again',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _isLoading ? null : _runDiagnostics,
          ),
          if (_beforeRide)
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Skip'),
            ),
        ],
      ),
      body: SafeArea(
        child: _isLoading && report == null
            ? _buildRunningState()
            : report == null
                ? _buildEmptyState()
                : _buildReportView(report),
      ),
    );
  }

  Widget _buildRunningState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 48, height: 48, child: CircularProgressIndicator(strokeWidth: 3, color: AppTheme.brand)),
            const SizedBox(height: 20),
            Text('Checking your phone', style: AppText.title),
            const SizedBox(height: 8),
            Text(
              'GPS, sensors, alerts, sound, battery and SOS. About 10 seconds.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: AppTheme.text2),
            ),
            if (_beforeRide) ...[
              const SizedBox(height: 24),
              TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Skip and ride')),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.phonelink_setup_rounded, size: 56, color: AppTheme.brand),
            const SizedBox(height: 16),
            Text('Check your phone before a ride', style: AppText.title, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Makes sure GPS, crash detection, alerts and SOS will work.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: AppTheme.text2),
            ),
            const SizedBox(height: 24),
            DsButton(label: 'Check my phone', onPressed: _runDiagnostics),
          ],
        ),
      ),
    );
  }

  Widget _buildReportView(DeviceDiagnosticReport report) {
    final readiness = report.readiness;
    final problems = report.problems;
    final passed = [
      for (final e in report.categories.entries)
        if (e.key != 'device')
          for (final c in e.value.checks)
            if (c.verdict == CheckVerdict.pass) c,
    ];
    final fails = problems.where((c) => c.verdict == CheckVerdict.fail).length;
    final warns = problems.length - fails;

    final Color col;
    final IconData icon;
    final String headline;
    final String sub;
    switch (readiness) {
      case RideReadiness.ready:
        col = AppTheme.emeraldSafe;
        icon = Icons.verified_rounded;
        headline = 'Ready to ride';
        sub = 'Everything checked out.';
      case RideReadiness.readyWithWarnings:
        col = AppTheme.warnText;
        icon = Icons.verified_outlined;
        headline = 'Ready to ride';
        sub = '$warns ${warns == 1 ? 'thing' : 'things'} could be better. You can fix ${warns == 1 ? 'it' : 'them'} below.';
      case RideReadiness.notReady:
        col = AppTheme.sos;
        icon = Icons.gpp_maybe_rounded;
        headline = fails == 1 ? 'Fix 1 thing before you ride' : 'Fix $fails things before you ride';
        sub = 'Some safety features will not work until then.';
    }

    return Column(
      children: [
        if (_isLoading) LinearProgressIndicator(minHeight: 3, color: AppTheme.brand),
        Expanded(
          child: ListView(
            // Round 7: a readable centred column on tablets / landscape.
            padding: Adaptive.of(context).pagePadding(top: 12, bottom: 16),
            children: [
              if (widget.triggerReason != null) ...[
                Text(widget.triggerReason!, style: AppText.caption.copyWith(color: AppTheme.text2)),
                const SizedBox(height: 10),
              ],
              DsCard(
                borderColor: col,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(icon, color: col, size: 36),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(headline, style: AppText.headline.copyWith(color: col)),
                          const SizedBox(height: 4),
                          Text(sub, style: AppText.body.copyWith(color: AppTheme.text2)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (problems.isNotEmpty) ...[
                DsSectionHeader(fails > 0 ? 'Needs attention' : 'Could be better'),
                const SizedBox(height: 8),
                ...problems.map(_problemRow),
                const SizedBox(height: 12),
              ],
              if ((context.watch<DeviceDiagnosticService?>()?.localOverride.hasAnyOverride ?? false)) ...[
                DsCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, color: AppTheme.brand, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Device compatibility overrides or safe fallback modes are active on this phone.',
                          style: AppText.caption.copyWith(color: AppTheme.text2),
                        ),
                      ),
                      TextButton(
                        onPressed: _isLoading
                            ? null
                            : () async {
                                await context.read<DeviceDiagnosticService>().resetCompatOverrides();
                                await _runDiagnostics();
                              },
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              InkWell(
                onTap: () => setState(() => _showPassed = !_showPassed),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_rounded, color: AppTheme.emeraldSafe, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${passed.length} checks passed', style: AppText.label)),
                      Icon(_showPassed ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppTheme.muted),
                    ],
                  ),
                ),
              ),
              if (_showPassed) ...passed.map(_passRow),
              const SizedBox(height: 8),
              const MountCheckLine(), // 3.55 phone-mount check: where the phone was last ride
              const PhonePlacementTile(), // v3.64 C1: placement-aware crash detection
              const SafetyDrillTile(), // v3.64 C22: monthly practice, nothing is sent
              if (!kIsWeb && Platform.isAndroid) _buildTestText(),
              _buildSubmissionTile(report),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: _beforeRide
              ? DsButton(
                  label: readiness == RideReadiness.notReady ? 'Ride anyway' : 'Start the ride',
                  icon: Icons.two_wheeler_rounded,
                  tone: readiness == RideReadiness.notReady ? DsButtonTone.warn : DsButtonTone.brand,
                  onPressed: _isLoading ? null : () => _rideAnyway(report),
                )
              : DsButton(label: 'Done', onPressed: () => Navigator.pop(context, readiness != RideReadiness.notReady)),
        ),
      ],
    );
  }

  Widget _problemRow(DiagnosticCheckItem c) {
    final v = c.verdict;
    final col = _verdictColor(v);
    final fix = c.fix;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DsCard(
        warning: v == CheckVerdict.warn,
        borderColor: v == CheckVerdict.fail ? col : null,
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(_verdictIcon(v), color: col, size: 22)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.name, style: AppText.label),
                  const SizedBox(height: 2),
                  Text(c.detail, style: AppText.caption.copyWith(color: AppTheme.text2)),
                ],
              ),
            ),
            if (fix != null) ...[
              const SizedBox(width: 8),
              _fixing == c.key
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : TextButton(
                      onPressed: (_fixing != null || _isLoading) ? null : () => _applyFix(c),
                      child: Text(_fixLabel(fix)),
                    ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _passRow(DiagnosticCheckItem c) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_rounded, color: AppTheme.emeraldSafe, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '${c.name}  ', style: AppText.label),
                  TextSpan(text: c.detail, style: AppText.caption.copyWith(color: AppTheme.text2)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _testing = false;

  /// 3.57 "Send a test text": one short text to the first emergency contact, after a confirmation
  /// (never sent by a test alarm or anything else on its own).
  Widget _buildTestText() {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('safety_health_test_text'),
          icon: _testing
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.sms_outlined, size: 18),
          label: const Text('Send a test text to my emergency contact'),
          onPressed: _testing ? null : _sendTestText,
        ),
      ),
    );
  }

  Future<void> _sendTestText() async {
    final auth = context.read<AuthService?>();
    final safety = context.read<SafetyService?>();
    if (safety == null) return;
    final who = (auth?.emergencyContactName ?? '').trim();
    final ok = await showAppDialog<bool>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (ctx) => AlertDialog(
        title: const Text('Send a test text?'),
        content: Text(
          'Your phone sends "${EmergencyTexts.test}" to ${who.isEmpty ? 'your emergency contact' : who}. '
          'Normal SMS charges from your carrier apply.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _testing = true);
    var outcome = await safety.sendTestText();
    if (outcome == EmergencyTestOutcome.notAllowed && mounted) {
      if (await EmergencyTextsDisclosure.show(context)) outcome = await safety.sendTestText();
    }
    if (!mounted) return;
    setState(() => _testing = false);
    final String message;
    switch (outcome) {
      case EmergencyTestOutcome.queued:
        message = 'Test text sent from your phone. Ask your contact if it arrived.';
      case EmergencyTestOutcome.noContact:
        message = 'Add an emergency contact first (Profile).';
      case EmergencyTestOutcome.notAllowed:
        message = 'Emergency texts are not allowed, so nothing was sent.';
      case EmergencyTestOutcome.noSim:
        message = 'No SIM is ready. Insert a SIM or turn off airplane mode.';
      case EmergencyTestOutcome.dailyCap:
        message = 'Daily text limit reached. Try again tomorrow.';
      case EmergencyTestOutcome.unavailable:
        message = 'This phone cannot send texts.';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    _runDiagnostics();
  }

  /// Optional: send this report to CoRoute support (explicit consent, data shown first).
  Widget _buildSubmissionTile(DeviceDiagnosticReport report) {
    final isSubmitted = report.lifecycleStatus == DiagnosticLifecycleStatus.submitted;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: Text('Share this report with CoRoute support', style: AppText.label),
        subtitle: Text(
          isSubmitted ? 'Sent.' : 'Optional. Helps us fix problems on your phone model.',
          style: AppText.caption.copyWith(color: AppTheme.text2),
        ),
        children: [
          Text(
            'Sent only if you agree. Never included: IMEI, serial number, contacts, messages, recordings, '
            'passwords or your location trail.',
            style: AppText.caption.copyWith(color: AppTheme.text2),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.data_object_rounded, size: 16),
              label: const Text('See exactly what is sent'),
              onPressed: () => _showInspectDataDialog(report),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _consentGiven || isSubmitted,
            onChanged: isSubmitted ? null : (v) => setState(() => _consentGiven = v ?? false),
            title: Text('I agree to send this report to CoRoute.', style: AppText.caption),
          ),
          if (_submissionMessage != null) ...[
            Text(
              _submissionMessage!,
              style: AppText.caption.copyWith(
                color: _submissionMessage!.startsWith('Could not') ? AppTheme.sos : AppTheme.emeraldSafe,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: _isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_upload_rounded, size: 18),
              label: Text(isSubmitted ? 'Sent' : (_isSubmitting ? 'Sending...' : 'Send report')),
              onPressed: (!isSubmitted && _consentGiven && !_isSubmitting) ? () => _submitReport(report) : null,
            ),
          ),
        ],
      ),
    );
  }

  void _showInspectDataDialog(DeviceDiagnosticReport report) {
    final jsonStr = report.toJsonString(pretty: true);
    showAppDialog<void>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (ctx) => AlertDialog(
        title: const Text('What is sent'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: double.maxFinite,
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: SingleChildScrollView(
            child: SelectableText(jsonStr, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _submitReport(DeviceDiagnosticReport report) async {
    setState(() {
      _isSubmitting = true;
      _submissionMessage = null;
    });
    try {
      final service = context.read<DeviceDiagnosticService>();
      await service.submitReport(report, consentGiven: true);
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submissionMessage = 'Report sent. Thank you.';
        _report = _report?.copyWith(lifecycleStatus: DiagnosticLifecycleStatus.submitted, consentGiven: true);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submissionMessage = 'Could not send the report. Try again later.';
      });
    }
  }
}
