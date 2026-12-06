import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_rides_service.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/club_rides/club_ride_words.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show HtEmergencyButton;
import '../layouts_v3/settings_profile/layouts_v3.dart' show LayoutBandV3, BoldCardHeaderV3;
import '../pillion_seats/crew_ride_settings_screen.dart' show CrewCheckCard;
import '../pillion_seats/host_pillions_screen.dart';
import '../pillion_seats/pillion_seats_screen.dart';
import '../pillion_seats/pillion_sheets.dart' show HowComingSheet, OfferSeatSheet;
import '../pillion_seats/pillion_widgets.dart' show PillionSeatsLine;
import '../trips/trip_page_screen.dart';
import '../../data/services/trip_planner_service.dart'; // v3.62 trip planner
import '../../domain/trip_planner/trip_planner_models.dart' show PlannerOwner, PlannerOwnerKind;
import '../trip_planner/planner/itinerary_view.dart';
import 'club_ride_manage.dart';
import 'club_ride_widgets.dart';

// v3.62 club-hosted rides: the ride page (canvases ClubRide_Page_Bold / ClubRide_Page_Calm / ClubRide_States).
// What a rider sees depends on the gateway's `me.state`; the exact meet point comes only for riders who are in and the
// host. On ride day a rider who is in (and the host) gets the Emergency button at the top. Riders are short names; no
// positions; host text that breaks the rules is dropped before it shows (ClubRideText.shown).

class ClubRidePage extends StatefulWidget {
  const ClubRidePage({super.key, required this.crewId, required this.rideId});
  final String crewId;
  final String rideId;

  static Route<void> route(String crewId, String rideId) => MaterialPageRoute<void>(
        builder: (_) => ClubRidePage(crewId: crewId, rideId: rideId),
        settings: RouteSettings(name: '/club-ride/$rideId'),
      );

  static Future<void> open(BuildContext context, String crewId, String rideId) => Navigator.of(context).push(route(crewId, rideId));

  @override
  State<ClubRidePage> createState() => _ClubRidePageState();
}

class _ClubRidePageState extends State<ClubRidePage> {
  ClubRidePageData? _data;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  ClubRidesService get _svc => ClubRidesService.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _svc.page(widget.crewId, widget.rideId);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = d == null ? 'This ride could not be shown.' : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 404 ? 'This ride is not open to you, or it was removed.' : 'Could not load the ride. Try again.';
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

  Future<void> _run(Future<ClubRideResult> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await call();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      _say(r.error!);
      return;
    }
    if (done != null) _say(done);
    await _load();
  }

  Future<void> _onAction(String key) async {
    final d = _data;
    if (d == null) return;
    switch (key) {
      case 'cr_ask':
      case 'cr_ask_anyway':
      case 'cr_waitlist':
        // v3.62 pillion seats: "How are you coming?" first (my bike / with a free seat / with my own pillion / as a pillion).
        ComingMode? mode;
        if (_pillionOn(d)) {
          mode = await HowComingSheet.show(context, subtitle: d.card.title);
          if (mode == null || !mounted) return;
          if (mode == ComingMode.pillion) return _onAction('cr_pillion');
        }
        if (!mounted) return;
        final res = await ClubRideAskSheet.show(context, d, anyway: key == 'cr_ask_anyway', waitlist: key == 'cr_waitlist');
        if (res == null || !mounted) return;
        await _run(
          () => _svc.ask(widget.crewId, widget.rideId, note: res.note, gear: res.gear, papers: res.papers, rain: res.rain, askAnyway: key == 'cr_ask_anyway', waitlist: key == 'cr_waitlist'),
          done: key == 'cr_waitlist' ? 'You are on the waitlist.' : (d.autoApproval && key == 'cr_ask' ? 'You are in.' : 'Asked. The host will decide.'),
        );
        final after = _data?.state;
        if (mounted && (mode == ComingMode.offer || mode == ComingMode.ownPillion) && (after == ClubRideState.asked || after == ClubRideState.joined)) await _offerSeat(mode!);
      case 'cr_pillion':
        // v3.62 pillion seats: no bike this time. Say so, then pick a free seat (or tell the ride you are looking).
        if (d.mySeatMode != 'pillion') {
          final r = await _seats.setMode(widget.crewId, widget.rideId, ComingMode.pillion);
          if (!mounted) return;
          if (!r.ok) return _say(r.error!);
        }
        await PillionSeatsScreen.open(context, widget.crewId, widget.rideId, rideTitle: d.card.title);
        if (mounted) await _load();
      case 'cr_seats':
        await PillionSeatsScreen.open(context, widget.crewId, widget.rideId, rideTitle: d.card.title);
        if (mounted) await _load();
      case 'cr_pillions':
        await HostPillionsScreen.open(context, widget.crewId, widget.rideId, rideTitle: d.card.title);
        if (mounted) await _load();
      case 'cr_take':
        await _run(() => _svc.take(widget.crewId, widget.rideId), done: 'You are in. See you there.');
      case 'cr_leave':
        final words = switch (d.state) {
          ClubRideState.asked => ('Cancel your request?', 'The host will no longer see it.', 'Cancel request'),
          ClubRideState.waitlist => ('Leave the waitlist?', 'You lose your place on the list.', 'Leave'),
          ClubRideState.hold => ('Let the seat go?', 'It goes to the next rider on the waitlist.', 'Let it go'),
          _ => ('Leave this ride?', 'Your seat goes to the next rider. You can ask again while seats are open.', 'Leave the ride'),
        };
        final ok = await confirmAction(context, title: words.$1, message: words.$2, confirmLabel: words.$3, destructive: d.state == ClubRideState.joined);
        if (ok && mounted) await _run(() => _svc.leave(widget.crewId, widget.rideId));
      case 'cr_chat':
        final trip = d.tripId;
        if (trip == null) {
          _say('The ride chat and checklist open closer to the day.');
        } else {
          await TripPageScreen.open(context, trip);
        }
      case 'cr_other':
        Navigator.of(context).maybePop();
      case 'cr_manage':
        await ClubRideManageScreen.open(context, widget.crewId, widget.rideId, data: d);
        if (mounted) await _load();
      case 'cr_edit':
        await ClubRideManageScreen.open(context, widget.crewId, widget.rideId, data: d, editFirst: true);
        if (mounted) await _load();
    }
  }

  // ------------------------------------------------------------------ v3.62 pillion seats
  PillionSeatsService get _seats => PillionSeatsService.of(context.read<ApiClient>());
  bool _pillionOn(ClubRidePageData d) => d.pillionSeats && PillionSeatsService.pillionOn;

  /// After asking with a bike: the seat details (helmet, gear, pickup area, who can ask).
  Future<void> _offerSeat(ComingMode mode) async {
    final r = await OfferSeatSheet.show(context, ownPillion: mode == ComingMode.ownPillion);
    if (r == null || !mounted) return;
    final res = await _seats.setMode(widget.crewId, widget.rideId, mode, offer: r.offer, adult: r.adult);
    if (!mounted) return;
    _say(res.ok ? (mode == ComingMode.offer ? 'Your pillion seat shows as free on this ride.' : 'Saved.') : res.error!);
    if (res.ok) await _load();
  }

  /// "Join as pillion" next to Ask to join; "Find a pillion seat" for a rider who already said they come as a pillion.
  List<ClubRideAction> _withPillion(ClubRidePageData d, List<ClubRideAction> actions) {
    if (!_pillionOn(d) || d.isHost) return actions;
    final canJoin = d.state == ClubRideState.open || d.state == ClubRideState.full || d.state == ClubRideState.notMet;
    if (!canJoin) return actions;
    if (d.mySeatMode == 'pillion') return [const ClubRideAction('cr_pillion', 'Find a pillion seat'), ...actions.take(1)];
    return [...actions.take(1), const ClubRideAction('cr_pillion', 'Join as pillion')];
  }

  Widget _seatsExtra(ClubRidePageData d) {
    final counts = SeatCounts.fromJson(d.seatsLine);
    final mine = switch (d.myPairStatus) {
      'YES' => d.myPairAsPillion ? 'You have a pillion seat on this ride.' : 'A pillion rides with you.',
      'ASKED' => 'A pillion seat request is waiting for an answer.',
      _ => '',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      PillionSeatsLine(counts: counts, onTap: _busy ? null : () => _onAction('cr_seats')),
      if (mine.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(mine, key: const Key('cr_my_seat'), style: AppText.body.copyWith(color: AppTheme.text2))),
      if (d.canManage)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('cr_pillions'),
            onPressed: _busy ? null : () => _onAction('cr_pillions'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: Icon(Icons.people_alt_outlined, color: AppTheme.primary),
            label: Text('Pillions: every pair', style: AppText.label.copyWith(color: AppTheme.primary)),
          ),
        ),
    ]);
  }

  Future<void> _report() async {
    final r = await ClubRideReportSheet.show(context);
    if (r == null || !mounted) return;
    await _run(() => _svc.report(widget.crewId, widget.rideId, r.$1, note: r.$2), done: 'Thanks. The CoRoute team will look at it.');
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
                ? EmptyState(icon: Icons.two_wheeler_rounded, title: _error ?? 'This ride could not be shown.', primaryLabel: 'Try again', onPrimary: _load, secondaryLabel: 'Back', onSecondary: () => Navigator.of(context).maybePop())
                : ClubRideLayout(builder: (ctx, bold) => _page(ctx, d, bold)),
      ),
    );
  }

  Widget _page(BuildContext context, ClubRidePageData d, bool bold) {
    final c = d.card;
    final actions = _withPillion(d, ClubRideStateMachine.actions(d.state, askAnyway: d.canAskAnyway || d.conditions.allowAskAnyway, waitlistOn: d.waitlistOn, auto: d.autoApproval));
    final showEmergency = d.rideDay && (d.state == ClubRideState.joined || d.state == ClubRideState.host);
    return Column(children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            _hero(context, d, bold),
            if (showEmergency)
              const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 0), child: HtEmergencyButton(wide: true)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _stateCard(d),
                if (d.crewCheckState != null)
                  CrewCheckCard(crewId: widget.crewId, rideId: widget.rideId, state: CrewCheck.parse(d.crewCheckState), note: d.crewCheckNote, canManage: d.canManage && !d.isHost, onDone: _load),
                ..._section(bold, Icons.place_rounded, 'Where and when', [_whereWhen(d)]),
                ..._section(bold, Icons.event_seat_rounded, 'Seats', [
                  ClubRideSeatDots(seats: c.seats, taken: c.taken, asking: d.asking, waiting: d.waiting),
                  const SizedBox(height: 10),
                  ClubRideGoingRow(people: d.going, line: c.goingLine),
                  if (_pillionOn(d)) _seatsExtra(d),
                ]),
                ..._section(bold, Icons.account_balance_wallet_outlined, 'Budget', [ClubRideBudgetCard(lines: d.budget)]),
                if (d.check.rows.isNotEmpty || !d.conditions.isEmpty)
                  ..._section(bold, Icons.verified_rounded, 'Conditions', [_conditions(d)]),
                if (d.about.isNotEmpty || d.included.isNotEmpty || d.notIncluded.isNotEmpty) ..._section(bold, Icons.info_outline_rounded, 'About the ride', [_about(d)]),
                // v3.62 trip planner (agent B): the generic itinerary (days, stops, stays, carry list, Plan B) replaces the
                // simple day plan text; the old text still shows for rides planned before (and when the switch is off).
                if (TripPlannerService.enabled) ItineraryView(key: ValueKey('cr_itinerary_${widget.rideId}'), owner: PlannerOwner(PlannerOwnerKind.club, widget.crewId, widget.rideId), inset: 0, onLeave: d.isHost ? null : () => _onAction('cr_leave')),
                if (d.dayPlan.isNotEmpty) ..._section(bold, Icons.view_day_rounded, TripPlannerService.enabled ? 'Day plan notes' : 'Day plan', [_dayPlan(d)]),
                ..._section(bold, Icons.health_and_safety_rounded, 'Safety plan', [_safety(d)]),
                if (d.faq.isNotEmpty) ..._section(bold, Icons.help_outline_rounded, 'Questions', [_faq(d)]),
                const SizedBox(height: 12),
                if (!d.isHost)
                  Semantics(
                    button: true,
                    label: 'Report this ride',
                    excludeSemantics: true,
                    onTap: _busy ? null : _report,
                    child: TextButton.icon(
                      key: const Key('cr_report'),
                      onPressed: _busy ? null : _report,
                      icon: Icon(Icons.flag_outlined, color: AppTheme.text2),
                      label: Text('Report this ride', style: AppText.label.copyWith(color: AppTheme.text2)),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
      ),
      if (actions.isNotEmpty) _actionBar(actions),
    ]);
  }

  List<Widget> _section(bool bold, IconData icon, String title, List<Widget> body) => [
        const SizedBox(height: 8),
        if (bold) BoldCardHeaderV3(icon: icon, title: title) else LayoutBandV3(title),
        if (bold) DsCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)) else ...body,
      ];

  Widget _hero(BuildContext context, ClubRidePageData d, bool bold) {
    final c = d.card;
    final when = ClubRideWords.when(c.startAt, end: c.endAt);
    final back = Semantics(
      button: true,
      label: 'Back',
      excludeSemantics: true,
      onTap: () => Navigator.of(context).maybePop(),
      child: IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
        style: IconButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: 0.35), minimumSize: const Size(48, 48)),
      ),
    );
    return ClubRideCover(
      ride: c,
      height: bold ? 240 : 170,
      radius: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [back, const Spacer(), ClubRidePill(c.audienceTag), const SizedBox(width: 6), ClubRidePill(c.kind.label)]),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(color: Colors.white, fontSize: bold ? 26 : 22, fontWeight: FontWeight.w800))),
              const SizedBox(height: 4),
              Text(
                [if (c.clubName.isNotEmpty) c.clubName, if (d.host != null) 'hosted by ${d.host!.name}', when].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.body.copyWith(color: Colors.white),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _stateCard(ClubRidePageData d) {
    final head = ClubRideStateMachine.headline(d.state, waitPos: d.waitPos, host: d.host?.name ?? 'The host');
    final lines = <String>[
      if (d.state == ClubRideState.hold && d.holdUntil != null) 'Take it by ${ClubRideWords.time(d.holdUntil!)}, or it goes to the next rider.',
      if (d.state == ClubRideState.asked) 'You will get a note when the host decides.',
      if (d.state == ClubRideState.declined && d.declineLine.isNotEmpty) d.declineLine,
      if (d.state == ClubRideState.notMet) ...[if (d.check.howFar().isNotEmpty) d.check.howFar(), if (d.canAskAnyway) 'You can still ask: the host decides.'],
      if (d.state == ClubRideState.cancelled && d.cancelNote.isNotEmpty) d.cancelNote,
      if (d.state == ClubRideState.host && d.card.review == 'PENDING') 'Checking your first public ride. It shows in Explore once the CoRoute team has looked at it.',
      if (d.state == ClubRideState.host && d.asking > 0) '${d.asking} ${d.asking == 1 ? 'rider is' : 'riders are'} asking to join.',
      if (d.state == ClubRideState.joined && d.tripId != null) 'The checklist, chat and Start are on the ride\'s trip page.',
    ];
    final warn = d.state == ClubRideState.cancelled || d.state == ClubRideState.declined || d.state == ClubRideState.notMet;
    return DsCard(
      key: const Key('cr_state_card'),
      warning: warn,
      accent: d.state == ClubRideState.joined || d.state == ClubRideState.hold,
      semanticsLabel: [head, ...lines].join('. '),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(head, style: AppText.title.copyWith(color: warn ? AppTheme.warnText : AppTheme.text)),
        for (final l in lines) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l, style: AppText.body.copyWith(color: AppTheme.text2))),
      ]),
    );
  }

  Widget _whereWhen(ClubRidePageData d) {
    final c = d.card;
    final rows = <Widget>[
      DsListRow(icon: Icons.schedule_rounded, label: 'When', value: ClubRideWords.when(c.startAt, end: c.endAt)),
      if (c.kind.hasMeetPoint && c.meetArea.isNotEmpty) DsListRow(icon: Icons.groups_rounded, label: 'Meet area', value: c.meetArea),
      if (c.kind.hasMeetPoint)
        DsListRow(
          icon: Icons.push_pin_rounded,
          label: 'Exact meet point',
          value: d.meetPointName?.isNotEmpty == true ? d.meetPointName : (d.hasExactPoint ? 'Pinned on the map' : 'Shown to riders the host lets in'),
        ),
      if (d.stops.isNotEmpty) DsListRow(icon: Icons.local_gas_station_rounded, label: 'Stops', value: d.stops.map((s) => s.name).join(', ')),
      if (c.destName.isNotEmpty) DsListRow(icon: Icons.flag_rounded, label: 'Destination', value: c.destName),
      DsListRow(icon: Icons.speed_rounded, label: 'Pace', value: d.pace.label, divider: d.roundTrip),
      if (d.roundTrip) const DsListRow(icon: Icons.u_turn_left_rounded, label: 'Round trip', value: 'Back to the start', divider: false),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  Widget _conditions(ClubRidePageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (d.check.rows.isEmpty) Text(d.conditions.summary(), style: AppText.body),
        for (final r in d.check.rows) ClubRideConditionRow(row: r, checkKnown: d.checkKnown),
        const SizedBox(height: 6),
        Text('Checked from your CoRoute riding and your Garage bike. Never your speed, score or medical details.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]);

  Widget _about(ClubRidePageData d) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (d.about.isNotEmpty) Text(d.about, style: AppText.body),
        if (d.included.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Included', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          for (final i in d.included) Text('• $i', style: AppText.body),
        ],
        if (d.notIncluded.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Not included', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          for (final i in d.notIncluded) Text('• $i', style: AppText.body),
        ],
      ]);

  Widget _dayPlan(ClubRidePageData d) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final day in d.dayPlan) ...[
          Padding(padding: const EdgeInsets.only(top: 6, bottom: 4), child: Text(day.day, style: AppText.title)),
          for (final it in day.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 64, child: Text(it.$1, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700))),
                Expanded(child: Text(it.$2, style: AppText.body)),
              ]),
            ),
        ],
      ]);

  Widget _safety(ClubRidePageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (d.lead != null) ClubRidePersonRow(person: d.lead!, role: 'Lead'),
        for (final m in d.middles) ClubRidePersonRow(person: m, role: 'Middle'),
        if (d.sweeper != null) ClubRidePersonRow(person: d.sweeper!, role: 'Sweeper'),
        if (d.lead == null && d.sweeper == null) Text('The host names the lead and sweeper before the ride.', style: AppText.body.copyWith(color: AppTheme.text2)),
        if (d.regroups.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Regroup points', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          for (final r in d.regroups) Text(r.km > 0 ? '• ${r.name}, about ${r.km} km in' : '• ${r.name}', style: AppText.body),
        ],
        if (d.weatherNote.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Weather and cancel note', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          Text(d.weatherNote, style: AppText.body),
        ],
        const SizedBox(height: 8),
        Text('On ride day, SOS and crash alerts work as on every CoRoute ride.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]);

  Widget _faq(ClubRidePageData d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final f in d.faq)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(f.q, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            children: [Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(f.a, style: AppText.body)))],
          ),
      ]);

  Widget _actionBar(List<ClubRideAction> actions) {
    final main = actions.first;
    final second = actions.length > 1 ? actions[1] : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
      // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
      child: FitRow(gap: 10, runGap: 8, children: [
        if (second != null)
          DsButton(
            key: Key(second.key),
            label: second.label,
            tone: second.danger ? DsButtonTone.warn : DsButtonTone.outline,
            onPressed: _busy ? null : () => _onAction(second.key),
          ),
        DsButton(
          key: Key(main.key),
          label: main.label,
          loading: _busy,
          tone: main.danger ? DsButtonTone.warn : DsButtonTone.brand,
          onPressed: _busy ? null : () => _onAction(main.key),
        ),
      ]),
    );
  }
}

/// What the rider sends with a request.
class ClubRideAskResult {
  const ClubRideAskResult({this.note = '', this.gear = false, this.papers = false, this.rain = false});
  final String note;
  final bool gear;
  final bool papers;
  final bool rain;
}

/// The ask sheet: the condition rows, the ticks the ride asks for (the rider confirms) and an optional note.
class ClubRideAskSheet extends StatefulWidget {
  const ClubRideAskSheet({super.key, required this.data, this.anyway = false, this.waitlist = false});
  final ClubRidePageData data;
  final bool anyway;
  final bool waitlist;

  static Future<ClubRideAskResult?> show(BuildContext context, ClubRidePageData d, {bool anyway = false, bool waitlist = false}) => showAppSheet<ClubRideAskResult>(
        context,
        isScrollControlled: true,
        title: waitlist ? 'Join the waitlist' : (anyway ? 'Ask anyway' : (d.autoApproval ? 'Join this ride' : 'Ask to join')),
        builder: (_) => ClubRideAskSheet(data: d, anyway: anyway, waitlist: waitlist),
      );

  @override
  State<ClubRideAskSheet> createState() => _ClubRideAskSheetState();
}

class _ClubRideAskSheetState extends State<ClubRideAskSheet> {
  final _note = TextEditingController();
  bool _gear = false;
  bool _papers = false;
  bool _rain = false;
  String _problem = '';

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.data.conditions;
    final ticksOk = (!c.gearTick || _gear) && (!c.papersTick || _papers) && (!c.rainTick || _rain);
    final verified = widget.data.check.rows.where((r) => r.kind != ConditionKind.tick).toList();
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      if (widget.anyway) Text('You do not meet every condition yet. The host sees that and decides.', style: AppText.body.copyWith(color: AppTheme.warnText)),
      for (final r in verified) ClubRideConditionRow(row: r, checkKnown: widget.data.checkKnown),
      if (c.gearTick) DsSwitchRow(label: 'I will wear full riding gear', value: _gear, onChanged: (v) => setState(() => _gear = v)),
      if (c.papersTick) DsSwitchRow(label: 'I carry licence, RC, insurance and PUC', value: _papers, onChanged: (v) => setState(() => _papers = v)),
      if (c.rainTick) DsSwitchRow(label: 'I will bring rain gear', value: _rain, onChanged: (v) => setState(() => _rain = v)),
      const SizedBox(height: 8),
      TextField(
        key: const Key('cr_ask_note'),
        controller: _note,
        maxLength: ClubRideLimits.askNoteMax,
        maxLines: 2,
        decoration: InputDecoration(labelText: 'A note to the host (optional)', errorText: _problem.isEmpty ? null : _problem),
        onChanged: (v) => setState(() => _problem = ClubRideText.problem(v)),
      ),
      const SizedBox(height: 8),
      DsButton(
        key: const Key('cr_ask_send'),
        label: widget.waitlist ? 'Join the waitlist' : (widget.data.autoApproval && !widget.anyway ? 'Join' : 'Send request'),
        onPressed: !ticksOk || _problem.isNotEmpty
            ? null
            : () => Navigator.of(context).pop(ClubRideAskResult(note: _note.text.trim(), gear: _gear, papers: _papers, rain: _rain)),
      ),
      if (!ticksOk) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Confirm what the ride asks for.', style: AppText.caption.copyWith(color: AppTheme.text2))),
    ]);
  }
}

/// Report a ride: a fixed reason and an optional note. Returns (reason, note).
class ClubRideReportSheet extends StatefulWidget {
  const ClubRideReportSheet({super.key});

  static Future<(String, String)?> show(BuildContext context) =>
      showAppSheet<(String, String)>(context, isScrollControlled: true, title: 'Report this ride', builder: (_) => const ClubRideReportSheet());

  static const Map<String, String> reasons = {
    'MONEY': 'Asks for money outside CoRoute',
    'PAID_TOUR': 'This is a paid tour',
    'UNSAFE': 'Looks unsafe',
    'SPAM': 'Spam or fake',
    'OTHER': 'Something else',
  };

  @override
  State<ClubRideReportSheet> createState() => _ClubRideReportSheetState();
}

class _ClubRideReportSheetState extends State<ClubRideReportSheet> {
  String? _reason;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      RadioGroup<String>(
        groupValue: _reason,
        onChanged: (v) => setState(() => _reason = v),
        child: Column(children: [
          for (final e in ClubRideReportSheet.reasons.entries) RadioListTile<String>(key: Key('cr_report_${e.key}'), value: e.key, title: Text(e.value, style: AppText.body)),
        ]),
      ),
      TextField(controller: _note, maxLength: 140, maxLines: 2, decoration: const InputDecoration(labelText: 'What happened (optional)')),
      const SizedBox(height: 8),
      DsButton(key: const Key('cr_report_send'), label: 'Send report', onPressed: _reason == null ? null : () => Navigator.of(context).pop((_reason!, _note.text.trim()))),
    ]);
  }
}
