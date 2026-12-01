import 'share_kit_models.dart';

/// Pure localized WhatsApp / SMS message formatter across English, Hindi, and Telugu.
///
/// Rules enforced here (matching gateway/src/share_kit_definitions.js & policy_terms.js):
///   - First line bold (`*...*`)
///   - At most 4 content lines + trailing link on its own final line
///   - Zero prices, coupons, renew/upgrade, or payment terms (Play neutral)
///   - Speed is never included
class ShareKitMessages {
  ShareKitMessages._();

  static String format(ShareItemPayload p, {ShareLanguage lang = ShareLanguage.en}) {
    final lines = switch (p.kind) {
      ShareItemKind.rideInvite => _rideInvite(p, lang),
      ShareItemKind.plannedTrip => _plannedTrip(p, lang),
      ShareItemKind.friendInvite => _friendInvite(p, lang),
      ShareItemKind.clubInvite => _clubInvite(p, lang),
      ShareItemKind.guardianLive => _guardianLive(p, lang),
      ShareItemKind.rideReport => _rideReport(p, lang),
      ShareItemKind.badge => _badge(p, lang),
    };
    final body = lines.where((l) => l.trim().isNotEmpty).take(4).toList();
    final link = p.link.trim();
    if (link.isNotEmpty) {
      body.add(link);
    }
    return body.join('\n');
  }

  static List<String> _rideInvite(ShareItemPayload p, ShareLanguage lang) {
    final title = p.title.trim().isEmpty ? 'CoRoute group ride' : p.title.trim();
    final when = p.whenText.trim();
    final code = p.code.trim();
    return switch (lang) {
      ShareLanguage.en => [
        '*Join my ride: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'Ride code: $code',
        'Tap the link to join on CoRoute.',
      ],
      ShareLanguage.hi => [
        '*मेरी राइड में जुड़ें: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'राइड कोड: $code',
        'CoRoute पर जुड़ने के लिए लिंक खोलें।',
      ],
      ShareLanguage.te => [
        '*నా రైడ్‌లో చేరండి: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'రైడ్ కోడ్: $code',
        'CoRoute లో చేరడానికి లింక్ తెరవండి.',
      ],
    };
  }

  static List<String> _plannedTrip(ShareItemPayload p, ShareLanguage lang) {
    final title = p.title.trim().isEmpty ? 'Weekend ride' : p.title.trim();
    final when = p.whenText.trim();
    final code = p.code.trim();
    return switch (lang) {
      ShareLanguage.en => [
        '*Upcoming ride: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'Code: $code · Reply Going in CoRoute.',
      ],
      ShareLanguage.hi => [
        '*आने वाली राइड: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'कोड: $code · CoRoute में जवाब दें।',
      ],
      ShareLanguage.te => [
        '*రాబోయే రైడ్: $title*',
        if (when.isNotEmpty) when,
        if (code.isNotEmpty) 'కోడ్: $code · CoRoute లో తెలపండి.',
      ],
    };
  }

  static List<String> _friendInvite(ShareItemPayload p, ShareLanguage lang) {
    final code = p.code.trim();
    return switch (lang) {
      ShareLanguage.en => [
        '*Ride together on CoRoute*',
        'Live group map, voice talk, and SOS alerts for the pack.',
        if (code.isNotEmpty) 'Friend code: $code',
      ],
      ShareLanguage.hi => [
        '*CoRoute पर साथ राइड करें*',
        'लाइव ग्रुप मैप, वॉयस टॉक और पैक सेफ्टी अलर्ट।',
        if (code.isNotEmpty) 'फ्रेंड कोड: $code',
      ],
      ShareLanguage.te => [
        '*CoRoute పై కలిసి రైడ్ చేద్దాం*',
        'లైవ్ గ్రూప్ మ్యాప్, వాయిస్ టాక్ మరియు సేఫ్టీ అలర్ట్స్.',
        if (code.isNotEmpty) 'ఫ్రెండ్ కోడ్: $code',
      ],
    };
  }

  static List<String> _clubInvite(ShareItemPayload p, ShareLanguage lang) {
    final club = p.title.trim().isEmpty ? 'Riding club' : p.title.trim();
    final city = p.city.trim();
    final code = p.code.trim();
    return switch (lang) {
      ShareLanguage.en => [
        '*Join my riding club: $club*',
        if (city.isNotEmpty) '$city · Group rides and rider updates.',
        if (code.isNotEmpty) 'Club code: $code',
      ],
      ShareLanguage.hi => [
        '*मेरे राइडिंग क्लब से जुड़ें: $club*',
        if (city.isNotEmpty) '$city · ग्रुप राइड्स और अपडेट।',
        if (code.isNotEmpty) 'क्लब कोड: $code',
      ],
      ShareLanguage.te => [
        '*మా రైడింగ్ క్లబ్‌లో చేరండి: $club*',
        if (city.isNotEmpty) '$city · గ్రూప్ రైడ్స్ మరియు అప్‌డేట్స్.',
        if (code.isNotEmpty) 'క్లబ్ కోడ్: $code',
      ],
    };
  }

  static List<String> _guardianLive(ShareItemPayload p, ShareLanguage lang) {
    return switch (lang) {
      ShareLanguage.en => [
        '*Follow my CoRoute ride live*',
        'See live ride updates until I reach safely.',
      ],
      ShareLanguage.hi => [
        '*मेरी CoRoute राइड लाइव देखें*',
        'जब तक मैं सुरक्षित पहुँचूँ, लाइव अपडेट देखें।',
      ],
      ShareLanguage.te => [
        '*నా CoRoute రైడ్‌ని లైవ్‌లో చూడండి*',
        'నేను సురక్షితంగా చేరే వరకు లైవ్ అప్‌డేట్ చూడండి.',
      ],
    };
  }

  static List<String> _rideReport(ShareItemPayload p, ShareLanguage lang) {
    final title = p.title.trim().isEmpty ? 'Today\'s ride' : p.title.trim();
    final stats = [
      if (p.distanceText.isNotEmpty) p.distanceText,
      if (p.durationText.isNotEmpty) p.durationText,
      if (p.memberCount > 1) '${p.memberCount} riders',
    ].join(' · ');
    return switch (lang) {
      ShareLanguage.en => [
        '*$title on CoRoute*',
        if (stats.isNotEmpty) stats,
        if ((p.cardConfig?.caption ?? '').trim().isNotEmpty) p.cardConfig!.caption.trim(),
      ],
      ShareLanguage.hi => [
        '*CoRoute पर राइड: $title*',
        if (stats.isNotEmpty) stats,
        if ((p.cardConfig?.caption ?? '').trim().isNotEmpty) p.cardConfig!.caption.trim(),
      ],
      ShareLanguage.te => [
        '*CoRoute పై రైడ్: $title*',
        if (stats.isNotEmpty) stats,
        if ((p.cardConfig?.caption ?? '').trim().isNotEmpty) p.cardConfig!.caption.trim(),
      ],
    };
  }

  static List<String> _badge(ShareItemPayload p, ShareLanguage lang) {
    final badge = p.title.trim().isEmpty ? 'CoRoute Milestone' : p.title.trim();
    return switch (lang) {
      ShareLanguage.en => [
        '*New riding milestone: $badge*',
        if (p.badgeMetric.isNotEmpty) '${p.badgeMetric} riding safe on CoRoute.',
      ],
      ShareLanguage.hi => [
        '*नया माइलस्टोन: $badge*',
        if (p.badgeMetric.isNotEmpty) '${p.badgeMetric} CoRoute के साथ सुरक्षित सफर।',
      ],
      ShareLanguage.te => [
        '*కొత్త మైలురాయి: $badge*',
        if (p.badgeMetric.isNotEmpty) 'CoRoute తో ${p.badgeMetric} సురక్షిత ప్రయాణం.',
      ],
    };
  }
}
