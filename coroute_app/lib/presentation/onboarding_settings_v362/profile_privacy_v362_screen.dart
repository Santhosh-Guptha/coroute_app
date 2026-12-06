import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/friends_service.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../privacy/privacy_zones_screen.dart';
import '../widgets/feature_switch.dart';
import 'os_widgets_v362.dart';

/// v3.62 "Who sees what" (owner, 4 Dec 2026; gateway src/profile_share.js), behind `redesignV362`. ONE privacy model
/// for the profile, replacing "Show my ride totals to everyone" and the Road cred per-item audiences:
///  * Everyone · always: the ride summary (total km, rides, level and Road points, patch count, riding since, city),
///    read only;
///  * Friends · you choose: one switch per friends item (default on) and "Show bio to everyone";
///  * Never shown: places, home and commute, speed rankings, phone and e-mail, Medical ID;
///  * then the finding switches (Let riders find me, public leaderboards), privacy zones and blocked riders.
/// Reached from Profile (Privacy > Who sees what), Edit profile and Settings > Privacy & account. Each switch saves
/// at once (PATCH /me/privacy, the whole set) and is put back when the save fails.
class ProfilePrivacyV362Screen extends StatefulWidget {
  const ProfilePrivacyV362Screen({super.key});

  static const String title = 'Who sees what';

  /// v3.62 QA: the one public-leaderboard switch; Settings and Find anything use this label and open this screen.
  static const String leaderboardLabel = 'Show my username on public leaderboards';

  /// v3.62 QA: the line under the title (here and on the rows that open this screen).
  static const String subtitle = 'Everyone sees your ride summary; you choose what friends see';

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfilePrivacyV362Screen()));

  @override
  State<ProfilePrivacyV362Screen> createState() => _ProfilePrivacyV362ScreenState();
}

class _ProfilePrivacyV362ScreenState extends State<ProfilePrivacyV362Screen> {
  final Set<String> _busy = {};

  void _say(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _unblock(FriendsService svc, String u) async {
    setState(() => _busy.add(u));
    final err = await svc.unblock(u);
    if (!mounted) return;
    setState(() => _busy.remove(u));
    _say(err ?? 'Unblocked');
  }

  Future<void> _save(FriendsService svc, ProfileShare next) async {
    final err = await svc.setShare(next);
    if (err != null && mounted) _say(err);
  }

  static IconData _everyoneIcon(EveryoneItem i) => switch (i) {
        EveryoneItem.totalKm => Icons.route_rounded,
        EveryoneItem.rides => Icons.two_wheeler_rounded,
        EveryoneItem.level => Icons.military_tech_rounded,
        EveryoneItem.patchCount => Icons.workspace_premium_outlined,
        EveryoneItem.ridingSince => Icons.event_rounded,
        EveryoneItem.city => Icons.place_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<FriendsService?>();
    final p = svc?.profile;
    final friendsOn = context.featureOn(FriendsService.friendsFlag);
    final blocked = svc?.blocked ?? const <String>[];
    final share = p?.share ?? ProfileShare.defaults;
    return OsPage(
      pageKey: const Key('pf_privacy_v362'),
      title: ProfilePrivacyV362Screen.title,
      // v3.62 QA: the title once (the hero repeated it); its line is the header's subtitle.
      subtitle: 'Everyone sees your ride summary. You choose what friends see. Each switch saves at once.',
      subtitleMaxLines: 4, // v3.62 QA6: it was cut after "You..." at x1.3
      children: [
        // Everyone, always: read only (a tick, never a switch).
        OsSection(key: const Key('wsw_everyone'), title: 'Everyone · always', children: [
          for (final i in EveryoneItem.values)
            Semantics(
              key: Key('wsw_everyone_${i.wire}'),
              container: true,
              label: '${i.label}: everyone sees this',
              excludeSemantics: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  Icon(_everyoneIcon(i), size: 20, color: AppTheme.text2),
                  const SizedBox(width: 12),
                  Expanded(child: Text(i.label, style: AppText.body)),
                  Icon(Icons.public_rounded, size: 18, color: AppTheme.text2),
                ]),
              ),
            ),
        ]),
        if (svc != null && p != null)
          OsSection(key: const Key('wsw_friends'), title: 'Friends · you choose', children: [
            for (final i in FriendItem.values)
              DsSwitchRow(
                key: Key('wsw_friends_${i.wire}'),
                label: i.label,
                subtitle: i.sub,
                value: share.on(i),
                divider: false,
                onChanged: (v) => _save(svc, share.withItem(i, v)),
              ),
            DsSwitchRow(
              key: const Key('wsw_bio_public'),
              label: 'Show bio to everyone',
              subtitle: share.bioPublic ? 'Everyone sees your bio.' : 'Only friends see your bio.',
              value: share.bioPublic,
              divider: false,
              onChanged: (v) => _save(svc, share.withBioPublic(v)),
            ),
          ])
        else if (svc != null && svc.loading)
          const SkeletonRows(count: 3)
        else ...[
          ProfileNoteV362Plain(text: 'Your choices could not be loaded. Check your connection and try again.'),
          // v3.62 QA: a way to try again without leaving the screen.
          if (svc != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('wsw_retry'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => svc.refreshProfile(),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ),
        ],
        OsSection(key: const Key('wsw_never'), title: 'Never shown to other riders', children: [
          for (final t in neverShownItems)
            Semantics(
              container: true,
              label: '$t: never shown',
              excludeSemantics: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  Icon(Icons.lock_outline_rounded, size: 20, color: AppTheme.text2),
                  const SizedBox(width: 12),
                  Expanded(child: Text(t, style: AppText.body)),
                ]),
              ),
            ),
        ]),
        if (svc != null && p != null)
          OsSection(title: 'Finding me', children: [
            if (friendsOn)
              DsSwitchRow(
                key: const Key('profile_discoverable'),
                label: 'Let riders find me',
                subtitle: 'Search by username and "People you rode with". Off: only your exact username finds you.',
                value: p.discoverable,
                divider: false,
                onChanged: (v) async {
                  final err = await svc.setDiscoverable(v);
                  if (err != null && mounted) _say(err);
                },
              ),
            DsSwitchRow(
              key: const Key('profile_public_leaderboard'),
              label: ProfilePrivacyV362Screen.leaderboardLabel,
              subtitle: 'Only your username and rounded totals are shown on the CoRoute website.',
              value: p.publicLeaderboard,
              divider: false,
              onChanged: (v) async {
                final err = await svc.setPublicLeaderboard(v);
                if (err != null && mounted) _say(err);
              },
            ),
          ]),
        OsSection(title: osT('v362.pf.privacy.places'), children: [
          OsRow(
            key: const Key('pf_privacy_zones'),
            icon: Icons.shield_moon_outlined,
            title: PrivacyZonesScreen.title,
            sub: PrivacyZonesScreen.rowSubtitle,
            onTap: () => PrivacyZonesScreen.open(context),
          ),
        ]),
        const SizedBox(height: Space.s8),
        // Word for word from the privacy zones screen: safety first, always.
        Text(PrivacyZonesScreen.emergencyNote, key: const Key('pf_privacy_emergency_note'), style: AppText.caption.copyWith(color: AppTheme.text2)),
        if (svc != null)
          OsSection(
            key: const Key('pf_privacy_blocked'),
            title: osT('v362.pf.privacy.blocked', {'n': blocked.length}),
            children: [
              if (blocked.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text(osT('v362.pf.privacy.noBlocked'), style: AppText.label))
              else
                for (final u in blocked)
                  OsRow(
                    key: Key('pf_blocked_$u'),
                    icon: Icons.block_rounded,
                    iconColor: AppTheme.muted,
                    title: '@$u',
                    trailing: TextButton(
                      key: Key('pf_unblock_$u'),
                      onPressed: _busy.contains(u) ? null : () => _unblock(svc, u),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(osT('v362.pf.privacy.unblock')),
                    ),
                  ),
            ],
          ),
      ],
    );
  }
}

/// A plain note line inside the page (no card).
class ProfileNoteV362Plain extends StatelessWidget {
  const ProfileNoteV362Plain({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(text, style: AppText.label.copyWith(color: AppTheme.text2)));
}
