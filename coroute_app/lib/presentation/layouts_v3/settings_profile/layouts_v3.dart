import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../../core/ui/ui.dart';
import '../../../data/services/feature_flags_service.dart';
import '../../../data/services/home_v3_prefs.dart';
import '../../../domain/home/home_v3_stories.dart';
import '../../home_v3/home_v3_parts.dart' show V3Hero, V3LaneMarks;
import '../../widgets/feature_switch.dart';

// v3.62 Bold / Calm layouts for Settings and Profile (owner-approved 5 Dec 2026; canvases
// docs/design/v3.62_redesign/Settings_{Bold,Calm}*.dc.html, Profile_{Bold,Calm}*.dc.html, Layout_Picker*.dc.html).
// Shared building blocks: the gate, the live layout, the gradient hero (the same one as Home v3) and the small parts
// both screens use. Theme tokens and the brand colours only (light and dark), 48 dp targets, a TalkBack label on
// every control. Safety words are never changed here: the rows bring their own words.

/// The new layouts show only while `redesignV362` and `homeStoriesV3` are both on; off, today's screens.
bool layoutsV3On(BuildContext context) =>
    context.featureOn(FeatureFlagsService.redesignV362Flag) && context.featureOn(FeatureFlagsService.homeStoriesV3Flag);

/// Builds with the rider's layout (null while the new layouts are off) and again whenever it changes, so a pick on the
/// Layout page or its Undo shows at once on every open screen.
class AppLayoutBuilder extends StatelessWidget {
  const AppLayoutBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, AppLayout? layout) builder;

  @override
  Widget build(BuildContext context) {
    if (!layoutsV3On(context)) return builder(context, null);
    return ListenableBuilder(listenable: AppLayoutStore.shared, builder: (context, _) => builder(context, AppLayoutStore.shared.layout));
  }
}

/// The words of the two layouts (Layout page and the Settings row).
class LayoutWordsV3 {
  LayoutWordsV3._();
  static String blurb(AppLayout l) => switch (l) {
        AppLayout.bold => 'Big teal hero, big numbers. Made for a quick glance.',
        AppLayout.calm => 'Clean bands, tighter rows, quieter colour.',
      };

  /// The public profile line (Profile_Bold / Profile_Calm, friend view).
  static String everyoneSees(String name) => 'Everyone sees ride totals, level and city. Friends see what $name allows.';
}

/// The full-bleed gradient hero with lane marks (rounded at the bottom). [bottomInset] leaves room for a card that
/// overlaps its edge.
class LayoutHeroV3 extends StatelessWidget {
  const LayoutHeroV3({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 20), this.bottomInset = 0, this.rounded = true, this.tail = false});
  final Widget child;
  final EdgeInsets padding;
  final double bottomInset;
  final bool rounded;

  /// The rest of a hero whose top is drawn by [headGradient] (Settings · Bold: the pinned back / title / search).
  final bool tail;

  /// The pinned top part of a split hero: the first two colours of the Home v3 gradient, top to bottom.
  static LinearGradient headGradient() {
    final c = V3Hero.gradient().colors;
    return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c[0], c[1]]);
  }

  static LinearGradient _tailGradient() {
    final c = V3Hero.gradient().colors;
    return LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: c.sublist(1), stops: const [0, 0.55, 1]);
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: rounded ? const BorderRadius.vertical(bottom: Radius.circular(28)) : BorderRadius.zero,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: tail ? _tailGradient() : V3Hero.gradient()),
        child: Stack(children: [
          const Positioned.fill(child: V3LaneMarks()),
          Padding(padding: padding.copyWith(bottom: padding.bottom + bottomInset), child: child),
        ]),
      ),
    );
  }
}

/// A round glass button on the hero (back, settings).
class HeroRoundButtonV3 extends StatelessWidget {
  const HeroRoundButtonV3({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DsRoundButton(
        icon: icon,
        label: label,
        size: 48,
        iconColor: V3Hero.onHero,
        background: V3Hero.glass(),
        borderColor: V3Hero.glassBorder(),
        onTap: onTap,
      );
}

/// The top row on the hero: back, the title in white, and round buttons on the right.
class HeroTopBarV3 extends StatelessWidget {
  const HeroTopBarV3({super.key, required this.title, this.onBack, this.trailing = const []});
  final String title;
  final VoidCallback? onBack;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(children: [
        if (onBack != null) ...[HeroRoundButtonV3(icon: Icons.chevron_left_rounded, label: 'Back', onTap: onBack!), const SizedBox(width: 10)],
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 22, color: V3Hero.onHero)),
          ),
        ),
        for (final t in trailing) ...[const SizedBox(width: 8), t],
      ]),
    );
  }
}

/// An upper-case band title (Calm: SAFETY, RIDING ...), a TalkBack heading.
class LayoutBandV3 extends StatelessWidget {
  const LayoutBandV3(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Semantics(
          header: true,
          label: text,
          excludeSemantics: true,
          child: Text(text.toUpperCase(), style: AppText.overline.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.w800, color: color ?? AppTheme.accentText)),
        ),
      );
}

/// Bold: a card title with a teal icon tile and an amber edge (a TalkBack heading).
class BoldCardHeaderV3 extends StatelessWidget {
  const BoldCardHeaderV3({super.key, required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      label: title,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppTheme.primary,
              borderRadius: BorderRadius.circular(12),
              border: const Border(bottom: BorderSide(color: CoRouteBrand.amber, width: 3)),
            ),
            child: Icon(icon, size: 22, color: AppTheme.onPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: AppText.title.copyWith(fontSize: 19))),
        ]),
      ),
    );
  }
}

/// Bold: the chips that jump to the other cards ("Jump to Riding, 1 of 5").
class JumpStripV3 extends StatelessWidget {
  const JumpStripV3({super.key, required this.items, required this.onJump});
  final List<(String id, String title, IconData icon)> items;
  final ValueChanged<String> onJump;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      key: const Key('settings_jump_strip'),
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Semantics(
            key: Key('settings_jump_${items[i].$1}'),
            button: true,
            label: 'Jump to ${items[i].$2}, ${i + 1} of ${items.length}',
            container: true,
            excludeSemantics: true,
            onTap: () => onJump(items[i].$1),
            child: Material(
              color: AppTheme.card,
              shape: StadiumBorder(side: BorderSide(color: AppTheme.border)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () => onJump(items[i].$1),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(items[i].$3, size: 18, color: AppTheme.accentText),
                      const SizedBox(width: 6),
                      Text(items[i].$2, style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// The Always-on safety row in either layout: Bold, a big shield on a soft tile inside the Safety card; Calm, a
/// contained teal card with a lane mark. Same words, key and action as the row it stands for; TalkBack reads
/// "always on, no switch".
class AlwaysOnCardV3 extends StatelessWidget {
  const AlwaysOnCardV3({super.key, required this.bold, required this.title, required this.value, required this.badge, required this.onTap, required this.tapKey});
  final bool bold;
  final String title;
  final String value;
  final String badge;
  final VoidCallback? onTap;
  final Key tapKey;

  @override
  Widget build(BuildContext context) {
    final semantics = '$title. $value. ${badge.toLowerCase()}, no switch';
    final Widget body;
    if (bold) {
      body = Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
        decoration: BoxDecoration(color: AppTheme.tint, borderRadius: Radii.lgAll),
        child: Row(children: [
          Icon(Icons.verified_user_rounded, size: 52, color: AppTheme.success),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.title.copyWith(fontSize: 19)),
              const SizedBox(height: 2),
              Text(value, style: AppText.label.copyWith(color: AppTheme.text2)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(color: AppTheme.success.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20)),
                child: Text(badge, style: AppText.caption.copyWith(color: AppTheme.success, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
        ]),
      );
    } else {
      // Large text: the chip moves under the words (it ran off the card at x2.0 on 360 dp).
      final chipBelow = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
      final chip = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: V3Hero.glass(), borderRadius: BorderRadius.circular(20), border: Border.all(color: V3Hero.glassBorder())),
        child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: V3Hero.onHero, fontWeight: FontWeight.w800)),
      );
      body = LayoutHeroV3(
        rounded: false,
        padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: V3Hero.glass(), borderRadius: BorderRadius.circular(12), border: Border.all(color: V3Hero.glassBorder())),
            child: const Icon(Icons.verified_user_outlined, size: 22, color: V3Hero.onHero),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.body.copyWith(color: V3Hero.onHero, fontWeight: FontWeight.w800)),
              Text(value, style: AppText.caption.copyWith(color: V3Hero.onHeroSoft())),
              if (chipBelow) ...[const SizedBox(height: 6), chip],
            ]),
          ),
          if (!chipBelow) ...[const SizedBox(width: 8), chip],
        ]),
      );
    }
    return Semantics(
      button: true,
      label: semantics,
      container: true,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        borderRadius: Radii.lgAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(key: tapKey, onTap: onTap, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 56), child: body)),
      ),
    );
  }
}

/// The one-line explainer on another rider's profile, above the tab content (new text, both layouts).
class WhoSeesLineV3 extends StatelessWidget {
  const WhoSeesLineV3({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('pf_public_who_sees'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(child: Icon(Icons.visibility_outlined, size: 16, color: AppTheme.text2)),
        const SizedBox(width: 6),
        Expanded(child: Text(LayoutWordsV3.everyoneSees(name), style: AppText.caption.copyWith(color: AppTheme.text2))),
      ]),
    );
  }
}
