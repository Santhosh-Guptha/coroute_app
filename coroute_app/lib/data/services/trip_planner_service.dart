import 'package:flutter/foundation.dart';

import '../../domain/net/offline_policy.dart';
import '../../domain/trip_planner/trip_planner_models.dart';
import '../../domain/trips/trip_checklist.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

// v3.62 trip planner (owner, 6 Dec 2026): REST calls of gateway/src/trip_planner_routes.js. One instance per ApiClient
// ([TripPlannerService.of]) so nothing changes in main.dart; club rides (agent A) and operator trips (agent D) use the
// same service with their own [PlannerOwner]. Reads go through ApiClient.get, so the v3.57.8 OfflineSync read cache keeps
// the rider's offline copy (GET /planner/... is on OfflinePolicy's read allowlist); ticks and day choices wait in the
// offline queue. Trip text never goes into logs.

/// Result of a write: null error = done.
class PlannerResult {
  const PlannerResult({this.view, this.error, this.code, this.queued = false, this.told = 0});
  final PlannerView? view;
  final String? error;
  final String? code;
  final bool queued;

  /// Riders told by a publish (the change notice).
  final int told;
  bool get ok => error == null;
}

class TripPlannerService extends ChangeNotifier {
  TripPlannerService(this._api);
  final ApiClient _api;

  static final Expando<TripPlannerService> _byApi = Expando('tripPlanner');
  static TripPlannerService of(ApiClient api) => _byApi[api] ??= TripPlannerService(api);

  /// Admin switch `tripPlanner` (default ON). Off: the old day plan text and one live ride per trip.
  static const String flag = 'tripPlanner';
  static bool get enabled => FeatureFlagsService.on(flag);

  final Map<PlannerOwner, PlannerView> _cache = {};
  PlannerView? cached(PlannerOwner o) => _cache[o];

  /// GET the planner view. Offline: the last saved copy (OfflineSync). Throws ApiException (404 = not for me).
  Future<PlannerView?> load(PlannerOwner o) async {
    final v = PlannerView.fromJson(await _api.get(o.path), o);
    if (v != null) {
      _cache[o] = v;
      notifyListeners();
    }
    return v;
  }

  /// Error words for gateway codes.
  static String errorText(String? code, String fallback) => switch (code) {
        'NOT_HOST' => 'Only the host can change the plan.',
        'TRIP_NOT_FOUND' => 'This trip is not open to you, or it was removed.',
        'TRIP_OVER' => 'This trip is over.',
        'NO_DAYS' => 'Plan at least one day first.',
        'TOO_MANY_DAYS' => 'Trips are up to 14 days.',
        'TOO_MANY_STOPS' => 'Up to 12 stops a day.',
        'TOO_MANY_ITEMS' => 'Up to ${TripChecklist.maxItems} items on the carry list.',
        'DAY_FULL' => fallback,
        'SOME_DAYS_OFF' => 'This trip is for the whole trip only.',
        'NO_PLAN_B' => 'That day has no Plan B route.',
        'ALREADY_PUBLISHED' => 'This trip is already published. Edit its days instead.',
        'RATE_LIMITED' => fallback,
        'FEATURE_OFF' => 'The trip planner is turned off for now.',
        _ => fallback,
      };

  Future<PlannerResult> _view(PlannerOwner o, Future<dynamic> Function() call) async {
    try {
      final res = await call();
      if (OfflinePolicy.isQueued(res)) return const PlannerResult(queued: true);
      final v = PlannerView.fromJson(res, o);
      if (v != null) {
        _cache[o] = v;
        notifyListeners();
      }
      return PlannerResult(view: v, told: res is Map && res['told'] is num ? (res['told'] as num).toInt() : 0);
    } on ApiException catch (e) {
      return PlannerResult(error: errorText(e.code, e.message), code: e.code);
    } catch (_) {
      return const PlannerResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  /// Host: saves the draft days and / or carry list, luggage, join-for-some-days switch.
  Future<PlannerResult> save(PlannerOwner o, {Itinerary? itinerary, List<ChecklistItem>? carry, Luggage? luggage, bool? someDays}) => _view(
        o,
        () => _api.put(o.path, {
          if (itinerary != null) 'itinerary': itinerary.toJson(),
          if (carry != null) 'carry': [for (final i in carry.take(TripChecklist.maxItems)) i.toJson()],
          if (luggage != null) 'luggage': luggage.toJson(),
          'someDays': ?someDays,
        }),
      );

  /// Host: riders see the draft now; after the first publish one change notice goes to joined + interested riders.
  Future<PlannerResult> publish(PlannerOwner o, {String note = ''}) => _view(o, () => _api.post('${o.path}/publish', {if (note.trim().isNotEmpty) 'note': note.trim()}));

  /// Host or trip lead: Plan B on / off for a day (every rider of that day is told at once).
  Future<PlannerResult> planB(PlannerOwner o, int day, bool on) => _view(o, () => _api.post('${o.path}/planb', {'day': day, 'on': on}));

  /// Host: copy a past trip's days, carry list and luggage.
  Future<PlannerResult> duplicate(PlannerOwner o, PlannerOwner from) =>
      _view(o, () => _api.post('${o.path}/duplicate', {'fromKind': from.kind.name, 'fromOwnerId': from.ownerId, 'fromRideId': from.rideId}));

  Future<PlannerResult> _plain(Future<dynamic> Function() call) async {
    try {
      final res = await call();
      return PlannerResult(queued: OfflinePolicy.isQueued(res));
    } on ApiException catch (e) {
      return PlannerResult(error: errorText(e.code, e.message), code: e.code);
    } catch (_) {
      return const PlannerResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  /// Host: remind one rider of the open carry items (30 min gap).
  Future<PlannerResult> nudge(PlannerOwner o, String userId) => _plain(() => _api.post('${o.path}/nudge', {'userId': userId}));

  /// Rider: my ticks (waits offline and is sent later).
  Future<PlannerResult> setChecks(PlannerOwner o, Map<String, bool> checks) => _plain(() => _api.put('${o.path}/checks', {'checks': checks}));

  /// Rider: join for some days (null = the whole trip).
  Future<PlannerResult> setDays(PlannerOwner o, RiderDays? days) => _plain(() => _api.put('${o.path}/days', days == null ? {'all': true} : days.toJson()));

  /// Rider: read the change notice ("Keep my seat").
  Future<PlannerResult> seen(PlannerOwner o, int rev) => _plain(() => _api.post('${o.path}/seen', {'rev': rev}));

  /// My hosted itineraries (Duplicate a past trip). Empty on failure.
  Future<List<PastTrip>> mine() async {
    try {
      return PastTrip.listFrom(await _api.get('/planner/mine'));
    } catch (_) {
      return const [];
    }
  }
}
