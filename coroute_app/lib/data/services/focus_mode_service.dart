import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../domain/focus/focus_mode_machine.dart';
import 'auth_service.dart';
import 'convoy_service.dart';

/// v3.64 Focus mode (manual switch on the cockpit map and in Settings). See [FocusModeMachine] for the
/// rules and FocusModeChannel.kt for what the phone does. Turns itself off at ride end, sign-out and
/// app exit; a leftover from a killed app is put back at the next start.
class FocusModeService extends ChangeNotifier with WidgetsBindingObserver {
  FocusModeService._({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('coroute/focus_mode');
  static final FocusModeService instance = FocusModeService._();

  @visibleForTesting
  factory FocusModeService.forTest(MethodChannel channel) => FocusModeService._(channel: channel);

  final MethodChannel _ch;
  final FocusModeMachine _m = FocusModeMachine();
  bool _started = false;
  bool _supported = defaultTargetPlatform == TargetPlatform.android;
  bool _wasRiding = false;
  ConvoyService? _convoys;
  AuthService? _auth;
  bool _wasSignedIn = false;

  bool get on => _m.isOn;
  bool get waitingForAccess => _m.phase == FocusPhase.awaitingAccess;
  bool get supported => _supported;

  /// Once per process: restores a leftover, then follows the ride and the sign-in.
  Future<void> start({ConvoyService? convoys, AuthService? auth}) async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _convoys = convoys?..addListener(_onConvoys);
    _wasRiding = convoys?.activeConvoy != null;
    _auth = auth?..addListener(_onAuth);
    _wasSignedIn = auth?.isAuthenticated ?? false;
    final st = await _status();
    _supported = st['supported'] == true && defaultTargetPlatform == TargetPlatform.android;
    if (FocusModeMachine.onStartup(leftover: st['active'] == true) == FocusCommand.restoreLeftover) {
      await _invoke('restoreLeftover');
    }
  }

  Future<Map<String, dynamic>> _status() async {
    if (defaultTargetPlatform != TargetPlatform.android) return const {'supported': false};
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('status');
      return r ?? const {};
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> _invoke(String method) async {
    try {
      return await _ch.invokeMapMethod<String, dynamic>(method) ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// The rider flipped the switch. Returns the command taken so the UI can explain
  /// ([FocusCommand.askAccess]: show the explanation, then [openAccessSettings]).
  Future<FocusCommand> setOn(bool wantOn) async {
    final st = await _status();
    if (st.isNotEmpty) _supported = st['supported'] == true;
    final cmd = _m.toggle(wantOn, supported: _supported, access: st['access'] == true);
    await _apply(cmd);
    notifyListeners();
    return cmd;
  }

  Future<void> openAccessSettings() async {
    await _invoke('openAccessSettings');
  }

  /// The rider declined the explanation: nothing pending.
  void cancelAccessRequest() {
    _m.autoOff(FocusOffReason.user);
    notifyListeners();
  }

  Future<void> autoOff(FocusOffReason reason) async {
    final cmd = _m.autoOff(reason);
    await _apply(cmd);
    notifyListeners();
  }

  Future<void> _apply(FocusCommand cmd) async {
    switch (cmd) {
      case FocusCommand.enable:
        final r = await _invoke('enable');
        if (r['ok'] != true) _m.enableFailed();
      case FocusCommand.disable:
        await _invoke('disable');
      case FocusCommand.restoreLeftover:
        await _invoke('restoreLeftover');
      case FocusCommand.none || FocusCommand.askAccess || FocusCommand.unsupported:
        break;
    }
  }

  void _onConvoys() {
    final riding = _convoys?.activeConvoy != null;
    final cmd = _m.rideChanged(wasRiding: _wasRiding, riding: riding);
    _wasRiding = riding;
    if (cmd != FocusCommand.none) _apply(cmd).then((_) => notifyListeners()).ignore();
  }

  void _onAuth() {
    final signedIn = _auth?.isAuthenticated ?? false;
    if (_wasSignedIn && !signedIn) autoOff(FocusOffReason.signOut).ignore();
    _wasSignedIn = signedIn;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && waitingForAccess) {
      // Back from the system "Do Not Disturb access" screen.
      _status().then((st) async {
        final cmd = _m.accessChecked(st['access'] == true);
        await _apply(cmd);
        notifyListeners();
      }).ignore();
    } else if (state == AppLifecycleState.detached) {
      // The app is closing: focus never outlives it (the native side also restores on engine teardown).
      autoOff(FocusOffReason.appExit).ignore();
    }
  }
}
