import 'package:flutter/material.dart';
import '../../../domain/notify/status_text.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../data/models/convoy_model.dart';
import '../../../data/models/rider_model.dart';
import '../../../data/services/intercom_service.dart';
import '../../../data/services/settings_service.dart';
import '../../../data/services/voice/nearby_channel_service.dart';
import '../../../domain/audio/talk_button_state.dart';
import '../../../domain/voice/channels_policy.dart';
import '../../widgets/feature_switch.dart';
import 'channel_pills.dart';

/// Compact Voice Mic toggle for the short ride sheet:
/// * the mic (60 x 56 dp): single tap turns Voice mic ON or OFF;
/// * the options part (44 x 56 dp): Voice mic toggle, who hears me (everyone or one rider:
///   private talk), and which side of the screen the button sits on.
class CockpitTalkButton extends StatefulWidget {
  const CockpitTalkButton({super.key, required this.convoy, required this.me});

  final ConvoyModel convoy;
  final RiderModel me;

  @override
  State<CockpitTalkButton> createState() => _CockpitTalkButtonState();
}

class _CockpitTalkButtonState extends State<CockpitTalkButton> {
  void _note(String text, {Duration duration = const Duration(seconds: 2)}) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.clearSnackBars();
    m?.showSnackBar(SnackBar(content: Text(text), duration: duration));
  }

  /// v3.62 QA: the mic could not turn on. Once the rider refused the microphone the app does not ask again;
  /// it offers the phone's settings instead.
  void _micFailed(IntercomService ic) {
    if (!mounted) return;
    if (!ic.micNeedsSettings) {
      _note('Cannot turn mic on: check microphone permission and connection.');
      return;
    }
    final m = ScaffoldMessenger.maybeOf(context);
    m?.clearSnackBars();
    m?.showSnackBar(SnackBar(
      content: const Text('Microphone is off for CoRoute. Turn it on in the phone settings to talk.'),
      duration: const Duration(seconds: 6),
      persist: false, // v3.62 QA5: an action SnackBar otherwise stays until tapped
      action: SnackBarAction(label: 'Settings', onPressed: () => openAppSettings().ignore()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<IntercomService?>();
    if (ic == null || !context.featureOn('intercom') || !widget.convoy.allowsGroupFeature('intercom')) return const SizedBox.shrink();
    final micOn = ic.isVoiceOn;
    if (micOn && ic.windyHandsFree) {
      ic.clearWindyHint();
    }
    final st = TalkButtonState.of(
      transmitting: ic.isTransmitting,
      receiving: ic.isReceiving,
      handsFree: micOn,
      muted: !micOn,
      available: !ic.isMicrophoneRevoked && !ic.isPausedByPhoneCall,
      privateName: ic.talkTargetName ?? (ic.isPrivateTalk ? 'one rider' : null),
      speakerName: ic.activeSpeakerName,
    );
    final privateFill = AppTheme.isLight ? AppTheme.infoBlue : CockpitPalette.friendsVisorBlue;
    final talkFill = AppTheme.isLight ? AppTheme.warnText : CockpitPalette.leadAmberDark;
    final (Color bg, Color fg) = switch (st.look) {
      TalkButtonLook.talking => (st.private ? privateFill : talkFill, Colors.white),
      TalkButtonLook.muted => (AppTheme.accentSoft, AppTheme.warnText),
      TalkButtonLook.off => (AppTheme.surfaceAlt, AppTheme.textMuted),
      _ => (st.private ? privateFill : AppTheme.brand, Colors.white),
    };
    final IconData icon = switch (st.look) {
      TalkButtonLook.muted || TalkButtonLook.off => Icons.mic_off_rounded,
      TalkButtonLook.hearing => Icons.volume_up_rounded,
      TalkButtonLook.handsFree => st.private ? Icons.lock_rounded : Icons.mic_rounded,
      _ => st.private ? Icons.lock_rounded : Icons.mic_rounded,
    };

    final threeWayOn = context.featureOn('threeWayVoice');
    final chip = threeWayOn ? ic.barChip : null;
    final clipSec = threeWayOn ? ic.meshClipRemainingSec : null;
    final Color? chipTextColor = chip == null
        ? null
        : (chip.isAmber ? AppTheme.warnText : AppTheme.primary);
    final Color? chipBgColor = chip == null
        ? null
        : (chip.isAmber ? AppTheme.accentSoft : AppTheme.primarySoft);

    final mic = Semantics(
      button: true,
      label: st.hint,
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: () async {
          HapticFeedback.lightImpact();
          final wantOn = !ic.isVoiceOn;
          final ok = await ic.toggleMic();
          if (wantOn && !ok) _micFailed(ic);
        },
      child: InkWell(
        key: const Key('cockpit_talk_mic'),
        onTap: () async {
          HapticFeedback.lightImpact();
          final wantOn = !ic.isVoiceOn;
          final ok = await ic.toggleMic();
          if (wantOn && !ok) _micFailed(ic);
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: threeWayOn ? 68 : 60, maxWidth: threeWayOn ? 76 : 64, minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: chip != null ? 20 : 24, color: fg),
              Text(
                clipSec != null ? '${clipSec}s' : st.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.caption.copyWith(color: fg, fontWeight: FontWeight.w700, height: 1.05),
              ),
              if (chip != null)
                Container(
                  key: const Key('intercom_path_chip'),
                  margin: const EdgeInsets.only(top: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: chipBgColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    chip.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: chipTextColor,
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );

    final options = Semantics(
      button: true,
      label: 'Voice mic options: mic on or off, private talk, button side',
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: () => showTalkOptionsSheet(context, convoy: widget.convoy, me: widget.me),
      child: InkWell(
        key: const Key('cockpit_talk_options'),
        onTap: () => showTalkOptionsSheet(context, convoy: widget.convoy, me: widget.me),
        child: SizedBox(width: 44, height: 56, child: Icon(Icons.tune_rounded, size: 22, color: fg)),
      ),
    );

    final talkButton = AnimatedContainer(
      key: const Key('cockpit_talk_button'),
      duration: Motion.button,
      curve: Motion.curve,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: st.look == TalkButtonLook.muted ? Border.all(color: AppTheme.warnBorder, width: 2) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          mic,
          Container(width: 1, height: 32, color: fg.withValues(alpha: 0.3)),
          options,
        ]),
      ),
    );

    final nc = context.watch<NearbyChannelService?>();
    final friendsVisible = context.featureOn('friendsChannel') && (nc?.friendsOptIn ?? false);
    final nearbyVisible = context.featureOn('nearbyChannel') && (nc?.nearbyOptIn ?? false) && !(nc?.nearbyDisabled ?? false);
    if (!friendsVisible && !nearbyVisible) return talkButton;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (ic.talkChannel == TalkChannel.nearby && nc?.latestQuickCard != null) ...[
          NearbyIncomingBanner(
            event: nc!.latestQuickCard!,
            speedKmh: widget.me.speedKmh,
            onDismiss: nc.clearLatestQuickCard,
            onStoppedRequired: () => _note('Stop to report a rider.'),
            onReport: () async {
              final spk = nc.latestQuickCard!.speakerMeta;
              final res = await showNearbyBlockReportSheet(context, speaker: spk);
              if (res != null) {
                final err = await nc.reportRider(targetUserId: spk.userId, reason: res.reason, blockAlso: res.block);
                if (mounted) _note(err ?? 'Reported ${spk.firstName}.');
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
              if (err != null) _note(err);
            },
            onStoppedRequiredForReport: () => _note('Stop to report a rider.'),
            onReportSpeaker: (spk) async {
              final res = await showNearbyBlockReportSheet(context, speaker: spk);
              if (res != null) {
                final err = await nc.reportRider(targetUserId: spk.userId, reason: res.reason, blockAlso: res.block);
                if (mounted) _note(err ?? 'Reported ${spk.firstName}.');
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
          onStoppedRequired: () => _note('Stop to switch channels (or use voice).'),
          onSelect: (ch) => ic.setTalkChannel(ch, speedKmh: widget.me.speedKmh),
        ),
        const SizedBox(height: 6),
        talkButton,
      ],
    );
  }
}

/// Talk options: how I talk, who hears me, which side the button sits on. Big rows, one tap each.
Future<void> showTalkOptionsSheet(BuildContext context, {required ConvoyModel convoy, required RiderModel me}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _TalkOptions(convoy: convoy, me: me),
  );
}

class _TalkOptions extends StatelessWidget {
  const _TalkOptions({required this.convoy, required this.me});
  final ConvoyModel convoy;
  final RiderModel me;

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<IntercomService?>();
    final settings = context.watch<SettingsService?>();
    if (ic == null) return const SizedBox.shrink();
    final micOn = ic.isVoiceOn;
    final target = ic.talkTargetUserId;
    final others = [for (final r in convoy.riders.values) if (r.userId != me.userId) r]..sort((a, b) => a.name.compareTo(b.name));

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.s16, 0, Space.s16, Space.s16 + MediaQuery.paddingOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text('Voice mic', style: AppText.headline.copyWith(fontSize: 18)),
        const SizedBox(height: Space.s12),
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s8),
          child: Material(
            color: micOn ? AppTheme.primarySoft : AppTheme.surfaceAlt,
            shape: RoundedRectangleBorder(
              borderRadius: Radii.lgAll,
              side: BorderSide(color: micOn ? AppTheme.primary : AppTheme.border, width: micOn ? 2 : 1),
            ),
            child: InkWell(
              key: const Key('talk_mic_toggle'),
              customBorder: RoundedRectangleBorder(borderRadius: Radii.lgAll),
              onTap: () async {
                final wantOn = !micOn;
                final ok = await ic.setMicOn(wantOn);
                if (wantOn && !ok && context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('Voice mic could not turn on: check microphone permission and connection.')),
                  );
                }
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s8),
                child: Row(children: [
                  Icon(micOn ? Icons.mic_rounded : Icons.mic_off_rounded, color: micOn ? AppTheme.primary : AppTheme.textMuted, size: 28),
                  const SizedBox(width: Space.s12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(micOn ? 'Voice mic ON' : 'Voice mic OFF', style: AppText.title.copyWith(fontSize: 16)),
                      Text(
                        micOn ? 'Mic is active while on. Tap to turn off.' : 'Microphone is closed. Tap to turn on.',
                        style: AppText.caption,
                      ),
                    ]),
                  ),
                  Switch(
                    value: micOn,
                    onChanged: (v) async {
                      final ok = await ic.setMicOn(v);
                      if (v && !ok && context.mounted) {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          const SnackBar(content: Text('Voice mic could not turn on: check microphone permission and connection.')),
                        );
                      }
                    },
                  ),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: Space.s8),
        Text('Who hears me', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: Space.s8),
        Wrap(spacing: Space.s8, runSpacing: Space.s8, children: [
          ChoiceChip(
            key: const Key('talk_to_everyone'),
            avatar: const Icon(Icons.groups_rounded, size: 18),
            label: const Text('Everyone'),
            selected: target == null,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (_) => ic.setTalkTarget(),
          ),
          for (final r in others)
            ChoiceChip(
              key: Key('talk_private_${r.userId}'),
              avatar: const Icon(Icons.lock_rounded, size: 16),
              label: Text(StatusText.safetyNameOr(r.name, 'Rider')),
              selected: target == r.userId,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => ic.setTalkTarget(userId: r.userId, name: r.name),
            ),
        ]),
        const SizedBox(height: Space.s4),
        Text(target == null ? 'The whole group hears you.' : 'Private: only ${StatusText.safetyNameOr(ic.talkTargetName, 'this rider')} hears you.',
            style: AppText.caption),
        if (settings != null) ...[
          const SizedBox(height: Space.s16),
          Text('Talk button side', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: Space.s8),
          SegmentedButton<bool>(
            key: const Key('talk_side'),
            segments: const [
              ButtonSegment(value: true, label: Text('Left'), icon: Icon(Icons.west_rounded)),
              ButtonSegment(value: false, label: Text('Right'), icon: Icon(Icons.east_rounded)),
            ],
            selected: {settings.cockpitControlsLeft},
            onSelectionChanged: (v) => settings.setCockpitControlsLeft(v.first),
          ),
          const SizedBox(height: Space.s4),
          Text('Left moves talk and the map buttons to the left and SOS to the right.', style: AppText.caption),
        ],
      ]),
    );
  }
}
