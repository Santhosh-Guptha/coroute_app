import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/ride_heartbeat_service.dart';
import '../../domain/tracking/ride_kill_detector.dart';
import 'oem_battery_guide.dart';

/// v3.64 B9: one-time card on Home after the phone closed CoRoute during a live ride, with the brand's battery steps.
class ClosedDuringRideCard extends StatelessWidget {
  const ClosedDuringRideCard({super.key});

  @override
  Widget build(BuildContext context) {
    final hb = context.watch<RideHeartbeatService?>();
    final gap = hb?.pendingGap;
    if (hb == null || gap == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Semantics(
        container: true,
        label: 'CoRoute was closed during your ride',
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.hyperAmber.withValues(alpha: 0.6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.battery_alert_rounded, color: AppTheme.hyperAmber),
                const SizedBox(width: 8),
                Expanded(child: Text('Your phone closed CoRoute', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary))),
              ]),
              const SizedBox(height: 6),
              Text(RideKillDetector.message(gap), style: TextStyle(color: AppTheme.textSecondary)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () async {
                      hb.dismiss();
                      await OemBatteryGuide.show(context);
                    },
                    child: const Text('Fix battery settings'),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(onPressed: hb.dismiss, child: const Text('Not now')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
