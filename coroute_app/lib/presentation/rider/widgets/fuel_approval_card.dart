import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';

/// Round 25: the fuel reroute question on the cockpit ("Fuel low. Indian Oil 6 km ahead, 1 km
/// detour. Go there?"). Large, glove-sized buttons (56 dp), one tap while moving. The bar runs
/// down [secondsLeft]; when it ends the card calls [onTimeout] (counted as Not now). The route
/// changes only through [onGo] / [onGroup]; nothing happens on its own.
class FuelApprovalCard extends StatelessWidget {
  const FuelApprovalCard({
    super.key,
    required this.title,
    required this.message,
    required this.secondsLeft,
    required this.onGo,
    required this.onNotNow,
    required this.onTimeout,
    this.onGroup,
    this.urgent = false,
    this.goLabel = 'Go there',
    this.notNowLabel = 'Not now',
  });

  final String title, message, goLabel, notNowLabel;
  final int secondsLeft;
  final VoidCallback onGo, onNotNow, onTimeout;

  /// The lead in a group ride: "Fuel stop for the whole group" (the group fuel stop path).
  final VoidCallback? onGroup;
  final bool urgent;

  static const totalSeconds = 20;

  @override
  Widget build(BuildContext context) {
    final accent = urgent ? AppTheme.sos : AppTheme.warnText;
    final start = (secondsLeft / totalSeconds).clamp(0.0, 1.0);
    return Semantics(
      container: true,
      liveRegion: true,
      label: '$title. $message',
      child: Material(
        color: AppTheme.card,
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent, width: 2),
          ),
          padding: const EdgeInsets.fromLTRB(Space.s16, Space.s12, Space.s16, Space.s12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.local_gas_station_rounded, color: accent, size: 28),
                  const SizedBox(width: Space.s8),
                  Expanded(
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: AppText.title.copyWith(color: accent, fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: Space.s4),
              Text(message, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontSize: 16, color: AppTheme.text)),
              const SizedBox(height: Space.s8),
              // The countdown: a fresh animation per offer (the key carries the message).
              TweenAnimationBuilder<double>(
                key: ValueKey('fuel-countdown-$message'),
                tween: Tween(begin: start, end: 0),
                duration: Duration(seconds: secondsLeft.clamp(0, totalSeconds)),
                onEnd: onTimeout,
                builder: (_, v, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: v, minHeight: 4, color: accent, backgroundColor: AppTheme.border),
                ),
              ),
              const SizedBox(height: Space.s12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('fuel-offer-not-now'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        foregroundColor: AppTheme.text,
                        side: BorderSide(color: AppTheme.border, width: 1.5),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: onNotNow,
                      child: Text(notNowLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: Space.s12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const ValueKey('fuel-offer-go'),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        backgroundColor: AppTheme.brand,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: onGo,
                      icon: const Icon(Icons.navigation_rounded, size: 22),
                      label: Text(goLabel, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
              if (onGroup != null) ...[
                const SizedBox(height: Space.s8),
                TextButton.icon(
                  key: const ValueKey('fuel-offer-group'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: onGroup,
                  icon: const Icon(Icons.groups_rounded, size: 20),
                  label: const Text('Fuel stop for the whole group', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Filled up at (station)?" after a stop at a fuel station. Yes = a full tank; No = nothing changes.
class RefuelQuestionCard extends StatelessWidget {
  const RefuelQuestionCard({super.key, required this.title, required this.message, required this.onAnswer, this.onSome});

  final String title, message;
  final void Function(bool filled) onAnswer;

  /// v3.64 (A3): "Some" (not a full tank): the cockpit asks the amount in ₹ or litres.
  final VoidCallback? onSome;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.card,
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.brand, width: 1.5)),
        padding: const EdgeInsets.all(Space.s12),
        child: Row(
          children: [
            Icon(Icons.local_gas_station_rounded, color: AppTheme.brand, size: 26),
            const SizedBox(width: Space.s8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: AppText.title.copyWith(fontSize: 16)),
                  Text(message, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.muted)),
                ],
              ),
            ),
            const SizedBox(width: Space.s8),
            OutlinedButton(
              key: const ValueKey('refuel-no'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)),
              onPressed: () => onAnswer(false),
              child: const Text('No'),
            ),
            if (onSome != null) ...[
              const SizedBox(width: Space.s8),
              OutlinedButton(
                key: const ValueKey('refuel-some'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)),
                onPressed: onSome,
                child: const Text('Some'),
              ),
            ],
            const SizedBox(width: Space.s8),
            ElevatedButton(
              key: const ValueKey('refuel-yes'),
              style: ElevatedButton.styleFrom(minimumSize: const Size(96, 52), backgroundColor: AppTheme.brand, foregroundColor: Colors.white),
              onPressed: () => onAnswer(true),
              child: const Text('Yes, full', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
