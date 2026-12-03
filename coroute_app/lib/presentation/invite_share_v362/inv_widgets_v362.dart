import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/rp_ledger.dart';
import '../../domain/road_cred/rp_values.dart';
import '../../domain/share/share_v362.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';

/// v3.62 wave 4 Invites and Share cards building blocks (design canvas "CoRoute v3.62 Redesign", boards Invite_* and
/// Share_*). Theme tokens only (light and dark), 48 dp targets and TalkBack labels on every control.

/// The new invite and share screens show only with `redesignV362` on (watching; for build methods).
bool invV362On(BuildContext context) => context.featureOn(FeatureFlagsService.redesignV362Flag);

/// Same, for taps and `open` helpers (no rebuild subscription).
bool invV362OnNow(BuildContext context) => context.featureOnNow(FeatureFlagsService.redesignV362Flag);

/// Rewards bits (the "+RP when an invitee rides" line, template locks): `roadCred` on and the service provided.
bool invCredOn(BuildContext context) {
  if (!context.featureOnNow(FeatureFlagsService.roadCredFlag)) return false;
  try {
    return context.read<RoadCredService?>()?.enabled ?? false;
  } catch (_) {
    return false;
  }
}

/// The rider's level and points for template locks (null while road cred is off or not loaded).
StudioStanding? invStanding(BuildContext context) {
  if (!invCredOn(context)) return null;
  final s = context.read<RoadCredService>().summary;
  return s == null ? null : StudioStanding(levelN: s.level.n, points: s.roadPoints);
}

/// The gateway's value for an invitee's first finished ride (falls back to the phone's mirror of the gateway).
int invInvitePoints(BuildContext context) {
  try {
    return context.read<RoadCredService?>()?.values?.pointsOf(RpReason.inviteRode) ?? RpValues.points[RpReason.inviteRode] ?? 0;
  } catch (_) {
    return RpValues.points[RpReason.inviteRode] ?? 0;
  }
}

/// A small caps section label ("YOUR USUAL PACK").
class InvLabel extends StatelessWidget {
  const InvLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(text.toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.8, color: AppTheme.text2)))),
          // v3.62 wave 4: the trailing note may wrap under large text instead of pushing the row off screen.
          if (trailing != null) ...[const SizedBox(width: 8), Flexible(child: Align(alignment: Alignment.centerRight, child: trailing))],
        ]),
      );
}

/// A rider picture (or initials) for invite rows.
class InvAvatar extends StatelessWidget {
  const InvAvatar({super.key, required this.name, this.avatarUrl, this.size = 40});
  final String name;
  final String? avatarUrl;
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: UserAvatar(label: name.isEmpty ? '?' : name, avatarUrl: avatarUrl, size: size));
}

/// A slider with its label and value above it (the Photo, Text, Colours and Stickers tabs).
class InvSlider extends StatelessWidget {
  const InvSlider({super.key, required this.label, required this.value, required this.min, required this.max, required this.onChanged, this.valueText, this.divisions});
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final String? valueText;
  final int? divisions;
  @override
  Widget build(BuildContext context) {
    final v = value.clamp(min, max).toDouble();
    final text = valueText ?? v.round().toString();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(label, style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
        Text(text, style: AppText.label),
      ]),
      Semantics(
        label: label,
        child: SizedBox(height: 48, child: Slider(value: v, min: min, max: max, divisions: divisions, label: text, onChanged: onChanged)),
      ),
    ]);
  }
}

/// A plain-words note under a section (theme tinted).
class InvNote extends StatelessWidget {
  const InvNote(this.text, {super.key, this.icon = Icons.info_outline_rounded});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: AppTheme.accentText),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]),
      );
}
