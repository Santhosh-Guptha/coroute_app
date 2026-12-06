import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/device_diagnostic_report.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/device_diagnostic_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/garage_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/settings_service.dart';
import '../../domain/diagnostics/device_compatibility.dart';
import '../../domain/ride/ride_ready.dart';
import '../account/edit_profile_screen.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import '../diagnostics/pre_ride_compat_gate.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../garage/complete_bike_sheet.dart';
import '../onboarding/permissions_screen.dart';
import '../ride/network_consent_sheet.dart';
import '../widgets/pre_ride_checklist_sheet.dart' show PreRideChecklist;

/// v3.62 negative-scenario fix C (QA: up to five gates in a row before a ride; riders gave up or tapped through):
/// one "Ready to ride" screen before a ride starts, behind `redesignV362`. It reuses the old checks (permissions,
/// phone compatibility, the full Safety health check for a first ride / changed phone, the non-waivable safety items,
/// bike details, "Riders helping riders", the checklist) and lists what is pending: safety first, then optional
/// lines, one Start. Nothing pending: no screen at all. What may stop a ride is unchanged ([RideReadyPlan]).
/// With the switch off every caller runs its old gates ([run]'s `legacy`).
class RideReadyGate {
  RideReadyGate._();

  static bool get enabled => FeatureFlagsService.on(FeatureFlagsService.redesignV362Flag);

  /// The one entry for the start flows: the Ready screen with the switch on, else the caller's old gates unchanged.
  static Future<BikeGateResult> run(
    BuildContext context, {
    bool allowPillion = false,
    required Future<BikeGateResult> Function() legacy,
  }) =>
      enabled ? ensure(context, allowPillion: allowPillion) : legacy();

  static DateTime? _ackAt;
  static DateTime Function() clock = DateTime.now;
  static Future<BikeGateResult>? _inFlight;

  /// Tests: the facts instead of reading the phone.
  @visibleForTesting
  static Future<RideReadyFacts> Function(BuildContext context)? collectOverride;

  @visibleForTesting
  static void resetForTest() {
    _ackAt = null;
    _inFlight = null;
    collectOverride = null;
    clock = DateTime.now;
  }

  @visibleForTesting
  static void markAcknowledgedForTest(DateTime? at) => _ackAt = at;

  static bool get acknowledgedRecently {
    final at = _ackAt;
    return at != null && clock().difference(at) < const Duration(minutes: 2);
  }

  static void _markAcknowledged() {
    _ackAt = clock();
    PreRideCompatGate.markAcknowledged();
  }

  /// Before a ride starts (or a ride is joined). [BikeGateResult.cancelled] = the rider went back.
  /// [notes]: info for this ride (after dark, weather) from a review the start skipped; optional lines on the screen,
  /// or one short start note when the screen does not open (never opens it by itself, never blocks).
  static Future<BikeGateResult> ensure(BuildContext context, {bool allowPillion = false, Future<List<String>>? notes}) {
    final running = _inFlight;
    if (running != null) return running;
    final f = _ensure(context, allowPillion: allowPillion, notes: notes);
    _inFlight = f;
    void done() {
      if (identical(_inFlight, f)) _inFlight = null;
    }

    f.then((_) => done(), onError: (Object _) => done());
    return f;
  }

  /// Shows [notes] as one short note once they arrive (the root messenger outlives the start's navigation).
  static void _noteLater(ScaffoldMessengerState? messenger, Future<List<String>>? notes, RideReadyNotesHandoff handoff) {
    if (notes == null || messenger == null) return;
    notes.then((n) {
      if (handoff.shown) return;
      final text = RideReadyPlan.startNote(n);
      if (text == null) return;
      handoff.shown = true;
      messenger.showSnackBar(SnackBar(key: const Key('ready_start_note'), content: Text(text), duration: const Duration(seconds: 6)));
    }).catchError((Object _) {});
  }

  static Future<BikeGateResult> _ensure(BuildContext context, {required bool allowPillion, Future<List<String>>? notes}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final handoff = RideReadyNotesHandoff();
    final pillionAccount = context.read<AuthService?>()?.isPillion ?? false;
    final goOn = pillionAccount ? BikeGateResult.pillion : BikeGateResult.rider;
    final facts = await collect(context);
    if (!context.mounted) return BikeGateResult.cancelled;
    final items = RideReadyPlan.items(facts);
    // Nothing pending: no screen (and nothing marked: only a rider who saw the lines went on past them). Gone on past
    // the screen in the last 2 minutes: again only while nothing blocks and no safety item needs naming (a crash
    // detection turned off since then still opens the screen, like the full-check skip rule).
    if (!RideReadyPlan.needsScreen(items) ||
        (acknowledgedRecently && !facts.phoneCheckRunning && RideReadyPlan.canStart(items) && RideReadyPlan.toAcknowledge(items).isEmpty)) {
      _noteLater(messenger, notes, handoff);
      return goOn;
    }
    final r = await Navigator.of(context).push<BikeGateResult>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/ride/ready'),
        builder: (_) => RideReadyScreen(facts: facts, allowPillion: allowPillion, pillionAccount: pillionAccount, notes: notes, notesHandoff: handoff),
      ),
    );
    final result = r ?? BikeGateResult.cancelled;
    // Started before the notes arrived on the screen: they come as the start note instead.
    if (result != BikeGateResult.cancelled) _noteLater(messenger, notes, handoff);
    return result;
  }

  /// Reads every check once (the slow full phone check is only flagged here; the screen runs it).
  static Future<RideReadyFacts> collect(BuildContext context) async {
    final override = collectOverride;
    if (override != null) return override(context);
    final auth = context.read<AuthService?>();
    final settings = context.read<SettingsService?>();
    final convoys = context.read<ConvoyService?>();
    final diag = context.read<DeviceDiagnosticService?>();
    final needsProfile = auth != null && !auth.isProfileComplete && !auth.isMasterAdmin;
    bool permissionsMissing;
    try {
      permissionsMissing = !await PermissionsService.coreGranted();
    } catch (_) {
      permissionsMissing = true; // fails closed, like the permissions page
    }
    if (!context.mounted) return const RideReadyFacts();
    PreRideFeatureReport? compat;
    try {
      compat = await PreRideCompatGate.inspect(context);
      _maker = compat.device.manufacturer;
      _brand = compat.device.brand;
    } catch (_) {}
    var due = false;
    var unwaivable = const <String>[];
    if (diag != null) {
      try {
        due = (await diag.checkShouldRunDiagnostic()).shouldRun;
      } catch (_) {
        due = true;
      }
      unwaivable = await diag.readUnwaivableSafetyIssues(emergencyContact: auth?.emergencyContact, ownPhone: auth?.phone);
    }
    var bike = false;
    if (!(auth?.isPillion ?? false) && context.mounted) {
      try {
        bike = await BikeGate.needsDetails(context);
      } catch (_) {}
    }
    final checklist = !await PreRideChecklist.skipActive();
    final level = convoys?.currentBatteryLevel;
    final low = level != null && level > 0 && !(convoys?.isCharging ?? false) && level < AppConstants.lowBatteryPercent;
    return RideReadyFacts(
      needsProfile: needsProfile,
      permissionsMissing: permissionsMissing,
      // A model block is its own red line; a required setting is a red phone line with its fix (compatProblems).
      phoneBlocked: compat?.compatEval.isBlocked ?? false,
      phoneCheckRunning: due,
      phoneProblems: compatProblems(compat),
      unwaivable: unwaivable,
      bikeIncomplete: bike,
      consentDue: NetworkConsentSheet.due(settings, auth),
      checklistDue: checklist,
      lowBattery: low ? level : null,
    );
  }

  static List<ReadyPhoneProblem> compatProblems(PreRideFeatureReport? r) => [
        for (final i in r?.unavailableFeatures ?? const <FeatureCompatIssue>[])
          ReadyPhoneProblem(
            key: i.featureKey,
            name: i.featureName,
            detail: i.impact,
            serious: i.willNotWork,
            blocking: i.mandatory,
            fixKey: i.fixKey,
          ),
      ];

  /// The phone of the last quick check (the battery steps of its maker).
  static String _maker = '';
  static String _brand = '';

  /// The full check's problems, then the quick check's that it does not already name.
  static List<ReadyPhoneProblem> mergeProblems(DeviceDiagnosticReport full, List<ReadyPhoneProblem> quick) {
    final fromFull = [
      for (final c in full.problems)
        ReadyPhoneProblem(key: c.key, name: c.name, detail: c.detail, serious: c.verdict == CheckVerdict.fail),
    ];
    final keys = {for (final p in fromFull) p.key};
    final names = {for (final p in fromFull) p.name.toLowerCase()};
    return [
      ...fromFull,
      // A required setting of the quick check always stays (it is what blocks the start).
      for (final q in quick)
        if (q.blocking || (!keys.contains(q.key) && !names.contains(q.name.toLowerCase()))) q,
    ];
  }
}

/// Whether the ride notes were shown (on the screen or as the start note), so they show once.
class RideReadyNotesHandoff {
  bool shown = false;
}

class RideReadyScreen extends StatefulWidget {
  final RideReadyFacts facts;
  final bool allowPillion;
  final bool pillionAccount;
  final Future<List<String>>? notes;
  final RideReadyNotesHandoff? notesHandoff;
  const RideReadyScreen({super.key, required this.facts, this.allowPillion = false, this.pillionAccount = false, this.notes, this.notesHandoff});

  static const String title = 'Ready to ride';
  static const String startLabel = 'Start ride';
  static const String blockedNote = 'Fix the red items to start.';
  static const String optionalNote = 'Optional. Skip any of these.';
  static const String askTitle = 'Ride without these?';
  static const String askBody = 'Some safety features will not work on this ride.';

  @override
  State<RideReadyScreen> createState() => _RideReadyScreenState();
}

class _RideReadyScreenState extends State<RideReadyScreen> with WidgetsBindingObserver {
  late RideReadyFacts _facts = widget.facts;
  DeviceDiagnosticReport? _full;
  BikeGateResult? _bike;
  bool _consentOpened = false;
  bool _checklistOpened = false;
  String? _busy;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.notes?.then((n) {
      if (!mounted || n.isEmpty) return;
      widget.notesHandoff?.shown = true;
      setState(() => _facts = _facts.copyWith(tripNotes: n));
    }).catchError((Object _) {});
    if (_facts.phoneCheckRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runPhoneCheck();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from a system settings page: read the checks again.
    if (state == AppLifecycleState.resumed && mounted) _refresh();
  }

  /// The full Safety health check (first ride, changed phone or app, permissions changed) runs here, inline, instead
  /// of as a second page; its problems become lines. The service marks it done, as the Safety health page does.
  Future<void> _runPhoneCheck() async {
    final diag = context.read<DeviceDiagnosticService?>();
    if (diag == null) {
      setState(() => _facts = _facts.copyWith(phoneCheckRunning: false));
      return;
    }
    final auth = context.read<AuthService?>();
    final inRide = context.read<ConvoyService?>()?.activeConvoy != null;
    try {
      final report = await diag.runFullDiagnostic(
        riderId: auth?.currentUserId,
        riderEmail: auth?.currentUserEmail,
        micTest: !inRide,
        checkEmergencyContact: auth != null,
        emergencyContact: auth?.emergencyContact,
        emergencyContactName: auth?.emergencyContactName,
        ownPhone: auth?.phone,
      );
      if (!mounted) return;
      setState(() {
        _full = report;
        _facts = _facts.copyWith(phoneCheckRunning: false, phoneProblems: RideReadyGate.mergeProblems(report, _facts.phoneProblems));
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _facts = _facts.copyWith(phoneCheckRunning: false, phoneProblems: [
            ..._facts.phoneProblems,
            const ReadyPhoneProblem(key: 'phone_check', name: 'Phone check did not finish', detail: 'Open Safety health to try again.', serious: true),
          ]));
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final next = await RideReadyGate.collect(context);
      if (!mounted) return;
      final diag = context.read<DeviceDiagnosticService?>();
      // After Safety health ran its own check, its saved report is the newest.
      if (_full != null && diag != null) _full = await diag.loadCachedReport() ?? _full;
      if (!mounted) return;
      setState(() {
        final full = _full;
        _facts = next.copyWith(
          phoneCheckRunning: _facts.phoneCheckRunning,
          phoneProblems: full != null ? RideReadyGate.mergeProblems(full, next.phoneProblems) : next.phoneProblems,
          bikeIncomplete: _bike != null ? false : next.bikeIncomplete,
          checklistDue: _checklistOpened ? false : next.checklistDue,
          consentDue: _consentOpened ? false : next.consentDue,
          tripNotes: _facts.tripNotes,
        );
      });
    } catch (_) {
      // Keep the lines as they are.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _fix(ReadyItem item) async {
    if (_busy != null) return;
    setState(() => _busy = item.key);
    try {
      switch (item.id) {
        case ReadyItemId.profile:
        case ReadyItemId.emergencyContact:
          await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const EditProfileScreen()));
        case ReadyItemId.permissions:
          await PermissionsScreen.ensure(context);
        case ReadyItemId.crashDetection:
          await context.read<SettingsService?>()?.setCrashDetection(true);
        case ReadyItemId.bike:
          final r = await showCompleteBikeSheet(context, garage: GarageService.shared, allowPillion: widget.allowPillion);
          if (r == BikeGateResult.rider || r == BikeGateResult.pillion) _bike = r;
        case ReadyItemId.ridersHelping:
          _consentOpened = true;
          await NetworkConsentSheet.maybeShow(context);
        case ReadyItemId.checklist:
          _checklistOpened = true;
          await PreRideChecklistScreen.open(context, userKey: context.read<AuthService?>()?.currentUserId ?? '');
        case ReadyItemId.phoneProblem:
          // The quick check's own one-tap fix (as on the old checks sheet); else Safety health, which has the rest.
          final fixKey = [for (final p in _facts.phoneProblems) if (item.key == 'ready_phoneProblem_${p.key}') p.fixKey].firstOrNull;
          if (fixKey != null) {
            await PreRideCompatGate.applyFix(context, fixKey, manufacturer: RideReadyGate._maker, brand: RideReadyGate._brand);
          } else {
            await PreRidePhoneCheckScreen.open(context);
          }
        case ReadyItemId.phoneBlocked:
        case ReadyItemId.sosChannel:
        case ReadyItemId.safetyUnreadable:
        case ReadyItemId.phoneCheckRunning:
        case ReadyItemId.battery:
          await PreRidePhoneCheckScreen.open(context);
        case ReadyItemId.tripNote:
          break; // info only
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (mounted) await _refresh();
  }

  Future<void> _start(List<ReadyItem> items) async {
    if (!RideReadyPlan.canStart(items)) return;
    final ask = RideReadyPlan.toAcknowledge(items);
    if (ask.isNotEmpty) {
      final ok = await showAppDialog<bool>(
        context,
        builder: (ctx) => AlertDialog(
          title: const Text(RideReadyScreen.askTitle),
          content: SingleChildScrollView(
            child: Text('${ask.map((i) => '- ${i.title}').join('\n')}\n\n${RideReadyScreen.askBody}'),
          ),
          actions: [
            TextButton(key: const Key('ready_ask_back'), onPressed: () => Navigator.pop(ctx, false), child: const Text('Go back')),
            TextButton(key: const Key('ready_ask_ride'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Ride anyway')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    // Skipping "Riders helping riders" counts like its "Later" (asked again at most a few times).
    if (_facts.consentDue && !_consentOpened) context.read<SettingsService?>()?.bumpNetConsentPrompts();
    RideReadyGate._markAcknowledged();
    Navigator.of(context).pop(_bike ?? (widget.pillionAccount ? BikeGateResult.pillion : BikeGateResult.rider));
  }

  @override
  Widget build(BuildContext context) {
    final items = RideReadyPlan.items(_facts);
    final safety = [for (final i in items) if (i.level != ReadyLevel.optional) i];
    final optional = [for (final i in items) if (i.level == ReadyLevel.optional) i];
    final canStart = RideReadyPlan.canStart(items);
    return Scaffold(
      key: const Key('ride_ready_screen'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    DsScreenHeader(
                      title: RideReadyScreen.title,
                      subtitle: safety.isEmpty ? 'All safety checks are fine.' : 'Safety first, then anything optional.',
                      onBack: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(height: Space.s16),
                    if (safety.isNotEmpty) ...[
                      const DsSectionHeader('Safety'),
                      const SizedBox(height: Space.s8),
                      for (final i in safety) _row(i),
                    ],
                    if (optional.isNotEmpty) ...[
                      const SizedBox(height: Space.s8),
                      const DsSectionHeader('Optional'),
                      const SizedBox(height: 2),
                      Text(RideReadyScreen.optionalNote, style: AppText.caption.copyWith(color: AppTheme.text2)),
                      const SizedBox(height: Space.s8),
                      for (final i in optional) _row(i),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!canStart) ...[
                      Text(RideReadyScreen.blockedNote, key: const Key('ready_blocked_note'), textAlign: TextAlign.center, style: AppText.label.copyWith(color: AppTheme.sos)),
                      const SizedBox(height: Space.s8),
                    ],
                    DsButton(
                      key: const Key('ready_start'),
                      label: RideReadyScreen.startLabel,
                      icon: Icons.two_wheeler_rounded,
                      onPressed: canStart && _busy == null ? () => _start(items) : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(ReadyItem i) {
    final blocking = i.level == ReadyLevel.blocking;
    final ask = i.level == ReadyLevel.acknowledge;
    final color = blocking ? AppTheme.sos : (ask ? AppTheme.warnText : AppTheme.accentText);
    final icon = blocking
        ? Icons.gpp_maybe_rounded
        : ask
            ? Icons.warning_amber_rounded
            : i.id == ReadyItemId.tripNote
                ? Icons.info_outline_rounded
                : Icons.radio_button_unchecked_rounded;
    final action = i.action;
    return Padding(
      key: Key(i.key),
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: DsCard(
        warning: ask,
        borderColor: blocking ? AppTheme.sos : null,
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: i.id == ReadyItemId.phoneCheckRunning
                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.brand))
                  : Icon(icon, size: 22, color: color),
            ),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(i.title, style: AppText.label),
                  const SizedBox(height: 2),
                  Text(i.detail, style: AppText.caption.copyWith(color: AppTheme.text2)),
                  if (action != null)
                    // Under the text (not beside it), so a long label still fits at 2x text on a narrow phone.
                    TextButton(
                      key: Key('${i.key}_fix'),
                      style: dsLeadingTextButtonStyle(),
                      onPressed: _busy == null ? () => _fix(i) : null,
                      child: Text(action),
                    )
                  else
                    const SizedBox(height: 4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
