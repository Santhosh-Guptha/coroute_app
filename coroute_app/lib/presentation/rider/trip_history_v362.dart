part of 'trip_history_screen.dart';

// v3.62 wave 6 Profile_Rides ("Ride log"), behind `redesignV362`. Layout only: the same saved trips, the same quiet
// sync and pull to refresh, the same row ([_TripRow]) and the same report / replay on tap. New: kind chips (All,
// Solo, Group, Commute) and a period sheet ("Show rides from"), and month headers with their km and ride count
// ([RideLog], pure). The board's "Club" filter, "Pick dates", "Rename ride", "Delete from my log" and "Share card"
// are not drawn: a saved trip has no club, and trips are view-only on the phone (no rename or delete call).
extension _TripHistoryV362 on _TripHistoryScreenState {
  static String monthName(int m) =>
      const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1];

  Future<void> _pickPeriod() async {
    final p = await showAppSheet<RideLogPeriod>(
      context,
      title: osT('v362.pf.log.show'),
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        for (final p in RideLogPeriod.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OsChoiceTile(key: Key('log_period_${p.name}'), title: p.label, selected: p == _logPeriod, onTap: () => Navigator.pop(ctx, p)),
          ),
      ]),
    );
    if (p != null && mounted) _setLog(_logKind, p);
  }

  Widget _buildV362(BuildContext context) {
    final trips = context.watch<TripStorageService>().trips;
    final byId = {for (final t in trips) t.tripId: t};
    final kept = RideLog.filter(
      [for (final t in trips) RideLogEntry(id: t.tripId, startMs: t.startTimeEpochMs, km: t.totalDistanceKm, riders: t.riderCount, rideKind: t.rideKind, group: t.isGroupRide)],
      kind: _logKind,
      period: _logPeriod,
      now: DateTime.now(),
    );
    final months = RideLog.months(kept);
    final totals = _TripHistoryScreenState._totalsOf(trips);
    final subtitle = trips.isEmpty ? 'Every ride you finish is saved here' : '${formatDistance(totals.km * 1000)} · ${totals.rides} ${totals.rides == 1 ? 'ride' : 'rides'}';

    final Widget content;
    if (trips.isEmpty) {
      content = LayoutBuilder(
        builder: (context, c) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
          SizedBox(
            height: c.maxHeight,
            child: EmptyState(
              icon: Icons.route_rounded,
              title: 'No trips yet',
              message: 'Your rides are saved here when they end, with the route, stops and replay.',
              primaryLabel: 'Start Ride',
              onPrimary: () => RiderHomeScreen.selectTab(context, HomeTab.ride),
            ),
          ),
        ]),
      );
    } else {
      content = ListView(
        key: const Key('ride_log_list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          _TotalsHeader(rides: totals.rides, km: totals.km, ridingMs: totals.ridingMs),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final k in RideLogKind.values)
              ChoiceChip(
                key: Key('log_kind_${k.name}'),
                label: Text(k.label),
                selected: _logKind == k,
                showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => _setLog(k, _logPeriod),
              ),
            ActionChip(
              key: const Key('log_period'),
              avatar: Icon(Icons.calendar_month_rounded, size: 18, color: AppTheme.accentText),
              label: Text(_logPeriod.label),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onPressed: _pickPeriod,
            ),
          ]),
          const SizedBox(height: Space.s12),
          if (months.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(osT('v362.pf.log.empty'), key: const Key('log_empty'), textAlign: TextAlign.center, style: AppText.label),
            ),
          for (final m in months) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: Semantics(
                header: true,
                child: Row(children: [
                  Expanded(child: Text('${monthName(m.month)} ${m.year}'.toUpperCase(), style: AppText.overline)),
                  Flexible(
                    child: Text(
                      osT(m.rides == 1 ? 'v362.pf.log.monthOne' : 'v362.pf.log.month', {'km': formatDistance(m.km * 1000), 'n': m.rides}),
                      textAlign: TextAlign.end,
                      style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText),
                    ),
                  ),
                ]),
              ),
            ),
            for (final id in m.ids)
              if (byId[id] != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _TripRow(key: ValueKey(id), trip: byId[id]!, onTap: () => _open(byId[id]!)),
                ),
          ],
        ],
      );
    }

    return Scaffold(
      key: const Key('ride_log_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 840,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: DsScreenHeader(
                title: osT('v362.pf.log.title'),
                subtitle: subtitle,
                onBack: widget.embedded ? null : () => Navigator.maybePop(context),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  DsRoundButton(key: const Key('trips_ride_analytics'), icon: Icons.insights_rounded, label: 'Your ride analytics', onTap: () => RideAnalyticsScreen.open(context), size: 48),
                  const SizedBox(width: Space.s8),
                  if (context.featureOn('riderScore')) ...[
                    DsRoundButton(key: const Key('trips_rider_score'), icon: Icons.speed_rounded, label: 'Your rider score', onTap: () => RiderScoreScreen.open(context), size: 48),
                    const SizedBox(width: Space.s8),
                  ],
                  _NewRideButton(onTap: () => RiderHomeScreen.selectTab(context, HomeTab.ride)),
                ]),
              ),
            ),
            Expanded(
              child: LoadingState(
                loading: _isSyncing,
                hasData: trips.isNotEmpty,
                child: RefreshIndicator(color: AppTheme.accentText, onRefresh: _triggerSync, child: content),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
