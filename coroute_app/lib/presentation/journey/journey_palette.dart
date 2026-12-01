import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui_tokens.dart';
import '../../domain/journey/journey_colors.dart';
import '../../domain/journey/journey_insights.dart';

/// v3.65 ride journey colours and text styles.
///
/// v3.57.6 theme alignment (owner: the journey screens did not match the app): every colour here is a
/// getter over the app theme ([AppTheme], light or dark), so the journey screens follow the rider's theme
/// like the rest of the app. Primary actions use [action] (the app's primary teal); amber is used only as
/// the app's accent (stops, sunrise, notes). The time-of-day route colours stay fixed (they are data, drawn
/// with a halo so they read on light and dark tiles). The exported share image keeps its own night palette
/// ([JPShare]).
class JP {
  JP._();

  static Color get bg => AppTheme.background;
  static Color get bgDeep => AppTheme.surfaceAlt;
  static Color get card => AppTheme.surface;
  static Color get card2 => AppTheme.surfaceAlt;
  static Color get border => AppTheme.border;
  static Color get text => AppTheme.textPrimary;
  static Color get muted => AppTheme.textMuted;

  /// Primary action (filled buttons, links, selected chips): the app's primary.
  static Color get action => AppTheme.primary;
  static Color get onAction => AppTheme.onPrimary;
  static Color get actionSoft => AppTheme.primarySoft;

  /// Semantic accents from the theme, made readable as text (≥ 4.5:1) on the page, cards and inner cards in
  /// both themes ([JourneyColors.readable] nudges a token toward the text colour only when it falls short).
  static Color get night => _readable(AppTheme.info);
  static Color get amber => _readable(AppTheme.accentStrong);
  static Color get teal => _readable(AppTheme.primary);
  static Color get green => _readable(AppTheme.success);
  static Color get rose => _readable(AppTheme.danger);

  /// Links and text buttons: the primary, readable as text.
  static Color get link => teal;

  static Color _readable(Color c) => Color(JourneyColors.readable(
        c.toARGB32(),
        [bg.toARGB32(), card.toARGB32(), card2.toARGB32()],
        text.toARGB32(),
      ));

  /// Gold = the app's accent: as a fill ([gold], with [onAccent] ink), tonal fill ([goldSoft]) or readable
  /// text/icon ([goldText]).
  static Color get gold => AppTheme.accent;
  static Color get goldSoft => AppTheme.accentSoft;
  static Color get goldText => amber;

  /// Ink on [gold] fills.
  static const Color onAccent = ShareCardPalette.journeyOnAccent;

  /// Halo under coloured lines and markers on the map, so night blue and day gold both read on light and
  /// dark tiles.
  static Color get mapHalo => AppTheme.isLight ? const Color(JourneyColors.haloLight).withValues(alpha: 0.7) : const Color(JourneyColors.haloDark).withValues(alpha: 0.8);

  /// Minimum touch target.
  static const double tap = 44;

  static Color route(DayPhase p) => switch (p) {
        DayPhase.night => const Color(JourneyColors.routeNight),
        DayPhase.firstLight => const Color(JourneyColors.routeDawn),
        DayPhase.day => const Color(JourneyColors.routeDay),
        DayPhase.evening => const Color(JourneyColors.routeEvening),
      };

  /// Readable accent for text about a phase.
  static Color phaseText(DayPhase p) => switch (p) {
        DayPhase.night => night,
        DayPhase.firstLight => amber,
        DayPhase.day => goldText,
        DayPhase.evening => rose,
      };

  /// Tonal background for a phase chip.
  static Color phaseSoft(DayPhase p) => switch (p) {
        DayPhase.night => night.withValues(alpha: 0.14),
        DayPhase.firstLight || DayPhase.day => goldSoft,
        DayPhase.evening => rose.withValues(alpha: 0.14),
      };

  // The app's type scale (Manrope; 600 titles, 700 display numbers).
  static TextStyle _t(double size, FontWeight w, Color c, {double? h, double? ls}) =>
      TextStyle(fontFamily: AppTheme.fontFamily, fontSize: size, fontWeight: w, color: c, height: h, letterSpacing: ls);

  static TextStyle get kicker => _t(12, FontWeight.w700, amber, ls: 1.2);
  static TextStyle get title => _t(24, FontWeight.w700, text, h: 1.2);
  static TextStyle get h2 => _t(18, FontWeight.w600, text, h: 1.3);
  static TextStyle get body => _t(15, FontWeight.w400, text, h: 1.45);
  static TextStyle get bodyStrong => _t(15, FontWeight.w600, text, h: 1.35);
  static TextStyle get caption => _t(13, FontWeight.w400, muted, h: 1.4);
  static TextStyle get bigNumber => _t(32, FontWeight.w700, text, h: 1.0);
  static TextStyle get overline => _t(12, FontWeight.w600, muted, ls: 1.0);

  /// The app's card: surface, 1 px border, [Radii.lg].
  static BoxDecoration cardBox({Color? color, Color? borderColor}) => BoxDecoration(
        color: color ?? card,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: borderColor ?? border),
      );

  /// v3.57.6: the journey routes use the app theme as it is (kept as a hook so callers stay unchanged).
  static ThemeData theme(BuildContext context) => Theme.of(context);
}

/// The exported 9:16 share image keeps the approved night-sky palette in both app themes (it is a picture
/// for WhatsApp / Instagram, not a screen). Values in lib/domain/journey/journey_colors.dart.
class JPShare {
  JPShare._();

  static const Color bg = Color(JourneyColors.bg);
  static const Color bgDeep = Color(JourneyColors.bgDeep);
  static const Color card2 = Color(JourneyColors.card2);
  static const Color border = Color(JourneyColors.border);
  static const Color text = Color(JourneyColors.text);
  static const Color muted = Color(JourneyColors.muted);
  static const Color night = Color(JourneyColors.night);
  static const Color amber = Color(JourneyColors.amber);
  static const Color gold = Color(JourneyColors.gold);
  static const Color onAccent = Color(JourneyColors.onAccent);

  static Color route(DayPhase p) => JP.route(p);

  static TextStyle _t(double size, FontWeight w, Color c, {double? h, double? ls}) =>
      TextStyle(fontFamily: AppTheme.fontFamily, fontSize: size, fontWeight: w, color: c, height: h, letterSpacing: ls);

  static TextStyle get title => _t(26, FontWeight.w800, text, h: 1.15);
  static TextStyle get h2 => _t(18, FontWeight.w700, text);
  static TextStyle get bodyStrong => _t(15, FontWeight.w700, text, h: 1.3);
  static TextStyle get caption => _t(13, FontWeight.w500, muted, h: 1.35);
  static TextStyle get bigNumber => _t(34, FontWeight.w800, text, h: 1.0);
}

/// A section header in the app's style ("Highlights", "Badges earned").
class JourneyHeader extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const JourneyHeader(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Space.s24, bottom: Space.s12),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(text, style: JP.h2))),
          ?trailing,
        ]),
      );
}
