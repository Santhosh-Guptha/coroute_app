import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/diagnostics/device_profile.dart';

void main() {
  test('only allowed keys, no identifiers', () {
    final p = DeviceProfile.clean({
      'platform': 'android', 'model': 'Pixel 7', 'sdkInt': 35, 'pixelRatio': 2.62537, 'imei': '356938035643809',
      'androidId': 'abc', 'phone': '+91', 'locale': ' ', 'powerSaveMode': true, 'timeZone': null,
    });
    expect(p.keys.toSet(), {'platform', 'model', 'sdkInt', 'pixelRatio', 'powerSaveMode'});
    expect(p['pixelRatio'], 2.63);
  });
  test('send only on change or after a week', () {
    final a = DeviceProfile.signature({'b': 1, 'a': 'x'});
    expect(a, DeviceProfile.signature({'a': 'x', 'b': 1}));
    expect(DeviceProfile.shouldSend(sig: a, lastSig: a, lastSentMs: 0, nowMs: 1000), isFalse);
    expect(DeviceProfile.shouldSend(sig: a, lastSig: 'other', lastSentMs: 0, nowMs: 1000), isTrue);
    expect(DeviceProfile.shouldSend(sig: a, lastSig: a, lastSentMs: 0, nowMs: 8 * 86400000), isTrue);
  });
  test('permission levels', () {
    expect(DeviceProfile.level('permanentlyDenied'), 'deniedForever');
    expect(DeviceProfile.level(null), 'unknown');
  });
}
