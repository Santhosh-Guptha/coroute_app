import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/friends_service.dart';
import '../../domain/social/person_ref.dart';
import '../social/rider_profile_screen.dart';
import '../social/user_avatar.dart';

/// v3.64 profiles everywhere (docs/profiles_everywhere_v364.md): the ONE way a screen shows another rider.
/// Their picture (or initials) and name; a tap opens their profile: a full screen normally, a sheet over the live
/// ride cockpit ([overLiveRide]) so the ride is never left. Unavailable riders (deleted, blocked) are "Rider" and
/// open nothing.
///
/// [groupId] / [tripId] / [crewId]: the shared place, needed when only the rider's id is known (the gateway opens a
/// profile by id only for riders who share a ride, trip or crew).
Future<void> openPersonProfile(
  BuildContext context,
  PersonRef person, {
  String? groupId,
  String? tripId,
  String? crewId,
  bool overLiveRide = false,
}) async {
  final path = person.profilePath(groupId: groupId, tripId: tripId, crewId: crewId);
  if (path == null) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text("This rider's profile isn't available.")));
    return;
  }
  switch (profileOpenModeFor(overLiveRide: overLiveRide)) {
    case ProfileOpenMode.sheet:
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: AppTheme.bg,
        builder: (_) => FractionallySizedBox(
          heightFactor: 0.9,
          child: RiderProfileScreen.at(path: path, username: person.username, asSheet: true),
        ),
      );
    case ProfileOpenMode.screen:
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RiderProfileScreen.at(path: path, username: person.username)));
  }
}

/// A rider's picture that opens their profile (at least 44 px to tap, even when the picture is smaller).
class PersonAvatar extends StatelessWidget {
  final PersonRef person;
  final double size;
  final String? groupId;
  final String? tripId;
  final String? crewId;
  final bool overLiveRide;

  /// False: just the picture (e.g. inside a row that opens the profile itself).
  final bool tappable;

  /// Optional small badge at the bottom right (role, "going" tick, online dot).
  final Widget? badge;

  const PersonAvatar({
    super.key,
    required this.person,
    this.size = 40,
    this.groupId,
    this.tripId,
    this.crewId,
    this.overLiveRide = false,
    this.tappable = true,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    Widget pic = UserAvatar(label: person.unavailable ? 'Rider' : (person.displayName.isNotEmpty ? person.displayName : person.label), avatarUrl: person.picture, size: size);
    if (badge != null) {
      pic = Stack(clipBehavior: Clip.none, children: [pic, Positioned(right: -2, bottom: -2, child: badge!)]);
    }
    final canOpen = tappable && !person.unavailable && (person.username.isNotEmpty || person.userId != null);
    if (!canOpen) return Semantics(label: person.label, image: true, excludeSemantics: true, child: pic);
    return Semantics(
      button: true,
      label: person.semantics,
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: () => openPersonProfile(context, person, groupId: groupId, tripId: tripId, crewId: crewId, overLiveRide: overLiveRide),
      child: InkResponse(
        radius: (size < 44 ? 44 : size) / 2 + 4,
        onTap: () => openPersonProfile(context, person, groupId: groupId, tripId: tripId, crewId: crewId, overLiveRide: overLiveRide),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(widthFactor: 1, heightFactor: 1, child: pic),
        ),
      ),
    );
  }
}

/// A row: picture, name (username) and an optional subtitle / trailing widget. The whole row opens the profile.
class PersonTile extends StatelessWidget {
  final PersonRef person;
  final String? subtitle;
  final Widget? trailing;
  final double avatarSize;
  final String? groupId;
  final String? tripId;
  final String? crewId;
  final bool overLiveRide;

  /// Shown under the name instead of the username line (e.g. "Going", "Host").
  final Widget? badge;

  const PersonTile({
    super.key,
    required this.person,
    this.subtitle,
    this.trailing,
    this.avatarSize = 44,
    this.groupId,
    this.tripId,
    this.crewId,
    this.overLiveRide = false,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final name = person.unavailable ? 'Rider' : (person.displayName.isNotEmpty ? person.displayName : person.label);
    final handle = !person.unavailable && person.username.isNotEmpty && person.username != name ? '@${person.username}' : '';
    final sub = [if (handle.isNotEmpty) handle, if ((subtitle ?? '').isNotEmpty) subtitle!].join(' · ');
    final canOpen = !person.unavailable && (person.username.isNotEmpty || person.userId != null);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          PersonAvatar(person: person, size: avatarSize, tappable: false, badge: badge),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
              if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ]),
      ),
    );
    if (!canOpen) return Semantics(label: name, child: row);
    return Semantics(
      button: true,
      label: '${person.semantics}${sub.isNotEmpty ? ', $sub' : ''}',
      child: InkWell(
        onTap: () => openPersonProfile(context, person, groupId: groupId, tripId: tripId, crewId: crewId, overLiveRide: overLiveRide),
        child: row,
      ),
    );
  }
}

/// A compact pill: small picture + first name, opens the profile (lists of riders in cards and chips).
class PersonChip extends StatelessWidget {
  final PersonRef person;
  final String? groupId;
  final String? tripId;
  final String? crewId;
  final bool overLiveRide;
  const PersonChip({super.key, required this.person, this.groupId, this.tripId, this.crewId, this.overLiveRide = false});

  @override
  Widget build(BuildContext context) {
    final name = person.unavailable ? 'Rider' : (person.displayName.isNotEmpty ? person.displayName : person.label);
    final canOpen = !person.unavailable && (person.username.isNotEmpty || person.userId != null);
    final chip = Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
      decoration: BoxDecoration(color: AppTheme.surface, borderRadius: BorderRadius.circular(22), border: Border.all(color: AppTheme.border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        UserAvatar(label: name, avatarUrl: person.picture, size: 28),
        const SizedBox(width: 8),
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: AppTheme.text)),
      ]),
    );
    if (!canOpen) return Semantics(label: name, child: chip);
    return Semantics(
      button: true,
      label: person.semantics,
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: () => openPersonProfile(context, person, groupId: groupId, tripId: tripId, crewId: crewId, overLiveRide: overLiveRide),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => openPersonProfile(context, person, groupId: groupId, tripId: tripId, crewId: crewId, overLiveRide: overLiveRide),
        child: chip,
      ),
    );
  }
}

/// A rider of the current ride by id: their picture from the ride's people list (FriendsService caches it per
/// ride), initials until it loads or when the gateway has none. [ringColor] keeps the safety / status ring around
/// the picture (an SOS ring is never hidden behind a photo). Tap: their profile as a sheet over the ride.
class GroupRiderAvatar extends StatelessWidget {
  final String groupId;
  final String userId;
  final String name;
  final double size;
  final Color? ringColor;
  final bool tappable;

  /// True (default) over the live ride: the profile opens as a sheet. False after a ride (a full screen).
  final bool overLiveRide;
  const GroupRiderAvatar({super.key, required this.groupId, required this.userId, required this.name, this.size = 44, this.ringColor, this.tappable = true, this.overLiveRide = true});

  @override
  Widget build(BuildContext context) {
    FriendsService? svc;
    try {
      svc = context.read<FriendsService?>();
    } catch (_) {
      svc = null;
    }
    Widget ring(Widget child) => ringColor == null
        ? child
        : Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ringColor!, width: 3)),
            child: child,
          );
    final first = name.trim().split(RegExp(r'\s+')).first;
    if (svc == null || groupId.isEmpty) {
      return ring(UserAvatar(label: first.isEmpty ? 'Rider' : first, size: size));
    }
    return FutureBuilder<Map<String, ({String username, String? avatarUrl})>>(
      future: svc.usernamesOfGroup(groupId),
      builder: (context, snap) {
        final card = snap.data?[userId];
        final person = PersonRef(userId: userId, username: card?.username ?? '', displayName: first, avatarUrl: card?.avatarUrl);
        return ring(PersonAvatar(person: person, size: size, groupId: groupId, overLiveRide: overLiveRide, tappable: tappable));
      },
    );
  }
}
