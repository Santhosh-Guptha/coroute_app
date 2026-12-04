import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../domain/social/crew_rules.dart';
import '../invite_share_v362/club_invite_v362.dart';
import '../social/crew_detail_screen.dart';
import '../social/rider_profile_screen.dart';

/// v3.62 wave 2: the crew actions of the v3.55 crew page (CrewDetailScreen), for the new club page. The same calls,
/// copy and confirmations, so the club page loses nothing the old page could do: invite friends, crew settings,
/// member actions (co-admin, hand over, remove), leave (with hand-over) and delete.
class ClubActions {
  ClubActions(this.context, this.svc, {required this.reload});
  final BuildContext context;
  final CrewsService svc;
  final Future<void> Function() reload;

  /// v3.62 polish: the shared error toast (icon, floating) instead of a hand-built snackbar.
  /// [error] adds the error icon (failed calls); confirmations stay plain.
  void say(String? text, {bool error = false}) {
    if (text == null || !context.mounted) return;
    showAppToast(context, text, error: error);
  }

  Future<void> _after(Future<String?> call, String done) async {
    final err = await call;
    say(err ?? done, error: err != null);
    await reload();
  }

  Future<void> invite(CrewDetail c) async {
    // v3.62 wave 4: Invite_ClubInvite ("Grow the crew"), the same calls as CrewInvitePicker.
    final n = await ClubInviteSheet.show(context, svc, c);
    if (n != null && n > 0) say(n == 1 ? 'Invite sent' : '$n invites sent');
    await reload();
  }

  Future<void> settings(CrewDetail c) async {
    final changed = await showAppSheet<bool>(context, title: 'Crew settings', isScrollControlled: true, builder: (_) => CrewSettingsForm(service: svc, crew: c));
    if (changed == true) await reload();
  }

  /// Returns true when I left (the caller closes the page).
  Future<bool> leave(CrewDetail c) async {
    final others = c.members.where((m) => m.role != CrewRoles.admin).toList();
    if (c.isAdmin && others.isNotEmpty) {
      final pick = await showAppSheet<String>(
        context,
        title: 'Hand over the crew',
        isScrollControlled: true,
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Choose who runs the crew after you leave.', style: AppText.body.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 8),
            DsListRow(icon: Icons.auto_mode_rounded, label: 'Choose for me', value: 'oldest co-admin, else oldest member', onTap: () => Navigator.pop(ctx, '')),
            for (final m in others) DsListRow(icon: Icons.person_rounded, label: m.username, value: CrewRoles.label(m.role), onTap: () => Navigator.pop(ctx, m.username)),
          ],
        ),
      );
      if (pick == null || !context.mounted) return false;
      final ok = await confirmAction(context,
          title: 'Leave ${c.name}?',
          message: pick.isEmpty ? 'The oldest co-admin (or member) becomes the crew admin.' : '$pick becomes the crew admin.',
          confirmLabel: 'Leave crew',
          destructive: true);
      if (!ok) return false;
      final err = await svc.leave(c.crewId, transferTo: pick.isEmpty ? null : pick);
      if (err != null) {
        say(err, error: true);
        return false;
      }
      return true;
    }
    final ok = await confirmAction(context,
        title: 'Leave ${c.name}?',
        message: c.members.length <= 1 ? 'You are the last rider. The crew and its polls are deleted.' : 'You can join again if someone invites you.',
        confirmLabel: 'Leave crew',
        destructive: true);
    if (!ok) return false;
    final err = await svc.leave(c.crewId);
    if (err != null) {
      say(err, error: true);
      return false;
    }
    return true;
  }

  /// Returns true when deleted (the caller closes the page).
  Future<bool> delete(CrewDetail c) async {
    final ok = await confirmAction(context,
        title: 'Delete ${c.name}?',
        message: 'The crew, its polls and votes are deleted for everyone. This cannot be undone.',
        confirmLabel: 'Delete crew',
        destructive: true);
    if (!ok) return false;
    final err = await svc.deleteCrew(c.crewId);
    if (err != null) {
      say(err, error: true);
      return false;
    }
    return true;
  }

  Future<void> member(CrewDetail c, CrewMember m) async {
    final admin = c.isAdmin && m.role != CrewRoles.admin;
    final choice = await showAppSheet<String>(
      context,
      title: m.username,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DsListRow(icon: Icons.person_rounded, label: 'View profile', divider: admin, onTap: () => Navigator.pop(ctx, 'view')),
          if (admin && m.role == CrewRoles.member)
            DsListRow(icon: Icons.shield_outlined, label: 'Make co-admin', value: '${c.coAdmins} of ${CrewLimits.maxCoAdmins}', onTap: () => Navigator.pop(ctx, 'promote')),
          if (admin && m.role == CrewRoles.coAdmin) DsListRow(icon: Icons.remove_moderator_outlined, label: 'Make member', onTap: () => Navigator.pop(ctx, 'demote')),
          if (admin) DsListRow(icon: Icons.swap_horiz_rounded, label: 'Hand over the crew', onTap: () => Navigator.pop(ctx, 'transfer')),
          if (admin) DsListRow(icon: Icons.person_remove_rounded, label: 'Remove from crew', divider: false, onTap: () => Navigator.pop(ctx, 'remove')),
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'view':
        RiderProfileScreen.open(context, m.username);
      case 'promote':
        await _after(svc.setRole(c.crewId, m.username, CrewRoles.coAdmin), '${m.username} is now a co-admin');
      case 'demote':
        await _after(svc.setRole(c.crewId, m.username, CrewRoles.member), '${m.username} is now a member');
      case 'transfer':
        if (await confirmAction(context,
            title: 'Hand over to ${m.username}?',
            message: '${m.username} becomes the crew admin. You stay in the crew as a co-admin (or member).',
            confirmLabel: 'Hand over')) {
          await _after(svc.transfer(c.crewId, m.username), '${m.username} is now the crew admin');
        }
      case 'remove':
        if (await confirmAction(context,
            title: 'Remove ${m.username}?', message: 'They leave the crew and are told. You can invite them again later.', confirmLabel: 'Remove', destructive: true)) {
          await _after(svc.removeMember(c.crewId, m.username), 'Removed');
        }
    }
  }

  Future<void> pollMenu(String crewId, CrewPoll p) async {
    final choice = await showAppSheet<String>(
      context,
      title: 'Poll',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (p.open && p.myVote.isNotEmpty) DsListRow(icon: Icons.undo_rounded, label: 'Remove my vote', onTap: () => Navigator.pop(ctx, 'retract')),
          if (p.canClose) DsListRow(icon: Icons.lock_outline_rounded, label: 'Close poll now', onTap: () => Navigator.pop(ctx, 'close')),
          if (p.canDelete) DsListRow(icon: Icons.delete_outline_rounded, label: 'Delete poll', divider: false, onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'retract':
        await _after(svc.retractVote(crewId, p.pollId), 'Vote removed');
      case 'close':
        if (await confirmAction(context, title: 'Close this poll?', message: 'Nobody can vote or change their vote after this. Results stay.', confirmLabel: 'Close poll')) {
          await _after(svc.closePoll(crewId, p.pollId), 'Poll closed');
        }
      case 'delete':
        if (await confirmAction(context, title: 'Delete this poll?', message: 'The poll and its votes are deleted for everyone.', confirmLabel: 'Delete', destructive: true)) {
          await _after(svc.deletePoll(crewId, p.pollId), 'Poll deleted');
        }
    }
  }

  Future<void> newPoll(String crewId) async {
    final ok = await showAppSheet<bool>(context, title: 'New poll', isScrollControlled: true, builder: (_) => CreatePollForm(service: svc, crewId: crewId));
    if (ok == true) {
      say('Poll started');
      await reload();
    }
  }
}
