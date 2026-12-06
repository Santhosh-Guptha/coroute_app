import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/design_kit.dart';
import '../../../domain/notify/status_text.dart';
import '../../../domain/safety/calm_alert_policy.dart';

/// Slim 1-line top amber banner shown to the pack while 1-2 nearest riders check (PackCalm).
class PackCalmBanner extends StatelessWidget {
  final String riderName;
  final String? checkerName;

  const PackCalmBanner({
    super.key,
    required this.riderName,
    this.checkerName,
  });

  @override
  Widget build(BuildContext context) {
    final text = CalmAlertCopy.packCalmBanner(riderName, checkerName);
    return Semantics(
      liveRegion: true,
      label: text,
      child: Material(
        color: AppTheme.warnTint,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppTheme.warnBorder, width: 1.5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.sensors_rounded, size: 18, color: AppTheme.warnText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.warnText,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slim 1-line top green banner when a rider is cleared safe (PackGreen, auto-fades after 20 s).
class PackGreenBanner extends StatelessWidget {
  final String riderName;
  final String? checkerName;
  final VoidCallback? onDismiss;

  const PackGreenBanner({
    super.key,
    required this.riderName,
    this.checkerName,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final text = CalmAlertCopy.packGreenBanner(riderName, checkerName: checkerName);
    final greenBg = AppTheme.success.withValues(alpha: AppTheme.isLight ? 0.14 : 0.22);
    final greenFg = AppTheme.isLight ? CockpitPalette.calmGreenFgLight : AppTheme.success;
    return Semantics(
      liveRegion: true,
      label: text,
      child: Material(
        color: greenBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppTheme.success.withValues(alpha: 0.7), width: 1.5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: greenFg),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: greenFg,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onDismiss != null)
                IconButton(
                  tooltip: 'Dismiss',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(Icons.close_rounded, size: 16, color: greenFg),
                  onPressed: onDismiss,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared compact quarter-screen card shell placed above the bottom speed bar.
class _CalmQuarterCard extends StatelessWidget {
  final Color borderColor;
  final Color accentColor;
  final IconData icon;
  final String badge;
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const _CalmQuarterCard({
    required this.borderColor,
    required this.accentColor,
    required this.icon,
    required this.badge,
    required this.title,
    this.subtitle,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 2),
        boxShadow: dsFloatingShadow(),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: AppTheme.isLight ? 0.14 : 0.22),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: accentColor),
                    const SizedBox(width: 5),
                    Text(
                      badge,
                      style: TextStyle(color: accentColor, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppTheme.text, fontSize: 18, fontWeight: FontWeight.w700, height: 1.25),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: AppTheme.text2, fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.35),
            ),
          ],
          const SizedBox(height: 12),
          ...actions,
        ],
      ),
    );
  }
}

/// Compact riding card shown ONLY to the 1-2 closest riders during CHECKING (NearbyAsk).
class NearbyAskCard extends StatelessWidget {
  final String riderName;
  final String? distanceText;
  final bool rollUpRequired;
  final int? secondsLeft;
  final VoidCallback onVoteOk;
  final VoidCallback onVoteHelp;
  final VoidCallback onVoteCantSee;

  const NearbyAskCard({
    super.key,
    required this.riderName,
    this.distanceText,
    this.rollUpRequired = false,
    this.secondsLeft,
    required this.onVoteOk,
    required this.onVoteHelp,
    required this.onVoteCantSee,
  });

  @override
  Widget build(BuildContext context) {
    final distBadge = [
      'CHECKING',
      if (distanceText != null && distanceText!.isNotEmpty) distanceText!,
      if (secondsLeft != null && secondsLeft! > 0) '${secondsLeft}s',
    ].join(' · ');

    return _CalmQuarterCard(
      borderColor: AppTheme.warnBorder,
      accentColor: AppTheme.warnText,
      icon: Icons.visibility_rounded,
      badge: distBadge,
      title: CalmAlertCopy.nearbyAskTitle(riderName),
      subtitle: rollUpRequired ? CalmAlertCopy.rollUpHint : CalmAlertCopy.nearbyAskBody,
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_ask_ok'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onVoteOk,
                icon: const Icon(Icons.check_rounded, size: 22),
                label: const Text(
                  CalmAlertCopy.askOkButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_ask_help'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.sos,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onVoteHelp,
                icon: const Icon(Icons.emergency_rounded, size: 22),
                label: const Text(
                  CalmAlertCopy.askHelpButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('calm_ask_cant_see'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.text,
            side: BorderSide(color: AppTheme.border2, width: 1.5),
            minimumSize: const Size.fromHeight(64),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onVoteCantSee,
          icon: const Icon(Icons.visibility_off_outlined, size: 20),
          label: const Text(
            CalmAlertCopy.askCantSeeButton,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// Owner 10-second veto card ("Vikram says you are safe. Closing in 8s.").
class VetoCard extends StatelessWidget {
  final String checkerName;
  final int secondsLeft;
  final VoidCallback onKeepOpen;
  final VoidCallback onConfirmSafe;

  const VetoCard({
    super.key,
    required this.checkerName,
    required this.secondsLeft,
    required this.onKeepOpen,
    required this.onConfirmSafe,
  });

  @override
  Widget build(BuildContext context) {
    final safeSecs = secondsLeft.clamp(0, 60);
    return _CalmQuarterCard(
      borderColor: AppTheme.warnBorder,
      accentColor: AppTheme.warnText,
      icon: Icons.timer_outlined,
      badge: 'CLOSING IN ${safeSecs}S',
      title: CalmAlertCopy.vetoTitle(checkerName, safeSecs),
      subtitle: 'Tap or hold your headset button to keep it open.',
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_veto_keep'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.sos,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onKeepOpen,
                icon: const Icon(Icons.pan_tool_rounded, size: 20),
                label: const Text(
                  CalmAlertCopy.vetoKeepButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_veto_ok'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onConfirmSafe,
                icon: const Icon(Icons.check_rounded, size: 22),
                label: const Text(
                  CalmAlertCopy.vetoOkButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Rule 8 dead-zone queued SOS prompt (>30 s, >250 m, >20 km/h).
class LateSosCard extends StatelessWidget {
  final int queuedSec;
  final int autoSendSecondsLeft;
  final VoidCallback onSendNow;
  final VoidCallback onSafeDrop;

  const LateSosCard({
    super.key,
    required this.queuedSec,
    required this.autoSendSecondsLeft,
    required this.onSendNow,
    required this.onSafeDrop,
  });

  @override
  Widget build(BuildContext context) {
    return _CalmQuarterCard(
      borderColor: AppTheme.warnBorder,
      accentColor: AppTheme.warnText,
      icon: Icons.wifi_tethering_rounded,
      badge: 'AUTO-CHECK IN ${autoSendSecondsLeft.clamp(0, 10)}S',
      title: CalmAlertCopy.lateSosTitle(queuedSec),
      subtitle: 'You rode on while offline. Should we still ask for help?',
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_late_send'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.sos,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onSendNow,
                icon: const Icon(Icons.emergency_rounded, size: 20),
                label: const Text(
                  CalmAlertCopy.lateSosSendButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('calm_late_safe'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onSafeDrop,
                icon: const Icon(Icons.check_rounded, size: 20),
                label: const Text(
                  CalmAlertCopy.lateSosSafeButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Compact quarter-screen card for NearestGo or PackRed emergency.
class PackRedCard extends StatelessWidget {
  final String riderName;
  final String distanceText;
  final bool isNearestGo;
  final VoidCallback onNavigate;
  final VoidCallback onOpenSheet;

  const PackRedCard({
    super.key,
    required this.riderName,
    required this.distanceText,
    this.isNearestGo = false,
    required this.onNavigate,
    required this.onOpenSheet,
  });

  @override
  Widget build(BuildContext context) {
    return _CalmQuarterCard(
      borderColor: AppTheme.sos,
      accentColor: AppTheme.sos,
      icon: isNearestGo ? Icons.directions_bike_rounded : Icons.warning_rounded,
      badge: isNearestGo ? 'NEAREST RIDER' : 'EMERGENCY',
      title: isNearestGo ? CalmAlertCopy.nearestGoTitle : CalmAlertCopy.packRedTitle(riderName, distanceText),
      subtitle: isNearestGo ? CalmAlertCopy.nearestGoFollowHint : CalmAlertCopy.packRedFollowHint,
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: isNearestGo ? AppTheme.success : AppTheme.sos,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onNavigate,
                icon: const Icon(Icons.navigation_rounded, size: 22),
                label: Text(
                  'Navigate to ${StatusText.safetyNameOr(riderName, 'the rider')}', // v3.62 QA6: short safety name
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.text,
                side: BorderSide(color: AppTheme.border2, width: 1.5),
                minimumSize: const Size(88, 64),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: onOpenSheet,
              child: const Text('Open', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ],
    );
  }
}

/// Owner prompt when a far-away rider sent SOS_ASK_OK.
class AskOkCard extends StatelessWidget {
  final String byName;
  final VoidCallback onConfirmSafe;
  final VoidCallback onKeepOpen;

  const AskOkCard({
    super.key,
    required this.byName,
    required this.onConfirmSafe,
    required this.onKeepOpen,
  });

  @override
  Widget build(BuildContext context) {
    return _CalmQuarterCard(
      borderColor: AppTheme.warnBorder,
      accentColor: AppTheme.warnText,
      icon: Icons.support_agent_rounded,
      badge: 'GROUP CHECK',
      title: '$byName asks if you are safe',
      subtitle: 'Tap Yes if your emergency alert can be closed now.',
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onConfirmSafe,
                icon: const Icon(Icons.check_rounded, size: 20),
                label: const Text("Yes, I'm safe", maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.text,
                  side: BorderSide(color: AppTheme.border2, width: 1.5),
                  minimumSize: const Size.fromHeight(64),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onKeepOpen,
                child: const Text('Keep it open', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
