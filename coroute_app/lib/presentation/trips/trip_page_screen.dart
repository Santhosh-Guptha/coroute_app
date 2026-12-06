import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/ride_kind.dart';
import '../../domain/trips/trip_checklist.dart';
import '../../domain/trips/trip_plan.dart';
import '../../domain/trips/trips_v362.dart'; // v3.62 wave 3
import '../chat/chat_thread_screen.dart';
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_trips_v362/trips_v362_screens.dart';
import '../invite_share_v362/invite_screens_v362.dart'; // v3.62 wave 4
import '../rides/ride_kind_picker_screen.dart';
import 'my_trips_screen.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import '../trip_planner/trip_planner_screen.dart';
import '../../data/services/trip_planner_service.dart'; // v3.62 trip planner
import '../../domain/trip_planner/trip_planner_models.dart' show PlannerOwner;
import '../trip_planner/planner/itinerary_view.dart';
import '../weather/route_weather_widgets.dart';
import '../widgets/feature_switch.dart';
import '../widgets/offline_status.dart';
import '../widgets/person.dart';
import 'trip_calendar_prompt.dart';
import 'trip_checklist_screens.dart';
import 'trip_invite_sheet.dart';
import 'trip_start_sheet.dart';
import 'trip_widgets.dart';

part 'trip_page_v362.dart';

/// v3.64 the trip page (design screens 6 and 8): the lobby of a planned trip. The host invites, edits, changes the
/// time, messages riders, cancels and starts; a rider answers, sets reminders, adds it to the calendar, says they
/// are heading there or running late, and leaves. Opening it never opens the cockpit.
class TripPageScreen extends StatefulWidget {
  final String tripId;
  final bool justPlanned;
  const TripPageScreen({super.key, required this.tripId, this.justPlanned = false});

  static Route<void> route(String tripId, {bool justPlanned = false}) =>
      MaterialPageRoute<void>(
        builder: (_) => TripPageScreen(tripId: tripId, justPlanned: justPlanned),
        settings: RouteSettings(name: '/trip/$tripId'),
      );

  static Future<void> open(BuildContext context, String tripId, {bool justPlanned = false}) =>
      Navigator.of(context).push(route(tripId, justPlanned: justPlanned));

  @override
  State<TripPageScreen> createState() => _TripPageScreenState();
}

class _TripPageScreenState extends State<TripPageScreen> {
  bool _busy = false;
  bool _loaded = false;
  late bool _showPlannedBanner = widget.justPlanned;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    await context.read<TripPlansService>().loadDetail(widget.tripId);
    if (!mounted) return;
    setState(() => _loaded = true);
    // v3.62 QA6 (r86): no calendar question when the page opens (it popped up over the trip). The rider is asked only
    // on tapping the Calendar row ("Add to calendar"), whose switch asks for calendar access.
  }

  /// v3.57.7 the host reminds a rider of their open checklist items.
  Future<void> _nudge(TripSummary s, TripRider r) => _run((x) => x.nudge(s.tripId, r.userId), ok: '${r.firstName} got a reminder.');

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
            : const Padding(padding: EdgeInsets.all(16), child: SkeletonProfile(cards: 3)),
      );
    }
    // v3.62 wave 3: the Trips_Page layout with `redesignV362` on (same State, same actions).
    if (htV362On(context)) return buildV362(context, svc, d, s);
    final now = DateTime.now();
    final acts = TripPlanRules.actionsFor(s, now);
    final host = s.isHostish;
    final declutter = context.featureOn('declutterMerge');
    final myUserId = context.read<AuthService>().currentUserId ?? '';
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
                if (_showPlannedBanner) ...[
                  DsCard(
                    key: const Key('trip_planned_banner'),
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: Row(children: [
                      Icon(Icons.check_circle_rounded, color: AppTheme.success),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Trip planned', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                          Text(
                            s.scheduledAt == null
                                ? 'Saved as a draft. Invite riders or set a date below.'
                                : 'We will remind you the evening before and 1 hour before.',
                            style: AppText.caption.copyWith(color: AppTheme.text2),
                          ),
                        ]),
                      ),
                      IconButton(
                        tooltip: 'Dismiss notice',
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        onPressed: () => setState(() => _showPlannedBanner = false),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],
                // v3.57.8 offline sync: this trip's changes saved on the phone, waiting for the internet.
                PendingChangesNote(prefix: '/trips/${s.tripId}'),
                if (TripPlanRules.timePassed(s, now)) ...[_timePassedCard(s), const SizedBox(height: 12)],
                if (!host && s.myRsvp == TripRsvp.going && s.status == TripStatus.planned) ...[_goingBanner(s), const SizedBox(height: 12)],
                _planCard(s, d),
                if (host && acts.contains(TripAction.invite)) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _gridButton(key: const Key('trip_invite'), icon: Icons.person_add_alt_1_rounded, label: 'Invite', onTap: () => TripInviteSheet.show(context, s))),
                    const SizedBox(width: 8),
                    Expanded(child: _gridButton(icon: Icons.edit_road_rounded, label: 'Edit route', onTap: d == null || _busy ? null : () => _editRoute(d))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _gridButton(
                        key: const Key('trip_chat_button'),
                        icon: Icons.forum_rounded,
                        label: 'Chat',
                        badge: TripPlanRules.chatBadge(s.chatUnread),
                        onTap: s.chatAccess == TripChatAccess.none ? null : () => _openChat(s),
                      ),
                    ),
                  ]),
                ],
                if (acts.contains(TripAction.rsvp)) ...[
                  const SizedBox(height: 12),
                  TripRsvpRow(current: s.myRsvp, busy: _busy, onPick: (r) => _run((x) => x.rsvp(s.tripId, r))),
                ],
                const SizedBox(height: 12),
                _ridersCard(s, d),
                // v3.64 trip chat: one thread for the trip, before, during and after the ride.
                if (s.chatAccess != TripChatAccess.none && !(host && acts.contains(TripAction.invite))) ...[const SizedBox(height: 12), _chatRow(s)],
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
                // v3.62 trip planner (agent B): the multi-day itinerary (days, stops, stays, carry list, Plan B). The host
                // gets "Plan the days"; riders see it once published. Open the live ride from a ride day = back here.
                if (TripPlannerService.enabled && s.isOpen)
                  ItineraryView(
                    key: ValueKey('trip_itinerary_${s.tripId}'),
                    owner: PlannerOwner.trip(s.tripId),
                    inset: 0,
                    hostName: s.hostFirstName.isEmpty ? 'The host' : s.hostFirstName,
                    onOpenLiveRide: (_) async => Navigator.of(context).maybePop(),
                  ),
                // v3.57.7 pre-ride checklist: the host sees who is ready; a rider ticks their own copy.
                const SizedBox(height: 12),
                if (host && d != null && s.status == TripStatus.planned)
                  TripReadinessCard(
                    detail: d,
                    onEdit: () => declutter
                        ? PreRideChecklistScreen.open(context, tripId: s.tripId, userKey: myUserId)
                        : TripChecklistEditScreen.open(context, s.tripId),
                  )
                else if (d != null && d.checklist.isNotEmpty && s.imIn)
                  ChecklistProgressCard(
                    key: const Key('trip_my_checklist'),
                    readiness: d.myReadiness,
                    onTap: () => declutter
                        ? PreRideChecklistScreen.open(context, tripId: s.tripId, userKey: myUserId)
                        : TripChecklistScreen.open(context, s.tripId),
                  )
                else
                  DsCard(
                    onTap: () => PreRideChecklistScreen.open(context, userKey: myUserId),
                    semanticsLabel: 'Pre-ride checklist',
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Icon(Icons.checklist_rounded, color: AppTheme.primary),
                      const SizedBox(width: 12),
                      Expanded(child: Text('My pre-ride checklist', style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
                      Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                    ]),
                  ),
                // v3.57.7 trips in the phone calendar (automatic when I'm going; status and switch here).
                if (s.imIn && s.status == TripStatus.planned && d != null) ...[const SizedBox(height: 12), TripCalendarRow(trip: s, onShareIcs: () => _calendar(d))],
                if (s.status == TripStatus.planned && s.imIn && s.rideKind.asksStart && (d?.headingOpen(now) ?? acts.contains(TripAction.heading))) ...[const SizedBox(height: 12), _headingCard(s, svc)],
                if (!host && d != null && acts.contains(TripAction.reminders)) ...[const SizedBox(height: 12), _remindersCard(d)],
                if (!host && (acts.contains(TripAction.late) || acts.contains(TripAction.leave))) ...[
                  const SizedBox(height: 12),
                  // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
                  // Size(0, 48) instead of a full-width minimum so FitRow can measure the label (FitRow sets the width).
                  FitRow(gap: 8, runGap: 8, children: [
                    if (acts.contains(TripAction.late)) OutlinedButton(onPressed: _busy ? null : () => _late(s), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Running late')),
                    if (acts.contains(TripAction.leave))
                      OutlinedButton(
                        onPressed: _busy ? null : () => _leave(s),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), foregroundColor: StatusColors.critical),
                        child: const Text('Leave trip'),
                      ),
                  ]),
                ],
              ]),
            ),
          ),
          _bottomBar(s, acts, d),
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
          if (s.scheduledAt != null) const PopupMenuItem(value: 'calendar', child: Text('Send to a calendar app')),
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
          // v3.62 QA: side by side only when all three labels fit on one line; stacked full width with big text.
          // Size(0, 44) instead of a full-width minimum so FitRow can measure the label (FitRow sets the width).
          FitRow(gap: 8, runGap: 8, children: [
            FilledButton(onPressed: () => TripStartSheet.show(context, s), style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('Start now')),
            OutlinedButton(onPressed: () => _changeTime(s), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('New time')),
            OutlinedButton(
              onPressed: () => _cancel(s),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: StatusColors.critical),
              child: const Text('Cancel'),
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

  /// v3.57.7 one of the three host buttons (Invite / Edit route / Chat), >=64 tall, with an unread badge.
  Widget _gridButton({Key? key, required IconData icon, required String label, VoidCallback? onTap, String badge = ''}) => DsCard(
        key: key,
        onTap: onTap,
        semanticsLabel: badge.isEmpty ? label : '$label, $badge new',
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, color: onTap == null ? AppTheme.muted : AppTheme.primary, size: 22),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: AppText.label.copyWith(fontWeight: FontWeight.w600, color: AppTheme.text),
                ),
              ),
            ]),
            if (badge.isNotEmpty) Positioned(top: -4, right: 12, child: TripChatBadge(label: badge)),
          ]),
        ),
      );

  Widget _planCard(TripSummary s, TripDetail? d) {
    String line(String a, String b) => b.isEmpty ? '' : '$a $b';
    final kind = s.rideKind;
    final draft = s.isDraft;
    final rows = <(String, String)>[
      if (!draft) ('When', TripPlanRules.whenLabel(s.scheduledAt)),
      if (kind.asksStart)
        ('Route', [s.startName, s.destinationName].where((x) => x.isNotEmpty).join(' to ') + (s.roundTrip ? ' and back' : ''))
      else
        ('Where', s.destinationName.isEmpty ? '' : '${s.destinationName}. Everyone rides from wherever they are.'),
      if (s.distanceKm > 0) ('Distance', '${s.distanceKm.round()} km'),
      if ((d?.meetingPoint ?? '').isNotEmpty) ('Meet at', d!.meetingPoint),
      if ((d?.stops ?? const []).isNotEmpty) ('Stops', d!.stops.join(', ')),
      if ((d?.speedLimitKmh ?? 0) > 0) ('Pace', 'Up to ${d!.speedLimitKmh} km/h'),
    ];
    return DsCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 6, children: [
          DsChip(TripPlanRules.chip(s, DateTime.now()), warning: s.status == TripStatus.live || draft),
          DsChip(kind.chip, key: const Key('trip_kind_chip')),
          if (s.roundTrip && kind.hasStops) const DsChip('Round trip'),
        ]),
        const SizedBox(height: 8),
        // v3.57.7 a draft says so and offers the date first (riders cannot plan without one).
        if (draft && s.isHostish && s.status == TripStatus.planned) ...[
          Text('No date yet. Riders can\'t plan without one.', style: AppText.label),
          const SizedBox(height: 8),
          DsButton(key: const Key('trip_set_date'), label: 'Set a date and time', icon: Icons.event_rounded, height: 52, onPressed: _busy ? null : () => _changeTime(s)),
          const SizedBox(height: 6),
        ],
        if (!draft && s.isHostish && s.status == TripStatus.planned)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: _busy ? null : () => _changeTime(s), style: TextButton.styleFrom(minimumSize: const Size(0, 40)), child: const Text('Change time')),
          ),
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

  // v3.62 polish: [packShown] is the v3.62 page, where "Round up the pack" already
  // shows the limit and the Going / Maybe / Invited counts: no repeated header or
  // chips there, only the rider lists, with the 16 dp card padding.
  Widget _ridersCard(TripSummary s, TripDetail? d, {bool packShown = false}) {
    final c = s.counts;
    final riders = d?.riders ?? const <TripRider>[];
    // v3.64 profiles everywhere: each rider with their picture; a tap opens their profile (shared trip = allowed).
    String sub(TripRider x) => [
          if (x.role == TripRole.host) 'Host' else if (x.role == TripRole.cohost) 'Co-host',
          if (x.heading) 'on the way',
          if (x.lateEtaMin != null) '${x.lateEtaMin} min late',
          if (x.ready != null && x.ready!.total > 0) x.ready!.label, // v3.57.7 checklist progress
        ].join(' · ');

    final groups = [for (final r in const [TripRsvp.going, TripRsvp.maybe, TripRsvp.invited]) if (riders.any((x) => x.rsvp == r)) r];
    return DsCard(
      key: const Key('trip_riders_card'),
      padding: EdgeInsets.all(packShown ? 16 : 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!packShown) ...[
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
        ],
        // The pack card has no "Can't go" count, so it stays here on the v3.62 page.
        if (packShown && c.declined > 0) DsChip(key: const Key('trip_riders_cant_go'), "Can't go ${c.declined}"),
        for (final r in groups) ...[
            if (!packShown || r != groups.first || c.declined > 0) const SizedBox(height: 10),
            Text(switch (r) { TripRsvp.going => 'Going', TripRsvp.maybe => 'Maybe', _ => 'Invited' }, style: AppText.caption.copyWith(color: AppTheme.text2, fontWeight: FontWeight.w700)),
            for (final x in riders.where((x) => x.rsvp == r).take(30))
              Row(children: [
                Expanded(child: PersonTile(key: ValueKey('trip_rider_${x.userId}'), person: x.person, subtitle: sub(x), avatarSize: 40, tripId: s.tripId)),
                // v3.57.7 the host nudges a rider who has not finished the checklist.
                if (s.isHostish && s.status == TripStatus.planned && x.ready != null && !x.ready!.ready && x.role != TripRole.host)
                  OutlinedButton(
                    key: ValueKey('trip_nudge_${x.userId}'),
                    onPressed: _busy ? null : () => _nudge(s, x),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(72, 40)),
                    child: const Text('Nudge'),
                  ),
              ]),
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
        DsSwitchRow(label: 'Mute updates for this trip', subtitle: 'Ride started and cancellations still come.', value: p.muted, divider: false, onChanged: (v) => _run((x) => x.setPrefs(id, p.copyWith(muted: v)))),
      ]),
    );
  }

  Widget _bottomBar(TripSummary s, Set<TripAction> acts, [TripDetail? d]) {
    Widget bar(Widget child, [String? hint]) => Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            child,
            if (hint != null) ...[const SizedBox(height: 6), Text(hint, style: AppText.caption, textAlign: TextAlign.center)],
          ]),
        );
    if (acts.contains(TripAction.start)) {
      // v3.57.7: a missing required checklist item is named here; it never blocks the start.
      final hint = d == null ? null : TripChecklist.startHint(d.readinessByRider);
      // v3.62 trip planner: a multi-day trip starts one day at a time ("Start Day 2"); each day is its own live ride.
      return bar(DsButton(key: const Key('trip_start'), label: TripDays.startLabel(s.days), icon: Icons.play_arrow_rounded, onPressed: _busy ? null : () => TripStartSheet.show(context, s)),
          hint ?? (s.days?.multi == true ? 'Day ${s.days!.nextDay} is its own live ride. Riders of that day get a Ride started alert.' : 'Works any time. Riders get a Ride started alert.'));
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
