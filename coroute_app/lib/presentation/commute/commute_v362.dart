part of 'commute_screen.dart';

// v3.62 wave 3 Trips_Commute (design canvas "CoRoute v3.62 Redesign"): the same saved places, the same one-tap Start
// (with every gate in _start) and the same edit sheet, in the new layout. Shown only with `redesignV362` on. No points:
// a commute streak needs a gateway field (listed as a gap).

extension _CommuteV362 on _CommuteScreenState {
  Widget buildV362(BuildContext context) {
    final store = context.watch<SavedPlacesStore>();
    final places = store.places;
    final first = SavedPlaces.suggest(places, DateTime.now(), lat: _lat, lng: _lng);
    final rest = SavedPlaces.ordered(places, first: first).skip(first == null ? 0 : 1).toList();
    final name = (context.read<AuthService>().currentUserName ?? '').split(' ').first;
    return Scaffold(
      key: const Key('commute_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: DsScreenHeader(title: htT('v362.trips.commute.title'), subtitle: name.isEmpty ? _greeting : '$_greeting, $name', onBack: () => Navigator.of(context).maybePop()),
            ),
            Expanded(
              child: !store.loaded
                  ? const Padding(padding: EdgeInsets.all(16), child: SkeletonRows(count: 4))
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                      Semantics(header: true, child: Text('Where to today?', style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
                      const HtSafetyLine('Solo and quiet: no group alerts. Crash detection and SOS stay on.', key: Key('commute_safety_line')),
                      const SizedBox(height: 4),
                      if (first != null) _featured(first, isReturn: _isReturnFromHere(first, places)) else _emptyCard(),
                      if (rest.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(0, 16, 0, 6),
                          child: Semantics(header: true, child: Text(htT('v362.trips.commute.saved'), style: AppText.overline.copyWith(color: AppTheme.text2))),
                        ),
                      for (final p in rest) ...[_row(p, isReturn: _isReturnFromHere(p, places)), const SizedBox(height: 10)],
                      const SizedBox(height: 8),
                      if (places.length < SavedPlaces.maxPlaces)
                        OutlinedButton.icon(
                          key: const Key('commute_add_place'),
                          onPressed: () => _edit(),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Save a place'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        ),
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}
