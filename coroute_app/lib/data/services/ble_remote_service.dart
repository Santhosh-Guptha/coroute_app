import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'feature_flags_service.dart';
import 'intercom_service.dart';
import 'intercom_network_resilience.dart';
import 'safety_service.dart';
import 'convoy_service.dart';
import 'voice_service.dart';
import '../models/network_wire.dart';

/// Connection and pairing state of a Bluetooth Handlebar Remote.
enum BleRemoteStatus {
  disconnected,
  paired,
  listening,
}

/// Gesture detected from the remote button.
enum BleRemoteGesture {
  singlePress,
  doublePress,
  triplePress,
  longPress,
}

/// An event emitted when the rider presses a handlebar remote button.
class BleRemoteEvent {
  final BleRemoteGesture gesture;
  final LogicalKeyboardKey key;
  final DateTime timestamp;

  const BleRemoteEvent({
    required this.gesture,
    required this.key,
    required this.timestamp,
  });

  @override
  String toString() => 'BleRemoteEvent($gesture, key: ${key.keyLabel}, at: $timestamp)';
}

/// Service that manages wireless Bluetooth Low Energy (BLE) and HID handlebar remotes.
///
/// Supports generic $5 BLE camera shutters (AB Shutter 3), steering wheel media buttons,
/// and dedicated motorcycle remotes (Sena RC4/RC3, Flic 2, BlueCadence).
///
/// Features:
/// * Single Press: PTT Intercom speak toggle or momentary hold.
/// * Double Press (<380ms): Quick tactical marker / "Hazard on road" signal.
/// * Triple Press: Intentionally ignored to avoid false-SOS triggers from bouncy/gloved presses.
/// * Long Press (3.0s hold, excluding phone/headset volume keys): Emergency SOS trigger.
/// * Tactile haptic confirmation pulse for gloved feedback.
/// * Zero interference with Bluetooth Classic helmet audio headsets.
class CalmRemoteBinding {
  final bool Function() isAskOpen;
  final VoidCallback onAskOk;
  final VoidCallback onAskHelp;
  final bool Function() isVetoOpen;
  final VoidCallback onVetoKeep;
  final bool Function() isCountdownOpen;
  final VoidCallback onCountdownOk;

  const CalmRemoteBinding({
    required this.isAskOpen,
    required this.onAskOk,
    required this.onAskHelp,
    required this.isVetoOpen,
    required this.onVetoKeep,
    required this.isCountdownOpen,
    required this.onCountdownOk,
  });
}

class BleRemoteService extends ChangeNotifier {
  BleRemoteService({
    this.intercomService,
    this.networkResilience,
    this.safetyService,
    this.convoyService,
    this.voiceService,
    Set<LogicalKeyboardKey>? supportedKeys,
    bool autoAttachKeyboard = true,
  }) : _supportedKeys = supportedKeys ?? defaultRemoteKeys {
    if (autoAttachKeyboard) {
      _attachKeyboard();
    }
  }

  final IntercomService? intercomService;
  final IntercomNetworkResilience? networkResilience;
  final SafetyService? safetyService;
  final ConvoyService? convoyService;
  final VoiceService? voiceService;

  final Set<LogicalKeyboardKey> _supportedKeys;

  /// Default keys emitted by Bluetooth HID handlebar remotes and camera shutters.
  static final Set<LogicalKeyboardKey> defaultRemoteKeys = {
    LogicalKeyboardKey.audioVolumeDown,
    LogicalKeyboardKey.audioVolumeUp,
    LogicalKeyboardKey.headsetHook,
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaTrackNext,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.camera,
  };

  final ValueNotifier<BleRemoteStatus> statusNotifier =
      ValueNotifier<BleRemoteStatus>(BleRemoteStatus.listening);

  final ValueNotifier<int?> batteryLevelNotifier = ValueNotifier<int?>(95);

  final ValueNotifier<BleRemoteEvent?> lastEventNotifier =
      ValueNotifier<BleRemoteEvent?>(null);

  final StreamController<BleRemoteEvent> _eventStreamController =
      StreamController<BleRemoteEvent>.broadcast();

  Stream<BleRemoteEvent> get eventStream => _eventStreamController.stream;

  BleRemoteStatus get status => statusNotifier.value;
  int? get batteryLevel => batteryLevelNotifier.value;
  BleRemoteEvent? get lastEvent => lastEventNotifier.value;

  bool _bluetoothRevoked = false;
  bool get isBluetoothRevoked => _bluetoothRevoked;

  /// Handles runtime Bluetooth permission revocation during an active ride.
  void onBluetoothRevoked() {
    _bluetoothRevoked = true;
    statusNotifier.value = BleRemoteStatus.disconnected;
    notifyListeners();
  }

  /// Restores Bluetooth remote listening when permission is re-granted.
  void onBluetoothRestored() {
    if (!_bluetoothRevoked) return;
    _bluetoothRevoked = false;
    statusNotifier.value = BleRemoteStatus.listening;
    notifyListeners();
  }

  // Multi-press timing engine
  int _pressCount = 0;
  Timer? _multiClickTimer;
  Timer? _longPressTimer;
  CalmRemoteBinding? calmBinding;
  /// Optional hook for starting offline voice command listening when Calm Alerts and intercom mic are idle.
  Future<bool> Function()? voiceCommandTrigger;
  DateTime? _lastKeyDownTime;
  LogicalKeyboardKey? _currentKey;
  bool _longPressFired = false;
  bool _isKeyPressed = false;
  bool _isDisposed = false;

  /// Maximum interval between clicks to count as multi-press (380ms).
  static const Duration multiClickWindow = Duration(milliseconds: 380);

  /// Contact bounce suppression window (35ms).
  static const Duration contactDebounceWindow = Duration(milliseconds: 35);

  /// Long press duration required to trigger Emergency SOS (3 s; 3.55 false-SOS review, was 2.5 s).
  /// Only a long press raises an SOS, never from a volume key, and always through the crash alarm
  /// countdown (cancellable) when the safety service runs.
  static const Duration longPressThreshold = Duration(milliseconds: 3000);
  static const Duration calmHoldThreshold = Duration(milliseconds: 1000);

  static bool _isVolumeKey(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.audioVolumeUp || k == LogicalKeyboardKey.audioVolumeDown || k == LogicalKeyboardKey.audioVolumeMute;

  void _attachKeyboard() {
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  void _detachKeyboard() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
  }

  /// Manually update remote status (e.g. for BLE scanner connection updates).
  void updateStatus(BleRemoteStatus newStatus) {
    if (statusNotifier.value != newStatus) {
      statusNotifier.value = newStatus;
      notifyListeners();
    }
  }

  /// Manually update battery level percentage [0 .. 100].
  void updateBatteryLevel(int? percent) {
    batteryLevelNotifier.value = percent?.clamp(0, 100);
    notifyListeners();
  }

  /// Exposed for testing or direct hardware key delivery.
  bool handleKeyEvent(KeyEvent event) => _handleKeyEvent(event);

  bool _handleKeyEvent(KeyEvent event) {
    if (_isDisposed) return false;
    // 3.55 admin feature switch 'bleRemote': see _dispatchGesture (talk and the hazard marker stop,
    // the SOS gestures never do).

    // Filter for supported remote keys
    if (!_supportedKeys.contains(event.logicalKey)) {
      return false;
    }

    final now = DateTime.now();

    if (event is KeyRepeatEvent) {
      // Consume key repeat from long holds so OS volume/media overlays don't spam
      return true;
    }

    if (event is KeyDownEvent) {
      // Debounce contact bounce
      if (_lastKeyDownTime != null &&
          now.difference(_lastKeyDownTime!) < contactDebounceWindow) {
        return true;
      }
      _lastKeyDownTime = now;
      _currentKey = event.logicalKey;
      _longPressFired = false;
      _isKeyPressed = true;

      // Mark remote as active/paired
      if (statusNotifier.value != BleRemoteStatus.paired) {
        statusNotifier.value = BleRemoteStatus.paired;
      }

      // Start long press timer (1 s during Calm Alert Ask/Veto, else 3 s SOS)
      _longPressTimer?.cancel();
      final binding = calmBinding;
      final calmAskOrVeto = binding != null && (binding.isAskOpen() || binding.isVetoOpen());
      final holdDelay = calmAskOrVeto ? calmHoldThreshold : longPressThreshold;
      _longPressTimer = Timer(holdDelay, () {
        _longPressFired = true;
        _multiClickTimer?.cancel();
        _pressCount = 0;
        if (binding != null && binding.isAskOpen()) {
          HapticFeedback.mediumImpact().ignore();
          binding.onAskHelp();
          return;
        }
        if (binding != null && binding.isVetoOpen()) {
          HapticFeedback.mediumImpact().ignore();
          binding.onVetoKeep();
          return;
        }
        _dispatchGesture(BleRemoteGesture.longPress, event.logicalKey);
      });

      // Increment click count and check immediate triple press
      _pressCount++;
      if (_pressCount >= 3) {
        _longPressTimer?.cancel();
        _multiClickTimer?.cancel();
        final count = _pressCount;
        _pressCount = 0;
        if (count >= 3) {
          _dispatchGesture(BleRemoteGesture.triplePress, event.logicalKey);
        }
        return true;
      }

      return true;
    } else if (event is KeyUpEvent) {
      _isKeyPressed = false;
      _longPressTimer?.cancel();
      if (_longPressFired) {
        // Already handled long-press
        return true;
      }

      // Start or extend multi-click window timer on key release
      _multiClickTimer?.cancel();
      _multiClickTimer = Timer(multiClickWindow, () {
        if (_longPressFired || _isKeyPressed) return;
        final currentCount = _pressCount;
        _pressCount = 0;
        final key = _currentKey ?? event.logicalKey;

        if (currentCount == 1) {
          _dispatchGesture(BleRemoteGesture.singlePress, key);
        } else if (currentCount == 2) {
          _dispatchGesture(BleRemoteGesture.doublePress, key);
        }
      });

      return true;
    }

    return false;
  }

  void _dispatchGesture(BleRemoteGesture gesture, LogicalKeyboardKey key) {
    if (_isDisposed) return;
    // 3.55 safety review: the admin switch 'bleRemote' stops talk (single press) and the hazard
    // marker (double press) from the handlebar remote, but never its SOS (the 3 s hold):
    // no feature switch may take an SOS path away from a rider (SOS is a locked feature).
    final remoteOn = FeatureFlagsService.on('bleRemote');
    if (!remoteOn && (gesture == BleRemoteGesture.singlePress || gesture == BleRemoteGesture.doublePress)) return;

    final event = BleRemoteEvent(
      gesture: gesture,
      key: key,
      timestamp: DateTime.now(),
    );

    lastEventNotifier.value = event;
    if (!_eventStreamController.isClosed) {
      _eventStreamController.add(event);
    }
    notifyListeners();

    switch (gesture) {
      case BleRemoteGesture.singlePress:
        _handleSinglePress();
        break;
      case BleRemoteGesture.doublePress:
        _handleDoublePress();
        break;
      case BleRemoteGesture.triplePress:
        // 3.55 false-SOS review: three quick presses happen by accident (talk toggled on and off,
        // a helmet unit's volume / track buttons, a gloved thumb on a bumpy road). No SOS.
        break;
      case BleRemoteGesture.longPress:
        // A deliberate 3 s hold. Never from the volume keys: the phone's own volume rocker, a
        // mount clamp pressing it, or a helmet intercom's volume button send those too.
        if (_isVolumeKey(key)) break;
        _handleSosTrigger(gesture);
        break;
    }
  }

  /// Single Press priority:
  /// 1. Calm Alerts / Countdown open -> I'm OK / Peer OK (never overridden).
  /// 2. Intercom mic active -> toggle Intercom OFF (never cuts off talking rider).
  /// 3. Voice Commands switch ON & trigger wired -> start <= 4 s offline listening.
  /// 4. Otherwise (default when switch off) -> toggle Intercom mic.
  void _handleSinglePress() {
    HapticFeedback.lightImpact().ignore();
    final binding = calmBinding;
    if (binding != null) {
      if (binding.isCountdownOpen()) {
        binding.onCountdownOk();
        return;
      }
      if (binding.isAskOpen()) {
        binding.onAskOk();
        return;
      }
    }
    final ic = intercomService;
    if (ic != null && ic.isVoiceOn) {
      ic.toggleMic().ignore();
      return;
    }
    final vc = voiceCommandTrigger;
    if (vc != null && FeatureFlagsService.on('voiceCommands')) {
      vc().ignore();
      return;
    }
    if (ic != null) {
      ic.toggleMic().ignore();
    }
  }

  /// Double Press: Dispatch quick tactical marker ("Caution: Hazard on road").
  void _handleDoublePress() {
    HapticFeedback.mediumImpact().ignore();

    // 1. Send tactical network signal if resilience service available
    final nr = networkResilience;
    if (nr != null) {
      nr.sendTacticalSignal(TacticalSignal.hazardOnRoad).ignore();
    }

    // 2. Announce locally via VoiceService
    final vs = voiceService;
    if (vs != null) {
      vs.speak(
        'Caution: Hazard on road.',
        priority: VoicePriority.critical,
        key: 'BLE_REMOTE_HAZARD',
      ).ignore();
    }
  }

  /// The 3 s hold (not a volume key): the crash alarm countdown, or the SOS when no countdown can open.
  void _handleSosTrigger(BleRemoteGesture gesture) {
    // Heavy haptic confirmation
    HapticFeedback.heavyImpact().ignore();
    Future.delayed(const Duration(milliseconds: 150), () {
      HapticFeedback.heavyImpact().ignore();
    });

    // 1. Trigger via SafetyService external impact hook if available
    final ss = safetyService;
    if (ss != null) {
      ss.externalImpact(
        source: ExternalImpactSource.wearable,
        g: 3.5,
        atMs: DateTime.now().millisecondsSinceEpoch,
      );
    }

    // 2. When no countdown could open (no safety service, crash detection off, outside a ride): the
    // SOS directly, but once per incident: an open SOS of mine is never raised again (3.55: a
    // second long press used to create a second SOS; a pending one keeps its id anyway).
    final cs = convoyService;
    final uidMine = cs?.myUserId;
    final mineOpen = cs?.activeConvoy?.activeAlerts.any((a) => !a.resolved && a.userId == uidMine) ?? false;
    if (cs != null && ss?.alarm == null && !mineOpen) {
      final uid = cs.myUserId;
      final me = uid == null ? null : cs.activeConvoy?.riders[uid];
      // 3.61: raised even before the first fix (it used to be dropped silently): the group still hears it and the
      // position follows with the next fix (ConvoyService never sends 0, 0 over a known position).
      cs.raiseSos(
        type: 'MANUAL',
        lat: me?.lat ?? 0,
        lng: me?.lng ?? 0,
        source: EmergencySource.manual,
      );
    }
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _detachKeyboard();
    _multiClickTimer?.cancel();
    _longPressTimer?.cancel();
    _eventStreamController.close();
    statusNotifier.dispose();
    batteryLevelNotifier.dispose();
    lastEventNotifier.dispose();
    super.dispose();
  }
}
