/// v3.63: the pure decision behind [FitRow] (lib/core/ui/fit_row.dart). Tested in test/fit_row_363_test.dart.
class FitRowSpec {
  FitRowSpec._();

  /// True when [n] children whose one-line widths are [needs] fit side by side in equal shares of [width].
  static bool fits(List<double> needs, double width, double gap) {
    if (needs.isEmpty) return true;
    if (!width.isFinite) return true;
    // A child that asks for infinite width (a full-width minimum size) never shares a row.
    if (needs.any((w) => !w.isFinite)) return false;
    final share = (width - gap * (needs.length - 1)) / needs.length;
    if (share <= 0) return false;
    for (final w in needs) {
      if (w > share + 0.5) return false;
    }
    return true;
  }
}

