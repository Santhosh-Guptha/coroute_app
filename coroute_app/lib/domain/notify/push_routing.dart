import 'dart:convert';

import '../trips/trip_plan.dart';

/// 3.55 push notifications: where a tapped push (or a push received with the app open) leads.
/// Pure Dart (no Flutter), so the map is unit-tested (test/push_routing_355_test.dart).
///
/// Types come from the gateway (gateway/src/push.js). Every id is checked before use: the
/// activity that receives a tap is exported, so the extras are treated as untrusted input.
enum PushDestination {
  /// Friends screen (requests and friends).
  friends,

  /// Crews screen (crew invites are listed at the top).
  crewInvites,

  /// One crew's page (its polls); needs [PushRoute.crewId].
  crewPoll,

  /// The ride invitation screen; needs [PushRoute.inviteId].
  rideInvite,

  /// Moderator warnings (shown on Home): refresh them.
  adminWarnings,

  /// Plan / membership page.
  membership,

  /// 3.56 admin "News and updates" targets (a fixed list; never a plans or offers screen).
  home,
  rideHistory,
  settings,

  /// v3.60 a friend or community chat; needs [PushRoute.chatId].
  chat,

  /// v3.64 a planned trip (TRIP_* pushes); needs [PushRoute.tripId]; [PushRoute.action] = a tapped button.
  trip,

  /// v3.64 the live ride (RIDE_* updates): back to the first screen, which restores the live ride.
  liveRide,

  /// v3.64 Security (sessions, password, 2-step): SECURITY_* pushes.
  security,

  /// v3.64 my profile (review points and my reviews): REVIEW_* pushes.
  profile,

  /// v3.62 QA: my reviews (REVIEW_MODERATED): My reviews while `reviewsV2` is on, else my profile as before.
  myReviews,

  /// v3.64 app update available (opens the store page through the update service).
  appUpdate,

  /// v3.62 Road cred (PATCH_EARNED, LEVEL_UP, AWARD_WON): the Road cred hub; Profile while `roadCred` is off.
  roadCred,

  /// Unknown type or bad ids: nothing happens.
  none,
}

class PushRoute {
  final PushDestination destination;
  final String? crewId;
  final String? pollId;
  final String? inviteId;
  final String? requestId;
  final String? chatId;
  final String? tripId;
  final String? action;
  final String? type;

  const PushRoute(this.destination, {this.crewId, this.pollId, this.inviteId, this.requestId, this.chatId, this.tripId, this.action, this.type});

  static const PushRoute nowhere = PushRoute(PushDestination.none);

  /// The same route with a notification button's action (v3.64 in-app banner buttons).
  PushRoute withAction(String a) => PushRoute(destination, crewId: crewId, pollId: pollId, inviteId: inviteId, requestId: requestId, chatId: chatId, tripId: tripId, action: a, type: type);

  @override
  String toString() => 'PushRoute($destination, crew: $crewId, poll: $pollId, invite: $inviteId, request: $requestId)';
}

class PushRouting {
  PushRouting._();

  /// Every type the app knows how to open.
  static const Set<String> knownTypes = {
    'FRIEND_REQUEST',
    'FRIEND_ACCEPTED',
    'CREW_INVITE',
    'POLL_CREATED',
    'RIDE_INVITE',
    'ADMIN_WARNING',
    'NEWS',
    // v3.60 communities and chat
    'CHAT_MESSAGE',
    'CREW_JOIN_REQUEST',
    'CREW_JOIN_APPROVED',
    'CREW_RIDE_NEW',
    // v3.62 a group member's SOS (and its close) while this phone had no live connection
    'GROUP_SOS',
    'GROUP_SOS_RESOLVED',
    // v3.58.2 Calm Alerts (peer ask & all-clear push)
    'SOS_CHECK_ASK',
    'SOS_CLEAR',
    // v3.64 planned trips (gateway src/trip_plans.js)
    ...TripPush.types,
    // v3.64 push notifications for everything (gateway src/push_events.js, docs/push_catalogue_v364.md)
    ...moreTypes,
    // v3.62 Road cred and club join conditions (gateway src/road_cred.js, push_catalogue.js; UPPER_CASE ids)
    ...roadCredTypes,
  };

  /// v3.62 Road cred pushes. Data carries ids and names only (badgeId, level, awardId, crewId).
  static const Set<String> roadCredTypes = {'PATCH_EARNED', 'LEVEL_UP', 'AWARD_WON', 'CLUB_ELIGIBLE'};

  /// v3.64 the rest of the catalogue (ride updates, crews, reviews, security, account, updates).
  static const Set<String> moreTypes = {
    'RIDE_JOIN_REQUEST', 'RIDE_REGROUP', 'RIDE_LEAD_CHANGED', 'RIDE_ROLE_CHANGED', 'RIDE_ROUTE_CHANGED',
    'RIDE_PAUSED', 'RIDE_RESUMED', 'RIDE_WEATHER', 'RIDE_ENDED',
    'CREW_ROLE_CHANGED', 'CREW_REMOVED', 'CREW_DELETED', 'CREW_RIDE_ANSWER', 'CREW_RIDE_CANCELLED',
    'REVIEW_MODERATED',
    'SECURITY_NEW_DEVICE', 'SECURITY_PASSWORD_CHANGED', 'SECURITY_EMAIL_CHANGED', 'SECURITY_MFA_CHANGED',
    'SECURITY_RECOVERY_USED', 'SECURITY_ACCOUNT_LOCKED',
    'EMAIL_CONFIRM_REMINDER', 'DIAG_LOG_REQUEST', 'APP_UPDATE',
  };

  /// Notification buttons the app acts on for a type (same lists as CoRouteMessagingService.kt). Trip buttons
  /// are in TripPush.
  static const Map<String, Set<String>> actionsByType = {
    'FRIEND_REQUEST': {'accept', 'decline'},
    'CREW_INVITE': {'accept', 'decline'},
  };

  /// A tapped button of a non-trip push, or null when it is not allowed for that type.
  static String? actionOf(String type, Map<String, String> payload) {
    final a = payload['action'];
    if (a == null) return null;
    return (actionsByType[type] ?? const <String>{}).contains(a) ? a : null;
  }

  /// Screens an admin push (NEWS) may open: the `target` data field. Anything else opens Home.
  static const Map<String, PushDestination> newsTargets = {
    'home': PushDestination.home,
    'friends': PushDestination.friends,
    'crews': PushDestination.crewInvites,
    'rides': PushDestination.rideHistory,
    'settings': PushDestination.settings,
  };

  static final RegExp _id = RegExp(r'^[A-Za-z0-9_\-:.]{1,80}$');
  static final RegExp _type = RegExp(r'^[A-Z][A-Z0-9_]{2,31}$'); // v3.64: digits too (TRIP_REMINDER_HOUR)

  /// A safe id or null.
  static String? idOf(Object? v) {
    if (v is! String) return null;
    final s = v.trim();
    return _id.hasMatch(s) ? s : null;
  }

  /// The payload extra (a JSON object of strings) as a map; anything else is an empty map.
  static Map<String, String> decodePayload(Object? raw) {
    Object? v = raw;
    if (v is String) {
      if (v.isEmpty || v.length > 4096) return const {};
      try {
        v = jsonDecode(v);
      } catch (_) {
        return const {};
      }
    }
    if (v is! Map) return const {};
    final out = <String, String>{};
    v.forEach((k, val) {
      if (k is String && (val is String || val is num || val is bool)) out[k] = '$val';
    });
    return out;
  }

  /// Where [type] with [payload] leads.
  static PushRoute routeFor(String? type, Map<String, String> payload) {
    if (type == null || !_type.hasMatch(type)) return PushRoute.nowhere;
    switch (type) {
      case 'FRIEND_REQUEST':
      case 'FRIEND_ACCEPTED':
        return PushRoute(PushDestination.friends, requestId: idOf(payload['requestId']), action: actionOf(type, payload), type: type);
      case 'CREW_INVITE':
        return PushRoute(PushDestination.crewInvites, crewId: idOf(payload['crewId']), inviteId: idOf(payload['inviteId']), action: actionOf(type, payload), type: type);
      case 'POLL_CREATED':
        final crewId = idOf(payload['crewId']);
        if (crewId == null) return const PushRoute(PushDestination.crewInvites);
        return PushRoute(PushDestination.crewPoll, crewId: crewId, pollId: idOf(payload['pollId']));
      case 'RIDE_INVITE':
        final inviteId = idOf(payload['inviteId']);
        if (inviteId == null) return PushRoute.nowhere;
        return PushRoute(PushDestination.rideInvite, inviteId: inviteId);
      case 'ADMIN_WARNING':
        return const PushRoute(PushDestination.adminWarnings);
      case 'CHAT_MESSAGE':
        final chatId = idOf(payload['chatId']);
        return chatId == null ? PushRoute.nowhere : PushRoute(PushDestination.chat, chatId: chatId);
      case 'CREW_JOIN_REQUEST':
      case 'CREW_JOIN_APPROVED':
      case 'CREW_RIDE_NEW':
      case 'CREW_ROLE_CHANGED':
      case 'CREW_RIDE_ANSWER':
      case 'CREW_RIDE_CANCELLED':
        final crewId = idOf(payload['crewId']);
        return crewId == null ? const PushRoute(PushDestination.crewInvites) : PushRoute(PushDestination.crewPoll, crewId: crewId);
      case 'NEWS':
        return PushRoute(newsTargets[payload['target']] ?? PushDestination.home);
      // v3.64 (gateway src/push_events.js)
      case 'CREW_REMOVED':
      case 'CREW_DELETED':
        return const PushRoute(PushDestination.crewInvites);
      case 'RIDE_JOIN_REQUEST':
      case 'RIDE_REGROUP':
      case 'RIDE_LEAD_CHANGED':
      case 'RIDE_ROLE_CHANGED':
      case 'RIDE_ROUTE_CHANGED':
      case 'RIDE_PAUSED':
      case 'RIDE_RESUMED':
      case 'RIDE_WEATHER':
        return PushRoute(PushDestination.liveRide, type: type);
      case 'RIDE_ENDED':
        return const PushRoute(PushDestination.rideHistory);
      case 'REVIEW_MODERATED':
        return const PushRoute(PushDestination.myReviews);
      case 'SECURITY_NEW_DEVICE':
      case 'SECURITY_PASSWORD_CHANGED':
      case 'SECURITY_EMAIL_CHANGED':
      case 'SECURITY_MFA_CHANGED':
      case 'SECURITY_RECOVERY_USED':
      case 'SECURITY_ACCOUNT_LOCKED':
        return PushRoute(PushDestination.security, type: type);
      case 'EMAIL_CONFIRM_REMINDER':
      case 'DIAG_LOG_REQUEST':
        return const PushRoute(PushDestination.home);
      case 'APP_UPDATE':
        return const PushRoute(PushDestination.appUpdate);
      // v3.62 Road cred: the hub (it shows a patch reveal or the level-up for what is new).
      case 'PATCH_EARNED':
      case 'LEVEL_UP':
      case 'AWARD_WON':
        return PushRoute(PushDestination.roadCred, crewId: idOf(payload['crewId']), type: type);
      // v3.62 "remind me when I qualify": the club's page.
      case 'CLUB_ELIGIBLE':
        final crewId = idOf(payload['crewId']);
        return crewId == null ? const PushRoute(PushDestination.crewInvites) : PushRoute(PushDestination.crewPoll, crewId: crewId, type: type);
      // v3.62: back to the ride (the first screen restores the live ride; its re-join brings the SOS card).
      case 'GROUP_SOS':
      case 'GROUP_SOS_RESOLVED':
      case 'SOS_CHECK_ASK':
      case 'SOS_CLEAR':
        return const PushRoute(PushDestination.home);
    }
    final trip = TripPush.parse(type, payload);
    if (trip != null) return PushRoute(PushDestination.trip, tripId: trip.tripId, action: trip.action, type: trip.type);
    if (type.startsWith('SUBSCRIPTION')) return const PushRoute(PushDestination.membership);
    return PushRoute.nowhere;
  }
}
