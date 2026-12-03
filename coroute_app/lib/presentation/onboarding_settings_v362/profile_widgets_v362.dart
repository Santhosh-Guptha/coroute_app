import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../social/user_avatar.dart';
import 'os_widgets_v362.dart';

/// v3.62 wave 6 Profile building blocks (boards Profile_Main, Profile_EditInPlace, Profile_PublicView). The rider
/// card shows only what the app already has: picture, name, @username, "Riding since", the active bike and how the
/// rider rides. The board's card number, home base and "about you" have no gateway field and are left out.

/// One labelled fact on the rider card ("Iron horse · Himalayan 450").
class RiderCardFact {
  const RiderCardFact(this.label, this.value);
  final String label;
  final String value;
}

/// The "CoRoute rider card": the brand hero with the picture, name, handle, a since line and up to two facts.
class RiderCardV362 extends StatelessWidget {
  const RiderCardV362({
    super.key,
    required this.name,
    this.handle = '',
    this.since = '',
    this.avatarUrl,
    this.avatarLabel,
    this.facts = const [],
    this.kicker,
    this.action,
    this.badge,
  });

  final String name;
  final String handle;
  final String since;
  final String? avatarUrl;

  /// What the initials come from (username or name).
  final String? avatarLabel;
  final List<RiderCardFact> facts;
  final String? kicker;

  /// A button under the card body (Edit card, Add friend...).
  final Widget? action;

  /// A small chip next to the kicker (relation, "You").
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    return DsHeroCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text((kicker ?? osT('v362.pf.card.kicker')).toUpperCase(),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.overline.copyWith(color: DsHeroCard.overline, letterSpacing: 0.8)),
          ),
          ?badge,
        ]),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle),
            child: UserAvatar(label: avatarLabel ?? name, avatarUrl: avatarUrl, size: 68, filled: true),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(
                header: true,
                child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(color: Colors.white, fontSize: 22, height: 1.15)),
              ),
              if (handle.isNotEmpty) Text(handle, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: DsHeroCard.secondary)),
              if (since.isNotEmpty) Text(since, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: DsHeroCard.secondary)),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        const OsLaneMarks(),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 18, runSpacing: 8, children: [
            for (final f in facts)
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(f.label.toUpperCase(), style: AppText.overline.copyWith(color: DsHeroCard.overline, fontSize: 10, letterSpacing: 0.6)),
                Text(f.value, style: AppText.body.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
              ]),
          ]),
        ],
        if (action != null) ...[const SizedBox(height: 14), action!],
      ]),
    );
  }
}

/// "Miles in the bank": three big numbers in one card.
class ProfileMilesV362 extends StatelessWidget {
  const ProfileMilesV362({super.key, required this.cells});

  /// (value, label) pairs.
  final List<(String, String)> cells;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      key: const Key('pf_miles'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final c in cells)
          Expanded(
            child: Semantics(
              label: '${c.$1} ${c.$2}',
              excludeSemantics: true,
              child: Column(children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(c.$1, maxLines: 1, style: AppText.headline.copyWith(fontSize: 24, color: AppTheme.accentText)),
                ),
                const SizedBox(height: 2),
                Text(c.$2, textAlign: TextAlign.center, style: AppText.caption),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Riding hours as "142 h" or "2.5 h".
String pfHours(double h) => h % 1 == 0 ? '${h.toInt()} h' : '${h.toStringAsFixed(1)} h';

/// A thousands separator for the big numbers ("4,820").
String pfThousands(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0 && s[i - 1] != '-') b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
