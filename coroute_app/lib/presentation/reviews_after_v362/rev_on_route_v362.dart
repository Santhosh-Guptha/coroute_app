// v3.62 wave 5 board Rev_OnRoute: "Fuel, chai, sleep: sorted", the rider picks along a planned route, for planning.
//
// Drawn by PlaceSuggestionsStrip (the trip planner) while `redesignV362` is on. The filters (Bike parking, Toilets,
// Open late, Stays) need `reviewsV2`; they narrow the picks the planner already loaded, by their top chips.
//
// The live cockpit pin of the board is NOT built: the cockpit's "liked ahead" card is live-ride code, left untouched.
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/places/place_suggestion.dart';
import '../../domain/places/review_v2.dart';
import 'rev_kit_v362.dart';

/// The filters, on the picks' top chips (the gateway's own filter groups: src/stop_intel.js).
enum OnRouteFilter {
  bikeParking('Bike parking'),
  toilets('Toilets'),
  openLate('Open late'),
  stays('Stays');

  const OnRouteFilter(this.label);
  final String label;

  bool matches(PlaceSuggestion s) => switch (this) {
        OnRouteFilter.bikeParking => s.bikeFriendly || s.topChips.any(ReviewChipsV2.isBikeFriendly),
        OnRouteFilter.toilets => s.topChips.any((c) => c == 'clean_toilets' || c == 'toilets'),
        OnRouteFilter.openLate => s.topChips.contains('open_late'),
        OnRouteFilter.stays => s.isStay,
      };

  /// Every picked filter must match.
  static List<PlaceSuggestion> apply(List<PlaceSuggestion> list, Set<OnRouteFilter> on) => [for (final s in list) if (on.every((f) => f.matches(s))) s];
}

class OnRouteStopsV362 extends StatefulWidget {
  const OnRouteStopsV362({super.key, required this.suggestions, this.onAdd, this.onClose});
  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion>? onAdd;
  final VoidCallback? onClose;

  @override
  State<OnRouteStopsV362> createState() => _OnRouteStopsV362State();
}

class _OnRouteStopsV362State extends State<OnRouteStopsV362> {
  final Set<OnRouteFilter> _on = {};
  final Set<String> _added = {};

  @override
  Widget build(BuildContext context) {
    final v2 = context.revV2;
    final list = v2 ? OnRouteFilter.apply(widget.suggestions, _on) : widget.suggestions;
    return Column(
      key: const Key('rev_on_route'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          Expanded(child: RevHeading(revT('v362.rev.route.title'), sub: revT('v362.rev.route.sub'))),
          if (widget.onClose != null) IconButton(tooltip: 'Hide', onPressed: widget.onClose, icon: const Icon(Icons.close_rounded)),
        ]),
        if (v2) ...[
          const SizedBox(height: Space.s8),
          Wrap(spacing: Space.s8, runSpacing: Space.s4, children: [
            for (final f in OnRouteFilter.values)
              FilterChip(
                key: ValueKey('rev_route_filter_${f.name}'),
                label: Text(f.label),
                selected: _on.contains(f),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (v) => setState(() => v ? _on.add(f) : _on.remove(f)),
              ),
          ]),
        ],
        const SizedBox(height: Space.s8),
        if (list.isEmpty) Text(revT('v362.rev.route.empty'), style: AppText.caption.copyWith(color: AppTheme.muted)),
        for (var i = 0; i < list.length; i++) _row(i + 1, list[i]),
        Text('Stop at one? We will ask how it was.', style: AppText.caption.copyWith(color: AppTheme.muted)),
      ],
    );
  }

  Widget _row(int n, PlaceSuggestion s) {
    final added = _added.contains(s.placeId);
    final chip = s.topChips.isEmpty ? '' : ReviewChipsV2.labelFor(s.topChips.first);
    final line = [
      s.subtitle,
      if (s.rating > 0) s.rating.toStringAsFixed(1),
      if (chip.isNotEmpty) chip,
      if (s.riders > 0) '${s.riders} rider${s.riders == 1 ? '' : 's'}',
    ].join(' · ');
    return Padding(
      key: ValueKey('rev_route_${s.placeId}'),
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: DsCard(
        padding: const EdgeInsets.fromLTRB(Space.s12, Space.s8, Space.s8, Space.s8),
        child: Row(children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: AppTheme.tint,
            child: s.isStay ? Icon(Icons.hotel_rounded, size: 18, color: AppTheme.accentText) : Text('$n', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText)),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
              Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          TextButton(
            key: ValueKey('rev_route_add_${s.placeId}'),
            onPressed: added || widget.onAdd == null
                ? null
                : () {
                    setState(() => _added.add(s.placeId));
                    widget.onAdd!(s);
                  },
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(added ? '✓ In trip' : 'Add stop'),
          ),
        ]),
      ),
    );
  }
}
