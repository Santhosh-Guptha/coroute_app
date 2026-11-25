import 'package:coroute_app/domain/diag/diag_log.dart';
import 'package:coroute_app/domain/diag/diag_policy.dart';
import 'package:coroute_app/domain/diag/ride_diag_summary.dart';
import 'package:flutter_test/flutter_test.dart';

// v3.64 ride diagnostics: the ride summary counted from synthetic log entries (pure).

const int t0 = 1800000000000;

DiagEntry e(int atS, DiagCat cat, String event, [Map<String, Object?> fields = const {}]) =>
    DiagEntry(wallMs: t0 + atS * 1000, monoMs: atS * 1000, level: DiagLevel.info, cat: cat, event: event, fields: fields);

Map<String, Object?> part(List<(DiagCat, String, Map<String, Object?>)> out, String event) => out.firstWhere((x) => x.$2 == event).$3;

void main() {
  group('RideDiagSummary', () {
    test('GPS quality, socket downtime and app kills', () {
      final s = RideDiagSummary.fromEntries([
        e(30, DiagCat.location, 'gps_summary', {'fixes': 30, 'rejected': 2, 'noSpd': 15, 'jumps': 3, 'maxGapMs': 4000, 'accP50': 5, 'maxKmh': 60}),
        e(60, DiagCat.location, 'gps_summary', {'fixes': 30, 'rejected': 0, 'noSpd': 15, 'jumps': 1, 'maxGapMs': 61000, 'accP50': 20, 'maxKmh': 0}),
        e(70, DiagCat.realtime, 'connected', {'ms': 300}),
        e(100, DiagCat.realtime, 'closed', {'code': 1006}),
        e(190, DiagCat.realtime, 'connected', {'ms': 900}),
        e(200, DiagCat.realtime, 'stale_link', {'silentS': 50}),
        e(300, DiagCat.lifecycle, 'closed_during_ride', {'gapS': 400}),
      ], startMs: t0, groupSize: 5);
      final out = s.entries(endMs: t0 + 20 * 60 * 1000);
      final ride = part(out, 'ride_summary');
      expect(ride['durMin'], 20);
      expect(ride['grp'], 5);
      expect(ride['fixes'], 60);
      expect(ride['noSpdPct'], 50);
      expect(ride['spdJumps'], 4);
      expect(ride['spdRej'], 2);
      expect(ride['maxGapS'], 61);
      expect(ride['wsConn'], 2);
      expect(ride['wsClose'], 1);
      expect(ride['wsMaxDownS'], 90);
      expect(ride['staleLinks'], 1);
      expect(ride['killed'], 1);
      expect(part(out, 'ride_summary_alerts')['killedMaxS'], 400);
    });

    test('alerts by kind, and how many fired while I was moving', () {
      final s = RideDiagSummary.fromEntries([
        e(10, DiagCat.alerts, 'alert_shown', {'kind': 'STOPPED', 'myKmh': 0}),
        e(11, DiagCat.alerts, 'alert_shown', {'kind': 'STOPPED', 'myKmh': 0}),
        e(12, DiagCat.alerts, 'alert_shown', {'kind': 'INCIDENT', 'myKmh': 55}),
        e(13, DiagCat.alerts, 'group_notice', {'kind': 'missingRider', 'myKmh': 40}),
        e(20, DiagCat.crash, 'impact_candidate'),
        e(21, DiagCat.crash, 'candidate_dropped'),
        e(22, DiagCat.crash, 'alarm_open'),
        e(23, DiagCat.crash, 'alarm_ride_on', {'speed': 40}),
        e(24, DiagCat.crash, 'alarm_cancel', {'reason': 'im_ok'}),
        e(30, DiagCat.sos, 'raise'),
        e(31, DiagCat.sos, 'cancel'),
        e(40, DiagCat.speed, 'overspeed_warn'),
      ], startMs: t0);
      final al = part(s.entries(endMs: t0 + 600000), 'ride_summary_alerts');
      expect(al['al'], 'STOPPED=2;INCIDENT=1');
      expect(al['alMoving'], 1);
      expect(al['gn'], 'missingRider=1');
      expect(al['gnMoving'], 1);
      expect(al['crashCand'], 1);
      expect(al['crashDrop'], 1);
      expect(al['alarmOpen'], 1);
      expect(al['alarmRideOn'], 1);
      expect(al['alarmCancel'], 1);
      expect(al['sosRaise'], 1);
      expect(al['sosCancel'], 1);
      expect(al['overspeed'], 1);
    });

    test('duplicate pushes and intercom frames split by moving / stopped', () {
      final s = RideDiagSummary.fromEntries([
        e(5, DiagCat.push, 'received', {'kind': 'GROUP_SOS', 'eventId': 'ev1'}),
        e(6, DiagCat.push, 'received', {'kind': 'GROUP_SOS', 'eventId': 'ev1'}),
        e(7, DiagCat.push, 'received', {'kind': 'TRIP_STARTED', 'eventId': 'ev2'}),
        e(8, DiagCat.push, 'received', {'kind': 'TRIP_STARTED'}),
        e(30, DiagCat.location, 'gps_summary', {'fixes': 30, 'maxKmh': 50}),
        e(31, DiagCat.intercom, 'talk_start'),
        e(32, DiagCat.intercom, 'talk_end', {'frames': 120}),
        e(33, DiagCat.intercom, 'rx_stream', {'good': 80, 'lost': 40}),
        e(60, DiagCat.location, 'gps_summary', {'fixes': 30, 'maxKmh': 0}),
        e(61, DiagCat.intercom, 'rx_stream', {'good': 100, 'lost': 2}),
        e(62, DiagCat.battery, 'battery', {'saver': true}),
        e(63, DiagCat.battery, 'heat_saver', {'on': true}),
      ], startMs: t0);
      final dev = part(s.entries(endMs: t0 + 600000, rtt: (300, 900), reconnect: null), 'ride_summary_dev');
      expect(dev['pushRx'], 4);
      expect(dev['pushDup'], 1);
      expect(dev['pushKinds'], 'GROUP_SOS=2;TRIP_STARTED=2');
      expect(dev['icTalks'], 1);
      expect(dev['icTxFrames'], 120);
      expect(dev['icMovGood'], 80);
      expect(dev['icMovLost'], 40);
      expect(dev['icStopGood'], 100);
      expect(dev['icStopLost'], 2);
      expect(dev['saver'], 1);
      expect(dev['heat'], 1);
      expect(dev['rttP50'], 300);
      expect(dev['rttP95'], 900);
      expect(dev['reconP50'], -1);
    });

    test('entries before the ride are ignored; a link still down counts until the end; at most 16 fields', () {
      final s = RideDiagSummary.fromEntries([
        e(-60, DiagCat.alerts, 'alert_shown', {'kind': 'STOPPED', 'myKmh': 0}),
        e(100, DiagCat.realtime, 'closed'),
      ], startMs: t0);
      final out = s.entries(endMs: t0 + 400 * 1000);
      expect(part(out, 'ride_summary_alerts')['al'], '');
      expect(part(out, 'ride_summary')['wsMaxDownS'], 300);
      expect(part(out, 'ride_summary')['noSpdPct'], -1);
      for (final x in out) {
        expect(x.$3.length <= 16, isTrue, reason: x.$2);
      }
    });

    test('compact keeps the biggest kinds first and stays short', () {
      final m = {for (var i = 0; i < 40; i++) 'KIND_NUMBER_$i': i};
      final c = RideDiagSummary.compact(m);
      expect(c.length <= 110, isTrue);
      expect(c.startsWith('KIND_NUMBER_39=39'), isTrue);
    });
  });

  group('GpsDiagSummary speed fields', () {
    test('counts fixes without a phone speed and big speed jumps', () {
      final g = GpsDiagSummary();
      Map<String, Object?>? out;
      final speeds = [0.0, 50.0, 52.0, 10.0, 12.0];
      for (var i = 0; i <= 30; i++) {
        out = g.add(tMs: 1000 + i * 1000, accuracyM: 5, rejected: false, kmh: speeds[i % speeds.length], noSpeed: i.isEven) ?? out;
      }
      expect(out, isNotNull);
      expect(out!['noSpd'], 16);
      expect((out['jumps'] as int) > 0, isTrue);
    });
  });
}
