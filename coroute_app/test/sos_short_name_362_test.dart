// v3.62 QA5: "SOS from QA" / "Navigate to QA" showed for both "QA Captain" and "QA Rookie". SOS and alert texts
// use one short-name rule (same as the gateway's shortNameOf). v3.62 privacy review: never a surname, so
// "QA Rookie" -> "QA R.", "Jo Smith" -> "Jo S.", an initial gives the next word ("K. Srinivas Rao" -> "Srinivas").
import 'package:coroute_app/data/models/sos_alert_model.dart';
import 'package:coroute_app/domain/notify/status_text.dart';
import 'package:coroute_app/presentation/ride/incident_view.dart';
import 'package:coroute_app/presentation/widgets/push_router_host.dart';
import 'package:flutter_test/flutter_test.dart';

SosAlertModel _sos(String name) =>
    SosAlertModel(alertId: 'a1', userId: 'u2', userName: name, lat: 0, lng: 0, alertType: 'EMERGENCY', timestamp: 1, resolved: false);

void main() {
  test('compact lines: two letters take the next word\'s initial, an initial gives the next word, no surname', () {
    expect(StatusText.shortName('QA Captain'), 'QA C.');
    expect(StatusText.shortName('QA Rookie'), 'QA R.');
    expect(StatusText.shortName('Jo Smith'), 'Jo S.');
    expect(StatusText.shortName('K. Srinivas Rao'), 'Srinivas');
    expect(StatusText.shortName('K Srinivas'), 'Srinivas');
    expect(StatusText.shortName('Santhosh Kumar Bukka'), 'Santhosh');
    expect(StatusText.shortName('Asha'), 'Asha');
    expect(StatusText.shortName('Jo'), 'Jo');
    expect(StatusText.shortName('  '), '');
    expect(StatusText.shortName('Venkatasubramanian'), 'Venkatasu.');
    // Compact rider lines keep the 10-character cut.
    expect(StatusText.shortName('Chandrasekhar Rao'), 'Chandrase.');
  });

  // v3.62 review: SOS / alert texts are never cut to a stub; the same as the gateway's shortNameOf(name, 20).
  test('safety texts: the full first word up to 20 characters, no "."', () {
    expect(StatusText.safetyName('Chandrasekhar Rao'), 'Chandrasekhar');
    expect(StatusText.safetyName('Venkatasubramanian'), 'Venkatasubramanian');
    expect(StatusText.safetyName('Venkatasubramanian Iyer'), 'Venkatasubramanian');
    expect(StatusText.safetyName('Abcdefghijklmnopqrstuvwxyz'), 'Abcdefghijklmnopqrst');
    expect(StatusText.safetyName('QA Captain'), 'QA C.');
    expect(StatusText.safetyName('Jo Smith'), 'Jo S.');
    expect(StatusText.safetyName('K. Srinivas Rao'), 'Srinivas');
    expect(StatusText.safetyName('K. Chandrasekhar'), 'Chandrasekhar');
    expect(StatusText.safetyName('Santhosh Kumar Bukka'), 'Santhosh');
    expect(StatusText.safetyName('  '), '');
    expect(StatusText.safetyName('రమేష్ కుమార్'), 'రమేష్');
    expect(StatusText.safetyName('राजेश शर्मा'), 'राजेश');
  });

  // v3.62 review: a name of punctuation alone is no name, so the callers' fallbacks apply.
  test('a lone "." or "-" gives "" (fallback applies), in both variants; with a next word, that word', () {
    for (final n in ['.', '-', ' - ', '...']) {
      expect(StatusText.shortName(n), '', reason: n);
      expect(StatusText.safetyName(n), '', reason: n);
    }
    expect(StatusText.safetyName('- Ravi'), 'Ravi');
    expect(StatusText.shortName('- Ravi Kumar'), 'Ravi');
  });

  test('incident card: the full name, and "the rider" for a punctuation-only name', () {
    IncidentView v(String n) =>
        IncidentView(kind: IncidentKind.sos, subjectUserId: 'u2', subjectName: n, lat: 0, lng: 0, startedAt: 1);
    expect(v('Chandrasekhar Rao').firstName, 'Chandrasekhar');
    expect(v('QA Rookie').firstName, 'QA R.');
    expect(v('.').firstName, 'the rider');
    expect(v('').firstName, 'the rider');
  });

  test('two riders called "QA ..." get different SOS titles, with no surname', () {
    final a = PushRouterHost.groupSosInboxText(_sos('QA Captain'), myUserId: 'me')!;
    final b = PushRouterHost.groupSosInboxText(_sos('QA Rookie'), myUserId: 'me')!;
    expect(a.title, 'SOS from QA C.');
    expect(b.title, 'SOS from QA R.');
    expect(PushRouterHost.groupSosInboxText(_sos('Ravi Kumar'), myUserId: 'me')!.title, 'SOS from Ravi');
  });
}
