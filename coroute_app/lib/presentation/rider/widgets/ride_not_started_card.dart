import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../data/models/convoy_model.dart';
import '../../../data/models/rider_model.dart';
import '../../../domain/ride/moving_detector.dart';
import '../../../domain/ride/ride_lifecycle.dart';

/// v3.64 one ride type, rider-started. While the ride is planned (not started) the cockpit shows this card:
/// the planned time (if any), how many riders are in, and for the host / Lead "Start ride". Positions go every 5 s
/// meanwhile. When this phone looks like it is riding ([MovingDetector]), the host is asked once
/// "Have you started riding?" (Start / Not yet = 10 minutes snooze). SOS and crash detection work the same before
/// the start; nothing here touches them.
class RideNotStartedCard extends StatefulWidget {
  final ConvoyModel convoy;
  final RiderModel? me;
  final bool canStart;

  /// Starts the ride (POST status STARTED). Returns an error message, or null when it started.
  final Future<String?> Function() onStart;
  const RideNotStartedCard({super.key, required this.convoy, required this.me, required this.canStart, required this.onStart});

  @override
  State<RideNotStartedCard> createState() => _RideNotStartedCardState();
}

class _RideNotStartedCardState extends State<RideNotStartedCard> {
  final MovingDetector _moving = MovingDetector();
  bool _starting = false;
  int _lastFixMs = 0;

  @override
  void didUpdateWidget(covariant RideNotStartedCard old) {
    super.didUpdateWidget(old);
    final me = widget.me;
    if (me == null || !widget.canStart || me.lastSeenEpochMs == _lastFixMs) return;
    _lastFixMs = me.lastSeenEpochMs;
    final ask = _moving.feed(lat: me.lat, lng: me.lng, speedKmh: me.speedKmh, nowMs: me.lastSeenEpochMs, accuracyM: me.accuracyM ?? 10);
    if (ask) WidgetsBinding.instance.addPostFrameCallback((_) => _askStarted());
  }

  Future<void> _askStarted() async {
    if (!mounted) return;
    final yes = await showAppDialog<bool>(
      context,
      builder: (ctx) => AlertDialog(
        key: const Key('ride_started_prompt'),
        title: const Text('Have you started riding?'),
        content: const Text('Start the ride so your group, the route and the ride stats follow you.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Start ride')),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      await _start();
    } else {
      _moving.notYet(DateTime.now().millisecondsSinceEpoch);
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final err = await widget.onStart();
      if (!mounted) return;
      if (err == null) {
        _moving.reset();
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(err)));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.convoy;
    final riders = c.riders.length;
    final line = RideLifecycle.statusLine(c.tripStatus, riders: riders, scheduledAt: c.scheduledAt, isLead: widget.canStart);
    return Container(
      key: const Key('ride_not_started_card'),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: AppTheme.card.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.brand.withValues(alpha: 0.7), width: 1.5),
        boxShadow: dsFloatingShadow(),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded, color: AppTheme.accentText, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(c.roundTrip ? 'Round trip not started' : 'Ride not started', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
                const SizedBox(height: 2),
                Text(
                  '$line · ${riders <= 1 ? 'just you so far' : '$riders riders in'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(color: AppTheme.text2),
                ),
              ],
            ),
          ),
          if (widget.canStart) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: FilledButton.icon(
                key: const Key('ride_start_button'),
                onPressed: _starting ? null : _start,
                icon: _starting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow_rounded),
                label: const Text('Start ride'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
