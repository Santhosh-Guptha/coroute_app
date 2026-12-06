import 'package:flutter/foundation.dart';

import '../../domain/operators/operator_models.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

// v3.62 operator trips (owner, 6 Dec 2026): REST calls of gateway/src/operator_trip_routes.js. One instance per
// ApiClient ([OperatorsV2Service.of]) so nothing changes in main.dart. Nothing here is kept on the phone: the
// /operator/* answers are not in the OfflineSync read allow list, and the open-SOS view is never cached or logged.

/// Result of a write: null error = done.
class OperatorResult {
  const OperatorResult({this.error, this.code, this.status, this.body});
  final String? error;
  final String? code;
  final String? status;
  final Map<String, dynamic>? body;
  bool get ok => error == null;
}

class OperatorsV2Service extends ChangeNotifier {
  OperatorsV2Service(this._api);
  final ApiClient _api;

  static final Expando<OperatorsV2Service> _byApi = Expando('operatorsV2');

  /// The shared service of this ApiClient.
  static OperatorsV2Service of(ApiClient api) => _byApi[api] ??= OperatorsV2Service(api);

  /// Both switches on (operators + operatorsV2).
  static bool get enabled => FeatureFlagsService.on('operators') && FeatureFlagsService.on(FeatureFlagsService.operatorsV2Flag);

  static String _e(String s) => Uri.encodeComponent(s);
  static String _trip(String tripId) => '/operator-trips/${_e(tripId)}';
  static String _dep(String tripId, String rideId) => '${_trip(tripId)}/departures/${_e(rideId)}';
  static String _op(String operatorId) => '/operator/${_e(operatorId)}';
  static String _staffDep(String operatorId, String rideId) => '${_op(operatorId)}/departures/${_e(rideId)}';

  Future<OperatorResult> _write(Future<dynamic> Function() call) async {
    try {
      final res = await call();
      final m = res is Map ? res.map((k, v) => MapEntry('$k', v)) : <String, dynamic>{};
      return OperatorResult(status: m['status']?.toString(), body: m);
    } on ApiException catch (e) {
      return OperatorResult(error: e.message.isEmpty ? 'That did not work. Try again.' : e.message, code: e.code, body: e.body);
    } catch (_) {
      return const OperatorResult(error: 'Could not reach CoRoute. Try again.');
    }
  }

  // ------------------------------------------------------------------ riders
  /// GET /operator-trips/:ref[?dep=]. Throws ApiException (404: not found or not for me).
  Future<OperatorTripPageData?> tripPage(String tripId, {String? rideId}) async =>
      OperatorTripPageData.fromJson(await _api.get('${_trip(tripId)}${rideId == null ? '' : '?dep=${Uri.encodeQueryComponent(rideId)}'}'));

  Future<OperatorPageData?> businessPage(String operatorId) async => OperatorPageData.fromJson(await _api.get('/operator-pages/${_e(operatorId)}'));

  Future<OperatorResult> ask(String tripId, String rideId, {required bool gear, required bool papers, bool operatorBike = false, String bikeName = '', String pillionUserId = '', String pillionArea = '', String pillionSpot = '', String note = ''}) =>
      _write(() => _api.post('${_dep(tripId, rideId)}/ask', {
            'gear': gear,
            'papers': papers,
            'bike': operatorBike ? 'operator' : 'own',
            if (bikeName.trim().isNotEmpty) 'bikeName': bikeName.trim(),
            // v3.62 pillion consent: a friend picked from the list (never a typed username); they say yes first.
            if (pillionUserId.isNotEmpty) 'pillionUserId': pillionUserId,
            if (pillionUserId.isNotEmpty && pillionArea.trim().isNotEmpty) 'pillionArea': pillionArea.trim(),
            if (pillionUserId.isNotEmpty && pillionSpot.trim().isNotEmpty) 'pillionSpot': pillionSpot.trim(),
            if (note.trim().isNotEmpty) 'note': note.trim(),
          }));
  /// v3.62 pillion consent: the named friend says yes or no (no, any time before the ride, takes them off).
  Future<OperatorResult> answerPillion(String tripId, String rideId, bool yes) => _write(() => _api.post('${_dep(tripId, rideId)}/pillion', {'yes': yes}));
  Future<OperatorResult> leave(String tripId, String rideId) => _write(() => _api.post('${_dep(tripId, rideId)}/leave', const {}));
  Future<OperatorResult> waitlist(String tripId, String rideId) => _write(() => _api.post('${_dep(tripId, rideId)}/waitlist', const {}));
  Future<OperatorResult> take(String tripId, String rideId) => _write(() => _api.post('${_dep(tripId, rideId)}/take', const {}));
  Future<OperatorResult> askMove(String tripId, String rideId, String toRideId) => _write(() => _api.post('${_dep(tripId, rideId)}/move', {'toRideId': toRideId}));
  Future<OperatorResult> keepDate(String tripId, String rideId) => _write(() => _api.post('${_dep(tripId, rideId)}/move/keep', const {}));

  /// One-tap move within 24 h of a weather cancel (no new approval).
  Future<OperatorResult> moveNow(String tripId, String cancelledRideId, String toRideId) => _write(() => _api.post('${_dep(tripId, cancelledRideId)}/move-now', {'toRideId': toRideId}));
  Future<OperatorResult> interest(String tripId, bool on) => _write(() => _api.post('${_trip(tripId)}/interest', {'on': on}));
  Future<OperatorResult> feedback(String tripId, String rideId, {required bool kudos, required List<String> tags, String note = '', bool unsafe = false, String unsafeNote = ''}) =>
      _write(() => _api.post('${_dep(tripId, rideId)}/feedback', {
            'kudos': kudos,
            'tags': tags,
            if (note.trim().isNotEmpty) 'note': note.trim(),
            if (unsafe) 'unsafe': true,
            if (unsafe && unsafeNote.trim().isNotEmpty) 'unsafeNote': unsafeNote.trim(),
          }));
  Future<OperatorResult> reportTrip(String tripId, String reason, {String note = ''}) => _write(() => _api.post('${_trip(tripId)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()}));
  Future<OperatorResult> reportOperator(String operatorId, String reason, {String note = ''}) =>
      _write(() => _api.post('/operator-pages/${_e(operatorId)}/report', {'reason': reason, if (note.trim().isNotEmpty) 'note': note.trim()}));
  Future<OperatorResult> follow(String operatorId, bool on) =>
      _write(() => on ? _api.post('/operator-pages/${_e(operatorId)}/follow', const {}) : _api.delete('/operator-pages/${_e(operatorId)}/follow'));

  // ------------------------------------------------------------------ staff (Operator mode)
  List<OperatorStaffSeat> _seats = const [];
  List<OperatorStaffSeat> get seats => _seats;

  /// GET /operator/me/mode: my staff seats (empty = no Operator mode).
  Future<List<OperatorStaffSeat>> loadSeats() async {
    if (!enabled) return const [];
    try {
      _seats = OperatorStaffSeat.listOf(await _api.get('/operator/me/mode'));
      notifyListeners();
    } catch (_) {/* keep the last answer */}
    return _seats;
  }

  Future<OperatorToday> today(String operatorId) async => OperatorToday.fromJson(await _api.get('${_op(operatorId)}/dashboard'));
  Future<List<OperatorRequestGroup>> requests(String operatorId) async => OperatorRequestGroup.listOf(await _api.get('${_op(operatorId)}/requests'));
  Future<OperatorResult> decide(String operatorId, String rideId, String userId, {required bool confirm, String line = 'next_time'}) =>
      _write(() => _api.post('${_staffDep(operatorId, rideId)}/requests/${_e(userId)}/${confirm ? 'confirm' : 'decline'}', confirm ? const {} : {'line': line}));
  Future<List<OperatorOpsRide>> ops(String operatorId) async => OperatorOpsRide.listOf(await _api.get('${_op(operatorId)}/ops'));
  Future<List<OperatorLeadTrip>> leadTrips(String operatorId) async => OperatorLeadTrip.listOf(await _api.get('${_op(operatorId)}/lead'));
  Future<OperatorRoster> roster(String operatorId, String rideId) async => OperatorRoster.fromJson(await _api.get('${_staffDep(operatorId, rideId)}/roster'));
  Future<OperatorResult> checkin(String operatorId, String rideId, String userId, String status) =>
      _write(() => _api.post('${_staffDep(operatorId, rideId)}/checkin', {'userId': userId, 'status': status}));
  Future<OperatorResult> medicalReminder(String operatorId, String rideId) => _write(() => _api.post('${_staffDep(operatorId, rideId)}/medical-reminder', const {}));
  Future<OperatorResult> briefing(String operatorId, String rideId, bool done) => _write(() => _api.post('${_staffDep(operatorId, rideId)}/briefing', {'done': done}));
  Future<List<OperatorKitItem>> kit(String operatorId, String rideId) async => OperatorKitItem.listOf(await _api.get('${_staffDep(operatorId, rideId)}/kit'));
  Future<OperatorResult> tickKit(String operatorId, String rideId, String id, bool done) => _write(() => _api.post('${_staffDep(operatorId, rideId)}/kit', {'id': id, 'done': done}));
  Future<OperatorResult> start(String operatorId, String rideId) => _write(() => _api.post('${_staffDep(operatorId, rideId)}/start', const {}));
  Future<OperatorResult> handover(String operatorId, String rideId, {required String reason, String? toUserId}) =>
      _write(() => _api.post('${_staffDep(operatorId, rideId)}/handover', {'reason': reason, 'toUserId': ?toUserId}));
  Future<OperatorResult> sendReport(String operatorId, String rideId, String notes, {bool send = true}) =>
      _write(() => _api.post('${_staffDep(operatorId, rideId)}/report', {'notes': notes.trim(), 'send': send}));
  Future<Map<String, dynamic>> report(String operatorId, String rideId) async {
    final r = await _api.get('${_staffDep(operatorId, rideId)}/report');
    return r is Map ? r.map((k, v) => MapEntry('$k', v)) : const {};
  }

  /// The rider's emergency contact and Medical ID, only while their SOS is open (the gateway checks and logs it).
  Future<OperatorSosView> sosView(String operatorId, String rideId, String alertId) async =>
      OperatorSosView.fromJson(await _api.get('${_staffDep(operatorId, rideId)}/sos/${_e(alertId)}'));
}
