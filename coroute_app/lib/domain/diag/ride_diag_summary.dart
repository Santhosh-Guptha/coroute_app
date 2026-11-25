// v3.64 ride diagnostics: one compact summary of a ride, written into the diagnostics log when the
// ride ends (DiagRideObserver) and sent with the ride's log (reason ride_end).
//
// Pure Dart: it only counts DiagEntry values the app already writes (gps_summary, realtime connected /
// closed / stale_link / slow_link, lifecycle closed_during_ride, alerts alert_shown / group_notice, crash
// impact_candidate / candidate_dropped / alarm_*, sos raise / cancel, speed overspeed_warn, siren alert,
// push received, intercom talk_start / talk_end / rx_stream, battery battery / heat_saver).
//
// Output: three entries (the log keeps at most 16 fields per entry and no nesting, see DiagRedact):
//   ride   / ride_summary         duration, group size, GPS quality, socket, app kills
//   alerts / ride_summary_alerts  alerts by kind (compact "KIND=n;KIND=n"), how many while moving, crash / SOS
//   diag   / ride_summary_dev     pushes (received, duplicates, kinds), intercom (moving vs stopped), speed timers
// Only numbers and short codes: no names, ids, phone numbers or positions.

import 'diag_entry.dart';

class RideDiagSummary {
  RideDiagSummary({required this.startMs, this.movingKmh = 15});

  /// Ride start (wall clock ms).
  final int startMs;

  /// At or above this own speed (km/h) an event counts as "while moving".
  final double movingKmh;

  /// Largest group size seen (set by the observer).
  int groupSize = 0;

  // GPS (from the 30 s gps_summary entries)
  int _gpsFixes = 0, _gpsRejected = 0, _noSpeed = 0, _jumps = 0, _maxGapMs = 0, _gpsWindows = 0;
  final List<int> _accP50 = [];
  int _lastKmh = 0;

  // live socket
  int _connects = 0, _closes = 0, _staleLinks = 0, _slowLinkOn = 0, _maxDiscMs = 0;
  int _downSince = 0;

  // app life
  int _killed = 0, _killedMaxS = 0;

  // alerts
  final Map<String, int> _alerts = {};
  int _alertsMoving = 0;
  final Map<String, int> _notices = {};
  int _noticesMoving = 0;
  int _crashCand = 0, _crashDropped = 0, _alarmOpen = 0, _alarmCancel = 0, _alarmSent = 0, _alarmRideOn = 0;
  int _sosRaise = 0, _sosCancel = 0, _overspeed = 0, _siren = 0;

  // battery / heat
  int _saverSeen = 0, _heatOn = 0;

  // push
  int _pushRx = 0, _pushDup = 0;
  final Map<String, int> _pushKinds = {};
  final Set<String> _pushIds = {};

  // intercom
  int _icTalks = 0, _icTxFrames = 0;
  int _icRxMovGood = 0, _icRxMovLost = 0, _icRxStopGood = 0, _icRxStopLost = 0;

  static int _int(Object? v) => v is num && v.isFinite ? v.round() : 0;
  static final RegExp _kindBad = RegExp(r'[^A-Za-z0-9_]');
  static String _kind(Object? v) {
    final s = (v ?? '').toString().replaceAll(_kindBad, '_');
    if (s.isEmpty) return 'UNKNOWN';
    return s.length > 24 ? s.substring(0, 24) : s;
  }

  bool _moving(DiagEntry e) {
    final k = e.fields['myKmh'];
    final kmh = k is num ? k.toDouble() : _lastKmh.toDouble();
    return kmh >= movingKmh;
  }

  /// Counts one log entry (entries outside the ride are ignored by the caller).
  void add(DiagEntry e) {
    final f = e.fields;
    switch (e.cat) {
      case DiagCat.location:
        if (e.event == 'gps_summary') {
          _gpsWindows++;
          _gpsFixes += _int(f['fixes']);
          _gpsRejected += _int(f['rejected']);
          _noSpeed += _int(f['noSpd']);
          _jumps += _int(f['jumps']);
          final gap = _int(f['maxGapMs']);
          if (gap > _maxGapMs) _maxGapMs = gap;
          final acc = _int(f['accP50']);
          if (acc >= 0 && f['accP50'] is num) _accP50.add(acc);
          _lastKmh = _int(f['maxKmh']);
        }
      case DiagCat.realtime:
        switch (e.event) {
          case 'connected':
            _connects++;
            if (_downSince > 0 && e.wallMs > _downSince) {
              final d = e.wallMs - _downSince;
              if (d > _maxDiscMs) _maxDiscMs = d;
            }
            _downSince = 0;
          case 'closed' || 'connect_failed' || 'connect_error' || 'socket_error':
            if (e.event == 'closed') _closes++;
            if (_downSince == 0) _downSince = e.wallMs;
          case 'stale_link':
            _staleLinks++;
          case 'slow_link':
            if (f['on'] == true) _slowLinkOn++;
        }
      case DiagCat.lifecycle:
        if (e.event == 'closed_during_ride') {
          _killed++;
          final g = _int(f['gapS']);
          if (g > _killedMaxS) _killedMaxS = g;
        }
      case DiagCat.alerts:
        if (e.event == 'alert_shown') {
          final k = _kind(f['kind']);
          _alerts[k] = (_alerts[k] ?? 0) + 1;
          if (_moving(e)) _alertsMoving++;
        } else if (e.event == 'group_notice') {
          final k = _kind(f['kind']);
          _notices[k] = (_notices[k] ?? 0) + 1;
          if (_moving(e)) _noticesMoving++;
        }
      case DiagCat.crash:
        switch (e.event) {
          case 'impact_candidate':
            _crashCand++;
          case 'candidate_dropped':
            _crashDropped++;
          case 'alarm_open':
            _alarmOpen++;
          case 'alarm_cancel':
            _alarmCancel++;
          case 'alarm_send':
            _alarmSent++;
          case 'alarm_ride_on':
            _alarmRideOn++;
        }
      case DiagCat.sos:
        if (e.event == 'raise') _sosRaise++;
        if (e.event == 'cancel') _sosCancel++;
      case DiagCat.speed:
        if (e.event == 'overspeed_warn') _overspeed++;
      case DiagCat.siren:
        if (e.event == 'alert') _siren++;
      case DiagCat.battery:
        if (e.event == 'battery' && f['saver'] == true) _saverSeen++;
        if (e.event == 'heat_saver' && f['on'] == true) _heatOn++;
      case DiagCat.push:
        if (e.event == 'received') {
          _pushRx++;
          final k = _kind(f['kind']);
          _pushKinds[k] = (_pushKinds[k] ?? 0) + 1;
          final id = f['eventId']?.toString() ?? '';
          if (id.isNotEmpty && !_pushIds.add('$k|$id')) _pushDup++;
        }
      case DiagCat.intercom:
        if (e.event == 'talk_start') _icTalks++;
        if (e.event == 'talk_end') {
          final fr = _int(f['frames']);
          if (fr > 0) _icTxFrames += fr;
        }
        if (e.event == 'rx_stream') {
          final good = _int(f['good']), lost = _int(f['lost']);
          if (_lastKmh >= movingKmh) {
            _icRxMovGood += good;
            _icRxMovLost += lost;
          } else {
            _icRxStopGood += good;
            _icRxStopLost += lost;
          }
        }
      default:
        break;
    }
  }

  /// Builds a summary from a list of entries (tests, or a log read back from disk).
  static RideDiagSummary fromEntries(Iterable<DiagEntry> entries, {required int startMs, int groupSize = 0}) {
    final s = RideDiagSummary(startMs: startMs)..groupSize = groupSize;
    for (final e in entries) {
      if (e.wallMs >= startMs) s.add(e);
    }
    return s;
  }

  /// "KIND=n;KIND=n" (largest first), at most [max] characters.
  static String compact(Map<String, int> m, {int max = 110}) {
    final items = m.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    final out = StringBuffer();
    for (final e in items) {
      final part = '${e.key}=${e.value}';
      final extra = out.isEmpty ? part.length : part.length + 1;
      if (out.length + extra > max) break;
      if (out.isNotEmpty) out.write(';');
      out.write(part);
    }
    return out.toString();
  }

  static int _pct(List<int> v, double p) {
    if (v.isEmpty) return -1;
    final s = List<int>.of(v)..sort();
    return s[((s.length - 1) * p).round()];
  }

  int durationMin(int endMs) => endMs <= startMs ? 0 : ((endMs - startMs) / 60000).round();

  /// The three summary entries: (category, event, fields). Each has at most 16 fields.
  /// [rtt] / [reconnect]: p50 and p95 of the speed timers (PerfStats), null when not measured.
  List<(DiagCat, String, Map<String, Object?>)> entries({required int endMs, (int?, int?)? rtt, (int?, int?)? reconnect}) {
    // A link still down at the end counts until the end.
    var maxDisc = _maxDiscMs;
    if (_downSince > 0 && endMs > _downSince && endMs - _downSince > maxDisc) maxDisc = endMs - _downSince;
    final noSpdPct = _gpsFixes == 0 ? -1 : (_noSpeed * 100 / _gpsFixes).round();
    return [
      (
        DiagCat.ride,
        'ride_summary',
        {
          'v': 1,
          'durMin': durationMin(endMs),
          'grp': groupSize,
          'fixes': _gpsFixes,
          'gpsWin': _gpsWindows,
          'spdRej': _gpsRejected,
          'noSpdPct': noSpdPct,
          'spdJumps': _jumps,
          'accP50': _pct(_accP50, 0.5),
          'accP95': _pct(_accP50, 0.95),
          'maxGapS': (_maxGapMs / 1000).round(),
          'wsConn': _connects,
          'wsClose': _closes,
          'wsMaxDownS': (maxDisc / 1000).round(),
          'staleLinks': _staleLinks,
          'killed': _killed,
        },
      ),
      (
        DiagCat.alerts,
        'ride_summary_alerts',
        {
          'al': compact(_alerts),
          'alMoving': _alertsMoving,
          'gn': compact(_notices),
          'gnMoving': _noticesMoving,
          'crashCand': _crashCand,
          'crashDrop': _crashDropped,
          'alarmOpen': _alarmOpen,
          'alarmCancel': _alarmCancel,
          'alarmSent': _alarmSent,
          'alarmRideOn': _alarmRideOn,
          'sosRaise': _sosRaise,
          'sosCancel': _sosCancel,
          'overspeed': _overspeed,
          'siren': _siren,
          'killedMaxS': _killedMaxS,
          'slowLink': _slowLinkOn,
        },
      ),
      (
        DiagCat.diag,
        'ride_summary_dev',
        {
          'pushRx': _pushRx,
          'pushDup': _pushDup,
          'pushKinds': compact(_pushKinds),
          'icTalks': _icTalks,
          'icTxFrames': _icTxFrames,
          'icMovGood': _icRxMovGood,
          'icMovLost': _icRxMovLost,
          'icStopGood': _icRxStopGood,
          'icStopLost': _icRxStopLost,
          'saver': _saverSeen,
          'heat': _heatOn,
          'rttP50': rtt?.$1 ?? -1,
          'rttP95': rtt?.$2 ?? -1,
          'reconP50': reconnect?.$1 ?? -1,
          'reconP95': reconnect?.$2 ?? -1,
        },
      ),
    ];
  }
}
