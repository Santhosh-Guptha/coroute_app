import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/moving_detector.dart';
import '../../domain/trips/trip_plan.dart';
import 'my_trips_screen.dart';
import 'trip_invitation_screen.dart';
import 'trip_page_screen.dart';
import 'trip_start_sheet.dart';
import 'trip_widgets.dart';

/// v3.64 design screens 4 and 10 on Home: "Your trips" (the next trip and invitations, See all), the host's
/// "Ready to start?" card around the planned time (with "Have you started riding?" when the phone is moving), and
/// "Ride started" with Join ride / Running late / Can't come for riders of a trip that just went live.
/// Hidden when there are no trips. Never shown while I am on a live ride (Home is replaced by the cockpit then).
class HomeTripsSection extends StatefulWidget {
  const HomeTripsSection({super.key});

  @override
  State<HomeTripsSection> createState() => _HomeTripsSectionState();
}

class _HomeTripsSectionState extends State<HomeTripsSection> with WidgetsBindingObserver {
  Timer? _tick;
  StreamSubscription<Position>? _posSub;
  final MovingDetector _moving = MovingDetector();
  String? _watching;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Chips like "Starts in 40 min" and the start window move with the clock.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<TripPlansService?>()?.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _posSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _posSub?.cancel();
      _posSub = null;
      _watching = null;
      _moving.reset();
    } else if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  /// "Have you started riding?": only for the host of a trip inside its ±60 min window, only while Home is shown,
  /// positions stay on the phone.
  void _watchMoving(TripSummary? due) {
    if (due?.tripId == _watching) return;
    _posSub?.cancel();
    _posSub = null;
    _moving.reset();
    _watching = due?.tripId;
    if (due == null) return;
    Geolocator.checkPermission().then((p) {
      if (!mounted || _watching != due.tripId || p == LocationPermission.denied || p == LocationPermission.deniedForever) return;
      _posSub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 20)).listen((pos) {
        final ask = _moving.feed(lat: pos.latitude, lng: pos.longitude, speedKmh: pos.speed * 3.6, nowMs: DateTime.now().millisecondsSinceEpoch, accuracyM: pos.accuracy);
        if (ask) _askStarted(due);
      }, onError: (_) {});
    });
  }

  Future<void> _askStarted(TripSummary t) async {
    if (_asking || !mounted) return;
    _asking = true;
    final start = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('trip_started_riding_prompt'),
        title: const Text('Have you started riding?'),
        content: Text('Start ${t.name} so your riders can join and crash detection is on.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Start ride')),
        ],
      ),
    );
    _asking = false;
    if (!mounted) return;
    if (start == true) {
      await TripStartSheet.show(context, t);
    } else {
      _moving.notYet(DateTime.now().millisecondsSinceEpoch);
    }
  }

  Future<void> _join(TripSummary t) async {
    final r = await context.read<TripPlansService>().joinLive(t.tripId);
    if (mounted) await handleTripResult(context, r);
  }

  Future<void> _late(TripSummary t) async {
    final eta = await askLateEta(context);
    if (eta == null || !mounted) return;
    final r = await context.read<TripPlansService>().late(t.tripId, eta);
    if (mounted) await handleTripResult(context, r, okMessage: 'The group knows you are about $eta min away.');
  }

  Future<void> _decline(TripSummary t) async {
    final r = await context.read<TripPlansService>().rsvp(t.tripId, TripRsvp.declined);
    if (mounted) await handleTripResult(context, r);
  }

  Future<void> _cantCome(TripSummary t) async {
    final r = await context.read<TripPlansService>().rsvp(t.tripId, TripRsvp.declined);
    if (mounted) await handleTripResult(context, r, okMessage: '${t.hostFirstName.isEmpty ? 'The host' : t.hostFirstName} was told.');
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService?>();
    if (svc == null) return const SizedBox.shrink(); // tests / builds without planned trips
    final live = svc.liveToJoin;
    final next = svc.nextTrip;
    final invites = svc.invitations.take(2).toList();
    final due = next != null && svc.startPromptDue(next) ? next : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watchMoving(due);
    });
    // v3.64 fix: an "Older plan" (a not-started ride room from an older gateway or build) shows here too, so a
    // planned trip is never invisible on Home and never opens the cockpit by itself.
    final older = context.watch<ConvoyService?>()?.legacyPlannedRoom;
    final total = svc.upcoming.length + svc.drafts.length + (older != null ? 1 : 0);
    if (live.isEmpty && next == null && invites.isEmpty) {
      if (total == 0) return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: Space.s16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final t in live) ...[_liveCard(t), const SizedBox(height: Space.s12)],
        if (due != null) ...[_readyCard(due), const SizedBox(height: Space.s12)],
        DsSectionHeader(
          'Your trips',
          trailing: TextButton(
            key: const Key('home_trips_see_all'),
            onPressed: () => MyTripsScreen.open(context),
            style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
            child: Text(total > 0 ? 'See all ($total)' : 'See all'),
          ),
        ),
        const SizedBox(height: Space.s8),
        if (next != null && due == null && next.status != TripStatus.live) ...[
          TripCard(trip: next, onTap: () => TripPageScreen.open(context, next.tripId)),
          const SizedBox(height: Space.s12),
        ],
        if (older != null && next == null) ...[
          DsCard(
            key: const Key('home_trip_older_plan'),
            onTap: () => MyTripsScreen.open(context),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(older.name.isEmpty ? 'Planned ride' : older.name, style: AppText.title),
              const SizedBox(height: 4),
              Text('Planned, not started. Open My trips to start or cancel it.', style: AppText.body),
            ]),
          ),
          const SizedBox(height: Space.s12),
        ],
        for (final t in invites) ...[_inviteCard(t), const SizedBox(height: Space.s12)],
      ]),
    );
  }

  Widget _liveCard(TripSummary t) => DsCard(
        key: Key('home_trip_live_${t.tripId}'),
        borderColor: AppTheme.primary,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: StatusColors.critical, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Text('LIVE', style: AppText.caption.copyWith(color: StatusColors.critical, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          Text('${t.hostFirstName.isEmpty ? 'The host' : t.hostFirstName} started ${t.name}', style: AppText.title),
          const SizedBox(height: 10),
          DsButton(label: 'Join ride', icon: Icons.two_wheeler_rounded, onPressed: () => _join(t)),
          const SizedBox(height: 8),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 44)
          // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
          FitRow(gap: 8, runGap: 8, children: [
            OutlinedButton(onPressed: () => _late(t), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('Running late')),
            OutlinedButton(onPressed: () => _cantCome(t), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text("Can't come")),
          ]),
          const SizedBox(height: 6),
          Text('Your cockpit opens when you tap Join ride. Location sharing and crash detection start then.', style: AppText.caption),
        ]),
      );

  Widget _readyCard(TripSummary t) => DsCard(
        key: Key('home_trip_ready_${t.tripId}'),
        accent: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Ready to start ${t.name}?', style: AppText.title),
          const SizedBox(height: 4),
          Text('${TripPlanRules.whenLabel(t.scheduledAt)} · ${TripPlanRules.countsLine(t.counts)}', style: AppText.label),
          const SizedBox(height: 10),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 48)
          // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
          FitRow(gap: 8, runGap: 8, children: [
            DsButton(label: 'Start ride', height: 48, onPressed: () => TripStartSheet.show(context, t)),
            OutlinedButton(onPressed: () => TripPageScreen.open(context, t.tripId), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Open trip')),
          ]),
        ]),
      );

  Widget _inviteCard(TripSummary t) => DsCard(
        key: Key('home_trip_invite_${t.tripId}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${t.hostFirstName.isEmpty ? 'A rider' : t.hostFirstName} invited you', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
          Text('${t.name} · ${TripPlanRules.whenLabel(t.scheduledAt)}', style: AppText.label),
          const SizedBox(height: 10),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 44)
          // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
          FitRow(gap: 8, runGap: 8, children: [
            DsButton(label: 'See invitation', height: 44, onPressed: () => TripInvitationScreen.open(context, tripId: t.tripId)),
            OutlinedButton(
              onPressed: () => _decline(t),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              child: const Text('Not this time'),
            ),
          ]),
        ]),
      );
}
