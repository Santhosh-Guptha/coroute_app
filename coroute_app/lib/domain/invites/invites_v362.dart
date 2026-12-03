// v3.62 wave 4 invites (design canvas "CoRoute v3.62 Redesign", boards Invite_*): the pure rules behind the invite
// screens. Pure Dart, tested without a device.
//
// Only what the gateway really supports is modelled here:
//  * the 6-character ride and trip codes (gateway/src/convoys.js CODE_ALPHABET and trip_plans.js: no 0, O, 1, I or L);
//  * going / maybe / no answer from `TripDetail.riders` (the gateway leaves declined riders out of the list, so
//    "Can't go" is a count only);
//  * seats left from `riderLimit`;
//  * the join answer codes of POST /convoys/join (RIDE_ENDED, CONVOY_FULL, JOIN_DECLINED, the 404 for a wrong code).
// Link expiry, "Seen", reminders to riders who have not answered, removing an invite and join requests for planned
// trips have no gateway endpoint yet, so nothing here pretends they exist.

import '../social/friends_models.dart';
import '../trips/trip_plan.dart';

/// The privacy and safety lines of the invite boards, word for word. Tests check them.
class InviteTexts {
  InviteTexts._();

  /// Invite_Main footer (also the v3.64 invite sheet's line).
  static const String invitedNotice = 'Invited riders get a notification. Nobody shares location until the ride starts.';

  /// Invite_Received.
  static const String yesNoLocation = 'Saying yes does not share your location. Sharing starts only when the ride starts and you tap Join ride.';

  /// Invite_JoinWithCode.
  static const String joinShares =
      'New riders may wait a moment while the host lets them in. Joining shares your live location with this group while you ride, like any group ride.';

  /// Invite_ClubInvite (the invitee's card).
  static const String clubSees =
      'Clubs see your username and first name, and your live position only during their rides. Your phone, e-mail and Medical ID stay private.';

  /// Invite_ClubInvite (the sender's sheet, private crews).
  static const String privateCrew = 'Private crew: riders with the code ask to join and you approve.';

  /// Invite_Methods, under the code.
  static const String codeAlphabet = '6 letters and numbers. No 0, O, 1, I or L, so nobody mixes them up.';

  /// Invite_Methods, under the QR.
  static const String qrHint = 'Riders scan this at the meeting point.';

  /// Invite_RowMenu, under the knock sheet.
  static String declineAgain(String name) => 'If you decline, $name can ask again in a few minutes.';
}

/// The 6-character codes riders type. The alphabet is the gateway's (convoys.js, trip_plans.js).
class JoinCode {
  JoinCode._();

  static const int length = 6;
  static const String alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// Upper case, letters and digits only, at most [length]. Look-alikes are kept as typed: the gateway answers a
  /// wrong code, the phone never guesses.
  static String clean(String raw) {
    final s = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return s.length > length ? s.substring(0, length) : s;
  }

  static bool complete(String code) => clean(code).length == length;

  /// The characters of [code] in [length] boxes ('' for an empty box).
  static List<String> boxes(String code) {
    final c = clean(code);
    return [for (var i = 0; i < length; i++) i < c.length ? c[i] : ''];
  }
}

/// What a code join answered, for the Invite_JoinWithCode states.
enum JoinOutcome { wrongCode, ended, full, plannedTrip, waiting, declined, other }

class JoinOutcomes {
  JoinOutcomes._();

  /// The gateway's error code (and HTTP-ish message) to a board state. Null code with a message = [JoinOutcome.other].
  static JoinOutcome of(String? code, String? message) {
    switch (code) {
      case 'RIDE_ENDED':
        return JoinOutcome.ended;
      case 'CONVOY_FULL':
        return JoinOutcome.full;
      case 'JOIN_DECLINED':
        return JoinOutcome.declined;
      case 'TRIP_PLANNED':
        return JoinOutcome.plannedTrip;
    }
    final m = (message ?? '').toLowerCase();
    if (m.contains('no active') || m.contains('invalid join code') || m.contains('not found')) return JoinOutcome.wrongCode;
    return JoinOutcome.other;
  }

  /// The board's title for a state (the gateway's own message goes under it).
  static String title(JoinOutcome o) => switch (o) {
        JoinOutcome.wrongCode => 'No ride with this code. Check it with the host and try again.',
        JoinOutcome.ended => 'This ride has ended.',
        JoinOutcome.full => 'This ride is full.',
        JoinOutcome.plannedTrip => 'Opens the invitation so you can say Count me in.',
        JoinOutcome.waiting => 'Waiting for the host',
        JoinOutcome.declined => 'The host did not let you in this time.',
        JoinOutcome.other => '',
      };

  /// The board's second line, when it adds something the gateway does not say.
  static String hint(JoinOutcome o) => switch (o) {
        JoinOutcome.ended => 'Ask the host for a fresh code.',
        JoinOutcome.full => 'The host can make room.',
        JoinOutcome.declined => 'You can ask again in a few minutes.',
        _ => '',
      };
}

/// The filter chips of Invite_Main.
enum InviteFilter {
  all('All'),
  recent('Recent'),
  friends('Friends'),
  crews('Crews'),
  clubs('Clubs');

  const InviteFilter(this.label);
  final String label;
}

/// One rider row of Invite_Main's "Your usual pack".
class PackPick {
  const PackPick({required this.username, required this.name, required this.line, this.avatarUrl, this.already = false});
  final String username;
  final String name;
  final String line;
  final String? avatarUrl;

  /// Already on the trip (invited, going or maybe): shown, not pickable.
  final bool already;
}

class InviteRules {
  InviteRules._();

  /// The gateway's cap of usernames per POST /trips/:id/invite (trip_plans.js INVITES_PER_REQUEST).
  static const int perRequest = 25;

  /// "Rode together 4 times" or "Friend · @priya_rides" (FriendEntry.trips is the gateway's count).
  static String friendLine(FriendEntry f) =>
      f.trips > 0 ? 'Rode together ${f.trips} ${f.trips == 1 ? 'time' : 'times'}' : (f.username.isEmpty ? 'Friend' : 'Friend · @${f.username}');

  /// Friends for "Your usual pack": the ones I rode with most first (then by name), matched by [query] on name or
  /// username, with riders already on the trip marked. [recentOnly] keeps riders I rode with at least once.
  static List<PackPick> usualPack(List<FriendEntry> friends, {String query = '', Set<String> onTrip = const {}, bool recentOnly = false}) {
    final q = query.trim().toLowerCase().replaceFirst('@', '');
    final list = [
      for (final f in friends)
        if (f.username.isNotEmpty && (q.isEmpty || f.username.toLowerCase().contains(q) || f.displayName.toLowerCase().contains(q)) && (!recentOnly || f.trips > 0)) f,
    ]..sort((a, b) {
        final t = b.trips.compareTo(a.trips);
        return t != 0 ? t : nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
      });
    return [
      for (final f in list)
        PackPick(username: f.username, name: nameOf(f), line: onTrip.contains(f.username.toLowerCase()) ? 'Already invited' : friendLine(f), avatarUrl: f.avatarUrl, already: onTrip.contains(f.username.toLowerCase())),
    ];
  }

  static String nameOf(FriendEntry f) => f.displayName.trim().isEmpty ? f.username : f.displayName.trim();

  /// Usernames (lower case) already on the trip, from the detail's riders (the gateway sends usernames with v3.64
  /// profiles; older answers leave them blank and nothing is marked).
  static Set<String> onTrip(TripDetail? d) => {
        for (final r in d?.riders ?? const <TripRider>[])
          if (r.username.isNotEmpty) r.username.toLowerCase(),
      };

  /// Seats left, or null when the trip has no limit.
  static int? seatsLeft(TripSummary s) => s.riderLimit <= 0 ? null : (s.riderLimit - s.counts.going).clamp(0, s.riderLimit);

  /// "11 riders in your pack so far" counts the riders going (the host included by the gateway) plus the new picks.
  static int packSoFar(TripSummary s, int picks) => s.counts.going + picks;

  /// "Send 11 invites" (one per rider picked plus one per crew or club stamped).
  static String sendLabel(int riders, int crews) {
    final n = riders + crews;
    if (n == 0) return 'Pick riders';
    return 'Send $n ${n == 1 ? 'invite' : 'invites'}';
  }

  /// The answer of POST /trips/:id/invite in one line ("3 invitations sent, trip is full").
  static String resultLine(Object? data, {required int fallbackSent}) {
    final results = data is Map ? data['results'] : null;
    var sent = 0, full = 0, other = 0;
    if (results is List) {
      for (final x in results.whereType<Map>()) {
        switch ('${x['status']}') {
          case 'INVITED':
            sent++;
          case 'FULL':
            full++;
          default:
            other++;
        }
      }
    } else {
      sent = fallbackSent;
    }
    final parts = [
      if (sent > 0) '$sent ${sent == 1 ? 'invitation' : 'invitations'} sent',
      if (full > 0) 'trip is full',
      if (other > 0) '$other already invited or not friends',
    ];
    return parts.isEmpty ? 'Done' : parts.join(', ');
  }
}

/// Invite_Status: the riders grouped the way the board shows them.
class InviteStatusGroups {
  const InviteStatusGroups({this.going = const [], this.maybe = const [], this.noAnswer = const [], this.cantGo = 0});
  final List<TripRider> going;
  final List<TripRider> maybe;
  final List<TripRider> noAnswer;

  /// The gateway leaves declined riders out of the list: only their number is known.
  final int cantGo;

  int get goingCount => going.length;

  static InviteStatusGroups of(TripDetail d) {
    final going = <TripRider>[], maybe = <TripRider>[], none = <TripRider>[];
    for (final r in d.riders) {
      switch (r.rsvp) {
        case TripRsvp.going:
          going.add(r);
        case TripRsvp.maybe:
          maybe.add(r);
        case TripRsvp.invited:
          none.add(r);
        case TripRsvp.declined:
        case TripRsvp.none:
          break;
      }
    }
    // Host first, then co-hosts, then by name.
    int rank(TripRider r) => r.role == TripRole.host ? 0 : (r.role == TripRole.cohost ? 1 : 2);
    int cmp(TripRider a, TripRider b) {
      final x = rank(a).compareTo(rank(b));
      return x != 0 ? x : a.firstName.toLowerCase().compareTo(b.firstName.toLowerCase());
    }

    going.sort(cmp);
    maybe.sort(cmp);
    none.sort(cmp);
    return InviteStatusGroups(going: going, maybe: maybe, noAnswer: none, cantGo: d.summary.counts.declined);
  }

  /// The line under a rider ("Going · checklist 5 of 6", "Maybe", "Invited").
  static String line(TripRider r) {
    final base = switch (r.rsvp) {
      TripRsvp.going => 'Going',
      TripRsvp.maybe => 'Maybe',
      TripRsvp.invited => 'Invited',
      TripRsvp.declined => "Can't go",
      TripRsvp.none => '',
    };
    final ready = r.ready;
    if (ready != null && ready.total > 0 && r.rsvp != TripRsvp.invited) return '$base · checklist ${ready.done} of ${ready.total}';
    return base;
  }
}

/// Invite_RowMenu: which options a rider row offers, from what the gateway supports.
enum RowOption { cohost, nudge, message, profile }

class RowOptions {
  RowOptions._();

  /// * Make co-host: only the host, for a rider who is going or maybe and not already co-host (POST /cohost).
  /// * Give a nudge: the gateway's nudge is a checklist reminder, for going / maybe riders with open items
  ///   (POST /nudge answers 422 NOT_GOING otherwise).
  /// * Message: the trip chat, when the trip has one I can write in.
  /// * View profile: when the gateway sent a username.
  static List<RowOption> of(TripSummary s, TripRider r, {required String myUserId}) {
    if (r.userId == myUserId) return const [];
    final inTrip = r.rsvp == TripRsvp.going || r.rsvp == TripRsvp.maybe;
    final ready = r.ready;
    return [
      if (s.myRole == TripRole.host && inTrip && r.role == TripRole.rider) RowOption.cohost,
      if (s.isHostish && inTrip && ready != null && ready.total > 0 && ready.done < ready.total) RowOption.nudge,
      if (s.chatAccess == TripChatAccess.write) RowOption.message,
      if (r.username.isNotEmpty) RowOption.profile,
    ];
  }
}
