import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/explore_service.dart';
import '../../data/services/home_v3_prefs.dart';
import '../../data/services/safety_service.dart';
import '../../domain/explore/destinations.dart';
import '../../domain/explore/explore_config.dart';
import '../../domain/explore/explore_feed_v362.dart';
import '../../domain/home/home_v3_stories.dart';
import '../engagement/rate_and_feedback.dart';
import '../explore/explore_screen.dart' show DestinationImage, DestinationPostcard, ExploreMapScreen, RouteTicket, categoryIconOf;
import '../club_rides/club_ride_sections.dart';
import '../feed/feed_entry.dart' show FeedExploreTripsRow; // v3.62 Upcoming trips
import '../explore/ride_detail_screen.dart';
import '../finding/find_anything_screen.dart';
import '../home/ride_start_view.dart';
import '../home_trips_v362/explore_v362_screen.dart' show ExploreCustomiseSheet, ExploreFeedStore, ExploreFilterSheet, exploreAskLocation, exploreCurrentFix;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_v3/home_v3_parts.dart' show V3Band, V3Hero, V3LaneMarks, V3RoundButton;
import '../onboarding/permissions_screen.dart';
import '../widgets/feature_switch.dart';

// v3.62 Explore Bold / Calm (owner-approved 5 Dec 2026; canvases Explore_Bold, Explore_Bold_Dark, Explore_Calm,
// Explore_Calm_Dark). Shown with `redesignV362` and `homeStoriesV3` on, in the rider's app-wide layout
// (AppLayoutStore). The same data and rules as the v3.62 Explore ([ExploreV362Screen]): GET /api/public/explore
// (config, places, rider-route counts), ExploreRanking on the phone (distances never sent), the rider's moods, range
// and section order (Make it yours), Filters, Add, Find anything, the map, Use my location, the empty and offline
// states. Not drawn (no gateway fields, as the canvas notes say): open rides to join, route challenges, Road points
// per place, riders and clubs in search. No Emergency pill on Explore: Emergency is the Ride key's first row.

class ExploreV3Screen extends StatefulWidget {
  const ExploreV3Screen({super.key});

  @override
  State<ExploreV3Screen> createState() => _ExploreV3ScreenState();
}

class _ExploreV3ScreenState extends State<ExploreV3Screen> {
  final _search = TextEditingController();
  ExploreData? _data = SwrCache.shared.peek<ExploreData>(ExploreService.dataKey);
  String _cat = 'all';
  bool _loading = true;
  bool _failed = false;
  (double, double)? _fix;
  ExploreFeedPrefs _prefs = ExploreFeedPrefs.defaults;
  ExploreFilter _filter = ExploreFilter.none;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    AppLayoutStore.shared.useRider(context.read<AuthService?>()?.currentUserId).ignore();
    ExploreFeedStore.load().then((p) {
      if (!mounted) return;
      setState(() {
        _prefs = p;
        _filter = _filter.copyWith(rangeKm: p.rangeKm, anyRange: p.rangeKm == null);
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------------------------------------ data (as v3.62)

  Future<void> _load() async {
    final f = context.read<SafetyService?>()?.lastFix;
    if (f != null) _fix = (f.lat, f.lng);
    final api = context.read<ApiClient?>();
    final cached = await ExploreService.cachedData();
    if (!mounted) return;
    setState(() {
      _data ??= cached;
      _loading = true;
      _failed = false;
    });
    if (_fix == null) {
      try {
        final p = await Geolocator.getLastKnownPosition();
        if (p != null) _fix = (p.latitude, p.longitude);
      } catch (_) {}
    }
    try {
      if (api == null) throw StateError('offline');
      final d = await ExploreService(api).loadData();
      if (mounted) setState(() => _data = d);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    String? problem;
    try {
      if (!await exploreAskLocation()) {
        problem = 'Location is off for CoRoute. Allow it to sort places by distance from you.';
      } else {
        final fix = await exploreCurrentFix();
        if (fix == null) {
          problem = 'Could not find where you are. Turn on location (GPS) and try again.';
        } else if (mounted) {
          setState(() => _fix = fix);
        }
      }
    } catch (_) {
      problem = 'Could not find where you are. Turn on location (GPS) and try again.';
    } finally {
      if (mounted) setState(() => _locating = false);
    }
    if (problem == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      key: const Key('exp_location_problem'),
      persist: false,
      duration: const Duration(seconds: 6),
      content: Text(problem),
      action: SnackBarAction(
        key: const Key('exp_location_permissions'),
        label: 'Permissions',
        onPressed: () {
          if (mounted) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PermissionsScreen()));
        },
      ),
    ));
  }

  Future<void> _add() async {
    final choice = await showAppSheet<String>(
      context,
      title: 'Add',
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        DsListRow(key: const Key('exp_add_plan'), icon: Icons.route_outlined, label: 'Plan your own ride', onTap: () => Navigator.pop(ctx, 'plan')),
        DsListRow(key: const Key('exp_add_suggest'), icon: Icons.add_location_alt_outlined, label: 'Suggest a destination', divider: false, onTap: () => Navigator.pop(ctx, 'suggest')),
      ]),
    );
    if (!mounted || choice == null) return;
    if (choice == 'plan') await RideStartView.startRide(context);
    if (choice == 'suggest' && mounted) await _suggest();
  }

  Future<void> _suggest() => RateAndFeedback.openFeedback(context, category: FeedbackCategory.other);

  void _open(RankedDestination r) => RideDetailScreen.open(context, r, from: _fix, routeCount: _data?.routeCounts[r.destination.id] ?? 0);

  void _openMap(List<RankedDestination> all) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ExploreMapScreen(places: all, from: _fix, onOpen: _open),
        settings: const RouteSettings(name: 'explore/map'),
      ));

  Future<void> _filters(List<ExploreCategory> kinds, List<RankedDestination> base) async {
    final f = await ExploreFilterSheet.show(context, _filter, kinds, (f) => f.apply(base, _data?.routeCounts ?? const {}).length);
    if (f != null && mounted) setState(() => _filter = f);
  }

  Future<void> _customise(List<ExploreCategory> moods, ExploreConfig cfg) async {
    final p = await ExploreCustomiseSheet.show(context, _prefs, moods, cfg);
    if (p == null || !mounted) return;
    setState(() {
      _prefs = p;
      _filter = _filter.copyWith(rangeKm: p.rangeKm, anyRange: p.rangeKm == null);
    });
    await ExploreFeedStore.save(p);
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(htT('v362.exp.custom.saved'))));
  }

  void _clearAll() => setState(() {
        _cat = 'all';
        _search.clear();
        _filter = ExploreFilter.none;
      });

  // ------------------------------------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppLayoutStore.shared,
        builder: (context, _) => _build(context, AppLayoutStore.shared.layout == AppLayout.bold),
      );

  Widget _build(BuildContext context, bool bold) {
    final data = _data;
    final cfg = data?.config ?? ExploreConfig.fallback;
    final all = data?.destinations;
    final counts = data?.routeCounts ?? const <String, int>{};
    final query = _search.text.trim();
    final everyPlace = all == null ? const <RankedDestination>[] : ExploreRanking.rank(all, lat: _fix?.$1, lng: _fix?.$2);
    final byCat = all == null ? const <RankedDestination>[] : ExploreRanking.rank(all, lat: _fix?.$1, lng: _fix?.$2, categoryId: _cat, query: query);
    final ranked = _filter.apply(byCat, counts);
    // The saved range alone is not a filter (as v3.62); only a range picked in Filters that differs from it is.
    final filtering = query.isNotEmpty ||
        _cat != 'all' ||
        _filter.kinds.isNotEmpty ||
        _filter.sort != ExploreSort.nearest ||
        (_filter.rangeKm != null && _filter.rangeKm != _prefs.rangeKm);
    final used = <ExploreCategory>[for (final c in cfg.categories) if ((all ?? const <Destination>[]).any((d) => d.fitsKey(c.id))) c];
    final chips = _prefs.chips(used);
    final api = context.read<ApiClient?>();
    final explore = api == null ? null : ExploreService(api);
    String? photo(Destination d) => explore?.photoUrl(d);
    final noFix = _fix == null;

    final featured = [
      for (final id in cfg.featured)
        for (final r in ranked)
          if (r.destination.id == id) r,
    ];
    final picks = (featured.isNotEmpty ? featured : ranked).take(4).toList();
    final ridden = [for (final r in ranked) if ((counts[r.destination.id] ?? 0) > 0) r]..sort((a, b) => (counts[b.destination.id] ?? 0).compareTo(counts[a.destination.id] ?? 0));
    final sections = [for (final s in _prefs.visible) if (cfg.has(s)) s];
    final showFeed = !filtering && all != null;
    // Bold: the Picked for you postcard sits on the hero edge when it is the rider's first section.
    final heroPick = bold && showFeed && picks.isNotEmpty && sections.isNotEmpty && sections.first == ExploreSectionId.featured;

    final body = <Widget>[];
    void section(String title, {String? sub, Key? key, VoidCallback? onMore, String? moreLabel}) => body.add(Padding(
          key: key,
          padding: EdgeInsets.fromLTRB(0, bold ? 22 : 18, 0, Space.s8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (bold)
                  Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800)))
                else
                  Padding(padding: const EdgeInsets.only(bottom: 2), child: V3Band(title)),
                if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
            if (onMore != null) TextButton(onPressed: onMore, style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(moreLabel ?? 'See all')),
          ]),
        ));
    Widget mapTile() => _MapTile(count: everyPlace.length, bold: bold, onTap: () => _openMap(everyPlace));

    if (all == null && _loading) {
      body.add(const Column(key: Key('exp_skeleton'), children: [SizedBox(height: 12), SkeletonCard(media: true, lines: 2), SizedBox(height: 12), SkeletonRows(count: 4, trailing: true)]));
    } else if (all == null && _failed) {
      body.add(ConstrainedBox(key: const Key('exp_failed'), constraints: const BoxConstraints(minHeight: 260), child: ErrorState(title: 'Could not load rides', message: 'Check your data or Wi-Fi.', onRetry: _load)));
    } else if (filtering) {
      if (everyPlace.isNotEmpty) body.add(Padding(padding: const EdgeInsets.only(top: Space.s12), child: mapTile()));
      if (ranked.isEmpty) {
        body.add(Padding(
          padding: const EdgeInsets.only(top: Space.s24),
          child: EmptyState(
            key: const Key('exp_empty'),
            icon: Icons.travel_explore_rounded,
            title: query.isNotEmpty ? 'No place matches "$query"' : 'No place fits these filters',
            message: 'Try another type, or suggest a place riders should know.',
            primaryLabel: 'Show all',
            onPrimary: _clearAll,
            secondaryLabel: 'Suggest',
            onSecondary: _suggest,
          ),
        ));
      } else {
        section(query.isNotEmpty ? 'Places' : (_cat == 'all' ? 'Places that fit' : cfg.labelOf(_cat)), sub: '${ranked.length} ${ranked.length == 1 ? 'place' : 'places'}', key: const Key('exp_results'));
        body.addAll([for (final r in ranked) Padding(padding: const EdgeInsets.only(bottom: Space.s12), child: RouteTicket(ranked: r, photoUrl: photo(r.destination), headers: api?.authHeaders, routeCount: counts[r.destination.id] ?? 0, onTap: () => _open(r)))]);
      }
    } else {
      if (all != null && _failed) body.add(Padding(padding: const EdgeInsets.only(top: Space.s8), child: Text(htT('v362.exp.offline'), key: const Key('exp_offline'), style: AppText.caption.copyWith(color: AppTheme.warnText))));
      var mapShown = !bold; // Calm: the map button sits under the chips (header).
      void mapOnce() {
        if (mapShown || everyPlace.isEmpty) return;
        mapShown = true;
        body.add(Padding(padding: const EdgeInsets.only(top: Space.s12), child: mapTile()));
      }

      for (final s in sections) {
        switch (s) {
          case ExploreSectionId.featured when picks.isNotEmpty:
            if (!heroPick) {
              section(cfg.titleOf(s), key: const Key('exp_sec_featured'));
              body.add(bold
                  ? DestinationPostcard(key: const Key('exp_hero'), ranked: picks.first, photoUrl: photo(picks.first.destination), headers: api?.authHeaders, routeCount: counts[picks.first.destination.id] ?? 0, wide: true, onTap: () => _open(picks.first))
                  : _CalmPostcard(ranked: picks.first, photoUrl: photo(picks.first.destination), headers: api?.authHeaders, routeCount: counts[picks.first.destination.id] ?? 0, onTap: () => _open(picks.first)));
            }
            if (bold) {
              if (picks.length > 1) {
                body.add(Padding(
                  padding: const EdgeInsets.only(top: Space.s12),
                  child: SingleChildScrollView(
                    key: const Key('exp_picks_row'),
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      for (final r in picks.skip(1))
                        Padding(padding: const EdgeInsets.only(right: 10), child: _PickCard(ranked: r, photoUrl: photo(r.destination), headers: api?.authHeaders, onTap: () => _open(r))),
                    ]),
                  ),
                ));
              }
              mapOnce();
            } else {
              body.addAll([for (final r in picks.skip(1)) Padding(padding: const EdgeInsets.only(top: Space.s12), child: _PlaceRow(ranked: r, routeCount: 0, onTap: () => _open(r)))]);
            }
          case ExploreSectionId.nearYou when ranked.isNotEmpty:
            mapOnce();
            section(cfg.titleOf(s), sub: noFix ? 'Turn on location to sort them by distance from you' : 'Nearest first, worked out on your phone', key: const Key('exp_sec_near'), onMore: () => _openMap(everyPlace), moreLabel: 'Map');
            if (noFix) {
              body.add(Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('exp_use_location'),
                  onPressed: _locating ? null : _useMyLocation,
                  icon: const Icon(Icons.my_location_rounded),
                  label: Text(_locating ? 'Finding you…' : 'Use my location'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                ),
              ));
              body.add(const SizedBox(height: Space.s8));
            }
            body.addAll([for (final r in ranked.take(bold ? 3 : 5)) Padding(padding: EdgeInsets.only(bottom: bold ? Space.s12 : Space.s8), child: _KmTicket(ranked: r, routeCount: counts[r.destination.id] ?? 0, bold: bold, onTap: () => _open(r)))]);
          case ExploreSectionId.riderRoutes when ridden.isNotEmpty && cfg.routesEnabled:
            mapOnce();
            final top = ridden.take(3).toList();
            if (bold) {
              body.add(const SizedBox(height: Space.s12));
              body.add(_RiddenBars(key: const Key('exp_sec_ridden'), title: cfg.titleOf(s), items: top, counts: counts, onOpen: _open));
            } else {
              section(cfg.titleOf(s), key: const Key('exp_sec_ridden'));
              body.addAll([for (final r in top) Padding(padding: const EdgeInsets.only(bottom: Space.s8), child: _PlaceRow(ranked: r, routeCount: counts[r.destination.id] ?? 0, routesOnly: true, onTap: () => _open(r)))]);
            }
          case ExploreSectionId.categories when used.isNotEmpty:
            mapOnce();
            section(cfg.titleOf(s), key: const Key('exp_sec_types'));
            if (bold) {
              body.add(_TypeTiles(types: used, onPick: (id) => setState(() => _cat = id)));
            } else {
              body.add(Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in used)
                  ActionChip(
                    key: Key('exp_type_${c.id}'),
                    avatar: Icon(categoryIconOf(c.id), size: 18),
                    label: Text(c.label),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: () => setState(() => _cat = c.id),
                  ),
              ]));
            }
          default:
            break;
        }
      }
      mapOnce();
      // v3.62 club-hosted rides: public club rides near the fix this screen already has (never asks for location;
      // no fix = the gateway's city-less answer). Hidden when there are none or the switches are off.
      body.add(PublicClubRidesStrip(
        key: const Key('exp_club_rides'),
        lat: _fix?.$1,
        lng: _fix?.$2,
        bold: bold,
        header: Padding(
          padding: EdgeInsets.fromLTRB(0, bold ? 22 : 18, 0, Space.s8),
          child: bold
              ? Semantics(header: true, child: Text('Club rides near you', style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800)))
              : const V3Band('Club rides near you'),
        ),
      ));
      // v3.62 Upcoming trips (community rides + operator trips, by date); hidden while `communityFeed` is off.
      body.add(FeedExploreTripsRow(key: const Key('exp_upcoming_trips'), bold: bold, top: Space.s12));
      if (ranked.isEmpty && all != null) {
        final hidden = everyPlace.isNotEmpty;
        body.add(Padding(
          padding: const EdgeInsets.only(top: Space.s24),
          child: hidden
              ? EmptyState(
                  key: const Key('exp_empty'),
                  icon: Icons.travel_explore_rounded,
                  title: 'No place within ${exploreRangeLabel(_filter.rangeKm)}',
                  message: 'Show every place, or change your range in ${htT('v362.exp.custom.title')}.',
                  primaryLabel: 'Show all',
                  onPrimary: _clearAll,
                  secondaryLabel: 'Suggest',
                  onSecondary: _suggest,
                )
              : EmptyState(key: const Key('exp_empty'), icon: Icons.travel_explore_rounded, title: 'No places yet', message: 'Try again later, or suggest a place riders should know.', primaryLabel: 'Suggest', onPrimary: _suggest),
        ));
      }
    }
    if (cfg.has(ExploreSectionId.suggest) && all != null) {
      body.add(Padding(
        padding: const EdgeInsets.only(top: Space.s24),
        child: DsCard(
          key: const Key('exp_suggest'),
          tinted: true,
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(cfg.titleOf(ExploreSectionId.suggest).isEmpty ? 'Know a great ride?' : cfg.titleOf(ExploreSectionId.suggest), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text('Tell us the place; we add the good ones for every rider.', style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
            const SizedBox(width: Space.s8),
            FilledButton(key: const Key('exp_suggest_go'), onPressed: _suggest, style: FilledButton.styleFrom(minimumSize: const Size(64, 48)), child: const Text('Suggest')),
          ]),
        ),
      ));
    }

    // ---------------------------------------------------------------------------------------------- the top
    final onHero = bold;
    final fg = onHero ? V3Hero.onHero : AppTheme.text;
    final top = <Widget>[
      Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 4, children: [
        const HtLevelChip(),
        onHero
            ? OutlinedButton.icon(
                key: const Key('exp_customise'),
                onPressed: () => _customise(used, cfg),
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: Text(htT('v362.exp.custom.title')),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: V3Hero.onHero,
                  backgroundColor: V3Hero.glass(),
                  side: BorderSide(color: V3Hero.glassBorder()),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              )
            : TextButton.icon(
                key: const Key('exp_customise'),
                onPressed: () => _customise(used, cfg),
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: Text(htT('v362.exp.custom.title')),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              ),
      ]),
      const SizedBox(height: 6),
      Semantics(
        header: true,
        child: Text(cfg.headline, key: const Key('exp_headline'), style: AppText.headline.copyWith(fontSize: bold ? 34 : 26, height: 1.1, fontWeight: FontWeight.w800, color: bold ? fg : AppTheme.accentText)),
      ),
      const SizedBox(height: 4),
      Text(cfg.subtitle, style: AppText.label.copyWith(color: onHero ? V3Hero.onHeroSoft() : AppTheme.text2)),
      const SizedBox(height: Space.s12),
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('exp_search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search places',
              filled: true,
              fillColor: AppTheme.card,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(key: const Key('exp_search_clear'), tooltip: 'Clear search', onPressed: () => setState(() => _search.clear()), icon: const Icon(Icons.close_rounded)),
            ),
          ),
        ),
        const SizedBox(width: Space.s8),
        Badge(
          isLabelVisible: _filter.count > 0,
          label: Text('${_filter.count}'),
          child: V3RoundButton(key: const Key('exp_filters'), icon: Icons.filter_list_rounded, label: 'Filters', onHero: onHero, onTap: () => _filters(used, byCat)),
        ),
        const SizedBox(width: Space.s8),
        V3RoundButton(key: const Key('exp_add'), icon: Icons.add_rounded, label: 'Add: plan your own ride or suggest a place', onHero: onHero, onTap: _add),
      ]),
      if (context.featureOn('findAnything'))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('exp_find_anything'),
            onPressed: () => FindAnythingScreen.open(context),
            icon: const Icon(Icons.manage_search_rounded, size: 18),
            label: const Text('Find settings, safety, trips, crews'),
            style: onHero ? dsLeadingTextButtonStyle().merge(TextButton.styleFrom(foregroundColor: V3Hero.onHero)) : dsLeadingTextButtonStyle(),
          ),
        ),
      if (chips.isNotEmpty) ...[
        const SizedBox(height: Space.s8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in [const ExploreCategory('all', 'All'), ...chips])
            onHero
                ? _HeroChip(key: Key('exp_mood_${c.id}'), icon: categoryIconOf(c.id), label: c.label, selected: _cat == c.id, onTap: () => setState(() => _cat = c.id))
                : ChoiceChip(
                    key: Key('exp_mood_${c.id}'),
                    avatar: Icon(categoryIconOf(c.id), size: 18),
                    label: Text(c.label),
                    showCheckmark: false,
                    selected: _cat == c.id,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) => setState(() => _cat = c.id),
                  ),
        ]),
      ],
      if (!bold && everyPlace.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.s12), child: mapTile()),
    ];

    if (!bold) {
      return Scaffold(
        key: const Key('explore_v3_calm'),
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: ContentWidth(
            maxWidth: 760,
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(key: const Key('explore_v3_list'), physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [...top, ...body]),
            ),
          ),
        ),
      );
    }

    // Bold: the hero gradient behind the top; the postcard (when first) overlaps its lower edge.
    const overlap = 120.0;
    final topPad = MediaQuery.paddingOf(context).top;
    final hero = Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        bottom: heroPick ? overlap : 0,
        child: Container(
          decoration: BoxDecoration(gradient: V3Hero.gradient(), borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28))),
          clipBehavior: Clip.antiAlias,
          child: const V3LaneMarks(),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(16, topPad + 8, 16, heroPick ? 0 : 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...top,
          if (heroPick) ...[
            const SizedBox(height: Space.s16),
            Semantics(header: true, child: Text(cfg.titleOf(ExploreSectionId.featured).toUpperCase(), key: const Key('exp_sec_featured'), style: AppText.overline.copyWith(color: V3Hero.onHero, letterSpacing: 1.2, fontWeight: FontWeight.w800))),
            const SizedBox(height: Space.s8),
            DestinationPostcard(key: const Key('exp_hero'), ranked: picks.first, photoUrl: photo(picks.first.destination), headers: api?.authHeaders, routeCount: counts[picks.first.destination.id] ?? 0, wide: true, onTap: () => _open(picks.first)),
          ],
        ]),
      ),
    ]);
    return Scaffold(
      key: const Key('explore_v3_bold'),
      backgroundColor: AppTheme.bg,
      body: ContentWidth(
        maxWidth: 760,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(key: const Key('explore_v3_list'), physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.zero, children: [
            hero,
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------- parts

/// A mood chip on the Bold hero: white when selected, glass otherwise. TalkBack: "Breakfast rides, not selected".
class _HeroChip extends StatelessWidget {
  const _HeroChip({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.7)! : V3Hero.onHero;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, ${selected ? 'selected' : 'not selected'}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? Colors.white : V3Hero.glass(),
        shape: StadiumBorder(side: BorderSide(color: selected ? Colors.white : V3Hero.glassBorder())),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: AppText.label.copyWith(color: fg, fontWeight: FontWeight.w700))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// "See N places on the map": a map-like tile (Bold) or a plain outlined button (Calm).
class _MapTile extends StatelessWidget {
  const _MapTile({required this.count, required this.bold, required this.onTap});
  final int count;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = 'See $count ${count == 1 ? 'place' : 'places'} on the map';
    if (!bold) {
      return OutlinedButton.icon(
        key: const Key('exp_map'),
        onPressed: onTap,
        icon: const Icon(Icons.place_outlined),
        label: Text(label, textAlign: TextAlign.center),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: AppTheme.card),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 12),
      decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTheme.border)),
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(right: 24, top: -16, child: ExcludeSemantics(child: Icon(Icons.place_rounded, color: AppTheme.accentText, size: 26))),
        Positioned(right: 96, top: -8, child: ExcludeSemantics(child: Icon(Icons.place_rounded, color: AppTheme.accentText.withValues(alpha: 0.7), size: 22))),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const Key('exp_map'),
            onPressed: onTap,
            icon: const Icon(Icons.place_outlined),
            label: Text(label),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48), shape: const StadiumBorder()),
          ),
        ),
      ]),
    );
  }
}

/// A Picked for you picture card (Bold): photo or art with the distance stub, the name and the kind.
class _PickCard extends StatelessWidget {
  const _PickCard({required this.ranked, required this.photoUrl, required this.headers, required this.onTap});
  final RankedDestination ranked;
  final String? photoUrl;
  final Map<String, String>? headers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = ranked.destination;
    final km = ExploreRanking.kmLabel(ranked.roadKm);
    return Semantics(
      button: true,
      label: '${d.name}. ${d.category.rideLabel}${km.isEmpty ? '' : ', about ${km.replaceFirst('~', '')}'}',
      excludeSemantics: true,
      onTap: onTap,
      child: SizedBox(
        width: 156,
        child: Material(
          key: Key('exp_pick_${d.id}'),
          color: AppTheme.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: AppTheme.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Stack(children: [
                DestinationImage(destination: d, photoUrl: photoUrl, headers: headers, width: 156, height: 92, borderRadius: BorderRadius.zero),
                if (km.isNotEmpty)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: CoRouteBrand.ink.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(6)),
                      child: Text(km, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11)),
                    ),
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  Text(d.category.rideLabel, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The Calm Picked for you card: a shorter picture (120 dp) with the kind and the rider-route count, then the name.
class _CalmPostcard extends StatelessWidget {
  const _CalmPostcard({required this.ranked, required this.photoUrl, required this.headers, required this.routeCount, required this.onTap});
  final RankedDestination ranked;
  final String? photoUrl;
  final Map<String, String>? headers;
  final int routeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = ranked.destination;
    final meta = [if (d.region.isNotEmpty) d.region, if (ranked.roadKm != null) ExploreRanking.kmLabel(ranked.roadKm), if (ranked.rideTime != null) '${ExploreRanking.timeLabel(ranked.rideTime)} each way'].join(' · ');
    final routes = routeCount == 1 ? '1 rider route' : '$routeCount rider routes';
    Widget tag(String t) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: CoRouteBrand.ink.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(8)),
          child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11)),
        );
    return Semantics(
      button: true,
      label: '${d.name}. ${d.category.rideLabel}${meta.isEmpty ? '' : '. $meta'}${routeCount > 0 ? '. $routes' : ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        key: const Key('exp_hero'),
        color: AppTheme.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: AppTheme.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 120,
              child: Stack(children: [
                Positioned.fill(child: LayoutBuilder(builder: (_, b) => DestinationImage(destination: d, photoUrl: photoUrl, headers: headers, width: b.maxWidth, height: 120, borderRadius: BorderRadius.zero))),
                Positioned(left: 10, top: 10, right: 10, child: Row(children: [Flexible(child: tag(d.category.rideLabel)), const Spacer(), if (routeCount > 0) Flexible(child: tag(routes))])),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                if (meta.isNotEmpty) Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A plain place row (icon, name, one meta line, chevron). [routesOnly]: the meta is the rider-route count.
class _PlaceRow extends StatelessWidget {
  const _PlaceRow({required this.ranked, required this.routeCount, required this.onTap, this.routesOnly = false});
  final RankedDestination ranked;
  final int routeCount;
  final VoidCallback onTap;
  final bool routesOnly;

  @override
  Widget build(BuildContext context) {
    final d = ranked.destination;
    final routes = routeCount == 1 ? '1 rider route' : '$routeCount rider routes';
    final meta = routesOnly
        ? routes
        : [d.category.rideLabel, if (ranked.roadKm != null) ExploreRanking.kmLabel(ranked.roadKm), if (ranked.rideTime != null) ExploreRanking.timeLabel(ranked.rideTime)].join(' · ');
    return DsCard(
      key: Key('exp_place_${d.id}'),
      onTap: onTap,
      semanticsLabel: '${d.name}. $meta',
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(color: AppTheme.tint, borderRadius: Radii.mdAll),
          child: Icon(routesOnly ? Icons.alt_route_rounded : categoryIconOf(d.catId), color: AppTheme.accentText),
        ),
        const SizedBox(width: Space.s12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            if (meta.isNotEmpty) Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        ),
        Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
      ]),
    );
  }
}

/// A km ticket: a stub with the distance (a big number on a gradient in Bold, a small tinted box in Calm), then the
/// name, the kind and time, and the rider-route count. Without a distance the stub shows the kind's icon.
class _KmTicket extends StatelessWidget {
  const _KmTicket({required this.ranked, required this.routeCount, required this.bold, required this.onTap});
  final RankedDestination ranked;
  final int routeCount;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = ranked.destination;
    final km = ExploreRanking.kmLabel(ranked.roadKm).replaceAll(' km', '');
    final time = ExploreRanking.timeLabel(ranked.rideTime);
    final kind = d.category.rideLabel;
    final routes = routeCount == 1 ? '1 rider route' : '$routeCount rider routes';
    final label = '${d.name}. $kind${km.isEmpty ? '' : ', about ${km.replaceFirst('~', '')} km'}${time.isEmpty ? '' : ', $time'}${routeCount > 0 ? ', $routes' : ''}';
    final stubFg = bold ? Colors.white : AppTheme.accentText;
    final number = km.isEmpty
        ? Icon(categoryIconOf(d.catId), color: stubFg, size: bold ? 28 : 22)
        : Column(mainAxisSize: MainAxisSize.min, children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text(km, style: AppText.headline.copyWith(fontSize: bold ? 32 : 18, height: 1, fontWeight: FontWeight.w800, color: stubFg))),
            Text('km', style: AppText.caption.copyWith(color: stubFg, fontWeight: FontWeight.w700)),
          ]);
    final stub = bold
        ? Container(
            width: 96,
            decoration: BoxDecoration(gradient: V3Hero.gradient()),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(8),
            child: number,
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
            child: Container(
              width: 52,
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(12)),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(4),
              child: number,
            ),
          );
    final routePill = routeCount > 0
        ? (bold
            ? Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(8)),
                child: Text(routes, style: AppText.caption.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w700)),
              )
            : null)
        : null;
    final sub = [kind, if (time.isNotEmpty) time, if (!bold && routeCount > 0) routes].join(' · ');
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        key: Key('exp_ticket_${d.id}'),
        color: AppTheme.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: AppTheme.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              stub,
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: bold ? 88 : 72),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    child: Row(children: [
                      Expanded(
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontWeight: FontWeight.w700)),
                          Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
                          ?routePill,
                        ]),
                      ),
                      Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Bold "Ridden by CoRoute riders": each place with its rider-route count and a lane-mark bar (count / the most).
class _RiddenBars extends StatelessWidget {
  const _RiddenBars({super.key, required this.title, required this.items, required this.counts, required this.onOpen});
  final String title;
  final List<RankedDestination> items;
  final Map<String, int> counts;
  final ValueChanged<RankedDestination> onOpen;

  @override
  Widget build(BuildContext context) {
    final most = items.map((r) => counts[r.destination.id] ?? 0).fold<int>(1, (a, b) => b > a ? b : a);
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
        Text('How many riders shared a route there', style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 6),
        for (final r in items)
          Builder(builder: (context) {
            final n = counts[r.destination.id] ?? 0;
            final routes = n == 1 ? '1 rider route' : '$n rider routes';
            return Semantics(
              button: true,
              label: '${r.destination.name}. $routes',
              excludeSemantics: true,
              onTap: () => onOpen(r),
              child: InkWell(
                key: Key('exp_ridden_${r.destination.id}'),
                onTap: () => onOpen(r),
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
                        Text(r.destination.name, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        Text(routes, style: AppText.label.copyWith(color: AppTheme.text2)),
                      ]),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: n / most, minHeight: 10, borderRadius: BorderRadius.circular(5), color: AppTheme.primary, backgroundColor: AppTheme.tint),
                    ]),
                  ),
                ),
              ),
            );
          }),
      ]),
    );
  }
}

/// Bold "Browse by type": picture tiles from the brand colours, two per row (one per row at large text).
class _TypeTiles extends StatelessWidget {
  const _TypeTiles({required this.types, required this.onPick});
  final List<ExploreCategory> types;
  final ValueChanged<String> onPick;

  static LinearGradient _art(int i) {
    final mix = [0.25, 0.55, 0.8, 0.4, 0.65, 0.15][i % 6];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, mix)!, Color.lerp(CoRouteBrand.teal, CoRouteBrand.amber, mix)!],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final one = c.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(1) >= 1.3;
        Widget tile(int i) {
          final t = types[i];
          return Semantics(
            button: true,
            label: 'Browse ${t.label}',
            excludeSemantics: true,
            onTap: () => onPick(t.id),
            child: Material(
              key: Key('exp_type_${t.id}'),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Ink(
                decoration: BoxDecoration(gradient: _art(i)),
                child: InkWell(
                  onTap: () => onPick(t.id),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 84),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(9)),
                          child: Icon(categoryIconOf(t.id), color: Colors.white, size: 18),
                        ),
                        const SizedBox(height: 8),
                        Text(t.label, style: AppText.body.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        if (one) return Column(children: [for (var i = 0; i < types.length; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: SizedBox(width: double.infinity, child: tile(i)))]);
        return Column(children: [
          for (var i = 0; i < types.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: tile(i)),
                  const SizedBox(width: 10),
                  Expanded(child: i + 1 < types.length ? tile(i + 1) : const SizedBox.shrink()),
                ]),
              ),
            ),
        ]);
      });
}
