import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import 'road_cred_widgets.dart';

/// v3.62 level-up celebration overlay (board Rew_LevelUp): the new level, what it took, the looks it unlocked and the
/// next stop. The stamp pops in, or simply shows with reduce motion on.
class RewLevelUp extends StatelessWidget {
  const RewLevelUp({super.key, required this.summary});
  final RoadCredSummary summary;

  static Future<void> show(BuildContext context, RoadCredSummary s) => showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close',
        barrierColor: AppScrim.color,
        transitionDuration: AppMotion.durationOf(context, Motion.screen),
        pageBuilder: (ctx, _, _) => RewLevelUp(summary: s),
      );

  @override
  Widget build(BuildContext context) {
    final l = summary.level;
    final rung = RoadLevels.rider[(l.n.clamp(1, RoadLevels.rider.length)) - 1];
    final garage = [for (final u in summary.unlocks) if (u.unlocked && u.hint == 'Level ${l.n}') u];
    final next = l.next;
    final reduced = AppMotion.reducedOf(context);
    final stamp = LevelRing(key: const Key('rew_level_up_stamp'), level: l, size: 120);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Material(
            key: const Key('rew_level_up'),
            color: AppTheme.card,
            shape: const RoundedRectangleBorder(borderRadius: Radii.xlAll),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: reduced
                        ? stamp
                        : TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.6, end: 1),
                            duration: const Duration(milliseconds: 500),
                            curve: Curves.elasticOut,
                            builder: (_, v, child) => Transform.scale(scale: v, child: child),
                            child: stamp,
                          ),
                  ),
                  const SizedBox(height: Space.s12),
                  Semantics(
                    header: true,
                    child: Text(rcT('v362.rc.levelUp.title', {'name': l.name}), textAlign: TextAlign.center, style: AppText.title.copyWith(fontSize: 22, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 4),
                  Text(rung.note, textAlign: TextAlign.center, style: AppText.body),
                  if (garage.isNotEmpty) ...[
                    const SizedBox(height: Space.s16),
                    DsSectionHeader(rcT('v362.rc.levelUp.sub')),
                    const SizedBox(height: Space.s8),
                    for (final u in garage) RcRow(icon: Icons.auto_awesome_rounded, title: u.name, sub: u.kind.label),
                  ],
                  if (next != null) ...[
                    const SizedBox(height: Space.s12),
                    Text(rcT('v362.rc.levelUp.next', {'name': next.name, 'note': RoadLevels.rider[next.n - 1].note}), textAlign: TextAlign.center, style: AppText.label),
                  ],
                  const SizedBox(height: Space.s16),
                  DsButton(
                    key: const Key('rew_level_up_share'),
                    label: rcT('v362.rc.reveal.share'),
                    icon: Icons.ios_share_rounded,
                    height: 52,
                    onPressed: () => SharePlus.instance.share(ShareParams(text: 'Level ${l.n} on CoRoute: ${l.name}. Earned on the road.')),
                  ),
                  const SizedBox(height: Space.s8),
                  DsButton(
                    key: const Key('rew_level_up_later'),
                    label: rcT('v362.rev.later'),
                    tone: DsButtonTone.outline,
                    height: 48,
                    onPressed: () => Navigator.maybePop(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
