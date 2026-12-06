import '../notify/status_text.dart';

// v3.62 privacy fix (owner, 5 Dec 2026): chat shows display names by the short-name rule (StatusText.safetyName: the
// first name, "QA R." for a two-letter first word, never a surname), never usernames as the main label. Applies with
// every layout and with the switches off. Usernames stay only as ids (keys, profile links, the run grouping).
class ChatNames {
  ChatNames._();

  /// A message writer or a friend row: the short display name, else [fallback]. Never the username.
  static String person(String displayName, {String fallback = 'A rider'}) =>
      displayName.trim() == formerRider ? formerRider : StatusText.safetyNameOr(displayName, fallback);

  /// What the gateway sends for a writer whose account is gone (kept whole, not cut to "Former").
  static const String formerRider = 'Former rider';

  /// A direct chat's title: the gateway's `displayName` (v3.62), else its `subtitle` (the same rule on older
  /// gateways), else "Rider". Never the username the older `title` field carries.
  static String dm({String displayName = '', String subtitle = ''}) {
    final d = StatusText.safetyName(displayName);
    if (d.isNotEmpty) return d;
    final s = StatusText.safetyName(subtitle);
    return s.isNotEmpty ? s : 'Rider';
  }
}
