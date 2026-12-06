import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/share_kit_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/invites/invites_v362.dart';
import '../../domain/trips/trip_plan.dart';
import '../chat/chat_thread_screen.dart';
import '../share/share_card_renderers.dart';
import '../social/rider_profile_screen.dart';
import '../trips/trip_widgets.dart';
import 'inv_widgets_v362.dart';
import 'share_studio_screen.dart';
import 'studio_sources_v362.dart';

/// v3.62 wave 4 Invite_Main ("Round up the pack"), behind `redesignV362`; opened by TripInviteSheet.show. The same
/// call as the v3.64 sheet (POST /trips/:id/invite with usernames and one crew per call). The "+RP" line only with
/// `roadCred` on, with the gateway's value.
class InviteMainScreen extends StatefulWidget {
  const InviteMainScreen({super.key, required this.trip});
  final TripSummary trip;

  static Future<void> open(BuildContext context, TripSummary trip) {
    context.read<FriendsService?>()?.refreshFriends().ignore();
    context.read<CrewsService?>()?.refresh().ignore();
    return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InviteMainScreen(trip: trip)));
  }

  @override
  State<InviteMainScreen> createState() => _InviteMainScreenState();
}

class _InviteMainScreenState extends State<InviteMainScreen> {
  final Set<String> _picked = {};
  final Set<String> _crews = {};
  final Map<String, String> _names = {};
  InviteFilter _filter = InviteFilter.all;
  String _q = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final svc = context.read<TripPlansService?>();
    if (svc != null && svc.detail(widget.trip.tripId) == null) {
      svc.loadDetail(widget.trip.tripId).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _send() async {
    if (_busy || (_picked.isEmpty && _crews.isEmpty)) return;
    setState(() => _busy = true);
    final svc = context.read<TripPlansService>();
    final crews = _crews.toList();
    final users = _picked.toList();
    final lines = <String>[];
    TripResult? failed;
    // One crew per call (the gateway takes one crewId); the riders go with the first call.
    for (var i = 0; i < (crews.isEmpty ? 1 : crews.length); i++) {
      final r = await svc.invite(widget.trip.tripId, usernames: i == 0 ? users : const [], crewId: crews.isEmpty ? null : crews[i]);
      if (!r.ok) {
        failed = r;
        break;
      }
      lines.add(InviteRules.resultLine(r.data, fallbackSent: (i == 0 ? users.length : 0) + (crews.isEmpty ? 0 : 1)));
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (failed != null) {
      await handleTripResult(context, failed);
      return;
    }
    Navigator.of(context).pop();
    showAppToast(context, lines.join('; '));
  }

  void _toggle(String username, String name) => setState(() {
        _names[username] = name;
        _picked.contains(username) ? _picked.remove(username) : _picked.add(username);
      });

  @override
  Widget build(BuildContext context) {
    final t = widget.trip;
    final friends = context.watch<FriendsService?>()?.friends ?? const [];
    final crews = context.watch<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final detail = context.watch<TripPlansService?>()?.detail(t.tripId);
    final pack = InviteRules.usualPack(friends, query: _q, onTrip: InviteRules.onTrip(detail), recentOnly: _filter == InviteFilter.recent);
    final q = _q.toLowerCase();
    final shownCrews = [
      for (final c in crews)
        if ((q.isEmpty || c.name.toLowerCase().contains(q)) &&
            (_filter == InviteFilter.all || (_filter == InviteFilter.crews && !c.isPublic) || (_filter == InviteFilter.clubs && c.isPublic)))
          c,
    ];
    final showPeople = _filter == InviteFilter.all || _filter == InviteFilter.recent || _filter == InviteFilter.friends;
    final seats = InviteRules.seatsLeft(t);
    final cred = invCredOn(context);
    return Scaffold(
      key: const Key('invite_main_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            // v3.62 polish: the shared round back button of the design kit.
            Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 4), child: DsBackButton(key: const Key('invite_main_back'))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Semantics(header: true, child: Text('Round up the pack', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                Text('Invite riders · ${t.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ]),
            ),
            if (t.joinCode.isNotEmpty)
              // v3.62 wave 4: shares the header width with the title, so large text wraps instead of overflowing.
              Flexible(
                child: TextButton.icon(
                  key: const Key('invite_methods'),
                  onPressed: () => InviteMethodsScreen.open(context, t),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 20),
                  label: const Text('Code, link, QR', maxLines: 2, textAlign: TextAlign.center),
                ),
              ),
          ]),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              TextField(
                key: const Key('invite_search'),
                decoration: const InputDecoration(labelText: 'Search riders, friends, crews and clubs', hintText: 'Name or @username', prefixIcon: Icon(Icons.search_rounded)),
                onChanged: (v) => setState(() => _q = v.trim()),
              ),
              if (_picked.isNotEmpty || _crews.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final u in _picked)
                    InputChip(
                      label: Text(_names[u] ?? u),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      deleteButtonTooltipMessage: 'Remove ${_names[u] ?? u}',
                      onDeleted: () => setState(() => _picked.remove(u)),
                    ),
                  for (final c in crews.where((c) => _crews.contains(c.crewId)))
                    InputChip(
                      label: Text('${c.name} · ${c.memberCount}'),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      deleteButtonTooltipMessage: 'Remove ${c.name}',
                      onDeleted: () => setState(() => _crews.remove(c.crewId)),
                    ),
                ]),
              ],
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final f in InviteFilter.values)
                  ChoiceChip(key: Key('invite_filter_${f.name}'), label: Text(f.label), selected: _filter == f, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => setState(() => _filter = f)),
              ]),
              if (shownCrews.isNotEmpty && _filter != InviteFilter.recent && _filter != InviteFilter.friends) ...[
                const InvLabel('Stamp a whole crew or club'),
                for (final c in shownCrews) _crewTile(c),
              ],
              if (showPeople) ...[
                const InvLabel('Your usual pack'),
                if (friends.isEmpty) Text('No friends on CoRoute yet. Share the link instead.', style: AppText.label),
                for (final p in pack.take(100)) _riderRow(p),
              ],
              if (cred) ...[
                const SizedBox(height: 12),
                DsCard(
                  key: const Key('invite_rp_line'),
                  warning: true,
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Icon(Icons.star_rounded, color: AppTheme.warnText),
                    const SizedBox(width: 8),
                    Expanded(child: Text('+${invInvitePoints(context)} RP when a rider you invite joins and finishes a ride', style: AppText.label.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w700))),
                  ]),
                ),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
                Text('${InviteRules.packSoFar(t, _picked.length)} riders in your pack so far', key: const Key('invite_pack_count'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
                if (seats != null) Text('$seats of ${t.riderLimit} seats left', key: const Key('invite_seats'), style: AppText.label),
              ]),
              const SizedBox(height: 8),
              DsButton(
                key: const Key('invite_send_v362'),
                label: InviteRules.sendLabel(_picked.length, _crews.length),
                loading: _busy,
                onPressed: _busy || (_picked.isEmpty && _crews.isEmpty) ? null : _send,
              ),
              const SizedBox(height: 6),
              Text(InviteTexts.invitedNotice, key: const Key('invite_notice'), textAlign: TextAlign.center, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _crewTile(CrewSummary c) {
    final on = _crews.contains(c.crewId);
    final kind = c.isPublic ? 'club' : 'crew';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DsCard(
        key: Key('invite_crew_${c.crewId}'),
        accent: on,
        padding: const EdgeInsets.all(12),
        onTap: () => setState(() => on ? _crews.remove(c.crewId) : _crews.add(c.crewId)),
        semanticsLabel: '${c.name}, $kind, ${on ? 'picked' : 'not picked'}',
        child: Row(children: [
          InvAvatar(name: c.name, avatarUrl: c.photoUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.name, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              Text(on ? 'Stamped · every member gets an invitation' : 'Tap to stamp · ${c.memberCount}', style: AppText.caption),
            ]),
          ),
          Icon(on ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, color: on ? AppTheme.accentText : AppTheme.text2),
        ]),
      ),
    );
  }

  Widget _riderRow(PackPick p) {
    final on = _picked.contains(p.username);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        InvAvatar(name: p.name, avatarUrl: p.avatarUrl),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            Text(p.line, style: AppText.caption),
          ]),
        ),
        if (p.already)
          Text('Already invited', style: AppText.caption)
        else
          IconButton(
            key: Key('invite_pick_${p.username}'),
            tooltip: on ? 'Remove ${p.name} from invites' : 'Add ${p.name}',
            isSelected: on,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _toggle(p.username, p.name),
            icon: Icon(on ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, color: on ? AppTheme.accentText : AppTheme.text2),
          ),
      ]),
    );
  }
}

/// v3.62 wave 4 Invite_Methods ("Code to ride"): the trip's 6-character code, its link and QR, and quick shares
/// through the existing Share Kit path. "Who gets in", "Link works until" and "Make a new code" need gateway
/// endpoints that do not exist yet, so they are not drawn.
class InviteMethodsScreen extends StatelessWidget {
  const InviteMethodsScreen({super.key, required this.trip});
  final TripSummary trip;

  static Future<void> open(BuildContext context, TripSummary trip) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InviteMethodsScreen(trip: trip)));

  Future<void> _copy(BuildContext context, String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showAppToast(context, done);
  }

  @override
  Widget build(BuildContext context) {
    final t = trip;
    final link = tripInviteLink(t.joinCode);
    final when = TripPlanRules.whenLabel(t.scheduledAt);
    final detail = context.watch<TripPlansService?>()?.detail(t.tripId);
    final input = StudioInput.tripInvite(t, detail: detail, link: link);
    Future<void> quickShare() async {
      final svc = context.read<ShareKitService?>() ?? ShareKitService();
      await svc.share(input.payload);
    }

    return Scaffold(
      key: const Key('invite_methods_v362'),
      backgroundColor: AppTheme.bg,
      appBar: AppBar(title: const Text('Code to ride')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Text('Share a code, link or QR with anyone', style: AppText.label),
        const SizedBox(height: 12),
        DsCard(
          key: const Key('invite_pass'),
          accent: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('RIDE PASS · ${when.toUpperCase()}', style: AppText.caption.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.8, color: AppTheme.accentText)),
            Text(t.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Semantics(
                  label: 'Ride code ${t.joinCode.split('').join(' ')}',
                  excludeSemantics: true,
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(t.joinCode, key: const Key('invite_code'), style: AppText.headline.copyWith(fontSize: 36, letterSpacing: 6, fontWeight: FontWeight.w800))),
                ),
              ),
              TextButton(key: const Key('invite_copy_code'), onPressed: () => _copy(context, t.joinCode, 'Code copied'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Copy')),
            ]),
            Text(InviteTexts.codeAlphabet, style: AppText.caption),
          ]),
        ),
        const SizedBox(height: 12),
        DsCard(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Row(children: [
            Expanded(child: Text(link.replaceFirst(RegExp(r'^https?://'), ''), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body)),
            IconButton(key: const Key('invite_copy_link'), tooltip: 'Copy link', onPressed: () => _copy(context, link, 'Link copied'), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.copy_rounded)),
          ]),
        ),
        const SizedBox(height: 12),
        Center(child: Semantics(label: 'QR code for the ride link', image: true, child: QrCodeWidget(data: link, size: 180))),
        const SizedBox(height: 6),
        Text(InviteTexts.qrHint, textAlign: TextAlign.center, style: AppText.caption),
        const SizedBox(height: 12),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 52)
        // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
        FitRow(gap: 8, runGap: 8, children: [
          DsButton(key: const Key('invite_share_text'), label: 'Share link', icon: Icons.ios_share_rounded, onPressed: quickShare),
          OutlinedButton(
            key: const Key('invite_make_card'),
            onPressed: () => ShareStudioScreen.open(context, input),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
            child: const Text('Make a card', textAlign: TextAlign.center),
          ),
        ]),
        const InvNote('Share link opens your phone\'s share list: WhatsApp, SMS and more.'),
      ]),
    );
  }
}

/// v3.62 wave 4 Invite_Status ("Who's riding"), behind `redesignV362`: going / maybe / no answer from the trip's
/// riders, co-host chips, and the row options the gateway supports. Declined riders are a count only (the gateway
/// leaves them out). With my live ride active, riders knocking with the code are shown for Let in / Decline.
class InviteStatusScreen extends StatefulWidget {
  const InviteStatusScreen({super.key, required this.tripId});
  final String tripId;

  static Future<void> open(BuildContext context, String tripId) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InviteStatusScreen(tripId: tripId)));

  @override
  State<InviteStatusScreen> createState() => _InviteStatusScreenState();
}

class _InviteStatusScreenState extends State<InviteStatusScreen> {
  bool _moreGoing = false;

  @override
  void initState() {
    super.initState();
    context.read<TripPlansService?>()?.loadDetail(widget.tripId).then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _options(TripDetail d, TripRider r) async {
    final me = context.read<AuthService?>()?.currentUserId ?? '';
    final opts = RowOptions.of(d.summary, r, myUserId: me);
    final pick = await showAppSheet<RowOption>(context, title: 'Rider options', isScrollControlled: true, builder: (_) => InviteRowMenu(rider: r, options: opts));
    if (pick == null || !mounted) return;
    final svc = context.read<TripPlansService>();
    switch (pick) {
      case RowOption.cohost:
        final res = await svc.makeCohost(d.summary.tripId, r.userId);
        if (mounted) await handleTripResult(context, res, okMessage: '${r.firstName} is now co-host');
      case RowOption.nudge:
        final res = await svc.nudge(d.summary.tripId, r.userId);
        if (mounted) await handleTripResult(context, res, okMessage: 'Reminder sent to ${r.firstName}');
      case RowOption.message:
        await ChatThreadScreen.open(context, chatId: d.summary.chatId, title: d.summary.name);
      case RowOption.profile:
        await RiderProfileScreen.open(context, r.username);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService?>();
    final d = svc?.detail(widget.tripId);
    return Scaffold(
      key: const Key('invite_status_v362'),
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text("Who's riding"),
          if (d != null) Text('${d.summary.name} · ${TripPlanRules.whenLabel(d.summary.scheduledAt)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
        ]),
        actions: [
          if (d != null && d.summary.isHostish && d.summary.isOpen)
            IconButton(key: const Key('status_invite_more'), tooltip: 'Invite more riders', onPressed: () => InviteMainScreen.open(context, d.summary), icon: const Icon(Icons.person_add_alt_1_rounded)),
        ],
      ),
      body: d == null ? const Padding(padding: EdgeInsets.all(16), child: SkeletonRows(count: 5)) : _body(d),
    );
  }

  Widget _body(TripDetail d) {
    final g = InviteStatusGroups.of(d);
    final s = d.summary;
    final convoy = context.watch<ConvoyService?>();
    final live = convoy?.activeConvoy;
    final knocking = s.isHostish && live != null && s.groupId.isNotEmpty && live.groupId == s.groupId ? live.pendingMembers : const <String, String>{};
    final going = _moreGoing ? g.going : g.going.take(4).toList();
    final cred = invCredOn(context);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        _count('${g.going.length}', 'Going'),
        _count('${g.maybe.length}', 'Maybe'),
        _count('${g.noAnswer.length}', 'No answer'),
        _count('${g.cantGo}', "Can't go"),
        if (knocking.isNotEmpty) _count('${knocking.length}', 'Asking'),
      ]),
      if (knocking.isNotEmpty) ...[
        InvLabel('Knocking at the gate · ${knocking.length} joined with the code'),
        for (final e in knocking.entries) _knockRow(e.key, e.value),
      ],
      InvLabel('Counted in · ${g.going.length}', trailing: cred ? Text('+${invInvitePoints(context)} RP per invitee who finishes', style: AppText.caption.copyWith(color: AppTheme.warnText)) : null),
      for (final r in going) _row(d, r),
      if (!_moreGoing && (g.going.length > 4))
        TextButton(key: const Key('status_more'), onPressed: () => setState(() => _moreGoing = true), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: Text('Show ${g.going.length - 4} more going')),
      if (g.maybe.isNotEmpty) ...[
        InvLabel('Maybe · ${g.maybe.length}'),
        for (final r in g.maybe) _row(d, r),
      ],
      if (g.noAnswer.isNotEmpty) ...[
        InvLabel('Still thinking · ${g.noAnswer.length} no answer'),
        for (final r in g.noAnswer) _row(d, r),
      ],
      if (g.cantGo > 0) Padding(padding: const EdgeInsets.only(top: 12), child: Text("Can't go: ${g.cantGo}", style: AppText.label)),
      const InvNote(InviteTexts.invitedNotice, icon: Icons.shield_outlined),
    ]);
  }

  Widget _count(String n, String label) => Container(
        constraints: const BoxConstraints(minWidth: 72, minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.border)),
        child: Semantics(
          label: '$n $label',
          excludeSemantics: true,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(n, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(label, style: AppText.caption),
          ]),
        ),
      );

  Widget _row(TripDetail d, TripRider r) {
    final me = context.read<AuthService?>()?.currentUserId ?? '';
    final opts = RowOptions.of(d.summary, r, myUserId: me);
    final role = r.role == TripRole.host ? 'Host' : (r.role == TripRole.cohost ? 'Co-host' : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        InvAvatar(name: r.firstName, avatarUrl: r.avatarUrl),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(r.firstName, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              if (role != null) DsChip(role),
            ]),
            Text(InviteStatusGroups.line(r), style: AppText.caption),
          ]),
        ),
        if (opts.isNotEmpty)
          IconButton(key: Key('status_options_${r.userId}'), tooltip: 'Options for ${r.firstName}', onPressed: () => _options(d, r), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.more_vert_rounded)),
      ]),
    );
  }

  Widget _knockRow(String userId, String name) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          InvAvatar(name: name),
          const SizedBox(width: 12),
          Expanded(child: Text(name, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
          TextButton(key: Key('knock_open_$userId'), onPressed: () => KnockSheet.show(context, userId: userId, name: name), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Let in or decline')),
        ]),
      );
}

/// Invite_RowMenu (rider options): only the options the gateway supports for this rider. Pops the picked option.
class InviteRowMenu extends StatelessWidget {
  const InviteRowMenu({super.key, required this.rider, required this.options});
  final TripRider rider;
  final List<RowOption> options;

  @override
  Widget build(BuildContext context) {
    final r = rider;
    return Column(key: const Key('invite_row_menu'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        InvAvatar(name: r.firstName, avatarUrl: r.avatarUrl, size: 48),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.firstName, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(InviteStatusGroups.line(r), style: AppText.caption),
          ]),
        ),
      ]),
      const SizedBox(height: 8),
      for (final o in options)
        DsListRow(
          key: Key('row_option_${o.name}'),
          icon: switch (o) { RowOption.cohost => Icons.star_outline_rounded, RowOption.nudge => Icons.notifications_active_outlined, RowOption.message => Icons.chat_bubble_outline_rounded, RowOption.profile => Icons.person_outline_rounded },
          label: switch (o) { RowOption.cohost => 'Make co-host', RowOption.nudge => 'Give a nudge', RowOption.message => 'Message ${r.firstName}', RowOption.profile => 'View profile' },
          value: switch (o) {
            RowOption.cohost => 'Can invite, edit and start the ride',
            RowOption.nudge => 'Remind them to finish the checklist',
            RowOption.message => 'Opens the trip chat',
            RowOption.profile => '',
          },
          onTap: () => Navigator.of(context).pop(o),
        ),
      if (options.isEmpty) Text('Nothing to change for this rider.', style: AppText.label),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: () => Navigator.of(context).pop(), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Cancel')),
    ]);
  }
}

/// Invite_RowMenu "Knocking at the gate": a rider who joined my live ride with the code waits; Let in or Decline
/// (POST /convoys/:id/join-requests/:userId, the v3.60 join approval).
class KnockSheet extends StatefulWidget {
  const KnockSheet({super.key, required this.userId, required this.name});
  final String userId;
  final String name;

  static Future<void> show(BuildContext context, {required String userId, required String name}) =>
      showAppSheet<void>(context, title: 'Knocking at the gate', isScrollControlled: true, builder: (_) => KnockSheet(userId: userId, name: name));

  @override
  State<KnockSheet> createState() => _KnockSheetState();
}

class _KnockSheetState extends State<KnockSheet> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    setState(() => _busy = true);
    final err = await context.read<ConvoyService>().decideJoinRequest(widget.userId, approve);
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.of(context).pop();
    showAppToast(context, err ?? (approve ? '${widget.name} is in' : 'Declined'), error: err != null);
  }

  @override
  Widget build(BuildContext context) => Column(key: const Key('knock_sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          InvAvatar(name: widget.name, size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              Text('Joined with the code', style: AppText.caption),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        DsButton(key: const Key('knock_let_in'), label: 'Let ${widget.name} in', loading: _busy, onPressed: _busy ? null : () => _decide(true)),
        const SizedBox(height: 8),
        OutlinedButton(key: const Key('knock_decline'), onPressed: _busy ? null : () => _decide(false), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Decline')),
        const SizedBox(height: 6),
        Text(InviteTexts.declineAgain(widget.name), textAlign: TextAlign.center, style: AppText.caption),
      ]);
}
