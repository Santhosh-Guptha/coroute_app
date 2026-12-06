import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/clubs_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/explore_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/garage_service.dart';
import '../../data/services/notification_inbox_store.dart';
import '../../data/services/ride_invites_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/explore/destinations.dart';
import '../../domain/home/home_feed.dart';
import '../../domain/home/home_miles.dart';
import '../../domain/profile/profile_grid_v362.dart' show ProfileStats;
import '../../domain/home/home_layout_v362.dart';
import '../../domain/trips/trip_plan.dart';
import '../account/edit_profile_screen.dart';
import '../account/email_verify_banner.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../explore/ride_detail_screen.dart';
import '../finding/find_anything_screen.dart';
import '../garage/garage_screen.dart';
import '../home/device_safety_facts.dart';
import '../home/home_next_steps_card.dart';
import '../home/ride_start_view.dart';
import '../home_v3/home_v3_screen.dart' show HomeV3Screen, homeV3On;
import '../rider/rider_home_screen.dart';
import '../safety/closed_during_ride_card.dart';
import '../notifications/notification_center_screen.dart';
import '../social/club_widgets.dart';
import '../social/community_widgets.dart';
import '../social/crew_detail_screen.dart';
import '../social/ride_invite_screen.dart';
import '../social/user_avatar.dart';
import '../trip/trip_feedback_sheet.dart';
import '../trips/home_trips_section.dart';
import '../trips/my_trips_screen.dart';
import '../trips/trip_page_screen.dart';
import '../trips/trip_start_sheet.dart';
import '../trips/trip_widgets.dart';
import '../widgets/admin_warning_card.dart';
import '../widgets/feature_switch.dart';
import 'ht_widgets_v362.dart';

/// The Ride tab's Home: the v3.62 Home with `redesignV362` on, else the v3.59 [HomeScreen] (unchanged).
/// Only called while no live ride is on (with a ride the shell shows the cockpit, which this never changes).
/// v3.62 Home v3 (owner, 5 Dec 2026): with `homeStoriesV3` on too, the Bold / Calm Home ([HomeV3Screen]).
Widget homeTabFor(BuildContext context, {bool showRideSaved = false, VoidCallback? onViewSummary, VoidCallback? onDismissRideSaved, required Widget Function() legacy}) =>
    !htV362On(context)
        ? legacy()
        : homeV3On(context)
            ? HomeV3Screen(showRideSaved: showRideSaved, onViewSummary: onViewSummary, onDismissRideSaved: onDismissRideSaved)
            : HomeV362Screen(showRideSaved: showRideSaved, onViewSummary: onViewSummary, onDismissRideSaved: onDismissRideSaved);

/// The rider's Home card order and hidden cards, on this phone only (Home_CardMenus "Customise Home").
class HomeLayoutStore {
  HomeLayoutStore._();
  static Future<HomeLayout> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(HomeLayout.prefsKey);
      return raw == null ? HomeLayout.defaults : HomeLayout.fromJson(jsonDecode(raw));
    } catch (_) {
      return HomeLayout.defaults;
    }
  }

  static Future<void> save(HomeLayout l) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(HomeLayout.prefsKey, jsonEncode(l.toJson()));
    } catch (_) {}
  }
}

/// v3.62 Home (boards Home_Default, Home_Dark, Home_NewRider, Home_RideToday, Home_RideActive, Home_LargeText).
/// Emergency sits in the greeting row on every state (under the name, full width, at very large text). The fixed
/// slots of the v3.59 Home stay (the ride alert, e-mail and closed-during-ride banners, admin warning, the safety
/// line, Next steps, planned trips, the post-ride review check); the rest follows the rider's layout.
class HomeV362Screen extends StatefulWidget {
  const HomeV362Screen({super.key, this.showRideSaved = false, this.onViewSummary, this.onDismissRideSaved, this.modeOverride, this.now});
  final bool showRideSaved;
  final VoidCallback? onViewSummary;
  final VoidCallback? onDismissRideSaved;

  /// Tests: force a state (the shell never shows Home during a live ride).
  final HomeMode? modeOverride;
  final DateTime? now;

  @override
  State<HomeV362Screen> createState() => _HomeV362ScreenState();
}

class _HomeV362ScreenState extends State<HomeV362Screen> {
  HomeLayout _layout = HomeLayout.defaults;
  List<Destination>? _destinations = SwrCache.shared.peek<List<Destination>>(ExploreService.cacheKey);
  ClubsSnapshot? _clubs = ClubsService.cached();
  DeviceSafetyFacts _facts = DeviceSafetyFacts.last ?? const DeviceSafetyFacts();
  (double, double)? _fix;

  @override
  void initState() {
    super.initState();
    HomeLayoutStore.load().then((l) {
      if (mounted) setState(() => _layout = l);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final api = context.read<ApiClient?>();
    final f = context.read<SafetyService?>()?.lastFix;
    if (f != null) _fix = (f.lat, f.lng);
    final rc = htCredOn(context) ? context.read<RoadCredService>() : null;
    // v3.62 Home "Your miles": the server totals were not read since sign-in (offline then): try once more.
    final friends = context.read<FriendsService?>();
    if (friends != null && !friends.statsLoaded && !friends.loading) friends.refreshProfile().ignore();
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
      ],
    ]);
  }

  Future<void> _refresh() async {
    await Future.wait<void>([
      _load(),
      if (context.read<CrewsService?>() != null) context.read<CrewsService>().refresh(),
      if (context.read<RideInvitesService?>() != null) context.read<RideInvitesService>().refresh(autoCheck: false),
      if (context.read<TripPlansService?>() != null) context.read<TripPlansService>().refresh(),
      // v3.62 Home "Your miles": pull to refresh also reads the server totals again (only on a pull: /me/profile is
      // rate limited).
      if (context.read<FriendsService?>()?.statsLoaded ?? false) context.read<FriendsService>().refreshProfile(),
    ]);
  }

  Future<void> _setLayout(HomeLayout l) async {
    setState(() => _layout = l);
    await HomeLayoutStore.save(l);
  }

  Future<void> _customise() async {
    final l = await HomeCustomiseSheet.show(context, _layout);
    if (l != null && mounted) await _setLayout(l);
  }

  Future<void> _cardMenu(HomeCard c, List<(String, String, VoidCallback)> extra) async {
    final pick = await showAppSheet<String>(
      context,
      title: c.label,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (key, label, _) in extra) _MenuRow(key: Key('home_menu_$key'), label: label, onTap: () => Navigator.pop(ctx, key)),
        _MenuRow(key: const Key('home_menu_hide'), label: 'Hide this section', onTap: () => Navigator.pop(ctx, 'hide')),
        _MenuRow(key: const Key('home_menu_customise'), label: htT('v362.home.custom.title'), onTap: () => Navigator.pop(ctx, 'customise')),
      ]),
    );
    if (pick == null || !mounted) return;
    if (pick == 'hide') {
      await _setLayout(_layout.setShown(c, false));
      if (mounted) showAppToast(context, '${c.label} hidden', actionLabel: 'Undo', onAction: () => _setLayout(_layout.setShown(c, true)));
    } else if (pick == 'customise') {
      await _customise();
    } else {
      for (final (key, _, run) in extra) {
        if (key == pick) run();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final convoys = context.watch<ConvoyService?>();
    final settings = context.watch<SettingsService?>();
    final trips = context.watch<TripPlansService?>();
    final history = context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[];
    final now = widget.now ?? DateTime.now();
    final next = trips?.nextTrip;
    final mode = widget.modeOverride ??
        HomeModes.pick(
          rideActive: convoys?.activeGroupId != null,
          nextTripAt: next?.imIn == true ? next?.scheduledAt : null,
          rides: history.length,
          hasTrips: (trips?.all.isNotEmpty ?? false),
          now: now,
        );
    final big = MediaQuery.textScalerOf(context).scale(1) >= 1.6;
    final alert = RideStartView.alertFor(context,
        auth: auth, convoys: convoys, showRideSaved: widget.showRideSaved, onViewSummary: widget.onViewSummary, onDismissRideSaved: widget.onDismissRideSaved);
    final contact = (auth.emergencyContact ?? '').trim().length >= 7;
    final crashOn = settings?.crashDetection ?? true;

    final cards = <Widget>[];
    for (final c in _layout.order) {
      final w = _card(c, mode, history, next);
      if (w == null) continue;
      cards
        ..add(w)
        ..add(const SizedBox(height: Space.s16));
    }

    return Scaffold(
      key: const Key('home_v362'),
      backgroundColor: AppTheme.bg,
      // v3.62 QA (QA5): the post-ride review check sat at the end of the (lazy) list, so it was first built when the
      // rider scrolled down and "How was your ride?" popped up unasked mid-scroll. It is now built with Home, off the
      // list (renders nothing), and asks only right after a ride ended (PendingTripReviewCheck.window).
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 680,
          child: Stack(fit: StackFit.expand, children: [
            const PendingTripReviewCheck(),
            AppRefresh(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              physics: AppScrollBehavior.physics,
              children: [
                _Header(mode: mode, big: big, now: now),
                const SizedBox(height: Space.s12),
                if (context.featureOn('findAnything')) ...[
                  DsListRow(icon: Icons.search_rounded, label: 'Find settings, safety, trips...', onTap: () => FindAnythingScreen.open(context), divider: false),
                  const SizedBox(height: Space.s8),
                ],
                if (alert != null) ...[alert, const SizedBox(height: Space.s12)],
                const EmailVerifyBanner(),
                const ClosedDuringRideCard(),
                const AdminWarningCard(),
                switch (mode) {
                  HomeMode.rideActive => _RideActiveCard(name: next?.status == TripStatus.live ? next!.name : ''),
                  HomeMode.rideToday => _RideTodayCard(trip: next!, now: now),
                  HomeMode.newRider => _RoadReadyCard(contact: contact, nearbyOk: _facts.nearbyOk),
                  HomeMode.normal => _RideNowCard(crashOn: crashOn, contact: contact, onMenu: _customise),
                },
                const SizedBox(height: Space.s12),
                if (mode != HomeMode.rideActive) const HomeNextStepsCard(),
                if (mode == HomeMode.newRider) ...[const SizedBox(height: Space.s12), const _NewRiderTrips(), const SizedBox(height: Space.s12), const _LoneWolfCard()],
                const SizedBox(height: Space.s12),
                if (mode != HomeMode.rideActive) ...cards,
              ],
            ),
          ),
          ]),
        ),
      ),
    );
  }

  Widget? _card(HomeCard c, HomeMode mode, List<TripHistoryModel> history, TripSummary? next) {
    final svc = context.read<TripPlansService?>();
    final urgent = svc != null && (svc.liveToJoin.isNotEmpty || svc.invitations.isNotEmpty);
    // Planned trips carry Ride started and invitations: they show even when the rider hid the card.
    if (c == HomeCard.nextTrip) {
      if (!_layout.shows(c) && !urgent) return null;
      if (mode == HomeMode.newRider) return null;
      return KeyedSubtree(key: const Key('home_card_nextTrip'), child: const HomeTripsSection());
    }
    if (!_layout.shows(c)) return null;
    switch (c) {
      case HomeCard.nextTrip:
        return null;
      case HomeCard.roadCred:
        return KeyedSubtree(key: const Key('home_card_roadCred'), child: const HtNextPatchCard());
      case HomeCard.ridesNear:
        final ranked = _destinations == null ? const <RankedDestination>[] : ExploreRanking.rank(_destinations!, lat: _fix?.$1, lng: _fix?.$2);
        if (ranked.isEmpty) return null;
        return HtCard(
          key: const Key('home_card_ridesNear'),
          title: htT('v362.home.near.title'),
          menu: () => _cardMenu(c, [('explore', 'Explore settings', () => RiderHomeScreen.selectTab(context, HomeTab.explore))]),
          trailing: TextButton(
            key: const Key('home_near_all'),
            onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.explore),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: const Text('See all'),
          ),
          child: Column(children: [
            for (final r in ranked.take(2))
              RcRowLite(
                key: Key('home_near_${r.destination.id}'),
                title: r.destination.name,
                sub: [if (r.roadKm != null) ExploreRanking.nearKmLabel(r.roadKm), r.destination.category.label].join(' · '),
                onTap: () => RideDetailScreen.open(context, r, from: _fix),
              ),
          ]),
        );
      case HomeCard.crews:
        return _CrewsCard(clubs: _clubs, onMenu: () => _cardMenu(c, [('community', 'Community settings', () => RiderHomeScreen.selectTab(context, HomeTab.people))]));
      case HomeCard.stats:
        // v3.62 Home "Your miles" fix: the rider's server totals (GET /me/profile `stats`, as on Profile), the rides
        // saved on this phone while they load or offline. It counted only this phone's rides (3 km / 1 ride for a
        // rider with level 4 on Road cred). Distance and rides only: no speed, no ranking.
        final a = HomeAnalytics.of(history);
        final friends = context.watch<FriendsService?>();
        final server = friends != null && friends.statsLoaded ? friends.stats : null;
        // v3.62 QA (QA5 #5): the same totals as the profile header: the larger of the profile totals and the Road
        // cred counters (Home said 1 ride / 3 km, the header 60 rides / 6,313 km). The gateway now merges them too.
        final cred = htCred(context);
        final (serverKm, serverRides) = ProfileStats.serverTotals(
          statsKm: server?.totalKm,
          statsRides: server?.trips,
          credKm: cred?.counters.km.toDouble(),
          credRides: cred?.counters.rides,
        );
        final miles = HomeMiles.pick(localKm: a.totalDistanceKm, localRides: a.rides, serverKm: serverKm, serverRides: serverRides);
        if (!miles.hasAny) return null;
        return HtCard(
          key: const Key('home_card_stats'),
          title: htT('v362.home.stats.title'),
          menu: () => _cardMenu(c, [('trips', 'Ride history', () => RiderHomeScreen.selectTab(context, HomeTab.trips))]),
          child: Row(children: [
            Expanded(child: HtStat(key: const Key('home_stats_km'), value: HomeMiles.kmLabel(miles.km), label: 'km ridden')),
            Expanded(child: HtStat(key: const Key('home_stats_rides'), value: '${miles.rides}', label: miles.rides == 1 ? 'ride' : 'rides')),
          ]),
        );
      case HomeCard.bike:
        return HtCard(
          key: const Key('home_card_bike'),
          title: 'Bike status',
          menu: () => _cardMenu(c, const []),
          child: const BikeStatusCard(),
        );
    }
  }
}

/// A plain tappable row (title, sub-line, chevron), 56 dp, one TalkBack node.
class RcRowLite extends StatelessWidget {
  const RcRowLite({super.key, required this.title, this.sub, this.onTap, this.trailing});
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final s = sub;
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.mdAll,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  if (s != null && s.isNotEmpty) Text(s, style: AppText.label),
                ]),
              ),
              ?trailing,
              if (onTap != null && trailing == null) Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(label, style: AppText.body))),
        ),
      );
}

// ---------------------------------------------------------------------------------------------- header

class _Header extends StatelessWidget {
  const _Header({required this.mode, required this.big, required this.now});
  final HomeMode mode;
  final bool big;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final full = (auth.currentUserName ?? '').trim();
    final first = full.isEmpty ? 'Rider' : full.split(RegExp(r'\s+')).first;
    final social = context.watch<FriendsService?>();
    final photosOn = context.featureOn(FriendsService.photosFlag);
    final greet = switch (mode) {
      HomeMode.rideActive => htT('v362.home.greet.active'),
      HomeMode.rideToday => htT('v362.home.greet.today'),
      HomeMode.newRider => htT('v362.home.greet.new'),
      HomeMode.normal => htT('v362.home.greet', {'part': RideStartView.greetingFor(now.hour)}),
    };
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      // v3.62 QA: up to two lines ("Good evening, road w…" was cut at text x1.0 beside the header buttons).
      Text(greet, key: const Key('home_greeting'), style: AppText.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      Semantics(header: true, child: Text(first, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 26, fontWeight: FontWeight.w800, color: AppTheme.accentText))),
    ]);
    // v3.62: no Road points on the live-ride Home. v3.62 QA fix: the chip sits under the whole header row, not in the
    // name column beside Alerts, Emergency and the avatar, where it had about 140 dp and lost its points.
    final chip = mode == HomeMode.rideActive ? null : const Align(alignment: Alignment.centerLeft, child: HtLevelChip());
    // v3.62 alerts vs notifications (owner, 4 Dec): the bell opens the Notifications centre (invites, chats, clubs,
    // trips). Ride alerts that need attention still count on it and sit pinned at the top of the centre, so the
    // bell never hides one; in the ride they are on the cockpit. Key kept for the widget tests.
    final alertsBtn = ListenableBuilder(
      listenable: NotificationInboxStore.shared,
      builder: (context, _) {
        final c = notificationBellCounts(context);
        final n = c.unread + c.rideAlerts;
        return Badge(
          isLabelVisible: n > 0,
          backgroundColor: c.rideAlerts > 0 ? AppTheme.sos : null,
          label: Text(n > 9 ? '9+' : '$n'),
          child: DsRoundButton(
            key: const Key('home_alerts'),
            icon: Icons.notifications_none_rounded,
            label: notificationBellLabel(c.unread, c.rideAlerts),
            size: 48,
            onTap: () => NotificationCenterScreen.open(context),
          ),
        );
      },
    );
    // Profile and Settings are reached from here only, as on the v3.59 Home.
    final avatar = Semantics(
      button: true,
      label: 'Profile and settings',
      excludeSemantics: true,
      onTap: () => RiderHomeScreen.selectTab(context, HomeTab.profile),
      child: Pressable(
        key: const Key('home_avatar'),
        onTap: () => RiderHomeScreen.selectTab(context, HomeTab.profile),
        child: UserAvatar(label: full.isEmpty ? 'Rider' : full, avatarUrl: photosOn ? social?.profile?.avatarUrl : null, size: 48, filled: true),
      ),
    );
    if (big) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: name), alertsBtn, const SizedBox(width: 8), avatar]),
        ?chip,
        const SizedBox(height: 8),
        const HtEmergencyButton(wide: true),
      ]);
    }
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: name),
      const SizedBox(width: 6),
      alertsBtn,
      const SizedBox(width: 6),
      const HtEmergencyButton(),
      const SizedBox(width: 6),
      avatar,
    ]);
    if (chip == null) return row;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [row, chip]);
  }
}

// ---------------------------------------------------------------------------------------------- ride now

class _RideNowCard extends StatelessWidget {
  const _RideNowCard({required this.crashOn, required this.contact, required this.onMenu});
  final bool crashOn;
  final bool contact;
  final VoidCallback onMenu;
  @override
  Widget build(BuildContext context) {
    final safety = context.watch<SafetyService?>();
    final parts = [
      crashOn ? 'Crash detection on' : 'Crash detection off',
      contact ? 'Contact set' : 'No emergency contact',
      if (safety != null) 'SOS works without data',
    ];
    final ready = crashOn && contact;
    return Semantics(
      container: true,
      label: 'Ride now and next steps',
      child: DsCard(
        key: const Key('home_ride_now'),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text(htT('v362.home.rideNow.title'), style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800)))),
            IconButton(
              key: const Key('home_ride_now_menu'),
              tooltip: 'Ride now card options',
              onPressed: onMenu,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(Icons.more_vert_rounded, color: AppTheme.text2),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(ready ? Icons.verified_user_outlined : Icons.error_outline_rounded, size: 18, color: ready ? AppTheme.success : AppTheme.warnText),
              const SizedBox(width: 6),
              Expanded(child: Text(parts.join(' · '), key: const Key('home_safety_line'), style: AppText.label.copyWith(color: ready ? AppTheme.text2 : AppTheme.warnText))),
            ]),
          ),
          const SizedBox(height: 12),
          Padding(padding: const EdgeInsets.only(right: 8), child: const _RideButtons()),
        ]),
      ),
    );
  }
}

class _RideButtons extends StatelessWidget {
  const _RideButtons();
  @override
  Widget build(BuildContext context) {
    final kick = DsButton(key: const Key('home_kick_start'), label: htT('v362.home.kick'), icon: Icons.two_wheeler_rounded, height: 48, onPressed: () => RideStartView.startRide(context));
    final join = OutlinedButton(key: const Key('home_join_code'), onPressed: () => showJoinRideSheet(context), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(htT('v362.home.join'), textAlign: TextAlign.center));
    final plan = OutlinedButton(key: const Key('home_plan_trip'), onPressed: () => RideStartView.startRide(context), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(htT('v362.home.plan'), textAlign: TextAlign.center));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      kick,
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(1) >= 1.6) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [join, const SizedBox(height: 8), plan]);
        }
        return Row(children: [Expanded(child: join), const SizedBox(width: 8), Expanded(child: plan)]);
      }),
    ]);
  }
}

// ---------------------------------------------------------------------------------------------- ride today

class _RideTodayCard extends StatelessWidget {
  const _RideTodayCard({required this.trip, required this.now});
  final TripSummary trip;
  final DateTime now;

  Future<void> _late(BuildContext context, int eta) async {
    final r = await context.read<TripPlansService>().late(trip.tripId, eta);
    if (context.mounted) await handleTripResult(context, r, okMessage: 'The group knows you are about $eta min away.');
  }

  Future<void> _cant(BuildContext context) async {
    final r = await context.read<TripPlansService>().rsvp(trip.tripId, TripRsvp.declined);
    if (context.mounted) await handleTripResult(context, r, okMessage: '${trip.hostFirstName.isEmpty ? 'The host' : trip.hostFirstName} was told.');
  }

  @override
  Widget build(BuildContext context) {
    final at = trip.scheduledAt;
    final meet = trip.meetingPointName.isNotEmpty ? trip.meetingPointName : trip.startName;
    final c = trip.counts;
    return Semantics(
      container: true,
      label: 'Ride today: ${trip.name}',
      child: DsCard(
        key: const Key('home_ride_today'),
        onTap: () => TripPageScreen.open(context, trip.tripId),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(htT('v362.home.today.tminus'), style: AppText.overline.copyWith(color: AppTheme.accentText)),
          if (at != null) Text(HomeModes.tMinus(at, now), key: const Key('home_tminus'), style: AppText.headline.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(trip.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          if (at != null || meet.isNotEmpty)
            Text([if (at != null) 'Meet ${tripTimeLabel(at)}', if (meet.isNotEmpty) meet].join(' · '), style: AppText.label),
          const SizedBox(height: 6),
          Text('Pack check: ${c.going} in, ${c.maybe} maybe', style: AppText.caption),
          const SizedBox(height: 12),
          if (trip.isHostish)
            DsButton(key: const Key('home_today_start'), label: 'Start ride', icon: Icons.play_arrow_rounded, height: 48, onPressed: () => TripStartSheet.show(context, trip))
          else ...[
            Text("I'm late", style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            Text(htT('v362.home.today.lateSub'), style: AppText.caption),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              ActionChip(key: const Key('home_late_10'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('10 min late'), onPressed: () => _late(context, 10)),
              ActionChip(key: const Key('home_late_30'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('30 min late'), onPressed: () => _late(context, 30)),
              ActionChip(key: const Key('home_cant_make_it'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text("Can't make it"), onPressed: () => _cant(context)),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// "Sat 7 Dec · 5:30 am" (local time).
String tripTimeLabel(int atMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(atMs);
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]} · $h:$m ${d.hour < 12 ? 'am' : 'pm'}';
}

// ---------------------------------------------------------------------------------------------- ride active

/// Home_RideActive: only "Back to ride" and Emergency (in the header). No points, no other riders' speeds, and no
/// SOS hold here: the cockpit keeps those. (The shell shows the cockpit during a ride, so this state is only reached
/// in tests today.)
class _RideActiveCard extends StatelessWidget {
  const _RideActiveCard({required this.name});
  final String name;
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Ride in progress',
        child: DsCard(
          key: const Key('home_ride_active'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(name.isEmpty ? 'Ride live' : 'Ride live · $name', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            DsButton(
              key: const Key('home_back_to_ride'),
              label: 'Back to ride',
              icon: Icons.map_rounded,
              height: 48,
              onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.ride),
            ),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------------------------------- new rider

class _RoadReadyCard extends StatelessWidget {
  const _RoadReadyCard({required this.contact, required this.nearbyOk});
  final bool contact;
  final bool nearbyOk;
  @override
  Widget build(BuildContext context) {
    final bike = GarageService.shared.bikesNotifier.value.isNotEmpty;
    final steps = <(String, String, String, bool, VoidCallback)>[
      ('perm', 'Allow safety permissions', 'Location, nearby devices, battery.', nearbyOk, () => PreRidePhoneCheckScreen.open(context)),
      ('contact', 'Add emergency & guardian contact', 'Used for SOS alerts and offline live check-ins.', contact,
          () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EditProfileScreen()))),
      ('bike', 'Add your bike in Garage', 'Enables tank range and service reminders.', bike, () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GarageScreen()))),
    ];
    final done = steps.where((s) => s.$4).length;
    return Semantics(
      container: true,
      label: 'Get road-ready',
      child: DsCard(
        key: const Key('home_road_ready'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(htT('v362.home.new.title'), style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
          Text('${htT('v362.home.new.sub')} · $done of ${steps.length} done', style: AppText.label),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: done / steps.length, minHeight: 6, borderRadius: BorderRadius.circular(3)),
          const SizedBox(height: 8),
          for (var i = 0; i < steps.length; i++)
            RcRowLite(
              key: Key('home_ready_${steps[i].$1}'),
              title: '${i + 1}. ${steps[i].$2}',
              sub: steps[i].$4 ? '${steps[i].$3} Done.' : steps[i].$3,
              onTap: steps[i].$4 ? null : steps[i].$5,
              trailing: steps[i].$4 ? Icon(Icons.check_circle_rounded, color: AppTheme.success) : null,
            ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('home_ready_skip'),
            onPressed: () => RideStartView.startRide(context),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: const Text('Skip for now, kick-start a ride'),
          ),
        ]),
      ),
    );
  }
}

class _NewRiderTrips extends StatelessWidget {
  const _NewRiderTrips();
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Your trips',
        child: DsCard(
          key: const Key('home_new_trips'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(htT('v362.home.new.noRides'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(htT('v362.home.new.noRidesSub'), style: AppText.label),
            const SizedBox(height: 12),
            const _RideButtons(),
          ]),
        ),
      );
}

class _LoneWolfCard extends StatelessWidget {
  const _LoneWolfCard();
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Riding crews',
        child: DsCard(
          key: const Key('home_lone_wolf'),
          onTap: () => FindCommunitiesScreen.open(context),
          semanticsLabel: '${htT('v362.home.new.lone')}. ${htT('v362.home.new.loneSub')}',
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(htT('v362.home.new.lone'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text(htT('v362.home.new.loneSub'), style: AppText.label),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------------------------------- crews

class _CrewsCard extends StatelessWidget {
  const _CrewsCard({required this.clubs, required this.onMenu});
  final ClubsSnapshot? clubs;
  final VoidCallback onMenu;
  @override
  Widget build(BuildContext context) {
    final invites = context.watch<RideInvitesService?>()?.pending ?? const [];
    final crews = context.watch<CrewsService?>()?.crews ?? const <CrewSummary>[];
    final now = DateTime.now();
    final items = UpcomingFeed.merge([
      for (final i in invites)
        UpcomingItem(kind: UpcomingKind.rideInvite, id: i.inviteId, title: i.rideName.isNotEmpty ? i.rideName : 'Ride with ${i.crewName}', subtitle: '${i.crewName} · @${i.hostUsername} invited you', atMs: i.expiresAt),
      for (final c in clubs?.clubs ?? const <ClubSummary>[])
        for (final r in c.upcoming) UpcomingItem(kind: UpcomingKind.clubRide, id: c.operatorId, title: r.title, subtitle: [c.name, if (r.meetName.isNotEmpty) r.meetName].join(' · '), atMs: r.startsAt),
      for (final c in crews)
        if (c.openPolls > 0) UpcomingItem(kind: UpcomingKind.crewPoll, id: c.crewId, title: '${c.name}: ${c.openPolls == 1 ? 'a poll is open' : '${c.openPolls} polls are open'}', subtitle: c.pendingVotes > 0 ? 'Your vote is waiting' : 'Plan the next ride together', atMs: c.nextPollClosesAt),
    ], nowMs: now.millisecondsSinceEpoch);
    if (items.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: 'Community highlights',
      child: HtCard(
        key: const Key('home_card_crews'),
        title: htT('v362.home.crews.title'),
        menu: onMenu,
        child: Column(children: [
          for (final it in items.take(3))
            RcRowLite(
              title: it.title,
              sub: '${it.subtitle} · ${UpcomingFeed.whenLabel(it.atMs, now: now)}',
              onTap: () {
                switch (it.kind) {
                  case UpcomingKind.rideInvite:
                    RideInviteScreen.open(context, it.id);
                  case UpcomingKind.clubRide:
                    final club = clubs?.clubs.where((c) => c.operatorId == it.id).firstOrNull;
                    if (club != null) ClubSheet.show(context, club);
                  case UpcomingKind.crewPoll:
                    CrewDetailScreen.open(context, it.id);
                }
              },
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------- customise

/// Home_CardMenus "Customise Home": Emergency and Ride now are fixed; the other cards move up or down (arrow buttons,
/// so TalkBack can reorder too) and show or hide. Saved on this phone only.
class HomeCustomiseSheet extends StatefulWidget {
  const HomeCustomiseSheet({super.key, required this.initial});
  final HomeLayout initial;

  static Future<HomeLayout?> show(BuildContext context, HomeLayout initial) => showAppSheet<HomeLayout>(
        context,
        isScrollControlled: true,
        builder: (_) => HomeCustomiseSheet(initial: initial),
      );

  @override
  State<HomeCustomiseSheet> createState() => _HomeCustomiseSheetState();
}

class _HomeCustomiseSheetState extends State<HomeCustomiseSheet> {
  late HomeLayout _l = widget.initial;

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.85;
    Widget fixed(String title, String note) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Icon(Icons.lock_outline_rounded, size: 18, color: AppTheme.text2),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
            Text(note, style: AppText.caption),
          ]),
        );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppSheetHeader(title: htT('v362.home.custom.title'), subtitle: htT('v362.home.custom.sub')),
        Flexible(
          child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
            fixed('Emergency button', 'Always on top'),
            fixed('Ride now and next steps', 'Always first'),
            const Divider(),
            for (var i = 0; i < _l.order.length; i++) _row(_l.order[i], i),
          ]),
        ),
        const SizedBox(height: 8),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
        FitRow(gap: 8, runGap: 8, children: [
          OutlinedButton(
            key: const Key('home_custom_reset'),
            onPressed: () => setState(() => _l = HomeLayout.defaults),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            child: const Text('Reset to default'),
          ),
          DsButton(key: const Key('home_custom_done'), label: 'Done', height: 48, onPressed: () => Navigator.pop(context, _l)),
        ]),
      ]),
    );
  }

  Widget _row(HomeCard c, int i) => Container(
        key: Key('home_custom_${c.name}'),
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(children: [
          IconButton(
            key: Key('home_custom_up_${c.name}'),
            tooltip: 'Move ${c.label} up',
            onPressed: i == 0 ? null : () => setState(() => _l = _l.move(c, -1)),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
          IconButton(
            key: Key('home_custom_down_${c.name}'),
            tooltip: 'Move ${c.label} down',
            onPressed: i == _l.order.length - 1 ? null : () => setState(() => _l = _l.move(c, 1)),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.arrow_downward_rounded),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(c.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              if (c.sub.isNotEmpty) Text(c.sub, style: AppText.caption),
            ]),
          ),
          Semantics(
            label: 'Show ${c.label}',
            child: Switch(
              key: Key('home_custom_show_${c.name}'),
              value: _l.shows(c),
              onChanged: (v) => setState(() => _l = _l.setShown(c, v)),
            ),
          ),
        ]),
      );
}

/// Opens My trips (the Ride key sheet's row) — kept here so the sheet has one import for Home flows.
Future<void> openMyTrips(BuildContext context) => MyTripsScreen.open(context);
