import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../domain/profile/profile_grid_v362.dart';
import '../../home_v3/home_v3_parts.dart' show V3Hero;
import 'layouts_v3.dart';

// v3.62 Profile · Bold (canvas Profile_Bold*.dc.html, owner-approved 5 Dec 2026): the teal hero with the big centred
// picture and level ring, the name, bike line, bio and city in white, the pills; the stats card overlaps the hero's
// bottom edge with big numbers. Own profile and another rider's view use the same frame; the screens bring the data,
// keys and taps (the same ones as the Calm / today's layout). Each stat is one TalkBack label ("60 rides").

/// White text styles on the hero.
class ProfileBoldText {
  ProfileBoldText._();
  static TextStyle get line => AppText.label.copyWith(color: V3Hero.onHeroSoft());
  static TextStyle get name => AppText.headline.copyWith(fontSize: 24, color: V3Hero.onHero);
}

class ProfileBoldHeroV3 extends StatelessWidget {
  const ProfileBoldHeroV3({
    super.key,
    required this.topBar,
    required this.avatar,
    required this.name,
    this.lines = const [],
    this.pills = const [],
    required this.stats,
    this.onStat = const {},
    this.statsKey,
  });

  /// [HeroTopBarV3] with the screen's own key.
  final Widget topBar;
  final Widget avatar;
  final Widget name;
  final List<Widget> lines;
  final List<Widget> pills;
  final List<ProfileStat> stats;
  final Map<String, VoidCallback> onStat;
  final Key? statsKey;

  static const double _overlap = 36;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutHeroV3(
        bottomInset: _overlap,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(children: [
          topBar,
          const SizedBox(height: 8),
          avatar,
          const SizedBox(height: 10),
          name,
          for (final l in lines) Padding(padding: const EdgeInsets.only(top: 2), child: l),
          if (pills.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: pills),
          ],
        ]),
      ),
      if (stats.isNotEmpty)
        Transform.translate(
          offset: const Offset(0, -_overlap),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _BoldStatsCard(key: statsKey, stats: stats, onStat: onStat),
          ),
        ),
      // The card is drawn [_overlap] higher than its slot, so its slot below it is the gap to the next block.
      if (stats.isEmpty) const SizedBox(height: 12),
    ]);
  }
}

class _BoldStatsCard extends StatelessWidget {
  const _BoldStatsCard({super.key, required this.stats, required this.onStat});
  final List<ProfileStat> stats;
  final Map<String, VoidCallback> onStat;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.textScalerOf(context).scale(10) / 10;
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: LayoutBuilder(builder: (context, c) {
        // Four across at normal text; two across when the text is large or the phone narrow (Profile_Bold x1.3).
        final cols = (s >= 1.25 || c.maxWidth / stats.length < 70) ? 2 : stats.length;
        final w = (c.maxWidth - (cols - 1) * 4) / cols;
        return Wrap(spacing: 4, runSpacing: 8, children: [
          for (final st in stats) SizedBox(width: w.floorToDouble(), child: _BoldStat(stat: st, onTap: onStat[st.id])),
        ]);
      }),
    );
  }
}

class _BoldStat extends StatelessWidget {
  const _BoldStat({required this.stat, this.onTap});
  final ProfileStat stat;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final value = stat.locked
        ? Icon(Icons.lock_outline_rounded, size: 26, color: AppTheme.text2)
        : FittedBox(fit: BoxFit.scaleDown, child: Text(stat.shown, maxLines: 1, style: AppText.headline.copyWith(fontSize: 26, height: 1.1)));
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(height: 32, child: Center(child: value)),
          Text(stat.label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
        ]),
      ),
    );
    return Semantics(
      key: Key('pf_stat_${stat.id}'),
      label: stat.spoken,
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      onTap: onTap,
      child: onTap == null ? body : InkWell(onTap: onTap, borderRadius: Radii.mdAll, child: body),
    );
  }
}
