import 'package:flutter/material.dart';
import '../../domain/notify/status_text.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/rider_model.dart';
import '../../data/services/convoy_service.dart';
import '../../domain/ride/seat_change.dart';

/// Compact ask sheets for Item 6 (`docs/NEXT_AGENT_PROMPT_seat_swaps.md` section 5):
/// - Stopped-only
/// - Title of 4 words or fewer
/// - One summary line + `"Licence and insurance: your call"`
/// - Glove-sized buttons >= 64 px; never red.
Future<bool> showSeatChangeAskSheet(
  BuildContext context, {
  required ConvoyService service,
  required SeatChangeKind kind,
  required RiderModel me,
  required RiderModel target,
  required Map<String, RiderModel> riders,
}) async {
  final first = target.name.trim().isEmpty
      ? 'Rider'
      : target.name.trim().split(RegExp(r'\s+')).first;
  final handoverOptions = kind == SeatChangeKind.becomePillion
      ? SeatChangeRules.handoverCandidates(me, target, riders)
      : const <RiderModel>[];
  final canPark = kind == SeatChangeKind.becomePillion &&
      SeatChangeRules.canParkOwnBike(me, riders);

  String? selectedHandover = handoverOptions.length == 1
      ? handoverOptions.first.userId
      : (canPark ? null : handoverOptions.firstOrNull?.userId);
  var selectedPark = canPark && selectedHandover == null;

  final submitted = await showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: AppMotion.sheetStyleOf(context),
    isScrollControlled: true,
    backgroundColor: AppTheme.card,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => StatefulBuilder(
      builder: (ctx, setState) {
        final title = switch (kind) {
          SeatChangeKind.swapBikes => 'Swap bikes?',
          SeatChangeKind.changePlaces => 'Change places?',
          SeatChangeKind.sitPillion => 'Sit pillion here?',
          SeatChangeKind.handOverBike => 'Hand over bike?',
          SeatChangeKind.becomePillion => 'Ride pillion?',
        };
        final subtitle = switch (kind) {
          SeatChangeKind.swapBikes =>
            'Ask $first to ride each other\'s bike for this ride.',
          SeatChangeKind.changePlaces =>
            'Ask $first to switch rider and pillion on this bike.',
          SeatChangeKind.sitPillion =>
            'Ask $first before sitting pillion on their bike.',
          SeatChangeKind.handOverBike =>
            'Ask $first to take over riding your bike.',
          SeatChangeKind.becomePillion =>
            'Ask $first to carry you pillion; choose what happens to your bike.',
        };
        final canSend = kind != SeatChangeKind.becomePillion ||
            selectedPark ||
            (selectedHandover != null && selectedHandover!.isNotEmpty);

        return SeatChangeAskSheetContent(
          title: title,
          subtitle: subtitle,
          targetFirstName: first,
          kind: kind,
          handoverOptions: handoverOptions,
          canPark: canPark,
          selectedHandoverId: selectedHandover,
          selectedPark: selectedPark,
          canSend: canSend,
          onSelectHandover: (uid) => setState(() {
            selectedHandover = uid;
            selectedPark = false;
          }),
          onSelectPark: () => setState(() {
            selectedHandover = null;
            selectedPark = true;
          }),
          onCancel: () => Navigator.of(sheetCtx).pop(false),
          onSubmit: () => Navigator.of(sheetCtx).pop(true),
        );
      },
    ),
  );

  if (submitted != true || !context.mounted) return false;
  final ok = service.askSeatChange(
    kind: kind,
    targetUserId: target.userId,
    handoverToUserId: selectedHandover,
    park: selectedPark,
  );
  ScaffoldMessenger.maybeOf(context)
    ?..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Request sent. Waiting for approval.'
              : 'Seat change unavailable right now.',
        ),
      ),
    );
  return ok;
}

class SeatChangeAskSheetContent extends StatelessWidget {
  const SeatChangeAskSheetContent({
    super.key,
    required this.title,
    required this.subtitle,
    required this.targetFirstName,
    required this.kind,
    this.handoverOptions = const [],
    this.canPark = false,
    this.selectedHandoverId,
    this.selectedPark = false,
    this.canSend = true,
    this.onSelectHandover,
    this.onSelectPark,
    this.onCancel,
    this.onSubmit,
  });

  final String title;
  final String subtitle;
  final String targetFirstName;
  final SeatChangeKind kind;
  final List<RiderModel> handoverOptions;
  final bool canPark;
  final String? selectedHandoverId;
  final bool selectedPark;
  final bool canSend;
  final ValueChanged<String>? onSelectHandover;
  final VoidCallback? onSelectPark;
  final VoidCallback? onCancel;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.text,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: TextStyle(color: AppTheme.text2, fontSize: 14, height: 1.3),
            ),
            if (kind == SeatChangeKind.becomePillion) ...[
              const SizedBox(height: 14),
              for (final r in handoverOptions)
                _ChoiceTile(
                  selected: !selectedPark && selectedHandoverId == r.userId,
                  icon: Icons.two_wheeler_rounded,
                  label: 'Hand over my bike to ${StatusText.safetyNameOr(r.name, 'the rider')}',
                  onTap: () => onSelectHandover?.call(r.userId),
                ),
              if (canPark)
                _ChoiceTile(
                  selected: selectedPark,
                  icon: Icons.local_parking_rounded,
                  label: 'Leave my bike here (parked)',
                  onTap: () => onSelectPark?.call(),
                ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Licence and insurance: your call',
                      style: TextStyle(
                        color: AppTheme.text2,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // v3.62 QA: side by side only when both labels fit on one line (a long name stacks instead of "Ask Sri…");
            // Size(0, 64) instead of a full-width minimum so FitRow can measure the label (FitRow sets the width).
            FitRow(
              gap: 12,
              runGap: 8,
              children: [
                OutlinedButton(
                  key: const ValueKey('seat_ask_cancel'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 64),
                    foregroundColor: AppTheme.text,
                    side: BorderSide(color: AppTheme.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: onCancel,
                  child: const Text(
                    'Cancel',
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                FilledButton(
                  key: const ValueKey('seat_ask_send'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 64),
                    backgroundColor: AppTheme.brand,
                    foregroundColor: AppTheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: canSend ? onSubmit : null,
                  child: Text(
                    'Ask $targetFirstName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? AppTheme.primarySoft : AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? AppTheme.brand : AppTheme.border,
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: selected ? AppTheme.accentText : AppTheme.text2,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? AppTheme.brand : AppTheme.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
