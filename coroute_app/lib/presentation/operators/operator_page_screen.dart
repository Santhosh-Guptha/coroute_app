import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/operators_v2_service.dart';
import '../../domain/operators/operator_models.dart';
import 'operator_trip_page.dart';
import 'operator_widgets.dart';

// v3.62 operator trips: the verified business page (canvases Operator_Page_Bold / _Bold_Dark / _Calm). Square logo
// badge, follow, kudos and fixed tags; facts from CoRoute ride data (how trips are run), never SOS or incident counts;
// upcoming trips with the lead's short name (or the role, when the staff member hides their name).

class OperatorPageScreen extends StatefulWidget {
  const OperatorPageScreen({super.key, required this.operatorId});
  final String operatorId;

  static Future<void> open(BuildContext context, String operatorId) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OperatorPageScreen(operatorId: operatorId),
        settings: RouteSettings(name: '/operator/$operatorId'),
      ));

  @override
  State<OperatorPageScreen> createState() => _OperatorPageScreenState();
}

class _OperatorPageScreenState extends State<OperatorPageScreen> {
  OperatorPageData? _data;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  OperatorsV2Service get _svc => OperatorsV2Service.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final d = await _svc.businessPage(widget.operatorId);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = d == null ? 'This page could not be shown.' : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 404 ? 'This business is not on CoRoute, or it is not verified yet.' : 'Could not load the page. Try again.';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not reach CoRoute. Try again.';
        _loading = false;
      });
    }
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _follow(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await _svc.follow(widget.operatorId, on);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return _say(r.error!);
    _say(on ? 'Following. You can ask for seats 48 h before everyone.' : 'Not following any more.');
    await _load();
  }

  Future<void> _report() async {
    final r = await OperatorReportSheet.show(context, what: 'this business');
    if (r == null || !mounted) return;
    final res = await _svc.reportOperator(widget.operatorId, r.$1, note: r.$2);
    if (mounted) _say(res.ok ? 'Thanks. The CoRoute team will look at it.' : res.error!);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(title: Text(d?.operator.name ?? 'Business'), backgroundColor: AppTheme.bg, elevation: 0),
      body: _loading && d == null
          ? const Center(child: CircularProgressIndicator())
          : d == null
              ? EmptyState(icon: Icons.storefront_outlined, title: _error ?? 'This page could not be shown.', primaryLabel: 'Try again', onPrimary: _load)
              : OperatorLayout(builder: (ctx, bold) => _page(d, bold)),
    );
  }

  Widget _page(OperatorPageData d, bool bold) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(key: const Key('op_page_list'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          _head(d, bold),
          if (d.verification == 'IN_PROGRESS')
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Verification in progress. Your trips stay private until CoRoute checks your business.', style: AppText.body.copyWith(color: AppTheme.warnText))),
          if (d.paused) Padding(padding: const EdgeInsets.only(top: 8), child: Text('New trips are paused while CoRoute reviews reports. Live rides keep running.', style: AppText.body.copyWith(color: AppTheme.warnText))),
          ...operatorSection(bold, Icons.insights_rounded, 'How trips are run', [_facts(d)], key: const Key('op_facts')),
          if (d.tags.isNotEmpty) ...operatorSection(bold, Icons.thumb_up_alt_outlined, 'What riders say', [_tags(d)]),
          ...operatorSection(bold, Icons.event_rounded, 'Upcoming trips', [_upcoming(d)]),
          if (d.leads.isNotEmpty) ...operatorSection(bold, Icons.flag_rounded, 'Trip leads and crew', [for (final l in d.leads) OperatorLine(icon: Icons.person_outline_rounded, text: l.$1, sub: l.$2)]),
          if (d.about.isNotEmpty) ...operatorSection(bold, Icons.info_outline_rounded, 'About', [Text(d.about, style: AppText.body)]),
          const OperatorArrangementsLine(),
          const SizedBox(height: 8),
          if (!d.own) OperatorTextAction(key: const Key('op_page_report'), icon: Icons.flag_outlined, label: 'Report this business', onPressed: _report),
        ]),
      );

  Widget _head(OperatorPageData d, bool bold) {
    final head = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      OperatorBadge(op: d.operator, size: bold ? 64 : 52),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: Text(d.operator.name, style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
          Text([d.operator.typeLabel, if (d.operator.city.isNotEmpty) d.operator.city, if (d.operator.verified) 'Verified by CoRoute'].join(' · '), style: AppText.label.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 6),
          Text('${d.tripsRun} trips · ${d.ridersHosted} riders · ${d.kudos} kudos · ${d.followers} followers', key: const Key('op_page_counts'), style: AppText.body),
        ]),
      ),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (bold) DsCard(child: head) else head,
      const SizedBox(height: 10),
      if (!d.own)
        DsButton(
          key: const Key('op_follow'),
          label: d.following ? 'Following' : 'Follow',
          tone: d.following ? DsButtonTone.outline : DsButtonTone.brand,
          icon: d.following ? Icons.check_rounded : Icons.add_rounded,
          height: 48,
          loading: _busy,
          onPressed: _busy ? null : () => _follow(!d.following),
        ),
    ]);
  }

  Widget _facts(OperatorPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final f in d.process)
          OperatorLine(icon: f.of > 0 && f.have == f.of ? Icons.check_circle_rounded : Icons.radio_button_unchecked, text: f.label, sub: '${f.of == 0 ? 'No trips yet' : '${f.have} of ${f.of}'} · ${f.source}', color: f.of > 0 && f.have == f.of ? AppTheme.success : AppTheme.text2),
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(OperatorWords.noSosCounts, style: AppText.caption.copyWith(color: AppTheme.text2))),
      ]);

  Widget _tags(OperatorPageData d) => Wrap(spacing: 8, runSpacing: 8, children: [for (final t in d.tags) DsChip('${t.$1} · ${t.$2}')]);

  Widget _upcoming(OperatorPageData d) {
    if (d.upcoming.isEmpty) return Text('No upcoming trips right now.', style: AppText.body.copyWith(color: AppTheme.text2));
    return Column(children: [
      for (final c in d.upcoming)
        ListTile(
          key: Key('op_upcoming_${c.tripId}'),
          minTileHeight: 64,
          contentPadding: EdgeInsets.zero,
          title: Text(c.title, style: AppText.title),
          subtitle: Text(
            [
              OperatorWords.day(c.startsAt),
              '${c.days} ${c.days == 1 ? 'day' : 'days'}',
              '${c.seatsLeft} of ${c.seats} seats left',
              if (c.lead != null) 'Lead: ${c.lead!.name}',
            ].join(' · '),
            style: AppText.label.copyWith(color: AppTheme.text2),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => OperatorTripPage.open(context, c.tripId, rideId: c.rideId.isEmpty ? null : c.rideId),
        ),
    ]);
  }
}
