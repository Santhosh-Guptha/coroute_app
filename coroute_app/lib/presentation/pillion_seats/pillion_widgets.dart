import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../layouts_v3/settings_profile/layouts_v3.dart' show LayoutBandV3, BoldCardHeaderV3;
import '../social/user_avatar.dart';

// v3.62 pillion seats (owner, 6 Dec 2026; canvases Pillion_Seats_{Bold,Bold_Dark,Calm}.dc.html): the small parts the
// pillion screens share. Theme tokens only (light and dark), 48 dp targets, text wraps at x2.0. Riders are short names;
// the exact pickup spot shows only inside a pair that said yes.

/// A titled section: a card header + card in Bold, a band + plain rows in Calm.
List<Widget> pillionSection(bool bold, IconData icon, String title, List<Widget> body) => [
      const SizedBox(height: 8),
      if (bold) BoldCardHeaderV3(icon: icon, title: title) else LayoutBandV3(title),
      if (bold)
        DsCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body))
      else
        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
    ];

/// "6 riders · 2 pillion seats free" and its second line.
class PillionSeatsLine extends StatelessWidget {
  const PillionSeatsLine({super.key, required this.counts, this.onTap});
  final SeatCounts counts;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final sub = counts.subLine;
    final body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.two_wheeler_rounded, color: AppTheme.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(counts.line, key: const Key('ps_line'), style: AppText.title.copyWith(fontSize: 16)),
          if (sub.isNotEmpty) ...[const SizedBox(height: 2), Text(sub, style: AppText.body.copyWith(color: AppTheme.text2))],
        ]),
      ),
      if (onTap != null) Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
    ]);
    if (onTap == null) return Semantics(label: [counts.line, sub].where((e) => e.isNotEmpty).join('. '), child: ExcludeSemantics(child: body));
    return Semantics(
      button: true,
      label: [counts.line, sub, 'Open pillion seats'].where((e) => e.isNotEmpty).join('. '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: const Key('ps_line_open'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: body)),
      ),
    );
  }
}

/// A rider's seat card (free seat, looking rider, buddy): short name, level, bike, verified km, how we know each other,
/// pickup area, helmet. One TalkBack label; the action button stays its own control.
class SeatPersonCard extends StatelessWidget {
  const SeatPersonCard({super.key, required this.person, this.actionLabel, this.onAction, this.busy = false, this.showHelmet = true, this.badge});
  final SeatPerson person;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool busy;
  final bool showHelmet;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final p = person;
    final lines = <String>[
      if (p.bikeLine.isNotEmpty) p.bikeLine,
      if (p.kmLine.isNotEmpty) p.kmLine,
      if (p.knownLine.isNotEmpty) p.knownLine,
      if (p.pickupArea.isNotEmpty) 'Pickup on the way: ${p.pickupArea}',
      if (showHelmet) p.helmetLine,
      if (p.gear.isNotEmpty) 'Bring: ${p.gear.map((g) => g.label.toLowerCase()).join(', ')}',
      if (p.note.isNotEmpty) '"${p.note}"',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DsCard(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            label: p.semantics(action: '').replaceAll(RegExp(r'\.\s*$'), ''),
            child: ExcludeSemantics(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                UserAvatar(label: p.name, avatarUrl: p.avatarUrl, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(p.name, style: AppText.title.copyWith(fontSize: 16)),
                      if (p.levelName != null) DsChip(p.levelName!),
                      if (badge != null) DsChip(badge!),
                    ]),
                    for (final l in lines) Padding(padding: const EdgeInsets.only(top: 3), child: Text(l, style: AppText.body.copyWith(color: AppTheme.text2))),
                  ]),
                ),
              ]),
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: 10),
            DsButton(key: Key('ps_act_${p.userId}'), label: actionLabel!, height: 48, loading: busy, onPressed: busy ? null : onAction),
          ],
        ]),
      ),
    );
  }
}

/// A plain info line with an icon (wraps).
class PillionInfoLine extends StatelessWidget {
  const PillionInfoLine(this.text, {super.key, this.icon = Icons.info_outline_rounded, this.warning = false});
  final String text;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: warning ? AppTheme.warnText : AppTheme.text2),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: AppText.body.copyWith(color: warning ? AppTheme.warnText : AppTheme.text2))),
        ]),
      );
}

/// Small wrapped badges (request ticks).
class PillionBadges extends StatelessWidget {
  const PillionBadges(this.items, {super.key});
  final List<String> items;
  @override
  Widget build(BuildContext context) => items.isEmpty ? const SizedBox.shrink() : Wrap(spacing: 6, runSpacing: 6, children: [for (final b in items) DsChip(b)]);
}
