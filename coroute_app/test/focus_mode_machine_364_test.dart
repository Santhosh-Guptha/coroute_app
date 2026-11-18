import 'package:coroute_app/domain/focus/focus_mode_machine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FocusModeMachine (v3.64 manual focus mode)', () {
    test('on with access enables; off disables', () {
      final m = FocusModeMachine();
      expect(m.toggle(true, supported: true, access: true), FocusCommand.enable);
      expect(m.isOn, isTrue);
      expect(m.toggle(true, supported: true, access: true), FocusCommand.none, reason: 'already on');
      expect(m.toggle(false, supported: true, access: true), FocusCommand.disable);
      expect(m.isOn, isFalse);
      expect(m.toggle(false, supported: true, access: true), FocusCommand.none);
    });

    test('without access: ask, then enable only when granted', () {
      final m = FocusModeMachine();
      expect(m.toggle(true, supported: true, access: false), FocusCommand.askAccess);
      expect(m.phase, FocusPhase.awaitingAccess);
      expect(m.accessChecked(true), FocusCommand.enable);
      expect(m.isOn, isTrue);
    });

    test('back from settings without access: stays off, nothing changed', () {
      final m = FocusModeMachine();
      m.toggle(true, supported: true, access: false);
      expect(m.accessChecked(false), FocusCommand.none);
      expect(m.phase, FocusPhase.off);
      expect(m.accessChecked(true), FocusCommand.none, reason: 'no pending request any more');
    });

    test('unsupported phone never enables', () {
      final m = FocusModeMachine();
      expect(m.toggle(true, supported: false, access: true), FocusCommand.unsupported);
      expect(m.isOn, isFalse);
    });

    test('auto-off at ride end, sign-out and app exit; starting a ride never turns it on', () {
      for (final r in [FocusOffReason.rideEnded, FocusOffReason.signOut, FocusOffReason.appExit]) {
        final m = FocusModeMachine()..toggle(true, supported: true, access: true);
        expect(m.autoOff(r), FocusCommand.disable, reason: r.name);
        expect(m.isOn, isFalse);
        expect(m.autoOff(r), FocusCommand.none, reason: 'only once');
      }
      final m = FocusModeMachine();
      expect(m.rideChanged(wasRiding: false, riding: true), FocusCommand.none);
      expect(m.isOn, isFalse);
      m.toggle(true, supported: true, access: true);
      expect(m.rideChanged(wasRiding: true, riding: true), FocusCommand.none);
      expect(m.rideChanged(wasRiding: true, riding: false), FocusCommand.disable);
    });

    test('ride end while waiting for access cancels the request', () {
      final m = FocusModeMachine()..toggle(true, supported: true, access: false);
      expect(m.rideChanged(wasRiding: true, riding: false), FocusCommand.none);
      expect(m.accessChecked(true), FocusCommand.none, reason: 'never enabled after the ride ended');
    });

    test('a failed enable shows off', () {
      final m = FocusModeMachine()..toggle(true, supported: true, access: true);
      m.enableFailed();
      expect(m.isOn, isFalse);
      expect(m.autoOff(FocusOffReason.rideEnded), FocusCommand.none);
    });

    test('a leftover from a killed app is restored at start', () {
      expect(FocusModeMachine.onStartup(leftover: true), FocusCommand.restoreLeftover);
      expect(FocusModeMachine.onStartup(leftover: false), FocusCommand.none);
    });
  });
}
