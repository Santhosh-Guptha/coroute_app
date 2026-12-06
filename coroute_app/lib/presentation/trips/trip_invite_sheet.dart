import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../invite_share_v362/inv_widgets_v362.dart'; // v3.62 wave 4
import '../invite_share_v362/invite_screens_v362.dart';
import 'trip_widgets.dart';

/// v3.64 design screen 3: invite friends (multi-select) or a whole crew, share the link or copy the code.
/// Invited riders get a push; nobody shares location until the ride starts.
class TripInviteSheet extends StatefulWidget {
  final TripSummary trip;
  const TripInviteSheet({super.key, required this.trip});

  static Future<void> show(BuildContext context, TripSummary trip) {
    // v3.62 wave 4: Invite_Main ("Round up the pack") with `redesignV362` on; off, this sheet unchanged.
    if (invV362OnNow(context)) return InviteMainScreen.open(context, trip);
    context.read<FriendsService?>()?.refreshFriends().ignore();
    context.read<CrewsService?>()?.refresh().ignore();
    return showAppSheet<void>(context, isScrollControlled: true, builder: (_) => TripInviteSheet(trip: trip));
  }

  @override
  State<TripInviteSheet> createState() => _TripInviteSheetState();
}

class _TripInviteSheetState extends State<TripInviteSheet> {
  final Set<String> _picked = {};
  String? _crewId;
  String _q = '';
  bool _busy = false;

  Future<void> _send() async {
    if (_picked.isEmpty && _crewId == null) return;
    setState(() => _busy = true);
    final svc = context.read<TripPlansService>();
    final r = await svc.invite(widget.trip.tripId, usernames: _picked.toList(), crewId: _crewId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      await handleTripResult(context, r);
      return;
    }
    final results = r.data is Map ? (r.data as Map)['results'] : null;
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
      sent = _picked.length + (_crewId == null ? 0 : 1);
    }
    final msg = [
      if (sent > 0) '$sent ${sent == 1 ? 'invitation' : 'invitations'} sent',
      if (full > 0) 'trip is full',
      if (other > 0) '$other already invited or not friends',
    ].join(', ');
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg.isEmpty ? 'Done' : msg), behavior: SnackBarBehavior.floating));
  }

  @override
  Widget build(BuildContext context) {
    final friends = context.watch<FriendsService?>()?.friends ?? const [];
    final crews = context.watch<CrewsService?>()?.crews ?? const [];
    final q = _q.toLowerCase();
    final shown = [
      for (final f in friends)
        if (q.isEmpty || f.username.toLowerCase().contains(q) || f.displayName.toLowerCase().contains(q)) f,
    ];
    final count = _picked.length + (_crewId == null ? 0 : 1);
    final t = widget.trip;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AppSheetHeader(title: 'Invite to ${t.name}', subtitle: TripPlanRules.whenLabel(t.scheduledAt)),
          TextField(
            decoration: const InputDecoration(labelText: 'Search friends by name or username', prefixIcon: Icon(Icons.search_rounded)),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              if (shown.isNotEmpty) const DsSectionHeader('Friends'),
              for (final f in shown.take(100))
                CheckboxListTile(
                  key: Key('trip_invite_${f.username}'),
                  value: _picked.contains(f.username),
                  onChanged: (v) => setState(() => v == true ? _picked.add(f.username) : _picked.remove(f.username)),
                  title: Text(f.displayName.isEmpty ? f.username : f.displayName),
                  subtitle: Text(f.trips > 0 ? 'Rode together ${f.trips} ${f.trips == 1 ? 'time' : 'times'}' : '@${f.username}'),
                  controlAffinity: ListTileControlAffinity.trailing,
                  contentPadding: EdgeInsets.zero,
                ),
              if (friends.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('No friends on CoRoute yet. Share the link instead.', style: AppText.label),
                ),
              if (crews.isNotEmpty) const DsSectionHeader('Crews'),
              for (final c in crews)
                CheckboxListTile(
                  value: _crewId == c.crewId,
                  onChanged: (v) => setState(() => _crewId = v == true ? c.crewId : null),
                  title: Text(c.name),
                  subtitle: Text('${c.memberCount} members · each gets an invitation'),
                  controlAffinity: ListTileControlAffinity.trailing,
                  contentPadding: EdgeInsets.zero,
                ),
            ]),
          ),
          const SizedBox(height: 10),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text (the old fixed
          // 128 px "Share link" could wrap with big text).
          FitRow(gap: 10, runGap: 8, children: [
            if (t.joinCode.isNotEmpty)
              SizedBox(
                height: 52,
                child: OutlinedButton(onPressed: () => shareTripInvite(context, t), child: const Text('Share link')),
              ),
            DsButton(
              key: const Key('trip_invite_send'),
              label: count == 0 ? 'Pick riders' : 'Send $count ${count == 1 ? 'invite' : 'invites'}',
              height: 52,
              loading: _busy,
              onPressed: count == 0 || _busy ? null : _send,
            ),
          ]),
          const SizedBox(height: 6),
          Text('Invited riders get a notification. Nobody shares location until the ride starts.', style: AppText.caption.copyWith(color: AppTheme.text2), textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}
