// v3.64 profiles everywhere (docs/profiles_everywhere_v364.md): one description of "another rider" for every
// screen, and the rules for opening their profile. Pure Dart (no Flutter) so it is unit tested.

import 'username_rules.dart';

/// `/api/avatars/<id>` or `/api/covers/<id>` from our gateway only (never a third-party URL).
String? _apiImage(Object? v, String prefix) {
  final s = v?.toString() ?? '';
  return s.startsWith(prefix) ? s : null;
}

final RegExp _userIdRe = RegExp(r'^usr_[a-z0-9_]{1,64}$');
final RegExp _usernameRe = RegExp(r'^[A-Za-z0-9_]{2,20}$');

/// Another rider as a screen shows them: picture, username, first name. [unavailable]: deleted, suspended or a
/// block either way (shown as "Rider", no picture, no profile).
class PersonRef {
  final String? userId;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final bool unavailable;

  const PersonRef({this.userId, this.username = '', this.displayName = '', this.avatarUrl, this.unavailable = false});

  /// From a gateway person card ({userId?, username, displayName|firstName|name, avatarUrl, unavailable?}).
  factory PersonRef.fromJson(Map raw) {
    final name = (raw['displayName'] ?? raw['firstName'] ?? '').toString().trim();
    final un = raw['username']?.toString().trim() ?? '';
    final id = raw['userId']?.toString();
    return PersonRef(
      userId: id != null && id.isNotEmpty ? id : null,
      username: _usernameRe.hasMatch(un) ? un : '',
      displayName: name.length > 20 ? name.substring(0, 20) : name,
      avatarUrl: _apiImage(raw['avatarUrl'], '/api/avatars/'),
      unavailable: raw['unavailable'] == true,
    );
  }

  /// What the screen writes: username (unique, what riders search for), else the first name, else "Rider".
  String get label => unavailable ? 'Rider' : (username.isNotEmpty ? username : (displayName.isNotEmpty ? displayName : 'Rider'));

  /// Initials for the circle when there is no picture.
  String get initials => avatarInitials(displayName.isNotEmpty && !unavailable ? displayName : label);

  /// The picture to load (none for an unavailable rider).
  String? get picture => unavailable ? null : avatarUrl;

  /// True when the profile can be opened: a username, or an id plus a shared context (ride / trip / crew).
  bool canOpen({String? groupId, String? tripId, String? crewId}) => profilePath(groupId: groupId, tripId: tripId, crewId: crewId) != null;

  /// The gateway path of the profile: by username, else by id with ONE shared context (the gateway answers 404
  /// otherwise). Null when it can not be opened.
  String? profilePath({String? groupId, String? tripId, String? crewId}) {
    if (unavailable) return null;
    if (username.isNotEmpty) return '/users/${Uri.encodeComponent(username)}/profile';
    final id = userId;
    if (id == null || !_userIdRe.hasMatch(id)) return null;
    final q = (groupId ?? '').isNotEmpty
        ? 'group=${Uri.encodeQueryComponent(groupId!)}'
        : (tripId ?? '').isNotEmpty
            ? 'trip=${Uri.encodeQueryComponent(tripId!)}'
            : (crewId ?? '').isNotEmpty
                ? 'crew=${Uri.encodeQueryComponent(crewId!)}'
                : '';
    return q.isEmpty ? null : '/users/id/$id/profile?$q';
  }

  /// Screen reader text of a tappable picture or name.
  String get semantics => canOpen() || userId != null ? "Open $label's profile" : label;
}

/// How a profile opens: a full screen normally; a sheet over the live ride cockpit (the ride is never left).
enum ProfileOpenMode { screen, sheet }

ProfileOpenMode profileOpenModeFor({required bool overLiveRide}) => overLiveRide ? ProfileOpenMode.sheet : ProfileOpenMode.screen;

/// Profile actions the gateway allows (`actions` in the profile answer), in the order the screen shows them.
const List<String> kProfileActionOrder = [
  'edit', 'accept_friend', 'add_friend', 'message', 'invite_to_trip', 'cancel_request', 'remove_friend', 'unblock', 'block', 'report',
];

/// The known actions in screen order (unknown ones are ignored, so a newer gateway never breaks an older app).
List<String> profileActionsOf(Object? raw) {
  if (raw is! List) return const [];
  final set = raw.map((e) => e.toString()).toSet();
  return [for (final a in kProfileActionOrder) if (set.contains(a)) a];
}

/// Report reasons the gateway accepts, with the words the sheet shows.
const List<(String, String)> kReportReasons = [
  ('abuse', 'Abuse or harassment'),
  ('unsafe_riding', 'Unsafe riding'),
  ('fake_profile', 'Fake profile'),
  ('inappropriate_photo', 'Inappropriate photo'),
  ('spam', 'Spam'),
  ('other', 'Something else'),
];

/// Cover image path from the gateway, or null.
String? coverImageOf(Object? v) => _apiImage(v, '/api/covers/');
