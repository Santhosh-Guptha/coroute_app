import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/auth/email_verify_state.dart';

void main() {
  test('missing / malformed / not required = nothing to do', () {
    expect(EmailVerifyState.fromJson(null).required, isFalse);
    expect(EmailVerifyState.fromJson('x').required, isFalse);
    expect(EmailVerifyState.fromJson({'required': false, 'blocked': true}).blocked, isFalse);
  });
  test('grace period: banner with the date, never on the live ride', () {
    final d = DateTime(2026, 11, 25, 10).millisecondsSinceEpoch;
    final s = EmailVerifyState.fromJson({'required': true, 'deadline': d, 'blocked': false});
    expect(s.showBanner(onLiveRide: false), isTrue);
    expect(s.showBanner(onLiveRide: true), isFalse);
    expect(s.bannerTitle(DateTime(2026, 11, 18)), 'Confirm your e-mail by 25 Nov');
  });
  test('blocked: title says new rides, body says SOS still works', () {
    final s = EmailVerifyState.fromJson({'required': true, 'deadline': 5, 'blocked': true});
    expect(s.bannerTitle(DateTime(2026)), contains('new rides'));
    expect(s.bannerBody(), contains('SOS'));
  });
  test('send result words', () {
    expect(EmailVerifyState.sendResultMessage(reply: {'sent': true}), startsWith('Link sent'));
    expect(EmailVerifyState.sendResultMessage(reply: {'alreadyVerified': true}), contains('already confirmed'));
    expect(EmailVerifyState.sendResultMessage(errorCode: 'RATE_LIMITED'), contains('spam'));
    expect(EmailVerifyState.clearsBanner({'alreadyVerified': true}), isTrue);
  });
}
