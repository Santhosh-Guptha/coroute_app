// v3.62 profile city and bio (owner, 4 Dec 2026; gateway src/profile_share.js cleanCity / cleanBio). Pure Dart: the
// same rules the gateway checks, so the Edit profile screen can say what is wrong before Save. The gateway stays the
// judge (it also refuses selling words and abusive words, which are not listed in the app: it shows the gateway's
// message). v3.62 negative-scenario fixes 12 / 13: phone numbers in any disguise, @handles and contact ids, and a city
// that is an address are checked by TextGuard (the copy of gateway/src/text_guard.js).
library;

import 'text_guard_v362.dart';

class ProfileAbout {
  ProfileAbout._();

  static const int cityMax = 40;
  static const int bioMax = 160;

  // Control, invisible and text-direction characters (as the gateway); joiners U+200C / U+200D stay (Indian scripts).
  static final RegExp _invisible = RegExp('[\u0000-\u001F\u007F-\u009F\u2028\u2029\u200B\u200E\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]');
  static final RegExp _city = RegExp(r"^[\p{L}\p{M}][\p{L}\p{M} .'-]*$", unicode: true);
  static final RegExp _email = RegExp(r'[^\s@]+@[^\s@]+\.[^\s@]+');
  static final RegExp _link = RegExp(
    r'(https?://|\bwww\.|\b(wa|t)\.me\b|\bbit\.ly\b|\b[a-z0-9-]+\.(com|in|net|org|io|co|me|ly|app|link|xyz|info|biz|gg|to|site|online|shop|store)\b(/|\s|$))',
    caseSensitive: false,
  );

  /// Plain text on one line: invisible characters out, spaces collapsed, trimmed.
  static String clean(String v) => v.replaceAll(_invisible, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Characters as the rider counts them (an emoji is one).
  static int length(String v) => clean(v).runes.length;

  /// The live counter under the bio ("42/160").
  static String bioCounter(String v) => '${length(v)}/$bioMax';

  /// Null when fine (empty clears the city).
  static String? cityError(String v) {
    final s = clean(v);
    if (s.isEmpty) return null;
    if (s.runes.length > cityMax) return 'Use at most $cityMax characters for your city.';
    if (TextGuard.cityTooExact(s)) return cityTooExactMessage;
    if (!_city.hasMatch(s)) return 'Use a town or city name: letters only, no numbers.';
    return null;
  }

  /// The hint under the city field.
  static const String cityHint = 'Town or city only';

  /// 422 CITY_TOO_EXACT (the gateway's words).
  static const String cityTooExactMessage = 'Town or city only, please: no house numbers, pin codes or street names.';

  /// 422 TEXT_NOT_ALLOWED when the gateway sends no message of its own.
  static const String textNotAllowedMessage = 'Please change the wording: some words are not allowed on CoRoute.';

  /// A phone number in any disguise (digit words, spaced digits, keycap emoji, other-script numerals; 7+ digits in a run).
  static bool hasPhone(String v) => TextGuard.hasPhoneLike(v);

  /// Null when fine (empty clears the bio).
  static String? bioError(String v) {
    final s = clean(v);
    if (s.isEmpty) return null;
    if (s.runes.length > bioMax) return 'Keep your bio to $bioMax characters.';
    if (_email.hasMatch(s)) return 'Leave e-mail addresses out of your bio. Riders reach you through CoRoute.';
    if (hasPhone(s)) return 'Leave phone numbers out of your bio. Riders reach you through CoRoute.';
    if (_link.hasMatch(s)) return 'Leave links out of your bio.';
    if (TextGuard.hasContactHandle(s)) return 'Leave social media handles and contact ids out of your bio. Riders reach you through CoRoute.';
    return null;
  }

  /// The refusal code the gateway would give ([cityError] / [bioError] non-null), for the shared case table.
  static String? cityCode(String v) {
    final s = clean(v);
    if (s.isEmpty) return null;
    if (s.runes.length > cityMax) return 'BAD_CITY';
    if (TextGuard.cityTooExact(s)) return 'CITY_TOO_EXACT';
    return _city.hasMatch(s) ? null : 'BAD_CITY';
  }

  static String? bioCode(String v) {
    final s = clean(v);
    if (s.isEmpty) return null;
    if (s.runes.length > bioMax) return 'BIO_TOO_LONG';
    if (_email.hasMatch(s) || hasPhone(s)) return 'BIO_CONTACT';
    if (_link.hasMatch(s)) return 'BIO_LINK';
    if (TextGuard.hasContactHandle(s)) return 'BIO_CONTACT';
    return null;
  }

  /// Null when fine: 2 to 40 characters, no @ (the gateway's callsign rule).
  static String? nameError(String v) {
    final s = v.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (s.length < 2 || s.length > 40) return 'Use 2 to 40 characters for your name.';
    if (s.contains('@')) return 'Your name cannot contain @.';
    return null;
  }
}
