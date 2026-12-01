import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/ride/seat_change.dart';

/// Bottom approve card for Item 6 (`docs/NEXT_AGENT_PROMPT_seat_swaps.md` section 5):
/// - Never placed over the top turn banner (lives in bottom slot below Calm Alerts & voice)
/// - Title `"Ravi asks: swap bikes"` + 2-min countdown ring
/// - `Accept` / `Decline` buttons (only when both phones / rider stopped; moving renders a calm chip)
/// - Zero red colours (red stays strictly for SOS).
class SeatChangeApproveCard extends StatelessWidget {
  const SeatChangeApproveCard({
    super.key,
    required this.ask,
    required this.nowMs,
    required this.stopped,
    required this.onAccept,
    required this.onDecline,
  });

  final SeatChangeAsk ask;
  final int nowMs;
  final bool stopped;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  double get _progress {
    if (ask.expiresAtMs <= 0) return 1.0;
    final left = (ask.expiresAtMs - nowMs).clamp(0, SeatChangeAsk.ttl.inMilliseconds);
    return left / SeatChangeAsk.ttl.inMilliseconds;
  }

  String get _leftText {
    if (ask.expiresAtMs <= 0) return '2:00';
    final s = ((ask.expiresAtMs - nowMs).clamp(0, SeatChangeAsk.ttl.inMilliseconds) / 1000).ceil();
    final m = s ~/ 60;
    final r = s % 60;
    return '$m:${r.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('seat_approve_card_${ask.requestId}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.warnBorder, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: AppTheme.shadow.withValues(alpha: 0.14),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 42,
                height: 42,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: _progress,
                      strokeWidth: 3.5,
                      backgroundColor: AppTheme.border,
                      valueColor: AlwaysStoppedAnimation<Color>(AppTheme.warning),
                    ),
                    Text(
                      _leftText,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ask.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      stopped ? ask.message : 'Stop safely to answer.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.text2,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (stopped) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: ValueKey('seat_decline_${ask.requestId}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(64),
                      foregroundColor: AppTheme.text,
                      side: BorderSide(color: AppTheme.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: onDecline,
                    child: const Text(
                      'Decline',
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    key: ValueKey('seat_accept_${ask.requestId}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(64),
                      backgroundColor: AppTheme.brand,
                      foregroundColor: AppTheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: onAccept,
                    child: const Text(
                      'Accept',
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Short 1-line 4 s status banner after a seat change completes (`SEAT_CHANGED` / result).
class SeatChangeResultLine extends StatelessWidget {
  const SeatChangeResultLine({
    super.key,
    required this.notice,
    this.onDismiss,
  });

  final SeatChangeNotice notice;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('seat_change_result_line'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: notice.mine ? AppTheme.brand : AppTheme.border,
          width: 1.3,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.swap_horiz_rounded,
            size: 18,
            color: notice.mine ? AppTheme.accentText : AppTheme.text2,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              notice.message.isEmpty ? notice.title : '${notice.title} · ${notice.message}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.text,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: 4),
            Semantics(
              button: true,
              label: 'Dismiss',
              child: Material(
                type: MaterialType.transparency,
                child: InkResponse(
                  onTap: onDismiss,
                  customBorder: const CircleBorder(),
                  radius: 24,
                  child: Icon(Icons.close_rounded, size: 18, color: AppTheme.muted),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
