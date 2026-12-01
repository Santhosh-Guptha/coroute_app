import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../domain/voice/helmet_voice_hotword.dart';
import 'convoy_service.dart';
import 'intercom_service.dart';
import 'safety_service.dart';
import 'voice_command_service.dart';
import 'voice_service.dart';

/// Hands-free helmet intercom hotwords coordinator rebuilt over [VoiceCommandService].
///
/// Safety fix (v3.58.3): "emergency" / "help me" / "need help" no longer trigger an instant SOS.
/// "Help help help" and "CoRoute SOS" enter a cancellable 5 s spoken countdown before sending a
/// MANUAL SOS.
class HelmetVoiceService extends ChangeNotifier {
  final ConvoyService convoyService;
  final SafetyService? safetyService;
  final IntercomService? intercomService;
  final VoiceService? voiceService;
  final VoiceCommandService? commandService;

  bool _isListening = false;
  bool _enabled = true;
  HotwordMatch? _lastMatch;
  String _lastSpoken = '';
  Timer? _sosCountdownTimer;

  final StreamController<HotwordMatch> _matchStream = StreamController<HotwordMatch>.broadcast();

  HelmetVoiceService({
    required this.convoyService,
    this.safetyService,
    this.intercomService,
    this.voiceService,
    this.commandService,
  });

  bool get isListening => _isListening || commandService?.phase == VoiceCommandPhase.listening;
  bool get isEnabled => _enabled;
  HotwordMatch? get lastMatch => _lastMatch;
  String get lastSpoken => _lastSpoken;
  Stream<HotwordMatch> get onHotwordTriggered => _matchStream.stream;
  bool get isSosCountdownActive => _sosCountdownTimer?.isActive == true;

  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!_enabled && _isListening) {
      stopListening();
    }
    notifyListeners();
  }

  void startListening() {
    if (!_enabled || _isListening) return;
    _isListening = true;
    commandService?.startListening().ignore();
    notifyListeners();
  }

  void stopListening() {
    if (!_isListening) return;
    _isListening = false;
    commandService?.stopListening().ignore();
    notifyListeners();
  }

  void cancelSosCountdown() {
    _sosCountdownTimer?.cancel();
    _sosCountdownTimer = null;
    commandService?.cancelVoiceSos();
    notifyListeners();
  }

  /// Ingests transcribed speech from helmet microphone or speech recognizer.
  Future<HotwordMatch?> processSpeech(String rawSpeech) async {
    if (!_enabled) return null;
    _lastSpoken = rawSpeech;
    notifyListeners();

    final match = HelmetVoiceMatcher.match(rawSpeech);
    if (match == null) {
      await commandService?.processTranscript(rawSpeech);
      return null;
    }

    _lastMatch = match;
    if (!_matchStream.isClosed) _matchStream.add(match);
    notifyListeners();

    if (commandService != null) {
      await commandService!.processTranscript(rawSpeech);
      return match;
    }

    await _executeAction(match);
    return match;
  }

  Future<void> _executeAction(HotwordMatch match) async {
    switch (match.hotword) {
      case HelmetVoiceHotword.imOk:
        if (_sosCountdownTimer?.isActive == true) {
          cancelSosCountdown();
          await _speak('SOS cancelled.', priority: VoicePriority.critical);
          return;
        }
        safetyService?.alarmImOk();
        await _speak(match.confirmationSpeech, priority: VoicePriority.critical);
        break;

      case HelmetVoiceHotword.silenceSiren:
        safetyService?.silenceSiren();
        await _speak(match.confirmationSpeech, priority: VoicePriority.critical);
        break;

      case HelmetVoiceHotword.emergency:
        // Rule 8: Always 5 s cancellable spoken countdown; never instant SOS on speech.
        _sosCountdownTimer?.cancel();
        await _speak('Sending SOS in 5. Say cancel to stop.', priority: VoicePriority.critical);
        _sosCountdownTimer = Timer(const Duration(seconds: 5), () {
          final uid = convoyService.myUserId;
          final me = uid == null ? null : convoyService.activeConvoy?.riders[uid];
          convoyService.raiseSos(
            type: 'MANUAL',
            lat: me?.lat ?? 0.0,
            lng: me?.lng ?? 0.0,
          );
        });
        break;

      case HelmetVoiceHotword.fuel:
        final uid = convoyService.myUserId ?? 'unknown';
        final me = convoyService.activeConvoy?.riders[uid];
        convoyService.sendGroupMessage(
          senderId: uid,
          senderName: me?.name ?? 'Rider',
          text: 'Fuel stop requested at next petrol pump',
          isQuickCard: true,
          cardType: 'FUEL',
        );
        await _speak(match.confirmationSpeech, priority: VoicePriority.important);
        break;

      case HelmetVoiceHotword.regroup:
        final uid = convoyService.myUserId ?? 'unknown';
        final me = convoyService.activeConvoy?.riders[uid];
        convoyService.requestWait(me?.name ?? 'Rider');
        await _speak(match.confirmationSpeech, priority: VoicePriority.important);
        break;

      case HelmetVoiceHotword.intercom:
        if (intercomService != null) {
          final isOn = await intercomService!.toggleMic();
          final feedback = isOn ? 'Mic on.' : 'Mic off.';
          await _speak(feedback, priority: VoicePriority.important);
        }
        break;
    }
  }

  Future<void> _speak(String text, {required VoicePriority priority}) async {
    if (voiceService == null) return;
    try {
      await voiceService!.speak(
        text,
        priority: priority,
        key: 'hotword_${DateTime.now().millisecondsSinceEpoch}',
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    _sosCountdownTimer?.cancel();
    _matchStream.close();
    super.dispose();
  }
}
