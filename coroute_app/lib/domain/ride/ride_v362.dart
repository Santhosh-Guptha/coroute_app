/// v3.62 wave 7 (design canvas "CoRoute v3.62 Redesign", boards Ride_*): the pure rules behind the live ride re-skin.
///
/// Layout and look only: nothing here decides whether an alert shows, when it is spoken, or what is sent. These
/// functions only name and colour data the cockpit already has, so the screens and the tests share one answer.
library;

/// The board's pill moods: "Green = fine, amber = look, red = act now" (Ride_Pills).
enum RideMood { fine, look, act, neutral }

/// A cockpit status pill's mood from the flags the pill already carries. A critical pill is always red, a warning
/// always amber; nothing is ever folded or hidden by its mood (the board's "+2" folding is not built).
RideMood rideMoodOf({bool warn = false, bool critical = false, bool fine = false}) {
  if (critical) return RideMood.act;
  if (warn) return RideMood.look;
  if (fine) return RideMood.fine;
  return RideMood.neutral;
}

/// The two pack alerts the Ride_Alerts board re-draws (SEPARATED and STOPPED). Every other alert keeps its card.
enum PackAlertKind {
  /// Another rider is far from the group (shown to the lead and the sweeper).
  separated,

  /// I am far from the group.
  separatedMe,

  /// Another rider has been stopped (shown to the lead and the sweeper).
  stopped,
}

/// Which pack alert a cockpit alert key is (`SEPARATED:<userId>` / `STOPPED:<userId>`, from AlertPolicy), or null.
PackAlertKind? packAlertKindOf(String key, String myUserId) {
  final subject = packAlertSubject(key);
  if (subject == null) return null;
  if (key.startsWith('STOPPED:')) return subject == myUserId ? null : PackAlertKind.stopped;
  return subject == myUserId ? PackAlertKind.separatedMe : PackAlertKind.separated;
}

/// The rider a pack alert is about, or null when [key] is not a pack alert.
String? packAlertSubject(String key) {
  for (final p in const ['SEPARATED:', 'STOPPED:']) {
    if (key.startsWith(p) && key.length > p.length) return key.substring(p.length);
  }
  return null;
}

/// Up to two capital letters for a rider's round badge ("Ravi Sharma" → "RS", "kiran" → "K"). Never empty.
String riderInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final first = parts.first.characters1;
  if (parts.length == 1) return first.toUpperCase();
  return (first + parts.last.characters1).toUpperCase();
}

extension on String {
  /// The first user-visible character (keeps a surrogate pair whole).
  String get characters1 {
    if (isEmpty) return '';
    final c = codeUnitAt(0);
    return (c >= 0xD800 && c <= 0xDBFF && length > 1) ? substring(0, 2) : substring(0, 1);
  }
}

/// The caps tag a riding role gets on the boards: LEAD, SWEEPER, or null (middle riders carry no tag).
String? rideRoleTag({required bool lead, required bool sweeper}) {
  if (lead) return 'LEAD';
  if (sweeper) return 'SWEEPER';
  return null;
}
