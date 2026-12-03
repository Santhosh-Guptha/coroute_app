// v3.62 wave 5 board After_Rewards: "Miles in the bank", the Road points of one ride from the ledger, the level (and a
// level-up line drawn inline, never a dialog: it is not a second prompt at ride end), the streak and the closest patch.
// Only with `roadCred` on; nothing asks for /me/road-cred with it off.
//
// The exact safety line ("Using SOS or having a crash never lowers your score.") sits right under the ride's points,
// as on the board, followed by "Speed is never rewarded.". Points come from the ledger only: nothing here is earned for
// speed, a ride rating or a store review.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../../domain/road_cred/rp_ledger.dart';
import '../road_cred/rew_hub_screen.dart';
import '../road_cred/rew_levels_screen.dart';
import '../road_cred/road_cred_widgets.dart';
import 'rev_kit_v362.dart';

/// The entries of [rideId] in the logbook pages read so far, or null.
RpRideGroup? rideGroupOf(Iterable<RpRideGroup> groups, String rideId) {
  if (rideId.isEmpty) return null;
  for (final g in groups) {
    if (g.rideId == rideId) return g;
  }
  return null;
}

/// The in-progress patch closest to done (a mystery patch keeps its name hidden: [RiderBadge.displayName]).
RiderBadge? closestPatch(Iterable<RiderBadge> badges) {
  RiderBadge? best;
  var bestShare = -1.0;
  for (final b in badges) {
    if (b.state != BadgeState.progress || b.total <= 0) continue;
    final share = b.done / b.total;
    if (share > bestShare && share < 1) {
      best = b;
      bestShare = share;
    }
  }
  return best;
}

class AfterRewardsScreenV362 extends StatefulWidget {
  const AfterRewardsScreenV362({super.key, required this.rideId, this.rideName = ''});
  final String rideId;
  final String rideName;

  /// The level this phone last showed (a higher level now reads "Level up").
  static const String levelSeenKey = 'after_level_seen_v362';

  static Future<void> open(BuildContext context, {required String rideId, String rideName = ''}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AfterRewardsScreenV362(rideId: rideId, rideName: rideName)));

  @override
  State<AfterRewardsScreenV362> createState() => _AfterRewardsScreenV362State();
}

class _AfterRewardsScreenV362State extends State<AfterRewardsScreenV362> {
  bool _loading = true;
  RpRideGroup? _ride;
  bool _levelUp = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService?>();
    if (rc == null || !rc.enabled) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final summary = await rc.refresh();
    // The ride is near the top of the logbook; two pages are plenty.
    RpRideGroup? ride;
    String? before;
    for (var i = 0; i < 2 && ride == null; i++) {
      final page = await rc.history(before: before);
      ride = rideGroupOf(page.groups, widget.rideId);
      before = page.nextBefore;
      if (before == null) break;
    }
    var up = false;
    final n = summary?.level.n ?? 0;
    if (n > 0) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final seen = prefs.getInt(AfterRewardsScreenV362.levelSeenKey) ?? 0;
        up = seen > 0 && n > seen;
        if (n > seen) await prefs.setInt(AfterRewardsScreenV362.levelSeenKey, n);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _ride = ride;
      _levelUp = up;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService?>();
    final on = context.revCred && rc != null && rc.enabled;
    final s = on ? rc.summary : null;
    return RcPage(
      key: const Key('after_rewards'),
      title: revT('v362.after.rewards.title'),
      subtitle: widget.rideName.isEmpty ? revT('v362.after.rewards.sub') : widget.rideName,
      onRefresh: _load,
      bottom: on ? DsButton(key: const Key('after_rewards_how'), label: revT('v362.rc.hub.howLink'), tone: DsButtonTone.outline, onPressed: () => RewHowItWorksScreen.open(context)) : null,
      children: [
        if (!on)
          RcEmpty(icon: Icons.lock_outline_rounded, title: 'Road points are off for now')
        else if (_loading && s == null)
          const RcLoading()
        else ...[
          if (s != null) _level(s),
          const SizedBox(height: Space.s12),
          _thisRide(),
          if (s != null && s.streakWeeks > 0) RcRow(icon: Icons.local_fire_department_outlined, title: revT('v362.rc.streak.title', {'n': s.streakWeeks}), sub: revT('v362.rc.streak.sub')),
          if (s != null) _patch(s),
          const SizedBox(height: Space.s8),
          RcRow(key: const Key('after_rewards_hub'), icon: Icons.emoji_events_outlined, title: revT('v362.rc.hub.title'), sub: revT('v362.rc.hub.sub'), onTap: () => RewHubScreen.open(context)),
        ],
      ],
    );
  }

  Widget _level(RoadCredSummary s) => DsCard(
        padding: const EdgeInsets.all(Space.s16),
        child: Row(children: [
          LevelRing(level: s.level, size: 84),
          const SizedBox(width: Space.s16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (_levelUp) Text('LEVEL UP', key: const Key('after_level_up'), style: AppText.overline.copyWith(color: AppTheme.accentStrong)),
              Text(s.level.title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              if (s.level.next != null) Text(s.level.next!.headline, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ]),
      );

  Widget _thisRide() {
    final g = _ride;
    return DsCard(
      key: const Key('after_this_ride'),
      padding: const EdgeInsets.all(Space.s16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(revT('v362.after.rewards.thisRide'), style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
          if (g != null) RpChip(points: g.total),
        ]),
        const SizedBox(height: Space.s8),
        if (g == null)
          Text(revT('v362.after.rewards.none'), style: AppText.body.copyWith(color: AppTheme.text2))
        else
          for (final e in g.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(e.label, style: AppText.body)),
                Text(e.amount, style: AppText.body.copyWith(fontWeight: FontWeight.w800, color: e.delta >= 0 ? AppTheme.accentText : AppTheme.warnText)),
              ]),
            ),
        // The exact line, right under the ride's points (board After_Rewards).
        RevSafetyLine('$rcSafetyLine Speed is never rewarded.', key: const Key('after_rewards_safety')),
      ]),
    );
  }

  Widget _patch(RoadCredSummary s) {
    final b = closestPatch(s.badges);
    if (b == null) return const SizedBox.shrink();
    final pct = (b.done * 100 / b.total).round();
    return RcRow(
      key: const Key('after_closest_patch'),
      icon: Icons.military_tech_outlined,
      title: '$pct% · ${b.isMystery ? 'A surprise patch' : b.displayName}',
      sub: '${revT('v362.after.rewards.patch')}: ${b.progressLine.isEmpty ? b.hint : b.progressLine}',
    );
  }
}
