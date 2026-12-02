import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/ui/ui.dart';
import '../../data/models/timeline_event_model.dart';
import '../../domain/journey/journey_insights.dart';
import '../../domain/timeline/timeline_text.dart';
import 'journey_palette.dart';

/// v3.65 ride journey, "The ride story" (design artboard "Story"): the timeline told as chapters by
/// time of day (under the stars, first light, on the road, into the evening) with a sky strip down
/// the side. Longer stops are moment cards, small events quiet one-liners, alerts grouped as Safety,
/// and a finish card. Filter chips: All, Stops, Crew, Safety.
class JourneyStoryScreen extends StatefulWidget {
  final String title;
  final List<TimelineEventModel> events;
  final double? lat;
  final double? lng;
  final int? sunriseMs;
  final StoryFilter initialFilter;

  /// Finish line: "205 km and 5 h 48 min after leaving Madhapur" (empty: no finish card text).
  final String finishPlace;
  final String finishLine;
  final int finishMs;
  final void Function(TimelineEventModel e)? onShowOnMap;

  /// Shown on a stop's moment card when place reviews are on.
  final void Function(TimelineEventModel e)? onRatePlace;
  final bool embedded;

  const JourneyStoryScreen({
    super.key,
    required this.title,
    required this.events,
    this.lat,
    this.lng,
    this.sunriseMs,
    this.initialFilter = StoryFilter.all,
    this.finishPlace = '',
    this.finishLine = '',
    this.finishMs = 0,
    this.onShowOnMap,
    this.onRatePlace,
    this.embedded = false,
  });

  static Future<void> open(BuildContext context, JourneyStoryScreen screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Theme(data: JP.theme(context), child: screen)));

  /// Stops at least this long get a moment card; shorter ones a one-liner.
  static const int momentMs = 10 * 60000;

  @override
  State<JourneyStoryScreen> createState() => _JourneyStoryScreenState();
}

/// One line of the story: a real timeline entry, or the sunrise.
class _Item {
  final TimelineEventModel? e;
  final int ts;
  final StoryKind kind;
  const _Item(this.e, this.ts, this.kind);
}

class _JourneyStoryScreenState extends State<JourneyStoryScreen> {
  late StoryFilter _filter = widget.initialFilter;
  final DateFormat _hm = DateFormat('HH:mm');

  String _t(int ms) => _hm.format(DateTime.fromMillisecondsSinceEpoch(ms));
  String _dur(int ms) => formatDuration(Duration(milliseconds: ms));

  @override
  Widget build(BuildContext context) {
    final items = <_Item>[
      for (final e in widget.events)
        if (e.type != 'TRIP_ENDED' && e.type != 'DESTINATION_ALL_REACHED') _Item(e, e.startedAt, JourneyStory.kindOf(e.type)),
      if (widget.sunriseMs != null) _Item(null, widget.sunriseMs!, StoryKind.milestone),
    ].where((i) => JourneyStory.shows(_filter, i.kind)).toList();
    final chapters = JourneyStory.chapters<_Item>(items, (i) => i.ts, lat: widget.lat, lng: widget.lng);
    final first = widget.events.isEmpty ? 0 : widget.events.map((e) => e.startedAt).reduce((a, b) => a < b ? a : b);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final body = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 24 + bottom),
            children: [
              if (first > 0)
                Text([DateFormat('EEE d MMM').format(DateTime.fromMillisecondsSinceEpoch(first)), if (widget.finishMs > first) '${_t(first)} to ${_t(widget.finishMs)}'].join(' · '), style: JP.caption),
              const SizedBox(height: 4),
              Semantics(header: true, child: Text('The ride story', style: JP.title)),
              const SizedBox(height: 14),
              _filters(),
              const SizedBox(height: 18),
              if (chapters.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(_filter == StoryFilter.safety ? 'No safety alerts on this ride.' : 'Nothing to show here.', style: JP.body, textAlign: TextAlign.center),
                ),
              for (final c in chapters) _chapter(c),
              if (_filter == StoryFilter.all || _filter == StoryFilter.stops) _finish(),
            ],
          ),
        ),
      );
    if (widget.embedded) return body;
    return Scaffold(
      backgroundColor: JP.bg,
      appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: body,
    );
  }

  Widget _filters() {
    const labels = {StoryFilter.all: 'All', StoryFilter.stops: 'Stops', StoryFilter.crew: 'Crew', StoryFilter.safety: 'Safety'};
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final f in StoryFilter.values)
        ChoiceChip(
          label: Text(labels[f]!),
          selected: _filter == f,
          onSelected: (_) => setState(() => _filter = f),
          showCheckmark: false,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          selectedColor: JP.action,
          backgroundColor: JP.card,
          side: BorderSide(color: _filter == f ? JP.action : JP.border),
          labelStyle: JP.bodyStrong.copyWith(fontSize: 14, color: _filter == f ? JP.onAction : JP.text),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
    ]);
  }

  Widget _chapter(StoryChapter<_Item> c) {
    final sky = JP.route(c.phase);
    final children = <Widget>[];
    final safety = c.items.where((i) => i.kind == StoryKind.safety).toList();
    var safetyShown = false;
    for (final it in c.items) {
      if (it.kind == StoryKind.safety) {
        if (!safetyShown) {
          children.add(_safetyGroup(safety));
          safetyShown = true;
        }
        continue;
      }
      children.add(_item(it));
    }
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The sky strip: the chapter's light.
        Container(
          width: 6,
          margin: const EdgeInsets.only(right: 14, bottom: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [sky, sky.withValues(alpha: 0.35)]),
          ),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              header: true,
              child: Text('CHAPTER ${c.number} · ${c.title.toUpperCase()}', style: JP.overline.copyWith(color: JP.phaseText(c.phase))),
            ),
            const SizedBox(height: 10),
            ...children,
            const SizedBox(height: 14),
          ]),
        ),
      ]),
    );
  }

  Widget _item(_Item it) {
    final e = it.e;
    if (e == null) {
      return _moment(icon: Icons.wb_twilight_rounded, color: JP.amber, kicker: 'Moment', title: 'Sunrise on the road', sub: 'About ${_t(it.ts)}');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (e.type == 'TRIP_STARTED') {
      return _moment(icon: Icons.play_arrow_rounded, color: JP.night, kicker: '${_t(e.startedAt)} · Start', title: TimelineText.title(e, nowMs: now), sub: e.placeName);
    }
    if (e.type == 'STOPPED' && e.durationMs >= JourneyStoryScreen.momentMs) {
      final end = e.endedAt ?? (e.startedAt + e.durationMs);
      final reason = e.dataString('reason');
      return _moment(
        icon: Icons.local_cafe_rounded,
        color: JP.teal,
        kicker: '${_t(e.startedAt)} · ${e.userName.isEmpty ? 'Stop' : e.userName}',
        title: e.placeName.isEmpty ? '${_dur(e.durationMs)} stop' : '${_dur(e.durationMs)} at ${e.placeName}',
        sub: ['${_t(e.startedAt)} to ${_t(end)}', if (reason.isNotEmpty) TimelineText.reason(reason)].join(' · '),
        actions: [
          if (widget.onRatePlace != null && e.placeName.isNotEmpty) ('Rate this place', () => widget.onRatePlace!(e)),
          if (widget.onShowOnMap != null && e.hasPlace) ('Show on map', () => widget.onShowOnMap!(e)),
        ],
      );
    }
    return _quiet(e, now);
  }

  Widget _moment({required IconData icon, required Color color, required String kicker, required String title, String sub = '', List<(String, VoidCallback)> actions = const []}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: JP.cardBox(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(kicker, style: JP.caption.copyWith(fontSize: 12)),
                Text(title, style: JP.bodyStrong),
                if (sub.isNotEmpty) Text(sub, style: JP.caption),
              ]),
            ),
          ]),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (label, onTap) in actions)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: JP.link, minimumSize: const Size(JP.tap, JP.tap)),
                  onPressed: onTap,
                  child: Text(label, style: JP.bodyStrong.copyWith(color: JP.link, fontSize: 14)),
                ),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _quiet(TimelineEventModel e, int now) {
    final line = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 48, child: Text(_t(e.startedAt), style: JP.caption.copyWith(color: JP.text, fontWeight: FontWeight.w700))),
        Expanded(child: Text(TimelineText.title(e, nowMs: now), style: JP.caption)),
        if (widget.onShowOnMap != null && e.hasPlace) Icon(Icons.map_outlined, size: 16, color: JP.muted),
      ]),
    );
    if (widget.onShowOnMap == null || !e.hasPlace) return line;
    return Semantics(
      button: true,
      hint: 'Show on map',
      child: InkWell(
        onTap: () => widget.onShowOnMap!(e),
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: JP.tap), child: Align(alignment: Alignment.centerLeft, child: line)),
      ),
    );
  }

  Widget _safetyGroup(List<_Item> items) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final sos = items.where((i) => i.e?.type == 'SOS').length;
    final title = sos > 0 ? '$sos SOS ${sos == 1 ? 'alert' : 'alerts'}' : '${items.length} safety ${items.length == 1 ? 'alert' : 'alerts'}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: JP.cardBox(borderColor: JP.rose.withValues(alpha: 0.5)),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: _filter == StoryFilter.safety,
            leading: Icon(Icons.shield_rounded, color: JP.rose),
            iconColor: JP.text,
            collapsedIconColor: JP.muted,
            title: Text(title, style: JP.bodyStrong),
            subtitle: Text('Who raised them, when, and how each was closed', style: JP.caption),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            children: [
              for (final i in items)
                if (i.e != null) _quiet(i.e!, now),
            ],
          ),
        ),
      ),
    );
  }

  Widget _finish() {
    if (widget.finishMs <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: JP.cardBox(color: JP.goldSoft, borderColor: JP.gold.withValues(alpha: 0.6)),
      child: Row(children: [
        Icon(Icons.sports_score_rounded, color: JP.goldText, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_t(widget.finishMs)} · Finish', style: JP.caption.copyWith(fontSize: 12)),
            Text(widget.finishPlace.isEmpty ? 'Finished' : widget.finishPlace, style: JP.bodyStrong),
            if (widget.finishLine.isNotEmpty) Text(widget.finishLine, style: JP.caption),
          ]),
        ),
      ]),
    );
  }
}
