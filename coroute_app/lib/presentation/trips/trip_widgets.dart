import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/ride_kind.dart';
import '../../domain/share/share_kit_models.dart';
import '../../domain/trips/trip_plan.dart';
import '../account/email_verify_banner.dart';
import '../invite_share_v362/inv_widgets_v362.dart'; // v3.62 wave 4
import '../invite_share_v362/share_studio_screen.dart';
import '../invite_share_v362/studio_sources_v362.dart';
import '../share/share_kit_sheet.dart';

/// v3.64 planned trips: small shared pieces (cards, chips, dialogs, result handling).

/// The invite link of a trip: the existing /join/<code> link, which the app turns into the invitation.
String tripInviteLink(String code) {
  final api = AppConfig.apiUrl;
  final origin = api.endsWith('/api') ? api.substring(0, api.length - 4) : api;
  return '$origin/join/$code';
}

Future<void> shareTripInvite(BuildContext context, TripSummary t) async {
  if (t.joinCode.isEmpty) return;
  final when = TripPlanRules.whenLabel(t.scheduledAt);
  final link = tripInviteLink(t.joinCode);
  if (FeatureFlagsService.on('shareKit')) {
    // v3.62 wave 4: the card studio (Share_InviteTemplates) with `redesignV362` on; off, the Share Kit sheet unchanged.
    if (invV362OnNow(context)) {
      await ShareStudioScreen.open(context, StudioInput.tripInvite(t, detail: context.read<TripPlansService?>()?.detail(t.tripId), link: link));
      return;
    }
    await showShareKitSheet(
      context,
      payload: ShareItemPayload.plannedTrip(
        tripName: t.name,
        whenText: when,
        code: t.joinCode,
        link: link,
        hostName: t.hostFirstName,
        goingCount: t.counts.going,
        canEmailInvite: t.myRole == TripRole.host,
      ),
    );
    return;
  }
  final text = 'Ride with me: ${t.name}, $when. Join on CoRoute: $link (code ${t.joinCode})';
  await SharePlus.instance.share(ShareParams(text: text, subject: t.name));
}

Future<void> copyTripCode(BuildContext context, String code) async {
  await Clipboard.setData(ClipboardData(text: code));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Code copied'), behavior: SnackBarBehavior.floating));
}

/// Shows a failed [TripResult] the right way. Returns true when it was ok.
Future<bool> handleTripResult(BuildContext context, TripResult r, {String? okMessage}) async {
  if (!context.mounted) return r.ok;
  if (r.ok) {
    if (okMessage != null) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(okMessage), behavior: SnackBarBehavior.floating));
    return true;
  }
  if (EmailVerifyPrompt.handles(r.code)) {
    await EmailVerifyPrompt.show(context);
    return false;
  }
  if (r.code == 'ACTIVE_TRIP_CONFLICT') {
    await showOnAnotherRideDialog(context);
    return false;
  }
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(r.message ?? 'Something went wrong.'), behavior: SnackBarBehavior.floating));
  return false;
}

Future<void> showOnAnotherRideDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('trip_other_ride_dialog'),
        title: const Text('You are on another ride'),
        content: const Text('End or leave that ride before you start this one. Your plan stays saved.'),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
      ),
    );

/// Cancel with an optional note. Returns the note, or null when the host kept the trip.
Future<String?> askCancelTrip(BuildContext context, TripSummary t) {
  final ctrl = TextEditingController();
  final people = t.counts.going + t.counts.maybe + t.counts.invited;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('trip_cancel_dialog'),
      title: Text('Cancel ${t.name}?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(people > 0 ? '$people riders will be told. You can add a short note.' : 'Nobody has been invited yet.'),
        const SizedBox(height: 12),
        TextField(
          controller: ctrl,
          maxLength: TripPlanRules.maxNote,
          decoration: const InputDecoration(labelText: 'Note (optional)'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Keep it')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: StatusColors.critical, foregroundColor: StatusColors.onCritical),
          onPressed: () => Navigator.of(ctx).pop(ctrl.text),
          child: const Text('Cancel trip'),
        ),
      ],
    ),
  );
}

/// "Message riders" (host): one short line to everyone going or maybe.
Future<String?> askTripMessage(BuildContext context) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Message riders'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: TripPlanRules.maxMessage,
        maxLines: 3,
        decoration: const InputDecoration(hintText: 'For example: meet 10 minutes early, fuel up before'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('Send')),
      ],
    ),
  );
}

/// "Running late": minutes to the meeting point.
Future<int?> askLateEta(BuildContext context) => showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('How late will you be?'),
        children: [
          for (final m in const [10, 20, 30, 45, 60])
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(m),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('About $m min')),
            ),
        ],
      ),
    );

/// A new date and time (now to 60 days ahead). Null = not changed.
Future<DateTime?> pickTripTime(BuildContext context, {int? current}) async {
  final now = DateTime.now();
  final initial = current != null && current > now.millisecondsSinceEpoch ? DateTime.fromMillisecondsSinceEpoch(current) : now.add(const Duration(hours: 1));
  final day = await showDatePicker(context: context, initialDate: initial, firstDate: now, lastDate: now.add(const Duration(days: 60)));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
  if (time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (at.isBefore(now)) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Pick a time from now up to 60 days ahead.'), behavior: SnackBarBehavior.floating));
    }
    return null;
  }
  return at;
}

/// The date block on trip cards ("SAT / 22").
class TripDateBlock extends StatelessWidget {
  final int? scheduledAt;
  final bool accent;
  const TripDateBlock({super.key, required this.scheduledAt, this.accent = false});

  @override
  Widget build(BuildContext context) {
    final at = scheduledAt;
    final d = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
    const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(color: accent ? AppTheme.primarySoft : AppTheme.soft, borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        Text(d == null ? 'NO' : days[d.weekday - 1], style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppTheme.text)),
        Text(d == null ? 'DATE' : '${d.day}', style: AppText.title.copyWith(color: AppTheme.text, fontSize: d == null ? 12 : 22)),
      ]),
    );
  }
}

/// One trip in a list (My trips, Home).
class TripCard extends StatelessWidget {
  final TripSummary trip;
  final VoidCallback onTap;
  const TripCard({super.key, required this.trip, required this.onTap});

  String _who() {
    if (trip.isHostish) return 'You host · ${TripPlanRules.countsLine(trip.counts)}';
    final by = trip.hostFirstName.isEmpty ? 'a rider' : trip.hostFirstName;
    return switch (trip.myRsvp) {
      TripRsvp.going => 'Invited by $by · You are going',
      TripRsvp.maybe => 'Invited by $by · You said maybe',
      TripRsvp.declined => 'Invited by $by · You can\'t go',
      _ => '$by invited you · Answer',
    };
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final chip = TripPlanRules.chip(trip, now);
    final route = [
      if (trip.scheduledAt != null) TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(trip.scheduledAt!)).format(context),
      // v3.57.7 the kind of ride (a group ride needs no label: it is the usual kind).
      if (trip.rideKind != RideKind.together) trip.rideKind.chip.toLowerCase(),
      if (trip.distanceKm > 0 && trip.rideKind.asksStart) '${trip.distanceKm.round()} km',
      if (trip.roundTrip) 'round trip',
    ].join(' · ');
    final badge = TripPlanRules.chatBadge(trip.chatUnread);
    return DsCard(
      key: Key('trip_card_${trip.tripId}'),
      onTap: onTap,
      semanticsLabel: '${trip.name}, ${TripPlanRules.whenLabel(trip.scheduledAt)}, $chip. ${_who()}${badge.isEmpty ? '' : '. ${trip.chatUnread} new chat messages'}',
      padding: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TripDateBlock(scheduledAt: trip.scheduledAt, accent: trip.isHostish),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(trip.name, style: AppText.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              DsChip(chip, warning: trip.status == TripStatus.live),
            ]),
            if (route.isNotEmpty) ...[const SizedBox(height: 4), Text(route, style: AppText.label)],
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text(_who(), style: AppText.label.copyWith(color: trip.isPendingInvite ? AppTheme.accentText : null, fontWeight: trip.isPendingInvite ? FontWeight.w600 : null))),
              // v3.64 trip chat: unread messages.
              if (badge.isNotEmpty) TripChatBadge(label: badge),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// v3.64 the small unread count of a trip's chat (trip card, Chat row). Decorative: the parent says the count.
class TripChatBadge extends StatelessWidget {
  final String label;
  const TripChatBadge({super.key, required this.label});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: AppTheme.brand, borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.chat_bubble_rounded, size: 11, color: Colors.white),
            const SizedBox(width: 3),
            Text(label, style: AppText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11)),
          ]),
        ),
      );
}

/// Going / Maybe / Can't go (an invitee's answer, or a change of mind).
class TripRsvpRow extends StatelessWidget {
  final TripRsvp current;
  final ValueChanged<TripRsvp> onPick;
  final bool busy;
  const TripRsvpRow({super.key, required this.current, required this.onPick, this.busy = false});

  @override
  Widget build(BuildContext context) {
    Widget b(TripRsvp r, String label) {
      final on = current == r;
      return Expanded(
        child: SizedBox(
          height: 48,
          child: on
              ? FilledButton(onPressed: busy ? null : () => onPick(r), child: Text(label))
              : OutlinedButton(onPressed: busy ? null : () => onPick(r), child: Text(label)),
        ),
      );
    }

    return Row(children: [
      b(TripRsvp.going, "I'm going"),
      const SizedBox(width: 8),
      b(TripRsvp.maybe, 'Maybe'),
      const SizedBox(width: 8),
      b(TripRsvp.declined, "Can't go"),
    ]);
  }
}

/// Reads the service without listening (for callbacks).
TripPlansService tripsOf(BuildContext context) => context.read<TripPlansService>();
