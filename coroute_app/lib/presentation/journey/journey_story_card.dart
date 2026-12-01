import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/journey/journey_insights.dart';
import '../report/ride_share_card.dart';
import 'journey_palette.dart';

/// v3.65 ride journey: what the 9:16 journey story card adds to [RideShareData].
/// Privacy as the other cards: the start place is never printed (only "start"), the sketch is the
/// privacy-trimmed one from [RideShareData.sketch].
class JourneyShare {
  /// "NIGHT RIDE" (the kicker without the rider count).
  final String kind;
  final String startTime;
  final String endTime;

  /// "5 h 48" on the road; empty when unknown.
  final String onRoad;
  final int? avgKmh;

  /// Two lines, e.g. "Into the sunrise,\nfive of us."
  final String tagline;
  final List<String> initials;

  /// Where the line colour changes along the route (fraction, phase).
  final List<(double, DayPhase)> phases;

  const JourneyShare({
    required this.kind,
    this.startTime = '',
    this.endTime = '',
    this.onRoad = '',
    this.avgKmh,
    required this.tagline,
    this.initials = const [],
    this.phases = const [],
  });
}

/// The 9:16 story card (design artboard "ShareStory"), captured to a 1080 x 1920 PNG.
class JourneyStoryCard extends StatelessWidget {
  final RideShareData data;
  final JourneyShare journey;
  const JourneyStoryCard({super.key, required this.data, required this.journey});

  @override
  Widget build(BuildContext context) {
    const baseW = 360.0, baseH = 640.0;
    final to = data.to.trim();
    final stats = <(String, String)>[
      if (journey.onRoad.isNotEmpty) (journey.onRoad, 'on the road'),
      if (journey.avgKmh != null && journey.avgKmh! > 0) ('${journey.avgKmh}', 'km/h avg'),
      ('${data.stops}', data.stops == 1 ? 'stop' : 'stops'),
    ];
    return AspectRatio(
      aspectRatio: 9 / 16,
      child: FittedBox(
        child: SizedBox(
          width: baseW,
          height: baseH,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [ShareCardPalette.journeyStoryTop, JPShare.bg, JPShare.bgDeep]),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('CoRoute', style: JPShare.bodyStrong.copyWith(fontSize: 16, color: JPShare.text)),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: JPShare.amber, borderRadius: BorderRadius.circular(12)),
                    child: Text(journey.kind, style: JPShare.bodyStrong.copyWith(fontSize: 11, color: JPShare.onAccent, letterSpacing: 1.1)),
                  ),
                ]),
                const SizedBox(height: 14),
                Expanded(
                  child: Stack(children: [
                    Positioned.fill(
                      child: CustomPaint(painter: JourneySketchPainter(points: data.sketch, breaks: data.sketchBreaks, phases: journey.phases)),
                    ),
                    if (journey.startTime.isNotEmpty)
                      Positioned(left: 0, top: 0, child: _tag('${journey.startTime} · start', JPShare.night)),
                    if (journey.endTime.isNotEmpty)
                      Positioned(right: 0, bottom: 0, child: _tag('${journey.endTime}${to.isEmpty ? '' : ' · $to'}', JPShare.gold)),
                  ]),
                ),
                const SizedBox(height: 16),
                if (data.hasDistance)
                  Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Text('${(data.distanceM / 1000).round()}', style: JPShare.bigNumber.copyWith(fontSize: 64)),
                    const SizedBox(width: 8),
                    Flexible(child: Text(to.isEmpty ? 'km' : 'km to $to', maxLines: 1, overflow: TextOverflow.ellipsis, style: JPShare.h2.copyWith(color: JPShare.muted))),
                  ]),
                const SizedBox(height: 8),
                Text(journey.tagline, style: JPShare.title.copyWith(fontSize: 24, color: JPShare.amber)),
                const SizedBox(height: 18),
                Row(children: [
                  for (final s in stats)
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.$1, style: JPShare.bigNumber.copyWith(fontSize: 24)),
                        Text(s.$2, style: JPShare.caption.copyWith(fontSize: 12)),
                      ]),
                    ),
                ]),
                const SizedBox(height: 18),
                if (journey.initials.isNotEmpty)
                  SizedBox(
                    height: 34,
                    child: Stack(children: [
                      for (var i = 0; i < journey.initials.length && i < 6; i++)
                        Positioned(
                          left: i * 24.0,
                          child: Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: JPShare.card2, shape: BoxShape.circle, border: Border.all(color: JPShare.bg, width: 2)),
                            child: Text(journey.initials[i], style: JPShare.bodyStrong.copyWith(fontSize: 11)),
                          ),
                        ),
                    ]),
                  ),
                const SizedBox(height: 10),
                Text(data.dateText, style: JPShare.caption.copyWith(fontSize: 12, fontFamily: AppTheme.fontFamily)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: JPShare.bgDeep.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(10), border: Border.all(color: JPShare.border)),
        child: Text(text, style: JPShare.caption.copyWith(fontSize: 11, color: c, fontWeight: FontWeight.w700)),
      );
}

/// The route sketch with the time-of-day colours (night blue → amber → gold) along it.
class JourneySketchPainter extends CustomPainter {
  final List<LatLng> points;
  final Set<int> breaks;
  final List<(double, DayPhase)> phases;
  JourneySketchPainter({required this.points, this.breaks = const {}, this.phases = const []});

  @override
  void paint(Canvas canvas, Size size) {
    final pts = RouteSketchPainter.project(points, size, pad: 18);
    if (pts.length < 2) return;
    final kept = RouteSketchPainter.keptIndices(points.length);
    final colors = <Color>[], stops = <double>[];
    for (var i = 0; i < phases.length; i++) {
      final (f, p) = phases[i];
      // Hard-ish change at each boundary: end the previous colour just before it.
      if (i > 0) {
        colors.add(JPShare.route(phases[i - 1].$2));
        stops.add((f - 0.001).clamp(0.0, 1.0));
      }
      colors.add(JPShare.route(p));
      stops.add(f.clamp(0.0, 1.0));
    }
    if (colors.length < 2) {
      final c = colors.isEmpty ? JPShare.gold : colors.first;
      colors
        ..clear()
        ..addAll([c, c]);
      stops
        ..clear()
        ..addAll([0, 1]);
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Colour each drawn segment by its place along the route.
    Color at(double f) {
      for (var i = stops.length - 1; i >= 0; i--) {
        if (f >= stops[i]) return colors[i];
      }
      return colors.first;
    }

    for (var i = 1; i < pts.length; i++) {
      final from = i < kept.length ? kept[i - 1] : 0, to = i < kept.length ? kept[i] : 0;
      if (breaks.isNotEmpty && breaks.any((b) => b > from && b <= to)) continue;
      paint.color = at(i / (pts.length - 1));
      canvas.drawLine(pts[i - 1], pts[i], paint);
    }
    canvas.drawCircle(pts.first, 7, Paint()..color = JPShare.bgDeep);
    canvas.drawCircle(pts.first, 5, Paint()..color = colors.first);
    canvas.drawCircle(pts.last, 7, Paint()..color = JPShare.bgDeep);
    canvas.drawCircle(pts.last, 5, Paint()..color = JPShare.gold);
  }

  @override
  bool shouldRepaint(JourneySketchPainter old) => !identical(old.points, points) || !identical(old.phases, phases) || !identical(old.breaks, breaks);
}
