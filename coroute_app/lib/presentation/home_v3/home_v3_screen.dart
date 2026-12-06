import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/club_rides_service.dart';
import '../../data/services/clubs_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/explore_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/home_v3_prefs.dart';
import '../../data/services/ride_invites_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/explore/destinations.dart';
import '../../domain/home/home_layout_v362.dart';
import '../../domain/home/home_miles.dart';
import '../../domain/home/home_v3_stories.dart';
import '../../domain/profile/profile_grid_v362.dart' show ProfileStats;
import '../../domain/trips/trip_plan.dart';
import '../account/email_verify_banner.dart';
import '../club_rides/club_ride_sections.dart';
import '../explore/ride_detail_screen.dart';
import '../finding/find_anything_screen.dart';
import '../home/device_safety_facts.dart';
import '../home/home_next_steps_card.dart';
import '../home/ride_start_view.dart';
import '../home_trips_v362/home_v362_screen.dart' show HomeCustomiseSheet, HomeLayoutStore;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../rider/rider_home_screen.dart';
import '../road_cred/rew_hub_screen.dart';
import '../road_cred/rew_patches_screen.dart';
import '../safety/closed_during_ride_card.dart';
import '../social/club_widgets.dart';
import '../social/community_widgets.dart';
import '../social/crew_detail_screen.dart';
import '../social/ride_invite_screen.dart';
import '../social/rider_profile_screen.dart';
import '../trip/trip_feedback_sheet.dart';
import '../trip_planner/trip_planner_screen.dart';
import '../trips/home_trips_section.dart';
import '../trips/trip_invitation_screen.dart';
import '../trips/trip_page_screen.dart';
import '../widgets/admin_warning_card.dart';
import '../widgets/feature_switch.dart';
import 'home_v3_parts.dart';
import 'home_v3_story_viewer.dart';

/// v3.62 Home v3 shows with `redesignV362` and `homeStoriesV3` both on (watching).
bool homeV3On(BuildContext context) => htV362On(context) && context.featureOn(FeatureFlagsService.homeStoriesV3Flag);

/// v3.62 Home v3 (owner, 5 Dec 2026): "B2 · Bold hero" (canvases Home_v3_B2, Home_v3_B2_Dark) and, when the rider
/// picked Calm in Settings → App → Layout, "B1 · Classic stories" (Home_v3_B1). Both keep everything the v3.62 Home
/// had: Emergency (pinned at the top while Home scrolls), the safety line, the ride buttons, banners, Next steps,
/// live-to-join and invitations, the ride-today card with the late chips, Find anything and Customise Home.
class HomeV3Screen extends StatefulWidget {
  const HomeV3Screen({super.key, this.showRideSaved = false, this.onViewSummary, this.onDismissRideSaved, this.modeOverride, this.now});
  final bool showRideSaved;
  final VoidCallback? onViewSummary;
  final VoidCallback? onDismissRideSaved;

  /// Tests: force a state.
  final HomeMode? modeOverride;
  final DateTime? now;

  @override
  State<HomeV3Screen> createState() => _HomeV3ScreenState();
}

class _HomeV3ScreenState extends State<HomeV3Screen> {
  HomeLayout _layout = HomeLayout.defaults;
  List<Destination>? _destinations = SwrCache.shared.peek<List<Destination>>(ExploreService.cacheKey);
  ClubsSnapshot? _clubs = ClubsService.cached();
  DeviceSafetyFacts _facts = DeviceSafetyFacts.last ?? const DeviceSafetyFacts();
  (double, double)? _fix;
  List<FriendRide> _friends = const [];
  String? _rider;

  @override
  void initState() {
    super.initState();
    _rider = context.read<AuthService>().currentUserId;
    _friends = FriendsRideFeed.cached(_rider);
    AppLayoutStore.shared.useRider(_rider).ignore();
    StoriesSeenStore.shared.useRider(_rider).ignore();
    HomeLayoutStore.load().then((l) {
      if (mounted) setState(() => _layout = l);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load({bool force = false}) async {
    final api = context.read<ApiClient?>();
    final f = context.read<SafetyService?>()?.lastFix;
    if (f != null) _fix = (f.lat, f.lng);
    final rc = htCredOn(context) ? context.read<RoadCredService>() : null;
    final friends = context.read<FriendsService?>();
    if (friends != null && !friends.statsLoaded && !friends.loading) friends.refreshProfile().ignore();
    final friendsOn = context.featureOnNow('friends');
    final facts = DeviceSafetyFacts.load(context);
    final cached = await ExploreService.cached();
    if (!mounted) return;
    setState(() => _destinations ??= cached);
    await Future.wait<void>([
      facts.then((v) {
        if (mounted) setState(() => _facts = v);
      }),
      if (_fix == null)
        Future<void>(() async {
          try {
            final p = await Geolocator.getLastKnownPosition();
            if (p != null && mounted) setState(() => _fix = (p.latitude, p.longitude));
          } catch (_) {}
        }),
      if (rc != null) rc.refresh().then((_) {}).catchError((Object _) {}),
      if (api != null) ...[
        ExploreService(api).load().then((v) {
          if (mounted) setState(() => _destinations = v);
        }).catchError((Object _) {}),
        ClubsService(api).load().then((v) {
          if (mounted) setState(() => _clubs = v);
        }).catchError((Object _) {}),
        // v3.62 club-hosted rides of the rider's crews and clubs, for their story rings (switches off: nothing asked).
        if (ClubRidesService.enabled) _loadClubRides(api),
        // Friends' rides (town only). A failure or an older gateway (404) gives none: no friend stories, no error.
        if (friendsOn)
          FriendsRideFeed.load(api, riderId: _rider, force: force).then((v) {
            if (mounted) setState(() => _friends = v);
          }),
      ],
    ]);
  }

  /// v3.62 club-hosted rides: the club rides of the rider's crews (each crew at most once a minute).
  Future<void> _loadClubRides(ApiClient api) =>
      ClubRidesService.of(api).loadMine([for (final c in context.read<CrewsService?>()?.crews ?? const <CrewSummary>[]) (c.crewId, c.name)]);

  /// The crews whose club rides were last asked for; the crew list often arrives after Home's first load.
  String? _clubRideCrews;

  Future<void> _refresh() async {
    await Future.wait<void>([
      _load(force: true),
      if (context.read<CrewsService?>() != null) context.read<CrewsService>().refresh(),
      if (context.read<RideInvitesService?>() != null) context.read<RideInvitesService>().refresh(autoCheck: false),
      if (context.read<TripPlansService?>() != null) context.read<TripPlansService>().refresh(),
      if (context.read<FriendsService?>()?.statsLoaded ?? false) context.read<FriendsService>().refreshProfile(),
    ]);
  }

  Future<void> _customise() async {
    final l = await HomeCustomiseSheet.show(context, _layout);
    if (l == null || !mounted) return;
    setState(() => _layout = l);
    await HomeLayoutStore.save(l);
  }

  // ------------------------------------------------------------------------------------------- stories

  List<HomeStory> _stories(BuildContext context, DateTime now, Set<String> seen) {
    final trips = context.watch<TripPlansService?>();
    final invites = context.watch<RideInvitesService?>()?.pending ?? const [];
    final crews = context.watch<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final crewKey = [for (final c in crews) c.crewId].join(',');
    if (crewKey != _clubRideCrews && ClubRidesService.enabled) {
      _clubRideCrews = crewKey;
      final api = context.read<ApiClient?>();
      if (api != null && crews.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadClubRides(api).ignore();
        });
      }
    }
    final cred = htCred(context);
    StoryTrip trip(TripSummary t) => StoryTrip(tripId: t.tripId, name: t.name, hostFirstName: t.hostFirstName, atMs: t.scheduledAt ?? 0);
    StoryAward? award;
    StoryPatch? patch;
    if (cred != null) {
      final aw = [...cred.awards]..sort((a, b) => b.at.compareTo(a.at));
      if (aw.isNotEmpty) award = StoryAward(id: aw.first.id, title: aw.first.title, crewName: aw.first.crewName, note: aw.first.note, at: aw.first.at);
      final b = nextPatch(cred.badges);
      if (b != null) {
        final progress = b.progressLine.isNotEmpty ? b.progressLine : b.hint;
        patch = StoryPatch(badgeId: b.id, title: b.isMystery ? 'Next patch: mystery ${b.tier.label} patch' : nextPatchTitle(b), progress: progress);
      }
    }
    return HomeStories.build(
      liveToJoin: [for (final t in trips?.liveToJoin ?? const <TripSummary>[]) trip(t)],
      tripInvites: [for (final t in trips?.invitations ?? const <TripSummary>[]) trip(t)],
      rideInvites: [
        for (final i in invites)
          StoryRideInvite(inviteId: i.inviteId, hostName: i.hostFirstName.isNotEmpty ? i.hostFirstName : i.hostUsername, rideName: i.rideName, crewName: i.crewName, expiresAt: i.expiresAt),
      ],
      clubRides: [
        for (final c in _clubs?.clubs ?? const <ClubSummary>[])
          for (final r in c.upcoming) StoryClubRide(operatorId: c.operatorId, clubName: c.name, title: r.title, meetName: r.meetName, startsAt: r.startsAt),
      ],
      clubRideStories: ClubRideStories.of(context, now: now),
      polls: [
        for (final c in crews)
          if (c.openPolls > 0) StoryPoll(crewId: c.crewId, crewName: c.name, openPolls: c.openPolls, pendingVotes: c.pendingVotes, closesAt: c.nextPollClosesAt),
      ],
      award: award,
      friends: context.featureOn('friends') ? _friends : const [],
      patch: patch,
      seen: seen,
      nowMs: now.millisecondsSinceEpoch,
    );
  }

  void _openStory(HomeStory s) {
    switch (s.kind) {
      case StoryKind.liveRide:
        TripPageScreen.open(context, s.targetId);
      case StoryKind.tripInvite:
        TripInvitationScreen.open(context, tripId: s.targetId);
      case StoryKind.rideInvite:
        RideInviteScreen.open(context, s.targetId);
      case StoryKind.clubRide:
        // v3.62 club-hosted ride rings open the ride page; operator club rings keep the club sheet.
        if (ClubRideStories.open(context, s)) return;
        final club = _clubs?.clubs.where((c) => c.operatorId == s.targetId).firstOrNull;
        if (club != null) ClubSheet.show(context, club);
      case StoryKind.crewPoll:
        CrewDetailScreen.open(context, s.targetId);
      case StoryKind.award:
        RewHubScreen.open(context);
      case StoryKind.patch:
        RewPatchesScreen.open(context);
      case StoryKind.friendRide:
        // The feed gives the friend's id only; friends pass the gateway's shared-context check without a query.
        if (!RegExp(r'^usr_[a-z0-9_]{1,64}$').hasMatch(s.targetId)) return;
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RiderProfileScreen.at(path: '/users/id/${s.targetId}/profile')));
      case StoryKind.starter:
        switch (s.targetId) {
          case 'crew':
            FindCommunitiesScreen.open(context);
          case 'join':
            showJoinRideSheet(context);
          default:
            RewPatchesScreen.open(context);
        }
    }
  }

  void _tapStory(List<HomeStory> stories, int i) {
    final s = stories[i];
    if (!s.hasSeenState) {
      _openStory(s);
      return;
    }
    HomeStoryViewer.show(
      context,
      stories: [for (final x in stories) if (x.hasSeenState) x],
      initial: [for (final x in stories) if (x.hasSeenState) x].indexOf(s),
      onOpen: _openStory,
      onSeen: (x) => StoriesSeenStore.shared.markSeen(x.id),
    );
  }

  // ------------------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppLayoutStore.shared,
        StoriesSeenStore.shared,
        // v3.62 club-hosted rides: the rings follow the rider's club rides as they load.
        if (context.read<ApiClient?>() case final api? when ClubRidesService.enabled) ClubRidesService.of(api),
      ]),
      builder: (context, _) => _build(context, AppLayoutStore.shared.layout, StoriesSeenStore.shared.seen),
    );
  }

  Widget _build(BuildContext context, AppLayout appLayout, Set<String> seen) {
    final auth = context.watch<AuthService>();
    // The rider may be known only after Home was built (cold start with a saved session): both calls do nothing for
    // the same rider, and notify only after reading the phone (never during this build).
    if (auth.currentUserId != _rider) {
      _rider = auth.currentUserId;
      _friends = FriendsRideFeed.cached(_rider);
    }
    AppLayoutStore.shared.useRider(_rider).ignore();
    StoriesSeenStore.shared.useRider(_rider).ignore();
    final convoys = context.watch<ConvoyService?>();
    final trips = context.watch<TripPlansService?>();
    final history = context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[];
    final now = widget.now ?? DateTime.now();
    final next = trips?.nextTrip;
    var mode = widget.modeOverride ??
        HomeModes.pick(
          rideActive: convoys?.activeGroupId != null,
          nextTripAt: next?.imIn == true ? next?.scheduledAt : null,
          rides: history.length,
          hasTrips: (trips?.all.isNotEmpty ?? false),
          now: now,
        );
    if (mode == HomeMode.rideToday && next == null) mode = HomeMode.normal;
    final bold = appLayout == AppLayout.bold;
    final alert = RideStartView.alertFor(context,
        auth: auth, convoys: convoys, showRideSaved: widget.showRideSaved, onViewSummary: widget.onViewSummary, onDismissRideSaved: widget.onDismissRideSaved);

    // Hiding "From your crews" hides the stories row (Home_v3_B notes); the starter rings show when nothing is in it.
    final showStories = _layout.shows(HomeCard.crews) && mode != HomeMode.rideActive;
    var stories = showStories ? _stories(context, now, seen) : const <HomeStory>[];
    final starter = showStories && stories.isEmpty;
    if (starter) stories = HomeStories.starters(patches: htCred(context) != null);

    final banners = <Widget>[
      if (alert != null) ...[alert, const SizedBox(height: Space.s12)],
      const EmailVerifyBanner(),
      const ClosedDuringRideCard(),
      const AdminWarningCard(),
    ];
    final ride = V3RideBlock(mode: mode, onHero: true, onMenu: _customise, now: now, nearbyOk: _facts.nearbyOk);
    final search = context.featureOn('findAnything') ? V3SearchRow(onHero: bold, onTap: () => FindAnythingScreen.open(context)) : null;
    final chip = mode == HomeMode.rideActive ? null : const Align(alignment: Alignment.centerLeft, child: HtLevelChip());
    final storyRow = stories.isEmpty
        ? null
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            V3StoryRow(stories: stories, seen: seen, onTap: (i) => _tapStory(stories, i)),
            if (starter)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                child: Text("Your crews' invites, club rides, polls and patches show up here.", key: const Key('home_stories_empty'), style: AppText.caption),
              ),
          ]);

    final header = PinnedHeaderSliver(
      child: Container(
        key: const Key('home_v3_header'),
        decoration: bold ? BoxDecoration(color: V3Hero.top()) : BoxDecoration(color: AppTheme.bg),
        padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 6, 16, 8),
        child: V3Header(mode: mode, onHero: bold, now: now),
      ),
    );

    final List<Widget> top;
    if (bold) {
      top = [
        Stack(children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: storyRow == null ? 0 : 56,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: V3Hero.gradient(),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(34)),
              ),
              child: const ClipRRect(borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)), child: V3LaneMarks()),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, storyRow == null ? 24 : 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ?chip,
              if (search != null) ...[const SizedBox(height: 8), search],
              const SizedBox(height: 16),
              ride,
              if (storyRow != null) ...[
                const SizedBox(height: 22),
                Container(
                  key: const Key('home_v3_stories'),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(24), border: Border.all(color: AppTheme.border), boxShadow: dsFloatingShadow()),
                  child: storyRow,
                ),
              ],
            ]),
          ),
        ]),
      ];
    } else {
      top = [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ?chip,
            if (search != null) ...[const SizedBox(height: 8), search],
            if (storyRow != null) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Semantics(header: true, child: Text('Pack stories', style: AppText.title.copyWith(fontWeight: FontWeight.w800)))),
                if (!starter)
                  TextButton(
                    key: const Key('home_stories_all'),
                    onPressed: () => _tapStory(stories, HomeStories.firstUnseen(stories, seen)),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: const Text('All'),
                  ),
              ]),
              KeyedSubtree(key: const Key('home_v3_stories'), child: storyRow),
            ],
            const SizedBox(height: 12),
            ...banners,
            Container(
              key: const Key('home_v3_ride_card'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(gradient: V3Hero.gradient(), borderRadius: BorderRadius.circular(28)),
              child: Stack(children: [
                const Positioned.fill(child: V3LaneMarks()),
                Padding(padding: const EdgeInsets.fromLTRB(16, 10, 8, 16), child: Padding(padding: const EdgeInsets.only(right: 8), child: ride)),
              ]),
            ),
          ]),
        ),
      ];
    }

    final body = <Widget>[
      if (bold) ...[const SizedBox(height: 12), ...banners],
      const SizedBox(height: 12),
      if (mode != HomeMode.rideActive) const HomeNextStepsCard(),
      if (mode != HomeMode.rideActive) ..._cards(context, mode, history, bold: bold),
    ];

    return Scaffold(
      key: Key(bold ? 'home_v3_bold' : 'home_v3_calm'),
      backgroundColor: AppTheme.bg,
      body: KeyedSubtree(
        key: const Key('home_v3'),
        child: ContentWidth(
          maxWidth: 680,
          child: Stack(fit: StackFit.expand, children: [
            const PendingTripReviewCheck(),
            AppRefresh(
              onRefresh: _refresh,
              child: CustomScrollView(
                key: const Key('home_v3_scroll'),
                physics: AppScrollBehavior.physics,
                slivers: [
                  header,
                  SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top)),
                  SliverPadding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), sliver: SliverList.list(children: body)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// The cards under the hero. Default order: Bold (B2) = level, rides near you, next trip, miles, bike; Calm (B1) =
  /// three labelled bands. A rider's own order (Customise Home) wins in both, without bands.
  List<Widget> _cards(BuildContext context, HomeMode mode, List<TripHistoryModel> history, {required bool bold}) {
    final out = <Widget>[];
    void add(Widget? w) {
      if (w == null) return;
      out
        ..add(w)
        ..add(const SizedBox(height: Space.s16));
    }

    if (!_layout.isDefault) {
      for (final c in _layout.order) {
        add(_card(context, c, mode, history, bars: !bold));
      }
      return out;
    }
    if (bold) {
      for (final c in const [HomeCard.roadCred, HomeCard.ridesNear, HomeCard.nextTrip, HomeCard.stats, HomeCard.bike]) {
        add(_card(context, c, mode, history));
      }
      return out;
    }
    void band(String title, List<HomeCard> cards) {
      final ws = [for (final c in cards) ?_card(context, c, mode, history, bars: true)];
      if (ws.isEmpty) return;
      out.add(V3Band(title));
      for (final w in ws) {
        add(w);
      }
    }

    band('Coming up', const [HomeCard.nextTrip]);
    band('Your road', const [HomeCard.roadCred, HomeCard.stats, HomeCard.bike]);
    band('Go somewhere', const [HomeCard.ridesNear]);
    return out;
  }

  Widget? _card(BuildContext context, HomeCard c, HomeMode mode, List<TripHistoryModel> history, {bool bars = false}) {
    final svc = context.read<TripPlansService?>();
    final urgent = svc != null && (svc.liveToJoin.isNotEmpty || svc.invitations.isNotEmpty);
    // Planned trips carry Ride started and invitations: they show even when the rider hid the card.
    if (c == HomeCard.nextTrip) {
      if (!_layout.shows(c) && !urgent) return null;
      if (mode == HomeMode.newRider) return null;
      // The planned-trips section (shared with the v3.62 Home) overflows past text x1.6 on a 360 dp phone (its header
      // button and trip rows): it keeps the rider's text size up to x1.6 here.
      return KeyedSubtree(
        key: const Key('home_card_nextTrip'),
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: const HomeTripsSection()),
      );
    }
    if (!_layout.shows(c)) return null;
    switch (c) {
      case HomeCard.nextTrip:
      case HomeCard.crews:
        return null; // crews = the stories row
      case HomeCard.roadCred:
        return htCred(context) == null ? null : V3LevelCard(bars: bars);
      case HomeCard.ridesNear:
        final ranked = _destinations == null ? const <RankedDestination>[] : ExploreRanking.rank(_destinations!, lat: _fix?.$1, lng: _fix?.$2);
        if (ranked.isEmpty) return null;
        final api = context.read<ApiClient?>();
        final explore = api == null ? null : ExploreService(api);
        return V3RidesNear(
          ranked: ranked,
          photo: (d) => explore?.photoUrl(d),
          headers: api?.authHeaders,
          onOpen: (r) => RideDetailScreen.open(context, r, from: _fix),
          onPlan: (r) => Navigator.of(context).push(MaterialPageRoute<void>(
            settings: const RouteSettings(name: 'map/planner'),
            builder: (_) => TripPlannerScreen(sharedText: '${r.destination.lat.toStringAsFixed(5)}, ${r.destination.lng.toStringAsFixed(5)}'),
          )),
          onAll: () => RiderHomeScreen.selectTab(context, HomeTab.explore),
        );
      case HomeCard.stats:
        final a = HomeAnalytics.of(history);
        final friends = context.watch<FriendsService?>();
        final server = friends != null && friends.statsLoaded ? friends.stats : null;
        final cred = htCred(context);
        final (serverKm, serverRides) = ProfileStats.serverTotals(
          statsKm: server?.totalKm,
          statsRides: server?.trips,
          credKm: cred?.counters.km.toDouble(),
          credRides: cred?.counters.rides,
        );
        final miles = HomeMiles.pick(localKm: a.totalDistanceKm, localRides: a.rides, serverKm: serverKm, serverRides: serverRides);
        return V3MilesCard(miles: miles, streakWeeks: cred?.streakWeeks ?? 0);
      case HomeCard.bike:
        return const V3BikeCard();
    }
  }
}
