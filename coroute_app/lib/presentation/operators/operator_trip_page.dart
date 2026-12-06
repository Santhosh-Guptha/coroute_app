import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/operators_v2_service.dart';
import '../../data/services/trip_planner_service.dart';
import '../../domain/operators/operator_models.dart';
import '../../domain/trip_planner/trip_planner_models.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show HtEmergencyButton;
import '../trip_planner/planner/itinerary_view.dart';
import 'operator_page_screen.dart';
import 'operator_widgets.dart';

// v3.62 operator trips: the trip page (canvases Operator_Trip_Bold / _Calm / _States, Operator_Scenarios).
// States come from the gateway's `me` (OperatorTripRules). The exact meet point shows only once the operator confirmed
// the seat. Nothing is collected in CoRoute: the arrangements line is plain text, road costs are the operator's estimate
// for what it does not arrange. Crew are short names (or the role, when a staff member hides their name).

class OperatorTripPage extends StatefulWidget {
  const OperatorTripPage({super.key, required this.tripId, this.rideId, this.clock});
  final String tripId;
  final String? rideId;
  final DateTime Function()? clock;

  static Route<void> route(String tripId, {String? rideId}) => MaterialPageRoute<void>(
        builder: (_) => OperatorTripPage(tripId: tripId, rideId: rideId),
        settings: RouteSettings(name: '/operator-trip/$tripId'),
      );

  static Future<void> open(BuildContext context, String tripId, {String? rideId}) => Navigator.of(context).push(route(tripId, rideId: rideId));

  @override
  State<OperatorTripPage> createState() => _OperatorTripPageState();
}

class _OperatorTripPageState extends State<OperatorTripPage> {
  OperatorTripPageData? _data;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  String? _rideId;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();
  OperatorsV2Service get _svc => OperatorsV2Service.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    _rideId = widget.rideId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final d = await _svc.tripPage(widget.tripId, rideId: _rideId);
      if (!mounted) return;
      setState(() {
        _data = d;
        _rideId = d?.selected ?? _rideId;
        _error = d == null ? 'This trip could not be shown.' : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 404 ? 'This trip is not open to you, or it was removed.' : 'Could not load the trip. Try again.';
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

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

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

  Future<void> _onAction(String key) async {
    final d = _data;
    final dep = d?.selectedDeparture;
    if (d == null || dep == null) return;
    switch (key) {
      case 'op_ask':
        final res = await OperatorAskSheet.show(context, d, dep);
        if (res == null || !mounted) return;
        await _run(
          () => _svc.ask(d.tripId, dep.rideId,
              gear: res.gear, papers: res.papers, operatorBike: res.operatorBike, bikeName: res.bikeName, pillionUserId: res.pillionUserId, pillionArea: res.pillionArea, pillionSpot: res.pillionSpot, note: res.note),
          done: res.pillionUserId.isEmpty ? 'Seat requested. ${d.operator.name} will confirm or reply.' : 'Seat requested. ${res.pillionName} says yes first, then ${d.operator.name} can confirm.',
        );
      case 'op_pillion_yes':
        await _run(() => _svc.answerPillion(d.tripId, dep.rideId, true), done: 'You said yes. ${d.operator.name} can now confirm the seat.');
      case 'op_pillion_no':
        final yes = d.me.pillionInvite?.yes ?? false;
        final ok = await confirmAction(
          context,
          title: yes ? 'Not riding pillion after all?' : 'Not this time?',
          message: '${d.me.pillionInvite?.name ?? 'Your friend'} is told. Their request stays, for them only.',
          confirmLabel: yes ? 'Not riding' : 'Not this time',
          destructive: yes,
        );
        if (ok && mounted) await _run(() => _svc.answerPillion(d.tripId, dep.rideId, false), done: 'Done. Your friend is told.');
      case 'op_waitlist':
        await _run(() => _svc.waitlist(d.tripId, dep.rideId), done: 'You are on the waitlist.');
      case 'op_take':
        await _run(() => _svc.take(d.tripId, dep.rideId), done: "You're in. See you there.");
      case 'op_interest':
      case 'op_uninterest':
        await _run(() => _svc.interest(d.tripId, key == 'op_interest'), done: key == 'op_interest' ? 'We will tell you when requests open.' : null);
      case 'op_leave':
        final s = OperatorTripRules.stateOf(d, now: _now);
        final w = switch (s) {
          OperatorTripState.requested => ('Cancel your request?', 'The operator will no longer see it.', 'Cancel request'),
          OperatorTripState.waitlist => ('Leave the waitlist?', 'You lose your place on the list.', 'Leave'),
          OperatorTripState.held => ('Let the seat go?', 'It goes to the next rider on the waitlist.', 'Let it go'),
          _ => ('Leave this trip?', 'Your seat goes to the next rider waiting.', 'Leave the trip'),
        };
        final ok = await confirmAction(context, title: w.$1, message: w.$2, confirmLabel: w.$3, destructive: s == OperatorTripState.confirmed);
        if (ok && mounted) await _run(() => _svc.leave(d.tripId, dep.rideId));
      case 'op_move':
      case 'op_move_now':
        final to = await OperatorMoveSheet.show(context, d.otherDates, oneTap: key == 'op_move_now');
        if (to == null || !mounted) return;
        if (key == 'op_move_now') {
          await _run(() => _svc.moveNow(d.tripId, dep.rideId, to.rideId), done: 'Moved to ${OperatorWords.day(to.startsAt)}.');
          if (mounted) setState(() => _rideId = to.rideId);
          await _load();
        } else {
          await _run(() => _svc.askMove(d.tripId, dep.rideId, to.rideId), done: 'Move asked. Your seat stays yours until the operator confirms.');
        }
      case 'op_move_keep':
        await _run(() => _svc.keepDate(d.tripId, dep.rideId), done: 'You keep ${OperatorWords.day(dep.startsAt)}.');
      case 'op_join':
        final code = d.me.joinCode;
        if (code == null) return;
        await Clipboard.setData(ClipboardData(text: code));
        _say('Join code $code copied. Open Join a ride on Home and paste it.');
      case 'op_feedback':
        final f = await OperatorFeedbackSheet.show(context);
        if (f == null || !mounted) return;
        await _run(() => _svc.feedback(d.tripId, dep.rideId, kudos: f.kudos, tags: f.tags, unsafe: f.unsafe, unsafeNote: f.unsafeNote), done: 'Thanks for the feedback.');
    }
  }

  Future<void> _report() async {
    final r = await OperatorReportSheet.show(context);
    if (r == null || !mounted) return;
    await _run(() => _svc.reportTrip(widget.tripId, r.$1, note: r.$2), done: 'Thanks. The CoRoute team will look at it.');
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: _loading && d == null
            ? const Center(child: CircularProgressIndicator())
            : d == null
                ? EmptyState(icon: Icons.two_wheeler_rounded, title: _error ?? 'This trip could not be shown.', primaryLabel: 'Try again', onPrimary: _load, secondaryLabel: 'Back', onSecondary: () => Navigator.of(context).maybePop())
                : OperatorLayout(builder: (ctx, bold) => _page(ctx, d, bold)),
      ),
    );
  }

  Widget _page(BuildContext context, OperatorTripPageData d, bool bold) {
    final state = OperatorTripRules.stateOf(d, now: _now);
    // v3.62 pillion consent: a rider who said yes to ride pillion here does not ask for a seat of their own.
    final asPillion = d.me.pillionInvite?.yes ?? false;
    final actions = [
      for (final a in OperatorTripRules.actions(d, state))
        if (!asPillion || (a.$1 != 'op_ask' && a.$1 != 'op_waitlist')) a,
    ];
    final showEmergency = state == OperatorTripState.live;
    return Column(children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(key: const Key('op_trip_list'), padding: const EdgeInsets.only(bottom: 24), children: [
            _hero(context, d, bold),
            if (showEmergency) const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 0), child: HtEmergencyButton(wide: true)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _stateCard(d, state),
                if (d.me.pillionInvite != null) Padding(padding: const EdgeInsets.only(top: 12), child: _pillionInvite(d, d.me.pillionInvite!)),
                if (d.departures.length > 1) ...operatorSection(bold, Icons.calendar_month_rounded, 'Dates', [_dates(d)]),
                ...operatorSection(bold, Icons.place_rounded, 'Where and when', [_whereWhen(d, state)]),
                ...operatorSection(bold, Icons.event_seat_rounded, 'Seats', [_seats(d)]),
                ...operatorSection(bold, Icons.inventory_2_outlined, 'What is arranged', [_arranged(d)], key: const Key('op_arranged_section')),
                if (d.roadCosts.isNotEmpty) ...operatorSection(bold, Icons.local_gas_station_outlined, 'Your road costs (estimate)', [_roadCosts(d)]),
                ..._plan(d, bold),
                ...operatorSection(bold, Icons.groups_rounded, 'Trip crew', [_crew(d)]),
                ...operatorSection(bold, Icons.health_and_safety_rounded, 'Safety plan', [_safety(d)]),
                ...operatorSection(bold, Icons.verified_rounded, 'Conditions', [_conditions(d)]),
                if (d.faq.isNotEmpty) ...operatorSection(bold, Icons.help_outline_rounded, 'Questions', [_faq(d)]),
                const SizedBox(height: 12),
                OperatorTextAction(key: const Key('op_report'), icon: Icons.flag_outlined, label: 'Report this trip', onPressed: _busy ? null : _report),
              ]),
            ),
          ]),
        ),
      ),
      if (actions.isNotEmpty) _actionBar(actions),
    ]);
  }

  Widget _hero(BuildContext context, OperatorTripPageData d, bool bold) {
    final dep = d.selectedDeparture;
    return Container(
      constraints: BoxConstraints(minHeight: bold ? 230 : 170),
      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppTheme.primary, AppTheme.primary.withValues(alpha: 0.7)])),
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
          style: IconButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: 0.25), minimumSize: const Size(48, 48)),
        ),
        SizedBox(height: bold ? 70 : 30),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(header: true, child: Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(color: Colors.white, fontSize: bold ? 26 : 22, fontWeight: FontWeight.w800))),
            const SizedBox(height: 4),
            Text(
              [
                '${d.days} ${d.days == 1 ? 'day' : 'days'}',
                if (d.destinationName.isNotEmpty) '${d.startArea.isEmpty ? '' : '${d.startArea} to '}${d.destinationName}',
                if (dep != null) OperatorWords.day(dep.startsAt),
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.body.copyWith(color: Colors.white),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _stateCard(OperatorTripPageData d, OperatorTripState s) {
    final w = OperatorTripRules.words(d, s, now: _now);
    final bad = s == OperatorTripState.cancelled || s == OperatorTripState.weatherCancelled || s == OperatorTripState.declined || s == OperatorTripState.paused;
    return DsCard(
      key: Key('op_state_${s.name}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          label: 'By ${d.operator.name}. Open the business page',
          onTap: () => OperatorPageScreen.open(context, d.operator.operatorId),
          child: InkWell(
            onTap: () => OperatorPageScreen.open(context, d.operator.operatorId),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                OperatorBadge(op: d.operator, size: 36),
                const SizedBox(width: 10),
                Expanded(child: Text('${d.operator.name}${d.operator.typeLabel.isEmpty ? '' : ' · ${d.operator.typeLabel}'}', style: AppText.label.copyWith(color: AppTheme.text2))),
                Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(w.$1, key: const Key('op_state_title'), style: AppText.title.copyWith(color: bad ? AppTheme.warnText : AppTheme.text, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(w.$2, style: AppText.body.copyWith(color: AppTheme.text2)),
        if (d.me.meetPoint != null) ...[
          const SizedBox(height: 8),
          OperatorLine(key: const Key('op_meet_point'), icon: Icons.pin_drop_rounded, text: d.me.meetPoint!, sub: 'Exact meet point, for riders with a seat. ${d.meetTime.isEmpty ? '' : 'Meet at ${d.meetTime}.'}'),
        ],
        if (d.me.pillion != null) ...[
          const SizedBox(height: 8),
          OperatorLine(
            key: const Key('op_my_pillion'),
            icon: d.me.pillion!.yes ? Icons.people_rounded : Icons.hourglass_top_rounded,
            text: d.me.pillion!.yes ? '${d.me.pillion!.name} rides pillion with you' : 'Waiting for ${d.me.pillion!.name} to say yes',
            sub: d.me.pillion!.yes ? (d.me.pillion!.spot.isEmpty ? null : 'Pickup: ${d.me.pillion!.spot}. Only the two of you see it.') : 'The operator can confirm your seats once they say yes.',
          ),
        ],
        if (s == OperatorTripState.live && d.me.joinCode != null)
          OperatorLine(icon: Icons.key_rounded, text: 'Join code ${d.me.joinCode}', sub: 'Use it in Join a ride on Home.'),
      ]),
    );
  }

  /// v3.62 pillion consent: a friend named me as their pillion. Say yes / Not this time; after yes the pickup spot.
  Widget _pillionInvite(OperatorTripPageData d, OperatorPillionInvite inv) => DsCard(
        key: const Key('op_pillion_invite'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            header: true,
            child: Text(inv.yes ? 'You ride pillion with ${inv.name}' : '${inv.name} asks you to ride pillion', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 4),
          Text(
            inv.yes
                ? (inv.seat == 'IN' ? 'Your seat is confirmed. You get the trip messages and the exact meet point.' : 'Waiting for ${d.operator.name} to confirm the seats.')
                : 'On their bike, on this date. The operator confirms only after your yes. Until then you get no trip messages.',
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
          if (inv.area.isNotEmpty) OperatorLine(icon: Icons.place_outlined, text: 'Pickup area: ${inv.area}', sub: inv.yes ? null : 'The exact spot shows after your yes.'),
          if (inv.spot != null) OperatorLine(key: const Key('op_pillion_spot'), icon: Icons.pin_drop_rounded, text: inv.spot!, sub: 'Exact pickup spot. Only the two of you see it.'),
          const SizedBox(height: 8),
          if (!inv.yes)
            Wrap(spacing: 8, runSpacing: 8, children: [
              DsButton(key: const Key('op_pillion_yes'), label: 'Say yes', height: 48, onPressed: _busy ? null : () => _onAction('op_pillion_yes')),
              DsButton(key: const Key('op_pillion_no'), label: 'Not this time', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _onAction('op_pillion_no')),
            ])
          else
            OperatorTextAction(key: const Key('op_pillion_withdraw'), icon: Icons.close_rounded, label: 'Not riding pillion after all', onPressed: _busy ? null : () => _onAction('op_pillion_no')),
        ]),
      );

  Widget _dates(OperatorTripPageData d) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final dep in d.departures)
          ChoiceChip(
            key: Key('op_date_${dep.rideId}'),
            selected: dep.rideId == d.selectedDeparture?.rideId,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: Text('${OperatorWords.day(dep.startsAt)}${dep.cancelled ? ' · cancelled' : dep.full ? ' · full' : dep.scheduled ? ' · ${dep.seatsLeft} left' : ''}'),
            onSelected: (_) {
              setState(() => _rideId = dep.rideId);
              _load();
            },
          ),
      ]);

  Widget _whereWhen(OperatorTripPageData d, OperatorTripState s) {
    final dep = d.selectedDeparture;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (dep != null) OperatorLine(icon: Icons.schedule_rounded, text: OperatorWords.when(dep.startsAt), sub: d.briefingTime.isEmpty ? null : 'Briefing at ${d.briefingTime}'),
      OperatorLine(icon: Icons.place_outlined, text: d.meetArea.isEmpty ? 'Meet area shared soon' : d.meetArea, sub: d.me.meetPoint == null ? 'The exact meet point shows once your seat is confirmed.' : null),
      if (d.distanceKm > 0) OperatorLine(icon: Icons.route_rounded, text: 'About ${d.distanceKm} km in all'),
      if (d.summary.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(d.summary, style: AppText.body)),
    ]);
  }

  Widget _seats(OperatorTripPageData d) {
    final dep = d.selectedDeparture;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (dep != null) Text('${dep.seatsLeft} of ${dep.seats} seats left${dep.waiting > 0 ? ' · ${dep.waiting} waiting' : ''}', style: AppText.title),
      if (dep != null && dep.pillionSeats > 0) Text('${dep.pillionLeft} of ${dep.pillionSeats} pillion seats left', style: AppText.label.copyWith(color: AppTheme.text2)),
      if (d.goingCount > 0) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Going: ${d.goingNames.join(', ')}${d.goingCount > d.goingNames.length ? ' and ${d.goingCount - d.goingNames.length} more' : ''}', style: AppText.body)),
      const SizedBox(height: 4),
      Text('Each seat is confirmed by the operator. Followers and past riders can ask 48 h before everyone, for up to 60 % of the seats.', style: AppText.caption.copyWith(color: AppTheme.text2)),
    ]);
  }

  Widget _arranged(OperatorTripPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final a in d.arranged) OperatorLine(icon: Icons.check_circle_outline_rounded, text: a, color: AppTheme.success),
        for (final a in d.notArranged) OperatorLine(icon: Icons.remove_circle_outline_rounded, text: a, sub: 'Not arranged', color: AppTheme.text2),
        const OperatorArrangementsLine(),
      ]);

  Widget _roadCosts(OperatorTripPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final c in d.roadCosts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 3, child: Text(c.label.isEmpty ? c.kind : c.label, style: AppText.body)),
              const SizedBox(width: 8),
              Flexible(flex: 2, child: Text('about ${OperatorWords.amount(c.amount)}', textAlign: TextAlign.end, style: AppText.body)),
            ]),
          ),
        const Divider(),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: Text('About, per rider', style: AppText.title)),
          const SizedBox(width: 8),
          Flexible(flex: 2, child: Text(OperatorWords.amount(d.roadCostTotal), textAlign: TextAlign.end, style: AppText.title)),
        ]),
        const SizedBox(height: 4),
        Text(OperatorWords.roadCostFootnote, style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]);

  /// Agent B's itinerary (planner owner 'operator'); the trip's own day list while the planner is off or the gateway
  /// is older (placeholder adapter).
  List<Widget> _plan(OperatorTripPageData d, bool bold) {
    if (TripPlannerService.enabled && d.plannerOwnerId != null && d.plannerRideId != null) {
      return [
        const SizedBox(height: 8),
        ItineraryView(key: ValueKey('op_itinerary_${d.tripId}'), owner: PlannerOwner(PlannerOwnerKind.operator, d.plannerOwnerId!, d.plannerRideId!), inset: 0, hostName: d.operator.name),
      ];
    }
    if (d.itinerary.isEmpty) return const [];
    return operatorSection(bold, Icons.view_day_rounded, 'Day by day', [
      for (var i = 0; i < d.itinerary.length; i++) ...[
        Padding(padding: const EdgeInsets.only(top: 6, bottom: 2), child: Text(d.itinerary[i].title.isEmpty ? 'Day ${i + 1}' : d.itinerary[i].title, style: AppText.title)),
        for (final it in d.itinerary[i].items) OperatorLine(icon: Icons.circle_outlined, text: it.$2, sub: it.$1.isEmpty ? null : it.$1),
      ],
    ], key: const Key('op_day_plan'));
  }

  Widget _crew(OperatorTripPageData d) {
    final c = d.crew;
    String lv(OperatorCrewName n) => n.levelName.isEmpty ? '' : n.levelName;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OperatorLine(icon: Icons.flag_rounded, text: c.lead == null ? 'Trip lead: to be named' : 'Trip lead: ${c.lead!.name}', sub: c.lead == null ? null : lv(c.lead!)),
      for (final x in c.leadByDay) OperatorLine(icon: Icons.flag_outlined, text: 'Day ${x.$1}: ${x.$2.name}'),
      if (c.backupLead != null) OperatorLine(icon: Icons.flag_outlined, text: 'Backup lead: ${c.backupLead!.name}', sub: lv(c.backupLead!)),
      if (c.sweeper != null) OperatorLine(icon: Icons.shield_outlined, text: 'Sweeper: ${c.sweeper!.name}'),
      if (c.van) OperatorLine(icon: Icons.airport_shuttle_rounded, text: 'Support van${c.vanCarriesBags ? ', carries bags' : ''}', sub: [if (c.mechanic != null) 'Mechanic: ${c.mechanic!.name}', if (c.vanNote.isNotEmpty) c.vanNote].join(' · ')),
    ]);
  }

  Widget _safety(OperatorTripPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final r in d.regroups) OperatorLine(icon: Icons.group_work_outlined, text: 'Regroup at ${r.$1}', sub: r.$2 > 0 ? 'km ${r.$2}' : null),
        if (d.weatherNote.isNotEmpty) OperatorLine(icon: Icons.cloud_outlined, text: d.weatherNote),
        const OperatorLine(icon: Icons.sos_rounded, text: 'SOS goes to your own contacts and 112 first.', sub: 'The trip lead, the backup lead and the operator are told too. Only during an open SOS can they see your emergency contact and Medical ID (each view is logged).'),
        if (d.privacyLine.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(d.privacyLine, style: AppText.caption.copyWith(color: AppTheme.text2))),
      ]);

  Widget _conditions(OperatorTripPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (d.minLevel > 1) OperatorLine(icon: Icons.military_tech_outlined, text: 'Road cred level ${d.minLevel} or higher'),
        if (d.minCc > 0) OperatorLine(icon: Icons.two_wheeler_rounded, text: '${d.minCc} cc and up'),
        if (d.gearTick) const OperatorLine(icon: Icons.sports_motorsports_outlined, text: 'Full riding gear'),
        if (d.papersTick) const OperatorLine(icon: Icons.badge_outlined, text: 'Licence and papers valid'),
        if (d.pace.isNotEmpty) OperatorLine(icon: Icons.timelapse_rounded, text: 'Pace: ${d.pace}'),
        if (d.operatorBikes) const OperatorLine(icon: Icons.two_wheeler_outlined, text: "You can ask for one of the operator's bikes"),
        if (d.pillion) const OperatorLine(icon: Icons.people_outline_rounded, text: 'Pillion seats on some dates'),
      ]);

  Widget _faq(OperatorTripPageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final q in d.faq)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(q.$1, style: AppText.title), Text(q.$2, style: AppText.body.copyWith(color: AppTheme.text2))]),
          ),
      ]);

  Widget _actionBar(List<(String, String)> actions) => Container(
        decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DsButton(key: Key(actions.first.$1), label: actions.first.$2, loading: _busy, onPressed: _busy ? null : () => _onAction(actions.first.$1)),
          for (final a in actions.skip(1))
            TextButton(key: Key(a.$1), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _busy ? null : () => _onAction(a.$1), child: Text(a.$2)),
        ]),
      );
}

// ============================================================================ sheets

class OperatorAskResult {
  const OperatorAskResult({
    required this.gear,
    required this.papers,
    this.operatorBike = false,
    this.bikeName = '',
    this.pillionUserId = '',
    this.pillionName = '',
    this.pillionArea = '',
    this.pillionSpot = '',
    this.note = '',
  });
  final bool gear;
  final bool papers;
  final bool operatorBike;
  final String bikeName;

  /// v3.62 pillion consent: a friend from the list (never a typed username); they say yes first.
  final String pillionUserId;
  final String pillionName;
  final String pillionArea;
  final String pillionSpot;
  final String note;
}

/// Request a seat: own bike (or the operator's bike, as a request), pillion only when this date has pillion seats.
class OperatorAskSheet extends StatefulWidget {
  const OperatorAskSheet({super.key, required this.data, required this.dep});
  final OperatorTripPageData data;
  final OperatorDeparture dep;

  static Future<OperatorAskResult?> show(BuildContext context, OperatorTripPageData d, OperatorDeparture dep) =>
      showAppSheet<OperatorAskResult>(context, isScrollControlled: true, title: 'Request a seat', builder: (_) => OperatorAskSheet(data: d, dep: dep));

  @override
  State<OperatorAskSheet> createState() => _OperatorAskSheetState();
}

class _OperatorAskSheetState extends State<OperatorAskSheet> {
  final _bike = TextEditingController();
  final _area = TextEditingController();
  final _spot = TextEditingController();
  OperatorFriend? _friend;
  final _note = TextEditingController();
  bool _gear = false;
  bool _papers = false;
  bool _operatorBike = false;
  bool _withPillion = false;

  @override
  void dispose() {
    _bike.dispose();
    _area.dispose();
    _spot.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final pillionOpen = widget.dep.pillionSeats > 0 && widget.dep.pillionLeft > 0;
    final ok = (!d.gearTick || _gear) && (!d.papersTick || _papers) && (!_withPillion || _friend != null);
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      Text('${OperatorWords.day(widget.dep.startsAt)} · ${d.title}', style: AppText.title),
      const SizedBox(height: 8),
      Text('Bike', style: AppText.overline),
      RadioGroup<bool>(
        groupValue: _operatorBike,
        onChanged: (v) => setState(() => _operatorBike = v ?? false),
        child: Column(children: [
          RadioListTile<bool>(key: const Key('op_ask_own_bike'), value: false, title: Text('My own bike', style: AppText.body), contentPadding: EdgeInsets.zero),
          if (d.operatorBikes)
            RadioListTile<bool>(
              key: const Key('op_ask_operator_bike'),
              value: true,
              title: Text("Ask for one of the operator's bikes", style: AppText.body),
              subtitle: Text('A request: the operator replies with what is possible.', style: AppText.caption),
              contentPadding: EdgeInsets.zero,
            ),
        ]),
      ),
      if (!_operatorBike) TextField(controller: _bike, maxLength: 60, decoration: const InputDecoration(labelText: 'Your bike (optional)', hintText: 'Himalayan 450')),
      if (pillionOpen) ...[
        DsSwitchRow(key: const Key('op_ask_pillion'), label: 'A pillion rides with me (${widget.dep.pillionLeft} pillion seats left)', value: _withPillion, onChanged: (v) => setState(() => _withPillion = v)),
        if (_withPillion) ..._pillionPicker(d),
      ],
      if (d.gearTick) DsSwitchRow(key: const Key('op_ask_gear'), label: 'I will wear full riding gear', value: _gear, onChanged: (v) => setState(() => _gear = v)),
      if (d.papersTick) DsSwitchRow(key: const Key('op_ask_papers'), label: 'My licence, RC, insurance and PUC are valid', value: _papers, onChanged: (v) => setState(() => _papers = v)),
      TextField(controller: _note, maxLength: 200, maxLines: 2, decoration: const InputDecoration(labelText: 'A note to the operator (optional)')),
      if (d.privacyLine.isNotEmpty) Text(d.privacyLine, style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 10),
      DsButton(
        key: const Key('op_ask_send'),
        label: 'Request a seat',
        onPressed: !ok
            ? null
            : () => Navigator.of(context).pop(OperatorAskResult(
                  gear: _gear || !d.gearTick,
                  papers: _papers || !d.papersTick,
                  operatorBike: _operatorBike,
                  bikeName: _operatorBike ? '' : _bike.text,
                  pillionUserId: _withPillion ? _friend?.userId ?? '' : '',
                  pillionName: _withPillion ? _friend?.name ?? '' : '',
                  pillionArea: _withPillion ? _area.text : '',
                  pillionSpot: _withPillion ? _spot.text : '',
                  note: _note.text,
                )),
      ),
    ]);
  }

  /// v3.62 pillion consent: pick a friend (short names); they get an ask and say yes before the operator confirms.
  List<Widget> _pillionPicker(OperatorTripPageData d) {
    final friends = d.me.pillionFriends;
    if (friends.isEmpty) {
      return [
        Padding(
          key: const Key('op_ask_pillion_none'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('Only a friend can ride pillion with you. Add them as a friend on CoRoute first.', style: AppText.body.copyWith(color: AppTheme.text2)),
        ),
      ];
    }
    return [
      Text('Who rides with you?', style: AppText.overline),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final f in friends)
          ChoiceChip(
            key: Key('op_ask_friend_${f.userId}'),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: Text(f.name),
            selected: _friend?.userId == f.userId,
            onSelected: (v) => setState(() => _friend = v ? f : null),
          ),
      ]),
      const SizedBox(height: 6),
      Text(
        _friend == null ? 'Your friend gets an ask and says yes or no.' : '${_friend!.name} gets an ask. The operator can confirm once they say yes.',
        key: const Key('op_ask_pillion_line'),
        style: AppText.caption.copyWith(color: AppTheme.text2),
      ),
      TextField(key: const Key('op_ask_pillion_area'), controller: _area, maxLength: 60, decoration: const InputDecoration(labelText: 'Pickup area (optional)', hintText: 'Yelahanka')),
      TextField(
        key: const Key('op_ask_pillion_spot'),
        controller: _spot,
        maxLength: 80,
        decoration: const InputDecoration(labelText: 'Exact pickup spot (optional)', helperText: 'Only the two of you see it, after their yes.'),
      ),
    ];
  }
}

/// Move to another date (a request, or one tap after a weather cancel).
class OperatorMoveSheet extends StatelessWidget {
  const OperatorMoveSheet({super.key, required this.dates, required this.oneTap});
  final List<OperatorDeparture> dates;
  final bool oneTap;

  static Future<OperatorDeparture?> show(BuildContext context, List<OperatorDeparture> dates, {bool oneTap = false}) =>
      showAppSheet<OperatorDeparture>(context, isScrollControlled: true, title: oneTap ? 'Pick another date' : 'Move to another date', builder: (_) => OperatorMoveSheet(dates: dates, oneTap: oneTap));

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        Text(oneTap ? 'Your seat moves straight away. No new approval.' : 'Your seat stays yours until the operator confirms the new date.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final d in dates)
          ListTile(
            key: Key('op_move_to_${d.rideId}'),
            minTileHeight: 56,
            contentPadding: EdgeInsets.zero,
            title: Text(OperatorWords.when(d.startsAt), style: AppText.body),
            subtitle: Text('${d.seatsLeft} seats left', style: AppText.caption),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).pop(d),
          ),
      ]);
}

class OperatorFeedback {
  const OperatorFeedback({required this.kudos, required this.tags, this.unsafe = false, this.unsafeNote = ''});
  final bool kudos;
  final List<String> tags;
  final bool unsafe;
  final String unsafeNote;
}

/// After the trip: kudos + fixed tags; "something felt unsafe" goes privately to CoRoute.
class OperatorFeedbackSheet extends StatefulWidget {
  const OperatorFeedbackSheet({super.key});
  static Future<OperatorFeedback?> show(BuildContext context) =>
      showAppSheet<OperatorFeedback>(context, isScrollControlled: true, title: 'How was the trip?', builder: (_) => const OperatorFeedbackSheet());
  @override
  State<OperatorFeedbackSheet> createState() => _OperatorFeedbackSheetState();
}

class _OperatorFeedbackSheetState extends State<OperatorFeedbackSheet> {
  bool _kudos = true;
  bool _unsafe = false;
  final Set<String> _tags = {};
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
        DsSwitchRow(label: 'Give kudos to the crew', value: _kudos, onChanged: (v) => setState(() => _kudos = v)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in OperatorWords.tags.entries)
            FilterChip(
              key: Key('op_tag_${e.key}'),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              label: Text(e.value),
              selected: _tags.contains(e.key),
              onSelected: (v) => setState(() => v ? _tags.add(e.key) : _tags.remove(e.key)),
            ),
        ]),
        const SizedBox(height: 8),
        DsSwitchRow(label: 'Something felt unsafe? Tell CoRoute privately', value: _unsafe, onChanged: (v) => setState(() => _unsafe = v)),
        if (_unsafe) TextField(controller: _note, maxLength: 300, maxLines: 3, decoration: const InputDecoration(labelText: 'What happened')),
        const SizedBox(height: 8),
        DsButton(label: 'Send', onPressed: () => Navigator.of(context).pop(OperatorFeedback(kudos: _kudos, tags: _tags.toList(), unsafe: _unsafe, unsafeNote: _note.text))),
      ]);
}
