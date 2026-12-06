import '../ride/messages_sheet.dart' show RideChatHistory;
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../widgets/person.dart'; // v3.64 profiles everywhere
import '../../data/services/rider_score_service.dart';
import '../../domain/share/ride_card.dart';
import '../../domain/share/share_kit_models.dart';
import '../../data/services/feature_flags_service.dart';
import '../../domain/privacy/private_places.dart';
import '../../data/services/private_places_store.dart';
import '../../domain/privacy/hide_ride_ends.dart';
import '../privacy/hide_ride_ends_sheet.dart';
import '../feed/feed_entry.dart' show PostThisRideCard; // v3.62 rider feed
import '../share/share_kit_sheet.dart';
import '../share/trip_card_editor_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/local/ride_stats_store.dart';
import '../../data/models/timeline_event_model.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/models/trip_plan_model.dart';
import '../../data/models/trip_report_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../domain/timeline/timeline_text.dart';
import '../../domain/tracking/replay_math.dart';
import '../timeline/member_colors.dart';
import '../timeline/timeline_list.dart';
import '../journey/journey_details_screen.dart';
import '../widgets/feature_switch.dart';
import 'replay_screen.dart';
import '../../data/services/gpx_service.dart';
import '../../data/services/place_review_service.dart';
import '../map_places/after_ride_place_reviews.dart';
import 'ride_share_card.dart';
import 'trip_route_map.dart';
import '../trip/trip_feedback_sheet.dart';
import '../review/app_review_prompt.dart';
import '../engagement/ride_wrapup_sheet.dart';
import '../../core/l10n/l10n.dart';
import '../../data/services/engagement_service.dart';
import '../../domain/engagement/engagement_config.dart';
import '../../domain/engagement/ride_wrapup_flow.dart';
import 'ride_safety_summary_card.dart';
import '../explore/share_route_card.dart';
import '../expenses/expenses_screen.dart'; // v3.63 trip planning lite
// v3.65 ride journey (design "CoRoute Ride Journey").
import '../../data/services/trip_storage_service.dart';
import '../../domain/journey/journey_insights.dart';
import '../../domain/ride/elevation_gain.dart';
import '../journey/journey_crew_screen.dart';
import '../journey/journey_data.dart';
import '../journey/journey_palette.dart';
import '../journey/journey_stops_screen.dart';
import '../journey/journey_story_card.dart';
import '../journey/journey_story_screen.dart';
import '../journey/journey_summary_view.dart';
import '../../domain/ride/ride_kind.dart';
import '../reviews_after_v362/after_journey_v362.dart';
import '../reviews_after_v362/rev_kit_v362.dart';

/// Full report of a finished trip, in two tabs:
///  * Summary: the key numbers first (shown at once from the saved trip, no
///    network needed), then "More details" with the group and every rider.
///  * Route: the map (planned route, every rider's route, stops, long rests,
///    off-route points) above the timeline. Tapping a timeline entry
///    highlights it on the map in place.
/// The group report is built by the server from the recorded routes; it
/// loads in the background and never blocks the screen.
class TripReportScreen extends StatefulWidget {
  final TripHistoryModel trip;

  /// Opened by an administrator from Ride history: the whole group's report,
  /// without the personal "your ride" part.
  final bool adminView;

  /// v3.62 QA (Find anything "Share card"): open the share card (studio) once the report has loaded.
  final bool openShareOnLoad;
  const TripReportScreen({super.key, required this.trip, this.adminView = false, this.openShareOnLoad = false});

  @override
  State<TripReportScreen> createState() => _TripReportScreenState();
}

class _TripReportScreenState extends State<TripReportScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  TripReportModel? _report;
  List<TimelineEventModel> _events = [];
  Map<String, String> _names = {};
  Map<String, Color> _colors = {};
  TripPlan? _plan;
  bool _loading = true;
  String? _error;
  bool _sharing = false;
  bool _preparingCard = false;
  TimelineEventModel? _highlight;

  /// Recorded routes, once the Route tab (or the share card) has loaded them.
  List<ReplayTrack>? _tracks;

  /// This phone's own counts for the trip (hard stops, 3.16); never uploaded.
  RideStats? _stats;

  /// The rider's post-trip review of this trip (null: none yet) and whether they may write one.
  TripReview? _review;
  bool _reviewChecked = false;
  bool _canReview = false;

  /// 3.55: the quick "How was the ride?" is offered here for a few days after a skipped wrap-up
  /// (engagement config reviews.reportDays, default 7), until reviewed or closed with "Not now".
  bool _offerQuick = false;

  /// The review prompt opens by itself once per trip, within this long after the trip ended.
  static const Duration reviewPromptWindow = Duration(days: 3);

  @override
  void initState() {
    super.initState();
    _load();
    if (!widget.adminView) {
      _loadStats();
      _loadReview();
    }
  }

  /// The id the gateway knows this trip by: the rider's trip record, else the convoy.
  String get _reviewTripId => widget.trip.tripId.isNotEmpty ? widget.trip.tripId : widget.trip.groupId;

  Future<void> _loadReview() async {
    final id = _reviewTripId;
    if (id.isEmpty) return;
    final api = context.read<ApiClient>();
    try {
      final res = await api.getTripReview(id);
      if (!mounted) return;
      final review = TripReview.tryParse(res['feedback']);
      final canReview = res['canReview'] == true;
      final dismissed = await EngagementService.dismissedOnReport({_reviewTripId, widget.trip.groupId});
      if (!mounted) return;
      final rules = (EngagementService.instance?.config ?? EngagementConfig.defaults).reviews;
      setState(() {
        _review = review;
        _canReview = canReview;
        _reviewChecked = true;
        _offerQuick = RideWrapUpFlow.offerOnReport(
          rules: rules,
          endedAtMs: widget.trip.endTimeEpochMs,
          nowMs: DateTime.now().millisecondsSinceEpoch,
          canReview: canReview,
          reviewed: review != null,
          dismissedOnReport: dismissed,
        );
      });
      if (_review != null || !_canReview) {
        // No review sheet will open: the "Rate CoRoute" ask may come (its own rules decide).
        _maybeAskAppRating();
      } else {
        _maybePromptReview();
      }
    } catch (_) {
      // Offline or not synced yet: the review button in the app bar still works.
    }
  }

  /// Opens the review sheet once, right after a recently finished trip, if the rider has not reviewed it.
  Future<void> _maybePromptReview() async {
    if (_review != null || !_canReview) return;
    final ended = widget.trip.endTimeEpochMs;
    if (ended <= 0 || DateTime.now().millisecondsSinceEpoch - ended > reviewPromptWindow.inMilliseconds) return;
    final key = 'review_prompted_$_reviewTripId';
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(key) == true) return;
      await prefs.setBool(key, true);
    } catch (_) {
      return; // never prompt repeatedly when the flag cannot be kept
    }
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    // Not over another screen or sheet the rider has opened meanwhile.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    await _openQuickReview();
  }

  /// 3.55: the calm wrap-up for this ride (trip stars + chips + note, and its places).
  Future<void> _openQuickReview() async {
    final out = await RideWrapUpSheet.show(
      context,
      api: context.read<ApiClient>(),
      tripId: _reviewTripId,
      tripName: widget.trip.tripName,
      canReviewTrip: _canReview,
      tripReviewed: _review != null,
      places: Provider.of<PlaceReviewService?>(context, listen: false),
      placesEnabled: context.featureOnNow('placeReviews') && context.featureOnNow('reviewPrompt'),
      rideId: widget.trip.groupId.isEmpty ? null : widget.trip.groupId,
    );
    if (!mounted) return;
    if (out?.tripReview != null) {
      setState(() {
        _review = out!.tripReview;
        _offerQuick = false;
      });
    }
    _maybeAskAppRating();
  }

  Future<void> _dismissQuick() async {
    setState(() => _offerQuick = false);
    await EngagementService.dismissOnReport(_reviewTripId);
  }

  Future<void> _openReview() async {
    final saved = await TripFeedbackSheet.show(context, tripId: _reviewTripId, tripName: widget.trip.tripName, existing: _review);
    if (saved != null && mounted) {
      setState(() {
        _review = saved;
        _offerQuick = false;
      });
    }
    if (saved != null && mounted) _maybeAskAppRating();
  }

  /// The "Rate CoRoute" ask after a recent ride's report opens or its review closes. Its own rules
  /// decide (never gated on the rating: AppReviewPrompt does not even get it).
  void _maybeAskAppRating() {
    if (widget.adminView || !mounted) return;
    final ended = widget.trip.endTimeEpochMs;
    if (ended <= 0 || DateTime.now().millisecondsSinceEpoch - ended > reviewPromptWindow.inMilliseconds) return;
    AppReviewPrompt.maybeAskAfterRide(context);
  }

  Future<void> _loadStats() async {
    RideStats? st;
    try {
      st = await RideStatsStore.load(widget.trip.groupId);
    } catch (_) {
      st = null;
    }
    if (mounted && st != null) setState(() => _stats = st);
  }

  /// "3 hard stops" / "1 hard stop" (pure, for tests).
  static String hardStopsText(int n) => n == 1 ? '1 hard stop' : '$n hard stops';
  static const String hardStopsHint = 'Only you can see this.';

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  bool _shareOpenedOnLoad = false;

  Future<void> _load() async {
    if (_error != null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final api = context.read<ApiClient>();
    try {
      final path = widget.adminView || widget.trip.tripId.isEmpty
          ? '/convoys/${Uri.encodeComponent(widget.trip.groupId)}/summary'
          : '/trips/${Uri.encodeComponent(widget.trip.tripId)}/report';
      final res = await api.get(path, timeout: const Duration(seconds: 20));
      if (!mounted) return;
      final m = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
      final report = m['report'] is Map ? TripReportModel.fromJson(Map<String, dynamic>.from(m['report'] as Map)) : null;
      final events = (m['events'] as List? ?? const []).whereType<Map>().map((e) => TimelineEventModel.fromJson(Map<String, dynamic>.from(e))).toList()
        ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
      final names = <String, String>{};
      for (final mem in (m['members'] as List? ?? const []).whereType<Map>()) {
        final id = mem['userId']?.toString() ?? '';
        if (id.isNotEmpty) names[id] = mem['name']?.toString() ?? '';
      }
      for (final e in events) {
        if (e.userId != null && !names.containsKey(e.userId)) names[e.userId!] = e.userName;
      }
      setState(() {
        _report = report;
        _events = events;
        _names = names;
        _colors = MemberColors.assign(names.keys);
        _plan = TripPlan.fromJson(m['plan']);
        _loading = false;
      });
      _loadJourneyTracks();
      // v3.62 QA: asked for from Find anything "Share card" (once; never in the admin view).
      if (widget.openShareOnLoad && !widget.adminView && !_shareOpenedOnLoad) {
        _shareOpenedOnLoad = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openShareCard();
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = 'Could not load the trip report.'; _loading = false; });
    }
  }

  Future<void> _shareGpx() async {
    setState(() => _sharing = true);
    final api = context.read<ApiClient>();
    try {
      final gpx = await api.getText('/convoys/${widget.trip.groupId}/gpx');
      final safe = widget.trip.tripName.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim().replaceAll(RegExp(r'\s+'), '_');
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(utf8.encode(gpx), mimeType: 'application/gpx+xml', name: '${safe.isEmpty ? 'coroute_trip' : safe}.gpx')],
        subject: 'CoRoute trip: ${widget.trip.tripName}',
      ));
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('Could not share the route.');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _shareSummary() {
    SharePlus.instance.share(ShareParams(text: _summaryText(), subject: 'CoRoute trip: ${widget.trip.tripName}'));
  }

  String _summaryText() {
    final r = _report;
    final t = widget.trip;
    final me = _memberFor(r, context.read<AuthService>().currentUserId);
    final distanceM = me?.distanceM ?? t.totalDistanceKm * 1000;
    final movingMs = me?.movingMs ?? t.movingMs;
    final restMs = me?.restMs ?? t.restMs;
    final stops = me?.stops ?? t.stopCount;
    final top = me?.maxKmh ?? t.topSpeedKmh;
    final lines = <String>[
      'CoRoute trip: ${t.tripName}',
      'Distance ${formatDistance(distanceM)}, riding ${formatDuration(Duration(milliseconds: movingMs))}, '
          'stopped ${formatDuration(Duration(milliseconds: restMs))} ($stops stops), top ${top.round()} km/h',
      if (r != null) '${r.memberCount} riders, ${r.arrived} reached the destination',
    ];
    return lines.join('\n');
  }

  /// "Share ride": the share card preview (image, or the same summary as text).
  /// Only numbers the report has: unknown values are left off the card.
  Future<void> _openShareCard() async {
    if (_preparingCard) return;
    final t = widget.trip;
    final myId = context.read<AuthService>().currentUserId;
    // The sketch prefers the recorded route. Load it once if the Route tab has not yet.
    if (t.breadcrumbTrail.isEmpty && _tracks == null && t.groupId.isNotEmpty) {
      setState(() => _preparingCard = true);
      final api = context.read<ApiClient>();
      try {
        final res = await api.get('/convoys/${Uri.encodeComponent(t.groupId)}/tracks?simplify=8', timeout: const Duration(seconds: 12));
        final list = (res is Map ? res['tracks'] : null) as List? ?? const [];
        _tracks = list.whereType<Map>().map((m) => ReplayTrack.fromJson(Map<String, dynamic>.from(m), segmented: res is Map && res['segmented'] == true)).where((x) => x.points.length >= 2).toList();
      } catch (_) {
        // No recorded route: the card has no sketch (never the planned line).
      }
      if (!mounted) return;
      setState(() => _preparingCard = false);
    }
    if (!mounted) return;
    // v3.62 part D (item 16): no privacy zone yet -> asked once whether to hide where this ride started (zone at the
    // raw first point). Every card below is built after the answer, so a new zone is already left off.
    final rawStart = HideRideEnds.startOf([for (final p in _sketch(myId).points) (p.latitude, p.longitude)]);
    await maybeAskHideRideEnds(context, start: rawStart);
    if (!mounted) return;
    if (FeatureFlagsService.on('tripCardCustom')) {
      await TripCardEditorScreen.open(context, data: _shareData(myId, passRawSketch: true));
      return;
    }
    if (FeatureFlagsService.on('shareKit')) {
      await showShareKitSheet(
        context,
        payload: ShareItemPayload.rideReport(data: _shareData(myId, passRawSketch: true)),
      );
      return;
    }
    await showRideShareSheet(context, _shareData(myId), text: _summaryText());
  }

  RideShareData _shareData(String? myId, {bool passRawSketch = false}) {
    final r = _report;
    final t = widget.trip;
    final me = _memberFor(r, myId);
    final moving = me?.movingMs ?? t.movingMs;
    final hasTimes = me != null || moving > 0 || t.restMs > 0;
    // v3.63 privacy: the shared route never shows the first or last 300 m (500 m in customizer).
    final raw = _sketch(myId);
    late final ({List<LatLng> points, Set<int> breaks}) sketch;
    if (passRawSketch) {
      sketch = raw;
    } else {
      final ends = RideCard.trimEnds(raw.points, raw.breaks);
      final zones = PrivatePlacesStore.shared.places;
      sketch = zones.isEmpty ? ends : RideCard.withoutZones(ends.points, ends.breaks, (p) => PrivatePlaces.isNear(zones, p.latitude, p.longitude));
    }
    final rs = context.read<RiderScoreService?>()?.score;
    final totalDistM = me?.distanceM ?? t.totalDistanceKm * 1000;
    final pM = (me?.pillionDistanceM ?? 0) > 0
        ? me!.pillionDistanceM
        : (_stats != null && _stats!.pillionM > 0 ? _stats!.pillionM : null);
    final rM = pM != null
        ? ((me?.riddenDistanceM ?? _stats?.riddenM) ?? (totalDistM - pM).clamp(0.0, totalDistM))
        : me?.riddenDistanceM;
    return RideShareData(
      tripName: t.tripName,
      date: DateTime.fromMillisecondsSinceEpoch(t.startTimeEpochMs),
      distanceM: totalDistM,
      riddenM: rM,
      pillionM: pM,
      ridingMs: hasTimes ? moving : null,
      riders: r?.memberCount ?? t.riderCount,
      stops: me?.stops ?? t.stopCount,
      from: t.startLocationName,
      to: t.destinationName,
      sketch: sketch.points,
      sketchBreaks: sketch.breaks,
      score: rs != null && rs.ready ? rs.score : null,
      scoreLevel: rs?.level,
      hazards: r?.hazards,
      sos: r?.sos,
      journey: _journeyShare(myId),
      // v3.62 climb: my report row (server track) first, then the saved trip; hidden when unknown or tiny.
      climbM: ElevationRules.shown(me?.climbM ?? t.climbM),
    );
  }

  // ------------------------------------------------------------------ v3.65 ride journey

  bool _journeyTracksAsked = false;

  /// The journey hero map needs my recorded route: when the phone has none saved, load the ride's
  /// recorded routes once (the same call as the share card and the Route tab).
  Future<void> _loadJourneyTracks() async {
    final t = widget.trip;
    if (widget.adminView || _journeyTracksAsked || _tracks != null || t.groupId.isEmpty) return;
    if (t.breadcrumbTrail.where((p) => p.lat != 0 || p.lng != 0).length >= 2) return;
    _journeyTracksAsked = true;
    try {
      final res = await context.read<ApiClient>().get('/convoys/${Uri.encodeComponent(t.groupId)}/tracks?simplify=8', timeout: const Duration(seconds: 12));
      final list = (res is Map ? res['tracks'] : null) as List? ?? const [];
      final tracks = list.whereType<Map>().map((m) => ReplayTrack.fromJson(Map<String, dynamic>.from(m), segmented: res is Map && res['segmented'] == true)).where((x) => x.points.length >= 2).toList();
      if (mounted && _tracks == null) setState(() => _tracks = tracks);
    } catch (_) {
      // No recorded route: the hero shows no line (never the planned one).
    }
  }

  JourneyData _journey(String? myId) {
    List<TripHistoryModel> history = const [];
    try {
      history = context.read<TripStorageService?>()?.trips ?? const [];
    } catch (_) {
      history = const [];
    }
    return JourneyData.build(
      trip: widget.trip,
      report: _report,
      events: _events,
      tracks: _tracks,
      myId: myId,
      history: history,
      hm: (ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms)),
      dur: (ms) => formatDuration(Duration(milliseconds: ms)),
    );
  }

  JourneyShare? _journeyShare(String? myId) {
    final d = _journey(myId);
    if (d.startMs <= 0) return null;
    final hm = DateFormat('HH:mm');
    final dur = d.durationMs > 0 ? Duration(milliseconds: d.durationMs) : null;
    final ts = [for (final p in d.route) for (final q in p) q.ts];
    final others = _report?.members ?? const <MemberReport>[];
    return JourneyShare(
      kind: d.kicker.split(' · ').first,
      startTime: hm.format(DateTime.fromMillisecondsSinceEpoch(d.startMs)),
      endTime: d.endMs > d.startMs ? hm.format(DateTime.fromMillisecondsSinceEpoch(d.endMs)) : '',
      onRoad: dur == null ? '' : '${dur.inHours} h ${(dur.inMinutes % 60).toString().padLeft(2, '0')}',
      avgKmh: d.avgKmh?.round(),
      tagline: JourneyRules.tagline(
        startPhase: d.startPhase,
        sunrise: d.sunriseMs != null,
        sunset: JourneyRules.sunsetDuring(startMs: d.startMs, endMs: d.endMs, lat: d.lat, lng: d.lng) != null,
        riders: d.riders,
      ),
      // Initials only (no names or pictures on a public image).
      initials: [for (final m in others.take(6)) initialsOf(m.name)],
      phases: JourneyRules.phaseStops(ts, d.lat, d.lng),
    );
  }

  ({List<GpxTrackpoint> points, Set<int> breaks}) _localTrackpoints() {
    final trail = widget.trip.breadcrumbTrail.where((p) => p.lat != 0 || p.lng != 0).toList();
    final breaks = <int>{};
    var at = 0;
    for (final piece in TripBreadcrumbPoint.pieces(trail)) {
      if (at > 0) breaks.add(at);
      at += piece.length;
    }
    final pts = trail
        .map((p) => GpxTrackpoint(
              latitude: p.lat,
              longitude: p.lng,
              speedKmh: p.speedKmh,
              timestamp: DateTime.fromMillisecondsSinceEpoch(p.timestamp),
            ))
        .toList();
    return (points: pts, breaks: breaks);
  }

  void _relive() {
    final g = widget.trip.groupId;
    final local = _localTrackpoints();
    if (g.isEmpty && local.points.length < 2) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReplayScreen(
          groupId: g,
          title: widget.trip.tripName,
          colors: _colors,
          events: _events,
          trackpoints: local.points.length >= 2 ? local.points : null,
          breaks: local.breaks,
        ),
      ),
    );
  }

  void _openJourneyDetails(JourneyData d, {int initialTab = 0, StoryFilter filter = StoryFilter.all}) {
    final dur = d.durationMs > 0 ? formatDuration(Duration(milliseconds: d.durationMs)) : '';
    final canRelive = widget.trip.groupId.isNotEmpty || _localTrackpoints().points.length >= 2;
    JourneyDetailsScreen.open(
      context,
      JourneyDetailsScreen(
        title: widget.trip.tripName,
        data: d,
        events: _events,
        initialTab: initialTab,
        initialFilter: filter,
        onPlay: canRelive ? _relive : null,
        finishPlace: d.finishPlace,
        finishMs: d.endMs > d.startMs ? d.endMs : 0,
        finishLine: [
          if (d.distanceKm > 0) '${d.distanceKm.round()} km',
          if (dur.isNotEmpty) dur,
        ].join(' and ') + (d.startPlace.isNotEmpty && (d.distanceKm > 0 || dur.isNotEmpty) ? ' after leaving ${d.startPlace}' : ''),
        onShowOnMap: (e) {
          Navigator.of(context).pop();
          _showOnMap(e);
        },
      ),
    );
  }

  void _openStory(JourneyData d, StoryFilter filter) {
    if (context.featureOnNow('declutterMerge')) {
      _openJourneyDetails(d, initialTab: 1, filter: filter);
      return;
    }
    final dur = d.durationMs > 0 ? formatDuration(Duration(milliseconds: d.durationMs)) : '';
    JourneyStoryScreen.open(
      context,
      JourneyStoryScreen(
        title: widget.trip.tripName,
        events: _events,
        lat: d.lat,
        lng: d.lng,
        sunriseMs: d.sunriseMs,
        initialFilter: filter,
        finishPlace: d.finishPlace,
        finishMs: d.endMs > d.startMs ? d.endMs : 0,
        finishLine: [
          if (d.distanceKm > 0) '${d.distanceKm.round()} km',
          if (dur.isNotEmpty) dur,
        ].join(' and ') + (d.startPlace.isNotEmpty && (d.distanceKm > 0 || dur.isNotEmpty) ? ' after leaving ${d.startPlace}' : ''),
        onShowOnMap: (e) {
          Navigator.of(context).pop();
          _showOnMap(e);
        },
      ),
    );
  }

  void _openCrew(JourneyData d, String? myId) {
    final hm = DateFormat('HH:mm');
    final me = _memberFor(_report, myId);
    final waits = _events.where((e) => e.type == 'STOPPED' && e.userId == myId).toList()..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    final started = me == null ? 0 : (me.firstFixAt > 0 ? me.firstFixAt : me.joinedAt);
    JourneyCrewScreen.open(
      context,
      JourneyCrewScreen(
        title: d.title,
        groupId: widget.trip.groupId,
        crew: d.crew,
        colors: _colors,
        myId: myId,
        speedLimitKmh: _report?.speedLimitKmh ?? 0,
        myLines: [
          if (started > 0) (hm.format(DateTime.fromMillisecondsSinceEpoch(started)), ['Started', if (me!.startPlace.isNotEmpty) me.startPlace].join(', ')),
          for (final w in waits.take(4))
            (hm.format(DateTime.fromMillisecondsSinceEpoch(w.startedAt)), [formatDuration(Duration(milliseconds: w.durationMs)), if (w.placeName.isNotEmpty) w.placeName].join(', ')),
          if (waits.length > 4) ('', 'and ${waits.length - 4} more ${waits.length - 4 == 1 ? 'stop' : 'stops'}'),
        ],
        onReplay: widget.trip.groupId.isEmpty ? null : _relive,
      ),
    );
  }

  /// v3.65: the rider's summary tab as the ride journey (admins keep the group summary).
  Widget _journeySummary(String? myId) {
    final r = _report;
    final t = widget.trip;
    final d = _journey(myId);
    final error = _error;
    final others = r == null ? const <MemberReport>[] : [for (final m in r.members) if (m.userId != myId) m];
    final raw = _sketch(myId);
    // The existing report parts, unchanged, on the app's own surface under the journey.
    final details = <Widget>[
      if (t.isEstimate && r == null && !_loading) Text('From your phone. The full report is ready a minute after the ride.', style: AppText.caption),
      if (context.featureOn('exploreRoutes') && raw.points.length >= 2)
        ShareRouteCard(
          track: [for (final p in raw.points) (p.latitude, p.longitude)],
          endedAt: t.endTimeEpochMs > 0 ? DateTime.fromMillisecondsSinceEpoch(t.endTimeEpochMs) : null,
          durationMin: d.movingMs > 0 ? (d.movingMs / 60000).round() : null,
        ),
      // v3.62 rider feed: post this ride (ends and private places are cut by the composer); hidden while `riderFeed` is off.
      if (!widget.adminView && raw.points.length >= 2)
        PostThisRideCard(track: [for (final p in raw.points) (p.latitude, p.longitude)], title: t.tripName, durationMin: d.movingMs > 0 ? (d.movingMs / 60000).round() : null),
      if (t.groupId.isNotEmpty) _afterRidePlaces(t.groupId),
      if (t.groupId.isNotEmpty) RideChatHistory(groupId: t.groupId, myUserId: myId ?? ''),
      const SizedBox(height: 16),
      _moreDetails(r, _memberFor(r, myId), myId),
      if (_stats?.safety != null && context.featureOn('safetyReport')) ...[
        const SizedBox(height: 16),
        RideSafetySummaryCard(summary: _stats!.safety!),
      ],
      if (_reviewChecked && (_review != null || _canReview)) ...[
        const SizedBox(height: 16),
        _reviewCard(),
      ],
    ];
    final declutter = context.featureOn('declutterMerge');
    final hasLocalRoute = _localTrackpoints().points.length >= 2;
    final canRelive = t.groupId.isNotEmpty || (declutter && hasLocalRoute);
    return JourneySummaryView(
      key: const Key('journey_summary'),
      data: d,
      groupId: t.groupId,
      rideKey: t.groupId.isNotEmpty ? t.groupId : t.tripId,
      rodeWith: [for (final m in others) JourneyRider(m.userId, m.name, _colors[m.userId])],
      rideKind: rideKindOf(r?.rideKind ?? t.rideKind),
      tripDay: r != null ? r.tripDay : t.tripDay,
      banner: error == null ? null : RideAlert(tier: AlertTier.normal, title: 'Could not load the group report', message: error, actionLabel: 'Try again', onAction: _load),
      onRelive: canRelive ? _relive : null,
      onShare: _preparingCard ? null : _openShareCard,
      onRoute: () => declutter
          ? _openJourneyDetails(d, initialTab: 0)
          : JourneyStopsScreen.open(context, JourneyStopsScreen(title: d.title, data: d, onPlay: t.groupId.isEmpty ? null : _relive)),
      onExpenses: t.groupId.isEmpty ? null : () => ExpensesScreen.open(context, groupId: t.groupId, rideName: t.tripName),
      onRate: _openReview,
      onStory: (f) => _openStory(d, f),
      onCrew: d.crew.isEmpty ? null : () => _openCrew(d, myId),
      footer: context.revRedesign && !widget.adminView
          // v3.62 wave 5 (boards After_Journey, After_Customise): the rider's own sections; the detail cards are the
          // same widgets. The admin view keeps the old layout.
          ? [JourneyExtrasV362(rideId: t.groupId, rideName: t.tripName, details: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: details))]
          : [
        // v3.57.6: a normal app section (the detail cards are the app's own cards on the page background).
        const JourneyHeader('Ride details'),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: details),
      ],
    );
  }

  /// My recorded route (saved on the phone, else from the server), cut at
  /// signal gaps. Never the planned line: a sketch of the plan would show
  /// roads that were not ridden. Without a recorded route there is no sketch.
  ({List<LatLng> points, Set<int> breaks}) _sketch(String? myId) {
    final mine = TripBreadcrumbPoint.pieces(widget.trip.breadcrumbTrail);
    final joined = RideShareData.joinPieces([for (final p in mine) [for (final q in p) LatLng(q.lat, q.lng)]]);
    if (joined.points.length >= 2) return joined;
    for (final tr in _tracks ?? const <ReplayTrack>[]) {
      if (tr.userId != myId) continue;
      final s = RideShareData.joinPieces([for (final p in tr.split().pieces) [for (final q in p) LatLng(q.lat, q.lng)]]);
      if (s.points.length >= 2) return s;
    }
    return joined; // 0 or 1 point: the painter draws nothing or one dot
  }

  static MemberReport? _memberFor(TripReportModel? r, String? userId) {
    if (r == null || userId == null) return null;
    for (final m in r.members) {
      if (m.userId == userId) return m;
    }
    return null;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Highlights [e] on the route map, in place (switches to the Route tab).
  void _showOnMap(TimelineEventModel e) {
    setState(() => _highlight = e);
    if (_tabs.index != 1) _tabs.animateTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final myId = context.read<AuthService>().currentUserId;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        foregroundColor: AppTheme.text,
        title: Text(widget.trip.tripName, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.adminView)
            IconButton(tooltip: 'Share summary', icon: Icon(Icons.ios_share_rounded, color: AppTheme.accentText), onPressed: _shareSummary)
          else
            IconButton(
              tooltip: 'Share ride',
              icon: _preparingCard
                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accentText))
                  : Icon(Icons.ios_share_rounded, color: AppTheme.accentText),
              onPressed: _preparingCard ? null : _openShareCard,
            ),
          if (!widget.adminView)
            IconButton(
              tooltip: 'Share my route (GPX)',
              icon: _sharing
                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accentText))
                  : Icon(Icons.route_outlined, color: AppTheme.accentText),
              onPressed: _sharing ? null : _shareGpx,
            ),
          if (!widget.adminView)
            IconButton(
              tooltip: 'Rate this ride',
              // warnText (not Colors.amber): readable on the light theme in sunlight.
              icon: Icon(Icons.rate_review_outlined, color: AppTheme.warnText),
              onPressed: _openReview,
            ),
          // v3.63 trip planning lite: the ride's shared expenses (open 30 days after the ride).
          if (!widget.adminView && widget.trip.groupId.isNotEmpty)
            IconButton(
              key: const Key('report_expenses'),
              tooltip: 'Ride expenses',
              icon: Icon(Icons.receipt_long_rounded, color: AppTheme.accentText),
              onPressed: () => ExpensesScreen.open(context, groupId: widget.trip.groupId, rideName: widget.trip.tripName),
            ),
          if (!context.featureOn('declutterMerge'))
            IconButton(
              key: const Key('report_replay_appbar'),
              tooltip: '2D Replay & Scrubber',
              icon: Icon(
                Icons.slow_motion_video_rounded,
                color: AppTheme.accentText,
              ),
              onPressed: () {
                final local = _localTrackpoints();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReplayScreen(
                      title: widget.trip.tripName,
                      trackpoints: local.points,
                      breaks: local.breaks,
                    ),
                  ),
                );
              },
            ),
        ],
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppTheme.brand,
          indicatorWeight: 3,
          dividerColor: AppTheme.border,
          labelColor: AppTheme.accentText,
          unselectedLabelColor: AppTheme.muted,
          labelStyle: const TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 14, fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 14, fontWeight: FontWeight.w700),
          tabs: const [Tab(text: 'Summary'), Tab(text: 'Route')],
        ),
      ),
      body: LoadingState(
        loading: _loading,
        child: TabBarView(
          controller: _tabs,
          physics: const NeverScrollableScrollPhysics(), // the map needs horizontal drags
          children: [
            _summary(myId),
            _RouteView(
              groupId: widget.trip.groupId,
              title: widget.trip.tripName,
              colors: _colors,
              names: _names,
              events: _events,
              plan: _plan,
              report: _report,
              myUserId: myId,
              eventsLoading: _loading,
              highlight: _highlight,
              onHighlight: (e) => setState(() => _highlight = e),
              onTracks: (tracks) => _tracks = tracks,
            ),
          ],
        ),
      ),
    );
  }

  Widget _afterRidePlaces(String groupId) {
    final places = Provider.of<PlaceReviewService?>(context, listen: false);
    final on = context.featureOn('placeReviews') && context.featureOn('reviewPrompt');
    if (places == null || !on) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: places,
      builder: (context, _) => places.afterRidePrompts(enabled: on, rideId: groupId).isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 20),
              child: DsCard(child: AfterRidePlaceReviews(service: places, enabled: on, rideId: groupId)),
            ),
    );
  }

  /// Longest wait of [userId] from the timeline, when the report does not have it.
  int? _longestFromEvents(String? userId) {
    if (userId == null) return null;
    int? best;
    for (final e in _events) {
      if (e.type != 'STOPPED' || e.userId != userId) continue;
      if (best == null || e.durationMs > best) best = e.durationMs;
    }
    return best;
  }

  Widget _summary(String? myId) {
    if (!widget.adminView) return _journeySummary(myId);
    final r = _report;
    final t = widget.trip;
    final me = _memberFor(r, myId);
    final dateFmt = DateFormat('EEE d MMM yyyy, HH:mm');
    String dur(int ms) => formatDuration(Duration(milliseconds: ms));

    final stops = me?.stops ?? t.stopCount;
    final moving = me?.movingMs ?? t.movingMs;
    final rest = me?.restMs ?? t.restMs;
    final longest = me != null && me.longestStopMs > 0 ? me.longestStopMs : _longestFromEvents(myId);
    final avg = me?.avgMovingKmh ?? t.avgSpeedKmh;
    final hasTimes = me != null || moving > 0 || rest > 0;
    final sketch = widget.adminView ? (points: const <LatLng>[], breaks: const <int>{}) : _sketch(myId);

    final pillionM = (me?.pillionDistanceM ?? 0) > 0
        ? me!.pillionDistanceM!
        : (_stats?.pillionM ?? 0.0);
    final totalDistM = me?.distanceM ?? t.totalDistanceKm * 1000;
    final riddenM = (me?.riddenDistanceM ?? _stats?.riddenM ?? (totalDistM - pillionM)).clamp(0.0, totalDistM);

    final heroStats = <_HeroStat>[
      if (pillionM > 0) ...[
        _HeroStat(label: 'Ridden', value: formatDistance(riddenM)),
        _HeroStat(label: 'Pillion', value: formatDistance(pillionM)),
      ] else
        _HeroStat(label: 'Distance', value: formatDistance(totalDistM)),
      _HeroStat(label: 'Duration', value: dur(me?.durationMs ?? (t.endTimeEpochMs - t.startTimeEpochMs))),
      _HeroStat(label: 'Average speed', value: avg > 0 ? '${avg.round()} km/h' : '-'),
    ];
    final cells = <Widget>[
      _StatCard(label: 'Riding time', value: hasTimes ? dur(moving) : '-'),
      _StatCard(label: 'Rest time', value: hasTimes ? dur(rest) : '-'),
      _StatCard(label: stops == 1 ? 'Stop' : 'Stops', value: '$stops'),
      _StatCard(label: 'Longest stop', value: longest != null && longest > 0 ? dur(longest) : (stops == 0 ? 'None' : '-')),
    ];
    final route = t.startLocationName.isNotEmpty || t.destinationName.isNotEmpty
        ? '${t.startLocationName.isEmpty ? 'Start' : t.startLocationName} to ${t.destinationName.isEmpty ? 'destination' : t.destinationName}'
        : null;
    final others = r == null ? const <MemberReport>[] : [for (final m in r.members) if (m.userId != myId) m];

    final error = _error;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          // The Scaffold body has no bottom SafeArea: keep the last card above the system nav bar.
          padding: dsScreenPadding.copyWith(bottom: dsScreenPadding.bottom + MediaQuery.paddingOf(context).bottom),
          children: [
            if (error != null) ...[
              RideAlert(tier: AlertTier.normal, title: 'Could not load the group report', message: error, actionLabel: 'Try again', onAction: _load),
              const SizedBox(height: 18),
            ],
            if (route != null)
              Text(route, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 20)),
            Padding(
              padding: EdgeInsets.only(top: route == null ? 0 : 2),
              child: Text(dateFmt.format(DateTime.fromMillisecondsSinceEpoch(t.startTimeEpochMs)), style: AppText.label),
            ),
            const SizedBox(height: 18),
            if (widget.adminView)
              DsCard(
                child: RouteSummary(
                  distanceKm: (r?.distanceM ?? t.totalDistanceKm * 1000) / 1000,
                  duration: Duration(milliseconds: r?.durationMs ?? (t.endTimeEpochMs - t.startTimeEpochMs)),
                  stops: r?.plannedStops ?? t.stopCount,
                  riders: r?.memberCount ?? t.riderCount,
                ),
              )
            else ...[
              Semantics(header: true, child: DsSectionHeader('Your ride')),
              const SizedBox(height: 10),
              DsHeroCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (sketch.points.length >= 2) ...[
                      AspectRatio(
                        aspectRatio: 350 / 110,
                        child: CustomPaint(
                          painter: RouteSketchPainter(
                            points: sketch.points,
                            breaks: sketch.breaks,
                            lineColor: Colors.white.withValues(alpha: 0.9),
                            startColor: Colors.white,
                            endColor: Colors.white,
                            ringColor: AppTheme.brand,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < heroStats.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(child: heroStats[i]),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _StatGrid(children: cells),
              if (t.isEstimate && r == null && !_loading)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s12),
                  child: Text('From your phone. The full report is ready a minute after the ride.', style: AppText.caption),
                ),
            ],
            // v3.59 Explore: offer to share this ride's route when it reached an Explore place (opt-in).
            if (!widget.adminView && context.featureOn('exploreRoutes') && sketch.points.length >= 2)
              ShareRouteCard(
                track: [for (final p in sketch.points) (p.latitude, p.longitude)],
                endedAt: t.endTimeEpochMs > 0 ? DateTime.fromMillisecondsSinceEpoch(t.endTimeEpochMs) : null,
                durationMin: moving > 0 ? (moving / 60000).round() : null,
              ),
            // v3.62 rider feed: post this ride (the composer cuts the ends and private places); hidden while `riderFeed` is off.
            if (!widget.adminView && sketch.points.length >= 2)
              PostThisRideCard(track: [for (final p in sketch.points) (p.latitude, p.longitude)], title: t.tripName, durationMin: moving > 0 ? (moving / 60000).round() : null),
            // 3.55 follow-up: the place questions of this ride not answered yet (kept on the phone
            // for 7 days, at most 2; admin switches placeReviews and reviewPrompt).
            if (!widget.adminView && t.groupId.isNotEmpty) _afterRidePlaces(t.groupId),
            if (!widget.adminView && r != null && others.isNotEmpty) ...[
              const SizedBox(height: 20),
              Semantics(header: true, child: DsSectionHeader('Rode with')),
              const SizedBox(height: 10),
              _RodeWithCard(groupId: widget.trip.groupId, members: others, colors: _colors, allArrived: r.arrived >= r.memberCount, arrived: r.arrived, total: r.memberCount),
            ],
            // 3.55 ride chat: the ride's messages stay visible after the ride (kept on this phone).
            if (!widget.adminView && t.groupId.isNotEmpty) RideChatHistory(groupId: t.groupId, myUserId: myId ?? ''),
            const SizedBox(height: 20),
            _moreDetails(r, me, myId),
            // 3.55 ride safety report: my own phone's summary, never uploaded.
            if (!widget.adminView && _stats?.safety != null && context.featureOn('safetyReport')) ...[
              const SizedBox(height: 20),
              RideSafetySummaryCard(summary: _stats!.safety!),
            ],
            if (!widget.adminView && _reviewChecked && (_review != null || _canReview)) ...[
              const SizedBox(height: 20),
              _reviewCard(),
            ],
            const SizedBox(height: 20),
            FitRow(gap: 10, children: [DsButton(
                    label: 'Share',
                    icon: Icons.ios_share_rounded,
                    tone: DsButtonTone.outline,
                    fontSize: 15,
                    onPressed: widget.adminView ? _shareSummary : (_preparingCard ? null : _openShareCard),
                  ), DsButton(
                    label: 'Done',
                    fontSize: 15,
                    onPressed: () => Navigator.of(context).maybePop(),
                  )]),
          ],
        ),
      ),
    );
  }

  /// "Your review": its moderation status (and the admin's reason), or a prompt to write one.
  Widget _reviewCard() {
    final rv = _review;
    if (rv == null && _offerQuick) return _quickReviewCard();
    return DsCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.rate_review_outlined, color: AppTheme.accentText),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(rv == null ? 'Rate this ride' : 'Your review', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: Space.s4),
                if (rv == null)
                  Text('Tell other riders about it. Shown after a quick check.', style: AppText.caption)
                else ...[
                  TripReviewStatusChip(status: rv.status),
                  const SizedBox(height: Space.s4),
                  Text(rv.statusMessage, style: AppText.caption),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.s8),
          TextButton(
            onPressed: _openReview,
            child: Text(rv == null ? 'Review' : 'Edit'),
          ),
        ],
      ),
    );
  }

  /// 3.55: "How was the ride?" (engagement templates) with "Rate" and "Not now".
  Widget _quickReviewCard() {
    final cfg = EngagementService.instance?.config ?? EngagementConfig.defaults;
    final lang = L10n.current;
    return DsCard(
      key: const ValueKey('report_quick_review'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.star_outline_rounded, color: AppTheme.accentText),
            const SizedBox(width: Space.s12),
            Expanded(child: Text(cfg.text('tripTitle', lang), style: AppText.title)),
          ]),
          const SizedBox(height: Space.s4),
          Text(cfg.text('tripSubtitle', lang), style: AppText.caption),
          const SizedBox(height: Space.s12),
          FitRow(gap: Space.s12, children: [DsButton(label: 'Not now', tone: DsButtonTone.outline, onPressed: _dismissQuick), DsButton(key: const ValueKey('report_quick_review_rate'), label: 'Rate', icon: Icons.star_rounded, onPressed: _openQuickReview)]),
        ],
      ),
    );
  }

  Widget _moreDetails(TripReportModel? r, MemberReport? me, String? myId) {
    final t = widget.trip;
    String dur(int ms) => formatDuration(Duration(milliseconds: ms));
    final extra = <Widget>[
      _StatCard(value: '${(me?.maxKmh ?? t.topSpeedKmh).round()} km/h', label: 'Top speed'),
      if ((r?.speedLimitKmh ?? 0) > 0)
        _StatCard(
          value: (me?.overspeedCount ?? 0) == 0 ? 'Never' : '${me!.overspeedCount} times',
          label: 'Over ${r!.speedLimitKmh} km/h${(me?.overspeedMs ?? 0) > 0 ? ', ${dur(me!.overspeedMs)}' : ''}',
          valueColor: (me?.overspeedCount ?? 0) == 0 ? AppTheme.accentText : AppTheme.warnText,
        ),
      if (t.riderCount > 1 || (r?.memberCount ?? 0) > 1) _StatCard(value: '${r?.memberCount ?? t.riderCount}', label: 'Riders'),
    ];
    final hardStops = _stats?.hardStops ?? 0;
    final children = <Widget>[
      if (!widget.adminView) ...[
        _StatGrid(children: extra),
        // Hard braking count from this phone's sensors (3.16, item 14): rider only, never shared.
        if (hardStops > 0)
          Padding(
            padding: const EdgeInsets.only(top: Space.s12),
            child: Row(
              children: [
                Icon(Icons.speed_rounded, size: 20, color: AppTheme.accentText),
                const SizedBox(width: Space.s8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(hardStopsText(hardStops), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      Text(hardStopsHint, style: AppText.caption),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (me != null && !me.trackAvailable)
          Padding(
            padding: const EdgeInsets.only(top: Space.s12),
            child: Text('No route from your phone. Distance and time are estimates.',
                style: AppText.caption.copyWith(color: AppTheme.warnText)),
          ),
        const SizedBox(height: Space.s16),
      ],
      if (r != null) ..._groupDetails(r, myId)
      else if (!_loading && _error == null)
        Text('The group report is being prepared. It is ready about a minute after the trip ends.', style: AppText.caption),
    ];
    return DsCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        title: Text('More details', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
        subtitle: Text(widget.adminView ? 'The group and every rider' : 'Top speed, the group and every rider', style: AppText.caption),
        iconColor: AppTheme.accentText,
        collapsedIconColor: AppTheme.muted,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  List<Widget> _groupDetails(TripReportModel r, String? myId) {
    String dur(int ms) => formatDuration(Duration(milliseconds: ms));
    final summary = [
      '${r.memberCount} riders',
      '${r.arrived} arrived',
      if (r.plannedStops > 0) '${r.visitedStops} of ${r.plannedStops} stops',
      if (r.sos > 0) '${r.sos} SOS',
    ].join(', ');
    return [
      Semantics(header: true, child: Text('The group', style: AppText.overline)),
      const SizedBox(height: Space.s4),
      Text(summary, style: AppText.body),
      const SizedBox(height: Space.s8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingTextStyle: AppText.label.copyWith(fontWeight: FontWeight.w600),
          dataTextStyle: AppText.body.copyWith(fontSize: 14),
          dividerThickness: 1,
          columnSpacing: Space.s16,
          horizontalMargin: Space.s8,
          columns: const [
            DataColumn(label: Text('Rider')),
            DataColumn(label: Text('Distance'), numeric: true),
            DataColumn(label: Text('Riding'), numeric: true),
            DataColumn(label: Text('Stopped'), numeric: true),
            DataColumn(label: Text('Stops'), numeric: true),
            DataColumn(label: Text('Avg'), numeric: true),
            DataColumn(label: Text('Top'), numeric: true),
            DataColumn(label: Text('Behind group'), numeric: true),
            DataColumn(label: Text('No signal'), numeric: true),
            DataColumn(label: Text('Over limit'), numeric: true),
            DataColumn(label: Text('Arrived')),
          ],
          rows: [
            for (final m in r.members)
              DataRow(cells: [
                DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                  RiderAvatar(name: m.name, color: _colors[m.userId], size: 24),
                  const SizedBox(width: Space.s8),
                  Text(m.userId == myId ? '${m.name} (you)' : m.name),
                ])),
                DataCell(Text(m.trackAvailable ? formatDistance(m.distanceM) : 'n/a')),
                DataCell(Text(dur(m.movingMs))),
                DataCell(Text(dur(m.restMs))),
                DataCell(Text('${m.stops}')),
                DataCell(Text(m.trackAvailable ? '${m.avgMovingKmh.round()}' : 'n/a')),
                DataCell(Text(m.trackAvailable ? '${m.maxKmh.round()}' : 'n/a')),
                DataCell(Text(m.separatedMs > 0 ? dur(m.separatedMs) : '-')),
                DataCell(Text(m.offlineMs > 0 ? dur(m.offlineMs) : '-')),
                DataCell(Text(
                  m.overspeedCount > 0 ? '${m.overspeedCount} times, ${dur(m.overspeedMs)}, top ${m.overspeedMaxKmh.round()}' : '-',
                  style: m.overspeedCount > 0 ? TextStyle(color: AppTheme.warnText, fontWeight: FontWeight.w700) : null,
                )),
                DataCell(Text(m.reachedDestination ? 'Yes' : 'No',
                    style: TextStyle(color: m.reachedDestination ? AppTheme.accentText : AppTheme.muted, fontWeight: FontWeight.w700))),
              ]),
          ],
        ),
      ),
      const SizedBox(height: Space.s4),
      Text(
          'Distance, average and top speed (km/h) come from each rider\'s recorded route. n/a: that phone did not upload a route.'
          '${r.speedLimitKmh > 0 ? ' Over limit: times above the group limit of ${r.speedLimitKmh} km/h, total time and top speed.' : ''}',
          style: AppText.caption),
      const SizedBox(height: Space.s16),
      Semantics(header: true, child: Text('Every rider: where they started, waited and finished', style: AppText.overline)),
      const SizedBox(height: Space.s8),
      for (final m in r.members) _riderCard(m, myId),
    ];
  }

  /// One rider's day: start, every wait (when, how long, why, where), finish.
  Widget _riderCard(MemberReport m, String? myId) {
    final c = _colors[m.userId] ?? AppTheme.accentText;
    final hm = DateFormat('HH:mm');
    String dur(int ms) => formatDuration(Duration(milliseconds: ms));
    String at(int ms) => ms > 0 ? hm.format(DateTime.fromMillisecondsSinceEpoch(ms)) : '';
    final waits = _events.where((e) => e.userId == m.userId && e.type == 'STOPPED').toList()..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    final started = m.firstFixAt > 0 ? m.firstFixAt : m.joinedAt;
    Widget row(IconData icon, Color iconColor, String text, {VoidCallback? onTap}) {
      final line = Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 16, color: iconColor)),
          const SizedBox(width: Space.s8),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: onTap == null ? AppTheme.text2 : AppTheme.text))),
          if (onTap != null) Icon(Icons.map_outlined, size: 16, color: AppTheme.accentText),
        ]),
      );
      if (onTap == null) return line;
      return Semantics(
        button: true,
        hint: 'Show on map',
        child: InkWell(
          onTap: onTap,
          borderRadius: Radii.smAll,
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Align(alignment: Alignment.centerLeft, child: line)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DsCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            RiderAvatar(name: m.name, color: c, size: 32),
            const SizedBox(width: Space.s8),
            Expanded(
              child: Text(m.userId == myId ? '${m.name} (you)' : m.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            ),
            if (m.reachedDestination) const DsChip('Arrived'),
          ]),
          const SizedBox(height: Space.s8),
          Text(
            m.trackAvailable
                ? '${formatDistance(m.distanceM)} · riding ${dur(m.movingMs)} · waited ${waits.length} ${waits.length == 1 ? 'time' : 'times'}, ${dur(m.restMs)}'
                : 'No route from this phone. Waits come from live updates.',
            style: AppText.caption.copyWith(color: m.trackAvailable ? AppTheme.text : AppTheme.warnText),
          ),
          const SizedBox(height: Space.s4),
          row(Icons.play_circle_outline_rounded, c, ['Started ${at(started)}', if (m.startPlace.isNotEmpty) m.startPlace].join(' · ')),
          for (final w in waits)
            row(
              Icons.pause_circle_outline_rounded,
              c,
              [
                '${at(w.startedAt)} to ${at(w.endedAt ?? (w.startedAt + w.durationMs))}, ${dur(w.durationMs)}',
                if (w.dataString('reason').isNotEmpty) TimelineText.reason(w.dataString('reason')),
                if (w.placeName.isNotEmpty) w.placeName,
              ].join(' · '),
              onTap: w.hasPlace ? () => _showOnMap(w) : null,
            ),
          row(
            m.reachedDestination ? Icons.sports_score_rounded : Icons.flag_rounded,
            m.reachedDestination ? AppTheme.accentText : c,
            [
              m.reachedDestination ? 'Reached the destination' : 'Finished',
              if (m.lastFixAt > 0) at(m.lastFixAt),
              if (m.endPlace.isNotEmpty) m.endPlace,
            ].join(' · '),
          ),
        ]),
      ),
    );
  }
}

/// One stat on the teal hero card: small pale label, 24/800 white value.
class _HeroStat extends StatelessWidget {
  final String label;
  final String value;
  const _HeroStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: DsHeroCard.overline, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, height: 1.3),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w600,
              height: 1.15,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// A stat card (card fill, 2 px border, 18 px radius): label over a 22/800 value.
class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  const _StatCard({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              style: AppText.title.copyWith(fontSize: 22, color: valueColor, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stat cards, two per row on a phone and four on a wide screen.
class _StatGrid extends StatelessWidget {
  final List<Widget> children;
  const _StatGrid({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 600 ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * 10) / cols;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final m in children) SizedBox(width: w, child: m),
      ]);
    });
  }
}

/// "Rode with": the other riders' avatars (overlapping, in their map
/// colours), their first names and whether everyone reached the destination.
class _RodeWithCard extends StatelessWidget {
  final List<MemberReport> members;
  final Map<String, Color> colors;
  final bool allArrived;
  final int arrived;
  final int total;

  /// v3.64 profiles everywhere: the ride's id (riders' pictures; a tap opens their profile).
  final String groupId;

  const _RodeWithCard({this.groupId = '', required this.members, required this.colors, required this.allArrived, required this.arrived, required this.total});

  static const int maxAvatars = 4;

  /// "Sandeep & Arjun", "Sandeep, Arjun & Kiran", "Sandeep, Arjun +3" (pure, for tests).
  static String namesLine(List<String> names) {
    final n = [for (final x in names) if (x.trim().isNotEmpty) x.trim().split(' ').first];
    if (n.isEmpty) return '';
    if (n.length == 1) return n.single;
    if (n.length == 2) return '${n[0]} & ${n[1]}';
    if (n.length == 3) return '${n[0]}, ${n[1]} & ${n[2]}';
    return '${n[0]}, ${n[1]} +${n.length - 2}';
  }

  @override
  Widget build(BuildContext context) {
    final shown = members.take(maxAvatars).toList();
    final more = members.length - shown.length;
    final names = namesLine([for (final m in members) m.name]);
    final line = allArrived ? 'Everyone arrived safely' : '$arrived of $total reached the destination';
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          SizedBox(
            height: 40,
            width: 40.0 + (shown.length - 1) * 30.0 + (more > 0 ? 30.0 : 0.0),
            child: Stack(
              children: [
                for (var i = 0; i < shown.length; i++)
                  Positioned(
                    left: i * 30.0,
                    child: groupId.isEmpty
                        ? DsAvatar(initialsOf(shown[i].name), size: 40, ringColor: colors[shown[i].userId])
                        : GroupRiderAvatar(groupId: groupId, userId: shown[i].userId, name: shown[i].name, size: 29, ringColor: colors[shown[i].userId], overLiveRide: false, tappable: false),
                  ),
                if (more > 0)
                  Positioned(
                    left: shown.length * 30.0,
                    child: DsAvatar('+$more', size: 40, ringColor: AppTheme.border2),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(names.isEmpty ? '${members.length} riders' : names, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 1),
                Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The trip on one map with the timeline under it (beside it in landscape).
/// The map shows each rider's route in their colour, the planned route
/// dashed, their start and finish, where they waited (long rests marked),
/// where they left the route, the planned stops and the destination.
/// Tapping a timeline entry or a map symbol highlights it here.
class _RouteView extends StatefulWidget {
  final String groupId;
  final String title;
  final Map<String, Color> colors;
  final Map<String, String> names;
  final List<TimelineEventModel> events;
  final TripPlan? plan;
  final TripReportModel? report;
  final String? myUserId;
  final bool eventsLoading;
  final TimelineEventModel? highlight;
  final ValueChanged<TimelineEventModel?> onHighlight;

  /// The loaded routes, kept by the screen for the share card sketch.
  final ValueChanged<List<ReplayTrack>>? onTracks;

  const _RouteView({
    required this.groupId,
    required this.title,
    required this.colors,
    required this.names,
    required this.events,
    required this.plan,
    required this.report,
    required this.myUserId,
    required this.eventsLoading,
    required this.highlight,
    required this.onHighlight,
    this.onTracks,
  });

  @override
  State<_RouteView> createState() => _RouteViewState();
}

class _RouteViewState extends State<_RouteView> with AutomaticKeepAliveClientMixin {
  final GlobalKey<TripRouteMapState> _mapKey = GlobalKey<TripRouteMapState>();
  List<ReplayTrack> _tracks = [];
  TripPlan? _trackPlan;
  bool _loading = true;
  String? _error;
  Set<String>? _visible; // null = everyone

  // Derived lists, rebuilt only when the events or the plan change.
  List<TimelineEventModel>? _eventsFor;
  List<TimelineEventModel> _stops = const [];
  List<TimelineEventModel> _deviations = const [];
  TripPlan? _lineFor;
  List<LatLng> _planned = const [];

  /// The planned route is an optional, faint layer ("Planned"), off by default:
  /// the map shows what was ridden.
  bool _showPlanned = false;

  @override
  bool get wantKeepAlive => true; // keep the loaded routes when switching tabs

  @override
  void initState() {
    super.initState();
    _load();
  }

  TripPlan? get _plan => _trackPlan ?? widget.plan;

  Future<void> _load() async {
    if (_error != null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await context.read<ApiClient>().get('/convoys/${widget.groupId}/tracks?simplify=8', timeout: const Duration(seconds: 25));
      final list = (res is Map ? res['tracks'] : null) as List? ?? const [];
      final tracks = list.whereType<Map>().map((m) => ReplayTrack.fromJson(Map<String, dynamic>.from(m), segmented: res is Map && res['segmented'] == true)).where((t) => t.points.length >= 2).toList();
      if (!mounted) return;
      widget.onTracks?.call(tracks);
      setState(() {
        _tracks = tracks;
        _trackPlan = res is Map ? TripPlan.fromJson(res['plan']) : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = 'Could not load the routes.'; _loading = false; });
    }
  }

  void _derive() {
    if (!identical(_eventsFor, widget.events)) {
      _eventsFor = widget.events;
      _stops = widget.events.where((e) => e.type == 'STOPPED' && e.hasPlace).toList();
      _deviations = widget.events.where((e) => e.type == 'OFF_ROUTE' && e.hasPlace).toList();
    }
    final p = _plan;
    if (!identical(_lineFor, p)) {
      _lineFor = p;
      _planned = TripRouteMap.plannedLineOf(p);
    }
  }

  String _name(String userId) => widget.names[userId]?.isNotEmpty == true ? widget.names[userId]! : 'A rider';

  static String _hm(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));
  static String _dur(int ms) => formatDuration(Duration(milliseconds: ms));

  void _sheet(String title, List<String> lines) {
    showAppSheet<void>(
      context,
      isScrollControlled: true,
      title: title,
      builder: (_) => SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final l in lines)
            Padding(padding: const EdgeInsets.only(bottom: Space.s8), child: Text(l, style: AppText.body.copyWith(color: AppTheme.text2))),
        ]),
      ),
    );
  }

  void _onPlanStop(PlanStop s) {
    final lines = <String>[];
    if (s.isSkipped) lines.add('Skipped by the trip owner or the Lead.');
    final ids = {...widget.names.keys, ...s.arrivals.keys};
    for (final id in ids) {
      final a = s.arrivals[id];
      final who = a?.name.isNotEmpty == true ? a!.name : _name(id);
      if (a == null) {
        lines.add('$who: did not reach it');
      } else if (a.reached) {
        lines.add(a.leftAt > 0
            ? '$who: arrived ${_hm(a.arrivedAt)}, left ${_hm(a.leftAt)} (${_dur(a.leftAt - a.arrivedAt)})'
            : '$who: arrived ${_hm(a.arrivedAt)}');
      } else if (a.passed) {
        lines.add('$who: rode past at ${_hm(a.passedAt)}');
      }
    }
    _sheet(s.name.isEmpty ? StopKind.fromCategory(s.category).label : s.name, lines);
  }

  void _onRiderEnd(ReplayTrack t, bool start) {
    final p = start ? t.points.first : t.points.last;
    MemberReport? m;
    for (final x in widget.report?.members ?? const <MemberReport>[]) {
      if (x.userId == t.userId) m = x;
    }
    final place = m == null ? '' : (start ? m.startPlace : m.endPlace);
    _sheet('${_name(t.userId)} ${start ? 'started' : 'finished'} at ${_hm(p.ts)}', [
      DateFormat('EEE d MMM').format(DateTime.fromMillisecondsSinceEpoch(p.ts)),
      if (place.isNotEmpty) place,
    ]);
  }

  Future<void> _pickRiders() async {
    final all = _tracks.map((t) => t.userId).toSet();
    await showAppSheet<void>(
      context,
      title: 'Riders on the map',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: Space.s8, runSpacing: Space.s8, children: [
              for (final t in _tracks)
                FilterChip(
                  avatar: RiderAvatar(name: _name(t.userId), color: widget.colors[t.userId], size: 24),
                  label: Text(t.userId == widget.myUserId ? '${_name(t.userId)} (you)' : _name(t.userId), maxLines: 1, overflow: TextOverflow.ellipsis),
                  selected: _visible == null || _visible!.contains(t.userId),
                  onSelected: (_) {
                    if (!mounted) return;
                    setState(() {
                      final v = _visible ?? Set<String>.from(all);
                      if (!v.remove(t.userId)) v.add(t.userId);
                      _visible = v.length == all.length ? null : v;
                    });
                    setSheet(() {});
                  },
                  showCheckmark: true,
                  checkmarkColor: AppTheme.text,
                  selectedColor: (widget.colors[t.userId] ?? AppTheme.accentText).withValues(alpha: 0.18),
                  backgroundColor: AppTheme.card,
                  labelStyle: AppText.label.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700),
                  side: BorderSide(color: AppTheme.border, width: 2),
                  shape: const RoundedRectangleBorder(borderRadius: Radii.mdAll),
                ),
            ]),
            const SizedBox(height: Space.s16),
            DsButton(label: 'Done', onPressed: () => Navigator.of(ctx).pop()),
          ]),
        ),
      ),
    );
  }

  void _showLegend() {
    showAppSheet<void>(context, isScrollControlled: true, title: 'Map key', builder: (_) => const SingleChildScrollView(child: TripMapLegend()));
  }

  void _openReplay({TimelineEventModel? from}) {
    final e = from;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReplayScreen(
          groupId: widget.groupId,
          title: e == null ? widget.title : TimelineText.title(e, nowMs: DateTime.now().millisecondsSinceEpoch),
          initialTs: e?.startedAt,
          focusUserId: e?.userId,
          pin: e != null && e.hasPlace ? LatLng(e.lat!, e.lng!) : null,
          colors: widget.colors,
          events: widget.events,
        ),
      ),
    );
  }

  Widget _map() {
    final h = widget.highlight;
    final error = _error;
    return Stack(children: [
      Positioned.fill(
        child: LoadingState(
          loading: _loading,
          child: TripRouteMap(
            key: _mapKey,
            tracks: _tracks,
            colors: widget.colors,
            plan: _plan,
            stops: _stops,
            deviations: _deviations,
            plannedLine: _showPlanned ? _planned : null,
            visible: _visible,
            highlightEvent: h,
            onStopTap: widget.onHighlight,
            onDeviationTap: widget.onHighlight,
            onPlanStopTap: _onPlanStop,
            onRiderEndTap: _onRiderEnd,
          ),
        ),
      ),
      Positioned(
        top: Space.s8,
        right: Space.s8,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          MapControl(icon: Icons.zoom_out_map_rounded, tooltip: 'Show the whole trip', onPressed: () => _mapKey.currentState?.showAll()),
          const SizedBox(height: Space.s8),
          MapControl(icon: Icons.people_alt_rounded, tooltip: 'Choose riders', active: _visible != null, onPressed: _tracks.length > 1 ? _pickRiders : null),
          const SizedBox(height: Space.s8),
          MapControl(
            icon: Icons.alt_route_rounded,
            tooltip: _showPlanned ? 'Hide the planned route' : 'Show the planned route',
            active: _showPlanned,
            onPressed: _planned.length >= 2 ? () => setState(() => _showPlanned = !_showPlanned) : null,
          ),
          const SizedBox(height: Space.s8),
          MapControl(icon: Icons.help_outline_rounded, tooltip: 'Map key', onPressed: _showLegend),
        ]),
      ),
      if (error != null || h != null || (!_loading && _tracks.isEmpty))
        Positioned(
          left: Space.s8,
          right: Space.s8,
          bottom: Space.s8,
          child: error != null
              ? RideAlert(tier: AlertTier.normal, title: 'Could not load the routes', message: error, actionLabel: 'Try again', onAction: _load)
              : h != null
                  ? _HighlightCard(
                      event: h,
                      color: widget.colors[h.userId],
                      canReplay: _tracks.isNotEmpty,
                      onReplay: () => _openReplay(from: h),
                      onClose: () => widget.onHighlight(null),
                    )
                  : const RideAlert(
                      tier: AlertTier.normal,
                      title: 'No recorded routes for this trip',
                      message: 'Routes are kept for 90 days. The planned stops and destination are still shown.',
                    ),
        ),
    ]);
  }

  Widget _timeline() {
    return TimelineList(
      events: widget.events,
      colors: widget.colors,
      memberNames: widget.names,
      onTap: widget.onHighlight,
      tapWithoutPlace: true,
      selectedEventId: widget.highlight?.eventId,
      emptyState: widget.eventsLoading
          ? const SkeletonList(itemExtent: 56) // round 7: timeline rows
          : const EmptyState(icon: Icons.timeline_rounded, title: 'No events for this trip'),
    );
  }

  Widget _playButton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.s12, Space.s8, Space.s12, Space.s4),
      child: DsButton(
        label: 'Play the ride',
        icon: Icons.play_arrow_rounded,
        height: 52,
        onPressed: _tracks.isEmpty ? null : () => _openReplay(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _derive();
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth > c.maxHeight) {
        final side = c.maxWidth * 0.45 < 380 ? c.maxWidth * 0.45 : 380.0;
        return Row(children: [
          Expanded(child: _map()),
          SizedBox(
            width: side,
            child: ColoredBox(
              color: AppTheme.bg,
              child: SafeArea(
                left: false,
                top: false,
                child: Column(children: [if (!context.featureOn('declutterMerge')) _playButton(), Expanded(child: _timeline())]),
              ),
            ),
          ),
        ]);
      }
      return Column(children: [
        Expanded(flex: 5, child: _map()),
        if (!context.featureOn('declutterMerge')) ColoredBox(color: AppTheme.bg, child: _playButton()),
        Expanded(
          flex: 4,
          child: ColoredBox(color: AppTheme.bg, child: SafeArea(top: false, child: _timeline())),
        ),
      ]);
    });
  }
}

/// What the highlighted timeline entry was, over the bottom of the map.
class _HighlightCard extends StatelessWidget {
  final TimelineEventModel event;
  final Color? color;
  final bool canReplay;
  final VoidCallback onReplay;
  final VoidCallback onClose;

  const _HighlightCard({required this.event, required this.color, required this.canReplay, required this.onReplay, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final detail = TimelineText.detail(event, nowMs: now);
    final time = DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(event.startedAt));
    return Material(
      color: AppTheme.card,
      elevation: 6,
      shadowColor: AppTheme.shadow,
      shape: RoundedRectangleBorder(borderRadius: Radii.lgAll, side: BorderSide(color: AppTheme.border, width: 2)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.s12, Space.s8, 0, Space.s8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: Space.s8),
            child: event.isGroupEntry
                ? Icon(Icons.groups_outlined, size: 28, color: AppTheme.accentText)
                : RiderAvatar(name: event.userName, color: color, size: 28),
          ),
          const SizedBox(width: Space.s8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: Space.s4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(TimelineText.title(event, nowMs: now), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                Text(detail.isEmpty ? time : '$time · $detail', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption),
                if (!event.hasPlace)
                  Text('Shows where riders were at that time.', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ]),
            ),
          ),
          if (canReplay)
            IconButton(tooltip: 'Play from here', onPressed: onReplay, icon: Icon(Icons.slow_motion_video_rounded, color: AppTheme.accentText)),
          IconButton(tooltip: 'Clear', onPressed: onClose, icon: Icon(Icons.close_rounded, color: AppTheme.text2)),
        ]),
      ),
    );
  }
}
