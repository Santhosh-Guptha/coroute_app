import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/voice/nearby_channel_service.dart';
import '../../../domain/voice/channels_policy.dart';

/// Phase 1 Talk, build 3: compact 64 px channel selector pills (`Ride`, `Friends`, `Nearby`).
///
/// Colors: `Ride` = CoRoute teal, `Friends` = Visor blue (`#35679F`),
/// `Nearby` = Ink with teal outline. ZERO red anywhere in channel UI.
class ChannelPillsRow extends StatelessWidget {
  const ChannelPillsRow({
    super.key,
    required this.activeChannel,
    required this.friendsVisible,
    required this.nearbyVisible,
    required this.inGroupRide,
    required this.speedKmh,
    required this.onSelect,
    this.onStoppedRequired,
  });

  static const Color friendsVisorBlue = CockpitPalette.friendsVisorBlue;
  static const Color nearbyInk = CockpitPalette.nearbyInk;

  final TalkChannel activeChannel;
  final bool friendsVisible;
  final bool nearbyVisible;
  final bool inGroupRide;
  final double speedKmh;
  final ValueChanged<TalkChannel> onSelect;
  final VoidCallback? onStoppedRequired;

  @override
  Widget build(BuildContext context) {
    if (!friendsVisible && !nearbyVisible) return const SizedBox.shrink();
    final channels = <TalkChannel>[
      if (inGroupRide || friendsVisible || nearbyVisible) TalkChannel.ride,
      if (friendsVisible) TalkChannel.friends,
      if (nearbyVisible) TalkChannel.nearby,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < channels.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          _ChannelPill(
            channel: channels[i],
            selected: activeChannel == channels[i],
            onTap: () {
              if (!ChannelsPolicy.canChangeByTap(speedKmh: speedKmh)) {
                onStoppedRequired?.call();
                return;
              }
              onSelect(channels[i]);
            },
          ),
        ],
      ],
    );
  }
}

class _ChannelPill extends StatelessWidget {
  const _ChannelPill({
    required this.channel,
    required this.selected,
    required this.onTap,
  });

  final TalkChannel channel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color border;
    final Color textColor;
    switch (channel) {
      case TalkChannel.ride:
        fill = selected ? AppTheme.primary : ChannelPillsRow.nearbyInk;
        border = AppTheme.primary;
        textColor = selected ? Colors.black : Colors.white;
        break;
      case TalkChannel.friends:
        fill = selected ? ChannelPillsRow.friendsVisorBlue : ChannelPillsRow.nearbyInk;
        border = ChannelPillsRow.friendsVisorBlue;
        textColor = Colors.white;
        break;
      case TalkChannel.nearby:
        fill = selected ? ChannelPillsRow.nearbyInk : CockpitPalette.nearbyUnselected;
        border = selected ? AppTheme.primary : AppTheme.primary.withValues(alpha: 0.45);
        textColor = selected ? AppTheme.primary : Colors.white70;
        break;
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64, minWidth: 84),
      child: Material(
        color: fill,
        shape: StadiumBorder(
          side: BorderSide(color: border, width: selected ? 2.0 : 1.2),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Center(
              child: Text(
                ChannelsPolicy.pillLabel(channel),
                style: TextStyle(
                  color: textColor,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pre-built safety/help quick cards for the Nearby channel (zero free text or photos).
class NearbyQuickCardsRow extends StatelessWidget {
  const NearbyQuickCardsRow({
    super.key,
    required this.speedKmh,
    required this.onSendCard,
    this.lastSpeaker,
    this.onReportSpeaker,
    this.onStoppedRequiredForReport,
  });

  final double speedKmh;
  final ValueChanged<NearbyQuickCard> onSendCard;
  final NearbySpeakerMeta? lastSpeaker;
  final ValueChanged<NearbySpeakerMeta>? onReportSpeaker;
  final VoidCallback? onStoppedRequiredForReport;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final card in NearbyQuickCard.values)
          ActionChip(
            backgroundColor: ChannelPillsRow.nearbyInk,
            side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.7)),
            label: Text(
              card.label,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
            ),
            onPressed: () => onSendCard(card),
          ),
        if (lastSpeaker != null && onReportSpeaker != null)
          ActionChip(
            backgroundColor: ChannelPillsRow.nearbyInk,
            side: BorderSide(color: AppTheme.warning.withValues(alpha: 0.7)),
            avatar: const Icon(Icons.flag_outlined, size: 16, color: Colors.white70),
            label: Text(
              'Block / Report ${lastSpeaker!.firstName}',
              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 12),
            ),
            onPressed: () {
              if (!ChannelsPolicy.canOpenBlockReportSheet(speedKmh: speedKmh)) {
                onStoppedRequiredForReport?.call();
                return;
              }
              onReportSpeaker!(lastSpeaker!);
            },
          ),
      ],
    );
  }
}

/// Compact incoming Nearby quick-card or speaker pill (Ink + teal outline; zero red).
class NearbyIncomingBanner extends StatelessWidget {
  const NearbyIncomingBanner({
    super.key,
    required this.event,
    required this.speedKmh,
    required this.onDismiss,
    required this.onReport,
    this.onStoppedRequired,
  });

  final NearbyQuickCardEvent event;
  final double speedKmh;
  final VoidCallback onDismiss;
  final VoidCallback onReport;
  final VoidCallback? onStoppedRequired;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ChannelPillsRow.nearbyInk,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.primary, width: 1.4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.radar_rounded, size: 18, color: AppTheme.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              event.displayLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.warning,
              minimumSize: const Size(52, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () {
              if (!ChannelsPolicy.canOpenBlockReportSheet(speedKmh: speedKmh)) {
                onStoppedRequired?.call();
                return;
              }
              onReport();
            },
            child: const Text('Report'),
          ),
          IconButton(tooltip: 'Dismiss', 
            icon: const Icon(Icons.close, size: 18, color: Colors.white70),
            onPressed: onDismiss,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showNearbyAdultConfirmSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: ChannelPillsRow.nearbyInk,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Nearby riders (18+)',
              style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            const Text(
              'Confirm you are 18 or older to join the opt-in Nearby voice channel. Only your first name, bike type and coarse distance are shown while opted in. It resets at ride end.',
              style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 54,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.black,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('I confirm I am 18+', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<({String reason, bool block})?> showNearbyBlockReportSheet(
  BuildContext context, {
  required NearbySpeakerMeta speaker,
}) {
  String reason = 'spam';
  bool block = true;
  return showModalBottomSheet<({String reason, bool block})>(
    context: context,
    backgroundColor: ChannelPillsRow.nearbyInk,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Block & report ${speaker.displayLine}',
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in const [
                    ('spam', 'Spam'),
                    ('abuse', 'Abuse'),
                    ('unsafe_riding', 'Unsafe riding'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: reason == entry.$1,
                      onSelected: (_) => setState(() => reason = entry.$1),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Block this rider too', style: TextStyle(color: Colors.white)),
                value: block,
                onChanged: (v) => setState(() => block = v),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 56,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.warning,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.of(ctx).pop((reason: reason, block: block)),
                  child: const Text('Send Report', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
