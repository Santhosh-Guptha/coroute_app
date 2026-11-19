import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/diag/diag_log.dart';
import '../../domain/tracking/ride_kill_detector.dart';

/// v3.64 B9: heartbeat while a ride is live, to find out on the next start whether the phone closed CoRoute
/// mid-ride (see RideKillDetector). The notice is shown once on Home with the phone brand's battery steps.
class RideHeartbeatService extends ChangeNotifier {
  RideHeartbeatService({required this.liveRideId});

  /// The live ride's id, or null (a planned trip is not a live ride).
  final String? Function() liveRideId;

  static const String _key = 'coroute_ride_hb_v364';
  Timer? _timer;
  Duration? _pendingGap;
  bool _started = false;

  /// A gap found at start that the rider has not dismissed yet.
  Duration? get pendingGap => _pendingGap;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      final p = await SharedPreferences.getInstance();
      final last = p.getInt(_key);
      final gap = RideKillDetector.gapOnStart(lastBeatMs: last, nowMs: DateTime.now().millisecondsSinceEpoch);
      if (gap != null) {
        _pendingGap = gap;
        DiagLog.warn(DiagCat.lifecycle, 'closed_during_ride', {'gapS': gap.inSeconds});
        notifyListeners();
      }
      if (last != null && liveRideId() == null) await p.remove(_key);
    } catch (_) {}
    _timer = Timer.periodic(RideKillDetector.beatEvery, (_) => _beat());
    _beat();
  }

  Future<void> _beat() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (liveRideId() != null) {
        await p.setInt(_key, DateTime.now().millisecondsSinceEpoch);
      } else if (p.containsKey(_key)) {
        await p.remove(_key); // the ride ended while the app was running: a normal end
      }
    } catch (_) {}
  }

  void dismiss() {
    _pendingGap = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
