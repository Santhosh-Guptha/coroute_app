import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';
import 'realtime_service.dart';
import '../../domain/net/resume_throttle.dart';

/// 3.55 admin feature switches ("kill switches").
///
/// The master admin can turn a feature off for every rider from the admin console (a feature that
/// misbehaves in the field is stopped without an app release). This service keeps the switches on
/// the phone and the UI hides the entry points of what is off. The gateway enforces the same
/// switches on its side (403 FEATURE_OFF), so hiding here is about a clean UI, not security.
///
/// Rules that keep riders safe:
///  * Anything unknown is ON: an outage, an old cache, a newer feature id or a missing answer never
///    switches a feature off. Only an explicit `false` from the gateway does.
///  * Core safety ([lockedIds]: SOS, crash detection, emergency texts, medical ID) is never gated,
///    whatever the gateway says.
///
/// Sources, newest wins (by the server's `updatedAt`): the copy saved on the phone (at start), GET
/// /features (at start, on resume, after sign-in and every 10 minutes) and the socket push
/// `FEATURE_FLAGS` (within seconds of an admin change, and on reconnect while something is off).
///
/// Separate from [FeatureGates] (core/config/feature_gates.dart, the static plan map): a switch
/// here only ever takes a feature away for everyone, temporarily.
class FeatureFlagsService extends ChangeNotifier {
  FeatureFlagsService(this._api, {RealtimeService? realtime, bool autoStart = true}) : _rt = realtime {
    instance = this;
    if (autoStart) start();
  }

  final ApiClient _api;
  final RealtimeService? _rt;
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  final ResumeThrottle _resumeGate = ResumeThrottle(); // v3.62 QA
  bool _hadToken = false;
  bool _started = false;
  bool _disposed = false;

  Map<String, bool> _flags = const {};
  int _updatedAt = 0;

  static const String prefsKey = 'coroute_feature_flags_v1';
  static const Duration refreshEvery = Duration(minutes: 10);

  /// Never gated (the gateway refuses to store them off too).
  static const Set<String> lockedIds = {'sos', 'crashDetection', 'emergencySms', 'medicalId'};

  /// Features whose catalog default is OFF until turned on by the owner/admin.
  static const Set<String> defaultOffIds = {
    // v3.60.0 review: rider switches for the advisory road warnings (AdvisoryAlerts). Stays off: it lets riders mute warnings.
    'advisoryAlertToggles',
    // v3.62 (owner, 3 Dec 2026): the v3.62 switches (roadCred, ridingPrivacy, clubJoinRules, reviewsV2, redesignV362) and
    // the v3.60 screen switches (declutterMerge, findAnything, homeNextSteps, settingsSearch) are ON by default now.
  };

  /// v3.62: Road points, levels, patches, awards, challenges, unlocks, club levels.
  static const String roadCredFlag = 'roadCred';

  /// v3.62: per-item "who sees my riding".
  static const String ridingPrivacyFlag = 'ridingPrivacy';

  /// v3.62: club join conditions and the eligibility check.
  static const String clubJoinRulesFlag = 'clubJoinRules';

  /// v3.62: rider chips, helpful votes, delete with undo, my reviews, stay fields, route filters, report reason.
  static const String reviewsV2Flag = 'reviewsV2';

  /// v3.62: the new screens and the riding voice (old screens stay when off).
  static const String redesignV362Flag = 'redesignV362';

  /// v3.62 Home v3 (owner, 5 Dec 2026: "B2 · Bold hero", stories row, Bold / Calm layout). Needs `redesignV362` too;
  /// off: the v3.62 Home stays.
  static const String homeStoriesV3Flag = 'homeStoriesV3';

  /// v3.62 club-hosted rides (owner, 5 Dec 2026): seats, ask-then-approve, waitlist, road-cost estimate, conditions,
  /// safety plan, public rides in Explore after a check. Needs `communityRides` too.
  static const String clubRidesV2Flag = 'clubRidesV2';

  /// v3.62 community feed (owner, 6 Dec 2026): follow public communities, admins' posts, Upcoming trips (list + calendar),
  /// Interested, early join and community notice limits. Safety alerts are never affected.
  static const String communityFeedFlag = 'communityFeed';

  /// v3.62 rider feed (owner, 6 Dec 2026: "Instagram feed but for riding and riders"): ride posts with the route (ends
  /// hidden), photos, route questions, likes, comments, saved routes and rider follows.
  static const String riderFeedFlag = 'riderFeed';

  /// v3.62 operator trips (owner, 6 Dec 2026): business page, trips with dates, seat requests, Operator mode and the
  /// trip lead view. Needs `operators` too. Nothing is collected in CoRoute.
  static const String operatorsV2Flag = 'operatorsV2';

  /// v3.62 trip planner (owner, 6 Dec 2026): multi-day trips with stops, stays, Plan B and a carry list. Same id as
  /// TripPlannerService.flag.
  static const String tripPlannerFlag = 'tripPlanner';

  /// v3.62 community-hosted rides (owner, 6 Dec 2026): any crew hosts club-layer rides. Needs `communityRides` and
  /// `clubRidesV2` too. Same id as PillionSeatsService.communityFlag.
  static const String communityRidesV2Flag = 'communityRidesV2';

  /// v3.62 pillion seats before the ride (owner, 6 Dec 2026). Same id as PillionSeatsService.pillionFlag. The crash
  /// check part (`pillionPeerCheck`) is gateway-only.
  static const String pillionSeatsV2Flag = 'pillionSeatsV2';

  /// The live instance, for code without a BuildContext (services). Null in tests without it.
  static FeatureFlagsService? instance;

  /// Static check for services: true when no instance exists (tests, early start-up) unless default-off.
  static bool on(String id) => instance?.isOn(id) ?? !defaultOffIds.contains(id);

  /// Short note for a hidden / disabled entry point.
  static const String offNote = 'Turned off for now.';

  // ---- pure helpers (unit tested) ----

  /// `{id: bool}` from a JSON map; anything that is not a bool is dropped (unknown = on).
  static Map<String, bool> parseFlags(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, bool>{};
    raw.forEach((k, v) {
      if (k is String && k.isNotEmpty && k.length <= 40 && v is bool) out[k] = v;
    });
    return Map.unmodifiable(out);
  }

  /// The server's `updatedAt` as an int (0 when missing).
  static int parseUpdatedAt(Object? raw) => raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}') ?? 0;

  /// True unless [flags] says `false` for [id], or [id] is default-off and absent; locked safety ids are always true.
  static bool isOnIn(Map<String, bool> flags, String id) {
    if (lockedIds.contains(id)) return true;
    final explicit = flags[id];
    if (explicit != null) return explicit;
    return !defaultOffIds.contains(id);
  }

  /// Whether an incoming copy ([updatedAt]) should replace the one we have ([currentAt]). Equal
  /// times also apply (same state again is harmless) unless the incoming copy has no time at all
  /// while ours has one (an older gateway or a broken answer never overrides a dated copy).
  static bool isNewer(int updatedAt, int currentAt) => !(updatedAt == 0 && currentAt > 0) && updatedAt >= currentAt;

  // ---- state ----

  bool isOn(String id) => isOnIn(_flags, id);
  Map<String, bool> get flags => _flags;
  int get updatedAt => _updatedAt;

  /// Applies a server payload `{flags, updatedAt}` (GET /features or the socket push).
  /// Returns true when the state changed.
  bool applyPayload(Object? payload, {bool persist = true}) {
    if (payload is! Map) return false;
    final at = parseUpdatedAt(payload['updatedAt']);
    if (!isNewer(at, _updatedAt)) return false;
    final next = parseFlags(payload['flags']);
    final changed = !mapEquals(next, _flags);
    _flags = next;
    _updatedAt = at;
    if (persist) _save();
    if (changed && !_disposed) notifyListeners();
    return changed;
  }

  void start() {
    if (_started) return;
    _started = true;
    _hadToken = _api.hasToken;
    _sub = _rt?.events.listen((msg) {
      if (msg['type'] == 'FEATURE_FLAGS') applyPayload(msg);
    });
    // After sign-in (a token appears) the switches are read at once.
    _api.addListener(_onApiChanged);
    _timer = Timer.periodic(refreshEvery, (_) => refresh());
    try {
      // v3.62 QA: at most one resume refresh per 30 s (a dialog loop made a 429 storm).
      _lifecycle = AppLifecycleListener(onResume: () {
        if (_resumeGate.allow()) refresh().ignore();
      });
    } catch (_) {
      // No binding (pure unit tests): resume refresh is not needed there.
    }
    _load().then((_) => refresh());
  }

  void _onApiChanged() {
    final has = _api.hasToken;
    if (has && !_hadToken) refresh();
    _hadToken = has;
  }

  /// GET /features. Errors keep the current state (an outage never switches anything off).
  Future<void> refresh() async {
    if (_disposed || !_api.hasToken) return;
    try {
      final res = await _api.get('/features');
      if (res is Map && res['ok'] != false) applyPayload(res);
    } catch (e) {
      debugPrint('Feature switches not refreshed: $e');
    }
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      applyPayload(jsonDecode(raw), persist: false);
    } catch (_) {
      // A broken saved copy is ignored: everything stays on.
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode({'flags': _flags, 'updatedAt': _updatedAt}));
    } catch (_) {
      // Best effort.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _timer?.cancel();
    _lifecycle?.dispose();
    _api.removeListener(_onApiChanged);
    if (identical(instance, this)) instance = null;
    super.dispose();
  }
}
