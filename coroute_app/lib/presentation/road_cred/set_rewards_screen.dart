import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/notification_prefs_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/rp_values.dart';
import '../onboarding_settings_v362/profile_privacy_v362_screen.dart' show ProfilePrivacyV362Screen;
import 'rew_customise_sheet.dart';
import 'rew_hub_screen.dart';
import 'rew_levels_screen.dart';
import 'rew_patches_screen.dart';
import 'road_cred_widgets.dart';

/// v3.62 Settings › Rewards and patches (board Set_Rewards): my level and points, who sees my riding, levels, the
/// patch vault, the patch / level notification switch and what counts. Opened from a Settings row only while
/// `roadCred` is on.
class SetRewardsScreen extends StatefulWidget {
  const SetRewardsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetRewardsScreen()));

  /// The Settings row (board Set_Rewards).
  static const String rowTitle = 'Rewards and patches';
  static const String rowSubtitle = 'Levels, patches and who sees them';

  /// The notification category the gateway sends PATCH_EARNED, LEVEL_UP and AWARD_WON in (push_catalogue.js).
  static const String alertsCategory = 'reviews';

  @override
  State<SetRewardsScreen> createState() => _SetRewardsScreenState();
}

class _SetRewardsScreenState extends State<SetRewardsScreen> {
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService>();
    // v3.62 the point values come from the gateway (GET /road-cred/values); the fallback shows until they load.
    rc.loadValues().ignore();
    await rc.refresh();
    if (mounted) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService>();
    final s = rc.summary;
    final prefs = context.watch<NotificationPrefsService?>();
    return RcPage(
      title: rcT('v362.set.rewards.title'),
      onRefresh: _load,
      children: [
        if (s == null && !_done)
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else
          DsCard(
            key: const Key('set_rewards_summary'),
            onTap: () => RewHubScreen.open(context),
            semanticsLabel: '${s.level.title}. ${s.level.next?.headline ?? ''}. ${s.roadPoints} Road points. Open Road cred',
            child: Row(children: [
              LevelRing(level: s.level, size: 72),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rcT('v362.rc.how.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                  Text(s.level.title, style: AppText.body),
                  Text([if (s.level.next != null) s.level.next!.headline, '${s.roadPoints} RP'].join(' · '), style: AppText.label),
                ]),
              ),
            ]),
          ),
        const SizedBox(height: Space.s16),
        DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            if (rc.privacyEnabled) ...[
              RcRow(
                key: const Key('set_rewards_who'),
                icon: Icons.visibility_outlined,
                // v3.62 QA: the name and line of the one privacy screen it opens.
                title: ProfilePrivacyV362Screen.title,
                sub: ProfilePrivacyV362Screen.subtitle,
                onTap: () => RewCustomiseSheet.show(context),
              ),
              Divider(height: 1, color: AppTheme.border),
            ],
            RcRow(
              key: const Key('set_rewards_levels'),
              icon: Icons.stairs_rounded,
              title: 'Levels',
              sub: 'From verified km and rides · never speed',
              onTap: () => RewLevelsScreen.open(context),
            ),
            Divider(height: 1, color: AppTheme.border),
            RcRow(
              key: const Key('set_rewards_vault'),
              icon: Icons.military_tech_rounded,
              title: 'Patch vault',
              sub: 'Common to Legendary · only ridden',
              onTap: () => RewUnlocksScreen.open(context),
            ),
            if (prefs != null) ...[
              Divider(height: 1, color: AppTheme.border),
              DsSwitchRow(
                key: const Key('set_rewards_alerts'),
                label: 'New patch alerts',
                subtitle: 'A notification when I earn a patch, level up or win a club award',
                value: prefs.prefs.isOn(SetRewardsScreen.alertsCategory),
                onChanged: (v) => prefs.setCategory(SetRewardsScreen.alertsCategory, v),
                divider: false,
              ),
            ],
          ]),
        ),
        const SizedBox(height: Space.s16),
        DsSectionHeader('What counts'),
        const SizedBox(height: Space.s8),
        DsCard(
          key: const Key('set_rewards_counts'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [for (final w in RpValues.settingsList) RcRow(title: w.title, trailing: DsChip('${w.amountIn(rc.values)} RP'))]),
        ),
        const SizedBox(height: Space.s8),
        Text('Speed is never rewarded. $rcSafetyLine', key: const Key('set_rewards_safety'), style: AppText.caption),
        const SizedBox(height: 4),
        Text('Road points are for patches and challenges. Your level comes from riding.', style: AppText.caption),
        const SizedBox(height: Space.s16),
      ],
    );
  }
}
