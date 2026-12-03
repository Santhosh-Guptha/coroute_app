import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../data/services/safety_service.dart';
import '../../domain/home/home_layout_v362.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../road_cred/rew_hub_screen.dart';
import '../road_cred/rew_patches_screen.dart';
import '../road_cred/road_cred_widgets.dart';
import '../widgets/emergency_sos_sheet.dart';
import '../widgets/feature_switch.dart';

/// v3.62 wave 3 Home, Explore and Trips building blocks (design canvas "CoRoute v3.62 Redesign", boards Home_*,
/// Exp_*, Trip_* and Trips_*). Colours come from the theme tokens only, so light and dark both work; every control has
/// a TalkBack label and a 48 dp target.

/// The new Home, Explore and Trips screens show only with `redesignV362` on (watching; for build methods).
bool htV362On(BuildContext context) => context.featureOn(FeatureFlagsService.redesignV362Flag);

/// Same, for taps and `open` helpers (no rebuild subscription).
bool htV362OnNow(BuildContext context) => context.featureOnNow(FeatureFlagsService.redesignV362Flag);

/// Road points, level and patches on these screens: `roadCred` on and the service provided. Never on safety screens.
bool htCredOn(BuildContext context) => context.featureOn(FeatureFlagsService.roadCredFlag) && context.read<RoadCredService?>() != null;

/// The Road cred summary when it may show (null when `roadCred` is off or nothing is loaded).
RoadCredSummary? htCred(BuildContext context) => htCredOn(context) ? context.watch<RoadCredService>().summary : null;

/// A v3.62 string (strings_v362.dart).
String htT(String key, [Map<String, Object?> args = const {}]) => rcT(key, args);

/// The Emergency key of every Home state: the same key, label and sheet as the v3.59 Home ([EmergencySosSheet] with
/// the last fix), drawn as the board's red pill. [wide] = full width (text x2 moves it under the name).
class HtEmergencyButton extends StatelessWidget {
  const HtEmergencyButton({super.key, this.wide = false});
  final bool wide;

  /// The exact TalkBack label of the v3.59 Home Emergency button.
  static const String semanticLabel = 'Emergency: call your contact or 112, share your location';

  static void open(BuildContext context) {
    AppHaptics.medium();
    final f = context.read<SafetyService?>()?.lastFix;
    EmergencySosSheet.show(context, lat: f?.lat ?? 0, lng: f?.lng ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: () => open(context),
      child: Material(
        key: const Key('home_emergency'),
        color: AppTheme.sos,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => open(context),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: 48, minWidth: wide ? double.infinity : 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Icon(Icons.sos_rounded, color: Colors.white, size: 20),
                  SizedBox(width: 6),
                  Flexible(child: Text('Emergency', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The level and Road points chip under the name ("Pack rider · 640 RP"); opens the Road cred hub. Nothing when
/// `roadCred` is off or nothing is loaded.
///
/// v3.62 QA fix: on Home the chip sits in the name column beside Alerts, Emergency and the avatar (about 140 dp on a
/// 411 dp phone), where "Road captain · 5,574 RP" was cut to "Road captain · …". The chip now shows the longest label
/// that fits at the rider's text size: the full line, then the level name, then "L4". Text is never shrunk (large
/// text stays large); TalkBack always reads the full line.
class HtLevelChip extends StatelessWidget {
  const HtLevelChip({super.key});

  /// Padding, star and gap around the text inside the pill (10 + 14 + 4 + 10, plus the 1 dp border each side).
  static const double _chrome = 40;

  /// The labels to try, longest first.
  static List<String> labelsFor(RoadCredSummary s) => [
        '${s.level.name} · ${fmtThousands(s.roadPoints)} RP',
        s.level.name,
        'L${s.level.n}',
      ];

  /// The first of [labels] that fits [maxWidth] (the whole pill) at [style] and [scaler]; the last one otherwise.
  static String pick(List<String> labels, double maxWidth, TextStyle style, TextScaler scaler, TextDirection dir) {
    if (!maxWidth.isFinite) return labels.first;
    final room = maxWidth - _chrome;
    for (final l in labels) {
      final tp = TextPainter(text: TextSpan(text: l, style: style), maxLines: 1, textScaler: scaler, textDirection: dir)..layout();
      final w = tp.width;
      tp.dispose();
      if (w.ceilToDouble() <= room) return l;
    }
    return labels.last;
  }

  @override
  Widget build(BuildContext context) {
    final s = htCred(context);
    if (s == null) return const SizedBox.shrink();
    final style = AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText);
    return LayoutBuilder(builder: (context, box) {
      final measure = DefaultTextStyle.of(context).style.merge(style);
      final text = pick(labelsFor(s), box.maxWidth, measure, MediaQuery.textScalerOf(context), Directionality.of(context));
      return _pill(context, s, text, style);
    });
  }

  Widget _pill(BuildContext context, RoadCredSummary s, String text, TextStyle style) {
    return Semantics(
      button: true,
      label: 'Level ${s.level.n}, ${s.level.name}, ${fmtThousands(s.roadPoints)} Road points',
      excludeSemantics: true,
      onTap: () => RewHubScreen.open(context),
      child: InkWell(
        key: const Key('ht_level_chip'),
        onTap: () => RewHubScreen.open(context),
        borderRadius: BorderRadius.circular(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppTheme.warnBorder)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.star_rounded, size: 14, color: AppTheme.warnText),
                const SizedBox(width: 4),
                Flexible(child: Text(text, key: const Key('ht_level_chip_text'), maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Next patch: ??? · Rare" with the progress the gateway sent, and the weekly streak. Opens the patch catalogue.
/// Nothing when `roadCred` is off, nothing is loaded, or every patch is earned.
class HtNextPatchCard extends StatelessWidget {
  const HtNextPatchCard({super.key});
  @override
  Widget build(BuildContext context) {
    final s = htCred(context);
    if (s == null) return const SizedBox.shrink();
    final b = nextPatch(s.badges);
    if (b == null && s.streakWeeks <= 0) return const SizedBox.shrink();
    final progress = b == null ? '' : (b.progressLine.isNotEmpty ? b.progressLine : b.hint);
    final label = b == null
        ? htT('v362.rc.streak.title', {'n': s.streakWeeks})
        : '${b.isMystery ? 'Next patch: mystery ${b.tier.label} patch' : nextPatchTitle(b)}${progress.isEmpty ? '' : ', $progress'}. Open patches';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => RewPatchesScreen.open(context),
      child: DsCard(
        key: const Key('ht_next_patch'),
        onTap: () => RewPatchesScreen.open(context),
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: b == null ? AppTheme.tint : tierTint(b.tier), border: Border.all(color: b == null ? AppTheme.accentText : tierColor(b.tier), width: 1.5)),
            alignment: Alignment.center,
            child: Text(b == null ? '${s.streakWeeks}' : '???', style: TextStyle(fontWeight: FontWeight.w800, color: b == null ? AppTheme.accentText : tierColor(b.tier))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (b != null) Text(nextPatchTitle(b), style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
              if (progress.isNotEmpty) Text(progress, style: AppText.label),
              if (s.streakWeeks > 0) Text(htT('v362.rc.streak.title', {'n': s.streakWeeks}), style: AppText.caption),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
      ),
    );
  }
}

/// A card with a playful title, an optional sub-line and an optional "⋮" menu (Home_CardMenus).
class HtCard extends StatelessWidget {
  const HtCard({super.key, required this.title, this.sub, required this.child, this.menu, this.trailing, this.padding = const EdgeInsets.fromLTRB(16, 12, 8, 14)});
  final String title;
  final String? sub;
  final Widget child;
  final VoidCallback? menu;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final s = sub;
    return DsCard(
      padding: padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                if (s != null && s.isNotEmpty) Text(s, style: AppText.caption),
              ]),
            ),
          ),
          ?trailing,
          if (menu != null)
            IconButton(
              tooltip: '$title options',
              onPressed: menu,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(Icons.more_vert_rounded, color: AppTheme.text2),
            ),
        ]),
        const SizedBox(height: 8),
        Padding(padding: const EdgeInsets.only(right: 8), child: child),
      ]),
    );
  }
}

/// A row of choice chips (When / Who / Kind / filters). 48 dp targets, wraps at large text.
class HtChoices<T> extends StatelessWidget {
  const HtChoices({super.key, required this.values, required this.selected, required this.label, required this.keyOf, required this.onChanged, this.semanticsLabel});
  final List<T> values;
  final Set<T> selected;
  final String Function(T) label;
  final String Function(T) keyOf;
  final ValueChanged<T> onChanged;
  final String? semanticsLabel;
  @override
  Widget build(BuildContext context) => Semantics(
        label: semanticsLabel,
        container: semanticsLabel != null,
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          for (final v in values)
            ChoiceChip(
              key: Key(keyOf(v)),
              label: Text(label(v)),
              selected: selected.contains(v),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => onChanged(v),
            ),
        ]),
      );
}

/// The safety line every ride form carries, word for word from the boards.
class HtSafetyLine extends StatelessWidget {
  const HtSafetyLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.shield_outlined, size: 18, color: AppTheme.accentText),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]),
      );
}

/// "SOS, crash detection and emergency texts are on in every ride." (Trip_KindOptions, Trip_OnePage, RideAloneNow).
const String htEveryRideSafety = 'SOS, crash detection and emergency texts are on in every ride.';

/// The big number with a caption under it ("148 km", "8 Going").
class HtStat extends StatelessWidget {
  const HtStat({super.key, required this.value, required this.label});
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$value $label',
        excludeSemantics: true,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: AppText.title.copyWith(fontWeight: FontWeight.w800, fontSize: 20))),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
        ]),
      );
}
