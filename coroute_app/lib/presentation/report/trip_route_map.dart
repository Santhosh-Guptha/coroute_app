import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/map_tiles.dart';
import '../../core/ui/ui.dart';
import '../../data/models/timeline_event_model.dart';
import '../../data/models/trip_plan_model.dart';
import '../../domain/journey/journey_colors.dart';
import '../../domain/journey/journey_insights.dart';
import '../../domain/ride/bike_markers.dart';
import '../../domain/tracking/replay_math.dart';
import '../journey/journey_map.dart' show NumberedStopsLayer;
import '../rider/widgets/bike_rider_marker.dart';

/// The map of a finished trip: every rider's route in their own colour, where
/// each rider started and finished, every place they waited (with how long),
/// the planned stops, the planned route, where riders left the route, and the
/// destination.
///
/// With [timeMs] set it becomes the replay map: routes fade, each rider gets
/// a bright 10-minute tail and a marker where they were at that moment.
///
/// [highlightEvent] / [highlightTs] mark one timeline moment in place: the
/// camera moves there once and the place gets a ring that settles once (no
/// looping animation). Without a place, [highlightTs] shows where every rider
/// was at that moment.
class TripRouteMap extends StatefulWidget {
  final List<ReplayTrack> tracks;
  final Map<String, Color> colors;
  final TripPlan? plan;

  /// STOPPED timeline entries (with a place) to show as waiting points.
  final List<TimelineEventModel> stops;

  /// OFF_ROUTE timeline entries (with a place) to show as deviation markers.
  final List<TimelineEventModel> deviations;

  /// The planned route as a line: a faint dashed layer under the ridden routes,
  /// labelled "Planned" in the key. Never drawn as a ridden route (pass null to hide it).
  final List<LatLng>? plannedLine;

  /// Riders to show; null shows everyone.
  final Set<String>? visible;
  final int? timeMs;
  final String? focusUserId;
  final LatLng? pin;

  /// The timeline entry to highlight on the map (moves the camera once).
  final TimelineEventModel? highlightEvent;

  /// The moment to highlight; defaults to the start of [highlightEvent].
  final int? highlightTs;
  final void Function(TimelineEventModel stop)? onStopTap;
  final void Function(TimelineEventModel deviation)? onDeviationTap;
  final void Function(PlanStop stop)? onPlanStopTap;
  final void Function(ReplayTrack track, bool start)? onRiderEndTap;

  /// Shortest wait drawn on the map (shorter ones stay on the timeline).
  final Duration minWait;

  /// 3.55 follow-up: seated pillions (pillion id -> rider id) from the ride snapshot the phone holds
  /// (the tracks carry no pillion links): a pillion riding with their rider is drawn on the rider's
  /// two-up bike, not as a marker of their own ([BikeMarkerPlan.replayBikes]). Empty: one each.
  final Map<String, String> pillionOf;

  /// Waits at least this long are drawn as a long rest.
  final Duration longRest;

  const TripRouteMap({
    super.key,
    required this.tracks,
    required this.colors,
    this.plan,
    this.stops = const [],
    this.deviations = const [],
    this.plannedLine,
    this.visible,
    this.timeMs,
    this.focusUserId,
    this.pin,
    this.highlightEvent,
    this.highlightTs,
    this.onStopTap,
    this.onDeviationTap,
    this.onPlanStopTap,
    this.onRiderEndTap,
    this.minWait = const Duration(minutes: 2),
    this.longRest = RideThresholds.restingAfter,
    this.pillionOf = const {},
  });

  /// "12m", "1h 05m": short enough for a map label.
  static String shortDuration(int ms) {
    final m = (ms / 60000).round();
    if (m < 60) return '${m < 1 ? 1 : m}m';
    return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
  }

  /// Readable text colour on a filled [c].
  static Color onColor(Color c) => Color(JourneyColors.inkOn(c.toARGB32()));

  /// STOPPED entries with a place, of the riders [shown], at least [minWait] long (an open wait counts up to
  /// now), merged into numbered stops; each stop keeps its first entry (for taps / the timeline).
  static List<({JourneyStop stop, TimelineEventModel event})> numberedWaits(
    List<TimelineEventModel> events, {
    required bool Function(String userId) shown,
    Duration minWait = const Duration(minutes: 2),
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final used = [
      for (final e in events)
        if (e.type == 'STOPPED' && e.hasPlace && e.userId != null && shown(e.userId!)) e,
    ];
    final ins = [
      for (final e in used)
        StopIn(userId: e.userId!, lat: e.lat!, lng: e.lng!, startMs: e.startedAt, endMs: e.open ? now : e.startedAt + e.durationMs),
    ];
    final stops = JourneyStops.merge(ins, minMs: minWait.inMilliseconds);
    return [
      for (final st in stops)
        (
          stop: st,
          event: used.firstWhere((e) => e.startedAt == st.startMs && st.riders.contains(e.userId), orElse: () => used.first),
        ),
    ];
  }

  /// The planned route as straight legs: start, the stops that were not
  /// skipped (in order), destination. Empty when fewer than two points.
  static List<LatLng> plannedLineOf(TripPlan? plan) {
    if (plan == null) return const [];
    final pts = <LatLng>[
      if (plan.start != null) LatLng(plan.start!.lat, plan.start!.lng),
      for (final s in plan.stops)
        if (!s.isSkipped) LatLng(s.lat, s.lng),
      if (plan.destination != null) LatLng(plan.destination!.lat, plan.destination!.lng),
    ];
    return pts.length >= 2 ? pts : const [];
  }

  @override
  State<TripRouteMap> createState() => TripRouteMapState();
}

class _Prepared {
  final ReplayTrack track;
  final List<List<LatLng>> pieces;
  final List<List<LatLng>> gaps;
  _Prepared(this.track, this.pieces, this.gaps);
}

class TripRouteMapState extends State<TripRouteMap> {
  /// 3.56 the replay's 3D bikes face the way they rode (the last heading while standing).
  final HeadingHold _headingHold = HeadingHold();

  final MapController _map = MapController();
  List<_Prepared> _prepared = [];
  LatLngBounds? _bounds;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(TripRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Converting the routes is done once, not on every replay frame.
    final changed = !identical(oldWidget.tracks, widget.tracks) || !identical(oldWidget.plan, widget.plan);
    if (changed) _prepare();
    final moved = oldWidget.highlightEvent?.eventId != widget.highlightEvent?.eventId || oldWidget.highlightTs != widget.highlightTs;
    if (moved && (widget.highlightEvent != null || widget.highlightTs != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusHighlight());
    } else if (changed && oldWidget.tracks.isEmpty && widget.tracks.isNotEmpty && widget.pin == null && widget.highlightEvent == null) {
      // Routes arrived after the map was first shown: show the whole trip.
      WidgetsBinding.instance.addPostFrameCallback((_) => showAll());
    }
  }

  void _prepare() {
    _prepared = [
      for (final t in widget.tracks)
        () {
          final s = t.split();
          return _Prepared(
            t,
            [for (final p in s.pieces) [for (final q in p) LatLng(q.lat, q.lng)]],
            [for (final (a, b) in s.gaps) [LatLng(a.lat, a.lng), LatLng(b.lat, b.lng)]],
          );
        }(),
    ];
    final all = <LatLng>[
      for (final p in _prepared) for (final piece in p.pieces) ...piece,
      if (widget.plan?.destination != null) LatLng(widget.plan!.destination!.lat, widget.plan!.destination!.lng),
      if (widget.plan?.start != null) LatLng(widget.plan!.start!.lat, widget.plan!.start!.lng),
      for (final s in widget.plan?.stops ?? const <PlanStop>[]) LatLng(s.lat, s.lng),
    ];
    _bounds = all.length >= 2 ? LatLngBounds.fromPoints(all) : null;
  }

  /// Moves the camera back to the whole trip.
  void showAll() {
    final b = _bounds;
    if (!mounted || b == null) return;
    try {
      _map.fitCamera(CameraFit.bounds(bounds: b, padding: const EdgeInsets.all(48)));
    } catch (_) {
      // The map is not laid out yet; the initial fit covers it.
    }
  }

  int? get _highlightMoment => widget.highlightTs ?? widget.highlightEvent?.startedAt;

  /// Where riders were at the highlighted moment (when the entry has no place).
  List<(_Prepared, ReplayPoint)> _positionsAt(int ts) {
    final out = <(_Prepared, ReplayPoint)>[];
    for (final p in _prepared) {
      if (!_shown(p.track.userId)) continue;
      final userId = widget.highlightEvent?.userId;
      if (userId != null && userId.isNotEmpty && p.track.userId != userId) continue;
      final at = p.track.positionAt(ts);
      if (at != null) out.add((p, at));
    }
    return out;
  }

  void _focusHighlight() {
    if (!mounted) return;
    final e = widget.highlightEvent;
    try {
      if (e != null && e.hasPlace) {
        final zoom = _map.camera.zoom < 14 ? 14.0 : _map.camera.zoom;
        _map.move(LatLng(e.lat!, e.lng!), zoom);
        return;
      }
      final ts = _highlightMoment;
      if (ts == null) return;
      final pts = [for (final (_, at) in _positionsAt(ts)) LatLng(at.lat, at.lng)];
      if (pts.isEmpty) return;
      _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(64), maxZoom: 15));
    } catch (_) {
      // The map is not laid out yet; nothing to move.
    }
  }

  bool _shown(String userId) => widget.visible == null || widget.visible!.contains(userId);
  Color _color(String userId) => widget.colors[userId] ?? AppTheme.accentText;

  @override
  Widget build(BuildContext context) {
    final replay = widget.timeMs != null;
    final focus = widget.focusUserId;
    final shown = _prepared.where((p) => _shown(p.track.userId)).toList();
    final fallback = widget.plan?.destination != null
        ? LatLng(widget.plan!.destination!.lat, widget.plan!.destination!.lng)
        : (widget.plan?.start != null ? LatLng(widget.plan!.start!.lat, widget.plan!.start!.lng) : null);
    final planned = widget.plannedLine;
    final h = widget.highlightEvent;
    final hPoint = h != null && h.hasPlace ? LatLng(h.lat!, h.lng!) : null;
    final hTs = _highlightMoment;
    final hRiders = (!replay && hPoint == null && hTs != null) ? _positionsAt(hTs) : const <(_Prepared, ReplayPoint)>[];
    final initial = widget.pin ?? hPoint;

    return FlutterMap(
      mapController: _map,
      options: MapOptions(
          minZoom: 3.0,
          maxZoom: 19.0,
          cameraConstraint: const CameraConstraint.containLatitude(),
        initialCenter: initial ?? _bounds?.center ?? fallback ?? const LatLng(AppConstants.defaultMapLat, AppConstants.defaultMapLng),
        initialZoom: initial != null ? 15 : (_bounds == null && fallback == null ? 5 : 13),
        initialCameraFit: (initial == null && _bounds != null) ? CameraFit.bounds(bounds: _bounds!, padding: const EdgeInsets.all(48)) : null,
      ),
      children: [
        appTileLayer(pastTrip: true),
        PolylineLayer(polylines: [
          // The plan: only a faint dashed neutral line under the ridden routes (no solid casing,
          // so it can never be mistaken for a route somebody rode).
          if (planned != null && planned.length >= 2)
            Polyline(
              points: planned,
              strokeWidth: 3,
              color: AppTheme.text2.withValues(alpha: 0.55),
              pattern: StrokePattern.dashed(segments: const [10, 12]),
            ),
          // Dark casing under every route so a colour stays visible on any map background.
          for (final p in shown)
            for (final piece in p.pieces)
              Polyline(points: piece, strokeWidth: (p.track.userId == focus ? 7 : 6), color: AppTheme.card.withValues(alpha: replay ? 0.5 : 0.9)),
          for (final p in shown)
            for (final piece in p.pieces)
              Polyline(
                points: piece,
                strokeWidth: p.track.userId == focus ? 5 : 4,
                color: _color(p.track.userId).withOpacity(replay ? (focus == null || p.track.userId == focus ? 0.45 : 0.2) : 1),
              ),
          // Where the phone had no signal: a dotted link, not a ridden line.
          for (final p in shown)
            for (final g in p.gaps)
              Polyline(points: g, strokeWidth: 2.5, color: _color(p.track.userId).withOpacity(0.8), pattern: StrokePattern.dotted()),
          if (replay)
            for (final p in shown)
              Polyline(
                points: [for (final q in p.track.tail(widget.timeMs!)) LatLng(q.lat, q.lng)],
                strokeWidth: p.track.userId == focus ? 7 : 5.5,
                color: _color(p.track.userId),
              ),
        ]),
        _waitLayer(),
        MarkerLayer(markers: [
          ..._planMarkers(),
          ..._deviationMarkers(),
          ..._riderEnds(shown),
          if (widget.pin != null)
            Marker(
              point: widget.pin!,
              width: 36,
              height: 36,
              alignment: Alignment.topCenter,
              child: Semantics(label: 'Selected place', child: Icon(Icons.location_on_rounded, color: AppTheme.warnText, size: 34)),
            ),
          if (replay) ..._riderNow(shown, widget.timeMs!, widget.focusUserId),
          ..._onePerBike(hRiders, null, focusedAll: true),
          if (h != null && hPoint != null) _highlightMarker(h, hPoint),
        ]),
      ],
    );
  }

  List<Marker> _planMarkers() {
    final plan = widget.plan;
    if (plan == null) return const [];
    return [
      for (final s in plan.stops)
        () {
          final kind = StopKind.fromCategory(s.category);
          final Color fill = s.isSkipped ? AppTheme.muted : (s.isVisited ? AppTheme.brand : AppTheme.warnText);
          final status = s.isSkipped ? 'skipped' : (s.isVisited ? 'visited' : 'not visited');
          final name = s.name.isEmpty ? kind.label : s.name;
          return Marker(
            point: LatLng(s.lat, s.lng),
            width: 48,
            height: 48,
            child: Semantics(
              button: widget.onPlanStopTap != null,
              label: 'Planned stop $name, $status',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onPlanStopTap == null ? null : () => widget.onPlanStopTap!(s),
                child: Center(
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: Border.all(color: AppTheme.card, width: 2)),
                          child: Icon(kind.icon, size: 18, color: TripRouteMap.onColor(fill)),
                        ),
                      ),
                      if (s.isVisited)
                        Positioned(
                          right: -4,
                          bottom: -4,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle, border: Border.all(color: AppTheme.brand, width: 1.5)),
                            child: Icon(Icons.check_rounded, size: 12, color: AppTheme.brand),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
          );
        }(),
      if (plan.destination != null)
        Marker(
          point: LatLng(plan.destination!.lat, plan.destination!.lng),
          width: 40,
          height: 40,
          child: Semantics(
            label: plan.destination!.name.isEmpty ? 'Destination' : 'Destination ${plan.destination!.name}',
            excludeSemantics: true,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle, border: Border.all(color: AppTheme.sos, width: 2.5)),
              child: Icon(Icons.sports_score_rounded, color: AppTheme.sos, size: 22),
            ),
          ),
        ),
    ];
  }

  /// Where a rider left the planned route.
  List<Marker> _deviationMarkers() {
    final out = <Marker>[];
    for (final e in widget.deviations) {
      if (e.type != 'OFF_ROUTE' || !e.hasPlace) continue;
      if (e.userId != null && !_shown(e.userId!)) continue;
      out.add(Marker(
        point: LatLng(e.lat!, e.lng!),
        width: 48,
        height: 48,
        child: Semantics(
          button: widget.onDeviationTap != null,
          label: '${e.userName.isEmpty ? 'A rider' : e.userName} went off the route',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onDeviationTap == null ? null : () => widget.onDeviationTap!(e),
            child: Center(
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: Radii.smAll,
                  border: Border.all(color: AppTheme.warnText, width: 2),
                ),
                child: Icon(Icons.wrong_location_rounded, size: 18, color: AppTheme.warnText),
              ),
            ),
          ),
        ),
      ));
    }
    return out;
  }

  /// v3.57.6 Route tab: the riders' waits as numbered stops (1..n by time). Waits of several riders at the
  /// same place and time are one stop ([JourneyStops.merge], the journey's own rule); on screen, stops
  /// closer than a marker's width join one marker ("3-5", [NumberedStopsLayer] / [MarkerClusters]) and
  /// split again when zoomed in. So a group stop never piles up as one pin per rider.
  List<({JourneyStop stop, TimelineEventModel event})> _numberedWaits() =>
      TripRouteMap.numberedWaits(widget.stops, shown: _shown, minWait: widget.minWait);

  Widget _waitLayer() {
    final waits = _numberedWaits();
    if (waits.isEmpty) return const SizedBox.shrink();
    final byNumber = {for (final w in waits) w.stop.number: w.event};
    return NumberedStopsLayer(
      stops: [for (final w in waits) w.stop],
      onTap: widget.onStopTap == null ? null : (s) => widget.onStopTap!(byNumber[s.number]!),
    );
  }

  /// Each rider's own start (filled dot) and finish (flag) in their colour.
  List<Marker> _riderEnds(List<_Prepared> shown) {
    final out = <Marker>[];
    for (final p in shown) {
      final pts = p.track.points;
      if (pts.length < 2) continue;
      final c = _color(p.track.userId);
      final first = pts.first, last = pts.last;
      final name = p.track.name.isEmpty ? 'A rider' : p.track.name;
      out.add(Marker(
        point: LatLng(first.lat, first.lng),
        width: 40,
        height: 40,
        child: Semantics(
          button: widget.onRiderEndTap != null,
          label: '$name started',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onRiderEndTap == null ? null : () => widget.onRiderEndTap!(p.track, true),
            child: Center(
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: AppTheme.card, width: 2.5)),
                child: Icon(Icons.play_arrow_rounded, size: 14, color: TripRouteMap.onColor(c)),
              ),
            ),
          ),
        ),
      ));
      out.add(Marker(
        point: LatLng(last.lat, last.lng),
        width: 40,
        height: 40,
        alignment: Alignment.topCenter,
        child: Semantics(
          button: widget.onRiderEndTap != null,
          label: '$name finished',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onRiderEndTap == null ? null : () => widget.onRiderEndTap!(p.track, false),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle, border: Border.all(color: c, width: 2)),
                child: Icon(Icons.flag_rounded, size: 18, color: c),
              ),
            ),
          ),
        ),
      ));
    }
    return out;
  }

  Marker _highlightMarker(TimelineEventModel e, LatLng at) {
    return Marker(
      key: ValueKey('hl-${e.eventId}'),
      point: at,
      width: 64,
      height: 64,
      child: _HighlightRing(key: ValueKey('ring-${e.eventId}'), color: _color(e.userId ?? '')),
    );
  }

  Marker _riderMarker(_Prepared p, ReplayPoint at, bool focused, {bool twoUp = false}) {
    return Marker(
      point: LatLng(at.lat, at.lng),
      width: 48,
      height: 48,
      // 3.55: a bike in the rider's colour (the track carries no bike details) instead of a round avatar.
      child: StatusBikeMarker(
        name: twoUp ? '${p.track.name} with pillion' : p.track.name,
        color: _color(p.track.userId),
        twoUp: twoUp,
        height: focused ? 28 : 24,
        heading: _headingHold.update(p.track.userId, p.track.headingAt(at.ts) ?? -1, at.kmh.isFinite && at.kmh > 0 ? at.kmh : 3),
      ),
    );
  }

  List<Marker> _riderNow(List<_Prepared> shown, int ts, String? focus) {
    final now = <(_Prepared, ReplayPoint)>[];
    for (final p in shown) {
      final at = p.track.positionAt(ts);
      if (at != null) now.add((p, at));
    }
    return _onePerBike(now, focus);
  }

  /// One marker per bike: a seated pillion next to their rider rides on the two-up bike.
  List<Marker> _onePerBike(List<(_Prepared, ReplayPoint)> now, String? focus, {bool focusedAll = false}) {
    final plan = BikeMarkerPlan.replayBikes({for (final (p, at) in now) p.track.userId: (at.lat, at.lng)}, widget.pillionOf);
    return [
      for (final (p, at) in now)
        if (plan[p.track.userId] case final twoUp?) _riderMarker(p, at, focusedAll || p.track.userId == focus, twoUp: twoUp),
    ];
  }
}

/// A ring that shrinks onto the highlighted place once, then stays still.
/// No loop: the animation runs a single time per highlighted entry.
class _HighlightRing extends StatelessWidget {
  final Color color;
  const _HighlightRing({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Highlighted place',
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1.0, end: 0.0),
        duration: Motion.screen,
        curve: Motion.curve,
        builder: (context, t, _) {
          final size = 40 + 24 * t;
          return Center(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withOpacity(0.18),
                border: Border.all(color: AppTheme.text, width: 3),
              ),
              child: Center(
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: AppTheme.card, width: 2)),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The key under the map: what each symbol means.
class TripMapLegend extends StatelessWidget {
  /// Adds the planned route and off-route entries.
  final bool showPlan;
  const TripMapLegend({super.key, this.showPlan = true});

  @override
  Widget build(BuildContext context) {
    Widget item(Widget icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 24, child: Center(child: icon)),
          const SizedBox(width: Space.s4),
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]);
    final c = AppTheme.text2;
    return Wrap(spacing: Space.s16, runSpacing: Space.s8, children: [
      item(Container(width: 16, height: 16, decoration: BoxDecoration(color: c, shape: BoxShape.circle), child: Icon(Icons.play_arrow_rounded, size: 12, color: AppTheme.card)), 'Started'),
      item(Icon(Icons.flag_rounded, size: 16, color: c), 'Finished'),
      item(Container(padding: const EdgeInsets.symmetric(horizontal: 3), decoration: BoxDecoration(color: c, borderRadius: Radii.smAll), child: Icon(Icons.pause_rounded, size: 12, color: AppTheme.card)), 'Waited'),
      item(Container(padding: const EdgeInsets.symmetric(horizontal: 3), decoration: BoxDecoration(color: c, borderRadius: Radii.smAll), child: Icon(Icons.hotel_rounded, size: 12, color: AppTheme.card)), 'Long rest'),
      item(Container(width: 16, height: 16, decoration: BoxDecoration(color: AppTheme.warnText, shape: BoxShape.circle)), 'Planned stop'),
      item(Icon(Icons.sports_score_rounded, size: 16, color: AppTheme.sos), 'Destination'),
      if (showPlan) ...[
        item(Text('- - -', style: AppText.caption.copyWith(color: c, fontWeight: FontWeight.w700)), 'Planned'),
        item(Icon(Icons.wrong_location_rounded, size: 16, color: AppTheme.warnText), 'Off route'),
      ],
      item(Text('.....', style: AppText.caption.copyWith(color: c, fontWeight: FontWeight.w700)), 'No signal'),
    ]);
  }
}
