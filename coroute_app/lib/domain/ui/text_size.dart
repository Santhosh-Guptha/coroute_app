// v3.62 QA (owner, 6 Dec 2026: "text looks very compact and tight; try other text sizes and set it in the app itself"):
// the rider's text size inside CoRoute. Pure rules, no Flutter.

/// The rider's text size choice. [phone] (default) follows the phone's own setting, honoured up to [maxScale]
/// (every screen is laid out for it); the others are fixed sizes that ignore the phone setting.
enum TextSizeChoice {
  phone('phone', 'Match my phone', 'Uses the text size from your phone settings'),
  small('small', 'Small', 'More fits on each screen'),
  standard('standard', 'Standard', 'The size CoRoute is designed at'),
  large('large', 'Large', 'Easier to read on the move'),
  largest('largest', 'Largest', 'Biggest text; some screens scroll more');

  const TextSizeChoice(this.id, this.label, this.sub);
  final String id;
  final String label;
  final String sub;

  /// Lowest and highest scale the app lays out for.
  static const double minScale = 0.85;
  static const double maxScale = 1.3;

  static TextSizeChoice parse(String? id) {
    for (final c in values) {
      if (c.id == id) return c;
    }
    return phone;
  }

  /// The text scale to use, given the phone's own scale.
  double scaleFor(double phoneScale) {
    final s = switch (this) {
      phone => phoneScale.isFinite && phoneScale > 0 ? phoneScale : 1.0,
      small => 0.9,
      standard => 1.0,
      large => 1.15,
      largest => 1.3,
    };
    return s.clamp(minScale, maxScale).toDouble();
  }
}
