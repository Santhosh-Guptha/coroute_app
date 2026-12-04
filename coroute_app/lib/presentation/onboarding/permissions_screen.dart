import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/device_diagnostic_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_native.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import '../../domain/permissions/permission_ask_guard.dart';
import '../safety/emergency_texts_disclosure.dart';
import '../safety/oem_battery_guide.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart';

// v3.62 wave 6: the Perm_* layout lives in a part file so it shares this State (same requests, timers and gate).
part 'permissions_v362.dart';

/// Explains each permission and device setting, auto-checks status on return or state
/// changes, supports fast batch-granting of mandatory items, and previews device
/// compatibility impacts right before a ride starts.
class PermissionsScreen extends StatefulWidget {
  /// When true the screen pops with `true` once all mandatory permissions/settings are granted.
  final bool gate;

  /// v3.62 permissions QA fix, tests only: the status list, the ask and the settings page (defaults: [PermissionsService]).
  final Future<List<PermissionItem>> Function()? loadStatus;
  final Future<bool> Function(String key)? requestPermission;
  final Future<void> Function(String key)? openSettings;
  const PermissionsScreen({super.key, this.gate = false, this.loadStatus, this.requestPermission, this.openSettings});

  static bool _isEnsuring = false;

  // v3.60.0 review (owner, 2 Dec 2026: "enhance the permissions screen, latest user experience; fewer
  // words"): short labels, a progress line, what is missing first. The reasons (Play prominent disclosures,
  // e.g. background location) are NOT shortened and stay fully visible before each system prompt.
  static const String allSetLine = 'All set. Used only during rides.';
  static String neededLine(int n) => '$n ${n == 1 ? 'item' : 'items'} needed before you ride';
  static String progressLine(int ready, int total) => '$ready of $total ready';
  static String allowAllLabel(int n) => 'Allow all needed ($n)';
  static const String askingLabel = 'Asking...';
  // v3.62 permissions QA fix: Android will not ask again, so the row's one action opens the settings page.
  static const String openSettingsLabel = 'Open settings';
  static const String neededSection = 'Needed to ride';
  static const String recommendedSection = 'Recommended';
  static const String neededChip = 'Needed';
  static const String recommendedChip = 'Recommended';
  static const String allowLabel = 'Allow';
  static const String turnOnLabel = 'Turn on';
  static const String fixLabel = 'Fix it'; // a restriction to lift (background use blocked)
  static const String phoneStepsLabel = 'Phone steps';
  static const String continueBlockedLabel = 'Allow the needed items first';

  /// What is missing comes first; the order inside each group stays as the service gives it.
  @visibleForTesting
  static List<PermissionItem> missingFirst(List<PermissionItem> items) =>
      [...items.where((p) => !p.granted), ...items.where((p) => p.granted)];

  /// Shows the screen if mandatory permissions or critical OS settings are missing.
  /// Returns true when the caller may continue.
  static Future<bool> ensure(BuildContext context) async {
    if (await PermissionsService.coreGranted()) {
      await PermissionsService.markIntroShown();
      return true;
    }
    if (!context.mounted) return false;
    if (_isEnsuring) return false;
    _isEnsuring = true;
    try {
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const PermissionsScreen(gate: true)),
      );
      return ok == true;
    } finally {
      _isEnsuring = false;
    }
  }

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  List<PermissionItem> _items = const [];
  PreRideFeatureReport? _compatReport;
  String _deviceLabel = '';
  String _canonicalOem = CanonicalOem.other;
  bool _initialLoading = true;
  bool _refreshing = false;
  bool _isRequesting = false;
  bool _isGrantingAll = false;
  bool _isContinuing = false;
  bool _autoCompleted = false;
  Timer? _autoCheckTimer;
  // v3.62 wave 6 guided flow (redesignV362): 0 welcome, 1 a step, 2 done; which step; the step Android said no to.
  int _v362Stage = 0;
  int _v362Index = 0;
  String? _v362OutcomeKey;
  // v3.62 permissions QA fix: the ask that is running (ends on the first of answer / no dialog / came back / cap),
  // the key it is for, keys where no dialog showed and the item stayed off, and the refresh in flight.
  PermissionAskGuard? _askGuard;
  String? _askingKey;
  final Set<String> _noDialogKeys = <String>{};
  Future<void>? _refreshInFlight;
  static const Duration _platformWait = Duration(seconds: 4);
  static const Set<String> _dialogKeys = {'location', 'locationAlways', 'notification', 'microphone', 'bluetooth'};

  Future<List<PermissionItem>> Function() get _loadStatus => widget.loadStatus ?? PermissionsService.status;
  Future<bool> _ask(String key) =>
      (widget.requestPermission ?? (k) => PermissionsService.request(k, openSettingsWhenBlocked: false))(key);

  /// The service's items with the screen's own "no dialog showed" finding folded into [PermissionItem.blocked].
  List<PermissionItem> _withBlocked(List<PermissionItem> items) => [
        for (final p in items)
          if (!p.granted && !p.blocked && _noDialogKeys.contains(p.key)) p.copyWith(blocked: true) else p,
      ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    _autoCheckTimer?.cancel();
    _autoCheckTimer = null;
    _askGuard?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Immediate fast re-check when coming back from Android Settings dialogs.
    // v3.62 permissions QA fix: the running ask also learns that the app left (a dialog or settings page showed) and
    // came back, so it ends even when the plugin never answers.
    switch (state) {
      case AppLifecycleState.resumed:
        _askGuard?.appResumed();
        _refresh(silent: true);
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _askGuard?.appLeft();
      case AppLifecycleState.detached:
        break;
    }
  }

  void _syncAutoTimer(bool requiredOk) {
    if (requiredOk) {
      _autoCheckTimer?.cancel();
      _autoCheckTimer = null;
      return;
    }
    _autoCheckTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted && !_isRequesting && !_isGrantingAll) {
        _refresh(silent: true);
      }
    });
  }

  /// v3.62 permissions QA fix: a caller that comes while a refresh runs waits for that one (it used to return at
  /// once, before the new status was read), and every platform call below has a time limit, so a refresh always ends
  /// and the latch can never stick.
  Future<void> _refresh({bool silent = false}) {
    final running = _refreshInFlight;
    if (running != null) return running;
    final f = _refreshNow(silent: silent).timeout(const Duration(seconds: 10), onTimeout: () {}).catchError((Object _) {});
    _refreshInFlight = f;
    return f.whenComplete(() {
      if (identical(_refreshInFlight, f)) _refreshInFlight = null;
    });
  }

  Future<void> _refreshNow({bool silent = false}) async {
    _refreshing = true;
    if (mounted && !silent && _items.isNotEmpty) {
      setState(() {});
    }
    try {
      final diag = Provider.of<DeviceDiagnosticService?>(context, listen: false);
      final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
      Future<T> limit<T>(Future<T> f, T fallback) => f.timeout(_platformWait, onTimeout: () => fallback).catchError((Object _) => fallback);
      final results = await Future.wait([
        limit<List<PermissionItem>>(_loadStatus(), _items),
        limit(SafetyNative.deviceInfo(), DeviceSafetyInfo.unknown),
        android ? limit(SafetyNative.quickState(), const <String, dynamic>{}) : Future.value(const <String, dynamic>{}),
        !kIsWeb && (Platform.isAndroid || Platform.isIOS) ? limit(Geolocator.isLocationServiceEnabled(), true) : Future.value(true),
      ]);
      if (!mounted) return;

      final items = _withBlocked(results[0] as List<PermissionItem>);
      final info = results[1] as DeviceSafetyInfo;
      final quick = results[2] as Map<String, dynamic>;
      final locServiceOn = results[3] as bool;

      if (diag != null) await limit<void>(diag.loadCompatState(), null);
      if (!mounted) return;

      bool grantedFor(String key, {bool def = true}) {
        for (final p in items) {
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
      final report = DeviceCompatFeatureAdvisor.assess(
        device: snapshot,
        compatEval: eval,
        locationServiceOn: locServiceOn && grantedFor('locationService', def: true),
        locationGranted: grantedFor('location'),
        locationAlwaysGranted: grantedFor('locationAlways'),
        notificationGranted: grantedFor('notification'),
        microphoneGranted: grantedFor('microphone'),
        bluetoothGranted: grantedFor('bluetooth'),
        batteryExempt: grantedFor('battery'),
        bgRestricted: quick['bgRestricted'] == true,
        dataSaverRestricted: quick['dataSaverRestricted'] == true,
        smsCapable: info.hasTelephony,
        smsGranted: grantedFor('sms', def: true),
        smsDefaultSimSet: quick['smsDefaultSimSet'] != false,
        fullScreenAllowed: grantedFor('fullScreen', def: true),
      );

      final requiredOk = items.where((p) => p.required).every((p) => p.granted);
      _syncAutoTimer(requiredOk);

      setState(() {
        _items = items;
        _compatReport = report;
        _deviceLabel = '${info.manufacturer} ${info.model}'.trim();
        _canonicalOem = CanonicalOem.resolve(manufacturer: info.manufacturer, brand: info.brand);
        _initialLoading = false;
      });
      _v362AfterRefresh();

      if (widget.gate && requiredOk && !_autoCompleted && !silent) {
        await _completeGate();
      } else if (widget.gate && requiredOk && !_autoCompleted && _isRequesting == false) {
        // Also auto-advance after an OS settings return or periodic auto-check once mandatory items turn green.
        await _completeGate();
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _completeGate() async {
    if (_autoCompleted || _isContinuing || !mounted) return;
    _autoCompleted = true;
    _autoCheckTimer?.cancel();
    _autoCheckTimer = null;
    setState(() => _isContinuing = true);
    try {
      await PermissionsService.markIntroShown();
      if (mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _isContinuing = false);
    }
  }

  /// v3.62 permissions QA fix: one guarded ask. Never awaits the bare plugin future (it can stay open for good); ends
  /// on the first of answer / no dialog / came back / 60 s cap, then the real status is read again. When no dialog
  /// showed and the item is still off, the row offers "Open settings".
  Future<void> _askOne(PermissionItem p) async {
    if (!mounted) return;
    final sms = p.key == 'sms';
    // The emergency texts disclosure is an in-app page the rider reads first: no "no dialog" limit for it.
    final guard = _askGuard = PermissionAskGuard(noDialogAfter: sms ? null : const Duration(seconds: 3));
    setState(() => _askingKey = p.key);
    final end = await guard.run(() => sms && widget.requestPermission == null ? EmergencyTextsDisclosure.show(context) : _ask(p.key));
    if (identical(_askGuard, guard)) _askGuard = null;
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    final now = _items.where((x) => x.key == p.key).firstOrNull;
    final granted = now?.granted ?? true;
    // Only the runtime-dialog keys: the settings-page keys (Turn on, Fix it, battery, lock screen) start a page and
    // answer at once, before Android pauses the app, so "no dialog" says nothing about them.
    if (_dialogKeys.contains(p.key) && PermissionAskGuard.looksBlocked(end, leftApp: guard.leftApp, granted: granted)) {
      _noDialogKeys.add(p.key);
      setState(() => _items = _withBlocked(_items));
    }
  }

  Future<void> _request(PermissionItem p) async {
    if (_isRequesting || _isGrantingAll) return;
    // v3.62 permissions QA fix: Android will not ask again; the row's action opens the settings page instead.
    if (p.blocked) return _openSettings(p);
    setState(() => _isRequesting = true);
    try {
      await _askOne(p);
    } finally {
      _isRequesting = false;
      _askingKey = null;
      if (mounted) setState(() {});
    }
  }

  /// "Open settings" for a blocked item; the status is read again now and when the rider comes back (resume).
  Future<void> _openSettings(PermissionItem p) async {
    await (widget.openSettings ?? PermissionsService.openSettingsFor)(p.key);
    if (mounted) await _refresh(silent: true);
  }

  Future<void> _grantAllRequired() async {
    if (_isGrantingAll || _isRequesting) return;
    setState(() => _isGrantingAll = true);
    try {
      // v3.62 permissions QA fix: one guarded ask per missing needed item (it was the service's unguarded loop, which
      // could hang on any one of them). Blocked items are skipped: they need the settings page.
      for (final p in _items.where((x) => x.required && !x.granted && !x.blocked).toList()) {
        if (!mounted) return;
        final still = _items.where((x) => x.key == p.key).firstOrNull;
        if (still == null || still.granted || still.blocked) continue;
        await _askOne(still);
      }
      if (mounted) await _refresh();
    } finally {
      _askingKey = null;
      if (mounted) setState(() => _isGrantingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 6 (boards Perm_*): the new layout while redesignV362 is on; the v3.61 list below is unchanged.
    if (osV362On(context)) return _buildV362(context);
    final requiredItems = PermissionsScreen.missingFirst(_items.where((p) => p.required).toList());
    final optionalItems = PermissionsScreen.missingFirst(_items.where((p) => !p.required).toList());
    final readyCount = _items.where((p) => p.granted).length;
    final missingRequired = requiredItems.where((p) => !p.granted).toList();
    final requiredOk = missingRequired.isEmpty;
    final showOemShortcut =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && CanonicalOem.aggressiveBackgroundFamilies.contains(_canonicalOem);
    final impacted = _compatReport?.unavailableFeatures ?? const <FeatureCompatIssue>[];

    return Scaffold(
      backgroundColor: AppTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: LoadingState(
              loading: _initialLoading && _items.isEmpty,
              hasData: _items.isNotEmpty || !_initialLoading,
              child: ListView(
                padding: dsScreenPadding,
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  DsScreenHeader(
                    title: 'Permissions',
                    subtitle: requiredOk ? PermissionsScreen.allSetLine : PermissionsScreen.neededLine(missingRequired.length),
                    // v3.62 QA5 (B1): the start flow's gate has a back arrow too (back = the ride does not start, same as Android Back).
                    onBack: () => Navigator.maybePop(context),
                  ),
                  const SizedBox(height: Space.s12),
                  // v3.60.0 review: how far along at a glance (the bar also moves while checking).
                  if (_items.isNotEmpty)
                    Semantics(
                      key: const ValueKey('permissions_progress'),
                      label: PermissionsScreen.progressLine(readyCount, _items.length),
                      excludeSemantics: true,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(PermissionsScreen.progressLine(readyCount, _items.length), style: AppText.label.copyWith(color: AppTheme.text2)),
                        const SizedBox(height: Space.s8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.sm),
                          child: LinearProgressIndicator(
                            minHeight: 6,
                            value: _refreshing ? null : readyCount / _items.length,
                            backgroundColor: AppTheme.soft,
                            color: requiredOk ? AppTheme.success : AppTheme.primary,
                          ),
                        ),
                      ]),
                    )
                  else if (_refreshing)
                    const LinearProgressIndicator(minHeight: 2),
                  if (missingRequired.isNotEmpty) ...[
                    const SizedBox(height: Space.s12),
                    DsButton(
                      label: _isGrantingAll ? PermissionsScreen.askingLabel : PermissionsScreen.allowAllLabel(missingRequired.length),
                      icon: Icons.verified_user_rounded,
                      onPressed: _isGrantingAll ? null : _grantAllRequired,
                    ),
                  ],
                  if (impacted.isNotEmpty) ...[
                    const SizedBox(height: Space.s16),
                    DsCard(
                      warning: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.devices_rounded, size: 18, color: AppTheme.warnText),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _deviceLabel.isEmpty
                                      ? 'Device compatibility summary'
                                      : 'On $_deviceLabel',
                                  style: AppText.label.copyWith(color: AppTheme.warnText),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          for (final f in impacted.take(4))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '• ${f.featureName}: ${f.impact}',
                                style: AppText.caption.copyWith(color: AppTheme.text2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (requiredItems.isNotEmpty) ...[
                    const SizedBox(height: Space.s16),
                    DsSectionHeader(PermissionsScreen.neededSection),
                    const SizedBox(height: Space.s8),
                    for (final p in requiredItems)
                      PermissionRow(
                        item: p,
                        onAllow: () => _request(p),
                        asking: _askingKey == p.key,
                        enabled: !_isRequesting && !_isGrantingAll,
                      ),
                  ],
                  if (optionalItems.isNotEmpty) ...[
                    const SizedBox(height: Space.s16),
                    DsSectionHeader(PermissionsScreen.recommendedSection),
                    const SizedBox(height: Space.s8),
                    for (final p in optionalItems)
                      PermissionRow(
                        item: p,
                        onAllow: () => _request(p),
                        asking: _askingKey == p.key,
                        enabled: !_isRequesting && !_isGrantingAll,
                        secondaryLabel: (p.key == 'battery' && !p.granted && showOemShortcut) ? PermissionsScreen.phoneStepsLabel : null,
                        onSecondary: (p.key == 'battery' && !p.granted && showOemShortcut)
                            ? () async {
                                await OemBatteryGuide.show(context);
                                await _refresh();
                              }
                            : null,
                      ),
                  ],
                  const SizedBox(height: Space.s12),
                  if (widget.gate)
                    DsButton(
                      label: requiredOk ? 'Continue' : PermissionsScreen.continueBlockedLabel,
                      onPressed: (requiredOk && !_isContinuing) ? _completeGate : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One permission: icon, name, status chip, the reason (in full) and one action.
/// v3.60.0 review: public so its layout is tested at large text sizes (the screen lists nothing on a test host).
class PermissionRow extends StatelessWidget {
  final PermissionItem item;
  final VoidCallback onAllow;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// v3.62 permissions QA fix: this row's ask is running ("Asking..."); [enabled] false while any ask runs.
  final bool asking;
  final bool enabled;
  const PermissionRow({
    super.key,
    required this.item,
    required this.onAllow,
    this.secondaryLabel,
    this.onSecondary,
    this.asking = false,
    this.enabled = true,
  });

  /// One outline icon per permission, so the list reads at a glance.
  static IconData iconFor(String key) => switch (key) {
        'locationService' => Icons.gps_fixed_rounded,
        'location' => Icons.location_on_outlined,
        'locationAlways' => Icons.my_location_outlined,
        'bgRestricted' => Icons.battery_alert_outlined,
        'microphone' => Icons.mic_none_outlined,
        'bluetooth' => Icons.bluetooth_outlined,
        'notification' => Icons.notifications_none_outlined,
        'battery' => Icons.battery_std_outlined,
        'fullScreen' => Icons.lock_open_outlined,
        'sms' => Icons.sms_outlined,
        _ => Icons.shield_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final p = item;
    final statusText = p.granted ? 'Allowed' : (p.required ? PermissionsScreen.neededChip : PermissionsScreen.recommendedChip);
    final attention = !p.granted && p.required;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: DsCard(
        warning: attention,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.granted ? AppTheme.primarySoft : (attention ? AppTheme.warnTint : AppTheme.soft),
                shape: BoxShape.circle,
              ),
              child: Icon(iconFor(p.key), size: 22, color: p.granted ? AppTheme.primary : (attention ? AppTheme.warnText : AppTheme.muted)),
            ),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15))),
                      const SizedBox(width: 8),
                      if (p.granted)
                        Icon(Icons.check_circle_outline_rounded, size: 22, color: AppTheme.success, semanticLabel: statusText)
                      else
                        DsChip(statusText, warning: attention, color: attention ? null : AppTheme.muted, background: attention ? null : AppTheme.soft),
                    ],
                  ),
                  if (!p.granted) ...[
                    const SizedBox(height: Space.s4),
                    Text(p.reason, style: AppText.label),
                    const SizedBox(height: Space.s12),
                    Wrap(
                      spacing: Space.s8,
                      runSpacing: Space.s8,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 120, maxWidth: 200),
                          child: DsButton(
                            key: ValueKey('permission_action_${p.key}'),
                            label: asking
                                ? PermissionsScreen.askingLabel
                                : p.blocked
                                    ? PermissionsScreen.openSettingsLabel
                                    : switch (p.key) {
                                        'locationService' => PermissionsScreen.turnOnLabel,
                                        'bgRestricted' => PermissionsScreen.fixLabel,
                                        _ => PermissionsScreen.allowLabel,
                                      },
                            height: 48,
                            fontSize: 15,
                            onPressed: (asking || !enabled) ? null : onAllow,
                          ),
                        ),
                        if (secondaryLabel != null && onSecondary != null)
                          OutlinedButton(
                            onPressed: onSecondary,
                            style: OutlinedButton.styleFrom(minimumSize: const Size(110, 44)),
                            child: Text(secondaryLabel!),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
