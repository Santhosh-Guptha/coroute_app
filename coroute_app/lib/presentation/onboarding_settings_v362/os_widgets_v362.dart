import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/safety_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../road_cred/road_cred_widgets.dart';
import '../widgets/feature_switch.dart';

/// v3.62 wave 6 building blocks for sign-in, onboarding, permissions, Settings and Profile (design canvas "CoRoute
/// v3.62 Redesign", boards Start_*, Perm_*, Set_* and Profile_*). Colours come from the theme tokens only, so light and
/// dark both work; every control has a TalkBack label and a 48 dp target. Safety texts are never defined here: the
/// screens pass the existing constants word for word.

/// The wave 6 screens show only with `redesignV362` on (watching; for build methods).
bool osV362On(BuildContext context) => context.featureOn(FeatureFlagsService.redesignV362Flag);

/// Same, for taps and `open` helpers (no rebuild subscription).
bool osV362OnNow(BuildContext context) => context.featureOnNow(FeatureFlagsService.redesignV362Flag);

/// Road points, levels and patches on these screens: `roadCred` on and the service provided. Never on safety screens.
bool osCredOn(BuildContext context) => context.featureOn(FeatureFlagsService.roadCredFlag) && context.read<RoadCredService?>() != null;

/// A v3.62 string (strings_v362.dart).
String osT(String key, [Map<String, Object?> args = const {}]) => rcT(key, args);

/// The bold hero at the top of a wave 6 screen: a small kicker, the riding-voice title and a plain sub-line, on the
/// brand colour with two amber lane marks (the boards' road motif).
class OsHero extends StatelessWidget {
  const OsHero({super.key, this.kicker, required this.title, this.sub, this.icon, this.trailing, this.child});
  final String? kicker;
  final String title;
  final String? sub;
  final IconData? icon;
  final Widget? trailing;

  /// Extra content under the sub-line (chips, a progress bar).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return DsHeroCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (kicker != null) ...[
              Text(kicker!.toUpperCase(), style: AppText.overline.copyWith(color: DsHeroCard.overline, letterSpacing: 0.8)),
              const SizedBox(height: 4),
            ],
            Semantics(header: true, child: Text(title, style: AppText.headline.copyWith(color: Colors.white, fontSize: 24, height: 1.15))),
            if (sub != null) ...[
              const SizedBox(height: 6),
              Text(sub!, style: AppText.body.copyWith(color: DsHeroCard.secondary)),
            ],
            const SizedBox(height: 10),
            const OsLaneMarks(),
            if (child != null) ...[const SizedBox(height: 12), child!],
          ]),
        ),
        if (icon != null || trailing != null) ...[
          const SizedBox(width: 12),
          trailing ??
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, size: 28, color: Colors.white),
              ),
        ],
      ]),
    );
  }
}

/// Two short amber lane marks (the selected-tab motif of the boards). Decoration only.
class OsLaneMarks extends StatelessWidget {
  const OsLaneMarks({super.key, this.color});
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.warning;
    Widget mark() => Container(width: 18, height: 4, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)));
    return ExcludeSemantics(child: Row(mainAxisSize: MainAxisSize.min, children: [mark(), const SizedBox(width: 6), mark()]));
  }
}

/// "Step 2 of 8" with a segmented progress line and an optional amber label ("Gear up").
class OsStepHeader extends StatelessWidget {
  const OsStepHeader({super.key, required this.step, required this.total, this.label});
  final int step;
  final int total;
  final String? label;

  static String text(int step, int total) => 'Step $step of $total';

  @override
  Widget build(BuildContext context) {
    final t = text(step, total);
    return Semantics(
      label: label == null ? t : '$t, $label',
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(t, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText))),
          if (label != null) Flexible(child: Text(label!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          for (var i = 0; i < total; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: Container(
                height: 5,
                decoration: BoxDecoration(color: i < step ? AppTheme.primary : AppTheme.soft, borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

/// Sentence-case section title with an optional action, then a card of rows with hairlines between them.
class OsSection extends StatelessWidget {
  const OsSection({super.key, this.title, required this.children, this.action, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 2)});
  final String? title;
  final List<Widget> children;
  final Widget? action;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.s16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) ...[
          Semantics(header: true, child: DsSectionHeader(title!, trailing: action)),
          const SizedBox(height: Space.s8),
        ],
        DsCard(
          padding: padding,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(height: 1, thickness: 1, color: AppTheme.border), children[i]],
          ]),
        ),
      ]),
    );
  }
}

/// One row: an icon tile, a title and a one or two line value, then [trailing] or a chevron. 56 dp minimum.
class OsRow extends StatelessWidget {
  const OsRow({super.key, required this.icon, required this.title, this.sub, this.onTap, this.trailing, this.iconColor, this.subColor});
  final IconData icon;
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? iconColor;
  final Color? subColor;

  @override
  Widget build(BuildContext context) {
    final ic = iconColor ?? AppTheme.accentText;
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: ic.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 20, color: ic),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  if (sub != null && sub!.isNotEmpty) Text(sub!, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: subColor)),
                ]),
              ),
              const SizedBox(width: 8),
              trailing ?? (onTap != null ? Icon(Icons.chevron_right_rounded, color: AppTheme.muted) : const SizedBox.shrink()),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A small status chip: Needed (amber), Recommended (soft), Allowed / Always on (teal).
enum OsChipTone { needed, recommended, ok, locked }

class OsChip extends StatelessWidget {
  const OsChip(this.text, {super.key, this.tone = OsChipTone.recommended});
  final String text;
  final OsChipTone tone;
  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      OsChipTone.needed => (AppTheme.warnText, AppTheme.warnTint),
      OsChipTone.recommended => (AppTheme.text2, AppTheme.soft),
      OsChipTone.ok => (AppTheme.accentText, AppTheme.tint),
      OsChipTone.locked => (AppTheme.sos, AppTheme.sos.withValues(alpha: 0.12)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: fg, fontWeight: FontWeight.w800, fontSize: 11)),
    );
  }
}

/// A picked-or-not choice tile (appearance, lock timing, bike type): title, plain sub-line, a radio mark.
class OsChoiceTile extends StatelessWidget {
  const OsChoiceTile({super.key, required this.title, this.sub, required this.selected, required this.onTap, this.icon});
  final String title;
  final String? sub;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: sub == null ? title : '$title, $sub',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.mdAll,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.tint : AppTheme.card,
            borderRadius: Radii.mdAll,
            border: Border.all(color: selected ? AppTheme.primary : AppTheme.border, width: selected ? 2 : 1),
          ),
          child: Row(children: [
            if (icon != null) ...[Icon(icon, size: 22, color: selected ? AppTheme.accentText : AppTheme.muted), const SizedBox(width: 10)],
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                if (sub != null) Text(sub!, style: AppText.caption),
              ]),
            ),
            Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? AppTheme.primary : AppTheme.muted),
          ]),
        ),
      ),
    );
  }
}

/// "Emergency? Call 112" on every signed-out screen (help never waits for an account). Same text and number as the
/// v3.58 screens.
class OsCall112 extends StatelessWidget {
  const OsCall112({super.key, this.buttonKey});
  final Key? buttonKey;
  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton.icon(
        key: buttonKey,
        onPressed: () => launchUrl(Uri(scheme: 'tel', path: SafetyConstants.emergencyNumber)),
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: Icon(Icons.emergency_outlined, color: AppTheme.sos),
        label: Text('Emergency? Call ${SafetyConstants.emergencyNumber}', style: TextStyle(color: AppTheme.sos, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// A plain screen frame for wave 6: header with back, then a scrolling column (content width 640), an optional
/// bottom action pinned under it.
class OsPage extends StatelessWidget {
  const OsPage({super.key, required this.title, this.subtitle, required this.children, this.onBack, this.trailing, this.bottom, this.pageKey, this.subtitleMaxLines = 1});

  /// v3.62 QA6: see [DsScreenHeader.subtitleMaxLines].
  final int subtitleMaxLines;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final VoidCallback? onBack;
  final Widget? trailing;
  final Widget? bottom;
  final Key? pageKey;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: pageKey,
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: DsScreenHeader(title: title, subtitle: subtitle, subtitleMaxLines: subtitleMaxLines, onBack: onBack ?? () => Navigator.maybePop(context), trailing: trailing),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: children,
              ),
            ),
            if (bottom != null) Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: bottom),
          ]),
        ),
      ),
    );
  }
}
