import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_trips_v362/trips_v362_screens.dart';
import 'trip_invite_sheet.dart';
import 'trip_calendar_prompt.dart';
import 'trip_page_screen.dart';
import 'trip_widgets.dart';

/// v3.64 design screen 2: "Trip planned" after Save plan. Invite friends or a crew, share the link, copy the code.
/// The cockpit does not open; Done goes back to Home, View trip opens the trip page.
class TripPlannedScreen extends StatefulWidget {
  final String tripId;
  final TripSummary? initial;
  const TripPlannedScreen({super.key, required this.tripId, this.initial});

  /// Replaces the planner with this screen. v3.62 wave 3: with `redesignV362` on, "It's on" (Trip_Created) instead.
  static Future<void> replace(BuildContext context, String tripId, {TripSummary? initial}) => htV362OnNow(context)
      ? TripCreatedScreen.replace(context, tripId, initial: initial ?? TripSummary(tripId: tripId))
      : Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => TripPlannedScreen(tripId: tripId, initial: initial)));

  @override
  State<TripPlannedScreen> createState() => _TripPlannedScreenState();
}

class _TripPlannedScreenState extends State<TripPlannedScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final d = await context.read<TripPlansService>().loadDetail(widget.tripId);
      // v3.57.7: the host's own trip with a date goes in the calendar (asked once).
      if (d != null && mounted) await TripCalendarPrompt.maybeAsk(context, d.summary);
    });
  }

  void _done() => Navigator.of(context).popUntil((r) => r.isFirst);

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService>();
    final t = svc.summary(widget.tripId) ?? widget.initial;
    final reminder = t?.scheduledAt == null
        ? 'Saved as a draft. Add a date when you know it.'
        : 'You are not riding yet. We will remind you the evening before and 1 hour before.';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _done();
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 32, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(color: AppTheme.primarySoft, shape: BoxShape.circle),
                  child: Icon(Icons.check_rounded, size: 34, color: AppTheme.success),
                ),
              ),
              const SizedBox(height: 10),
              Text('Trip planned', style: AppText.headline, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(reminder, style: AppText.body.copyWith(color: AppTheme.text2), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (t != null)
                DsCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.name, style: AppText.title),
                    const SizedBox(height: 4),
                    Text('${TripPlanRules.whenLabel(t.scheduledAt)}${t.roundTrip ? ' · round trip' : ''}', style: AppText.label),
                    if (t.startName.isNotEmpty || t.destinationName.isNotEmpty)
                      Text([t.startName, t.destinationName].where((x) => x.isNotEmpty).join(' to '), style: AppText.label),
                  ]),
                ),
              const SizedBox(height: 16),
              Text('Invite riders', style: AppText.title),
              const SizedBox(height: 10),
              DsButton(
                key: const Key('trip_planned_invite'),
                label: 'Invite friends or a crew',
                icon: Icons.person_add_alt_1_rounded,
                onPressed: t == null ? null : () => TripInviteSheet.show(context, t),
              ),
              const SizedBox(height: 10),
              DsButton(
                label: 'Share invite link',
                icon: Icons.share_rounded,
                tone: DsButtonTone.outline,
                onPressed: t == null || t.joinCode.isEmpty ? null : () => shareTripInvite(context, t),
              ),
              if (t != null && t.joinCode.isNotEmpty) ...[
                const SizedBox(height: 10),
                DsCard(
                  dashed: true,
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Join code', style: AppText.caption),
                        Text(t.joinCode, style: AppText.title.copyWith(letterSpacing: 2)),
                      ]),
                    ),
                    TextButton(onPressed: () => copyTripCode(context, t.joinCode), style: TextButton.styleFrom(minimumSize: const Size(64, 44)), child: const Text('Copy')),
                  ]),
                ),
              ],
              const Spacer(),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('trip_planned_view'),
                    onPressed: () {
                      final nav = Navigator.of(context);
                      nav.popUntil((r) => r.isFirst);
                      nav.push(TripPageScreen.route(widget.tripId));
                    },
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    child: const Text('View trip'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: FilledButton(key: const Key('trip_planned_done'), onPressed: _done, style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)), child: const Text('Done'))),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
