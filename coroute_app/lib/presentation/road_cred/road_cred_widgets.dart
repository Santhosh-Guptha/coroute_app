import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../../domain/road_cred/road_cred_levels.dart';

/// v3.62 Road cred building blocks (design canvas "CoRoute v3.62 Redesign", boards Rew_*). Colours come from the
/// theme tokens ([AppTheme]), so light and dark both work. Every control has a TalkBack label and a 48 dp target.

/// A v3.62 string (strings_v362.dart).
String rcT(String key, [Map<String, Object?> args = const {}]) => L10n.t(key, args);

/// The exact safety line the boards carry under every Road cred board.
String get rcSafetyLine => rcT('v362.rc.fair.safety');

/// Tier colours, from the theme tokens only.
Color tierColor(BadgeTier t) => switch (t) {
      BadgeTier.common => AppTheme.text2,
      BadgeTier.rare => AppTheme.accentText,
      BadgeTier.epic => AppTheme.warnText,
      BadgeTier.legendary => AppTheme.accentStrong,
    };

Color tierTint(BadgeTier t) => switch (t) {
      BadgeTier.common => AppTheme.soft,
      BadgeTier.rare => AppTheme.tint,
      BadgeTier.epic => AppTheme.warnTint,
      BadgeTier.legendary => AppTheme.warnTint,
    };

/// The progress of a level ring: verified km toward the next level when it needs km, else the share of needs met.
double levelProgress(LevelStatus l) {
  final next = l.next;
  if (next == null) return 1;
  for (final n in next.needs) {
    if (n.key == 'km' && n.need > 0) return (n.have / n.need).clamp(0.0, 1.0).toDouble();
  }
  if (next.needs.isEmpty) return 0;
  return next.needs.where((n) => n.met).length / next.needs.length;
}

/// A screen of the Road cred family: header with back, then a scrolling column (content width 640).
class RcPage extends StatelessWidget {
  const RcPage({super.key, required this.title, this.subtitle, required this.children, this.trailing, this.bottom, this.onRefresh});
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Widget? trailing;

  /// A button pinned under the list (the boards' bottom action).
  final Widget? bottom;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    Widget list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: dsScreenPadding,
      children: [
        DsScreenHeader(title: title, subtitle: subtitle, onBack: () => Navigator.maybePop(context), trailing: trailing),
        const SizedBox(height: Space.s16),
        ...children,
      ],
    );
    final r = onRefresh;
    if (r != null) list = RefreshIndicator(onRefresh: r, child: list);
    final b = bottom;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: Column(
            children: [
              Expanded(child: list),
              if (b != null) Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 12), child: b),
            ],
          ),
        ),
      ),
    );
  }
}

/// Loading, error and empty states in plain words.
class RcLoading extends StatelessWidget {
  const RcLoading({super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Semantics(label: 'Loading', child: const Center(child: LoadingSpinner())),
      );
}

class RcError extends StatelessWidget {
  const RcError({super.key, required this.onRetry, this.title});
  final Future<void> Function() onRetry;
  final String? title;
  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: const Key('rc_error'),
        child: ErrorState(title: title ?? rcT('v362.rc.error.title'), message: rcT('v362.rc.error.sub'), onRetry: onRetry),
      );
}

class RcEmpty extends StatelessWidget {
  const RcEmpty({super.key, required this.icon, required this.title, this.message, this.actionLabel, this.onAction});
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: const Key('rc_empty'),
        child: EmptyState(icon: icon, title: title, message: message, primaryLabel: actionLabel, onPrimary: onAction),
      );
}

/// A playful title with a plain sub-line (the riding voice).
class RcVoice extends StatelessWidget {
  const RcVoice({super.key, required this.title, required this.sub});
  final String title;
  final String sub;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
          const SizedBox(height: 2),
          Text(sub, style: AppText.label),
        ],
      );
}

/// "Speed never counts." and the exact safety line, under the boards.
class RcFairPlay extends StatelessWidget {
  const RcFairPlay({super.key, this.speed = true});
  final bool speed;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.shield_outlined, size: 18, color: AppTheme.accentText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                speed ? '${rcT('v362.rc.fair.speed')} $rcSafetyLine' : rcSafetyLine,
                key: const Key('rc_fair_play'),
                style: AppText.caption.copyWith(color: AppTheme.text2),
              ),
            ),
          ],
        ),
      );
}

/// The lock a viewer sees in place of a hidden item: "Hidden by rider". Never a blank, never a 0.
class HiddenByRider extends StatelessWidget {
  const HiddenByRider({super.key, this.what});
  final String? what;
  @override
  Widget build(BuildContext context) => Semantics(
        label: what == null ? hiddenByRider : '$what: $hiddenByRider',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline_rounded, size: 16, color: AppTheme.text2),
            const SizedBox(width: 4),
            Flexible(child: Text(hiddenByRider, style: AppText.label.copyWith(color: AppTheme.text2))),
          ],
        ),
      );
}

/// The Road points chip ("2,140 RP").
class RpChip extends StatelessWidget {
  const RpChip({super.key, required this.points, this.onTap, this.inverse = false});
  final int points;
  final VoidCallback? onTap;
  final bool inverse;
  @override
  Widget build(BuildContext context) {
    final text = '${fmtThousands(points)} RP';
    final chip = Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: inverse ? AppTheme.card.withValues(alpha: 0.18) : AppTheme.warnTint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: inverse ? AppTheme.card.withValues(alpha: 0.4) : AppTheme.warnBorder),
      ),
      child: Text(text, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: inverse ? AppTheme.onPrimary : AppTheme.warnText)),
    );
    return Semantics(
      label: '${fmtThousands(points)} Road points',
      button: onTap != null,
      excludeSemantics: true,
      child: onTap == null ? chip : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Center(widthFactor: 1, child: chip))),
    );
  }
}

/// The level ring: progress toward the next level, the level number inside.
class LevelRing extends StatelessWidget {
  const LevelRing({super.key, required this.level, this.size = 96, this.onPrimary = false});
  final LevelStatus level;
  final double size;

  /// Drawn on the brand hero (white track).
  final bool onPrimary;

  String get semantic {
    final next = level.next;
    final head = 'Level ${level.n}, ${level.name}';
    return next == null ? '$head, top level' : '$head, ${next.headline}';
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 polish: the brand hero stays teal in dark mode, where onPrimary is
    // near-black, so the ring on the hero uses white text (kit rule:
    // white-on-teal) and a white 25% track.
    final fg = onPrimary ? Colors.white : AppTheme.text;
    // v3.62 polish: below 80 dp the fixed-size level name was scaled down to
    // 7-8 sp by the FittedBox; small rings show only "L4" (semantics keep the name).
    final showName = size >= 80;
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(
            progress: levelProgress(level),
            track: onPrimary ? Colors.white.withValues(alpha: 0.25) : AppTheme.border,
            fill: AppTheme.accentStrong,
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('L${level.n}', style: TextStyle(fontSize: size * 0.26, fontWeight: FontWeight.w800, color: fg, height: 1)),
                    if (showName) Text(level.name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.track, required this.fill});
  final double progress;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.09;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = track);
    if (progress > 0) canvas.drawArc(r, -math.pi / 2, math.pi * 2 * progress, false, p..color = fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.track != track || old.fill != fill;
}

/// One patch: the round stitched badge with its name and tier. Mystery patches show "???" and only the hint.
class PatchTile extends StatelessWidget {
  const PatchTile({super.key, required this.badge, this.onTap, this.size = 64, this.showHint = true, this.selected = false});
  final RiderBadge badge;
  final VoidCallback? onTap;
  final double size;
  final bool showHint;
  final bool selected;

  String get semantic {
    final b = badge;
    if (b.isMystery) return 'Mystery ${b.tier.label} patch. Hint: ${b.hint}';
    final state = b.earned ? 'earned' : (b.progressLine.isNotEmpty ? b.progressLine : 'not earned yet');
    return '${b.displayName}, ${b.tier.label} patch, $state${b.pinned ? ', pinned' : ''}${selected ? ', selected' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final b = badge;
    final c = tierColor(b.tier);
    final faded = !b.earned;
    final disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: faded ? AppTheme.soft : tierTint(b.tier),
        border: Border.all(color: selected ? AppTheme.accentText : c, width: selected ? 3 : (b.tier == BadgeTier.legendary ? 2.5 : 1.5)),
      ),
      child: Center(
        child: b.isMystery || (!b.earned && b.name == null)
            ? Text(RiderBadge.mysteryName, style: TextStyle(fontSize: size * 0.26, fontWeight: FontWeight.w800, color: AppTheme.text2))
            : Icon(b.earned ? Icons.military_tech_rounded : Icons.lock_outline_rounded, size: size * 0.45, color: faded ? AppTheme.text2 : c),
      ),
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(clipBehavior: Clip.none, children: [
          disc,
          if (b.pinned) Positioned(right: -2, top: -2, child: Icon(Icons.push_pin_rounded, size: 18, color: AppTheme.accentText)),
        ]),
        const SizedBox(height: 6),
        Text(b.displayName, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text)),
        Text(b.tier.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: c)),
        if (showHint && !b.earned)
          Text(b.progressLine.isNotEmpty ? b.progressLine : b.hint, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AppText.caption),
      ],
    );
    return Semantics(
      label: semantic,
      button: onTap != null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48, minWidth: 48), child: Padding(padding: const EdgeInsets.all(4), child: body)),
      ),
    );
  }
}

/// A grid of patch tiles that wraps to the width (3 or more per row; fewer at large text).
class PatchGrid extends StatelessWidget {
  const PatchGrid({super.key, required this.badges, this.onTap, this.selected = const {}});
  final List<RiderBadge> badges;
  final void Function(RiderBadge b)? onTap;
  final Set<String> selected;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final cols = math.max(2, (c.maxWidth / (104 * scale)).floor());
        final w = (c.maxWidth - (cols - 1) * 8) / cols;
        return Wrap(
          spacing: 8,
          runSpacing: 12,
          children: [
            for (final b in badges)
              SizedBox(
                width: w,
                child: PatchTile(key: Key('patch_${b.id}'), badge: b, selected: selected.contains(b.id), onTap: onTap == null ? null : () => onTap!(b)),
              ),
          ],
        );
      });
}

/// A filter row of chips (tier / state / period). 48 dp targets.
class RcFilter<T> extends StatelessWidget {
  const RcFilter({super.key, required this.values, required this.selected, required this.label, required this.onChanged, this.semanticsLabel});
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final String? semanticsLabel;
  @override
  Widget build(BuildContext context) => Semantics(
        label: semanticsLabel,
        container: true,
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final v in values)
              ChoiceChip(
                key: Key('rc_filter_${label(v).toLowerCase().replaceAll(' ', '_')}'),
                label: Text(label(v)),
                selected: v == selected,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => onChanged(v),
              ),
          ],
        ),
      );
}

/// A tappable row inside a card: title, plain sub-line, trailing value. 48 dp minimum.
class RcRow extends StatelessWidget {
  const RcRow({super.key, required this.title, this.sub, this.trailing, this.onTap, this.icon, this.semanticsLabel});
  final String title;
  final String? sub;
  final Widget? trailing;
  final VoidCallback? onTap;
  final IconData? icon;
  final String? semanticsLabel;
  @override
  Widget build(BuildContext context) {
    final s = sub;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 22, color: AppTheme.accentText), const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  if (s != null && s.isNotEmpty) Text(s, style: AppText.label),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            if (onTap != null && trailing == null) Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ],
        ),
      ),
    );
    return MergeSemantics(
      child: Semantics(
        label: semanticsLabel,
        button: onTap != null,
        child: onTap == null ? row : InkWell(onTap: onTap, child: row),
      ),
    );
  }
}

/// "Level 3 · Pack rider" line with the ring, used on the profile and the rider card.
String levelLine(LevelStatus l) => l.title;
