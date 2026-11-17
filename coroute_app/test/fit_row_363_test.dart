import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/ui/fit_row_spec.dart';

/// v3.63: buttons share a row only when every label fits on one line in its share (no "Ride s…" / "Plan g…").
void main() {
  // Phone widths in logical pixels after the bar's 16 px gutters; label widths measured at the given text scale.
  test('411 dp phone, normal text: two buttons side by side', () => expect(FitRowSpec.fits([150, 180], 411 - 32, 12), isTrue));
  test('the screenshot case: 360 dp phone, big text, Ride solo + Plan group ride: stacked', () {
    expect(FitRowSpec.fits([150 * 1.3, 205 * 1.3], 360 - 32, 12), isFalse);
  });
  test('large display size (320 dp width): stacked', () => expect(FitRowSpec.fits([140, 190], 320 - 32, 12), isFalse));
  test('tablet: side by side even with big text', () => expect(FitRowSpec.fits([195, 266], 800 - 48, 12), isTrue));
  test('equal shares: one long label alone forces stacking', () => expect(FitRowSpec.fits([60, 300], 400, 12), isFalse));
  test('three buttons', () {
    expect(FitRowSpec.fits([100, 100, 100], 340, 8), isTrue);
    expect(FitRowSpec.fits([100, 100, 120], 340, 8), isFalse);
  });
  test('full-width minimum size never shares a row', () => expect(FitRowSpec.fits([double.infinity, 50], 600, 8), isFalse));
  test('unbounded width: a row', () => expect(FitRowSpec.fits([500, 500], double.infinity, 8), isTrue));
  test('empty and single', () {
    expect(FitRowSpec.fits([], 100, 8), isTrue);
    expect(FitRowSpec.fits([90], 100, 8), isTrue);
    expect(FitRowSpec.fits([120], 100, 8), isFalse);
  });
  test('rounding: half a pixel of slack', () => expect(FitRowSpec.fits([158.4, 158.4], 328, 12), isTrue));
  test('no room at all', () => expect(FitRowSpec.fits([10, 10], 10, 12), isFalse));
}
