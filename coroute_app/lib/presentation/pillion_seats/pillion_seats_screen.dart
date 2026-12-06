import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../club_rides/club_ride_widgets.dart' show ClubRideLayout;
import 'pillion_sheets.dart';
import 'pillion_widgets.dart';

// v3.62 pillion seats (owner, 6 Dec 2026; canvases Pillion_Seats_* and Pillion_Scenarios*): one screen per ride for
// everything about seats before the ride: how I am coming, requests waiting for my answer, my pair (exact pickup only
// after a yes, ride-day lines, cancel, check-in, thanks), free seats with the ask sheet, "Looking for a seat", riders
// looking (for riders with a free seat) and the beginner ride buddy. The bike's rider says yes or no; the host sees
// every pair (HostPillionsScreen). Pairs talk in the ride chat; phone numbers are never shared.

class PillionSeatsScreen extends StatefulWidget {
  const PillionSeatsScreen({super.key, required this.crewId, required this.rideId, this.rideTitle = '', this.service});
  final String crewId;
  final String rideId;
  final String rideTitle;

  /// Tests pass a service; the app uses PillionSeatsService.of(ApiClient).
  final PillionSeatsService? service;

  static Future<void> open(BuildContext context, String crewId, String rideId, {String rideTitle = ''}) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PillionSeatsScreen(crewId: crewId, rideId: rideId, rideTitle: rideTitle),
        settings: RouteSettings(name: '/club-ride/$rideId/seats'),
      ));

  @override
  State<PillionSeatsScreen> createState() => _PillionSeatsScreenState();
}

class _PillionSeatsScreenState extends State<PillionSeatsScreen> {
  SeatsView? _view;
  bool _loading = true;
  String? _error;
  bool _busy = false;
  String? _busyKey;
  bool _buddyOptIn = false;
  bool _buddyCanOffer = false;

  PillionSeatsService get _svc => widget.service ?? PillionSeatsService.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final v = await _svc.seats(widget.crewId, widget.rideId);
      final pref = await _svc.buddyPref();
      if (!mounted) return;
      setState(() {
        _view = v;
        _error = v == null ? 'Pillion seats are off right now.' : null;
        _buddyOptIn = pref.$1;
        _buddyCanOffer = pref.$2;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 404 ? 'This ride is not open to you, or it was removed.' : 'Could not load the seats. Try again.';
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

  Future<void> _run(String key, Future<SeatResult> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyKey = key;
    });
    final r = await call();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _busyKey = null;
    });
    if (!r.ok) {
      _say(r.error!);
      return;
    }
    if (done != null) _say(done);
    await _load();
  }

  // ------------------------------------------------------------------ actions
  Future<void> _changeMode(SeatsView v) async {
    final m = await HowComingSheet.show(context, current: v.mode, subtitle: widget.rideTitle, allowPillion: !v.inRide || v.mode == ComingMode.pillion);
    if (m == null || !mounted) return;
    await _applyMode(v, m);
  }

  Future<void> _applyMode(SeatsView v, ComingMode m) async {
    if (m == ComingMode.offer || m == ComingMode.ownPillion) {
      final r = await OfferSeatSheet.show(context, initial: v.offer, adultKnown: v.adult, ownPillion: m == ComingMode.ownPillion);
      if (r == null || !mounted) return;
      await _run('mode', () => _svc.setMode(widget.crewId, widget.rideId, m, offer: r.offer, adult: r.adult), done: m == ComingMode.offer ? 'Your seat shows as free on this ride.' : 'Saved.');
      return;
    }
    if (v.offersSeat && v.myBikePair(v.meId) != null) {
      final ok = await confirmAction(context, title: 'Take your seat back?', message: 'Your pillion is told at once and sees other free seats.', confirmLabel: 'Take it back', destructive: true);
      if (!ok || !mounted) return;
    }
    await _run('mode', () => _svc.setMode(widget.crewId, widget.rideId, m), done: m == ComingMode.pillion ? 'Pick a free seat below, or tell the ride you are looking.' : 'Saved.');
  }

  Future<void> _ask(SeatsView v, SeatPerson p) async {
    final r = await AskSeatSheet.show(context, p, adultKnown: v.adult);
    if (r == null || !mounted) return;
    await _run('ask_${p.userId}', () => _svc.ask(widget.crewId, widget.rideId, p.userId, r.checks, spareHelmet: r.spareHelmet, note: r.note), done: 'Asked. ${p.name} decides.');
  }

  Future<void> _decide(SeatsView v, SeatPair p, bool yes) async {
    final other = p.fromPillion ? p.pillionName : p.riderName;
    await _run('decide_${p.pairId}', () => _svc.decide(widget.crewId, widget.rideId, p.pairId, yes: yes, adult: yes && !v.adult), done: yes ? '$other rides with you. Talk in the ride chat.' : 'Sent. $other sees other free seats.');
  }

  Future<void> _cancel(SeatsView v, SeatPair p) async {
    final asPillion = p.pillionId == v.meId;
    final other = asPillion ? p.riderName : p.pillionName;
    final ok = await confirmAction(
      context,
      title: p.yes ? 'Cancel this seat?' : 'Cancel the request?',
      message: asPillion ? '$other is told at once. You stay on the ride and can ask for another seat; to leave the ride, use Leave on the ride page.' : '$other is told at once, stays on the ride and sees other free seats.',
      confirmLabel: 'Cancel seat',
      destructive: true,
    );
    if (ok && mounted) await _run('cancel_${p.pairId}', () => _svc.cancel(widget.crewId, widget.rideId, p.pairId), done: 'Cancelled. $other was told.');
  }

  Future<void> _looking(SeatsView v) async {
    if (v.lookingOn) {
      await _run('looking', () => _svc.looking(widget.crewId, widget.rideId, on: false), done: 'You are no longer looking.');
      return;
    }
    final r = await LookingSheet.show(context, area: v.lookingArea);
    if (r == null || !mounted) return;
    await _run('looking', () => _svc.looking(widget.crewId, widget.rideId, on: true, area: r.$1, gear: r.$2), done: 'Riders with a free seat can now offer you one.');
  }

  Future<void> _kudos(SeatsView v, String userId, String name) async {
    final tags = await KudosSheet.show(context, name, v.kudosTags);
    if (tags == null || !mounted) return;
    await _run('kudos_$userId', () => _svc.kudos(widget.crewId, widget.rideId, userId, tags), done: 'Thanks sent to $name.');
  }

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final v = _view;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: _loading && v == null
            ? const Center(child: CircularProgressIndicator())
            : v == null
                ? EmptyState(icon: Icons.event_seat_outlined, title: _error ?? 'Pillion seats are off right now.', primaryLabel: 'Try again', onPrimary: _load, secondaryLabel: 'Back', onSecondary: () => Navigator.of(context).maybePop())
                : ClubRideLayout(builder: (ctx, bold) => _page(ctx, v, bold)),
      ),
    );
  }

  Widget _page(BuildContext context, SeatsView v, bool bold) {
    final me = v.meId;
    final waiting = v.waitingForMe(me);
    final asPillion = v.myPillionPair(me);
    final myBike = v.myBikePair(me);
    final myOpenAsks = v.pairs.where((p) => p.status == 'ASKED' && p.deciderId != me).toList();
    final pastPairs = v.pairs.where((p) => !p.open && p.status != 'ASKED').toList();
    final showFree = v.mode == ComingMode.pillion && asPillion == null;
    final free = PillionRules.sorted(v.free);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        DsScreenHeader(title: 'Pillion seats', subtitle: widget.rideTitle.isEmpty ? null : widget.rideTitle, subtitleMaxLines: 2, onBack: () => Navigator.of(context).maybePop()),
        const SizedBox(height: 12),
        if (!v.on)
          const PillionInfoLine('This ride has no pillion seats. The host can turn them on.')
        else
          PillionSeatsLine(counts: v.counts),
        if (v.on) ...[
          ...pillionSection(bold, Icons.two_wheeler_rounded, 'How you are coming', [_modeRow(v)]),
          if (waiting.isNotEmpty) ...pillionSection(bold, Icons.mark_email_unread_outlined, waiting.length == 1 ? 'Waiting for your answer' : 'Waiting for your answer (${waiting.length})', [for (final p in waiting) _requestCard(v, p)]),
          if (asPillion != null) ...pillionSection(bold, Icons.event_seat_rounded, asPillion.yes ? 'Your seat' : 'Your request', [_pairCard(v, asPillion, asPillion: true)]),
          if (myBike != null) ...pillionSection(bold, Icons.people_alt_rounded, 'Your pillion', [_pairCard(v, myBike, asPillion: false)]),
          for (final p in myOpenAsks.where((p) => p != asPillion && p.riderId == me)) ...pillionSection(bold, Icons.outgoing_mail, 'Your offer', [_pairCard(v, p, asPillion: false)]),
          if (showFree) ...pillionSection(bold, Icons.event_seat_outlined, 'Free pillion seats', [
            if (free.isEmpty)
              const PillionInfoLine('No free seat you can ask for yet. Tell the ride you are looking: riders with a free seat can offer you one.')
            else ...[
              Text('${free.length} free ${free.length == 1 ? 'seat' : 'seats'} you can ask for. Friends and riders you know first.', style: AppText.body.copyWith(color: AppTheme.text2)),
              for (final p in free)
                SeatPersonCard(
                  person: p,
                  actionLabel: p.myAsk == 'ASKED' ? 'Asked' : 'Ask for this seat',
                  busy: _busyKey == 'ask_${p.userId}',
                  onAction: p.myAsk == 'ASKED' || _busy ? null : () => _ask(v, p),
                ),
            ],
            const SizedBox(height: 8),
            DsButton(
              key: const Key('ps_looking'),
              label: v.lookingOn ? 'Stop looking for a seat' : 'I am looking for a seat',
              tone: DsButtonTone.outline,
              height: 48,
              loading: _busyKey == 'looking',
              onPressed: _busy ? null : () => _looking(v),
            ),
            if (v.lookingOn && v.lookingArea.isNotEmpty) PillionInfoLine('Looking near ${v.lookingArea}. Riders with a free seat can offer you one.'),
          ]),
          if (v.looking.isNotEmpty && v.offersSeat && myBike == null)
            ...pillionSection(bold, Icons.person_search_outlined, 'Looking for a seat', [
              for (final p in v.looking)
                SeatPersonCard(
                  person: p,
                  showHelmet: false,
                  actionLabel: 'Offer my seat',
                  busy: _busyKey == 'offer_${p.userId}',
                  onAction: _busy ? null : () => _run('offer_${p.userId}', () => _svc.offerTo(widget.crewId, widget.rideId, p.userId), done: 'Offered. ${p.name} decides.'),
                ),
            ]),
          if (v.buddies.isNotEmpty || v.buddyAsks.isNotEmpty || _buddyCanOffer) ...pillionSection(bold, Icons.handshake_outlined, 'Ride buddy', _buddyRows(v)),
          if (pastPairs.isNotEmpty) ...pillionSection(bold, Icons.history_rounded, 'Earlier', [for (final p in pastPairs) _pastLine(v, p)]),
          const SizedBox(height: 12),
          const PillionInfoLine('Pairs talk in the ride chat. Phone numbers are never shared. The exact pickup spot shows only after a yes.', icon: Icons.lock_outline_rounded),
          const PillionInfoLine("Your own SOS stays yours on the pillion seat: it always goes from your phone.", icon: Icons.sos_outlined),
        ],
      ]),
    );
  }

  Widget _modeRow(SeatsView v) {
    final m = v.mode;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(m?.label ?? 'Not picked yet', key: const Key('ps_mode_label'), style: AppText.title.copyWith(fontSize: 16)),
      if (m != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(m.hint, style: AppText.body.copyWith(color: AppTheme.text2))),
      if (v.offersSeat && v.offer != null) ...[
        const SizedBox(height: 6),
        Text([v.offer!.spareHelmet ? 'Spare helmet' : 'No spare helmet', if (v.offer!.pickupArea.isNotEmpty) 'pickup ${v.offer!.pickupArea}', v.offer!.who.label].join(' · '), style: AppText.body.copyWith(color: AppTheme.text2)),
      ],
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        DsButton(key: const Key('ps_mode_change'), label: m == null ? 'Pick' : 'Change', tone: DsButtonTone.outline, height: 48, loading: _busyKey == 'mode', onPressed: _busy ? null : () => _changeMode(v)),
        if (v.offersSeat)
          DsButton(key: const Key('ps_offer_edit'), label: 'Edit my seat', tone: DsButtonTone.outline, height: 48, onPressed: _busy || v.mode == null ? null : () => _applyMode(v, v.mode!)),
      ]),
    ]);
  }

  Widget _requestCard(SeatsView v, SeatPair p) {
    final fromPillion = p.fromPillion;
    final name = fromPillion ? p.pillionName : p.riderName;
    final head = fromPillion ? '$name asks for your pillion seat' : '$name offers you their pillion seat';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DsCard(
        accent: true,
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(head, style: AppText.title.copyWith(fontSize: 16)),
          if (p.pickupArea.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Pickup on the way: ${p.pickupArea}', style: AppText.body.copyWith(color: AppTheme.text2))),
          if (fromPillion) ...[const SizedBox(height: 8), PillionBadges(p.tickBadges)],
          if (p.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('"${p.note}"', style: AppText.body)),
          const SizedBox(height: 10),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
          FitRow(gap: 8, runGap: 8, children: [
            DsButton(key: Key('ps_no_${p.pairId}'), label: 'Not this time', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _decide(v, p, false)),
            DsButton(key: Key('ps_yes_${p.pairId}'), label: 'Say yes', height: 48, loading: _busyKey == 'decide_${p.pairId}', onPressed: _busy ? null : () => _decide(v, p, true)),
          ]),
          if (fromPillion) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Saying no sends a kind line; $name never sees why.', style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]),
      ),
    );
  }

  Widget _pairCard(SeatsView v, SeatPair p, {required bool asPillion}) {
    final other = asPillion ? p.riderName : p.pillionName;
    final otherId = asPillion ? p.riderId : p.pillionId;
    final status = switch (p.status) {
      'YES' => asPillion ? 'You ride pillion with $other' : '$other rides pillion with you',
      'ASKED' => p.deciderId == v.meId ? 'Waiting for your answer' : 'Waiting for $other to answer',
      _ => p.status,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(status, key: Key('ps_pair_${p.pairId}'), style: AppText.title.copyWith(fontSize: 16)),
      if (p.yes && p.pickupSpot.isNotEmpty) PillionInfoLine('Pickup: ${p.pickupSpot}${p.pickupTime.isNotEmpty ? ' at ${p.pickupTime}' : ''}', icon: Icons.place_outlined),
      if (p.yes && p.pickupSpot.isEmpty) PillionInfoLine(p.pickupArea.isEmpty ? 'Agree the pickup in the ride chat.' : 'Pickup near ${p.pickupArea}. Agree the exact spot in the ride chat.', icon: Icons.place_outlined),
      if (!p.yes && p.pickupArea.isNotEmpty) PillionInfoLine('Pickup near ${p.pickupArea}. The exact spot comes after a yes.', icon: Icons.place_outlined),
      if (p.yes) PillionInfoLine(p.spareHelmet ? 'Uses the spare helmet' : 'The pillion brings their own helmet', icon: Icons.sports_motorsports_outlined),
      if (p.lateLine != null) PillionInfoLine('${asPillion ? 'You told $other' : '$other says'}: ${LateLine.values.where((l) => l.id == p.lateLine).firstOrNull?.label ?? p.lateLine}', icon: Icons.schedule_rounded, warning: true),
      if (p.yes) PillionInfoLine('You are seated together automatically when the ride starts.', icon: Icons.play_circle_outline_rounded),
      if (p.yes && !asPillion) const PillionInfoLine('${FuelSplitSuggestion.note} ${FuelSplitSuggestion.footer}', icon: Icons.local_gas_station_outlined),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (p.yes && asPillion && v.rideDay)
          for (final l in LateLine.values)
            DsButton(key: Key('ps_late_${l.id}'), label: l.label, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _run('late', () => _svc.late(widget.crewId, widget.rideId, p.pairId, l), done: '$other was told.')),
        if (p.yes && v.rideDay)
          DsButton(key: const Key('ps_checkin'), label: 'I am here', icon: Icons.check_circle_outline_rounded, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _run('checkin', () => _svc.checkIn(widget.crewId, widget.rideId), done: 'Checked in.')),
        if (p.yes && !asPillion && v.rideDay)
          DsButton(
            key: const Key('ps_noshow'),
            label: '$other did not come',
            tone: DsButtonTone.outline,
            height: 48,
            onPressed: _busy
                ? null
                : () async {
                    final ok = await confirmAction(context, title: 'Mark as not come?', message: 'Only on ride day, at the pickup. Nobody is banned: after two in three months they get a reminder the night before.', confirmLabel: 'Mark it');
                    if (ok && mounted) await _run('noshow', () => _svc.noShow(widget.crewId, widget.rideId, p.pairId), done: 'Noted. Ride safe.');
                  },
          ),
        if (p.yes && v.afterStart && otherId.isNotEmpty && v.kudosTags.isNotEmpty)
          DsButton(key: const Key('ps_kudos'), label: 'Thank $other', icon: Icons.favorite_outline_rounded, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _kudos(v, otherId, other)),
        DsButton(key: Key('ps_cancel_${p.pairId}'), label: p.yes ? 'Cancel seat' : 'Cancel request', tone: DsButtonTone.outline, height: 48, loading: _busyKey == 'cancel_${p.pairId}', onPressed: _busy ? null : () => _cancel(v, p)),
      ]),
    ]);
  }

  Widget _pastLine(SeatsView v, SeatPair p) {
    final asPillion = p.pillionId == v.meId;
    final other = asPillion ? p.riderName : p.pillionName;
    final text = switch (p.status) {
      'NO' => asPillion ? '$other could not take you this time.' : 'You said not this time to $other.',
      'CANCELLED' => 'The seat with $other was cancelled.',
      'REMOVED' => 'The host took the pair with $other off the ride.',
      'NO_SHOW' => asPillion ? 'Marked as not come for $other.' : '$other did not come.',
      _ => '',
    };
    return text.isEmpty ? const SizedBox.shrink() : PillionInfoLine(text, icon: Icons.history_rounded);
  }

  List<Widget> _buddyRows(SeatsView v) => [
        if (v.buddies.isNotEmpty) ...[
          Text('New to group rides? A Road captain on this ride can ride near you and help at the stops.', style: AppText.body.copyWith(color: AppTheme.text2)),
          for (final b in v.buddies)
            SeatPersonCard(
              person: b,
              showHelmet: false,
              actionLabel: b.myAsk == 'YES' ? 'Rides near you' : (b.myAsk == 'ASKED' ? 'Asked' : 'Ask to ride near me'),
              busy: _busyKey == 'buddy_${b.userId}',
              onAction: b.myAsk != null || _busy ? null : () => _run('buddy_${b.userId}', () => _svc.askBuddy(widget.crewId, widget.rideId, b.userId), done: 'Asked. ${b.name} decides.'),
            ),
        ],
        for (final b in v.buddyAsks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: DsCard(
              accent: true,
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${b.name} is new to group rides and asks you to ride near them', style: AppText.title.copyWith(fontSize: 16)),
                const SizedBox(height: 10),
                // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
                FitRow(gap: 8, runGap: 8, children: [
                  DsButton(key: Key('ps_buddy_no_${b.userId}'), label: 'Not this time', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _run('bd', () => _svc.buddyDecide(widget.crewId, widget.rideId, b.userId, yes: false), done: 'Sent.')),
                  DsButton(key: Key('ps_buddy_yes_${b.userId}'), label: 'Say yes', height: 48, onPressed: _busy ? null : () => _run('bd', () => _svc.buddyDecide(widget.crewId, widget.rideId, b.userId, yes: true), done: 'Thanks. ${b.name} was told.')),
                ]),
              ]),
            ),
          ),
        if (_buddyCanOffer)
          DsSwitchRow(
            key: const Key('ps_buddy_optin'),
            label: 'Be a ride buddy',
            subtitle: 'New riders on your rides can ask you to ride near them. You say yes or no each time.',
            value: _buddyOptIn,
            onChanged: (on) => _busy ? null : _run('buddy_pref', () => _svc.setBuddyPref(on)),
          ),
      ];
}
