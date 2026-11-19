import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../chat/chat_thread_screen.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import '../trip_planner/trip_planner_screen.dart';
import '../weather/route_weather_widgets.dart';
import '../widgets/person.dart';
import 'trip_invite_sheet.dart';
import 'trip_start_sheet.dart';
import 'trip_widgets.dart';

/// v3.64 the trip page (design screens 6 and 8): the lobby of a planned trip. The host invites, edits, changes the
/// time, messages riders, cancels and starts; a rider answers, sets reminders, adds it to the calendar, says they
/// are heading there or running late, and leaves. Opening it never opens the cockpit.
class TripPageScreen extends StatefulWidget {
  final String tripId;
  const TripPageScreen({super.key, required this.tripId});

  static Route<void> route(String tripId) =>
      MaterialPageRoute<void>(builder: (_) => TripPageScreen(tripId: tripId), settings: RouteSettings(name: '/trip/$tripId'));

  static Future<void> open(BuildContext context, String tripId) => Navigator.of(context).push(route(tripId));

  @override
  State<TripPageScreen> createState() => _TripPageScreenState();
}

class _TripPageScreenState extends State<TripPageScreen> {
  bool _busy = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    await context.read<TripPlansService>().loadDetail(widget.tripId);
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _run(Future<TripResult> Function(TripPlansService s) f, {String? ok}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await f(context.read<TripPlansService>());
    if (!mounted) return;
    setState(() => _busy = false);
    await handleTripResult(context, r, okMessage: ok);
  }

  Future<void> _changeTime(TripSummary t) async {
    final at = await pickTripTime(context, current: t.scheduledAt);
    if (at == null || !mounted) return;
    await _run((s) => s.changeTime(t.tripId, at), ok: 'Time changed. Riders were told.');
  }

  Future<void> _rename(TripSummary t) async {
    final ctrl = TextEditingController(text: t.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Trip name'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 60),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == t.name || !mounted) return;
    await _run((s) => s.edit(t.tripId, {'name': name}));
  }

  Future<void> _meetingPoint(TripSummary t, String current) async {
    final ctrl = TextEditingController(text: current);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Meeting point'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 80, decoration: const InputDecoration(hintText: 'For example: petrol pump at the flyover')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (v == null || v == current || !mounted) return;
    await _run((s) => s.edit(t.tripId, {'meetingPoint': v}), ok: 'Meeting point saved. Riders were told.');
  }

  /// v3.64 trip chat: opens the trip's thread; the unread count refreshes when I come back.
  Future<void> _openChat(TripSummary s) async {
    await ChatThreadScreen.open(context, chatId: s.chatId, title: s.name);
    if (mounted) await _load();
  }

  Widget _chatRow(TripSummary s) {
    final badge = TripPlanRules.chatBadge(s.chatUnread);
    final sub = s.chatAccess == TripChatAccess.write
        ? 'Plan the ride with everyone who is going'
        : (s.status == TripStatus.planned || s.status == TripStatus.live ? 'Read only until you say you are going' : 'Read only: the trip is over');
    return DsCard(
      key: const Key('trip_chat'),
      onTap: () => _openChat(s),
      semanticsLabel: 'Trip chat${badge.isEmpty ? '' : ', ${s.chatUnread} new messages'}. $sub',
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        Icon(Icons.forum_rounded, color: AppTheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Trip chat', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(sub, style: AppText.label),
          ]),
        ),
        if (badge.isNotEmpty) ...[TripChatBadge(label: badge), const SizedBox(width: 6)],
        Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
      ]),
    );
  }

  /// v3.64 route editing: the trip planner in edit mode, prefilled with this plan's route. Riders are told.
  Future<void> _editRoute(TripDetail d) async {
    final saved = await Navigator.of(context).push<bool>(TripPlannerScreen.editRoute(d));
    if (saved == true && mounted) await _load();
  }

  Future<void> _cancel(TripSummary t) async {
    final note = await askCancelTrip(context, t);
    if (note == null || !mounted) return;
    setState(() => _busy = true);
    final r = await context.read<TripPlansService>().cancel(t.tripId, note: note);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await handleTripResult(context, r, okMessage: 'Trip cancelled. Riders were told.') && mounted) Navigator.of(context).maybePop();
  }

  Future<void> _message(TripSummary t) async {
    final text = await askTripMessage(context);
    if (text == null || text.trim().isEmpty || !mounted) return;
    await _run((s) => s.message(t.tripId, text), ok: 'Sent to the riders.');
  }

  Future<void> _late(TripSummary t) async {
    final eta = await askLateEta(context);
    if (eta == null || !mounted) return;
    await _run((s) => s.late(t.tripId, eta), ok: 'The group knows you are about $eta min away.');
  }

  /// Join ride: only after the gateway let me in does the cockpit open (Home switches to the Ride tab).
  Future<void> _joinLive(TripSummary t) async {
    setState(() => _busy = true);
    final r = await context.read<TripPlansService>().joinLive(t.tripId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await handleTripResult(context, r) && mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _leave(TripSummary t) async {
    final ok = await confirmAction(context, title: 'Leave ${t.name}?', message: '${t.hostFirstName.isEmpty ? 'The host' : t.hostFirstName} will be told.', confirmLabel: 'Leave trip', destructive: true);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final r = await context.read<TripPlansService>().leave(t.tripId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await handleTripResult(context, r) && mounted) Navigator.of(context).maybePop();
  }

  Future<void> _calendar(TripDetail d) async {
    final ics = TripPlanRules.ics(d.summary, meetingPoint: d.meetingPoint, link: d.summary.joinCode.isEmpty ? '' : tripInviteLink(d.summary.joinCode));
    if (ics.isEmpty) return;
    final bytes = Uint8List.fromList(utf8.encode(ics));
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'text/calendar', name: 'coroute_trip.ics')],
      fileNameOverrides: const ['coroute_trip.ics'],
      subject: d.summary.name,
    ));
  }

  Future<void> _cohost(TripDetail d) async {
    final me = context.read<AuthService>().currentUserId;
    final candidates = [for (final r in d.riders) if (r.rsvp == TripRsvp.going && r.userId != me && r.role != TripRole.host) r];
    if (candidates.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Someone has to say they are going first.'), behavior: SnackBarBehavior.floating));
      return;
    }
    final pick = await showDialog<TripRider>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Make co-host'),
        children: [
          for (final r in candidates)
            SimpleDialogOption(onPressed: () => Navigator.of(ctx).pop(r), child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(r.firstName))),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    await _run((s) => s.makeCohost(d.summary.tripId, pick.userId), ok: '${pick.firstName} can now invite, edit and start the ride.');
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService>();
    final d = svc.detail(widget.tripId);
    final s = d?.summary ?? svc.summary(widget.tripId);
    if (s == null) {
      return Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(title: const Text('Trip')),
        body: _loaded
            ? const EmptyState(icon: Icons.event_busy_rounded, title: 'This trip is not available', message: 'It may have been cancelled, or you are no longer part of it.')
            : const Center(child: CircularProgressIndicator()),
      );
    }
    final now = DateTime.now();
    final acts = TripPlanRules.actionsFor(s, now);
    final host = s.isHostish;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: DsScreenHeader(
              title: s.name,
              subtitle: host ? 'You host' : 'Hosted by ${s.hostFirstName.isEmpty ? 'a rider' : s.hostFirstName}',
              onBack: () => Navigator.of(context).maybePop(),
              trailing: host && acts.isNotEmpty ? _hostMenu(s, d) : null,
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                if (TripPlanRules.timePassed(s, now)) ...[_timePassedCard(s), const SizedBox(height: 12)],
                if (!host && s.myRsvp == TripRsvp.going && s.status == TripStatus.planned) ...[_goingBanner(s), const SizedBox(height: 12)],
                _planCard(s, d),
                if (host && acts.contains(TripAction.invite)) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: DsButton(key: const Key('trip_invite'), label: 'Invite', icon: Icons.person_add_alt_1_rounded, height: 48, onPressed: () => TripInviteSheet.show(context, s))),
                    const SizedBox(width: 8),
                    Expanded(child: DsButton(label: 'Change time', icon: Icons.schedule_rounded, height: 48, tone: DsButtonTone.outline, onPressed: _busy ? null : () => _changeTime(s))),
                  ]),
                ],
                if (acts.contains(TripAction.rsvp)) ...[
                  const SizedBox(height: 12),
                  TripRsvpRow(current: s.myRsvp, busy: _busy, onPick: (r) => _run((x) => x.rsvp(s.tripId, r))),
                ],
                const SizedBox(height: 12),
                _ridersCard(s, d),
                // v3.64 trip chat: one thread for the trip, before, during and after the ride.
                if (s.chatAccess != TripChatAccess.none) ...[const SizedBox(height: 12), _chatRow(s)],
                if (d != null && d.polyline.isNotEmpty && s.scheduledAt != null && s.status == TripStatus.planned)
                  DsCard(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                    child: RouteWeatherPlanCard(
                      polyline: d.polyline,
                      durationS: d.durationS,
                      departAt: DateTime.fromMillisecondsSinceEpoch(s.scheduledAt!),
                      destinationName: s.destinationName,
                    ),
                  ),
                const SizedBox(height: 12),
                DsCard(
                  onTap: () => PreRideChecklistScreen.open(context, userKey: context.read<AuthService>().currentUserId ?? ''),
                  semanticsLabel: 'Pre-ride checklist',
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Icon(Icons.checklist_rounded, color: AppTheme.primary),
                    const SizedBox(width: 12),
                    Expanded(child: Text('Pre-ride checklist', style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
                    Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                  ]),
                ),
                if (s.status == TripStatus.planned && s.imIn && (d?.headingOpen(now) ?? acts.contains(TripAction.heading))) ...[const SizedBox(height: 12), _headingCard(s, svc)],
                if (!host && d != null && acts.contains(TripAction.reminders)) ...[const SizedBox(height: 12), _remindersCard(d)],
                if (!host && (acts.contains(TripAction.late) || acts.contains(TripAction.leave))) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    if (acts.contains(TripAction.late)) Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _late(s), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Running late'))),
                    if (acts.contains(TripAction.late) && acts.contains(TripAction.leave)) const SizedBox(width: 8),
                    if (acts.contains(TripAction.leave))
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : () => _leave(s),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: StatusColors.critical),
                          child: const Text('Leave trip'),
                        ),
                      ),
                  ]),
                ],
              ]),
            ),
          ),
          _bottomBar(s, acts),
        ]),
      ),
    );
  }

  Widget _hostMenu(TripSummary s, TripDetail? d) => PopupMenuButton<String>(
        tooltip: 'More options',
        icon: const Icon(Icons.more_vert_rounded),
        onSelected: (v) {
          switch (v) {
            case 'rename':
              _rename(s);
            case 'meet':
              _meetingPoint(s, d?.meetingPoint ?? '');
            case 'route':
              if (d != null) _editRoute(d);
            case 'message':
              _message(s);
            case 'cohost':
              if (d != null) _cohost(d);
            case 'share':
              shareTripInvite(context, s);
            case 'calendar':
              if (d != null) _calendar(d);
            case 'draft':
              _run((x) => x.changeTime(s.tripId, null), ok: 'Saved as a draft.');
            case 'cancel':
              _cancel(s);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'rename', child: Text('Rename')),
          const PopupMenuItem(value: 'meet', child: Text('Meeting point')),
          if (d != null && s.status == TripStatus.planned) const PopupMenuItem(value: 'route', child: Text('Edit route')),
          const PopupMenuItem(value: 'message', child: Text('Message riders')),
          if (s.myRole == TripRole.host) const PopupMenuItem(value: 'cohost', child: Text('Make co-host')),
          if (s.joinCode.isNotEmpty) const PopupMenuItem(value: 'share', child: Text('Share invite link')),
          if (s.scheduledAt != null) const PopupMenuItem(value: 'calendar', child: Text('Add to calendar')),
          if (s.scheduledAt != null && s.counts.going == 0 && s.counts.invited == 0) const PopupMenuItem(value: 'draft', child: Text('Remove the date')),
          const PopupMenuItem(value: 'cancel', child: Text('Cancel trip')),
        ],
      );

  Widget _timePassedCard(TripSummary s) => DsCard(
        warning: true,
        key: const Key('trip_time_passed'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Planned for ${TripPlanRules.whenLabel(s.scheduledAt)}', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('That time has passed. What would you like to do?', style: AppText.label),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(onPressed: () => TripStartSheet.show(context, s), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)), child: const Text('Start now'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: () => _changeTime(s), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)), child: const Text('New time'))),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _cancel(s),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: StatusColors.critical),
                child: const Text('Cancel'),
              ),
            ),
          ]),
        ]),
      );

  Widget _goingBanner(TripSummary s) => DsCard(
        tinted: true,
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(Icons.check_circle_rounded, color: AppTheme.success),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('You are going', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              Text('${TripPlanRules.whenLabel(s.scheduledAt)} · ${TripPlanRules.chip(s, DateTime.now()).toLowerCase()}', style: AppText.label),
            ]),
          ),
        ]),
      );

  Widget _planCard(TripSummary s, TripDetail? d) {
    String line(String a, String b) => b.isEmpty ? '' : '$a $b';
    final rows = <(String, String)>[
      ('When', TripPlanRules.whenLabel(s.scheduledAt)),
      ('Route', [s.startName, s.destinationName].where((x) => x.isNotEmpty).join(' to ') + (s.roundTrip ? ' and back' : '')),
      if (s.distanceKm > 0) ('Distance', '${s.distanceKm.round()} km'),
      if ((d?.meetingPoint ?? '').isNotEmpty) ('Meet at', d!.meetingPoint),
      if ((d?.stops ?? const []).isNotEmpty) ('Stops', d!.stops.join(', ')),
      if ((d?.speedLimitKmh ?? 0) > 0) ('Pace', 'Up to ${d!.speedLimitKmh} km/h'),
    ];
    return DsCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        DsChip(TripPlanRules.chip(s, DateTime.now()), warning: s.status == TripStatus.live),
        const SizedBox(height: 8),
        for (final r in rows)
          if (r.$2.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 84, child: Text(r.$1, style: AppText.label)),
                Expanded(child: Text(r.$2, style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
              ]),
            ),
        if ((d?.note ?? '').isNotEmpty) ...[const SizedBox(height: 6), Text(line('Note:', d!.note), style: AppText.label)],
      ]),
    );
  }

  Widget _ridersCard(TripSummary s, TripDetail? d) {
    final c = s.counts;
    final riders = d?.riders ?? const <TripRider>[];
    // v3.64 profiles everywhere: each rider with their picture; a tap opens their profile (shared trip = allowed).
    String sub(TripRider x) => [
          if (x.role == TripRole.host) 'Host' else if (x.role == TripRole.cohost) 'Co-host',
          if (x.heading) 'on the way',
          if (x.lateEtaMin != null) '${x.lateEtaMin} min late',
        ].join(' · ');

    return DsCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Riders', style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
          if (s.riderLimit > 0) Text('limit ${s.riderLimit}', style: AppText.caption),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          DsChip('Going ${c.going}'),
          DsChip('Maybe ${c.maybe}'),
          DsChip('Invited ${c.invited}'),
          DsChip("Can't go ${c.declined}"),
        ]),
        for (final r in const [TripRsvp.going, TripRsvp.maybe, TripRsvp.invited])
          if (riders.any((x) => x.rsvp == r)) ...[
            const SizedBox(height: 10),
            Text(switch (r) { TripRsvp.going => 'Going', TripRsvp.maybe => 'Maybe', _ => 'Invited' }, style: AppText.caption.copyWith(color: AppTheme.text2, fontWeight: FontWeight.w700)),
            for (final x in riders.where((x) => x.rsvp == r).take(30))
              PersonTile(key: ValueKey('trip_rider_${x.userId}'), person: x.person, subtitle: sub(x), avatarSize: 40, tripId: s.tripId),
          ],
      ]),
    );
  }

  Widget _headingCard(TripSummary s, TripPlansService svc) {
    final on = svc.isHeading(s.tripId);
    return DsCard(
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      child: DsSwitchRow(
        key: const Key('trip_heading_switch'),
        label: 'Heading to the meeting point',
        subtitle: on ? 'The group sees where you are until the ride starts.' : 'Shares your position with riders going, until Start.',
        value: on,
        divider: false,
        onChanged: _busy ? null : (v) => _run((x) => x.setHeading(s.tripId, v)),
      ),
    );
  }

  Widget _remindersCard(TripDetail d) {
    final p = d.prefs;
    final id = d.summary.tripId;
    return DsCard(
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      child: Column(children: [
        DsSwitchRow(label: 'Remind me the evening before', value: p.remindEve, onChanged: (v) => _run((x) => x.setPrefs(id, p.copyWith(remindEve: v)))),
        DsSwitchRow(label: 'Remind me 1 hour before', value: p.remind1h, onChanged: (v) => _run((x) => x.setPrefs(id, p.copyWith(remind1h: v)))),
        DsSwitchRow(label: 'Mute updates for this trip', subtitle: 'Ride started and cancellations still come.', value: p.muted, divider: d.summary.scheduledAt != null, onChanged: (v) => _run((x) => x.setPrefs(id, p.copyWith(muted: v)))),
        if (d.summary.scheduledAt != null)
          SizedBox(
            width: double.infinity,
            child: TextButton(onPressed: () => _calendar(d), style: TextButton.styleFrom(alignment: Alignment.centerLeft, minimumSize: const Size.fromHeight(48)), child: const Text('Add to calendar')),
          ),
      ]),
    );
  }

  Widget _bottomBar(TripSummary s, Set<TripAction> acts) {
    Widget bar(Widget child, [String? hint]) => Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            child,
            if (hint != null) ...[const SizedBox(height: 6), Text(hint, style: AppText.caption, textAlign: TextAlign.center)],
          ]),
        );
    if (acts.contains(TripAction.start)) {
      return bar(DsButton(key: const Key('trip_start'), label: 'Start ride', icon: Icons.play_arrow_rounded, onPressed: _busy ? null : () => TripStartSheet.show(context, s)),
          'Works any time. Riders get a Ride started alert.');
    }
    if (acts.contains(TripAction.joinLive)) {
      return bar(DsButton(
        key: const Key('trip_join_live'),
        label: 'Join ride',
        icon: Icons.two_wheeler_rounded,
        loading: _busy,
        onPressed: _busy ? null : () => _joinLive(s),
      ), 'Location sharing and crash detection start when you join.');
    }
    if (s.status == TripStatus.planned && s.imIn && !s.isHostish) {
      return bar(Container(
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppTheme.soft, borderRadius: BorderRadius.circular(14)),
        child: Text('Waiting for ${s.hostFirstName.isEmpty ? 'the host' : s.hostFirstName} to start the ride', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
      ));
    }
    return const SizedBox.shrink();
  }
}
