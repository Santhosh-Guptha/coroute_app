import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../../domain/voice/road_report_policy.dart';
import '../../../data/services/voice_command_service.dart';

/// Shared button minimum height enforced on all interactive riding cards (Rule 12).
const double kVoiceCardButtonMinHeight = 64.0;

Widget _ridingButton({
  required Key key,
  required String label,
  required VoidCallback onPressed,
  required Color background,
  required Color foreground,
  Color? borderColor,
}) {
  return SizedBox(
    height: kVoiceCardButtonMinHeight,
    child: Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
        side: borderColor == null ? BorderSide.none : BorderSide(color: borderColor, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onPressed,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s12),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.label.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

BoxDecoration _cardDecoration({Color? background, Color? borderColor, double borderWidth = 1}) {
  return BoxDecoration(
    color: background ?? AppTheme.card,
    borderRadius: BorderRadius.circular(Radii.xl),
    border: Border.all(color: borderColor ?? AppTheme.border, width: borderWidth),
    boxShadow: dsFloatingShadow(),
  );
}

class _VoiceCardSurface extends StatelessWidget {
  final Key? cardKey;
  final EdgeInsetsGeometry padding;
  final Color? background;
  final Color? topAccent;
  final Color? borderColor;
  final double topWidth;
  final Widget child;

  const _VoiceCardSurface({
    this.cardKey,
    required this.padding,
    this.background,
    this.topAccent,
    this.borderColor,
    this.topWidth = 4,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: cardKey,
      decoration: _cardDecoration(
        background: background,
        borderColor: borderColor,
        borderWidth: borderColor != null ? 1.5 : 1,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (topAccent != null) Container(height: topWidth, color: topAccent),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// Screen 1 (`Main.dc.html`): "Listening..." / "Say a command" + waveform bars.
class VoiceListeningCard extends StatelessWidget {
  final double rmsLevel;
  final VoidCallback? onCancel;

  const VoiceListeningCard({
    super.key,
    this.rmsLevel = 0.4,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final bars = <double>[0.35, 0.75, 0.55, 0.95, 0.45, 0.65];
    final level = rmsLevel.clamp(0.15, 1.0);
    return Semantics(
      liveRegion: true,
      label: 'Listening. Say a command.',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onCancel,
          borderRadius: BorderRadius.circular(Radii.xl),
          child: _VoiceCardSurface(
            cardKey: const Key('voice_listening_card'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            topAccent: AppTheme.primary,
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.primarySoft,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.mic_rounded, color: AppTheme.primary, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Listening…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.headline.copyWith(fontSize: 19, color: AppTheme.text),
                      ),
                      Text(
                        'Say a command',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 58,
                  height: 28,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (final b in bars)
                        Container(
                          width: 5,
                          height: (8 + 18 * b * level).clamp(6.0, 26.0),
                          decoration: BoxDecoration(
                            color: AppTheme.primary,
                            borderRadius: BorderRadius.circular(2.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Screen 2 (`Done.dc.html`): Two-word confirmation card.
class VoiceDoneCard extends StatelessWidget {
  final String title;

  const VoiceDoneCard({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: title,
      child: Container(
        key: const Key('voice_done_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: _cardDecoration(),
        child: Row(
          children: [
            Icon(Icons.check_rounded, color: AppTheme.success, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.headline.copyWith(fontSize: 18, color: AppTheme.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen 3 (`SayAgain.dc.html`): Asked once on low confidence or ambiguity.
class VoiceSayAgainCard extends StatelessWidget {
  const VoiceSayAgainCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: 'Say again. Still listening.',
      child: _VoiceCardSurface(
        cardKey: const Key('voice_say_again_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        topAccent: AppTheme.textMuted,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Say again?',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.headline.copyWith(fontSize: 19, color: AppTheme.text),
            ),
            const SizedBox(height: 2),
            Text(
              'Still listening',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen 4 (`Confirm.dc.html`): Risky group / Lead-only action confirmation (5 s).
class VoiceConfirmCard extends StatelessWidget {
  final String title;
  final int secondsLeft;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const VoiceConfirmCard({
    super.key,
    required this.title,
    required this.secondsLeft,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: '$title Say yes.',
      child: _VoiceCardSurface(
        cardKey: const Key('voice_confirm_card'),
        padding: const EdgeInsets.all(14),
        background: AppTheme.warnTint,
        topAccent: AppTheme.warning,
        borderColor: AppTheme.warnBorder,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.headline.copyWith(fontSize: 19, color: AppTheme.text),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$secondsLeft s',
                  style: AppText.label.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'Say "yes"',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _ridingButton(
                    key: const Key('voice_confirm_yes_btn'),
                    label: 'Yes',
                    onPressed: onConfirm,
                    background: AppTheme.text,
                    foreground: AppTheme.card,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ridingButton(
                    key: const Key('voice_confirm_cancel_btn'),
                    label: 'Cancel',
                    onPressed: onCancel,
                    background: AppTheme.card,
                    foreground: AppTheme.text,
                    borderColor: AppTheme.warnBorder,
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

/// Screen 5 (`VoiceSos.dc.html`): 5 s cancellable voice SOS countdown.
class VoiceSosCountdownCard extends StatelessWidget {
  final int secondsLeft;
  final VoidCallback onSendNow;
  final VoidCallback onCancel;

  const VoiceSosCountdownCard({
    super.key,
    required this.secondsLeft,
    required this.onSendNow,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: 'Sending SOS in $secondsLeft. Say cancel to stop.',
      child: _VoiceCardSurface(
        cardKey: const Key('voice_sos_countdown_card'),
        padding: const EdgeInsets.all(14),
        topAccent: AppTheme.sos,
        borderColor: AppTheme.sos,
        topWidth: 5,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.sos,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$secondsLeft',
                    style: AppText.headline.copyWith(fontSize: 24, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sending SOS',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.headline.copyWith(fontSize: 19, color: AppTheme.text),
                      ),
                      Text(
                        'Say "cancel" to stop',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _ridingButton(
                    key: const Key('voice_sos_send_btn'),
                    label: 'Send now',
                    onPressed: onSendNow,
                    background: AppTheme.sos,
                    foreground: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _ridingButton(
                    key: const Key('voice_sos_cancel_btn'),
                    label: 'Cancel',
                    onPressed: onCancel,
                    background: AppTheme.card,
                    foreground: AppTheme.text,
                    borderColor: AppTheme.text,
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

/// Screen 6 (`ReportSent.dc.html`): Compact confirmation with 64 px Undo button.
class VoiceReportSentCard extends StatelessWidget {
  final String title;
  final VoidCallback onUndo;

  const VoiceReportSentCard({
    super.key,
    required this.title,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: '$title. Group will hear it.',
      child: Container(
        key: const Key('voice_report_sent_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: _cardDecoration(),
        child: Row(
          children: [
            Icon(Icons.check_rounded, color: AppTheme.success, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.text),
                  ),
                  Text(
                    'Group will hear it',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 86,
              child: _ridingButton(
                key: const Key('voice_report_undo_btn'),
                label: 'Undo',
                onPressed: onUndo,
                background: AppTheme.surfaceAlt,
                foreground: AppTheme.text,
                borderColor: AppTheme.border,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen 7 (`ReportHeard.dc.html`): Approaching road report pill ("200 m | Speed breaker / from Ravi").
class VoiceReportHeardCard extends StatelessWidget {
  final ActiveHeardReport report;

  const VoiceReportHeardCard({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final copy = RoadReportPolicy.compactCardText(
      type: report.type,
      distanceM: report.distanceM.toDouble(),
      reporterFirstName: report.reporterFirstName,
    );
    return Semantics(
      liveRegion: true,
      label: '${copy.distanceBadge}, ${copy.title}, ${copy.subtitle}.',
      child: Container(
        key: const Key('voice_report_heard_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: _cardDecoration(
          background: AppTheme.warnTint,
          borderColor: AppTheme.warnBorder,
        ),
        child: Row(
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 58, minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.warning,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                copy.distanceBadge,
                style: AppText.label.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    copy.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.text),
                  ),
                  Text(
                    copy.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen 8 (`VoiceNote.dc.html`): Ephemeral short group voice note with transcript.
class VoiceNoteCard extends StatelessWidget {
  final String senderFirstName;
  final String transcript;
  final String? ageText;

  const VoiceNoteCard({
    super.key,
    required this.senderFirstName,
    required this.transcript,
    this.ageText,
  });

  @override
  Widget build(BuildContext context) {
    final initial = senderFirstName.isNotEmpty ? senderFirstName[0].toUpperCase() : 'R';
    final title = ageText == null ? senderFirstName : '$senderFirstName · $ageText';
    return Semantics(
      liveRegion: true,
      label: '$senderFirstName says $transcript',
      child: Container(
        key: const Key('voice_note_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: _cardDecoration(),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.accentText,
                shape: BoxShape.circle,
              ),
              child: Text(
                initial,
                style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(fontSize: 15, fontWeight: FontWeight.w700, color: AppTheme.text),
                  ),
                  Text(
                    '"$transcript"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.volume_up_rounded, color: AppTheme.primary, size: 24),
          ],
        ),
      ),
    );
  }
}

/// Screen 9 (`Ask.dc.html`): Offline personal assistant answer card.
class VoiceAssistantAnswerCard extends StatelessWidget {
  final AssistantAnswerView answer;

  const VoiceAssistantAnswerCard({super.key, required this.answer});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: '${answer.title}. ${answer.detail}.',
      child: _VoiceCardSurface(
        cardKey: const Key('voice_assistant_answer_card'),
        padding: const EdgeInsets.all(14),
        topAccent: AppTheme.primary,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              answer.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.headline.copyWith(fontSize: 20, color: AppTheme.text),
            ),
            const SizedBox(height: 2),
            Text(
              answer.detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppTheme.textSecondary),
            ),
            if (answer.actionLabel != null && answer.onAction != null) ...[
              const SizedBox(height: 10),
              _ridingButton(
                key: const Key('voice_assistant_action_btn'),
                label: answer.actionLabel!,
                onPressed: answer.onAction!,
                background: AppTheme.primary,
                foreground: AppTheme.onPrimary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Screen 10 (`OpenMaps.dc.html`): "CoRoute riding / SOS on / Back" bubble after external maps handoff.
class VoiceMapsBubbleCard extends StatelessWidget {
  final VoidCallback onBack;

  const VoiceMapsBubbleCard({super.key, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: 'CoRoute riding. SOS on.',
      child: Container(
        key: const Key('voice_maps_bubble_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: _cardDecoration(
          background: AppTheme.primary,
          borderColor: AppTheme.primary,
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.onPrimary,
                shape: BoxShape.circle,
              ),
              child: Text(
                'CR',
                style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CoRoute riding',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.onPrimary),
                  ),
                  Text(
                    'SOS on',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppTheme.onPrimary.withValues(alpha: 0.9)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 84,
              child: _ridingButton(
                key: const Key('voice_maps_back_btn'),
                label: 'Back',
                onPressed: onBack,
                background: AppTheme.onPrimary,
                foreground: AppTheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders the active compact voice riding card for the bottom cockpit slot (above speed bar).
/// Returns null if a Calm Alerts card is active (Calm Alerts ALWAYS wins over voice cards).
class VoiceOverlayCard extends StatelessWidget {
  final VoiceCommandService voice;
  final bool calmCardShowing;

  const VoiceOverlayCard({
    super.key,
    required this.voice,
    required this.calmCardShowing,
  });

  @override
  Widget build(BuildContext context) {
    if (calmCardShowing) return const SizedBox.shrink();
    if (!voice.isVoiceCommandsAllowed && voice.phase != VoiceCommandPhase.sosCountdown) {
      return const SizedBox.shrink();
    }

    switch (voice.phase) {
      case VoiceCommandPhase.sosCountdown:
        return VoiceSosCountdownCard(
          secondsLeft: voice.sosSecondsLeft,
          onSendNow: voice.sendVoiceSosNow,
          onCancel: voice.cancelVoiceSos,
        );
      case VoiceCommandPhase.confirm:
        final p = voice.pendingConfirmIntent;
        if (p == null) return const SizedBox.shrink();
        return VoiceConfirmCard(
          title: p.confirmQuestion ?? 'Confirm action?',
          secondsLeft: voice.confirmSecondsLeft,
          onConfirm: () => voice.confirmPendingAction(),
          onCancel: voice.cancelPendingConfirm,
        );
      case VoiceCommandPhase.listening:
        return VoiceListeningCard(
          rmsLevel: voice.rmsLevel,
          onCancel: () => voice.stopListening(),
        );
      case VoiceCommandPhase.sayAgain:
        return const VoiceSayAgainCard();
      case VoiceCommandPhase.reportSent:
        return VoiceReportSentCard(
          title: voice.doneTitle.isEmpty ? 'Report marked' : voice.doneTitle,
          onUndo: () => voice.undoLastReport(),
        );
      case VoiceCommandPhase.voiceNote:
        final n = voice.playingNote;
        if (n == null) return const SizedBox.shrink();
        return VoiceNoteCard(
          senderFirstName: n.fromName,
          transcript: n.transcript.isEmpty ? 'Voice note' : n.transcript,
          ageText: voice.playingNoteAgeText,
        );
      case VoiceCommandPhase.assistantAnswer:
        final a = voice.assistantAnswer;
        if (a == null) return const SizedBox.shrink();
        return VoiceAssistantAnswerCard(answer: a);
      case VoiceCommandPhase.done:
        if (voice.doneTitle.isEmpty) return const SizedBox.shrink();
        return VoiceDoneCard(title: voice.doneTitle);
      case VoiceCommandPhase.idle:
        if (voice.heardReport != null) {
          return VoiceReportHeardCard(report: voice.heardReport!);
        }
        if (voice.handedOffToMaps) {
          return VoiceMapsBubbleCard(onBack: voice.markReturnedFromMaps);
        }
        return const SizedBox.shrink();
    }
  }
}
