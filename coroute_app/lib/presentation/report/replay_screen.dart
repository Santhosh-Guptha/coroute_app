import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/timeline_event_model.dart';
import '../../data/models/trip_plan_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/gpx_service.dart';
import '../../domain/garage/bike_profile.dart';
import '../../domain/report/replay_board.dart';
import '../../domain/ride/bike_markers.dart';
import '../../domain/tracking/replay_math.dart';
import '../rider/widgets/tactical_ride_share_card.dart';
import '../timeline/member_colors.dart';
import 'replay_widgets.dart';
import 'trip_route_map.dart';

/// Replays a convoy (v3.57.5, CoRoute Ride Journey design): a night map where every rider's trail glows in
/// their colour and their marker moves along the recorded route, a Night / Sunrise / Day chip, moment
/// banners (stops, sunrise, a rider leaving, no signal), play / pause at x60, x300 or x900, a scrubber with
/// the stops and the group's speed, and a live leaderboard by speed that re-orders as riders overtake.
///
/// Rider states come from the recorded track first ([ReplayBoard]): earlier versions showed everyone as
/// "waiting" because a stop entry closed only at ride end covered hours of riding.
///
/// Smoothness: one [Ticker] drives the clock; only the map markers and the clock follow it every frame
/// (inside a [RepaintBoundary]); the leaderboard is re-ranked 5 times a second and slides into place.
class ReplayScreen extends StatefulWidget {
  final String groupId;
  final String title;
  final int? initialTs;
  final String? focusUserId;
  final LatLng? pin;
  final String? pinLabel;
  final Map<String, Color>? colors;

  /// Timeline entries already loaded by the caller (stop moments come from here).
  final List<TimelineEventModel>? events;

  /// Optional solo/local trackpoints (U3 unified replay: speed HUD, elevation strip & GPX export).
  final String? convoyCode;
  final List<GpxTrackpoint>? trackpoints;
  final List<GpxWaypoint> waypoints;
  final BikeProfile? bike;
  final Set<int> breaks;

  const ReplayScreen({
    super.key,
    this.groupId = '',
    this.title = 'Replay',
    this.initialTs,
    this.focusUserId,
    this.pin,
    this.pinLabel,
    this.colors,
    this.events,
    this.convoyCode,
    this.trackpoints,
    this.waypoints = const [],
    this.bike,
    this.breaks = const {},
  });

  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> with SingleTickerProviderStateMixin {
  List<ReplayTrack> _tracks = [];
  List<TimelineEventModel> _stops = [];
  TripPlan? _plan;
  Map<String, Color> _colors = {};
  Map<String, String> _pillions = const {};
  bool _loading = true;
  String? _error;
  int _from = 0, _to = 0;

  ReplayBoard? _board;
  List<ReplayToast> _toasts = const [];
  List<int> _strip = const [];
  List<double> _elevationStrip = const [];
  List<double> _stopMarks = const [];
  double? _lat, _lng;
  bool _showingShareSheet = false;

  final _time = ValueNotifier<int>(0);
  final _rows = ValueNotifier<List<BoardRow>>(const []);
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  int _lastBoardAt = 0;
  bool _playing = false;
  int _speedIndex = 1;
  static const _speeds = [60, 300, 900]; // seconds of ride per second of replay
  static const _boardEveryMs = 200;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _load();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    _rows.dispose();
    super.dispose();
  }

  int get _wall => DateTime.now().millisecondsSinceEpoch;

  List<ReplayTrack> _localTracks() {
    final raw = widget.trackpoints;
    if (raw == null || raw.isEmpty) return const [];
    final pts = <ReplayPoint>[];
    for (var i = 0; i < raw.length; i++) {
      final p = raw[i];
      if (p.latitude == 0 && p.longitude == 0) continue;
      pts.add(ReplayPoint(
        p.timestamp.millisecondsSinceEpoch,
        p.latitude,
        p.longitude,
        p.speedKmh,
        widget.breaks.contains(i),
      ));
    }
    if (pts.length < 2) return const [];
    pts.sort((a, b) => a.ts.compareTo(b.ts));
    return [
      ReplayTrack(
        userId: widget.focusUserId ?? 'me',
        name: widget.title,
        points: pts,
        segmented: widget.breaks.isNotEmpty,
      ),
    ];
  }

  static List<double> _buildElevationStrip(List<GpxTrackpoint>? pts) {
    if (pts == null || pts.length < 2) return const [];
    final elevs = [for (final p in pts) if (p.elevationM != null) p.elevationM!];
    if (elevs.length < 2) return const [];
    var minE = elevs.first, maxE = elevs.first;
    for (final e in elevs) {
      if (e < minE) minE = e;
      if (e > maxE) maxE = e;
    }
    final span = (maxE - minE).abs();
    const buckets = 60;
    final out = <double>[];
    for (var i = 0; i < buckets; i++) {
      final idx = ((i / (buckets - 1)) * (pts.length - 1)).round().clamp(0, pts.length - 1);
      final e = pts[idx].elevationM;
      if (e == null) {
        out.add(out.isEmpty ? 0.5 : out.last);
      } else {
        out.add(span < 0.5 ? 0.5 : (e - minE) / span);
      }
    }
    return out;
  }

  int? _elevationAt(int ts) {
    final raw = widget.trackpoints;
    if (raw == null || raw.isEmpty) return null;
    GpxTrackpoint? best;
    var bestDiff = 1 << 60;
    for (final p in raw) {
      if (p.elevationM == null) continue;
      final diff = (p.timestamp.millisecondsSinceEpoch - ts).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = p;
      }
    }
    return best?.elevationM?.round();
  }

  int _speedAt(int ts) {
    final targetId = widget.focusUserId ?? (_tracks.isNotEmpty ? _tracks.first.userId : null);
    for (final tr in _tracks) {
      if (tr.userId == targetId) {
        return tr.positionAt(ts)?.kmh.round() ?? 0;
      }
    }
    return 0;
  }

  List<GpxTrackpoint> _shareTrackpoints() {
    final raw = widget.trackpoints;
    if (raw != null && raw.isNotEmpty) return raw;
    if (_tracks.isEmpty) return const [];
    final tr = widget.focusUserId != null
        ? _tracks.firstWhere((t) => t.userId == widget.focusUserId, orElse: () => _tracks.first)
        : _tracks.first;
    return [
      for (final p in tr.points)
        GpxTrackpoint(
          latitude: p.lat,
          longitude: p.lng,
          speedKmh: p.kmh,
          timestamp: DateTime.fromMillisecondsSinceEpoch(p.ts),
        ),
    ];
  }

  void _openShareSheet() {
    final pts = _shareTrackpoints();
    if (pts.isEmpty || _showingShareSheet) return;
    _showingShareSheet = true;
    final first = pts.first;
    final last = pts.last;
    final duration = last.timestamp.difference(first.timestamp);
    var totalDistKm = 0.0;
    var maxSpeed = 0.0;
    var speedSum = 0.0;
    const distanceCalc = Distance();
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      if (p.speedKmh > maxSpeed) maxSpeed = p.speedKmh;
      speedSum += p.speedKmh;
      if (i > 0) {
        final prev = pts[i - 1];
        totalDistKm += distanceCalc.as(
          LengthUnit.Kilometer,
          LatLng(prev.latitude, prev.longitude),
          LatLng(p.latitude, p.longitude),
        );
      }
    }
    final avgSpeed = pts.isNotEmpty ? (speedSum / pts.length) : 0.0;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        maxWidth: 600,
      ),
      backgroundColor: Colors.transparent,
      barrierColor: AppScrim.color,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: TacticalRideShareCard(
                rideTitle: widget.title,
                convoyCode: widget.convoyCode,
                startTime: first.timestamp,
                distanceKm: totalDistKm,
                duration: duration,
                avgSpeedKmh: avgSpeed,
                topSpeedKmh: maxSpeed,
                bike: widget.bike,
                onExportGpx: () async {
                  if (ctx.mounted) Navigator.pop(ctx);
                  await GpxService.shareGpxFile(
                    rideName: widget.title,
                    trackpoints: pts,
                    waypoints: widget.waypoints,
                  );
                },
                onShareCard: () {
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).clearSnackBars();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ride summary card ready to share!')),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ).whenComplete(() => _showingShareSheet = false);
  }

  Future<void> _load() async {
    if (_error != null) {
      setState(() {
        _error = null;
        _loading = true;
      });
    }
    final local = _localTracks();
    final elevStrip = _buildElevationStrip(widget.trackpoints);
    if (widget.groupId.isEmpty) {
      if (!mounted) return;
      _applyLoadedTracks(
        tracks: local,
        plan: null,
        events: widget.events ?? const [],
        elevationStrip: elevStrip,
      );
      return;
    }
    final api = context.read<ApiClient>();
    try {
      final res = await api.get('/convoys/${widget.groupId}/tracks?simplify=8', timeout: const Duration(seconds: 25));
      final list = (res is Map ? res['tracks'] : null) as List? ?? const [];
      final tracks = list.whereType<Map>().map((m) => ReplayTrack.fromJson(Map<String, dynamic>.from(m), segmented: res is Map && res['segmented'] == true)).where((t) => t.points.length >= 2).toList();
      final plan = res is Map ? TripPlan.fromJson(res['plan']) : null;
      var events = widget.events;
      if (events == null) {
        try {
          final tl = await api.get('/convoys/${widget.groupId}/timeline?types=STOPPED', timeout: const Duration(seconds: 20));
          events = ((tl is Map ? tl['events'] : null) as List? ?? const []).whereType<Map>().map((e) => TimelineEventModel.fromJson(Map<String, dynamic>.from(e))).toList();
        } catch (_) {
          events = const []; // the routes still play without the stop moments
        }
      }
      if (!mounted) return;
      _applyLoadedTracks(
        tracks: tracks.isNotEmpty ? tracks : local,
        plan: plan,
        events: events,
        elevationStrip: elevStrip,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (local.isNotEmpty) {
        _applyLoadedTracks(tracks: local, plan: null, events: widget.events ?? const [], elevationStrip: elevStrip);
      } else {
        setState(() { _error = e.message; _loading = false; });
      }
    } catch (_) {
      if (!mounted) return;
      if (local.isNotEmpty) {
        _applyLoadedTracks(tracks: local, plan: null, events: widget.events ?? const [], elevationStrip: elevStrip);
      } else {
        setState(() { _error = 'Could not load the routes.'; _loading = false; });
      }
    }
  }

  void _applyLoadedTracks({
    required List<ReplayTrack> tracks,
    required TripPlan? plan,
    required List<TimelineEventModel> events,
    required List<double> elevationStrip,
  }) {
    final from = tracks.isEmpty ? 0 : tracks.map((t) => t.firstTs).reduce((a, b) => a < b ? a : b);
    final to = tracks.isEmpty ? 0 : tracks.map((t) => t.lastTs).reduce((a, b) => a > b ? a : b);
    final stopEvents = events.where((e) => e.type == 'STOPPED').toList();
    final board = ReplayBoard(tracks, rideStart: from, rideEnd: to);
    final dest = plan?.destination;
    final lat = dest?.lat ?? (tracks.isEmpty ? null : tracks.first.points.first.lat);
    final lng = dest?.lng ?? (tracks.isEmpty ? null : tracks.first.points.first.lng);
    final toasts = tracks.isEmpty
        ? const <ReplayToast>[]
        : board.toasts(
            stops: [
              for (final e in stopEvents)
                if (e.userId != null) ReplayStop(userId: e.userId!, from: e.startedAt, to: e.endedAt ?? e.startedAt + e.durationMs, place: e.placeName),
            ],
            lat: lat,
            lng: lng,
            finishName: dest?.name ?? '',
          );
    final span = (to - from).toDouble();
    setState(() {
      _tracks = tracks;
      _plan = plan;
      _stops = stopEvents.where((e) => e.hasPlace).toList();
      _colors = widget.colors ?? MemberColors.assign(tracks.map((t) => t.userId));
      _pillions = _pillionOf();
      _from = from;
      _to = to;
      _board = board;
      _toasts = toasts;
      _strip = board.speedStrip(60);
      _elevationStrip = elevationStrip;
      _stopMarks = span <= 0 ? const [] : [for (final t in toasts) if (t.kind == 'stop') (t.from - from) / span];
      _lat = lat;
      _lng = lng;
      _loading = false;
    });
    final start = widget.initialTs ?? from;
    _time.value = start.clamp(from, to < from ? from : to).toInt();
    _refreshBoard(reset: true);
  }

  void _refreshBoard({bool reset = false}) {
    final b = _board;
    if (b == null) return;
    if (reset) b.resetMoves();
    final now = _wall;
    _lastBoardAt = now;
    _rows.value = b.board(_time.value, nowMs: now);
  }

  void _onTick(Duration elapsed) {
    final dt = elapsed - _lastTick;
    _lastTick = elapsed;
    var t = _time.value + dt.inMilliseconds * _speeds[_speedIndex];
    if (t >= _to) {
      t = _to;
      _stop();
    }
    _time.value = t;
    if (_wall - _lastBoardAt >= _boardEveryMs || !_playing) _refreshBoard(); // and once more on the last frame
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
    if (_playing) setState(() => _playing = false);
  }

  void _togglePlay() {
    if (_playing) return _stop();
    if (_time.value >= _to) {
      _time.value = _from;
      _refreshBoard(reset: true);
    }
    _lastTick = Duration.zero;
    _ticker.start();
    setState(() => _playing = true);
  }

  void _scrub(double v) {
    _time.value = v.round();
    _refreshBoard(reset: true); // a jump is not an overtake: no arrows
  }

  /// 3.55 follow-up: seated pillions of this ride when the phone holds it (a live ride, the admin
  /// inspector): a pillion is drawn on their rider's two-up bike. A ride no longer held: empty.
  Map<String, String> _pillionOf() {
    try {
      final c = Provider.of<ConvoyService?>(context, listen: false);
      final convoy = c?.allConvoys[widget.groupId] ?? (c?.activeConvoy?.groupId == widget.groupId ? c?.activeConvoy : null);
      return convoy == null ? const {} : BikeMarkerPlan.seatedPairs(convoy.riders);
    } catch (_) {
      return const {};
    }
  }

  @override
  Widget build(BuildContext context) {
    final canShare = _tracks.isNotEmpty || (widget.trackpoints?.isNotEmpty ?? false);
    return Scaffold(
      backgroundColor: ReplayPalette.bg,
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (canShare)
            IconButton(
              key: const Key('replay_share_gpx'),
              tooltip: 'Share Card / Export GPX',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: _openShareSheet,
            ),
        ],
      ),
      // Never blocks: the map (planned stops, destination) shows at once and the routes appear when they arrive.
      body: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth > c.maxHeight && c.maxWidth > 700;
        final map = _map();
        final panel = _panel();
        if (wide) return Row(children: [Expanded(flex: 3, child: map), SizedBox(width: AdaptiveSpec.listPaneWidth(c.maxWidth), child: SingleChildScrollView(child: panel))]);
        // The panel never takes more than half the height, so the map stays usable.
        return Column(children: [
          Expanded(child: map),
          ConstrainedBox(constraints: BoxConstraints(maxHeight: c.maxHeight * 0.5), child: SingleChildScrollView(child: panel)),
        ]);
      }),
    );
  }

  Widget _map() {
    return Stack(children: [
      Positioned.fill(
        child: RepaintBoundary(
          // v3.57.6: no DarkMapScope; the map uses the app theme's tiles (light or dark).
          child: LoadingState(
              loading: _loading,
              child: ValueListenableBuilder<int>(
                valueListenable: _time,
                builder: (_, t, _) => TripRouteMap(
                  tracks: _tracks,
                  colors: _colors,
                  plan: _plan,
                  stops: _stops,
                  plannedLine: TripRouteMap.plannedLineOf(_plan),
                  timeMs: _tracks.isEmpty ? null : t,
                  focusUserId: widget.focusUserId,
                  pin: widget.pin,
                  pillionOf: _pillions,
                ),
              ),
            ),
        ),
      ),
      if (_board != null && _lat != null)
        Positioned(
          left: 12,
          top: 12,
          child: ValueListenableBuilder<int>(
            valueListenable: _time,
            // Sun times by the minute: the phase only changes a few times a ride.
            builder: (_, t, _) => _PhaseChipByMinute(minute: t ~/ 60000, lat: _lat!, lng: _lng!),
          ),
        ),
      if (_tracks.isNotEmpty)
        Positioned(
          right: 12,
          top: 12,
          child: ValueListenableBuilder<int>(
            valueListenable: _time,
            builder: (_, t, _) => ReplayTelemetryPill(speedKmh: _speedAt(t), elevationM: _elevationAt(t)),
          ),
        ),
    ]);
  }

  Widget _panel() {
    final fmt = DateFormat('HH:mm');
    final day = DateFormat('EEE d MMM');
    final hasRange = _to > _from;
    return Container(
      color: ReplayPalette.bg,
      padding: const EdgeInsets.fromLTRB(16, Space.s8, 16, Space.s12),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s8),
                child: RideAlert(tier: AlertTier.normal, title: _error!, actionLabel: 'Try again', onAction: _load),
              )
            else if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s12),
                child: Text('Loading the routes...', textAlign: TextAlign.center, style: TextStyle(color: ReplayPalette.text2)),
              )
            else if (_tracks.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s12),
                child: Text(
                    _plan == null
                        ? 'No recorded route for this trip yet. Routes appear a minute after riders move.'
                        : 'No recorded routes for this trip. The map shows the planned stops and destination.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: ReplayPalette.muted)),
              )
            else ...[
              // v3.57.6: the moment banner sits above the controls, never over the map, so it cannot cover the
              // start markers or riders. Same slide/fade animation; the slot collapses when there is no moment.
              if (_board != null)
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  alignment: Alignment.topCenter,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _time,
                    builder: (_, t, _) {
                      final toast = ReplayBoard.toastAt(_toasts, t);
                      return Padding(
                        padding: EdgeInsets.only(bottom: toast == null ? 0 : Space.s8),
                        child: Align(alignment: Alignment.centerLeft, child: _ToastAt(toast: toast)),
                      );
                    },
                  ),
                ),
              Row(children: [
                IconButton(
                  onPressed: hasRange ? _togglePlay : null,
                  iconSize: 44,
                  constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                  icon: Icon(_playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, color: ReplayPalette.accent),
                  tooltip: _playing ? 'Pause' : 'Play',
                ),
                const SizedBox(width: Space.s4),
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _time,
                    builder: (_, t, _) {
                      final d = DateTime.fromMillisecondsSinceEpoch(t);
                      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(t > 0 ? fmt.format(d) : '', maxLines: 1, style: TextStyle(color: ReplayPalette.text, fontSize: 22, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
                        if (t > 0) Text(day.format(d), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ReplayPalette.text2, fontSize: 12)),
                      ]);
                    },
                  ),
                ),
                for (var i = 0; i < _speeds.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: ChoiceChip(
                      label: Text('x${_speeds[i]}'),
                      selected: _speedIndex == i,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      backgroundColor: ReplayPalette.card,
                      selectedColor: AppTheme.primarySoft,
                      side: BorderSide(color: _speedIndex == i ? ReplayPalette.accent : ReplayPalette.line),
                      labelStyle: TextStyle(color: _speedIndex == i ? ReplayPalette.accent : ReplayPalette.text2, fontWeight: FontWeight.w700, fontSize: 12),
                      onSelected: (_) => setState(() => _speedIndex = i),
                    ),
                  ),
              ]),
              if (hasRange)
                SizedBox(
                  height: 44,
                  child: Stack(alignment: Alignment.center, children: [
                    Positioned(
                      left: 24,
                      right: 24,
                      top: 6,
                      height: 20,
                      child: RepaintBoundary(child: CustomPaint(painter: ReplayStripPainter(_strip, _stopMarks, elevationStrip: _elevationStrip))),
                    ),
                    ValueListenableBuilder<int>(
                      valueListenable: _time,
                      builder: (_, t, _) => Slider(
                        value: t.toDouble().clamp(_from.toDouble(), _to.toDouble()).toDouble(),
                        min: _from.toDouble(),
                        max: _to.toDouble(),
                        activeColor: ReplayPalette.accent,
                        inactiveColor: ReplayPalette.line,
                        semanticFormatterCallback: (v) => fmt.format(DateTime.fromMillisecondsSinceEpoch(v.round())),
                        onChanged: _scrub,
                      ),
                    ),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.only(top: Space.s4, bottom: Space.s4, left: 4),
                child: Text('LIVE LEADERBOARD · BY SPEED', style: TextStyle(color: ReplayPalette.muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              ),
              ValueListenableBuilder<List<BoardRow>>(
                valueListenable: _rows,
                builder: (_, rows, _) => ReplayLeaderboard(rows: rows, colors: _colors, focusUserId: widget.focusUserId),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Rebuilds the phase chip only when the minute changes (sun times are not worked out every frame).
class _PhaseChipByMinute extends StatelessWidget {
  final int minute;
  final double lat, lng;
  const _PhaseChipByMinute({required this.minute, required this.lat, required this.lng});

  static (int, double, double)? _key;
  static DayPhase _cached = DayPhase.night;

  @override
  Widget build(BuildContext context) {
    if (_key != (minute, lat, lng)) {
      _key = (minute, lat, lng);
      _cached = ReplayBoard.phaseAt(minute * 60000, lat, lng);
    }
    return ReplayPhaseChip(phase: _cached);
  }
}

class _ToastAt extends StatelessWidget {
  final ReplayToast? toast;
  const _ToastAt({required this.toast});

  @override
  Widget build(BuildContext context) => ReplayToastBanner(toast: toast);
}
