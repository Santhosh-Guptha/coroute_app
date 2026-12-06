import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/ui/text_size.dart';

// v3.62 QA: in-app text size (owner, 6 Dec 2026).
void main() {
  test('Match my phone follows the phone, inside 0.85 to 1.3', () {
    expect(TextSizeChoice.phone.scaleFor(1.0), 1.0);
    expect(TextSizeChoice.phone.scaleFor(1.15), 1.15);
    expect(TextSizeChoice.phone.scaleFor(2.0), 1.3);
    expect(TextSizeChoice.phone.scaleFor(0.5), 0.85);
    expect(TextSizeChoice.phone.scaleFor(double.nan), 1.0);
  });
  test('fixed sizes ignore the phone', () {
    for (final p in [0.8, 1.0, 1.3, 2.0]) {
      expect(TextSizeChoice.small.scaleFor(p), 0.9);
      expect(TextSizeChoice.standard.scaleFor(p), 1.0);
      expect(TextSizeChoice.large.scaleFor(p), 1.15);
      expect(TextSizeChoice.largest.scaleFor(p), 1.3);
    }
  });
  test('parse: unknown or missing is Match my phone', () {
    expect(TextSizeChoice.parse(null), TextSizeChoice.phone);
    expect(TextSizeChoice.parse('huge'), TextSizeChoice.phone);
    expect(TextSizeChoice.parse('large'), TextSizeChoice.large);
  });
}
