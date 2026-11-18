/// v3.64 Focus mode: a MANUAL switch. While on, other apps' notifications are silent (no sound, no
/// vibration, no heads-up); calls still ring, alarms (CoRoute's SOS / crash lines) and media (music,
/// spoken guidance) still play. It turns itself off at ride end, sign-out and app exit, and a
/// leftover from a kill or crash is put back at the next start, so the phone is never left silenced.
///
/// Pure decisions only (unit tested in test/focus_mode_machine_364_test.dart). The native side
/// (FocusModeChannel.kt) applies them and stores the rider's previous Do Not Disturb state.
library;

enum FocusPhase { off, awaitingAccess, on }

/// What the service must do next.
enum FocusCommand {
  none,

  /// Ask the native side to switch Do Not Disturb to "priority only" (saving the old state).
  enable,

  /// Put the rider's previous Do Not Disturb state back.
  disable,

  /// Explain, then open the system "Do Not Disturb access" screen.
  askAccess,

  /// Not available on this phone (no notification manager / not Android).
  unsupported,

  /// A previous session left focus on (kill / crash): put the rider's state back.
  restoreLeftover,
}

enum FocusOffReason { user, rideEnded, signOut, appExit }

class FocusModeMachine {
  FocusPhase _phase = FocusPhase.off;
  FocusPhase get phase => _phase;
  bool get isOn => _phase == FocusPhase.on;

  /// The rider flipped the switch.
  FocusCommand toggle(bool wantOn, {required bool supported, required bool access}) {
    if (wantOn) {
      if (!supported) {
        _phase = FocusPhase.off;
        return FocusCommand.unsupported;
      }
      if (_phase == FocusPhase.on) return FocusCommand.none;
      if (access) {
        _phase = FocusPhase.on;
        return FocusCommand.enable;
      }
      _phase = FocusPhase.awaitingAccess;
      return FocusCommand.askAccess;
    }
    return autoOff(FocusOffReason.user);
  }

  /// Back from the system settings (app resumed): access may have been granted.
  FocusCommand accessChecked(bool access) {
    if (_phase != FocusPhase.awaitingAccess) return FocusCommand.none;
    if (access) {
      _phase = FocusPhase.on;
      return FocusCommand.enable;
    }
    _phase = FocusPhase.off; // the rider came back without granting it: the switch shows off
    return FocusCommand.none;
  }

  /// The native side could not switch (access revoked meanwhile, OEM refusal).
  void enableFailed() => _phase = FocusPhase.off;

  /// Ride end, sign-out, app exit, or the rider's own "off".
  FocusCommand autoOff(FocusOffReason reason) {
    final was = _phase;
    _phase = FocusPhase.off;
    return was == FocusPhase.on ? FocusCommand.disable : FocusCommand.none;
  }

  /// A ride state change: on -> off of the ride turns focus off. Starting a ride never turns it on.
  FocusCommand rideChanged({required bool wasRiding, required bool riding}) =>
      wasRiding && !riding ? autoOff(FocusOffReason.rideEnded) : FocusCommand.none;

  /// App start: the native side says whether focus was left on by a previous process.
  static FocusCommand onStartup({required bool leftover}) => leftover ? FocusCommand.restoreLeftover : FocusCommand.none;
}
