// v3.62 wave 5 building blocks for the Reviews and After the ride screens (boards Rev_* and After_*).
//
// Switches: the layout is behind `redesignV362`, the review features (v2 chips, Later, stay answers, helpful votes,
// delete with undo, report reasons, my reviews, route filters) behind `reviewsV2`, and every Road points number behind
// `roadCred`. Colours come from the theme tokens only, so light and dark both work. Every control has a TalkBack label
// and a 48 dp target.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/places/review_v2.dart';
import '../../domain/places/reviews_after_v362.dart';
import '../../domain/road_cred/rp_ledger.dart';
import '../widgets/feature_switch.dart';

/// A v3.62 string (strings_v362.dart).
String revT(String key, [Map<String, Object?> args = const {}]) => L10n.t(key, args);

extension RevFlags on BuildContext {
  bool get revRedesign => featureOn(FeatureFlagsService.redesignV362Flag);
  bool get revV2 => featureOn(FeatureFlagsService.reviewsV2Flag);
  bool get revCred => featureOn(FeatureFlagsService.roadCredFlag);

  /// Non-watching reads, for `show...` helpers and callbacks.
  bool get revRedesignNow => featureOnNow(FeatureFlagsService.redesignV362Flag);
  bool get revV2Now => featureOnNow(FeatureFlagsService.reviewsV2Flag);
}

/// The review points a review earns, from the gateway's values (null with `roadCred` off: no number is drawn).
int? reviewPointsOf(BuildContext context) {
  if (!context.revCred) return null;
  RoadCredService? rc;
  try {
    rc = context.read<RoadCredService?>();
  } catch (_) {
    rc = null;
  }
  if (rc == null || !rc.enabled) return null;
  final p = rc.pointsFor(RpReason.review);
  return p > 0 ? p : null;
}

/// "+10 RP", only when [points] is known (roadCred on).
class RevRpTag extends StatelessWidget {
  const RevRpTag(this.points, {super.key});
  final int? points;
  @override
  Widget build(BuildContext context) {
    final p = points;
    if (p == null || p <= 0) return const SizedBox.shrink();
    return Semantics(
      label: '$p Road points',
      excludeSemantics: true,
      child: Container(
        key: const Key('rev_rp_tag'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.warnBorder)),
        child: Text('+$p RP', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
      ),
    );
  }
}

/// The five faces of the stop nudge (Not good .. Loved it), 56 dp each, one tap is the rating.
class RevFaces extends StatelessWidget {
  const RevFaces({super.key, required this.value, required this.onChanged, this.enabled = true});
  final int value;
  final ValueChanged<int> onChanged;
  final bool enabled;

  static const List<IconData> _icons = [
    Icons.sentiment_very_dissatisfied_rounded,
    Icons.sentiment_dissatisfied_rounded,
    Icons.sentiment_neutral_rounded,
    Icons.sentiment_satisfied_rounded,
    Icons.sentiment_very_satisfied_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (var i = 1; i <= 5; i++)
          Semantics(
            button: true,
            selected: value == i,
            label: '${NudgeFaces.labelOf(i)}, $i of 5',
            excludeSemantics: true,
            onTap: enabled ? () => onChanged(i) : null,
            child: InkWell(
              key: ValueKey('rev_face_$i'),
              onTap: enabled ? () => onChanged(i) : null,
              borderRadius: BorderRadius.circular(14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_icons[i - 1], size: 32, color: value == i ? AppTheme.accentStrong : (value == 0 ? AppTheme.text2 : AppTheme.muted)),
                    Text(NudgeFaces.labelOf(i), style: AppText.caption.copyWith(color: value == i ? AppTheme.text : AppTheme.text2, fontWeight: value == i ? FontWeight.w800 : FontWeight.w500)),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Five large stars (48 dp targets), as the quick review board draws them.
class RevStars extends StatelessWidget {
  const RevStars({super.key, required this.value, required this.onChanged, this.enabled = true, this.keyPrefix = 'rev_star'});
  final int value;
  final ValueChanged<int> onChanged;
  final bool enabled;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: value == 0 ? 'Rating: not chosen' : 'Rating: $value of 5 stars',
      child: Wrap(alignment: WrapAlignment.center, children: [
        for (var i = 1; i <= 5; i++)
          IconButton(
            key: ValueKey('${keyPrefix}_$i'),
            iconSize: 40,
            constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
            tooltip: '$i star${i == 1 ? '' : 's'}',
            onPressed: enabled ? () => onChanged(i) : null,
            icon: Icon(i <= value ? Icons.star_rounded : Icons.star_outline_rounded, color: i <= value ? AppTheme.hyperAmber : AppTheme.muted),
          ),
      ]),
    );
  }
}

/// Rider chips (id, label). The two "every type" chips get the amber outline of the board.
class RevChips extends StatelessWidget {
  const RevChips({super.key, required this.chips, required this.selected, required this.onToggle, this.enabled = true, this.keyPrefix = 'rev_chip'});
  final List<(String, String)> chips;
  final Set<String> selected;
  final void Function(String id, bool on) onToggle;
  final bool enabled;
  final String keyPrefix;

  static List<(String, String)> v2For(String category) => [for (final c in ReviewChipsV2.forCategory(category)) (c.id, c.label)];

  @override
  Widget build(BuildContext context) {
    final every = {for (final c in ReviewChipsV2.everyType) c.id};
    return Wrap(spacing: Space.s8, runSpacing: Space.s4, children: [
      for (final c in chips)
        FilterChip(
          key: ValueKey('${keyPrefix}_${c.$1}'),
          label: Text(c.$2),
          selected: selected.contains(c.$1),
          showCheckmark: true,
          selectedColor: AppTheme.primarySoft,
          side: every.contains(c.$1) ? BorderSide(color: AppTheme.warnBorder, width: 1.5) : null,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: enabled ? (on) => onToggle(c.$1, on) : null,
        ),
    ]);
  }
}

/// A small heading in the riding voice: a bold title and a plain sub-line.
class RevHeading extends StatelessWidget {
  const RevHeading(this.title, {super.key, this.sub});
  final String title;
  final String? sub;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        if (sub != null && sub!.isNotEmpty) ...[const SizedBox(height: 2), Text(sub!, style: AppText.caption.copyWith(color: AppTheme.text2))],
      ]);
}

/// The plain shield line used under points (the exact safety sentence is passed in, never reworded).
class RevSafetyLine extends StatelessWidget {
  const RevSafetyLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.shield_outlined, size: 18, color: AppTheme.accentText),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]),
      );
}
