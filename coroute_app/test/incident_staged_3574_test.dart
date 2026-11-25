// v3.57.4 staged possible incident (gateway INCIDENT_CHECK, reasons HARD_STOP / SILENT_AFTER_STOP): what each rider's
// phone shows. Pure Dart (flutter/foundation only through L10n).
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/timeline_event_model.dart';
import 'package:coroute_app/domain/notify/alert_policy.dart';

void main() {
  const t0 = 1700000000000;
  final policy = AlertPolicy();
  TimelineEventModel ev(String type, Map<String, dynamic> data) =>
      TimelineEventModel(eventId: 'e1', groupId: 'G', type: type, userId: 'asha', userName: 'Asha', startedAt: t0, open: true, data: data);

  test('INCIDENT_CHECK: only the rider is asked; the lead and the sweep see nothing', () {
    final e = ev('INCIDENT_CHECK', const {'fromKmh': 60, 'reason': 'HARD_STOP', 'notify': <String>[]});
    final mine = policy.standing([e], const AlertViewer(userId: 'asha', mySpeedKmh: 0), nowMs: t0 + 1000);
    expect(mine.single.title, 'Are you OK?');
    expect(mine.single.aboutMe, isTrue);
    expect(mine.single.key, 'INCIDENT:asha');
    expect(policy.standing([e], const AlertViewer(userId: 'lead', isLead: true), nowMs: t0 + 1000), isEmpty);
    expect(policy.standing([e], const AlertViewer(userId: 'sweep', isSweeper: true), nowMs: t0 + 1000), isEmpty);
    expect(policy.standing([e], const AlertViewer(userId: 'asha', mySpeedKmh: 40), nowMs: t0 + 1000), isEmpty, reason: 'never while I am riding');
  });

  test('POSSIBLE_INCIDENT after no answer says so; a silent phone is described honestly', () {
    final asked = ev('POSSIBLE_INCIDENT', const {'fromKmh': 60, 'reason': 'HARD_STOP', 'asked': true, 'notify': ['lead']});
    final a = policy.standing([asked], const AlertViewer(userId: 'lead', isLead: true), nowMs: t0 + 1000).single;
    expect(a.title, 'Possible incident: check on Asha');
    expect(a.body, contains('did not answer Are you OK'));

    final silent = ev('POSSIBLE_INCIDENT', const {'fromKmh': 80, 'reason': 'SILENT_AFTER_STOP', 'notify': ['lead']});
    final s = policy.standing([silent], const AlertViewer(userId: 'lead', isLead: true), nowMs: t0 + 1000).single;
    expect(s.title, 'No signal from Asha after a sudden stop');
    expect(s.body, isNot(contains('no network')));

    final dead = ev('POSSIBLE_INCIDENT', const {'fromKmh': 80, 'reason': 'SILENT_AFTER_STOP', 'deadZone': true, 'notify': ['lead']});
    expect(policy.standing([dead], const AlertViewer(userId: 'lead', isLead: true), nowMs: t0 + 1000).single.body, contains('may have no network'));
  });
}
