import 'package:flutter/material.dart';
import '../../../domain/notify/status_text.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../data/models/convoy_model.dart';
import '../../../data/models/rider_model.dart';
import '../../../data/services/intercom_service.dart';
import '../../../data/services/voice/nearby_channel_service.dart';
import '../../../domain/voice/channels_policy.dart';
import '../../widgets/feature_switch.dart';
import 'channel_pills.dart';

/// Full-width glove-friendly Voice Mic toggle bar (single ON/OFF control).
///
/// Features:
/// - Glove-accessible 56 dp height with 16 dp rounded corners.
/// - Integrated audio waveform visualizer.
/// - Dynamic states: Off (default), Voice Mic On, Transmitting, and Receiving.
/// - Single-tap toggle with haptic feedback.
class MinimalHoldToTalkBar extends StatefulWidget {
  final ConvoyModel convoy;
  final RiderModel me;

  const MinimalHoldToTalkBar({
    super.key,
    required this.convoy,
    required this.me,
  });

  @override
  State<MinimalHoldToTalkBar> createState() => _MinimalHoldToTalkBarState();
}

class _MinimalHoldToTalkBarState extends State<MinimalHoldToTalkBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    // Runs only while someone is talking (see [_syncWave]): an always-running
    // ticker would redraw the cockpit every frame for nothing.
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  void _syncWave(bool active) {
    if (active) {
      if (!_waveController.isAnimating) _waveController.repeat(reverse: true);
    } else if (_waveController.isAnimating) {
      _waveController.stop();
    }
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<IntercomService?>();
    // 3.55 admin feature switch: group talk turned off for every rider.
    // 3.56: or not included in this ride (access mode "free up to limits").
    if (ic == null || !context.featureOn('intercom') || !widget.convoy.allowsGroupFeature('intercom')) return const SizedBox.shrink();

    final tx = ic.isTransmitting;
    final rx = ic.isReceiving;
    final micOn = ic.isVoiceOn;
    final private = ic.isPrivateTalk;
    final leadChannel = ic.channel == IntercomChannel.leadOnly;
    _syncWave(tx || rx);

    // Background color
    final Color bgColor;
    if (tx) {
      // Deep fills that always carry the white label (light and dark).
      bgColor = private ? (AppTheme.isLight ? AppTheme.infoBlue : CockpitPalette.friendsVisorBlue) : (AppTheme.isLight ? AppTheme.warnText : CockpitPalette.leadAmberDark);
    } else if (rx) {
      bgColor = AppTheme.brand;
    } else if (micOn) {
      bgColor = leadChannel ? (AppTheme.isLight ? AppTheme.warnText : CockpitPalette.leadAmberDark) : AppTheme.brand;
    } else {
      bgColor = AppTheme.card;
    }

    // Label & Icon (ASCII hyphen only, no emojis)
    final String label;
    final IconData icon;
    if (tx) {
      label = private
          ? 'Private talk on'
          : (leadChannel ? 'Lead talk on' : 'Mic on · talking');
      icon = Icons.mic_rounded;
    } else if (rx) {
      // v3.60.0 review (D-3): sentence case for what a rider reads while riding.
      final who = ic.activeRxChannel != TalkChannel.ride
          ? (ic.activeSpeakerName ?? 'Rider')
          : StatusText.safetyNameOr(ic.activeSpeakerName, 'Rider');
      label = ic.activeRxChannel != TalkChannel.ride ? who : '$who speaking';
      icon = Icons.volume_up_rounded;
    } else if (micOn) {
      label = leadChannel ? 'Lead mic on · tap to turn off' : 'Mic on · tap to turn off';
      icon = leadChannel ? Icons.shield_rounded : Icons.mic_rounded;
    } else {
      label = leadChannel ? 'Lead mic off · tap to turn on' : 'Mic off · tap to turn on';
      icon = Icons.mic_off_rounded;
    }

    final bar = Semantics(
      button: true,
      label: micOn ? 'Voice mic on. Tap to turn off.' : 'Voice mic off. Tap to turn on.',
      child: AnimatedContainer(
        duration: Motion.button,
        curve: Motion.curve,
        // At least 56 dp (gloves), growing with large text instead of clipping it.
        constraints: const BoxConstraints(minHeight: 56),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          border: !micOn && !rx
              ? Border.all(color: AppTheme.warnBorder, width: 2)
              : (tx
                  ? Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1.5)
                  : null),
          boxShadow: !micOn && !rx ? null : dsFloatingShadow(),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () async {
              HapticFeedback.lightImpact();
              final wantOn = !ic.isVoiceOn;
              final ok = await ic.toggleMic();
              if (wantOn && !ok && context.mounted) {
                ScaffoldMessenger.of(context).clearSnackBars();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Cannot turn voice mic on: check microphone permission and connection.'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Icon(icon, size: 24, color: !micOn && !rx ? AppTheme.warnText : Colors.white),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: !micOn && !rx ? AppTheme.warnText : Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  if (context.featureOn('threeWayVoice')) ...[
                    const SizedBox(width: 8),
                    _PathChip(chip: ic.barChip, clipRemainingSec: ic.meshClipRemainingSec),
                  ],
                  if (micOn) ...[
                    const SizedBox(width: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.4)),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: const Key('minimal_bar_disable_hands_free'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () async {
                            HapticFeedback.lightImpact();
                            await ic.setMicOn(false);
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Text(
                              'OFF',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  _AudioWaveformVisualizer(
                    controller: _waveController,
                    active: tx || rx,
                    color: !micOn && !rx ? AppTheme.muted : Colors.white,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final nc = context.watch<NearbyChannelService?>();
    final friendsVisible = context.featureOn('friendsChannel') && (nc?.friendsOptIn ?? false);
    final nearbyVisible = context.featureOn('nearbyChannel') && (nc?.nearbyOptIn ?? false) && !(nc?.nearbyDisabled ?? false);
    if (!friendsVisible && !nearbyVisible) return bar;

    void showNote(String msg) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ic.talkChannel == TalkChannel.nearby && nc?.latestQuickCard != null) ...[
          NearbyIncomingBanner(
            event: nc!.latestQuickCard!,
            speedKmh: widget.me.speedKmh,
            onDismiss: nc.clearLatestQuickCard,
            onStoppedRequired: () => showNote('Stop to report a rider.'),
            onReport: () async {
              final spk = nc.latestQuickCard!.speakerMeta;
              final res = await showNearbyBlockReportSheet(context, speaker: spk);
              if (res != null) {
                final err = await nc.reportRider(targetUserId: spk.userId, reason: res.reason, blockAlso: res.block);
                showNote(err ?? 'Reported ${spk.firstName}.');
              }
            },
          ),
          const SizedBox(height: 6),
        ],
        if (ic.talkChannel == TalkChannel.nearby && nc != null) ...[
          NearbyQuickCardsRow(
            speedKmh: widget.me.speedKmh,
            lastSpeaker: nc.lastNearbySpeaker,
            onSendCard: (card) {
              final err = nc.sendQuickCard(card);
              if (err != null) showNote(err);
            },
            onStoppedRequiredForReport: () => showNote('Stop to report a rider.'),
            onReportSpeaker: (spk) async {
              final res = await showNearbyBlockReportSheet(context, speaker: spk);
              if (res != null) {
                final err = await nc.reportRider(targetUserId: spk.userId, reason: res.reason, blockAlso: res.block);
                showNote(err ?? 'Reported ${spk.firstName}.');
              }
            },
          ),
          const SizedBox(height: 6),
        ],
        ChannelPillsRow(
          activeChannel: ic.talkChannel,
          friendsVisible: friendsVisible,
          nearbyVisible: nearbyVisible,
          inGroupRide: widget.convoy.riders.length > 1,
          speedKmh: widget.me.speedKmh,
          onStoppedRequired: () => showNote('Stop to switch channels (or use voice).'),
          onSelect: (ch) => ic.setTalkChannel(ch, speedKmh: widget.me.speedKmh),
        ),
        const SizedBox(height: 8),
        bar,
      ],
    );
  }
}

class _PathChip extends StatelessWidget {
  const _PathChip({required this.chip, this.clipRemainingSec});

  final dynamic chip;
  final int? clipRemainingSec;

  @override
  Widget build(BuildContext context) {
    final bool isAmber = chip.isAmber == true;
    final Color fg = isAmber ? AppTheme.warnText : AppTheme.primary;
    final Color bg = isAmber ? AppTheme.accentSoft : AppTheme.primarySoft;
    final String text = clipRemainingSec != null ? '${chip.label} ${clipRemainingSec}s' : chip.label;
    return Container(
      key: const Key('minimal_bar_path_chip'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

/// Visual audio waveform bars matching the cockpit PTT design.
class _AudioWaveformVisualizer extends StatelessWidget {
  final AnimationController controller;
  final bool active;
  final Color color;

  const _AudioWaveformVisualizer({
    required this.controller,
    required this.active,
    required this.color,
  });

  static const List<double> _baseHeights = [8, 14, 22, 16, 26, 18, 10];

  @override
  Widget build(BuildContext context) {
    if (!active) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final h in _baseHeights)
            Container(
              width: 3,
              height: h * 0.7,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(
                color: color.withOpacity(0.5),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      );
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final t = controller.value;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < _baseHeights.length; i++) ...[
              Container(
                width: 3,
                height: (_baseHeights[i] * (0.5 + 0.5 * ((t + i * 0.15) % 1.0)))
                    .clamp(4.0, 26.0),
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
