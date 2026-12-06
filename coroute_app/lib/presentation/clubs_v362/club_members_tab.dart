import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/communities_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart' show LeaderboardPeriod, LeaderboardRow;
import '../../domain/social/crew_rules.dart';
import '../road_cred/rew_social_screens.dart';
import '../road_cred/road_cred_widgets.dart';
import '../social/rider_profile_screen.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';
import 'club_widgets_v362.dart';

/// How the members list is sorted. Road points or level only: speed is never a ranking.
enum MemberSort {
  points('Road points'),
  level('Level');

  const MemberSort(this.label);
  final String label;
}

/// v3.62 wave 2 Club_MembersTab: join requests for the admins (approve / decline), then every member. With `roadCred`
/// on, the members are the club's Road cred board: rank by Road points, level from verified riding, patches, and a
/// lock ("Hidden by rider") wherever a rider keeps an item to themselves (hidden points sit unranked). Off, the plain
/// member list. Pending invites stay as on the v3.55 crew page.
///
/// The boards show "Meets 4 of 4" on each join request. The gateway's request list carries no eligibility of the
/// asking rider (and eligibility answers only for the rider who asks), so that line is not drawn: a gateway follow-up.
class ClubMembersTab extends StatefulWidget {
  const ClubMembersTab({
    super.key,
    required this.crewId,
    required this.crewName,
    this.crew,
    this.publicMembers = const [],
    required this.onChanged,
    this.onMember,
  });
  final String crewId;
  final String crewName;

  /// The member view (null when I am not in the club).
  final CrewDetail? crew;

  /// A public club seen from outside: card and role.
  final List<(RiderCard, String)> publicMembers;
  final Future<void> Function() onChanged;

  /// Admin actions for one member (null when I have none).
  final void Function(CrewMember m)? onMember;

  @override
  State<ClubMembersTab> createState() => _ClubMembersTabState();
}

class _ClubMembersTabState extends State<ClubMembersTab> {
  List<JoinRequestRow> _requests = const [];
  List<LeaderboardRow>? _board;
  String _q = '';
  MemberSort _sort = MemberSort.points;
  final Set<String> _deciding = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(covariant ClubMembersTab old) {
    super.didUpdateWidget(old);
    if (old.crew?.members.length != widget.crew?.members.length) _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final api = context.read<ApiClient?>();
    final rc = context.featureOnNow(FeatureFlagsService.roadCredFlag) ? context.read<RoadCredService?>() : null;
    final c = widget.crew;
    var requests = const <JoinRequestRow>[];
    if (c != null && c.canManage && api != null) {
      try {
        // v3.62 round 2: the rows carry "Meets N of M" and whether the rider accepted the house rules.
        requests = await CommunitiesService(api).requestRows(widget.crewId);
      } catch (_) {}
    }
    List<LeaderboardRow>? board;
    if (rc != null && (c != null || widget.publicMembers.isNotEmpty)) {
      board = await rc.clubLeaderboard(widget.crewId, period: LeaderboardPeriod.month);
    }
    if (!mounted) return;
    setState(() {
      _requests = requests;
      _board = board == null || board.isEmpty ? null : board;
    });
  }

  Future<void> _decide(String username, bool approve) async {
    final api = context.read<ApiClient?>();
    if (api == null) return;
    setState(() => _deciding.add(username));
    final err = await CommunitiesService(api).decide(widget.crewId, username, approve);
    if (!mounted) return;
    setState(() => _deciding.remove(username));
    showAppToast(context, err ?? (approve ? '$username is in the pack' : 'Request declined'), error: err != null);
    await _load();
    await widget.onChanged();
  }

  bool _match(String username, String displayName) {
    final q = _q.trim().toLowerCase();
    return q.isEmpty || username.toLowerCase().contains(q) || displayName.toLowerCase().contains(q);
  }

  String _roleOf(String username) {
    for (final m in widget.crew?.members ?? const <CrewMember>[]) {
      if (m.username == username) return m.role;
    }
    for (final (card, role) in widget.publicMembers) {
      if (card.username == username) return role;
    }
    return CrewRoles.member;
  }

  CrewMember? _memberOf(String username) {
    for (final m in widget.crew?.members ?? const <CrewMember>[]) {
      if (m.username == username) return m;
    }
    return null;
  }

  static String _roleLabel(String role) => role == CrewRoles.admin ? 'Admin' : role == CrewRoles.coAdmin ? 'Co-admin' : '';

  List<LeaderboardRow> _sorted(List<LeaderboardRow> rows) {
    final out = [for (final r in rows) if (_match(r.username, r.displayName)) r];
    int byNum(Visible<int> a, Visible<int> b) => (b.valueOrNull ?? -1).compareTo(a.valueOrNull ?? -1);
    switch (_sort) {
      case MemberSort.points:
        // The gateway's ranks; unranked (hidden points) last, in the order they came.
        out.sort((a, b) => (a.rank ?? 1 << 30).compareTo(b.rank ?? 1 << 30));
      case MemberSort.level:
        out.sort((a, b) => byNum(a.level, b.level));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.crew;
    final board = clubCredOn(context) ? _board : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c != null && c.canManage && _requests.isNotEmpty) ...[
          DsCard(
            key: const Key('club_requests'),
            warning: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.requests.title', {'n': _requests.length}), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              for (final JoinRequestRow(:card, :eligibility, :rulesAccepted) in _requests)
                ConstrainedBox(
                  key: Key('club_request_${card.username}'),
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Row(children: [
                    UserAvatar(label: card.username, avatarUrl: card.avatarUrl, size: 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(card.displayName.isNotEmpty ? card.displayName : card.username, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        Text(rcT('v362.club.requests.asked'), style: AppText.caption),
                        if (eligibility != null && context.featureOn(FeatureFlagsService.clubJoinRulesFlag))
                          Text(
                            eligibility.line,
                            key: Key('club_request_meets_${card.username}'),
                            style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: eligibility.qualifies ? AppTheme.accentText : AppTheme.warnText),
                          ),
                        if (rulesAccepted == true && clubsV362On(context))
                          Text(rcT('v362.club.requests.rules'), key: Key('club_request_rules_${card.username}'), style: AppText.caption),
                      ]),
                    ),
                    IconButton(
                      tooltip: 'Decline ${card.username}',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: _deciding.contains(card.username) ? null : () => _decide(card.username, false),
                    ),
                    TextButton(
                      key: Key('club_approve_${card.username}'),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: _deciding.contains(card.username) ? null : () => _decide(card.username, true),
                      child: const Text('Approve'),
                    ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: Space.s16),
        ],
        TextField(
          key: const Key('club_members_search'),
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: rcT('v362.club.members.search'), isDense: false),
          onChanged: (v) => setState(() => _q = v),
        ),
        const SizedBox(height: Space.s8),
        if (board != null) ...[
          RcFilter<MemberSort>(
            values: MemberSort.values,
            selected: _sort,
            label: (s) => s.label,
            semanticsLabel: 'Sort members',
            onChanged: (s) => setState(() => _sort = s),
          ),
          const SizedBox(height: Space.s8),
          ClubVoice('v362.club.board.title', subKey: 'v362.club.board.sub', args: {'n': board.length}),
          const SizedBox(height: Space.s8),
          DsCard(
            key: const Key('club_board'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [for (final r in _sorted(board)) _boardRow(r)]),
          ),
          TextButton(
            key: const Key('club_board_all'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLeaderboardScreen(crewId: widget.crewId, crewName: widget.crewName))),
            child: Text(rcT('v362.club.board.all', {'n': board.length})),
          ),
        ] else
          DsCard(
            key: const Key('club_member_list'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [
              if (c != null)
                for (final m in c.members)
                  if (_match(m.username, m.displayName)) _plainRow(m.username, m.displayName, m.avatarUrl, m.role),
              if (c == null)
                for (final (card, role) in widget.publicMembers)
                  if (_match(card.username, card.displayName)) _plainRow(card.username, card.displayName, card.avatarUrl, role),
            ]),
          ),
        if (c != null && c.canInvite && c.invites.isNotEmpty) ...[
          const SizedBox(height: Space.s24),
          DsSectionHeader('Invited (${c.invites.length})'),
          const SizedBox(height: Space.s12),
          DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [
              for (var i = 0; i < c.invites.length; i++)
                DsListRow(
                  label: c.invites[i].username,
                  value: 'Waiting',
                  divider: i < c.invites.length - 1,
                  trailing: TextButton(
                    onPressed: () async {
                      final err = await context.read<CrewsService>().cancelInvite(c.crewId, c.invites[i].inviteId);
                      if (!context.mounted) return;
                      showAppToast(context, err ?? 'Invite cancelled', error: err != null);
                      await widget.onChanged();
                    },
                    child: const Text('Cancel'),
                  ),
                ),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _options(String username) {
    final m = _memberOf(username);
    final on = widget.onMember;
    if (on == null || m == null || m.role == CrewRoles.admin) return const SizedBox.shrink();
    return IconButton(tooltip: 'Options for $username', icon: const Icon(Icons.more_vert_rounded), onPressed: () => on(m));
  }

  Widget _plainRow(String username, String displayName, String? avatarUrl, String role) {
    final r = _roleLabel(role);
    return ConstrainedBox(
      key: Key('club_member_$username'),
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(children: [
        Expanded(
          child: RcRow(
            // v3.62 QA6: the display name; the username only when there is none.
            title: displayName.isEmpty ? username : displayName,
            trailing: r.isEmpty ? const SizedBox.shrink() : DsChip(r),
            onTap: () => RiderProfileScreen.open(context, username),
          ),
        ),
        _options(username),
      ]),
    );
  }

  Widget _boardRow(LeaderboardRow r) {
    final role = _roleLabel(_roleOf(r.username));
    final level = r.level.fold(shown: (n) => 'L$n ${RoadLevels.riderName(n)}', hidden: () => 'Level hidden');
    final patches = r.badgesCount.fold(shown: (n) => '$n ${n == 1 ? 'patch' : 'patches'}', hidden: () => 'patches hidden');
    final points = r.roadPoints.valueOrNull;
    final label = [
      r.rank == null ? 'Unranked' : 'Rank ${r.rank}',
      r.label,
      if (role.isNotEmpty) role,
      level,
      patches,
      points == null ? 'Road points hidden by rider' : '${fmtThousands(points)} Road points',
    ].join(', ');
    return Row(
      key: Key('club_board_${r.username}'),
      children: [
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              label: label,
              button: true,
              child: InkWell(
                onTap: () => RiderProfileScreen.open(context, r.username),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: ExcludeSemantics(
                      child: Row(children: [
                        SizedBox(width: 28, child: Text(r.rank == null ? '–' : '${r.rank}', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                        UserAvatar(label: r.label, size: 36),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                              Text(r.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)), // v3.62 QA6: display name
                              if (role.isNotEmpty) DsChip(role),
                              if (r.isMe) const DsChip('You'),
                            ]),
                            Text('$level · $patches', style: AppText.caption),
                          ]),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 96),
                          child: points == null
                              ? const HiddenByRider()
                              : Text('${fmtThousands(points)} RP', textAlign: TextAlign.end, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        _options(r.username),
      ],
    );
  }
}
