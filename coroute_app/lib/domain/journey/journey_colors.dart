import 'dart:math' as math;

/// v3.65 ride journey colours, reduced in v3.57.6 (owner: the journey screens must follow the app theme).
///
/// The journey SCREENS no longer have a palette of their own: they take every colour from the app theme
/// (lib/presentation/journey/journey_palette.dart, `JP`), made readable with [readable]. What is left here:
/// - the time-of-day route colours (data, drawn over a halo so they read on light and dark tiles);
/// - the exported 9:16 share image's night palette (a picture, the same in both themes, `JPShare`);
/// - the WCAG maths ([contrast], [readable], [inkOn]) as ARGB ints so the rules are unit tested without
///   Flutter (test/journey_v365_test.dart, test/journey_theme_3576_test.dart).
class JourneyColors {
  JourneyColors._();

  // Share image (night) palette.
  static const int bg = 0xFF12161B;
  static const int bgDeep = 0xFF0D1216;
  static const int card2 = 0xFF262D35;
  static const int border = 0xFF333A44;
  static const int text = 0xFFEDEAE4;
  static const int muted = 0xFFA7A39B;
  static const int night = 0xFF7AA7F0;
  static const int amber = 0xFFE9A55B;
  static const int gold = 0xFFFFD43B;

  /// Ink on [gold] / [amber] fills in the share image.
  static const int onAccent = 0xFF12161B;

  /// Route line by time of day: night blue → sunrise amber → day gold → evening rose.
  static const int routeNight = 0xFF4C6EF5;
  static const int routeDawn = 0xFFF59F00;
  static const int routeDay = 0xFFFFD43B;
  static const int routeEvening = 0xFFE07A8F;

  /// Halo drawn under the route on light / dark tiles (each route colour ≥ 3:1 on it).
  static const int haloLight = 0xFF1E2227;
  static const int haloDark = 0xFF0D1216;

  static double _lin(int c8) {
    final c = c8 / 255.0;
    return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  /// WCAG relative luminance of an opaque ARGB colour.
  static double luminance(int argb) => 0.2126 * _lin((argb >> 16) & 0xFF) + 0.7152 * _lin((argb >> 8) & 0xFF) + 0.0722 * _lin(argb & 0xFF);

  /// WCAG contrast ratio (1..21).
  static double contrast(int a, int b) {
    final la = luminance(a), lb = luminance(b);
    final hi = math.max(la, lb), lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  /// [fg] moved toward [toward] (the theme's text colour) in small steps until it reaches [min]:1 on every
  /// colour in [on]. A theme accent that already passes comes back unchanged.
  static int readable(int fg, List<int> on, int toward, {double min = 4.5}) {
    bool ok(int c) => on.every((b) => contrast(c, b) >= min);
    if (ok(fg)) return fg;
    for (var i = 1; i <= 20; i++) {
      final c = _lerp(fg, toward, i / 20);
      if (ok(c)) return c;
    }
    return toward;
  }

  /// Black or white ink on a filled [fill], whichever has more contrast.
  static int inkOn(int fill) => contrast(0xFF000000, fill) >= contrast(0xFFFFFFFF, fill) ? 0xFF000000 : 0xFFFFFFFF;

  static int _lerp(int a, int b, double t) {
    int ch(int sh) => ((((a >> sh) & 0xFF) * (1 - t)) + (((b >> sh) & 0xFF) * t)).round() & 0xFF;
    return 0xFF000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }
}
