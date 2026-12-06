import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart' hide StopKind;
import '../../../data/services/api_client.dart';
import '../../../data/services/trip_planner_service.dart';
import '../../../domain/trip_planner/trip_planner_models.dart';
import '../../../domain/trip_planner/trip_planner_rules.dart';
import '../../home_trips_v362/ht_widgets_v362.dart' show HtEmergencyButton;
import '../../trips/trip_page_screen.dart';
import 'carry_list_sheet.dart';
import 'multi_day_planner_screen.dart';
import 'planner_widgets.dart';
import 'some_days_sheet.dart';

// v3.62 trip planner, rider side (canvases A itinerary + offline copy, C ride-day view, D join for some days, F change
// notice, G weather Plan B). Generic: club rides, operator trips and personal trips embed ItineraryView(owner: ...).
// The offline copy is the v3.57.8 OfflineSync read cache (GET /planner/... is allowlisted); "updated X ago" comes from
// the gateway's servedAt kept in that copy. The exact stay shows only to riders who are in (the gateway redacts it).

class ItineraryView extends StatefulWidget {
  const ItineraryView({
    super.key,
    required this.owner,
    this.initial,
    this.embedded = true,
    this.onLeave,
    this.onOpenLiveRide,
    this.service,
    this.clock,
    this.hostName = 'The host',
    this.inset = 16,
  });

  final PlannerOwner owner;

  /// A view already loaded (tests, or the host page); else it loads itself.
  final PlannerView? initial;

  /// Embedded in a ride page (no scroll view of its own) or a full screen.
  final bool embedded;

  /// "Leave the trip" on a change notice: the owner page's own leave flow (club seat, trip RSVP, operator seat).
  final Future<void> Function()? onLeave;

  /// "Open the live ride" on the ride-day view; default opens the trip page (Join ride / Start Day N).
  final Future<void> Function(int day)? onOpenLiveRide;
  final TripPlannerService? service;
  final DateTime Function()? clock;
  final String hostName;

  /// Side padding of the sections (0 inside a ride page that already pads its column).
  final double inset;

  /// The full-screen itinerary.
  static Future<void> open(BuildContext context, PlannerOwner owner, {Future<void> Function()? onLeave, String hostName = 'The host'}) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: '/itinerary/${owner.rideId}'),
          builder: (_) => ItineraryView(owner: owner, embedded: false, onLeave: onLeave, hostName: hostName),
        ),
      );

  @override
  State<ItineraryView> createState() => _ItineraryViewState();
}

class _ItineraryViewState extends State<ItineraryView> {
  PlannerView? _v;
  bool _loading = false;
  String? _error;
  int? _openDay;
  bool _seenLocal = false;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  TripPlannerService? get _svc {
    if (widget.service != null) return widget.service;
    try {
      return TripPlannerService.of(context.read<ApiClient>());
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _v = widget.initial;
    if (_v == null) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(ItineraryView old) {
    super.didUpdateWidget(old);
    if (widget.initial != null && widget.initial != old.initial) _v = widget.initial;
  }

  Future<void> _load() async {
    final svc = _svc;
    if (svc == null || !TripPlannerService.enabled) return;
    setState(() => _loading = true);
    try {
      final v = await svc.load(widget.owner);
      if (!mounted) return;
      setState(() {
        _v = v;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.statusCode == 404 ? null : 'Could not load the days. Try again.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  int? _todayDay(PlannerView v) {
    final it = v.itinerary;
    if (it == null) return null;
    final now = _now;
    for (final d in it.days) {
      final date = PlannerRules.dateOf(it, d.n);
      if (date != null && date.year == now.year && date.month == now.month && date.day == now.day) return d.n;
    }
    return null;
  }

  Future<void> _keepSeat(PlannerView v) async {
    setState(() => _seenLocal = true);
    await _svc?.seen(widget.owner, v.publishedRev);
  }

  Future<void> _leave() async {
    final ok = await confirmAction(context, title: 'Leave the trip?', message: 'Your seat goes to the next rider.', confirmLabel: 'Leave the trip', destructive: true);
    if (!ok || !mounted) return;
    await widget.onLeave?.call();
  }

  bool _planBBusy = false;

  Future<void> _planB(PlannerView v, int day, bool on) async {
    final ok = await confirmAction(
      context,
      title: on ? 'Switch to Plan B for Day $day?' : 'Back to the main route for Day $day?',
      message: 'Everyone riding Day $day gets one notice.',
      confirmLabel: on ? 'Use Plan B' : 'Use main route',
    );
    if (!ok || !mounted) return;
    setState(() => _planBBusy = true);
    final r = await _svc?.planB(widget.owner, day, on);
    if (!mounted) return;
    setState(() {
      _planBBusy = false;
      if (r?.view != null) _v = r!.view;
    });
    if (r != null && !r.ok) _say(r.error ?? 'Could not change Plan B.');
  }

  Future<void> _pickDays(PlannerView v) async {
    final res = await SomeDaysSheet.show(context, itinerary: v.itinerary!, initial: v.myDays, hostName: widget.hostName);
    if (res == null || !mounted) return;
    final r = await _svc?.setDays(widget.owner, res.days);
    if (!mounted || r == null) return;
    if (!r.ok) return _say(r.error!);
    _say(res.days == null ? 'You ride the whole trip.' : 'You ride ${PlannerRules.daysLabel(res.days)}.');
    await _load();
  }

  Future<void> _openRideDay(PlannerView v, int day) => Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/itinerary/today'),
        builder: (_) => RideDayView(view: v, day: day, onOpenLiveRide: widget.onOpenLiveRide, clock: widget.clock),
      ));

  double get _h => widget.inset;

  @override
  Widget build(BuildContext context) {
    if (!TripPlannerService.enabled) return const SizedBox.shrink();
    final v = _v;
    return PlannerLayout(builder: (context, bold) {
      final body = v == null
          ? (_loading
              ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              : (_error == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: AppText.body.copyWith(color: AppTheme.text2)))))
          : _content(context, v, bold);
      if (widget.embedded) return body;
      return Scaffold(
        appBar: AppBar(title: Text(v?.title.isNotEmpty == true ? v!.title : 'Itinerary')),
        body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [body])),
      );
    });
  }

  Widget _content(BuildContext context, PlannerView v, bool bold) {
    final it = v.itinerary;
    if (it == null || it.days.isEmpty) {
      if (!v.canEdit) return const SizedBox.shrink();
      return PlannerSection(padding: EdgeInsets.fromLTRB(_h, 12, _h, 0), bold: bold, icon: Icons.view_day_rounded, title: 'Trip days', children: [
        Text('Plan the days: stops, stays, a weather Plan B and a carry list.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        DsButton(key: const Key('itin_plan_days'), label: 'Plan the days', icon: Icons.edit_calendar_rounded, onPressed: () => MultiDayPlannerScreen.open(context, v.owner).then((_) => _load())),
      ]);
    }
    final today = _todayDay(v);
    final planBDays = [for (final d in it.days) if (d.planB?.on == true) d];
    final ago = PlannerRules.updatedAgo(v.servedAt, _now.millisecondsSinceEpoch);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!widget.embedded) PlannerHeader(overline: 'Itinerary · ${it.days.length} days', title: v.title, line: PlannerRules.dateRange(it), bold: bold),
      if (v.unseenChanges && !_seenLocal) _notice(v),
      for (final d in planBDays)
        Padding(
          padding: EdgeInsets.fromLTRB(_h, 8, _h, 0),
          child: PlannerNote(
            icon: Icons.umbrella_rounded,
            warning: true,
            title: 'Plan B is on for Day ${d.n}',
            text: d.planB!.note.isNotEmpty ? d.planB!.note : 'The weather route is on. Stops below are the Plan B stops.',
          ),
        ),
      if (today != null && it.days[today - 1].kind == DayKind.ride && v.inRide)
        Padding(
          padding: EdgeInsets.fromLTRB(_h, 8, _h, 0),
          child: DsButton(key: const Key('itin_today'), label: 'Today: Day $today of ${it.days.length}', icon: Icons.today_rounded, onPressed: () => _openRideDay(v, today)),
        ),
      Padding(
        padding: EdgeInsets.fromLTRB(_h, 8, _h, 0),
        child: PlannerNote(
          icon: Icons.offline_pin_rounded,
          title: 'Saved for offline',
          text: '${it.days.length} days, stops and stays${ago.isEmpty ? '' : ' · $ago'}. Download the offline map of the route from Offline maps.',
        ),
      ),
      PlannerSection(padding: EdgeInsets.fromLTRB(_h, 12, _h, 0), bold: bold, icon: Icons.view_day_rounded, title: 'Days · ${PlannerRules.dateRange(it)}'.replaceAll(RegExp(r' · $'), ''), children: [
        for (final d in it.days) ...[
          DayCard(
            itinerary: it,
            day: d,
            bold: bold,
            planBOn: d.planB?.on == true,
            onTap: () => setState(() => _openDay = _openDay == d.n ? null : d.n),
            trailing: v.myDays != null && !PlannerRules.ridesDay(v.myDays, d.n) ? const Padding(padding: EdgeInsets.only(left: 6), child: DsChip('Not riding')) : null,
          ),
          if (_openDay == d.n) _dayStops(v, d),
        ],
      ]),
      if (v.luggage != null) _luggage(v.luggage!, bold),
      // v3.62 owner decision: Plan B is decided by the host or the trip lead. The host switches it in the planner (More);
      // the trip lead (canPlanB without canEdit) switches it here. Everyone riding that day gets one notice.
      if (v.canPlanB && !v.canEdit && it.days.any((d) => d.planB != null))
        PlannerSection(padding: EdgeInsets.fromLTRB(_h, 12, _h, 0), bold: bold, icon: Icons.umbrella_rounded, title: 'Plan B (bad weather)', children: [
          for (final d in it.days.where((d) => d.planB != null))
            DsSwitchRow(
              key: Key('itin_planb_${d.n}'),
              label: 'Day ${d.n}: use Plan B',
              subtitle: d.planB!.note.isEmpty ? 'Decide by ${PlannerRules.clock12(d.planB!.decideBy)} the night before' : d.planB!.note,
              value: d.planB!.on,
              divider: false,
              onChanged: _planBBusy ? null : (on) => _planB(v, d.n, on),
            ),
        ]),
      Padding(
        padding: EdgeInsets.fromLTRB(_h, 12, _h, 0),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          if (v.carry.isNotEmpty && v.role != PlannerRole.none)
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('itin_carry'),
                icon: const Icon(Icons.backpack_outlined),
                label: Text('My carry list · ${v.myReady.requiredDone} of ${v.myReady.requiredTotal}'),
                onPressed: () async {
                  await CarryListSheet.show(context, owner: v.owner, view: v, service: widget.service);
                  if (mounted) await _load();
                },
              ),
            ),
          if (v.someDays && (v.role == PlannerRole.rider || v.role == PlannerRole.interested))
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('itin_days'),
                icon: const Icon(Icons.date_range_rounded),
                label: Text(v.myDays == null ? 'Which days are you riding?' : 'You ride ${PlannerRules.daysLabel(v.myDays)}'),
                onPressed: () => _pickDays(v),
              ),
            ),
          if (v.canEdit)
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('itin_edit'),
                icon: const Icon(Icons.edit_calendar_rounded),
                label: const Text('Edit the days'),
                onPressed: () => MultiDayPlannerScreen.open(context, v.owner).then((_) => _load()),
              ),
            ),
        ]),
      ),
    ]);
  }

  Widget _dayStops(PlannerView v, PlanDay d) {
    final stops = d.activeStops;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!d.isRest) startTile(d),
        for (var i = 0; i < stops.length; i++) StopTile.of(stops[i], last: i == stops.length - 1, hideExact: !v.inRide),
        if (d.stay != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                'Stay: ${d.stay!.area}',
                if (d.stay!.name.isNotEmpty) d.stay!.name,
                if (d.stay!.exactHidden) 'exact place once you are in',
                if (d.stay!.checkIn.isNotEmpty) 'check in ${PlannerRules.clock12(d.stay!.checkIn)}',
                if (d.stay!.costEstimate > 0) 'shared-cost estimate about ${plannerNumber(d.stay!.costEstimate)} per rider, nothing is collected in CoRoute',
              ].join(' · '),
              style: AppText.caption.copyWith(color: AppTheme.text2),
            ),
          ),
      ]),
    );
  }

  Widget _luggage(Luggage l, bool bold) => PlannerSection(padding: EdgeInsets.fromLTRB(_h, 12, _h, 0), bold: bold, icon: Icons.luggage_rounded, title: 'Luggage limits', children: [
        if (l.saddleL > 0) DsListRow(icon: Icons.work_outline_rounded, label: 'Saddle bags', value: 'Up to 2 × ${l.saddleL} L', divider: false),
        if (l.tankL > 0) DsListRow(icon: Icons.inventory_2_outlined, label: 'Tank bag', value: 'Up to ${l.tankL} L', divider: false),
        DsListRow(icon: Icons.backpack_outlined, label: 'Backpack', value: l.backpack.label, divider: false),
        DsListRow(icon: Icons.person_outline_rounded, label: 'Pillion', value: l.pillionBag ? 'One small bag' : 'No bag', divider: false),
        if (l.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.note, style: AppText.caption.copyWith(color: AppTheme.text2))),
      ]);

  Widget _notice(PlannerView v) => Padding(
        padding: EdgeInsets.fromLTRB(_h, 8, _h, 0),
        child: DsCard(
          key: const Key('itin_notice'),
          accent: true,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text('Trip changed', style: AppText.title)),
            if (v.changeNote.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('"${v.changeNote}"', style: AppText.body.copyWith(fontStyle: FontStyle.italic))),
            const SizedBox(height: 6),
            for (final c in v.changes)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.text, style: AppText.label),
                  if (c.from.isNotEmpty || c.to.isNotEmpty)
                    Text([if (c.from.isNotEmpty) c.from, if (c.to.isNotEmpty) c.to].join(' → '), style: AppText.caption.copyWith(color: AppTheme.text2)),
                ]),
              ),
            Text('Your offline copy and calendar update on their own.', style: AppText.caption.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              SizedBox(height: 48, child: FilledButton(key: const Key('itin_keep'), onPressed: () => _keepSeat(v), child: const Text('Keep my seat'))),
              if (widget.onLeave != null && v.role == PlannerRole.rider)
                SizedBox(height: 48, child: OutlinedButton(key: const Key('itin_leave'), onPressed: _leave, child: const Text('Leave the trip'))),
            ]),
          ]),
        ),
      );
}

/// Canvas C: today's ride day. Emergency at the top, the next stop, the day's stops, Open the live ride.
class RideDayView extends StatelessWidget {
  const RideDayView({super.key, required this.view, required this.day, this.onOpenLiveRide, this.clock});
  final PlannerView view;
  final int day;
  final Future<void> Function(int day)? onOpenLiveRide;
  final DateTime Function()? clock;

  /// The first stop whose time is still ahead (or null).
  static PlanStop? nextStop(PlanDay d, DateTime now) {
    final m = now.hour * 60 + now.minute;
    for (final s in d.activeStops) {
      final t = PlannerRules.minutesOf(s.at);
      if (t != null && t >= m) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final it = view.itinerary!;
    final d = it.days[day - 1];
    final now = clock?.call() ?? DateTime.now();
    final next = nextStop(d, now);
    final stops = d.activeStops;
    return PlannerLayout(builder: (context, bold) {
      return Scaffold(
        appBar: AppBar(title: Text(view.title.isEmpty ? 'Riding' : '${view.title} · riding')),
        body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 0), child: HtEmergencyButton(wide: true)),
          PlannerHeader(overline: 'Today · Day $day of ${it.days.length}', title: PlannerRules.titleOf(d), line: d.planB?.on == true ? 'Plan B route is on' : '', bold: bold),
          if (next != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: PlannerNote(
                icon: stopIcon(next.kind),
                title: 'Next: ${next.name}',
                text: [if (next.km > 0) '${next.km} km from the start', if (next.at.isNotEmpty) 'planned ${PlannerRules.clock12(next.at)}'].join(' · '),
              ),
            ),
          PlannerSection(bold: bold, icon: Icons.route_rounded, title: 'Stops today', children: [
            startTile(d),
            for (var i = 0; i < stops.length; i++) StopTile.of(stops[i], next: identical(stops[i], next), last: i == stops.length - 1, hideExact: !view.inRide),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: DsButton(
              key: const Key('rideday_live'),
              label: 'Open the live ride',
              icon: Icons.navigation_rounded,
              onPressed: () async {
                if (onOpenLiveRide != null) return onOpenLiveRide!(day);
                final trip = view.tripId;
                if (trip != null) await TripPageScreen.open(context, trip);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('Each ride day is its own live ride. SOS and crash detection work as on any ride.', style: AppText.caption.copyWith(color: AppTheme.text2)),
          ),
        ]),
      );
    });
  }
}
