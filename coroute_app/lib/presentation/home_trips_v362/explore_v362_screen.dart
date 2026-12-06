import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/explore_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_service.dart';
import '../../domain/explore/destinations.dart';
import '../../domain/explore/explore_config.dart';
import '../../domain/explore/explore_feed_v362.dart';
import '../engagement/rate_and_feedback.dart';
import '../explore/explore_screen.dart' show DestinationPostcard, ExploreMapScreen, RouteTicket, categoryIconOf, destinationMeta;
import '../explore/ride_detail_screen.dart';
import '../finding/find_anything_screen.dart';
import '../home/ride_start_view.dart';
import '../club_rides/club_ride_sections.dart';
import '../layouts_v3/explore_v3_screen.dart';
import '../onboarding/permissions_screen.dart';
import '../widgets/feature_switch.dart';
import 'ht_widgets_v362.dart';

/// v3.62 wave 3: the Explore tab. With `redesignV362` on, [ExploreV362Screen]; off, [legacy] (the v3.58/v3.59
/// Explore, unchanged).
/// v3.62 Explore Bold / Calm (owner, 5 Dec 2026): with `homeStoriesV3` on too, [ExploreV3Screen] in the rider's layout.
Widget exploreTabFor(BuildContext context, {required Widget Function() legacy}) => htV362On(context)
    ? (context.featureOn(FeatureFlagsService.homeStoriesV3Flag) ? const ExploreV3Screen() : const ExploreV362Screen())
    : legacy();

/// v3.62 Explore Bold / Calm: the same "Use my location" hooks as [ExploreV362Screen] (tests swap them there).
Future<bool> exploreAskLocation() => ExploreV362Screen.askLocation();
Future<(double, double)?> exploreCurrentFix() => ExploreV362Screen.currentFix();

/// The rider's Explore feed choices, on this phone only (Exp_Customise "Make it yours").
class ExploreFeedStore {
  ExploreFeedStore._();
  static Future<ExploreFeedPrefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(ExploreFeedPrefs.prefsKey);
      return raw == null ? ExploreFeedPrefs.defaults : ExploreFeedPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return ExploreFeedPrefs.defaults;
    }
  }

  static Future<void> save(ExploreFeedPrefs f) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(ExploreFeedPrefs.prefsKey, jsonEncode(f.toJson()));
    } catch (_) {}
  }
}

/// v3.62 Exp_Main / Exp_Search / Exp_Empty / Exp_Dark: the same places, rider-route counts and admin layout as the
/// v3.59 Explore (GET /api/public/explore), in the new layout, with the rider's moods, range and section order.
/// Exp_Map opens [ExploreMapScreen]; Exp_Destination opens [RideDetailScreen]. Open rides ("Round up with a pack"),
/// route challenges, riders and clubs in search, and point values per place need gateway fields (listed as gaps),
/// so they are not drawn. Distances are worked out on this phone and never sent anywhere.
class ExploreV362Screen extends StatefulWidget {
  const ExploreV362Screen({super.key});

  /// v3.62 audit: "Use my location" asks for location (the system dialog) and says whether it is allowed. Tests swap it.
  @visibleForTesting
  static Future<bool> Function() askLocation = _askLocation;

  /// v3.62 audit: a fresh position (a short wait, then the last known one), or null. Tests swap it.
  @visibleForTesting
  static Future<(double, double)?> Function() currentFix = _currentFix;

  static Future<bool> _askLocation() => PermissionsService.request('location', openSettingsWhenBlocked: false)
      // The plugin future can stay open for good (see PermissionAskGuard); never leave the button busy.
      .timeout(const Duration(seconds: 30), onTimeout: () => false)
      .catchError((Object _) => false);

  static Future<(double, double)?> _currentFix() async {
    Position? p;
    try {
      p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 10)));
    } catch (_) {
      // GPS off or no fix in time: fall back to the last known position below.
    }
    if (p == null) {
      try {
        p = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }
    return p == null ? null : (p.latitude, p.longitude);
  }

  @override
  State<ExploreV362Screen> createState() => _ExploreV362ScreenState();
}

class _ExploreV362ScreenState extends State<ExploreV362Screen> {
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

  /// v3.62 audit: "Use my location" asks for location, takes a fresh position and re-sorts the places on this phone.
  /// It does not reload the feed. Denied or no position: a message with a way to the Permissions screen.
  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    String? problem;
    try {
      if (!await ExploreV362Screen.askLocation()) {
        problem = 'Location is off for CoRoute. Allow it to sort places by distance from you.';
      } else {
        final fix = await ExploreV362Screen.currentFix();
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
    // v3.62 QA: with an action Flutter keeps a SnackBar until closed (`persist`); it stayed over "Show all" for
    // minutes. It now goes away by itself.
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

  // v3.62 audit: "Show all" clears every filter, the saved range too (it used to put the saved range back, so a
  // range that hid every place left nothing to show).
  void _clearAll() => setState(() {
        _cat = 'all';
        _search.clear();
        _filter = ExploreFilter.none;
      });

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final cfg = data?.config ?? ExploreConfig.fallback;
    final all = data?.destinations;
    final counts = data?.routeCounts ?? const <String, int>{};
    final query = _search.text.trim();
    final everyPlace = all == null ? const <RankedDestination>[] : ExploreRanking.rank(all, lat: _fix?.$1, lng: _fix?.$2);
    final byCat = all == null ? const <RankedDestination>[] : ExploreRanking.rank(all, lat: _fix?.$1, lng: _fix?.$2, categoryId: _cat, query: query);
    final ranked = _filter.apply(byCat, counts);
    // v3.62 audit: the saved range ("Make it yours") alone is not a filter: the rider's own sections stay, with the
    // range applied. Only a range picked in Filters that differs from the saved one is.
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

    final body = <Widget>[];
    void section(String title, {String? sub, Key? key, VoidCallback? onMore, String? moreLabel}) => body.add(Padding(
          key: key,
          padding: const EdgeInsets.fromLTRB(0, 20, 0, Space.s8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
            if (onMore != null) TextButton(onPressed: onMore, style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(moreLabel ?? 'See all')),
          ]),
        ));

    if (all == null && _loading) {
      body.add(const Column(key: Key('exp_skeleton'), children: [SizedBox(height: 12), SkeletonCard(media: true, lines: 2), SizedBox(height: 12), SkeletonRows(count: 4, trailing: true)]));
    } else if (all == null && _failed) {
      body.add(ConstrainedBox(key: const Key('exp_failed'), constraints: const BoxConstraints(minHeight: 260), child: ErrorState(title: 'Could not load rides', message: 'Check your data or Wi-Fi.', onRetry: _load)));
    } else if (filtering) {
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
      final featured = [
        for (final id in cfg.featured)
          for (final r in ranked)
            if (r.destination.id == id) r,
      ];
      final picks = (featured.isNotEmpty ? featured : ranked).take(4).toList();
      final ridden = [for (final r in ranked) if ((counts[r.destination.id] ?? 0) > 0) r]..sort((a, b) => (counts[b.destination.id] ?? 0).compareTo(counts[a.destination.id] ?? 0));
      for (final s in _prefs.visible) {
        if (!cfg.has(s)) continue;
        switch (s) {
          case ExploreSectionId.featured when picks.isNotEmpty:
            section(cfg.titleOf(s), key: const Key('exp_sec_featured'));
            body.add(DestinationPostcard(key: const Key('exp_hero'), ranked: picks.first, photoUrl: photo(picks.first.destination), headers: api?.authHeaders, routeCount: counts[picks.first.destination.id] ?? 0, wide: true, onTap: () => _open(picks.first)));
            body.addAll([for (final r in picks.skip(1)) Padding(padding: const EdgeInsets.only(top: Space.s12), child: _PlaceRow(ranked: r, routeCount: counts[r.destination.id] ?? 0, onTap: () => _open(r)))]);
          case ExploreSectionId.nearYou when ranked.isNotEmpty:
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
            }
            body.addAll([for (final r in ranked.take(5)) Padding(padding: const EdgeInsets.only(bottom: Space.s12), child: RouteTicket(ranked: r, photoUrl: photo(r.destination), headers: api?.authHeaders, routeCount: counts[r.destination.id] ?? 0, onTap: () => _open(r)))]);
          case ExploreSectionId.riderRoutes when ridden.isNotEmpty && cfg.routesEnabled:
            section(cfg.titleOf(s), key: const Key('exp_sec_ridden'));
            body.addAll([for (final r in ridden.take(3)) Padding(padding: const EdgeInsets.only(bottom: Space.s8), child: _PlaceRow(ranked: r, routeCount: counts[r.destination.id] ?? 0, onTap: () => _open(r)))]);
          case ExploreSectionId.categories when used.isNotEmpty:
            section(cfg.titleOf(s), key: const Key('exp_sec_types'));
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
          default:
            break;
        }
      }
      // v3.62 club-hosted rides: public club rides near the fix this screen already has (never asks for location).
      body.add(PublicClubRidesStrip(key: const Key('exp_club_rides'), lat: _fix?.$1, lng: _fix?.$2));
      if (ranked.isEmpty && all != null) {
        // v3.62 audit: places exist but the saved range hides them all: say so and offer "Show all".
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

    return Scaffold(
      key: const Key('explore_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 760,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              // v3.62 QA fix: the chip had only half the row (Flexible + Spacer) and lost its points. A Wrap gives it the
              // whole width; with large text "Make it yours" moves to the next line instead of squeezing the chip.
              Wrap(alignment: htCred(context) == null ? WrapAlignment.end : WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const HtLevelChip(),
                TextButton.icon(
                  key: const Key('exp_customise'),
                  onPressed: () => _customise(used, cfg),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(htT('v362.exp.custom.title')),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                ),
              ]),
              Semantics(header: true, child: Text(cfg.headline, key: const Key('exp_headline'), style: AppText.title.copyWith(fontSize: 24, fontWeight: FontWeight.w800))),
              const SizedBox(height: 2),
              Text(cfg.subtitle, style: AppText.label.copyWith(color: AppTheme.text2)),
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
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              key: const Key('exp_search_clear'),
                              tooltip: 'Clear search',
                              onPressed: () => setState(() => _search.clear()),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.s8),
                Badge(
                  isLabelVisible: _filter.count > 0,
                  label: Text('${_filter.count}'),
                  child: DsRoundButton(key: const Key('exp_filters'), icon: Icons.filter_list_rounded, label: 'Filters', size: 48, onTap: () => _filters(used, byCat)),
                ),
                const SizedBox(width: Space.s8),
                DsRoundButton(key: const Key('exp_add'), icon: Icons.add_rounded, label: 'Add: plan your own ride or suggest a place', size: 48, onTap: _add),
              ]),
              if (context.featureOn('findAnything'))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('exp_find_anything'),
                    onPressed: () => FindAnythingScreen.open(context),
                    icon: const Icon(Icons.manage_search_rounded, size: 18),
                    label: const Text('Find settings, safety, trips, crews'),
                    // v3.62 polish: shared left-aligned style, lines up with the text above.
                    style: dsLeadingTextButtonStyle(),
                  ),
                ),
              if (chips.isNotEmpty) ...[
                const SizedBox(height: Space.s8),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final c in [const ExploreCategory('all', 'All'), ...chips])
                    ChoiceChip(
                      key: Key('exp_mood_${c.id}'),
                      avatar: Icon(categoryIconOf(c.id), size: 18),
                      label: Text(c.label),
                      // v3.62 polish: the icon already marks the chip; no checkmark over it.
                      showCheckmark: false,
                      selected: _cat == c.id,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) => setState(() => _cat = c.id),
                    ),
                ]),
              ],
              if (everyPlace.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s8),
                  child: OutlinedButton.icon(
                    key: const Key('exp_map'),
                    onPressed: () => _openMap(everyPlace),
                    icon: const Icon(Icons.map_outlined),
                    label: Text('See ${everyPlace.length} ${everyPlace.length == 1 ? 'place' : 'places'} on the map'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  ),
                ),
              ...body,
            ]),
          ),
        ),
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({required this.ranked, required this.routeCount, required this.onTap});
  final RankedDestination ranked;
  final int routeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = ranked.destination;
    final meta = [destinationMeta(ranked, region: true), if (routeCount > 0) routeCount == 1 ? '1 rider route' : '$routeCount rider routes'].where((s) => s.isNotEmpty).join(' · ');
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
          child: Icon(categoryIconOf(d.categoryKey), color: AppTheme.accentText),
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

/// Exp_Filters "Dial in your ride": how far, ride kind and sort. Reset clears at once (no confirm).
class ExploreFilterSheet extends StatefulWidget {
  const ExploreFilterSheet({super.key, required this.initial, required this.kinds, required this.countFor});
  final ExploreFilter initial;
  final List<ExploreCategory> kinds;
  final int Function(ExploreFilter) countFor;

  static Future<ExploreFilter?> show(BuildContext context, ExploreFilter initial, List<ExploreCategory> kinds, int Function(ExploreFilter) countFor) => showAppSheet<ExploreFilter>(
        context,
        title: htT('v362.exp.filter.title'),
        isScrollControlled: true,
        builder: (_) => ExploreFilterSheet(initial: initial, kinds: kinds, countFor: countFor),
      );

  @override
  State<ExploreFilterSheet> createState() => _ExploreFilterSheetState();
}

class _ExploreFilterSheetState extends State<ExploreFilterSheet> {
  late ExploreFilter _f = widget.initial;

  @override
  Widget build(BuildContext context) {
    final n = widget.countFor(_f);
    Widget head(String t, [String? sub]) => Padding(
          padding: const EdgeInsets.fromLTRB(0, Space.s16, 0, Space.s4),
          child: Row(children: [
            Expanded(child: Semantics(header: true, child: Text(t, style: AppText.body.copyWith(fontWeight: FontWeight.w700)))),
            if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        );
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Filters for places', style: AppText.caption.copyWith(color: AppTheme.text2))),
          TextButton(key: const Key('exp_filter_reset'), onPressed: () => setState(() => _f = ExploreFilter.none), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Reset')),
        ]),
        head('How far from you', _f.rangeKm == null ? 'Any' : 'Up to ${exploreRangeLabel(_f.rangeKm)}'),
        HtChoices<int?>(
          values: exploreRangeSteps,
          selected: {_f.rangeKm},
          keyOf: (k) => 'exp_filter_range_${k ?? 'any'}',
          label: exploreRangeLabel,
          semanticsLabel: 'How far from you',
          onChanged: (k) => setState(() => _f = _f.copyWith(rangeKm: k, anyRange: k == null)),
        ),
        if (widget.kinds.isNotEmpty) ...[
          head('Ride kind'),
          HtChoices<String>(
            values: [for (final c in widget.kinds) c.id],
            selected: _f.kinds,
            keyOf: (id) => 'exp_filter_kind_$id',
            label: (id) => widget.kinds.firstWhere((c) => c.id == id).label,
            semanticsLabel: 'Ride kind',
            onChanged: (id) => setState(() => _f = _f.copyWith(kinds: _f.kinds.contains(id) ? ({..._f.kinds}..remove(id)) : {..._f.kinds, id})),
          ),
        ],
        head('Sort by'),
        HtChoices<ExploreSort>(
          values: ExploreSort.values,
          selected: {_f.sort},
          keyOf: (s) => 'exp_filter_sort_${s.name}',
          label: (s) => s.label,
          semanticsLabel: 'Sort by',
          onChanged: (s) => setState(() => _f = _f.copyWith(sort: s)),
        ),
        const SizedBox(height: Space.s16),
        DsButton(key: const Key('exp_filter_show'), label: 'Show $n ${n == 1 ? 'place' : 'places'}', onPressed: () => Navigator.of(context).pop(_f)),
        const SizedBox(height: Space.s8),
      ]),
    );
  }
}

/// Exp_Customise "Make it yours": moods (up to 5), my range, and which sections show, in which order. Saved on this
/// phone only.
class ExploreCustomiseSheet extends StatefulWidget {
  const ExploreCustomiseSheet({super.key, required this.initial, required this.moods, required this.config});
  final ExploreFeedPrefs initial;
  final List<ExploreCategory> moods;
  final ExploreConfig config;

  static Future<ExploreFeedPrefs?> show(BuildContext context, ExploreFeedPrefs initial, List<ExploreCategory> moods, ExploreConfig config) => showAppSheet<ExploreFeedPrefs>(
        context,
        title: htT('v362.exp.custom.title'),
        isScrollControlled: true,
        builder: (_) => ExploreCustomiseSheet(initial: initial, moods: moods, config: config),
      );

  @override
  State<ExploreCustomiseSheet> createState() => _ExploreCustomiseSheetState();
}

class _ExploreCustomiseSheetState extends State<ExploreCustomiseSheet> {
  late ExploreFeedPrefs _p = widget.initial;

  @override
  Widget build(BuildContext context) {
    Widget head(String t, [String? sub]) => Padding(
          padding: const EdgeInsets.fromLTRB(0, Space.s16, 0, Space.s4),
          child: Row(children: [
            Expanded(child: Semantics(header: true, child: Text(t, style: AppText.body.copyWith(fontWeight: FontWeight.w700)))),
            if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        );
    final ranges = [50, 100, 200, 300, null];
    final sections = [for (final s in _p.order) if (widget.config.has(s)) s];
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(htT('v362.exp.custom.sub'), style: AppText.caption.copyWith(color: AppTheme.text2)),
        if (widget.moods.isNotEmpty) ...[
          head('My moods · pick up to ${ExploreFeedPrefs.maxMoods}'),
          HtChoices<String>(
            values: [for (final c in widget.moods) c.id],
            selected: _p.moods.toSet(),
            keyOf: (id) => 'exp_custom_mood_$id',
            label: (id) => widget.moods.firstWhere((c) => c.id == id).label,
            semanticsLabel: 'My moods',
            onChanged: (id) => setState(() => _p = _p.toggleMood(id)),
          ),
        ],
        head('My range', exploreRangeLabel(_p.rangeKm)),
        HtChoices<int?>(
          values: ranges,
          selected: {_p.rangeKm},
          keyOf: (k) => 'exp_custom_range_${k ?? 'any'}',
          label: exploreRangeLabel,
          semanticsLabel: 'My range',
          onChanged: (k) => setState(() => _p = _p.copyWith(rangeKm: k, anyRange: k == null)),
        ),
        head('Sections'),
        for (var i = 0; i < sections.length; i++)
          Container(
            key: Key('exp_custom_${sections[i]}'),
            constraints: const BoxConstraints(minHeight: 56),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
            child: Row(children: [
              Expanded(child: Text(widget.config.titleOf(sections[i]), style: AppText.body)),
              IconButton(
                key: Key('exp_custom_up_${sections[i]}'),
                tooltip: 'Move ${widget.config.titleOf(sections[i])} up',
                onPressed: i == 0 ? null : () => setState(() => _p = _p.move(sections[i], -1)),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
              IconButton(
                key: Key('exp_custom_down_${sections[i]}'),
                tooltip: 'Move ${widget.config.titleOf(sections[i])} down',
                onPressed: i == sections.length - 1 ? null : () => setState(() => _p = _p.move(sections[i], 1)),
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
              Semantics(
                label: 'Show ${widget.config.titleOf(sections[i])}',
                child: Switch(key: Key('exp_custom_show_${sections[i]}'), value: _p.shows(sections[i]), onChanged: (v) => setState(() => _p = _p.setShown(sections[i], v))),
              ),
            ]),
          ),
        const SizedBox(height: Space.s16),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 48)
        // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
        FitRow(gap: Space.s12, runGap: 8, children: [
          OutlinedButton(key: const Key('exp_custom_reset'), onPressed: () => setState(() => _p = ExploreFeedPrefs.defaults), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Reset')),
          DsButton(key: const Key('exp_custom_save'), label: 'Save my feed', onPressed: () => Navigator.of(context).pop(_p)),
        ]),
        const SizedBox(height: Space.s8),
      ]),
    );
  }
}
