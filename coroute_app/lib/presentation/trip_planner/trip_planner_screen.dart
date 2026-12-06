import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../domain/trips/trip_plan.dart'; // v3.64 planned trips
import '../trips/trip_page_screen.dart';
import '../trips/trip_planned_screen.dart';
import '../trips/trip_widgets.dart' show handleTripResult;
import '../../data/services/trip_plans_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/map_tiles.dart';
import '../../core/ui/ui.dart';
import '../../data/models/convoy_model.dart';
import '../../data/models/route_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/geo_service.dart';
import '../../data/services/map_places_service.dart';
import '../../data/services/safety_service.dart';
import '../../domain/intel/intel_policies.dart';
import '../../domain/places/poi_category.dart';
import '../map_places/map_places_layer.dart';
import '../map_places/place_chips.dart';
import '../map_picker/map_picker_screen.dart';
import '../widgets/pre_ride_checklist_sheet.dart';
import 'trip_review_sheet.dart';
import '../../data/services/tile_cache_service.dart';
import '../../data/services/membership_service.dart';
import '../diagnostics/pre_ride_compat_gate.dart';
import '../garage/complete_bike_sheet.dart'; // 3.55 mandatory bike details
import '../../domain/intel/route_difficulty.dart'; // v3.62 route difficulty chip
import '../checklist/pre_ride_checklist_screen.dart'; // v3.63 trip planning lite
import 'stop_weather_list.dart';
import '../../domain/trip_planner/trip_planner_models.dart' show PlannerOwner, PlannerOwnerKind; // v3.62 trip planner
import 'planner/multi_day_planner_screen.dart';
import '../weather/route_weather_widgets.dart'; // v3.64 route weather (#53)
import '../../data/services/place_review_service.dart'; // v3.64 suggestions along the route
import '../../domain/places/place_suggestion.dart';
import '../map_places/review_points_card.dart' show PlaceSuggestionsStrip;
import '../widgets/feature_switch.dart';
import '../../domain/ride/ride_lifecycle.dart'; // v3.64 plan / schedule / start
import '../home/ride_start_view.dart' show RideStartView;
import '../account/email_verify_banner.dart';
import '../../domain/ride/ride_kind.dart'; // v3.57.7 ride kinds
import '../../data/services/crews_service.dart'; // v3.62 wave 3 one-page planner
import '../clubs_v362/club_widgets_v362.dart' show ClubStamp;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_trips_v362/trips_v362_screens.dart' show commuteScreenFor;
import '../ride_ready/ride_ready_screen.dart'; // v3.62 fix C: one "Ready to ride" screen
import '../../domain/ride/lone_wolf_rides.dart';

part 'trip_planner_v362.dart';

/// Plan a ride on one screen, map first: name, start, destination, stops
/// (picked on the map or by long-pressing it), then Review and Start Ride.
/// The live route preview runs through every stop.
///
/// After the ride is created the planner returns to the root route; the
/// home shell sees the new active ride and switches to the Ride tab.
class TripPlannerScreen extends StatefulWidget {
  /// 3.56: text shared to CoRoute (a maps link, a place, coordinates): the destination
  /// picker opens with it in the search box.
  final String? sharedText;

  /// v3.64 route editing: a saved plan to edit (prefilled; "Save route" sends PATCH /trips/:id). Null = a new trip.
  final TripDetail? editPlan;

  /// v3.62 end-to-end trip planner: the generic multi-day planner for a trip (TRP id), a club / crew ride (crewId +
  /// crd_ id) or an operator trip. Hosts get the planner; riders get the itinerary. Reused by club rides and operators.
  static Future<void> open(BuildContext context, {required String ownerKind, required String ownerId, required String rideId}) =>
      MultiDayPlannerScreen.open(context, PlannerOwner(PlannerOwnerKind.parse(ownerKind), ownerId, rideId));

  /// v3.60.0 review: the name a "Start right away" ride gets when the rider typed none, e.g. "Ride, 2 Dec".
  static String defaultRideName(DateTime now) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return 'Ride, ${now.day} ${months[now.month - 1]}';
  }

  /// v3.62 QA: the name an unnamed ride gets: today for "Start right away", else the planned day (today when no day
  /// was picked yet).
  static String defaultNameFor({required bool startNow, DateTime? scheduledAt, required DateTime now}) =>
      defaultRideName(startNow || scheduledAt == null ? now : scheduledAt);

  /// v3.57.7 the kind of ride picked on the New ride screen (a saved plan keeps its own kind).
  final RideKind rideKind;

  /// v3.62 wave 3: open as "Lone wolf, right now" (Trip_RideAloneNow; only with `redesignV362` on).
  final bool loneWolfNow;

  const TripPlannerScreen({super.key, this.sharedText, this.editPlan, this.rideKind = RideKind.together, this.loneWolfNow = false});

  /// The planner in edit mode for [plan]; pops true when the route was saved.
  static Route<bool> editRoute(TripDetail plan) =>
      MaterialPageRoute<bool>(builder: (_) => TripPlannerScreen(editPlan: plan), settings: RouteSettings(name: '/trip/${plan.summary.tripId}/route'));

  @override
  State<TripPlannerScreen> createState() => _TripPlannerScreenState();
}

class _TripPlannerScreenState extends State<TripPlannerScreen> {
  static const int _maxStops = 20;

  final _name = TextEditingController();
  final _nameFocus = FocusNode();

  /// v3.60.0 review (device QA): scrolls the name field (and its error) into view.
  final _nameFieldKey = GlobalKey();
  late final GeoService _geo = GeoService(context.read<ApiClient>());
  final MapController _map = MapController();
  PickedPlace? _start;

  /// v3.60 meet first: riders come from different places and gather at the start before the ride begins.
  bool _gather = false;
  // v3.64 one ride type, rider-started: nothing starts by itself. Default: plan now, the rider taps Start ride.
  bool _startNow = false;
  DateTime? _scheduledAt;
  bool _roundTrip = false;
  PickedPlace? _destination;
  final List<PickedPlace> _stops = [];
  List<PickedPlace> _recent = const [];
  RouteModel? _route;
  // v3.64 food / stays other riders liked along this route (skippable; never in the way of planning).
  List<PlaceSuggestion> _suggestions = const [];
  bool _suggestionsHidden = false;
  List<LatLng> _cachedDisplayLine = const [];
  Timer? _routeDebounce;
  bool _routing = false;
  bool _launching = false;
  bool _isPicking = false;
  bool _isAddingStopSheet = false;
  bool _isReviewing = false;
  String? _nameError;
  int _speedLimit = 0;
  int _routeRequest = 0;
  String? _loadingMessage;

  bool get _editing => widget.editPlan != null;

  /// v3.62 wave 3 (one-page planner, `redesignV362` on): the kind picked on the page, the club or crew whose members
  /// get the invite after a planned trip is created, and "Lone wolf" (nothing else on the wire). Null / false with
  /// the switch off, so the v3.64 planner is unchanged.
  RideKind? _v362Kind;
  String? _v362CrewId;
  late bool _v362Alone = widget.loneWolfNow;

  /// v3.57.7 the kind of this ride: a destination ride has no start point (each rider starts where they are), a
  /// meet-up's start is the meeting point riders come to from their own places.
  RideKind get _kind => widget.editPlan?.summary.rideKind ?? _v362Kind ?? widget.rideKind;

  static PickedPlace _picked(TripPlace p) => PickedPlace(lat: p.lat, lng: p.lng, name: p.name, category: p.category);
  static TripPlace _place(PickedPlace p) => TripPlace(lat: p.lat, lng: p.lng, name: p.name, category: p.category);

  /// v3.64 route editing: the saved plan's route, name, round trip and time (the time is edited on the trip page).
  void _prefillFromPlan(TripDetail d) {
    _name.text = d.summary.name;
    _start = d.startPlace == null ? null : _picked(d.startPlace!);
    _destination = d.destinationPlace == null ? null : _picked(d.destinationPlace!);
    _stops
      ..clear()
      ..addAll(d.stopPlaces.map(_picked));
    _roundTrip = d.summary.roundTrip;
    _speedLimit = d.speedLimitKmh;
    final at = d.summary.scheduledAt;
    _scheduledAt = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshRoute();
    });
  }

  /// v3.64 route editing: checks, then PATCH with the new route and the planner's line; riders get TRIP_CHANGED.
  Future<void> _saveEdit() async {
    final plan = widget.editPlan;
    if (plan == null || _launching) return;
    final start = _start == null ? null : _place(_start!);
    final destination = _destination == null ? null : _place(_destination!);
    final stops = _stops.map(_place).toList();
    final problem = TripPlanRules.routeEditError(start: start, destination: destination, roundTrip: _roundTrip, stops: stops);
    if (problem != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(persist: false, content: Text(problem), behavior: SnackBarBehavior.floating));
      return;
    }
    final name = _name.text.trim();
    setState(() {
      _launching = true;
      _loadingMessage = 'Saving the route...';
    });
    final r = await context.read<TripPlansService>().edit(
          plan.summary.tripId,
          TripPlanRules.routeEditPatch(
            start: start,
            destination: destination,
            stops: stops,
            roundTrip: _roundTrip,
            polyline: _route?.polyline ?? '',
            durationS: _route?.durationS ?? 0,
            name: name != plan.summary.name ? name : null,
          ),
        );
    if (!mounted) return;
    setState(() {
      _launching = false;
      _loadingMessage = null;
    });
    if (await handleTripResult(context, r, okMessage: 'Route saved. Riders were told.') && mounted) Navigator.of(context).pop(true);
  }

  @override
  void initState() {
    super.initState();
    final edit = widget.editPlan;
    if (edit != null) {
      _prefillFromPlan(edit);
      RecentPlaces.load().then((r) {
        if (mounted) setState(() => _recent = r);
      });
      return;
    }
    if (_kind.gathers) _gather = true;
    if (_kind.asksStart) WidgetsBinding.instance.addPostFrameCallback((_) => _useCurrentLocationAsStart());
    final shared = widget.sharedText;
    if (shared != null && shared.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickDestination(initialQuery: shared);
      });
    }
    RecentPlaces.load().then((r) {
      if (mounted) setState(() => _recent = r);
    });
  }

  @override
  void dispose() {
    _routeDebounce?.cancel();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _scheduleRouteRefresh() {
    _routeDebounce?.cancel();
    _routeDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _refreshRoute();
    });
  }

  Future<void> _useCurrentLocationAsStart() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return;
      final p = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 6)));
      if (!mounted || _start != null) return;
      setState(() => _start = PickedPlace(lat: p.latitude, lng: p.longitude, name: 'My location'));
      _refreshRoute();
      final name = await _geo.reverse(p.latitude, p.longitude);
      if (mounted && name != null && _start?.name == 'My location') setState(() => _start = _start!.copyWith(name: name));
    } catch (_) {}
  }

  List<(double, double)> get _waypoints => [
        if (_start != null) (_start!.lat, _start!.lng),
        for (final s in _stops) (s.lat, s.lng),
        if (_destination != null) (_destination!.lat, _destination!.lng),
        // v3.64 round trip: back to the start.
        if (_roundTrip && _start != null) (_start!.lat, _start!.lng),
      ];

  /// Recomputes the route. The old line stays on the map (with a thin
  /// progress bar) until the new one arrives.
  Future<void> _refreshRoute() async {
    _routeDebounce?.cancel();
    final wp = _waypoints;
    final req = ++_routeRequest;
    if (wp.length < 2) {
      setState(() {
        _route = null;
        _cachedDisplayLine = const [];
        _routing = false;
      });
      _fit(); // v3.60.0 review: one point (the start) still moves the map there.
      return;
    }
    setState(() => _routing = true);
    final r = await _geo.route(wp);
    if (!mounted || req != _routeRequest) return;
    final displayPts = r != null
        ? [for (final (lat, lng) in r.displayPoints) LatLng(lat, lng)]
        : const <LatLng>[];
    setState(() {
      _route = r;
      _cachedDisplayLine = displayPts;
      _routing = false;
    });
    _fit();
    unawaited(_loadSuggestions(req));
    // Round 4: road intelligence tiles along the planned route (learned rider stops for the map layer and the fuel
    // gap check; hazards for the ride, kept offline). Never in the way of planning.
    if (r != null && SafetyService.hasInstance) {
      SafetyService.instance.intel.prefetchAlong(r.points).then((_) {
        if (mounted && req == _routeRequest) setState(() => _gapKey = null);
      }).catchError((Object _) {});
    }
  }

  void _fit() {
    final r = _route;
    if (r != null) {
      final b = r.bounds ?? r.calculatedBounds;
      if (b != null) {
        try {
          _map.fitCamera(CameraFit.bounds(
            bounds: LatLngBounds(LatLng(b.minLat, b.minLng), LatLng(b.maxLat, b.maxLng)),
            padding: const EdgeInsets.all(36),
          ));
          return;
        } catch (_) {}
      }
    }
    final wp = _waypoints;
    if (wp.isEmpty) return;
    // v3.60.0 review (device QA): with only a start point the map stayed on all of India; zoom to it.
    if (wp.length == 1) {
      try {
        _map.move(LatLng(wp.first.$1, wp.first.$2), 12);
      } catch (_) {}
      return;
    }
    try {
      final pts = [for (final (lat, lng) in wp) LatLng(lat, lng)];
      _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(36)));
    } catch (_) {}
  }

  Future<void> _pickStart() async {
    if (_isPicking || _launching) return;
    _isPicking = true;
    try {
      final p = await MapPickerScreen.pick(context, title: 'Start', initial: _start);
      if (p == null || !mounted) return;
      setState(() => _start = p);
      _refreshRoute();
    } finally {
      _isPicking = false;
    }
  }

  Future<void> _pickDestination({String? initialQuery}) async {
    if (_isPicking || _launching) return;
    _isPicking = true;
    try {
      final p = await MapPickerScreen.pick(context, title: 'Destination', initial: _destination, initialQuery: initialQuery);
      if (p == null || !mounted) return;
      _setDestination(p);
    } finally {
      _isPicking = false;
    }
  }

  void _setDestination(PickedPlace p) {
    setState(() => _destination = p);
    _scheduleRouteRefresh();
  }

  Future<void> _addStop() async {
    if (!_kind.hasStops) return;
    if (_isPicking || _launching) return;
    _isPicking = true;
    try {
      final near = _stops.isNotEmpty ? _stops.last : (_start ?? _destination);
      final p = await MapPickerScreen.pick(
        context,
        title: 'Add a stop',
        forStop: true,
        confirmLabel: 'Add stop',
        initial: near == null ? null : PickedPlace(lat: near.lat, lng: near.lng),
      );
      if (p == null || !mounted) return;
      setState(() => _stops.add(p));
      _scheduleRouteRefresh();
    } finally {
      _isPicking = false;
    }
  }

  /// Long-press on the map: name the place, choose its type, add it.
  Future<void> _addStopAt(LatLng point) async {
    if (!_kind.hasStops) return;
    if (_launching || _isAddingStopSheet) return;
    if (_stops.length >= _maxStops) {
      _snack('A trip can have up to $_maxStops stops.');
      return;
    }
    _isAddingStopSheet = true;
    try {
      final p = await showAppSheet<PickedPlace>(
        context,
        title: 'Add a stop here',
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxWidth: 600,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        builder: (_) => _AddStopSheet(geo: _geo, point: point),
      );
      if (p == null || !mounted) return;
      setState(() => _stops.add(p));
      _scheduleRouteRefresh();
    } finally {
      _isAddingStopSheet = false;
    }
  }

  Future<void> _editStop(int i) async {
    if (_isPicking || _launching || i < 0 || i >= _stops.length) return;
    _isPicking = true;
    try {
      final p = await MapPickerScreen.pick(
        context,
        title: 'Edit stop',
        forStop: true,
        confirmLabel: 'Save stop',
        initial: _stops[i],
      );
      if (p == null || !mounted) return;
      setState(() => _stops[i] = p);
      _scheduleRouteRefresh();
    } finally {
      _isPicking = false;
    }
  }

  void _removeStop(int i) {
    setState(() => _stops.removeAt(i));
    _scheduleRouteRefresh();
  }

  Future<void> _review() async {
    if (_isReviewing || _launching) return;
    // v3.60.0 review (owner: "enhance trip creation"): "Start right away" needs no typing; an empty name
    // becomes "Ride, 2 Dec" (the rider can still rename the trip later).
    // v3.62 QA: a planned ride gets one too, from its day ("Create trip" was refused with "Give the trip a name.").
    if (_name.text.trim().isEmpty) _name.text = TripPlannerScreen.defaultNameFor(startNow: _startNow, scheduledAt: _scheduledAt, now: DateTime.now());
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _nameError = 'Give the trip a name.');
      _nameFocus.requestFocus();
      final ctx = _nameFieldKey.currentContext;
      if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.1));
      return;
    }
    if (_kind == RideKind.destination && _destination == null) {
      _snack('Pick where everyone meets.');
      return;
    }
    if (_kind.gathers && _start == null) {
      _snack('Pick the meeting point.');
      return;
    }
    setState(() {
      _isReviewing = true;
      _loadingMessage = 'Checking trip details...';
    });
    FocusScope.of(context).unfocus();
    try {
      // Every rider can start a ride: Community (free) rides solo, a group plan hosts a group. The
      // plan only decides the seats, which the gateway sets. The plan
      // is refreshed in the background so the home line and the ride sheet read right.
      final ms = context.read<MembershipService?>();
      if (ms != null && ms.plansEnforced) ms.fetchMyMembership().ignore();

      if (!mounted) return;

      setState(() => _loadingMessage = 'Preparing your trip...');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;
      setState(() => _loadingMessage = null);

      // v3.62 fix C (QA: "Lone wolf · Starts as soon as you tap" was followed by a sheet about sharing the ride code
      // and a group speed limit): riding alone right now skips the group review; the Ready screen still runs.
      if (RideReadyGate.enabled && _v362Alone && _startNow) {
        await _launch(name);
        return;
      }

      // Stage 4: Return to exact trip creation review stage with all details restored
      final limit = await TripReviewSheet.show(
        context,
        name: name,
        startName: _start?.name,
        destinationName: _destination?.name,
        route: _route,
        stops: _stops.length,
        speedLimitKmh: _speedLimit,
        namedStops: [for (final s in _stops) (s.name, s.lat, s.lng)],
        startLat: _start?.lat,
        startLng: _start?.lng,
        destinationLat: _destination?.lat,
        destinationLng: _destination?.lng,
        confirmLabel: _startNow ? 'Create and start the ride' : 'Save plan',
      );

      if (limit == null || !mounted) return;
      setState(() => _speedLimit = limit);

      // Final step: explicit user confirmation launches trip
      await _launch(name);
    } finally {
      if (mounted) {
        setState(() {
          _isReviewing = false;
          _loadingMessage = null;
        });
      }
    }
  }

  Future<void> _launch(String name) async {
    if (_launching) return;
    // v3.62 fix C (redesignV362 on): one "Ready to ride" screen instead of the compatibility sheet, "Complete your
    // bike", "Riders helping riders" and the checklist; a plan for later asks nothing (its Start asks).
    if (RideReadyGate.enabled) {
      if (_startNow) {
        // Lone wolf "now" skipped the review: its after-dark and weather lines come with the Ready screen (or as a
        // short start note when that screen does not open).
        final notes = _v362Alone
            ? TripReviewSheet.rideNotes(
                context,
                route: _route,
                destinationLat: _destination?.lat,
                destinationLng: _destination?.lng,
                destinationName: _destination?.name ?? '',
                namedStops: [for (final s in _stops) (s.name, s.lat, s.lng)],
              )
            : null;
        final r = await RideReadyGate.ensure(context, notes: notes);
        if (r == BikeGateResult.cancelled || !mounted) return;
      }
      if (!mounted) return;
      await _create(name);
      return;
    }
    // v3.64 planned trips: a plan for later needs no location permission or pre-ride compatibility check yet (asked at Start).
    if (_startNow && !await PreRideCompatGate.ensure(context)) return;
    if (!mounted) return;
    // 3.55 mandatory bike details: the trip owner rides too, so a rider needs a complete bike
    // (a pillion account goes on). Closing the sheet only cancels this launch.
    final gate = await BikeGate.ensureReady(context, pillionAccount: context.read<AuthService>().isPillion, allowPillion: false);
    if (gate == BikeGateResult.cancelled || !mounted) return;
    // Pre-ride checklist (never blocks; closing it without starting cancels the launch). Not for a plan for later.
    if (_startNow && !await PreRideChecklistSheet.show(context)) return;
    if (!mounted) return;
    await _create(name);
  }

  /// Creates the ride (after the checks) and goes back to the home shell. Also the "Retry"
  /// of the server-busy message, which does not ask the checks again.
  Future<void> _create(String name) async {
    if (_launching || !mounted) return;
    final auth = context.read<AuthService>();
    final convoys = context.read<ConvoyService>();
    setState(() {
      _launching = true;
      _loadingMessage = 'Creating your trip...';
    });

    ConvoyModel? convoy;
    try {
      convoy = await convoys.createConvoy(
        name: name,
        creatorId: auth.currentUserId ?? '',
        creatorName: auth.currentUserName ?? 'Trip owner',
        startPoint: _kind.asksStart ? (_start?.name ?? '') : '',
        destination: _destination?.name ?? '',
        destLat: _destination?.lat ?? 0,
        destLng: _destination?.lng ?? 0,
        vehicleType: auth.vehicleType ?? 'Motorcycle',
        vehicleNo: auth.vehicleNo ?? '',
        phone: auth.phone ?? '',
        start: _kind.asksStart ? _start : null,
        stops: _kind.hasStops ? List.of(_stops) : const [],
        speedLimitKmh: _speedLimit,
        gatherAtStart: _gather || _kind.gathers,
        rideKind: _kind,
        startMode: _startNow ? 'now' : 'later',
        scheduledAt: _startNow ? null : RideLifecycle.cleanSchedule(_scheduledAt, DateTime.now()),
        roundTrip: _roundTrip && _kind.hasStops,
        polyline: _route?.polyline ?? '',
        durationS: _route?.durationS ?? 0,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _launching = false;
          _loadingMessage = null;
        });
      }
      if (e is ApiException && EmailVerifyPrompt.handles(e.code)) {
        // v3.64: after the 7 days an older account confirms its e-mail before a NEW ride.
        if (mounted) await EmailVerifyPrompt.show(context);
      } else if (e is ApiException && e.isServerBusy) {
        // The gateway is full for new rides right now: plain words and a retry, nothing else.
        _busySnack(name);
      } else if ((e is! ApiException || e.isOffline) && _startNow && mounted) {
        // v3.64 one ride type: no separate "solo ride" entry any more. Without internet the same Start offers
        // crash detection and SOS by text on this phone (the former offline solo ride); the group ride needs data.
        await RideStartView.startOfflineSolo(context);
      } else {
        _snack(e is ApiException ? e.message : 'Could not start the ride. Check your connection.');
      }
      return;
    }
    if (!mounted) return;
    // v3.62 fix C: a "Lone wolf" ride says "Solo" in the cockpit (nothing about it is on the wire).
    if (_v362Alone && _startNow) LoneWolfRides.add(convoy.groupId);

    // FEAT-MAP-01: Invisible Background Route Tile Prefetch
    // Seamlessly prefetch route corridor tiles in the background without blocking or showing separate download screens.
    // Respects battery (< 20%) and network conditions.
    try {
      final prefetcher = context.read<TilePrefetcher?>();
      final routePts = _route?.points ?? convoy.routeLine;
      if (prefetcher != null && routePts.isNotEmpty) {
        prefetcher.prefetchCorridorBackground(
          routeLine: routePts,
          label: name,
          riderLocation: _start != null ? (_start!.lat, _start!.lng) : null,
          destination: _destination != null ? (_destination!.lat, _destination!.lng) : null,
          stops: [for (final s in _stops) (s.lat, s.lng)],
          tripId: convoy.groupId,
        ).ignore();
      }
    } catch (_) {}

    HapticFeedback.mediumImpact();
    // v3.64 planned trips: a plan for later shows "Trip planned" (invite riders); the cockpit does not open.
    if (ConvoyService.isPlannedTrip(convoy.tripStatus) && convoys.activeGroupId != convoy.groupId) {
      // v3.62 wave 3: a club stamp picked on the one-page planner invites its members (the existing invite call).
      final crewId = _v362CrewId;
      if (crewId != null) await context.read<TripPlansService?>()?.invite(convoy.groupId, crewId: crewId);
      if (!mounted) return;
      setState(() {
        _launching = false;
        _loadingMessage = null;
      });
      if (FeatureFlagsService.on('declutterMerge')) {
        await Navigator.of(context).pushReplacement(TripPageScreen.route(convoy.groupId, justPlanned: true));
        return;
      }
      await TripPlannedScreen.replace(
        context,
        convoy.groupId,
        initial: TripSummary(
          tripId: convoy.groupId,
          name: name,
          scheduledAt: convoy.scheduledAt > 0 ? convoy.scheduledAt : null,
          startName: _start?.name ?? '',
          destinationName: _destination?.name ?? '',
          roundTrip: _roundTrip,
          myRole: TripRole.host,
          myRsvp: TripRsvp.going,
          joinCode: convoy.joinCode,
          rideKind: _kind,
        ),
      );
      return;
    }
    // Back to the home shell; it switches to the Ride tab when the active ride appears.
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// v3.64 a planned start (optional). The ride still starts only when the rider taps Start ride.
  Future<void> _pickStartTime() async {
    final now = DateTime.now();
    final initial = _scheduledAt ?? now.add(const Duration(hours: 1));
    final day = await showDatePicker(context: context, initialDate: initial, firstDate: now, lastDate: now.add(const Duration(days: 60)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (RideLifecycle.cleanSchedule(at, DateTime.now()) == null) {
      _snack('Pick a time from now up to 60 days ahead.');
      return;
    }
    setState(() {
      _scheduledAt = at;
      _startNow = false;
    });
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(persist: false, content: Text(m)));
  }

  void _busySnack(String name) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(persist: false, 
      content: const Text(ApiException.serverBusyMessage),
      duration: const Duration(seconds: 10),
      action: SnackBarAction(label: 'Retry', onPressed: () => _create(name)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 3: the one-page layout (same State, same checks, same request) with `redesignV362` on.
    if (htV362On(context)) return buildV362(context);
    return Scaffold(
      backgroundColor: AppTheme.map,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          LayoutBuilder(builder: (context, c) {
            final map = LoadingState(loading: _routing, child: _mapView());
            final sideBySide = c.maxWidth > c.maxHeight && c.maxWidth >= 560;
            if (sideBySide) {
              final formWidth = (c.maxWidth * 0.45).clamp(280.0, 480.0).toDouble();
              return Row(
                children: [
                  SizedBox(width: formWidth, child: _sheet(sideBySide: true)),
                  Expanded(child: Stack(children: [Positioned.fill(child: map), _floatingTop()])),
                ],
              );
            }
            // Half the screen, at least 300 dp and always leaving 120 dp of map;
            // with the keyboard up (little height) the sheet takes most of it.
            final sheetHeight = c.maxHeight < 420 ? c.maxHeight * 0.75 : (c.maxHeight * 0.5).clamp(300.0, c.maxHeight - 120).toDouble();
            return Stack(
              children: [
                // The map runs under the sheet's rounded corners.
                Positioned(left: 0, right: 0, top: 0, bottom: sheetHeight - Radii.sheet, child: map),
                _floatingTop(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: sheetHeight,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: _sheet(),
                    ),
                  ),
                ),
              ],
            );
          }),
          if (_loadingMessage != null)
            Positioned.fill(
              child: AbsorbPointer(
                child: Container(
                  color: Colors.black54,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                      decoration: BoxDecoration(
                        color: AppTheme.card,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: dsFloatingShadow(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.brand),
                          ),
                          const SizedBox(width: 16),
                          Flexible(
                            child: Text(
                              _loadingMessage!,
                              style: AppText.body.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Floating row over the map: round back button, "Route · 82 km" pill,
  /// round fit-route button.
  Widget _floatingTop() {
    final r = _route;
    final pill = r != null
        ? 'Route · ${formatDistance(r.distanceM)}'
        : _destination != null
            ? '${_kind.label} · finding route'
            : _kind.label;
    return Positioned(
      left: 16,
      right: 16,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: dsFloatingShadow()),
                    child: DsRoundButton(
                      icon: Icons.chevron_left_rounded,
                      label: 'Back',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.card,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: dsFloatingShadow(),
                        ),
                        child: Text(
                          pill,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AppTheme.text, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                  if (_placesService() case final places?) ...[
                    PlacesMapButton(service: places),
                    const SizedBox(width: 8),
                  ],
                  DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: dsFloatingShadow()),
                    child: DsRoundButton(
                      icon: Icons.fit_screen_rounded,
                      label: 'Fit the route on the map',
                      iconColor: AppTheme.accentText,
                      onTap: _fit,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // v3.62 route difficulty (Easy / Moderate / Challenging) from rider data, fetched once per route line.
  String? _difficultyKey;
  RouteDifficulty? _difficulty;

  RouteDifficulty? _difficultyFor(RouteModel r) {
    final key = r.polyline;
    if (key.isEmpty || key == _difficultyKey) return key.isEmpty ? null : _difficulty;
    _difficultyKey = key;
    _difficulty = null;
    final api = context.read<ApiClient?>();
    if (api != null && api.hasToken) {
      api.post('/intel/route-difficulty', {'polyline': key, 'departAt': DateTime.now().millisecondsSinceEpoch}, const Duration(seconds: 8)).then((j) {
        if (!mounted || _difficultyKey != key) return;
        final d = RouteDifficulty.fromJson(j);
        if (d != null) setState(() => _difficulty = d);
      }).catchError((_) {}); // offline or older gateway: no chip
    }
    return null;
  }

  String? _gapKey;
  List<FuelGap> _gapList = const [];

  /// No-fuel gaps over 80 km on the planned route (known fuel from the cached map places and learned rider stops).
  List<FuelGap> _fuelGaps(RouteModel r) {
    final key = '${r.polyline.hashCode}:${SafetyService.hasInstance ? SafetyService.instance.intel.learnedStops.length : 0}';
    if (key == _gapKey) return _gapList;
    _gapKey = key;
    try {
      final places = _placesService()?.all ?? const [];
      final fuel = [for (final p in places) if (p.category == PoiCategory.fuel) (lat: p.lat, lng: p.lng, name: p.displayName)];
      _gapList = SafetyService.hasInstance ? SafetyService.instance.intel.fuelGaps(r.points, fuel) : FuelGapFinder.gaps(r.points, fuel);
    } catch (_) {
      _gapList = const [];
    }
    return _gapList;
  }

  MapPlacesService? _placesService() {
    final api = context.read<ApiClient?>();
    return api == null ? null : MapPlacesService.shared(api);
  }

  Widget _mapView() {
    final line = _cachedDisplayLine;
    final center = _start != null ? LatLng(_start!.lat, _start!.lng) : const LatLng(AppConstants.defaultMapLat, AppConstants.defaultMapLng);
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
          minZoom: 3.0,
          maxZoom: 19.0,
          cameraConstraint: const CameraConstraint.containLatitude(),
        initialCenter: center,
        initialZoom: _start != null ? 11 : 5,
        onMapReady: _fit,
        onLongPress: (_, p) => _addStopAt(p),
      ),
      children: [
        appTileLayer(),
        if (line.length >= 2) PolylineLayer(polylines: [Polyline(points: line, strokeWidth: 6, color: AppTheme.brand)]),
        // Map places along the planned route and on screen (zoom 12+), from the phone's cache first.
        if (_placesService() case final places?) MapPlacesLayer(service: places, routeLine: _route?.points, browse: true),
        // Round 4 (feature 9): "Where riders stop" (learned, k-anonymous rider stops along the route).
        if (_route != null && SafetyService.hasInstance)
          MarkerLayer(markers: [
            for (final st in SafetyService.instance.intel.learnedStops.take(60))
              Marker(
                point: LatLng(st.lat, st.lng),
                width: 26,
                height: 26,
                child: Semantics(
                  label: 'Where riders stop${st.name.isEmpty ? '' : ': ${st.name}'}',
                  child: Container(
                    decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle, border: Border.all(color: AppTheme.accent, width: 2)),
                    child: Icon(st.fuel ? Icons.local_gas_station_rounded : Icons.coffee_rounded, size: 14, color: AppTheme.accent),
                  ),
                ),
              ),
          ]),
        MarkerLayer(markers: [
          if (_start != null)
            Marker(
              point: LatLng(_start!.lat, _start!.lng),
              width: 32,
              height: 32,
              child: Semantics(label: 'Start: ${_start!.name}', child: _RouteDot(ring: AppTheme.brand, size: 22)),
            ),
          for (var i = 0; i < _stops.length; i++)
            Marker(
              point: LatLng(_stops[i].lat, _stops[i].lng),
              width: 32,
              height: 32,
              child: _StopMarker(index: i, place: _stops[i]),
            ),
          if (_destination != null)
            Marker(
              point: LatLng(_destination!.lat, _destination!.lng),
              width: 36,
              height: 36,
              child: Semantics(label: 'Destination: ${_destination!.name}', child: _RouteDot(ring: AppTheme.card, fill: AppTheme.brand, size: 24)),
            ),
        ]),
      ],
    );
  }

  /// The bottom sheet card (radius 28, handle): stats, the stop timeline,
  /// then "Add stop" and "Review".
  Widget _sheet({bool sideBySide = false}) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: sideBySide ? BorderRadius.zero : Radii.sheetTop,
        boxShadow: dsFloatingShadow(),
      ),
      child: SafeArea(
        top: sideBySide,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!sideBySide)
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(color: AppTheme.border2, borderRadius: BorderRadius.circular(3)),
                ),
              ),
            Expanded(child: _form()),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: FitRow(gap: 10, children: [if (_kind.hasStops) DsButton(
                      tone: DsButtonTone.outline,
                      icon: Icons.add_rounded,
                      fontSize: 15,
                      label: 'Add stop',
                      onPressed: _stops.length >= _maxStops || _launching || _isReviewing ? null : _addStop,
                    ), DsButton(
                      key: _editing ? const ValueKey('planner_save_route') : null,
                      icon: (_launching || _isReviewing) ? Icons.hourglass_top_rounded : (_editing ? Icons.save_rounded : Icons.fact_check_rounded),
                      fontSize: 15,
                      label: _launching
                          ? (_loadingMessage ?? 'Creating your trip...')
                          : (_isReviewing
                              ? (_loadingMessage ?? 'Checking trip details...')
                              : (_editing ? 'Save route' : 'Review')),
                      onPressed: (_launching || _isReviewing) ? null : (_editing ? _saveEdit : _review),
                    )]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _form() {
    final r = _route;
    final legs = r?.legs ?? const <RouteLeg>[];
    final recent = _destination == null
        ? _recent.where((p) => _start == null || p.name != _start!.name).take(3).toList()
        : const <PickedPlace>[];
    final startName = _start?.name;
    final destinationName = _destination?.name;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        TextField(
          key: _nameFieldKey,
          controller: _name,
          focusNode: _nameFocus,
          style: AppText.body,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
          decoration: InputDecoration(
            labelText: 'Trip name',
            hintText: switch (_kind) {
              RideKind.destination => 'For example: Movie night',
              RideKind.meetup => 'For example: Breakfast ride, meet at the toll plaza',
              RideKind.long => 'For example: Hyderabad to Gokarna, 3 days',
              _ => 'For example: Sunday ride to Srisailam',
            },
            errorText: _nameError,
            prefixIcon: Icon(Icons.edit_rounded, color: AppTheme.accentText),
          ),
        ),
        if (_kind == RideKind.long) ...[
          const SizedBox(height: 12),
          DsCard(
            key: const ValueKey('planner_long_note'),
            tinted: true,
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.alt_route_rounded, color: AppTheme.accentText),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Long trip defaults: 2 km highway spacing, 300 s stop alert threshold, 90 min break reminders, and multi-day overnight halt.',
                  style: AppText.label.copyWith(color: AppTheme.text),
                ),
              ),
            ]),
          ),
        ],
        if (r != null) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: DsStatCell(label: 'Distance', value: formatDistance(r.distanceM))),
              const SizedBox(width: 10),
              Expanded(child: DsStatCell(label: r.etaFromRiders ? 'Time (riders)' : 'Time', value: formatDuration(Duration(seconds: r.durationS)))),
              const SizedBox(width: 10),
              Expanded(child: DsStatCell(label: 'Stops', value: '${_stops.length}')),
            ],
          ),
          if (r.approximate)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Straight-line estimate: the road route is not available right now.', style: AppText.caption),
            ),
          // Round 4 (feature 10): the time comes from how fast riders really ride these roads.
          if (r.etaFromRiders)
            Padding(
              key: const ValueKey('planner_eta_riders'),
              padding: const EdgeInsets.only(top: 8),
              child: Text('ETA based on riders', style: AppText.caption),
            ),
          // v3.62: how hard the route is, from what riders met on these roads.
          if (_difficultyFor(r) case final d?)
            Padding(
              key: const ValueKey('planner_route_difficulty'),
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                label: 'Route difficulty: ${d.label}. ${d.detail}',
                excludeSemantics: true,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: d.level == RouteDifficultyLevel.challenging
                            ? AppTheme.sos.withValues(alpha: 0.12)
                            : d.level == RouteDifficultyLevel.moderate
                                ? AppTheme.warning.withValues(alpha: 0.15)
                                : AppTheme.accentText.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(d.label, style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(d.detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption)),
                  ],
                ),
              ),
            ),
          // Round 4 (feature 9): long stretches without known fuel.
          for (final g in _fuelGaps(r).take(2))
            Padding(
              key: ValueKey('planner_fuel_gap_${g.fromKm.round()}'),
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.local_gas_station_rounded, size: 18, color: AppTheme.warning),
                  const SizedBox(width: 6),
                  Expanded(child: Text(g.text, style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600))),
                ],
              ),
            ),
          // v3.63 trip planning lite: weather at the stops (after the review sheet asked) and the optional checklist.
          const StopWeatherList(),
          // v3.64 route weather (#53): weather along the route at the departure time, with what to wear (planning only).
          RouteWeatherPlanCard(
            polyline: r.polyline,
            durationS: r.durationS,
            departAt: _startNow ? DateTime.now() : (_scheduledAt ?? DateTime.now()),
            stops: [for (final s in _stops) (s.name, s.lat, s.lng)],
            destinationName: destinationName ?? '',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('planner_checklist'),
              onPressed: () => PreRideChecklistScreen.open(context),
              icon: const Icon(Icons.checklist_rounded, size: 20),
              label: Text(_kind == RideKind.long ? 'Long-tour checklist' : 'Pre-ride checklist'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        // v3.57.7 a destination ride has no start point: each rider starts from wherever they are.
        if (!_kind.asksStart)
          DsCard(
            key: const ValueKey('planner_no_start'),
            tinted: true,
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline_rounded, color: AppTheme.accentText),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'No start point needed: everyone starts where they are, with their own route. No fallen-behind alerts.',
                  style: AppText.label.copyWith(color: AppTheme.text),
                ),
              ),
            ]),
          )
        else
          _TimelineRow(
            ring: AppTheme.accentText,
            title: startName != null && startName.isNotEmpty ? startName : (_kind.gathers ? 'Pick the meeting point' : 'Finding your location'),
            titleColor: startName != null && startName.isNotEmpty ? null : AppTheme.accentText,
            subtitle: _kind.gathers ? 'Meeting point' : 'Start',
            onTap: _pickStart,
            trailing: Icon(Icons.edit_location_alt_outlined, size: 22, color: AppTheme.muted),
            semanticsLabel: '${_kind.gathers ? 'Meeting point' : 'Start'}: ${startName ?? 'not set'}. Pick on the map',
          ),
        if (_kind.gathers && !_editing)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Text('Each rider gets their own route here. Group alerts start once you ride together from it.', style: AppText.caption),
          ),
        // v3.60 meet first (not in route editing: the meeting point is edited on the trip page).
        if (!_editing && _kind.asksStart && !_kind.gathers) DsSwitchRow(
          key: const ValueKey('planner_meet_first'),
          label: 'Riders meet at the start first',
          subtitle: _gather
              ? 'Each rider gets their own route to the start. You start the ride when the group is there.'
              : 'Riders coming from different places? Turn this on.',
          value: _gather,
          divider: false,
          onChanged: (v) => setState(() => _gather = v),
        ),
        // v3.64 round trip: the ride comes back to the start (the destination is the turnaround point).
        if (_kind.hasStops) DsSwitchRow(
          key: const ValueKey('planner_round_trip'),
          label: 'Round trip',
          subtitle: _roundTrip ? 'Out to the destination and back to the start.' : 'Come back to where you started.',
          value: _roundTrip,
          divider: false,
          onChanged: (v) {
            setState(() => _roundTrip = v);
            _scheduleRouteRefresh();
          },
        ),
        // The time of a saved plan is changed on the trip page (Change time), not here.
        if (!_editing) _StartWhenRow(
          startNow: _startNow,
          scheduledAt: _scheduledAt,
          onStartNow: (v) => setState(() {
            _startNow = v;
            if (v) _scheduledAt = null;
          }),
          onPickTime: _pickStartTime,
          onClearTime: () => setState(() => _scheduledAt = null),
        ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: _stops.length,
          onReorder: (from, to) {
            setState(() {
              final s = _stops.removeAt(from);
              _stops.insert(to > from ? to - 1 : to, s);
            });
            _scheduleRouteRefresh();
          },
          itemBuilder: (_, i) {
            final s = _stops[i];
            final leg = i < legs.length ? legs[i] : null;
            final kind = StopKind.fromCategory(s.category);
            final detail = [
              if (leg != null) '${formatDistance(leg.distanceM)} · ${formatDuration(Duration(seconds: leg.durationS))} from previous',
              if (s.plannedDwellMin > 0) 'stay ${s.plannedDwellMin} min',
            ].join(' · ');
            return _TimelineRow(
              key: ObjectKey(s),
              ring: AppTheme.warnText,
              title: s.name.isEmpty ? kind.label : s.name,
              subtitle: detail.isEmpty ? 'Stop ${i + 1}' : detail,
              chip: DsChip(stopKindChoiceLabel(kind), warning: true),
              onTap: () => _editStop(i),
              semanticsLabel: 'Stop ${i + 1}, ${stopKindChoiceLabel(kind)}: ${s.name}. Edit',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Remove stop',
                  icon: Icon(Icons.close_rounded, color: AppTheme.muted),
                  onPressed: () => _removeStop(i),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: Semantics(
                    label: 'Drag to reorder ${s.name}',
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Icon(Icons.drag_handle_rounded, color: AppTheme.muted),
                    ),
                  ),
                ),
              ]),
            );
          },
        ),
        _TimelineRow(
          ring: AppTheme.accentText,
          fill: AppTheme.brand,
          last: true,
          title: destinationName != null && destinationName.isNotEmpty ? destinationName : 'Choose on the map',
          titleColor: destinationName != null && destinationName.isNotEmpty ? null : AppTheme.accentText,
          subtitle: r != null ? 'Destination · ${formatDistance(r.distanceM)}' : 'Destination',
          onTap: _pickDestination,
          trailing: Icon(Icons.edit_location_alt_outlined, size: 22, color: AppTheme.muted),
          semanticsLabel: 'Destination: ${destinationName ?? 'not set'}. Pick on the map',
        ),
        if (recent.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Wrap(
              spacing: Space.s8,
              runSpacing: Space.s8,
              children: [
                for (final p in recent)
                  ActionChip(
                    avatar: Icon(Icons.history_rounded, size: 18, color: AppTheme.accentText),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    labelStyle: AppText.label.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700),
                    tooltip: 'Ride to ${p.name}',
                    backgroundColor: AppTheme.card,
                    side: BorderSide(color: AppTheme.border, width: 2),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: () => _setDestination(p),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Text('Stops are optional. Long-press the map to add one there.', style: AppText.caption),
        if (!_suggestionsHidden && _suggestions.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          PlaceSuggestionsStrip(
            suggestions: _suggestions,
            onClose: () => setState(() => _suggestionsHidden = true),
            onOpen: _stops.length >= _maxStops ? null : _addSuggestedStop,
          ),
        ],
      ],
    );
  }

  /// v3.64: suggestions along start -> destination (place reviews by riders, src/stop_intel.js).
  Future<void> _loadSuggestions(int req) async {
    final svc = context.read<PlaceReviewService?>();
    final a = _start, b = _destination;
    if (svc == null || a == null || b == null || !context.featureOn('placeReviews')) return;
    final list = await svc.suggest(lat: a.lat, lng: a.lng, toLat: b.lat, toLng: b.lng, kind: 'both');
    if (!mounted || req != _routeRequest) return;
    setState(() => _suggestions = list.take(6).toList());
  }

  void _addSuggestedStop(PlaceSuggestion s) {
    if (_stops.any((x) => (x.lat - s.lat).abs() < 1e-4 && (x.lng - s.lng).abs() < 1e-4)) return;
    setState(() => _stops.add(PickedPlace(lat: s.lat, lng: s.lng, name: s.name, category: s.isStay ? 'OTHER' : 'FOOD', plannedDwellMin: s.isStay ? 0 : 30)));
    _scheduleRouteRefresh();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(persist: false, content: Text('${s.name} added as a stop. We will ask how it was.')));
  }
}

/// 18 px timeline dot: a 4 px ring on the card, or [fill]ed solid.
class _RouteDot extends StatelessWidget {
  final Color ring;
  final Color? fill;
  final double size;
  const _RouteDot({required this.ring, this.fill, this.size = 18});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill ?? AppTheme.card,
          border: Border.all(color: ring, width: 4),
        ),
      ),
    );
  }
}

/// One entry of the vertical route timeline: ring dot and a 3 px rail on
/// the left, name 15/800 and detail 13/600, optional chip and trailing.
class _TimelineRow extends StatelessWidget {
  final Color ring;
  final Color? fill;
  final String title;
  final Color? titleColor;
  final String subtitle;
  final Widget? chip;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool last;
  final String? semanticsLabel;

  const _TimelineRow({
    super.key,
    required this.ring,
    this.fill,
    required this.title,
    this.titleColor,
    required this.subtitle,
    this.chip,
    this.trailing,
    this.onTap,
    this.last = false,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final c = chip;
    final t = trailing;
    final body = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: _RouteDot(ring: ring, fill: fill),
                ),
                if (!last) Expanded(child: Center(child: Container(width: 3, color: AppTheme.border2))),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(0, 10, 0, last ? 10 : 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: titleColor ?? AppTheme.text, fontSize: 15, fontWeight: FontWeight.w600, height: 1.25),
                        ),
                      ),
                      if (c != null) ...[const SizedBox(width: 8), c],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label),
                ],
              ),
            ),
          ),
          if (t != null) Center(child: t),
        ],
      ),
    );
    final tappable = onTap == null
        ? body
        : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12), child: body);
    if (semanticsLabel == null) return tappable;
    return Semantics(label: semanticsLabel, button: onTap != null, child: tappable);
  }
}

/// A planned stop on the planner map: its type icon in an amber ring.
class _StopMarker extends StatelessWidget {
  final int index;
  final PickedPlace place;

  const _StopMarker({required this.index, required this.place});

  @override
  Widget build(BuildContext context) {
    final kind = StopKind.fromCategory(place.category);
    return Semantics(
      label: 'Stop ${index + 1}, ${stopKindChoiceLabel(kind)}: ${place.name}',
      excludeSemantics: true,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle, border: Border.all(color: AppTheme.warnText, width: 3)),
        child: Icon(kind.icon, size: 16, color: AppTheme.warnText),
      ),
    );
  }
}

/// Opened by a long-press on the planner map: the place name (looked up,
/// editable), the stop type, then [Add stop]. Returns a [PickedPlace].
class _AddStopSheet extends StatefulWidget {
  final GeoService geo;
  final LatLng point;

  const _AddStopSheet({required this.geo, required this.point});

  @override
  State<_AddStopSheet> createState() => _AddStopSheetState();
}

class _AddStopSheetState extends State<_AddStopSheet> {
  final TextEditingController _name = TextEditingController();
  bool _naming = true;
  bool _edited = false;
  StopKind? _kind;

  @override
  void initState() {
    super.initState();
    _lookUpName();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _lookUpName() async {
    final n = await widget.geo.reverse(widget.point.latitude, widget.point.longitude);
    if (!mounted) return;
    setState(() {
      _naming = false;
      if (!_edited && n != null) _name.text = n;
    });
  }

  void _add() {
    final kind = _kind;
    if (kind == null) return;
    final typed = _name.text.trim();
    final p = widget.point;
    if (!mounted) return;
    Navigator.pop(
      context,
      PickedPlace(
        lat: p.latitude,
        lng: p.longitude,
        name: typed.isNotEmpty ? typed : stopKindChoiceLabel(kind),
        category: stopWireCode(kind),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            onChanged: (_) => _edited = true,
            style: AppText.body,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Name',
              hintText: _naming ? 'Finding the place name' : 'Name this stop',
              suffixIcon: _naming
                  ? Padding(
                      padding: const EdgeInsets.all(14),
                      child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.muted)),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 18),
          const DsSectionHeader('What kind of stop?'),
          const SizedBox(height: 10),
          StopKindChoices(selected: _kind, onSelected: (k) => setState(() => _kind = k)),
          const SizedBox(height: 18),
          DsButton(
            icon: Icons.add_location_alt_rounded,
            label: 'Add stop',
            onPressed: _kind == null ? null : _add,
          ),
        ],
      ),
    );
  }
}


/// v3.64 when the ride starts: "Plan, start later" (default; the rider taps Start ride, optionally at a planned
/// time the group sees) or "Start right away".
class _StartWhenRow extends StatelessWidget {
  final bool startNow;
  final DateTime? scheduledAt;
  final ValueChanged<bool> onStartNow;
  final VoidCallback onPickTime;
  final VoidCallback onClearTime;
  const _StartWhenRow({required this.startNow, required this.scheduledAt, required this.onStartNow, required this.onPickTime, required this.onClearTime});

  @override
  Widget build(BuildContext context) {
    final at = scheduledAt;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('When', style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('planner_start_later'),
                label: const Text('Plan for later'),
                selected: !startNow,
                onSelected: (_) => onStartNow(false),
              ),
              ChoiceChip(
                key: const ValueKey('planner_start_now'),
                label: const Text('Start right away'),
                selected: startNow,
                onSelected: (_) => onStartNow(true),
              ),
            ],
          ),
          if (!startNow) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    at == null
                        ? 'Optional. Without a date it is saved as a draft. Nothing starts until you tap Start ride.'
                        : 'Planned for ${RideLifecycle.whenLabel(at, DateTime.now())}. Nothing starts until you tap Start ride.',
                    style: AppText.caption.copyWith(color: AppTheme.text2),
                  ),
                ),
                TextButton(
                  key: const ValueKey('planner_pick_time'),
                  onPressed: onPickTime,
                  child: Text(at == null ? 'Set a time' : 'Change'),
                ),
                if (at != null) IconButton(tooltip: 'Clear the time', onPressed: onClearTime, icon: const Icon(Icons.close_rounded, size: 20)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
