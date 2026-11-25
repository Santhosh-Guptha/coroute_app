/// v3.57.4 pre-ride phone check: is there an emergency contact an SOS / crash text can actually reach?
///
/// Every safety text (SOS, crash, missed check-in, battery note) goes to this number from the rider's own SIM.
/// A missing number, a number too short to dial, or the rider's OWN number means nobody outside the group is told.
/// Pure. Tests: test/ride_survivability_3574_test.dart.
enum EmergencyContactState { ok, missing, tooShort, ownNumber }

class EmergencyContactCheck {
  const EmergencyContactCheck._();

  static String _digits(String? v) => (v ?? '').replaceAll(RegExp(r'[^0-9]'), '');

  /// Last 10 digits: the same subscriber number with or without a country code or a leading 0.
  static String _tail(String d) => d.length > 10 ? d.substring(d.length - 10) : d;

  static EmergencyContactState assess({required String? contact, String? ownPhone}) {
    final c = _digits(contact);
    if (c.isEmpty) return EmergencyContactState.missing;
    if (c.length < 8) return EmergencyContactState.tooShort;
    final own = _digits(ownPhone);
    if (own.length >= 8 && _tail(own) == _tail(c)) return EmergencyContactState.ownNumber;
    return EmergencyContactState.ok;
  }

  /// The line the rider reads in the phone check.
  static String detail(EmergencyContactState s, {String? name}) {
    switch (s) {
      case EmergencyContactState.ok:
        final n = (name ?? '').trim();
        return n.isEmpty ? 'Set. SOS and crash texts go to this number.' : '$n gets your SOS and crash texts.';
      case EmergencyContactState.missing:
        return 'No emergency contact. After a crash or SOS only your group is told, nobody at home.';
      case EmergencyContactState.tooShort:
        return 'The emergency number looks incomplete. Texts and calls to it will fail.';
      case EmergencyContactState.ownNumber:
        return 'The emergency number is your own number. Choose someone who is not on this ride with your phone.';
    }
  }
}
