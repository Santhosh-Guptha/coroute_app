import 'package:flutter/foundation.dart';

import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/club_eligibility.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

/// v3.62 club join conditions (contract endpoints `PUT /crews/:id/join-rules`, `GET /crews/:id/eligibility`,
/// `POST /crews/:id/eligibility/remind`), behind the admin switch `clubJoinRules`.
///
/// Conditions use verified riding only (level, km, finished rides, Common or Rare patches, "min level to lead"); the
/// body is built by [JoinRules.toJson], which cannot carry anything else. Eligibility answers are not kept offline
/// (they change as the rider rides); a club that has no conditions, or the switch off, means "open".
class ClubJoinRulesService extends ChangeNotifier {
  ClubJoinRulesService(this._api, {bool Function(String id)? featureOn}) : _featureOn = featureOn ?? FeatureFlagsService.on {
    // Sign-out: the last rider's answers are dropped.
    _api.addListener(_onApiChanged);
  }

  void _onApiChanged() {
    if (!_api.hasToken && (_eligibility.isNotEmpty || _reminders.isNotEmpty)) clear();
  }

  final ApiClient _api;
  final bool Function(String id) _featureOn;
  bool _disposed = false;
  final Map<String, EligibilityResult> _eligibility = {};
  final Set<String> _reminders = {};
  final Map<String, ({int qualify, int members})> _wouldQualify = {};

  bool get enabled => _featureOn(FeatureFlagsService.clubJoinRulesFlag);

  /// The last eligibility answer for a club (null until asked).
  EligibilityResult? eligibilityOf(String crewId) => enabled ? _eligibility[crewId] : null;

  /// v3.62 wave 2: "231 of 248 members would qualify today", from the last save's answer (counts only, no names).
  ({int qualify, int members})? wouldQualify(String crewId) => _wouldQualify[crewId];

  /// True once "Remind me when I qualify" was set for the club on this phone.
  bool remindSet(String crewId) => _reminders.contains(crewId);

  static String _enc(String s) => Uri.encodeComponent(s);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// PUT /crews/:id/join-rules (club admins). Returns null when saved, else a plain reason. [catalogue] lets the phone
  /// refuse Epic and Legendary patches before sending.
  Future<String?> saveRules(String crewId, JoinRules rules, {Iterable<RiderBadge>? catalogue}) async {
    if (!enabled) return FeatureFlagsService.offNote;
    if (catalogue != null) {
      final p = JoinRules.problem(rules, catalogue);
      if (p != null) return p;
    }
    try {
      final res = await _api.put('/crews/${_enc(crewId)}/join-rules', rules.toJson());
      final w = res is Map ? res['wouldQualify'] : null;
      if (w is Map && w['qualify'] is num && w['members'] is num) {
        _wouldQualify[crewId] = (qualify: (w['qualify'] as num).toInt(), members: (w['members'] as num).toInt());
      } else {
        _wouldQualify.remove(crewId);
      }
      _eligibility.remove(crewId);
      _notify();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Not saved. Try again.';
    }
  }

  /// v3.62 GET /crews/:id/join-rules (members; gateway build notes, round 2): the club's saved conditions, to pre-fill
  /// the editor. `rules: null` means none are set ([JoinRules.none]). Null when the switch is off, I am not a member
  /// (404), or offline: the editor then keeps what it already had.
  Future<({JoinRules rules, bool canEdit})?> loadRules(String crewId) async {
    if (!enabled) return null;
    try {
      final res = await _api.get('/crews/${_enc(crewId)}/join-rules');
      if (res is! Map) return null;
      return (rules: JoinRules.fromJson(res['rules']), canEdit: res['canEdit'] == true);
    } catch (_) {
      return null;
    }
  }

  /// GET /crews/:id/eligibility. With the switch off every club is open ([EligibilityResult.open]); offline keeps the
  /// last answer (or null).
  Future<EligibilityResult?> eligibility(String crewId) async {
    if (!enabled) return EligibilityResult.open;
    try {
      final r = EligibilityResult.fromJson(await _api.get('/crews/${_enc(crewId)}/eligibility'));
      _eligibility[crewId] = r;
      _notify();
      return r;
    } catch (_) {
      return _eligibility[crewId];
    }
  }

  /// POST /crews/:id/eligibility/remind ("Remind me when I qualify"; push type `club_eligible`).
  Future<bool> remindWhenEligible(String crewId) async {
    if (!enabled) return false;
    try {
      await _api.post('/crews/${_enc(crewId)}/eligibility/remind', const {});
      _reminders.add(crewId);
      _notify();
      return true;
    } catch (_) {
      return false;
    }
  }

  void clear() {
    _eligibility.clear();
    _reminders.clear();
    _wouldQualify.clear();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _api.removeListener(_onApiChanged);
    super.dispose();
  }
}
