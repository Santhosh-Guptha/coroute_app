/// v3.64 mandatory e-mail verification for accounts made before verify-first sign-up.
///
/// GET /me carries `emailVerify: {required, deadline, blocked}`. Older accounts get 7 days; after that the gateway
/// answers 403 EMAIL_VERIFY_REQUIRED when they start or join a NEW ride. Signing in, a ride in progress, SOS and every
/// safety feature are never blocked. Pure (no Flutter) so it is tested without the SDK.
class EmailVerifyState {
  final bool required;
  final int deadlineMs; // 0 = not set yet
  final bool blocked;

  const EmailVerifyState({this.required = false, this.deadlineMs = 0, this.blocked = false});

  static const none = EmailVerifyState();

  /// The gateway's error code for a ride refused until the e-mail is confirmed.
  static const blockedCode = 'EMAIL_VERIFY_REQUIRED';

  /// From the `/me` field; anything missing or malformed means "nothing to do" (never nags by mistake).
  static EmailVerifyState fromJson(Object? raw) {
    if (raw is! Map) return none;
    final req = raw['required'] == true;
    if (!req) return none;
    final d = raw['deadline'];
    final deadline = d is num ? d.toInt() : int.tryParse('$d') ?? 0;
    return EmailVerifyState(required: true, deadlineMs: deadline < 0 ? 0 : deadline, blocked: raw['blocked'] == true);
  }

  /// The home banner shows only when a confirmation is needed and never on the live-ride cockpit.
  bool showBanner({required bool onLiveRide}) => required && !onLiveRide;

  /// "Confirm your e-mail by 25 Nov" / "Confirm your e-mail to start new rides".
  String bannerTitle(DateTime now) {
    if (!required) return '';
    if (blocked) return 'Confirm your e-mail to start or join new rides';
    if (deadlineMs <= 0) return 'Please confirm your e-mail address';
    final d = DateTime.fromMillisecondsSinceEpoch(deadlineMs);
    return 'Confirm your e-mail by ${d.day} ${_months[d.month - 1]}';
  }

  String bannerBody() => blocked
      ? 'Your rides in progress and SOS still work. Tap Send link and open it from your inbox.'
      : 'We will send a link to your e-mail. Open it to confirm. Rides and SOS keep working.';

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Words for the answer of POST /me/email/verify-link (or its error code).
  static String sendResultMessage({Map? reply, String? errorCode}) {
    if (errorCode == 'RATE_LIMITED') return 'Several links were sent already. Check your inbox and spam folder.';
    if (errorCode != null) return 'Could not send the link right now. Try again in a minute.';
    if (reply != null && reply['alreadyVerified'] == true) return 'Your e-mail is already confirmed. Thank you.';
    if (reply != null && reply['sent'] == false) return 'A link was sent a moment ago. Check your inbox and spam folder.';
    return 'Link sent. Check your inbox (and spam folder).';
  }

  /// After a successful confirmation reply the banner hides at once.
  static bool clearsBanner(Map? reply) => reply != null && reply['alreadyVerified'] == true;
}
