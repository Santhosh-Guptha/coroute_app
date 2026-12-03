part of 'rider_profile_screen.dart';

// v3.62 wave 6 Profile_PublicView: another rider's profile as a rider card, behind `redesignV362`. Layout only: the
// same load, the same "rides together" list and the same action buttons ([_actionButtons]: add / accept / remove
// friend, message, invite to a trip, block, unblock, report), in the order the gateway sends them. Road cred is a row
// into the wave 1 rider card ([RewRiderCardScreen], privacy applied by the gateway), only with `roadCred` on. The
// board's card number, home base and "about you" have no gateway field.
extension _RiderProfileV362 on _RiderProfileScreenState {
  static String relationLabel(String relation) => switch (relation) {
        'FRIENDS' => 'Friend',
        'PENDING_OUT' => 'Request sent',
        'PENDING_IN' => 'Wants to be friends',
        'BLOCKED' => 'Blocked',
        'SELF' => 'You',
        _ => 'Rider',
      };

  Widget _buildV362(BuildContext context) {
    final svc = context.read<FriendsService>();
    final p = _p;
    final display = p == null ? '' : ((p.displayName ?? '').isNotEmpty ? p.displayName! : p.username);
    final list = ListView(
      key: const Key('rider_profile_v362'),
      padding: widget.asSheet ? const EdgeInsets.fromLTRB(16, 0, 16, 24) : const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        if (!widget.asSheet) ...[DsScreenHeader(title: osT('v362.pf.public.title'), onBack: () => Navigator.maybePop(context)), const SizedBox(height: 14)],
        if (_loading)
          const SkeletonProfile(cards: 1)
        else if (p == null)
          DsCard(child: Text("This rider's profile isn't available.", style: AppText.body))
        else ...[
          RiderCardV362(
            key: const Key('pf_public_card'),
            name: display,
            handle: (p.displayName ?? '').isNotEmpty ? '@${p.username}' : '',
            since: p.memberSince.isNotEmpty ? 'Rider since ${p.memberSince}' : '',
            avatarLabel: display,
            avatarUrl: p.avatarUrl,
            badge: OsChip(relationLabel(p.relation), tone: p.relation == 'FRIENDS' ? OsChipTone.ok : OsChipTone.recommended),
            facts: [
              if (p.mutualFriends > 0) RiderCardFact('Mutual friends', '${p.mutualFriends}'),
              if (p.relation == 'FRIENDS' && _togetherCount > 0) RiderCardFact('Rides together', '$_togetherCount'),
            ],
          ),
          if (osCredOn(context) && p.relation != 'BLOCKED')
            OsSection(children: [
              OsRow(
                key: const Key('pf_public_cred'),
                icon: Icons.military_tech_rounded,
                title: osT('v362.pf.public.cred'),
                sub: osT('v362.pf.public.credSub', {'name': display}),
                onTap: () => RewRiderCardScreen.open(context, p.username),
              ),
            ]),
          if (p.crewsInCommonCount > 0)
            OsSection(title: osT('v362.pf.public.packs', {'name': display}), children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Crews in common: ${p.crewsInCommon.join(', ')}${p.crewsInCommonCount > p.crewsInCommon.length ? ' and ${p.crewsInCommonCount - p.crewsInCommon.length} more' : ''}',
                  style: AppText.label,
                ),
              ),
            ]),
          if (p.hasStats) ...[
            const SizedBox(height: Space.s16),
            Semantics(header: true, child: DsSectionHeader(osT('v362.pf.public.totals'))),
            const SizedBox(height: Space.s8),
            ProfileMilesV362(cells: [
              ('${p.trips ?? 0}', 'trips'),
              (formatKm(p.totalKm ?? 0), 'ridden'),
              if (p.hasFriendStats) ('${(p.ridingHours ?? 0).round()} h', 'in the saddle'),
              if (p.hasFriendStats) (p.score == null ? '-' : '${p.score}', 'rider score'),
            ]),
          ] else if (p.relation != 'SELF' && p.relation != 'BLOCKED') ...[
            const SizedBox(height: Space.s16),
            Text(p.publicStats ? 'Ride totals are shown to friends only.' : '${p.username} keeps ride totals for friends.',
                style: AppText.caption.copyWith(color: AppTheme.text2)),
          ],
          if (p.relation == 'FRIENDS') ...[
            const SizedBox(height: Space.s16),
            DsSectionHeader(_togetherCount > 0 ? 'Rides together ($_togetherCount)' : 'Rides together'),
            _ridesTogether(p.username),
          ],
          const SizedBox(height: Space.s24),
          ..._actionButtons(p, svc),
        ],
      ],
    );
    if (widget.asSheet) return Material(color: AppTheme.bg, child: list);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(child: ContentWidth(maxWidth: 640, child: list)),
    );
  }
}
