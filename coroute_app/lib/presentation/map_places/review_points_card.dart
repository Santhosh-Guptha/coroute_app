import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_suggestion.dart';
import '../../data/services/feature_flags_service.dart';
import '../reviews_after_v362/rev_my_reviews_v362.dart';
import '../reviews_after_v362/rev_on_route_v362.dart';
import '../widgets/feature_switch.dart';

/// v3.64 "Review points" on my profile: earned by rating food stops and stays where I really stopped. Kept for
/// future rewards. Tap: the latest entries and how points are earned.
class ReviewPointsCard extends StatefulWidget {
  const ReviewPointsCard({super.key, required this.service});
  final PlaceReviewService service;

  @override
  State<ReviewPointsCard> createState() => _ReviewPointsCardState();
}

class _ReviewPointsCardState extends State<ReviewPointsCard> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.service.loadPoints());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          final p = widget.service.points;
          final row = DsListRow(
            key: const Key('profile_review_points'),
            icon: Icons.stars_rounded,
            label: 'Review points',
            value: p == null ? '—' : '${p.total}',
            divider: false,
            onTap: () => _open(context, p),
          );
          // v3.62 wave 5 (board Rev_MyReviews): "My reviews" under the row while reviewsV2 is on.
          final mine = context.featureOn(FeatureFlagsService.reviewsV2Flag);
          return DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: !mine
                ? row
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    row,
                    DsListRow(
                      key: const Key('profile_my_reviews'),
                      icon: Icons.rate_review_outlined,
                      label: 'My reviews',
                      divider: false,
                      onTap: () => MyReviewsScreenV362.open(context, widget.service),
                    ),
                  ]),
          );
        },
      );

  void _open(BuildContext context, ReviewPoints? p) {
    final fmt = DateFormat('d MMM');
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      constraints: const BoxConstraints(maxWidth: 600),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.s24, Space.s16, Space.s24, Space.s24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${p?.total ?? 0} review points', style: AppText.title),
          const SizedBox(height: Space.s4),
          Text('Rate the food stops and stays where you really stopped. Points are kept for future rewards.',
              style: AppText.body.copyWith(color: AppTheme.text2)),
          const SizedBox(height: Space.s12),
          Text('Rating +10 · Tags +5 · A few words +5 · A place CoRoute suggested +5 · Saying why you stopped +2 · up to ${p?.dayCap ?? 60} a day',
              style: AppText.caption.copyWith(color: AppTheme.muted)),
          const SizedBox(height: Space.s12),
          if (p == null || p.entries.isEmpty)
            Text('No points yet. Your next food stop or stay is a good start.', style: AppText.body)
          else
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final e in p.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(ReviewPoints.labelOf(e.kind)),
                    subtitle: Text([if (e.place != null && e.place!.isNotEmpty) e.place!, if (e.at > 0) fmt.format(DateTime.fromMillisecondsSinceEpoch(e.at))].join(' · ')),
                    trailing: Text(e.points >= 0 ? '+${e.points}' : '${e.points}', style: AppText.title.copyWith(fontSize: 16, color: e.points >= 0 ? AppTheme.brand : AppTheme.warnText)),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// v3.64 food / stay suggestions from other riders along a route: a small, skippable strip (never in the way).
/// Tap a card: [onOpen] (e.g. show it on the map or add it as a stop).
class PlaceSuggestionsStrip extends StatelessWidget {
  const PlaceSuggestionsStrip({super.key, required this.suggestions, this.onOpen, this.onClose});

  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion>? onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    if (suggestions.isEmpty) return const SizedBox.shrink();
    // v3.62 wave 5 (board Rev_OnRoute): the planning list while redesignV362 is on; this body is unchanged.
    if (context.featureOn(FeatureFlagsService.redesignV362Flag)) return OnRouteStopsV362(suggestions: suggestions, onAdd: onOpen, onClose: onClose);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Text('Riders liked these on your way', style: AppText.title.copyWith(fontSize: 15))),
        if (onClose != null) IconButton(tooltip: 'Hide', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
      ]),
      SizedBox(
        height: 112,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: suggestions.length,
          separatorBuilder: (_, _) => const SizedBox(width: Space.s8),
          itemBuilder: (context, i) {
            final s = suggestions[i];
            final cardWidth = (MediaQuery.sizeOf(context).width * 0.60).clamp(196.0, 240.0);
            return SizedBox(
              width: cardWidth,
              child: Card(
                key: ValueKey('placeSuggestion_${s.placeId}'),
                margin: EdgeInsets.zero,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onOpen == null ? null : () => onOpen!(s),
                  child: Padding(
                    padding: const EdgeInsets.all(Space.s12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(s.isStay ? Icons.hotel_rounded : Icons.restaurant_rounded, size: 18, color: AppTheme.brand),
                        const SizedBox(width: 6),
                        Expanded(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15))),
                      ]),
                      const SizedBox(height: 4),
                      Text(s.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
                      const Spacer(),
                      if (s.bikeFriendly) Text('Bike friendly', style: AppText.caption.copyWith(color: AppTheme.brand)),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      Text('Stop at one? We will ask how it was.', style: AppText.caption.copyWith(color: AppTheme.muted)),
    ]);
  }
}
