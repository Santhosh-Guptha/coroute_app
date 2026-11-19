import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../chat/chat_thread_screen.dart';

import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import 'trip_invitation_screen.dart';
import 'trip_page_screen.dart';
import 'trip_start_sheet.dart';
import 'trip_widgets.dart';

/// v3.64 a tapped trip push (or one of its buttons). A tap opens the trip page; only "Join ride" can open the
/// cockpit, and only after the gateway let me into the live ride.
Future<void> openTripFromPush(BuildContext context, String type, String tripId, String? action) async {
  final svc = context.read<TripPlansService?>();
  if (svc == null) return;
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  await svc.loadDetail(tripId);
  if (!context.mounted) return;

  switch (action) {
    case 'going':
      final r = await svc.rsvp(tripId, TripRsvp.going);
      if (!context.mounted) return;
      if (await handleTripResult(context, r, okMessage: 'You are going.')) await nav.push(TripPageScreen.route(tripId));
      return;
    case 'declined':
    case 'cant_come':
      final r = await svc.rsvp(tripId, TripRsvp.declined);
      if (context.mounted) await handleTripResult(context, r, okMessage: 'The host was told.');
      return;
    case 'heading':
      final r = await svc.setHeading(tripId, true);
      if (!context.mounted) return;
      if (await handleTripResult(context, r, okMessage: 'The group sees you are on the way.')) await nav.push(TripPageScreen.route(tripId));
      return;
    case 'later10':
      svc.snoozeStart(tripId);
      say('We will ask again in 10 minutes.');
      return;
    case 'start':
      final t = svc.summary(tripId);
      nav.push(TripPageScreen.route(tripId)).ignore();
      if (t != null && context.mounted) await TripStartSheet.show(context, t);
      return;
    case 'new_time':
      final t = svc.summary(tripId);
      final at = await pickTripTime(context, current: t?.scheduledAt);
      if (at == null || !context.mounted) return;
      final changed = await svc.changeTime(tripId, at);
      if (context.mounted) await handleTripResult(context, changed, okMessage: 'Time changed. Riders were told.');
      return;
    case 'join':
      final r = await svc.joinLive(tripId);
      if (!context.mounted) return;
      if (await handleTripResult(context, r)) {
        nav.popUntil((route) => route.isFirst); // the live ride is active: Home shows the cockpit
      } else {
        await nav.push(TripPageScreen.route(tripId));
      }
      return;
    case 'late':
      final eta = await askLateEta(context);
      if (eta == null || !context.mounted) return;
      final sent = await svc.late(tripId, eta);
      if (context.mounted) await handleTripResult(context, sent, okMessage: 'The group knows you are about $eta min away.');
      return;
  }
  // No button: the invitation (not answered yet) or the trip page.
  final t = svc.summary(tripId);
  // v3.64 trip chat: the trip page with its chat open on top (back returns to the trip page).
  if (type == 'TRIP_CHAT') {
    final chatId = (t != null && t.chatId.isNotEmpty) ? t.chatId : TripPlanRules.chatIdOf(tripId);
    nav.push(TripPageScreen.route(tripId)).ignore();
    if (chatId.isNotEmpty && context.mounted) await ChatThreadScreen.open(context, chatId: chatId, title: t?.name ?? 'Trip chat');
    return;
  }
  if ((type == 'TRIP_INVITE' || type == 'TRIP_MAYBE_NUDGE') && (t == null || t.isPendingInvite)) {
    await nav.push(TripInvitationScreen.route(tripId: tripId));
    return;
  }
  await nav.push(TripPageScreen.route(tripId));
}
