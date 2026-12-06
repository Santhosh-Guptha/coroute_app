import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/legacy_plan.dart';
import '../../domain/trips/trip_plan.dart';
import '../../domain/ride/ride_kind.dart';
import '../../domain/trips/trips_v362.dart'; // v3.62 wave 3
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_trips_v362/trips_v362_screens.dart';
import '../garage/complete_bike_sheet.dart' show BikeGateResult;
import '../ride_ready/ride_ready_screen.dart'; // v3.62 fix C
import '../rides/ride_kind_picker_screen.dart';
import 'trip_invitation_screen.dart';
import 'trip_page_screen.dart';
import 'trip_widgets.dart';

part 'my_trips_v362.dart';

enum _Tab { upcoming, drafts, past }

/// v3.64 design screen 5: My trips (Upcoming / Drafts / Past). Upcoming is grouped This week / Later.
class MyTripsScreen extends StatefulWidget {
  const MyTripsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyTripsScreen(), settings: const RouteSettings(name: '/my-trips')));

  @override
  State<MyTripsScreen> createState() => _MyTripsScreenState();
}

class _MyTripsScreenState extends State<MyTripsScreen> {
  _Tab _tab = _Tab.upcoming;

  /// v3.62 wave 3 (Trips_List, `redesignV362` on): the kind / my-part filter.
  TripsFilter _filter = TripsFilter.none;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<TripPlansService>().refresh(force: true));
  }

  void _openTrip(TripSummary t) {
    if (t.isPendingInvite) {
      TripInvitationScreen.open(context, tripId: t.tripId);
    } else {
      TripPageScreen.open(context, t.tripId);
    }
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 3: the Trips_List layout with `redesignV362` on (same lists and actions).
    if (htV362On(context)) return buildV362(context);
    final svc = context.watch<TripPlansService>();
    final now = DateTime.now();
    final up = svc.upcoming, dr = svc.drafts, pa = svc.past;
    final list = switch (_tab) { _Tab.upcoming => up, _Tab.drafts => dr, _Tab.past => pa };
    // v3.64 "Older plan" (a PLANNING ride room of build 10036; LegacyPlanRules): shown first in Upcoming.
    final convoys = context.watch<ConvoyService?>();
    final legacy = _tab == _Tab.upcoming ? convoys?.legacyPlannedRoom : null;
    final week = _tab == _Tab.upcoming ? [for (final t in list) if (TripPlanRules.thisWeek(t, now)) t] : list;
    final later = _tab == _Tab.upcoming ? [for (final t in list) if (!TripPlanRules.thisWeek(t, now)) t] : const <TripSummary>[];
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: DsScreenHeader(title: 'My trips', onBack: () => Navigator.of(context).maybePop()),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DsSegment<_Tab>(
              values: _Tab.values,
              selected: _tab,
              label: (t) => switch (t) {
                _Tab.upcoming => 'Upcoming${up.isEmpty ? '' : ' ${up.length}'}',
                _Tab.drafts => 'Drafts${dr.isEmpty ? '' : ' ${dr.length}'}',
                _Tab.past => 'Past',
              },
              onChanged: (t) => setState(() => _tab = t),
            ),
          ),
          if (svc.error != null)
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text(svc.error!, style: AppText.caption)),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => svc.refresh(force: true),
              child: list.isEmpty && legacy == null
                  ? ListView(children: [
                      const SizedBox(height: 48),
                      if (svc.loading && !svc.loadedOnce)
                        const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: SkeletonRows(count: 4))
                      else
                        EmptyState(
                          icon: Icons.event_note_rounded,
                          title: switch (_tab) { _Tab.upcoming => 'No trips planned', _Tab.drafts => 'No drafts', _Tab.past => 'No past trips yet' },
                          message: _tab == _Tab.drafts ? 'Drafts are trips without a date. Add a date when you know it, then invite riders.' : 'Plan a trip for later and invite riders.',
                          primaryLabel: 'Plan a trip',
                          onPrimary: () => RideKindPickerScreen.open(context),
                        ),
                    ])
                  : CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        if (legacy != null && convoys != null)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                            sliver: SliverToBoxAdapter(child: _LegacyPlanCard(convoys: convoys)),
                          ),
                        if (_tab == _Tab.upcoming && week.isNotEmpty)
                          SliverMainAxisGroup(
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                sliver: SliverPersistentHeader(
                                  pinned: true,
                                  delegate: StickySectionDelegate(title: 'This week', textScale: textScale),
                                ),
                              ),
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                                sliver: SliverList.builder(
                                  itemCount: week.length,
                                  itemBuilder: (_, i) => Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: TripCard(trip: week[i], onTap: () => _openTrip(week[i])),
                                  ),
                                ),
                              ),
                            ],
                          )
                        else if (week.isNotEmpty)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                            sliver: SliverList.builder(
                              itemCount: week.length,
                              itemBuilder: (_, i) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: TripCard(trip: week[i], onTap: () => _openTrip(week[i])),
                              ),
                            ),
                          ),
                        if (later.isNotEmpty)
                          SliverMainAxisGroup(
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                                sliver: SliverPersistentHeader(
                                  pinned: true,
                                  delegate: StickySectionDelegate(title: 'Later', textScale: textScale),
                                ),
                              ),
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                                sliver: SliverList.builder(
                                  itemCount: later.length,
                                  itemBuilder: (_, i) => Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: TripCard(trip: later[i], onTap: () => _openTrip(later[i])),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: DsButton(
              key: const Key('my_trips_plan'),
              label: 'Plan a trip',
              icon: Icons.add_rounded,
              onPressed: () => RideKindPickerScreen.open(context), // v3.57.7 ride kinds
            ),
          ),
        ]),
      ),
    );
  }
}

/// v3.64 an older plan (PLANNING ride room of build 10036): Start ride / Cancel plan for its host, Open ride / Leave
/// for a rider. Not a live ride until it starts (no cockpit, tracking or crash detection before).
class _LegacyPlanCard extends StatefulWidget {
  final ConvoyService convoys;
  const _LegacyPlanCard({required this.convoys});

  @override
  State<_LegacyPlanCard> createState() => _LegacyPlanCardState();
}

class _LegacyPlanCardState extends State<_LegacyPlanCard> {
  bool _busy = false;

  Future<void> _run(Future<String?> Function() f, {bool startsRide = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    // v3.62 fix C (redesignV362 on): starting my old planned ride asks the one "Ready to ride" screen first (its
    // planning asked nothing). Opening someone else's plan, or the switch off: unchanged.
    if (startsRide && RideReadyGate.enabled) {
      final r = await RideReadyGate.ensure(context);
      if (!mounted) return;
      if (r == BikeGateResult.cancelled) {
        setState(() => _busy = false);
        return;
      }
    }
    final err = await f();
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(err), behavior: SnackBarBehavior.floating));
      return;
    }
    // Started / opened: back to the shell, which shows the live ride.
    if (widget.convoys.legacyPlannedRoom == null && widget.convoys.activeConvoy != null) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _cancel(bool mine) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(mine ? 'Cancel this plan?' : 'Leave this plan?'),
        content: Text(mine ? 'Riders who joined it will see the ride ended.' : 'You can join again with the code.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(mine ? 'Cancel plan' : 'Leave')),
        ],
      ),
    );
    if (ok == true) await _run(widget.convoys.cancelLegacyPlan);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.convoys.legacyPlannedRoom;
    if (c == null) return const SizedBox.shrink();
    final mine = widget.convoys.legacyPlanIsMine;
    final (primary, secondary) = LegacyPlanRules.actions(mine: mine);
    return DsCard(
      semanticsLabel: '${LegacyPlanRules.label}: ${c.name}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(LegacyPlanRules.label.toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text2)),
        const SizedBox(height: 4),
        Text(c.name.isEmpty ? 'Planned ride' : c.name, style: AppText.title),
        const SizedBox(height: 2),
        Text(LegacyPlanRules.subtitle(mine: mine, scheduledAtMs: c.scheduledAt), style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 12),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
        FitRow(gap: 10, runGap: 8, children: [
          DsButton(
            key: const Key('legacy_plan_primary'),
            label: primary,
            loading: _busy,
            onPressed: _busy ? null : () => _run(mine ? widget.convoys.startLegacyPlan : widget.convoys.openLegacyPlan, startsRide: mine),
          ),
          DsButton(
            key: const Key('legacy_plan_secondary'),
            label: secondary,
            tone: DsButtonTone.outline,
            onPressed: _busy ? null : () => _cancel(mine),
          ),
        ]),
      ]),
    );
  }
}
