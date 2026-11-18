import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/auth/signout_record.dart';

void main() {
  const now = 1800000000000;
  test('round trip; the path keeps only its first segment (no ids, no query)', () {
    const r = SignOutRecord(cause: 'server_ended', code: 'SESSION_INVALID', path: '/convoys/G-123/status?x=1', at: now, build: 10036, riding: true);
    final back = SignOutRecord.decode(r.encode())!;
    expect(back.cause, 'server_ended');
    expect(back.path, '/convoys');
    expect(back.riding, isTrue);
  });
  test('a user sign-out is expected; a server end is not', () {
    expect(const SignOutRecord(cause: 'user', at: now).unexpected, isFalse);
    expect(const SignOutRecord(cause: 'forced_password', at: now).unexpected, isFalse);
    expect(const SignOutRecord(cause: 'server_ended', at: now).unexpected, isTrue);
  });
  test('junk never throws', () {
    expect(SignOutRecord.decode('x'), isNull);
    expect(SignOutRecord.decode('{"cause":1}'), isNull);
    expect(SignOutRecord.decode(null), isNull);
  });
  test('fresh for 7 days only', () {
    expect(const SignOutRecord(cause: 'x', at: now - 3600000).fresh(now), isTrue);
    expect(const SignOutRecord(cause: 'x', at: now - 8 * 86400000).fresh(now), isFalse);
  });
  test('clean path edge cases', () {
    expect(SignOutRecord.cleanPath(''), '');
    expect(SignOutRecord.cleanPath('/me'), '/me');
  });
}
