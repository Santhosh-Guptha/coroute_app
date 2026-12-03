import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/rp_ledger.dart';
import 'road_cred_widgets.dart';

/// v3.62 the logbook (board Rew_History): every Road point, ride by ride, newest first; takebacks show their reason
/// ("Duplicate check-in · Fair play"). Pages with `before` (the gateway's cursor) as the rider scrolls.
class RewHistoryScreen extends StatefulWidget {
  const RewHistoryScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewHistoryScreen()));

  @override
  State<RewHistoryScreen> createState() => _RewHistoryScreenState();
}

class _RewHistoryScreenState extends State<RewHistoryScreen> {
  final List<RpRideGroup> _groups = [];
  String? _next;
  bool _loading = true;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService>();
    setState(() => _loading = true);
    if (rc.summary == null) await rc.refresh();
    final page = await rc.history();
    if (!mounted) return;
    setState(() {
      _groups
        ..clear()
        ..addAll(page.groups);
      _next = page.nextBefore;
      _loading = false;
    });
  }

  Future<void> _loadMore() async {
    final n = _next;
    if (n == null || _more) return;
    setState(() => _more = true);
    final page = await context.read<RoadCredService>().history(before: n);
    if (!mounted) return;
    setState(() {
      _groups.addAll(page.groups);
      _next = page.nextBefore;
      _more = false;
    });
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static String _date(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RoadCredService>().summary;
    final twoWeeks = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    final recent = _groups.expand((g) => g.entries).where((e) => e.at >= twoWeeks).fold<int>(0, (a, e) => a + e.delta);
    return RcPage(
      title: rcT('v362.rc.history.screen'),
      onRefresh: _load,
      children: [
        RcVoice(title: rcT('v362.rc.history.title'), sub: rcT('v362.rc.history.sub')),
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('rew_history_totals'),
          child: Row(children: [
            Expanded(child: DsStatCell(label: 'Last 2 weeks', value: fmtRp(recent))),
            Expanded(child: DsStatCell(label: 'Total', value: s == null ? '–' : '${fmtThousands(s.roadPoints)} RP')),
          ]),
        ),
        const SizedBox(height: Space.s16),
        if (_loading)
          const RcLoading()
        else if (_groups.isEmpty)
          RcEmpty(icon: Icons.menu_book_outlined, title: rcT('v362.rc.history.empty.title'), message: rcT('v362.rc.history.empty.sub'))
        else ...[
          for (final g in _groups) ...[
            _GroupCard(group: g, date: _date(g.latestAt)),
            const SizedBox(height: Space.s12),
          ],
          if (_next != null)
            Center(
              child: TextButton(
                key: const Key('rew_history_more'),
                onPressed: _more ? null : _loadMore,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(_more ? 'Loading…' : 'Show older'),
              ),
            ),
        ],
        const SizedBox(height: Space.s8),
        DsCard(
          tinted: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Fair play', style: AppText.title),
            const SizedBox(height: 4),
            Text(rcT('v362.rc.history.fairPlay'), style: AppText.label),
          ]),
        ),
        const RcFairPlay(speed: false),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.date});
  final RpRideGroup group;
  final String date;
  @override
  Widget build(BuildContext context) {
    final g = group;
    final single = g.rideId == null && g.entries.length == 1;
    final title = g.title.isNotEmpty ? g.title : (single ? g.entries.first.label : 'Ride');
    final sub = [if (g.subtitle.isNotEmpty) g.subtitle, if (date.isNotEmpty) date].join(' · ');
    return Semantics(
      container: true,
      label: '$title, $sub, ${fmtRp(g.total)} Road points',
      child: DsCard(
        key: Key('rew_history_group_${g.rideId ?? g.entries.first.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
                if (sub.isNotEmpty) Text(sub, style: AppText.label),
              ]),
            ),
            Text(fmtRp(g.total), style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: g.total < 0 ? AppTheme.warnText : AppTheme.accentText)),
          ]),
          if (!single) ...[
            const SizedBox(height: 4),
            for (final e in g.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text(e.label, key: e.kind == RpReason.takeback ? const Key('rew_history_takeback') : null, style: AppText.label.copyWith(color: AppTheme.text))),
                  const SizedBox(width: 8),
                  Text(e.amount, style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: e.delta < 0 ? AppTheme.warnText : AppTheme.text)),
                ]),
              ),
          ],
        ]),
      ),
    );
  }
}
