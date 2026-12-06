import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_calendar_sync.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';

/// v3.57.7 the one-time question (design board 7): "Add trips you accept to your phone calendar?" Shown the first
/// time I'm going to (or host) a trip with a date. Allow asks the calendar permission and syncs at once.
/// v3.62 QA6: asked only when the rider taps the trip page's Calendar row, never when a page opens.
class TripCalendarPrompt {
  TripCalendarPrompt._();

  static bool _showing = false;

  /// Asks once when it is time for [t]; never again after Allow or Not now.
  static Future<void> maybeAsk(BuildContext context, TripSummary t) async {
    final cal = context.read<TripCalendarSync?>();
    if (cal == null || _showing || !(t.isHostish || t.myRsvp == TripRsvp.going) || !cal.shouldAsk(t)) return;
    _showing = true;
    try {
      final allow = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: AppTheme.card,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.event_available_rounded, size: 40, color: AppTheme.primary),
              const SizedBox(height: 10),
              Text('Add trips you accept to your phone calendar?', style: AppText.title, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                'Trips you join go in your calendar with a reminder and stay up to date. CoRoute never reads your other events.',
                style: AppText.label,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              DsButton(key: const Key('calendar_allow'), label: 'Allow', icon: Icons.check_rounded, onPressed: () => Navigator.of(ctx).pop(true)),
              const SizedBox(height: 6),
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Not now')),
            ]),
          ),
        ),
      );
      if (!context.mounted) return;
      final granted = await cal.answer(allow: allow == true);
      if (!context.mounted) return;
      if (granted) {
        await cal.sync(context.read<TripPlansService>().all);
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Added to your calendar.'), behavior: SnackBarBehavior.floating));
        }
      }
    } finally {
      _showing = false;
    }
  }
}

/// The trip page's calendar row: status, and the switch "Add trips I accept to my calendar".
class TripCalendarRow extends StatelessWidget {
  final TripSummary trip;
  final VoidCallback onShareIcs;
  const TripCalendarRow({super.key, required this.trip, required this.onShareIcs});

  @override
  Widget build(BuildContext context) {
    final cal = context.watch<TripCalendarSync?>();
    final status = cal?.statusFor(trip) ?? 'Add to calendar';
    return DsCard(
      key: const Key('trip_calendar_row'),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      // v3.62 QA6: the first tap on "Add to calendar" asks (the trip page no longer asks on its own when it opens);
      // after an answer the tap opens the calendar settings sheet.
      onTap: () async {
        if (cal != null && cal.shouldAsk(trip) && (trip.isHostish || trip.myRsvp == TripRsvp.going)) {
          await TripCalendarPrompt.maybeAsk(context, trip);
        } else {
          await _sheet(context, cal);
        }
      },
      semanticsLabel: 'Calendar: $status',
      child: Row(children: [
        Icon(cal != null && cal.inCalendar(trip.tripId) ? Icons.event_available_rounded : Icons.calendar_month_rounded, color: AppTheme.text2),
        const SizedBox(width: 12),
        Expanded(child: Text('Calendar', style: AppText.body)),
        Flexible(child: Text(status, textAlign: TextAlign.end, style: AppText.label)),
        Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
      ]),
    );
  }

  Future<void> _sheet(BuildContext context, TripCalendarSync? cal) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Calendar', style: AppText.title),
            if (cal != null)
              ListenableBuilder(
                listenable: cal,
                builder: (_, _) => DsSwitchRow(
                  key: const Key('calendar_auto_switch'),
                  label: 'Add trips I accept to my calendar',
                  subtitle: cal.granted || !cal.enabled ? 'Updated when the time or place changes, removed when a trip is cancelled.' : 'Needs calendar access. Turn on to allow it.',
                  value: cal.enabled && (cal.granted || !cal.asked),
                  divider: false,
                  onChanged: (v) async {
                    if (v && !cal.granted) {
                      if (await cal.answer(allow: true) && ctx.mounted) await cal.sync(ctx.read<TripPlansService>().all);
                    } else {
                      await cal.setEnabled(v);
                    }
                  },
                ),
              ),
            if (trip.scheduledAt != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onShareIcs();
                },
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Send to another calendar app'),
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), alignment: Alignment.centerLeft),
              ),
          ]),
        ),
      ),
    );
  }
}
