import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/operators_v2_service.dart';
import '../../domain/operators/operator_models.dart';
import 'operator_lead_screen.dart';
import 'operator_widgets.dart';

// v3.62 Operator mode (canvas Operator_Mode_App): day-to-day operations for operator staff. Trips, dates and the team
// are set up on the web console; here: Today, seat requests, live alerts and My trips (the trip lead view).
// Live alerts never show a speed. An SOS: the rider's own contacts and 112 are alerted first by the ride itself; this
// screen only tells staff in addition.

class OperatorModeScreen extends StatefulWidget {
  const OperatorModeScreen({super.key, this.operatorId});
  final String? operatorId;

  static Future<void> open(BuildContext context, {String? operatorId}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OperatorModeScreen(operatorId: operatorId), settings: const RouteSettings(name: '/operator-mode')));

  @override
  State<OperatorModeScreen> createState() => _OperatorModeScreenState();
}

class _OperatorModeScreenState extends State<OperatorModeScreen> {
  List<OperatorStaffSeat> _seats = const [];
  OperatorStaffSeat? _seat;
  OperatorToday? _today;
  List<OperatorRequestGroup> _requests = const [];
  List<OperatorOpsRide> _ops = const [];
  List<OperatorLeadTrip> _mine = const [];
  bool _loading = true;
  String? _error;
  bool _busy = false;
  Timer? _timer;

  OperatorsV2Service get _svc => OperatorsV2Service.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadSeats();
      _timer = Timer.periodic(const Duration(seconds: 20), (_) => _loadOps());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadSeats() async {
    final seats = await _svc.loadSeats();
    if (!mounted) return;
    setState(() {
      _seats = seats;
      _seat = seats.where((s) => s.operatorId == widget.operatorId).firstOrNull ?? seats.firstOrNull;
      if (_seat == null) _loading = false;
    });
    if (_seat != null) await _load();
  }

  Future<void> _load() async {
    final s = _seat;
    if (s == null || !mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>([
        _svc.today(s.operatorId),
        _svc.requests(s.operatorId),
        _svc.ops(s.operatorId),
        _svc.leadTrips(s.operatorId),
      ]);
      if (!mounted) return;
      setState(() {
        _today = results[0] as OperatorToday;
        _requests = results[1] as List<OperatorRequestGroup>;
        _ops = results[2] as List<OperatorOpsRide>;
        _mine = results[3] as List<OperatorLeadTrip>;
        _error = null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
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

  Future<void> _loadOps() async {
    final s = _seat;
    if (s == null) return;
    try {
      final ops = await _svc.ops(s.operatorId);
      if (mounted) setState(() => _ops = ops);
    } catch (_) {/* keep the last board */}
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _decide(OperatorRequestGroup g, OperatorAsk a, bool confirm) async {
    if (_busy || _seat == null) return;
    setState(() => _busy = true);
    final r = await _svc.decide(_seat!.operatorId, g.rideId, a.userId, confirm: confirm);
    if (!mounted) return;
    setState(() => _busy = false);
    _say(r.ok ? (confirm ? 'Seat confirmed for ${a.name}.' : 'Sent "Not this time".') : r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _seat;
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(
          backgroundColor: AppTheme.bg,
          elevation: 0,
          title: Text(s == null ? 'Operator mode' : s.name),
          bottom: s == null
              ? null
              : TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                  const Tab(key: Key('opm_tab_today'), text: 'Today'),
                  Tab(key: const Key('opm_tab_requests'), text: 'Requests${(_today?.asking ?? 0) > 0 ? ' (${_today!.asking})' : ''}'),
                  Tab(key: const Key('opm_tab_live'), text: _ops.any((x) => x.sos) ? 'Live · SOS' : 'Live'),
                  const Tab(key: Key('opm_tab_mine'), text: 'My trips'),
                ]),
        ),
        body: _loading && _today == null
            ? const Center(child: CircularProgressIndicator())
            : s == null
                ? const EmptyState(icon: Icons.badge_outlined, title: 'No operator team', message: 'Operator mode is for staff of a tour operator, rental tours or riding school on CoRoute.')
                : _error != null && _today == null
                    ? EmptyState(icon: Icons.cloud_off_rounded, title: _error!, primaryLabel: 'Try again', onPrimary: _load)
                    : OperatorLayout(
                        builder: (ctx, bold) => TabBarView(children: [_todayTab(bold), _requestsTab(bold), _liveTab(bold), _mineTab(bold)]),
                      ),
      ),
    );
  }

  Widget _list(Key key, List<Widget> children) => RefreshIndicator(onRefresh: _load, child: ListView(key: key, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: children));

  Widget _todayTab(bool bold) {
    final t = _today;
    final s = _seat!;
    return _list(const Key('opm_today'), [
      if (_seats.length > 1)
        DropdownButtonFormField<String>(
          initialValue: s.operatorId,
          decoration: const InputDecoration(labelText: 'Team'),
          items: [for (final x in _seats) DropdownMenuItem(value: x.operatorId, child: Text('${x.name} · ${x.roleLabel}'))],
          onChanged: (v) {
            setState(() => _seat = _seats.firstWhere((x) => x.operatorId == v));
            _load();
          },
        ),
      Text('You are ${s.roleLabel.isEmpty ? 'staff' : s.roleLabel} · trips and dates are set up on the web console.', style: AppText.label.copyWith(color: AppTheme.text2)),
      if (_ops.any((x) => x.sos))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: DsCard(
            key: const Key('opm_sos_banner'),
            child: OperatorLine(icon: Icons.sos_rounded, color: AppTheme.sos, text: 'SOS open on ${_ops.firstWhere((x) => x.sos).title}', sub: "The rider's own contacts and 112 were alerted first. Open Live."),
          ),
        ),
      ...operatorSection(bold, Icons.today_rounded, 'Today', [
        if (t == null || t.today.isEmpty) Text('No departures today.', style: AppText.body.copyWith(color: AppTheme.text2)),
        if (t != null)
          for (final x in t.today) OperatorLine(icon: Icons.two_wheeler_rounded, text: '${OperatorWords.time(x.$3)} · ${x.$2}', sub: x.$4.isEmpty ? 'Needs a lead' : 'Lead: ${x.$4}'),
      ]),
      ...operatorSection(bold, Icons.inbox_rounded, 'Waiting for you', [
        OperatorLine(icon: Icons.event_seat_outlined, text: '${t?.asking ?? 0} seat requests', sub: (t?.moves ?? 0) > 0 ? '${t!.moves} moves asked' : null),
        OperatorLine(icon: Icons.podcasts_rounded, text: '${t?.liveCount ?? 0} live trips'),
        if (t != null)
          for (final a in t.attention.take(5)) OperatorLine(icon: a.$1 == 'SOS' ? Icons.sos_rounded : Icons.error_outline_rounded, color: a.$1 == 'SOS' ? AppTheme.sos : AppTheme.warnText, text: a.$2),
      ]),
    ]);
  }

  Widget _requestsTab(bool bold) => _list(const Key('opm_requests'), [
        if (_requests.isEmpty) Padding(padding: const EdgeInsets.only(top: 24), child: Text('No requests waiting.', style: AppText.body.copyWith(color: AppTheme.text2))),
        for (final g in _requests)
          ...operatorSection(bold, Icons.event_seat_rounded, '${OperatorWords.day(g.startsAt)} · ${g.title}', [
            Text('${g.seatsLeft} of ${g.seats} seats left${g.waiting > 0 ? ' · ${g.waiting} waiting' : ''}', style: AppText.label.copyWith(color: AppTheme.text2)),
            if (g.asking.length > g.seatsLeft) Text('${g.asking.length} asking for ${g.seatsLeft} seats. CoRoute never lets a date go past its seats.', style: AppText.label.copyWith(color: AppTheme.warnText)),
            for (final a in g.asking)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(a.name, style: AppText.title),
                  Text(
                    [
                      if (a.levelName.isNotEmpty) a.levelName,
                      '${a.km} km',
                      a.bike == 'operator' ? "asks for one of your bikes" : (a.bikeName.isEmpty ? 'own bike' : a.bikeName),
                      if (a.pillion != null) 'pillion ${a.pillion}',
                      if (a.pillionPending) "waiting for the pillion's yes",
                      if (a.noShows > 0) '${a.noShows} no-show (private)',
                    ].join(' · '),
                    style: AppText.label.copyWith(color: AppTheme.text2),
                  ),
                  if (a.note.isNotEmpty) Text('"${a.note}"', style: AppText.body),
                  if (g.canConfirm)
                    // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
                    FitRow(gap: 8, runGap: 8, children: [
                      DsButton(key: Key('opm_confirm_${a.userId}'), label: 'Confirm', height: 48, onPressed: _busy || g.seatsLeft <= 0 || a.pillionPending ? null : () => _decide(g, a, true)),
                      DsButton(key: Key('opm_decline_${a.userId}'), label: 'Not this time', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _decide(g, a, false)),
                    ])
                  else
                    Text('The owner or a manager confirms this date.', style: AppText.caption.copyWith(color: AppTheme.text2)),
                ]),
              ),
          ]),
      ]);

  Widget _liveTab(bool bold) => _list(const Key('opm_live'), [
        Text('Groups, roles, check-ins and alerts. The rider\'s own contacts and 112 are always alerted first.', style: AppText.label.copyWith(color: AppTheme.text2)),
        if (_ops.isEmpty) Padding(padding: const EdgeInsets.only(top: 24), child: Text('No live trips right now.', style: AppText.body.copyWith(color: AppTheme.text2))),
        for (final r in _ops)
          ...operatorSection(bold, r.sos ? Icons.sos_rounded : Icons.podcasts_rounded, r.title, [
            OperatorLine(icon: Icons.flag_rounded, text: 'Lead: ${r.lead?.name ?? 'none'} · Backup: ${r.backupLead?.name ?? 'none'}', sub: '${r.riders} riders · ${r.checkedIn} checked in${r.briefingDone ? ' · briefing done' : ''}'),
            if (r.alerts.isEmpty) const OperatorLine(icon: Icons.check_circle_outline_rounded, text: 'All fine'),
            for (final a in r.alerts)
              OperatorLine(
                key: Key('opm_alert_${a.alertId}'),
                icon: a.sos ? Icons.sos_rounded : Icons.warning_amber_rounded,
                color: a.sos ? AppTheme.sos : AppTheme.warnText,
                text: '${a.sos ? 'SOS' : a.alertType} · ${a.rider}',
                sub: a.startedAt == null ? null : 'since ${OperatorWords.time(a.startedAt!)}',
              ),
            for (final a in r.alerts.where((a) => a.sos && r.contactsAvailable))
              OperatorTextAction(
                key: Key('opm_sos_view_${a.alertId}'),
                icon: Icons.contact_phone_outlined,
                color: AppTheme.sos,
                label: 'Emergency contact (open SOS, logged)',
                onPressed: () => OperatorSosSheet.show(context, _seat!.operatorId, r.rideId, a.alertId),
              ),
          ]),
      ]);

  Widget _mineTab(bool bold) => _list(const Key('opm_mine'), [
        if (_mine.isEmpty) Padding(padding: const EdgeInsets.only(top: 24), child: Text('You are not on the crew of a trip in the next 60 days.', style: AppText.body.copyWith(color: AppTheme.text2))),
        for (final t in _mine)
          DsCard(
            key: Key('opm_trip_${t.rideId}'),
            child: InkWell(
              onTap: () async {
                await OperatorLeadScreen.open(context, _seat!.operatorId, t);
                if (mounted) await _load();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, style: AppText.title),
                      Text('${t.live ? 'LIVE now' : OperatorWords.when(t.startsAt)} · ${t.roleLabel} · ${t.riders} riders${t.pillions > 0 ? ' + ${t.pillions} pillions' : ''}', style: AppText.label.copyWith(color: AppTheme.text2)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ]),
              ),
            ),
          ),
      ]);
}
