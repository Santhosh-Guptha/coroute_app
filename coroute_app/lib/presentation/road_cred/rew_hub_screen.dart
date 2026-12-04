import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../onboarding_settings_v362/profile_privacy_v362_screen.dart' show ProfilePrivacyV362Screen;
import 'rew_customise_sheet.dart';
import 'rew_history_screen.dart';
import 'rew_level_up.dart';
import 'rew_levels_screen.dart';
import 'rew_patches_screen.dart';
import 'rew_social_screens.dart';
import 'road_cred_widgets.dart';

/// v3.62 Road cred hub (board Rew_Hub): the level ring, Road points, the streak, what is up next and the doors to
/// patches, awards, challenges and the club board. Opened from the Profile header (switch `roadCred`) and from the
/// PATCH_EARNED / LEVEL_UP / AWARD_WON pushes. Shows a patch reveal or the level-up overlay for what is new.
class RewHubScreen extends StatefulWidget {
  const RewHubScreen({super.key, this.celebrate = true});

  /// Show the level-up overlay when the level went up since the last visit (off in tests that only look).
  final bool celebrate;

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewHubScreen(), settings: const RouteSettings(name: 'rew_hub')));

  /// SharedPreferences key: the last level this phone celebrated.
  static const String levelSeenKey = 'v362_rc_level_seen';

  @override
  State<RewHubScreen> createState() => _RewHubScreenState();
}

class _RewHubScreenState extends State<RewHubScreen> {
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService>();
    await rc.refresh();
    if (rc.challenges.isEmpty) await rc.loadChallenges();
    if (!mounted) return;
    setState(() => _done = true);
    final s = rc.summary;
    if (s != null && widget.celebrate) await _maybeCelebrate(s);
  }

  Future<void> _maybeCelebrate(RoadCredSummary s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getInt(RewHubScreen.levelSeenKey);
      await prefs.setInt(RewHubScreen.levelSeenKey, s.level.n);
      if (seen != null && s.level.n > seen && mounted) await RewLevelUp.show(context, s);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService>();
    final s = rc.summary;
    // v3.62 at large text the labelled button does not fit beside the title: show the same control as a 48 dp icon.
    final bigText = MediaQuery.textScalerOf(context).scale(14) > 14 * 1.15;
    final who = !rc.privacyEnabled
        ? null
        : bigText
            ? DsRoundButton(key: const Key('rew_hub_who_sees'), icon: Icons.tune_rounded, label: ProfilePrivacyV362Screen.title, size: 48, onTap: () => RewCustomiseSheet.show(context))
            : Semantics(
            button: true,
            label: ProfilePrivacyV362Screen.title,
            excludeSemantics: true,
            onTap: () => RewCustomiseSheet.show(context),
            child: OutlinedButton.icon(
              key: const Key('rew_hub_who_sees'),
              onPressed: () => RewCustomiseSheet.show(context),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 12)),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(rcT('v362.rc.hub.who')),
            ),
          );
    return RcPage(
      title: rcT('v362.rc.hub.title'),
      subtitle: rcT('v362.rc.hub.sub'),
      trailing: who,
      onRefresh: _load,
      children: [
        if (s == null && (!_done || rc.loading))
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else
          ..._body(context, s, rc.challenges),
      ],
    );
  }

  List<Widget> _body(BuildContext context, RoadCredSummary s, List<RoadChallenge> challenges) {
    final next = s.level.next;
    final reveal = s.toReveal;
    final upNext = _closest(s.badges);
    final open = [for (final c in challenges) if (c.joined && !c.completed && !c.complete) c];
    final fresh = s.roadPoints == 0 && s.counters.rides == 0;
    return [
      // Hero: ring, level, next level, points.
      DsHeroCard(
        key: const Key('rew_hub_hero'),
        padding: const EdgeInsets.all(16),
        child: Semantics(
          container: true,
          label: 'Your Road points and level',
          child: Wrap(
            spacing: 14,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              LevelRing(key: const Key('rew_hub_level_ring'), level: s.level, size: 112, onPrimary: true),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.level.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    if (next != null) Text(next.headline, style: const TextStyle(fontWeight: FontWeight.w600, color: DsHeroCard.secondary)),
                    if (next != null && next.subline.isNotEmpty) Text(next.subline, style: const TextStyle(color: DsHeroCard.secondary)),
                    if (next == null) const Text('The top of the ladder. Ride on.', style: TextStyle(color: DsHeroCard.secondary)),
                    const SizedBox(height: 8),
                    Text(
                      rcT('v362.rc.hub.pointsLine', {'n': fmtThousands(s.roadPoints)}),
                      key: const Key('rew_hub_points'),
                      style: const TextStyle(fontWeight: FontWeight.w700, color: DsHeroCard.overline),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: Space.s12),
      // Levels strip.
      DsCard(
        key: const Key('rew_hub_levels'),
        semanticsLabel: 'Levels: ${s.level.n} of ${RoadLevels.rider.length}, ${s.level.name}. See all levels',
        onTap: () => RewLevelsScreen.open(context),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Text('L${s.level.n}', style: AppText.title.copyWith(color: AppTheme.accentText)),
            const SizedBox(width: 8),
            Expanded(child: DsProgressBar(value: s.level.n / RoadLevels.rider.length, height: 8)),
            const SizedBox(width: 8),
            Flexible(child: Text(rcT('v362.rc.hub.allLevels'), style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700))),
          ],
        ),
      ),
      if (s.streakWeeks > 0) ...[
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('rew_hub_streak'),
          semanticsLabel: rcT('v362.rc.streak.title', {'n': s.streakWeeks}),
          child: Row(children: [
            Icon(Icons.local_fire_department_rounded, color: AppTheme.accentStrong),
            const SizedBox(width: 12),
            Expanded(child: RcVoice(title: rcT('v362.rc.streak.title', {'n': s.streakWeeks}), sub: rcT('v362.rc.streak.sub'))),
          ]),
        ),
      ],
      if (reveal.isNotEmpty) ...[
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('rew_hub_reveal'),
          accent: true,
          onTap: () => RewRevealScreen.open(context, reveal.first),
          semanticsLabel: 'A new patch is waiting. Open it',
          child: Row(children: [
            Icon(Icons.card_giftcard_rounded, color: AppTheme.accentText),
            const SizedBox(width: 12),
            Expanded(child: RcVoice(title: rcT('v362.rc.reveal.title'), sub: rcT('v362.rc.hub.revealSub'))),
          ]),
        ),
      ],
      const SizedBox(height: Space.s24),
      DsSectionHeader(
        rcT('v362.rc.upNext.title'),
        trailing: TextButton(
          key: const Key('rew_hub_how'),
          onPressed: () => RewHowItWorksScreen.open(context),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: Text(rcT('v362.rc.hub.howLink')),
        ),
      ),
      const SizedBox(height: Space.s8),
      if (fresh && upNext == null && open.isEmpty)
        RcEmpty(icon: Icons.two_wheeler_rounded, title: rcT('v362.rc.hub.empty.title'), message: rcT('v362.rc.hub.empty.sub'))
      else
        DsCard(
          key: const Key('rew_hub_up_next'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            if (upNext != null)
              RcRow(
                title: upNext.isMystery ? 'Mystery patch · ${upNext.tier.label}' : upNext.titleWithTier,
                sub: upNext.progressLine.isNotEmpty ? '${upNext.hint} · ${upNext.progressLine}' : upNext.hint,
                trailing: DsChip(upNext.isMystery ? 'Surprise' : upNext.tier.label),
                onTap: () => RewPatchDetailSheet.show(context, upNext),
              ),
            for (final c in open.take(2))
              RcRow(title: c.title, sub: [c.progressLine, c.endsLine(DateTime.now().millisecondsSinceEpoch)].where((x) => x.isNotEmpty).join(' · '), trailing: c.rewardRp > 0 ? DsChip('+${c.rewardRp} RP') : null),
            if (upNext == null && open.isEmpty) RcRow(title: rcT('v362.rc.hub.nothingNext'), sub: rcT('v362.rc.hub.nothingNextSub')),
          ]),
        ),
      const SizedBox(height: Space.s16),
      _sections(context, s, challenges),
      const SizedBox(height: Space.s12),
      DsButton(
        key: const Key('rew_hub_challenges_cta'),
        label: rcT('v362.rc.hub.seeChallenges'),
        icon: Icons.flag_rounded,
        tone: DsButtonTone.outline,
        height: 48,
        onPressed: () => RewChallengesScreen.open(context),
      ),
      const SizedBox(height: Space.s8),
      RcRow(
        key: const Key('rew_hub_history'),
        icon: Icons.menu_book_rounded,
        title: rcT('v362.rc.history.title'),
        sub: rcT('v362.rc.history.sub'),
        onTap: () => RewHistoryScreen.open(context),
      ),
      const RcFairPlay(),
    ];
  }

  Widget _sections(BuildContext context, RoadCredSummary s, List<RoadChallenge> challenges) {
    Widget tile(String key, String count, String label, IconData icon, VoidCallback onTap) => Semantics(
          button: true,
          label: '$count $label',
          excludeSemantics: true,
          onTap: onTap,
          child: DsCard(
            key: Key(key),
            onTap: onTap,
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: AppTheme.accentText),
                  const SizedBox(height: 4),
                  Text(count, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                  Text(label, style: AppText.label),
                ],
              ),
            ),
          ),
        );
    final tiles = [
      tile('rew_hub_vault', '${s.earnedBadges.length}', rcT('v362.rc.hub.vault'), Icons.military_tech_rounded, () => RewUnlocksScreen.open(context)),
      tile('rew_hub_awards', '${s.awards.length}', rcT('v362.rc.hub.awards'), Icons.emoji_events_rounded, () => RewAwardsScreen.open(context)),
      tile('rew_hub_challenge_count', '${challenges.length}', rcT('v362.rc.hub.challenges'), Icons.flag_rounded, () => RewChallengesScreen.open(context)),
      tile('rew_hub_board', '#', rcT('v362.rc.hub.board'), Icons.leaderboard_rounded, () => RewLeaderboardScreen.open(context)),
    ];
    return Semantics(
      container: true,
      label: 'Rewards sections',
      child: LayoutBuilder(builder: (context, c) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final cols = c.maxWidth / scale >= 460 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * 8) / cols;
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
      }),
    );
  }

  /// The closest patch not earned yet (most progress first).
  static RiderBadge? _closest(List<RiderBadge> badges) {
    RiderBadge? best;
    for (final b in badges) {
      if (b.earned || b.state != BadgeState.progress) continue;
      if (best == null || b.progressFraction > best.progressFraction) best = b;
    }
    return best;
  }
}
