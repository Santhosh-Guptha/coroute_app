import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/notify/status_text.dart';
import '../../domain/social/person_ref.dart';
import '../../domain/social/username_rules.dart';
import '../../domain/trips/trip_plan.dart';
import '../chat/chat_thread_screen.dart';
import '../widgets/feature_switch.dart';
import 'user_avatar.dart';
// v3.62 wave 6 Profile_PublicView (switch redesignV362): the rider-card layout lives in a part so it shares this State.
import '../onboarding_settings_v362/os_widgets_v362.dart';
import '../onboarding_settings_v362/profile_widgets_v362.dart';
import '../road_cred/rew_social_screens.dart';
// v3.62 Profile_Insta (owner, 4 Dec 2026): the photo-grid public view.
import '../../data/services/road_cred_service.dart';
import '../../domain/profile/profile_grid_v362.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../onboarding_settings_v362/profile_insta_v362.dart';
import '../road_cred/road_cred_widgets.dart';
// v3.62 Bold / Calm layouts (owner, 5 Dec 2026)
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../home_v3/home_v3_parts.dart' show V3Hero;
import '../layouts_v3/settings_profile/layouts_v3.dart';
import '../layouts_v3/settings_profile/profile_bold_v3.dart';

part 'rider_profile_v362.dart';

/// Another rider's profile (3.55; v3.64 profiles everywhere). Everyone signed in: cover photo, picture,
/// username, first name, member since, crews in common, mutual friends and trips / km (unless the rider hid them).
/// Friends also: riding hours, score and rides together. Never phone, e-mail, medical info, emergency contacts,
/// locations, guardians or plan (the gateway does not send them). Opened from any picture or name in the app
/// (lib/presentation/widgets/person.dart); over the live ride it is a sheet ([asSheet]) so the ride is never left.
class RiderProfileScreen extends StatefulWidget {
  final String username;

  /// v3.64: the gateway path (by username, or by id with a shared ride / trip / crew). Null = by [username].
  final String? path;
  final bool asSheet;
  const RiderProfileScreen({super.key, required this.username, this.path, this.asSheet = false});

  /// v3.64: open from a PersonRef path (see openPersonProfile).
  const RiderProfileScreen.at({super.key, required String this.path, this.username = '', this.asSheet = false});

  static Future<void> open(BuildContext context, String username) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => RiderProfileScreen(username: username)));

  @override
  State<RiderProfileScreen> createState() => _RiderProfileScreenState();
}

class _RiderProfileScreenState extends State<RiderProfileScreen> {
  RiderProfile? _p;
  bool _loading = true;
  bool _busy = false;

  /// v3.60 rides we were both on (friends only): null = not loaded.
  List<Map<String, dynamic>>? _together;
  int _togetherCount = 0;

  /// v3.62 Profile_Insta: the rider's Road cred card as I may see it (GET /riders/:username/card, privacy applied by
  /// the gateway), only while `roadCred` is on. Null until it answered.
  RiderCard? _card;
  bool _cardAsked = false;

  @override
  void initState() {
    super.initState();
    // Round 7 (stale-while-revalidate): the profile as last seen is shown at once, then refreshed in place.
    final cached = widget.username.isEmpty ? null : SwrCache.shared.peek<RiderProfile>('rider:${widget.username}');
    if (cached != null) {
      _p = cached;
      _loading = false;
    }
    _load();
  }

  Future<void> _load() async {
    final svc = context.read<FriendsService>();
    final path = widget.path;
    final p = path != null ? await svc.profileAt(path) : await svc.profileOf(widget.username);
    final key = 'rider:${p?.username.isNotEmpty == true ? p!.username : widget.username}';
    if (p != null) {
      SwrCache.shared.put<RiderProfile>(key, p);
    } else if (widget.username.isNotEmpty) {
      SwrCache.shared.remove(key);
    }
    if (!mounted) return;
    setState(() {
      _p = p;
      _loading = false;
    });
    if (p?.relation == 'FRIENDS') _loadTogether();
  }

  Future<void> _loadTogether() async {
    final api = context.read<ApiClient?>();
    if (api == null) return;
    try {
      final name = _p?.username.isNotEmpty == true ? _p!.username : widget.username;
      final res = await api.get('/users/${Uri.encodeComponent(name)}/rides-together');
      if (!mounted || res is! Map) return;
      setState(() {
        _togetherCount = res['count'] is num ? (res['count'] as num).toInt() : 0;
        _together = res['rides'] is List ? (res['rides'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : const [];
      });
    } catch (_) {
      if (mounted) setState(() => _together = const []);
    }
  }

  Future<void> _loadCardV362(String username) async {
    _cardAsked = true;
    RoadCredService? rc;
    try {
      rc = context.read<RoadCredService?>();
    } catch (_) {
      rc = null;
    }
    if (rc == null || username.isEmpty) return;
    final c = await rc.riderCard(username);
    if (mounted && c != null) setState(() => _card = c);
  }

  static String _day(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${mo[d.month - 1]} ${d.year}';
  }

  Widget _ridesTogether(String username) {
    final list = _together;
    if (list == null) return const Padding(padding: EdgeInsets.only(top: 12), child: SkeletonRows(count: 2));
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('No rides together yet. Start one and invite $username.', style: AppText.label),
      );
    }
    return DsCard(
      key: const Key('rides_together'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(children: [
        for (var i = 0; i < list.length; i++)
          Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(border: i < list.length - 1 ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
            child: Row(children: [
              Icon(Icons.route_outlined, color: AppTheme.accentText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    (list[i]['name']?.toString() ?? '').isNotEmpty ? list[i]['name'].toString() : ((list[i]['to']?.toString() ?? '').isNotEmpty ? list[i]['to'].toString() : 'Ride'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.title.copyWith(fontSize: 15),
                  ),
                  Text(
                    [
                      _day(list[i]['endedAt'] is num ? (list[i]['endedAt'] as num).toInt() : 0),
                      if ((list[i]['to']?.toString() ?? '').isNotEmpty) 'to ${list[i]['to']}',
                      if (list[i]['myKm'] is num && (list[i]['myKm'] as num) > 0) '${(list[i]['myKm'] as num).toStringAsFixed(0)} km',
                    ].where((x) => x.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label,
                  ),
                ]),
              ),
            ]),
          ),
      ]),
    );
  }

  Future<void> _run(Future<String?> Function() call, String done) async {
    setState(() => _busy = true);
    final err = await call();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(err ?? done)));
    await _load();
  }

  /// Cover photo with the picture over its lower edge (the rider's own look; a generated pattern without a cover).
  Widget _header(RiderProfile p) {
    final api = context.read<ApiClient?>();
    final cover = p.coverUrl;
    const coverH = 150.0;
    const avatar = 92.0;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return SizedBox(
        height: coverH + avatar / 2,
        child: Stack(clipBehavior: Clip.none, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.xl),
            child: SizedBox(
              width: w,
              height: coverH,
              child: cover != null && api != null
                  ? AppNetworkImage(api.apiUrlOf(cover.substring(4)), headers: api.authHeaders, width: w, height: coverH,
                      semanticLabel: "${p.username}'s cover photo", fallback: PlaceArt(seed: p.username, borderRadius: BorderRadius.zero))
                  : PlaceArt(seed: p.username, borderRadius: BorderRadius.zero),
            ),
          ),
          Positioned(
            left: 16,
            bottom: 0,
            child: UserAvatar(label: (p.displayName ?? '').isNotEmpty ? p.displayName! : p.username, avatarUrl: p.avatarUrl, size: avatar, filled: true,
                heroTag: widget.asSheet ? null : AppHero.avatar(p.username)),
          ),
        ]),
      );
    });
  }

  /// Invite this rider to one of my upcoming trip plans (host / co-host).
  Future<void> _inviteToTrip(RiderProfile p) async {
    TripPlansService? trips;
    try {
      trips = context.read<TripPlansService?>();
    } catch (_) {
      trips = null;
    }
    if (trips == null) return;
    await trips.refresh();
    if (!mounted) return;
    final mine = [for (final t in [...trips.upcoming, ...trips.drafts]) if (t.isHostish && t.status == TripStatus.planned) t];
    if (mine.isEmpty) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Plan a trip first, then invite riders to it.')));
      return;
    }
    final pick = await showModalBottomSheet<TripSummary>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text('Invite ${p.username} to', style: AppText.title),
          const SizedBox(height: 8),
          for (final t in mine)
            ListTile(
              contentPadding: EdgeInsets.zero,
              minVerticalPadding: 12,
              leading: Icon(Icons.event_outlined, color: AppTheme.accentText),
              title: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(t.scheduledAt == null ? 'No date yet' : TripPlanRules.whenLabel(t.scheduledAt)),
              onTap: () => Navigator.pop(ctx, t),
            ),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    final out = await trips.invite(pick.tripId, usernames: [p.username]);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(out.ok ? 'Invitation sent to ${p.username}' : (out.message ?? 'Could not send the invitation.'))));
  }

  /// Report sheet: a reason and an optional short note. The rider is not told.
  Future<void> _report(RiderProfile p) async {
    String? reason;
    final note = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Report ${p.username}', style: AppText.title),
            const SizedBox(height: 4),
            Text('Our team reviews every report. ${p.username} is not told who sent it.', style: AppText.label),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: reason,
              onChanged: (v) => set(() => reason = v),
              child: Column(children: [
                for (final r in kReportReasons) RadioListTile<String>(value: r.$1, title: Text(r.$2), contentPadding: EdgeInsets.zero),
              ]),
            ),
            TextField(controller: note, maxLength: 300, maxLines: 2, decoration: const InputDecoration(labelText: 'What happened? (optional)')),
            const SizedBox(height: 8),
            DsButton(label: 'Send report', onPressed: reason == null ? null : () => Navigator.pop(ctx, true)),
          ]),
        ),
      ),
    );
    final why = reason;
    final text = note.text;
    note.dispose();
    if (ok != true || why == null || !mounted) return;
    final err = await context.read<FriendsService>().reportRider(p.username, why, note: text);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(err ?? 'Thanks. We will look at it.')));
  }

  /// The actions the gateway allows; older gateways send none, then the relation decides (3.55 behaviour).
  List<String> _actionsOf(RiderProfile p) {
    if (p.actions.isNotEmpty) return p.actions;
    return switch (p.relation) {
      'SELF' => const [],
      'BLOCKED' => const ['unblock'],
      'FRIENDS' => const ['message', 'remove_friend', 'block'],
      'PENDING_IN' => const ['accept_friend', 'block'],
      'PENDING_OUT' => const ['block'],
      _ => const ['add_friend', 'block'],
    };
  }

  // v3.62 Profile_Insta: [skip] leaves out the actions already drawn in the top buttons row (no key or label twice).
  List<Widget> _actionButtons(RiderProfile p, FriendsService svc, {Set<String> skip = const {}}) {
    final out = <Widget>[];
    void gap() => out.add(const SizedBox(height: 8));
    for (final a in _actionsOf(p)) {
      if (skip.contains(a)) continue;
      switch (a) {
        case 'add_friend':
          out.add(DsButton(label: 'Add friend', icon: Icons.person_add_alt_1_rounded, onPressed: _busy ? null : () => _run(() async => (await svc.sendRequest(p.username, byCode: false)).error, 'Request sent')));
          gap();
        case 'accept_friend':
          out.add(DsButton(label: 'Accept request', onPressed: _busy ? null : () => _run(() async => (await svc.sendRequest(p.username, byCode: false)).error, 'You are now friends')));
          gap();
        case 'message':
          if (context.featureOn('friendChat')) {
            out.add(DsButton(
              key: const Key('profile_message'),
              label: 'Message',
              icon: Icons.chat_bubble_outline_rounded,
              onPressed: () => ChatThreadScreen.openWithFriend(context, username: p.username, displayName: p.displayName, avatarUrl: p.avatarUrl),
            ));
            gap();
          }
        case 'invite_to_trip':
          out.add(DsButton(key: const Key('profile_invite_trip'), label: 'Invite to a trip', icon: Icons.event_available_outlined, tone: DsButtonTone.outline, onPressed: _busy ? null : () => _inviteToTrip(p)));
          gap();
        case 'remove_friend':
          out.add(DsButton(label: 'Remove friend', tone: DsButtonTone.outline, onPressed: _busy ? null : () => _run(() => svc.removeFriend(p.username), 'Removed')));
          gap();
        case 'unblock':
          out.add(DsButton(label: 'Unblock', tone: DsButtonTone.outline, onPressed: _busy ? null : () => _run(() => svc.unblock(p.username), 'Unblocked')));
          gap();
        case 'block':
          out.add(TextButton.icon(
            icon: const Icon(Icons.block_rounded),
            label: const Text('Block this rider'),
            onPressed: _busy
                ? null
                : () async {
                    if (await confirmAction(context,
                        title: 'Block ${p.username}?',
                        message: 'They will not be able to send you requests or see your profile. They are not told.',
                        confirmLabel: 'Block',
                        destructive: true)) {
                      await _run(() => svc.block(p.username), 'Blocked');
                    }
                  },
          ));
        case 'report':
          out.add(TextButton.icon(
            key: const Key('profile_report'),
            icon: const Icon(Icons.flag_outlined),
            label: const Text('Report this rider'),
            onPressed: _busy ? null : () => _report(p),
          ));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 6: the Profile_PublicView layout while redesignV362 is on; the body below is unchanged.
    if (osV362On(context)) return _buildV362(context);
    final svc = context.read<FriendsService>();
    final p = _p;
    final list = ListView(
      padding: widget.asSheet ? const EdgeInsets.fromLTRB(16, 0, 16, 24) : dsScreenPadding,
      children: [
        if (!widget.asSheet) ...[DsScreenHeader(title: 'Rider', onBack: () => Navigator.maybePop(context)), const SizedBox(height: 18)],
        if (_loading)
          const SkeletonProfile(cards: 1) // round 7: shaped like the profile
        else if (p == null)
          DsCard(child: Text("This rider's profile isn't available.", style: AppText.body))
        else ...[
          _header(p),
          const SizedBox(height: 12),
          Text(p.username, style: AppText.headline.copyWith(fontSize: 22), maxLines: 1, overflow: TextOverflow.ellipsis),
          if ((p.displayName ?? '').isNotEmpty) Text(p.displayName!, style: AppText.label),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            DsChip(switch (p.relation) {
              'FRIENDS' => 'Friend',
              'PENDING_OUT' => 'Request sent',
              'PENDING_IN' => 'Wants to be friends',
              'BLOCKED' => 'Blocked',
              'SELF' => 'You',
              _ => 'Rider',
            }),
            if (p.memberSince.isNotEmpty) DsChip('Rider since ${p.memberSince}'),
            if (p.mutualFriends > 0) DsChip(p.mutualFriends == 1 ? '1 mutual friend' : '${p.mutualFriends} mutual friends'),
          ]),
          if (p.crewsInCommonCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Crews in common: ${p.crewsInCommon.join(', ')}${p.crewsInCommonCount > p.crewsInCommon.length ? ' and ${p.crewsInCommonCount - p.crewsInCommon.length} more' : ''}',
              style: AppText.label,
            ),
          ],
          if (p.hasStats) ...[
            const SizedBox(height: Space.s24),
            const DsSectionHeader('Ride totals'),
            const SizedBox(height: Space.s12),
            Row(
              children: [
                Expanded(child: DsStatCell(label: 'Trips', value: '${p.trips ?? 0}')),
                const SizedBox(width: 8),
                Expanded(child: DsStatCell(label: 'Distance', value: formatKm(p.totalKm ?? 0))),
              ],
            ),
            if (p.hasFriendStats) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: DsStatCell(label: 'Riding hours', value: p.ridingHours == null ? '-' : '${p.ridingHours!.round()} h')),
                  const SizedBox(width: 8),
                  Expanded(child: DsStatCell(label: 'Rider score', value: p.score == null ? '-' : '${p.score}')),
                ],
              ),
            ],
          ] else if (p.relation != 'SELF' && p.relation != 'BLOCKED') ...[
            const SizedBox(height: Space.s16),
            Text(p.publicStats ? 'Ride totals are shown to friends only.' : '${_totalsName(p.displayName)} keeps ride totals for friends.',
                style: AppText.caption.copyWith(color: AppTheme.text2)),
          ],
          if (p.relation == 'FRIENDS') ...[
            const SizedBox(height: Space.s24),
            // v3.60: rides we both went on.
            DsSectionHeader(_togetherCount > 0 ? 'Rides together ($_togetherCount)' : 'Rides together'),
            _ridesTogether(p.username),
          ],
          const SizedBox(height: Space.s24),
          ..._actionButtons(p, svc),
        ],
      ],
    );
    if (widget.asSheet) return Material(color: AppTheme.bg, child: list);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: list),
        ),
      ),
    );
  }
}

// v3.62: the "keeps ride totals" line names the rider by the short-name rule, never the username.
String _totalsName(String? displayName) {
  final s = StatusText.safetyName(displayName ?? '');
  return s.isEmpty ? 'This rider' : s;
}
