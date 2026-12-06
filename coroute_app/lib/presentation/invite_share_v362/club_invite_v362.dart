import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/crews_service.dart';
import '../../domain/invites/invites_v362.dart';
import '../social/people_screen.dart';
import 'inv_widgets_v362.dart';

/// v3.62 wave 4 Invite_ClubInvite, sender side ("Grow the crew"), behind `redesignV362` (opened from the v3.62 club
/// page). The same calls as the v3.55 CrewInvitePicker: GET /crews/:id/invitable and POST /crews/:id/invites; members
/// and riders already invited show but cannot be picked. Crews have no join code in the gateway, so the board's
/// "CREW CODE" block is not drawn. Pops the number of invites sent.
class ClubInviteSheet extends StatefulWidget {
  const ClubInviteSheet({super.key, required this.service, required this.crew});
  final CrewsService service;
  final CrewDetail crew;

  static Future<int?> show(BuildContext context, CrewsService svc, CrewDetail crew) => showAppSheet<int>(
        context,
        title: 'Grow the crew',
        isScrollControlled: true,
        builder: (_) => ClubInviteSheet(service: svc, crew: crew),
      );

  @override
  State<ClubInviteSheet> createState() => _ClubInviteSheetState();
}

class _ClubInviteSheetState extends State<ClubInviteSheet> {
  List<InvitableFriend>? _friends;
  final Set<String> _picked = {};
  String _q = '';
  String? _error;

  /// v3.62 audit: the friends list failed to load (kept apart from a send error, which keeps the list).
  String? _loadError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  Future<void> _loadFriends() async {
    if (_friends != null || _loadError != null) {
      setState(() {
        _friends = null;
        _loadError = null;
      });
    }
    try {
      final f = await widget.service.invitable(widget.crew.crewId);
      if (mounted) setState(() => _friends = f);
    } catch (e) {
      if (mounted) setState(() => _loadError = e is ApiException ? e.message : 'Check your connection and try again.');
    }
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final (n, err) = await widget.service.invite(widget.crew.crewId, _picked.toList());
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null && n == 0) return setState(() => _error = err);
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.crew;
    final f = _friends;
    final q = _q.toLowerCase().replaceFirst('@', '');
    final shown = [
      for (final x in f ?? const <InvitableFriend>[])
        if (q.isEmpty || x.username.toLowerCase().contains(q) || x.displayName.toLowerCase().contains(q)) x,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(key: const Key('club_invite_v362'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Invite riders to ${c.name} · ${c.isPublic ? 'Public' : 'Private'}', style: AppText.label),
        const SizedBox(height: 8),
        TextField(
          key: const Key('club_invite_search'),
          decoration: const InputDecoration(labelText: 'Search friends', hintText: 'Name or @username', prefixIcon: Icon(Icons.search_rounded)),
          onChanged: (v) => setState(() => _q = v.trim()),
        ),
        const SizedBox(height: 8),
        if (f == null && _loadError != null)
          // v3.62 audit: a failed load showed an empty list with no way to try again.
          ErrorState(key: const Key('club_invite_load_error'), title: 'Could not load your friends', message: _loadError, onRetry: _loadFriends)
        else if (f == null)
          const SkeletonRows(count: 4)
        else if (f.isEmpty) ...[
          Text('No friends yet.', style: AppText.body),
          const SizedBox(height: 8),
          DsButton(
            label: 'Find friends',
            tone: DsButtonTone.outline,
            onPressed: () {
              final nav = Navigator.of(context);
              nav.pop();
              PeopleScreen.open(nav.context, segment: PeopleSegment.friends);
            },
          ),
        ] else
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final x in shown)
                CheckboxListTile(
                  key: Key('club_invite_${x.username}'),
                  value: _picked.contains(x.username),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: InvAvatar(name: x.displayName.isEmpty ? x.username : x.displayName, avatarUrl: x.avatarUrl),
                  title: Text(x.displayName.isEmpty ? x.username : x.displayName),
                  subtitle: Text(x.available ? '@${x.username}' : (x.status == 'MEMBER' ? 'Already a member' : 'Invited')),
                  onChanged: x.available ? (v) => setState(() => v == true ? _picked.add(x.username) : _picked.remove(x.username)) : null,
                ),
            ]),
          ),
        if (!c.isPublic) const InvNote(InviteTexts.privateCrew),
        if (_error != null) Text(_error!, style: AppText.body.copyWith(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 8),
        DsButton(
          key: const Key('club_invite_send'),
          label: _picked.isEmpty ? 'Pick friends' : 'Send ${_picked.length} ${_picked.length == 1 ? 'invite' : 'invites'}',
          loading: _busy,
          onPressed: _busy || _picked.isEmpty ? null : _send,
        ),
      ]),
    );
  }
}

/// v3.62 wave 4 Invite_ClubInvite, invitee side ("Ravi K invited you"), behind `redesignV362` (opened from the
/// community hub's invite row). It shows what the invite carries (crew name, members, description); next ride,
/// city and member faces are not in the invite yet. Join / Not now answer through POST /crews/invites/:id/….
class ClubInviteCard extends StatefulWidget {
  const ClubInviteCard({super.key, required this.invite});
  final CrewInvite invite;

  /// Pops true when I joined.
  static Future<bool?> show(BuildContext context, CrewInvite invite) =>
      showAppSheet<bool>(context, isScrollControlled: true, builder: (_) => ClubInviteCard(invite: invite));

  @override
  State<ClubInviteCard> createState() => _ClubInviteCardState();
}

class _ClubInviteCardState extends State<ClubInviteCard> {
  bool _busy = false;

  Future<void> _answer(bool accept) async {
    final svc = context.read<CrewsService?>();
    if (svc == null) return;
    setState(() => _busy = true);
    final err = await svc.respondInvite(widget.invite.inviteId, accept);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      showAppToast(context, err, error: true);
      return;
    }
    Navigator.of(context).pop(accept);
    showAppToast(context, accept ? 'You joined ${widget.invite.crewName}' : 'Invite declined');
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invite;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(key: const Key('club_invite_card_v362'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          InvAvatar(name: i.inviterLabel, avatarUrl: i.invitedByAvatar),
          const SizedBox(width: 10),
          Expanded(child: Text('${i.inviterLabel.isEmpty ? 'A rider' : i.inviterLabel} invited you', style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 8),
        Semantics(header: true, child: Text(i.crewName, style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
        Text([if (i.memberCount > 0) '${i.memberCount} members', if (i.description.isNotEmpty) i.description].join(' · '), style: AppText.label),
        const SizedBox(height: 12),
        DsCard(tinted: true, padding: const EdgeInsets.all(12), child: Text(InviteTexts.clubSees, key: const Key('club_invite_privacy'), style: AppText.label.copyWith(color: AppTheme.text2))),
        const SizedBox(height: 12),
        // v3.62 QA: side by side only when both labels fit on one line (a long club name stacks); Size(0, 52) instead
        // of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
        FitRow(gap: 10, runGap: 8, children: [
          OutlinedButton(key: const Key('club_invite_not_now'), onPressed: _busy ? null : () => _answer(false), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)), child: const Text('Not now')),
          DsButton(key: const Key('club_invite_join'), label: 'Join ${i.crewName}', loading: _busy, onPressed: _busy ? null : () => _answer(true)),
        ]),
      ]),
    );
  }
}
