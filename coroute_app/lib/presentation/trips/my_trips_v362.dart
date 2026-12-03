part of 'my_trips_screen.dart';

// v3.62 wave 3 My trips (design canvas "CoRoute v3.62 Redesign", board Trips_List): the same lists, tabs, legacy plan
// card and trip opening as the v3.64 screen, in the new layout with the kind / my-part filter. Shown only with
// `redesignV362` on.

extension _MyTripsV362 on _MyTripsScreenState {
  Future<void> _v362Filter(List<TripSummary> all) async {
    final f = await TripsFilterSheet.show(context, _filter, (f) => f.apply(all).length);
    // ignore: invalid_use_of_protected_member
    if (f != null && mounted) setState(() => _filter = f);
  }

  Widget buildV362(BuildContext context) {
    final svc = context.watch<TripPlansService>();
    final now = DateTime.now();
    final up = svc.upcoming, dr = svc.drafts, pa = svc.past;
    final raw = switch (_tab) { _Tab.upcoming => up, _Tab.drafts => dr, _Tab.past => pa };
    final list = _filter.apply(raw);
    final convoys = context.watch<ConvoyService?>();
    final legacy = _tab == _Tab.upcoming ? convoys?.legacyPlannedRoom : null;
    final week = _tab == _Tab.upcoming ? [for (final t in list) if (TripPlanRules.thisWeek(t, now)) t] : list;
    final later = _tab == _Tab.upcoming ? [for (final t in list) if (!TripPlanRules.thisWeek(t, now)) t] : const <TripSummary>[];
    final weekend = up.where((t) => TripPlanRules.thisWeek(t, now)).length;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(0, 12, 0, 6), child: Semantics(header: true, child: Text(t, style: AppText.overline.copyWith(color: AppTheme.text2))));
    Widget card(TripSummary t) => Padding(padding: const EdgeInsets.only(bottom: 10), child: TripCardV362(trip: t, now: now, onTap: () => _openTrip(t)));
    return Scaffold(
      key: const Key('my_trips_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: DsScreenHeader(
                title: 'My trips',
                onBack: () => Navigator.of(context).maybePop(),
                trailing: Badge(
                  isLabelVisible: _filter.count > 0,
                  label: Text('${_filter.count}'),
                  child: DsRoundButton(key: const Key('my_trips_filter'), icon: Icons.tune_rounded, label: 'Filter trips', size: 48, onTap: () => _v362Filter(raw)),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => svc.refresh(force: true),
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  Semantics(header: true, child: Text(htT('v362.trips.list.title'), style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
                  Text(
                    up.isEmpty ? 'Nothing on the calendar yet' : '${up.length} ${up.length == 1 ? 'trip' : 'trips'} coming up${weekend > 0 ? ', $weekend this week' : ''}',
                    key: const Key('my_trips_count'),
                    style: AppText.label,
                  ),
                  const SizedBox(height: 10),
                  HtChoices<_Tab>(
                    values: _Tab.values,
                    selected: {_tab},
                    keyOf: (t) => 'my_trips_tab_${t.name}',
                    label: (t) => switch (t) {
                      _Tab.upcoming => 'Upcoming${up.isEmpty ? '' : ' ${up.length}'}',
                      _Tab.drafts => 'Drafts${dr.isEmpty ? '' : ' ${dr.length}'}',
                      _Tab.past => 'Past',
                    },
                    // ignore: invalid_use_of_protected_member
                    onChanged: (t) => setState(() => _tab = t),
                  ),
                  if (_filter.count > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Filter: ${[if (_filter.part != TripPart.any) _filter.part.label, if (_filter.kind != null) _filter.kind!.chip].join(' · ')}',
                        key: const Key('my_trips_filter_line'),
                        style: AppText.caption.copyWith(color: AppTheme.accentText),
                      ),
                    ),
                  if (svc.error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(svc.error!, style: AppText.caption)),
                  if (legacy != null && convoys != null) Padding(padding: const EdgeInsets.only(top: 12), child: _LegacyPlanCard(convoys: convoys)),
                  if (list.isEmpty && legacy == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 32),
                      child: svc.loading && !svc.loadedOnce
                          ? const SkeletonRows(count: 4)
                          : EmptyState(
                              icon: Icons.event_note_rounded,
                              title: _filter.count > 0 ? 'No trips match' : switch (_tab) { _Tab.upcoming => 'No trips planned', _Tab.drafts => 'No drafts', _Tab.past => 'No past trips yet' },
                              message: _tab == _Tab.drafts ? 'Drafts are trips without a date. Add a date when you know it, then invite riders.' : 'Plan a trip for later and invite riders.',
                              primaryLabel: 'Plan a trip',
                              onPrimary: () => RideKindPickerScreen.open(context),
                            ),
                    ),
                  if (_tab == _Tab.upcoming && week.isNotEmpty) head('This week'),
                  for (final t in week) card(t),
                  if (later.isNotEmpty) head('Later'),
                  for (final t in later) card(t),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: DsButton(key: const Key('my_trips_plan'), label: 'Plan a trip', icon: Icons.add_rounded, onPressed: () => RideKindPickerScreen.open(context)),
            ),
          ]),
        ),
      ),
    );
  }
}
