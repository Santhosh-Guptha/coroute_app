import 'road_report_policy.dart';

/// Supported offline recognition languages (English first, then Hindi and Telugu).
enum VoiceLanguage {
  enIn('en-IN', 'English'),
  hiIn('hi-IN', 'हिन्दी'),
  teIn('te-IN', 'తెలుగు');

  final String bcp47;
  final String displayName;
  const VoiceLanguage(this.bcp47, this.displayName);

  static VoiceLanguage parse(String? raw) {
    final s = (raw ?? '').trim().toLowerCase();
    if (s.startsWith('hi')) return VoiceLanguage.hiIn;
    if (s.startsWith('te')) return VoiceLanguage.teIn;
    return VoiceLanguage.enIn;
  }
}

/// Risk level of a recognized command (rules 6, 7, 8).
enum VoiceRiskClass {
  safe,
  confirm,
  stoppedOnly,
  sos,
}

/// Complete offline fixed command grammar intents.
enum VoiceIntentKind {
  // Safety & Calm Alerts
  voiceSos,
  sosCancel,
  calmOk,
  calmNeedsHelp,
  calmCantSee,
  silenceSiren,
  confirmYes,
  wakePhraseOnly,

  // Ride & Group
  startRide,
  endRide,
  changeGroupRoute,
  regroup,
  wait,
  fuelStop,
  intercomOn,
  intercomOff,
  intercomToggle,
  talkToRide,
  talkToFriends,
  talkToNearby,
  friendsChannelOn,

  // Navigation & Handoff
  routeToGroup,
  nextStop,
  nearestFuel,
  nearestHospital,
  openExternalMaps,

  // Road Reports
  reportHazard,
  reportGone,
  muteReports,

  // Personal Assistant Questions
  askWhereGroup,
  askFuelRange,
  askWeather,
  askEta,
  askSunset,
  askSpeedLimit,

  // Own Settings & Quick Comms
  setSpeedAlert,
  volumeUp,
  volumeDown,
  directionsOn,
  directionsOff,
  nightMapOn,
  nightMapAuto,
  dataSaverOn,
  dataSaverOff,
  batterySaverOn,
  batterySaverOff,
  restReminder,
  callContact,
  readLastMessage,
  sendQuickReply,

  // Stopped-only safety guardrails (never executed while > 8 km/h)
  stopCrashDetection,
  stopSos,
  removeEmergencyContact,
  stopLocationSharing,
  deleteAnything,
  speedAlertOff,
}

/// One recognition hypothesis returned by the offline speech recognizer.
class SpeechCandidate {
  final String transcript;
  final double confidence;

  const SpeechCandidate(this.transcript, [this.confidence = 0.9]);
}

/// Parsed command intent and extracted arguments.
class VoiceIntent {
  final VoiceIntentKind kind;
  final VoiceRiskClass risk;
  final String matchedPhrase;
  final String rawTranscript;
  final double confidence;
  final String twoWordReply;
  final SpokenRoadReportType? reportType;
  final int? numberValue;
  final int? deltaValue;
  final String? argText;
  final String? confirmQuestion;

  const VoiceIntent({
    required this.kind,
    required this.risk,
    required this.matchedPhrase,
    required this.rawTranscript,
    required this.confidence,
    required this.twoWordReply,
    this.reportType,
    this.numberValue,
    this.deltaValue,
    this.argText,
    this.confirmQuestion,
  });

  bool get isSafetyCritical =>
      kind == VoiceIntentKind.voiceSos ||
      kind == VoiceIntentKind.sosCancel ||
      kind == VoiceIntentKind.calmOk ||
      kind == VoiceIntentKind.calmNeedsHelp ||
      kind == VoiceIntentKind.calmCantSee ||
      kind == VoiceIntentKind.silenceSiren;
}

enum VoiceParseStatus {
  matched,
  lowConfidence,
  ambiguous,
  unmatched,
}

class VoiceParseResult {
  final VoiceParseStatus status;
  final VoiceIntent? intent;
  final List<VoiceIntent> alternatives;
  final bool voiceNoteTriggered;
  final String cleanedTranscript;

  const VoiceParseResult({
    required this.status,
    this.intent,
    this.alternatives = const [],
    this.voiceNoteTriggered = false,
    this.cleanedTranscript = '',
  });
}

class _PhraseRule {
  final VoiceIntentKind kind;
  final VoiceRiskClass risk;
  final String reply;
  final List<String> phrases;
  final String? confirmQuestion;
  final SpokenRoadReportType? reportType;
  final String? argText;
  final int? deltaValue;
  final bool exactOnly;

  const _PhraseRule({
    required this.kind,
    required this.risk,
    required this.reply,
    required this.phrases,
    this.confirmQuestion,
    this.reportType,
    this.argText,
    this.deltaValue,
    this.exactOnly = false,
  });
}

/// Pure offline grammar matcher for English (`en-IN`), Hindi (`hi-IN`) & Telugu (`te-IN`).
class VoiceGrammar {
  VoiceGrammar._();

  static const double defaultMinConfidence = 0.55;
  static const double sosMinConfidence = 0.45;
  static const double ambiguityMargin = 0.12;
  static const int minSpeedAlertKmh = 20;
  static const int maxSpeedAlertKmh = 150;
  static const int speedAlertStepKmh = 5;

  /// Normalizes English, Devanagari (Hindi) and Telugu transcripts, preserving letters, marks and digits.
  static String normalize(String text) {
    final lower = text.toLowerCase().replaceAll("'", '').replaceAll('’', '');
    // Keep ASCII letters/digits, Unicode Devanagari (\u0900-\u097F), and Telugu (\u0C00-\u0C7F).
    final stripped = lower.replaceAll(
      RegExp(r'[^a-z0-9\u0900-\u097F\u0C00-\u0C7F\s]'),
      ' ',
    );
    return stripped.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Strips optional wake phrase prefix when evaluating a full utterance.
  static String stripWakePrefix(String clean) {
    for (final w in const [
      'hey coroute ',
      'hi coroute ',
      'ok coroute ',
      'हे कोराउट ',
      'హే కోరౌట్ ',
    ]) {
      if (clean.startsWith(w)) return clean.substring(w.length).trim();
    }
    return clean;
  }

  static bool startsWithWakePhrase(String raw) {
    final clean = normalize(raw);
    return clean == 'hey coroute' ||
        clean.startsWith('hey coroute ') ||
        clean == 'हे कोराउट' ||
        clean.startsWith('हे कोराउट ');
  }

  /// True when an unmatched utterance after "Say again?" requests recording a short group voice note.
  static bool isVoiceNotePrefix(String raw) {
    final clean = stripWakePrefix(normalize(raw));
    const prefixes = [
      'tell the group ',
      'tell group ',
      'message ',
      'send message ',
      'voice note ',
      'group ko bolo ',
      'ग्रुप को बोलो ',
      'గ్రూప్ కు చెప్పు ',
    ];
    for (final p in prefixes) {
      if (clean.startsWith(p) && clean.length > p.length + 1) return true;
    }
    return false;
  }

  /// Extracts body after "tell the group ..." or "message ..." for transcript preview.
  static String extractVoiceNoteBody(String raw) {
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    for (final p in const [
      'tell the group',
      'tell group',
      'send message',
      'voice note',
      'message',
      'group ko bolo',
      'ग्रुप को बोलो',
      'గ్రూప్ కు చెప్పు',
    ]) {
      if (lower.startsWith(p)) {
        return trimmed.substring(p.length).replaceFirst(RegExp(r'^[\s,:.-]+'), '').trim();
      }
    }
    return trimmed;
  }

  /// Extracts a speed alert number bounded to [20 .. 150] km/h in steps of 5.
  static int clampSpeedAlertKmh(int raw) {
    final bounded = raw.clamp(minSpeedAlertKmh, maxSpeedAlertKmh);
    final stepped = ((bounded / speedAlertStepKmh).round() * speedAlertStepKmh);
    return stepped.clamp(minSpeedAlertKmh, maxSpeedAlertKmh);
  }

  /// Convenience single-string match returning null if rejected, uncertain, or ambiguous.
  static VoiceIntent? match(String transcript, {double confidence = 0.9}) {
    final res = evaluate([SpeechCandidate(transcript, confidence)]);
    return res.status == VoiceParseStatus.matched ? res.intent : null;
  }

  /// Evaluates n-best speech recognition candidates per Rule 4 ("Never guess").
  static VoiceParseResult evaluate(
    List<SpeechCandidate> candidates, {
    double minConfidence = defaultMinConfidence,
  }) {
    if (candidates.isEmpty) {
      return const VoiceParseResult(status: VoiceParseStatus.unmatched);
    }

    final valid = <VoiceIntent>[];
    var bestClean = '';
    var topConfidence = 0.0;

    for (final c in candidates) {
      final clean = stripWakePrefix(normalize(c.transcript));
      if (clean.isEmpty) continue;
      if (bestClean.isEmpty) {
        bestClean = clean;
        topConfidence = c.confidence;
      }
      final parsedList = _matchAllNormalized(clean, rawTranscript: c.transcript, confidence: c.confidence);
      valid.addAll(parsedList);
    }

    if (valid.isEmpty) {
      if (bestClean.isNotEmpty && topConfidence < minConfidence) {
        return VoiceParseResult(
          status: VoiceParseStatus.lowConfidence,
          cleanedTranscript: bestClean,
        );
      }
      return VoiceParseResult(
        status: VoiceParseStatus.unmatched,
        voiceNoteTriggered: isVoiceNotePrefix(bestClean),
        cleanedTranscript: bestClean,
      );
    }

    // Deduplicate by (kind, reportType, argText) keeping highest score.
    final bySignature = <String, VoiceIntent>{};
    for (final intent in valid) {
      final sig = '${intent.kind.name}:${intent.reportType?.wireName ?? ''}:${intent.argText ?? ''}';
      final prev = bySignature[sig];
      if (prev == null || intent.confidence > prev.confidence) {
        bySignature[sig] = intent;
      }
    }
    final ranked = bySignature.values.toList()..sort((a, b) => b.confidence.compareTo(a.confidence));
    final top = ranked.first;

    final floor = top.kind == VoiceIntentKind.voiceSos ? sosMinConfidence : minConfidence;
    if (top.confidence < floor) {
      return VoiceParseResult(
        status: VoiceParseStatus.lowConfidence,
        alternatives: ranked,
        cleanedTranscript: bestClean,
      );
    }

    // Two distinct plausible intents close in score -> ask "Say again?" rather than guessing.
    if (ranked.length >= 2) {
      final second = ranked[1];
      if (second.kind != top.kind && (top.confidence - second.confidence) <= ambiguityMargin) {
        return VoiceParseResult(
          status: VoiceParseStatus.ambiguous,
          alternatives: ranked.take(2).toList(),
          cleanedTranscript: bestClean,
        );
      }
    }

    return VoiceParseResult(
      status: VoiceParseStatus.matched,
      intent: top,
      alternatives: ranked,
      cleanedTranscript: bestClean,
    );
  }

  static List<VoiceIntent> _matchAllNormalized(
    String clean, {
    required String rawTranscript,
    required double confidence,
  }) {
    final matches = <VoiceIntent>[];
    final hasDevanagari = RegExp(r'[\u0900-\u097F]').hasMatch(clean);
    final hasTelugu = RegExp(r'[\u0C00-\u0C7F]').hasMatch(clean);
    if (hasDevanagari && hasTelugu) {
      return matches;
    }

    // Wake phrase alone (no trailing command)
    if (clean == 'hey coroute' || clean == 'हे कोराउट' || clean == 'హే కోరౌట్') {
      matches.add(VoiceIntent(
        kind: VoiceIntentKind.wakePhraseOnly,
        risk: VoiceRiskClass.safe,
        matchedPhrase: clean,
        rawTranscript: rawTranscript,
        confidence: confidence,
        twoWordReply: 'Listening',
      ));
      return matches;
    }

    // Dynamic rule 1: "call <contact>" (strictly filtered against emergency + favourites in VoiceCommandService)
    final callMatch = RegExp(r'^(?:call|phone|dial|ring)\s+(.+)$').firstMatch(clean);
    if (callMatch != null) {
      final target = (callMatch.group(1) ?? '').trim();
      if (target.isNotEmpty) {
        matches.add(VoiceIntent(
          kind: VoiceIntentKind.callContact,
          risk: VoiceRiskClass.safe,
          matchedPhrase: 'call',
          rawTranscript: rawTranscript,
          confidence: confidence,
          twoWordReply: 'Calling $target',
          argText: target,
        ));
      }
    }

    // Dynamic rule 2: "speed alert <N>" / "speed limit <N>" (when not "off" / stoppedOnly)
    final offSpeed = clean.contains('speed alert off') ||
        clean.contains('turn off speed alert') ||
        clean.contains('disable speed alert') ||
        clean.contains('disable speed warning') ||
        clean.contains('speed warning off');
    if (offSpeed) {
      matches.add(VoiceIntent(
        kind: VoiceIntentKind.speedAlertOff,
        risk: VoiceRiskClass.stoppedOnly,
        matchedPhrase: 'speed alert off',
        rawTranscript: rawTranscript,
        confidence: confidence,
        twoWordReply: 'When stopped',
      ));
    } else {
      final speedMatch = RegExp(r'(?:speed\s+alert|set\s+speed\s+limit|speed\s+warning)\s+(\d{1,3})\b').firstMatch(clean);
      if (speedMatch != null) {
        final rawNum = int.tryParse(speedMatch.group(1)!) ?? 80;
        final clamped = clampSpeedAlertKmh(rawNum);
        matches.add(VoiceIntent(
          kind: VoiceIntentKind.setSpeedAlert,
          risk: VoiceRiskClass.safe,
          matchedPhrase: speedMatch.group(0)!,
          rawTranscript: rawTranscript,
          confidence: confidence,
          twoWordReply: 'Alert $clamped',
          numberValue: clamped,
        ));
      }
    }

    // Dynamic rule 3: "wait <N> minutes"
    final waitMinMatch = RegExp(r'wait\s+(\d+|one|two|three|five|ten)\s*(?:min|minute|minutes|मिनट)?').firstMatch(clean);
    if (waitMinMatch != null) {
      final token = waitMinMatch.group(1)!;
      final mins = switch (token) {
        'one' => 1,
        'two' => 2,
        'three' => 3,
        'five' => 5,
        'ten' => 10,
        _ => (int.tryParse(token) ?? 2).clamp(1, 15),
      };
      matches.add(VoiceIntent(
        kind: VoiceIntentKind.wait,
        risk: VoiceRiskClass.safe,
        matchedPhrase: waitMinMatch.group(0)!,
        rawTranscript: rawTranscript,
        confidence: confidence,
        twoWordReply: 'Wait sent',
        numberValue: mins,
      ));
    }

    // Stopped-only phrases checked BEFORE general phrases so safety-off commands never fall through
    for (final rule in _rules) {
      for (final p in rule.phrases) {
        final hit = rule.exactOnly ? (clean == p) : _containsWholePhrase(clean, p);
        if (hit) {
          // Rule 8 guard: single generic words ("help me", "emergency", "need help") MUST NEVER match SOS.
          if (rule.kind == VoiceIntentKind.voiceSos && !_isStrictVoiceSosPhrase(p)) {
            continue;
          }
          matches.add(VoiceIntent(
            kind: rule.kind,
            risk: rule.risk,
            matchedPhrase: p,
            rawTranscript: rawTranscript,
            confidence: clean == p ? confidence : (confidence * 0.96),
            twoWordReply: rule.reply,
            reportType: rule.reportType,
            deltaValue: rule.deltaValue,
            argText: rule.argText,
            confirmQuestion: rule.confirmQuestion,
          ));
          break;
        }
      }
    }

    if (matches.length <= 1) return matches;
    // Discard shorter matches wholly dominated by a longer phrase match in the same candidate
    // (e.g. "sab ruko" contains "ruko"; "అందరూ ఆగండి" contains "ఆగండి").
    final filtered = <VoiceIntent>[];
    for (final m in matches) {
      final dominated = matches.any((other) =>
          other != m &&
          other.matchedPhrase.length > m.matchedPhrase.length &&
          _containsWholePhrase(other.matchedPhrase, m.matchedPhrase));
      if (!dominated) filtered.add(m);
    }
    return filtered.isEmpty ? matches : filtered;
  }

  static bool _isStrictVoiceSosPhrase(String phrase) =>
      phrase == 'help help help' ||
      phrase == 'coroute sos' ||
      phrase == 'bachao bachao bachao' ||
      phrase == 'madad madad madad' ||
      phrase == 'बचाओ बचाओ बचाओ' ||
      phrase == 'मदद मदद मदद' ||
      phrase == 'sahayam sahayam sahayam' ||
      phrase == 'సహాయం సహాయం సహాయం';

  static bool _containsWholePhrase(String clean, String phrase) {
    if (clean == phrase) return true;
    final escaped = RegExp.escape(phrase);
    return RegExp('(?:^|\\s)$escaped(?:\\s|\$)').hasMatch(clean);
  }

  /// Fixed multilingual phrase catalogue (English, Hindi & Roman Hindi, Telugu & Roman Telugu).
  static final List<_PhraseRule> _rules = [
    // ---- Stopped-only blocked settings (Rule 7) ----
    _PhraseRule(
      kind: VoiceIntentKind.stopCrashDetection,
      risk: VoiceRiskClass.stoppedOnly,
      reply: 'When stopped',
      phrases: [
        'turn off crash detection',
        'switch off crash detection',
        'disable crash detection',
        'turn off crash alert',
        'crash detection off',
        'crash band karo',
        'क्रैश बंद करो',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.stopSos,
      risk: VoiceRiskClass.stoppedOnly,
      reply: 'When stopped',
      phrases: [
        'turn off sos',
        'switch off sos',
        'disable sos',
        'sos off',
        'sos band karo',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.removeEmergencyContact,
      risk: VoiceRiskClass.stoppedOnly,
      reply: 'When stopped',
      phrases: [
        'remove emergency contact',
        'delete emergency contact',
        'clear emergency contact',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.stopLocationSharing,
      risk: VoiceRiskClass.stoppedOnly,
      reply: 'When stopped',
      phrases: [
        'stop sharing location',
        'turn off location sharing',
        'stop location sharing',
        'hide my location',
        'location band karo',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.deleteAnything,
      risk: VoiceRiskClass.stoppedOnly,
      reply: 'When stopped',
      phrases: [
        'delete trip',
        'delete ride',
        'delete account',
        'delete history',
        'delete report',
        'delete review',
      ],
    ),

    // ---- Rule 8 Voice SOS (ONLY repeated help x3 or "coroute sos", ALWAYS 5 s countdown) ----
    _PhraseRule(
      kind: VoiceIntentKind.voiceSos,
      risk: VoiceRiskClass.sos,
      reply: 'Sending SOS',
      phrases: [
        'help help help',
        'coroute sos',
        'bachao bachao bachao',
        'madad madad madad',
        'बचाओ बचाओ बचाओ',
        'मदद मदद मदद',
        'sahayam sahayam sahayam',
        'సహాయం సహాయం సహాయం',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.sosCancel,
      risk: VoiceRiskClass.safe,
      reply: 'SOS cancelled',
      phrases: [
        'cancel',
        'cancel sos',
        'stop sos',
        'cancel alarm',
        'ruko cancel',
        'कैंसल',
        'రద్దు చెయ్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.confirmYes,
      risk: VoiceRiskClass.safe,
      reply: 'Confirmed',
      exactOnly: true,
      phrases: [
        'yes',
        'yeah',
        'yep',
        'confirm',
        'haan',
        'ji',
        'हाँ',
        'avunu',
        'అవును',
        'సరే',
      ],
    ),

    // ---- Calm Alerts responses by voice ----
    _PhraseRule(
      kind: VoiceIntentKind.calmOk,
      risk: VoiceRiskClass.safe,
      reply: 'Marked safe',
      phrases: [
        'im ok',
        'i am ok',
        'im okay',
        'i am okay',
        'he is ok',
        'hes ok',
        'he is okay',
        'coroute im ok',
        'all clear',
        'all good',
        'main theek hoon',
        'theek hai',
        'वो ठीक है',
        'मैं ठीक हूँ',
        'bagunna',
        'bagunnaru',
        'బాగున్నా',
        'బాగున్నారు',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.calmNeedsHelp,
      risk: VoiceRiskClass.safe,
      reply: 'Help sent',
      phrases: [
        'he needs help',
        'she needs help',
        'keep alert',
        'use madad chahiye',
        'मदद चाहिए',
        'సహాయం కావాలి',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.calmCantSee,
      risk: VoiceRiskClass.safe,
      reply: 'Noted unseen',
      phrases: [
        'cant see him',
        'cannot see him',
        'not in sight',
        'dikh nahi raha',
        'नहीं दिख रहा',
        'కనిపించడం లేదు',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.silenceSiren,
      risk: VoiceRiskClass.safe,
      reply: 'Siren muted',
      phrases: [
        'silence siren',
        'stop siren',
        'mute siren',
        'coroute silence',
        'siren band',
        'siren aapu',
      ],
    ),

    // ---- Risky Group Actions (Rule 6: spoken "yes" within 5 s) ----
    _PhraseRule(
      kind: VoiceIntentKind.endRide,
      risk: VoiceRiskClass.confirm,
      reply: 'Ride ended',
      confirmQuestion: 'End ride for everyone?',
      phrases: [
        'end ride',
        'end the ride',
        'end ride for everyone',
        'stop the ride',
        'ride khatam',
        'राइड खत्म करो',
        'రైడ్ ఆపేయండి',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.changeGroupRoute,
      risk: VoiceRiskClass.confirm,
      reply: 'Route updated',
      confirmQuestion: 'Change the group route?',
      phrases: [
        'change group route',
        'change the group route',
        'new group route',
        'change route',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.startRide,
      risk: VoiceRiskClass.confirm,
      reply: 'Ride started',
      confirmQuestion: 'Start the ride?',
      phrases: [
        'start ride',
        'start the ride',
        'ride shuru karo',
        'राइड शुरू करो',
        'రైడ్ ప్రారంభించు',
      ],
    ),

    // ---- Spoken Road Reports (all 10 fixed types + gone + mute) ----
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Speed breaker marked',
      reportType: SpokenRoadReportType.speedBreaker,
      phrases: [
        'speed breaker',
        'speed breaker ahead',
        'speed bump',
        'bump ahead',
        'breaker ahead',
        'speed breaker hai',
        'स्पीड ब्रेकर',
        'స్పీడ్ బ్రేకర్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Pothole marked',
      reportType: SpokenRoadReportType.pothole,
      phrases: [
        'pothole',
        'pothole ahead',
        'pot hole',
        'gaddha',
        'gadda',
        'गड्ढा',
        'గుంత',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Gravel marked',
      reportType: SpokenRoadReportType.gravel,
      phrases: [
        'gravel',
        'loose gravel',
        'gravel ahead',
        'stones on road',
        'kankad',
        'कंकड़',
        'కంకర',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Oil marked',
      reportType: SpokenRoadReportType.oil,
      phrases: [
        'oil',
        'oil spill',
        'oil ahead',
        'slippery oil',
        'tel gira hai',
        'ऑयल',
        'ఆయిల్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Water marked',
      reportType: SpokenRoadReportType.water,
      phrases: [
        'water',
        'waterlogging',
        'water on road',
        'flooded road',
        'paani bhara hai',
        'पानी',
        'నీరు',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Animal marked',
      reportType: SpokenRoadReportType.animal,
      phrases: [
        'animal',
        'animals ahead',
        'cow ahead',
        'dog on road',
        'cattle on road',
        'jaanwar',
        'जानवर',
        'జంతువు',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Police marked',
      reportType: SpokenRoadReportType.police,
      phrases: [
        'police',
        'police ahead',
        'police check',
        'speed trap',
        'traffic police',
        'पुलिस',
        'పోలీసులు',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Accident marked',
      reportType: SpokenRoadReportType.accident,
      phrases: [
        'accident ahead',
        'report accident',
        'crash ahead',
        'road accident',
        'hadssa',
        'एक्सीडेंट',
        'యాక్సిడెంట్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Road closed',
      reportType: SpokenRoadReportType.roadClosed,
      phrases: [
        'road closed',
        'road blocked',
        'rasta band',
        'रास्ता बंद',
        'రోడ్డు మూసివేత',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportHazard,
      risk: VoiceRiskClass.safe,
      reply: 'Vehicle marked',
      reportType: SpokenRoadReportType.brokenVehicle,
      phrases: [
        'broken vehicle',
        'broken down vehicle',
        'stalled truck',
        'stalled car',
        'khadi gaadi',
        'खड़ी गाड़ी',
        'చెడిపోయిన వాహనం',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.reportGone,
      risk: VoiceRiskClass.safe,
      reply: 'Vote sent',
      phrases: [
        'gone',
        'its gone',
        'hazard gone',
        'road clear',
        'chala gaya',
        'hat gaya',
        'हट गया',
        'వెళ్ళిపోయింది',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.muteReports,
      risk: VoiceRiskClass.safe,
      reply: 'Reports muted',
      phrases: [
        'mute reports',
        'quiet reports',
        'stop reports',
        'reports band karo',
        'रिपोर्ट बंद',
        'రిపోర్ట్స్ ఆపు',
      ],
    ),

    // ---- Ride & Group Quick Actions ----
    _PhraseRule(
      kind: VoiceIntentKind.regroup,
      risk: VoiceRiskClass.safe,
      reply: 'Regroup sent',
      phrases: [
        'regroup',
        'coroute regroup',
        'regroup convoy',
        'regroup here',
        'sab ruko',
        'सब रुको',
        'रीग्रुप',
        'అందరూ ఆగండి',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.wait,
      risk: VoiceRiskClass.safe,
      reply: 'Wait sent',
      phrases: [
        'wait',
        'wait for me',
        'please wait',
        'hold on',
        'ruko',
        'रुको',
        'ఆగండి',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.fuelStop,
      risk: VoiceRiskClass.safe,
      reply: 'Fuel sent',
      phrases: [
        'coroute fuel',
        'need fuel',
        'low fuel',
        'fuel stop',
        'petrol stop',
        'petrol chahiye',
        'पेट्रोल',
        'పెట్రోల్ కావాలి',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.intercomOn,
      risk: VoiceRiskClass.safe,
      reply: 'Mic on',
      phrases: [
        'intercom on',
        'open mic',
        'unmute mic',
        'mic on',
        'mic chalu',
        'माइक चालू',
        'మైక్ ఆన్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.intercomOff,
      risk: VoiceRiskClass.safe,
      reply: 'Mic off',
      phrases: [
        'intercom off',
        'mute mic',
        'close mic',
        'mic off',
        'mic band',
        'माइक बंद',
        'మైక్ ఆఫ్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.intercomToggle,
      risk: VoiceRiskClass.safe,
      reply: 'Mic toggled',
      phrases: [
        'coroute intercom',
        'intercom',
        'toggle mic',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.talkToRide,
      risk: VoiceRiskClass.safe,
      reply: 'Ride channel',
      phrases: [
        'talk to ride',
        'talk to group',
        'ride channel',
        'group channel',
        'switch to ride',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.talkToFriends,
      risk: VoiceRiskClass.safe,
      reply: 'Friends channel',
      phrases: [
        'talk to friends',
        'friends channel',
        'switch to friends',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.talkToNearby,
      risk: VoiceRiskClass.safe,
      reply: 'Nearby channel',
      phrases: [
        'talk to nearby',
        'nearby channel',
        'switch to nearby',
        'talk to nearby riders',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.friendsChannelOn,
      risk: VoiceRiskClass.safe,
      reply: 'Friends on',
      phrases: [
        'friends on',
        'turn friends on',
        'friends channel on',
      ],
    ),

    // ---- Navigation & Handoff ----
    _PhraseRule(
      kind: VoiceIntentKind.routeToGroup,
      risk: VoiceRiskClass.safe,
      reply: 'Routing group',
      phrases: [
        'route to group',
        'catch up to group',
        'go to group',
        'find the group',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.nextStop,
      risk: VoiceRiskClass.safe,
      reply: 'Next stop',
      phrases: [
        'next stop',
        'route to next stop',
        'अगला स्टॉप',
        'తరువాతి స్టాప్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.nearestFuel,
      risk: VoiceRiskClass.safe,
      reply: 'Nearest fuel',
      phrases: [
        'nearest fuel',
        'nearest petrol pump',
        'petrol bunk near me',
        'next fuel station',
        'find fuel',
        'paas mein petrol',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.nearestHospital,
      risk: VoiceRiskClass.safe,
      reply: 'Nearest hospital',
      phrases: [
        'nearest hospital',
        'hospital near me',
        'next hospital',
        'find hospital',
        'paas mein hospital',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.openExternalMaps,
      risk: VoiceRiskClass.safe,
      reply: 'Maps opened',
      argText: 'google',
      phrases: [
        'open in google maps',
        'open this route in google maps',
        'open google maps',
        'open maps',
        'google maps kholo',
        'గూగుల్ మ్యాప్స్ ఓపెన్ చెయ్',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.openExternalMaps,
      risk: VoiceRiskClass.safe,
      reply: 'Mappls opened',
      argText: 'mappls',
      phrases: [
        'open in mappls',
        'open mappls',
      ],
    ),

    // ---- Personal Assistant Offline Queries ----
    _PhraseRule(
      kind: VoiceIntentKind.askWhereGroup,
      risk: VoiceRiskClass.safe,
      reply: 'Group status',
      phrases: [
        'wheres the group',
        'where is the group',
        'how far is the group',
        'group kahan hai',
        'ग्रुप कहाँ है',
        'గ్రూప్ ఎక్కడ ఉంది',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.askFuelRange,
      risk: VoiceRiskClass.safe,
      reply: 'Fuel range',
      phrases: [
        'fuel range',
        'how much fuel',
        'how far on fuel',
        'kitna petrol bacha hai',
        'ईंधन रेंज',
        'పెట్రోల్ ఎంత ఉంది',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.askWeather,
      risk: VoiceRiskClass.safe,
      reply: 'Route weather',
      phrases: [
        'weather',
        'will it rain',
        'rain ahead',
        'temperature',
        'barish hogi kya',
        'मौसम',
        'వాతావరణం',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.askEta,
      risk: VoiceRiskClass.safe,
      reply: 'Arrival time',
      phrases: [
        'eta',
        'arrival time',
        'when do we arrive',
        'distance left',
        'how far left',
        'kitni door hai',
        'कितनी दूर',
        'ఎంత దూరం',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.askSunset,
      risk: VoiceRiskClass.safe,
      reply: 'Sunset time',
      phrases: [
        'sunset',
        'when is sunset',
        'when does it get dark',
        'sunset time',
        'सूर्यास्त',
        'సూర్యాస్తమయం',
      ],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.askSpeedLimit,
      risk: VoiceRiskClass.safe,
      reply: 'Speed limit',
      phrases: [
        'speed limit',
        'what is the speed limit',
        'limit here',
      ],
    ),

    // ---- Own Settings & Comms ----
    _PhraseRule(
      kind: VoiceIntentKind.setSpeedAlert,
      risk: VoiceRiskClass.safe,
      reply: 'Alert raised',
      deltaValue: 5,
      phrases: ['speed alert up', 'increase speed alert'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.setSpeedAlert,
      risk: VoiceRiskClass.safe,
      reply: 'Alert lowered',
      deltaValue: -5,
      phrases: ['speed alert down', 'lower speed alert'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.volumeUp,
      risk: VoiceRiskClass.safe,
      reply: 'Volume up',
      phrases: ['volume up', 'louder', 'awaz badhao', 'आवाज़ बढ़ाओ', 'వాల్యూమ్ పెంచు'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.volumeDown,
      risk: VoiceRiskClass.safe,
      reply: 'Volume down',
      phrases: ['volume down', 'quieter', 'lower volume', 'awaz kam karo', 'आवाज़ कम', 'వాల్యూమ్ తగ్గించు'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.directionsOn,
      risk: VoiceRiskClass.safe,
      reply: 'Directions on',
      phrases: ['directions on', 'voice turns on', 'unmute directions'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.directionsOff,
      risk: VoiceRiskClass.safe,
      reply: 'Directions muted',
      phrases: ['directions off', 'mute directions', 'quiet directions', 'turns off'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.nightMapOn,
      risk: VoiceRiskClass.safe,
      reply: 'Night map',
      phrases: ['night map', 'dark map', 'dark mode', 'night mode'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.nightMapAuto,
      risk: VoiceRiskClass.safe,
      reply: 'Day map',
      phrases: ['day map', 'light map', 'auto map'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.dataSaverOn,
      risk: VoiceRiskClass.safe,
      reply: 'Data saved',
      phrases: ['data saver on', 'enable data saver'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.dataSaverOff,
      risk: VoiceRiskClass.safe,
      reply: 'Data normal',
      phrases: ['data saver off', 'disable data saver'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.batterySaverOn,
      risk: VoiceRiskClass.safe,
      reply: 'Battery saved',
      phrases: ['battery saver on', 'enable battery saver'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.batterySaverOff,
      risk: VoiceRiskClass.safe,
      reply: 'Battery normal',
      phrases: ['battery saver off', 'disable battery saver'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.restReminder,
      risk: VoiceRiskClass.safe,
      reply: 'Break timer',
      phrases: ['rest reminder', 'break reminder', 'when is next break'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.readLastMessage,
      risk: VoiceRiskClass.safe,
      reply: 'Last message',
      phrases: ['read last message', 'read message', 'last message', 'new message'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.sendQuickReply,
      risk: VoiceRiskClass.safe,
      reply: 'Reply sent',
      argText: 'onmyway',
      phrases: ['reply on my way', 'say on my way'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.sendQuickReply,
      risk: VoiceRiskClass.safe,
      reply: 'Reply sent',
      argText: 'wait',
      phrases: ['reply wait', 'reply wait for me'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.sendQuickReply,
      risk: VoiceRiskClass.safe,
      reply: 'Reply sent',
      argText: 'ok',
      phrases: ['reply im ok', 'reply i am ok', 'reply okay'],
    ),
    _PhraseRule(
      kind: VoiceIntentKind.sendQuickReply,
      risk: VoiceRiskClass.safe,
      reply: 'Reply sent',
      argText: 'arrived',
      phrases: ['reply arrived', 'say arrived'],
    ),
  ];
}
