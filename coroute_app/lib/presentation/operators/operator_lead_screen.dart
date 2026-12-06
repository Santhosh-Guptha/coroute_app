import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/operators_v2_service.dart';
import '../../domain/operators/operator_models.dart';
import 'operator_widgets.dart';

// v3.62 trip lead view (canvas Operator_Mode_App "Trip lead"): roster and check-in, the Medical ID count with a
// reminder (what is in it only during an open SOS), briefing, staff kit list (never shown to riders), start, hand-over
// to the backup lead, the end-of-trip report, and the open-SOS emergency view for the lead and backup (logged).
// SOS and crash detection are never paused by anything here.

class OperatorLeadScreen extends StatefulWidget {
  const OperatorLeadScreen({super.key, required this.operatorId, required this.trip});
  final String operatorId;
  final OperatorLeadTrip trip;

  static Future<void> open(BuildContext context, String operatorId, OperatorLeadTrip trip) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OperatorLeadScreen(operatorId: operatorId, trip: trip),
        settings: RouteSettings(name: '/operator-lead/${trip.rideId}'),
      ));

  @override
  State<OperatorLeadScreen> createState() => _OperatorLeadScreenState();
}

class _OperatorLeadScreenState extends State<OperatorLeadScreen> {
  late OperatorLeadTrip _trip = widget.trip;
  OperatorRoster? _roster;
  List<OperatorKitItem> _kit = const [];
  List<OperatorOpsAlert> _sos = const [];
  bool _contacts = false;
  bool _loading = true;
  bool _busy = false;
  final _notes = TextEditingController();

  OperatorsV2Service get _svc => OperatorsV2Service.of(context.read<ApiClient>());
  String get _op => widget.operatorId;
  String get _ride => widget.trip.rideId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final trips = await _svc.leadTrips(_op);
      final roster = await _svc.roster(_op, _ride).catchError((Object _) => const OperatorRoster());
      final kit = await _svc.kit(_op, _ride).catchError((Object _) => const <OperatorKitItem>[]);
      final ops = _trip.live ? await _svc.ops(_op).catchError((Object _) => const <OperatorOpsRide>[]) : const <OperatorOpsRide>[];
      final mine = ops.where((r) => r.rideId == _ride).firstOrNull;
      if (!mounted) return;
      setState(() {
        _trip = trips.where((t) => t.rideId == _ride).firstOrNull ?? _trip;
        _roster = roster;
        _kit = kit;
        _sos = mine == null ? const [] : mine.alerts.where((a) => a.sos).toList();
        _contacts = mine?.contactsAvailable ?? false;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _run(Future<OperatorResult> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await call();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return _say(r.error!);
    if (done != null) _say(done);
    await _load();
  }

  Future<void> _handover() async {
    final reason = await showAppSheet<String>(
      context,
      title: 'Hand over to ${_trip.backupLead?.name ?? 'the backup lead'}',
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('They get the Lead role in the live ride at once; riders and the operator are told. SOS and crash detection keep running.', style: AppText.body.copyWith(color: AppTheme.text2)),
        ),
        for (final e in OperatorWords.handoverReasons.entries)
          ListTile(key: Key('opl_handover_${e.key}'), minTileHeight: 52, title: Text(e.value), onTap: () => Navigator.of(ctx).pop(e.key)),
      ]),
    );
    if (reason == null || !mounted) return;
    await _run(() => _svc.handover(_op, _ride, reason: reason), done: 'Handed over.');
  }

  @override
  Widget build(BuildContext context) {
    final t = _trip;
    final leads = t.leads;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(backgroundColor: AppTheme.bg, elevation: 0, title: Text(t.title)),
      body: _loading && _roster == null
          ? const Center(child: CircularProgressIndicator())
          : OperatorLayout(
              builder: (ctx, bold) => RefreshIndicator(
                onRefresh: _load,
                child: ListView(key: const Key('opl_list'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                  Text('${t.live ? 'LIVE now' : OperatorWords.when(t.startsAt)} · you are ${t.roleLabel}', style: AppText.label.copyWith(color: AppTheme.text2)),
                  if (_sos.isNotEmpty) _sosCard(),
                  ...operatorSection(bold, Icons.how_to_reg_rounded, 'Check-in', [_checkin()]),
                  ...operatorSection(bold, Icons.medical_information_outlined, 'Medical ID', [_medical(leads)], key: const Key('opl_medical')),
                  if (leads) ...operatorSection(bold, Icons.campaign_outlined, 'Briefing', [_briefing()]),
                  ...operatorSection(bold, Icons.medical_services_outlined, 'Staff kit', [_kitList()]),
                  if (leads) ...operatorSection(bold, Icons.flag_rounded, 'Lead', [_leadActions()]),
                  if (leads && t.live) ...operatorSection(bold, Icons.description_outlined, 'End-of-trip report', [_report()]),
                ]),
              ),
            ),
    );
  }

  Widget _sosCard() => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: DsCard(
          key: const Key('opl_sos'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final a in _sos) OperatorLine(icon: Icons.sos_rounded, color: AppTheme.sos, text: 'SOS · ${a.rider}', sub: "Their own contacts and 112 were alerted first. You and the operator are told too."),
            if (_contacts && _trip.leads)
              for (final a in _sos)
                OperatorTextAction(
                  key: Key('opl_sos_view_${a.alertId}'),
                  icon: Icons.contact_phone_outlined,
                  color: AppTheme.sos,
                  label: 'Emergency contact and Medical ID (logged)',
                  onPressed: () => OperatorSosSheet.show(context, _op, _ride, a.alertId),
                ),
          ]),
        ),
      );

  Widget _checkin() {
    final r = _roster;
    if (r == null || r.riders.isEmpty) return Text('Nobody on this trip yet.', style: AppText.body.copyWith(color: AppTheme.text2));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${r.here} here · ${r.notYet} not yet${r.pillions > 0 ? ' · ${r.pillions} pillions' : ''}', key: const Key('opl_checkin_counts'), style: AppText.title),
      for (final x in r.riders)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(
              child: Text(
                '${x.name}${x.role.isEmpty ? '' : ' (${x.role == 'LEAD' ? 'lead' : x.role == 'SWEEPER' ? 'sweeper' : 'backup'})'}${x.pillion == null ? '' : ' + ${x.pillion}'}',
                style: AppText.body,
              ),
            ),
            if (x.checkin == 'noshow') Text('No-show', style: AppText.label.copyWith(color: AppTheme.warnText)),
            Checkbox(
              key: Key('opl_here_${x.userId}'),
              value: x.checkin == 'here',
              materialTapTargetSize: MaterialTapTargetSize.padded,
              semanticLabel: '${x.name} is here',
              onChanged: _busy ? null : (v) => _run(() => _svc.checkin(_op, _ride, x.userId, v == true ? 'here' : 'clear')),
            ),
          ]),
        ),
    ]);
  }

  Widget _medical(bool leads) {
    final r = _roster;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${r?.medicalHave ?? 0} of ${r?.medicalOf ?? 0} riders have a Medical ID', key: const Key('opl_medical_count'), style: AppText.title),
      Text(r?.medicalLine.isNotEmpty == true ? r!.medicalLine : 'Optional. You see the count; what is in it only during an open SOS (logged).', style: AppText.caption.copyWith(color: AppTheme.text2)),
      if (leads && (r?.medicalHave ?? 0) < (r?.medicalOf ?? 0))
        OperatorTextAction(key: const Key('opl_medical_remind'), icon: Icons.notifications_active_outlined, label: 'Remind the others (optional)', onPressed: _busy ? null : () => _run(() => _svc.medicalReminder(_op, _ride), done: 'Reminder sent.')),
    ]);
  }

  Widget _briefing() => DsSwitchRow(
        key: const Key('opl_briefing'),
        label: _trip.briefingTime.isEmpty ? 'Briefing done' : 'Briefing done (planned ${_trip.briefingTime})',
        value: _trip.briefingDone,
        onChanged: (v) => _run(() => _svc.briefing(_op, _ride, v)),
      );

  Widget _kitList() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_kit.isEmpty) Text('No kit list for this trip.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final k in _kit)
          CheckboxListTile(
            key: Key('opl_kit_${k.id}'),
            contentPadding: EdgeInsets.zero,
            value: k.done,
            title: Text(k.label, style: AppText.body),
            onChanged: _busy ? null : (v) => _run(() => _svc.tickKit(_op, _ride, k.id, v == true)),
          ),
        Text('Staff only. Riders never see this list.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]);

  Widget _leadActions() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_trip.live)
          DsButton(
            key: const Key('opl_start'),
            label: 'Start the ride',
            icon: Icons.play_arrow_rounded,
            loading: _busy,
            onPressed: _busy ? null : () => _run(() => _svc.start(_op, _ride), done: 'The ride is live. Riders are told.'),
          ),
        if (_trip.live && _trip.backupLead != null)
          DsButton(key: const Key('opl_handover'), label: 'Hand over to ${_trip.backupLead!.name}', tone: DsButtonTone.outline, icon: Icons.swap_horiz_rounded, onPressed: _busy ? null : _handover),
        const SizedBox(height: 4),
        Text('Backup lead: ${_trip.backupLead?.name ?? 'none'} · Sweeper: ${_trip.sweeper?.name ?? 'none'}', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]);

  Widget _report() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_trip.reportSent) Text('Report sent to the operator.', style: AppText.body.copyWith(color: AppTheme.success)),
        TextField(key: const Key('opl_report_notes'), controller: _notes, maxLines: 4, maxLength: 1000, decoration: const InputDecoration(labelText: 'Notes for the operator (private)')),
        DsButton(
          key: const Key('opl_report_send'),
          label: 'Send the report',
          height: 48,
          onPressed: _busy ? null : () => _run(() => _svc.sendReport(_op, _ride, _notes.text), done: 'Report sent. Riders get the feedback card tomorrow morning.'),
        ),
      ]);
}

/// The open-SOS view: the rider's emergency contact and Medical ID. Asked for on each open (the gateway refuses once
/// the SOS is closed, and logs every view). Kept only in this sheet's memory: never cached, logged or stored.
class OperatorSosSheet extends StatefulWidget {
  const OperatorSosSheet({super.key, required this.operatorId, required this.rideId, required this.alertId});
  final String operatorId;
  final String rideId;
  final String alertId;

  static Future<void> show(BuildContext context, String operatorId, String rideId, String alertId) =>
      showAppSheet<void>(context, isScrollControlled: true, title: 'Emergency contact', builder: (_) => OperatorSosSheet(operatorId: operatorId, rideId: rideId, alertId: alertId));

  @override
  State<OperatorSosSheet> createState() => _OperatorSosSheetState();
}

class _OperatorSosSheetState extends State<OperatorSosSheet> {
  OperatorSosView? _v;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final v = await OperatorsV2Service.of(context.read<ApiClient>()).sosView(widget.operatorId, widget.rideId, widget.alertId);
        if (mounted) setState(() => _v = v);
      } on ApiException catch (e) {
        if (mounted) setState(() => _error = e.message);
      } catch (_) {
        if (mounted) setState(() => _error = 'Could not reach CoRoute. Try again.');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    if (_error != null) return Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text(_error!, key: const Key('ops_sos_error'), style: AppText.body));
    if (v == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
      Text(v.rider, style: AppText.title),
      if (v.contactPhone.isNotEmpty)
        OperatorLine(key: const Key('ops_sos_contact'), icon: Icons.contact_phone_outlined, color: AppTheme.sos, text: '${v.contactName.isEmpty ? 'Emergency contact' : v.contactName}: ${v.contactPhone}')
      else
        const OperatorLine(icon: Icons.contact_phone_outlined, text: 'No emergency contact saved.'),
      if (v.riderPhone.isNotEmpty) OperatorLine(icon: Icons.phone_outlined, text: 'Rider: ${v.riderPhone}'),
      for (final m in v.medical) OperatorLine(icon: Icons.medical_information_outlined, text: '${m.$1}: ${m.$2}'),
      const SizedBox(height: 8),
      Text(v.notice, style: AppText.caption.copyWith(color: AppTheme.text2)),
    ]);
  }
}
