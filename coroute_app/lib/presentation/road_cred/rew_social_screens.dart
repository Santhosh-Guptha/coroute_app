import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import 'rew_customise_sheet.dart';
import 'road_cred_widgets.dart';

/// The rider's clubs (for the club board and the club awards), from CrewsService when it is provided.
List<CrewSummary> rcMyClubs(BuildContext context) {
  try {
    return context.read<CrewsService?>()?.crews ?? const <CrewSummary>[];
  } catch (_) {
    return const <CrewSummary>[];
  }
}

/// A small club picker (only when the rider is in more than one club). 48 dp chips.
class _ClubPicker extends StatelessWidget {
  const _ClubPicker({required this.clubs, required this.selected, required this.onChanged});
  final List<CrewSummary> clubs;
  final String selected;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    if (clubs.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: RcFilter<String>(
        values: [for (final c in clubs) c.crewId],
        selected: selected,
        label: (id) => clubs.firstWhere((c) => c.crewId == id).name,
        onChanged: onChanged,
        semanticsLabel: 'Club',
      ),
    );
  }
}

// --------------------------------------------------------------------------------------------- rider card

/// v3.62 a rider card as the viewer may see it (board Rew_RiderCard). The gateway applies the rider's privacy:
/// hidden items show a lock ("Hidden by rider"), never a blank or a 0. Others see earned patches only.
class RewRiderCardScreen extends StatefulWidget {
  const RewRiderCardScreen({super.key, required this.username});
  final String username;

  static Future<void> open(BuildContext context, String username) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewRiderCardScreen(username: username)));

  @override
  State<RewRiderCardScreen> createState() => _RewRiderCardScreenState();
}

class _RewRiderCardScreenState extends State<RewRiderCardScreen> {
  RiderCard? _card;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await context.read<RoadCredService>().riderCard(widget.username);
    if (mounted) {
      setState(() {
        _card = c;
        _done = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    final name = c == null ? '@${widget.username}' : (c.displayName.isNotEmpty ? c.displayName : '@${c.username}');
    return RcPage(
      title: rcT('v362.rc.card.title'),
      onRefresh: _load,
      children: [
        if (!_done)
          const RcLoading()
        else if (c == null)
          RcError(onRetry: _load, title: rcT('v362.rc.card.notLoaded'))
        else ...[
          Semantics(
            container: true,
            label: '$name, level and Road points',
            child: DsCard(
              key: const Key('rew_card_head'),
              child: Wrap(spacing: 14, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                c.level.fold(
                  shown: (l) => LevelRing(key: const Key('rew_card_ring'), level: l, size: 88),
                  hidden: () => DsAvatar(_initials(name), size: 72),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                    if (c.displayName.isNotEmpty) Text('@${c.username}', style: AppText.label),
                    const SizedBox(height: 4),
                    c.level.fold(shown: (l) => Text(l.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)), hidden: () => const HiddenByRider(what: 'Level')),
                  ]),
                ),
              ]),
            ),
          ),
          const SizedBox(height: Space.s12),
          DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(children: [
              RcRow(
                key: const Key('rew_card_points'),
                title: 'Road points',
                trailing: c.roadPoints.fold(shown: (p) => RpChip(points: p), hidden: () => const HiddenByRider(what: 'Road points')),
              ),
              Divider(height: 1, color: AppTheme.border),
              RcRow(
                key: const Key('rew_card_stats'),
                title: 'Ride stats',
                sub: c.rideStats.fold(
                  shown: (r) => '${fmtThousands(r.km)} km · ${r.rides} rides · led or swept ${r.ledOrSwept}',
                  hidden: () => 'km, rides, led or swept',
                ),
                trailing: c.rideStats.isHidden ? const HiddenByRider(what: 'Ride stats') : null,
              ),
            ]),
          ),
          const SizedBox(height: Space.s16),
          c.badges.fold(
            shown: (list) {
              final shelf = [...list]..sort((a, b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0));
              return Semantics(
                container: true,
                label: 'Patch shelf',
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  DsSectionHeader('Patch shelf · ${shelf.length} patches'),
                  const SizedBox(height: Space.s8),
                  if (shelf.isEmpty) Text('No patches yet.', style: AppText.label) else PatchGrid(badges: shelf),
                ]),
              );
            },
            hidden: () => DsCard(key: const Key('rew_card_patches_hidden'), child: Row(children: [Expanded(child: Text('Patches', style: AppText.body)), const HiddenByRider(what: 'Patches')])),
          ),
          const SizedBox(height: Space.s16),
          c.awards.fold(
            shown: (list) => Semantics(
              container: true,
              label: 'Awards',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                DsSectionHeader('Awards and achievements'),
                const SizedBox(height: Space.s8),
                if (list.isEmpty)
                  Text('No awards yet.', style: AppText.label)
                else
                  DsCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Column(children: [for (final a in list) RcRow(title: '${a.title} · ${a.monthLabel}', sub: [a.note, a.crewName].where((x) => x.isNotEmpty).join(' · '))]),
                  ),
              ]),
            ),
            hidden: () => DsCard(key: const Key('rew_card_awards_hidden'), child: Row(children: [Expanded(child: Text('Awards', style: AppText.body)), const HiddenByRider(what: 'Awards')])),
          ),
          const SizedBox(height: Space.s12),
          Text(rcT('v362.rc.card.sub', {'name': c.displayName.isNotEmpty ? c.displayName : '@${c.username}'}), style: AppText.caption),
          Text(rcT('v362.rc.card.mystery'), style: AppText.caption),
        ],
      ],
    );
  }

  static String _initials(String n) {
    final parts = n.replaceAll('@', '').split(RegExp(r'[\s._]+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts[1][0] : '')).toUpperCase();
  }
}

// --------------------------------------------------------------------------------------------- leaderboard

/// v3.62 club board (board Rew_Leaderboard): every member, This week / This month / All time. A rider who hides their
/// points sits unranked ("–", "Hidden by rider"); hidden levels and patches show the lock.
class RewLeaderboardScreen extends StatefulWidget {
  const RewLeaderboardScreen({super.key, this.crewId, this.crewName = ''});
  final String? crewId;
  final String crewName;

  static Future<void> open(BuildContext context, {String? crewId, String crewName = ''}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLeaderboardScreen(crewId: crewId, crewName: crewName)));

  @override
  State<RewLeaderboardScreen> createState() => _RewLeaderboardScreenState();
}

class _RewLeaderboardScreenState extends State<RewLeaderboardScreen> {
  LeaderboardPeriod _period = LeaderboardPeriod.week;
  List<LeaderboardRow> _rows = const [];
  late List<CrewSummary> _clubs = rcMyClubs(context);
  String? _crewId;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _crewId = widget.crewId ?? (_clubs.isEmpty ? null : _clubs.first.crewId);
    _load();
  }

  Future<void> _load() async {
    final id = _crewId;
    if (id == null) {
      final crews = context.read<CrewsService?>();
      if (crews != null && crews.crews.isEmpty) {
        await crews.refresh();
        if (!mounted) return;
        _clubs = crews.crews;
        if (_clubs.isNotEmpty) {
          _crewId = _clubs.first.crewId;
          return _load();
        }
      }
      if (mounted) setState(() => _done = true);
      return;
    }
    setState(() => _done = false);
    final rows = await context.read<RoadCredService>().clubLeaderboard(id, period: _period);
    if (mounted) {
      setState(() {
        _rows = rows;
        _done = true;
      });
    }
  }

  String get _clubName {
    if (widget.crewName.isNotEmpty && _crewId == widget.crewId) return widget.crewName;
    return _clubs.where((c) => c.crewId == _crewId).map((c) => c.name).firstOrNull ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService>();
    final me = _rows.where((r) => r.isMe).firstOrNull;
    return RcPage(
      title: rcT('v362.rc.board.screen'),
      onRefresh: _load,
      children: [
        RcVoice(title: rcT('v362.rc.board.title'), sub: _clubName.isEmpty ? rcT('v362.rc.board.noClubSub') : '$_clubName · all ${_rows.length} members'),
        const SizedBox(height: Space.s12),
        _ClubPicker(clubs: _clubs, selected: _crewId ?? '', onChanged: (id) => setState(() {
              _crewId = id;
              _load();
            })),
        if (_crewId == null && _done)
          RcEmpty(icon: Icons.groups_rounded, title: rcT('v362.rc.board.noClub.title'), message: rcT('v362.rc.board.noClub.sub'))
        else ...[
          RcFilter<LeaderboardPeriod>(
            values: LeaderboardPeriod.values,
            selected: _period,
            label: (p) => p.label,
            onChanged: (p) => setState(() {
              _period = p;
              _load();
            }),
            semanticsLabel: 'Time range',
          ),
          const SizedBox(height: Space.s12),
          if (!_done)
            const RcLoading()
          else if (_rows.isEmpty)
            RcEmpty(icon: Icons.leaderboard_rounded, title: rcT('v362.rc.board.empty.title'), message: rcT('v362.rc.board.empty.sub'))
          else
            Semantics(
              container: true,
              label: 'Every member',
              child: DsCard(
                key: const Key('rew_board_list'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < _rows.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: AppTheme.border),
                    _BoardRow(row: _rows[i], onTap: () => RewRiderCardScreen.open(context, _rows[i].username)),
                  ],
                ]),
              ),
            ),
          if (me != null) ...[
            const SizedBox(height: Space.s12),
            Semantics(
              container: true,
              label: 'Your place',
              child: DsCard(
                key: const Key('rew_board_me'),
                accent: true,
                child: Row(children: [
                  Text(me.rankLabel, style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText)),
                  const SizedBox(width: 12),
                  Expanded(child: Text('You · ${me.username}', style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
                  me.roadPoints.fold(shown: (p) => Text('${fmtThousands(p)} RP', style: AppText.label), hidden: () => const HiddenByRider()),
                ]),
              ),
            ),
          ],
          const SizedBox(height: Space.s12),
          Text(rcT('v362.rc.board.sub'), style: AppText.caption),
          const RcFairPlay(),
          if (rc.privacyEnabled)
            DsButton(
              key: const Key('rew_board_who'),
              label: rcT('v362.rc.board.choose'),
              icon: Icons.tune_rounded,
              tone: DsButtonTone.outline,
              height: 48,
              onPressed: () => RewCustomiseSheet.show(context),
            ),
        ],
      ],
    );
  }
}

class _BoardRow extends StatelessWidget {
  const _BoardRow({required this.row, required this.onTap});
  final LeaderboardRow row;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final r = row;
    final lvl = r.level.fold(shown: (n) => 'L$n ${RoadLevels.riderName(n)}', hidden: () => 'Level hidden by rider');
    final patches = r.badgesCount.fold(shown: (n) => n == 1 ? '1 patch' : '$n patches', hidden: () => 'patches hidden by rider');
    final pts = r.roadPoints.fold(shown: (p) => '${fmtThousands(p)} RP', hidden: () => hiddenByRider);
    return Semantics(
      button: true,
      label: '${r.rank == null ? 'Unranked' : 'Rank ${r.rank}'}, ${r.isMe ? 'you, ' : ''}${r.username}, $lvl, $patches, $pts',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('rew_board_row_${r.username}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              SizedBox(width: 40, child: Text(r.rankLabel, style: AppText.body.copyWith(fontWeight: FontWeight.w800, color: r.rank != null && r.rank! <= 3 ? AppTheme.accentStrong : AppTheme.text))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.isMe ? 'You · ${r.username}' : r.username, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  Text('$lvl · $patches', style: AppText.label),
                ]),
              ),
              const SizedBox(width: 8),
              // v3.62 capped so "Hidden by rider" wraps at large text instead of pushing the row past the edge.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: r.roadPoints.isHidden
                    ? const HiddenByRider()
                    : Text(pts, textAlign: TextAlign.end, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------------------------------- awards

/// v3.62 monthly awards (board Rew_Awards): this month's club leaders (settled months are winners), and my shelf.
/// A holder who hides their awards shows "Hidden by rider". Club votes are not built yet (no gateway endpoint).
class RewAwardsScreen extends StatefulWidget {
  const RewAwardsScreen({super.key, this.crewId});
  final String? crewId;

  static Future<void> open(BuildContext context, {String? crewId}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewAwardsScreen(crewId: crewId)));

  @override
  State<RewAwardsScreen> createState() => _RewAwardsScreenState();
}

class _RewAwardsScreenState extends State<RewAwardsScreen> {
  ClubRoadCred? _club;
  late final List<CrewSummary> _clubs = rcMyClubs(context);
  String? _crewId;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _crewId = widget.crewId ?? (_clubs.isEmpty ? null : _clubs.first.crewId);
    _load();
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService>();
    await rc.refresh();
    final id = _crewId;
    final club = id == null ? null : await rc.clubRoadCred(id);
    if (mounted) {
      setState(() {
        _club = club;
        _done = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RoadCredService>().summary;
    final clubAwards = _club?.awards ?? const <RoadAward>[];
    return RcPage(
      title: rcT('v362.rc.awards.screen'),
      onRefresh: _load,
      children: [
        RcVoice(title: rcT('v362.rc.awards.title'), sub: rcT('v362.rc.awards.sub')),
        const SizedBox(height: Space.s12),
        _ClubPicker(clubs: _clubs, selected: _crewId ?? '', onChanged: (id) => setState(() {
              _crewId = id;
              _load();
            })),
        if (!_done && s == null)
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else ...[
          if (clubAwards.isNotEmpty)
            Semantics(
              container: true,
              label: "This month's winners",
              child: DsCard(
                key: const Key('rew_awards_club'),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(children: [
                  for (final a in clubAwards)
                    RcRow(
                      title: '${a.title} · ${a.monthLabel}${a.settled ? '' : ' (so far)'}',
                      sub: a.rider?.fold(shown: (r) => r.line.isEmpty ? r.shownName : '${r.shownName} · ${r.line}', hidden: () => '') ?? '',
                      trailing: a.rider != null && a.rider!.isHidden ? const HiddenByRider() : null,
                    ),
                ]),
              ),
            )
          else if (_crewId != null)
            Text(rcT('v362.rc.awards.noneYet'), style: AppText.label),
          const SizedBox(height: Space.s16),
          Semantics(
            container: true,
            label: 'Your awards shelf',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DsSectionHeader(rcT('v362.rc.awards.shelf'), trailing: Text('${s.awards.length} awards', style: AppText.caption)),
              const SizedBox(height: Space.s8),
              if (s.awards.isEmpty)
                RcEmpty(icon: Icons.emoji_events_outlined, title: rcT('v362.rc.awards.empty.title'), message: rcT('v362.rc.awards.empty.sub'))
              else
                DsCard(
                  key: const Key('rew_awards_shelf'),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (final a in s.awards) RcRow(icon: Icons.emoji_events_rounded, title: a.title, sub: [a.monthLabel, a.crewName, a.note].where((x) => x.isNotEmpty).join(' · ')),
                  ]),
                ),
            ]),
          ),
          const RcFairPlay(),
        ],
      ],
    );
  }
}

// --------------------------------------------------------------------------------------------- challenges

enum _ChallengeFilter { all, me, club }

/// v3.62 challenges (board Rew_Challenges): personal and club dares of the month with progress and Join. No challenge
/// asks anyone to ride faster or farther than is safe.
class RewChallengesScreen extends StatefulWidget {
  const RewChallengesScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewChallengesScreen()));

  @override
  State<RewChallengesScreen> createState() => _RewChallengesScreenState();
}

class _RewChallengesScreenState extends State<RewChallengesScreen> {
  _ChallengeFilter _f = _ChallengeFilter.all;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await context.read<RoadCredService>().loadChallenges();
    if (mounted) setState(() => _done = true);
  }

  Future<void> _join(RoadChallenge c) async {
    final ok = await context.read<RoadCredService>().joinChallenge(c.id, crewId: c.crewId);
    if (!mounted) return;
    showAppToast(context, ok ? rcT('v362.rc.challenges.joined') : rcT('v362.rc.notSaved'), error: !ok);
  }

  @override
  Widget build(BuildContext context) {
    final all = context.watch<RoadCredService>().challenges;
    final shown = [
      for (final c in all)
        if (_f == _ChallengeFilter.all || (_f == _ChallengeFilter.me && c.scope == ChallengeScope.me) || (_f == _ChallengeFilter.club && c.scope == ChallengeScope.club)) c,
    ];
    final now = DateTime.now().millisecondsSinceEpoch;
    return RcPage(
      title: rcT('v362.rc.challenges.screen'),
      onRefresh: _load,
      children: [
        RcVoice(title: rcT('v362.rc.challenges.title'), sub: rcT('v362.rc.challenges.sub')),
        const SizedBox(height: Space.s12),
        RcFilter<_ChallengeFilter>(
          values: _ChallengeFilter.values,
          selected: _f,
          label: (f) => switch (f) { _ChallengeFilter.all => 'All', _ChallengeFilter.me => 'Just me', _ChallengeFilter.club => 'Club' },
          onChanged: (f) => setState(() => _f = f),
          semanticsLabel: 'Challenge type',
        ),
        const SizedBox(height: Space.s12),
        if (!_done && all.isEmpty)
          const RcLoading()
        else if (shown.isEmpty)
          RcEmpty(icon: Icons.flag_outlined, title: rcT('v362.rc.challenges.empty.title'), message: rcT('v362.rc.challenges.empty.sub'), actionLabel: 'Try again', onAction: _load)
        else
          for (final c in shown) ...[
            _ChallengeCard(c: c, nowMs: now, onJoin: () => _join(c)),
            const SizedBox(height: Space.s12),
          ],
        Text(rcT('v362.rc.fair.challenge'), key: const Key('rew_challenges_fair'), style: AppText.caption),
        const RcFairPlay(),
      ],
    );
  }
}

class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({required this.c, required this.nowMs, required this.onJoin});
  final RoadChallenge c;
  final int nowMs;
  final VoidCallback onJoin;
  @override
  Widget build(BuildContext context) {
    final club = c.scope == ChallengeScope.club;
    final scope = club ? 'Club challenge${c.crewName.isEmpty ? '' : ' · ${c.crewName}'}' : 'Just me';
    final reward = c.rewardRp > 0 ? '+${c.rewardRp} RP' : (c.rewardBadgeName.isNotEmpty ? c.rewardBadgeName : '');
    final ends = c.endsLine(nowMs);
    return DsCard(
      key: Key('rew_challenge_${c.key}'),
      accent: c.joined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(c.joined ? '$scope · joined' : scope, style: AppText.overline),
          if (reward.isNotEmpty) DsChip(reward),
        ]),
        const SizedBox(height: 6),
        Text(c.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Semantics(label: '${c.done} of ${c.total}', child: DsProgressBar(value: c.fraction, height: 8)),
        const SizedBox(height: 6),
        Text([c.progressLine, ends].where((x) => x.isNotEmpty).join(' · '), style: AppText.label),
        if (club && c.rewardBadgeName.isNotEmpty) Text('The whole club gets the ${c.rewardBadgeName}', style: AppText.caption),
        const SizedBox(height: 8),
        if (c.completed || c.complete)
          Align(alignment: Alignment.centerLeft, child: DsChip('Done'))
        else if (!c.joined)
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              button: true,
              label: club ? 'Join the club challenge: ${c.title}' : 'Join: ${c.title}',
              excludeSemantics: true,
              onTap: onJoin,
              child: FilledButton(
                key: Key('rew_challenge_join_${c.key}'),
                onPressed: onJoin,
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(club ? rcT('v362.rc.challenges.joinClub') : rcT('v362.rc.challenges.join')),
              ),
            ),
          ),
      ]),
    );
  }
}
