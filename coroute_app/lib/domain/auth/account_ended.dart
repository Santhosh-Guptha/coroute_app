/// v3.62 negative scenarios, part B #21: the account was deleted, blocked or put on hold while this phone was signed
/// in. Pure Dart: which gateway answers mean that (the codes every app build already signs out on), and the words
/// of the screen shown after the sign-out. A plain SESSION_INVALID (signed out elsewhere, the ride moved to another
/// phone, an expired session) is NOT an account end: it keeps the usual sign-in notice.
library;

enum AccountEndKind { deleted, blocked, onHold }

class AccountEnded {
  AccountEnded._();

  /// The kind for a gateway code, or null when the code is not about the account itself.
  static AccountEndKind? kindOf(String? code) {
    switch (code) {
      case 'ACCOUNT_GONE':
        return AccountEndKind.deleted;
      case 'ACCOUNT_BLOCKED':
        return AccountEndKind.blocked;
      case 'ACCOUNT_ON_HOLD':
        return AccountEndKind.onHold;
    }
    return null;
  }

  static bool isAccountEnd(String? code) => kindOf(code) != null;

  /// Coordinator decision (v3.62 part B): only a deleted or blocked account removes the rider's per-rider data from
  /// the phone. On hold is temporary: the data stays (already per rider, invisible to others; privacy zones live only
  /// on the phone), and the rider may come back.
  static bool purgesData(String? code) {
    final k = kindOf(code);
    return k == AccountEndKind.deleted || k == AccountEndKind.blocked;
  }

  static String title(AccountEndKind k) {
    switch (k) {
      case AccountEndKind.deleted:
        return 'This account was deleted';
      case AccountEndKind.blocked:
        return 'This account was blocked';
      case AccountEndKind.onHold:
        return 'This account is on hold';
    }
  }

  /// The explanation (the screen shows the gateway's own sentence above it when there is one).
  static String body(AccountEndKind k) {
    switch (k) {
      case AccountEndKind.deleted:
        return 'You were signed out because this CoRoute account no longer exists. Its rides, garage, saved places, '
            'privacy zones and notifications were removed from this phone. Your emergency contact and Medical ID stay '
            'on this phone for the lock screen.';
      case AccountEndKind.blocked:
        return 'You were signed out because an administrator blocked this account. Its garage, saved places, privacy '
            'zones and notifications were removed from this phone. Your emergency contact and Medical ID stay on '
            'this phone for the lock screen.';
      case AccountEndKind.onHold:
        return 'You were signed out because an administrator put this account on hold. Your garage, saved places and '
            'privacy zones stay on this phone for when the account is active again. Your emergency contact and '
            'Medical ID stay on this phone for the lock screen.';
    }
  }

  /// Subject of the help e-mail (no personal data: the rider writes the rest).
  static const String helpSubject = 'Help with my CoRoute account';

  /// A mailto link to [supportEmail], or null when the address is not known.
  static Uri? helpMail(String supportEmail) {
    final a = supportEmail.trim();
    if (a.isEmpty || !a.contains('@')) return null;
    return Uri(scheme: 'mailto', path: a, query: 'subject=${Uri.encodeComponent(helpSubject)}');
  }
}
