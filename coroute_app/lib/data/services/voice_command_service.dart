import 'dart:async';
import '../../domain/notify/status_text.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/theme_controller.dart';
import '../../domain/ride/ride_chat.dart';
import '../../domain/ride/ride_tap_gate.dart';
import '../../domain/route/route_guide.dart';
import '../../domain/safety/calm_alert_policy.dart';
import '../../domain/safety/sun_helper.dart';
import '../../domain/tracking/geo_math.dart';
import '../../domain/tracking/track_point.dart';
import '../../domain/voice/road_report_policy.dart';
import '../../domain/voice/channels_policy.dart';
import '../../domain/voice/voice_grammar.dart';
import 'voice/nearby_channel_service.dart';
import '../models/convoy_model.dart';
import '../models/network_wire.dart';
import '../models/road_hazard_telemetry.dart';
import '../models/rider_model.dart';
import '../models/sos_alert_model.dart';
import 'convoy_service.dart';
import 'feature_flags_service.dart';
import 'intercom_service.dart';
import 'ride_mic_hub.dart';
import 'route_weather_service.dart';
import 'safety_service.dart';
import 'settings_service.dart';
import 'turn_voice_service.dart';
import 'voice/voice_codec.dart';
import 'voice_service.dart';

/// State of the offline voice command engine & compact cockpit card.
enum VoiceCommandPhase {
  idle,
  listening,
  sayAgain,
  confirm,
  sosCountdown,
  done,
  reportSent,
  assistantAnswer,
  voiceNote,
}

/// Event emitted from the native offline speech channel (`coroute/speech`) or a test fake.
abstract class SpeechRecognizerPort {
  set onResult(void Function(List<SpeechCandidate> candidates, bool isFinal)? handler);
  set onRmsChanged(void Function(double rmsDb)? handler);
  set onStateChanged(void Function(String state, {String? reason})? handler);

  Future<bool> isAvailable();
  Future<bool> startListening({required String language, Duration maxDuration});
  Future<void> stopListening();
  void dispose() {}
}

class NativeSpeechRecognizerPort implements SpeechRecognizerPort {
  NativeSpeechRecognizerPort({MethodChannel? channel})
      : _ch = channel ?? const MethodChannel('coroute/speech') {
    _ch.setMethodCallHandler(_handleNative);
  }

  final MethodChannel _ch;

  @override
  void Function(List<SpeechCandidate> candidates, bool isFinal)? onResult;
  @override
  void Function(double rmsDb)? onRmsChanged;
  @override
  void Function(String state, {String? reason})? onStateChanged;

  Future<dynamic> _handleNative(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return null;
    switch (call.method) {
      case 'speechResult':
        final rawCands = args['candidates'];
        final rawConfs = args['confidences'];
        final isFinal = args['isFinal'] == true;
        final list = <SpeechCandidate>[];
        if (rawCands is List) {
          for (var i = 0; i < rawCands.length; i++) {
            final t = rawCands[i]?.toString() ?? '';
            if (t.trim().isEmpty) continue;
            var conf = 0.85 - i * 0.08;
            if (rawConfs is List && i < rawConfs.length && rawConfs[i] is num) {
              conf = (rawConfs[i] as num).toDouble().clamp(0.0, 1.0);
            }
            list.add(SpeechCandidate(t, conf));
          }
        }
        onResult?.call(list, isFinal);
        break;
      case 'speechRms':
        final rms = (args['rmsDb'] as num?)?.toDouble();
        if (rms != null) onRmsChanged?.call(rms);
        break;
      case 'speechState':
        final st = args['state']?.toString() ?? 'stopped';
        final reason = args['reason']?.toString();
        onStateChanged?.call(st, reason: reason);
        break;
    }
    return null;
  }

  @override
  Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('isAvailable');
      return m?['available'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> startListening({
    required String language,
    Duration maxDuration = const Duration(seconds: 4),
  }) async {
    if (kIsWeb) return false;
    try {
      final res = await _ch.invokeMapMethod<String, dynamic>('startListening', {
        'language': language,
        'maxMs': maxDuration.inMilliseconds.clamp(500, 4000),
        'preferOffline': true,
      });
      return res?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopListening() async {
    if (kIsWeb) return;
    try {
      await _ch.invokeMethod<void>('stopListening');
    } catch (_) {}
  }

  @override
  void dispose() {
    _ch.setMethodCallHandler(null);
  }
}

/// Allowed callable contacts strictly limited to emergency + favourite contacts (Rule 11).
@immutable
class VoiceCallableContact {
  final String name;
  final String phone;
  final bool isEmergency;
  final bool isFavourite;

  const VoiceCallableContact({
    required this.name,
    required this.phone,
    this.isEmergency = false,
    this.isFavourite = false,
  });

  bool get allowed => (isEmergency || isFavourite) && phone.trim().isNotEmpty;
}

/// Compact heard report card view model (shown at bottom above speed bar when approaching).
@immutable
class ActiveHeardReport {
  final String hazardId;
  final SpokenRoadReportType type;
  final int distanceM;
  final String reporterFirstName;
  final double lat;
  final double lng;

  const ActiveHeardReport({
    required this.hazardId,
    required this.type,
    required this.distanceM,
    required this.reporterFirstName,
    required this.lat,
    required this.lng,
  });
}

/// Compact assistant Q&A result view model.
@immutable
class AssistantAnswerView {
  final String title; // <= 4 words (Rule 12)
  final String detail; // 1 short line
  final String? actionLabel;
  final VoidCallback? onAction;

  const AssistantAnswerView({
    required this.title,
    required this.detail,
    this.actionLabel,
    this.onAction,
  });
}

/// Coordinates Phase 1 offline voice commands, spoken road reports, ephemeral voice notes,
/// and the personal offline riding assistant.
class VoiceCommandService extends ChangeNotifier {
  VoiceCommandService({
    required this.convoyService,
    this.safetyService,
    this.intercomService,
    this.nearbyChannelService,
    this.voiceService,
    this.settingsService,
    this.micHub,
    this.weatherService,
    this.themeController,
    this.turnVoicePrefs,
    SpeechRecognizerPort? recognizer,
    int Function()? clock,
    this.contactsProvider,
    this.phoneDialer,
    this.routeGuideProvider,
    this.speedLimitProvider,
    this.nearestFuelProvider,
    this.nearestHospitalProvider,
    this.onOpenExternalMaps,
    this.featureOn,
    this.movingProvider,
    this.safetyOpenProvider,
  })  : _recognizer = recognizer ?? NativeSpeechRecognizerPort(),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _recognizer.onResult = _onSpeechResult;
    _recognizer.onRmsChanged = _onRmsChanged;
    _recognizer.onStateChanged = _onSpeechStateChanged;
    _fixSub = convoyService.myFixes.listen(_onFix);
    _hazardSub = convoyService.incomingRoadHazards.listen(_onIncomingHazard);
    _noteSub = convoyService.voiceNotes.listen(_onIncomingVoiceNote);
    convoyService.addListener(_checkSafetyPreemption);
    safetyService?.addListener(_checkSafetyPreemption);
  }

  final ConvoyService convoyService;
  final SafetyService? safetyService;
  final IntercomService? intercomService;
  final NearbyChannelService? nearbyChannelService;
  final VoiceService? voiceService;
  final SettingsService? settingsService;
  final RideMicHub? micHub;
  final RouteWeatherService? weatherService;
  final ThemeController? themeController;
  final TurnVoicePrefs? turnVoicePrefs;
  final SpeechRecognizerPort _recognizer;
  final int Function() _clock;

  final List<VoiceCallableContact> Function()? contactsProvider;
  final Future<bool> Function(String phone)? phoneDialer;
  RouteGuide? Function()? routeGuideProvider;
  int? Function()? speedLimitProvider;
  ({String name, double lat, double lng, double distanceKm})? Function()? nearestFuelProvider;
  ({String name, double lat, double lng, double distanceKm})? Function()? nearestHospitalProvider;
  Future<bool> Function({String? preferredApp})? onOpenExternalMaps;
  final bool Function(String featureId)? featureOn;
  bool Function()? movingProvider;
  final bool Function()? safetyOpenProvider;

  void bindCockpit({
    RouteGuide? Function()? routeGuide,
    int? Function()? speedLimit,
    ({String name, double lat, double lng, double distanceKm})? Function()? nearestFuel,
    ({String name, double lat, double lng, double distanceKm})? Function()? nearestHospital,
    Future<bool> Function({String? preferredApp})? openExternalMaps,
    bool Function()? isMoving,
  }) {
    if (routeGuide != null) routeGuideProvider = routeGuide;
    if (speedLimit != null) speedLimitProvider = speedLimit;
    if (nearestFuel != null) nearestFuelProvider = nearestFuel;
    if (nearestHospital != null) nearestHospitalProvider = nearestHospital;
    if (openExternalMaps != null) onOpenExternalMaps = openExternalMaps;
    if (isMoving != null) movingProvider = isMoving;
  }

  void unbindCockpit() {
    routeGuideProvider = null;
    speedLimitProvider = null;
    nearestFuelProvider = null;
    nearestHospitalProvider = null;
    onOpenExternalMaps = null;
    movingProvider = null;
  }

  StreamSubscription<TrackPoint>? _fixSub;
  StreamSubscription<RoadHazardObservation>? _hazardSub;
  StreamSubscription<VoiceNoteEvent>? _noteSub;

  VoiceCommandPhase _phase = VoiceCommandPhase.idle;
  bool _retried = false;
  bool _micHeldForSpeech = false;
  bool _disposed = false;
  double _rmsLevel = 0.0;

  String _doneTitle = '';
  String _reportSentId = '';
  double _reportSentLat = 0;
  double _reportSentLng = 0;
  SpokenRoadReportType? _reportSentType;

  VoiceIntent? _pendingConfirmIntent;
  int _confirmSecondsLeft = 0;
  int _sosSecondsLeft = 0;

  AssistantAnswerView? _assistantAnswer;
  ActiveHeardReport? _heardReport;
  VoiceNoteEvent? _playingNote;
  String? _playingNoteAgeText;
  bool _handedOffToMaps = false;

  Timer? _listenTimeoutTimer;
  Timer? _autoClearTimer;
  Timer? _confirmTimer;
  Timer? _sosTimer;
  Timer? _heardClearTimer;
  Timer? _noteClearTimer;

  // Deduplication and mute state for spoken road reports.
  final Set<String> _announcedHazardIds = <String>{};
  int? _reportsMutedUntilMs;

  // Local 30 s / 10/hr tracking for voice notes.
  final List<int> _sentVoiceNoteTimesMs = <int>[];

  VoiceCommandPhase get phase => _phase;
  double get rmsLevel => _rmsLevel;
  String get doneTitle => _doneTitle;
  VoiceIntent? get pendingConfirmIntent => _pendingConfirmIntent;
  int get confirmSecondsLeft => _confirmSecondsLeft;
  int get sosSecondsLeft => _sosSecondsLeft;
  AssistantAnswerView? get assistantAnswer => _assistantAnswer;
  ActiveHeardReport? get heardReport => _heardReport;
  VoiceNoteEvent? get playingNote => _playingNote;
  String? get playingNoteAgeText => _playingNoteAgeText;
  bool get handedOffToMaps => _handedOffToMaps;
  SpokenRoadReportType? get reportSentType => _reportSentType;
  bool get isReportsMuted => _reportsMutedUntilMs != null && _clock() < _reportsMutedUntilMs!;

  bool _isFeatureOn(String id) {
    final override = featureOn;
    if (override != null) return override(id);
    return FeatureFlagsService.on(id);
  }

  bool get isVoiceCommandsAllowed =>
      _isFeatureOn('voiceCommands') && (settingsService?.voiceCommandsEnabled ?? true);

  bool get isWakePhraseAllowed =>
      isVoiceCommandsAllowed &&
      _isFeatureOn('wakePhrase') &&
      (settingsService?.wakePhraseEnabled ?? false);

  bool get isMovingNow {
    final override = movingProvider;
    if (override != null) return override();
    final uid = convoyService.myUserId;
    final me = uid == null ? null : convoyService.activeConvoy?.riders[uid];
    if (me == null) return false;
    return me.speedKmh.isFinite && me.speedKmh >= RideTapGate.movingKmh;
  }

  bool get isSafetyInterruptActive {
    if (safetyOpenProvider?.call() == true) return true;
    if (safetyService?.alarm != null) return true;
    final c = convoyService.activeConvoy;
    if (c == null) return false;
    return c.activeAlerts.any((a) => !a.resolved);
  }

  void markReturnedFromMaps() {
    if (!_handedOffToMaps) return;
    _handedOffToMaps = false;
    notifyListeners();
  }

  void dismissCard() {
    _cancelTransientTimers();
    _phase = VoiceCommandPhase.idle;
    _doneTitle = '';
    _assistantAnswer = null;
    _pendingConfirmIntent = null;
    notifyListeners();
  }

  /// Interrupts any listening, confirmation countdown, or TTS immediately when a safety alert opens (Rule 9).
  void interruptForSafety() {
    if (_phase == VoiceCommandPhase.sosCountdown) return; // SOS countdown IS a safety state
    _cancelAllVoiceActivity();
    voiceService?.stop().ignore();
    _phase = VoiceCommandPhase.idle;
    _assistantAnswer = null;
    _heardReport = null;
    _playingNote = null;
    _handedOffToMaps = false;
    notifyListeners();
  }

  void _checkSafetyPreemption() {
    if (_disposed) return;
    if (isSafetyInterruptActive) {
      intercomService?.disableCrossRideForSafety();
      nearbyChannelService?.disableNearbyForSafety();
      interruptForSafety();
    }
  }

  /// Starts listening for up to 4 s after headset/handlebar button press or enabled wake phrase (Rule 1).
  Future<bool> startListening({bool fromWakePhrase = false}) async {
    if (_disposed) return false;
    if (!isVoiceCommandsAllowed) return false;
    if (fromWakePhrase && !isWakePhraseAllowed) return false;
    if (intercomService?.isVoiceOn == true || intercomService?.isTransmitting == true || micHub?.intercomClaimed == true) return false;
    if (_phase == VoiceCommandPhase.sosCountdown) return false;

    if (micHub != null) {
      final ok = await micHub!.claimSpeechRecognizer();
      if (!ok) return false;
      _micHeldForSpeech = true;
    }

    final lang = VoiceLanguage.parse(settingsService?.voiceLanguageCode).bcp47;
    _retried = false;
    _autoClearTimer?.cancel();
    _phase = VoiceCommandPhase.listening;
    notifyListeners();

    _armListenTimeout();
    final started = await _recognizer.startListening(
      language: lang,
      maxDuration: const Duration(seconds: 4),
    );
    if (!started) {
      _releaseSpeechMic();
      if (_phase == VoiceCommandPhase.listening) {
        _phase = VoiceCommandPhase.idle;
        notifyListeners();
      }
      return false;
    }
    return true;
  }

  Future<void> stopListening() async {
    _listenTimeoutTimer?.cancel();
    await _recognizer.stopListening();
    _releaseSpeechMic();
    if (_phase == VoiceCommandPhase.listening || _phase == VoiceCommandPhase.sayAgain) {
      _phase = VoiceCommandPhase.idle;
      notifyListeners();
    }
  }

  void _armListenTimeout() {
    _listenTimeoutTimer?.cancel();
    _listenTimeoutTimer = Timer(const Duration(seconds: 4), () {
      if (_disposed) return;
      if (_phase == VoiceCommandPhase.listening || _phase == VoiceCommandPhase.sayAgain) {
        _recognizer.stopListening().ignore();
        _releaseSpeechMic();
        if (_phase == VoiceCommandPhase.listening && !_retried) {
          _askSayAgainOnce();
        } else {
          _finishUnclear();
        }
      }
    });
  }

  void _releaseSpeechMic() {
    if (_micHeldForSpeech) {
      _micHeldForSpeech = false;
      micHub?.releaseSpeechRecognizer().ignore();
    }
  }

  void _onRmsChanged(double rms) {
    if (_disposed || _phase != VoiceCommandPhase.listening) return;
    _rmsLevel = ((rms + 2.0) / 12.0).clamp(0.0, 1.0);
    notifyListeners();
  }

  void _onSpeechStateChanged(String state, {String? reason}) {
    if (_disposed) return;
    if (state == 'error' || (state == 'stopped' && reason == 'timeout')) {
      _releaseSpeechMic();
      if (_phase == VoiceCommandPhase.listening && !_retried) {
        _askSayAgainOnce();
      } else if (_phase == VoiceCommandPhase.sayAgain) {
        _finishUnclear();
      } else if (_phase == VoiceCommandPhase.listening) {
        _phase = VoiceCommandPhase.idle;
        notifyListeners();
      }
    }
  }

  void _onSpeechResult(List<SpeechCandidate> candidates, bool isFinal) {
    if (_disposed || !isFinal) return;
    _listenTimeoutTimer?.cancel();
    _releaseSpeechMic();
    processCandidates(candidates).ignore();
  }

  /// Processes an offline recognition result (n-best list or single transcript in tests).
  Future<VoiceIntent?> processTranscript(String transcript, {double confidence = 0.9}) =>
      processCandidates([SpeechCandidate(transcript, confidence)]);

  Future<VoiceIntent?> processCandidates(List<SpeechCandidate> candidates) async {
    if (_disposed || !isVoiceCommandsAllowed) return null;

    // 1. If in SOS 5 s countdown: "cancel" stops it!
    if (_phase == VoiceCommandPhase.sosCountdown) {
      final res = VoiceGrammar.evaluate(candidates);
      if (res.status == VoiceParseStatus.matched &&
          (res.intent!.kind == VoiceIntentKind.sosCancel || res.intent!.kind == VoiceIntentKind.calmOk)) {
        cancelVoiceSos();
        return res.intent;
      }
      return null;
    }

    // 2. If in 5 s risky action confirmation: only spoken "yes" executes it (Rule 6)!
    if (_phase == VoiceCommandPhase.confirm && _pendingConfirmIntent != null) {
      final res = VoiceGrammar.evaluate(candidates);
      if (res.status == VoiceParseStatus.matched && res.intent!.kind == VoiceIntentKind.confirmYes) {
        await confirmPendingAction();
        return res.intent;
      }
      cancelPendingConfirm();
      return null;
    }

    // 3. Safety interrupt checks (Calm answers stay allowed if safety alarm is open)
    final parsed = VoiceGrammar.evaluate(candidates);
    if (isSafetyInterruptActive &&
        (parsed.status != VoiceParseStatus.matched || !parsed.intent!.isSafetyCritical)) {
      interruptForSafety();
      return null;
    }

    // 4. Rule 4 "Never guess": unclear/ambiguous asks "Say again?" once, else stops or offers Voice Note.
    if (parsed.status != VoiceParseStatus.matched || parsed.intent == null) {
      if (!_retried) {
        await _askSayAgainOnce();
        return null;
      }
      if (parsed.voiceNoteTriggered && parsed.cleanedTranscript.isNotEmpty) {
        await _handleVoiceNoteFallback(candidates.first.transcript);
        return null;
      }
      await _finishUnclear();
      return null;
    }

    final intent = parsed.intent!;
    if (intent.kind == VoiceIntentKind.wakePhraseOnly) {
      await startListening(fromWakePhrase: false);
      return intent;
    }

    // 5. Rule 7 Stopped-only settings check (> 8 km/h)
    if (intent.risk == VoiceRiskClass.stoppedOnly) {
      if (isMovingNow) {
        _showDone('When stopped', spoken: 'Do this when stopped.');
      } else {
        _showDone('Open Settings', spoken: 'Change this in Settings.');
      }
      return intent;
    }

    // 6. Rule 8 Voice SOS -> always 5 s spoken countdown
    if (intent.kind == VoiceIntentKind.voiceSos) {
      _startVoiceSosCountdown();
      return intent;
    }

    // 7. Rule 6 Risky group actions (end ride, change group route, or Lead-only actions)
    if (intent.risk == VoiceRiskClass.confirm) {
      _startConfirmFlow(intent);
      return intent;
    }

    await _executeSafeIntent(intent);
    return intent;
  }

  Future<void> _askSayAgainOnce() async {
    _retried = true;
    _phase = VoiceCommandPhase.sayAgain;
    notifyListeners();
    await _speak('Say again?', priority: VoicePriority.important);
  }

  Future<void> _finishUnclear() async {
    _retried = false;
    _phase = VoiceCommandPhase.idle;
    notifyListeners();
    await _speak("Sorry, didn't catch that.", priority: VoicePriority.warning);
  }

  void _startConfirmFlow(VoiceIntent intent) {
    _confirmTimer?.cancel();
    _pendingConfirmIntent = intent;
    _confirmSecondsLeft = 5;
    _phase = VoiceCommandPhase.confirm;
    notifyListeners();
    _speak('${intent.confirmQuestion ?? 'Confirm?'} Say yes.', priority: VoicePriority.important).ignore();
    _confirmTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_disposed || _phase != VoiceCommandPhase.confirm) {
        t.cancel();
        return;
      }
      _confirmSecondsLeft--;
      if (_confirmSecondsLeft <= 0) {
        t.cancel();
        cancelPendingConfirm();
      } else {
        notifyListeners();
      }
    });
  }

  Future<void> confirmPendingAction() async {
    final intent = _pendingConfirmIntent;
    _confirmTimer?.cancel();
    _pendingConfirmIntent = null;
    _confirmSecondsLeft = 0;
    if (intent == null) return;
    await _executeSafeIntent(intent);
  }

  void cancelPendingConfirm() {
    _confirmTimer?.cancel();
    _pendingConfirmIntent = null;
    _confirmSecondsLeft = 0;
    if (_phase == VoiceCommandPhase.confirm) {
      _phase = VoiceCommandPhase.idle;
      notifyListeners();
    }
  }

  void _startVoiceSosCountdown() {
    _sosTimer?.cancel();
    _sosSecondsLeft = 5;
    _phase = VoiceCommandPhase.sosCountdown;
    notifyListeners();
    _speak('Sending SOS in 5. Say cancel to stop.', priority: VoicePriority.critical).ignore();
    _sosTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_disposed || _phase != VoiceCommandPhase.sosCountdown) {
        t.cancel();
        return;
      }
      _sosSecondsLeft--;
      if (_sosSecondsLeft <= 0) {
        t.cancel();
        sendVoiceSosNow();
      } else {
        notifyListeners();
      }
    });
  }

  void cancelVoiceSos() {
    _sosTimer?.cancel();
    _sosSecondsLeft = 0;
    if (_phase == VoiceCommandPhase.sosCountdown) {
      _showDone('SOS cancelled', spoken: 'SOS cancelled.');
    }
  }

  /// Raises a full MANUAL SOS immediately (Rule 8 & Calm Alerts Rule 1: never held as CHECKING).
  void sendVoiceSosNow() {
    _sosTimer?.cancel();
    _sosSecondsLeft = 0;
    _phase = VoiceCommandPhase.idle;
    final uid = convoyService.myUserId;
    final me = uid == null ? null : convoyService.activeConvoy?.riders[uid];
    convoyService.raiseSos(
      type: 'MANUAL',
      lat: me?.lat ?? 0.0,
      lng: me?.lng ?? 0.0,
      source: EmergencySource.manual,
    );
    notifyListeners();
    _speak('Sending SOS.', priority: VoicePriority.critical).ignore();
  }

  /// v3.62 safety: the calm-alerts check this rider was asked about (same rule as the cockpit's ask card): another
  /// rider's unresolved CHECKING alert whose `asked` list holds me, with calmAlerts and peerCheck on. Null: no ask.
  SosAlertModel? calmAskFor(ConvoyModel? convoy, String uid) {
    bool on(String id) => featureOn != null ? _isFeatureOn(id) : (convoyService.featureOn?.call(id) ?? FeatureFlagsService.on(id));
    if (convoy == null || uid.isEmpty || !on('calmAlerts') || !on('peerCheck')) return null;
    for (final a in convoy.activeAlerts) {
      if (!a.resolved && a.userId != uid && a.isChecking && (a.check?.asked.contains(uid) ?? false)) return a;
    }
    return null;
  }

  /// v3.62 safety: sends a check vote; the answer is "Sent." (the vote has no acknowledgement to wait for), and a
  /// failure says so instead of a confirmation.
  Future<void> _sendVote(String alertId, CalmCheckVoteKind vote, {required String title}) async {
    try {
      await convoyService.voteCheck(alertId, vote);
      _showDone(title, spoken: VoiceCalmCopy.sent, safetyAnswer: true);
    } catch (_) {
      _showDone('Not sent', spoken: VoiceCalmCopy.notSent, safetyAnswer: true);
    }
  }

  Future<void> _executeSafeIntent(VoiceIntent intent) async {
    final uid = convoyService.myUserId ?? 'unknown';
    final convoy = convoyService.activeConvoy;
    final me = convoy?.riders[uid];

    switch (intent.kind) {
      case VoiceIntentKind.calmOk:
        if (safetyService?.alarm != null) {
          // The crash countdown on this phone: "I'm OK" stops it (nothing is sent).
          safetyService?.alarmImOk();
          _showDone('Alarm off', spoken: 'Marked safe.');
          return;
        }
        // v3.62 safety: my own open SOS is never closed by voice (a stray "I'm OK" must not end it) and is never
        // reported as "Marked safe." when nothing was closed.
        if (convoy?.activeAlerts.any((a) => !a.resolved && a.userId == uid) ?? false) {
          _showDone('SOS still on', spoken: VoiceCalmCopy.ownSosStillOn, safetyAnswer: true);
          return;
        }
        final ask = calmAskFor(convoy, uid);
        if (ask != null) {
          // v3.62 safety: a vote only on the alert this rider was asked about (the cockpit's rule).
          await _sendVote(ask.alertId, CalmCheckVoteKind.ok, title: "He's OK");
        } else {
          _showDone('Nothing to answer', spoken: VoiceCalmCopy.noCheck, safetyAnswer: true);
        }
        return;

      case VoiceIntentKind.calmNeedsHelp:
        final ask = calmAskFor(convoy, uid);
        if (ask != null) {
          await _sendVote(ask.alertId, CalmCheckVoteKind.help, title: 'Help sent');
        } else {
          // v3.62 safety: no check open: never claim "Help sent." when nothing was sent.
          _showDone('Nothing to answer', spoken: VoiceCalmCopy.noCheckSayHelp, safetyAnswer: true);
        }
        return;

      case VoiceIntentKind.calmCantSee:
        final ask = calmAskFor(convoy, uid);
        if (ask != null) {
          await _sendVote(ask.alertId, CalmCheckVoteKind.notInSight, title: 'Noted unseen');
        } else {
          _showDone('Nothing to answer', spoken: VoiceCalmCopy.noCheck, safetyAnswer: true);
        }
        return;

      case VoiceIntentKind.silenceSiren:
        safetyService?.silenceSiren();
        _showDone('Siren muted', spoken: 'Siren muted.');
        return;

      case VoiceIntentKind.regroup:
        convoyService.sendGroupMessage(
          senderId: uid,
          senderName: me?.name ?? 'Rider',
          text: 'Regroup here',
          isQuickCard: true,
          cardType: 'REGROUP',
        );
        _showDone('Regroup sent', spoken: 'Regroup sent.');
        return;

      case VoiceIntentKind.wait:
        convoyService.requestWait(me?.name ?? 'Rider');
        _showDone('Wait sent', spoken: 'Wait sent.');
        return;

      case VoiceIntentKind.fuelStop:
        convoyService.sendGroupMessage(
          senderId: uid,
          senderName: me?.name ?? 'Rider',
          text: 'Fuel stop requested',
          isQuickCard: true,
          cardType: 'FUEL',
        );
        _showDone('Fuel sent', spoken: 'Fuel sent.');
        return;

      case VoiceIntentKind.intercomOn:
        if (intercomService != null && !intercomService!.isVoiceOn) {
          await intercomService!.toggleMic();
        }
        _showDone('Mic on', spoken: 'Mic on.');
        return;

      case VoiceIntentKind.intercomOff:
        if (intercomService != null && intercomService!.isVoiceOn) {
          await intercomService!.toggleMic();
        }
        _showDone('Mic off', spoken: 'Mic off.');
        return;

      case VoiceIntentKind.intercomToggle:
        final on = intercomService != null ? await intercomService!.toggleMic() : false;
        _showDone(on ? 'Mic on' : 'Mic off', spoken: on ? 'Mic on.' : 'Mic off.');
        return;

      case VoiceIntentKind.talkToRide:
        intercomService?.setTalkChannel(TalkChannel.ride, byVoice: true);
        _showDone('Ride channel', spoken: 'Ride channel.');
        return;

      case VoiceIntentKind.talkToFriends:
        if (intercomService?.setTalkChannel(TalkChannel.friends, byVoice: true) == true) {
          _showDone('Friends channel', spoken: 'Friends channel.');
        } else {
          _showDone('Friends off', spoken: 'Turn Friends on in settings first.');
        }
        return;

      case VoiceIntentKind.talkToNearby:
        if (intercomService?.setTalkChannel(TalkChannel.nearby, byVoice: true) == true) {
          _showDone('Nearby channel', spoken: 'Nearby channel.');
        } else {
          _showDone('Nearby off', spoken: 'Turn Nearby on for this ride first.');
        }
        return;

      case VoiceIntentKind.friendsChannelOn:
        if (!_isFeatureOn('friendsChannel')) {
          _showDone('Friends off', spoken: 'Friends channel is off.');
          return;
        }
        if ((me?.speedKmh ?? 0.0) > ChannelsPolicy.stoppedSpeedKmh || (movingProvider?.call() ?? false)) {
          _showDone('Stop to turn on', spoken: 'Stop to change channel settings.');
          return;
        }
        final err = await nearbyChannelService?.setFriendsEnabled(true);
        if (err == null) {
          _showDone('Friends on', spoken: 'Friends channel on.');
        } else {
          _showDone('Friends error', spoken: err);
        }
        return;

      case VoiceIntentKind.startRide:
        await convoyService.updateTripStatus('STARTED');
        _showDone('Ride started', spoken: 'Ride started.');
        return;

      case VoiceIntentKind.endRide:
        await convoyService.updateTripStatus('ENDED');
        _showDone('Ride ended', spoken: 'Ride ended.');
        return;

      case VoiceIntentKind.changeGroupRoute:
        _showDone('Route ready', spoken: 'Pick route stopped.');
        return;

      case VoiceIntentKind.reportHazard:
        await _handleSpokenReport(intent.reportType!, me);
        return;

      case VoiceIntentKind.reportGone:
        final h = _heardReport;
        final lat = me?.lat ?? h?.lat ?? 0.0;
        final lng = me?.lng ?? h?.lng ?? 0.0;
        await convoyService.voteRoadHazardGone(hazardId: h?.hazardId ?? '', lat: lat, lng: lng, heading: me?.heading ?? 0.0);
        _heardReport = null;
        _showDone('Vote sent', spoken: 'Vote sent.');
        return;

      case VoiceIntentKind.muteReports:
        _reportsMutedUntilMs = _clock() + RoadReportPolicy.muteDuration.inMilliseconds;
        _heardReport = null;
        _showDone('Reports muted', spoken: 'Reports muted.');
        return;

      case VoiceIntentKind.openExternalMaps:
        if (!_isFeatureOn('personalAssistant')) {
          _showDone('Assistant off', spoken: 'Assistant is off.');
          return;
        }
        final ok = await (onOpenExternalMaps?.call(preferredApp: intent.argText) ?? Future.value(false));
        if (ok) {
          _handedOffToMaps = true;
          _showDone('Maps opened', spoken: 'Maps opened.');
        } else {
          _showDone('No maps app', spoken: 'No maps app found.');
        }
        return;

      case VoiceIntentKind.routeToGroup:
        if (convoy != null && me != null) {
          final others = convoy.riders.values.where((r) => r.userId != uid && r.lat != 0).toList();
          if (others.isNotEmpty) {
            final target = others.first;
            routeGuideProvider?.call()?.routeToGroup(lat: target.lat, lng: target.lng, name: target.name).ignore();
          }
        }
        _showDone('Routing group', spoken: 'Routing group.');
        return;

      case VoiceIntentKind.nextStop:
        final next = convoy?.stopPoints.where((s) => !s.isVisited).firstOrNull;
        if (next != null) {
          _showAnswer(
            AssistantAnswerView(
              title: next.name.isEmpty ? 'Next stop' : _cap4Words(next.name),
              detail: 'Next scheduled stop',
            ),
            spoken: 'Next stop is ${next.name.isEmpty ? 'ahead on your route' : next.name}.',
          );
        } else {
          _showAnswer(
            const AssistantAnswerView(title: 'No stops left', detail: 'Heading to destination'),
            spoken: 'No stops left before your destination.',
          );
        }
        return;

      case VoiceIntentKind.nearestFuel:
        await _answerNearestFuel();
        return;

      case VoiceIntentKind.nearestHospital:
        await _answerNearestHospital();
        return;

      case VoiceIntentKind.askWhereGroup:
      case VoiceIntentKind.askFuelRange:
      case VoiceIntentKind.askWeather:
      case VoiceIntentKind.askEta:
      case VoiceIntentKind.askSunset:
      case VoiceIntentKind.askSpeedLimit:
        await _answerPersonalQuestion(intent.kind, convoy, me);
        return;

      case VoiceIntentKind.setSpeedAlert:
        if (settingsService != null) {
          final current = settingsService!.speedLimitWarningKmh;
          final raw = intent.numberValue ?? ((current <= 0 ? 80 : current) + (intent.deltaValue ?? 0));
          final next = VoiceGrammar.clampSpeedAlertKmh(raw);
          await settingsService!.setSpeedLimitWarningKmh(next);
          _showDone('Alert $next', spoken: 'Alert $next.');
        } else {
          _showDone('Alert updated', spoken: 'Alert updated.');
        }
        return;

      case VoiceIntentKind.volumeUp:
        _showDone('Volume up', spoken: 'Volume up.');
        return;

      case VoiceIntentKind.volumeDown:
        _showDone('Volume down', spoken: 'Volume down.');
        return;

      case VoiceIntentKind.directionsOn:
        await (turnVoicePrefs ?? TurnVoicePrefs.instance).set(true);
        _showDone('Turns on', spoken: 'Turns on.');
        return;

      case VoiceIntentKind.directionsOff:
        await (turnVoicePrefs ?? TurnVoicePrefs.instance).set(false);
        _showDone('Turns muted', spoken: 'Turns muted.');
        return;

      case VoiceIntentKind.nightMapOn:
        await themeController?.setPreference(ThemePreference.dark);
        _showDone('Night map', spoken: 'Night map.');
        return;

      case VoiceIntentKind.nightMapAuto:
        await themeController?.setPreference(ThemePreference.auto);
        _showDone('Day map', spoken: 'Day map.');
        return;

      case VoiceIntentKind.dataSaverOn:
        await settingsService?.setLowData(true);
        _showDone('Saver on', spoken: 'Saver on.');
        return;

      case VoiceIntentKind.dataSaverOff:
        await settingsService?.setLowData(false);
        _showDone('Saver off', spoken: 'Saver off.');
        return;

      case VoiceIntentKind.batterySaverOn:
        await settingsService?.setBatterySaver(true);
        _showDone('Battery saver', spoken: 'Battery saver.');
        return;

      case VoiceIntentKind.batterySaverOff:
        await settingsService?.setBatterySaver(false);
        _showDone('Battery normal', spoken: 'Battery normal.');
        return;

      case VoiceIntentKind.restReminder:
        _showDone('Break check', spoken: 'Next break in 1 hour.');
        return;

      case VoiceIntentKind.callContact:
        await _handleCallContact(intent.argText ?? '');
        return;

      case VoiceIntentKind.readLastMessage:
        final msgs = convoy?.messages ?? const [];
        if (msgs.isEmpty) {
          _showDone('No messages', spoken: 'No messages yet.');
        } else {
          final last = msgs.last;
          final first = StatusText.safetyNameOr(last.senderName, 'A rider');
          _showAnswer(
            AssistantAnswerView(title: _cap4Words(first), detail: last.text),
            spoken: '$first said: ${last.text}.',
          );
        }
        return;

      case VoiceIntentKind.sendQuickReply:
        final action = RideChat.byId(intent.argText ?? 'ok') ?? RideChat.actions.first;
        convoyService.sendGroupMessage(
          senderId: uid,
          senderName: me?.name ?? 'Rider',
          text: action.text,
          isQuickCard: true,
          cardType: action.cardType,
        );
        _showDone('Reply sent', spoken: 'Reply sent.');
        return;

      default:
        return;
    }
  }

  Future<void> _handleSpokenReport(SpokenRoadReportType type, RiderModel? me) async {
    if (!_isFeatureOn('spokenReports')) {
      _showDone('Reports off', spoken: 'Reports are off.');
      return;
    }
    final res = convoyService.sendSpokenRoadReport(
      type,
      lat: me?.lat ?? 0.0,
      lng: me?.lng ?? 0.0,
      heading: me?.heading ?? 0.0,
      speedKmh: me?.speedKmh ?? 0.0,
    );
    if (!res.sent) {
      if (res.errorReason == 'RATE_LIMITED') {
        _showDone('Too soon', spoken: 'Too soon.');
      } else {
        _showDone('No GPS fix', spoken: 'Waiting for GPS.');
      }
      return;
    }

    _reportSentId = res.hazardId ?? '';
    _reportSentType = type;
    _reportSentLat = me?.lat ?? 0.0;
    _reportSentLng = me?.lng ?? 0.0;
    _doneTitle = type.twoWordMarkedReply;
    _phase = VoiceCommandPhase.reportSent;
    notifyListeners();
    _armAutoClear(seconds: 4);
    await _speak('${type.twoWordMarkedReply}.', priority: VoicePriority.important);
  }

  Future<void> undoLastReport() async {
    if (_reportSentId.isEmpty) return;
    final id = _reportSentId;
    _reportSentId = '';
    await convoyService.voteRoadHazardGone(hazardId: id, lat: _reportSentLat, lng: _reportSentLng);
    dismissCard();
  }

  Future<void> _handleVoiceNoteFallback(String transcript) async {
    if (!_isFeatureOn('voiceNotes')) {
      _phase = VoiceCommandPhase.idle;
      notifyListeners();
      await _speak('Voice notes are off.', priority: VoicePriority.warning);
      return;
    }
    final now = _clock();
    final err = RoadReportPolicy.voiceNoteRateError(recentSentAtMs: _sentVoiceNoteTimesMs, nowMs: now);
    if (err != null) {
      _showDone(err, spoken: '$err.');
      return;
    }
    final body = VoiceGrammar.extractVoiceNoteBody(transcript);
    final stubBytes = Uint8List.fromList(List<int>.generate(32, (i) => (i + 1) & 0xff));
    final res = convoyService.sendVoiceNote(
      clientId: 'vn_${now.toRadixString(36)}',
      opusBytes: stubBytes,
      durationMs: 2000,
      transcript: body.isEmpty ? 'Voice note' : body,
      sentAtMs: now,
    );
    if (res.queuedOrSent) {
      _sentVoiceNoteTimesMs.add(now);
      _showDone('Note sent', spoken: 'Note sent.');
    } else {
      _showDone('Note failed', spoken: 'Could not send.');
    }
  }

  Future<void> _handleCallContact(String targetQuery) async {
    if (!_isFeatureOn('personalAssistant')) {
      _showDone('Assistant off', spoken: 'Assistant is off.');
      return;
    }
    final cleanQ = VoiceGrammar.normalize(targetQuery);
    final list = contactsProvider?.call() ?? const <VoiceCallableContact>[];
    final match = list.where((c) {
      if (!c.allowed) return false;
      final n = VoiceGrammar.normalize(c.name);
      if (cleanQ == 'emergency' || cleanQ == 'ice' || cleanQ == 'help contact') return c.isEmergency;
      return n == cleanQ || n.contains(cleanQ) || cleanQ.contains(n);
    }).firstOrNull;

    if (match == null) {
      _showDone('Not allowed', spoken: 'Emergency and favourites only.');
      return;
    }
    final first = StatusText.safetyNameOr(match.name, 'the rider');
    _showDone('Calling $first', spoken: 'Calling $first.');
    await (phoneDialer?.call(match.phone) ?? Future.value(false));
  }

  Future<void> _answerNearestFuel() async {
    if (!_isFeatureOn('personalAssistant')) {
      _showDone('Assistant off', spoken: 'Assistant is off.');
      return;
    }
    final spot = nearestFuelProvider?.call();
    final usableKm = safetyService?.estimatedUsableKm;
    final leftLabel = usableKm != null && usableKm.isFinite ? '${usableKm.round()} km left' : 'Fuel status';
    if (spot != null) {
      final dKm = spot.distanceKm < 1 ? '${(spot.distanceKm * 1000).round()} m' : '${spot.distanceKm.round()} km';
      _showAnswer(
        AssistantAnswerView(
          title: leftLabel,
          detail: 'Fuel in $dKm',
          actionLabel: 'Go there',
          onAction: () => routeGuideProvider?.call()?.routeToGroup(lat: spot.lat, lng: spot.lng, name: spot.name),
        ),
        spoken: '$leftLabel. Next fuel in $dKm.',
      );
    } else {
      _showAnswer(
        AssistantAnswerView(title: leftLabel, detail: 'No fuel POI ahead'),
        spoken: '$leftLabel.',
      );
    }
  }

  Future<void> _answerNearestHospital() async {
    if (!_isFeatureOn('personalAssistant')) {
      _showDone('Assistant off', spoken: 'Assistant is off.');
      return;
    }
    final spot = nearestHospitalProvider?.call();
    if (spot != null) {
      final dKm = '${spot.distanceKm.toStringAsFixed(1)} km';
      _showAnswer(
        AssistantAnswerView(
          title: _cap4Words(spot.name),
          detail: 'Hospital in $dKm',
          actionLabel: 'Go there',
          onAction: () => routeGuideProvider?.call()?.routeToGroup(lat: spot.lat, lng: spot.lng, name: spot.name),
        ),
        spoken: 'Nearest hospital ${spot.name}, $dKm away.',
      );
    } else {
      _showAnswer(
        const AssistantAnswerView(title: 'Nearest hospital', detail: 'Check phone map offline'),
        spoken: 'No nearby hospital cached offline.',
      );
    }
  }

  Future<void> _answerPersonalQuestion(VoiceIntentKind kind, ConvoyModel? convoy, RiderModel? me) async {
    if (!_isFeatureOn('personalAssistant')) {
      _showDone('Assistant off', spoken: 'Assistant is off.');
      return;
    }
    switch (kind) {
      case VoiceIntentKind.askFuelRange:
        await _answerNearestFuel();
        return;

      case VoiceIntentKind.askWeather:
        final w = weatherService?.liveReport ?? weatherService?.planReport;
        if (w == null || w.samples.isEmpty) {
          _showAnswer(
            const AssistantAnswerView(title: 'Weather offline', detail: 'No cached route weather'),
            spoken: 'No route weather cached right now.',
          );
          return;
        }
        final hasRain = w.samples.any((s) => (s.precipMm ?? 0) > 0.2 || (s.precipProb ?? 0) >= 50);
        final tempVal = w.samples.map((s) => s.tempC).whereType<double>().firstOrNull;
        final temp = (tempVal ?? 28).round();
        final summary = hasRain ? 'Rain likely ahead, $temp C.' : 'Clear riding ahead, $temp C.';
        _showAnswer(
          AssistantAnswerView(title: hasRain ? 'Rain ahead' : '$temp°C clear', detail: summary),
          spoken: summary,
        );
        return;

      case VoiceIntentKind.askEta:
        final guide = routeGuideProvider?.call();
        final remM = guide?.remainingM ?? guide?.active?.remainingM;
        final etaDur = guide?.eta;
        if (remM != null && remM.isFinite) {
          final km = (remM / 1000).toStringAsFixed(1);
          final mins = math.max(1, (etaDur?.inMinutes ?? (remM / 1000 / 45 * 60).round()));
          _showAnswer(
            AssistantAnswerView(title: '$mins min left', detail: '$km km to destination'),
            spoken: '$mins minutes and $km kilometres left.',
          );
        } else {
          _showAnswer(
            const AssistantAnswerView(title: 'No route', detail: 'Set a destination first'),
            spoken: 'No destination route is active.',
          );
        }
        return;

      case VoiceIntentKind.askSunset:
        if (me == null || (me.lat == 0 && me.lng == 0)) {
          _showAnswer(const AssistantAnswerView(title: 'No GPS fix', detail: 'Sunset needs position'), spoken: 'Waiting for GPS position.');
          return;
        }
        final dt = DarkCheck.sunsetFor(DateTime.fromMillisecondsSinceEpoch(_clock()), me.lat, me.lng);
        if (dt == null) {
          _showAnswer(const AssistantAnswerView(title: 'No sunset', detail: 'Dark check unavailable'), spoken: 'Sunset time unavailable.');
        } else {
          final h = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
          final m = dt.minute.toString().padLeft(2, '0');
          final ap = dt.hour >= 12 ? 'PM' : 'AM';
          _showAnswer(
            AssistantAnswerView(title: 'Sunset $h:$m $ap', detail: 'Dark warning starts earlier'),
            spoken: 'Sunset at $h:$m $ap.',
          );
        }
        return;

      case VoiceIntentKind.askSpeedLimit:
        final lim = speedLimitProvider?.call() ?? settingsService?.speedLimitWarningKmh ?? 0;
        final label = lim > 0 ? '$lim km/h' : 'Default road limit';
        _showAnswer(
          AssistantAnswerView(title: lim > 0 ? 'Limit $lim km/h' : 'No limit data', detail: label),
          spoken: lim > 0 ? 'Speed limit is $lim kilometres per hour.' : 'No speed limit data here.',
        );
        return;

      case VoiceIntentKind.askWhereGroup:
        if (convoy == null || me == null) {
          _showAnswer(const AssistantAnswerView(title: 'No active group', detail: 'Start a group ride'), spoken: 'You are not in a group ride.');
          return;
        }
        final lead = convoy.riders.values.where((r) => r.role == 'LEAD' && r.userId != me.userId && r.lat != 0).firstOrNull;
        final target = lead ?? convoy.riders.values.where((r) => r.userId != me.userId && r.lat != 0).firstOrNull;
        if (target == null) {
          _showAnswer(const AssistantAnswerView(title: 'No group fix', detail: 'Waiting for rider fixes'), spoken: 'Waiting for group positions.');
          return;
        }
        final dM = GeoMath.haversine(me.lat, me.lng, target.lat, target.lng);
        final dist = dM < 1000 ? '${dM.round()} m' : '${(dM / 1000).toStringAsFixed(1)} km';
        final first = StatusText.safetyNameOr(target.name, 'A rider');
        _showAnswer(
          AssistantAnswerView(
            title: '$first · $dist',
            detail: 'Route to group available',
            actionLabel: 'Route',
            onAction: () => routeGuideProvider?.call()?.routeToGroup(lat: target.lat, lng: target.lng, name: target.name),
          ),
          spoken: '$first is $dist away.',
        );
        return;

      default:
        return;
    }
  }

  void _onIncomingHazard(RoadHazardObservation obs) {
    if (_disposed) return;
    _evaluateHazardAnnouncement(obs);
  }

  void _onFix(TrackPoint fix) {
    if (_disposed) return;
    for (final obs in convoyService.roadHazards) {
      _evaluateHazardAnnouncement(obs, myLat: fix.lat, myLng: fix.lng, mySpeedKmh: fix.speedKmh);
    }
  }

  void _evaluateHazardAnnouncement(
    RoadHazardObservation obs, {
    double? myLat,
    double? myLng,
    double? mySpeedKmh,
    double? myHeading,
  }) {
    if (!_isFeatureOn('spokenReports')) return;
    if (!(settingsService?.hearRoadReports ?? true)) return;
    if (isSafetyInterruptActive) return;

    final uid = convoyService.myUserId;
    final me = uid == null ? null : convoyService.activeConvoy?.riders[uid];
    final lat = myLat ?? me?.lat;
    final lng = myLng ?? me?.lng;
    final speedKmh = mySpeedKmh ?? me?.speedKmh ?? 0.0;
    final heading = myHeading ?? me?.heading;
    if (lat == null || lng == null || (lat == 0 && lng == 0)) return;

    final type = SpokenRoadReportType.fromWire(obs.rawClassification.isNotEmpty ? obs.rawClassification : obs.classification.wireName);
    if (type == null) return;

    final should = RoadReportPolicy.shouldAnnounce(
      reportId: obs.eventId,
      announcedIds: _announcedHazardIds,
      isOwnReport: obs.eventId == _reportSentId,
      nowMs: _clock(),
      mutedUntilMs: _reportsMutedUntilMs,
      expiresAtMs: obs.expiresAt,
      riderLat: lat,
      riderLng: lng,
      riderSpeedKmh: speedKmh,
      riderHeadingDeg: heading,
      spotLat: obs.lat,
      spotLng: obs.lng,
      spotHeadingDeg: obs.heading,
    );
    if (!should) return;

    _announcedHazardIds.add(obs.eventId);
    final d = GeoMath.haversine(lat, lng, obs.lat, obs.lng);
    _heardReport = ActiveHeardReport(
      hazardId: obs.eventId,
      type: type,
      distanceM: RoadReportPolicy.roundedMeters(d),
      reporterFirstName: obs.reporterFirstName,
      lat: obs.lat,
      lng: obs.lng,
    );
    notifyListeners();
    _heardClearTimer?.cancel();
    _heardClearTimer = Timer(const Duration(seconds: 7), () {
      _heardReport = null;
      if (!_disposed) notifyListeners();
    });

    final spoken = RoadReportPolicy.spokenAnnouncement(
      type: type,
      distanceM: d,
      reporterFirstName: obs.reporterFirstName,
    );
    _speak(spoken, priority: VoicePriority.warning).ignore();
  }

  Future<void> _onIncomingVoiceNote(VoiceNoteEvent note) async {
    if (_disposed) return;
    if (!_isFeatureOn('voiceNotes')) return;
    if (!(settingsService?.hearVoiceNotes ?? true)) return;
    if (isSafetyInterruptActive) return;

    final ageMs = _clock() - note.sentAtMs;
    if (ageMs > RoadReportPolicy.offlineVoiceNoteExpiry.inMilliseconds) return;

    final ageMin = ageMs >= 60000 ? (ageMs / 60000).round() : 0;
    _playingNote = note;
    _playingNoteAgeText = ageMin >= 1 ? 'sent $ageMin min ago' : null;
    _phase = VoiceCommandPhase.voiceNote;
    notifyListeners();

    if (ageMin >= 1) {
      await _speak('${note.fromName}, sent $ageMin min ago.', priority: VoicePriority.important);
    }

    await _playOpusClip(note.audioBytes);

    _noteClearTimer?.cancel();
    _noteClearTimer = Timer(const Duration(seconds: 4), () {
      _playingNote = null;
      _playingNoteAgeText = null;
      if (_phase == VoiceCommandPhase.voiceNote) _phase = VoiceCommandPhase.idle;
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> _playOpusClip(Uint8List opusBytes) async {
    if (kIsWeb) return;
    try {
      await NativeVoiceEngine.setIntercomFocus(active: true);
      final caps = await VoiceCodecPlatform.instance.caps();
      if (!caps.decoder) return;
      final dec = await VoiceCodecPlatform.instance.openDecoder(sampleRate: AppConfig.audioSampleRate);
      if (dec == null) return;
      final packets = <Uint8List>[];
      var offset = 0;
      while (offset + 2 <= opusBytes.length) {
        final len = (opusBytes[offset] << 8) | opusBytes[offset + 1];
        offset += 2;
        if (len <= 0 || offset + len > opusBytes.length) break;
        packets.add(Uint8List.sublistView(opusBytes, offset, offset + len));
        offset += len;
      }
      if (packets.isNotEmpty) {
        final pcm = await VoiceCodecPlatform.instance.decode(dec, packets);
        if (pcm != null && pcm.isNotEmpty) {
          await FlutterPcmSound.setup(sampleRate: AppConfig.audioSampleRate, channelCount: 1);
          await FlutterPcmSound.feed(PcmArrayInt16(bytes: ByteData.sublistView(pcm)));
        }
      }
      await VoiceCodecPlatform.instance.closeDecoder(dec);
    } catch (_) {
    } finally {
      await NativeVoiceEngine.setIntercomFocus(active: false);
    }
  }

  /// [safetyAnswer] (v3.62 safety): the reply to a calm-alerts answer is said even while an alert is open (the
  /// safety interrupt mutes other replies then); without it "Your SOS is still on" would never be heard.
  void _showDone(String shortTitle, {required String spoken, bool safetyAnswer = false}) {
    _doneTitle = _cap4Words(shortTitle);
    _phase = VoiceCommandPhase.done;
    notifyListeners();
    _armAutoClear(seconds: 3);
    _speak(spoken, priority: VoicePriority.important, safetyAnswer: safetyAnswer).ignore();
  }

  void _showAnswer(AssistantAnswerView view, {required String spoken}) {
    _assistantAnswer = view;
    _phase = VoiceCommandPhase.assistantAnswer;
    notifyListeners();
    _armAutoClear(seconds: 8);
    _speak(spoken, priority: VoicePriority.important).ignore();
  }

  void _armAutoClear({required int seconds}) {
    _autoClearTimer?.cancel();
    _autoClearTimer = Timer(Duration(seconds: seconds), () {
      if (_disposed) return;
      if (_phase == VoiceCommandPhase.done ||
          _phase == VoiceCommandPhase.reportSent ||
          _phase == VoiceCommandPhase.assistantAnswer) {
        _phase = VoiceCommandPhase.idle;
        _assistantAnswer = null;
        notifyListeners();
      }
    });
  }

  Future<void> _speak(String text, {required VoicePriority priority, bool safetyAnswer = false}) async {
    if (voiceService == null) return;
    if (isSafetyInterruptActive && priority != VoicePriority.critical && !safetyAnswer) return;
    try {
      await voiceService!.speak(
        text,
        priority: priority,
        key: 'vc_${_clock()}',
      );
    } catch (_) {}
  }

  static String _cap4Words(String s) {
    final words = s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= 4) return words.join(' ');
    return words.take(4).join(' ');
  }

  void _cancelTransientTimers() {
    _listenTimeoutTimer?.cancel();
    _autoClearTimer?.cancel();
    _confirmTimer?.cancel();
    _sosTimer?.cancel();
  }

  void _cancelAllVoiceActivity() {
    _cancelTransientTimers();
    _heardClearTimer?.cancel();
    _noteClearTimer?.cancel();
    _pendingConfirmIntent = null;
    _confirmSecondsLeft = 0;
    _recognizer.stopListening().ignore();
    _releaseSpeechMic();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAllVoiceActivity();
    _fixSub?.cancel();
    _hazardSub?.cancel();
    _noteSub?.cancel();
    convoyService.removeListener(_checkSafetyPreemption);
    safetyService?.removeListener(_checkSafetyPreemption);
    _recognizer.dispose();
    super.dispose();
  }
}

/// v3.62 safety: the spoken answers of the calm-alerts voice commands (tests check the wording).
class VoiceCalmCopy {
  VoiceCalmCopy._();
  static const String ownSosStillOn = 'Your SOS is still on. Open the app to close it.';
  static const String sent = 'Sent.';
  static const String notSent = 'Not sent. Use the buttons on the screen.';
  static const String noCheck = 'No check to answer.';
  static const String noCheckSayHelp = 'No check to answer. Say CoRoute SOS if you need help.';
}
