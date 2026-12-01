// v3.57.4 safety audit (S1: SOS pipeline and safety notifications). Pure logic only.
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/notify/safety_channel_check.dart';
import 'package:coroute_app/domain/notify/sos_push_twin.dart';
import 'package:coroute_app/domain/safety/cancelled_sos.dart';
import 'package:coroute_app/domain/safety/sms_plan.dart';
import 'package:coroute_app/domain/safety/sos_receipt_note.dart';

void main() {
  group('SOS cancelled before the server confirmed it', () {
    const t0 = 1800000000000;

    test('the cancel is remembered with its reason and found when the server shows the alert', () {
      final m = CancelledSosMemory();
      expect(m.reasonFor('usr_a-1', t0), isNull);
      m.remember('usr_a-1', 'FALSE_ALARM', t0);
      expect(m.reasonFor('usr_a-1', t0 + 5000), 'FALSE_ALARM');
      // "Help reached me" keeps its own reason.
      m.remember('usr_a-2', 'RESOLVED', t0 + 1000);
      expect(m.reasonFor('usr_a-2', t0 + 6000), 'RESOLVED');
      // A NEW SOS has a new clientId: it is never closed by an old cancel.
      expect(m.reasonFor('usr_a-3', t0 + 6000), isNull);
      expect(m.reasonFor('', t0), isNull);
      expect(m.reasonFor(null, t0), isNull);
      expect(m.forget('usr_a-1'), isTrue);
      expect(m.reasonFor('usr_a-1', t0 + 7000), isNull);
    });

    test('it survives an app restart (encode / decode), expires after a day and stays small', () {
      final m = CancelledSosMemory();
      m.remember('c1', 'FALSE_ALARM', t0);
      final restored = CancelledSosMemory()..decode(m.encode(), t0 + 60000);
      expect(restored.reasonFor('c1', t0 + 60000), 'FALSE_ALARM');
      expect(restored.reasonFor('c1', t0 + 25 * 3600 * 1000), isNull, reason: 'older than a day');
      final late = CancelledSosMemory()..decode(m.encode(), t0 + 25 * 3600 * 1000);
      expect(late.isEmpty, isTrue);
      final small = CancelledSosMemory(maxEntries: 3);
      for (var i = 0; i < 10; i++) {
        small.remember('c$i', 'FALSE_ALARM', t0 + i);
      }
      expect(small.length, 3);
      expect(small.reasonFor('c9', t0 + 20), 'FALSE_ALARM');
      expect(small.reasonFor('c0', t0 + 20), isNull);
      // Broken storage never throws and never invents a cancel.
      for (final raw in ['', 'x', '[]', '{"a":1}', '{"a":{"r":5,"at":"x"}}']) {
        final b = CancelledSosMemory()..decode(raw, t0);
        expect(b.isEmpty, isTrue, reason: raw);
      }
      // An empty reason is stored as a false alarm (never an empty wire value).
      final e = CancelledSosMemory()..remember('c', '', t0);
      expect(e.reasonFor('c', t0), 'FALSE_ALARM');
    });
  });

  group('who has my SOS (delivery receipts)', () {
    SosReceiptNote? note({int others = 4, int? seen, int? total, int responders = 0, int since = 1000, bool supported = true}) =>
        SosReceiptNote.of(supported: supported, others: others, seen: seen, total: total, responders: responders, sinceDeliveredMs: since);

    test('counts are shown honestly', () {
      expect(note(seen: 2, total: 4)!.text, 'Alarm reached 2 of 4 riders.');
      expect(note(seen: 4, total: 4)!.text, 'Alarm reached all 4 riders.');
      expect(note(others: 1, seen: 1, total: 1)!.text, 'Alarm reached all 1 rider.');
      // An answer ("I'm going") proves the rider knows, even before the phone's receipt arrived.
      expect(note(seen: 0, total: 4, responders: 1)!.text, 'Alarm reached 1 of 4 riders.');
      // Never more than the riders there are.
      expect(note(seen: 9, total: 4)!.text, 'Alarm reached all 4 riders.');
      expect(note(seen: 1, total: 4)!.urgent, isFalse);
    });

    test('nobody confirmed: waiting first, then an urgent call-for-help line after 45 s', () {
      final waiting = note(since: 20000)!;
      expect(waiting.urgent, isFalse);
      expect(waiting.text, contains('Waiting'));
      final none = note(since: 45000)!;
      expect(none.urgent, isTrue);
      expect(none.text, contains('Call 112'));
      expect(none.speech, isNotNull);
      // One confirmation at any time removes the warning.
      expect(note(seen: 1, total: 4, since: 300000)!.urgent, isFalse);
    });

    test('nothing is claimed when the gateway cannot count, or I ride alone', () {
      expect(note(supported: false, seen: 2, total: 4), isNull);
      expect(note(others: 0), isNull);
    });
  });

  group('emergency text: a position older than the SOS says so', () {
    final at = DateTime(2026, 11, 22, 14, 30);

    test('fresh or unknown: unchanged text', () {
      expect(SmsText.positionAgeNote(at: at, fixAt: null), '');
      expect(SmsText.positionAgeNote(at: at, fixAt: at.subtract(const Duration(minutes: 2, seconds: 59))), '');
      final a = SmsText.sos(name: 'Kiran', auto: false, lat: 17.4, lng: 78.4, at: at);
      final b = SmsText.sos(name: 'Kiran', auto: false, lat: 17.4, lng: 78.4, at: at, fixAt: at.subtract(const Duration(seconds: 20)));
      expect(b, a);
    });

    test('3 minutes or more: "Position from HH:MM." (with the date across midnight), in every text form', () {
      expect(SmsText.positionAgeNote(at: at, fixAt: DateTime(2026, 11, 22, 14, 2)), ' Position from 14:02.');
      expect(SmsText.positionAgeNote(at: DateTime(2026, 11, 23, 0, 10), fixAt: DateTime(2026, 11, 22, 23, 40)), ' Position from 22/11 23:40.');
      final fixAt = DateTime(2026, 11, 22, 14, 2);
      final plain = SmsText.sos(name: 'Kiran', auto: false, lat: 17.4, lng: 78.4, at: at, fixAt: fixAt);
      expect(plain, contains('Position from 14:02.'));
      expect(plain, contains('needs help (14:30)'));
      final live = SmsText.sos(name: 'Kiran', auto: true, lat: 17.4, lng: 78.4, at: at, fixAt: fixAt, liveLink: 'https://x.test/l/abc');
      expect(live, contains('Position from 14:02.'));
      final india = SmsText.sos(name: 'Kiran', auto: false, lat: 17.4, lng: 78.4, at: at, fixAt: fixAt, indianCorridor: true);
      expect(india, contains('Position from 14:02.'));
      // No position at all: nothing about its age (the text already says "Location not known yet").
      final none = SmsText.sos(name: 'Kiran', auto: false, lat: 0, lng: 0, at: at, fixAt: fixAt);
      expect(none, isNot(contains('Position from')));
      expect(none, contains('Location not known yet'));
    });
  });

  group('the push copy of an alarm the app already shows', () {
    test('same id as the native side (Java String.hashCode)', () {
      expect(SosPushTwin.javaStringHash(''), 0);
      expect(SosPushTwin.javaStringHash('a'), 97);
      expect(SosPushTwin.javaStringHash('ab'), 3105);
      expect(SosPushTwin.javaStringHash('hello'), 99162322);
      // A value that overflows 32 bits in Java ("polygenelubricants".hashCode() == Integer.MIN_VALUE).
      expect(SosPushTwin.javaStringHash('polygenelubricants'), -2147483648);
      expect(SosPushTwin.notificationId(alertId: 'polygenelubricants') >= 0, isTrue);
      expect(SosPushTwin.notificationId(alertId: 'SOS-1'), SosPushTwin.javaStringHash('GROUP_SOS|SOS-1') & 0x7fffffff);
      expect(SosPushTwin.notificationId(alertId: '', groupId: 'GRP-1'), SosPushTwin.javaStringHash('GROUP_SOS|GRP-1') & 0x7fffffff);
    });

    test('removed only for a raise the app is already alarming for', () {
      expect(SosPushTwin.coveredInApp(type: 'GROUP_SOS', alertId: 'SOS-1', openAlertIds: const ['SOS-1']), isTrue);
      expect(SosPushTwin.coveredInApp(type: 'GROUP_SOS', alertId: 'SOS-2', openAlertIds: const ['SOS-1']), isFalse, reason: 'the app does not have it: the push is the alarm');
      expect(SosPushTwin.coveredInApp(type: 'GROUP_SOS_RESOLVED', alertId: 'SOS-1', openAlertIds: const ['SOS-1']), isFalse);
      expect(SosPushTwin.coveredInApp(type: 'GROUP_SOS', alertId: null, openAlertIds: const ['SOS-1']), isFalse);
    });
  });

  group('a safety notification channel muted in Android settings', () {
    test('ok when high, missing channels are fine', () {
      expect(SafetyChannelCheck.of(const {'coroute_sos_v2': 4, 'coroute_alerts': 4}).ok, isTrue);
      expect(SafetyChannelCheck.of(const {}).ok, isTrue);
      expect(SafetyChannelCheck.of(const {'coroute_news': 0}).ok, isTrue, reason: 'only safety channels matter');
      expect(SafetyChannelCheck.of(const {'coroute_sos_v2': 3}).ok, isTrue, reason: 'default importance still sounds');
    });

    test('blocked or silent is reported with the channel names', () {
      final blocked = SafetyChannelCheck.of(const {'coroute_sos_v2': 0, 'coroute_alerts': 4});
      expect(blocked.state, SafetyChannelState.blocked);
      expect(blocked.channels, ['SOS alerts']);
      expect(blocked.detail, contains('SOS alerts is turned off'));
      final silent = SafetyChannelCheck.of(const {'coroute_sos_v2': 2, 'coroute_alerts': 1});
      expect(silent.state, SafetyChannelState.silenced);
      expect(silent.channels, ['SOS alerts', 'Group alerts']);
      expect(silent.detail, contains('are set to silent'));
      final both = SafetyChannelCheck.of(const {'coroute_sos_v2': 2, 'coroute_alerts': 0});
      expect(both.state, SafetyChannelState.blocked);
      expect(both.channels, ['Group alerts', 'SOS alerts']);
    });

    test('commute arrivedSafely message uses plain words', () {
      expect(SmsText.arrivedSafely(name: 'Santhosh', place: 'Office'), 'Santhosh reached Office safely (via CoRoute).');
      expect(SmsText.arrivedSafely(name: '', place: ''), 'I reached my destination safely (via CoRoute).');
    });
  });
}
