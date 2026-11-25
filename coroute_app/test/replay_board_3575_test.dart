import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/trip_report_model.dart';
import 'package:coroute_app/domain/report/replay_board.dart';
import 'package:coroute_app/domain/tracking/replay_math.dart';

// v3.57.5 replay: real rider states, the live leaderboard by speed, day phase and toasts.
const t0 = 1795211700000; // Sat 21 Nov 2026 03:25 IST (21:55 UTC on the 20th)

/// A track heading south at [kmh] for [minutes] (one fix every 10 s), optionally with a standstill
/// window and a signal gap.
ReplayTrack track(String id, {double kmh = 60, int minutes = 60, int startMin = 0, (int, int)? stopMin, (int, int)? gapMin, double lat0 = 17.45}) {
  final pts = <ReplayPoint>[];
  var lat = lat0;
  for (var s = startMin * 60; s <= (startMin + minutes) * 60; s += 10) {
    final m = s / 60;
    if (gapMin != null && m > gapMin.$1 && m < gapMin.$2) {
      lat -= (kmh / 3600 * 10) / 111.0;
      continue;
    }
    final standing = stopMin != null && m >= stopMin.$1 && m < stopMin.$2;
    if (!standing) lat -= (kmh / 3600 * 10) / 111.0;
    pts.add(ReplayPoint(t0 + s * 1000, lat, 78.4, standing ? 0 : kmh));
  }
  return ReplayTrack(userId: id, name: id.toUpperCase(), points: pts);
}

void main() {
  test('track decides: riding on the track is riding even inside an old stop window (the "waiting" bug)', () {
    final b = ReplayBoard([track('a', kmh: 60)], rideStart: t0, rideEnd: t0 + 60 * 60000);
    final r = b.riderAt(0, t0 + 30 * 60000);
    expect(r.state, RiderReplayState.riding);
    expect(r.kmh, inInclusiveRange(55, 65));
    expect(r.km, closeTo(30, 1.0));
  });

  test('standing on the track is stopped; a gap with movement is no signal; a parked sparse phone is stopped', () {
    final b = ReplayBoard([
      track('a', stopMin: (20, 35)),
      track('b', gapMin: (20, 30)),
    ], rideStart: t0, rideEnd: t0 + 60 * 60000);
    expect(b.riderAt(0, t0 + 25 * 60000).state, RiderReplayState.stopped);
    expect(b.riderAt(1, t0 + 25 * 60000).state, RiderReplayState.noSignal);
    final parked = ReplayTrack(userId: 'p', name: 'P', points: [
      ReplayPoint(t0, 17.0, 78.0, 0),
      ReplayPoint(t0 + 10 * 60000, 17.0001, 78.0001, 0),
    ]);
    final b2 = ReplayBoard([parked], rideStart: t0, rideEnd: t0 + 10 * 60000);
    expect(b2.riderAt(0, t0 + 5 * 60000).state, RiderReplayState.stopped);
  });

  test('before the first fix: not started; track ended early: left the ride; ended at the end: finished', () {
    final b = ReplayBoard([
      track('a', minutes: 60),
      track('late', startMin: 10, minutes: 50),
      track('early', minutes: 30),
    ], rideStart: t0, rideEnd: t0 + 60 * 60000);
    expect(b.riderAt(1, t0 + 5 * 60000).state, RiderReplayState.notStarted);
    expect(b.riderAt(2, t0 + 45 * 60000).state, RiderReplayState.left);
    expect(b.riderAt(0, t0 + 61 * 60000).state, RiderReplayState.finished);
  });

  test('leaderboard: riding by speed, then stopped, no signal, left; ties by distance; arrows on moves', () {
    final b = ReplayBoard([
      track('slow', kmh: 40),
      track('fast', kmh: 80),
      track('stop', stopMin: (0, 60)),
      track('gone', minutes: 10),
      track('dead', gapMin: (5, 59)),
    ], rideStart: t0, rideEnd: t0 + 60 * 60000);
    final rows = b.board(t0 + 30 * 60000, nowMs: 0);
    expect(rows.map((r) => r.rider.userId).toList(), ['fast', 'slow', 'stop', 'dead', 'gone']);
    expect(rows.first.leader, isTrue);
    expect(rows.first.rank, 1);
    // Swap speeds by building a new frame where "slow" overtakes: simulate with order() directly.
    final ordered = ReplayBoard.order(const [
      RiderNow(userId: 'x', name: 'X', state: RiderReplayState.riding, kmh: 50, km: 10),
      RiderNow(userId: 'y', name: 'Y', state: RiderReplayState.riding, kmh: 50, km: 12),
    ]);
    expect(ordered.first.userId, 'y', reason: 'same speed: more km first');
  });

  test('up / down arrows appear after a rank change and fade after 1.8 s', () {
    final a = track('a', kmh: 60, minutes: 60);
    // b rides 40 km/h for 30 min then 90 km/h: overtakes a's speed.
    final pts = <ReplayPoint>[];
    var lat = 17.45;
    for (var s = 0; s <= 3600; s += 10) {
      final kmh = s < 1800 ? 40.0 : 90.0;
      lat -= (kmh / 3600 * 10) / 111.0;
      pts.add(ReplayPoint(t0 + s * 1000, lat, 78.5, kmh));
    }
    final b = ReplayBoard([a, ReplayTrack(userId: 'b', name: 'B', points: pts)], rideStart: t0, rideEnd: t0 + 3600000);
    var rows = b.board(t0 + 20 * 60000, nowMs: 1000);
    expect(rows.first.rider.userId, 'a');
    rows = b.board(t0 + 40 * 60000, nowMs: 2000);
    expect(rows.first.rider.userId, 'b');
    expect(rows.first.move, 1);
    expect(rows[1].move, -1);
    rows = b.board(t0 + 41 * 60000, nowMs: 5000);
    expect(rows.first.move, 0);
  });

  test('day phase around Srisailam on 21 Nov 2026: night at 03:30, sunrise near 06:15, day at 09:00 IST', () {
    const lat = 16.3, lng = 78.6;
    int ist(int h, int m) => DateTime.utc(2026, 11, 20, 18, 30).add(Duration(hours: h, minutes: m)).millisecondsSinceEpoch;
    expect(ReplayBoard.phaseAt(ist(3, 30), lat, lng), DayPhase.night);
    expect(ReplayBoard.phaseAt(ist(6, 15), lat, lng), DayPhase.sunrise);
    expect(ReplayBoard.phaseAt(ist(9, 0), lat, lng), DayPhase.day);
  });

  test('toasts: start, merged group stop, sunrise inside the ride, rider left, no signal, finish', () {
    final b = ReplayBoard([
      track('a', minutes: 340),
      track('b', minutes: 200),
      track('c', minutes: 340, gapMin: (100, 130)),
    ], rideStart: t0, rideEnd: t0 + 340 * 60000);
    final toasts = b.toasts(
      stops: const [
        ReplayStop(userId: 'a', from: t0 + 94 * 60000, to: t0 + 121 * 60000, place: 'Kadthal'),
        ReplayStop(userId: 'b', from: t0 + 95 * 60000, to: t0 + 122 * 60000, place: 'Kadthal'),
      ],
      lat: 16.9, lng: 78.5, finishName: 'Srisailam');
    final kinds = toasts.map((t) => t.kind).toList();
    expect(kinds.first, 'start');
    expect(kinds.where((k) => k == 'stop').length, 1, reason: 'two riders at one stop = one moment');
    expect(kinds, contains('sunrise'));
    expect(kinds, contains('left'));
    expect(kinds, contains('nosignal'));
    expect(kinds.last, 'finish');
    final stop = toasts.firstWhere((t) => t.kind == 'stop');
    expect(stop.title, 'Stop at Kadthal');
    expect(stop.subtitle, contains('2 riders'));
    expect(ReplayBoard.toastAt(toasts, t0 + 100 * 60000)?.kind, anyOf('stop', 'nosignal'));
    expect(b.speedStrip(20).length, 20);
  });

  test('report model: SOS recap line and partly-recorded fallback for old reports', () {
    final items = [
      const SosRecapItem(firstName: 'A', closedHow: 'false_alarm'),
      const SosRecapItem(firstName: 'B', closedHow: 'false_alarm'),
      const SosRecapItem(firstName: 'C', closedHow: 'false_alarm'),
      const SosRecapItem(firstName: 'D', closedHow: 'false_alarm'),
      const SosRecapItem(firstName: 'E', closedHow: 'resolved'),
    ];
    expect(SosRecapItem.recapLine(items), '5 SOS alerts: 4 false alarms, 1 resolved');
    expect(SosRecapItem.recapLine(const [], total: 5), '5 SOS alerts');
    expect(SosRecapItem.recapLine(const []), '');
    final old = MemberReport.fromJson({'userId': 's', 'name': 'satya', 'distanceM': 180000, 'movingMs': 6720000});
    expect(old.partlyRecorded, isTrue, reason: '180 km in 1 h 52 min of recorded riding');
    final ok = MemberReport.fromJson({'userId': 'y', 'name': 'Y', 'distanceM': 206000, 'movingMs': 13740000});
    expect(ok.partlyRecorded, isFalse);
    final v2 = TripReportModel.fromJson({
      'version': 2,
      'group': {'sos': 1, 'sosAlerts': [{'firstName': 'Kiran', 'closedHow': 'ride_ended', 'kind': 'CRASH'}]},
      'members': [],
    });
    expect(v2.version, 2);
    expect(v2.sosRecapLine, '1 SOS alert: 1 closed at ride end');
  });
}
