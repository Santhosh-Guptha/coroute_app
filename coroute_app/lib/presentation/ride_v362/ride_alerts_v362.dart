import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/ride/ride_v362.dart';
import 'ride_v362_kit.dart';

/// v3.62 wave 7 (board Ride_Alerts, "plain words, no jokes"): the SEPARATED and STOPPED cards in the cockpit's alert
/// slot, with a caps kicker and the rider's initials.
///
/// Layout only. The cockpit still decides whether the alert shows, its tier, its title and message (word for word from
/// AlertPolicy), its action and its dismiss; speech and sound are untouched. The tier keeps the same colours and the
/// same 2 dp border as [RideAlert], so the card is never less prominent. Critical alerts, SOS, incidents and the
/// missing-rider check never come here: they keep their own cards.
class RidePackAlertV362 extends StatelessWidget {
  const RidePackAlertV362({
    super.key,
    required this.kind,
    required this.tier,
    required this.title,
    this.message,
    this.riderName,
    this.myRoleTag,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
  });

  final PackAlertKind kind;
  final AlertTier tier;
  final String title;
  final String? message;

  /// The rider the alert is about (null: draws the tier icon instead of initials).
  final String? riderName;

  /// LEAD / SWEEPER when I hold that role ("SEPARATED · YOU ARE LEAD").
  final String? myRoleTag;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  /// The kicker words for [kind] (caps are applied when drawn).
  static String kickerFor(PackAlertKind kind, String? myRoleTag) {
    final base = switch (kind) {
      PackAlertKind.separated => rideT('v362.ride.alert.separated'),
      PackAlertKind.separatedMe => rideT('v362.ride.alert.separatedMe'),
      PackAlertKind.stopped => rideT('v362.ride.alert.stopped'),
    };
    if (kind == PackAlertKind.separatedMe || myRoleTag == null) return base;
    final you = myRoleTag == 'LEAD' ? rideT('v362.ride.alert.youLead') : rideT('v362.ride.alert.youSweep');
    return '$base · $you';
  }

  @override
  Widget build(BuildContext context) {
    final critical = tier == AlertTier.critical;
    final important = tier == AlertTier.important;
    // The same colours as RideAlert for the same tier.
    final Color bg = critical ? AppTheme.sos : (important ? AppTheme.warnTint : AppTheme.card);
    final Color fg = critical ? StatusColors.onCritical : AppTheme.text;
    final Color sub = critical ? StatusColors.onCritical : AppTheme.text2;
    final Color border = critical ? AppTheme.sos : (important ? AppTheme.warnBorder : AppTheme.border);
    final Color kickerColor = critical ? StatusColors.onCritical : (important ? AppTheme.warnText : AppTheme.accentStrong);
    final Color actionFg = critical ? StatusColors.onCritical : (important ? AppTheme.warnText : AppTheme.accentText);
    final Color actionBg = critical ? Colors.black.withValues(alpha: 0.18) : (important ? AppTheme.card : AppTheme.tint);
    final m = message;
    final name = riderName;
    final action = actionLabel;
    final tap = onAction;
    final dismiss = onDismiss;
    return Semantics(
      container: true,
      liveRegion: critical,
      child: Material(
        key: const Key('ride_v362_pack_alert'),
        color: bg,
        elevation: RideAlert.nightContrast ? 6 : 0,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.lgAll,
          side: BorderSide(color: important && RideAlert.nightContrast ? AppTheme.warnText : border, width: RideAlert.nightContrast ? 3 : 2),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(Space.s12, Space.s12, dismiss == null ? Space.s12 : Space.s4, Space.s12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (name != null && kind != PackAlertKind.separatedMe)
                RideInitialsV362(name: name, ring: important ? AppTheme.warnText : AppTheme.primary, size: 40)
              else
                SizedBox(width: 40, height: 40, child: Icon(tier.icon, color: kickerColor, size: 26)),
              const SizedBox(width: Space.s12),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  RideKickerV362(kickerFor(kind, myRoleTag), color: kickerColor),
                  const SizedBox(height: 2),
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(color: fg, fontWeight: FontWeight.w700)),
                  if (m != null && m.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(m, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: sub)),
                    ),
                  if (action != null && tap != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: TextButton(
                        onPressed: tap,
                        style: TextButton.styleFrom(
                          foregroundColor: actionFg,
                          backgroundColor: actionBg,
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: Space.s12),
                          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
                          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        child: Text(action, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ]),
              ),
              if (dismiss != null)
                IconButton(
                  onPressed: dismiss,
                  tooltip: 'Dismiss',
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(Icons.close_rounded, color: sub, size: 20),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
