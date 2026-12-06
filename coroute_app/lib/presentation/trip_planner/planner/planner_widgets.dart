import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart' hide StopKind;
import '../../../domain/home/home_v3_stories.dart' show AppLayout;
import '../../../domain/trip_planner/trip_planner_models.dart';
import '../../../domain/trip_planner/trip_planner_rules.dart';
import '../../layouts_v3/settings_profile/layouts_v3.dart' show AppLayoutBuilder, LayoutBandV3, BoldCardHeaderV3;

// v3.62 trip planner: shared pieces (canvases TripPlanner_Bold / TripPlanner_Calm, light + dark from theme tokens).
// Bold: card headers and cards; Calm: quiet bands and flat rows. 48 dp targets; TalkBack reads stops as a list with
// Move up / Move down / Remove actions (the drag handle's actions on the canvas).

/// Builds with the rider's layout (Bold / Calm; Calm while the new layouts are off).
class PlannerLayout extends StatelessWidget {
  const PlannerLayout({super.key, required this.builder});
  final Widget Function(BuildContext context, bool bold) builder;
  @override
  Widget build(BuildContext context) => AppLayoutBuilder(builder: (ctx, l) => builder(ctx, l == AppLayout.bold));
}

IconData stopIcon(StopKind k) => switch (k) {
      StopKind.fuel => Icons.local_gas_station_rounded,
      StopKind.food => Icons.restaurant_rounded,
      StopKind.sight => Icons.photo_camera_outlined,
      StopKind.regroup => Icons.groups_rounded,
      StopKind.stay => Icons.hotel_rounded,
      StopKind.other => Icons.place_outlined,
    };

/// A section: Bold = card header + card; Calm = band + plain children.
class PlannerSection extends StatelessWidget {
  const PlannerSection({super.key, required this.bold, required this.icon, required this.title, required this.children, this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 0)});
  final bool bold;
  final IconData icon;
  final String title;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (bold) BoldCardHeaderV3(icon: icon, title: title) else LayoutBandV3(title),
          if (bold) DsCard(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)) else ...children,
        ]),
      );
}

/// The trip header: overline (who hosts), title, line under it.
class PlannerHeader extends StatelessWidget {
  const PlannerHeader({super.key, required this.overline, required this.title, this.line = '', this.bold = false});
  final String overline;
  final String title;
  final String line;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (overline.isNotEmpty) Text(overline.toUpperCase(), style: AppText.overline.copyWith(color: AppTheme.accentText)),
          Semantics(header: true, child: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: bold ? 26 : 22, fontWeight: bold ? FontWeight.w800 : FontWeight.w700))),
          if (line.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(line, style: AppText.body.copyWith(color: AppTheme.text2))),
        ]),
      );
}

/// A day card of the days overview (canvas 2): day number, date, title, km, stops and the stay.
class DayCard extends StatelessWidget {
  const DayCard({super.key, required this.itinerary, required this.day, required this.bold, this.onTap, this.trailing, this.planBOn = false});
  final Itinerary itinerary;
  final PlanDay day;
  final bool bold;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool planBOn;

  @override
  Widget build(BuildContext context) {
    final d = day;
    final date = PlannerRules.dayDate(itinerary, d.n);
    final sem = PlannerRules.daySemantics(itinerary, d) + (planBOn ? ', Plan B route on' : '');
    final body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: bold ? 56 : 48,
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(color: d.isRest ? AppTheme.soft : AppTheme.tint, borderRadius: BorderRadius.circular(Radii.md)),
        child: Column(children: [
          Text('DAY', style: AppText.overline.copyWith(color: AppTheme.text2)),
          Text('${d.n}', style: AppText.headline.copyWith(fontSize: bold ? 24 : 20, color: AppTheme.accentText, fontWeight: FontWeight.w800)),
        ]),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (date.isNotEmpty) Text(date, style: AppText.caption.copyWith(color: AppTheme.text2)),
          Text(PlannerRules.titleOf(d), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, children: [
            DsChip(d.isRest ? 'Rest day' : '${PlannerRules.kmOf(d)} km'),
            DsChip('${d.stops.length} ${d.stops.length == 1 ? 'stop' : 'stops'}'),
            if (d.stay != null) DsChip(d.stay!.area),
            if (planBOn) const DsChip('Plan B on', warning: true),
          ]),
        ]),
      ),
      ?trailing,
    ]);
    final card = DsCard(padding: const EdgeInsets.all(12), tinted: !bold && d.isRest, child: body);
    return Semantics(
      button: onTap != null,
      label: sem,
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.only(bottom: 8), child: onTap == null ? card : InkWell(borderRadius: BorderRadius.circular(Radii.lg), onTap: onTap, child: card)),
    );
  }
}

/// One stop on a timeline (canvas 3 / A / C): kind label, name, time · km · note, optional NEXT tag and edit actions.
class StopTile extends StatelessWidget {
  const StopTile({
    super.key,
    required this.kindLabel,
    required this.icon,
    required this.name,
    required this.line,
    this.next = false,
    this.onTap,
    this.onUp,
    this.onDown,
    this.onRemove,
    this.last = false,
  });
  final String kindLabel;
  final IconData icon;
  final String name;
  final String line;
  final bool next;
  final VoidCallback? onTap;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback? onRemove;
  final bool last;

  factory StopTile.of(PlanStop s, {bool next = false, VoidCallback? onTap, VoidCallback? onUp, VoidCallback? onDown, VoidCallback? onRemove, bool last = false, bool hideExact = false}) {
    final line = [
      if (s.at.isNotEmpty) PlannerRules.clock12(s.at),
      if (s.km > 0) '${s.km} km',
      if (s.waitMin > 0 && s.kind != StopKind.stay) '${s.waitMin} min',
      if (s.note.isNotEmpty) s.note,
      if (hideExact && s.kind == StopKind.stay) 'Area shown to all',
    ].join(' · ');
    return StopTile(kindLabel: s.kind.label.toUpperCase(), icon: stopIcon(s.kind), name: s.name, line: line, next: next, onTap: onTap, onUp: onUp, onDown: onDown, onRemove: onRemove, last: last);
  }

  @override
  Widget build(BuildContext context) {
    final actions = <CustomSemanticsAction, VoidCallback>{
      const CustomSemanticsAction(label: 'Move up'): ?onUp,
      const CustomSemanticsAction(label: 'Move down'): ?onDown,
      const CustomSemanticsAction(label: 'Remove'): ?onRemove,
    };
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Column(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: next ? AppTheme.primary : AppTheme.tint, shape: BoxShape.circle),
          child: Icon(icon, size: 20, color: next ? AppTheme.onPrimary : AppTheme.accentText),
        ),
        if (!last) Container(width: 2, height: 22, color: AppTheme.border2),
      ]),
      const SizedBox(width: 12),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(kindLabel, style: AppText.overline.copyWith(color: AppTheme.text2))),
              if (next) ...[const SizedBox(width: 6), const DsChip('Next')],
            ]),
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
            if (line.isNotEmpty) Text(line, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        ),
      ),
      if (onUp != null || onDown != null || onRemove != null)
        ExcludeSemantics(
          child: PopupMenuButton<String>(
            tooltip: 'Stop actions',
            icon: Icon(Icons.drag_indicator_rounded, color: AppTheme.text2),
            onSelected: (v) => switch (v) { 'up' => onUp?.call(), 'down' => onDown?.call(), _ => onRemove?.call() },
            itemBuilder: (_) => [
              if (onUp != null) const PopupMenuItem(value: 'up', child: Text('Move up')),
              if (onDown != null) const PopupMenuItem(value: 'down', child: Text('Move down')),
              if (onRemove != null) const PopupMenuItem(value: 'remove', child: Text('Remove')),
            ],
          ),
        ),
    ]);
    return Semantics(
      container: true,
      label: '$kindLabel. $name. $line${next ? '. Next stop' : ''}',
      customSemanticsActions: actions.isEmpty ? null : actions,
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(Radii.md), child: row),
      ),
    );
  }
}

/// The day's start as the first timeline row.
StopTile startTile(PlanDay d, {VoidCallback? onTap}) => StopTile(
      kindLabel: 'START',
      icon: Icons.flag_rounded,
      name: d.start.name.isEmpty ? 'Start' : d.start.name,
      line: [if (d.start.at.isNotEmpty) PlannerRules.clock12(d.start.at), 'start'].join(' · '),
      onTap: onTap,
      last: d.activeStops.isEmpty,
    );

/// Required / Suggested two-button group read with its state (canvas 6).
class RequiredToggle extends StatelessWidget {
  const RequiredToggle({super.key, required this.required, required this.onChanged, required this.item});
  final bool required;
  final ValueChanged<bool> onChanged;
  final String item;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool on, bool value) => Expanded(
          child: Semantics(
            button: true,
            selected: on,
            label: '$item: $label${on ? ', selected' : ''}',
            excludeSemantics: true,
            onTap: () => onChanged(value),
            child: InkWell(
              onTap: () => onChanged(value),
              borderRadius: BorderRadius.circular(Radii.sm),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: on ? AppTheme.primary : Colors.transparent, borderRadius: BorderRadius.circular(Radii.sm)),
                child: Text(label, style: AppText.label.copyWith(color: on ? AppTheme.onPrimary : AppTheme.text2)),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(border: Border.all(color: AppTheme.border2), borderRadius: BorderRadius.circular(Radii.md)),
      child: Row(children: [seg('Required', required, true), seg('Suggested', !required, false)]),
    );
  }
}

/// A small stat (canvas 2: "5 days", "1,265 km riding").
class PlannerStat extends StatelessWidget {
  const PlannerStat(this.value, this.label, {super.key});
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$value $label',
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: AppText.metric.copyWith(fontSize: 22)),
          Text(label, style: AppText.caption.copyWith(color: AppTheme.text2)),
        ]),
      );
}

/// "1,265" style number.
String plannerNumber(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// A notice card (tinted / warning) with an icon, title and line.
class PlannerNote extends StatelessWidget {
  const PlannerNote({super.key, required this.icon, required this.text, this.title, this.warning = false});
  final IconData icon;
  final String? title;
  final String text;
  final bool warning;
  @override
  Widget build(BuildContext context) => DsCard(
        padding: const EdgeInsets.all(12),
        tinted: !warning,
        warning: warning,
        color: warning ? AppTheme.warnTint : null,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: warning ? AppTheme.warnText : AppTheme.accentText),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null) Text(title!, style: AppText.label.copyWith(color: warning ? AppTheme.warnText : AppTheme.text)),
              Text(text, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ]),
      );
}
