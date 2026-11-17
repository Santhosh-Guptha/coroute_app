// v3.64 real-world emergency texts: who gets the SOS SMS when there is no data, and what it says.
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/constants/safety_constants.dart';
import 'package:coroute_app/data/models/emergency_roster.dart';
import 'package:coroute_app/domain/safety/sms_plan.dart';

EmergencyRoster roster(List<RosterMember> m, {RosterContact? contact}) =>
    EmergencyRoster(groupId: 'G', fetchedAt: 0, validUntil: 1 << 50, members: m, emergencyContact: contact);

void main() {
  final at = DateTime(2026, 11, 17, 18, 5);
  const me = (12.97, 77.59);
  group('v3.64 who gets the SOS text', () {
    test('T1 order: family contact, lead, sweeper, then the nearest riders', () {
      final p = SmsPlanner.plan(
        roster: roster([
          const RosterMember(userId: 'far', role: 'PACK', phone: '+919800000003'),
          const RosterMember(userId: 'sw', role: 'SWEEPER', phone: '+919800000002'),
          const RosterMember(userId: 'near', role: 'PACK', phone: '+919800000004'),
          const RosterMember(userId: 'ld', role: 'LEAD', phone: '+919800000001'),
        ], contact: const RosterContact(name: 'Mom', phone: '+919811111111')),
        lastPositions: {'far': (13.2, 77.6), 'near': (12.971, 77.591)},
        me: me,
      );
      expect(p.recipients.map((r) => r.label).toList(), ['contact', 'lead', 'sweeper', 'rider', 'rider']);
      expect(p.recipients[3].phone, '+919800000004', reason: 'nearest rider first');
    });

    test('T2 never my own number, even when I saved myself as the contact', () {
      final p = SmsPlanner.plan(contact: const RosterContact(name: 'Me', phone: '98765 43210'), lastPositions: const {}, selfPhone: '+91 98765 43210');
      expect(p.recipients, isEmpty);
    });

    test('T3 one number written three ways is texted once', () {
      final p = SmsPlanner.plan(
        roster: roster([
          const RosterMember(userId: 'a', role: 'LEAD', phone: '098765-43210'),
          const RosterMember(userId: 'b', role: 'PACK', phone: '+91 98765 43210'),
        ], contact: const RosterContact(name: 'Bro', phone: '9876543210')),
        lastPositions: const {},
      );
      expect(p.recipients, hasLength(1));
      expect(p.recipients.single.label, 'contact');
    });

    test('T4 at most the cap (a 40-rider club ride does not send 40 texts)', () {
      final members = [for (var i = 0; i < 40; i++) RosterMember(userId: 'u$i', role: 'PACK', phone: '+9198000${10000 + i}')];
      final p = SmsPlanner.plan(roster: roster(members), lastPositions: const {});
      expect(p.recipients.length, SafetyConstants.smsMaxRecipients);
      expect(p.capped, 40 - SafetyConstants.smsMaxRecipients);
    });

    test('T5 text budget: a two-part message with five parts left goes to two people', () {
      final members = [for (var i = 0; i < 6; i++) RosterMember(userId: 'u$i', role: 'PACK', phone: '+9198000${20000 + i}')];
      final p = SmsPlanner.plan(roster: roster(members), lastPositions: const {}, partsLeft: 5, partsPerMessage: 2);
      expect(p.recipients, hasLength(2));
    });

    test('T6 riders with no known position come after the ones nearby, in roster order', () {
      final p = SmsPlanner.plan(
        roster: roster([
          const RosterMember(userId: 'x', role: 'PACK', phone: '+919800000011'),
          const RosterMember(userId: 'y', role: 'PACK', phone: '+919800000012'),
          const RosterMember(userId: 'z', role: 'PACK', phone: '+919800000013'),
        ]),
        lastPositions: {'z': (12.98, 77.6)},
        me: me,
      );
      expect(p.recipients.map((r) => r.phone).toList(), ['+919800000013', '+919800000011', '+919800000012']);
    });

    test('T7 a member with an empty or junk number is skipped, not texted', () {
      final p = SmsPlanner.plan(roster: roster([const RosterMember(userId: 'a', role: 'LEAD', phone: ''), const RosterMember(userId: 'b', role: 'PACK', phone: 'abc12')]), lastPositions: const {});
      expect(p.recipients, isEmpty);
    });

    test('T8 I am not texted about my own SOS even if my roster entry is there', () {
      final p = SmsPlanner.plan(roster: roster([const RosterMember(userId: 'me', role: 'LEAD', phone: '+919800000099')]), lastPositions: const {}, selfUserId: 'me');
      expect(p.recipients, isEmpty);
    });
  });

  group('v3.64 what the SOS text says', () {
    test('T9 no GPS fix: says "location not known", never a pin at 0,0 in the sea', () {
      final t = SmsText.sos(name: 'Asha', auto: false, lat: 0, lng: 0, at: at);
      expect(t, contains('Location not known'));
      expect(t, isNot(contains('0.00000')));
    });

    test('T10 a crash detected automatically says "may have crashed" with coordinates as text', () {
      final t = SmsText.sos(name: 'Ravi', auto: true, lat: 13.37123, lng: 77.68456, at: at, liveLink: 'https://coroute.app/e/abcdefghijklmnopqrstuv');
      expect(t, contains('may have crashed'));
      expect(t, contains('13.37123'));
      expect(t, contains('77.68456'));
    });

    test('T11 a Devanagari name: more parts, but the coordinates and link are kept', () {
      final t = SmsText.sos(name: 'रमेश कुमार', auto: false, lat: 13.1, lng: 77.6, at: at, liveLink: 'https://coroute.app/e/abcdefghijklmnopqrstuv');
      expect(SmsText.parts(t), greaterThanOrEqualTo(2));
      expect(t, contains('13.10000'));
      expect(t, contains('/e/abcdefghijklmnopqrstuv'));
    });

    test('T12 highway corridor text carries the NHAI helpline 1033 and ERSS 112', () {
      final t = SmsText.sos(name: 'Kiran', auto: true, lat: 13.1, lng: 77.6, at: at, indianCorridor: true);
      expect(t, contains('NHAI: 1033'));
      expect(t, contains('ERSS: 112'));
    });

    test('T13 an empty name never prints a blank: "A rider needs help"', () {
      expect(SmsText.sos(name: '  ', auto: false, lat: 13.1, lng: 77.6, at: at), contains('A rider needs help'));
    });

    test('T14 a live link on http or with a bad token is refused (only https /e/<22 chars>)', () {
      expect(SmsText.liveLinkFor('http://coroute.app', 'abcdefghijklmnopqrstuv'), isNull);
      expect(SmsText.liveLinkFor('https://coroute.app/', 'short'), isNull);
      expect(SmsText.liveLinkFor('https://coroute.app/', 'abcdefghijklmnopqrstuv'), 'https://coroute.app/e/abcdefghijklmnopqrstuv');
    });
  });
}
