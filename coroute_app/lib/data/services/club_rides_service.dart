import 'package:flutter/foundation.dart';

import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

// v3.62 club-hosted rides (owner, 5 Dec 2026): REST calls of gateway/src/club_ride_routes.js. One instance per
// ApiClient ([ClubRidesService.of]) so nothing changes in main.dart. Club ride text never goes into logs.

/// Result of a write: null = done, else the words to show (and the field the gateway pointed at, if any).
class ClubRideResult {
  const ClubRideResult({this.error, this.field, this.status, this.code});
  final String? error;
  final String? field;
  final String? status;
  final String? code;
  bool get ok => error == null;
}

class ClubRidesService extends ChangeNotifier {
  ClubRidesService(this._api);
  final ApiClient _api;

  static final Expando<ClubRidesService> _byApi = Expando('clubRides');

  /// The shared service of this ApiClient.
  static ClubRidesService of(ApiClient api) => _byApi[api] ??= ClubRidesService(api);

  /// Both switches on (communityRides + clubRidesV2).
  static bool get enabled => FeatureFlagsService.on('communityRides') && FeatureFlagsService.on(FeatureFlagsService.clubRidesV2Flag);

  static String _p(String crewId, String rideId) => '/crews/${Uri.encodeComponent(crewId)}/rides/${Uri.encodeComponent(rideId)}';

  final Map<String, List<ClubRideCardData>> _byClub = {};
  List<ClubRideCardData> _explore = const [];
  DateTime? _exploreAt;

  List<ClubRideCardData> ridesOf(String crewId) => _byClub[crewId] ?? const [];

  /// v3.62: the gateway's answer to "may this club host Public rides" (level 2+ or approved operator), from GET /rides.
  final Map<String, bool> _canPublic = {};
  bool canPublicOf(String crewId) => _canPublic[crewId] ?? false;

  /// v3.62 community rides: may I host here (crew "who can host" setting), will an admin check my ride first, and is
  /// this a crew or a club (the words on the screens). From the same GET /rides answer.
  final Map<String, bool> _canHost = {};
  final Map<String, bool> _needsCheck = {};
  final Map<String, bool> _isCrew = {};
  bool? canHostOf(String crewId) => _canHost[crewId];
  bool needsCheckOf(String crewId) => _needsCheck[crewId] ?? false;
  bool isCrewOf(String crewId) => _isCrew[crewId] ?? false;
  List<ClubRideCardData> get exploreRides => _explore;

  /// GET /crews/:crewId/rides: this club's v3.62 club rides (upcoming first). Keeps the last answer on failure.
  Future<List<ClubRideCardData>> loadClub(String crewId, {String clubName = ''}) async {
    if (!enabled) return const [];
    try {
      final res = await _api.get('/crews/${Uri.encodeComponent(crewId)}/rides');
      final list = ClubRideCardData.listOf(res, crewId: crewId, clubName: clubName)..sort((a, b) => a.startAt.compareTo(b.startAt));
      _byClub[crewId] = list;
      if (res is Map) _canPublic[crewId] = res['canPublic'] == true;
      if (res is Map && res['canHost'] is bool) _canHost[crewId] = res['canHost'] == true;
      if (res is Map) _needsCheck[crewId] = res['needsCheck'] == true;
      if (res is Map) _isCrew[crewId] = res['kind'] == 'crew';
      _clubAt[crewId] = DateTime.now();
      notifyListeners();
      return list;
    } on ApiException {
      return ridesOf(crewId);
    } catch (_) {
      return ridesOf(crewId);
    }
  }

  final Map<String, DateTime> _clubAt = {};

  /// v3.62 wiring: the club rides of the rider's own clubs (crewId, name), at most [max] clubs, each at most once a
  /// minute, so Home's story rings and Community's "Coming up" have something to show without opening each club.
  Future<void> loadMine(Iterable<(String, String)> clubs, {int max = 8, Duration fresh = const Duration(seconds: 60)}) async {
    if (!enabled) return;
    final now = DateTime.now();
    final todo = [
      for (final c in clubs.take(max))
        if (_clubAt[c.$1] == null || now.difference(_clubAt[c.$1]!) > fresh) c,
    ];
    if (todo.isEmpty) return;
    await Future.wait([for (final c in todo) loadClub(c.$1, clubName: c.$2)]);
  }

  /// GET /explore/club-rides near a point (public rides that passed review; area only). Cached 60 s.
  Future<List<ClubRideCardData>> loadExplore({double? lat, double? lng, String? city, bool force = false}) async {
    if (!enabled) return const [];
    if (!force && _exploreAt != null && DateTime.now().difference(_exploreAt!) < const Duration(seconds: 60)) return _explore;
    final q = <String>[
      if (lat != null && lng != null) 'lat=${lat.toStringAsFixed(2)}&lng=${lng.toStringAsFixed(2)}',
      if ((lat == null || lng == null) && city != null && city.trim().isNotEmpty) 'city=${Uri.encodeQueryComponent(city.trim())}',
    ].join('&');
    try {
      final res = await _api.get('/explore/club-rides${q.isEmpty ? '' : '?$q'}');
      _explore = ClubRideCardData.listOf(res, clubOnly: false);
      _exploreAt = DateTime.now();
      notifyListeners();
    } catch (_) {/* keep the last list */}
    return _explore;
  }

  /// Upcoming club rides I am in or waiting on, across the clubs loaded so far (for the Home story ring).
  List<ClubRideCardData> myUpcoming({DateTime? now}) {
    final t = now ?? DateTime.now();
    final out = <ClubRideCardData>[
      for (final l in _byClub.values)
        for (final r in l)
          if (r.myStatus != null && r.startAt.isAfter(t) && !r.cancelled) r,
    ]..sort((a, b) => a.startAt.compareTo(b.startAt));
    return out;
  }

  /// GET the ride page for me. Throws ApiException (404: not found or not for me).
  Future<ClubRidePageData?> page(String crewId, String rideId) async => ClubRidePageData.fromJson(await _api.get(_p(crewId, rideId)));

  Future<ClubRideResult> _write(Future<dynamic> Function() call, {String? crewId}) async {
    try {
      final res = await call();
      if (crewId != null) loadClub(crewId);
      return ClubRideResult(status: res is Map ? res['status']?.toString() : null);
    } on ApiException catch (e) {
      final reason = e.reason ?? (e.body?['reason']?.toString());
      final field = e.body?['field']?.toString();
      final msg = reason != null ? ClubRideText.reasonText(reason) : (e.code != null && ClubRideStateMachine.errorText(e.code) != ClubRideStateMachine.errorText(null) ? ClubRideStateMachine.errorText(e.code) : e.message);
      return ClubRideResult(error: msg, field: field, code: e.code);
    } catch (_) {
      return const ClubRideResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  /// POST /crews/:crewId/rides (the 8-step host flow). Returns the new ride id in [ClubRideResult.status].
  Future<ClubRideResult> create(String crewId, ClubRideDraft d) async {
    final p = d.problemOf(HostStep.review);
    if (p.isNotEmpty) return ClubRideResult(error: p);
    try {
      final res = await _api.post('/crews/${Uri.encodeComponent(crewId)}/rides', d.toJson());
      loadClub(crewId);
      final ride = res is Map && res['ride'] is Map ? res['ride'] as Map : const {};
      return ClubRideResult(status: ride['rideId']?.toString(), code: ride['review']?.toString());
    } on ApiException catch (e) {
      final reason = e.reason ?? e.body?['reason']?.toString();
      return ClubRideResult(error: reason != null ? ClubRideText.reasonText(reason) : (e.code == 'PUBLIC_NOT_ALLOWED' ? ClubRideStateMachine.errorText(e.code) : e.message), field: e.body?['field']?.toString(), code: e.code);
    } catch (_) {
      return const ClubRideResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  /// PATCH /crews/:crewId/rides/:rideId (edit: only the fields given change).
  Future<ClubRideResult> edit(String crewId, String rideId, Map<String, Object?> patch) => _write(() => _api.patch(_p(crewId, rideId), patch), crewId: crewId);

  Future<ClubRideResult> ask(String crewId, String rideId, {String note = '', bool gear = false, bool papers = false, bool rain = false, bool askAnyway = false, bool waitlist = false}) {
    final p = ClubRideText.problem(note);
    if (p.isNotEmpty) return Future.value(ClubRideResult(error: p, field: 'note'));
    return _write(() => _api.post('${_p(crewId, rideId)}/ask', {
          if (note.trim().isNotEmpty) 'note': note.trim(),
          'ticks': {'gear': gear, 'papers': papers, 'rain': rain},
          if (askAnyway) 'askAnyway': true,
          if (waitlist) 'waitlist': true,
        }), crewId: crewId);
  }

  Future<ClubRideResult> take(String crewId, String rideId) => _write(() => _api.post('${_p(crewId, rideId)}/take', const {}), crewId: crewId);
  Future<ClubRideResult> leave(String crewId, String rideId) => _write(() => _api.post('${_p(crewId, rideId)}/leave', const {}), crewId: crewId);

  Future<ClubRideInbox> inbox(String crewId, String rideId) async => ClubRideInbox.fromJson(await _api.get('${_p(crewId, rideId)}/requests'));

  Future<ClubRideResult> decide(String crewId, String rideId, String userId, {required bool approve, String? line}) =>
      _write(() => _api.post('${_p(crewId, rideId)}/decide', {'userId': userId, 'approve': approve, 'line': ?line}));
  Future<ClubRideResult> promote(String crewId, String rideId, String userId) => _write(() => _api.post('${_p(crewId, rideId)}/waitlist/promote', {'userId': userId}));
  Future<ClubRideResult> setRole(String crewId, String rideId, String userId, String? role) => _write(() => _api.post('${_p(crewId, rideId)}/roster/role', {'userId': userId, 'role': role}));
  Future<ClubRideResult> remove(String crewId, String rideId, String userId) => _write(() => _api.post('${_p(crewId, rideId)}/roster/remove', {'userId': userId}));

  /// POST .../message: to = in | asked | waitlist | all. Text is checked here first (same rules as the gateway).
  Future<ClubRideResult> message(String crewId, String rideId, String text, {String to = 'in'}) {
    final p = ClubRideText.problem(text);
    if (p.isNotEmpty) return Future.value(ClubRideResult(error: p, field: 'text'));
    return _write(() => _api.post('${_p(crewId, rideId)}/message', {'text': text.trim(), 'to': to}));
  }

  Future<ClubRideResult> cancel(String crewId, String rideId, {required String reason, String note = ''}) {
    final p = ClubRideText.problem(note);
    if (p.isNotEmpty) return Future.value(ClubRideResult(error: p, field: 'note'));
    return _write(() => _api.post('${_p(crewId, rideId)}/cancel', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()}), crewId: crewId);
  }

  Future<ClubRideResult> report(String crewId, String rideId, String reason, {String note = ''}) =>
      _write(() => _api.post('${_p(crewId, rideId)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()}));
}
