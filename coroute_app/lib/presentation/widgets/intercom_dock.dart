import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/intercom_service.dart';
import '../../data/services/settings_service.dart';
import 'feature_switch.dart';

/// Talk mode and "hear the group", shown in a sheet from the ride sheet.
/// Styled like the canvas settings group: a `bg` filled block with switch
/// rows, and a two-way segment for the talk mode.
class IntercomOptions extends StatelessWidget {
  const IntercomOptions({super.key});

  static Future<void> show(BuildContext context) =>
      showAppSheet<void>(context, title: 'Intercom options', builder: (_) => const IntercomOptions());

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<IntercomService>();
    final settings = context.watch<SettingsService>();
    final micOn = ic.isVoiceOn;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DsSectionHeader('Audio & controls'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(color: AppTheme.bg, borderRadius: BorderRadius.circular(Radii.lg)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DsSwitchRow(
                  label: 'Voice mic',
                  subtitle: micOn
                      ? 'On. Microphone is open only while this switch is on.'
                      : 'Off. Microphone is closed.',
                  value: micOn,
                  onChanged: (v) => ic.setMicOn(v),
                ),
                DsSwitchRow(
                  label: 'Hear the group',
                  subtitle: ic.isDeafened ? 'Group audio is off.' : 'You hear riders who talk.',
                  value: !ic.isDeafened,
                  onChanged: (v) => ic.setDeafened(!v),
                ),
                DsSwitchRow(
                  label: 'Remote or headset button',
                  subtitle: settings.hardwarePtt
                      ? 'Volume down or headset button toggles voice mic.'
                      : 'Disabled. Use on-screen mic button.',
                  value: settings.hardwarePtt,
                  onChanged: (v) => settings.setHardwarePtt(v),
                  divider: false,
                ),
              ],
            ),
          ),
          // Round 8 voice clarity (docs/features_355/voice_clarity.md). Round 9: fixed to Strong noise
          // reduction with the automatic wind-noise ducker (no choices; docs/quality/ROUND9_SETTINGS_NOTES.md).
          const SizedBox(height: 12),
          Text(IntercomOptionsNotes.voiceClarity, key: const ValueKey('intercom_voice_clarity_note'), style: AppText.caption),
          if (context.featureOn('voiceDataMeter')) ...[
            const SizedBox(height: 8),
            Text(ic.dataUsedSummary, key: const ValueKey('intercom_data_used_line'), style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }
}

/// Round 9: the one line that replaced the voice clarity choices in the intercom options.
class IntercomOptionsNotes {
  IntercomOptionsNotes._();
  static const String voiceClarity = 'Voice clarity: strong noise reduction, wind gusts cut automatically.';
}

/// What TalkBack reads for the SOS button on the ride map.
const String sosSemanticsLabel = 'Send SOS to your group';

