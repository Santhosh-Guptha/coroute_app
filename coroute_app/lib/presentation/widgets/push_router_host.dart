import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/models/sos_alert_model.dart';
import '../../data/services/realtime_service.dart';
import '../../data/services/chat_service.dart';
import '../chat/chat_thread_screen.dart';

import '../../data/services/admin_warnings_service.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/club_rides_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/membership_service.dart';
import '../../data/services/push_service.dart';
import '../../data/services/notification_inbox_store.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../trips/trip_push_actions.dart';
import '../../domain/notify/foreground_notice.dart';
import '../../domain/notify/notice_dedupe.dart';
import '../../data/services/safety_service.dart';
import '../../domain/notify/push_routing.dart';
import '../../domain/notify/status_text.dart';
import '../../domain/notify/sos_push_twin.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../domain/notify/push_kinds.dart';
import '../club_rides/club_ride_page.dart';
import '../feed/feed_screen.dart' show FeedPostScreen; // v3.62 rider feed (FEED_COMMENT)
import '../social/crew_detail_screen.dart';
import '../social/crews_screen.dart';
import '../rider/trip_history_screen.dart';
import '../settings/settings_screen.dart';
import '../account/account_screen.dart';
import '../social/profile_screen.dart';
import '../../data/services/engagement_service.dart';
import '../social/friends_screen.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/place_review_service.dart';
import '../reviews_after_v362/rev_my_reviews_v362.dart';
import '../../data/services/road_cred_service.dart';
import '../road_cred/rew_hub_screen.dart';
import 'feature_switch.dart';
import '../../data/services/operators_v2_service.dart';
import '../operators/operator_mode_screen.dart';
import '../operators/operator_page_screen.dart';
import '../operators/operator_trip_page.dart';

/// 3.55 push notifications: opens the right screen for a tapped push, and shows a push that
/// arrives while the app is in front as a snackbar (with "View"). Placed once in
/// MaterialApp.builder (main.dart), next to FriendNoticeHost.
///
/// A cold start waits until the rider is signed in and the splash screen has handed over to the
/// first real screen ([observer] sees that replacement), so the splash cannot replace the
/// opened screen.
class PushRouterHost extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  const PushRouterHost({super.key, required this.child, required this.navigatorKey});

  /// Added to MaterialApp.navigatorObservers: tells when the splash screen was replaced.
  static final PushNavObserver observer = PushNavObserver();

  /// Opens a ride invitation (RIDE_INVITE). Wired in main.dart to RideInviteScreen.open; while
  /// null, a tapped ride invite only brings the app to the front.
  static Future<void> Function(BuildContext context, String inviteId)? openRideInvite;

  /// v3.62 Notifications centre: opens a logged push like a tapped notification (set while the host is mounted).
  static Future<void> Function(String type, Map<String, String> payload, String title)? openPush;

  /// v3.62 Notifications centre: the row for another rider's SOS seen on the ride socket, or null when it is not
  /// listed (resolved, this rider's own, or still a CHECKING calm alert). First name only, and a neutral line.
  @visibleForTesting
  static ({String title, String body})? groupSosInboxText(SosAlertModel a, {String? myUserId}) {
    if (a.resolved || a.userId == myUserId || a.isChecking) return null;
    final full = a.userName.trim();
    final short = StatusText.safetyName(full);
    final first = short.isEmpty ? 'a rider' : short; // v3.62 QA5: "QA Captain" is not just "QA"
    final crash = a.alertType.contains('CRASH');
    return (
      title: crash ? 'Crash alert for $first' : 'SOS from $first',
      body: crash ? 'Crash alert for $first during the ride' : 'SOS from $first during the ride',
    );
  }

  @override
  State<PushRouterHost> createState() => _PushRouterHostState();
}

/// Records that the first route was replaced (splash -> home / sign-in).
class PushNavObserver extends NavigatorObserver {
  bool firstScreenShown = false;

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    firstScreenShown = true;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) firstScreenShown = true;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    firstScreenShown = true;
  }
}

class _PushRouterHostState extends State<PushRouterHost> {
  PushService? _push;
  StreamSubscription<PushMessage>? _openSub;
  StreamSubscription<PushMessage>? _msgSub;
  AuthService? _auth;
  String? _uid;
  ConvoyService? _convoys;

  /// SOS alerts of other riders already listed in the Notifications centre (this app run).
  final Set<String> _sosListed = {};

  @override
  void initState() {
    super.initState();
    PushRouterHost.openPush = (type, payload, title) => _go(PushMessage(type, payload, title: title).route, title: title);
  }

  /// v3.62 Notifications centre: an SOS from the group that came on the ride socket (no push reaches Dart then) is
  /// listed after the fact too. Read only: the alarm, its sound and the cockpit card are not touched here.
  void _onConvoy() {
    final s = _convoys;
    final convoy = s?.activeConvoy;
    if (s == null || convoy == null) return;
    for (final a in convoy.activeAlerts) {
      // A CHECKING alert (calm alerts: not confirmed yet) is not listed; it is listed if it turns into a real SOS.
      final text = PushRouterHost.groupSosInboxText(a, myUserId: s.myUserId);
      if (text == null || !_sosListed.add(a.alertId)) continue;
      NotificationInboxStore.shared
          .recordPush(type: 'GROUP_SOS', payload: {'alertId': a.alertId, 'groupId': convoy.groupId}, title: text.title, body: text.body)
          .ignore();
    }
  }

  /// v3.62 Notifications centre: load this rider's history; at sign-out it leaves the phone.
  void _onAuth() {
    final auth = _auth;
    final uid = auth?.currentUserId;
    // The first sign-in result says nobody is signed in: pushes held since the app started are dropped.
    if (uid == null && auth != null && !auth.isLoading) NotificationInboxStore.shared.noRiderAtStart();
    if (uid == _uid) return;
    final before = _uid;
    _uid = uid;
    if (before != null) NotificationInboxStore.shared.clearFor(before).ignore();
    if (uid != null) NotificationInboxStore.shared.ensureLoaded(uid).ignore();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.read<AuthService?>();
    if (!identical(auth, _auth)) {
      _auth?.removeListener(_onAuth);
      _auth = auth;
      auth?.addListener(_onAuth);
      _onAuth();
    }
    final convoys = context.read<ConvoyService?>();
    if (!identical(convoys, _convoys)) {
      _convoys?.removeListener(_onConvoy);
      _convoys = convoys;
      convoys?.addListener(_onConvoy);
    }
    final push = context.read<PushService?>();
    if (identical(push, _push)) return;
    _openSub?.cancel();
    _msgSub?.cancel();
    _push = push;
    if (push == null) return;
    _openSub = push.opened.listen(_openWhenReady);
    _msgSub = push.messages.listen(_onForeground);
    final pending = push.takePendingOpen();
    if (pending != null) _openWhenReady(pending);
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuth);
    _convoys?.removeListener(_onConvoy);
    PushRouterHost.openPush = null;
    _bannerTimer?.cancel();
    _openSub?.cancel();
    _msgSub?.cancel();
    super.dispose();
  }

  Future<void> _openWhenReady(PushMessage m) async {
    // v3.62 Notifications centre: a tapped notification is listed there too (already read).
    NotificationInboxStore.shared.recordPush(type: m.type, payload: m.payload, title: m.title, body: m.body, opened: true).ignore();
    final route = m.route;
    if (route.destination == PushDestination.none) return;
    // Up to ~20 s for sign-in and the splash hand-over; then the push is dropped.
    for (var i = 0; i < 80; i++) {
      if (!mounted) return;
      final auth = context.read<AuthService?>();
      final ready = auth != null && auth.isAuthenticated && widget.navigatorKey.currentState != null && PushRouterHost.observer.firstScreenShown;
      if (ready) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!mounted) return;
    final auth = context.read<AuthService?>();
    if (auth == null || !auth.isAuthenticated) return;
    await _go(route, title: m.title);
  }

  Future<void> _go(PushRoute route, {String title = ''}) async {
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) return;
    switch (route.destination) {
      case PushDestination.friends:
        // v3.64 Accept / Not now on a friend request notification: answered signed in, then the Friends screen.
        final friends = context.read<FriendsService?>();
        if (route.action != null && route.requestId != null && friends != null) {
          final err = await friends.respond(route.requestId!, route.action == 'accept');
          _say(err ?? (route.action == 'accept' ? 'Friend request accepted' : 'Friend request declined'));
        }
        friends?.refreshFriends().ignore();
        if (navContext.mounted) await FriendsScreen.open(navContext);
      case PushDestination.crewInvites:
        // v3.64 Join / Not now on a community invite notification.
        final crews = context.read<CrewsService?>();
        if (route.action != null && route.inviteId != null && crews != null) {
          final err = await crews.respondInvite(route.inviteId!, route.action == 'accept');
          _say(err ?? (route.action == 'accept' ? 'You joined the community' : 'Invite declined'));
        }
        crews?.refresh().ignore();
        if (navContext.mounted) await CrewsScreen.open(navContext);
      case PushDestination.crewPoll:
        final crewId = route.crewId;
        if (crewId == null) return;
        context.read<CrewsService?>()?.refresh().ignore();
        // v3.62 club-hosted rides: a CLUB_RIDE_* push (rideId checked by PushRouting) opens the ride page itself;
        // with the switches off, the club page as before.
        final rideId = route.rideId;
        if (rideId != null && ClubRidesService.enabled) {
          await ClubRidePage.open(navContext, crewId, rideId);
          return;
        }
        await CrewDetailScreen.open(navContext, crewId);
      case PushDestination.rideInvite:
        final inviteId = route.inviteId;
        if (inviteId == null) return;
        final open = PushRouterHost.openRideInvite;
        if (open != null) await open(navContext, inviteId);
      case PushDestination.adminWarnings:
        context.read<AdminWarningsService?>()?.refresh().ignore();
      case PushDestination.membership:
        // A plan change (for example a plan activated in the rider's CoRoute account): re-read it.
        // No plan screen in the app any more (owner decision, Nov 11; Play payments policy).
        context.read<MembershipService?>()?.fetchMyMembership().ignore();
      // 3.56 admin "News and updates" pushes: the target screen chosen in the web admin.
      case PushDestination.home:
        Navigator.of(navContext).popUntil((r) => r.isFirst);
      case PushDestination.rideHistory:
        await Navigator.of(navContext).push(MaterialPageRoute<void>(builder: (_) => const TripHistoryScreen()));
      case PushDestination.settings:
        await SettingsScreen.open(navContext);
      case PushDestination.chat:
        final chatId = route.chatId;
        if (chatId == null) return;
        context.read<ChatService?>()?.refresh().ignore();
        await ChatThreadScreen.open(navContext, chatId: chatId, title: title.isNotEmpty ? title : 'Chat');
      case PushDestination.trip:
        final id = route.tripId;
        if (id == null) return;
        await openTripFromPush(navContext, route.type ?? '', id, route.action);
      // v3.64 (gateway src/push_events.js)
      case PushDestination.liveRide:
        // The first screen restores the live ride (and the cockpit); a fresh state comes with the re-join.
        context.read<RealtimeService?>()?.retryNow();
        Navigator.of(navContext).popUntil((r) => r.isFirst);
      case PushDestination.security:
        await Navigator.of(navContext).push(MaterialPageRoute<void>(builder: (_) => const AccountScreen()));
      case PushDestination.profile:
        await MyProfileScreen.open(navContext);
      // v3.62 QA: a moderated review opens My reviews (reviewsV2); off, my profile as before.
      case PushDestination.myReviews:
        final reviews = navContext.read<PlaceReviewService?>();
        if (reviews != null && navContext.featureOnNow(FeatureFlagsService.reviewsV2Flag)) {
          await MyReviewsScreenV362.open(navContext, reviews);
        } else {
          await MyProfileScreen.open(navContext);
        }
      // v3.62 Road cred pushes: the hub while `roadCred` is on; with it off nothing happens, as for any type the app
      // did not know before (the gateway sends these only while its own Road cred switch is on).
      case PushDestination.roadCred:
        if (navContext.featureOnNow(FeatureFlagsService.roadCredFlag) && navContext.read<RoadCredService?>() != null) {
          await RewHubScreen.open(navContext);
        }
      case PushDestination.appUpdate:
        await EngagementService.openStoreListing();
      // v3.62 rider feed: a comment or an answer on my post opens the post (the gateway sends it only while
      // `riderFeed` is on).
      case PushDestination.feedPost:
        final postId = route.postId;
        if (postId != null) await FeedPostScreen.open(navContext, postId);
      // v3.62 operator trips (only while operatorsV2 is on): the trip page, Operator mode (staff) or the business page.
      case PushDestination.operator:
        if (!OperatorsV2Service.enabled) return;
        final tripId = route.tripId;
        final operatorId = route.operatorId;
        if (tripId != null) {
          await OperatorTripPage.open(navContext, tripId, rideId: route.rideId);
        } else if (PushRouting.operatorStaffTypes.contains(route.type)) {
          await OperatorModeScreen.open(navContext, operatorId: operatorId);
        } else if (operatorId != null) {
          await OperatorPageScreen.open(navContext, operatorId);
        }
      case PushDestination.none:
        return;
    }
  }

  void _say(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || text.isEmpty) return;
    messenger.showSnackBar(SnackBar(persist: false, content: Text(text), behavior: SnackBarBehavior.floating));
  }

  /// A push while CoRoute is in front (its socket was not connected): refresh and offer "View".
  void _onForeground(PushMessage m) {
    if (!mounted) return;
    // v3.62 Notifications centre: listed before any early return below (an SOS push is listed after the fact too).
    NotificationInboxStore.shared.recordPush(type: m.type, payload: m.payload, title: m.title, body: m.body).ignore();
    final route = m.route;
    // v3.62: a group member's SOS came by push, so this phone's live link is down: reconnect at once (the
    // re-join brings the SOS card and alarm). The system notification is shown as well (native side).
    if (m.type == 'GROUP_SOS' || m.type == 'GROUP_SOS_RESOLVED') context.read<RealtimeService?>()?.retryNow();
    // v3.57.4: with delivery receipts the fallback push can follow an alarm this phone is already showing (socket
    // ALERT). Its system notification would be a second copy of the same alarm: removed (the in-app alarm stays).
    if (m.type == 'GROUP_SOS') {
      final open = context.read<ConvoyService?>()?.activeConvoy?.activeAlerts.where((a) => !a.resolved).map((a) => a.alertId).toList() ?? const <String>[];
      if (SosPushTwin.coveredInApp(type: m.type, alertId: m.payload['alertId'], openAlertIds: open)) {
        final id = SosPushTwin.notificationId(alertId: m.payload['alertId'], groupId: m.payload['groupId']);
        Future<void>.delayed(const Duration(milliseconds: 600), () {
          FlutterLocalNotificationsPlugin().cancel(id, tag: SosPushTwin.tag).catchError((Object _) {});
        });
      }
    }
    switch (route.destination) {
      case PushDestination.friends:
        context.read<FriendsService?>()?.refreshFriends().ignore();
      case PushDestination.crewInvites:
      case PushDestination.crewPoll:
        context.read<CrewsService?>()?.refresh().ignore();
      case PushDestination.adminWarnings:
        context.read<AdminWarningsService?>()?.refresh().ignore();
      case PushDestination.membership:
        // Plan changed while the app is open (its socket was not connected): unlock at once.
        context.read<MembershipService?>()?.fetchMyMembership().ignore();
      case PushDestination.chat:
        final chats = context.read<ChatService?>();
        chats?.refresh().ignore();
        // v3.60: no chat notice for the chat already open, and none while riding.
        if (chats != null && (chats.openChatId == route.chatId || chats.quiet)) return;
      case PushDestination.trip:
        // v3.64 planned trips: refresh My trips; no banner while an SOS is open (never on top of an emergency).
        context.read<TripPlansService?>()?.onPush(m.type, m.payload);
        if (context.read<ConvoyService?>()?.activeConvoy?.activeAlerts.any((a) => !a.resolved) ?? false) return;
      // v3.64 a ride update by push means this phone's live link was down: reconnect (the re-join brings the state).
      case PushDestination.liveRide:
        context.read<RealtimeService?>()?.retryNow();
      // v3.62 a new patch, level or award while the app is open: reload my Road cred (nothing while `roadCred` is off).
      case PushDestination.roadCred:
        context.read<RoadCredService?>()?.refresh().ignore();
      case PushDestination.rideInvite:
      case PushDestination.home:
      case PushDestination.rideHistory:
      case PushDestination.settings:
      case PushDestination.security:
      case PushDestination.profile:
      case PushDestination.myReviews:
      case PushDestination.appUpdate:
      case PushDestination.feedPost:
      case PushDestination.operator:
      case PushDestination.none:
        break;
    }
    final raw = m.body.isNotEmpty ? m.body : m.title;
    // 3.56: a partner perk is always labelled as one ("Partner perk · Speed Garage: ...").
    final label = PushKinds.labelFor(m.payload['kind']?.toString(), m.payload['partner']?.toString());
    final text = label == null || raw.isEmpty ? raw : '$label: $raw';
    if (text.isEmpty || route.destination == PushDestination.none) return;
    // 3.55: ride invites in the foreground get their own banner from the socket message
    // (RideInvitesService), so no second snackbar here.
    if (route.destination == PushDestination.rideInvite) return;
    // 3.55 follow-up: the socket already showed this event (a rider connected to the other gateway
    // node may get both): no second snackbar. The push's eventId matches the socket message's.
    if (!NoticeDedupe.shared.firstTime(m.payload['eventId'])) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    // v3.64 in front: the same buttons as the notification, in an in-app banner (lib/domain/notify/foreground_notice.dart).
    final convoy = context.read<ConvoyService?>()?.activeConvoy;
    final decision = ForegroundNotice.decide(
      type: m.type,
      actionsCsv: m.payload['actions']?.toString() ?? '',
      sosOpen: (convoy?.activeAlerts.any((a) => !a.resolved) ?? false) || (SafetyService.hasInstance && SafetyService.instance.emergencyOpen),
      inLiveRide: convoy != null,
      quiet: m.payload['silent']?.toString() == '1',
    );
    if (decision.show == ForegroundShow.none) return;
    if (decision.show == ForegroundShow.banner) {
      _showActionBanner(messenger, text, route, m.title, decision);
      return;
    }
    messenger.showSnackBar(SnackBar(persist: false, 
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      action: route.destination == PushDestination.adminWarnings
          ? null
          : SnackBarAction(label: 'View', onPressed: () => _go(route, title: m.title).ignore()),
    ));
  }

  Timer? _bannerTimer;

  /// An in-app banner with the notification's buttons; a button runs the same handler as the shade's button.
  void _showActionBanner(ScaffoldMessengerState messenger, String text, PushRoute route, String title, ForegroundDecision d) {
    _bannerTimer?.cancel();
    messenger.hideCurrentMaterialBanner();
    if (d.vibrate) HapticFeedback.lightImpact();
    void close() {
      _bannerTimer?.cancel();
      messenger.hideCurrentMaterialBanner();
    }
    messenger.showMaterialBanner(MaterialBanner(
      content: Semantics(liveRegion: true, child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis)),
      leading: const Icon(Icons.notifications_active_outlined),
      actions: [
        for (final b in d.buttons)
          TextButton(
            onPressed: () {
              close();
              _go(route.withAction(b.id), title: title).ignore();
            },
            child: Text(b.label),
          ),
        TextButton(
          onPressed: () {
            close();
            _go(route, title: title).ignore();
          },
          child: const Text('View'),
        ),
        IconButton(tooltip: 'Dismiss', onPressed: close, icon: const Icon(Icons.close_rounded)),
      ],
    ));
    _bannerTimer = Timer(const Duration(seconds: 15), () {
      if (mounted) messenger.hideCurrentMaterialBanner();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
