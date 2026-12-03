import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../../domain/road_cred/rp_ledger.dart';
import '../../domain/road_cred/rp_values.dart';
import 'rew_history_screen.dart';
import 'road_cred_widgets.dart';

/// v3.62 rider and club ladders (board Rew_Levels). Levels come from verified riding only, never from Road points or
/// speed, and never go down. The club ladder shows the rider's first club (when they have one).
class RewLevelsScreen extends StatefulWidget {
  const RewLevelsScreen({super.key, this.crewId});
  final String? crewId;

  static Future<void> open(BuildContext context, {String? crewId}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLevelsScreen(crewId: crewId)));

  @override
  State<RewLevelsScreen> createState() => _RewLevelsScreenState();
}

class _RewLevelsScreenState extends State<RewLevelsScreen> {
  ClubRoadCred? _club;
  String _clubName = '';
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService>();
    final crews = context.read<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final id = widget.crewId ?? (crews.isEmpty ? null : crews.first.crewId);
    await rc.refresh();
    ClubRoadCred? club;
    if (id != null) club = await rc.clubRoadCred(id);
    if (!mounted) return;
    setState(() {
      _club = club;
      _clubName = crews.where((c) => c.crewId == id).map((c) => c.name).firstOrNull ?? '';
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService>();
    final s = rc.summary;
    return RcPage(
      title: rcT('v362.rc.levels.screen'),
      onRefresh: _load,
      children: [
        if (s == null && !_done)
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else ...[
          RcVoice(title: rcT('v362.rc.levels.title'), sub: rcT('v362.rc.levels.sub')),
          const SizedBox(height: Space.s8),
          Text('${fmtThousands(s.counters.km)} km · ${s.counters.rides} rides · ${s.counters.groupRides} group rides', style: AppText.label),
          const SizedBox(height: Space.s12),
          DsCard(
            tinted: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.level.title, key: const Key('rew_levels_current'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(rcT('v362.rc.levels.pointsNote'), style: AppText.label),
            ]),
          ),
          const SizedBox(height: Space.s12),
          _Ladder(key: const Key('rew_levels_rider'), rungs: RoadLevels.rider, current: s.level, hereLabel: 'You are here', label: 'Rider levels'),
          const SizedBox(height: Space.s12),
          Text(rcT('v362.rc.levels.counts'), style: AppText.caption),
          const RcFairPlay(),
          if (_club != null) ...[
            const SizedBox(height: Space.s16),
            RcVoice(title: rcT('v362.rc.clubLevels.title'), sub: _clubName.isEmpty ? rcT('v362.rc.clubLevels.sub') : _clubName),
            const SizedBox(height: Space.s12),
            _ClubStats(club: _club!),
            const SizedBox(height: Space.s12),
            _Ladder(key: const Key('rew_levels_club'), rungs: RoadLevels.club, current: _club!.level, hereLabel: 'Club is here', label: 'Club levels'),
            const SizedBox(height: Space.s12),
            Text(rcT('v362.rc.clubLevels.safety'), style: AppText.caption),
          ],
        ],
      ],
    );
  }
}

class _ClubStats extends StatelessWidget {
  const _ClubStats({required this.club});
  final ClubRoadCred club;
  @override
  Widget build(BuildContext context) {
    final c = club.counters;
    final rate = c.allHomeRate;
    return DsCard(
      child: Row(children: [
        Expanded(child: DsStatCell(label: 'group rides', value: fmtThousands(c.groupRides))),
        Expanded(child: DsStatCell(label: 'club km', value: fmtThousands(c.km))),
        Expanded(child: DsStatCell(label: 'all home', value: rate == null ? '–' : '${(rate * 100).round()}%')),
      ]),
    );
  }
}

class _Ladder extends StatelessWidget {
  const _Ladder({super.key, required this.rungs, required this.current, required this.hereLabel, required this.label});
  final List<LevelRung> rungs;
  final LevelStatus current;
  final String hereLabel;
  final String label;

  @override
  Widget build(BuildContext context) {
    final next = current.next;
    return Semantics(
      container: true,
      label: label,
      child: DsCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Column(children: [
          for (final r in rungs) ...[
            if (r.n > 1) Divider(height: 1, color: AppTheme.border),
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    width: 32,
                    child: Text('${r.n}', style: AppText.title.copyWith(color: r.n <= current.n ? AppTheme.accentText : AppTheme.text2, fontWeight: FontWeight.w800)),
                  ),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(next != null && r.n == next.n ? '${r.name} · next' : r.name, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      Text(r.note, style: AppText.label),
                      if (r.n == current.n) Padding(padding: const EdgeInsets.only(top: 4), child: DsChip(hereLabel)),
                      if (next != null && r.n == next.n)
                        for (final n in next.needs)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Row(children: [
                              Expanded(child: Text(n.label, style: AppText.label)),
                              const SizedBox(width: 8),
                              // v3.62 Flexible so a long amount wraps at large text instead of overflowing.
                              Flexible(
                                  child: Text(n.met ? (n.key == 'allHomeRate' ? '${(n.have * 100).round()}% · ok' : 'done') : '${RoadLevels.amountLabel(n.key, n.gap)} to go',
                                  textAlign: TextAlign.end, style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: n.met ? AppTheme.success : AppTheme.text))),
                            ]),
                          ),
                    ]),
                  ),
                  if (r.n < current.n) Semantics(label: 'Done', child: Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 20)),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// v3.62 "How Road points work" (board Rew_HowItWorks). The values come from the gateway (GET /road-cred/values,
/// kept by RoadCredService); [RpValues] is only the offline fallback until they load.
class RewHowItWorksScreen extends StatefulWidget {
  const RewHowItWorksScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewHowItWorksScreen()));

  @override
  State<RewHowItWorksScreen> createState() => _RewHowItWorksScreenState();
}

class _RewHowItWorksScreenState extends State<RewHowItWorksScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<RoadCredService?>()?.loadValues();
    });
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService?>();
    final level = rc?.summary?.level.n ?? 0;
    final table = rc?.values;
    return RcPage(
      title: rcT('v362.rc.how.screen'),
      trailing: TextButton(
        key: const Key('rew_how_history'),
        onPressed: () => RewHistoryScreen.open(context),
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        child: Text(rcT('v362.rc.how.historyLink')),
      ),
      bottom: DsButton(key: const Key('rew_how_done'), label: rcT('v362.rc.how.done'), height: 52, onPressed: () => Navigator.maybePop(context)),
      children: [
        RcVoice(title: rcT('v362.rc.how.title'), sub: rcT('v362.rc.how.sub')),
        const SizedBox(height: Space.s12),
        DsCard(tinted: true, child: Text(rcT('v362.rc.points.sub'), style: AppText.body)),
        const SizedBox(height: Space.s16),
        DsSectionHeader(rcT('v362.rc.how.ways')),
        const SizedBox(height: Space.s8),
        DsCard(
          key: const Key('rew_how_ways'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            for (final w in RpValues.ways)
              RcRow(
                title: w.title,
                sub: w.reason == RpReason.review && table != null ? 'Up to ${table.dailyCap} points a day from reviews and kudos' : w.sub,
                trailing: DsChip(w.amountIn(table)),
              ),
          ]),
        ),
        const SizedBox(height: Space.s16),
        DsSectionHeader(rcT('v362.rc.how.never')),
        const SizedBox(height: Space.s8),
        DsCard(
          warning: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final n in RpValues.neverCounts) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(n, style: AppText.body)),
            Text(rcSafetyLine, key: const Key('rew_how_safety'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(height: Space.s16),
        DsSectionHeader(
          rcT('v362.rc.how.levels'),
          trailing: TextButton(onPressed: () => RewLevelsScreen.open(context), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Full ladder')),
        ),
        Text('Verified km, rides, and rides you led or swept.', style: AppText.label),
        const SizedBox(height: Space.s8),
        Semantics(
          container: true,
          label: 'Rider levels',
          child: DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(children: [
              for (final r in RoadLevels.rider)
                RcRow(title: r.n == level ? 'L${r.n} · you  ${r.name}' : 'L${r.n}  ${r.name}', sub: r.note),
            ]),
          ),
        ),
        const SizedBox(height: Space.s12),
        Text(rcT('v362.rc.how.clubs'), style: AppText.caption),
        const SizedBox(height: Space.s16),
      ],
    );
  }
}
