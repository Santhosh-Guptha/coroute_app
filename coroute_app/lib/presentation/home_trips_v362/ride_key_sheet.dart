import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../engagement/rate_and_feedback.dart';
import '../home/ride_start_view.dart';
import '../shell/quick_actions_sheet.dart';
import '../trips/my_trips_screen.dart';
import '../widgets/emergency_sos_sheet.dart';
import 'ht_widgets_v362.dart';

/// v3.62 Home_QuickActions: the Ride key ("+") sheet, "Where to, rider?". Emergency stays first and red, with the
/// same texts and the same sheet as today. Each row runs the existing flow and its gates (profile, phone check,
/// compatibility, bike details, pre-ride checklist): nothing is skipped here.
class RideKeySheet extends StatelessWidget {
  const RideKeySheet({super.key});

  /// Row keys, in order (Emergency first).
  static const List<String> rowKeys = ['qa_emergency', 'rk_kick', 'qa_join', 'rk_plan', 'qa_trips', 'qa_suggest'];

  static Future<void> show(BuildContext context) async {
    final action = await showAppSheet<String>(
      context,
      title: htT('v362.rk.title'),
      isScrollControlled: true,
      builder: (ctx) => const SingleChildScrollView(child: RideKeySheet()),
    );
    if (action == null || !context.mounted) return;
    await runAction(context, action);
  }

  /// v3.62 Ride hub (owner, 5 Dec 2026): the flow behind each row, shared with the Ride hub page so both run the
  /// same flows and gates. [action]: emergency, kick, join, plan, trips, suggest.
  static Future<void> runAction(BuildContext context, String action) async {
    switch (action) {
      case 'emergency':
        final f = context.read<SafetyService?>()?.lastFix;
        await EmergencySosSheet.show(context, lat: f?.lat ?? 0, lng: f?.lng ?? 0);
      case 'kick':
        final how = await showAppSheet<String>(context, title: htT('v362.home.kick'), builder: (_) => const _KickStartOptions());
        if (how == null || !context.mounted) return;
        await runKickStart(context, how);
      case 'join':
        await showJoinRideSheet(context);
      case 'plan':
        await RideStartView.startRide(context);
      case 'trips':
        await MyTripsScreen.open(context);
      case 'suggest':
        await RateAndFeedback.openFeedback(context, category: FeedbackCategory.other);
    }
  }

  /// The Kick-start choices ([how]: alone, pack, offline), as the Kick-start options sheet runs them.
  static Future<void> runKickStart(BuildContext context, String how) async {
    switch (how) {
      case 'alone':
        await RideStartView.startRide(context, loneWolfNow: true);
      case 'pack':
        await RideStartView.startRide(context);
      case 'offline':
        await RideStartView.startOfflineSolo(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    void pick(String a) => Navigator.of(context).pop(a);
    final invites = context.watch<TripPlansService?>()?.invitations.length ?? 0;
    final olderPlan = context.watch<ConvoyService?>()?.legacyPlannedRoom != null;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // The Emergency row: the same title and sub-line as the v3.58 sheet, red, first.
      _Row(key: Key(rowKeys[0]), icon: Icons.sos_rounded, title: 'Emergency', sub: 'Call your contact or 112, share your location, Medical ID', danger: true, onTap: () => pick('emergency')),
      const SizedBox(height: Space.s12),
      _Row(key: Key(rowKeys[1]), icon: Icons.two_wheeler_rounded, title: htT('v362.home.kick'), sub: htT('v362.rk.kickSub'), onTap: () => pick('kick')),
      _Row(key: Key(rowKeys[2]), icon: Icons.key_rounded, title: htT('v362.home.join'), sub: 'From the rider who started the ride', onTap: () => pick('join')),
      _Row(key: Key(rowKeys[3]), icon: Icons.event_rounded, title: htT('v362.home.plan'), sub: htT('v362.rk.planSub'), onTap: () => pick('plan')),
      _Row(
        key: Key(rowKeys[4]),
        icon: Icons.event_note_rounded,
        title: 'My trips',
        sub: QuickActionsSheet.tripsSubtitle(invites, olderPlan: olderPlan),
        badge: invites + (olderPlan ? 1 : 0),
        onTap: () => pick('trips'),
      ),
      _Row(key: Key(rowKeys[5]), icon: Icons.add_location_alt_outlined, title: 'Suggest a place or ride', sub: 'Tell us a destination riders should know', onTap: () => pick('suggest'), divider: false),
      const SizedBox(height: Space.s8),
    ]);
  }
}

class _KickStartOptions extends StatelessWidget {
  const _KickStartOptions();
  @override
  Widget build(BuildContext context) {
    void pick(String a) => Navigator.of(context).pop(a);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Row(key: const Key('rk_alone'), icon: Icons.person_rounded, title: 'Lone wolf ride', sub: 'Just you, crash detection on', onTap: () => pick('alone')),
      _Row(key: const Key('rk_pack'), icon: Icons.groups_rounded, title: 'Pack ride', sub: 'Get a code to share with friends', onTap: () => pick('pack')),
      _Row(key: const Key('rk_offline'), icon: Icons.signal_cellular_off_rounded, title: 'Ride solo without internet', sub: 'Phone safety only, no data', onTap: () => pick('offline'), divider: false),
      const SizedBox(height: Space.s8),
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.icon, required this.title, required this.sub, required this.onTap, this.danger = false, this.divider = true, this.badge = 0});
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;
  final bool danger;
  final bool divider;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final fg = danger ? Colors.white : AppTheme.accentText;
    final body = Row(children: [
      Badge(
        isLabelVisible: badge > 0,
        label: Text(badge > 9 ? '9+' : '$badge'),
        child: Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: danger ? Colors.white.withValues(alpha: 0.18) : AppTheme.tint, borderRadius: Radii.mdAll),
          child: Icon(icon, color: fg, size: 26),
        ),
      ),
      const SizedBox(width: Space.s12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, style: AppText.title.copyWith(color: danger ? Colors.white : AppTheme.text, fontWeight: FontWeight.w700)),
          Text(sub, style: AppText.caption.copyWith(color: danger ? Colors.white : AppTheme.text2)),
        ]),
      ),
      Icon(Icons.chevron_right_rounded, color: danger ? Colors.white : AppTheme.muted),
    ]);
    return Semantics(
      button: true,
      label: '$title. $sub',
      excludeSemantics: true,
      onTap: onTap,
      child: danger
          ? Material(
              color: AppTheme.sos,
              borderRadius: Radii.lgAll,
              clipBehavior: Clip.antiAlias,
              child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(12), child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 56), child: body))),
            )
          : InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 72),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
                child: body,
              ),
            ),
    );
  }
}
