import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/chat_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/notification_inbox_store.dart';
import '../../data/services/ride_invites_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/inbox/notification_inbox.dart';
import '../chat/chat_thread_screen.dart';
import '../rider/rider_home_screen.dart';
import '../settings/notification_settings_screen.dart';
import '../shell/shell_badges.dart';
import '../social/crew_detail_screen.dart';
import '../social/crews_screen.dart';
import '../social/friends_screen.dart';
import '../social/ride_invite_screen.dart';
import '../trips/trip_invitation_screen.dart';
import '../widgets/feature_switch.dart';
import '../widgets/push_router_host.dart';

/// v3.62 (board Notif_Center): the Notifications centre, opened from the Home bell. Everything outside the ride:
/// requests and invites, unread chats, clubs, trips, account and news, plus an SOS from your group after the fact.
/// Live safety events during a ride are **Alerts** (lib/presentation/alerts/alerts_screen.dart): while a ride has
/// alerts that need attention a red card at the top opens them, so the bell never hides one.
class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});

  static const String title = 'Notifications';

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationCenterScreen()));

  @override
  State<NotificationCenterScreen> createState() => _NotificationCenterScreenState();
}

/// The live items (requests, invites, unread chats, trip invitations, open votes), each behind the same admin
/// switch as its own screen. Watches the services, so the caller rebuilds when one changes.
List<InboxItem> liveInboxItems(BuildContext context) {
  final out = <InboxItem>[];
  final friends = Provider.of<FriendsService?>(context);
  if (friends != null && context.featureOn(FriendsService.friendsFlag)) {
    for (final r in friends.incoming) {
      if (!r.valid) continue;
      out.add(InboxItem(
        id: 'friend:${r.requestId}',
        kind: InboxKind.clubs,
        title: '${r.username} sent you a friend request',
        body: 'Friend request',
        at: r.at,
        target: InboxTarget(InboxTargetKind.friendRequests, id: r.requestId),
        needsAnswer: true,
      ));
    }
  }
  final crews = Provider.of<CrewsService?>(context);
  if (crews != null && context.featureOn(CrewsService.crewsFlag)) {
    for (final i in crews.invites) {
      final by = i.inviterLabel; // v3.62 QA6: the display name, not the username
      out.add(InboxItem(
        id: 'club_inv:${i.inviteId}',
        kind: InboxKind.clubs,
        title: by.isEmpty ? 'You are invited to ${i.crewName}' : '$by asked you into ${i.crewName}',
        body: 'Club invite',
        at: i.createdAt,
        target: InboxTarget(InboxTargetKind.clubInvites, id: i.inviteId),
        needsAnswer: true,
      ));
    }
    if (context.featureOn(CrewsService.pollsFlag)) {
      for (final c in crews.crews) {
        if (c.pendingVotes <= 0) continue;
        out.add(InboxItem(
          id: 'poll:${c.crewId}:${c.pendingVotes}',
          kind: InboxKind.clubs,
          title: 'Vote in ${c.name}',
          body: c.pendingVotes == 1 ? '1 poll is waiting for your vote' : '${c.pendingVotes} polls are waiting for your vote',
          at: 0,
          target: InboxTarget(InboxTargetKind.clubPoll, id: c.crewId),
          needsAnswer: true,
        ));
      }
    }
  }
  final rides = Provider.of<RideInvitesService?>(context);
  if (rides != null && context.featureOn(RideInvitesService.flag)) {
    for (final i in rides.pending) {
      final host = i.hostFirstName.trim().isNotEmpty ? i.hostFirstName.trim() : (i.hostUsername.trim().isNotEmpty ? i.hostUsername.trim() : 'A rider');
      out.add(InboxItem(
        id: 'ride_inv:${i.inviteId}',
        kind: InboxKind.rides,
        title: '$host invited you to ${i.rideName.trim().isEmpty ? 'a ride' : i.rideName.trim()}',
        body: i.crewName.trim().isEmpty ? 'Ride invite' : 'Ride invite · ${i.crewName.trim()}',
        at: i.createdAt,
        target: InboxTarget(InboxTargetKind.rideInvite, id: i.inviteId),
        needsAnswer: true,
      ));
    }
  }
  final trips = Provider.of<TripPlansService?>(context);
  if (trips != null) {
    for (final t in trips.invitations) {
      final host = t.hostFirstName.trim();
      out.add(InboxItem(
        id: 'trip_inv:${t.tripId}',
        kind: InboxKind.rides,
        title: host.isEmpty ? 'You are invited to ${t.name}' : '$host invited you to ${t.name}',
        body: 'Trip invite',
        at: t.updatedAt,
        target: InboxTarget(InboxTargetKind.tripInvite, id: t.tripId),
        needsAnswer: true,
      ));
    }
  }
  final chats = Provider.of<ChatService?>(context);
  if (chats != null && (context.featureOn(ChatService.friendFlag) || context.featureOn(ChatService.communityFlag))) {
    for (final c in chats.chats) {
      if (c.unread <= 0 || c.lastMine) continue;
      out.add(InboxItem(
        id: 'chat:${c.chatId}:${c.lastAt}',
        kind: InboxKind.messages,
        title: c.title,
        body: '${c.unread} new · ${c.lastPreview}',
        at: c.lastAt,
        target: InboxTarget(InboxTargetKind.chat, id: c.chatId, title: c.title),
      ));
    }
  }
  return out;
}

/// The Home bell's number: unread notifications plus the ride alerts that need attention (shown in both
/// places, so nothing urgent is ever hidden behind the bell).
({int unread, int rideAlerts}) notificationBellCounts(BuildContext context) {
  final store = NotificationInboxStore.shared;
  final uid = Provider.of<AuthService?>(context)?.currentUserId;
  store.ensureLoaded(uid).ignore();
  final items = mergeInbox(live: liveInboxItems(context), log: store.log);
  return (unread: unreadCount(items, store.read), rideAlerts: ShellBadges.alerts(context));
}

/// The bell's TalkBack label.
String notificationBellLabel(int unread, int rideAlerts) {
  final parts = <String>[
    if (rideAlerts > 0) '$rideAlerts ride ${rideAlerts == 1 ? 'alert needs' : 'alerts need'} attention',
    if (unread > 0) '$unread unread',
  ];
  return parts.isEmpty ? NotificationCenterScreen.title : '${NotificationCenterScreen.title}, ${parts.join(', ')}';
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  InboxFilter _filter = InboxFilter.all;

  /// v3.62 QA: "x min ago" stays true while the screen is open.
  Timer? _tick;

  NotificationInboxStore get _store => NotificationInboxStore.shared;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _open(InboxItem i) async {
    _store.markRead(i.id).ignore();
    final t = i.target;
    final id = t.id;
    switch (t.kind) {
      case InboxTargetKind.friendRequests:
        await FriendsScreen.open(context);
      case InboxTargetKind.clubInvites:
        await CrewsScreen.open(context);
      case InboxTargetKind.clubPoll:
        if (id != null) await CrewDetailScreen.open(context, id);
      case InboxTargetKind.rideInvite:
        if (id != null) await RideInviteScreen.open(context, id);
      case InboxTargetKind.tripInvite:
        if (id != null) await TripInvitationScreen.open(context, tripId: id);
      case InboxTargetKind.chat:
        if (id != null) await ChatThreadScreen.open(context, chatId: id, title: t.title.isEmpty ? 'Chat' : t.title);
      case InboxTargetKind.push:
        final inRide = context.read<ConvoyService?>()?.activeGroupId != null;
        // An SOS from the group during this ride: its live card is in Alerts.
        if (i.kind == InboxKind.safety && inRide) {
          RiderHomeScreen.selectTab(context, HomeTab.alerts);
          return;
        }
        // v3.62 QA: after the ride the alert has nowhere to go (the row says "Ride ended").
        if (inboxRideEnded(i, inRide: inRide)) return;
        final go = PushRouterHost.openPush;
        if (go != null) await go(t.pushType ?? '', t.payload, t.title);
    }
  }

  void _markRead(InboxItem i) {
    _store.markRead(i.id).ignore();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Marked as read'), duration: Duration(seconds: 2)));
  }

  static String _filterLabel(InboxFilter f) => switch (f) {
        InboxFilter.all => 'All',
        InboxFilter.rides => 'Rides',
        InboxFilter.messages => 'Messages',
        InboxFilter.clubs => 'Clubs',
        InboxFilter.safety => 'Safety',
      };

  @override
  Widget build(BuildContext context) {
    final uid = context.select<AuthService?, String?>((a) => a?.currentUserId);
    _store.ensureLoaded(uid).ignore();
    final live = liveInboxItems(context);
    final rideAlerts = ShellBadges.alerts(context);
    final inRide = context.select<ConvoyService?, bool>((s) => s?.activeGroupId != null);
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final all = mergeInbox(live: live, log: _store.log);
        final read = _store.read;
        final unread = unreadCount(all, read);
        final shown = [for (final i in all) if (inboxMatches(i, _filter)) i];
        final now = DateTime.now();
        final groups = groupByDay(shown, now);
        final children = <Widget>[];
        if (inRide || rideAlerts > 0) children.add(_RideAlertsCard(count: rideAlerts));
        void section(String t, List<InboxItem> items) {
          if (items.isEmpty) return;
          children.add(Padding(
            padding: EdgeInsets.only(top: children.isEmpty ? Space.s4 : Space.s16, bottom: Space.s8),
            child: Semantics(header: true, child: DsSectionHeader(t)),
          ));
          for (final i in items) {
            children.add(Padding(
              padding: const EdgeInsets.only(bottom: Space.s8),
              child: _InboxRow(
                key: ValueKey('notif_item_${i.id}'),
                item: i,
                read: read.isRead(i),
                nowMs: now.millisecondsSinceEpoch,
                rideEnded: inboxRideEnded(i, inRide: inRide),
                onOpen: () => _open(i),
                onMarkRead: () => _markRead(i),
              ),
            ));
          }
        }

        section('Today', groups.today);
        section('Earlier', groups.earlier);
        return Scaffold(
          key: const Key('notif_center'),
          backgroundColor: AppTheme.bg,
          body: SafeArea(
            child: ContentWidth(
              maxWidth: 640,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: DsScreenHeader(
                    title: NotificationCenterScreen.title,
                    subtitle: unread == 0 ? 'All caught up' : '$unread unread',
                    onBack: () => Navigator.maybePop(context),
                    trailing: IconButton(
                      key: const Key('notif_center_settings'),
                      tooltip: NotificationSettingsScreen.headerTitle,
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      icon: Icon(Icons.tune_rounded, color: AppTheme.accentText),
                      onPressed: () => NotificationSettingsScreen.open(context),
                    ),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(children: [
                    for (final f in InboxFilter.values) ...[
                      _FilterChip(
                        key: ValueKey('notif_filter_${f.name}'),
                        label: f == InboxFilter.all && unread > 0 ? 'All · $unread' : _filterLabel(f),
                        selected: _filter == f,
                        onTap: () => setState(() => _filter = f),
                      ),
                      const SizedBox(width: Space.s8),
                    ],
                  ]),
                ),
                if (unread > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        key: const Key('notif_mark_all'),
                        style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppTheme.accentText),
                        onPressed: () => _store.markAllRead(all),
                        child: const Text('Mark all read', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                Expanded(
                  // v3.62 QA: while this rider's history is read, a loading state (not "No notifications yet").
                  child: shown.isEmpty && uid != null && _store.userId != uid
                      ? ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
                          ...children,
                          const Padding(
                            key: Key('notif_loading'),
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: Center(child: CircularProgressIndicator(semanticsLabel: 'Loading notifications')),
                          ),
                        ])
                      : shown.isEmpty
                      ? ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
                          ...children,
                          EmptyState(
                            icon: Icons.notifications_none_rounded,
                            title: _filter == InboxFilter.all ? 'No notifications yet' : 'Nothing here',
                            message: 'Invites, messages, club news and trip updates show up here. Alerts during a ride stay in the ride.',
                            primaryLabel: _filter == InboxFilter.all ? null : 'Show all',
                            onPrimary: _filter == InboxFilter.all ? null : () => setState(() => _filter = InboxFilter.all),
                          ),
                        ])
                      : ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: children),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Pinned while riding: the live ride alerts are in the ride, one tap away.
class _RideAlertsCard extends StatelessWidget {
  const _RideAlertsCard({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final urgent = count > 0;
    final title = urgent ? '$count ride ${count == 1 ? 'alert needs' : 'alerts need'} attention' : 'Ride alerts';
    return Padding(
      padding: const EdgeInsets.only(top: Space.s4, bottom: Space.s8),
      child: DsCard(
        key: const Key('notif_ride_alerts'),
        borderColor: urgent ? AppTheme.sos : AppTheme.border,
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        semanticsLabel: '$title. Open ride alerts',
        onTap: () => RiderHomeScreen.selectTab(context, HomeTab.alerts),
        child: Row(children: [
          Icon(urgent ? Icons.warning_amber_rounded : Icons.two_wheeler_rounded, color: urgent ? AppTheme.sos : AppTheme.accentText),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.title.copyWith(fontSize: 15, color: urgent ? AppTheme.sos : null)),
              Text('Live alerts from this ride are in the ride, not here.', style: AppText.caption),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
        ]),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppTheme.text;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label filter',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? AppTheme.brand : AppTheme.card,
        shape: StadiumBorder(side: BorderSide(color: selected ? AppTheme.brand : AppTheme.border, width: 2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            child: Text(label, style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}

/// One notification: kind badge, title and time, body, unread dot. Swipe (or the TalkBack action) marks it
/// read; safety rows do not swipe.
class _InboxRow extends StatelessWidget {
  const _InboxRow({super.key, required this.item, required this.read, required this.nowMs, this.rideEnded = false, required this.onOpen, required this.onMarkRead});
  final InboxItem item;
  final bool read;
  final int nowMs;

  /// v3.62 QA: a past SOS / crash row after the ride: shown, not tappable, "Ride ended".
  final bool rideEnded;
  final VoidCallback onOpen;
  final VoidCallback onMarkRead;

  static IconData _icon(InboxItem i) => switch (i.kind) {
        InboxKind.safety => Icons.sos_rounded,
        InboxKind.rides => Icons.two_wheeler_rounded,
        InboxKind.messages => Icons.chat_bubble_outline_rounded,
        InboxKind.clubs => i.target.kind == InboxTargetKind.friendRequests ? Icons.person_add_alt_rounded : Icons.groups_rounded,
        InboxKind.system => Icons.campaign_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final safety = item.pinned;
    final ago = inboxAgo(item.at, nowMs);
    final fg = safety ? AppTheme.sos : AppTheme.accentText;
    final bg = safety ? AppTheme.sos.withValues(alpha: 0.12) : AppTheme.tint;
    final label = [
      if (!read) 'Unread',
      if (safety) 'Safety',
      item.title,
      if (item.body.isNotEmpty) item.body,
      if (ago.isNotEmpty) ago,
      if (rideEnded) 'Ride ended',
      if (item.needsAnswer) 'Waiting for your answer',
    ].join('. ');
    // v3.62 QA: a past SOS row ("Ride ended") opens nothing, but a tap still marks it read (the unread count
    // stayed up for ever). Once read it is not tappable.
    final VoidCallback? tap = rideEnded ? (read ? null : onMarkRead) : onOpen;
    final card = Semantics(
      button: tap != null,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      customSemanticsActions: read ? null : {const CustomSemanticsAction(label: 'Mark as read'): onMarkRead},
      child: DsCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        borderColor: safety ? AppTheme.sos : null,
        onTap: tap,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
            child: Icon(_icon(item), size: 22, color: fg),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body.copyWith(fontWeight: read ? FontWeight.w600 : FontWeight.w800)),
              if (item.body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(item.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label),
                ),
              if (ago.isNotEmpty || item.needsAnswer || rideEnded)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    [if (ago.isNotEmpty) ago, if (rideEnded) 'Ride ended', if (item.needsAnswer) 'Waiting for you'].join(' · '),
                    style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: item.needsAnswer ? AppTheme.warnText : null),
                  ),
                ),
            ]),
          ),
          if (!read)
            Padding(
              padding: const EdgeInsets.only(left: Space.s8, top: 6),
              child: Container(
                key: const Key('notif_unread_dot'),
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: safety ? AppTheme.sos : AppTheme.brand, shape: BoxShape.circle),
              ),
            ),
        ]),
      ),
    );
    if (safety || read) return card;
    return Dismissible(
      key: ValueKey('notif_swipe_${item.id}'),
      direction: DismissDirection.horizontal,
      background: _swipeBg(AlignmentDirectional.centerStart),
      secondaryBackground: _swipeBg(AlignmentDirectional.centerEnd),
      confirmDismiss: (_) async {
        onMarkRead();
        return false; // the row stays (its request or chat is still there), now read
      },
      child: card,
    );
  }

  static Widget _swipeBg(AlignmentGeometry a) => Container(
        alignment: a,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(color: AppTheme.brand, borderRadius: BorderRadius.circular(Radii.lg)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.done_all_rounded, color: Colors.white),
          const SizedBox(width: 6),
          Text('Mark read', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        ]),
      );
}
