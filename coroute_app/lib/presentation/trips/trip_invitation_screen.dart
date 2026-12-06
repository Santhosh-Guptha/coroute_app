import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/ride_kind.dart'; // v3.62 wave 4
import '../../domain/trips/trip_plan.dart';
import '../../domain/trips/trips_v362.dart'; // v3.62 wave 3
import '../home_trips_v362/ht_widgets_v362.dart';
import '../widgets/person.dart';
import 'trip_page_screen.dart';
import 'trip_widgets.dart';

part 'trip_invitation_v362.dart';

/// v3.64 design screen 7: an invitation to a planned trip, from a push, a link (/join/<code>) or a join code.
/// I'm going / Maybe / Can't go. Saying yes never shares location: that starts only with Join ride.
class TripInvitationScreen extends StatefulWidget {
  final String? tripId;
  final String? code;
  const TripInvitationScreen({super.key, this.tripId, this.code});

  static Route<void> route({String? tripId, String? code}) =>
      MaterialPageRoute<void>(builder: (_) => TripInvitationScreen(tripId: tripId, code: code), settings: const RouteSettings(name: '/trip-invitation'));

  static Future<void> open(BuildContext context, {String? tripId, String? code}) => Navigator.of(context).push(route(tripId: tripId, code: code));

  @override
  State<TripInvitationScreen> createState() => _TripInvitationScreenState();
}

class _TripInvitationScreenState extends State<TripInvitationScreen> {
  TripDetail? _d;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final svc = context.read<TripPlansService>();
    TripDetail? d;
    final code = widget.code;
    final id = widget.tripId;
    if (id != null) d = await svc.loadDetail(id);
    if (d == null && code != null) d = await svc.previewByCode(code);
    if (!mounted) return;
    setState(() {
      _d = d;
      _loading = false;
    });
  }

  Future<void> _answer(TripRsvp r) async {
    final d = _d;
    if (d == null) return;
    setState(() => _busy = true);
    final svc = context.read<TripPlansService>();
    final nav = Navigator.of(context);
    final out = await svc.rsvp(d.summary.tripId, r, code: widget.code);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!await handleTripResult(context, out)) return;
    if (r == TripRsvp.declined) {
      nav.maybePop();
      return;
    }
    nav.pushReplacement(TripPageScreen.route(d.summary.tripId));
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 3: the Trips_RSVP layout with `redesignV362` on (same load, same answer).
    if (htV362On(context)) return buildV362(context);
    final d = _d;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: DsRoundButton(icon: Icons.close_rounded, label: 'Close', size: 48, onTap: () => Navigator.of(context).maybePop()),
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Expanded(child: Padding(padding: EdgeInsets.all(16), child: SkeletonProfile(cards: 2)))
            else if (d == null)
              const Expanded(
                child: EmptyState(icon: Icons.event_busy_rounded, title: 'This invitation is not available', message: 'The trip may have been cancelled, or the code is wrong.'),
              )
            else ...[
              // v3.64 profiles everywhere: the host's picture; a tap opens their profile.
              Row(children: [
                if (d.host != null) ...[PersonAvatar(person: d.host!, size: 44), const SizedBox(width: 10)],
                Expanded(child: Text('${d.summary.hostFirstName.isEmpty ? 'A rider' : d.summary.hostFirstName} invited you to a trip', style: AppText.label)),
              ]),
              const SizedBox(height: 2),
              Text(d.summary.name, style: AppText.headline),
              const SizedBox(height: 14),
              DsCard(
                padding: const EdgeInsets.all(14),
                child: Column(children: [
                  _row('When', TripPlanRules.whenLabel(d.summary.scheduledAt)),
                  _row('Route', [d.summary.startName, d.summary.destinationName].where((x) => x.isNotEmpty).join(' to ') + (d.summary.roundTrip ? ' and back' : '') + (d.summary.distanceKm > 0 ? ' · ${d.summary.distanceKm.round()} km' : '')),
                  _row('Meet at', d.meetingPoint),
                  _row('Riders', d.summary.counts.going > 0 ? '${d.summary.counts.going} going' : ''),
                  _row('Pace', d.speedLimitKmh > 0 ? 'Up to ${d.speedLimitKmh} km/h' : ''),
                ]),
              ),
              const SizedBox(height: 12),
              DsCard(
                tinted: true,
                padding: const EdgeInsets.all(12),
                child: Text('Saying yes does not share your location. Sharing starts only when the ride starts and you tap Join ride.', style: AppText.label.copyWith(color: AppTheme.text2)),
              ),
              const Spacer(),
              if (d.summary.status != TripStatus.planned)
                Text(d.summary.status == TripStatus.live ? 'This ride has started. Ask the host for the code to join.' : 'This trip is over.', style: AppText.body, textAlign: TextAlign.center)
              else ...[
                DsButton(key: const Key('trip_invitation_going'), label: "I'm going", loading: _busy, onPressed: _busy ? null : () => _answer(TripRsvp.going)),
                const SizedBox(height: 10),
                // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
                // Size(0, 48) instead of a full-width minimum so FitRow can measure the label (FitRow sets the width).
                FitRow(gap: 10, runGap: 8, children: [
                  OutlinedButton(onPressed: _busy ? null : () => _answer(TripRsvp.maybe), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Maybe')),
                  OutlinedButton(onPressed: _busy ? null : () => _answer(TripRsvp.declined), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text("Can't go")),
                ]),
              ],
            ],
          ]),
        ),
      ),
    );
  }

  Widget _row(String a, String b) => b.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 84, child: Text(a, style: AppText.label)),
            Expanded(child: Text(b, style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
          ]),
        );
}
