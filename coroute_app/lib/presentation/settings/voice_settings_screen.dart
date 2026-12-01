import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/intercom_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/voice/nearby_channel_service.dart';
import '../../domain/voice/voice_grammar.dart';
import '../rider/widgets/channel_pills.dart';
import '../widgets/feature_switch.dart';

/// Voice preferences screen (`docs/design/voice_commands/Settings.dc.html`).
class VoiceSettingsScreen extends StatelessWidget {
  const VoiceSettingsScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const VoiceSettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService?>();
    final intercom = context.watch<IntercomService?>();
    final wakeSwitchOn = context.featureOn('wakePhrase');
    final reportsSwitchOn = context.featureOn('spokenReports');
    final notesSwitchOn = context.featureOn('voiceNotes');
    final meterSwitchOn = context.featureOn('voiceDataMeter');
    final friendsSwitchOn = context.featureOn('friendsChannel');
    final nearbySwitchOn = context.featureOn('nearbyChannel');
    final nearbyChannels = context.watch<NearbyChannelService?>();
    final currentLang = VoiceLanguage.parse(settings?.voiceLanguageCode);

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.s16, Space.s16, Space.s16, Space.s24),
          children: [
            DsScreenHeader(
              title: 'Voice',
              onBack: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: Space.s16),
            DsCard(
              padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _VoiceSwitchRow(
                    key: const Key('voice_settings_commands_toggle'),
                    title: 'Voice commands',
                    subtitle: 'Press button, then speak',
                    value: settings?.voiceCommandsEnabled ?? true,
                    onChanged: (v) => settings?.setVoiceCommandsEnabled(v),
                  ),
                  if (wakeSwitchOn) ...[
                    Divider(height: 1, color: AppTheme.border),
                    _VoiceSwitchRow(
                      key: const Key('voice_settings_wake_toggle'),
                      title: '"Hey CoRoute" wake phrase',
                      subtitle: 'Uses more battery',
                      value: settings?.wakePhraseEnabled ?? false,
                      onChanged: (v) => settings?.setWakePhraseEnabled(v),
                    ),
                  ],
                  Divider(height: 1, color: AppTheme.border),
                  InkWell(
                    key: const Key('voice_settings_language_row'),
                    onTap: settings == null ? null : () => _pickLanguage(context, settings, currentLang),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 60),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Language',
                              style: AppText.body.copyWith(fontWeight: FontWeight.w600, color: AppTheme.text),
                            ),
                          ),
                          Text(
                            currentLang.displayName,
                            style: AppText.label.copyWith(color: AppTheme.primary, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Divider(height: 1, color: AppTheme.border),
                  _VoiceSwitchRow(
                    key: const Key('voice_settings_offline_info'),
                    title: 'Online answers',
                    subtitle: 'Offline only right now',
                    value: false,
                    onChanged: null,
                  ),
                ],
              ),
            ),
            if (reportsSwitchOn || notesSwitchOn) ...[
              const SizedBox(height: Space.s12),
              DsCard(
                padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (reportsSwitchOn) ...[
                      _VoiceSwitchRow(
                        key: const Key('voice_settings_reports_toggle'),
                        title: 'Hear road reports',
                        subtitle: 'Potholes, speed breakers',
                        value: settings?.hearRoadReports ?? true,
                        onChanged: (v) => settings?.setHearRoadReports(v),
                      ),
                      if (notesSwitchOn) Divider(height: 1, color: AppTheme.border),
                    ],
                    if (notesSwitchOn)
                      _VoiceSwitchRow(
                        key: const Key('voice_settings_notes_toggle'),
                        title: 'Hear voice notes',
                        value: settings?.hearVoiceNotes ?? true,
                        onChanged: (v) => settings?.setHearVoiceNotes(v),
                      ),
                  ],
                ),
              ),
            ],
            if (meterSwitchOn && intercom != null) ...[
              const SizedBox(height: Space.s12),
              DsCard(
                padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Intercom',
                      style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      intercom.dataUsedSummary,
                      key: const Key('voice_settings_data_used_line'),
                      style: AppText.body.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
            if (nearbyChannels != null && (friendsSwitchOn || nearbySwitchOn)) ...[
              const SizedBox(height: Space.s12),
              DsCard(
                key: const Key('voice_settings_channels_card'),
                padding: const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Channels',
                      style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primary),
                    ),
                    if (friendsSwitchOn)
                      SwitchListTile.adaptive(
                        key: const Key('voice_settings_friends_channel_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: Text('Friends channel', style: AppText.body.copyWith(color: AppTheme.text)),
                        subtitle: Text(
                          'Talk with riding friends who also turned this on (30s PTT, no location shared).',
                          style: AppText.caption.copyWith(color: AppTheme.textMuted),
                        ),
                        value: nearbyChannels.friendsOptIn,
                        onChanged: (v) async {
                          final err = await nearbyChannels.setFriendsEnabled(v);
                          if (err != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                          }
                        },
                      ),
                    if (nearbySwitchOn)
                      SwitchListTile.adaptive(
                        key: const Key('voice_settings_nearby_channel_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: Text('Nearby riders (this ride)', style: AppText.body.copyWith(color: AppTheme.text)),
                        subtitle: Text(
                          nearbyChannels.nearbyDisabled
                              ? 'Paused for moderation review.'
                              : 'Opt-in ~2 km voice & quick safety cards (starts off each ride).',
                          style: AppText.caption.copyWith(color: AppTheme.textMuted),
                        ),
                        value: nearbyChannels.nearbyOptIn,
                        onChanged: nearbyChannels.nearbyDisabled
                            ? null
                            : (v) async {
                                if (v && !nearbyChannels.adultConfirmed) {
                                  final ok = await showNearbyAdultConfirmSheet(context);
                                  if (ok != true || !context.mounted) return;
                                  final err = await nearbyChannels.confirmAdult18Plus();
                                  if (err != null) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                                    }
                                    return;
                                  }
                                }
                                final err = nearbyChannels.setNearbyEnabled(v);
                                if (err != null && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                                }
                              },
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: Space.s12),
            DsCard(
              key: const Key('voice_settings_what_can_i_say'),
              onTap: () => WhatCanISayScreen.open(context),
              padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: 16),
              child: Center(
                child: Text(
                  'What can I say?',
                  style: AppText.label.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.primary),
                ),
              ),
            ),
            const SizedBox(height: Space.s16),
            Text(
              'Safety settings: only when stopped',
              style: AppText.caption.copyWith(color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickLanguage(BuildContext context, SettingsService settings, VoiceLanguage current) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: Space.s12),
            for (final lang in VoiceLanguage.values)
              ListTile(
                key: Key('voice_lang_${lang.bcp47}'),
                title: Text(lang.displayName, style: AppText.body.copyWith(color: AppTheme.text)),
                trailing: lang == current ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                onTap: () {
                  settings.setVoiceLanguageCode(lang.bcp47);
                  Navigator.of(ctx).pop();
                },
              ),
            const SizedBox(height: Space.s8),
          ],
        ),
      ),
    );
  }
}

class _VoiceSwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _VoiceSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.body.copyWith(fontWeight: FontWeight.w600, color: AppTheme.text),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: AppText.caption.copyWith(color: AppTheme.textMuted),
                    ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              activeTrackColor: AppTheme.primary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Offline phrase guide (`docs/design/voice_commands/Help.dc.html`).
class WhatCanISayScreen extends StatelessWidget {
  const WhatCanISayScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const WhatCanISayScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.s16, Space.s16, Space.s16, Space.s24),
          children: [
            DsScreenHeader(
              title: 'What can I say?',
              onBack: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: Space.s16),
            const _PhraseGroup(
              heading: 'RIDE',
              examples: 'Start ride · Regroup · Wait 2 minutes',
            ),
            const SizedBox(height: Space.s12),
            const _PhraseGroup(
              heading: 'NAVIGATE',
              examples: 'Route to group · Next stop · Nearest fuel · Nearest hospital',
            ),
            const SizedBox(height: Space.s12),
            const _PhraseGroup(
              heading: 'REPORT',
              examples: 'Speed breaker · Pothole · Oil · Animal · Police',
            ),
            const SizedBox(height: Space.s12),
            const _PhraseGroup(
              heading: 'ASK',
              examples: "Where's the group? · Fuel range · Will it rain?",
            ),
            const SizedBox(height: Space.s12),
            const _PhraseGroup(
              heading: 'TALK AND SETTINGS',
              examples: 'Intercom off · Volume up · Speed alert 80',
            ),
            const SizedBox(height: Space.s12),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.sos.withValues(alpha: AppTheme.isLight ? 0.1 : 0.18),
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: AppTheme.sos.withValues(alpha: 0.35)),
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SAFETY',
                    style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.sos),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "I'm OK · He needs help · Help help help",
                    style: AppText.body.copyWith(color: AppTheme.text, height: 1.45),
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

class _PhraseGroup extends StatelessWidget {
  final String heading;
  final String examples;

  const _PhraseGroup({required this.heading, required this.examples});

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primary),
          ),
          const SizedBox(height: 4),
          Text(
            examples,
            style: AppText.body.copyWith(color: AppTheme.text, height: 1.45),
          ),
        ],
      ),
    );
  }
}
