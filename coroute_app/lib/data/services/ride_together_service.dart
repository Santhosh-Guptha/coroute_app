import 'dart:async';
import '../../domain/notify/status_text.dart';

import 'package:flutter/foundation.dart';

import '../../domain/fuel/group_fuel_consensus.dart';
import '../../domain/intel/falling_behind.dart';
import '../../domain/mesh/mesh_frame.dart';
import '../../domain/mesh/mesh_messages.dart';
import '../../domain/places/place_poi.dart';
import '../../domain/ride/arrival_board.dart';
import '../../domain/ride/group_safety_rider.dart';
import '../../domain/ride/ride_facts.dart';
import '../../domain/ride/ride_together.dart';
import '../../domain/tracking/geo_math.dart';
import '../models/convoy_model.dart';
import '../models/rider_model.dart';
import '../models/route_essential.dart';
import 'convoy_service.dart';
import 'feature_flags_service.dart';
import 'geo_service.dart';
import 'offline_link/offline_link_service.dart';
import 'realtime_service.dart';
import 'route_essentials_service.dart';
import 'route_weather_service.dart';
import 'safety_service.dart';

/// Phase 2 Ride Together coordinator (v3.58.7).
///
/// Composes existing pure-Dart group intelligence (`LeadTrailTracker`,
/// `FallingBehindPredictor`, `CalmPaceAdvisor`, `MeetPointSnapper`,
/// `GroupSplitDetector`, `RoadAheadPicker`, `GroupFuelStopCardData`,
/// `ArrivalBoard`, and `RideTogetherArbitrator`) and keeps the live WS + mesh
/// state in sync without adding duplicate math or heavy network polling.
class RideTogetherService extends ChangeNotifier {
  RideTogetherService({
    required this.convoys,
    required this.rt,
    this.offlineLink,
    this.safety,
    this.essentials,
    this.routeWeather,
    this.placesProvider,
    this.stationsProvider,
    bool Function(String id)? featureOn,
    int Function()? clock,
  })  : _featureOn = featureOn ?? FeatureFlagsService.on,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    convoys.addListener(_recompute);
    safety?.addListener(_recompute);
    essentials?.addListener(_recompute);
    routeWeather?.addListener(_recompute);
    _flagsInstance = FeatureFlagsService.instance;
    _flagsInstance?.addListener(_recompute);
    _rtSub = rt.events.listen(_onWsEvent);
    if (offlineLink != null) {
      _prevMeshHandler = offlineLink!.onMeetPointReceived;
      offlineLink!.onMeetPointReceived = _onMeshMeetPoint;
    }
    _recompute();
  }

  final ConvoyService convoys;
  final RealtimeService rt;
  final OfflineLinkService? offlineLink;
  final SafetyService? safety;
  final RouteEssentialsService? essentials;
  final RouteWeatherService? routeWeather;
  final Iterable<PlacePoi> Function()? placesProvider;
  final List<RouteEssential> Function()? stationsProvider;
  final bool Function(String id) _featureOn;
  final int Function() _clock;

  FeatureFlagsService? _flagsInstance;
  StreamSubscription<Map<String, dynamic>>? _rtSub;
  void Function(int origin, MeshMeetPoint meetPoint, MeshFrame f)? _prevMeshHandler;

  final LeadTrailTracker _leadTrail = LeadTrailTracker();
  final FallingBehindPredictor _behindPredictor = FallingBehindPredictor();

  String? _groupId;
  ActiveMeetPoint? _activeMeet;
  bool _myOwnRoute = false;
  bool _voiceCardOpen = false;
  int _lastLeadFixTs = -1;
  String? _statusBanner;
  int _statusBannerUntilMs = 0;

  String? _dismissedKey;
  bool _disposed = false;

  GroupSpreadSummary? _spreadSummary;
  List<ArrivalRow> _arrivalRows = const [];
  RideTogetherActiveCard? _activeCard;

  bool get isEnabled => _on('rideTogether') && _hasStartedGroup(convoys.activeConvoy);
  bool get isLead => _canActAsLead(convoys.activeConvoy, convoys.myUserId);
  bool get myOwnRoute => _myOwnRoute;
  ActiveMeetPoint? get activeMeetPoint => _on('meetPoint') ? _activeMeet : null;
  List<ArrivalRow> get arrivalRows => _arrivalRows;
  GroupSpreadSummary? get spreadSummary => _on('groupPace') ? _spreadSummary : null;
  RideTogetherActiveCard? get activeCard => isEnabled ? _activeCard : null;
  List<(double, double)> get leadTrailLine => _leadTrail.line;

  String? get statusBanner {
    if (!isEnabled || _statusBanner == null) return null;
    if (_clock() > _statusBannerUntilMs) return null;
    return _statusBanner;
  }

  bool _on(String id) => _featureOn('rideTogether') && _featureOn(id);

  bool _hasStartedGroup(ConvoyModel? c) =>
      c != null && !c.isSoloRide && c.tripStatus != 'ENDED';

  bool _canActAsLead(ConvoyModel? c, String? uid) {
    if (c == null || uid == null || uid.isEmpty) return false;
    if (convoys.canEditRoute) return true;
    return c.ridingLeadId == uid || c.riders[uid]?.role == 'LEAD';
  }

  /// Called by UI when external overlays (VoiceOverlayCard, FuelApprovalCard) open/close.
  void setVoiceCardOpen(bool open) {
    if (_voiceCardOpen == open) return;
    _voiceCardOpen = open;
    _recompute();
  }

  /// Snaps [lat]/[lng] within 300 m to the safest category (FUEL -> FOOD -> REST -> PARKING),
  /// or returns the exact tap with `'Lead will wait ahead'`.
  MeetPointSnapCandidate previewMeetSnap(double lat, double lng) {
    return MeetPointSnapper.snap(
      lat: lat,
      lng: lng,
      nearbyPlaces: placesProvider?.call() ?? const [],
    );
  }

  /// Lead sets or snaps a lightweight meeting point and fans it out via WS + offline mesh (`0x12`).
  bool sendMeetPoint({
    required double lat,
    required double lng,
    String? placeName,
    String? category,
    bool? fallbackWait,
  }) {
    final c = convoys.activeConvoy;
    final uid = convoys.myUserId;
    if (!_on('meetPoint') || c == null || uid == null || !_canActAsLead(c, uid)) {
      return false;
    }
    final snapped = (placeName != null && category != null)
        ? MeetPointSnapCandidate(
            lat: lat,
            lng: lng,
            placeName: placeName,
            category: category,
            fallbackWait: fallbackWait ?? false,
            snappedDistanceM: 0,
          )
        : previewMeetSnap(lat, lng);

    final now = _clock();
    final myName = c.riders[uid]?.name ?? 'Lead';
    final sentWs = rt.send({
      'type': 'MEET_POINT',
      'lat': snapped.lat,
      'lng': snapped.lng,
      'placeName': snapped.placeName,
      'category': snapped.category,
      'fallbackWait': snapped.fallbackWait,
    });
    final sentMesh = offlineLink?.sendMeetPoint(
          MeshMeetPoint(
            lat: snapped.lat,
            lng: snapped.lng,
            setBy: meshShortId(uid),
            tsMs: now,
            placeName: snapped.placeName,
          ),
        ) ??
        false;
    if (!sentWs && !sentMesh) return false;

    _activeMeet = ActiveMeetPoint(
      meetId: 'local_${now}_${meshShortId(uid)}',
      lat: snapped.lat,
      lng: snapped.lng,
      placeName: snapped.placeName,
      category: snapped.category,
      fallbackWait: snapped.fallbackWait,
      setByUserId: uid,
      setByName: myName,
      tsMs: now,
    );
    _dismissedKey = null;
    _recompute();
    return true;
  }

  /// Lead clears the active meeting point ("Ride on").
  bool clearMeetPoint() {
    final c = convoys.activeConvoy;
    final uid = convoys.myUserId;
    if (!_on('meetPoint') || c == null || uid == null || !_canActAsLead(c, uid)) {
      return false;
    }
    rt.send({'type': 'MEET_POINT', 'clear': true});
    _activeMeet = null;
    _arrivalRows = const [];
    _recompute();
    return true;
  }

  /// Lead broadcasts a route detour (> 300 m) to followers via `ROUTE_FOLLOW`.
  bool broadcastFollowRoute({
    required List<(double, double)> line,
    List<dynamic> legs = const [],
    String reason = 'LEAD_DETOUR',
  }) {
    final c = convoys.activeConvoy;
    final uid = convoys.myUserId;
    if (!_on('followLead') || c == null || uid == null || !_canActAsLead(c, uid) || line.length < 2) {
      return false;
    }
    return rt.send({
      'type': 'ROUTE_FOLLOW',
      'line': [
        for (final p in line) {'lat': p.$1, 'lng': p.$2},
      ],
      if (legs.isNotEmpty) 'legs': legs,
      'reason': reason,
    });
  }

  void chooseMyOwnRoute() {
    _myOwnRoute = true;
    _leadTrail.resetMissedTurnHold();
    _recompute();
  }

  void rejoinLeadRoute() {
    _myOwnRoute = false;
    _leadTrail.resetMissedTurnHold();
    _recompute();
  }

  /// Lead: taps "Route group" on Board 11 (`FuelLead`) to add the suggested fuel station.
  bool routeGroupToFuelStop() {
    final c = convoys.activeConvoy;
    final uid = convoys.myUserId;
    final card = _activeCard;
    if (!_on('groupFuelStop') || c == null || uid == null || !_canActAsLead(c, uid)) {
      return false;
    }
    final f = card?.fuelStop;
    if (f == null || !f.isForLead || f.stationLat == null || f.stationLng == null) {
      return false;
    }
    final ok = convoys.addStop(
      PickedPlace(
        name: f.stationName,
        lat: f.stationLat!,
        lng: f.stationLng!,
        category: 'FUEL',
      ),
    );
    if (ok) {
      _dismissedKey = _cardDismissKey(card!);
      _recompute();
    }
    return ok;
  }

  bool acceptSplitMeetPoint() {
    final s = _activeCard?.split;
    if (s == null) return false;
    return sendMeetPoint(
      lat: s.lat,
      lng: s.lng,
      placeName: s.placeName,
      category: s.category,
      fallbackWait: false,
    );
  }

  void dismissCurrentCard() {
    final card = _activeCard;
    if (card == null) return;
    _dismissedKey = _cardDismissKey(card);
    if (card.kind == RideTogetherCardKind.missedTurn) {
      _leadTrail.resetMissedTurnHold();
    }
    _recompute();
  }

  void _onWsEvent(Map<String, dynamic> e) {
    if (_disposed) return;
    final type = e['type']?.toString() ?? '';
    switch (type) {
      case 'SNAPSHOT':
      case 'JOINED':
        final group = e['group'];
        final rawMp = (group is Map ? group['meetPoint'] : null) ?? e['meetPoint'];
        if (rawMp is Map) {
          final parsed = ActiveMeetPoint.fromJson(Map<String, dynamic>.from(rawMp));
          if (parsed.lat != 0 || parsed.lng != 0) {
            if (_activeMeet == null || parsed.tsMs >= _activeMeet!.tsMs) {
              _activeMeet = parsed;
            }
          }
        }
        _recompute();
        break;
      case 'MEET_POINT':
        if (e['cleared'] == true || e['meetPoint'] == null) {
          _activeMeet = null;
          _arrivalRows = const [];
        } else if (e['meetPoint'] is Map) {
          _activeMeet = ActiveMeetPoint.fromJson(
            Map<String, dynamic>.from(e['meetPoint'] as Map),
          );
          _dismissedKey = null;
        }
        _recompute();
        break;
      case 'ROUTE_FOLLOW':
        if (_on('followLead') && !_myOwnRoute && !isLead) {
          final byName = StatusText.safetyNameOr(e['leadName']?.toString(), '');
          _statusBanner = 'Following ${byName.isEmpty ? 'Lead' : byName}\'s detour';
          _statusBannerUntilMs = _clock() + 8000;
          final rawLine = e['line'];
          if (rawLine is List && rawLine.length >= 2) {
            final pts = <(double, double)>[];
            for (final item in rawLine) {
              if (item is Map) {
                final lat = (item['lat'] as num?)?.toDouble();
                final lng = (item['lng'] as num?)?.toDouble();
                if (lat != null && lng != null) pts.add((lat, lng));
              }
            }
            if (pts.length >= 2) {
              _leadTrail.seedFromPolylinePoints(pts, _clock());
            }
          }
          _recompute();
        }
        break;
      case 'ALERT':
      case 'SOS':
        _recompute();
        break;
    }
  }

  void _onMeshMeetPoint(int origin, MeshMeetPoint m, MeshFrame f) {
    _prevMeshHandler?.call(origin, m, f);
    if (_disposed || !_on('meetPoint')) return;
    final c = convoys.activeConvoy;
    String? uid;
    String name = 'Lead';
    if (c != null) {
      for (final r in c.riders.values) {
        if (meshShortId(r.userId) == m.setBy) {
          uid = r.userId;
          if (r.name.trim().isNotEmpty) name = r.name.trim();
          break;
        }
      }
    }
    if (_activeMeet == null || m.tsMs >= _activeMeet!.tsMs) {
      _activeMeet = ActiveMeetPoint(
        meetId: 'mesh_${m.tsMs}_${m.setBy}',
        lat: m.lat,
        lng: m.lng,
        placeName: m.placeName,
        category: 'MEET',
        fallbackWait: m.placeName == MeetPointSnapper.fallbackLabel,
        setByUserId: uid ?? '${m.setBy}',
        setByName: name,
        tsMs: m.tsMs,
      );
      _dismissedKey = null;
      _recompute();
    }
  }

  void _recompute() {
    if (_disposed) return;
    final c = convoys.activeConvoy;
    final uid = convoys.myUserId;
    if (c == null || uid == null || !_hasStartedGroup(c)) {
      if (_groupId != null || _activeCard != null || _spreadSummary != null || _activeMeet != null) {
        _resetGroupState();
        notifyListeners();
      }
      return;
    }

    if (_groupId != c.groupId) {
      _resetGroupState();
      _groupId = c.groupId;
    }

    if (!_on('rideTogether')) {
      final changed = _activeCard != null || _spreadSummary != null || _arrivalRows.isNotEmpty;
      _activeCard = null;
      _spreadSummary = null;
      _arrivalRows = const [];
      if (changed) notifyListeners();
      return;
    }

    final now = _clock();
    final me = c.riders[uid];
    final route = c.routeLine;
    final iAmLead = _canActAsLead(c, uid);
    final leadId = c.ridingLeadId ?? c.createdByUserId;
    final leadRider = c.riders[leadId];
    final leadName = leadRider?.name.isNotEmpty == true ? leadRider!.name : 'Lead';

    if (leadRider != null &&
        RideFacts.hasPosition(leadRider) &&
        leadRider.lastSeenEpochMs != _lastLeadFixTs) {
      _lastLeadFixTs = leadRider.lastSeenEpochMs;
      _leadTrail.addLeadFix(leadRider.lat, leadRider.lng, now);
    }

    final emergencyOrCalmOpen = (safety?.emergencyOpen ?? false) ||
        c.activeAlerts.any((a) => !a.resolved);

    final mp = _on('meetPoint') ? _activeMeet : null;
    if (mp != null) {
      final inputs = [
        for (final r in c.riders.values)
          ArrivalInput(
            userId: r.userId,
            name: r.name.isEmpty ? 'Rider' : r.name,
            lat: RideFacts.hasPosition(r) ? r.lat : null,
            lng: RideFacts.hasPosition(r) ? r.lng : null,
            speedKmh: r.speedKmh,
            lastSeenMs: r.lastSeenEpochMs,
          ),
      ];
      _arrivalRows = ArrivalBoard.rows(
        inputs,
        targetLat: mp.lat,
        targetLng: mp.lng,
        myId: uid,
        nowMs: now,
      );
    } else {
      _arrivalRows = const [];
    }

    final stretchM = c.distanceThresholdMeters > 0 ? c.distanceThresholdMeters : 2000.0;
    _spreadSummary = _on('groupPace')
        ? CalmPaceAdvisor.summarizeSpread(
            convoy: c,
            route: route,
            stretchThresholdM: stretchM,
            nowMs: now,
          )
        : null;

    FollowTurnCue? followTurn;
    MissedTurnState? missedTurn;
    if (_on('followLead') && !_myOwnRoute && !iAmLead && me != null && RideFacts.hasPosition(me)) {
      followTurn = _leadTrail.nextTurnCue(
        myLat: me.lat,
        myLng: me.lng,
        leadName: leadName,
      );
      missedTurn = _leadTrail.checkMissedTurn(
        myLat: me.lat,
        myLng: me.lng,
        myHeadingDeg: me.heading,
        leadName: leadName,
        nowMs: now,
      );
    }

    SplitMeetSuggestion? split;
    if (_on('meetPoint') && mp == null && route.length >= 2 && c.riders.length >= 3) {
      final safetyRiders = [
        for (final r in c.riders.values)
          GroupSafetyRider(
            userId: r.userId,
            name: r.name,
            lat: r.lat,
            lng: r.lng,
            speedKmh: r.speedKmh,
            lastSeenMs: r.lastSeenEpochMs,
            statusReason: r.statusReason,
          ),
      ];
      split = GroupSplitDetector.detect(
        riders: safetyRiders,
        route: route,
        places: placesProvider?.call() ?? const [],
        nowMs: now,
      );
    }

    GroupFuelStopCardData? fuelStop;
    if (_on('groupFuelStop') && me != null && RideFacts.hasPosition(me)) {
      final stations = stationsProvider?.call() ??
          essentials?.upcoming ??
          const <RouteEssential>[];
      final myAlong = route.length >= 2
          ? (GeoMath.alongRoute(me.lat, me.lng, route)?.along ?? 0.0)
          : 0.0;
      final consensus = GroupFuelConsensus.evaluate(
        convoy: c,
        upcomingStations: stations,
        progressM: myAlong,
      );
      fuelStop = GroupFuelStopCardData.fromConsensus(
        consensus: consensus,
        isLead: iAmLead,
      );
    }

    LeadBehindNotice? leadBehind;
    RearCalmNotice? rearCalm;
    if (_on('groupPace') && me != null) {
      final roadLimit = safety?.roadCare.roadView.value.limit?.kmh;
      final convLimit = c.speedLimitKmh > 0 ? c.speedLimitKmh : null;
      final effectiveLimit = _pickStricterLimit(roadLimit, convLimit);
      final pace = CalmPaceAdvisor.evaluatePace(
        convoy: c,
        route: route,
        predictor: _behindPredictor,
        myUserId: uid,
        isLead: iAmLead,
        mySpeedKmh: me.speedKmh,
        roadSpeedLimitKmh: effectiveLimit,
        nowMs: now,
        activeMeetPlaceName: mp?.placeName,
      );
      leadBehind = pace.forLead;
      rearCalm = pace.forRear;
    }

    RoadAheadSummaryCardData? roadAhead;
    if (_on('roadAhead') && me != null && RideFacts.hasPosition(me)) {
      roadAhead = _buildRoadAheadSummary(c, me);
    }

    var candidate = RideTogetherArbitrator.pickOne(
      emergencyOrCalmOpen: emergencyOrCalmOpen,
      voiceCardOpen: _voiceCardOpen,
      missedTurn: missedTurn,
      meetPoint: mp,
      arrivalRows: _arrivalRows,
      split: split,
      fuelStop: fuelStop,
      leadBehind: leadBehind,
      rearCalm: rearCalm,
      followTurn: followTurn,
      roadAhead: roadAhead,
    );

    if (candidate != null &&
        _dismissedKey != null &&
        _cardDismissKey(candidate) == _dismissedKey &&
        candidate.kind != RideTogetherCardKind.meetPoint) {
      candidate = null;
    }

    _activeCard = candidate;
    notifyListeners();
  }

  int? _pickStricterLimit(int? roadLimit, int? convLimit) {
    if (roadLimit != null && roadLimit > 0 && convLimit != null && convLimit > 0) {
      return roadLimit < convLimit ? roadLimit : convLimit;
    }
    return (roadLimit != null && roadLimit > 0) ? roadLimit : convLimit;
  }

  RoadAheadSummaryCardData? _buildRoadAheadSummary(ConvoyModel c, RiderModel me) {
    final issues = <RoadAheadIssue>[];
    for (final h in convoys.roadHazards) {
      if (h.lat == 0 && h.lng == 0) continue;
      final d = GeoMath.haversine(me.lat, me.lng, h.lat, h.lng);
      if (!d.isFinite || d > 15000) continue;
      issues.add(
        RoadAheadIssue(
          headline: '${h.classification.label} ahead',
          distanceM: d,
        ),
      );
    }

    final roadView = safety?.roadCare.roadView.value;
    if (roadView != null && roadView.curve != null && roadView.curveDistanceM > 0) {
      issues.add(
        RoadAheadIssue(
          headline: roadView.curve!.junction ? 'Sharp bend at junction' : 'Sharp curve ahead',
          distanceM: roadView.curveDistanceM.toDouble(),
        ),
      );
    }

    final wx = routeWeather?.liveReport;
    if (wx != null && wx.available) {
      for (final adv in wx.advice) {
        if (adv.id == 'RAIN' || adv.id == 'STORM' || adv.id == 'FOG') {
          issues.add(
            RoadAheadIssue(
              headline: adv.text,
              distanceM: 3000.0,
            ),
          );
          break;
        }
      }
    }

    return RoadAheadPicker.summarize(issues);
  }

  String _cardDismissKey(RideTogetherActiveCard c) => switch (c.kind) {
        RideTogetherCardKind.missedTurn => 'missed:${c.missedTurn?.turnDirection}',
        RideTogetherCardKind.meetPoint => 'meet:${c.meetPoint?.meetId}',
        RideTogetherCardKind.split => 'split:${c.split?.placeName}',
        RideTogetherCardKind.fuelStop => 'fuel:${c.fuelStop?.stationName}',
        RideTogetherCardKind.leadBehind => 'behind:${c.leadBehind?.riderUserId}',
        RideTogetherCardKind.rearCalm => 'rear:${c.rearCalm?.meetPlaceName ?? ''}',
        RideTogetherCardKind.followTurn => 'follow:${c.followTurn?.direction}',
        RideTogetherCardKind.roadAhead => 'road:${c.roadAhead?.title}',
      };

  void _resetGroupState() {
    _groupId = null;
    _activeMeet = null;
    _myOwnRoute = false;
    _lastLeadFixTs = -1;
    _dismissedKey = null;
    _statusBanner = null;
    _statusBannerUntilMs = 0;
    _spreadSummary = null;
    _arrivalRows = const [];
    _activeCard = null;
    _leadTrail.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    convoys.removeListener(_recompute);
    safety?.removeListener(_recompute);
    essentials?.removeListener(_recompute);
    routeWeather?.removeListener(_recompute);
    _flagsInstance?.removeListener(_recompute);
    _rtSub?.cancel();
    if (offlineLink != null) {
      offlineLink!.onMeetPointReceived = _prevMeshHandler;
    }
    super.dispose();
  }
}
