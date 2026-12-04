import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/clubs_service.dart';
import '../../data/services/communities_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/hub_prefs_store.dart';
import '../../data/services/ride_invites_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../../domain/social/club_fields.dart' show ClubPoints;
import '../../domain/social/community_hub.dart';
import '../road_cred/rew_social_screens.dart';
import '../invite_share_v362/club_invite_v362.dart'; // v3.62 wave 4
import '../home_trips_v362/ht_widgets_v362.dart' show HtLevelChip; // v3.62 polish
import '../road_cred/road_cred_widgets.dart';
import '../score/leaderboard_screen.dart';
import '../score/rider_score_card.dart';
import '../social/club_widgets.dart';
import '../social/crew_create_flow.dart';
import '../social/crew_detail_screen.dart';
import '../social/people_screen.dart';
import '../social/rider_profile_screen.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';
import 'com_find_screen.dart';
import 'club_widgets_v362.dart';

/// v3.62 wave 2 Com_Hub ("Round up the pack"), the Community tab with `redesignV362` on. Everything the v3.58
/// Community tab had stays (requests, friends, crews and clubs, invites, join with a code, start a crew, the rider
/// score and its board), restyled:
///  * "Your stamps": my crews and clubs as stamps, pinned first (pins and order are this phone's choice);
///  * invites and "Join with code";
///  * "Find your tribe" (opens Com_Find);
///  * the Road cred board of my first club with the Sweeper of the month (switch `roadCred`);
///  * the next hosted ride of my first club (switch `communityRides`).
/// "Wheels rolling now" (friends riding right now) needs a gateway field that does not exist yet: not drawn.
class ComHubScreen extends StatefulWidget {
  const ComHubScreen({super.key});

  /// v3.62 QA: a club invite (Notification centre, invite push) asked for the Invites section. The hub shows it
  /// (even when "Make it yours" hid it) and scrolls to it, then clears the request.
  static final ValueNotifier<bool> invitesRequested = ValueNotifier<bool>(false);

  @override
  State<ComHubScreen> createState() => _ComHubScreenState();
}

class _ComHubScreenState extends State<ComHubScreen> {
  ClubsSnapshot? _clubs = ClubsService.cached();
  HubPrefs _prefs = HubPrefs.none;
  List<LeaderboardRow> _board = const [];
  RoadAward? _sweeper;
  CommunityRide? _nextRide;

  /// v3.62 round 2: the first club's Road points total (roadCred).
  ClubPoints? _points;
  String? _boardCrewId;

  /// v3.62 QA: Invites shown and scrolled to on request ([ComHubScreen.invitesRequested]).
  final _invitesKey = GlobalKey();
  bool _forceInvites = false;

  @override
  void initState() {
    super.initState();
    ComHubScreen.invitesRequested.addListener(_onInvitesRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
      _onInvitesRequested();
    });
  }

  @override
  void dispose() {
    ComHubScreen.invitesRequested.removeListener(_onInvitesRequested);
    super.dispose();
  }

  void _onInvitesRequested() {
    if (!mounted || !ComHubScreen.invitesRequested.value) return;
    ComHubScreen.invitesRequested.value = false;
    setState(() => _forceInvites = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _invitesKey.currentContext;
      if (mounted && ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.1);
    });
  }

  Future<void> _refresh() async {
    final api = context.read<ApiClient?>();
    final friends = context.read<FriendsService?>();
    final crews = context.read<CrewsService?>();
    final rides = context.read<RideInvitesService?>();
    final rc = context.featureOnNow(FeatureFlagsService.roadCredFlag) ? context.read<RoadCredService?>() : null;
    final prefs = await HubPrefsStore.load();
    if (mounted) setState(() => _prefs = prefs);
    await Future.wait<void>([
      if (friends != null) friends.refreshFriends(),
      if (crews != null) crews.refresh(),
      if (rides != null) rides.refresh(autoCheck: false),
      if (rc != null) rc.refresh().then((_) {}),
      if (api != null)
        ClubsService(api).load().then((v) {
          if (mounted) setState(() => _clubs = v);
        }).catchError((Object _) {}),
    ]);
    _releaseForcedInvites();
    await _loadFirstClub();
  }

  /// v3.62 review: the Invites section asked for by an invite stays shown only while an invite is waiting; once
  /// they are answered (or there were none) the hub goes back to what "Make it yours" shows.
  void _releaseForcedInvites() {
    if (!mounted || !_forceInvites) return;
    final crewInvites = context.read<CrewsService?>()?.invites ?? const <CrewInvite>[];
    final clubInvites = _clubs?.invites ?? const [];
    if (crewInvites.isEmpty && clubInvites.isEmpty) setState(() => _forceInvites = false);
  }

  /// The board, award and next ride of the first club in hub order.
  Future<void> _loadFirstClub() async {
    if (!mounted) return;
    final crews = context.read<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final order = _prefs.order([for (final c in crews) c.crewId]);
    final first = order.isEmpty ? null : order.first;
    final rc = context.featureOnNow(FeatureFlagsService.roadCredFlag) ? context.read<RoadCredService?>() : null;
    final api = context.read<ApiClient?>();
    final ridesOn = context.featureOnNow(CommunitiesService.ridesFlag);
    if (first == null) return;
    final board = rc == null ? const <LeaderboardRow>[] : await rc.clubLeaderboard(first, period: LeaderboardPeriod.month);
    final cred = rc == null ? null : await rc.clubRoadCred(first);
    CommunityRide? next;
    if (api != null && ridesOn) {
      try {
        final (list, _) = await CommunitiesService(api).rides(first);
        for (final r in list) {
          if (!r.past && !r.cancelled) {
            next = r;
            break;
          }
        }
      } catch (_) {}
    }
    if (!mounted) return;
    RoadAward? sweeper;
    for (final a in cred?.awards ?? const <RoadAward>[]) {
      if (a.id == 'sweeper_of_month') sweeper = a;
    }
    setState(() {
      _boardCrewId = first;
      _board = board;
      _sweeper = sweeper;
      _nextRide = next;
      _points = cred?.roadPoints;
    });
  }

  Future<void> _customise() async {
    final crews = context.read<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final next = await Navigator.of(context).push<HubPrefs>(MaterialPageRoute(builder: (_) => ComHubCustomiseScreen(prefs: _prefs, crews: crews)));
    if (next == null || !mounted) return;
    // v3.62 review: the rider's own choice wins over a forced Invites section.
    setState(() {
      _prefs = next;
      _forceInvites = false;
    });
    await HubPrefsStore.save(next);
    await _loadFirstClub();
  }

  void _openPeople({PeopleSegment? segment, bool search = false}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PeopleScreen(initial: segment, focusSearch: search)));

  Future<void> _startCrew() async {
    final id = await CreateCrewFlow.open(context);
    if (id != null && mounted) await CrewDetailScreen.open(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final friendsSvc = context.watch<FriendsService?>();
    final friendsOn = friendsSvc != null && context.featureOn(FriendsService.friendsFlag);
    final crewsSvc = context.watch<CrewsService?>();
    final crewsOn = crewsSvc != null && context.featureOn(CrewsService.crewsFlag);
    final credOn = clubCredOn(context);
    final summary = credOn ? context.watch<RoadCredService?>()?.summary : null;
    final badges = peopleBadgesOf(context);
    final crews = crewsOn ? crewsSvc.crews : const <CrewSummary>[];
    final byId = {for (final c in crews) c.crewId: c};
    final ordered = [for (final id in _prefs.order([for (final c in crews) c.crewId])) byId[id]!];
    final clubs = _clubs ?? const ClubsSnapshot();
    final opClubs = [for (final c in clubs.clubs) if (!byId.containsKey(c.crewId)) c];
    final friends = friendsOn ? friendsSvc.friends : const [];
    final boardCrew = _boardCrewId == null ? null : byId[_boardCrewId];

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 680,
          child: AppRefresh(
            onRefresh: _refresh,
            child: ListView(
              key: const Key('com_hub_list'),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
              physics: AppScrollBehavior.physics,
              children: [
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Semantics(header: true, child: Text(rcT('v362.com.hub.title'), style: AppText.headline.copyWith(fontSize: 26, fontWeight: FontWeight.w800))),
                      Text(rcT('v362.com.hub.sub'), style: AppText.label),
                    ]),
                  ),
                  if (crewsOn) DsRoundButton(key: const Key('com_hub_search'), icon: Icons.search_rounded, label: 'Search communities', size: 48, onTap: () => ComFindScreen.open(context)),
                ]),
                const SizedBox(height: Space.s8),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  ActionChip(
                    key: const Key('com_hub_customise'),
                    avatar: const Icon(Icons.tune_rounded, size: 18),
                    label: Text(rcT('v362.com.custom.title')),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: _customise,
                  ),
                  // v3.62 polish: the same star level chip as Home, Explore and Settings (was a medal chip).
                  if (summary != null) const HtLevelChip(key: Key('com_hub_cred')),
                ]),
                if (badges.requests > 0) ...[
                  const SizedBox(height: Space.s12),
                  DsCard(
                    key: const Key('com_hub_requests'),
                    tinted: true,
                    onTap: () => _openPeople(segment: PeopleSegment.requests),
                    child: Row(children: [
                      Icon(Icons.mark_email_unread_outlined, color: AppTheme.accentText),
                      const SizedBox(width: 12),
                      Expanded(child: Text('${badges.requests} ${badges.requests == 1 ? 'request is' : 'requests are'} waiting', style: AppText.title.copyWith(fontSize: 15))),
                      Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                    ]),
                  ),
                ],
                if (crewsOn) ...[
                  const SizedBox(height: Space.s16),
                  SectionTitle(rcT('v362.com.hub.stamps'), action: 'See all', onAction: () => _openPeople(segment: PeopleSegment.crews)),
                  const SizedBox(height: Space.s8),
                  _stampRow(ordered, opClubs),
                ],
                if (_forceInvites || _prefs.shows(HubSection.invites)) ...[
                  const SizedBox(height: Space.s16),
                  Column(
                    key: _invitesKey,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _invites(clubs, crewsOn ? crewsSvc.invites : const <CrewInvite>[]),
                  ),
                ],
                if (crewsOn && _prefs.shows(HubSection.find)) ...[
                  const SizedBox(height: Space.s16),
                  DsCard(
                    key: const Key('com_hub_find'),
                    onTap: () => ComFindScreen.open(context),
                    semanticsLabel: '${rcT('v362.com.find.title')}. ${rcT('v362.com.find.search')}',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(rcT('v362.com.find.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Row(children: [
                        Icon(Icons.search_rounded, color: AppTheme.text2),
                        const SizedBox(width: 8),
                        Expanded(child: Text(rcT('v362.com.find.search'), style: AppText.body.copyWith(color: AppTheme.textFaint))),
                      ]),
                    ]),
                  ),
                ],
                if (credOn && _prefs.shows(HubSection.board) && boardCrew != null && (_board.isNotEmpty || _sweeper != null || _points != null)) ...[
                  const SizedBox(height: Space.s16),
                  _boardCard(boardCrew),
                ],
                if (_prefs.shows(HubSection.upcoming) && _nextRide != null && boardCrew != null) ...[
                  const SizedBox(height: Space.s16),
                  _rideCard(boardCrew, _nextRide!),
                ],
                if (friendsOn) ...[
                  const SizedBox(height: Space.s24),
                  SectionTitle('Friends', action: 'All friends', onAction: () => _openPeople(segment: PeopleSegment.friends)),
                  const SizedBox(height: Space.s8),
                  if (friends.isEmpty)
                    Text('Add riding friends by username or with your invite link.', style: AppText.label)
                  else
                    SizedBox(
                      height: 96,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: friends.length.clamp(0, 12),
                        separatorBuilder: (_, _) => const SizedBox(width: Space.s12),
                        itemBuilder: (_, i) {
                          final f = friends[i];
                          final name = f.displayName.isNotEmpty ? f.displayName : f.username;
                          return Semantics(
                            button: true,
                            label: 'Open $name',
                            excludeSemantics: true,
                            onTap: () => RiderProfileScreen.open(context, f.username),
                            child: Pressable(
                              onTap: () => RiderProfileScreen.open(context, f.username),
                              child: SizedBox(
                                width: 64,
                                child: Column(children: [
                                  UserAvatar(label: name, avatarUrl: context.featureOn(FriendsService.photosFlag) ? f.avatarUrl : null, size: 56),
                                  const SizedBox(height: 6),
                                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text)),
                                ]),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
                const SizedBox(height: Space.s24),
                const SectionTitle('Ride better together'),
                const SizedBox(height: Space.s8),
                const RiderScoreCard(),
                if (context.featureOn('leaderboard')) ...[
                  const SizedBox(height: Space.s12),
                  DsCard(
                    key: const Key('com_hub_leaderboard'),
                    onTap: () => LeaderboardScreen.open(context),
                    child: Row(children: [
                      Icon(Icons.emoji_events_outlined, color: AppTheme.accent),
                      const SizedBox(width: 12),
                      Expanded(child: Text(LeaderboardScreen.title, style: AppText.title.copyWith(fontSize: 15))),
                      Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                    ]),
                  ),
                ],
                const SizedBox(height: Space.s24),
                DsCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    if (friendsOn) DsListRow(icon: Icons.people_alt_outlined, label: 'Friends', onTap: () => _openPeople(segment: PeopleSegment.friends)),
                    if (crewsOn) DsListRow(icon: Icons.groups_outlined, label: 'Crews', onTap: () => _openPeople(segment: PeopleSegment.crews)),
                    DsListRow(icon: Icons.inbox_outlined, label: 'Requests', value: badges.requests > 0 ? '${badges.requests}' : null, divider: false, onTap: () => _openPeople(segment: PeopleSegment.requests)),
                  ]),
                ),
                if (credOn) const RcFairPlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stampRow(List<CrewSummary> crews, List<ClubSummary> opClubs) {
    Widget tile({required Key key, required String label, required String sub, required Widget art, required VoidCallback onTap}) => Semantics(
          button: true,
          label: sub.isEmpty ? label : '$label, $sub',
          excludeSemantics: true,
          onTap: onTap,
          child: Pressable(
            key: key,
            onTap: onTap,
            child: SizedBox(
              width: 88,
              child: Column(children: [
                art,
                const SizedBox(height: 4),
                // v3.62 polish: two lines for club names ("Hyderabad Night Riders") before the ellipsis.
                Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700)),
                if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.accentText)),
              ]),
            ),
          ),
        );
    final tiles = <Widget>[
      for (final c in crews)
        tile(
          key: Key('com_hub_stamp_${c.crewId}'),
          label: c.name,
          sub: [if (_prefs.isPinned(c.crewId)) 'Pinned', if (c.pendingVotes > 0) 'Poll open'].join(' · '),
          art: ClubStamp(name: c.name, photoUrl: c.photoUrl, size: 64, tilt: _prefs.isPinned(c.crewId) ? -6 : 0, look: c.look),
          onTap: () => CrewDetailScreen.open(context, c.crewId),
        ),
      for (final c in opClubs)
        tile(key: Key('com_hub_club_${c.crewId}'), label: c.name, sub: 'Club', art: ClubStamp(name: c.name, size: 64, tilt: 0), onTap: () => ClubSheet.show(context, c)),
      tile(
        key: const Key('com_hub_start'),
        label: rcT('v362.com.hub.start'),
        sub: '',
        art: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppTheme.border2, width: 2)),
          child: Icon(Icons.add_rounded, color: AppTheme.accentText),
        ),
        onTap: _startCrew,
      ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      // v3.62 polish: room for a two-line name plus the status line (three caption lines).
      height: 64 + 4 + 54 * scale + 8,
      child: ListView.separated(
        key: const Key('com_hub_stamps'),
        scrollDirection: Axis.horizontal,
        itemCount: tiles.length,
        separatorBuilder: (_, _) => const SizedBox(width: Space.s8),
        itemBuilder: (_, i) => tiles[i],
      ),
    );
  }

  List<Widget> _invites(ClubsSnapshot clubs, List<CrewInvite> crewInvites) {
    final api = context.read<ApiClient?>();
    return [
      for (final i in clubs.invites)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s8),
          child: DsCard(
            warning: true,
            child: Row(children: [
              Icon(Icons.flag_outlined, color: AppTheme.warnText),
              const SizedBox(width: 12),
              Expanded(child: Text('${i.name} · Club invite', style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: api == null
                    ? null
                    : () async {
                        final err = await ClubsService(api).answer(i.inviteId, true);
                        if (!mounted) return;
                        showAppToast(context, err ?? 'You joined ${i.name}', error: err != null);
                        await _refresh();
                      },
                child: const Text('Accept'),
              ),
            ]),
          ),
        ),
      for (final i in crewInvites)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s8),
          child: DsCard(
            key: Key('com_hub_invite_${i.inviteId}'),
            warning: true,
            // v3.62 wave 4: Invite_ClubInvite (the invitee's card) with Join / Not now.
            onTap: () async {
              final joined = await ClubInviteCard.show(context, i);
              if (joined != null) await _refresh();
            },
            semanticsLabel: rcT('v362.com.hub.invite', {'who': i.invitedBy, 'club': i.crewName}),
            child: Row(children: [
              Icon(Icons.mail_outline_rounded, color: AppTheme.warnText),
              const SizedBox(width: 12),
              Expanded(child: Text(rcT('v362.com.hub.invite', {'who': i.invitedBy, 'club': i.crewName}), style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
              Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
            ]),
          ),
        ),
      DsCard(
        key: const Key('com_hub_code'),
        dashed: true,
        // v3.62 polish: "Join with code" sits at the end of the text row, not on a row of its own.
        // At large text the button takes at most half the row and its label wraps to two lines.
        child: LayoutBuilder(
          builder: (context, box) => Row(children: [
            Icon(Icons.qr_code_2_rounded, color: AppTheme.accentText),
            const SizedBox(width: 12),
            Expanded(child: Text(rcT('v362.com.hub.code'), style: AppText.body)),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
              child: TextButton(
                key: const Key('com_hub_join_code'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: api == null
                    ? null
                    : () async {
                        final joined = await JoinClubSheet.show(context);
                        if (joined == true) await _refresh();
                      },
                child: const Text('Join with code', maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis),
              ),
            ),
          ]),
        ),
      ),
    ];
  }

  Widget _boardCard(CrewSummary crew) {
    final top = _board.where((r) => r.rank != null).take(3).toList();
    final me = _board.where((r) => r.isMe && !top.contains(r)).toList();
    final s = _sweeper;
    return DsCard(
      key: const Key('com_hub_board'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLeaderboardScreen(crewId: crew.crewId, crewName: crew.name))),
      semanticsLabel: '${rcT('v362.com.hub.board')}, ${crew.name}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(rcT('v362.com.hub.board'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
        Text('${crew.name} · ${rcT('v362.com.hub.boardSub')}', style: AppText.caption),
        if (_points case final p?) ...[
          const SizedBox(height: 6),
          Text('${fmtThousands(p.total)} ${rcT('v362.club.points.total')}', key: const Key('com_hub_points_total'), style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
          if (p.hiddenLine case final h?) Text(h, key: const Key('com_hub_points_hidden'), style: AppText.caption),
        ],
        const SizedBox(height: 6),
        for (final r in [...top, ...me])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(width: 28, child: Text(r.rankLabel, style: AppText.label.copyWith(fontWeight: FontWeight.w800))),
              Expanded(child: Text(r.isMe ? 'You' : r.username, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: r.roadPoints.fold(
                  shown: (p) => Text('${fmtThousands(p)} RP', textAlign: TextAlign.end, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
                  hidden: () => const HiddenByRider(),
                ),
              ),
            ]),
          ),
        if (s != null) ...[
          const Divider(),
          Text(rcT('v362.club.sweeper.title').toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
          s.rider == null || s.rider!.isHidden
              ? const HiddenByRider()
              : Text([s.rider!.valueOrNull!.shownName, s.rider!.valueOrNull!.line].where((x) => x.isNotEmpty).join(' · '), style: AppText.body),
        ],
      ]),
    );
  }

  Widget _rideCard(CrewSummary crew, CommunityRide r) {
    final api = context.read<ApiClient?>();
    final interested = r.myAnswer == 'INTERESTED';
    return DsCard(
      key: const Key('com_hub_ride'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${rcT('v362.com.hub.upcoming')} · ${crew.name}${r.when.isEmpty ? '' : ' · ${r.when}'}'.toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText)),
        const SizedBox(height: 4),
        Text(r.title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
        Text([if (r.meetName.isNotEmpty) 'Meet at ${r.meetName}', '${r.interestedCount} interested'].join(' · '), style: AppText.caption),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('com_hub_ride_interested'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: api == null || interested
                ? null
                : () async {
                    final err = await CommunitiesService(api).answer(crew.crewId, r.rideId, true);
                    if (!mounted) return;
                    showAppToast(context, err ?? rcT('v362.club.join.counted'), error: err != null);
                    await _loadFirstClub();
                  },
            child: Text(interested ? "You're in" : 'Interested'),
          ),
        ),
      ]),
    );
  }
}

/// v3.62 wave 2 Com_HubCustomise ("Make it yours"): pin clubs to the front and order them (buttons, so TalkBack can
/// do it too), the sections on the hub, and my stamp ink (my own Road cred look, switch `roadCred`). Pins, order and
/// sections stay on this phone. Pops with the new choices.
class ComHubCustomiseScreen extends StatefulWidget {
  const ComHubCustomiseScreen({super.key, required this.prefs, required this.crews});
  final HubPrefs prefs;
  final List<CrewSummary> crews;

  @override
  State<ComHubCustomiseScreen> createState() => _ComHubCustomiseScreenState();
}

class _ComHubCustomiseScreenState extends State<ComHubCustomiseScreen> {
  late HubPrefs _p = widget.prefs;

  void _move(String id, int by, String name) {
    final before = _p;
    setState(() => _p = _p.move(id, by));
    final place = _p.pinned.indexOf(id) + 1;
    showAppToast(context, '$name moved to ${_ordinal(place)}', actionLabel: 'Undo', onAction: () {
      if (mounted) setState(() => _p = before);
    });
  }

  static String _ordinal(int n) => switch (n) { 1 => '1st', 2 => '2nd', 3 => '3rd', _ => '${n}th' };

  @override
  Widget build(BuildContext context) {
    final byId = {for (final c in widget.crews) c.crewId: c};
    final order = _p.order([for (final c in widget.crews) c.crewId]);
    final rc = clubCredOn(context) ? context.watch<RoadCredService?>() : null;
    final s = rc?.summary;
    final inks = s == null ? const <RoadUnlock>[] : [for (final u in s.unlocks) if (u.kind == UnlockKind.stampInk) u];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_p);
      },
      child: RcPage(
        title: rcT('v362.com.custom.title'),
        subtitle: rcT('v362.com.custom.sub'),
        bottom: DsButton(key: const Key('com_custom_done'), label: 'Done', onPressed: () => Navigator.of(context).pop(_p)),
        children: [
          Text(rcT('v362.com.hub.stamps'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: Space.s8),
          if (order.isEmpty) Text(rcT('v362.com.custom.noClubs'), style: AppText.label),
          DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [
              for (final id in order)
                Row(key: Key('com_custom_row_$id'), children: [
                  ClubStamp(name: byId[id]!.name, photoUrl: byId[id]!.photoUrl, size: 40, tilt: 0, look: byId[id]!.look),
                  const SizedBox(width: 10),
                  Expanded(child: Text(byId[id]!.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
                  if (_p.isPinned(id)) ...[
                    IconButton(tooltip: 'Move ${byId[id]!.name} up', icon: const Icon(Icons.arrow_upward_rounded), onPressed: _p.pinned.first == id ? null : () => _move(id, -1, byId[id]!.name)),
                    IconButton(tooltip: 'Move ${byId[id]!.name} down', icon: const Icon(Icons.arrow_downward_rounded), onPressed: _p.pinned.last == id ? null : () => _move(id, 1, byId[id]!.name)),
                  ],
                  IconButton(
                    key: Key('com_custom_pin_$id'),
                    tooltip: _p.isPinned(id) ? 'Unpin ${byId[id]!.name}' : 'Pin ${byId[id]!.name}',
                    icon: Icon(_p.isPinned(id) ? Icons.push_pin_rounded : Icons.push_pin_outlined, color: _p.isPinned(id) ? AppTheme.accentText : AppTheme.text2),
                    onPressed: () => setState(() => _p = _p.togglePin(id)),
                  ),
                ]),
            ]),
          ),
          const SizedBox(height: Space.s16),
          Text(rcT('v362.com.custom.sections'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: Space.s8),
          DsCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [
              for (final sec in HubSection.values)
                DsSwitchRow(
                  key: Key('com_custom_section_${sec.wire}'),
                  label: sec.label,
                  value: _p.shows(sec),
                  divider: sec != HubSection.values.last,
                  onChanged: (v) => setState(() => _p = _p.withSection(sec, v)),
                ),
            ]),
          ),
          if (rc != null && inks.isNotEmpty) ...[
            const SizedBox(height: Space.s16),
            Text(rcT('v362.com.custom.ink'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(rcT('v362.com.custom.inkSub'), style: AppText.caption),
            const SizedBox(height: Space.s8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final u in inks)
                ChoiceChip(
                  key: Key('com_custom_ink_${u.id}'),
                  label: Text(u.unlocked ? u.name : '${u.name} · ${u.needLine}'),
                  avatar: u.unlocked ? null : const Icon(Icons.lock_outline_rounded, size: 16),
                  selected: (s!.equipped.stampInk ?? UnlockKind.stampInk.defaultId) == u.id,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: !u.unlocked
                      ? null
                      : (_) async {
                          final ok = await rc.equip(UnlockKind.stampInk, u.id);
                          if (!context.mounted) return;
                          showAppToast(context, ok ? rcT('v362.rc.looks.worn', {'name': u.name}) : rcT('v362.rc.notSaved'), error: !ok);
                        },
                ),
            ]),
          ],
        ],
      ),
    );
  }
}
