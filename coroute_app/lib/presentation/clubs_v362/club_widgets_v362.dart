import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_join_rules_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/social/club_fields.dart';
import '../../domain/social/community_hub.dart';
import '../road_cred/road_cred_widgets.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';

/// v3.62 wave 2 club and community building blocks (design canvas "CoRoute v3.62 Redesign", boards Club_* and
/// Com_*). Colours come from the theme tokens only, so light and dark both work; every control has a TalkBack
/// label and a 48 dp target.

/// The new club and community screens show only with `redesignV362` on.
bool clubsV362On(BuildContext context) => context.featureOn(FeatureFlagsService.redesignV362Flag);

/// Same, for taps and `open` helpers (no rebuild subscription).
bool clubsV362OnNow(BuildContext context) => context.featureOnNow(FeatureFlagsService.redesignV362Flag);

/// Club points, levels, challenges, awards and boards: `roadCred` (and the service provided).
bool clubCredOn(BuildContext context) => context.featureOn(FeatureFlagsService.roadCredFlag) && context.read<RoadCredService?>() != null;

/// Join conditions and the eligibility check: `clubJoinRules` (and the service provided).
bool clubJoinRulesOn(BuildContext context) => context.featureOn(FeatureFlagsService.clubJoinRulesFlag) && context.read<ClubJoinRulesService?>() != null;

/// v3.62 the club stamp inks as theme tokens (never hard-coded colours), so light and dark both work. No ink is the
/// theme's accent, as before the club look existed.
Color clubInkColor(ClubInk? ink) => switch (ink) {
      ClubInk.rust => AppTheme.warnText,
      ClubInk.gold => AppTheme.hyperAmber,
      ClubInk.teal || null => AppTheme.accentText,
    };

/// v3.62 the club page cover band per accent (theme tokens). No accent is the band the club page always had.
List<Color> clubAccentColors(ClubAccent? accent) => switch (accent) {
      ClubAccent.sunrise => [AppTheme.warnTint, AppTheme.warnText, AppTheme.accentStrong],
      ClubAccent.monsoon => [AppTheme.tint, AppTheme.accent, AppTheme.accentStrong],
      ClubAccent.night => [AppTheme.accentStrong, AppTheme.brand, AppTheme.text],
      null => [AppTheme.warnTint, AppTheme.accentStrong, AppTheme.brand],
    };

/// The club stamp (Club_Page header): round, tilted, the name around the ring, the club picture (or its letters)
/// in the middle. v3.62: the club's saved [look] sets the ink and the ring text (switch `redesignV362`; the gateway
/// sends no look while it is off, so the stamp stays in the theme's accent with the name around it).
class ClubStamp extends StatelessWidget {
  const ClubStamp({super.key, required this.name, this.photoUrl, this.size = 104, this.tilt = -8, this.ink, this.ringText, this.look});
  final String name;
  final String? photoUrl;
  final double size;

  /// Degrees; the boards tilt the stamp a little.
  final double tilt;
  final Color? ink;

  /// Defaults to the look's ring text, else the name in capitals.
  final String? ringText;

  /// The club's look (ink and ring text); null or default keeps the theme's accent and the name.
  final ClubLook? look;

  @override
  Widget build(BuildContext context) {
    final color = ink ?? clubInkColor(look?.ink);
    final ring = (ringText ?? look?.ringText ?? stampRingText(name)).trim();
    final inner = size * 0.5;
    return Semantics(
      label: '${name.isEmpty ? 'Club' : name} stamp',
      image: true,
      excludeSemantics: true,
      child: Transform.rotate(
        angle: tilt * math.pi / 180,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _StampPainter(ink: color, paper: AppTheme.bg, ring: ring, fontSize: (size * 0.095).clamp(7.0, 16.0)),
            child: Center(
              child: ClipOval(
                child: SizedBox(
                  width: inner,
                  height: inner,
                  child: photoUrl != null
                      ? UserAvatar(label: name, avatarUrl: photoUrl, size: inner)
                      : Container(
                          color: AppTheme.tint,
                          alignment: Alignment.center,
                          child: Text(stampInitials(name), style: TextStyle(fontSize: inner * 0.36, fontWeight: FontWeight.w800, color: color)),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StampPainter extends CustomPainter {
  _StampPainter({required this.ink, required this.paper, required this.ring, required this.fontSize});
  final Color ink;
  final Color paper;
  final String ring;
  final double fontSize;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = paper);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = ink;
    canvas.drawCircle(c, r * 0.94, stroke..strokeWidth = r * 0.07);
    // The inner dashed ring.
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..color = ink
      ..strokeWidth = math.max(1, r * 0.03);
    const dashes = 48;
    for (var i = 0; i < dashes; i++) {
      final a = i * 2 * math.pi / dashes;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r * 0.56), a, math.pi / dashes, false, dash);
    }
    // The name around the ring, from the top-left, clockwise.
    final text = ring.isEmpty ? '' : '$ring · ';
    if (text.isEmpty) return;
    final rr = r * 0.75;
    final style = TextStyle(fontSize: fontSize, fontWeight: FontWeight.w800, color: ink, letterSpacing: 0.5);
    final painters = [for (final ch in text.characters) TextPainter(text: TextSpan(text: ch, style: style), textDirection: TextDirection.ltr)..layout()];
    final total = painters.fold<double>(0, (a, p) => a + p.width);
    // Spread the letters over the circle when they fit; else keep their natural spacing.
    final circ = 2 * math.pi * rr;
    final gap = total < circ ? (circ - total) / painters.length : 0.0;
    var angle = -math.pi / 2 - (math.min(total + gap * painters.length, circ) / rr) / 2;
    for (final p in painters) {
      final w = p.width + gap;
      final mid = angle + (w / 2) / rr;
      canvas.save();
      canvas.translate(c.dx + rr * math.cos(mid), c.dy + rr * math.sin(mid));
      canvas.rotate(mid + math.pi / 2);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
      angle += w / rr;
    }
  }

  @override
  bool shouldRepaint(_StampPainter old) => old.ink != ink || old.paper != paper || old.ring != ring || old.fontSize != fontSize;
}

/// A row of tab chips that scrolls sideways at large text (About · Rides · Members · Chat). 48 dp targets.
class ClubTabs<T> extends StatelessWidget {
  const ClubTabs({super.key, required this.values, required this.selected, required this.label, required this.keyOf, required this.onChanged});
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final String Function(T) keyOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final v in values) ...[
              ChoiceChip(
                key: Key(keyOf(v)),
                label: Text(label(v)),
                selected: v == selected,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => onChanged(v),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      );
}

/// One big number with its label ("248 riders").
class ClubStat extends StatelessWidget {
  const ClubStat({super.key, required this.value, required this.label});
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$value $label',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: AppText.title.copyWith(fontWeight: FontWeight.w800, fontSize: 18)),
            Text(label, style: AppText.caption),
          ],
        ),
      );
}

/// A note in place of a part the gateway cannot store yet ("Coming in a later update").
class ClubLaterNote extends StatelessWidget {
  const ClubLaterNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.schedule_rounded, size: 16, color: AppTheme.text2),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: AppText.caption.copyWith(color: AppTheme.text2))),
          ],
        ),
      );
}

/// A playful section title with a plain sub-line (riding voice), used inside cards and tabs.
class ClubVoice extends StatelessWidget {
  const ClubVoice(this.titleKey, {super.key, this.subKey, this.args = const {}});
  final String titleKey;
  final String? subKey;
  final Map<String, Object?> args;
  @override
  Widget build(BuildContext context) {
    final s = subKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(rcT(titleKey, args), style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        if (s != null) Text(rcT(s, args), style: AppText.caption),
      ],
    );
  }
}

/// v3.62 the club cover (POST /crews/:id/cover, served by /api/avatars/:id) framed as saved: the point (x, y) of the
/// picture in the middle of the band, at the saved zoom ([CoverCrop.toView]). Loads with the rider's sign-in headers,
/// like the club picture; [fallback] shows while it loads or when it fails.
class ClubCoverImage extends StatelessWidget {
  const ClubCoverImage({super.key, required this.url, this.crop = CoverCrop.centre, required this.fallback});
  final String url;
  final CoverCrop crop;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final api = context.read<ApiClient?>();
    if (api == null || !url.startsWith('/api/')) return fallback;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : 390.0;
      final h = box.maxHeight.isFinite ? box.maxHeight : w / CoverCrop.aspect;
      final v = crop.toView(w, h);
      return ClipRect(
        child: Transform(
          transform: Matrix4.translationValues(v.tx, v.ty, 0)..multiply(Matrix4.diagonal3Values(v.scale, v.scale, 1)),
          child: AppNetworkImage(api.apiUrlOf(url.substring(4)), headers: api.authHeaders, width: w, height: h, fit: BoxFit.cover, fallback: fallback),
        ),
      );
    });
  }
}

/// v3.62 house rules, numbered, as riders read them (Club_JoinRules, Club_AboutRules, the join sheet).
class ClubHouseRulesList extends StatelessWidget {
  const ClubHouseRulesList({super.key, required this.rules});
  final List<String> rules;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rules.length; i++)
            Padding(
              key: Key('club_house_rule_$i'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 24, child: Text('${i + 1}.', style: AppText.body.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText))),
                Expanded(child: Text(rules[i], style: AppText.body)),
              ]),
            ),
        ],
      );
}

/// v3.62 "Read the house rules" before joining a club that asks for it: the rules and an "I have read the house rules"
/// box; Join is enabled only once it is ticked. Resolves true when the rider ticked it and tapped Join.
Future<bool> showHouseRulesAccept(BuildContext context, ClubHouseRules rules, {String clubName = ''}) async {
  final ok = await showAppSheet<bool>(
    context,
    title: rcT('v362.club.houseRules.title'),
    isScrollControlled: true,
    builder: (_) => _RulesAcceptSheet(rules: rules, clubName: clubName),
  );
  return ok == true;
}

class _RulesAcceptSheet extends StatefulWidget {
  const _RulesAcceptSheet({required this.rules, required this.clubName});
  final ClubHouseRules rules;
  final String clubName;
  @override
  State<_RulesAcceptSheet> createState() => _RulesAcceptSheetState();
}

class _RulesAcceptSheetState extends State<_RulesAcceptSheet> {
  bool _ticked = false;
  @override
  Widget build(BuildContext context) => Column(
        key: const Key('club_rules_accept_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(rcT('v362.club.houseRules.readFirst', {'club': widget.clubName.isEmpty ? 'This club' : widget.clubName}), style: AppText.caption),
          const SizedBox(height: 8),
          ClubHouseRulesList(rules: widget.rules.rules),
          ClubRulesCheckbox(value: _ticked, onChanged: (v) => setState(() => _ticked = v)),
          const SizedBox(height: 8),
          DsButton(key: const Key('club_rules_accept_join'), label: rcT('v362.club.join.cta'), icon: Icons.group_add_rounded, onPressed: _ticked ? () => Navigator.pop(context, true) : null),
        ],
      );
}

/// "I have read the house rules" (48 dp, one TalkBack label).
class ClubRulesCheckbox extends StatelessWidget {
  const ClubRulesCheckbox({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => CheckboxListTile(
        key: const Key('club_rules_tick'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        title: Text(rcT('v362.club.houseRules.tick'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
        onChanged: (v) => onChanged(v ?? false),
      );
}

/// "January 5, 2026" style date for "You accepted these on …" (plain, no locale package needed).
String clubDate(int ms) {
  if (ms <= 0) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// The plain screen frame for the club screens: header with back, a scrolling column, a pinned bottom action.
/// The same as wave 1's [RcPage], re-exported under a club name for readability.
typedef ClubPage = RcPage;
