import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/map_tiles.dart';
import '../../domain/journey/journey_insights.dart';
import 'journey_data.dart';
import 'journey_palette.dart';

/// v3.65 ride journey: the rider's real route on the app's map tiles (light or dark, v3.57.6), coloured by
/// the time of day of each fix (night blue → sunrise amber → day gold), with the start and finish
/// and, optionally, the numbered stops (de-overlapped at the current zoom).
class JourneyMap extends StatelessWidget {
  final JourneyData data;
  final bool interactive;
  final List<JourneyStop> stops;
  final int? selectedStop;
  final ValueChanged<JourneyStop>? onStopTap;
  final MapController? controller;
  final EdgeInsets fitPadding;

  const JourneyMap({
    super.key,
    required this.data,
    this.interactive = false,
    this.stops = const [],
    this.selectedStop,
    this.onStopTap,
    this.controller,
    this.fitPadding = const EdgeInsets.fromLTRB(36, 56, 36, 56),
  });

  /// Colours for one recorded piece, sampled along its fixes (at most [samples]), for a gradient.
  static (List<Color>, List<double>) gradientOf(List<JourneyPoint> piece, double? lat, double? lng, {int samples = 16}) {
    if (piece.length < 2) return (const [], const []);
    final n = piece.length;
    final k = n < samples ? n : samples;
    final colors = <Color>[], stops = <double>[];
    for (var i = 0; i < k; i++) {
      final idx = k == 1 ? 0 : (i * (n - 1) / (k - 1)).round();
      colors.add(JP.route(JourneyRules.phaseAt(piece[idx].ts, lat, lng)));
      stops.add(k == 1 ? 0 : i / (k - 1));
    }
    return (colors, stops);
  }

  @override
  Widget build(BuildContext context) {
    final pts = [for (final p in data.route) for (final q in p) LatLng(q.lat, q.lng)];
    final fitPts = [...pts, for (final s in stops) LatLng(s.lat, s.lng)];
    if (fitPts.isEmpty) return ColoredBox(color: JP.bgDeep);
    final first = pts.isNotEmpty ? pts.first : fitPts.first;
    final last = pts.isNotEmpty ? pts.last : fitPts.last;
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        backgroundColor: JP.bgDeep,
        initialCameraFit: fitPts.length >= 2
            ? CameraFit.coordinates(coordinates: fitPts, padding: fitPadding, maxZoom: 15)
            : null,
        initialCenter: first,
        initialZoom: 13,
        interactionOptions: InteractionOptions(flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none),
      ),
      children: [
        appTileLayer(pastTrip: true),
        // v3.57.6: the theme's own tiles, only lightly toned so the route stands out (no forced dark map).
        IgnorePointer(child: SizedBox.expand(child: ColoredBox(color: JP.bg.withValues(alpha: AppTheme.isLight ? 0.12 : 0.30)))),
        // Halo under the route so night blue and day gold both read on light and dark tiles.
        PolylineLayer(polylines: [
          for (final piece in data.route)
            if (piece.length >= 2)
              Polyline(points: [for (final q in piece) LatLng(q.lat, q.lng)], strokeWidth: 9, color: JP.mapHalo),
        ]),
        PolylineLayer(polylines: [
          for (final piece in data.route)
            if (piece.length >= 2)
              () {
                final (colors, cs) = gradientOf(piece, data.lat, data.lng);
                return Polyline(
                  points: [for (final q in piece) LatLng(q.lat, q.lng)],
                  strokeWidth: 5,
                  color: colors.first,
                  gradientColors: colors.length >= 2 ? colors : null,
                  colorsStop: colors.length >= 2 ? cs : null,
                  borderStrokeWidth: 1,
                  borderColor: Colors.white.withValues(alpha: 0.35),
                );
              }(),
        ]),
        if (pts.length >= 2)
          MarkerLayer(markers: [
            Marker(point: first, width: 22, height: 22, child: _End(color: JP.route(data.startPhase), label: 'Start')),
            Marker(point: last, width: 22, height: 22, child: _End(color: JP.gold, label: 'Finish', finish: true)),
          ]),
        if (stops.isNotEmpty) NumberedStopsLayer(stops: stops, selected: selectedStop, onTap: onStopTap),
      ],
    );
  }
}

class _End extends StatelessWidget {
  final Color color;
  final String label;
  final bool finish;
  const _End({required this.color, required this.label, this.finish = false});

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        child: Container(
          decoration: BoxDecoration(
            color: finish ? color : Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: finish ? Colors.white : color, width: 4),
            boxShadow: [BoxShadow(color: JP.mapHalo, blurRadius: 3)],
          ),
        ),
      );
}

/// Numbered stop markers (1..n) that never pile up: markers closer than [minDist] px at the
/// current zoom join one marker ("3-5"); zooming in splits them again. Rebuilt on every camera move.
class NumberedStopsLayer extends StatelessWidget {
  final List<JourneyStop> stops;
  final int? selected;
  final ValueChanged<JourneyStop>? onTap;
  final double minDist;
  const NumberedStopsLayer({super.key, required this.stops, this.selected, this.onTap, this.minDist = 36});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final offs = [for (final s in stops) camera.getOffsetFromOrigin(LatLng(s.lat, s.lng))];
    final clusters = MarkerClusters.of([for (final o in offs) (o.dx, o.dy)], minDist);
    return MarkerLayer(markers: [
      for (final c in clusters)
        () {
          final members = [for (final i in c.members) stops[i]];
          final lat = members.map((s) => s.lat).reduce((a, b) => a + b) / members.length;
          final lng = members.map((s) => s.lng).reduce((a, b) => a + b) / members.length;
          final label = MarkerClusters.label([for (final s in members) s.number]);
          final isSel = members.any((s) => s.number == selected);
          final w = label.length <= 2 ? 44.0 : 44.0 + (label.length - 2) * 8.0;
          return Marker(
            point: LatLng(lat, lng),
            width: w,
            height: 44,
            child: Semantics(
              button: onTap != null,
              label: members.length == 1 ? 'Stop ${members.first.number}${members.first.place.isEmpty ? '' : ', ${members.first.place}'}' : 'Stops $label',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap == null ? null : () => onTap!(members.first),
                child: Center(
                  child: Container(
                    height: 30,
                    constraints: const BoxConstraints(minWidth: 30),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSel ? JP.action : JP.card,
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: JP.action, width: 2),
                      boxShadow: const [BoxShadow(color: AppScrims.shadow20, blurRadius: 4, offset: Offset(0, 1))],
                    ),
                    child: Text(label, style: JP.bodyStrong.copyWith(fontSize: 13, color: isSel ? JP.onAction : JP.action)),
                  ),
                ),
              ),
            ),
          );
        }(),
    ]);
  }
}
