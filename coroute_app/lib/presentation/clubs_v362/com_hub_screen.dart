import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_rides_service.dart';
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
import '../../domain/chat/chat_names.dart';
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../../domain/social/community_hub.dart';
import '../road_cred/rew_social_screens.dart';
import '../invite_share_v362/club_invite_v362.dart'; // v3.62 wave 4
import '../home_trips_v362/ht_widgets_v362.dart' show HtLevelChip; // v3.62 polish
import '../road_cred/road_cred_widgets.dart';
import '../score/leaderboard_screen.dart';
import '../score/rider_score_card.dart';
import '../club_rides/club_ride_sections.dart';
import '../social/club_widgets.dart';
import '../social/crew_create_flow.dart';
import '../social/crew_detail_screen.dart';
import '../social/people_screen.dart';
import '../social/rider_profile_screen.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';
import '../layouts_v3/community_chat/cc_layout.dart';
import 'com_find_screen.dart';
import '../feed/feed_entry.dart' show FeedHubCard; // v3.62 community + rider feed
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
    _loadMyClubRides();
    await _loadFirstClub();
  }

  /// v3.62 club-hosted rides: the rides of the rider's own crews and clubs (hub order), for "Coming up".
  void _loadMyClubRides() {
    final api = context.read<ApiClient?>();
    if (!mounted || api == null || !ClubRidesService.enabled) return;
    final crews = context.read<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final byId = {for (final c in crews) c.crewId: c};
    ClubRidesService.of(api).loadMine([for (final id in _prefs.order(byId.keys.toList())) (id, byId[id]!.name)]).ignore();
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
        // v3.62: with club-hosted rides on, club rides show in the club ride cards of "Coming up" instead.
        final clubCards = ClubRidesService.enabled;
        for (final r in list) {
          if (!r.past && !r.cancelled && !(clubCards && r.clubRide)) {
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
  Widget build(BuildContext context) => CcLayoutScope(builder: (context, layout) => layout == null ? _legacy(context) : _v3(context, layout));

  /// v3.62 Community layouts: what every layout of the hub reads (same data, same switches).
  _HubData _data(BuildContext context) {
    final friendsSvc = context.watch<FriendsService?>();
    final friendsOn = friendsSvc != null && context.featureOn(FriendsService.friendsFlag);
    final crewsSvc = context.watch<CrewsService?>();
    final crewsOn = crewsSvc != null && context.featureOn(CrewsService.crewsFlag);
    final credOn = clubCredOn(context);
    final crews = crewsOn ? crewsSvc.crews : const <CrewSummary>[];
    final byId = {for (final c in crews) c.crewId: c};
    final clubs = _clubs ?? const ClubsSnapshot();
    return _HubData(
      friendsOn: friendsOn,
      crewsOn: crewsOn,
      credOn: credOn,
      summary: credOn ? context.watch<RoadCredService?>()?.summary : null,
      badges: peopleBadgesOf(context),
      ordered: [for (final id in _prefs.order([for (final c in crews) c.crewId])) byId[id]!],
      opClubs: [for (final c in clubs.clubs) if (!byId.containsKey(c.crewId)) c],
      clubs: clubs,
      crewInvites: crewsOn ? crewsSvc.invites : const <CrewInvite>[],
      friends: friendsOn ? friendsSvc.friends : const <FriendEntry>[],
      boardCrew: _boardCrewId == null ? null : byId[_boardCrewId],
    );
  }

  /// Today's hub (switches off), unchanged apart from the v3.62 short-name fix.
  Widget _legacy(BuildContext context) {
    final d = _data(context);
    final friendsOn = d.friendsOn;
    final crewsOn = d.crewsOn;
    final badges = d.badges;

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
                _chipsRow(d.summary),
                if (badges.requests > 0) ...[
                  const SizedBox(height: Space.s12),
                  _requestsCard(badges.requests),
                ],
                if (crewsOn) ...[
                  const SizedBox(height: Space.s16),
                  SectionTitle(rcT('v362.com.hub.stamps'), action: 'See all', onAction: () => _openPeople(segment: PeopleSegment.crews)),
                  const SizedBox(height: Space.s8),
                  _stampRow(d.ordered, d.opClubs),
                ],
                if (_forceInvites || _prefs.shows(HubSection.invites)) ...[
                  const SizedBox(height: Space.s16),
                  _invitesColumn(d.clubs, d.crewInvites),
                ],
                if (crewsOn && _prefs.shows(HubSection.find)) ...[
                  const SizedBox(height: Space.s16),
                  _findCard(),
                ],
                if (_showBoard(d)) ...[
                  const SizedBox(height: Space.s16),
                  _boardCard(d.boardCrew!),
                ],
                if (_showRide(d)) ...[
                  const SizedBox(height: Space.s16),
                  _rideCard(d.boardCrew!, _nextRide!),
                ],
                if (_prefs.shows(HubSection.upcoming)) const MyClubRidesComingUp(key: Key('com_hub_club_rides'), header: SizedBox(height: Space.s16)),
                if (friendsOn) ...[
                  const SizedBox(height: Space.s24),
                  SectionTitle('Friends', action: 'All friends', onAction: () => _openPeople(segment: PeopleSegment.friends)),
                  const SizedBox(height: Space.s8),
                  _friendsStrip(d.friends),
                ],
                const SizedBox(height: Space.s24),
                const SectionTitle('Ride better together'),
                const SizedBox(height: Space.s8),
                ..._together(friendsOn: friendsOn, crewsOn: crewsOn, credOn: d.credOn, requests: badges.requests),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _showBoard(_HubData d) => d.credOn && _prefs.shows(HubSection.board) && d.boardCrew != null && (_board.isNotEmpty || _sweeper != null || _points != null);
  bool _showRide(_HubData d) => _prefs.shows(HubSection.upcoming) && _nextRide != null && d.boardCrew != null;

  Widget _chipsRow(RoadCredSummary? summary) => Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ActionChip(
          key: const Key('com_hub_customise'),
          avatar: const Icon(Icons.tune_rounded, size: 18),
          label: Text(rcT('v362.com.custom.title')),
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onPressed: _customise,
        ),
        // v3.62 polish: the same star level chip as Home, Explore and Settings (was a medal chip).
        if (summary != null) const HtLevelChip(key: Key('com_hub_cred')),
      ]);

  static String _requestsLine(int n) => '$n ${n == 1 ? 'request is' : 'requests are'} waiting';

  Widget _requestsCard(int n) => DsCard(
        key: const Key('com_hub_requests'),
        tinted: true,
        onTap: () => _openPeople(segment: PeopleSegment.requests),
        child: Row(children: [
          Icon(Icons.mark_email_unread_outlined, color: AppTheme.accentText),
          const SizedBox(width: 12),
          Expanded(child: Text(_requestsLine(n), style: AppText.title.copyWith(fontSize: 15))),
          Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
        ]),
      );

  Widget _invitesColumn(ClubsSnapshot clubs, List<CrewInvite> crewInvites) => Column(
        key: _invitesKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _invites(clubs, crewInvites),
      );

  Widget _findCard() => DsCard(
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
      );

  /// v3.62 privacy fix (owner, 5 Dec 2026): friends show the short display name, never the username (in every
  /// layout and with the switches off).
  Widget _friendsStrip(List<FriendEntry> friends) {
    if (friends.isEmpty) return Text('Add riding friends by username or with your invite link.', style: AppText.label);
    return SizedBox(
      height: 96,
      child: ListView.separated(
        key: const Key('com_hub_friends'),
        scrollDirection: Axis.horizontal,
        itemCount: friends.length.clamp(0, 12),
        separatorBuilder: (_, _) => const SizedBox(width: Space.s12),
        itemBuilder: (_, i) {
          final f = friends[i];
          final name = ChatNames.person(f.displayName, fallback: 'Rider');
          return Semantics(
            button: true,
            label: 'Open $name',
            excludeSemantics: true,
            onTap: () => RiderProfileScreen.open(context, f.username),
            child: Pressable(
              key: Key('com_hub_friend_${f.username}'),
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
    );
  }

  List<Widget> _together({required bool friendsOn, required bool crewsOn, required bool credOn, required int requests}) => [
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
            DsListRow(icon: Icons.inbox_outlined, label: 'Requests', value: requests > 0 ? '$requests' : null, divider: false, onTap: () => _openPeople(segment: PeopleSegment.requests)),
          ]),
        ),
        if (credOn) const RcFairPlay(),
      ];

  // ------------------------------------------------------------------ v3.62 Bold / Calm (Community_Bold / _Calm)

  Widget _v3(BuildContext context, AppLayout layout) {
    final d = _data(context);
    final bold = layout == AppLayout.bold;
    final list = ListView(
      key: const Key('com_hub_list'),
      padding: EdgeInsets.fromLTRB(bold ? 0 : 20, bold ? 0 : 16, bold ? 0 : 20, 96),
      physics: AppScrollBehavior.physics,
      children: bold ? _boldChildren(d) : _calmChildren(d),
    );
    final body = ContentWidth(maxWidth: 680, child: AppRefresh(onRefresh: _refresh, child: list));
    final page = Scaffold(
      key: Key('com_hub_${layout.name}'),
      backgroundColor: AppTheme.bg,
      // Bold: the hero runs under the status bar (it adds the inset itself).
      body: bold ? body : SafeArea(bottom: false, child: body),
    );
    // Bold: light status-bar icons on the dark gradient.
    return bold ? AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: page) : page;
  }

  List<Widget> _calmChildren(_HubData d) => [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(rcT('v362.com.hub.title'), style: AppText.headline.copyWith(fontSize: 26, fontWeight: FontWeight.w800))),
              Text(rcT('v362.com.hub.sub'), style: AppText.label),
            ]),
          ),
          if (d.crewsOn) CcRoundButton(key: const Key('com_hub_search'), icon: Icons.search_rounded, label: 'Search communities', onTap: () => ComFindScreen.open(context)),
        ]),
        const SizedBox(height: Space.s8),
        _chipsRow(d.summary),
        if (d.badges.requests > 0) ...[
          const SizedBox(height: Space.s12),
          _requestsCard(d.badges.requests),
        ],
        if (d.crewsOn) ...[
          const SizedBox(height: Space.s12),
          CcBand(rcT('v362.com.hub.stamps'), action: 'See all', onAction: () => _openPeople(segment: PeopleSegment.crews)),
          _stampRow(d.ordered, d.opClubs),
        ],
        if (_forceInvites || _prefs.shows(HubSection.invites)) ...[
          const SizedBox(height: Space.s12),
          const CcBand('Invites'),
          _invitesColumn(d.clubs, d.crewInvites),
        ],
        if (d.crewsOn && _prefs.shows(HubSection.find)) ...[
          const SizedBox(height: Space.s12),
          const CcBand('Find'),
          _findCard(),
        ],
        if (_showBoard(d)) ...[
          const SizedBox(height: Space.s12),
          const CcBand('This month'),
          _boardCard(d.boardCrew!),
        ],
        if (_showRide(d)) ...[
          const SizedBox(height: Space.s12),
          const CcBand('Coming up'),
          _rideRow(d.boardCrew!, _nextRide!),
        ],
        // v3.62 club-hosted rides I am in or waiting on, under the same band (its own band when the row is not shown).
        if (_prefs.shows(HubSection.upcoming))
          MyClubRidesComingUp(
            key: const Key('com_hub_club_rides'),
            header: _showRide(d)
                ? const SizedBox(height: Space.s8)
                : const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SizedBox(height: Space.s12), CcBand('Coming up')]),
          ),
        const FeedHubCard(key: Key('com_hub_feed'), bold: false, top: Space.s12), // v3.62 community + rider feed (hides when off)
        if (d.friendsOn) ...[
          const SizedBox(height: Space.s12),
          CcBand('Friends', action: 'All friends', onAction: () => _openPeople(segment: PeopleSegment.friends)),
          _friendsStrip(d.friends),
        ],
        const SizedBox(height: Space.s12),
        const CcBand('Ride better together'),
        ..._together(friendsOn: d.friendsOn, crewsOn: d.crewsOn, credOn: d.credOn, requests: d.badges.requests),
      ];

  List<Widget> _boldChildren(_HubData d) {
    final n = d.badges.requests;
    final crewCount = d.ordered.length + d.opClubs.length;
    final counts = <String>[
      if (d.crewsOn) '$crewCount crews and clubs',
      if (d.friendsOn) '${d.friends.length} riding friends',
    ];
    return [
      CcHero(
        key: const Key('com_hub_hero'),
        kicker: 'Community',
        title: rcT('v362.com.hub.title'),
        sub: rcT('v362.com.hub.sub'),
        trailing: d.crewsOn ? CcRoundButton(key: const Key('com_hub_search'), icon: Icons.search_rounded, label: 'Search communities', onHero: true, onTap: () => ComFindScreen.open(context)) : null,
        overlap: d.crewsOn
            ? DsCard(
                key: const Key('com_hub_stamps_card'),
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SectionTitle(rcT('v362.com.hub.stamps'), action: 'See all', onAction: () => _openPeople(segment: PeopleSegment.crews)),
                  const SizedBox(height: 6),
                  _stampRow(d.ordered, d.opClubs),
                ]),
              )
            : null,
        children: [
          const SizedBox(height: Space.s12),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            CcGlassChip(key: const Key('com_hub_customise'), icon: Icons.tune_rounded, label: rcT('v362.com.custom.title'), onTap: _customise),
            if (d.summary != null) const HtLevelChip(key: Key('com_hub_cred')),
          ]),
          if (counts.isNotEmpty || n > 0) ...[
            const SizedBox(height: Space.s16),
            Wrap(spacing: 20, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (counts.isNotEmpty)
                Semantics(
                  container: true,
                  key: const Key('com_hub_counts'),
                  label: counts.join(', '),
                  excludeSemantics: true,
                  child: Wrap(spacing: 20, runSpacing: 8, children: [
                    if (d.crewsOn) CcCount(value: '$crewCount', label: 'crews and clubs', onHero: true),
                    if (d.friendsOn) CcCount(value: '${d.friends.length}', label: 'riding friends', onHero: true),
                  ]),
                ),
              if (n > 0)
                Semantics(
                  button: true,
                  label: _requestsLine(n),
                  excludeSemantics: true,
                  onTap: () => _openPeople(segment: PeopleSegment.requests),
                  child: Material(
                    key: const Key('com_hub_requests'),
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openPeople(segment: PeopleSegment.requests),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48, maxWidth: 220),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.inbox_outlined, size: 20, color: CcHeroColors.road()),
                            const SizedBox(width: 8),
                            Flexible(child: Text(_requestsLine(n), style: AppText.label.copyWith(color: CcHeroColors.road(), fontWeight: FontWeight.w700))),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ],
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_forceInvites || _prefs.shows(HubSection.invites)) ...[
            const SizedBox(height: Space.s16),
            _invitesColumn(d.clubs, d.crewInvites),
          ],
          if (d.crewsOn && _prefs.shows(HubSection.find)) ...[
            const SizedBox(height: Space.s16),
            _findPictureCard(),
          ],
          if (_showBoard(d)) ...[
            const SizedBox(height: Space.s16),
            _boardPodiumCard(d.boardCrew!),
          ],
          if (_showRide(d)) ...[
            const SizedBox(height: Space.s16),
            _ridePictureCard(d.boardCrew!, _nextRide!),
          ],
          if (_prefs.shows(HubSection.upcoming)) const MyClubRidesComingUp(key: Key('com_hub_club_rides'), bold: true, header: SizedBox(height: Space.s16)),
          const FeedHubCard(key: Key('com_hub_feed')), // v3.62 community + rider feed (hides when off)
          if (d.friendsOn) ...[
            const SizedBox(height: Space.s24),
            SectionTitle('Friends', action: 'All friends', onAction: () => _openPeople(segment: PeopleSegment.friends)),
            const SizedBox(height: Space.s8),
            _friendsStrip(d.friends),
          ],
          const SizedBox(height: Space.s24),
          const SectionTitle('Ride better together'),
          const SizedBox(height: Space.s8),
          ..._together(friendsOn: d.friendsOn, crewsOn: d.crewsOn, credOn: d.credOn, requests: n),
        ]),
      ),
    ];
  }

  Widget _findPictureCard() => DsCard(
        key: const Key('com_hub_find'),
        padding: EdgeInsets.zero,
        onTap: () => ComFindScreen.open(context),
        semanticsLabel: '${rcT('v362.com.find.title')}. ${rcT('v362.com.find.search')}',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.lg)),
            child: CcPicture(
              art: CcArt.skyline,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rcT('v362.com.find.title'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: CcHeroColors.road())),
                  Text(rcT('v362.com.find.sub'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: CcHeroColors.road())),
                ]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: AppTheme.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppTheme.border)),
              child: Row(children: [
                Icon(Icons.search_rounded, color: AppTheme.text2),
                const SizedBox(width: 8),
                Expanded(child: Text(rcT('v362.com.find.search'), style: AppText.body.copyWith(color: AppTheme.textFaint))),
              ]),
            ),
          ),
        ]),
      );

  /// v3.62 privacy fix: board names are the short display name, never the username.
  static String _boardName(LeaderboardRow r) => r.isMe ? 'You' : ChatNames.person(r.displayName, fallback: 'Rider');

  Widget _boardPodiumCard(CrewSummary crew) {
    final top = _board.where((r) => r.rank != null).take(3).toList();
    final me = _board.where((r) => r.isMe && !top.contains(r)).toList();
    final s = _sweeper;
    final places = [
      for (var i = 0; i < top.length; i++)
        CcPodiumPlace(
          rank: i + 1,
          name: _boardName(top[i]),
          initials: ccInitials(_boardName(top[i])),
          points: top[i].roadPoints.fold<String?>(shown: (p) => '${fmtThousands(p)} RP', hidden: () => null),
          hidden: top[i].roadPoints.isHidden,
        ),
    ];
    return DsCard(
      key: const Key('com_hub_board'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLeaderboardScreen(crewId: crew.crewId, crewName: crew.name))),
      semanticsLabel: '${rcT('v362.com.hub.board')}, ${crew.name}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.emoji_events_outlined, color: AppTheme.warnText),
          const SizedBox(width: 8),
          Expanded(child: Text(rcT('v362.com.hub.board'), style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
        Text('${crew.name} · ${rcT('v362.com.hub.boardSub')}', style: AppText.caption),
        if (_points case final p?) ...[
          const SizedBox(height: 6),
          Text('${fmtThousands(p.total)} ${rcT('v362.club.points.total')}', key: const Key('com_hub_points_total'), style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
          if (p.hiddenLine case final h?) Text(h, key: const Key('com_hub_points_hidden'), style: AppText.caption),
        ],
        if (places.isNotEmpty) ...[
          const SizedBox(height: 10),
          CcPodium(key: const Key('com_hub_podium'), places: places),
        ],
        for (final r in me)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              SizedBox(width: 40, child: Text(r.rankLabel, style: AppText.label.copyWith(fontWeight: FontWeight.w800))),
              Expanded(child: Text('You', maxLines: 1, style: AppText.body)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: r.roadPoints.fold(
                  shown: (p) => Text('${fmtThousands(p)} RP', textAlign: TextAlign.end, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
                  hidden: () => const HiddenByRider(),
                ),
              ),
            ]),
          ),
        if (s != null)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Icon(Icons.military_tech_rounded, color: AppTheme.warnText),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rcT('v362.club.sweeper.title').toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
                  s.rider == null || s.rider!.isHidden
                      ? const HiddenByRider()
                      : Text([s.rider!.valueOrNull!.shownName, s.rider!.valueOrNull!.line].where((x) => x.isNotEmpty).join(' · '), style: AppText.body),
                ]),
              ),
            ]),
          ),
      ]),
    );
  }

  Future<void> _markInterested(CrewSummary crew, CommunityRide r) async {
    final api = context.read<ApiClient?>();
    if (api == null) return;
    final err = await CommunitiesService(api).answer(crew.crewId, r.rideId, true);
    if (!mounted) return;
    showAppToast(context, err ?? rcT('v362.club.join.counted'), error: err != null);
    await _loadFirstClub();
  }

  Widget _interestedButton(CrewSummary crew, CommunityRide r, {bool filled = false}) {
    final api = context.read<ApiClient?>();
    final interested = r.myAnswer == 'INTERESTED';
    final onPressed = api == null || interested ? null : () => _markInterested(crew, r);
    final label = Text(interested ? "You're in" : 'Interested');
    return filled
        ? FilledButton(key: const Key('com_hub_ride_interested'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: onPressed, child: label)
        : TextButton(key: const Key('com_hub_ride_interested'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: onPressed, child: label);
  }

  /// Only the ride's real start time makes a date tag (none when the gateway sent no time).
  static DateTime? _rideDay(CommunityRide r) => r.startAt > 0 ? DateTime.fromMillisecondsSinceEpoch(r.startAt) : null;

  Widget _ridePictureCard(CrewSummary crew, CommunityRide r) {
    final day = _rideDay(r);
    return DsCard(
      key: const Key('com_hub_ride'),
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.lg)),
          child: CcPicture(
            art: CcArt.hills,
            height: 100,
            child: day == null ? null : Align(alignment: Alignment.topLeft, child: Padding(padding: const EdgeInsets.all(10), child: CcDateTile(at: day))),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${rcT('v362.com.hub.upcoming')} · ${crew.name}${r.when.isEmpty ? '' : ' · ${r.when}'}'.toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText)),
            const SizedBox(height: 4),
            Text(r.title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text([if (r.meetName.isNotEmpty) 'Meet at ${r.meetName}', '${r.interestedCount} interested'].join(' · '), style: AppText.caption),
            Align(alignment: Alignment.centerRight, child: _interestedButton(crew, r, filled: true)),
          ]),
        ),
      ]),
    );
  }

  Widget _rideRow(CrewSummary crew, CommunityRide r) {
    final day = _rideDay(r);
    return DsCard(
      key: const Key('com_hub_ride'),
      child: Row(children: [
        if (day != null) ...[CcDateTile(at: day, showMonth: false), const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            Text([crew.name, if (r.when.isNotEmpty) r.when, if (r.meetName.isNotEmpty) 'Meet at ${r.meetName}', '${r.interestedCount} interested'].join(' · '), style: AppText.caption),
          ]),
        ),
        const SizedBox(width: 8),
        Flexible(child: _interestedButton(crew, r)),
      ]),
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
            semanticsLabel: rcT('v362.com.hub.invite', {'who': i.inviterLabel.isEmpty ? 'A rider' : i.inviterLabel, 'club': i.crewName}),
            child: Row(children: [
              Icon(Icons.mail_outline_rounded, color: AppTheme.warnText),
              const SizedBox(width: 12),
              Expanded(child: Text(rcT('v362.com.hub.invite', {'who': i.inviterLabel.isEmpty ? 'A rider' : i.inviterLabel, 'club': i.crewName}), style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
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
              Expanded(child: Text(_boardName(r), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body)),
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

/// v3.62 Community layouts: what the hub reads once per build, shared by today's hub and the Bold / Calm ones.
class _HubData {
  const _HubData({
    required this.friendsOn,
    required this.crewsOn,
    required this.credOn,
    required this.summary,
    required this.badges,
    required this.ordered,
    required this.opClubs,
    required this.clubs,
    required this.crewInvites,
    required this.friends,
    required this.boardCrew,
  });
  final bool friendsOn;
  final bool crewsOn;
  final bool credOn;
  final RoadCredSummary? summary;
  final PeopleBadges badges;
  final List<CrewSummary> ordered;
  final List<ClubSummary> opClubs;
  final ClubsSnapshot clubs;
  final List<CrewInvite> crewInvites;
  final List<FriendEntry> friends;
  final CrewSummary? boardCrew;
}
