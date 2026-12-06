import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feed_service.dart';
import 'community_notices_screen.dart';
import 'feed_composer.dart';
import 'feed_screen.dart';

// v3.62 feed entry points (owner, 6 Dec 2026). Small, network-free widgets the existing screens place with one line
// each; every one hides itself when its switch (`communityFeed` / `riderFeed`) is off, so off = today's screens.

/// Community tab (Bold and Calm): "Your feed" with Feed and Upcoming trips.
class FeedHubCard extends StatelessWidget {
  const FeedHubCard({super.key, this.bold = true, this.top = Space.s16});
  final bool bold;
  final double top;

  @override
  Widget build(BuildContext context) {
    if (!FeedService.anyOn) return const SizedBox.shrink();
    final first = FeedService.communityOn ? FeedTab.following : FeedTab.riders;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: DsCard(
        key: const Key('feed_hub_card'),
        radius: bold ? Radii.xl : Radii.lg,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.dynamic_feed_rounded, color: AppTheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your feed', style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
                Text(FeedService.communityOn ? 'Trips and posts from communities and riders you follow' : 'Rides and photos from riders you follow', style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              key: const Key('feed_hub_open'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => FeedScreen.open(context, tab: first),
              icon: const Icon(Icons.dynamic_feed_rounded),
              label: const Text('Open feed'),
            ),
            if (FeedService.communityOn)
              OutlinedButton.icon(
                key: const Key('feed_hub_trips'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => FeedScreen.open(context, tab: FeedTab.trips),
                icon: const Icon(Icons.event_rounded),
                label: const Text('Upcoming trips'),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// Explore (Bold and Calm): one row into Upcoming trips (community and operator trips).
class FeedExploreTripsRow extends StatelessWidget {
  const FeedExploreTripsRow({super.key, this.bold = true, this.top = Space.s16});
  final bool bold;
  final double top;
  @override
  Widget build(BuildContext context) {
    if (!FeedService.communityOn) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: DsCard(
        key: const Key('feed_explore_trips'),
        radius: bold ? Radii.xl : Radii.lg,
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        onTap: () => FeedScreen.open(context, tab: FeedTab.trips),
        semanticsLabel: 'Upcoming trips: community rides and operator trips. Open',
        child: Row(children: [
          Icon(Icons.event_rounded, color: AppTheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Upcoming trips', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
              Text('Community rides and operator trips, by date', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
      ),
    );
  }
}

/// Ride report: "Post this ride" (route with its ends and private places cut, then the rider's words and photos).
class PostThisRideCard extends StatelessWidget {
  const PostThisRideCard({super.key, required this.track, this.title = '', this.durationMin});
  final List<(double, double)> track;
  final String title;
  final int? durationMin;
  @override
  Widget build(BuildContext context) {
    if (!FeedService.riderOn || track.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.s12),
      child: DsCard(
        key: const Key('post_this_ride'),
        onTap: () => RiderPostComposer.open(context, ride: RidePostInput(track: track, title: title, durationMin: durationMin)),
        semanticsLabel: 'Post this ride to your followers. Start and end are hidden. Open',
        child: Row(children: [
          Icon(Icons.dynamic_feed_rounded, color: AppTheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Post this ride', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
              Text('To followers and friends. Start and end hidden.', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
      ),
    );
  }
}

/// Club page: the community's posts and Follow (one row; the page itself is CommunityPostsScreen).
class CommunityPostsRow extends StatelessWidget {
  const CommunityPostsRow({super.key, required this.crewId, required this.crewName, this.top = Space.s12});
  final String crewId;
  final String crewName;
  final double top;
  @override
  Widget build(BuildContext context) {
    if (!FeedService.communityOn) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: DsCard(
        key: const Key('community_posts_row'),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        onTap: () => CommunityPostsScreen.open(context, crewId, crewName),
        semanticsLabel: 'Posts and follow $crewName. Open',
        child: Row(children: [
          Icon(Icons.campaign_outlined, color: AppTheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Posts', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
              Text('Trips, updates and photos. Follow to get them.', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
      ),
    );
  }
}

/// Settings → Notifications: "Community notices" row.
class CommunityNoticesRow extends StatelessWidget {
  const CommunityNoticesRow({super.key});
  @override
  Widget build(BuildContext context) {
    if (!FeedService.communityOn) return const SizedBox.shrink();
    return ListTile(
      key: const Key('settings_community_notices'),
      minTileHeight: 56,
      leading: Icon(Icons.groups_outlined, color: AppTheme.primary),
      title: const Text('Community notices'),
      subtitle: const Text('How many a day, per community. Safety alerts are never muted.'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => CommunityNoticesScreen.open(context),
    );
  }
}
