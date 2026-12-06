import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/rider_model.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/intercom_service.dart';
import '../../data/services/membership_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../account/edit_profile_screen.dart';
import '../trips/trip_invitation_screen.dart'; // v3.64 planned trips
import 'join_waiting_screen.dart';
import '../rider/rider_home_screen.dart';
import '../rides/ride_kind_picker_screen.dart'; // v3.57.7 ride kinds
import '../trip/trip_feedback_sheet.dart';
import '../widgets/emergency_sos_sheet.dart';
import '../widgets/admin_warning_card.dart';
import '../widgets/pre_ride_checklist_sheet.dart';
import '../subscription/membership_status_chip.dart';
import '../../data/services/device_diagnostic_service.dart';
import '../diagnostics/pre_ride_compat_gate.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../garage/garage_screen.dart';
import '../garage/complete_bike_sheet.dart'; // 3.55 mandatory bike details
import '../checklist/pre_ride_checklist_screen.dart'; // v3.63 trip planning lite
import '../account/email_verify_banner.dart';
import '../../domain/invites/invites_v362.dart'; // v3.62 wave 4
import '../home_trips_v362/ht_widgets_v362.dart';
import '../invite_share_v362/inv_widgets_v362.dart';
import '../ride_ready/ride_ready_screen.dart'; // v3.62 fix C: one "Ready to ride" screen

part 'join_code_v362.dart';

/// The Home tab when no ride is active: greeting, the "No active ride" hero
/// card with [Start Ride], the "Plan a route" / "Join Ride" tiles, the bike
/// status list, and at most one alert above it all.
class RideStartView extends StatelessWidget {
  /// Shows "Ride saved. View the summary" (after a ride ended while the app was open).
  final bool showRideSaved;
  final VoidCallback? onViewSummary;
  final VoidCallback? onDismissRideSaved;

  const RideStartView({
    super.key,
    this.showRideSaved = false,
    this.onViewSummary,
    this.onDismissRideSaved,
  });

  static bool _needsProfile(AuthService auth) =>
      !auth.isProfileComplete && !auth.isMasterAdmin;

  static bool _isOpeningProfile = false;
  static bool _isStartingRide = false;

  /// Opens the one profile editor. Returns true when the profile is complete afterwards.
  static Future<bool> openProfile(BuildContext context) async {
    if (_isOpeningProfile) return false;
    _isOpeningProfile = true;
    try {
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const EditProfileScreen()),
      );
      if (!context.mounted) return false;
      return !_needsProfile(context.read<AuthService>());
    } finally {
      _isOpeningProfile = false;
    }
  }

  /// [Start Ride]: safety details first (when missing), then the trip planner.
  /// v3.62 wave 3: [loneWolfNow] (the Ride key's "Lone wolf ride") opens the one-page planner ready to start alone, after
  /// the same gates.
  static Future<void> startRide(BuildContext context, {bool loneWolfNow = false}) async {
    if (_isStartingRide) return;
    _isStartingRide = true;
    try {
      if (_needsProfile(context.read<AuthService>())) {
        final ok = await openProfile(context);
        if (!ok || !context.mounted) return;
      }
      // v3.62 fix C (redesignV362 on): planning needs no ride-time permissions or phone checks; the one "Ready to
      // ride" screen asks them where a ride really starts (planner Start, commute, a planned trip's Start, joining).
      if (RideReadyGate.enabled) {
        await RideKindPickerScreen.open(context, loneWolfNow: loneWolfNow);
        return;
      }
      if (!await PreRideCompatGate.ensure(context)) return;
      if (!context.mounted) return;
      final diagService = context.read<DeviceDiagnosticService?>();
      if (diagService != null) {
        final check = await diagService.checkShouldRunDiagnostic();
        if (!context.mounted) return;
        // v3.62 QA: not right after "Continue anyway" on the checks sheet (the same checks, a second gate).
        // v3.62 review (safety): only for a permissions change, and never while the emergency contact, the SOS alert
        // channel or crash detection fails (the sheet does not check those). First ride / new phone: always.
        var skip = false;
        if (check.shouldRun &&
            check.reason == DiagnosticTriggerReason.permissionsChanged &&
            PreRideCompatGate.acknowledgedRecently) {
          final auth = context.read<AuthService>();
          final issues = await diagService.readUnwaivableSafetyIssues(
            emergencyContact: auth.emergencyContact,
            ownPhone: auth.phone,
          );
          if (!context.mounted) return;
          skip = PreRideCompatGate.maySkipFullCheck(
            reason: check.reason,
            acknowledgedRecently: PreRideCompatGate.acknowledgedRecently,
            unwaivableIssues: issues,
          );
        }
        if (check.shouldRun && !skip) {
          final proceed = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => PreRidePhoneCheckScreen(
                autoRun: true,
                triggerReason: check.description,
              ),
            ),
          );
          if (proceed != true || !context.mounted) return;
        }
      }

      if (!context.mounted) return;
      // v3.57.7 ride kinds: first "What kind of ride is it?", then that kind's planner (or the commute screen).
      await RideKindPickerScreen.open(context, loneWolfNow: loneWolfNow);
    } finally {
      _isStartingRide = false;
    }
  }

  static bool _isStartingSolo = false;

  /// "Ride solo without internet" (3.54): crash detection and the local SOS (messages app, call)
  /// on this phone alone, with no convoy and no data connection.
  static Future<void> startOfflineSolo(BuildContext context) async {
    if (_isStartingSolo) return;
    final safety = context.read<SafetyService?>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (safety == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('Crash detection is not available on this phone.')));
      return;
    }
    _isStartingSolo = true;
    try {
      if (!await PreRideCompatGate.ensure(context)) return;
      if (!context.mounted) return;
      final hasContact = (context.read<AuthService>().emergencyContact ?? '').trim().isNotEmpty;
      final ok = await showAppDialog<bool>(
        context, // round 7: app motion (spring scale + fade, reduce-motion aware)
        builder: (ctx) => AlertDialog(
          title: const Text('No internet. Ride with phone safety only?'),
          content: Text(
            'Crash detection still works on this phone. If you do not answer a crash alarm within 30 seconds, '
            'your phone texts your emergency contact your location. You can also call them or 112.'
            '${hasContact ? '' : '\n\nAdd an emergency contact in your profile first, so there is someone to text.'}',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Start riding')),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      final settings = context.read<SettingsService?>();
      if (settings != null && !settings.crashDetection) await settings.setCrashDetection(true);
      final started = safety.startOfflineSoloRide();
      messenger?.showSnackBar(SnackBar(
        content: Text(started ? 'Ride started on this phone. Crash detection is on.' : 'A ride is already running.'),
      ));
    } finally {
      _isStartingSolo = false;
    }
  }

  /// "Good morning" / "Good afternoon" / "Good evening" for [hour] (0-23).
  static String greetingFor(int hour) {
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  /// SOS while the phone is still re-joining a ride it was in (restarted without signal): asks once,
  /// then raises it through SafetyService (queued for that ride and sent the moment it reconnects).
  static Future<void> _sosWhileReconnecting(BuildContext context) async {
    final safety = context.read<SafetyService?>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (safety == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('SOS is not available right now. Call 112.')));
      return;
    }
    final ok = await showAppDialog<bool>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (ctx) => AlertDialog(
        title: const Text('Send SOS?'),
        content: const Text('Your group and emergency contact are alerted as soon as the phone reconnects.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Send SOS')),
        ],
      ),
    );
    if (ok != true) return;
    await safety.triggerManualSos();
    messenger?.showSnackBar(const SnackBar(content: Text('SOS queued. It goes out the moment the phone reconnects. Call 112 if you can.')));
  }

  /// The one alert above the Home content (reconnecting with SOS, safety details, ride ended, ride saved), or
  /// null. Shared by this view and the v3.58 HomeScreen.
  static Widget? alertFor(
    BuildContext context, {
    required AuthService auth,
    required ConvoyService? convoys,
    bool showRideSaved = false,
    VoidCallback? onViewSummary,
    VoidCallback? onDismissRideSaved,
  }) {
    final reconnecting = convoys != null && convoys.activeConvoy == null && convoys.hasUnconfirmedRide;
    final needsProfile = _needsProfile(auth);
    if (reconnecting) {
      return RideAlert(
        tier: AlertTier.critical,
        title: 'Reconnecting to your ride…',
        message: 'No signal yet. Your group sees you again as soon as the phone reconnects.',
        actionLabel: 'SOS',
        onAction: () => _sosWhileReconnecting(context),
      );
    } else if (needsProfile) {
      return RideAlert(
        tier: AlertTier.important,
        title: 'Add your safety details',
        message: 'Your group needs your phone number and an emergency contact before you ride.',
        actionLabel: 'Add details',
        onAction: () => openProfile(context),
      );
    } else if (convoys != null && convoys.rideEndedNotice) {
      // The gateway answered "This ride has ended" (409 RIDE_ENDED): the end was missed offline.
      return RideAlert(
        tier: AlertTier.normal,
        title: 'This ride has ended',
        message: 'It ended while you were offline. Your trip is in Trips.',
        onDismiss: convoys.clearRideEndedNotice,
      );
    } else if (showRideSaved) {
      return RideAlert(
        tier: AlertTier.normal,
        title: 'Ride saved',
        message: 'Your trip is in Trips.',
        actionLabel: 'View the summary',
        onAction: onViewSummary,
        onDismiss: onDismissRideSaved,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final convoys = context.watch<ConvoyService?>();
    final Widget? alert = alertFor(context, auth: auth, convoys: convoys, showRideSaved: showRideSaved, onViewSummary: onViewSummary, onDismissRideSaved: onDismissRideSaved);
    final a = alert;
    final name = auth.currentUserName ?? '';

    return Scaffold(
      backgroundColor: AppTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              // Extra bottom room so a floating SnackBar above the nav bar
              // never hides the last bike status row.
              padding: dsScreenPadding.copyWith(bottom: 88),
              physics: const BouncingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                _Greeting(name: name),
                const SizedBox(height: Space.s24),
                if (a != null) ...[a, const SizedBox(height: Space.s16)],
                // 3.55 platform: a moderator's warning (switch adminWarnings); nothing when none.
                const AdminWarningCard(),
                const _NoRideHero(),
                const SizedBox(height: Space.s16),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _ActionTile(
                          icon: Icons.map_outlined,
                          title: 'Plan a route',
                          caption: 'Stops and pace',
                          onTap: () => startRide(context),
                        ),
                      ),
                      const SizedBox(width: Space.s12),
                      Expanded(
                        child: _ActionTile(
                          icon: Icons.key_rounded,
                          title: 'Join Ride',
                          caption: 'Use a group code',
                          onTap: () => showJoinRideSheet(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s12),
                // v3.64 one ride type: no separate solo entry; the card shows only while an offline ride runs.
                const OfflineSoloCard(showEntry: false),
                const SizedBox(height: Space.s24),
                const DsSectionHeader('Bike status'),
                const SizedBox(height: Space.s12),
                const BikeStatusCard(),
                // After a ride the cockpit did not close itself (the lead ended it, or "Leave" from the
                // notification): asks once for the post-trip review. Renders nothing.
                const PendingTripReviewCheck(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Good afternoon" over "Ready to ride?", with the round initials button
/// that opens the Profile tab.
class _Greeting extends StatelessWidget {
  final String name;
  const _Greeting({required this.name});

  @override
  Widget build(BuildContext context) {
    final initials = initialsOf(name.isEmpty ? 'Rider' : name);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                RideStartView.greetingFor(DateTime.now().hour),
                style: AppText.label,
              ),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                child: Text(
                  'Ready to ride?',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.headline.copyWith(fontSize: 26),
                ),
              ),
              const SizedBox(height: 8),
              // The rider's membership plan (or "No plan · Join rides free"); tap for plans.
              const MembershipStatusChip(),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          label: 'Profile and settings',
          button: true,
          child: Material(
            color: AppTheme.card,
            shape: CircleBorder(
              side: BorderSide(color: AppTheme.border, width: 2),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => RiderHomeScreen.selectTab(context, HomeTab.profile),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Text(
                    initials,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: AppTheme.accentText,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Solid teal hero: there is no next ride planned, so it says so and
/// offers [Start Ride].
class _NoRideHero extends StatelessWidget {
  const _NoRideHero();

  @override
  Widget build(BuildContext context) {
    // Community (free) starts solo rides; a group plan (or plans off on the server) hosts a group with a code.
    final ms = context.watch<MembershipService?>();
    // 3.56: the gateway's capabilities (admin access mode) decide; the plan only on an older gateway.
    final hostsGroup = ms == null || ms.canHostGroup;
    return DsHeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Next ride',
            style: TextStyle(
              color: DsHeroCard.overline,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Semantics(
            header: true,
            child: const Text(
              'No active ride',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hostsGroup
                ? 'Plan it, start when you set off, share the code.'
                : 'Plan it and start when you set off.',
            style: const TextStyle(
              color: DsHeroCard.secondary,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          DsButton(
            label: 'Start Ride',
            icon: Icons.play_arrow_rounded,
            tone: DsButtonTone.onHero,
            fontSize: 17,
            onPressed: () => RideStartView.startRide(context),
          ),
        ],
      ),
    );
  }
}

/// One of the two quick-action tiles. Both tiles are stretched to the same
/// height by the parent [IntrinsicHeight] row; the content is top-aligned
/// (icon badge, title, caption) so the two tiles line up exactly whatever
/// the caption length or text scale.
class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.title,
    required this.caption,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return DsCard(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 112),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.tint,
                borderRadius: Radii.mdAll,
              ),
              child: Icon(icon, size: 24, color: AppTheme.accentText),
            ),
            const SizedBox(height: Space.s12),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(fontSize: 15),
            ),
            const SizedBox(height: 2),
            Text(
              caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppTheme.text2),
            ),
          ],
        ),
      ),
    );
  }
}

/// "BIKE STATUS": usable range, crash detection and the intercom, from the
/// services this phone has (each is optional, so the tab renders without them).
class BikeStatusCard extends StatelessWidget {
  const BikeStatusCard({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService?>();
    final safety = context.watch<SafetyService?>();
    final intercom = context.watch<IntercomService?>();

    String range;
    final estimate = safety?.estimatedUsableKm;
    final profile = settings?.fuelProfile;
    if (estimate != null) {
      range = '${estimate.floor()} km';
    } else if (profile != null && profile.valid) {
      range = '${profile.rangeKm.floor()} km full';
    } else {
      range = 'Not set';
    }

    final String crash = settings == null
        ? 'Not set'
        : (settings.crashDetection ? 'On' : 'Off');

    final String talk = (intercom != null && intercom.isVoiceOn) ? 'On' : 'Off';

    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BikeDetailsOncePrompt(), // 3.55: existing riders with incomplete bike details are asked once
          DsListRow(
            icon: Icons.local_gas_station_rounded,
            label: 'Usable range',
            value: range,
          ),
          DsListRow(
            icon: Icons.shield_outlined,
            label: 'Crash detection',
            value: crash,
            // Amber when the crash alarm is not armed: a safety gap worth noticing before a long ride.
            valueColor: crash == 'On' ? null : AppTheme.warnText,
          ),
          DsListRow(
            icon: Icons.headset_mic_outlined,
            label: 'Helmet intercom',
            value: talk,
            divider: true,
          ),
          DsListRow(
            icon: Icons.two_wheeler_rounded,
            label: 'Garage',
            value: 'My bikes & service',
            divider: false,
            onTap: () {
              if (_isOpeningGarage) return;
              _isOpeningGarage = true;
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const GarageScreen()))
                  .then((_) => _isOpeningGarage = false);
            },
          ),
        ],
      ),
    );
  }
}

/// Offline solo ride (3.54): the entry when none runs, and its status, SOS and End while it runs.
class OfflineSoloCard extends StatelessWidget {
  /// v3.58: false hides the entry card while no solo ride runs (the new Home offers it in the + sheet).
  final bool showEntry;
  const OfflineSoloCard({super.key, this.showEntry = true});

  @override
  Widget build(BuildContext context) {
    final safety = context.watch<SafetyService?>();
    if (safety == null) return const SizedBox.shrink();
    if (!safety.offlineSoloActive) {
      if (!showEntry) return const SizedBox.shrink();
      return DsCard(
        onTap: () => RideStartView.startOfflineSolo(context),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppTheme.tint, borderRadius: Radii.mdAll),
              child: Icon(Icons.signal_cellular_off_rounded, size: 24, color: AppTheme.accentText),
            ),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ride solo without internet', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                    'Crash detection and SOS by text on this phone. No group or data needed.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.text2),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ],
        ),
      );
    }
    final crashOn = context.select<SettingsService?, bool>((s) => s?.crashDetection ?? false);
    final sos = safety.offlineSoloSos;
    final smsLine = [safety.contactTextsLine, safety.smsStatus?.text ?? ''].where((t) => t.isNotEmpty).join(' ');
    final String status;
    if (!crashOn) {
      status = 'Crash detection is off. Turn it on in Settings.';
    } else if (safety.isSensorUnavailable) {
      status = 'This phone has no motion sensor: crash detection cannot run. SOS still works.';
    } else if (safety.detectorArmed) {
      status = 'Crash detection is watching.';
    } else {
      status = 'Crash detection starts once you ride (from about 12 km/h).';
    }
    return DsCard(
      accent: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: AppTheme.accentText),
              const SizedBox(width: Space.s8),
              Expanded(child: Text('Solo ride (offline)', style: AppText.title)),
            ],
          ),
          const SizedBox(height: Space.s8),
          Semantics(
            liveRegion: true,
            child: Text(status, style: AppText.body.copyWith(color: crashOn ? AppTheme.text2 : AppTheme.warnText)),
          ),
          if (sos != null) ...[
            const SizedBox(height: Space.s8),
            Text(
              smsLine.isNotEmpty ? smsLine : 'SOS open on this phone.',
              style: AppText.label.copyWith(color: AppTheme.sos),
            ),
            const SizedBox(height: Space.s8),
            DsButton(
              label: 'Text my emergency contact',
              icon: Icons.sms_outlined,
              tone: DsButtonTone.outline,
              fontSize: 15,
              onPressed: safety.smsAvailable ? () => safety.sendSmsNow() : null,
            ),
            const SizedBox(height: Space.s8),
            DsButton(
              label: "I'm safe now",
              icon: Icons.check_rounded,
              tone: DsButtonTone.outline,
              fontSize: 15,
              onPressed: safety.resolveOfflineSoloSos,
            ),
          ],
          const SizedBox(height: Space.s12),
          DsButton(
            label: 'SOS',
            icon: Icons.sos_rounded,
            tone: DsButtonTone.sos,
            onPressed: () {
              final f = safety.lastFix;
              EmergencySosSheet.show(context, lat: f?.lat ?? 0, lng: f?.lng ?? 0);
            },
          ),
          const SizedBox(height: Space.s8),
          DsButton(
            label: 'End solo ride',
            icon: Icons.stop_rounded,
            tone: DsButtonTone.outline,
            fontSize: 15,
            onPressed: safety.stopOfflineSoloRide,
          ),
        ],
      ),
    );
  }
}

bool _isOpeningGarage = false;
bool _isOpeningJoinSheet = false;

/// [Join Ride] and join links: a sheet with the code field. After a
/// successful join it shows the pre-ride checklist and returns to the shell,
/// which switches to the Ride tab by itself (it listens to the active ride).
Future<void> showJoinRideSheet(
  BuildContext context, {
  String? initialCode,
}) async {
  if (_isOpeningJoinSheet) return;
  _isOpeningJoinSheet = true;
  try {
    // The join makes the ride active, so the shell swaps this Ride tab (and [context] with it)
    // for the ride map right away. The checklist is shown from the navigator, which stays.
    final nav = Navigator.of(context);
    final navContext = nav.context;
    final joined = await showAppSheet<bool>(
      context,
      title: 'Join a ride',
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: 600,
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      builder: (_) => JoinRideSheet(initialCode: initialCode),
    );
    if (joined != true || !navContext.mounted) return;
    // v3.62 fix C: the Ready screen before the join already listed the checklist and "Riders helping riders".
    if (!RideReadyGate.enabled) await PreRideChecklistSheet.show(navContext);
    if (!navContext.mounted) return;
    nav.popUntil((r) => r.isFirst);
  } finally {
    _isOpeningJoinSheet = false;
  }
}

/// Body of the join sheet: code field, the profile gate as an inline
/// message, and [Join] at 56 dp.
class JoinRideSheet extends StatefulWidget {
  final String? initialCode;
  const JoinRideSheet({super.key, this.initialCode});

  @override
  State<JoinRideSheet> createState() => _JoinRideSheetState();
}

class _JoinRideSheetState extends State<JoinRideSheet> {
  late final TextEditingController _code = TextEditingController(
    text: widget.initialCode ?? '',
  );
  bool _busy = false;
  String? _error;

  /// The last try failed because the server is busy: the button says "Try again".
  bool _serverBusy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.length < 4) {
      setState(() => _error = 'Enter the code your group shared with you.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = context.read<AuthService>();
    final convoyService = context.read<ConvoyService>();

    // v3.62 fix C: one "Ready to ride" screen with redesignV362 on (bike details optional there, "I'm riding pillion"
    // kept); off, the old gates below unchanged.
    final gate = await RideReadyGate.run(context, allowPillion: true, legacy: () async {
      if (!await PreRideCompatGate.ensure(context)) return BikeGateResult.cancelled;
      if (!mounted) return BikeGateResult.cancelled;
      // 3.55 mandatory bike details: a rider needs a complete bike ("Complete your bike", pre-filled);
      // a pillion goes on and picks the bike they sit on after joining. SOS is never behind this.
      return BikeGate.ensureReady(context, pillionAccount: auth.isPillion);
    });
    if (!mounted) return;
    if (gate == BikeGateResult.cancelled) {
      setState(() => _busy = false);
      return;
    }

    // Last known position (or a quick fix) so the group sees where we join from.
    double joinLat = 0.0;
    double joinLng = 0.0;
    try {
      final pos =
          await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 1),
            ),
          );
      joinLat = pos.latitude;
      joinLng = pos.longitude;
    } catch (_) {}

    final rider = RiderModel(
      userId: auth.currentUserId ?? '',
      name: auth.currentUserName ?? 'Rider',
      vehicleType: auth.vehicleType ?? 'Motorcycle',
      vehicleNo: auth.vehicleNo ?? '',
      phone: auth.phone ?? '',
      emergencyContact: auth.emergencyContact ?? '',
      emergencyContactName: auth.emergencyContactName ?? '',
      lat: joinLat,
      lng: joinLng,
      speedKmh: 0.0,
      heading: 0.0,
      batteryLevel: convoyService.currentBatteryLevel,
      isCharging: convoyService.isCharging,
      role: 'PACK',
      lastSeenEpochMs: DateTime.now().millisecondsSinceEpoch,
    );

    final joined = await convoyService.joinConvoyByCode(
      code: code,
      rider: rider,
    );
    if (!mounted) return;
    // v3.60 join approval: the host lets me in first.
    var inRide = joined != null;
    final pending = convoyService.pendingJoin;
    if (!inRide && pending != null) {
      inRide = await JoinWaitingScreen.open(context, code: code, rider: rider, rideName: pending.rideName);
      if (!mounted) return;
      if (!inRide) {
        setState(() => _busy = false);
        return;
      }
    }
    if (inRide) {
      if (gate == BikeGateResult.pillion) convoyService.requestPillionPick(); // 3.55 pillion seat
      Navigator.pop(context, true);
    } else {
      // v3.64 planned trips: the code belongs to a trip that has not started: its invitation opens (never the cockpit).
      if (convoyService.lastErrorCode == ConvoyService.tripPlannedCode) {
        final id = convoyService.takePlannedTripId();
        final nav = Navigator.of(context);
        nav.pop(false);
        nav.push(TripInvitationScreen.route(tripId: id == null || id.isEmpty ? null : id, code: code));
        return;
      }
      if (EmailVerifyPrompt.handles(convoyService.lastErrorCode)) {
        // v3.64: after the 7 days an older account confirms its e-mail before joining a NEW ride.
        setState(() => _busy = false);
        await EmailVerifyPrompt.show(context);
        return;
      }
      setState(() {
        _busy = false;
        _serverBusy = convoyService.lastErrorIsServerBusy;
        _error =
            convoyService.lastError ?? 'No active ride found for this code.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 4: Invite_JoinWithCode with `redesignV362` on (same controller, same [_join]); off, unchanged.
    if (invV362On(context)) return buildV362(context);
    final auth = context.watch<AuthService>();
    final needsProfile = RideStartView._needsProfile(auth);
    final err = _error;
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter the code shared by the person who started the ride.',
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
          const SizedBox(height: Space.s16),
          if (needsProfile) ...[
            RideAlert(
              tier: AlertTier.important,
              title: 'Add your safety details to join',
              message: 'Your group needs your phone number and an emergency contact.',
              actionLabel: 'Add details',
              onAction: () => RideStartView.openProfile(context),
            ),
            const SizedBox(height: Space.s16),
          ],
          TextField(
            controller: _code,
            enabled: !_busy,
            autofocus: !needsProfile && (widget.initialCode ?? '').isEmpty,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [LengthLimitingTextInputFormatter(12)],
            textInputAction: TextInputAction.go,
            onSubmitted: (_) {
              if (!_busy && !needsProfile) _join();
            },
            style: AppText.title.copyWith(letterSpacing: 3),
            decoration: InputDecoration(
              labelText: 'Ride code',
              hintText: 'e.g. WST900',
              prefixIcon: Icon(Icons.key_rounded, color: AppTheme.accentText),
              filled: true,
              fillColor: AppTheme.card,
              enabledBorder: OutlineInputBorder(
                borderRadius: Radii.mdAll,
                borderSide: BorderSide(color: AppTheme.border, width: 2),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: Radii.mdAll,
                borderSide: BorderSide(color: AppTheme.accentText, width: 2),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: Radii.mdAll,
                borderSide: BorderSide(color: AppTheme.border, width: 2),
              ),
              border: const OutlineInputBorder(borderRadius: Radii.mdAll),
            ),
          ),
          if (err != null) ...[
            const SizedBox(height: Space.s8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: AppTheme.sos,
                  size: 20,
                ),
                const SizedBox(width: Space.s8),
                Expanded(
                  child: Text(
                    err,
                    style: AppText.label.copyWith(color: AppTheme.sos),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: Space.s16),
          FilledButton(
            onPressed: (_busy || needsProfile) ? null : _join,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            child: _busy
                ? SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppTheme.primary,
                    ),
                  )
                : Text(_serverBusy && err != null ? 'Try again' : 'Join'),
          ),
          // v3.63: optional pre-ride checklist (never blocks joining).
          const SizedBox(height: Space.s8),
          Align(
            child: TextButton.icon(
              key: const Key('join_checklist'),
              onPressed: () => PreRideChecklistScreen.open(context),
              icon: const Icon(Icons.checklist_rounded, size: 20),
              label: const Text('Pre-ride checklist'),
            ),
          ),
        ],
      ),
    );
  }
}
