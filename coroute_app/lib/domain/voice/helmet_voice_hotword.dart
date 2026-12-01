import 'voice_grammar.dart';

enum HelmetVoiceHotword {
  imOk,
  emergency,
  fuel,
  regroup,
  intercom,
  silenceSiren,
}

class HotwordMatch {
  final HelmetVoiceHotword hotword;
  final String matchedPhrase;
  final double confidence;
  final String confirmationSpeech;

  const HotwordMatch({
    required this.hotword,
    required this.matchedPhrase,
    required this.confidence,
    required this.confirmationSpeech,
  });

  @override
  String toString() => 'HotwordMatch($hotword, "$matchedPhrase", ${(confidence * 100).round()}%)';
}

/// Thin compatibility adapter over [VoiceGrammar] for legacy helmet hotword callers.
///
/// Safety fix (v3.58.3): generic single phrases ("emergency", "mayday", "need help", "help me",
/// "distress", "send help") are intentionally removed from the SOS intent. Only "help help help"
/// and "CoRoute SOS" trigger the cancellable 5 s SOS countdown.
class HelmetVoiceMatcher {
  static String normalize(String text) => VoiceGrammar.normalize(text);

  static HotwordMatch? match(String transcript) {
    final clean = normalize(transcript);
    if (clean.isEmpty) return null;

    // Preserve explicit siren-silence phrases for conscious crash check-in.
    for (final p in const ['im conscious', 'i am conscious', 'quiet']) {
      if (clean == p || clean.contains(p)) {
        return HotwordMatch(
          hotword: HelmetVoiceHotword.silenceSiren,
          matchedPhrase: p,
          confidence: clean == p ? 1.0 : 0.85,
          confirmationSpeech: 'Bystander siren silenced.',
        );
      }
    }

    final parsed = VoiceGrammar.match(transcript);
    if (parsed == null) return null;

    switch (parsed.kind) {
      case VoiceIntentKind.voiceSos:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.emergency,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: 'Sending SOS in 5. Say cancel to stop.',
        );
      case VoiceIntentKind.sosCancel:
      case VoiceIntentKind.calmOk:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.imOk,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: 'Marked safe',
        );
      case VoiceIntentKind.silenceSiren:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.silenceSiren,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: 'Siren muted',
        );
      case VoiceIntentKind.fuelStop:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.fuel,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: 'Fuel sent',
        );
      case VoiceIntentKind.regroup:
      case VoiceIntentKind.wait:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.regroup,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: parsed.twoWordReply,
        );
      case VoiceIntentKind.intercomOn:
      case VoiceIntentKind.intercomOff:
      case VoiceIntentKind.intercomToggle:
        return HotwordMatch(
          hotword: HelmetVoiceHotword.intercom,
          matchedPhrase: parsed.matchedPhrase,
          confidence: parsed.confidence,
          confirmationSpeech: parsed.twoWordReply,
        );
      default:
        return null;
    }
  }
}
