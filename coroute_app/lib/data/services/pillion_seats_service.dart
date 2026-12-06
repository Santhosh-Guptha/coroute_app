import 'package:flutter/foundation.dart';

import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

// v3.62 community-hosted rides and pillion seats (owner, 6 Dec 2026): REST calls of gateway/src/crew_ride_hosting.js
// and gateway/src/crew_ride_pillions.js. One instance per ApiClient ([PillionSeatsService.of]) so nothing changes in
// main.dart. Notes, pickup spots and names never go into logs.

/// Result of a write: null error = done.
class SeatResult {
  const SeatResult({this.error, this.code, this.status, this.pairId});
  final String? error;
  final String? code;
  final String? status;
  final String? pairId;
  bool get ok => error == null;
}

class PillionSeatsService extends ChangeNotifier {
  PillionSeatsService(this._api);
  final ApiClient _api;

  static final Expando<PillionSeatsService> _byApi = Expando('pillionSeats');
  static PillionSeatsService of(ApiClient api) => _byApi[api] ??= PillionSeatsService(api);

  static const String communityFlag = 'communityRidesV2';
  static const String pillionFlag = 'pillionSeatsV2';

  /// Community rides: communityRides + clubRidesV2 + communityRidesV2.
  static bool get communityOn =>
      FeatureFlagsService.on('communityRides') && FeatureFlagsService.on(FeatureFlagsService.clubRidesV2Flag) && FeatureFlagsService.on(communityFlag);

  /// Pillion seats: communityRides + clubRidesV2 + pillionSeatsV2.
  static bool get pillionOn =>
      FeatureFlagsService.on('communityRides') && FeatureFlagsService.on(FeatureFlagsService.clubRidesV2Flag) && FeatureFlagsService.on(pillionFlag);

  static String _c(String crewId) => '/crews/${Uri.encodeComponent(crewId)}';
  static String _p(String crewId, String rideId) => '${_c(crewId)}/rides/${Uri.encodeComponent(rideId)}';

  Future<SeatResult> _write(Future<dynamic> Function() call) async {
    try {
      final res = await call();
      notifyListeners();
      return SeatResult(status: res is Map ? res['status']?.toString() : null, pairId: res is Map ? res['pairId']?.toString() : null);
    } on ApiException catch (e) {
      final reason = e.reason ?? e.body?['reason']?.toString();
      final known = PillionRules.errorText(e.code);
      final msg = reason != null ? ClubRideText.reasonText(reason) : (known != PillionRules.errorText(null) ? known : e.message);
      return SeatResult(error: msg, code: e.code);
    } catch (_) {
      return const SeatResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  // ---------------------------------------------------------------- community rides
  Future<CommunityRideSettings?> settings(String crewId) async {
    if (!communityOn) return null;
    try {
      return CommunityRideSettings.fromJson(await _api.get('${_c(crewId)}/ride-settings'));
    } catch (_) {
      return null;
    }
  }

  Future<SeatResult> saveSettings(String crewId, {HostedBy? hostedBy, bool? pillionSeats}) =>
      _write(() => _api.put('${_c(crewId)}/ride-settings', {'hostedBy': ?hostedBy?.id, 'pillionSeats': ?pillionSeats}));

  /// Crew admin: publish a member's ride, or ask for a change (with a short note).
  Future<SeatResult> crewCheck(String crewId, String rideId, {required bool approve, String note = ''}) {
    final p = ClubRideText.problem(note);
    if (p.isNotEmpty) return Future.value(SeatResult(error: p));
    return _write(() => _api.post('${_p(crewId, rideId)}/crew-check', {'approve': approve, if (note.trim().isNotEmpty) 'note': note.trim()}));
  }

  // ---------------------------------------------------------------- pillion seats
  Future<SeatsView?> seats(String crewId, String rideId) async {
    if (!pillionOn) return null;
    return SeatsView.fromJson(await _api.get('${_p(crewId, rideId)}/seats'));
  }

  Future<HostPillions?> hostView(String crewId, String rideId) async {
    if (!pillionOn) return null;
    return HostPillions.fromJson(await _api.get('${_p(crewId, rideId)}/pillions'));
  }

  Future<SeatResult> setMode(String crewId, String rideId, ComingMode mode, {SeatOffer? offer, bool adult = false}) {
    final p = offer?.problem() ?? '';
    if (p.isNotEmpty) return Future.value(SeatResult(error: p));
    return _write(() => _api.put('${_p(crewId, rideId)}/seats/mine', {'mode': mode.id, if (offer != null) 'offer': offer.toJson(), if (adult) 'adult': true}));
  }

  Future<SeatResult> ask(String crewId, String rideId, String riderId, PillionAskChecks checks, {bool spareHelmet = false, String note = ''}) {
    if (!checks.canSend) return Future.value(SeatResult(error: PillionRules.errorText('ADULT_NEEDED'), code: 'ADULT_NEEDED'));
    final p = ClubRideText.problem(note);
    if (p.isNotEmpty) return Future.value(SeatResult(error: p));
    return _write(() => _api.post('${_p(crewId, rideId)}/seats/${Uri.encodeComponent(riderId)}/ask', {
          'ticks': checks.toJson(),
          'helmet': spareHelmet ? 'spare' : 'own',
          if (note.trim().isNotEmpty) 'note': note.trim(),
        }));
  }

  Future<SeatResult> decide(String crewId, String rideId, String pairId, {required bool yes, bool adult = false}) =>
      _write(() => _api.post('${_p(crewId, rideId)}/seats/decide', {'pairId': pairId, 'yes': yes, if (adult) 'adult': true}));

  Future<SeatResult> looking(String crewId, String rideId, {required bool on, String area = '', List<String> gear = const []}) {
    final p = ClubRideText.problem(area);
    if (p.isNotEmpty) return Future.value(SeatResult(error: p));
    return _write(() => _api.post('${_p(crewId, rideId)}/seats/looking', {'on': on, if (area.trim().isNotEmpty) 'area': area.trim(), 'gear': gear}));
  }

  Future<SeatResult> offerTo(String crewId, String rideId, String pillionId) => _write(() => _api.post('${_p(crewId, rideId)}/seats/offer/${Uri.encodeComponent(pillionId)}', const {}));
  Future<SeatResult> cancel(String crewId, String rideId, String pairId) => _write(() => _api.post('${_p(crewId, rideId)}/seats/cancel', {'pairId': pairId}));
  Future<SeatResult> late(String crewId, String rideId, String pairId, LateLine line) => _write(() => _api.post('${_p(crewId, rideId)}/seats/late', {'pairId': pairId, 'line': line.id}));
  Future<SeatResult> noShow(String crewId, String rideId, String pairId) => _write(() => _api.post('${_p(crewId, rideId)}/seats/no-show', {'pairId': pairId}));
  Future<SeatResult> removePair(String crewId, String rideId, String pairId) => _write(() => _api.post('${_p(crewId, rideId)}/seats/remove', {'pairId': pairId}));
  Future<SeatResult> checkIn(String crewId, String rideId, {String? userId, bool here = true}) =>
      _write(() => _api.post('${_p(crewId, rideId)}/checkin', {'userId': ?userId, 'here': here}));
  Future<SeatResult> kudos(String crewId, String rideId, String toUserId, List<String> tags) =>
      _write(() => _api.post('${_p(crewId, rideId)}/kudos', {'toUserId': toUserId, 'tags': tags.take(3).toList()}));
  Future<SeatResult> askBuddy(String crewId, String rideId, String buddyId) => _write(() => _api.post('${_p(crewId, rideId)}/buddy/ask', {'buddyId': buddyId}));
  Future<SeatResult> buddyDecide(String crewId, String rideId, String newId, {required bool yes}) => _write(() => _api.post('${_p(crewId, rideId)}/buddy/decide', {'newId': newId, 'yes': yes}));

  /// Ride buddy opt-in (Road captain and up).
  Future<(bool optIn, bool canOffer)> buddyPref() async {
    if (!pillionOn) return (false, false);
    try {
      final r = await _api.get('/me/ride-buddy');
      return (r is Map && r['optIn'] == true, r is Map && r['canOffer'] == true);
    } catch (_) {
      return (false, false);
    }
  }

  Future<SeatResult> setBuddyPref(bool optIn) => _write(() => _api.put('/me/ride-buddy', {'optIn': optIn}));
}
