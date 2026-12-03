import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/friends_service.dart';
import '../privacy/privacy_zones_screen.dart';
import '../road_cred/rew_customise_sheet.dart';
import '../widgets/feature_switch.dart';
import 'os_widgets_v362.dart';

/// v3.62 wave 6 Profile_Privacy ("How other riders see your card"), behind `redesignV362`. Only the choices the
/// gateway stores are drawn:
///  * the three profile switches of the v3.64 profile (`/me/profile`: publicLeaderboard, discoverable, publicStats),
///    with the same labels, keys and calls as the old My profile screen;
///  * "Who sees my riding" (`riding.privacy`, four audiences per item): the wave 1 [RidingPrivacyRows], which shows
///    itself only with `roadCred` and `ridingPrivacy` on;
///  * privacy zones (the same screen as before) and the blocked riders with Unblock (`DELETE /blocks/:u`).
/// The board's per-field "On my card" audiences (home base, about you, iron horse, ride totals, stamps and patches)
/// and "Who can invite me to a trip" have no gateway field, so they are not drawn (wave 6 gaps in PROGRESS.md).
class ProfilePrivacyV362Screen extends StatefulWidget {
  const ProfilePrivacyV362Screen({super.key});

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

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<FriendsService?>();
    final p = svc?.profile;
    final friendsOn = context.featureOn(FriendsService.friendsFlag);
    final blocked = svc?.blocked ?? const <String>[];
    return OsPage(
      pageKey: const Key('pf_privacy_v362'),
      title: osT('v362.pf.privacy.title'),
      children: [
        OsHero(title: osT('v362.pf.privacy.hero'), sub: osT('v362.pf.privacy.heroSub'), icon: Icons.visibility_rounded),
        if (svc != null && p != null)
          OsSection(title: osT('v362.pf.privacy.card'), children: [
            // v3.62: the same switches, labels and calls as the old My profile screen (only bools exist here).
            DsSwitchRow(
              key: const Key('profile_public_stats'),
              label: 'Show my ride totals to everyone',
              subtitle: 'Trips and kilometres on your profile. Friends always see them; score and hours stay with friends.',
              value: p.publicStats,
              divider: false,
              onChanged: (v) async {
                final err = await svc.setPublicStats(v);
                if (err != null && mounted) _say(err);
              },
            ),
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
                label: 'Show my username on public leaderboards',
                subtitle: 'Only your username and rounded totals are shown on the CoRoute website.',
                value: p.publicLeaderboard,
                divider: false,
                onChanged: (v) async {
                  final err = await svc.setPublicLeaderboard(v);
                  if (err != null && mounted) _say(err);
                },
              ),
          ]),
        // v3.62: Everyone / Club members / Friends / Only me for each riding item (wave 1, reused as is).
        const RidingPrivacyRows(),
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
