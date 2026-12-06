import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../../core/ui/ui.dart';
import '../../../data/services/auth_service.dart';
import '../../../data/services/feature_flags_service.dart';
import '../../../data/services/home_v3_prefs.dart';
import '../../../domain/home/home_v3_stories.dart';
import '../../home_v3/home_v3_parts.dart' show V3Hero, V3LaneMarks, V3Band, V3RoundButton;
import '../../road_cred/road_cred_widgets.dart' show HiddenByRider;
import '../../widgets/feature_switch.dart';

// v3.62 Community and Chat layouts (owner-approved 5 Dec 2026; canvases docs/design/v3.62_redesign/Community_{Bold,
// Calm}*.dc.html and Chat_{Bold,Calm}*.dc.html). The rider's app-wide Bold / Calm choice ([AppLayoutStore], picked
// in Settings → App → Layout) now also shapes the Community hub, the club page, the chat list and the conversation
// app bar. Behind `redesignV362` + `homeStoriesV3`; off = today's screens. Same data, same actions, same keys in both
// layouts. The Bold hero reuses the Home v3 hero pieces (gradient, lane marks) so the tabs look like one app; they are
// wrapped here so a change there is a one-file fix. Theme tokens and brand colours only; every control has a
// TalkBack label and a 48 dp target; decoration is excluded from TalkBack.

/// The Community / Chat layout to draw, or null for today's screens (switches off).
AppLayout? ccLayoutOf(BuildContext context) {
  if (!context.featureOn(FeatureFlagsService.redesignV362Flag) || !context.featureOn(FeatureFlagsService.homeStoriesV3Flag)) return null;
  return AppLayoutStore.shared.layout;
}

/// Rebuilds [builder] when the rider changes the layout (or the switches change). Reads the signed-in rider's
/// stored choice once (main.dart also does on sign-in); signed out it never resets a choice already made.
class CcLayoutScope extends StatefulWidget {
  const CcLayoutScope({super.key, required this.builder});
  final Widget Function(BuildContext context, AppLayout? layout) builder;

  @override
  State<CcLayoutScope> createState() => _CcLayoutScopeState();
}

class _CcLayoutScopeState extends State<CcLayoutScope> {
  @override
  void initState() {
    super.initState();
    String? rider;
    try {
      rider = context.read<AuthService?>()?.currentUserId;
    } catch (_) {}
    if (rider != null && rider.isNotEmpty) AppLayoutStore.shared.useRider(rider).ignore();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppLayoutStore.shared,
        builder: (context, _) => widget.builder(context, ccLayoutOf(context)),
      );
}

/// Colours of the Bold hero (the Home v3 B2 gradient).
class CcHeroColors {
  CcHeroColors._();
  static LinearGradient gradient() => V3Hero.gradient();
  static const Color on = V3Hero.onHero;
  static Color soft() => V3Hero.onHeroSoft();
  static Color glass() => V3Hero.glass();
  static Color glassBorder() => V3Hero.glassBorder();

  /// The dark "road" card (the live ride card on the Chat hero edge): darker than the hero in both themes.
  static Color road() => Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, AppTheme.isLight ? 0.18 : 0.1)!;
  static const Color amber = CoRouteBrand.amber;
}

/// The gradient hero of the Bold layout: kicker, big title, sub line and a trailing round button, then [children]
/// on the gradient, then [overlap] (a card) sitting across the hero's bottom edge. The overlap is real layout (the
/// gradient stops [overlapDepth] above the bottom of the block), so it grows with large text and never overflows.
class CcHero extends StatelessWidget {
  const CcHero({super.key, required this.kicker, required this.title, this.sub, this.trailing, this.children = const [], this.overlap, this.overlapDepth = 56});
  final String kicker;
  final String title;
  final String? sub;
  final Widget? trailing;
  final List<Widget> children;
  final Widget? overlap;
  final double overlapDepth;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final content = Padding(
      padding: EdgeInsets.fromLTRB(20, top + 14, 20, overlap == null ? 24 : 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ExcludeSemantics(
                child: Text(kicker.toUpperCase(), style: AppText.overline.copyWith(color: CcHeroColors.amber, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                child: Text(title, style: AppText.headline.copyWith(fontSize: 30, fontWeight: FontWeight.w800, color: CcHeroColors.on, height: 1.1)),
              ),
              if (sub != null && sub!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(sub!, style: AppText.label.copyWith(color: CcHeroColors.soft())),
              ],
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ]),
        ...children,
      ]),
    );
    final bg = DecoratedBox(
      key: const Key('cc_hero_gradient'),
      decoration: BoxDecoration(
        gradient: CcHeroColors.gradient(),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: const ClipRRect(borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)), child: V3LaneMarks()),
    );
    return Stack(children: [
      Positioned(left: 0, right: 0, top: 0, bottom: overlap == null ? 0 : overlapDepth, child: bg),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        content,
        if (overlap != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: overlap!),
      ]),
    ]);
  }
}

/// The hero lane marks (drift once, still with reduce motion), for a Bold cover band.
class CcLaneMarks extends StatelessWidget {
  const CcLaneMarks({super.key});
  @override
  Widget build(BuildContext context) => const V3LaneMarks();
}

/// The Calm layout's small-caps band label ("YOUR STAMPS", "CHATS"); a TalkBack heading. An optional action on the
/// right ("See all").
class CcBand extends StatelessWidget {
  const CcBand(this.text, {super.key, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    if (action == null) return V3Band(text);
    return Row(children: [
      Expanded(child: V3Band(text)),
      Flexible(
        child: TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: onAction, child: Text(action!, textAlign: TextAlign.end)),
      ),
    ]);
  }
}

/// A 48 dp round icon button: glass on the hero, a card circle on the page.
class CcRoundButton extends StatelessWidget {
  const CcRoundButton({super.key, required this.icon, required this.label, required this.onTap, this.onHero = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool onHero;
  @override
  Widget build(BuildContext context) => V3RoundButton(icon: icon, label: label, onTap: onTap, onHero: onHero);
}

/// The big white "+" of the Chat hero (New message): a 56 dp rounded square, brand ink on white.
class CcBigAddButton extends StatelessWidget {
  const CcBigAddButton({super.key, required this.label, required this.onTap, this.onHero = true});
  final String label;
  final VoidCallback onTap;
  final bool onHero;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: onHero ? Colors.white : AppTheme.card,
          shape: onHero ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)) : CircleBorder(side: BorderSide(color: AppTheme.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: onHero ? 56 : 48, height: onHero ? 56 : 48, child: Icon(Icons.add_rounded, size: 28, color: onHero ? CoRouteBrand.ink : AppTheme.text)),
          ),
        ),
      );
}

/// A glass pill on the hero ("Make it yours"), 48 dp tall.
class CcGlassChip extends StatelessWidget {
  const CcGlassChip({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: CcHeroColors.glass(),
          shape: StadiumBorder(side: BorderSide(color: CcHeroColors.glassBorder())),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 18, color: CcHeroColors.on),
                  const SizedBox(width: 6),
                  Flexible(child: Text(label, style: AppText.label.copyWith(color: CcHeroColors.on, fontWeight: FontWeight.w700))),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// A big number with its label (the hero counts, the club page tiles). [onHero]: white text.
class CcCount extends StatelessWidget {
  const CcCount({super.key, required this.value, required this.label, this.onHero = false, this.valueColor});
  final String value;
  final String label;
  final bool onHero;
  final Color? valueColor;
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: '$value $label',
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(value, style: AppText.headline.copyWith(fontSize: 28, fontWeight: FontWeight.w800, color: valueColor ?? (onHero ? CcHeroColors.on : AppTheme.text), height: 1.1)),
          Text(label, style: AppText.caption.copyWith(color: onHero ? CcHeroColors.soft() : AppTheme.text2)),
        ]),
      );
}

const List<String> _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
const List<String> _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

/// The date tag of a ride ("SAT 7 DEC"), from the ride's real start time only. Read by TalkBack with the card.
class CcDateTile extends StatelessWidget {
  const CcDateTile({super.key, required this.at, this.showMonth = true});
  final DateTime at;
  final bool showMonth;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.border)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_days[at.weekday - 1], style: AppText.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.sos)),
            Text('${at.day}', style: AppText.title.copyWith(fontWeight: FontWeight.w800, height: 1.1)),
            if (showMonth) Text(_months[at.month - 1], style: AppText.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

/// What a picture band draws: a city skyline (Find your tribe), hills and a sun (a ride), or a road curve (a past
/// ride's chat). Decoration only: never a real route, track or place.
enum CcArt { skyline, hills, road }

/// A decorative picture band (Bold picture cards), drawn from theme tokens and the brand colours.
class CcPicture extends StatelessWidget {
  const CcPicture({super.key, required this.art, this.height = 92, this.child});
  final CcArt art;
  final double height;
  final Widget? child;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(children: [
          Positioned.fill(child: ExcludeSemantics(child: CustomPaint(painter: _ArtPainter(art, light: AppTheme.isLight)))),
          if (child != null) Positioned.fill(child: child!),
        ]),
      );
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.art, {required this.light});
  final CcArt art;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final ink = CoRouteBrand.ink, teal = CoRouteBrand.teal, amber = CoRouteBrand.amber;
    final sky = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: art == CcArt.road
            ? [Color.lerp(ink, teal, light ? 0.55 : 0.3)!, Color.lerp(ink, teal, light ? 0.85 : 0.5)!]
            : [Color.lerp(amber, Colors.white, light ? 0.45 : 0.1)!, Color.lerp(teal, Colors.white, light ? 0.35 : 0)!],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, sky);
    switch (art) {
      case CcArt.skyline:
        final p = Paint()..color = Color.lerp(ink, teal, 0.4)!.withValues(alpha: 0.85);
        final rnd = math.Random(7);
        var x = w * 0.06;
        while (x < w * 0.7) {
          final bw = 10 + rnd.nextDouble() * 16, bh = h * (0.18 + rnd.nextDouble() * 0.32);
          canvas.drawRect(Rect.fromLTWH(x, h * 0.72 - bh, bw, bh + 2), p);
          x += bw + 2;
        }
        canvas.drawRect(Rect.fromLTWH(0, h * 0.72, w, h * 0.28), Paint()..color = ink.withValues(alpha: 0.92));
        _dash(canvas, Path()..moveTo(0, h * 0.86)..quadraticBezierTo(w * 0.5, h * 0.78, w, h * 0.84), amber);
      case CcArt.hills:
        canvas.drawCircle(Offset(w * 0.78, h * 0.32), h * 0.13, Paint()..color = Colors.white.withValues(alpha: 0.75));
        final back = Path()
          ..moveTo(0, h)
          ..lineTo(0, h * 0.62)
          ..lineTo(w * 0.42, h * 0.3)
          ..lineTo(w * 0.7, h * 0.55)
          ..lineTo(w, h * 0.4)
          ..lineTo(w, h)
          ..close();
        canvas.drawPath(back, Paint()..color = Color.lerp(ink, teal, 0.55)!.withValues(alpha: 0.75));
        final front = Path()
          ..moveTo(0, h)
          ..lineTo(0, h * 0.8)
          ..quadraticBezierTo(w * 0.35, h * 0.62, w * 0.6, h * 0.78)
          ..quadraticBezierTo(w * 0.8, h * 0.88, w, h * 0.74)
          ..lineTo(w, h)
          ..close();
        canvas.drawPath(front, Paint()..color = ink.withValues(alpha: 0.9));
      case CcArt.road:
        _dash(canvas, Path()..moveTo(0, h * 0.75)..cubicTo(w * 0.3, h * 0.35, w * 0.6, h * 0.95, w, h * 0.4), amber, width: 3);
    }
  }

  void _dash(Canvas canvas, Path path, Color c, {double width = 2}) {
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = c.withValues(alpha: 0.9);
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 10, m.length)), dash);
        d += 18;
      }
    }
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art || old.light != light;
}

/// One podium place: rank (1-3), the short name, the points line ('' when hidden by the rider).
class CcPodiumPlace {
  const CcPodiumPlace({required this.rank, required this.name, required this.initials, this.points, this.hidden = false});
  final int rank;
  final String name;
  final String initials;
  final String? points;
  final bool hidden;
}

/// The top three of a board as a podium (Bold). Block heights follow the rank only (never the points, so a hidden
/// total leaks nothing). TalkBack reads it as the ranked list ("1, Meena, 1,240 RP. 2, …").
class CcPodium extends StatelessWidget {
  const CcPodium({super.key, required this.places});
  final List<CcPodiumPlace> places;

  @override
  Widget build(BuildContext context) {
    final byRank = {for (final p in places) p.rank: p};
    final order = [2, 1, 3];
    final spoken = [
      for (final p in [...places]..sort((a, b) => a.rank.compareTo(b.rank))) '${p.rank}, ${p.name}, ${p.hidden ? 'hidden by rider' : (p.points ?? '')}',
    ].join('. ');
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final r in order)
          Expanded(
            child: byRank[r] == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: _place(byRank[r]!),
                  ),
          ),
      ]),
    );
  }

  Widget _place(CcPodiumPlace p) {
    final height = switch (p.rank) { 1 => 72.0, 2 => 52.0, _ => 40.0 };
    final colour = p.rank == 1 ? CoRouteBrand.amber : Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, p.rank == 2 ? 0.7 : 0.45)!;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(radius: 20, backgroundColor: AppTheme.tint, child: Text(p.initials, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText))),
      const SizedBox(height: 4),
      Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700)),
      if (p.hidden)
        const HiddenByRider()
      else if (p.points != null)
        Text(p.points!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText)),
      const SizedBox(height: 4),
      Container(
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: colour, borderRadius: const BorderRadius.vertical(top: Radius.circular(10))),
        child: Text('${p.rank}', style: AppText.title.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
      ),
    ]);
  }
}

/// Initials for a short name ("Kiran" → "K", "QA R." → "QR").
String ccInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final a = parts.first.characters.first.toUpperCase();
  if (parts.length < 2) return a;
  final b = parts[1].replaceAll('.', '');
  return b.isEmpty ? a : '$a${b.characters.first.toUpperCase()}';
}
