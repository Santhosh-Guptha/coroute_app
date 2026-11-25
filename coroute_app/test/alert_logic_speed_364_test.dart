// v3.64 field fixes (5-rider ride 2026-11-21): group stop / pause / resume quiet the stop-type alerts, "you stopped"
// prompts are not shown while I ride, a flapping alert is not rung again, and the map speed is steady.
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/domain/notify/alert_policy.dart';
import 'package:coroute_app/domain/notify/alert_repeat_gate.dart';
import 'package:coroute_app/domain/ride/group_stop_rule.dart';
import 'package:coroute_app/domain/tracking/rider_speed_display.dart';

const double kmLat = 1 / 111.195;
const int t0 = 1800000000000;

GroupStopRider r(String id, double km, double kmh, int seen, {double east = 0}) =>
    GroupStopRider(userId: id, lat: 17 + km * kmLat, lng: 78.4 + east, speedKmh: kmh, lastSeenMs: seen);

TimelineEventModel ev(String type, String uid, {Map<String, dynamic> data = const {}, int minutesAgo = 30}) => TimelineEventModel(
      eventId: '$type-$uid',
      groupId: 'G',
      userId: uid,
      userName: uid,
      type: type,
      startedAt: t0 - minutesAgo * 60000,
      open: true,
      data: data,
    );

void main() {
  group('GroupStopRule / RideAlertGate', () {
    test('4 of 5 parked within 300 m for 60 s: group stopped, members and the far moving rider', () {
      final rule = GroupStopRule();
      List<GroupStopRider> all(int t) => [
            r('a', 10, 0, t),
            r('b', 10.05, 2, t),
            r('c', 10.1, 0, t),
            r('d', 10, 1, t - 300000, east: 0.001), // quiet but parked with them
            r('e', 15, 45, t),
          ];
      expect(rule.update(all(t0), t0).stopped, isFalse);
      expect(rule.update(all(t0 + 61000), t0 + 61000).stopped, isTrue);
      expect(rule.members, {'a', 'b', 'c', 'd'});
      expect(rule.farMoving, ['e']);
      final gone = [for (final x in all(t0 + 80000)) GroupStopRider(userId: x.userId, lat: 17 + 14 * kmLat, lng: 78.4, speedKmh: 40, lastSeenMs: t0 + 80000)];
      rule.update(gone, t0 + 80000);
      expect(rule.update(gone, t0 + 101000).stopped, isFalse, reason: 'ends after 20 s of riding');
    });

    test('paused = quiet for everyone; 3 min grace after Resume; then normal', () {
      final g = RideAlertGate();
      g.observe('STARTED', const [], t0);
      expect(g.quietAbout('x', t0), isFalse);
      g.observe('PAUSED', const [], t0 + 1000);
      expect(g.quietAll(t0 + 1000), isTrue);
      g.observe('STARTED', const [], t0 + 2000);
      expect(g.quietAll(t0 + 2000 + RideAlertGate.resumeGraceMs - 1), isTrue);
      expect(g.quietAll(t0 + 2000 + RideAlertGate.resumeGraceMs + 1), isFalse);
    });
  });

  group('AlertPolicy with the gate', () {
    final policy = AlertPolicy();
    test('lead: STOPPED of a group-stop member, or marked groupStop, is not shown; others are', () {
      const lead = AlertViewer(userId: 'L', isLead: true, quietRiders: {'a'});
      final out = policy.standing([ev('STOPPED', 'a'), ev('STOPPED', 'b', data: {'groupStop': true}), ev('STOPPED', 'c')], lead, nowMs: t0);
      expect(out.map((s) => s.key), ['STOPPED:c']);
    });

    test('paused: no stopped / separated / stale / offline alerts; SOS-type entries untouched', () {
      const lead = AlertViewer(userId: 'L', isLead: true, quietAll: true);
      final out = policy.standing([
        ev('STOPPED', 'a'),
        ev('SEPARATED', 'b', data: {'distanceM': 3000}),
        ev('OFFLINE', 'c', data: {'cause': 'NO_SIGNAL'}),
        ev('POSSIBLE_INCIDENT', 'd', data: {'notify': ['L']}),
      ], lead, nowMs: t0);
      expect(out.map((s) => s.key), ['INCIDENT:d']);
    });

    test('I rode on while the group stopped: "Your group has stopped" instead of "you are separated"', () {
      const me = AlertViewer(userId: 'e', groupStoppedWithoutMe: true);
      final out = policy.standing([ev('SEPARATED', 'e', data: {'distanceM': 2500})], me, nowMs: t0);
      expect(out.single.key, 'GROUP_STOPPED:e');
      expect(out.single.title, 'Your group has stopped');
    });

    test('my own possible incident is not shown while I am riding', () {
      const riding = AlertViewer(userId: 'me', mySpeedKmh: 40);
      const still = AlertViewer(userId: 'me', mySpeedKmh: 0);
      final e = ev('POSSIBLE_INCIDENT', 'me');
      expect(policy.standing([e], riding, nowMs: t0), isEmpty);
      expect(policy.standing([e], still, nowMs: t0).single.key, 'INCIDENT:me');
    });

    test('GROUP_STOPPED one-shot only for the riders it names', () {
      final e = TimelineEventModel(eventId: 'g1', groupId: 'G', type: 'GROUP_STOPPED', startedAt: t0, data: const {'notify': ['e']});
      expect(policy.oneShot(e, const AlertViewer(userId: 'e'))?.title, 'Your group has stopped');
      expect(policy.oneShot(e, const AlertViewer(userId: 'a')), isNull);
    });
  });

  test('AlertRepeatGate: the same alert back within 10 min is silent; SOS always rings; after 10 min it may ring', () {
    final g = AlertRepeatGate();
    expect(g.mayRing('STOPPED:a', t0), isTrue);
    g.ended('STOPPED:a', t0);
    expect(g.mayRing('STOPPED:a', t0 + 60000), isFalse);
    expect(g.mayRing('STOPPED:a', t0 + 60000, sos: true), isTrue);
    expect(g.mayRing('STOPPED:a', t0 + 11 * 60000), isTrue);
  });

  test('RiderSpeedDisplay: steady within 2 km/h, big changes at once, below 3 shows 0, invalid holds 5 s', () {
    final s = RiderSpeedDisplay();
    expect(s.kmh('a', 41.2, nowMs: t0), 41);
    expect(s.kmh('a', 42.6, nowMs: t0 + 1000), 41);
    expect(s.kmh('a', 39.4, nowMs: t0 + 2000), 41);
    expect(s.kmh('a', 55, nowMs: t0 + 3000), 55);
    expect(s.kmh('a', double.nan, nowMs: t0 + 6000), 55);
    expect(s.kmh('a', double.nan, nowMs: t0 + 9000), isNull);
    expect(s.kmh('b', 2.4, nowMs: t0), 0);
  });
}
