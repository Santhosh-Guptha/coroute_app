import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../widgets/feature_switch.dart';
import 'rew_hub_screen.dart';
import 'rew_patches_screen.dart';
import 'road_cred_widgets.dart';

/// v3.62 Road cred on the Profile header (boards Profile_Main and Profile_Badges): the level ring and the Road points
/// chip (tap: the Road cred hub), and the pinned patches row. Only while `roadCred` and `redesignV362` are both on;
/// otherwise it is nothing at all (the profile looks and behaves exactly as before).
class ProfileRoadCredStrip extends StatefulWidget {
  const ProfileRoadCredStrip({super.key});

  /// True when the strip shows (both switches on and the service provided).
  static bool shownIn(BuildContext context) =>
      context.featureOn(FeatureFlagsService.roadCredFlag) && context.featureOn(FeatureFlagsService.redesignV362Flag) && _hasService(context);

  static bool _hasService(BuildContext context) {
    try {
      return context.read<RoadCredService?>() != null;
    } catch (_) {
      return false;
    }
  }

  @override
  State<ProfileRoadCredStrip> createState() => _ProfileRoadCredStripState();
}

class _ProfileRoadCredStripState extends State<ProfileRoadCredStrip> {
  bool _asked = false;

  @override
  Widget build(BuildContext context) {
    if (!ProfileRoadCredStrip.shownIn(context)) return const SizedBox.shrink();
    final rc = context.watch<RoadCredService>();
    if (!_asked && rc.enabled) {
      _asked = true;
      // After this frame: refresh() notifies when it ends, never during a build.
      WidgetsBinding.instance.addPostFrameCallback((_) => rc.refresh());
    }
    final s = rc.summary;
    if (s == null) return const SizedBox.shrink();
    final pinned = [for (final b in s.badges) if (b.pinned && b.earned) b];
    final next = s.level.next;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s16),
      child: DsCard(
        key: const Key('profile_road_cred'),
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            button: true,
            label: '${s.level.title}${next == null ? '' : ', ${next.headline}'}, ${s.roadPoints} Road points. Open levels',
            excludeSemantics: true,
            onTap: () => RewHubScreen.open(context),
            child: InkWell(
              key: const Key('profile_road_cred_open'),
              onTap: () => RewHubScreen.open(context),
              borderRadius: Radii.mdAll,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  LevelRing(key: const Key('profile_level_ring'), level: s.level, size: 56),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.level.title, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
                      if (next != null) Text(next.headline, style: AppText.label),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  RpChip(key: const Key('profile_rp_chip'), points: s.roadPoints),
                ]),
              ),
            ),
          ),
          if (pinned.isNotEmpty) ...[
            const SizedBox(height: Space.s8),
            Divider(height: 1, color: AppTheme.border),
            const SizedBox(height: Space.s8),
            Row(
              key: const Key('profile_pinned_patches'),
              children: [
                for (final b in pinned.take(3))
                  Expanded(child: PatchTile(badge: b, size: 44, showHint: false, onTap: () => RewPatchDetailSheet.show(context, b))),
              ],
            ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('profile_all_patches'),
              onPressed: () => RewPatchesScreen.open(context),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text('All patches (${s.earnedBadges.length})'),
            ),
          ),
        ]),
      ),
    );
  }
}
