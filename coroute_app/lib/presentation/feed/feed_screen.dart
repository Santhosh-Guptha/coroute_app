import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feed_service.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import '../club_rides/club_ride_widgets.dart' show ClubRideLayout;
import '../clubs_v362/club_page_screen.dart';
import '../trip_planner/trip_planner_screen.dart';
import 'community_notices_screen.dart';
import 'feed_comments_sheet.dart';
import 'feed_composer.dart';
import 'feed_widgets.dart';
import 'upcoming_trips_view.dart';

// v3.62 "Your feed" (owner-approved 6 Dec 2026; canvases CommunityFeed_{Bold,Bold_Dark,Calm}, RiderFeed_{Bold,Calm}):
// Following (community posts and trips), Riders (riders I follow and friends), Upcoming trips (list / calendar,
// Operator trips tab) and Communities (the ones I follow and their notice levels). Bold: teal header band; Calm: plain
// header. The Emergency pill stays in reach on every tab. Each tab loads only when it is first shown.

enum FeedTab {
  following('Following'),
  riders('Riders'),
  trips('Upcoming trips'),
  communities('Communities');

  const FeedTab(this.label);
  final String label;
}

/// "Ride this route": a trip planned to the end of the shared route (the planner takes it from there).
Future<void> planTripFromRoute(BuildContext context, List<(double, double)> points) async {
  if (points.length < 2) return;
  final end = points.last;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripPlannerScreen(sharedText: '${end.$1.toStringAsFixed(5)}, ${end.$2.toStringAsFixed(5)}')));
}

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.initial = FeedTab.following});
  final FeedTab initial;

  static List<FeedTab> tabsOn() => [
        if (FeedService.communityOn) FeedTab.following,
        if (FeedService.riderOn) FeedTab.riders,
        if (FeedService.communityOn) FeedTab.trips,
        if (FeedService.communityOn) FeedTab.communities,
      ];

  static Future<void> open(BuildContext context, {FeedTab tab = FeedTab.following}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeedScreen(initial: tab), settings: const RouteSettings(name: '/feed')));

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> with SingleTickerProviderStateMixin {
  late final List<FeedTab> _tabs = FeedScreen.tabsOn();
  late final TabController _tc = TabController(length: _tabs.isEmpty ? 1 : _tabs.length, vsync: this, initialIndex: _tabs.contains(widget.initial) ? _tabs.indexOf(widget.initial) : 0);

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  FeedTab get _current => _tabs.isEmpty ? FeedTab.following : _tabs[_tc.index];

  Future<void> _newPost() async {
    final kind = await showAppSheet<String>(
      context,
      title: 'Post',
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(key: const Key('feed_new_photos'), minTileHeight: 56, leading: const Icon(Icons.photo_library_outlined), title: const Text('Photos or an update'), onTap: () => Navigator.pop(ctx, 'PHOTOS')),
        ListTile(key: const Key('feed_new_question'), minTileHeight: 56, leading: const Icon(Icons.help_outline_rounded), title: const Text('Ask about a route'), subtitle: const Text('Road condition, closures, fuel'), onTap: () => Navigator.pop(ctx, 'QUESTION')),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('To post a finished ride with its route, open the ride report and tap "Post this ride".', style: AppText.caption.copyWith(color: AppTheme.text2)),
        ),
      ]),
    );
    if (kind == null || !mounted) return;
    await RiderPostComposer.open(context, kind: kind);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ClubRideLayout(builder: (context, bold) {
        if (_tabs.isEmpty) {
          return Scaffold(appBar: AppBar(title: const Text('Your feed')), body: const Center(child: Text('The feed is switched off for now.')));
        }
        final head = Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 4),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text('Your feed', style: AppText.headline.copyWith(fontWeight: FontWeight.w800, color: bold ? AppTheme.onPrimary : AppTheme.text))),
                Text('Communities and riders you follow', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: bold ? AppTheme.onPrimary.withValues(alpha: 0.85) : AppTheme.text2)),
              ]),
            ),
            const FeedEmergencyPill(),
          ]),
        );
        return Scaffold(
          key: Key('feed_screen_${bold ? 'bold' : 'calm'}'),
          appBar: AppBar(
            backgroundColor: bold ? AppTheme.primary : null,
            foregroundColor: bold ? AppTheme.onPrimary : null,
            title: const Text('Feed'),
            actions: [
              IconButton(
                key: const Key('feed_notices'),
                tooltip: 'Community notices',
                onPressed: () => CommunityNoticesScreen.open(context),
                icon: const Icon(Icons.notifications_none_rounded),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: TabBar(
                controller: _tc,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: bold ? AppTheme.onPrimary : AppTheme.primary,
                unselectedLabelColor: bold ? AppTheme.onPrimary.withValues(alpha: 0.75) : AppTheme.text2,
                indicatorColor: bold ? AppTheme.onPrimary : AppTheme.primary,
                onTap: (_) => setState(() {}),
                tabs: [for (final t in _tabs) Tab(key: Key('feed_tab_${t.name}'), text: t.label)],
              ),
            ),
          ),
          floatingActionButton: FeedService.riderOn && _current == FeedTab.riders
              ? FloatingActionButton.extended(key: const Key('feed_post'), onPressed: _newPost, icon: const Icon(Icons.add_rounded), label: const Text('Post'))
              : null,
          body: Column(children: [
            Container(color: bold ? AppTheme.primary : null, child: head),
            Expanded(
              child: TabBarView(controller: _tc, children: [
                for (final t in _tabs)
                  switch (t) {
                    FeedTab.following => _PostsList(key: const Key('feed_following'), bold: bold, scope: 'communities'),
                    FeedTab.riders => _PostsList(key: const Key('feed_riders'), bold: bold, scope: 'riders'),
                    FeedTab.trips => UpcomingTripsView(key: const Key('feed_trips'), bold: bold),
                    FeedTab.communities => _FollowedList(key: const Key('feed_communities'), bold: bold),
                  },
              ]),
            ),
          ]),
        );
      });
}

/// A feed list with paging: the community feed, the rider feed, one rider's posts or one community's posts.
class _PostsList extends StatefulWidget {
  const _PostsList({super.key, required this.bold, required this.scope, this.id, this.header});
  final bool bold;

  /// communities | riders | rider | crew
  final String scope;
  final String? id;
  final Widget? header;

  @override
  State<_PostsList> createState() => _PostsListState();
}

class _PostsListState extends State<_PostsList> with AutomaticKeepAliveClientMixin {
  List<FeedPost>? _items;
  int? _next;
  int _count = 0;
  bool _failed = false;
  bool _loadingMore = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<FeedPage> _page(FeedService svc, int? before) => switch (widget.scope) {
        'riders' => svc.riderFeed(before: before),
        'rider' => svc.riderPosts(widget.id!, before: before),
        'crew' => svc.crewPosts(widget.id!, before: before),
        _ => svc.communityFeed(before: before),
      };

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    if (svc == null) return setState(() => _items = const []);
    final p = await _page(svc, null);
    if (!mounted) return;
    setState(() {
      _items = p.failed ? (_items ?? const []) : p.items;
      _failed = p.failed;
      _next = p.next;
      _count = p.count;
    });
  }

  Future<void> _more() async {
    final svc = feedServiceOf(context);
    if (svc == null || _next == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    final p = await _page(svc, _next);
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      if (!p.failed) {
        _items = [...?_items, ...p.items];
        _next = p.next;
      }
    });
  }

  String get _empty => switch (widget.scope) {
        'riders' => _count == 0 ? 'Follow riders from their page, or post your own ride. Posts from friends show here too.' : 'No posts yet from the riders you follow.',
        'rider' => 'No posts yet.',
        'crew' => 'No posts yet.',
        _ => _count == 0 ? 'Follow public communities to see their trips and updates here. Find them in Community → Find your tribe.' : 'Nothing new from your communities.',
      };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final items = _items;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          ?widget.header,
          if (items == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (items.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(_failed ? 'Could not load. Check your internet.' : _empty, key: const Key('feed_empty'), style: AppText.body.copyWith(color: AppTheme.text2)))
          else ...[
            for (final p in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FeedPostCard(
                  post: p,
                  bold: widget.bold,
                  onDeleted: () => setState(() => _items = [for (final x in _items!) if (x.postId != p.postId) x]),
                  onOpenCrew: p.crew == null ? null : () => ClubPageScreen.open(context, p.crew!.crewId),
                  onOpenAuthor: p.author == null || widget.scope == 'rider' ? null : () => RiderFeedProfileScreen.open(context, p.author!.userId, p.author!.name),
                  onComments: () => FeedCommentsSheet.show(context, p, onCount: (n) {
                    if (!mounted) return;
                    setState(() => _items = [for (final x in _items!) x.postId == p.postId ? x.copyWith(commentCount: n) : x]);
                  }),
                  onRideRoute: p.hasRoute ? () => _rideRoute(p) : null,
                ),
              ),
            if (_next != null)
              Center(child: TextButton(key: const Key('feed_more'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _loadingMore ? null : _more, child: Text(_loadingMore ? 'Loading…' : 'Show older posts'))),
          ],
        ],
      ),
    );
  }

  Future<void> _rideRoute(FeedPost p) async {
    final svc = feedServiceOf(context);
    final full = svc == null ? null : await svc.routeOf(p.postId);
    if (!mounted) return;
    await planTripFromRoute(context, (full != null && full.points.length >= 2) ? full.points : p.route!.points);
  }
}

/// The communities I follow (and their levels): tap to change, Notices settings at the top.
class _FollowedList extends StatefulWidget {
  const _FollowedList({super.key, required this.bold});
  final bool bold;
  @override
  State<_FollowedList> createState() => _FollowedListState();
}

class _FollowedListState extends State<_FollowedList> {
  List<FollowedCommunity>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final r = svc == null ? null : await svc.followedCommunities();
    if (mounted) setState(() => _list = r?.$1 ?? const []);
  }

  Future<void> _change(FollowedCommunity f) async {
    final svc = feedServiceOf(context);
    final pick = await FollowLevelSheet.show(context, crewName: f.crew.name, level: f.level);
    if (pick == null || svc == null || !mounted) return;
    final r = pick == 'UNFOLLOW' ? await svc.unfollow(f.crew.crewId) : await svc.follow(f.crew.crewId, level: pick);
    if (!mounted) return;
    if (!r.ok) return feedSay(context, r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        DsCard(
          key: const Key('feed_notices_card'),
          tinted: true,
          onTap: () => CommunityNoticesScreen.open(context),
          semanticsLabel: 'Community notices: how many a day and quiet hours. Safety alerts are never muted',
          child: Row(children: [
            Icon(Icons.notifications_active_outlined, color: AppTheme.primary),
            const SizedBox(width: 12),
            Expanded(child: Text('Community notices: how many a day, per community. Safety alerts are never muted.', style: AppText.label.copyWith(color: AppTheme.text))),
            Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ]),
        ),
        const SizedBox(height: 12),
        if (list == null)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (list.isEmpty)
          Text('You do not follow any community yet. Open a public community and tap Follow.', key: const Key('feed_empty'), style: AppText.body.copyWith(color: AppTheme.text2))
        else
          for (final f in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DsCard(
                key: Key('followed_${f.crew.crewId}'),
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                child: Row(children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Open ${f.crew.name}',
                      excludeSemantics: true,
                      onTap: () => ClubPageScreen.open(context, f.crew.crewId),
                      child: InkWell(
                        onTap: () => ClubPageScreen.open(context, f.crew.crewId),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(children: [
                            FeedInitials(f.crew.name, square: true),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                Text(f.crew.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
                                Text(f.level == 'MUTED' && f.mutedUntil != null ? 'Muted until ${FeedWords.day(f.mutedUntil!)}' : FeedWords.levelLabel(f.level), style: AppText.caption.copyWith(color: AppTheme.text2)),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  TextButton(key: Key('followed_change_${f.crew.crewId}'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => _change(f), child: const Text('Change')),
                ]),
              ),
            ),
      ]),
    );
  }
}

/// A rider's feed page (canvas RiderFeed board 6): Follow (not a friend request, never shows where they are), posts,
/// and for my own page my saved routes. Opened by id: works for any rider whose posts I can see.
class RiderFeedProfileScreen extends StatefulWidget {
  const RiderFeedProfileScreen({super.key, required this.userId, required this.name});
  final String userId;
  final String name;

  static Future<void> open(BuildContext context, String userId, String name) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RiderFeedProfileScreen(userId: userId, name: name)));

  @override
  State<RiderFeedProfileScreen> createState() => _RiderFeedProfileScreenState();
}

class _RiderFeedProfileScreenState extends State<RiderFeedProfileScreen> {
  (bool, bool, int)? _f;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final f = svc == null ? null : await svc.riderFollowOf(widget.userId);
    if (mounted) setState(() => _f = f);
  }

  Future<void> _toggle() async {
    final svc = feedServiceOf(context);
    final f = _f;
    if (svc == null || f == null || _busy) return;
    setState(() => _busy = true);
    final r = await svc.followRider(widget.userId, !f.$2);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return feedSay(context, r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) => ClubRideLayout(builder: (context, bold) {
        final f = _f;
        final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            FeedInitials(widget.name, size: 56),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(widget.name, style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
                if (f != null) Text(f.$3 == 1 ? '1 follower' : '${f.$3} followers', style: AppText.label.copyWith(color: AppTheme.text2)),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          if (f != null && !f.$1) ...[
            Semantics(
              button: true,
              toggled: f.$2,
              label: f.$2 ? 'Following ${widget.name}. Tap to unfollow' : 'Follow ${widget.name}',
              excludeSemantics: true,
              onTap: _toggle,
              child: f.$2
                  ? OutlinedButton.icon(key: const Key('rider_follow'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _busy ? null : _toggle, icon: const Icon(Icons.check_rounded), label: const Text('Following'))
                  : FilledButton.icon(key: const Key('rider_follow'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _busy ? null : _toggle, icon: const Icon(Icons.add_rounded), label: const Text('Follow')),
            ),
            const SizedBox(height: 6),
            Text('Following shows their posts in your feed. It is not a friend request and never shows where they are.', style: AppText.caption.copyWith(color: AppTheme.text2)),
          ],
          if (f != null && f.$1)
            OutlinedButton.icon(key: const Key('rider_saved_routes'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => SavedRoutesScreen.open(context), icon: const Icon(Icons.bookmark_border_rounded), label: const Text('Your saved routes')),
          const SizedBox(height: 12),
        ]);
        return Scaffold(
          key: const Key('rider_feed_profile'),
          appBar: AppBar(title: Text(widget.name), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
          body: _PostsList(bold: bold, scope: 'rider', id: widget.userId, header: header),
        );
      });
}

/// My saved routes (canvas RiderFeed board 6): "Plan a trip" from each.
class SavedRoutesScreen extends StatefulWidget {
  const SavedRoutesScreen({super.key});
  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SavedRoutesScreen()));
  @override
  State<SavedRoutesScreen> createState() => _SavedRoutesScreenState();
}

class _SavedRoutesScreenState extends State<SavedRoutesScreen> {
  List<SavedRoute>? _list;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final l = svc == null ? const <SavedRoute>[] : await svc.savedRoutes();
    if (mounted) {
      setState(() {
        _list = l ?? const [];
        _failed = l == null;
      });
    }
  }

  Future<void> _remove(SavedRoute r) async {
    final svc = feedServiceOf(context);
    if (svc == null) return;
    final res = await svc.saveRoute(r.postId, false);
    if (!mounted) return;
    if (!res.ok) return feedSay(context, res.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      key: const Key('saved_routes'),
      appBar: AppBar(title: const Text('Saved routes'), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
              if (list.isEmpty)
                Text(_failed ? 'Could not load. Check your internet.' : 'Save a route from a rider\'s post and it shows here.', style: AppText.body.copyWith(color: AppTheme.text2)),
              for (final r in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DsCard(
                    key: Key('saved_${r.postId}'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(r.title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                      Text([if (r.byName.isNotEmpty) 'From ${r.byName}', if (r.km != null) FeedWords.km(r.km), if (FeedWords.duration(r.durationMin).isNotEmpty) FeedWords.duration(r.durationMin)].join(' · '),
                          style: AppText.caption.copyWith(color: AppTheme.text2)),
                      if (r.points.length >= 2) ...[const SizedBox(height: 8), FeedRoutePreview(points: r.points, height: 100)],
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(key: Key('saved_plan_${r.postId}'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => planTripFromRoute(context, r.points), icon: const Icon(Icons.alt_route_rounded), label: const Text('Plan a trip')),
                        TextButton(key: Key('saved_remove_${r.postId}'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => _remove(r), child: const Text('Remove')),
                      ]),
                    ]),
                  ),
                ),
            ]),
    );
  }
}

/// A community's posts (club page "Posts"), with "New post" for admins and co-admins.
class CommunityPostsView extends StatefulWidget {
  const CommunityPostsView({super.key, required this.crewId, required this.crewName, this.bold = true});
  final String crewId;
  final String crewName;
  final bool bold;
  @override
  State<CommunityPostsView> createState() => _CommunityPostsViewState();
}

class _CommunityPostsViewState extends State<CommunityPostsView> {
  CommunityFollow? _f;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final f = svc == null ? null : await svc.followOf(widget.crewId);
    if (mounted) setState(() => _f = f);
  }

  Future<void> _post() async {
    final p = await CommunityPostComposer.open(context, crewId: widget.crewId, crewName: widget.crewName, follow: _f, publicCrew: _f?.canFollow ?? true);
    if (p != null && mounted) {
      setState(() => _gen++);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) => _PostsList(
        key: ValueKey('crew_posts_$_gen'),
        bold: widget.bold,
        scope: 'crew',
        id: widget.crewId,
        header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.spaceBetween, children: [
            CommunityFollowButton(crewId: widget.crewId, crewName: widget.crewName),
            if (_f?.canPost == true)
              FilledButton.icon(key: const Key('community_new_post'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _post, icon: const Icon(Icons.edit_outlined), label: const Text('New post')),
            TextButton.icon(
              key: const Key('community_report'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => FeedReportSheet.showCommunity(context, widget.crewId, widget.crewName),
              icon: const Icon(Icons.flag_outlined),
              label: const Text('Report'),
            ),
          ]),
          const SizedBox(height: 12),
        ]),
      );
}

/// The community's posts as a page of their own (opened from the club page or a COMMUNITY_POST notice).
class CommunityPostsScreen extends StatelessWidget {
  const CommunityPostsScreen({super.key, required this.crewId, required this.crewName});
  final String crewId;
  final String crewName;
  static Future<void> open(BuildContext context, String crewId, String crewName) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CommunityPostsScreen(crewId: crewId, crewName: crewName)));
  @override
  Widget build(BuildContext context) => ClubRideLayout(
        builder: (context, bold) => Scaffold(
          key: const Key('community_posts'),
          appBar: AppBar(title: Text(crewName), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
          body: CommunityPostsView(crewId: crewId, crewName: crewName, bold: bold),
        ),
      );
}

/// One post (opened from a FEED_COMMENT notice): the card, with its comments opened once it loads.
class FeedPostScreen extends StatefulWidget {
  const FeedPostScreen({super.key, required this.postId, this.openComments = true});
  final String postId;
  final bool openComments;
  static Future<void> open(BuildContext context, String postId) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeedPostScreen(postId: postId), settings: RouteSettings(name: '/feed/post/$postId')));
  @override
  State<FeedPostScreen> createState() => _FeedPostScreenState();
}

class _FeedPostScreenState extends State<FeedPostScreen> {
  FeedPost? _p;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final p = svc == null ? null : await svc.post(widget.postId);
    if (!mounted) return;
    setState(() {
      _p = p;
      _done = true;
    });
    if (p != null && widget.openComments) await FeedCommentsSheet.show(context, p);
  }

  @override
  Widget build(BuildContext context) => ClubRideLayout(builder: (context, bold) {
        final p = _p;
        return Scaffold(
          key: const Key('feed_post_screen'),
          appBar: AppBar(title: const Text('Post'), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
          body: !_done
              ? const Center(child: CircularProgressIndicator())
              : p == null
                  ? Padding(padding: const EdgeInsets.all(24), child: Text('This post is no longer here.', style: AppText.body.copyWith(color: AppTheme.text2)))
                  : ListView(padding: const EdgeInsets.all(16), children: [
                      FeedPostCard(
                        post: p,
                        bold: bold,
                        onDeleted: () => Navigator.of(context).maybePop(),
                        onOpenAuthor: p.author == null ? null : () => RiderFeedProfileScreen.open(context, p.author!.userId, p.author!.name),
                        onOpenCrew: p.crew == null ? null : () => ClubPageScreen.open(context, p.crew!.crewId),
                        onComments: () => FeedCommentsSheet.show(context, p),
                        onRideRoute: p.hasRoute ? () => planTripFromRoute(context, p.route!.points) : null,
                      ),
                    ]),
        );
      });
}
