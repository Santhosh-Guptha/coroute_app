import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../engagement/rate_and_feedback.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show htV362OnNow;
import '../home_trips_v362/ride_key_sheet.dart';
import '../home/ride_start_view.dart';
import '../layouts_v3/ride_hub_screen.dart';
import '../rider/rider_home_screen.dart' show HomeTab, RiderHomeScreen;
import '../trips/my_trips_screen.dart';
import '../widgets/emergency_sos_sheet.dart';

/// v3.58 the centre "+" of the bottom bar: every way to start, in one sheet. Emergency is the first row (red,
/// never behind a menu). Each action reuses the existing flow and its gates (safety details, phone check,
/// permissions, bike details): nothing is skipped here.
class QuickActionsSheet extends StatelessWidget {
  /// Switches the shell to Explore. v3.64: kept for callers; destinations are browsed from the Explore tab, planning
  /// starts from "Start or plan a ride", and the former "Plan a trip" row is now "My trips".
  final VoidCallback onExplore;
  const QuickActionsSheet({super.key, required this.onExplore});

  static const String title = 'Start something';

  /// Keys of the rows, in order (tests check them).
  /// v3.64 one ride type: no separate solo row (a ride of one rider becomes a group ride when someone joins; without
  /// internet the same Start offers crash detection and SOS by text).
  /// v3.64 planned trips: "My trips" (plans and invitations, with a badge) replaces "Plan a trip" (which only opened
  /// Explore, already in the bar; planning itself starts from "Start or plan a ride").
  static const List<String> rowKeys = ['qa_emergency', 'qa_group', 'qa_join', 'qa_trips', 'qa_suggest'];

  /// Subtitle of the My trips row for [invites] pending invitations (pure; tests call it).
  /// [olderPlan]: a planned ride from the earlier app version waits to be started or cancelled.
  static String tripsSubtitle(int invites, {bool olderPlan = false}) => invites > 0
      ? (invites == 1 ? '1 invitation waiting for your answer' : '$invites invitations waiting for your answer')
      : olderPlan ? 'An older plan is waiting: start or cancel it' : 'Planned rides and invitations';

  static Future<void> show(BuildContext context, {required VoidCallback onExplore}) async {
    // v3.62 Ride hub (owner, 5 Dec 2026): with `redesignV362` and `homeStoriesV3` on, the key opens the Ride hub page;
    // during a live ride it opens the cockpit (unchanged) instead. Off: the sheets below, unchanged.
    if (rideHubOnNow(context)) {
      if (context.read<ConvoyService?>()?.activeGroupId != null) {
        RiderHomeScreen.selectTab(context, HomeTab.ride);
        return;
      }
      return RideHubScreen.open(context);
    }
    // v3.62 wave 3 Home_QuickActions: the Ride key sheet with `redesignV362` on; off, this sheet unchanged.
    if (htV362OnNow(context)) return RideKeySheet.show(context);
    final action = await showAppSheet<String>(
      context,
      title: title,
      isScrollControlled: true,
      builder: (ctx) => SingleChildScrollView(child: QuickActionsSheet(onExplore: onExplore)),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'emergency':
        final f = context.read<SafetyService?>()?.lastFix;
        await EmergencySosSheet.show(context, lat: f?.lat ?? 0, lng: f?.lng ?? 0);
      case 'group':
        await RideStartView.startRide(context);
      case 'join':
        await showJoinRideSheet(context);
      case 'trips':
        await MyTripsScreen.open(context);
      case 'suggest':
        await RateAndFeedback.openFeedback(context, category: FeedbackCategory.other);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The sheet returns the chosen action; the flow runs from the shell's context after the sheet closed.
    void pick(String a) => Navigator.of(context).pop(a);
    // Pending invitations (null in tests that pump the sheet without the service).
    final invites = context.watch<TripPlansService?>()?.invitations.length ?? 0;
    final olderPlan = context.watch<ConvoyService?>()?.legacyPlannedRoom != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActionRow(
          key: Key(rowKeys[0]),
          icon: Icons.sos_rounded,
          title: 'Emergency',
          subtitle: 'Call your contact or 112, share your location, Medical ID',
          danger: true,
          onTap: () => pick('emergency'),
        ),
        const SizedBox(height: Space.s12),
        _ActionRow(key: Key(rowKeys[1]), icon: Icons.two_wheeler_rounded, title: 'Start or plan a ride', subtitle: 'Ride alone or with friends, now or later', onTap: () => pick('group')),
        _ActionRow(key: Key(rowKeys[2]), icon: Icons.key_rounded, title: 'Join with a code', subtitle: 'From the rider who started the ride', onTap: () => pick('join')),
        _ActionRow(key: Key(rowKeys[3]), icon: Icons.event_note_rounded, title: 'My trips', subtitle: tripsSubtitle(invites, olderPlan: olderPlan), badge: invites + (olderPlan ? 1 : 0), onTap: () => pick('trips')),
        _ActionRow(key: Key(rowKeys[4]), icon: Icons.add_location_alt_outlined, title: 'Suggest a place or ride', subtitle: 'Tell us a destination riders should know', onTap: () => pick('suggest'), divider: false),
        const SizedBox(height: Space.s8),
      ],
    );
  }
}

class _ActionRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;
  final bool divider;
  final int badge;
  const _ActionRow({super.key, required this.icon, required this.title, required this.subtitle, required this.onTap, this.danger = false, this.divider = true, this.badge = 0});

  @override
  Widget build(BuildContext context) {
    final fg = danger ? Colors.white : AppTheme.accentText;
    final bg = danger ? AppTheme.sos : AppTheme.tint;
    final body = Row(
      children: [
        Badge(
          isLabelVisible: badge > 0,
          label: Text(badge > 9 ? '9+' : '$badge'),
          child: Container(width: 48, height: 48, alignment: Alignment.center, decoration: BoxDecoration(color: danger ? Colors.white.withValues(alpha: 0.18) : bg, borderRadius: Radii.mdAll), child: Icon(icon, color: fg, size: 26)),
        ),
        const SizedBox(width: Space.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(color: danger ? Colors.white : AppTheme.text, fontWeight: danger ? FontWeight.w700 : FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: danger ? Colors.white : AppTheme.text2)),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded, color: danger ? Colors.white : AppTheme.muted),
      ],
    );
    if (danger) {
      return Semantics(
        button: true,
        label: '$title. $subtitle',
        excludeSemantics: true,
        // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
        onTap: onTap,
        child: Material(
          color: AppTheme.sos,
          borderRadius: Radii.lgAll,
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(12), child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 56), child: body))),
        ),
      );
    }
    return Semantics(
      button: true,
      label: '$title. $subtitle',
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: onTap,
      child: InkWell(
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
