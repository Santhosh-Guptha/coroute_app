import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/net/offline_policy.dart'; // v3.57.8 offline sync
import '../../domain/trips/trip_checklist.dart';
import '../../domain/trips/trip_plan.dart';
import '../models/convoy_model.dart';
import 'api_client.dart';
import 'convoy_service.dart';
import 'realtime_service.dart';
import 'trip_calendar_sync.dart';

/// The answer of a trip action: ok, or a plain message (and the gateway code for screens that react to it:
/// EMAIL_VERIFY_REQUIRED -> EmailVerifyPrompt, ACTIVE_TRIP_CONFLICT -> "You are on another ride").
class TripResult {
  final bool ok;
  final String? message;
  final String? code;
  final Object? data;
  const TripResult.ok([this.data])
      : ok = true,
        message = null,
        code = null;
  const TripResult.fail(this.message, [this.code])
      : ok = false,
        data = null;
}

/// v3.64 planned trips (docs/trip_plans_api_v364.md): My trips, the trip page, invitations, RSVP, Start ride and
/// Join ride. A plan is never the live ride: only [start] (host) and [joinLive] (rider) hand a LIVE convoy to
/// [ConvoyService.adoptLiveConvoy], which opens the cockpit. Lists are cached on the phone (shown offline).
class TripPlansService extends ChangeNotifier with WidgetsBindingObserver {
  TripPlansService(this._api, this._convoys, {RealtimeService? realtime, int Function()? clock})
      : _rt = realtime,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _api.addListener(_onApi);
    _rtSub = _rt?.events.listen(_onRealtime);
    _hadToken = _api.hasToken;
    _convoys.onPlanSaved = (_) => refresh().ignore();
    _offlineSub = _api.offline?.reconnected.listen((_) => refresh(force: true).ignore());
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}
    _loadCache().then((_) {
      if (_api.hasToken) refresh().ignore();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        _convoys.activeGroupId == null &&
        _headingTrip != null) {
      setHeading(_headingTrip!, false).ignore();
    }
  }

  static const String _cacheKey = 'trip_plans_cache_v364';

  final ApiClient _api;
  StreamSubscription<void>? _offlineSub;
  final ConvoyService _convoys;
  final RealtimeService? _rt;
  StreamSubscription<Map<String, dynamic>>? _rtSub;
  final int Function() _clock;

  /// Riders heading to the meeting point, per trip (from the socket's TRIP_HEADING_POS; positions stay in memory).
  final Map<String, Map<String, TripHeadingPos>> _headingPos = {};

  /// v3.57.7 trips in the phone calendar (set by main.dart; null in tests): synced after every list refresh.
  TripCalendarSync? calendar;

  final Map<String, TripSummary> _trips = {};
  final Map<String, TripDetail> _details = {};
  bool _loading = false;
  bool _loadedOnce = false;
  bool _hadToken = false;
  bool _disposed = false;
  String? _error;
  int _lastRefresh = 0;

  // Heading to the meeting point (my position to the trip's going riders, every 5 s while on).
  String? _headingTrip;
  int _headingUntil = 0;
  StreamSubscription<Position>? _headingSub;
  int _headingSentAt = 0;
  double? _headingLat, _headingLng;

  // "Not yet" on the host's Start prompt: asked again after 10 min.
  final Map<String, int> _startSnoozedUntil = {};

  List<TripSummary> get all => List.unmodifiable(_trips.values);
  List<TripSummary> get upcoming => TripPlanRules.upcoming(_trips.values);
  List<TripSummary> get drafts => TripPlanRules.drafts(_trips.values);
  List<TripSummary> get past => TripPlanRules.past(_trips.values);
  List<TripSummary> get invitations => [for (final t in upcoming) if (t.isPendingInvite) t];
  TripSummary? get nextTrip => TripPlanRules.nextTrip(_trips.values);

  /// Trips that are LIVE and that I am in but have not joined yet ("Ride started" card on Home).
  List<TripSummary> get liveToJoin {
    final active = _convoys.activeGroupId;
    return [
      for (final t in _trips.values)
        if (t.status == TripStatus.live && t.imIn && !t.isHostish && t.tripId != active && (t.groupId.isEmpty || t.groupId != active)) t,
    ];
  }

  /// Who is on the way to the meeting point of [tripId] (fresh in the last 10 min).
  List<TripHeadingPos> headingRiders(String tripId) {
    final now = _clock();
    return [for (final p in (_headingPos[tripId]?.values ?? const <TripHeadingPos>[])) if (now - p.at < 600000) p];
  }

  void _onRealtime(Map<String, dynamic> e) {
    if (e['type'] != 'TRIP_HEADING_POS') return;
    final trip = '${e['tripId'] ?? ''}', uid = '${e['userId'] ?? ''}';
    final lat = e['lat'], lng = e['lng'];
    if (trip.isEmpty || uid.isEmpty || lat is! num || lng is! num) return;
    _headingPos.putIfAbsent(trip, () => {})[uid] = TripHeadingPos(
      userId: uid,
      firstName: '${e['firstName'] ?? 'Rider'}',
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      at: e['at'] is num ? (e['at'] as num).toInt() : _clock(),
    );
    _notify();
  }

  bool get loading => _loading;
  bool get loadedOnce => _loadedOnce;
  String? get error => _error;
  TripSummary? summary(String tripId) => _trips[tripId];
  TripDetail? detail(String tripId) => _details[tripId];
  String? get headingTripId => _headingTrip;
  bool isHeading(String tripId) => _headingTrip == tripId;

  /// The host's Start prompt for [t] is due and not snoozed.
  bool startPromptDue(TripSummary t) =>
      TripPlanRules.startPromptDue(t, DateTime.fromMillisecondsSinceEpoch(_clock())) && (_startSnoozedUntil[t.tripId] ?? 0) <= _clock();

  void snoozeStart(String tripId) {
    _startSnoozedUntil[tripId] = _clock() + const Duration(minutes: 10).inMilliseconds;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onApi() {
    final has = _api.hasToken;
    if (has && !_hadToken) refresh().ignore();
    if (!has && _hadToken) {
      _trips.clear();
      _details.clear();
      _stopHeadingLocal();
      _saveCache();
      _notify();
    }
    _hadToken = has;
  }

  // ------------------------------------------------------------------ cache
  Future<void> _loadCache() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      for (final m in list.whereType<Map>()) {
        final t = TripSummary.fromJson(m);
        if (t.tripId.isNotEmpty) _trips[t.tripId] = t;
      }
      _notify();
    } catch (_) {}
  }

  void _saveCache() {
    final list = [for (final t in _trips.values) t.toJson()];
    SharedPreferences.getInstance().then((p) => p.setString(_cacheKey, jsonEncode(list))).catchError((_) => true);
  }

  // ------------------------------------------------------------------ reads
  /// Reloads the three lists (at most once every 15 s unless [force]).
  Future<void> refresh({bool force = false}) async {
    if (!_api.hasToken || _loading) return;
    if (!force && _clock() - _lastRefresh < 15000 && _loadedOnce) return;
    _loading = true;
    _notify();
    try {
      final next = <String, TripSummary>{};
      for (final scope in const ['upcoming', 'drafts', 'past']) {
        final res = await _api.get('/trips?scope=$scope');
        final list = res is Map ? res['trips'] : null;
        if (list is List) {
          for (final m in list.whereType<Map>()) {
            final t = TripSummary.fromJson(m);
            if (t.tripId.isNotEmpty) next[t.tripId] = t;
          }
        }
      }
      _trips
        ..clear()
        ..addAll(next);
      _error = null;
      _loadedOnce = true;
      _lastRefresh = _clock();
      _saveCache();
      calendar?.sync(_trips.values).ignore();
    } on ApiException catch (e) {
      // 404 = an older gateway without planned trips: nothing to show, not an error.
      // v3.62 negative scenarios E-17: "Showing saved trips" only when trips are saved on the phone (first run offline).
      _error = e.statusCode == 404
          ? null
          : (e.isOffline ? (_trips.isEmpty ? 'No connection. Check your internet and try again.' : 'No connection. Showing saved trips.') : e.message);
      if (e.statusCode == 404) _loadedOnce = true;
    } catch (_) {
      _error = 'Could not load your trips.';
    } finally {
      _loading = false;
      _notify();
    }
  }

  Future<TripDetail?> loadDetail(String tripId) async {
    try {
      final res = await _api.get('/trips/${Uri.encodeComponent(tripId)}');
      final m = res is Map ? res['trip'] : null;
      if (m is! Map) return _details[tripId];
      final d = TripDetail.fromJson(m);
      _details[tripId] = d;
      _trips[tripId] = d.summary;
      _saveCache();
      _notify();
      return d;
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _details.remove(tripId);
        _trips.remove(tripId);
        _saveCache();
        _notify();
      }
      return _details[tripId];
    } catch (_) {
      return _details[tripId];
    }
  }

  /// The invitation behind a join code / link (null when the code is not a planned trip).
  Future<TripDetail?> previewByCode(String code) async {
    final c = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9\-]{3,24}$').hasMatch(c)) return null;
    try {
      final res = await _api.get('/trips/by-code/${Uri.encodeComponent(c)}');
      final m = res is Map ? res['trip'] : null;
      return m is Map ? TripDetail.fromJson(m) : null;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------ writes
  Future<TripResult> _call(Future<dynamic> Function() send, {bool reload = true, String? tripId}) async {
    try {
      final res = await send();
      // v3.57.8 offline sync: a change saved on the phone keeps the optimistic state (a reload would show the old
      // saved answer); the lists reload when it was sent ([OfflineSync.reconnected]).
      if (reload && !OfflinePolicy.isQueued(res)) {
        if (tripId != null) await loadDetail(tripId);
        refresh(force: true).ignore();
      }
      return TripResult.ok(res);
    } on ApiException catch (e) {
      return TripResult.fail(messageFor(e), e.code);
    } catch (_) {
      return const TripResult.fail('Something went wrong. Try again.');
    }
  }

  /// Plain words for the gateway's trip errors.
  static String messageFor(ApiException e) {
    if (e.isOffline) return 'No connection. Try again when you have signal.';
    if (e.isServerBusy) return ApiException.serverBusyMessage;
    return switch (e.code) {
      'FULL' || 'TRIP_FULL' => 'This trip is full.',
      'ACTIVE_TRIP_CONFLICT' => 'You are on another ride. End or leave it first.',
      'HOST_MUST_HANDOVER' => 'Make another rider co-host, or cancel the trip.',
      'TRIP_CANCELLED' => 'This trip was cancelled.',
      'TRIP_LIMIT' || 'PLAN_LIMIT' => 'You have too many open trips. Finish or cancel one first.',
      'NOT_A_MEMBER' || 'NOT_MEMBER' => 'You are not part of this trip.',
      _ => e.message.isNotEmpty ? e.message : 'Something went wrong. Try again.',
    };
  }

  String _p(String tripId, [String tail = '']) => '/trips/${Uri.encodeComponent(tripId)}$tail';

  Future<TripResult> rsvp(String tripId, TripRsvp r, {String? code}) async {
    final prev = _trips[tripId];
    if (prev != null) {
      _trips[tripId] = prev.copyWith(myRsvp: r); // optimistic
      _notify();
    }
    final out = await _call(() => _api.post(_p(tripId, '/rsvp'), {'rsvp': rsvpWire(r), 'code': ?code}), tripId: tripId);
    if (!out.ok && prev != null) {
      _trips[tripId] = prev;
      _notify();
    }
    return out;
  }

  Future<TripResult> invite(String tripId, {List<String> usernames = const [], String? crewId}) =>
      _call(() => _api.post(_p(tripId, '/invite'), {if (usernames.isNotEmpty) 'usernames': usernames.take(50).toList(), 'crewId': ?crewId}), tripId: tripId);

  Future<TripResult> edit(String tripId, Map<String, Object?> changes) => _call(() => _api.patch(_p(tripId), changes), tripId: tripId);

  /// [at] null = no date (the trip becomes a draft).
  Future<TripResult> changeTime(String tripId, DateTime? at) => edit(tripId, {'scheduledAt': at?.millisecondsSinceEpoch});

  Future<TripResult> cancel(String tripId, {String note = ''}) {
    final n = note.trim();
    return _call(() => _api.post(_p(tripId, '/cancel'), {if (n.isNotEmpty) 'note': n.length > TripPlanRules.maxNote ? n.substring(0, TripPlanRules.maxNote) : n}), tripId: tripId);
  }

  Future<TripResult> leave(String tripId) async {
    final out = await _call(() => _api.post(_p(tripId, '/leave')), reload: false);
    if (out.ok) {
      _trips.remove(tripId);
      _details.remove(tripId);
      if (_headingTrip == tripId) _stopHeadingLocal();
      _saveCache();
      _notify();
      refresh(force: true).ignore();
    }
    return out;
  }

  Future<TripResult> makeCohost(String tripId, String userId) => _call(() => _api.post(_p(tripId, '/cohost'), {'userId': userId}), tripId: tripId);

  Future<TripResult> message(String tripId, String text) {
    final t = text.trim();
    if (t.isEmpty) return Future.value(const TripResult.fail('Write a message first.'));
    return _call(() => _api.post(_p(tripId, '/message'), {'text': t.length > TripPlanRules.maxMessage ? t.substring(0, TripPlanRules.maxMessage) : t}), reload: false);
  }

  Future<TripResult> late(String tripId, int etaMin) => _call(() => _api.post(_p(tripId, '/late'), {'etaMin': etaMin.clamp(5, 180)}), reload: false);

  Future<TripResult> setPrefs(String tripId, TripPrefs prefs) => _call(() => _api.put(_p(tripId, '/prefs'), prefs.toJson()), tripId: tripId);

  // ------------------------------------------------------------------ v3.57.7 pre-ride checklist
  /// The host saves the trip's checklist (items, required flags).
  Future<TripResult> setChecklist(String tripId, List<ChecklistItem> items) {
    final d = _details[tripId];
    if (d != null) {
      _details[tripId] = d.withChecklist(checklist: items); // optimistic
      _notify();
    }
    return _call(() => _api.put(_p(tripId, '/checklist'), {'items': [for (final i in items.take(TripChecklist.maxItems)) i.toJson()]}), tripId: tripId);
  }

  /// I tick / untick items (optimistic; rolled back when the gateway refuses).
  Future<TripResult> setChecks(String tripId, Map<String, bool> checks) async {
    final d = _details[tripId];
    final before = d?.myChecks;
    if (d != null) {
      _details[tripId] = d.withChecklist(myChecks: {...d.myChecks, ...checks}..removeWhere((_, v) => v != true));
      _notify();
    }
    final r = await _call(() => _api.put(_p(tripId, '/checks'), {'checks': checks}), reload: false);
    final now = _details[tripId];
    if (!r.ok && now != null && before != null) {
      _details[tripId] = now.withChecklist(myChecks: before);
      _notify();
    } else if (r.ok && now != null && r.data is Map && (r.data as Map)['myChecks'] is Map) {
      _details[tripId] = now.withChecklist(myChecks: TripChecklist.checksFrom((r.data as Map)['myChecks']));
      _notify();
    }
    return r;
  }

  /// The host reminds one rider of their open checklist items (once per 30 min per rider).
  Future<TripResult> nudge(String tripId, String userId) => _call(() => _api.post(_p(tripId, '/nudge'), {'userId': userId}), reload: false);

  /// Host / co-host: starts the trip. The answer's convoy becomes the live ride (the cockpit opens).
  Future<TripResult> start(String tripId) async {
    final out = await _call(() => _api.post(_p(tripId, '/start')), reload: false);
    if (!out.ok) return out;
    _adopt(out.data);
    _stopHeadingLocal();
    refresh(force: true).ignore();
    return out;
  }

  /// A going / maybe rider joins a LIVE trip (only then the cockpit opens for them).
  Future<TripResult> joinLive(String tripId) async {
    final out = await _call(() => _api.post(_p(tripId, '/join-live')), reload: false);
    if (!out.ok) return out;
    if (!_adopt(out.data)) return const TripResult.fail('The ride has not started yet.');
    _stopHeadingLocal();
    refresh(force: true).ignore();
    return out;
  }

  bool _adopt(Object? res) {
    final m = res is Map ? (res['convoy'] is Map ? res['convoy'] : res) : null;
    if (m is! Map || m['groupId'] == null) return false;
    final convoy = ConvoyModel.fromJson(Map<String, dynamic>.from(m));
    if (ConvoyService.isPlannedTrip(convoy.tripStatus)) return false;
    _convoys.adoptLiveConvoy(convoy);
    return true;
  }

  // ------------------------------------------------------------------ heading to the meeting point
  /// Turns "Heading to the meeting point" on or off. On: my position goes to the trip's going riders every 5 s
  /// (only when I moved 25 m, at least every 30 s) until Start, off, or 3 hours.
  Future<TripResult> setHeading(String tripId, bool on) async {
    if (!on) {
      final was = _headingTrip;
      _stopHeadingLocal();
      if (was != null) _api.post(_p(was, '/heading'), {'on': false}).ignore();
      _notify();
      return const TripResult.ok();
    }
    final t = _trips[tripId];
    final now = DateTime.fromMillisecondsSinceEpoch(_clock());
    final open = _details[tripId]?.headingOpen(now) ?? (t != null && TripPlanRules.headingAllowed(t.scheduledAt, now));
    if (t == null || !open) {
      return const TripResult.fail('You can share this from 1 hour before the ride.');
    }
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return const TripResult.fail('Allow location to tell the group you are on the way.');
    }
    final out = await _call(() => _api.post(_p(tripId, '/heading'), {'on': true}), reload: false);
    if (!out.ok) return out;
    _stopHeadingLocal();
    _headingTrip = tripId;
    _headingUntil = _clock() + TripPlanRules.headingAutoOff.inMilliseconds;
    _headingSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10),
    ).listen(_onHeadingFix, onError: (_) {});
    _notify();
    return out;
  }

  void _onHeadingFix(Position p) {
    final id = _headingTrip;
    if (id == null) return;
    final now = _clock();
    if (now > _headingUntil || _convoys.activeGroupId != null) {
      setHeading(id, false).ignore();
      return;
    }
    if (now - _headingSentAt < 5000) return;
    final lat = _headingLat, lng = _headingLng;
    final moved = lat == null || lng == null ? 9999.0 : Geolocator.distanceBetween(lat, lng, p.latitude, p.longitude);
    if (moved < 25 && now - _headingSentAt < 30000) return;
    // Over the live socket only (gateway TRIP_POS, at most one every 4 s); dropped when the socket is down.
    final sent = _rt?.send({
          'type': 'TRIP_POS',
          'tripId': id,
          'lat': double.parse(p.latitude.toStringAsFixed(5)),
          'lng': double.parse(p.longitude.toStringAsFixed(5)),
        }) ??
        false;
    if (!sent) return;
    _headingSentAt = now;
    _headingLat = p.latitude;
    _headingLng = p.longitude;
  }

  void _stopHeadingLocal() {
    _headingSub?.cancel();
    _headingSub = null;
    _headingTrip = null;
    _headingUntil = 0;
    _headingSentAt = 0;
    _headingLat = null;
    _headingLng = null;
  }

  // ------------------------------------------------------------------ pushes
  /// A trip push arrived while the app was open: the lists may have changed.
  void onPush(String type, Map<String, String> payload) {
    if (!TripPush.isTripType(type)) return;
    final id = payload['tripId'] ?? payload['groupId'];
    if (id != null) loadDetail(id).ignore();
    refresh(force: true).ignore();
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    _offlineSub?.cancel();
    _disposed = true;
    _rtSub?.cancel();
    _api.removeListener(_onApi);
    _stopHeadingLocal();
    if (_convoys.onPlanSaved != null) _convoys.onPlanSaved = null;
    super.dispose();
  }
}

/// One rider on the way to the meeting point (memory only).
class TripHeadingPos {
  final String userId;
  final String firstName;
  final double lat;
  final double lng;
  final int at;
  const TripHeadingPos({required this.userId, required this.firstName, required this.lat, required this.lng, required this.at});
}
