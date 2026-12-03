import 'package:flutter/foundation.dart';

import '../../domain/net/offline_policy.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../../domain/road_cred/rp_ledger.dart';
import '../../domain/road_cred/rp_values.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

/// v3.62 Road cred (docs/design/v3.62_redesign/CONTRACT_v3.62.md): my Road points, level, patches, awards, unlocks,
/// challenges and "who sees my riding"; other riders' cards; club boards and club levels.
///
/// * Every call is behind the admin switch `roadCred` (and `ridingPrivacy` for the privacy setting). With a switch off
///   nothing is sent: reads give null / empty, writes give false.
/// * Reads of my own data go through ApiClient, so the offline read cache shows the last answer without internet
///   (OfflinePolicy allows `/me/road-cred*`, `/me/challenges`; never other riders' cards or club boards).
/// * The safe writes (privacy, pins, looks) may wait offline (OfflinePolicy write allowlist): the phone applies them
///   at once and the queue sends them later.
/// * Errors are quiet for reads (null / last value); writes return false and keep the last good state.
class RoadCredService extends ChangeNotifier {
  RoadCredService(this._api, {bool Function(String id)? featureOn}) : _featureOn = featureOn ?? FeatureFlagsService.on {
    // Sign-out (the token goes): nothing of the last rider stays in memory.
    _api.addListener(_onApiChanged);
  }

  void _onApiChanged() {
    if (!_api.hasToken && (_summary != null || _challenges.isNotEmpty)) clear();
  }

  final ApiClient _api;
  final bool Function(String id) _featureOn;
  bool _disposed = false;

  RoadCredSummary? _summary;
  List<RoadChallenge> _challenges = const [];
  bool _loading = false;
  RpValueTable? _values;
  int _valuesAt = 0;
  Future<RpValueTable?>? _valuesLoad;

  /// How long the point values are kept before they are asked for again (they change only with a gateway release).
  static const Duration valuesTtl = Duration(hours: 12);

  /// My Road cred (null until loaded, or with the switch off).
  RoadCredSummary? get summary => enabled ? _summary : null;
  List<RoadChallenge> get challenges => enabled ? _challenges : const [];
  bool get loading => _loading;

  /// v3.62 the gateway's point values (GET /road-cred/values), null until loaded or with the switch off: screens then
  /// show the offline fallback in `rp_values.dart`.
  RpValueTable? get values => enabled ? _values : null;

  /// Points for [r]: the gateway's value when loaded, else the fallback.
  int pointsFor(RpReason r) => values?.pointsOf(r) ?? RpValues.of(r);

  bool get enabled => _featureOn(FeatureFlagsService.roadCredFlag);
  bool get privacyEnabled => enabled && _featureOn(FeatureFlagsService.ridingPrivacyFlag);

  static String _enc(String s) => Uri.encodeComponent(s);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// GET /me/road-cred.
  Future<RoadCredSummary?> refresh() async {
    if (!enabled || !_api.hasToken) return null;
    // No notify before the first await: screens call this from initState.
    _loading = true;
    try {
      final s = RoadCredSummary.fromJson(await _api.get('/me/road-cred'));
      if (s != null) _summary = s;
      return _summary;
    } catch (e) {
      debugPrint('Road cred not loaded: $e');
      return _summary;
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// v3.62 GET /road-cred/values, kept for [valuesTtl] (one call at a time). Errors keep the last table (or the
  /// fallback); nothing is sent with the switch off or signed out.
  Future<RpValueTable?> loadValues({bool force = false}) {
    if (!enabled || !_api.hasToken) return Future.value(null);
    final fresh = _values != null && DateTime.now().millisecondsSinceEpoch - _valuesAt < valuesTtl.inMilliseconds;
    if (fresh && !force) return Future.value(_values);
    return _valuesLoad ??= () async {
      try {
        final t = RpValueTable.fromJson(await _api.get('/road-cred/values'));
        if (t != null) {
          _values = t;
          _valuesAt = DateTime.now().millisecondsSinceEpoch;
          _notify();
        }
      } catch (e) {
        debugPrint('Road points values not loaded: $e');
      } finally {
        _valuesLoad = null;
      }
      return _values;
    }();
  }

  /// GET /me/road-cred/history?before= : one logbook page (empty with the switch off or on errors).
  Future<RpHistoryPage> history({String? before}) async {
    if (!enabled) return RpHistoryPage.empty;
    final q = before == null || before.isEmpty ? '' : '?before=${Uri.encodeQueryComponent(before)}';
    try {
      return RpHistoryPage.fromJson(await _api.get('/me/road-cred/history$q'));
    } catch (_) {
      return RpHistoryPage.empty;
    }
  }

  /// PUT /me/road-cred/privacy. Applied on the phone at once; false when refused (the old setting comes back).
  Future<bool> setPrivacy(RidingPrivacy p) async {
    if (!privacyEnabled) return false;
    final before = _summary;
    if (before != null) {
      _summary = before.copyWith(privacy: p);
      _notify();
    }
    return _write(() => _api.put('/me/road-cred/privacy', p.toJson()), before);
  }

  /// PUT /me/road-cred/pins `{badgeIds: [≤3]}` (earned patches only; extra ones are dropped before sending).
  Future<bool> setPins(List<String> badgeIds) async {
    if (!enabled) return false;
    final before = _summary;
    final badges = before?.badges ?? const <RiderBadge>[];
    final pins = before == null ? badgeIds.take(BadgePins.maxPins).toList() : BadgePins.sanitize(badgeIds, badges);
    if (before != null) {
      _summary = before.copyWith(badges: [for (final b in badges) b.copyWith(pinned: pins.contains(b.id))]);
      _notify();
    }
    return _write(() => _api.put('/me/road-cred/pins', {'badgeIds': pins}), before);
  }

  /// Pins or unpins one patch (see [BadgePins.toggle]); the result says when 3 are pinned already.
  Future<PinResult> togglePin(String badgeId) async {
    final s = _summary;
    final r = BadgePins.toggle(s?.pinnedIds ?? const [], badgeId, s?.badges ?? const []);
    if (!r.full && !r.refused) await setPins(r.pins);
    return r;
  }

  /// POST /me/road-cred/reveal/:badgeId (the reveal was seen).
  Future<bool> markRevealed(String badgeId) async {
    if (!enabled) return false;
    final before = _summary;
    if (before != null) {
      _summary = before.copyWith(badges: [for (final b in before.badges) b.id == badgeId ? b.copyWith(revealSeen: true) : b]);
      _notify();
    }
    return _write(() => _api.post('/me/road-cred/reveal/${_enc(badgeId)}', const {}), before);
  }

  /// PUT /me/road-cred/equip, one look (null = back to the plain default). Only unlocked looks.
  Future<bool> equip(UnlockKind kind, String? unlockId) async {
    if (!enabled) return false;
    final before = _summary;
    if (before != null && !Equipped.canEquip(kind, unlockId, before.unlocks)) return false;
    if (before != null) {
      _summary = before.copyWith(equipped: before.equipped.withItem(kind, unlockId));
      _notify();
    }
    return _write(() => _api.put('/me/road-cred/equip', Equipped.body(kind, unlockId)), before);
  }

  /// GET /me/challenges.
  Future<List<RoadChallenge>> loadChallenges() async {
    if (!enabled || !_api.hasToken) return const [];
    try {
      _challenges = RoadChallenge.listFrom(await _api.get('/me/challenges'));
      _notify();
    } catch (_) {}
    return _challenges;
  }

  /// POST /me/challenges/:id/join. v3.62 reconcile: a club challenge sends its `{crewId}` (the gateway answers 404
  /// without it), and the answer is the whole challenge list, which replaces ours. Shown as joined at once; put back
  /// when refused.
  Future<bool> joinChallenge(String id, {String crewId = ''}) async {
    if (!enabled) return false;
    final before = _challenges;
    bool same(RoadChallenge c) => c.id == id && c.crewId == crewId;
    _challenges = [for (final c in _challenges) same(c) ? c.joinedCopy() : c];
    _notify();
    try {
      final res = await _api.post('/me/challenges/${_enc(id)}/join', crewId.isEmpty ? const {} : {'crewId': crewId});
      if (res is Map && res['ok'] == false) throw StateError('refused');
      final fresh = res is Map && res['challenges'] is List ? RoadChallenge.listFrom(res) : const <RoadChallenge>[];
      if (fresh.isNotEmpty) _challenges = fresh;
      _notify();
      return true;
    } catch (e) {
      debugPrint('Challenge not joined: $e');
      _challenges = before;
      _notify();
      return false;
    }
  }

  /// GET /riders/:username/card (privacy applied by the gateway; hidden items stay hidden). Null when off or offline.
  Future<RiderCard?> riderCard(String username) async {
    if (!enabled || username.isEmpty) return null;
    try {
      return RiderCard.fromJson(await _api.get('/riders/${_enc(username)}/card'));
    } catch (_) {
      return null;
    }
  }

  /// GET /crews/:id/leaderboard?period= : every member, hidden values hidden, hidden points unranked.
  Future<List<LeaderboardRow>> clubLeaderboard(String crewId, {LeaderboardPeriod period = LeaderboardPeriod.week}) async {
    if (!enabled || crewId.isEmpty) return const [];
    try {
      return LeaderboardRow.listFrom(await _api.get('/crews/${_enc(crewId)}/leaderboard?period=${period.wire}'));
    } catch (_) {
      return const [];
    }
  }

  /// GET /crews/:id/road-cred: club level, counters, challenges, awards.
  Future<ClubRoadCred?> clubRoadCred(String crewId) async {
    if (!enabled || crewId.isEmpty) return null;
    try {
      return ClubRoadCred.fromJson(await _api.get('/crews/${_enc(crewId)}/road-cred'));
    } catch (_) {
      return null;
    }
  }

  /// A write: true when the gateway took it or it waits in the offline queue; false (old state back) when refused.
  Future<bool> _write(Future<dynamic> Function() call, RoadCredSummary? before) async {
    try {
      final res = await call();
      if (OfflinePolicy.isQueued(res)) return true;
      if (res is! Map || res['ok'] != false) return true;
      _summary = before;
      _notify();
      return false;
    } catch (e) {
      debugPrint('Road cred change not saved: $e');
      _summary = before;
      _notify();
      return false;
    }
  }

  /// Sign-out: nothing of the last rider stays in memory.
  void clear() {
    _summary = null;
    _challenges = const [];
    _values = null;
    _valuesAt = 0;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _api.removeListener(_onApiChanged);
    super.dispose();
  }
}
