import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../garage/complete_bike_sheet.dart' show BikeGateResult;
import '../ride_ready/ride_ready_screen.dart'; // v3.62 fix C
import '../widgets/person.dart';
import 'trip_widgets.dart';

/// v3.64 design screen 9: "Start the ride now?" (host / co-host). Starting turns on live location, crash detection and
/// ride alerts for the host; riders get Ride started and join with one tap. Only this opens the host's cockpit.
class TripStartSheet extends StatefulWidget {
  final TripSummary trip;
  const TripStartSheet({super.key, required this.trip});

  static Future<void> show(BuildContext context, TripSummary trip) async {
    context.read<TripPlansService>().loadDetail(trip.tripId).ignore();
    await showAppSheet<void>(context, isScrollControlled: true, builder: (_) => TripStartSheet(trip: trip));
  }

  @override
  State<TripStartSheet> createState() => _TripStartSheetState();
}

class _TripStartSheetState extends State<TripStartSheet> {
  bool _busy = false;

  Future<void> _start() async {
    setState(() => _busy = true);
    final svc = context.read<TripPlansService>();
    final nav = Navigator.of(context);
    // v3.62 fix C (redesignV362 on): planning asked nothing, so the one "Ready to ride" screen asks here, where the
    // ride starts (permissions, the first-ride phone check, safety items). Off: unchanged.
    if (RideReadyGate.enabled) {
      final r = await RideReadyGate.ensure(context);
      if (!mounted) return;
      if (r == BikeGateResult.cancelled) {
        setState(() => _busy = false);
        return;
      }
    }
    final r = await svc.start(widget.trip.tripId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!await handleTripResult(context, r)) return;
    // The live ride is now active: the home shell shows the cockpit on the Ride tab.
    nav.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService>();
    final d = svc.detail(widget.trip.tripId);
    final going = d?.riders.where((r) => r.rsvp == TripRsvp.going && r.role != TripRole.host).toList() ?? const <TripRider>[];
    final maybe = d?.riders.where((r) => r.rsvp == TripRsvp.maybe).toList() ?? const <TripRider>[];
    final onWay = {for (final p in svc.headingRiders(widget.trip.tripId)) p.userId};
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const AppSheetHeader(title: 'Start the ride now?'),
          if (going.isEmpty && maybe.isEmpty)
            Text('Nobody has said they are going yet. You can still start and share the code.', style: AppText.body.copyWith(color: AppTheme.text2))
          else ...[
            for (final r in going.take(8))
              _row(onWay.contains(r.userId) || r.heading ? AppTheme.warning : AppTheme.success,
                  onWay.contains(r.userId) || r.heading ? '${r.firstName} is on the way' : '${r.firstName} is going', r),
            for (final r in maybe.take(4)) _row(AppTheme.muted, '${r.firstName} (maybe)', r),
            const SizedBox(height: 4),
            Text('Where riders are shows only for those who tapped Heading to the meeting point.', style: AppText.caption),
          ],
          const SizedBox(height: 12),
          DsCard(
            tinted: true,
            padding: const EdgeInsets.all(12),
            child: Text('Starting turns on live location, crash detection and ride alerts for everyone who joins. Riders get Ride started and join with one tap.',
                style: AppText.label.copyWith(color: AppTheme.text2)),
          ),
          const SizedBox(height: 14),
          DsButton(key: const Key('trip_start_confirm'), label: 'Start ride and open cockpit', icon: Icons.play_arrow_rounded, loading: _busy, onPressed: _busy ? null : _start),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () {
                    svc.snoozeStart(widget.trip.tripId);
                    Navigator.of(context).pop();
                  },
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: const Text('Not yet (ask again in 10 min)'),
          ),
        ]),
      ),
    );
  }

  // v3.64 profiles everywhere: the rider's picture with a status dot (green going, amber on the way, grey maybe).
  Widget _row(Color dot, String text, TripRider r) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          PersonAvatar(
            person: r.person,
            size: 32,
            tappable: false,
            badge: Container(width: 12, height: 12, decoration: BoxDecoration(color: dot, shape: BoxShape.circle, border: Border.all(color: AppTheme.surface, width: 2))),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: AppText.body)),
        ]),
      );
}
