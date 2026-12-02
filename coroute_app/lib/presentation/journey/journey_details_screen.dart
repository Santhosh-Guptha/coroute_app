import 'package:flutter/material.dart';

import '../../data/models/timeline_event_model.dart';
import '../../domain/journey/journey_insights.dart';
import 'journey_data.dart';
import 'journey_palette.dart';
import 'journey_stops_screen.dart';
import 'journey_story_screen.dart';

/// Unified journey details screen (U3): combines "Route & stops" and "Story" as two tabs
/// so riders never bounce between two screens for stops & chapters.
class JourneyDetailsScreen extends StatelessWidget {
  final String title;
  final JourneyData data;
  final List<TimelineEventModel> events;
  final VoidCallback? onPlay;
  final StoryFilter initialFilter;
  final String finishPlace;
  final String finishLine;
  final int finishMs;
  final void Function(TimelineEventModel e)? onShowOnMap;
  final int initialTab;

  const JourneyDetailsScreen({
    super.key,
    required this.title,
    required this.data,
    required this.events,
    this.onPlay,
    this.initialFilter = StoryFilter.all,
    this.finishPlace = '',
    this.finishLine = '',
    this.finishMs = 0,
    this.onShowOnMap,
    this.initialTab = 0,
  });

  static Future<void> open(BuildContext context, JourneyDetailsScreen screen) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Theme(data: JP.theme(context), child: screen),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        backgroundColor: JP.bg,
        appBar: AppBar(
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          bottom: TabBar(
            labelColor: JP.action,
            unselectedLabelColor: JP.muted,
            indicatorColor: JP.action,
            tabs: const [
              Tab(text: 'Route & stops'),
              Tab(text: 'Story'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            JourneyStopsScreen(
              title: title,
              data: data,
              onPlay: onPlay,
              embedded: true,
            ),
            JourneyStoryScreen(
              title: title,
              events: events,
              lat: data.lat,
              lng: data.lng,
              sunriseMs: data.sunriseMs,
              initialFilter: initialFilter,
              finishPlace: finishPlace,
              finishLine: finishLine,
              finishMs: finishMs,
              onShowOnMap: onShowOnMap,
              embedded: true,
            ),
          ],
        ),
      ),
    );
  }
}
