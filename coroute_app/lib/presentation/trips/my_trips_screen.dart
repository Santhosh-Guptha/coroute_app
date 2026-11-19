import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../trip_planner/trip_planner_screen.dart';
import 'trip_invitation_screen.dart';
import 'trip_page_screen.dart';
import 'trip_widgets.dart';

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
    final svc = context.watch<TripPlansService>();
    final now = DateTime.now();
    final up = svc.upcoming, dr = svc.drafts, pa = svc.past;
    final list = switch (_tab) { _Tab.upcoming => up, _Tab.drafts => dr, _Tab.past => pa };
    final week = _tab == _Tab.upcoming ? [for (final t in list) if (TripPlanRules.thisWeek(t, now)) t] : list;
    final later = _tab == _Tab.upcoming ? [for (final t in list) if (!TripPlanRules.thisWeek(t, now)) t] : const <TripSummary>[];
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
              child: list.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 48),
                      if (svc.loading && !svc.loadedOnce)
                        const Center(child: CircularProgressIndicator())
                      else
                        EmptyState(
                          icon: Icons.event_note_rounded,
                          title: switch (_tab) { _Tab.upcoming => 'No trips planned', _Tab.drafts => 'No drafts', _Tab.past => 'No past trips yet' },
                          message: _tab == _Tab.drafts ? 'Drafts are trips without a date. Add a date when you know it, then invite riders.' : 'Plan a trip for later and invite riders.',
                        ),
                    ])
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
                      if (_tab == _Tab.upcoming && week.isNotEmpty) ...[const DsSectionHeader('This week'), const SizedBox(height: 8)],
                      for (final t in week) Padding(padding: const EdgeInsets.only(bottom: 10), child: TripCard(trip: t, onTap: () => _openTrip(t))),
                      if (later.isNotEmpty) ...[const SizedBox(height: 6), const DsSectionHeader('Later'), const SizedBox(height: 8)],
                      for (final t in later) Padding(padding: const EdgeInsets.only(bottom: 10), child: TripCard(trip: t, onTap: () => _openTrip(t))),
                    ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: DsButton(
              key: const Key('my_trips_plan'),
              label: 'Plan a trip',
              icon: Icons.add_rounded,
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TripPlannerScreen())),
            ),
          ),
        ]),
      ),
    );
  }
}
