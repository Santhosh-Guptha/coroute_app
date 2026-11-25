import 'package:flutter/material.dart';

import '../../core/ui/ui.dart';
import '../../domain/journey/journey_insights.dart';
import '../widgets/person.dart';
import 'journey_palette.dart';

/// v3.65 ride journey, "The crew" (design artboard "Riders"): every rider's ride in their colour,
/// distance bar, riding time, average, honours, and an honest note where tracking had gaps.
class JourneyCrewScreen extends StatelessWidget {
  final String title;
  final String groupId;
  final List<CrewCard> crew;
  final Map<String, Color> colors;
  final String? myId;
  final int speedLimitKmh;

  /// My own day for my card: (time, text) lines (start, waits), shortest first few.
  final List<(String, String)> myLines;
  final VoidCallback? onReplay;

  const JourneyCrewScreen({
    super.key,
    required this.title,
    this.groupId = '',
    required this.crew,
    this.colors = const {},
    this.myId,
    this.speedLimitKmh = 0,
    this.myLines = const [],
    this.onReplay,
  });

  static Future<void> open(BuildContext context, JourneyCrewScreen screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Theme(data: JP.theme(context), child: screen)));

  @override
  Widget build(BuildContext context) {
    final total = crew.fold<double>(0, (a, c) => a + c.distanceKm);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: JP.bg,
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 24 + bottom),
            children: [
              Semantics(header: true, child: Text('The crew', style: JP.title)),
              const SizedBox(height: 16),
              Row(children: [
                _stat('${crew.length}', crew.length == 1 ? 'rider' : 'riders'),
                if (total > 0) _stat('${total.round()}', 'km together'),
                if (speedLimitKmh > 0) _stat('$speedLimitKmh', 'km/h group limit'),
              ]),
              const SizedBox(height: 22),
              Text("EVERYONE'S RIDE", style: JP.overline),
              const SizedBox(height: 10),
              for (final c in crew) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(c)),
              const SizedBox(height: 4),
              Text("Distances and times come from each rider's recorded route.", style: JP.caption),
              if (onReplay != null) ...[
                const SizedBox(height: 18),
                DsButton(label: "Replay everyone's ride", icon: Icons.play_arrow_rounded, onPressed: onReplay),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stat(String v, String l) => Expanded(
        child: Semantics(
          label: '$v $l',
          child: ExcludeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v, style: JP.bigNumber.copyWith(fontSize: 28)),
              const SizedBox(height: 2),
              Text(l, style: JP.caption),
            ]),
          ),
        ),
      );

  Widget _card(CrewCard c) {
    final color = colors[c.userId] ?? JP.teal;
    final you = c.userId == myId;
    final dur = c.movingMs > 0 ? formatDuration(Duration(milliseconds: c.movingMs)) : '';
    final line = [
      if (dur.isNotEmpty) c.note == CrewNote.notRecorded ? 'riding $dur recorded' : 'riding $dur',
      if (c.avgKmh != null) '${c.avgKmh!.round()} km/h avg',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: JP.cardBox(borderColor: you ? color : null),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          groupId.isEmpty
              ? DsAvatar(initialsOf(c.name), size: 40, ringColor: color)
              : GroupRiderAvatar(groupId: groupId, userId: c.userId, name: c.name, size: 30, ringColor: color, overLiveRide: false, tappable: false),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: c.name, style: JP.bodyStrong),
                  if (you) TextSpan(text: '  (you)', style: JP.caption),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (line.isNotEmpty) Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.caption),
            ]),
          ),
          if (c.distanceKm > 0)
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${c.distanceKm.round()}', style: JP.bigNumber.copyWith(fontSize: 24, color: color.computeLuminance() > 0.18 ? color : JP.text)),
              Text('km', style: JP.caption),
            ]),
        ]),
        const SizedBox(height: 10),
        Semantics(
          label: '${(c.fraction * 100).round()} percent of the longest ride',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: c.fraction, minHeight: 6, backgroundColor: JP.card2, color: color),
          ),
        ),
        if (c.honours.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final h in c.honours)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: JP.goldSoft, borderRadius: BorderRadius.circular(12)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.emoji_events_rounded, size: 14, color: JP.goldText),
                  const SizedBox(width: 4),
                  Text(h, style: JP.bodyStrong.copyWith(fontSize: 12, color: JP.goldText)),
                ]),
              ),
          ]),
        ],
        if (you && myLines.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final (t, text) in myLines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 48, child: Text(t, style: JP.caption.copyWith(color: JP.text, fontWeight: FontWeight.w700))),
                Expanded(child: Text(text, style: JP.caption)),
              ]),
            ),
        ],
        if (c.note != CrewNote.none) ...[
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline_rounded, size: 18, color: JP.amber),
            const SizedBox(width: 8),
            Expanded(child: Text(c.noteText, style: JP.caption.copyWith(color: JP.amber))),
          ]),
        ],
      ]),
    );
  }
}
