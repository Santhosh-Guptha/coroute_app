import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../domain/ride/ride_v362.dart';
import '../widgets/feature_switch.dart';

/// v3.62 wave 7 building blocks for the live ride re-skin (design canvas "CoRoute v3.62 Redesign", boards Ride_*).
///
/// Layout and look only. Every widget here draws data the caller already has and calls the caller's own callbacks;
/// none of them sends anything, decides whether an alert shows, or touches SOS. Colours come from the theme tokens,
/// so light and dark both work; every tap target is at least 48 dp and has a TalkBack label.

/// The wave 7 look shows only with `redesignV362` on (watching; for build methods). Off (the default), and in trees
/// without the switch service, the old cockpit draws exactly as before.
bool rideV362On(BuildContext context) => context.featureOn(FeatureFlagsService.redesignV362Flag);

/// Same, for taps and `show...` helpers (no rebuild subscription).
bool rideV362OnNow(BuildContext context) => context.featureOnNow(FeatureFlagsService.redesignV362Flag);

/// A v3.62 string (strings_v362.dart).
String rideT(String key, [Map<String, Object?> args = const {}]) => L10n.t(key, args);

/// Background, border and text colours for a board mood ("green = fine, amber = look, red = act now").
({Color bg, Color border, Color fg}) rideMoodColors(RideMood m) => switch (m) {
      RideMood.fine => (bg: AppTheme.success.withValues(alpha: 0.14), border: AppTheme.success.withValues(alpha: 0.5), fg: AppTheme.success),
      RideMood.look => (bg: AppTheme.accentSoft, border: AppTheme.warnBorder, fg: AppTheme.accentStrong),
      RideMood.act => (bg: AppTheme.sos, border: AppTheme.sos, fg: Colors.white),
      RideMood.neutral => (bg: AppTheme.card, border: AppTheme.border, fg: AppTheme.text),
    };

/// A cockpit HUD pill (board Ride_Pills): one line, one colour, one meaning. Never smaller than the old 36 dp chip.
class RidePillV362 extends StatelessWidget {
  const RidePillV362({super.key, required this.icon, required this.label, this.mood = RideMood.neutral, this.onTap});

  final IconData icon;
  final String label;
  final RideMood mood;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = rideMoodColors(mood);
    return Material(
      color: c.bg,
      shape: StadiumBorder(side: BorderSide(color: c.border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Space.s12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: c.fg),
            const SizedBox(width: 6),
            Text(label, style: AppText.caption.copyWith(color: c.fg, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

/// The small caps line above a title ("PACK RULES", "PIT STOP"), in amber like the boards.
class RideKickerV362 extends StatelessWidget {
  const RideKickerV362(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.overline.copyWith(color: color ?? AppTheme.accentStrong, fontWeight: FontWeight.w800, letterSpacing: 1),
      );
}

/// A sheet's head (boards Ride_Pack, Ride_Messages, Ride_Stops, Ride_GroupSettings, Ride_Layout): a caps kicker, the
/// riding-voice title and a plain sub-line, with a 48 dp close button when [onClose] is set.
class RideSheetHeadV362 extends StatelessWidget {
  const RideSheetHeadV362({super.key, this.kicker, required this.title, this.sub, this.onClose, this.trailing, this.compact = false});
  final String? kicker;

  /// One short block (smaller title, no lane marks) for sheets whose height is fixed, like the ride chat.
  final bool compact;
  final String title;
  final String? sub;
  final VoidCallback? onClose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? Space.s4 : Space.s12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (kicker != null) ...[RideKickerV362(kicker!), const SizedBox(height: 2)],
            Semantics(
                header: true,
                child: Text(title,
                    maxLines: compact ? 1 : null,
                    overflow: compact ? TextOverflow.ellipsis : null,
                    style: AppText.headline.copyWith(fontSize: compact ? 18 : 22, height: 1.2, fontWeight: FontWeight.w800))),
            if (sub != null && sub!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(sub!, style: AppText.label.copyWith(color: AppTheme.text2, height: 1.3)),
            ],
            if (!compact) ...[const SizedBox(height: Space.s8), const RideLaneMarksV362()],
          ]),
        ),
        ?trailing,
        if (onClose != null)
          IconButton(
            tooltip: 'Close',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, color: AppTheme.text2),
          ),
      ]),
    );
  }
}

/// Two short amber lane marks (the boards' road motif under a title).
class RideLaneMarksV362 extends StatelessWidget {
  const RideLaneMarksV362({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 2; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Container(width: 18, height: 4, decoration: BoxDecoration(color: AppTheme.accent, borderRadius: BorderRadius.circular(2))),
          ],
        ]),
      );
}

/// The caps role tag on the boards (LEAD in amber, SWEEPER in grey). Middle riders carry none.
class RideRoleTagV362 extends StatelessWidget {
  const RideRoleTagV362(this.tag, {super.key});
  final String tag;

  @override
  Widget build(BuildContext context) {
    final lead = tag == 'LEAD';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: lead ? AppTheme.accent : AppTheme.surfaceAlt, borderRadius: BorderRadius.circular(6)),
      child: Text(tag,
          maxLines: 1,
          style: AppText.overline.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1,
            color: lead ? (AppTheme.isLight ? Colors.white : AppTheme.bg) : AppTheme.text2,
          )),
    );
  }
}

/// A rider's round initials badge (the boards' "KV", "RS"), ringed in [ring].
class RideInitialsV362 extends StatelessWidget {
  const RideInitialsV362({super.key, required this.name, this.ring, this.size = 36, this.dashed = false});
  final String name;
  final Color? ring;
  final double size;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.card,
          shape: BoxShape.circle,
          border: Border.all(color: ring ?? AppTheme.primary, width: 3),
        ),
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Text(riderInitials(name), style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
          ),
        ),
      ),
    );
  }
}

/// A plain note line at the foot of a sheet (the boards' grey small print).
class RideNoteV362 extends StatelessWidget {
  const RideNoteV362(this.text, {super.key, this.icon = Icons.info_outline_rounded});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: AppTheme.muted),
          const SizedBox(width: Space.s8),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: AppTheme.text2, height: 1.35))),
        ]),
      );
}
