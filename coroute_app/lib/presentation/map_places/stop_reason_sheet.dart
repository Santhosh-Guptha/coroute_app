import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_dwell.dart';
import '../../domain/places/stop_dwell.dart';
import 'place_review_sheet.dart';

/// v3.64 "Why did you stop here?" (a 60-120 min stop at a place the map does not know): one tap, big buttons.
/// Food or Stay continues to the rating sheet; the others are counted as road intelligence (fuel, breaks...).
Future<StopReason?> showStopReasonSheet(BuildContext context, {required int minutes}) {
  return showModalBottomSheet<StopReason>(
    context: context,
    sheetAnimationStyle: AppMotion.sheetStyleOf(context),
    useSafeArea: true,
    backgroundColor: AppTheme.card,
    constraints: const BoxConstraints(maxWidth: 600),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(Space.s24, Space.s16, Space.s24, Space.s24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Why did you stop here?', style: AppText.title),
        const SizedBox(height: Space.s4),
        Text('You stopped $minutes min. It helps us suggest good stops to the riders coming after you.',
            style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: Space.s16),
        Wrap(spacing: Space.s8, runSpacing: Space.s8, children: [
          for (final r in StopReason.values)
            ChoiceChip(
              key: ValueKey('stopReason_${r.wire}'),
              label: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), child: Text(r.label)),
              avatar: Icon(_iconOf(r), size: 20),
              selected: false,
              onSelected: (_) => Navigator.of(ctx).pop(r),
            ),
        ]),
        const SizedBox(height: Space.s12),
        TextButton(
          key: const ValueKey('stopReasonSkip'),
          onPressed: () => Navigator.of(ctx).pop(),
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          child: const Text('Not now'),
        ),
      ]),
    ),
  );
}

IconData _iconOf(StopReason r) => switch (r) {
      StopReason.food => Icons.restaurant_rounded,
      StopReason.stay => Icons.hotel_rounded,
      StopReason.fuel => Icons.local_gas_station_rounded,
      StopReason.rest => Icons.free_breakfast_rounded,
      StopReason.repair => Icons.build_rounded,
      StopReason.sightseeing => Icons.landscape_rounded,
      StopReason.other => Icons.more_horiz_rounded,
    };

/// Opens the right sheet for a review question: "Why did you stop here?" first when the stop was unclear, then the
/// rating sheet (with the points earned in the thank-you). True when a review or a reason was sent.
Future<bool> openPlaceReviewFlow(BuildContext context, PlaceReviewService service, PlaceReviewPrompt prompt) async {
  if (!prompt.askReason) {
    return await showPlaceReviewSheet(context, place: prompt.place, service: service, dwellMin: prompt.dwellMin) == true;
  }
  final reason = await showStopReasonSheet(context, minutes: prompt.dwellMin);
  if (reason == null || !context.mounted) return false;
  final review = await service.answerStopReason(prompt, reason);
  if (!context.mounted) return true;
  if (!review) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Thanks! That helps the riders coming after you.')));
    return true;
  }
  await showPlaceReviewSheet(context, place: PlaceReviewService.placeForReason(prompt, reason), service: service, dwellMin: prompt.dwellMin);
  return true;
}
