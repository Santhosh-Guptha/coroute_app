import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../club_rides/club_ride_widgets.dart' show ClubRideLayout;
import 'pillion_widgets.dart';

// v3.62 pillion seats: the host's Pillions tab (canvas Pillion_Seats_Bold 7). Riders say yes to their own pillions;
// the host sees every pair, can remove anyone, sees free seats, pillions without a seat and ride buddies, and ticks
// ride-day check-in (a bike is "here" when both on it ticked). No phone numbers, e-mails or medical details here.

class HostPillionsScreen extends StatefulWidget {
  const HostPillionsScreen({super.key, required this.crewId, required this.rideId, this.rideTitle = '', this.service});
  final String crewId;
  final String rideId;
  final String rideTitle;
  final PillionSeatsService? service;

  static Future<void> open(BuildContext context, String crewId, String rideId, {String rideTitle = ''}) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => HostPillionsScreen(crewId: crewId, rideId: rideId, rideTitle: rideTitle),
        settings: RouteSettings(name: '/club-ride/$rideId/pillions'),
      ));

  @override
  State<HostPillionsScreen> createState() => _HostPillionsScreenState();
}

class _HostPillionsScreenState extends State<HostPillionsScreen> {
  HostPillions? _view;
  bool _loading = true;
  String? _error;
  bool _busy = false;

  PillionSeatsService get _svc => widget.service ?? PillionSeatsService.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final v = await _svc.hostView(widget.crewId, widget.rideId);
      if (!mounted) return;
      setState(() {
        _view = v;
        _error = v == null ? 'Pillion seats are off right now.' : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 403 ? 'Only the host and the crew admins see this.' : 'Could not load the pillions. Try again.';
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

  Future<void> _run(Future<SeatResult> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await call();
    if (!mounted) return;
    setState(() => _busy = false);
    final text = r.ok ? done : r.error;
    if (text != null) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
    if (r.ok) await _load();
  }

  Future<void> _remove(SeatPair p) async {
    final ok = await confirmAction(
      context,
      title: 'Split ${p.riderName} + ${p.pillionName}?',
      message: 'Both are told at once and both stay on the ride: ${p.pillionName} can ask for another seat. To take someone off the ride, use Remove in the roster.',
      confirmLabel: 'Split the pair',
      destructive: true,
    );
    if (ok && mounted) await _run(() => _svc.removePair(widget.crewId, widget.rideId, p.pairId), done: 'The pair is split. Both were told.');
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: _loading && v == null
            ? const Center(child: CircularProgressIndicator())
            : v == null
                ? EmptyState(icon: Icons.people_alt_outlined, title: _error ?? 'Pillion seats are off right now.', primaryLabel: 'Try again', onPrimary: _load, secondaryLabel: 'Back', onSecondary: () => Navigator.of(context).maybePop())
                : ClubRideLayout(builder: (ctx, bold) => _page(ctx, v, bold)),
      ),
    );
  }

  Widget _page(BuildContext context, HostPillions v, bool bold) {
    final c = v.counts;
    final yes = v.pairs.where((p) => p.yes).toList();
    final asked = v.pairs.where((p) => p.status == 'ASKED').toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        DsScreenHeader(title: 'Pillions', subtitle: widget.rideTitle.isEmpty ? null : widget.rideTitle, subtitleMaxLines: 2, onBack: () => Navigator.of(context).maybePop()),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          // v3.62 QA: both chips count the same way as the roster header (host not counted).
          if (c.bikesIn >= 0 && c.bikesMax > 0)
            DsChip('${c.bikesIn} of ${c.bikesMax} bike seats taken')
          else
            DsChip('${c.riders} ${c.riders == 1 ? 'bike' : 'bikes'}${c.bikesMax > 0 ? ' of ${c.bikesMax}' : ''}'),
          if (c.peopleMax > 0) DsChip('${c.people} of ${c.peopleMax} places taken'),
          DsChip('${c.seatsFree} ${c.seatsFree == 1 ? 'seat' : 'seats'} free'),
          DsChip('${c.looking} looking'),
        ]),
        const SizedBox(height: 8),
        const PillionInfoLine('Riders say yes to their own pillions. You see every pair, can split one, and can still remove anyone from the ride in the roster.'),
        if (v.people > 0 && v.checkinOpen) PillionInfoLine('Ride-day check-in: ${v.checkinLine}', icon: Icons.how_to_reg_outlined),
        ...pillionSection(bold, Icons.people_alt_rounded, yes.isEmpty ? 'Pairs' : 'Pairs (${yes.length})', [
          if (yes.isEmpty) const PillionInfoLine('No pillion is riding along yet.'),
          for (final p in yes) _pairRow(v, p),
        ]),
        if (asked.isNotEmpty)
          ...pillionSection(bold, Icons.hourglass_top_rounded, 'Waiting for an answer', [
            for (final p in asked) PillionInfoLine(p.fromPillion ? '${p.pillionName} asked ${p.riderName}' : '${p.riderName} offered a seat to ${p.pillionName}', icon: Icons.hourglass_top_rounded),
          ]),
        if (v.freeSeats.isNotEmpty) ...pillionSection(bold, Icons.event_seat_outlined, 'Pillion seat free', [for (final s in v.freeSeats) PillionInfoLine(s.$2, icon: Icons.event_seat_outlined)]),
        if (v.looking.isNotEmpty || v.noSeat.isNotEmpty)
          ...pillionSection(bold, Icons.person_search_outlined, 'Pillions without a seat yet', [
            for (final l in v.looking) PillionInfoLine(l.$3.isEmpty ? '${l.$2}: looking for a seat' : '${l.$2}: looking for a seat near ${l.$3}', icon: Icons.person_search_outlined),
            for (final n in v.noSeat.where((n) => !v.looking.any((l) => l.$1 == n.$1))) PillionInfoLine('${n.$2}: no seat yet', icon: Icons.person_outline_rounded),
          ]),
        if (v.buddies.isNotEmpty)
          ...pillionSection(bold, Icons.handshake_outlined, 'Ride buddies', [
            for (final b in v.buddies) PillionInfoLine(b.$1 == 'YES' ? '${b.$3} rides near ${b.$2}' : '${b.$2} asked ${b.$3}', icon: Icons.handshake_outlined),
          ]),
        const SizedBox(height: 12),
        const PillionInfoLine('No phone numbers, e-mails or medical details here. Pairs talk in the ride chat.', icon: Icons.lock_outline_rounded),
      ]),
    );
  }

  Widget _pairRow(HostPillions v, SeatPair p) {
    final here = v.pairHere(p);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const DsChip('TWO-UP'),
          const SizedBox(width: 8),
          Expanded(child: Text('${p.riderName} + ${p.pillionName}', key: Key('ps_host_pair_${p.pairId}'), style: AppText.title.copyWith(fontSize: 16))),
        ]),
        if (p.pickupArea.isNotEmpty || p.pickupSpot.isNotEmpty)
          PillionInfoLine(p.pickupSpot.isNotEmpty ? 'Pickup: ${p.pickupSpot}${p.pickupTime.isNotEmpty ? ' at ${p.pickupTime}' : ''}' : 'Pickup near ${p.pickupArea}', icon: Icons.place_outlined),
        if (p.tickBadges.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: PillionBadges(p.tickBadges)),
        if (p.lateLine != null) PillionInfoLine('${p.pillionName}: ${LateLine.values.where((l) => l.id == p.lateLine).firstOrNull?.label ?? p.lateLine}', icon: Icons.schedule_rounded, warning: true),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (id, name) in [if (v.checkinOpen) ...[(p.riderId, p.riderName), (p.pillionId, p.pillionName)]])
            FilterChip(
              key: Key('ps_host_here_$id'),
              label: Text(v.here.contains(id) ? '$name here' : '$name not here yet'),
              selected: v.here.contains(id),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: _busy ? null : (on) => _run(() => _svc.checkIn(widget.crewId, widget.rideId, userId: id, here: on)),
            ),
          DsButton(key: Key('ps_host_remove_${p.pairId}'), label: 'Split the pair', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _remove(p)),
        ]),
        if (here) const PillionInfoLine('Both here.', icon: Icons.check_circle_outline_rounded),
      ]),
    );
  }
}
