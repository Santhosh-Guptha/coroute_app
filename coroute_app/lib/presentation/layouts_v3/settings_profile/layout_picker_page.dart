import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../../core/ui/ui.dart';
import '../../../data/services/home_v3_prefs.dart';
import '../../../domain/home/home_v3_stories.dart';
import '../../home_v3/home_v3_parts.dart' show V3Hero;
import '../../onboarding_settings_v362/os_widgets_v362.dart';
import 'layouts_v3.dart';

// v3.62 Settings → App → Layout (canvas Layout_Picker*.dc.html, owner-approved 5 Dec 2026): two big radio tiles with a
// mini preview of Home, Profile or Settings in each layout, a Home / Profile / Settings switch for the preview, and a
// "Same in both layouts" card. A tap applies at once (no Save) with an Undo snackbar. Bold is the default; Settings
// "Reset to defaults" puts it back. The previews are drawings of the layout (shapes only, no numbers or names) and are
// hidden from TalkBack; the tiles are a radio group ("Bold. ... Selected, 1 of 2").

enum LayoutPreviewTarget {
  home('Home'),
  profile('Profile'),
  settings('Settings');

  const LayoutPreviewTarget(this.label);
  final String label;
}

class LayoutPickerPage extends StatefulWidget {
  const LayoutPickerPage({super.key});

  static const String title = 'Layout';
  static const String heading = 'Pick your ride style';
  static const String intro = 'How every tab looks: Home, Explore, Ride, Community, Chat, Profile and Settings. Changes right away.';
  static const List<String> sameInBoth = [
    'Emergency stays on top of Home',
    'Safety card first in Settings, never reset',
    'Same settings, same search, same words',
    'Dark theme and text size work in both',
  ];

  static String setTo(AppLayout l) => 'Layout set to ${l.label}';

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LayoutPickerPage()));

  @override
  State<LayoutPickerPage> createState() => _LayoutPickerPageState();
}

class _LayoutPickerPageState extends State<LayoutPickerPage> {
  LayoutPreviewTarget _target = LayoutPreviewTarget.home;

  Future<void> _pick(AppLayout l) async {
    final store = AppLayoutStore.shared;
    final prev = store.layout;
    if (l == prev) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await store.set(l);
    if (!mounted || messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      key: const Key('layout_undo_snack'),
      persist: false,
      content: Text(LayoutPickerPage.setTo(l)),
      action: SnackBarAction(key: const Key('layout_undo'), label: 'Undo', onPressed: () => AppLayoutStore.shared.set(prev)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLayoutStore.shared,
      builder: (context, _) {
        final now = AppLayoutStore.shared.layout;
        final scale = MediaQuery.textScalerOf(context).scale(1);
        return OsPage(
          pageKey: const Key('layout_picker_page'),
          title: LayoutPickerPage.title,
          children: [
            Semantics(header: true, child: Text(LayoutPickerPage.heading, style: AppText.headline.copyWith(fontSize: 24))),
            const SizedBox(height: 4),
            Text(LayoutPickerPage.intro, style: AppText.body.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 16),
            _PreviewSwitch(value: _target, onChanged: (t) => setState(() => _target = t)),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, c) {
              final stacked = scale >= 1.3 || c.maxWidth < 320;
              final tiles = [
                for (var i = 0; i < AppLayout.values.length; i++)
                  _LayoutTile(
                    layout: AppLayout.values[i],
                    index: i,
                    count: AppLayout.values.length,
                    selected: AppLayout.values[i] == now,
                    stacked: stacked,
                    target: _target,
                    onTap: () => _pick(AppLayout.values[i]),
                  ),
              ];
              if (stacked) {
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < tiles.length; i++) ...[if (i > 0) const SizedBox(height: 12), tiles[i]],
                ]);
              }
              return IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < tiles.length; i++) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: tiles[i])],
                ]),
              );
            }),
            const SizedBox(height: 16),
            DsCard(
              key: const Key('layout_same_in_both'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text('Same in both layouts', style: AppText.title)),
                const SizedBox(height: 8),
                for (final line in LayoutPickerPage.sameInBoth)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ExcludeSemantics(child: Icon(Icons.check_rounded, size: 20, color: AppTheme.success)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(line, style: AppText.body)),
                    ]),
                  ),
              ]),
            ),
          ],
        );
      },
    );
  }
}

/// Home / Profile / Settings: which screen the two previews draw.
class _PreviewSwitch extends StatelessWidget {
  const _PreviewSwitch({required this.value, required this.onChanged});
  final LayoutPreviewTarget value;
  final ValueChanged<LayoutPreviewTarget> onChanged;

  @override
  Widget build(BuildContext context) {
    const all = LayoutPreviewTarget.values;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.border)),
      child: Row(children: [
        for (var i = 0; i < all.length; i++)
          Expanded(
            child: Semantics(
              key: Key('layout_preview_${all[i].name}'),
              button: true,
              selected: all[i] == value,
              label: 'Preview ${all[i].label}, ${i + 1} of ${all.length}',
              container: true,
              excludeSemantics: true,
              onTap: () => onChanged(all[i]),
              child: Material(
                color: all[i] == value ? AppTheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onChanged(all[i]),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Text(
                          all[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: all[i] == value ? AppTheme.onPrimary : AppTheme.text),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _LayoutTile extends StatelessWidget {
  const _LayoutTile({
    required this.layout,
    required this.index,
    required this.count,
    required this.selected,
    required this.stacked,
    required this.target,
    required this.onTap,
  });
  final AppLayout layout;
  final int index;
  final int count;
  final bool selected;
  final bool stacked;
  final LayoutPreviewTarget target;
  final VoidCallback onTap;

  static String spoken(AppLayout l, {required bool selected, required int index, required int count}) =>
      '${l.label}. ${_blurb(l)}${selected ? ' Selected,' : ''} ${index + 1} of $count';

  static String _blurb(AppLayout l) => LayoutWordsV3.blurb(l);

  @override
  Widget build(BuildContext context) {
    final preview = Stack(children: [
      ExcludeSemantics(child: IgnorePointer(child: _MiniPreview(layout: layout, target: target))),
      if (selected)
        Positioned(
          right: 6,
          top: 6,
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(color: AppTheme.primary, shape: BoxShape.circle, border: Border.all(color: AppTheme.card, width: 2)),
            child: Icon(Icons.check_rounded, size: 16, color: AppTheme.onPrimary),
          ),
        ),
    ]);
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, size: 26, color: selected ? AppTheme.accentText : AppTheme.text2),
        const SizedBox(width: 8),
        Flexible(child: Text(layout.label, style: AppText.title.copyWith(fontSize: 19))),
      ]),
      const SizedBox(height: 4),
      Text(_blurb(layout), style: AppText.caption.copyWith(color: AppTheme.text2)),
    ]);
    final body = stacked
        ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            SizedBox(width: 92, height: 190, child: preview),
            const SizedBox(width: 12),
            Expanded(child: words),
          ])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: 230, child: preview),
            const SizedBox(height: 10),
            words,
          ]);
    return Semantics(
      key: Key('layout_tile_${layout.name}'),
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: spoken(layout, selected: selected, index: index, count: count),
      container: true,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: AppTheme.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: selected ? AppTheme.accentText : AppTheme.border, width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(10), child: body)),
      ),
    );
  }
}

/// A small drawing of [target] in [layout]: shapes only, from theme tokens (no numbers, names or places).
class _MiniPreview extends StatelessWidget {
  const _MiniPreview({required this.layout, required this.target});
  final AppLayout layout;
  final LayoutPreviewTarget target;

  @override
  Widget build(BuildContext context) {
    final bold = layout == AppLayout.bold;
    Widget bar(double w, Color c, {double h = 5}) => Container(width: w, height: h, margin: const EdgeInsets.only(top: 4), decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)));
    final onHero = Colors.white.withValues(alpha: 0.85);
    final ink = AppTheme.text2.withValues(alpha: 0.6);
    Widget card(List<Widget> children) => Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppTheme.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        );
    Widget rows(int n) => card([for (var i = 0; i < n; i++) bar(i.isEven ? 60 : 44, ink)]);
    Widget circle(double d, Color c, {Color? ring}) => Container(
          width: d,
          height: d,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: ring == null ? null : Border.all(color: ring, width: 2)),
        );

    final List<Widget> top;
    final List<Widget> below;
    switch (target) {
      case LayoutPreviewTarget.home:
        top = bold
            ? [bar(40, onHero), bar(70, onHero, h: 8), const SizedBox(height: 6), bar(double.infinity, Colors.white.withValues(alpha: 0.25), h: 12), const SizedBox(height: 6), bar(50, onHero, h: 9)]
            : [bar(40, ink), bar(60, AppTheme.text, h: 7)];
        below = bold
            ? [card([Row(children: [for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(right: 3), child: circle(12, AppTheme.tint, ring: CoRouteBrand.amber))])]), rows(2)]
            : [
                Row(children: [for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(right: 3), child: circle(12, AppTheme.tint, ring: CoRouteBrand.amber))]),
                Container(margin: const EdgeInsets.only(top: 6), height: 34, decoration: BoxDecoration(gradient: V3Hero.gradient(), borderRadius: BorderRadius.circular(8))),
                rows(2),
              ];
      case LayoutPreviewTarget.profile:
        top = bold
            ? [Center(child: circle(28, AppTheme.primary, ring: CoRouteBrand.amber)), Center(child: bar(50, onHero, h: 7)), Center(child: bar(36, onHero))]
            : [Row(children: [circle(24, AppTheme.primary, ring: CoRouteBrand.amber), const SizedBox(width: 6), Expanded(child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [for (var i = 0; i < 3; i++) bar(10, AppTheme.text, h: 7)]))]), bar(44, AppTheme.text, h: 6)];
        below = [
          if (bold) card([Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [for (var i = 0; i < 3; i++) bar(12, AppTheme.text, h: 8)])]),
          Row(children: [for (var i = 0; i < 2; i++) Expanded(child: Container(margin: const EdgeInsets.fromLTRB(0, 6, 4, 0), height: 16, decoration: BoxDecoration(color: i == 0 && bold ? AppTheme.primary : AppTheme.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppTheme.border))))]),
          rows(2),
        ];
      case LayoutPreviewTarget.settings:
        top = bold
            ? [bar(50, onHero, h: 7), bar(double.infinity, Colors.white.withValues(alpha: 0.25), h: 10), const SizedBox(height: 4), bar(60, onHero, h: 9)]
            : [bar(50, AppTheme.text, h: 7), bar(double.infinity, AppTheme.border, h: 10)];
        below = bold
            ? [card([Row(children: [Icon(Icons.verified_user_rounded, size: 16, color: AppTheme.success), const SizedBox(width: 4), bar(40, ink)]), bar(56, ink), bar(48, ink)]), rows(2)]
            : [
                bar(26, AppTheme.accentText, h: 4),
                Container(margin: const EdgeInsets.only(top: 4), height: 22, decoration: BoxDecoration(gradient: V3Hero.gradient(), borderRadius: BorderRadius.circular(8))),
                rows(3),
              ];
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        color: AppTheme.bg,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
            decoration: bold ? BoxDecoration(gradient: V3Hero.gradient(), borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10))) : null,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: top),
          ),
          Expanded(
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: double.infinity,
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: below)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
