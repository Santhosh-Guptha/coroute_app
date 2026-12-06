import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/profile/profile_grid_v362.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../road_cred/road_cred_widgets.dart';
import '../social/user_avatar.dart';

// v3.62 Profile_Insta (design canvas docs/design/v3.62_redesign/Profile_Insta.dc.html): the photo-grid profile, own
// and public. Building blocks only; the screens (account_v362.dart, rider_profile_v362.dart) bring the data and the
// taps. Theme tokens only, light and dark; every tap target is at least 48 dp; nothing has a fixed text height, so
// x2.0 text grows the rows instead of cutting them. Never speed on a ride tile.

double _scale(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) / 10;

/// Top bar: back (when there is somewhere to go back to), the @handle as the title, and round buttons on the right.
class ProfileTopBarV362 extends StatelessWidget {
  const ProfileTopBarV362({super.key, required this.title, this.onBack, this.trailing = const []});
  final String title;
  final VoidCallback? onBack;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(children: [
        if (onBack != null) ...[DsBackButton(onTap: onBack), const SizedBox(width: 8)],
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 20)),
          ),
        ),
        for (final t in trailing) ...[const SizedBox(width: 8), t],
      ]),
    );
  }
}

/// The round picture with the level ring around it (progress to the next level). No level: a plain thin ring.
class ProfileAvatarRingV362 extends StatelessWidget {
  const ProfileAvatarRingV362({super.key, required this.label, this.avatarUrl, this.level, this.size = 88, this.onTap, this.semanticLabel});
  final String label;
  final String? avatarUrl;
  final LevelStatus? level;
  final double size;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final l = level;
    final ring = CustomPaint(
      painter: _AvatarRingPainter(
        progress: l == null ? 0 : levelProgress(l),
        track: AppTheme.border,
        fill: AppTheme.accentStrong,
        stroke: l == null ? 2 : 4,
      ),
      child: SizedBox(
        width: size,
        height: size,
        child: Padding(
          padding: EdgeInsets.all(l == null ? 4 : 7),
          child: ExcludeSemantics(child: UserAvatar(label: label, avatarUrl: avatarUrl, size: size - (l == null ? 8 : 14), filled: true)),
        ),
      ),
    );
    final badge = l == null
        ? null
        : Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.bg, width: 2)),
              child: Text('L${l.n}', style: TextStyle(color: AppTheme.onPrimary, fontSize: 11, fontWeight: FontWeight.w800, height: 1.1)),
            ),
          );
    final body = Stack(clipBehavior: Clip.none, children: [ring, ?badge]);
    final spoken = semanticLabel ?? label;
    // v3.62 each piece is its own TalkBack stop (container), so labels never run together.
    if (onTap == null) return Semantics(container: true, image: true, label: spoken, excludeSemantics: true, child: body);
    return Semantics(
      button: true,
      label: spoken,
      container: true,
      excludeSemantics: true,
      onTap: onTap, // v3.62: TalkBack double-tap reaches the tap (excludeSemantics hides the InkWell's)
      child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: body),
    );
  }
}

class _AvatarRingPainter extends CustomPainter {
  _AvatarRingPainter({required this.progress, required this.track, required this.fill, required this.stroke});
  final double progress;
  final Color track;
  final Color fill;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 6.283185307179586, false, p..color = track);
    if (progress > 0) canvas.drawArc(r, -1.5707963267948966, 6.283185307179586 * progress.clamp(0.0, 1.0), false, p..color = fill);
  }

  @override
  bool shouldRepaint(_AvatarRingPainter old) => old.progress != progress || old.track != track || old.fill != fill || old.stroke != stroke;
}

/// Header: the avatar on the left and the stats on the right; with big text or a narrow screen the stats move under
/// the avatar (and wrap) instead of being squeezed.
class ProfileHeaderV362 extends StatelessWidget {
  const ProfileHeaderV362({super.key, required this.avatar, required this.stats, this.avatarSize = 88, this.onStat = const {}});
  final Widget avatar;
  final double avatarSize;
  final List<ProfileStat> stats;

  /// Taps per stat id ("friends" opens Friends...).
  final Map<String, VoidCallback> onStat;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return LayoutBuilder(builder: (context, c) {
      final beside = ProfileGridLayout.statsBesideAvatar(c.maxWidth, avatarSize, stats.length, s);
      if (beside) {
        return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          avatar,
          const SizedBox(width: 16),
          Expanded(child: _StatCells(stats: stats, onStat: onStat, columns: stats.length)),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        avatar,
        const SizedBox(height: 12),
        _StatCells(stats: stats, onStat: onStat, columns: ProfileGridLayout.statColumns(c.maxWidth, stats.length, s)),
      ]);
    });
  }
}

class _StatCells extends StatelessWidget {
  const _StatCells({required this.stats, required this.onStat, required this.columns});
  final List<ProfileStat> stats;
  final Map<String, VoidCallback> onStat;
  final int columns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = ProfileGridLayout.tileWidth(c.maxWidth, columns, gap: 4);
      return Wrap(spacing: 4, runSpacing: 8, children: [
        for (final st in stats) SizedBox(width: w, child: _StatCell(stat: st, onTap: onStat[st.id])),
      ]);
    });
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.stat, this.onTap});
  final ProfileStat stat;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final value = stat.locked
        ? Icon(Icons.lock_outline_rounded, size: 22, color: AppTheme.text2)
        : FittedBox(fit: BoxFit.scaleDown, child: Text(stat.shown, maxLines: 1, style: AppText.headline.copyWith(fontSize: 20, height: 1.15)));
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(height: 26, child: Center(child: value)),
          Text(stat.label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
        ]),
      ),
    );
    return Semantics(
      key: Key('pf_stat_${stat.id}'),
      label: stat.spoken,
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      onTap: onTap, // v3.62 QA: TalkBack double-tap reaches the tap (excludeSemantics hides the InkWell's)
      child: onTap == null ? body : InkWell(onTap: onTap, borderRadius: Radii.mdAll, child: body),
    );
  }
}

/// A small pill under the name ("Level 3 · Pack rider", "Friend", "Hidden by rider").
class ProfilePillV362 extends StatelessWidget {
  const ProfilePillV362({super.key, required this.text, this.icon, this.onTap, this.locked = false, this.semanticLabel});
  final String text;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool locked;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final fg = locked ? AppTheme.text2 : AppTheme.accentText;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: locked ? AppTheme.card : AppTheme.tint,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: locked ? AppTheme.border2 : AppTheme.tint),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null || locked) ...[Icon(locked ? Icons.lock_outline_rounded : icon, size: 16, color: fg), const SizedBox(width: 6)],
        Flexible(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: fg, fontWeight: FontWeight.w700))),
      ]),
    );
    return Semantics(
      label: semanticLabel ?? text,
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      onTap: onTap, // v3.62 QA: TalkBack double-tap reaches the tap (excludeSemantics hides the InkWell's)
      child: onTap == null
          ? pill
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(999),
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: pill)),
            ),
    );
  }
}

/// One story-style circle in the highlights row: an earned patch, a club, or "All patches".
class ProfileHighlightV362 extends StatelessWidget {
  const ProfileHighlightV362({super.key, required this.label, required this.semanticLabel, this.icon, this.initials, this.ring, this.fill, this.iconColor, this.onTap});
  final String label;
  final String semanticLabel;
  final IconData? icon;
  final String? initials;
  final Color? ring;
  final Color? fill;
  final Color? iconColor;
  final VoidCallback? onTap;

  static const double circle = 64;

  @override
  Widget build(BuildContext context) {
    final r = ring ?? AppTheme.accentText;
    final disc = Container(
      width: circle,
      height: circle,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: r, width: 2)),
      child: Container(
        decoration: BoxDecoration(shape: BoxShape.circle, color: fill ?? AppTheme.tint),
        child: Center(
          child: initials != null
              ? Text(initials!, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: iconColor ?? AppTheme.accentText))
              : Icon(icon ?? Icons.military_tech_rounded, size: 26, color: iconColor ?? r),
        ),
      ),
    );
    final body = SizedBox(
      width: 76,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        disc,
        const SizedBox(height: 4),
        // v3.62 QA6: two lines ("Ghats ex..." was cut at x1.3); the row aligns the circles at the top.
        Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppText.caption.copyWith(color: AppTheme.text, height: 1.15)),
      ]),
    );
    return Semantics(
      label: semanticLabel,
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      onTap: onTap, // v3.62 QA: TalkBack double-tap reaches the tap (excludeSemantics hides the InkWell's)
      child: onTap == null ? body : InkWell(onTap: onTap, borderRadius: Radii.mdAll, child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: body)),
    );
  }
}

/// The highlights row, scrolled sideways.
class ProfileHighlightsRowV362 extends StatelessWidget {
  const ProfileHighlightsRowV362({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 6), children[i]],
      ]),
    );
  }
}

/// One tab of the profile.
class ProfileTabSpec {
  const ProfileTabSpec({required this.id, required this.label, required this.icon, required this.build});
  final String id;
  final String label;
  final IconData icon;
  final WidgetBuilder build;
}

/// Icon tabs (Rides / Patches / Garage) over their content. Not a TabBarView: the content sits in the page's own
/// scroll, so a long grid and big text never fight a fixed height.
class ProfileTabsV362 extends StatefulWidget {
  const ProfileTabsV362({super.key, required this.tabs, this.initial = 0, this.segmented = false, this.header});
  final List<ProfileTabSpec> tabs;
  final int initial;

  /// v3.62 Profile · Bold: the tabs as a segmented control (the chosen one filled teal); off, today's underline.
  final bool segmented;

  /// v3.62 layouts: a line between the tabs and their content (another rider's "Everyone sees ..." line).
  final Widget? header;

  @override
  State<ProfileTabsV362> createState() => _ProfileTabsV362State();
}

class _ProfileTabsV362State extends State<ProfileTabsV362> {
  // The chosen tab by id: a tab that appears later (Patches once Road cred loads) never moves the rider elsewhere.
  String? _id;

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    if (tabs.isEmpty) return const SizedBox.shrink();
    final found = tabs.indexWhere((t) => t.id == _id);
    final i = found >= 0 ? found : widget.initial.clamp(0, tabs.length - 1);
    final seg = widget.segmented;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: seg ? const EdgeInsets.all(4) : EdgeInsets.zero,
        decoration: seg
            ? BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.border))
            : BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
        child: Row(children: [
          for (var k = 0; k < tabs.length; k++)
            Expanded(
              child: Semantics(
                key: Key('pf_tab_${tabs[k].id}'),
                button: true,
                selected: k == i,
                label: '${tabs[k].label} tab, ${k + 1} of ${tabs.length}',
                container: true,
                excludeSemantics: true,
                onTap: () => setState(() => _id = tabs[k].id), // v3.62: reachable with TalkBack
                child: seg
                    ? Material(
                        color: k == i ? AppTheme.primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() => _id = tabs[k].id),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                Icon(tabs[k].icon, size: 18, color: k == i ? AppTheme.onPrimary : AppTheme.text2),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(tabs[k].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.label.copyWith(color: k == i ? AppTheme.onPrimary : AppTheme.text2, fontWeight: FontWeight.w800)),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      )
                    : InkWell(
                  onTap: () => setState(() => _id = tabs[k].id),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k == i ? AppTheme.accentText : Colors.transparent, width: 2.5))),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(tabs[k].icon, size: 22, color: k == i ? AppTheme.accentText : AppTheme.text2),
                      Text(tabs[k].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(color: k == i ? AppTheme.accentText : AppTheme.text2, fontWeight: k == i ? FontWeight.w800 : FontWeight.w600)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      ?widget.header,
      KeyedSubtree(key: Key('pf_tab_body_${tabs[i].id}'), child: Builder(builder: tabs[i].build)),
    ]);
  }
}

/// Tiles in 1-3 columns, chosen from the width and the text size.
class ProfileTileGridV362 extends StatelessWidget {
  const ProfileTileGridV362({super.key, required this.children, this.max = 3});
  final List<Widget> children;
  final int max;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return LayoutBuilder(builder: (context, c) {
      final cols = ProfileGridLayout.columns(c.maxWidth, s, max: max);
      final w = ProfileGridLayout.tileWidth(c.maxWidth, cols);
      return Wrap(spacing: 8, runSpacing: 8, children: [for (final t in children) SizedBox(width: w, child: t)]);
    });
  }
}

/// A ride tile: the route shape (or a plain road icon when the phone has no track), the km and the date. Never speed.
class ProfileRideTileV362 extends StatelessWidget {
  const ProfileRideTileV362({super.key, required this.title, required this.km, required this.date, this.shape = const [], this.onTap});
  final String title;
  final double km;
  final String date;

  /// From [RouteShape.fit]: points in a unit box.
  final List<(double, double)> shape;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final kmText = '${ProfileStats.thousands(km)} km';
    final body = Container(
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: Radii.mdAll, border: Border.all(color: AppTheme.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Container(
          height: 84,
          color: AppTheme.soft,
          padding: const EdgeInsets.all(10),
          child: shape.length >= 2
              ? CustomPaint(painter: _RoutePainter(shape, line: AppTheme.accentText, start: AppTheme.success, end: AppTheme.warnText))
              : Center(child: Icon(Icons.route_outlined, size: 30, color: AppTheme.accentText)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(kmText, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
            if (date.isNotEmpty) Text(date, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        ),
      ]),
    );
    return Semantics(
      label: '$title, $kmText${date.isEmpty ? '' : ', $date'}',
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      onTap: onTap, // v3.62 QA: TalkBack double-tap reaches the tap (excludeSemantics hides the InkWell's)
      child: onTap == null ? body : InkWell(onTap: onTap, borderRadius: Radii.mdAll, child: body),
    );
  }
}

class _RoutePainter extends CustomPainter {
  _RoutePainter(this.pts, {required this.line, required this.start, required this.end});
  final List<(double, double)> pts;
  final Color line;
  final Color start;
  final Color end;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2) return;
    final side = size.shortestSide;
    final ox = (size.width - side) / 2, oy = (size.height - side) / 2;
    Offset at((double, double) p) => Offset(ox + p.$1 * side, oy + p.$2 * side);
    final path = Path()..moveTo(at(pts.first).dx, at(pts.first).dy);
    for (final p in pts.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = line,
    );
    canvas.drawCircle(at(pts.first), 4, Paint()..color = start);
    canvas.drawCircle(at(pts.last), 4, Paint()..color = end);
  }

  @override
  bool shouldRepaint(_RoutePainter old) => !identical(old.pts, pts) || old.line != line;
}

/// A calm "hidden" or "nothing yet" note inside a tab.
class ProfileNoteV362 extends StatelessWidget {
  const ProfileNoteV362({super.key, required this.text, this.locked = false, this.action});
  final String text;
  final bool locked;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: Radii.lgAll,
        border: Border.all(color: locked ? AppTheme.border2 : AppTheme.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(locked ? Icons.lock_outline_rounded : Icons.info_outline_rounded, size: 20, color: AppTheme.text2),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: AppText.label)),
        ]),
        if (action != null) ...[const SizedBox(height: 10), action!],
      ]),
    );
  }
}

/// The slim safety banner on my own profile while the riding checklist is not done: the count, one-tap buttons for
/// a missing emergency contact / Medical ID, and "See all steps".
class ProfileSafetyBannerV362 extends StatelessWidget {
  const ProfileSafetyBannerV362({
    super.key,
    required this.done,
    required this.total,
    required this.needsContact,
    required this.needsMedical,
    required this.onContact,
    required this.onMedical,
    required this.onAll,
    this.expanded = false,
  });
  final int done;
  final int total;
  final bool needsContact;
  final bool needsMedical;
  final VoidCallback onContact;
  final VoidCallback onMedical;
  final VoidCallback onAll;
  final bool expanded;

  static String titleOf(int done, int total) => 'Complete your safety profile ($done of $total)';

  @override
  Widget build(BuildContext context) {
    final title = titleOf(done, total);
    Widget chip(String key, String label, IconData icon, VoidCallback onTap) => Semantics(
          key: Key(key),
          button: true,
          label: label,
          container: true,
          excludeSemantics: true,
          onTap: onTap, // v3.62: reachable with TalkBack
          child: Material(
            color: AppTheme.card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999), side: BorderSide(color: AppTheme.warnBorder)),
            child: InkWell(
              onTap: onTap,
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 18, color: AppTheme.warnText),
                    const SizedBox(width: 6),
                    Flexible(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700))),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Container(
      key: const Key('pf_safety_banner'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: Radii.lgAll, border: Border.all(color: AppTheme.warnBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          // v3.62 QA: the slim banner of the canvas (Profile_Insta: 20 dp icon, 14 px title).
          Icon(Icons.health_and_safety_rounded, size: 20, color: AppTheme.warnText),
          const SizedBox(width: 10),
          Expanded(child: Semantics(header: true, child: Text(title, style: AppText.body.copyWith(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.text)))),
        ]),
        if (total > 0) ...[
          const SizedBox(height: 6),
          Padding(padding: const EdgeInsets.only(right: 4), child: DsProgressBar(value: done / total, color: AppTheme.warnText, height: 6)),
        ],
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (needsContact) chip('pf_safety_contact', 'Emergency contact', Icons.person_add_alt_1_rounded, onContact),
          if (needsMedical) chip('pf_safety_medical', 'Medical ID', Icons.medical_information_outlined, onMedical),
          TextButton(
            key: const Key('pf_safety_all'),
            onPressed: onAll,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(expanded ? 'Hide steps' : 'See all steps'),
          ),
        ]),
      ]),
    );
  }
}

/// v3.62 bio and city under the name (owner, 4 Dec 2026): the bio as written (up to 160 characters, wraps), then the
/// city with a small pin. Nothing when both are empty. Plain text only: never a link.
class ProfileAboutV362 extends StatelessWidget {
  const ProfileAboutV362({super.key, this.bio, this.city = '', this.bioKey = const Key('pf_about_bio'), this.cityKey = const Key('pf_about_city'), this.onHero});

  /// v3.62 Profile · Bold: the text colour on the hero (centred, white); null = today's look.
  final Color? onHero;
  final String? bio;
  final String city;
  final Key bioKey;
  final Key cityKey;

  @override
  Widget build(BuildContext context) {
    final b = (bio ?? '').trim();
    final c = city.trim();
    if (b.isEmpty && c.isEmpty) return const SizedBox.shrink();
    final h = onHero;
    return Column(crossAxisAlignment: h != null ? CrossAxisAlignment.center : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (b.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(b, key: bioKey, textAlign: h != null ? TextAlign.center : null, style: AppText.body.copyWith(color: h)),
        ),
      if (c.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Semantics(
            key: cityKey,
            container: true,
            label: 'City: $c',
            excludeSemantics: true,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.place_outlined, size: 16, color: h ?? AppTheme.text2),
              const SizedBox(width: 4),
              Flexible(child: Text(c, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: h ?? AppTheme.text2))),
            ]),
          ),
        ),
    ]);
  }
}

/// v3.62 km per month (the friends' ride stats): one bar per month, the value spoken per bar. Bars only, no speed.
class ProfileMonthBarsV362 extends StatelessWidget {
  const ProfileMonthBarsV362({super.key, required this.months});

  /// ("2026-11", km), oldest first.
  final List<(String, double)> months;

  static const _names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String monthName(String ym) {
    final m = int.tryParse(ym.length >= 7 ? ym.substring(5, 7) : '') ?? 0;
    return m >= 1 && m <= 12 ? _names[m - 1] : ym;
  }

  @override
  Widget build(BuildContext context) {
    if (months.isEmpty) return const SizedBox.shrink();
    final top = months.map((m) => m.$2).fold<double>(0, (a, b) => b > a ? b : a);
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (final m in months)
        Expanded(
          child: Semantics(
            container: true,
            label: '${monthName(m.$1)}: ${ProfileStats.thousands(m.$2)} km',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  height: 56,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      heightFactor: top <= 0 ? 0.04 : (m.$2 / top).clamp(0.04, 1.0),
                      child: Container(decoration: BoxDecoration(color: AppTheme.accentStrong, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)))),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(monthName(m.$1), maxLines: 1, overflow: TextOverflow.clip, style: AppText.caption.copyWith(color: AppTheme.text2)),
              ]),
            ),
          ),
        ),
    ]);
  }
}
